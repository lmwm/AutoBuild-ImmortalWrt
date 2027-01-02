// SPDX-License-Identifier: MIT
//
// 文件管理（luci-app-FileManage）ucode 后端 —— rpcd 插件
//
// 2026-12-21 由 Lua 迁到 ucode。为什么走 rpcd 而不是 LuCI 的 controller：
//   LuCI 的 menu.d `function` action 拿不到 HTTP 请求/应答对象（http 是 dispatcher 的
//   模块级变量，函数返回值会被当作模板作用域渲染），所以那种 action 适合「返回数据给
//   视图」，不适合自己写 JSON 应答。rpcd 的 ucode 插件才是标准做法：
//   `return { <对象名>: { <方法名>: { call: fn } } }`，前端用 rpc.declare 调用。
//
// 安装位置：/usr/share/rpcd/ucode/file
// ubus 对象名：filemgmt（避开 rpcd 内置的 file 对象，那个只有 read/write/stat/remove）

import { readfile, writefile, lsdir, stat, lstat, readlink, unlink, rmdir,
         mkdir, rename, open, chmod, chown, access, symlink, popen, glob, realpath } from 'fs';

/* 只锁虚拟文件系统：它们不是磁盘上的真实文件，写入会直接触发内核错误甚至死机 */
const VIRTUAL_ROOTS = [ '/proc', '/sys', '/dev' ];

const PREFERENCES = {
	view_mode: 4,
	allow_system_operations: 1,
	show_hidden_files: 1,
	home_dir: '/tmp/root',
	enable_thumbnails: 0
};

const MAX_TEXT_BYTES = 2 * 1024 * 1024;
/*
 * 十六进制预览上限：read_binary 逐字节 sprintf + 字符串拼接是 O(n²)，
 * 128KB 实测 30 秒超时（64KB 10 秒、112KB 30 秒）。预览只需要看文件头，
 * 4KB 毫秒级返回；完整内容走 read_chunk 下载。
 */
const MAX_BINARY_CHUNK = 4 * 1024;
/* 脚本执行：最多运行 15 秒、采集输出最多 64KB，避免脚本挂死或刷爆内存 */
const SCRIPT_TIMEOUT = 15;
const SCRIPT_OUTPUT_LIMIT = 64 * 1024;

/* ============================ 基础工具 ============================ */

function join_path(...parts) {
	let segs = [];

	for (let p in parts) {
		if (p == null)
			continue;

		let v = `${p}`;
		if (v != '')
			push(segs, v);
	}

	let out = join('/', segs);
	out = replace(out, /\/+/g, '/');

	if (length(out) > 1)
		out = replace(out, /\/+$/, '');

	return length(out) ? out : '/';
}

function normalize_path(path) {
	if (type(path) != 'string' || path == '')
		return null;

	if (index(path, '\x00') >= 0)
		return null;

	/*
	 * 纯字面规范化：合并重复斜杠，去掉 '.'，按 POSIX 规则消解 '..'（越过根就停在根）。
	 * 不做 realpath（不改符号链接）；反斜杠在 Linux 是合法文件名字符，不能当分隔符替换。
	 * 之前不清除 '..'，导致 '/tmp/../proc/version' 这类路径绕过 VIRTUAL_ROOTS 检查。
	 */
	let segs = [];
	for (let seg in split(path, '/')) {
		if (seg == '' || seg == '.')
			continue;
		if (seg == '..') {
			if (length(segs) > 0)
				pop(segs);
			continue;
		}
		push(segs, seg);
	}

	let out = '';
	for (let seg in segs)
		out += '/' + seg;

	return out == '' ? '/' : out;
}

function is_child_path(path, root) {
	if (root == '/')
		return path == '/' || index(path, '/') == 0;
	return path == root || index(path, root + '/') == 0;
}

function is_lexical_virtual(p) {
	for (let root in VIRTUAL_ROOTS) {
		if (is_child_path(p, root))
			return true;
	}
	return false;
}

/*
 * 把路径解析成真实落点，用于只读保护：
 *   - 已存在的路径直接 realpath（展开符号链接）；
 *   - 不存在但父目录存在的路径（新建/上传/改名目标），用 realpath(父) + 末段；
 *   - 都解析不了就退回规范化后的字面路径。
 */
function resolved_path(path) {
	let p = normalize_path(path);
	if (!p)
		return null;

	let rp = null;
	try { rp = realpath(p); } catch (e) { rp = null; }
	if (type(rp) == 'string' && rp != '')
		return normalize_path(rp);

	if (p != '/') {
		let idx = rindex(p, '/');
		let parent = idx <= 0 ? '/' : substr(p, 0, idx);
		let base = substr(p, idx + 1);
		let prp = null;
		try { prp = realpath(parent); } catch (e) { prp = null; }
		if (type(prp) == 'string' && prp != '') {
			let joined = normalize_path(prp);
			return joined == '/' ? '/' + base : joined + '/' + base;
		}
	}

	return p;
}

function is_virtual_path(path) {
	let p = normalize_path(path);
	if (!p)
		return false;
	if (is_lexical_virtual(p))
		return true;

	/* 字面路径不在只读根里，但可能是符号链接/父目录链接指向 /proc /sys /dev（跟随最终链接） */
	let rp = resolved_path(p);
	return rp != null && is_lexical_virtual(rp);
}

/*
 * 操作“条目本身”（删除链接、重命名链接、复制链接本身、tar 打包链接）时的判断：
 * 不跟随最终一级符号链接，但父目录中的链接必须解析——例如 /tmp/proc-link/file
 * 中 proc-link 指向 /proc，实际会进入只读虚拟文件系统。
 */
function resolved_parent_path(path) {
	let p = normalize_path(path);
	if (!p)
		return null;
	if (p == '/')
		return '/';

	let idx = rindex(p, '/');
	let parent = idx <= 0 ? '/' : substr(p, 0, idx);
	let base = substr(p, idx + 1);
	let prp = null;
	try { prp = realpath(parent); } catch (e) { prp = null; }
	if (type(prp) == 'string' && prp != '') {
		let joined = normalize_path(prp);
		return joined == '/' ? '/' + base : joined + '/' + base;
	}

	return p;
}

function is_virtual_entry(path) {
	let p = normalize_path(path);
	if (!p)
		return false;
	if (is_lexical_virtual(p))
		return true;

	let rp = resolved_parent_path(p);
	return rp != null && is_lexical_virtual(rp);
}

function is_hidden_name(name) {
	return type(name) == 'string' && substr(name, 0, 1) == '.';
}

/*
 * 虚拟 / 内存文件的识别
 *
 * 用户要求：对「有些虚拟的文件和文件夹」标明，包括内存映射的文件。
 *
 * 分两类（与界面上的徽标一一对应）：
 *   1. 内核虚拟文件系统（/proc、/sys、/dev 及其子挂载）：内容由内核在读取时实时生成，
 *      不对应磁盘上的块。对应徽标「虚拟」。这些目录本身也是只读的（VIRTUAL_ROOTS）。
 *      /dev 下还包含 char/block 设备节点（如 /dev/null），同样是虚拟设备。
 *   2. 内存文件系统（tmpfs / ramfs 挂载点）：数据只存在 RAM 里，重启即失。
 *      OpenWrt 上典型的是 /tmp 与 /run（/run 往往是指向 /tmp/run 的链接）。
 *      对应徽标「内存」。
 *
 * 判定方式：读 /proc/mounts，取每行的挂载点与 fstype。对每个条目看它自己
 * 或它的祖先挂载点属于哪类——这样 /tmp/foo、/proc/1234 里的条目也能标对。
 */
const MEMORY_FS_TYPES = {
	tmpfs: 1,
	ramfs: 1,
	devtmpfs: 1
};

const VIRTUAL_FS_TYPES = {
	proc: 1,
	sysfs: 1,
	devpts: 1,
	debugfs: 1,
	tracefs: 1,
	securityfs: 1,
	bpf: 1,
	pstore: 1,
	cgroup: 1,
	cgroup2: 1,
	configfs: 1,
	fusectl: 1,
	efivarfs: 1,
	hugetlbfs: 1,
	mqueue: 1,
	autofs: 1,
	rpc_pipefs: 1,
	nsfs: 1,
	fuse: 0
};

let mount_table_cache = null;

