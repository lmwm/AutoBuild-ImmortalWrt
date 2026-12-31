// SPDX-License-Identifier: MIT
//
// 文件管理（luci-app-file）ucode 后端 —— rpcd 插件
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
         mkdir, rename, open, chmod, access, symlink, popen, glob, realpath } from 'fs';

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
const MAX_BINARY_CHUNK = 128 * 1024;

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

	let p = replace(path, /\\/g, '/');
	p = replace(p, /\/+/g, '/');

	if (length(p) > 1)
		p = replace(p, /\/+$/, '');

	if (p == '' || p == '.')
		return '/';

	if (substr(p, 0, 1) != '/')
		p = '/' + p;

	return p;
}

function is_child_path(path, root) {
	return path == root || index(path, root + '/') == 0;
}

function is_virtual_path(path) {
	let p = normalize_path(path);
	if (!p)
		return false;

	for (let root in VIRTUAL_ROOTS) {
		if (is_child_path(p, root))
			return true;
	}

	return false;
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

	try {
		st = lstat(path);
	}
	catch (e) {
		return false;
	}

	if (st == null)
		return false;

	if (st.type != 'directory') {
		try {
			unlink(path);
			return true;
		}
		catch (e) {
			return false;
		}
	}

	let names = [];

	try {
		names = lsdir(path) ?? [];
	}
	catch (e) {
		return false;
	}

	for (let name in names) {
		if (!remove_tree(join_path(path, name)))
			return false;
	}

	try {
		rmdir(path);
		return true;
	}
	catch (e) {
		return false;
	}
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

/* 递归复制或移动（跨文件系统时先复制再删） */
function transfer_tree(src, dst, move) {
	let st = null;
	try { st = lstat(src); } catch (e) { return false; }
	if (st == null) return false;

	if (st.type == 'link') {
		/* 符号链接：复制链接本身，不跟随 */
		let target = '';
		try { target = readlink(src) ?? ''; } catch (e) { target = ''; }
		try {
			unlink(dst);
		} catch (e) {}
		try {
			symlink(target, dst);
		} catch (e) {
			return false;
		}
		if (move) { try { unlink(src); } catch (e) { return false; } }
		return true;
	}

	if (st.type != 'directory') {
		let data = '';
		try { data = readfile(src) ?? ''; } catch (e) { return false; }
		try { writefile(dst, data); } catch (e) { return false; }
		try { chmod(dst, st.mode & 0o7777); } catch (e) {}
		if (move) { try { unlink(src); } catch (e) { return false; } }
		return true;
	}

	/* 目录：递归 */
	try {
		if (stat(dst) == null)
			mkdir(dst, st.mode & 0o7777);
	}
	catch (e) {
		try { mkdir(dst, 0o755); } catch (e2) { return false; }
	}

	let names = [];
	try { names = lsdir(src) ?? []; } catch (e) { return false; }

	for (let name in names) {
		if (!transfer_tree(join_path(src, name), join_path(dst, name), move))
			return false;
	}

	if (move) { try { rmdir(src); } catch (e) { return false; } }
	return true;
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

			if (is_virtual_path(path))
				return fail('Only virtual filesystems are read-only');

			let st = null;
			try {
				st = stat(path);
			}
			catch (e) {
				return fail('File not found');
			}

			if (st == null || st.type != 'file')
				return fail('Not a regular file');

			let content = '';

			try {
				content = readfile(path) ?? '';
			}
			catch (e) {
				return fail('Read file failed');
			}

			let truncated = false;
			if (length(content) > MAX_TEXT_BYTES) {
				content = substr(content, 0, MAX_TEXT_BYTES);
				truncated = true;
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

	save_text: {
		args: { path: '', content: '' },
		call: function(req) {
			let path = normalize_path(req.args?.path);

			if (!path)
				return fail('Invalid path');

			if (is_virtual_path(path))
				return fail('Only virtual filesystems are read-only');

			let content = `${req.args?.content ?? ''}`;
			let tmp = `${path}.fm-tmp-${time()}`;

			try {
				writefile(tmp, content);
				rename(tmp, path);
			}
			catch (e) {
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

			try {
				mkdir(target, 0o755);
			}
			catch (e) {
				return fail('Create directory failed');
			}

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

			let target = join_path(dir, req.args.name);

			if (is_virtual_path(target))
				return fail('Only virtual filesystems are read-only');

			try {
				writefile(target, '');
				chmod(target, 0o644);
			}
			catch (e) {
				return fail('Create file failed');
			}

			return ok({ path: target });
		}
	},

	rename: {
		args: { path: '', name: '' },
		call: function(req) {
			let path = normalize_path(req.args?.path);

			if (!path)
				return fail('Invalid path');

			if (is_virtual_path(path))
				return fail('Only virtual filesystems are read-only');

			let err = validate_name(req.args?.name);
			if (err)
				return fail(err);

			let target = join_path(parent_path(path), req.args.name);

			if (is_virtual_path(target))
				return fail('Only virtual filesystems are read-only');

			try {
				rename(path, target);
			}
			catch (e) {
				return fail('Rename failed');
			}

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

			if (is_virtual_path(path))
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

			for (let p in paths) {
				let path = normalize_path(p);

				if (!path)
					continue;

				if (path == '/' || is_virtual_path(path)) {
					push(failed, { path, reason: 'Not allowed' });
					continue;
				}

				if (!remove_tree(path))
					push(failed, { path, reason: 'Delete failed' });
			}

			if (length(failed))
				return { code: 1, message: 'Some items failed', data: { failed } };

			return ok({ deleted: length(paths) });
		}
	},

	chmod: {
		args: { path: '', mode: '' },
		call: function(req) {
			let path = normalize_path(req.args?.path);

			if (!path)
				return fail('Invalid path');

			if (is_virtual_path(path))
				return fail('Only virtual filesystems are read-only');

			let mode_str = `${req.args?.mode ?? ''}`;

			if (!match(mode_str, /^[0-7]{3,4}$/))
				return fail('Invalid permissions');

			let mode_num = +sprintf('%d', `0o${mode_str}`);

			try {
				chmod(path, mode_num);
			}
			catch (e) {
				return fail('Change permissions failed');
			}

			return ok({ path, mode: mode_str });
		}
	},

	/*
	 * 读文件块：下载与视频流的分块读取（offset + length）。
	 * 返回 base64，避免 JSON 里放二进制。调用方按 128K 分块拉取。
	 */
	read_chunk: {
		args: { path: '', offset: 0, length: 131072 },
		call: function(req) {
			let path = normalize_path(req.args?.path);
			if (!path)
				return fail('Invalid path');

			let st = null;
			try { st = stat(path); } catch (e) { return fail('File not found'); }
			if (st == null || st.type != 'file')
				return fail('Not a regular file');

			let offset = int(req.args?.offset ?? 0);
			let want = int(req.args?.length ?? 131072);
			if (offset < 0) offset = 0;
			if (want <= 0 || want > 262144) want = 262144;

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

			try {
				if (req.args?.append === true) {
					let old = '';
					try { old = readfile(path) ?? ''; } catch (e) { old = ''; }
					writefile(path, old + raw);
				}
				else {
					writefile(path, raw);
				}
			}
			catch (e) {
				return fail('Write failed');
			}

			let st = null;
			try { st = stat(path); } catch (e) { st = null; }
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
			if (is_virtual_path(src) || is_virtual_path(dst))
				return fail('Only virtual filesystems are read-only');
			if (dst == src || is_child_path(dst, src))
				return fail('Cannot copy into itself');

			let moved = transfer_tree(src, dst, req.args?.move === true);
			if (!moved)
				return fail(req.args?.move ? 'Move failed' : 'Copy failed');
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

			let args = '';
			for (let p in paths) {
				let path = normalize_path(p);
				if (!path || is_virtual_path(path))
					return fail('Invalid source');
				args += ' ' + shell_quote(path);
			}

			let rc = system('tar -czf ' + shell_quote(dest) + args + ' 2>&1');
			if (rc != 0)
				return fail('Archive failed');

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

			let cmd;
			if (match(path, /\.(tar\.gz|tgz)$/i))
				cmd = 'tar -xzf ' + shell_quote(path) + ' -C ' + shell_quote(target) + ' 2>&1';
			else if (match(path, /\.zip$/i))
				cmd = 'unzip -o ' + shell_quote(path) + ' -d ' + shell_quote(target) + ' 2>&1';
			else
				return fail('Unsupported archive format');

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
				let fp = popen('df -Pk ' + shell_quote(path) + ' 2>/dev/null');
				if (fp) {
					let line = fp.read('line') ?? '';
					fp.close();
					out = line;
					/* 读第二行（数据行） */
					let fp2 = popen('df -Pk ' + shell_quote(path) + ' 2>/dev/null');
					if (fp2) {
						let first = fp2.read('line');
						let second = fp2.read('line');
						fp2.close();
						out = second ?? out;
					}
				}
			}
			catch (e) { out = ''; }

			let parts = split(trim(out), /\s+/);
			let avail_kb = length(parts) >= 4 ? int(parts[3]) : 0;
			return ok({ path, available_kb: avail_kb, available_bytes: avail_kb * 1024 });
		}
	}
};

return { filemgmt: methods };