/* 解析 /proc/mounts 为 [{ mount, fstype }]，按挂载点长度降序（最深优先） */
function read_mount_table() {
	if (mount_table_cache != null)
		return mount_table_cache;

	let table = [];
	let raw = '';

	try {
		raw = readfile('/proc/mounts') ?? '';
	}
	catch (e) {
		raw = '';
	}

	for (let line in split(raw, '\n')) {
		if (line == '')
			continue;

		let cols = split(trim(line), /\s+/);
		if (length(cols) < 3)
			continue;

		let mount = cols[1];
		let fstype = cols[2];

		/* /proc/mounts 里空格被转义成 \040，这里还原 */
		mount = replace(mount, /\\040/g, ' ');
		push(table, { mount: normalize_path(mount), fstype: fstype });
	}

	table = sort(table, function(a, b) {
		if (length(a.mount) != length(b.mount))
			return length(a.mount) > length(b.mount) ? -1 : 1;
		return 0;
	});

	mount_table_cache = table;
	return table;
}

/*
 * 返回 { virtual: bool, memory: bool, fstype: string }
 * virtual = 内核虚拟文件系统（/proc /sys /dev 等）里的内容或设备节点
 * memory  = 存在内存里的文件系统（tmpfs/ramfs）上的内容
 */
function classify_virtual(path) {
	let result = { virtual: false, memory: false, fstype: '' };
	let p = normalize_path(path);
	if (!p)
		return result;

	/*
	 * 软链接要先解开再看它落在哪个文件系统上：
	 * /run 与 /var 都是指向 /tmp/... 的性能链接，直接看 /run 会看不到它的 tmpfs 底子。
	 */
	let resolved = p;
	try {
		let rp = realpath(p);
		if (type(rp) == 'string' && rp != '')
			resolved = normalize_path(rp);
	}
	catch (e) {
		resolved = p;
	}

	let is_kernel_virtual = is_virtual_path(p) || is_virtual_path(resolved);
	if (is_kernel_virtual)
		result.virtual = true;

	/* 找最深的、是 resolved 祖先（或自身）的挂载点 */
	for (let m in read_mount_table()) {
		if (!is_child_path(resolved, m.mount))
			continue;

		if (m.fstype in VIRTUAL_FS_TYPES) {
			result.virtual = true;
			result.fstype = m.fstype;
		}
		else if (m.fstype in MEMORY_FS_TYPES) {
			/* 内存文件系统标记；/dev 本身是 tmpfs，但它属于虚拟设备，下面统一以虚拟优先 */
			result.memory = true;
			result.fstype = m.fstype;
		}
		break;
	}

	/*
	 * /dev 在 OpenWrt 上是 tmpfs（没有 devtmpfs），按挂载类型会同时命中内存类。
	 * 用户要区分的是「内核虚拟设备」与「普通内存文件」，所以虚拟优先：
	 * 标了虚拟就不再标内存。
	 */
	if (result.virtual)
		result.memory = false;

	return result;
}


function parent_path(path) {
	let p = normalize_path(path);
	if (!p || p == '/')
		return '/';

	let idx = rindex(p, '/');
	return idx <= 0 ? '/' : substr(p, 0, idx);
}

function base_name(path) {
	let p = normalize_path(path);
	if (!p || p == '/')
		return '/';

	let idx = rindex(p, '/');
	return idx < 0 ? p : substr(p, idx + 1);
}

function get_ext(name) {
	let m = match(name, /\.([^.]+)$/);
	if (!m)
		return '';

	/*
	 * 纯数字后缀（lua5.1、perl5.40.0 这类版本号）不是文件类型，
	 * 当作无扩展名处理，避免类型列显示成「1 文件」「0 文件」。
	 */
	return match(m[1], /^[0-9]+$/) ? '' : lc(m[1]);
}

function mode_octal(mode) {
	if (type(mode) != 'int')
		return '---';

	/*
	 * 返回完整 4 位八进制（含 setuid/setgid/sticky）：
	 * 前端按 ls -l 风格显示 drwxrwxrwt / drwxr-sr-x / -rwxr-xr-x。
	 * 只取低 12 位（0o7777），文件类型位由前端据 is_link/special/type 判断。
	 */
	return sprintf('%04o', mode & 0o7777);
}

function format_size(bytes) {
	let value = +(bytes ?? 0);
	let units = [ 'B', 'KB', 'MB', 'GB', 'TB' ];
	let idx = 0;

	while (value >= 1024 && idx < length(units) - 1) {
		value /= 1024;
		idx++;
	}

	return idx == 0 ? sprintf('%d B', value) : sprintf('%.1f %s', value, units[idx]);
}

let passwd_cache = null;
let group_cache = null;

function load_id_map(path, index_no) {
	let fp;

	try {
		fp = readfile(path);
	}
	catch (e) {
		return {};
	}
	if (fp == null)
		return {};

	let map = {};

	for (let line in split(fp, '\n')) {
		if (!line)
			continue;

		let parts = split(line, ':');
		if (length(parts) < index_no + 1)
			continue;

		let id = +parts[index_no];
		if (type(id) == 'int' && map[id] == null)
			map[id] = parts[0];
	}

	return map;
}

function resolve_owner_name(uid) {
	if (uid == null)
		return '-';

	if (passwd_cache == null)
		passwd_cache = load_id_map('/etc/passwd', 2);

	return passwd_cache[uid] ?? `${uid}`;
}

function resolve_group_name(gid) {
	if (gid == null)
		return '-';

	if (group_cache == null)
		group_cache = load_id_map('/etc/group', 2);

	return group_cache[gid] ?? `${gid}`;
}

/* ============================ 条目描述 ============================ */

function classify_preview(entry) {
	if (entry.type == 'directory')
		return 'none';

	if (entry.is_link && entry.link_broken)
		return 'none';

	let ext = entry.ext;

	/* 与旧 Lua 版的扩展名映射保持一致（image_mime_map / text_ext_map / ...） */
	if (ext in { png: 1, jpg: 1, jpeg: 1, gif: 1, bmp: 1, webp: 1, svg: 1, ico: 1, avif: 1 })
		return 'image';

	if (ext in { txt: 1, log: 1, conf: 1, cfg: 1, ini: 1, json: 1, xml: 1, csv: 1,
	             lua: 1, sh: 1, md: 1, yaml: 1, yml: 1, html: 1, htm: 1, css: 1, js: 1 })
		return 'text';

	if (ext in { mp4: 1, webm: 1, ogg: 1, ogv: 1, mov: 1, m4v: 1, mkv: 1, avi: 1 })
		return 'video';

	if (ext == 'pdf')
		return 'pdf';

	if (ext in { ipk: 1, apk: 1 })
		return 'package';

	/* 旧版特例：/etc 下无扩展名的文件（如 banner、os-release）按文本打开 */
	if (ext == '' && is_child_path(entry.path, '/etc'))
		return 'text';

	return 'none';
}

/*
 * stat 跟随后失败时用 lstat 兜底，否则断链整条消失、用户看不到也删不掉。
 */
function describe_entry(dir, name) {
	let full = join_path(dir, name);
	let st = null;
	let lst = null;

	try {
		st = stat(full);
	}
	catch (e) {
		st = null;
	}

	try {
		lst = lstat(full);
	}
	catch (e) {
		lst = null;
	}

	let is_link = lst != null && lst.type == 'link';

	if (!st && is_link)
		st = lst;

	if (!st)
		return null;

	let link_broken = false;
	if (is_link) {
		let tst = null;
		try {
			tst = stat(full);
		}
		catch (e) {
			tst = null;
		}
		link_broken = (tst == null);
	}

	let is_dir = (st.type == 'directory');
	if (link_broken)
		is_dir = false;

	let link_target = null;
	if (is_link) {
		try {
			link_target = readlink(full) ?? '';
		}
		catch (e) {
			link_target = '';
		}
	}

	/*
	 * 设备节点等特殊文件：stat 的 type 不只是 file/directory/link，
	 * 还有 char（字符设备）、block（块设备）、fifo、socket。它们不是普通文件，
	 * 界面上要标出来，且不能当文本打开（读 /dev/null 会直接阻塞）。
	 */
	let special = '';
	if (st.type == 'char')
		special = 'char';
	else if (st.type == 'block')
		special = 'block';
	else if (st.type == 'fifo')
		special = 'fifo';
	else if (st.type == 'socket')
		special = 'socket';

	let virt = classify_virtual(full);

	let entry = {
		name,
		path: full,
		type: is_dir ? 'directory' : 'file',
		size: st.size ?? 0,
		mtime: st.mtime ?? 0,
		ext: get_ext(name),
		/* ls -l 对符号链接显示链接自身的权限（lrwxrwxrwx），用 lstat 的 mode */
		mode: mode_octal(is_link ? lst.mode : st.mode),
		owner: resolve_owner_name(st.uid),
		group: resolve_group_name(st.gid),
		uid: st.uid ?? 0,
		gid: st.gid ?? 0,
		is_link,
		link_target,
		link_broken,
		special,
		virtual: virt.virtual,
		memory: virt.memory,
		fstype: virt.fstype
	};

	entry.preview = (special != '' || virt.virtual) && !is_link ? 'none' : classify_preview(entry);
	return entry;
}

function stat_is_dir(path) {
	try {
		let st = stat(path);
		return st != null && st.type == 'directory';
	}
	catch (e) {
		return false;
	}
}

function remove_tree(path) {
	let st = null;

	try { st = lstat(path); } catch (e) { st = null; }
	if (st == null)
		return false;

	if (st.type != 'directory') {
		/* ucode fs.unlink 失败返回 null 而不是抛异常，必须看返回值 */
		let r = null;
		try { r = unlink(path); } catch (e) { r = null; }
		return r != null;
	}

	let names = null;
	try { names = lsdir(path); } catch (e) { names = null; }
	if (names == null)
		return false;

	for (let name in names) {
		if (!remove_tree(join_path(path, name)))
			return false;
	}

	let r = null;
	try { r = rmdir(path); } catch (e) { r = null; }
	return r != null;
}

function validate_name(name) {
	if (type(name) != 'string' || name == '')
		return 'Name is required';

	if (index(name, '/') >= 0 || index(name, '\x00') >= 0)
		return 'Invalid name';

	if (name == '.' || name == '..')
		return 'Invalid name';

	if (length(name) > 255)
		return 'Name too long';

	return null;
}

/* rpcd 的统一返回：{ code, message, data }，与旧 Lua 版外形一致 */
function ok(data) {
	return { code: 0, message: 'success', data: (data ?? {}) };
}

function fail(message) {
	return { code: 1, message };
}


/* shell 单引号转义：给 tar/unzip 之类命令拼接参数用 */
function shell_quote(s) {
	return "'" + replace(`${s}`, /'/g, "'\\''") + "'";
}

/*
 * 列出归档成员名（tar -tzf / unzip -Z1）；失败返回 null。
 * 用于解压前检查是否会覆盖目标目录里已有的同名文件。
 */
function list_archive_members(path) {
	let cmd = '';
	if (match(path, /\.(tar\.gz|tgz)$/i))
		cmd = 'tar -tzf ' + shell_quote(path) + ' 2>/dev/null';
	else if (match(path, /\.zip$/i))
		cmd = 'unzip -Z1 ' + shell_quote(path) + ' 2>/dev/null';
	else
		return null;

	let fp = null;
	try { fp = popen(cmd); } catch (e) { fp = null; }
	if (fp == null)
		return null;

	let names = [];
	let line;
	let guard = 0;
	while ((line = fp.read('line')) != null && guard < 200000) {
		let name = trim(line);
		if (name != '')
			push(names, name);
		guard++;
	}
	fp.close();
	return names;
}

/*
 * 归档成员名 → 目标目录内的相对路径：去掉开头的 '/'、跳过 '.'，'..' 回退一级。
 * 与 tar/unzip 的路径清理结果对齐（绝对路径被剥离开头 /，'../' 被跳过），
 * 用于判断成员是否会落到目标目录里已存在的文件上。
 */
function archive_member_rel(name) {
	let stack = [];
	for (let seg in split(name, '/')) {
		if (seg == '' || seg == '.')
			continue;
		if (seg == '..') {
			if (length(stack) > 0)
				pop(stack);
			continue;
		}
		push(stack, seg);
	}
	return join('/', stack);
}

/* 读取脚本首行（用于 shebang 判定），最多 256 字节 */
function script_first_line(path) {
	let fp = null;
	try { fp = open(path, 'r'); } catch (e) { fp = null; }
	if (fp == null)
		return '';
	let chunk = '';
	try { chunk = fp.read(256) ?? ''; } catch (e) { chunk = ''; }
	try { fp.close(); } catch (e) {}
	let nl = index(chunk, '\n');
	if (nl >= 0)
		chunk = substr(chunk, 0, nl);
	return trim(chunk);
}

/* 在候选路径里找第一个存在且可执行的常规文件（解释器） */
function find_executable(cands) {
	for (let c in cands) {
		let st = null;
		try { st = stat(c); } catch (e) { st = null; }
		if (st != null && st.type == 'file' && (st.mode & 0o111) != 0)
			return c;
	}
	return null;
}

/*
 * 构造脚本执行命令（不含 timeout 与输出重定向）。
 * 只接受脚本：首行 shebang（如 #!/bin/sh、#!/usr/bin/env lua）或脚本扩展名。
 * shebang 行按空格拆成解释器路径 + 可选参数（兼容 #!/bin/sh /etc/rc.common），
 * 全部 shell_quote 后执行；非脚本返回 error 码，由调用方翻译成中文提示。
 */
function script_run_command(path, ext) {
	let first = script_first_line(path);
	if (substr(first, 0, 2) == '#!') {
		let line = trim(substr(first, 2));
		if (line == '')
			return { error: 'Unsupported script type' };
		let toks = split(line, /\s+/);
		let bin = toks[0];
		if (bin == '')
			return { error: 'Unsupported script type' };
		let st = null;
		try { st = stat(bin); } catch (e) { st = null; }
		if (st == null || st.type != 'file' || (st.mode & 0o111) == 0)
			return { error: 'Script interpreter not found' };
		let cmd = shell_quote(bin);
		for (let i = 1; i < length(toks); i++)
			cmd += ' ' + shell_quote(toks[i]);
		return { cmd: cmd + ' ' + shell_quote(path) };
	}

	let interp = null;
	if (ext in { sh: 1, ash: 1, bash: 1, zsh: 1 })
		interp = find_executable([ '/bin/sh' ]);
	else if (ext == 'lua')
		interp = find_executable([ '/usr/bin/lua', '/usr/bin/lua5.1' ]);
	else if (ext == 'py')
		interp = find_executable([ '/usr/bin/python3', '/usr/bin/python' ]);
	else if (ext == 'pl')
		interp = find_executable([ '/usr/bin/perl' ]);
	else if (ext == 'rb')
		interp = find_executable([ '/usr/bin/ruby' ]);
	else if (ext == 'js')
		interp = find_executable([ '/usr/bin/node' ]);
	else if (ext == 'uc')
		interp = find_executable([ '/usr/bin/ucode' ]);
	else
		return { error: 'Unsupported script type' };
	if (interp == null)
		return { error: 'Script interpreter not found' };
	return { cmd: shell_quote(interp) + ' ' + shell_quote(path) };
}

/*
 * 递归复制（不跟随符号链接）：链复制成链，普通文件保留权限，目录保留权限。
 * dst 必须是尚不存在的新路径（copy_move 入口已检查），任意一步失败返回 false。
 * ucode fs 的 writefile/symlink/mkdir/chmod 失败都返回 null，不抛异常，逐个检查返回值。
 */
function copy_tree(src, dst) {
	let st = null;
	try { st = lstat(src); } catch (e) { st = null; }
	if (st == null)
		return false;

	if (st.type == 'link') {
		let target = null;
		try { target = readlink(src); } catch (e) { target = null; }
		if (target == null)
			return false;
		let r = null;
		try { r = symlink(target, dst); } catch (e) { r = null; }
		return r != null;
	}

	if (st.type != 'directory') {
		/* 只复制普通文件；char/block/fifo/socket 等特殊节点不复制 */
		if (st.type != 'file')
			return false;
		/*
		 * 分块复制（64KB/块）：之前用 readfile(src) 把整个文件一次读进内存，
		 * 复制几百 MB 的文件/镜像会占满路由器内存。改用 open + 循环 read/write。
		 */
		let fp = null;
		let out = null;
		let ok_copy = true;
		try {
			fp = open(src, 'r');
			out = open(dst, 'w');
			if (fp == null || out == null) {
				ok_copy = false;
			}
			else {
				let chunk;
				while ((chunk = fp.read(65536)) != null && length(chunk) > 0) {
					let wrote = null;
					try { wrote = out.write(chunk); } catch (e) { wrote = null; }
					if (wrote == null) {
						ok_copy = false;
						break;
					}
				}
			}
		}
		catch (e) {
			ok_copy = false;
		}
		if (fp != null) {
			try { fp.close(); } catch (e) {}
		}
		if (out != null) {
			try { out.close(); } catch (e) {}
		}
		if (!ok_copy) {
			try { unlink(dst); } catch (e) {}
			return false;
		}
		let cr = null;
		try { cr = chmod(dst, st.mode & 0o7777); } catch (e) { cr = null; }
		return cr != null;
	}

	let mr = null;
	try { mr = mkdir(dst, st.mode & 0o7777); } catch (e) { mr = null; }
	if (mr == null)
		return false;
	/* umask 会削掉组/其他权限，显式 chmod 还原原始 mode */
	let cr = null;
	try { cr = chmod(dst, st.mode & 0o7777); } catch (e) { cr = null; }
	if (cr == null)
		return false;

	let names = null;
	try { names = lsdir(src); } catch (e) { names = null; }
	if (names == null)
		return false;

	for (let name in names) {
		if (!copy_tree(join_path(src, name), join_path(dst, name)))
			return false;
	}
	return true;
}

/* ============================ 软件包安装任务 ============================ */

const PKG_STATE_FILE = '/tmp/fm_pkg_state.json';
const PKG_LOG_FILE = '/tmp/fm_pkg_install.log';
const PKG_EXIT_FILE = '/tmp/fm_pkg_exit';
const PKG_EXIT_TMP = '/tmp/fm_pkg_exit.tmp';
const PKG_LOG_LIMIT = 131072;

/* 同一 rpcd 进程内的任务序号，配合 time() 保证 task_id 唯一 */
let pkg_seq = 0;

/* 包名：取文件名去掉 .apk 后缀；真实包名以 apk 安装时解析为准 */
function pkg_name_from_path(path) {
	let base = base_name(path);
	return replace(base, /\.apk$/i, '');
}

function pkg_read_state() {
	let raw = null;
	try { raw = readfile(PKG_STATE_FILE); } catch (e) { raw = null; }
	if (raw == null || raw == '')
		return null;
	try {
		let st = json(raw);
		return type(st) == 'object' ? st : null;
	}
	catch (e) { return null; }
}

function pkg_write_state(state) {
	let tmp = PKG_STATE_FILE + '.tmp';
	let wr = null;
	try { wr = writefile(tmp, sprintf('%J', state)); } catch (e) { wr = null; }
	if (wr == null)
		return false;
	let rn = null;
	try { rn = rename(tmp, PKG_STATE_FILE); } catch (e) { rn = null; }
	return rn != null;
}

/* 后台任务结束时读取退出码并把状态落盘（失败/成功/异常结束） */
function pkg_finalize_state(state) {
	if (state == null || state.done)
		return;
	let raw = null;
	try { raw = readfile(PKG_EXIT_FILE); } catch (e) { raw = null; }
	if (raw == null || trim(raw) == '') {
		/*
		 * 退出码文件还没出现：可能任务仍在运行，也可能 apk 进程被杀（OOM 等）导致
		 * 退出码永远不落盘。用 pgrep 检查 apk 进程是否还在：不在就按异常结束处理；
		 * 若任务已超过 15 分钟仍未结束，同样按异常结束处理，避免状态永远卡在 running。
		 */
		let started = int(state.started_at ?? 0);
		/*
		 * 方括号模式 "[a]pk add"：pgrep -f 会匹配完整命令行，直接写 "apk add" 时
		 * system() 拉起的 `/bin/sh -c pgrep -f "apk add" ...` 自身命令行也含该字样，
		 * 导致恒返回 0、alive 永远为 true，进程被杀后状态仍永远卡在 running。
		 * 字符类写法下 shell 命令行是 "[a]pk add"，不匹配自身，但能匹配真正的 apk add。
		 */
		let rc_probe = system('pgrep -f "[a]pk add" >/dev/null 2>&1');
		let alive = (rc_probe == 0);
		/*
		 * 启动瞬间的宽限期：任务刚发起、后台子进程可能尚未 exec 出 apk 进程，
		 * pgrep 会暂时看不到它。开始 5 秒内不因「看不到进程」判失败，避免误报；
		 * 超过 5 秒仍看不到进程，或任务超过 15 分钟仍未结束，按异常结束处理。
		 */
		let age = started > 0 ? time() - started : 0;
		if ((!alive && age > 5) || age > 900) {
			state.state = 'failed';
			state.done = true;
			state.success = false;
			state.message = 'Install task ended unexpectedly';
			state.exit_code = -1;
			state.finished_at = time();
			pkg_write_state(state);
		}
		return;
	}
	let code = int(trim(raw));
	let okk = (code == 0);
	state.exit_code = code;
	state.done = true;
	state.success = okk;
	state.state = okk ? 'success' : 'failed';
	state.message = okk ? 'Package installed successfully' : 'Package installation failed';
	state.finished_at = time();
	pkg_write_state(state);
}

/* 读取日志尾部（最多 PKG_LOG_LIMIT 字节） */
function pkg_read_log() {
	let raw = null;
	try { raw = readfile(PKG_LOG_FILE); } catch (e) { raw = null; }
	if (raw == null)
		return '';
	if (length(raw) > PKG_LOG_LIMIT)
		raw = substr(raw, length(raw) - PKG_LOG_LIMIT);
	return raw;
}

/* 返回给前端的任务快照 */
function pkg_response(state) {
	return {
		task_id: state.task_id,
		state: state.state,
		done: state.done == true,
		success: state.success == true,
		message: state.message ?? '',
		exit_code: state.exit_code,
		path: state.path ?? '',
		package_name: state.package_name ?? '',
		started_at: state.started_at,
		finished_at: state.finished_at,
		log: pkg_read_log()
	};
}

/* ============================ 方法实现 ============================ */

const methods = {
	list: {
		args: { path: '', },
		call: function(req) {
			let path = normalize_path(req.args?.path ?? '/');

			if (!path)
				return fail('Invalid path');

			if (!stat_is_dir(path))
				return fail('Path is not a directory');

			let names = [];

			try {
				names = lsdir(path) ?? [];
			}
			catch (e) {
				return fail('Read directory failed');
			}

			let items = [];
			let truncated = false;

			for (let name in names) {
				if (PREFERENCES.show_hidden_files != 1 && is_hidden_name(name))
					continue;

				let entry = describe_entry(path, name);
				if (entry == null)
					continue;

				push(items, entry);
			}

			items = sort(items, (a, b) => {
				if (a.type != b.type)
					return a.type == 'directory' ? -1 : 1;

				return lc(a.name) < lc(b.name) ? -1 : (lc(a.name) > lc(b.name) ? 1 : 0);
			});

			return ok({ path, parent: parent_path(path), items, truncated, total: length(items) });
		}
	},

	preferences: {
		args: {},
		call: function(req) {
			return ok({
				view_mode: PREFERENCES.view_mode,
				allow_system_operations: PREFERENCES.allow_system_operations,
				show_hidden_files: PREFERENCES.show_hidden_files,
				home_dir: PREFERENCES.home_dir,
				enable_thumbnails: PREFERENCES.enable_thumbnails,
				web_server: 'uhttpd',
				nginx_running: false,
				fcm: 0
			});
		}
	},

	navigation: {
		args: {},
		call: function(req) {
			return ok({
				home_dir: PREFERENCES.home_dir,
				folders: [],
				drives: [ { name: 'System Disk', path: '/', type: 'drive' } ]
			});
		}
	},

	read_text: {
		args: { path: '' },
		call: function(req) {
			let path = normalize_path(req.args?.path);

			if (!path)
				return fail('Invalid path');

			let st = null;
			try {
				st = stat(path);
			}
			catch (e) {
				return fail('File not found');
			}

			if (st == null || st.type != 'file')
				return fail('Not a regular file');

			/*
			 * 虚拟文件系统（/proc /sys /dev）里的文件是内核实时生成的，可以只读查看，
			 * 但绝不能写入——写入保护由 save_text 等写操作各自判断。
			 * 这里用 `timeout 2 head -c N` 子进程读，防止 /proc/kmsg 之类会阻塞的文件
			 * 把 rpcd 卡死（实测直接 open 读 /proc/kmsg 会让整个 filemgmt 对象超时）。
			 * 注意：popen 走 shell，路径用 shell_quote 转义。
			 */
			if (is_virtual_path(path)) {
				let limit = st.size ?? 0;
				/*
				 * 虚拟文件 st.size 常为 0（/proc/*），不能据此判断内容长度。
				 * 未知大小时按 64KB 上限读取，并多读 1 字节判断是否真的被截断：
				 * 之前固定 head -c 4096 却返回 truncated:false，/proc/kallsyms 这类
				 * 超过 4KB 的文件被静默截断，界面不显示「内容已截断」。
				 */
				if (limit <= 0)
					limit = 65536;
				if (limit > MAX_TEXT_BYTES)
					limit = MAX_TEXT_BYTES;

				let raw = '';
				let fp = popen('timeout 2 head -c ' + (limit + 1) + ' ' + shell_quote(path) + ' 2>/dev/null');
				if (fp == null)
					return fail('Read file failed');
				let line;
				/*
				 * 只按字节上限判断截断。之前还有一个 20000 行的读循环上限，
				 * 但 head -c limit+1 已在字节上限处多读 1 字节并停止，循环最多
				 * limit+1 次；再加行数上限会让「行数超 20000 但总字节未超 limit」
				 * 的虚拟文件被误报截断（guarded），且 raw 尚未裁到 limit。
				 */
				while ((line = fp.read('line')) != null) {
					raw += line;
					if (length(raw) > limit)
						break;
				}
				fp.close();

				let truncated = length(raw) > limit;
				if (length(raw) > limit)
					raw = substr(raw, 0, limit);

				return ok({
					path,
					content: raw,
					size: st.size ?? 0,
					truncated,
					binary: index(raw, '\x00') >= 0,
					mtime: st.mtime ?? 0,
					virtual: true
				});
			}

			let content = '';
			let truncated = false;

			try {
				/*
				 * 只读前 MAX_TEXT_BYTES 字节：之前先 readfile 整个文件再 substr，
				 * 大文件（几百 MB 的日志/镜像）会一次占满路由器内存。
				 */
				if ((st.size ?? 0) > MAX_TEXT_BYTES) {
					let fp = open(path, 'r');
					if (fp == null)
						return fail('Read file failed');
					let rd = null;
					try { rd = fp.read(MAX_TEXT_BYTES); } catch (e) { rd = null; }
					try { fp.close(); } catch (e) {}
					if (rd == null)
						return fail('Read file failed');
					content = rd;
					truncated = true;
				}
				else {
					content = readfile(path) ?? '';
				}
			}
			catch (e) {
				return fail('Read file failed');
			}

			return ok({
				path,
				content,
				size: st.size ?? 0,
				truncated,
				binary: index(content, '\x00') >= 0,
				mtime: st.mtime ?? 0
			});
		}
	},

	/*
	 * 执行脚本：只接受常规的脚本文件（shebang 或脚本扩展名），以 root 身份运行，
	 * 15 秒超时、输出最多采集 64KB（超出截断并标记 truncated）。stdout+stderr 合并，
	 * 退出码由 popen close() 返回（timeout 超时为 124）。
	 */
	execute_script: {
		args: { path: '' },
		call: function(req) {
			let path = normalize_path(req.args?.path);
			if (!path)
				return fail('Invalid path');
			if (is_virtual_path(path) || is_virtual_entry(path))
				return fail('Only virtual filesystems are read-only');
			let st = null;
			try { st = stat(path); } catch (e) { st = null; }
			if (st == null || st.type != 'file')
				return fail('Not a regular file');

			let ext = get_ext(base_name(path));
			let spec = script_run_command(path, ext);
			if (spec.error)
				return fail(spec.error);

			let fp = null;
			try { fp = popen('timeout ' + SCRIPT_TIMEOUT + ' ' + spec.cmd + ' 2>&1'); } catch (e) { fp = null; }
			if (fp == null)
				return fail('Execute failed');

			let output = '';
			let truncated = false;
			let line;
			while ((line = fp.read('line')) != null) {
				if (length(output) + length(line) > SCRIPT_OUTPUT_LIMIT) {
					let remain = SCRIPT_OUTPUT_LIMIT - length(output);
					if (remain > 0)
						output += substr(line, 0, remain);
					truncated = true;
					break;
				}
				output += line;
			}
			let code = null;
			try { code = fp.close(); } catch (e) { code = null; }

			return ok({
				path,
				output,
				truncated,
				exit_code: code,
				timeout: code == 124
			});
		}
	},

	save_text: {
		args: { path: '', content: '' },
		call: function(req) {
			let path = normalize_path(req.args?.path);

			if (!path)
				return fail('Invalid path');

			/* 先按字面路径（父目录解析后）判断；若路径本身是符号链接，下面再按真实目标判断 */
			if (is_virtual_entry(path))
				return fail('Only virtual filesystems are read-only');

			let content = `${req.args?.content ?? ''}`;

			/*
			 * 若是符号链接，写到链接指向的真实文件，不能用 rename 覆盖链接本身。
			 * 真实文件不存在（断链）时拒绝，避免把链接替换成普通文件。
			 */
			let target = path;
			let lst = null;
			try { lst = lstat(path); } catch (e) { lst = null; }
			if (lst != null && lst.type == 'link') {
				let rp = null;
				try { rp = realpath(path); } catch (e) { rp = null; }
				if (type(rp) != 'string' || rp == '')
					return fail('File not found');
				target = normalize_path(rp);
				if (is_virtual_path(target))
					return fail('Only virtual filesystems are read-only');
			}

			/* 文件已存在时按其原权限写临时文件再改名，不能丢失可执行位/特殊位 */
			let st = null;
			try { st = stat(target); } catch (e) { st = null; }
			if (st != null && st.type != 'file')
				return fail('Not a regular file');
			let mode = (st != null) ? (st.mode & 0o7777) : 0o644;
			/*
			 * 临时文件是 rpcd 进程（root）新建的，rename 会替换掉原 inode，
			 * 原文件的属主/属组会一并变成 root。改写已有文件时恢复原 uid/gid。
			 */
			let old_uid = (st != null) ? st.uid : null;
			let old_gid = (st != null) ? st.gid : null;
			let need_chown = old_uid != null && old_gid != null && (old_uid != 0 || old_gid != 0);

			let tmp = `${target}.fm-tmp-${time()}`;
			let wr = null;
			try { wr = writefile(tmp, content); } catch (e) { wr = null; }
			if (wr == null) {
				try { unlink(tmp); } catch (e2) {}
				return fail('Write file failed');
			}
			/*
			 * chown 必须放在 chmod 之前：chown(2) 会清除 setuid/setgid 位，
			 * 先 chmod 再 chown 会把原文件的 4755/6755 保存成 0755（r45 实测回归）。
			 * 原属主/属组是 root 时临时文件本就是 root，无需 chown；
			 * 若文件系统不支持属主修改（FUSE/NTFS 等），失败也不阻断保存。
			 */
			if (need_chown) {
				try { chown(tmp, old_uid, old_gid); } catch (e) {}
			}
			let cr = null;
			try { cr = chmod(tmp, mode); } catch (e) { cr = null; }
			if (cr == null) {
				try { unlink(tmp); } catch (e2) {}
				return fail('Write file failed');
			}
			let rn = null;
			try { rn = rename(tmp, target); } catch (e) { rn = null; }
			if (rn == null) {
				try { unlink(tmp); } catch (e2) {}
				return fail('Write file failed');
			}

			return ok({ path, size: length(content) });
		}
	},

	read_binary: {
		args: { path: '', offset: 0 },
		call: function(req) {
			let path = normalize_path(req.args?.path);

			if (!path)
				return fail('Invalid path');

			/*
			 * 虚拟文件系统不能按字节读：/proc/kmsg、/proc/sysrq-trigger 这类文件
			 * 一 open 就会阻塞内核调用，整个 rpcd 会卡死（实测 ubus 请求全部超时）。
			 * 文本查看走 read_text（带 timeout 子进程保护）。
			 */
			if (is_virtual_path(path))
				return fail('Only virtual filesystems are read-only');

			let offset = int(req.args?.offset ?? 0);
			if (offset < 0)
				offset = 0;

			let st = null;
			try {
				st = stat(path);
			}
			catch (e) {
				return fail('File not found');
			}

			if (st == null || st.type != 'file')
				return fail('Not a regular file');

			let fp = null;
			let chunk = '';

			try {
				fp = open(path, 'r');
				fp.seek(offset);
				chunk = fp.read(MAX_BINARY_CHUNK) ?? '';
			}
			catch (e) {
				if (fp)
					fp.close();
				return fail('Read file failed');
			}

			if (fp)
				fp.close();

			let hex = '';
			for (let i = 0; i < length(chunk); i++)
				hex += sprintf('%02x', ord(substr(chunk, i, 1)));

			return ok({ path, offset, size: st.size ?? 0, bytes: length(chunk), hex });
		}
	},

	create_directory: {
		args: { target_dir: '', name: '' },
		call: function(req) {
			let dir = normalize_path(req.args?.target_dir);

			if (!dir)
				return fail('Invalid path');

			if (is_virtual_path(dir))
				return fail('Only virtual filesystems are read-only');

			let err = validate_name(req.args?.name);
			if (err)
				return fail(err);

			if (!stat_is_dir(dir))
				return fail('Target is not a directory');

			let target = join_path(dir, req.args.name);

			if (is_virtual_path(target))
				return fail('Only virtual filesystems are read-only');

			let exist = null;
			try { exist = lstat(target); } catch (e) { exist = null; }
			if (exist != null)
				return fail('Already exists');

			let made = null;
			try { made = mkdir(target, 0o755); } catch (e) { made = null; }
			if (made == null)
				return fail('Create directory failed');
			/* rpcd 进程 umask 是 077，mkdir 的 0755 会被削成 0700；显式 chmod 还原 */
			let cr = null;
			try { cr = chmod(target, 0o755); } catch (e) { cr = null; }
			if (cr == null)
				return fail('Create directory failed');

			return ok({ path: target });
		}
	},

	create_file: {
		args: { target_dir: '', name: '' },
		call: function(req) {
			let dir = normalize_path(req.args?.target_dir);

			if (!dir)
				return fail('Invalid path');

			if (is_virtual_path(dir))
				return fail('Only virtual filesystems are read-only');

			let err = validate_name(req.args?.name);
			if (err)
				return fail(err);

			if (!stat_is_dir(dir))
				return fail('Target is not a directory');

			let target = join_path(dir, req.args.name);

			if (is_virtual_path(target))
				return fail('Only virtual filesystems are read-only');

			let exist = null;
			try { exist = lstat(target); } catch (e) { exist = null; }
			if (exist != null)
				return fail('Already exists');

			let wr = null;
			try { wr = writefile(target, ''); } catch (e) { wr = null; }
			if (wr == null)
				return fail('Create file failed');
			let cr = null;
			try { cr = chmod(target, 0o644); } catch (e) { cr = null; }
			if (cr == null)
				return fail('Create file failed');

			return ok({ path: target });
		}
	},

	rename: {
		args: { path: '', name: '' },
		call: function(req) {
			let path = normalize_path(req.args?.path);

			if (!path)
				return fail('Invalid path');

			/* rename 作用于条目本身（不跟随最后一级符号链接），只检查父目录真实落点 */
			if (is_virtual_entry(path))
				return fail('Only virtual filesystems are read-only');

			let err = validate_name(req.args?.name);
			if (err)
				return fail(err);

			let target = join_path(parent_path(path), req.args.name);

			if (is_virtual_entry(target))
				return fail('Only virtual filesystems are read-only');

			let src_st = null;
			try { src_st = lstat(path); } catch (e) { src_st = null; }
			if (src_st == null)
				return fail('Rename failed');

			if (target == path)
				return ok({ path: target });

			/* 目标已存在时拒绝，避免静默覆盖另一个文件/目录 */
			let dst_st = null;
			try { dst_st = lstat(target); } catch (e) { dst_st = null; }
			if (dst_st != null)
				return fail('Target already exists');

			let rn = null;
			try { rn = rename(path, target); } catch (e) { rn = null; }
			if (rn == null)
				return fail('Rename failed');

			return ok({ path: target });
		}
	},

	delete: {
		args: { path: '' },
		call: function(req) {
			let path = normalize_path(req.args?.path);

			if (!path)
				return fail('Invalid path');

			if (path == '/')
				return fail('Refusing to delete root');

			if (is_virtual_entry(path))
				return fail('Only virtual filesystems are read-only');

			if (!remove_tree(path))
				return fail('Delete failed');

			return ok({ path });
		}
	},

	batch_delete: {
		args: { paths: [] },
		call: function(req) {
			let paths = req.args?.paths ?? [];
			let failed = [];
			let deleted = 0;

			for (let p in paths) {
				let path = normalize_path(p);

				if (!path) {
					push(failed, { path: `${p}`, reason: 'Invalid path' });
					continue;
				}

				if (path == '/' || is_virtual_entry(path)) {
					push(failed, { path, reason: 'Not allowed' });
					continue;
				}

				if (!remove_tree(path))
					push(failed, { path, reason: 'Delete failed' });
				else
					deleted++;
			}

			if (length(failed))
				return { code: 1, message: 'Some items failed', data: { failed } };

			return ok({ deleted });
		}
	},

	chmod: {
		args: { path: '', mode: '' },
		call: function(req) {
			let path = normalize_path(req.args?.path);

			if (!path)
				return fail('Invalid path');

			/*
			 * chmod 跟随链接作用于目标；但指向只读虚拟文件系统的链接不能被 chmod，
			 * 而链接本身的权限由内核固定 lrwxrwxrwx，也不应允许改——两种都按目标判断。
			 */
			if (is_virtual_path(path))
				return fail('Only virtual filesystems are read-only');

			let mode_str = `${req.args?.mode ?? ''}`;

			if (!match(mode_str, /^[0-7]{3,4}$/))
				return fail('Invalid permissions');

			let mode_num = +sprintf('%d', `0o${mode_str}`);

			/* 不允许修改符号链接本身（Linux 上 chmod 链接会作用到目标，易被误用） */
			let lst = null;
			try { lst = lstat(path); } catch (e) { lst = null; }
			if (lst == null)
				return fail('Change permissions failed');
			if (lst.type == 'link')
				return fail('Cannot change permissions of a symbolic link');

			let cr = null;
			try { cr = chmod(path, mode_num); } catch (e) { cr = null; }
			if (cr == null)
				return fail('Change permissions failed');

			return ok({ path, mode: mode_str });
		}
	},

	/*
	 * 读文件块：下载与视频流的分块读取（offset + length）。
	 * 返回 base64，避免 JSON 里放二进制。调用方按 128K 分块拉取；最后一行的数据量可能更少。
	 */
	read_chunk: {
		args: { path: '', offset: 0, length: 131072 },
		call: function(req) {
			let path = normalize_path(req.args?.path);
			if (!path)
				return fail('Invalid path');

			/* 虚拟文件不能按块读（/proc/kmsg 等会阻塞整个 rpcd），只允许 read_text 带超时查看 */
			if (is_virtual_path(path))
				return fail('Only virtual filesystems are read-only');

			let st = null;
			try { st = stat(path); } catch (e) { return fail('File not found'); }
			if (st == null || st.type != 'file')
				return fail('Not a regular file');

			let offset = int(req.args?.offset ?? 0);
			let want = int(req.args?.length ?? 131072);
			if (offset < 0) offset = 0;
			/* 少于 1 字节没有意义；超过上限按上限截断；0 不能变成上限（会一次拉 256K） */
			if (want <= 0)
				want = 1;
			if (want > 262144)
				want = 262144;

			let fp = null;
			let data = '';
			try {
				fp = open(path, 'r');
				fp.seek(offset);
				data = fp.read(want) ?? '';
			}
			catch (e) {
				if (fp) fp.close();
				return fail('Read failed');
			}
			if (fp) fp.close();

			return ok({ path, offset, size: st.size ?? 0, bytes: length(data), data: b64enc(data) });
		}
	},

	/*
	 * 写文件块（上传）：append=false 覆盖、true 追加。
	 * 上传时前端按块调用；base64 传输避免 JSON 放二进制。
	 */
	write_chunk: {
		args: { path: '', data: '', append: false },
		call: function(req) {
			let path = normalize_path(req.args?.path);
			if (!path)
				return fail('Invalid path');
			if (is_virtual_path(path))
				return fail('Only virtual filesystems are read-only');

			let raw = '';
			try { raw = b64dec(req.args?.data ?? ''); }
			catch (e) { return fail('Invalid data'); }

			let exist = null;
			try { exist = lstat(path); } catch (e) { exist = null; }
			/* 不允许穿过符号链接写（否则 rename/追加会替换链接或写到链接外） */
			if (exist != null && exist.type == 'link')
				return fail('Not a regular file');

			if (raw == '' && exist == null) {
				/* 空文件上传：必须真正创建文件；writefile 空串是合法写入，返回 0 非 null */
				let wr = null;
				try { wr = writefile(path, ''); } catch (e) { wr = null; }
				if (wr == null)
					return fail('Write failed');
				try { chmod(path, 0o644); } catch (e) {}
			}
			else if (req.args?.append === true) {
				/* 追加用 O_APPEND|O_CREAT，避免整文件读回重写的 O(n^2)，也保留原权限 */
				let fp = null;
				try { fp = open(path, 'a'); } catch (e) { fp = null; }
				if (fp == null)
					return fail('Write failed');
				let wrote = null;
				try { wrote = fp.write(raw); } catch (e) { wrote = null; }
				try { fp.close(); } catch (e) {}
				if (raw != '' && wrote == null)
					return fail('Write failed');
				/* 新建的空文件或首次通过追加创建的，按新建文件默认 0644 */
				if (exist == null) {
					try { chmod(path, 0o644); } catch (e) {}
				}
			}
			else {
				let wr = null;
				try { wr = writefile(path, raw); } catch (e) { wr = null; }
				if (wr == null)
					return fail('Write failed');
				if (exist == null)
					try { chmod(path, 0o644); } catch (e) {}
			}

			let st = null;
			try { st = stat(path); } catch (e) { st = null; }
			if (st == null)
				return fail('Write failed');
			return ok({ path, size: st?.size ?? 0 });
		}
	},

	/* 复制/移动单个文件或整个目录（递归） */
	copy_move: {
		args: { src: '', dest: '', move: false },
		call: function(req) {
			let src = normalize_path(req.args?.src);
			let dst = normalize_path(req.args?.dest);
			if (!src || !dst)
				return fail('Invalid path');
			/*
			 * 源按条目本身判断：复制/移动符号链接不跟随（链接指向 /proc 也只复制链接本身）；
			 * 目标会真实写入，按最终落点判断，防止通过符号链接写进只读虚拟文件系统。
			 */
			if (is_virtual_entry(src) || is_virtual_path(dst))
				return fail('Only virtual filesystems are read-only');
			/*
			 * 目录不能复制进自己内部；符号链接（指向目录的链接）本身可以作为 src 复制，
			 * 由 copy_tree 按链接本身处理，不会递归。
			 * 除了字面路径，还要按 resolved_path 的真实落点比较：目标父目录可能是
			 * 指向源目录的符号链接（如 link → a，复制 a 到 link/a 实为 a/a），
			 * 只比字面路径会绕过检查，copy_tree 递归时把新建目录又当成源子项无限嵌套。
			 */
			let src_st = null;
			try { src_st = lstat(src); } catch (e) { src_st = null; }
			if (src_st == null)
				return fail(req.args?.move ? 'Move failed' : 'Copy failed');
			let src_real = resolved_path(src);
			let dst_real = resolved_path(dst);
			let into_self = (dst == src || (src_st.type == 'directory' && is_child_path(dst, src)));
			if (dst_real != null && src_real != null) {
				if (dst_real == src_real || (src_st.type == 'directory' && is_child_path(dst_real, src_real)))
					into_self = true;
			}
			if (into_self)
				return fail('Cannot copy into itself');

			/* 目标已存在时拒绝，避免静默覆盖（之前 writefile 会直接覆盖无提示） */
			let dst_st = null;
			try { dst_st = lstat(dst); } catch (e) { dst_st = null; }
			if (dst_st != null)
				return fail('Target already exists');

			let move = req.args?.move === true;

			/* 同文件系统移动直接 rename（保留权限/属主/时间且瞬间完成）；EXDEV 等失败再回退复制 */
			if (move) {
				let rn = null;
				try { rn = rename(src, dst); } catch (e) { rn = null; }
				if (rn != null)
					return ok({ src, dest: dst });

				/* rename 失败可能因为跨文件系统；再尝试复制+删除 */
			}

			if (!copy_tree(src, dst)) {
				if (move) {
					/* 复制到一半失败：尽力清掉不完整的目标，源保留 */
					try { remove_tree(dst); } catch (e) {}
				}
				return fail(move ? 'Move failed' : 'Copy failed');
			}
			if (move) {
				if (!remove_tree(src))
					return fail('Move failed');
			}
			return ok({ src, dest: dst });
		}
	},

	/* 压缩文件/目录为 tar.gz */
	archive: {
		args: { paths: [], dest: '' },
		call: function(req) {
			let paths = req.args?.paths ?? [];
			let dest = normalize_path(req.args?.dest);
			if (!dest)
				return fail('Invalid destination');
			if (is_virtual_path(dest))
				return fail('Only virtual filesystems are read-only');
			if (!length(paths))
				return fail('Nothing selected');
			/* 目标已存在时拒绝，避免 tar 静默覆盖已有文件（与 create/rename/copy 一致） */
			let dst_exist = null;
			try { dst_exist = lstat(dest); } catch (e) { dst_exist = null; }
			if (dst_exist != null)
				return fail('Target already exists');

			/*
			 * 打包时用「公共父目录 + 相对路径」，而不是把绝对路径直接交给 tar：
			 * 绝对路径会被 tar 去掉开头 / 后存成 tmp/audit/...，解压到当前目录时
			 * 多出一整串 tmp/audit 层级。BusyBox tar 的 -C 是全局的（不能多次切换），
			 * 所以先求所有源的公共父目录，再用一次 -C 加各自相对路径。
			 */
			/* 目标真实落点：dest 的父目录可能是指向源目录的符号链接，字面路径看不出来 */
			let dest_real = resolved_path(dest);
			let dirs = [];
			let srcs = [];
			for (let p in paths) {
				let path = normalize_path(p);
				/* tar 默认不跟随符号链接（归档链接本身），源按条目本身判断 */
				if (!path || is_virtual_entry(path))
					return fail('Invalid source');
				if (path == '/')
					return fail('Invalid source');
				let st = null;
				try { st = lstat(path); } catch (e) { st = null; }
				if (st == null)
					return fail('Invalid source');
				/*
				 * 不能把归档文件自己写进源目录内部，也不能覆盖某个源文件。
				 * 同时比较真实落点：dest 父目录若是指向源目录的符号链接，
				 * 字面路径不在源内但实际写进了源目录，tar 会把归档自身也打进包。
				 */
				let src_real = resolved_path(path);
				let into_src = (dest == path || (st.type == 'directory' && is_child_path(dest, path)));
				if (dest_real != null && src_real != null) {
					if (dest_real == src_real || (st.type == 'directory' && is_child_path(dest_real, src_real)))
						into_src = true;
				}
				if (into_src)
					return fail('Invalid destination');
				push(srcs, path);
				push(dirs, parent_path(path));
			}

			let common = dirs[0];
			for (let d in dirs) {
				while (common != '/' && !is_child_path(d, common))
					common = parent_path(common);
				if (common == '/')
					break;
			}

			let args = '';
			for (let path in srcs) {
				let rel = (common == '/') ? substr(path, 1) : substr(path, length(common) + 1);
				if (rel == '')
					return fail('Invalid source');
				args += ' ' + shell_quote(rel);
			}

			let rc = system('tar -czf ' + shell_quote(dest) + ' -C ' + shell_quote(common) + args + ' 2>&1');
			if (rc != 0)
				return fail('Archive failed');
			/* rpcd umask 为 077，tar 新建的归档是 0600；显式设为 0644 */
			try { chmod(dest, 0o644); } catch (e) {}

			return ok({ path: dest });
		}
	},

	/* 解压 tar.gz / tgz / zip 到目标目录 */
	extract: {
		args: { path: '', target: '' },
		call: function(req) {
			let path = normalize_path(req.args?.path);
			let target = normalize_path(req.args?.target);
			if (!path || !target)
				return fail('Invalid path');
			if (is_virtual_path(path) || is_virtual_path(target))
				return fail('Only virtual filesystems are read-only');
			if (!stat_is_dir(target))
				return fail('Target is not a directory');
			let ast = null;
			try { ast = stat(path); } catch (e) { ast = null; }
			if (ast == null || ast.type != 'file')
				return fail('Invalid source');

			let cmd;
			if (match(path, /\.(tar\.gz|tgz)$/i))
				cmd = 'tar -xzf ' + shell_quote(path) + ' -C ' + shell_quote(target) + ' 2>&1';
			else if (match(path, /\.zip$/i))
				cmd = 'unzip -o ' + shell_quote(path) + ' -d ' + shell_quote(target) + ' 2>&1';
			else
				return fail('Unsupported archive format');

			/*
			 * 解压前预检冲突：tar -xzf 与 unzip -o 都会静默覆盖目标目录里已有的同名文件
			 * （实测 victim.txt 被归档内容替换且返回 code:0）；更严重的是目标目录里
			 * 已有的符号链接子目录会被 tar/unzip 跟随，把成员写到目标目录之外
			 * （实测 sub -> /tmp/out 时 sub/pwn.txt 被写进 /tmp/out）。
			 * 逐个成员逐级检查组件：中间/末级已存在的符号链接一律拒绝；
			 * 中间组件不是目录、或末级已存在非目录（或目录条目压到文件上）都拒绝；
			 * 目录条目与已存在的真实目录允许合并。
			 */
			let members = list_archive_members(path);
			if (members != null) {
				for (let name in members) {
					let rel = archive_member_rel(name);
					if (rel == '')
						continue;
					let is_dir_member = (substr(name, length(name) - 1) == '/');
					let parts = split(rel, '/');
					let cur = target;
					let conflict = false;
					for (let idx = 0; idx < length(parts); idx++) {
						cur = join_path(cur, parts[idx]);
						let ex = null;
						try { ex = lstat(cur); } catch (e) { ex = null; }
						if (ex == null)
							break;
						let last = (idx == length(parts) - 1);
						if (ex.type == 'link') {
							conflict = true;
							break;
						}
						if (!last) {
							if (ex.type != 'directory') {
								conflict = true;
								break;
							}
							continue;
						}
						if (ex.type == 'directory' && is_dir_member)
							continue;
						conflict = true;
						break;
					}
					if (conflict)
						return fail('Target already exists');
				}
			}

			let rc = system(cmd);
			if (rc != 0)
				return fail('Extract failed');
			return ok({ path, target });
		}
	},

	/* 打开终端：返回终端工具与安装状态 */
	terminal_info: {
		args: {},
		call: function(req) {
			let ttyd = false;
			try { ttyd = stat('/usr/bin/ttyd') != null; } catch (e) { ttyd = false; }
			return ok({ tool: 'ttyd', available: ttyd });
		}
	},

	/* 目录空间信息 */
	space_info: {
		args: { path: '/' },
		call: function(req) {
			let path = normalize_path(req.args?.path ?? '/');
			if (!path)
				return fail('Invalid path');

			let out = '';
			try {
				/* 一次 popen 读两行即可拿到数据行，不必启动两次 df */
				let fp = popen('df -Pk ' + shell_quote(path) + ' 2>/dev/null');
				if (fp) {
					let first = fp.read('line');
					let second = fp.read('line');
					fp.close();
					out = second ?? first ?? '';
				}
			}
			catch (e) { out = ''; }

			let parts = split(trim(out), /\s+/);
			let avail_kb = length(parts) >= 4 ? int(parts[3]) : 0;
			return ok({ path, available_kb: avail_kb, available_bytes: avail_kb * 1024 });
		}
	},

	/*
	 * 安装本地 apk 软件包（手动安装）：后台执行 `apk add --allow-untrusted <path>`，
	 * 状态写 /tmp/fm_pkg_state.json，日志写 /tmp/fm_pkg_install.log，退出码写 /tmp/fm_pkg_exit。
	 * 只接受常规文件（非符号链接/目录/虚拟路径）且扩展名为 .apk；同一时间只允许一个任务。
	 * 任务进度由 package_install_status 轮询读取。
	 */
	package_install_start: {
		args: { path: '' },
		call: function(req) {
			let path = normalize_path(req.args?.path);
			if (!path)
				return fail('Invalid path');

			if (is_virtual_path(path) || is_virtual_entry(path))
				return fail('Only virtual filesystems are read-only');

			if (!match(path, /\.apk$/i))
				return fail('Invalid package file');

			let lst = null;
			try { lst = lstat(path); } catch (e) { lst = null; }
			if (lst == null || lst.type != 'file')
				return fail('Invalid package file');

			let apkbin = null;
			try {
				if (stat('/usr/bin/apk') != null)
					apkbin = '/usr/bin/apk';
				else if (stat('/sbin/apk') != null)
					apkbin = '/sbin/apk';
				else if (stat('/bin/apk') != null)
					apkbin = '/bin/apk';
			}
			catch (e) { apkbin = null; }
			if (apkbin == null)
				return fail('Installer command not found');

			let cur = pkg_read_state();
			if (cur != null) {
				pkg_finalize_state(cur);
				if (cur.state == 'running' && !cur.done)
					return fail('Another package installation is already running');
			}

			try { unlink(PKG_EXIT_FILE); } catch (e) {}
			try { unlink(PKG_EXIT_TMP); } catch (e) {}
			let wr = null;
			try { wr = writefile(PKG_LOG_FILE, ''); } catch (e) { wr = null; }

			let started = time();
			/*
			 * task_id 用「秒级时间戳-进程内自增序号」：单靠 time() 秒级值，
			 * 同一秒内连续启动两个任务会拿到相同 task_id，状态文件互相覆盖。
			 */
			pkg_seq++;
			let state = {
				task_id: sprintf('%d-%d', started, pkg_seq),
				state: 'running',
				done: false,
				success: false,
				message: 'Installing package',
				exit_code: null,
				path: path,
				package_name: pkg_name_from_path(path),
				started_at: started,
				finished_at: null
			};
			if (!pkg_write_state(state))
				return fail('Package installation failed');

			/*
			 * 后台执行：用子 shell 包住命令，重定向全部输入输出，末尾把退出码原子写入
			 * 退出码文件（先写临时文件再 mv），避免 status 读到半截内容。
			 */
			let cmd = '( ' + shell_quote(apkbin) + ' add --allow-untrusted ' + shell_quote(path) +
				' > ' + shell_quote(PKG_LOG_FILE) + ' 2>&1; echo $? > ' + shell_quote(PKG_EXIT_TMP) +
				'; mv ' + shell_quote(PKG_EXIT_TMP) + ' ' + shell_quote(PKG_EXIT_FILE) +
				' ) </dev/null >/dev/null 2>&1 &';
			let rc = -1;
			try { rc = system(cmd); } catch (e) { rc = -1; }
			if (rc != 0) {
				state.state = 'failed';
				state.done = true;
				state.success = false;
				state.message = 'Package installation failed';
				state.exit_code = rc;
				state.finished_at = time();
				pkg_write_state(state);
				return fail('Package installation failed');
			}

			return ok(pkg_response(state));
		}
	},

	/* 查询软件包安装任务状态（含日志与退出码）；任务完成时把最终状态落盘 */
	package_install_status: {
		args: { task_id: '' },
		call: function(req) {
			let task_id = `${req.args?.task_id ?? ''}`;
			if (task_id == '')
				return fail('Invalid task id');

			let state = pkg_read_state();
			if (state == null || `${state.task_id}` != task_id)
				return fail('Package install task not found');

			pkg_finalize_state(state);
			return ok(pkg_response(state));
		}
	}
};

return { filemgmt: methods };
