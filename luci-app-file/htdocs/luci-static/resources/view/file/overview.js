'use strict';
'require view';
'require rpc';
'require ui';

/*
 * 文件管理 —— 主视图
 *
 * 2026-12-21 由 Lua + htm 模板整体迁到 ucode + JS：
 *   - 后端：/usr/share/rpcd/ucode/filemgmt.uc（ubus 对象 filemgmt）
 *   - 前端：本文件，通过 rpc.declare 调用上面的 ubus 方法
 *
 * 与旧版的界面行为保持一致：桌面端单击选中、双击打开；触屏单击打开；
 * 路径行显示真实路径可复制；右侧上传按钮；详情视图列为
 * 名称 | 大小 | 权限[八进制] | 所有者 | 组 | 修改时间；图标为纯色 SVG。
 */

/* ---------------- 后端调用 ---------------- */

var callList = rpc.declare({
	object: 'filemgmt',
	method: 'list',
	params: [ 'path' ],
	expect: { '': {} }
});

var callPreferences = rpc.declare({
	object: 'filemgmt',
	method: 'preferences',
	expect: { '': {} }
});

var callReadText = rpc.declare({
	object: 'filemgmt',
	method: 'read_text',
	params: [ 'path' ],
	expect: { '': {} }
});

var callSaveText = rpc.declare({
	object: 'filemgmt',
	method: 'save_text',
	params: [ 'path', 'content' ],
	expect: { '': {} }
});

var callReadBinary = rpc.declare({
	object: 'filemgmt',
	method: 'read_binary',
	params: [ 'path', 'offset' ],
	expect: { '': {} }
});

var callCreateDirectory = rpc.declare({
	object: 'filemgmt',
	method: 'create_directory',
	params: [ 'target_dir', 'name' ],
	expect: { '': {} }
});

var callCreateFile = rpc.declare({
	object: 'filemgmt',
	method: 'create_file',
	params: [ 'target_dir', 'name' ],
	expect: { '': {} }
});

var callRename = rpc.declare({
	object: 'filemgmt',
	method: 'rename',
	params: [ 'path', 'name' ],
	expect: { '': {} }
});

var callDelete = rpc.declare({
	object: 'filemgmt',
	method: 'delete',
	params: [ 'path' ],
	expect: { '': {} }
});

var callBatchDelete = rpc.declare({
	object: 'filemgmt',
	method: 'batch_delete',
	params: [ 'paths' ],
	expect: { '': {} }
});

var callChmod = rpc.declare({
	object: 'filemgmt',
	method: 'chmod',
	params: [ 'path', 'mode' ],
	expect: { '': {} }
});

var callReadChunk = rpc.declare({
	object: 'filemgmt',
	method: 'read_chunk',
	params: [ 'path', 'offset', 'length' ],
	expect: { '': {} }
});

var callWriteChunk = rpc.declare({
	object: 'filemgmt',
	method: 'write_chunk',
	params: [ 'path', 'data', 'append' ],
	expect: { '': {} }
});

var callCopyMove = rpc.declare({
	object: 'filemgmt',
	method: 'copy_move',
	params: [ 'src', 'dest', 'move' ],
	expect: { '': {} }
});

var callArchive = rpc.declare({
	object: 'filemgmt',
	method: 'archive',
	params: [ 'paths', 'dest' ],
	expect: { '': {} }
});

var callExtract = rpc.declare({
	object: 'filemgmt',
	method: 'extract',
	params: [ 'path', 'target' ],
	expect: { '': {} }
});

var callSpaceInfo = rpc.declare({
	object: 'filemgmt',
	method: 'space_info',
	params: [ 'path' ],
	expect: { '': {} }
});

/* ---------------- 图标 ---------------- */

/* L.resource() 会把尾部斜杠规范化掉，所以这里存目录名、拼接时再补 / */
var ICON_DIR = 'file/icons';

/*
 * 图标全部是纯色描边 SVG（stroke=currentColor），暗色主题自动跟随。
 * 链接优先判定：链接到目录 folder_link、链接到文件 link、断链 link_broken。
 * 其余按文件具体类型取图标（文件夹 / 图片 / 视频 / 音频 / PDF / 压缩包 / 软件包 / 脚本 / 配置 / 文本 / 设备 / 普通文件）。
 */
function icon_name_for(item) {
	if (item.is_link) {
		if (item.link_broken)
			return 'link_broken';
		return item.type === 'directory' ? 'folder_link' : 'link';
	}

	return file_type_info(item).icon || 'file';
}

function icon_url(name) {
	return L.resource(ICON_DIR + '/' + name + '.svg');
}

/* ---------------- 路径与权限 ---------------- */

function parent_of(path) {
	var p = String(path || '/');
	if (p === '/' || p === '')
		return '/';

	var idx = p.lastIndexOf('/');
	return idx <= 0 ? '/' : p.substring(0, idx);
}

function base_of(path) {
	var p = String(path || '/');
	if (p === '/' || p === '')
		return '/';

	return p.substring(p.lastIndexOf('/') + 1);
}

/*
 * 权限显示：与 ls -l 一致，10 个字符 = 类型位 + 9 位 rwxrwxrwx，后面方括号附 4 位八进制数值权限。
 *   drwxr-xr-x[0755]  目录
 *   -rwxr-xr-x[0755]  普通文件
 *   lrwxrwxrwx[0777]  符号链接
 *   crw-rw-rw-[0666]  字符设备 / brw-------[0600] 块设备 / prw-------[0600] FIFO / srw-------[0600] socket
 * 特殊位：setuid → 属主 x 位为 s/S，setgid → 属组 x 位为 s/S，sticky → 其他 x 位为 t/T。
 * 后端 mode 是 4 位八进制（含 0o7000 特殊位段）；3 位旧数据也兼容（补前导 0 统一成 4 位）。
 * 调用方传 item 可拿到 is_link/special/type 决定类型位；只传 mode 字符串时按普通文件处理。
 */
function format_mode(modeOrItem) {
	var item = (modeOrItem && typeof modeOrItem === 'object') ? modeOrItem : { mode: modeOrItem };
	var raw = String(item.mode == null ? '' : item.mode).trim();

	if (!/^[0-7]{3,4}$/.test(raw))
		return '-';

	var digits = raw.length === 4 ? raw : '0' + raw;
	var special = parseInt(digits.charAt(0), 8);
	var owner = parseInt(digits.charAt(1), 8);
	var group = parseInt(digits.charAt(2), 8);
	var other = parseInt(digits.charAt(3), 8);

	/* 文件类型位 */
	var type_char = '-';
	if (item.is_link)
		type_char = 'l';
	else if (item.special === 'char')
		type_char = 'c';
	else if (item.special === 'block')
		type_char = 'b';
	else if (item.special === 'fifo')
		type_char = 'p';
	else if (item.special === 'socket')
		type_char = 's';
	else if (item.type === 'directory')
		type_char = 'd';

	function rwx(bits, special_bit, special_index) {
		var out = '';
		out += (bits & 4) ? 'r' : '-';
		out += (bits & 2) ? 'w' : '-';
		if (bits & 1)
			out += special_bit ? special_index : 'x';
		else
			out += special_bit ? (special_index === 's' ? 'S' : 'T') : '-';
		return out;
	}

	var setuid = (special & 4) ? 1 : 0;
	var setgid = (special & 2) ? 1 : 0;
	var sticky = (special & 1) ? 1 : 0;

	return type_char + rwx(owner, setuid, 's') + rwx(group, setgid, 's') + rwx(other, sticky, 't') + '[' + digits + ']';
}

function format_size(bytes) {
	var value = Number(bytes || 0);
	var units = [ 'B', 'KB', 'MB', 'GB', 'TB' ];
	var idx = 0;

	while (value >= 1024 && idx < units.length - 1) {
		value /= 1024;
		idx++;
	}

	return idx === 0 ? value + ' B' : value.toFixed(1) + ' ' + units[idx];
}

function format_time(ts) {
	if (!ts)
		return '-';

	var d = new Date(Number(ts) * 1000);

	function pad(n) { return n < 10 ? '0' + n : String(n); }

	return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) +
		' ' + pad(d.getHours()) + ':' + pad(d.getMinutes());
}

/* ==================== 文本高亮与 JSON 美化 ==================== */

/*
 * 文本查看器的轻量语法着色（不引第三方库，纯字符串扫描）。
 *
 * 只做「注释 + 字符串 + 数字 + 键」四类标识，够区分注释与正常代码即可：
 *   - 行注释：//、#、--、;（; 仅 .ini/.conf/.cfg/.properties 生效，避免误伤 C 系代码）
 *   - 块注释：/* *\/、<!-- -->、{# #}
 *   - 字符串：单引号、双引号、反引号（支持转义；不在字符串内识别注释）
 *   - 数字：独立词边界处的整数/小数/十六进制
 *   - JSON 键：形如 "key": 的字符串（含 JSONC 注释）
 * 识别不出类型时按普通文本输出，保证「所见即原文」。
 *
 * 输出是 HTML 字符串：原文本一律做 HTML 转义，再加 <span class="fm-hl-*"> 包裹。
 */
var HL_EXT_KIND = {
	// 行注释家族
	sh: 'hash', bash: 'hash', ash: 'hash', zsh: 'hash', ini: 'hash', conf: 'hash', cfg: 'hash',
	env: 'hash', service: 'hash', socket: 'hash', unit: 'hash', properties: 'hash',
	lua: 'dash', sql: 'dash', ada: 'dash',
	js: 'slash', c: 'slash', h: 'slash', java: 'slash', css: 'slash', scss: 'slash', less: 'slash',
	json: 'slash', jsonc: 'slash', php: 'slash', go: 'slash', rs: 'slash', ts: 'slash',
	py: 'slash', rb: 'slash', pl: 'slash',
	html: 'html', htm: 'html', xml: 'html', svg: 'html', md: 'html', markdown: 'html',
	txt: 'hash', log: 'hash', csv: 'hash'
};
var HL_SEMI_EXTS = { ini: 1, conf: 1, cfg: 1, properties: 1 };

function hl_escape(s) {
	return String(s == null ? '' : s)
		.replace(/&/g, '&amp;')
		.replace(/</g, '&lt;')
		.replace(/>/g, '&gt;')
		.replace(/"/g, '&quot;');
}

/*
 * 扫描文本生成 HTML。kind 由扩展名决定注释风格；未识别的扩展名给 'auto'，
 * 尝试识别最常见的 // 与 # 注释。
 */
function highlight_text(text, ext) {
	var src = String(text == null ? '' : text);
	var kind = HL_EXT_KIND[String(ext || '').toLowerCase()] || 'auto';
	var semis = !!HL_SEMI_EXTS[String(ext || '').toLowerCase()];
	var out = '';
	var i = 0;
	var n = src.length;

	function push(cls, raw) {
		if (cls)
			out += '<span class="fm-hl-' + cls + '">' + hl_escape(raw) + '</span>';
		else
			out += hl_escape(raw);
	}

	while (i < n) {
		var c = src.charAt(i);
		var two = src.substr(i, 2);

		/* ---- 块注释 ---- */
		if (kind === 'html' && src.substr(i, 4) === '<!--') {
			var endh = src.indexOf('-->', i + 4);
			var e2 = endh < 0 ? n : endh + 3;
			push('comment', src.slice(i, e2));
			i = e2;
			continue;
		}
		if (src.substr(i, 2) === '{#' && (kind === 'auto' || kind === 'html' || kind === 'hash')) {
			var endb = src.indexOf('#}', i + 2);
			var e3 = endb < 0 ? n : endb + 2;
			push('comment', src.slice(i, e3));
			i = e3;
			continue;
		}
		if (src.substr(i, 2) === '/*' && (kind === 'slash' || kind === 'auto' || kind === 'html')) {
			var endc = src.indexOf('*/', i + 2);
			var e4 = endc < 0 ? n : endc + 2;
			push('comment', src.slice(i, e4));
			i = e4;
			continue;
		}

		/* ---- 行注释 ---- */
		var is_line = false;
		if (src.substr(i, 2) === '//' && (kind === 'slash' || kind === 'auto'))
			is_line = true;
		else if (c === '#' && (kind === 'hash' || kind === 'auto' || kind === 'html'))
			is_line = true;
		else if (src.substr(i, 2) === '--' && (kind === 'dash' || kind === 'auto'))
			is_line = true;
		else if (c === ';' && semis && kind === 'hash')
			is_line = true;

		if (is_line) {
			var nl = src.indexOf('\n', i);
			var e5 = nl < 0 ? n : nl;
			push('comment', src.slice(i, e5));
			i = e5;
			continue;
		}

		/* ---- 字符串（内部不解析注释） ---- */
		if (c === '"' || c === "'" || c === '`') {
			var quote = c;
			var j = i + 1;
			while (j < n) {
				var ch = src.charAt(j);
				if (ch === '\\') {
					j += 2;
					continue;
				}
				if (ch === quote) {
					j++;
					break;
				}
				if (ch === '\n' && quote !== '`')
					break;
				j++;
			}
			var raw = src.slice(i, j);
			/* JSON / 对象键：后面紧跟冒号（允许空白） */
			var rest = src.slice(j, j + 40);
			var is_key = /^\s*:/.test(rest) && (kind === 'slash' || kind === 'auto' || kind === 'dash' || kind === 'hash');
			push(is_key ? 'key' : 'string', raw);
			i = j;
			continue;
		}

		/* ---- 数字（带词边界） ---- */
		if (/[0-9]/.test(c)) {
			var prev = i > 0 ? src.charAt(i - 1) : '';
			if (!/[A-Za-z0-9_$.\-]/.test(prev)) {
				var m = /^(?:0[xX][0-9a-fA-F]+|\d+(?:\.\d+)?(?:[eE][+\-]?\d+)?)/.exec(src.slice(i));
				if (m) {
					push('number', m[0]);
					i += m[0].length;
					continue;
				}
			}
		}

		/* ---- 普通字符：连续收集直到可能开始特殊结构，减少 span 数量 ---- */
		var start = i;
		i++;
		while (i < n) {
			var cc = src.charAt(i);
			if (cc === '"' || cc === "'" || cc === '`' || cc === '#' || (cc >= '0' && cc <= '9'))
				break;
			if (cc === ';' && semis && kind === 'hash')
				break;
			if (src.substr(i, 2) === '/*' || src.substr(i, 2) === '//' || src.substr(i, 2) === '--')
				break;
			if (kind === 'html' && src.substr(i, 4) === '<!--')
				break;
			i++;
		}
		out += hl_escape(src.slice(start, i));
	}

	return out;
}

/*
 * JSON 美化：只对合法 JSON 生效（JSON.parse 成功），输出 2 空格缩进的规范化文本。
 * 带注释的 JSONC 或语法错误的文件保持原文，由 highlight_text 着色。
 * 返回 null 表示不是合法 JSON。
 */
function format_json_text(text) {
	var source = String(text == null ? '' : text);
	if (!/^\s*[\[{]/.test(source))
		return null;
	try {
		var parsed = JSON.parse(source);
		return JSON.stringify(parsed, null, 2);
	}
	catch (e) {
		return null;
	}
}


/* 各具体类型的扩展名集合（全部小写，与后端 get_ext 的输出一致） */
var TYPE_ARCHIVE_EXTS = {
	zip: 1, tar: 1, gz: 1, tgz: 1, bz2: 1, xz: 1, '7z': 1, rar: 1, zst: 1
};
var TYPE_IMAGE_EXTS = {
	png: 1, jpg: 1, jpeg: 1, gif: 1, bmp: 1, webp: 1, svg: 1, ico: 1, avif: 1
};
var TYPE_VIDEO_EXTS = {
	mp4: 1, webm: 1, ogg: 1, ogv: 1, mov: 1, m4v: 1, mkv: 1, avi: 1
};
var TYPE_AUDIO_EXTS = {
	mp3: 1, wav: 1, flac: 1, aac: 1, m4a: 1, opus: 1
};
var TYPE_SCRIPT_EXTS = {
	sh: 1, bash: 1, ash: 1, zsh: 1, lua: 1, py: 1, pl: 1, rb: 1, js: 1, php: 1
};
var TYPE_CONFIG_EXTS = {
	conf: 1, cfg: 1, ini: 1, json: 1, xml: 1, yaml: 1, yml: 1, toml: 1, env: 1, list: 1
};
var TYPE_TEXT_EXTS = {
	txt: 1, log: 1, md: 1, rst: 1, csv: 1, html: 1, htm: 1, css: 1
};
var TYPE_PACKAGE_EXTS = { ipk: 1, apk: 1 };
var TYPE_PROGRAM_EXTS = { bin: 1, so: 1, ko: 1, o: 1, exe: 1, elf: 1, dll: 1 };

/*
 * 文件类型：用于「类型」列的显示文字、图标与排序分组（类型列不可排序）。
 * 键以「序号:名称」开头，保证分组顺序稳定：
 *   文件夹 → 特殊设备 → 图片 → 视频 → 音频 → PDF → 压缩包 → 软件包 →
 *   脚本 → 配置 → 文本 → 其他带扩展名的文件 → 无扩展名文件 → 符号链接。
 * 符号链接排在所有文件之后（用户要求链接在文件后面）。
 * 返回的 icon 是 icons/ 目录下对应的纯色 SVG 名。
 */
function file_type_info(item) {
	if (item.is_link)
		return { key: 'zz:link', label: _('Symbolic link'), icon: 'link' };

	if (item.type === 'directory')
		return { key: '0:folder', label: _('Folder'), icon: 'folder_dir' };

	switch (item.special) {
		case 'char':   return { key: '1:char',   label: _('Char device'),   icon: 'device' };
		case 'block':  return { key: '1:block',  label: _('Block device'),  icon: 'device' };
		case 'fifo':   return { key: '1:fifo',   label: _('FIFO'),          icon: 'device' };
		case 'socket': return { key: '1:socket', label: _('Socket'),        icon: 'device' };
	}

	var ext = String(item.ext || '').toLowerCase();

	if (TYPE_IMAGE_EXTS[ext])
		return { key: '2:image', label: _('Image'), icon: 'image' };

	if (TYPE_VIDEO_EXTS[ext])
		return { key: '3:video', label: _('Video'), icon: 'video' };

	if (TYPE_AUDIO_EXTS[ext])
		return { key: '4:audio', label: _('Audio'), icon: 'audio' };

	if (ext === 'pdf')
		return { key: '5:pdf', label: 'PDF', icon: 'pdf' };

	if (TYPE_ARCHIVE_EXTS[ext])
		return { key: '6:archive', label: _('Archive'), icon: 'archive' };

	if (TYPE_PACKAGE_EXTS[ext])
		return { key: '7:package', label: _('Software package'), icon: 'package' };

	if (TYPE_SCRIPT_EXTS[ext])
		return { key: '8:script', label: _('Script'), icon: 'script' };

	if (TYPE_CONFIG_EXTS[ext])
		return { key: '9:config', label: _('Config file'), icon: 'config' };

	if (TYPE_TEXT_EXTS[ext])
		return { key: 'a:text', label: _('Text'), icon: 'text' };

	if (TYPE_PROGRAM_EXTS[ext])
		return { key: 'a:program', label: _('Program'), icon: 'program' };

	if (ext)
		return { key: 'b:' + ext, label: _('Other file'), icon: 'file' };

	/* 无扩展名：后端把 /etc 下的无扩展名文件判为 text（脚本/配置），保留该提示 */
	if (item.preview === 'text')
		return { key: 'a:text', label: _('Text'), icon: 'text' };

	/*
	 * 无扩展名但属主带执行位（如 /init、/usr/bin 下的二进制）：归为程序。
	 * mode 是 4 位八进制（如 0755），取倒数第 3 位判断属主执行位。
	 */
	var mode_raw = String(item.mode || '');
	if (/^[0-7]{3,4}$/.test(mode_raw)) {
		var owner = parseInt(mode_raw.charAt(mode_raw.length - 3), 8);
		if (owner & 1)
			return { key: 'a:program', label: _('Program'), icon: 'program' };
	}

	return { key: 'z:file', label: _('File'), icon: 'file' };
}

/* ============================ 排序引擎 ============================ */
/*
 * 列表排序的唯一实现：render_list() 只调用 sort_entries()。规则集中在
 * SORT_FIELDS 与 sort_group_id()，不在其它地方针对文件夹/类型打补丁。
 *
 * 规则：
 *   1. 类型不参与排序：组间顺序永远固定，不随所选列与升/降序改变：
 *      真实文件夹（0:folder）→ 设备（1:*）→ 图片 → 视频 → 音频 → PDF → 压缩包 →
 *      软件包 → 脚本 → 配置 → 程序（a:program）→ 文本（a:text）→ 其它带扩展名文件（b:*）→
 *      无扩展名文件（z:file）→ 符号链接（zz:link）。
 *      不同类型不混排；符号链接即使指向目录也归符号链接组。
 *   2. 文件夹组固定在最前，组内：名称、修改时间列跟随升/降序；大小列没有可比的
 *      显示大小（显示 '-'），固定按名称升序。
 *   3. 其余组内按所选列比较，dir 只作用于所选字段本身：
 *      - name ：本地化自然序 compare_names，乘 dir；
 *      - mtime：时间戳乘 dir，同时间按名称升序（兜底不随方向翻转）；
 *      - size ：字节数乘 dir，同大小按名称升序（兜底不随方向翻转）。
 *   4. 名称比较：英文（拉丁）组在前按 a→z，中文（CJK）组在后按拼音；不区分大小写、
 *      数字自然序（文件2 在 文件10 前）。
 *   5. compare 返回 0 时按原下标兜底，保证稳定排序；返回新数组，不改入参。
 */

var SORT_DEFAULT = { key: 'name', dir: 1 };

/* 名称比较器：不区分大小写、数字自然序 */
var NAME_COLLATOR = (typeof Intl !== 'undefined' && Intl.Collator)
	? new Intl.Collator('zh-CN', { numeric: true, sensitivity: 'base' })
	: null;

/* 名称是否含中文（CJK 统一表意文字） */
function is_cjk_name(name) {
	return /[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff]/.test(String(name || ''));
}

/* 名称比较：英文组在前（a→z），中文组在后（按拼音）；完全相同返回 0 */
function compare_names(a, b) {
	var an = String(a == null ? '' : a);
	var bn = String(b == null ? '' : b);
	var ac = is_cjk_name(an);
	var bc = is_cjk_name(bn);

	if (ac !== bc)
		return ac ? 1 : -1;

	if (NAME_COLLATOR) {
		var collated = NAME_COLLATOR.compare(an, bn);
		if (collated !== 0)
			return collated < 0 ? -1 : 1;
	}

	var al = an.toLowerCase();
	var bl = bn.toLowerCase();
	return al < bl ? -1 : (al > bl ? 1 : 0);
}

/* 真实文件夹（符号链接即使指向目录也归入符号链接组，不算文件夹） */
function is_dir_item(item) {
	return !item.is_link && item.type === 'directory';
}

/* 数值比较（null 当 0）；dir 为 1 升序、-1 降序 */
function compare_number(a, b, dir) {
	var diff = Number(a == null ? 0 : a) - Number(b == null ? 0 : b);
	if (diff === 0)
		return 0;
	return (diff < 0 ? -1 : 1) * dir;
}

/*
 * 排序字段规则表（新增字段只在这里登记一项 + 加一个表头按钮）：
 *   compare(a, b, dir) ：同一固定类型组内按方向比较；返回值 <0 / 0 / >0。
 *   组与组的先后不在这里决定，由 sort_group_id() 固定。
 */
var SORT_FIELDS = {
	name: {
		compare: function(a, b, dir) {
			return compare_names(a.name, b.name) * dir;
		}
	},
	mtime: {
		compare: function(a, b, dir) {
			return compare_number(a.mtime, b.mtime, dir) || compare_names(a.name, b.name);
		}
	},
	size: {
		compare: function(a, b, dir) {
			if (is_dir_item(a) && is_dir_item(b))
				return compare_names(a.name, b.name);
			return compare_number(a.size, b.size, dir) || compare_names(a.name, b.name);
		}
	}
};

function sort_field_key(key) {
	return SORT_FIELDS[key] ? key : SORT_DEFAULT.key;
}

function sort_direction(dir) {
	return dir === -1 ? -1 : 1;
}

/*
 * 条目所属的排序分组键。类型组顺序固定、不随字段与方向变化：
 *   真实文件夹固定为 '0:folder'（最前）；
 *   其余用 file_type_info().key（设备 → … → 程序 → 文本 → 其它 → 无扩展名 → 符号链接）。
 */
function sort_group_id(item) {
	if (is_dir_item(item))
		return '0:folder';
	return file_type_info(item).key;
}

/*
 * 统一排序入口：返回排好序的新数组，不改动入参。
 * 未知字段回落到名称；方向只接受 -1（降序），其它一律升序。
 * 先按固定分组键决定组间顺序，再在组内按字段比较器与方向比较；
 * 完全相等时按原下标兜底，保证稳定。
 */
function sort_entries(items, key, dir) {
	var field = SORT_FIELDS[sort_field_key(key)];
	var direction = sort_direction(dir);
	var decorated = (items || []).map(function(item, index) {
		return { item: item, index: index, group: sort_group_id(item) };
	});

	decorated.sort(function(x, y) {
		if (x.group !== y.group)
			return x.group < y.group ? -1 : 1;
		var cmp = field.compare(x.item, y.item, direction);
		return cmp !== 0 ? cmp : x.index - y.index;
	});

	return decorated.map(function(entry) { return entry.item; });
}
/* ---------------- 视图 ---------------- */

return view.extend({
	__state: {
		path: '/',
		items: [],
		parent: '/',
		selected: {},
		sort_key: 'name',
		sort_dir: 1,
		busy: false
	},

	/*
	 * 视图固定为详细列表（用户要求：删掉视图切换下拉，始终显示详细信息）。
	 * 偏好接口仍保留，但只用来取上传/权限相关的配置，不再决定视图模式。
	 */
	load: function () {
		var self = this;

		return L.resolveDefault(callPreferences(), {}).then(function () {
			return self.refresh('/');
		}).catch(function (e) {
			/* 任何一步失败都要把错误抛到界面上，否则页面永远停在「正在载入视图」 */
			ui.addNotification(null,
				E('p', {}, (e && e.message) || String(e) || _('Failed to load listing')), 'danger');
			return null;
		});
	},

	refresh: function (path) {
		var self = this;

		return callList(path || self.__state.path).then(function (res) {
			if (!res || res.code !== 0) {
				ui.addNotification(null, E('p', {}, (res && res.message) || _('Failed')), 'danger');
				return;
			}

			var data = (res && res.data) || {};
			var new_path = data.path || '/';

			/*
			 * 排序只属于当前文件夹：进入另一个目录时重置为默认（名称升序），
			 * 不在文件夹之间沿用排序；同一目录内刷新（改名/删除/改权限后）保持当前排序。
			 */
			if (new_path !== self.__state.path) {
				self.__state.sort_key = 'name';
				self.__state.sort_dir = 1;
			}

			self.__state.path = new_path;
			self.__state.parent = data.parent || parent_of(data.path || '/');
			self.__state.items = (data.items || []).map(function (item) {
				item.display_size = item.type === 'directory' ? '-' : format_size(item.size);
				item.display_mode = format_mode(item);
				item.display_mtime = format_time(item.mtime);
				var type_info = file_type_info(item);
				item.display_type = type_info.label;
				item.type_key = type_info.key;
				/*
				 * 所有者与组合成一列（用户要求），用 / 分隔：root/root、nobody/nogroup。
				 * 任一侧缺失用 '-' 占位，保证列内容宽度稳定。
				 */
				item.display_owner_group =
					(item.owner || '-') + '/' + (item.group || '-');
				return item;
			});
			self.__state.selected = {};

			/* 路径框只在首次渲染时创建；切目录后要同步刷新它的值与宽度 */
			var path_input = document.getElementById('fm_path_input');
			if (path_input) {
				path_input.value = self.__state.path;
				path_input.title = self.__state.path;
			}

			self.render_content();
		}).catch(function (e) {
			ui.addNotification(null, E('p', {}, e.message || _('Failed')), 'danger');
		});
	},

	/* 只重画内容区，避免整页重建导致滚动位置与输入焦点丢失 */
	render_content: function () {
		var content = document.getElementById('fm_content');
		if (!content)
			return;

		/* DOM 在 LuCI 里是全局对象；这里用原生 DOM 操作，少一层依赖 */
		content.innerHTML = '';
		this.render_list().forEach(function (node) {
			content.appendChild(node);
		});
	},

	/*
	 * 始终按详细列表渲染（用户要求：删掉视图切换下拉，固定详细信息）。
	 * 排序：统一由 sort_entries() 处理（规则见排序引擎注释）。
	 * 表头「名称」「大小」「修改时间」可点击切换排序方向。
	 */
	render_list: function () {
		var self = this;
		var state = this.__state;
		var items = sort_entries(state.items, state.sort_key, state.sort_dir);
		var nodes = [];

		/*
		 * 表头排序按钮：文字 + 小三角。
		 * 刻意不加 title 属性——浏览器会弹原生提示框（截图里那个黑边「排序」框），
		 * 与页面样式不搭；箭头也单独用 span 控制字号，避免跟着文字一起放大。
		 */
		function sort_header(label, key) {
			var active = state.sort_key === key;
			var children = [ label ];

			if (active) {
				children.push(E('span', {
					'class': 'fm-sort-arrow',
					'aria-hidden': 'true'
				}, state.sort_dir > 0 ? '▲' : '▼'));
			}

			return E('button', {
				'type': 'button',
				'class': 'fm-sort-button' + (active ? ' is-active' : ''),
				'aria-label': label,
				'click': function () {
					if (state.sort_key === key)
						state.sort_dir = -state.sort_dir;
					else {
						state.sort_key = key;
						state.sort_dir = 1;
					}
					self.render_content();
				}
			}, children);
		}

		nodes.push(E('div', { 'class': 'fm-detail-header' }, [
			E('div', { 'class': 'fm-col-name' }, sort_header(_('Name'), 'name')),
			E('div', { 'class': 'fm-col-type' }, _('Type')),
			E('div', { 'class': 'fm-col-size' }, sort_header(_('Size'), 'size')),
			E('div', { 'class': 'fm-col-mode' }, _('Permissions')),
			E('div', { 'class': 'fm-col-owner' }, _('File owner') + '/' + _('Group')),
			E('div', { 'class': 'fm-col-mtime' }, sort_header(_('Modified'), 'mtime'))
		]));

		var grid = E('div', { 'class': 'fm-grid fm-view-details' });

		/* 上级目录项，根目录不生成 */
		if (state.path !== '/') {
			grid.appendChild(this.render_parent_item(true));
		}

		if (!items.length && state.path === '/')
			grid.appendChild(E('div', { 'class': 'fm-empty' }, _('Nothing here yet.')));

		items.forEach(function (item) {
			grid.appendChild(self.render_item(item, true));
		});

		nodes.push(grid);
		return nodes;
	},

	render_parent_item: function (is_details) {
		var self = this;
		var node = E('div', {
			'class': 'fm-item fm-item-parent',
			'tabindex': '0',
			'role': 'button'
		}, [
			E('div', { 'class': 'fm-item-main' }, [
				E('img', {
					'class': 'fm-item-icon',
					'src': icon_url('folder_dir'),
					'alt': ''
				}),
				E('div', { 'class': 'fm-item-copy' }, [
					E('div', { 'class': 'fm-item-name' }, '..')
				])
			])
		]);

		function go() { self.refresh(self.__state.parent); }

		node.addEventListener('click', function () {
			if ('ontouchstart' in window)
				go();
		});

		if (!('ontouchstart' in window)) {
			node.addEventListener('dblclick', function (ev) {
				ev.preventDefault();
				go();
			});
		}

		node.addEventListener('keydown', function (ev) {
			if (ev.key === 'Enter' || ev.key === ' ') {
				ev.preventDefault();
				go();
			}
		});

		return node;
	},

	render_item: function (item, is_details) {
		var self = this;

		var name_text = E('span', { 'class': 'fm-item-name-text' }, item.name);

		if (item.is_link) {
			name_text.appendChild(E('span', {
				'class': 'fm-item-link-target' + (item.link_broken ? ' is-broken' : '')
			}, ' -> ' + (item.link_target || '?') + (item.link_broken ? ' (' + _('Broken link') + ')' : '')));
		}

		var name_cell = E('div', { 'class': 'fm-item-name' }, name_text);

		/*
		 * 名称后面的徽标（用户要求：标明虚拟文件与内存映射的文件）：
		 *   虚拟 —— 内核虚拟文件系统里的内容（/proc /sys /dev）
		 *   内存 —— tmpfs/ramfs 上的内容（/tmp /run /var 等，掉电即失）
		 *   设备 —— 字符/块设备节点、FIFO、socket（不是普通文件）
		 * 徽标只是提示，不改条目本身的 type / 打开逻辑。
		 */
		/*
		 * 徽标互斥、只显示一个：设备节点（char/block/fifo）标「设备」更有信息量；
		 * 其余虚拟文件系统里的标「虚拟」；tmpfs 上的标「内存」。
		 */
		if (item.special)
			name_cell.appendChild(E('span', { 'class': 'fm-badge fm-badge-special', 'title': item.special }, _('Device')));
		else if (item.virtual)
			name_cell.appendChild(E('span', { 'class': 'fm-badge fm-badge-virtual', 'title': item.fstype || 'virtual' }, _('Virtual')));
		else if (item.memory)
			name_cell.appendChild(E('span', { 'class': 'fm-badge fm-badge-memory', 'title': item.fstype || 'tmpfs' }, _('Memory')));

		var node = E('div', {
			'class': 'fm-item',
			'tabindex': '0',
			'data-path': item.path,
			'data-virtual': (item.virtual || item.special) ? '1' : '0',
			'data-memory': item.memory ? '1' : '0'
		}, [
			E('div', { 'class': 'fm-item-main' }, [
				E('img', {
					'class': 'fm-item-icon',
					'src': icon_url(icon_name_for(item)),
					'alt': ''
				}),
				E('div', { 'class': 'fm-item-copy' }, [
					name_cell
				])
			])
		]);

		if (is_details) {
			[
				[ item.display_type, 'fm-item-type' ],
				[ item.display_size, 'fm-item-size' ],
				[ item.display_mode, 'fm-item-mode' ],
				[ item.display_owner_group, 'fm-item-owner' ],
				[ item.display_mtime, 'fm-item-mtime' ]
			].forEach(function (col) {
				node.appendChild(E('div', { 'class': 'fm-item-column ' + col[1] }, col[0]));
			});
		}

		function open() { self.open_item(item); }

		function select() {
			var selected = {};
			selected[item.path] = true;
			self.__state.selected = selected;

			Array.prototype.forEach.call(
				document.querySelectorAll('#fm_content .fm-item'),
				function (n) { n.classList.remove('selected'); }
			);
			node.classList.add('selected');
		}

		node.addEventListener('click', function () {
			select();
			if ('ontouchstart' in window)
				open();
		});

		if (!('ontouchstart' in window)) {
			node.addEventListener('dblclick', function (ev) {
				ev.preventDefault();
				select();
				open();
			});
		}

		node.addEventListener('keydown', function (ev) {
			if (ev.key === 'Enter') {
				ev.preventDefault();
				select();
				open();
			}
		});

		node.addEventListener('contextmenu', function (ev) {
			ev.preventDefault();
			select();
			self.show_context_menu(ev, item);
		});

		return node;
	},

	/* ---------------- 打开文件 ---------------- */

	/*
	 * 文本查看/编辑。
	 * - 虚拟文件（/proc /sys /dev）只读：后端用 timeout 子进程读取，界面不提供保存。
	 * - 内容被截断（超过 2MB）时也不提供保存，避免把前 2MB 写回去毁掉原文件。
	 * - 「自动换行」复选框：默认开启（等价 textarea 默认的软换行）；取消后设 wrap="off"
	 *   并允许横向滚动，长行不会在视口边缘被折断，便于查看对齐的配置/日志。
	 *   用户上次的选择记在 localStorage，下次打开沿用。
	 * - 语法着色：高亮层 pre 与透明 textarea 叠加（textarea 负责输入/光标/选择，
	 *   pre 负责显示着色文本）。两层字体、行高、内边距、tab-size、换行方式完全一致；
	 *   textarea 滚动时同步 pre 的 scrollTop/scrollLeft，保证对齐。
	 * - JSON 美化：合法 JSON 先按 2 空格缩进格式化显示（保存即写回格式化文本）；
	 *   带注释的 JSONC 或语法错误保持原文，只做着色。
	 */
	open_text: function (item) {
		var self = this;

		callReadText(item.path).then(function (res) {
			if (!res || res.code !== 0) {
				ui.addNotification(null, E('p', {}, (res && res.message) || _('Failed')), 'danger');
				return;
			}

			var data = res.data;

			if (data.binary) {
				self.open_binary(item);
				return;
			}

			var readonly = !!data.truncated || !!data.virtual || !!item.virtual;
			var ext = String(item.ext || '').toLowerCase();

			var content = data.content;
			var json_formatted = false;
			if (ext === 'json' && !data.truncated) {
				var pretty = format_json_text(content);
				if (pretty != null && pretty !== content) {
					content = pretty;
					json_formatted = true;
				}
			}

			var area = E('textarea', {
				'id': 'fm_text_editor',
				'class': 'fm-code-input',
				'spellcheck': 'false',
				'autocapitalize': 'off',
				'autocomplete': 'off',
				'autocorrect': 'off',
				'readonly': readonly ? 'readonly' : null
			});
			area.value = content;

			var pre = E('pre', {
				'id': 'fm_text_highlight',
				'class': 'fm-code-highlight',
				'aria-hidden': 'true'
			});

			var HL_LIMIT = 512 * 1024;

			/*
			 * 着色层与输入层对齐：textarea 出现滚动条时 clientWidth 会变小，
			 * 若 pre 仍是 width:100%，换行宽度就与 textarea 不一致。这里把 pre 的
			 * 宽度同步为 textarea 的 clientWidth（含 padding、不含滚动条），
			 * 两层字体/行高/内边距/tab-size 相同，换行位置就一致。
			 */
			function fit() {
				var w = area.clientWidth;
				if (w > 0)
					pre.style.width = w + 'px';
				sync_scroll();
			}

			function paint() {
				if (area.value.length > HL_LIMIT)
					pre.textContent = area.value;
				else
					pre.innerHTML = highlight_text(area.value, ext);
			}
			paint();

			var paint_timer = null;
			area.addEventListener('input', function () {
				if (paint_timer)
					clearTimeout(paint_timer);
				paint_timer = setTimeout(function () {
					paint_timer = null;
					paint();
					fit();
				}, 120);
			});

			function sync_scroll() {
				pre.scrollTop = area.scrollTop;
				pre.scrollLeft = area.scrollLeft;
			}
			area.addEventListener('scroll', sync_scroll);

			if (typeof window.ResizeObserver === 'function') {
				try { new window.ResizeObserver(fit).observe(area); } catch (e) {}
			}
			window.addEventListener('resize', fit);

			var wrap_box = E('input', {
				'type': 'checkbox',
				'id': 'fm_text_wrap',
				'class': 'fm-text-wrap-check'
			});

			var stored_wrap = null;
			try { stored_wrap = window.localStorage.getItem('fm_text_wrap'); } catch (e) { stored_wrap = null; }
			wrap_box.checked = stored_wrap !== '0';

			function apply_wrap() {
				if (wrap_box.checked) {
					area.setAttribute('wrap', 'soft');
					area.style.whiteSpace = 'pre-wrap';
					area.style.overflowX = '';
					pre.style.whiteSpace = 'pre-wrap';
					pre.style.overflowX = '';
				}
				else {
					area.setAttribute('wrap', 'off');
					area.style.whiteSpace = 'pre';
					area.style.overflowX = 'auto';
					pre.style.whiteSpace = 'pre';
					pre.style.overflowX = '';
				}
				sync_scroll();
				fit();
			}

			wrap_box.addEventListener('change', function () {
				apply_wrap();
				try { window.localStorage.setItem('fm_text_wrap', wrap_box.checked ? '1' : '0'); } catch (e) {}
			});

			var wrap_label = E('label', {
				'class': 'fm-text-wrap-toggle',
				'for': 'fm_text_wrap'
			}, [ wrap_box, E('span', {}, _('Wrap lines')) ]);

			var editor = E('div', { 'class': 'fm-code-editor' }, [ pre, area ]);
			apply_wrap();
			fit();

			var tip = item.path;
			if (data.truncated)
				tip += '  (' + _('Content truncated') + ')';
			if (readonly && !data.truncated)
				tip += '  (' + _('Read-only') + ')';
			if (json_formatted)
				tip += '  (' + _('JSON formatted') + ')';

			var buttons = [ E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close')) ];

			if (!readonly) {
				buttons.push(' ');
				buttons.push(E('button', {
					'class': 'cbi-button cbi-button-apply',
					'click': function () {
						callSaveText(item.path, area.value).then(function (r) {
							if (r && r.code === 0) {
								ui.hideModal();
								ui.addNotification(null, E('p', {}, _('Saved')), 'info');
							}
							else {
								ui.addNotification(null, E('p', {}, (r && r.message) || _('Failed')), 'danger');
							}
						});
					}
				}, _('Save')));
			}

			ui.showModal(item.name, [
				E('p', {}, tip),
				editor,
				E('div', { 'class': 'fm-text-actions' }, [
					wrap_label,
					E('div', { 'class': 'fm-text-buttons' }, buttons)
				])
			]);
		});
	},

	/*
	 * 二进制预览：只读文件头（后端上限 4KB，毫秒级返回）。
	 * 之前一次读 128KB 再转十六进制，实测 64KB 要 10 秒、112KB 超 30 秒，
	 * 大的二进制（/bin/busybox 421KB）根本打不开；现在固定只预览前 4KB。
	 */
	open_binary: function (item) {
		var self = this;

		callReadBinary(item.path, 0).then(function (res) {
			if (!res || res.code !== 0) {
				ui.addNotification(null, E('p', {}, (res && res.message) || _('Failed')), 'danger');
				return;
			}

			var data = res.data;
			var hex = data.hex || '';
			var lines = [];

			for (var off = 0; off < hex.length; off += 32) {
				var chunk = hex.substring(off, off + 32);
				var text = '';

				for (var i = 0; i < chunk.length; i += 2) {
					var byte = parseInt(chunk.substring(i, i + 2), 16);
					text += (byte >= 32 && byte < 127) ? String.fromCharCode(byte) : '.';
				}

				lines.push(
					('0000000' + (data.offset + off / 2).toString(16)).slice(-8) + '  ' +
					chunk.match(/.{1,2}/g).join(' ') + '  ' + text
				);
			}

			var more = data.size > data.bytes
				? E('p', { 'class': 'fm-binary-tip' }, _('Showing first %s of %s').format(format_size(data.bytes), format_size(data.size)))
				: null;

			ui.showModal(item.name, [
				E('p', {}, item.path + '  (' + format_size(data.size) + ')'),
				more,
				E('pre', {
					'style': 'max-height:60vh;overflow:auto;font-family:Consolas,monospace;font-size:12px',
					'class': 'fm-binary'
				}, lines.join('\n') || _('Nothing here yet.')),
				E('div', { 'class': 'right' }, [
					E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close')),
					' ',
					E('button', {
						'class': 'cbi-button cbi-button-action',
						'click': function () { self.do_download(item); }
					}, _('Download'))
				])
			]);
		});
	},

	/*
	 * 打开分派：不同类型走不同路径，不再让所有非文本文件都去调会超时的 read_binary。
	 *   目录 → 进入；设备/FIFO/socket → 提示设备节点；断链 → 提示已失效；
	 *   虚拟文件（/proc /sys /dev）→ 只读文本查看（后端带 timeout 保护）；
	 *   文本类 → 文本编辑器；图片/PDF/视频 → 提示暂不支持预览（可下载）；
	 *   软件包 → 提示不提供安装；其余（二进制/无扩展名可执行文件）→ 十六进制预览前 4KB。
	 */
	open_item: function (item) {
		var self = this;

		if (item.type === 'directory') {
			self.refresh(item.path);
			return;
		}

		/*
		 * 设备节点/FIFO 不能当普通文件读（读 /dev/null 会立刻 EOF，
		 * 读 /dev/console 或 FIFO 会阻塞）。右键「打开」与双击走同一入口，
		 * 都只弹属性说明，不能落到 open_binary。
		 */
		if (item.special) {
			ui.addNotification(null, E('p', {},
				_('Device') + ' — ' + item.path + ' (' + item.special + ')'), 'info');
			return;
		}

		if (item.is_link && item.link_broken) {
			ui.addNotification(null, E('p', {},
				_('Broken link') + ' — ' + item.path), 'info');
			return;
		}

		/* 虚拟文件系统里的文件（/proc /sys /dev）：只读文本查看 */
		if (item.virtual) {
			self.open_text(item);
			return;
		}

		if (item.preview === 'text') {
			self.open_text(item);
			return;
		}

		if (item.preview === 'image' || item.preview === 'pdf' || item.preview === 'video') {
			self.open_preview(item);
			return;
		}

		if (item.preview === 'package') {
			ui.showModal(item.name, [
				E('p', {}, item.path + '  (' + format_size(item.size) + ')'),
				E('p', {}, _('Package installation is not available in this view yet.')),
				E('div', { 'class': 'right' }, [
					E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close')),
					' ',
					E('button', {
						'class': 'cbi-button cbi-button-action',
						'click': function () { self.do_download(item); }
					}, _('Download'))
				])
			]);
			return;
		}

		self.open_binary(item);
	},

	/*
	 * 图片/PDF/视频：浏览器要自己发 Range 请求拿流，走 RPC 拿不到流式响应，
	 * 目前不提供内嵌预览，给提示 + 下载入口。
	 */
	open_preview: function (item) {
		var self = this;

		ui.showModal(item.name, [
			E('p', {}, item.path + '  (' + format_size(item.size) + ')'),
			E('p', {}, _('Binary preview is not available in this view yet.')),
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close')),
				' ',
				E('button', {
					'class': 'cbi-button cbi-button-action',
					'click': function () { self.do_download(item); }
				}, _('Download'))
			])
		]);
	},

	/* ---------------- 右键菜单 ---------------- */

	/*
	 * 视口内夹紧：优先向右下展开；右侧/下方放不下时先翻转，再夹紧到视口内。
	 * 菜单挂 body、position:fixed，视口坐标即页面坐标，无需加滚动偏移。
	 */
	position_context_menu: function (menu, x, y) {
		var gap = 8;
		var vw = window.innerWidth || document.documentElement.clientWidth || 0;
		var vh = window.innerHeight || document.documentElement.clientHeight || 0;

		menu.style.left = '0px';
		menu.style.top = '0px';
		menu.style.visibility = 'hidden';
		menu.style.display = 'block';

		/*
		 * 用 offsetWidth/offsetHeight 取布局尺寸：getBoundingClientRect 会把入场动画的
		 * scale 也算进去，尺寸偏小会让夹紧结果在右/下边缘多出几像素。
		 */
		var width = menu.offsetWidth;
		var height = menu.offsetHeight;
		var left = x;
		var top = y;

		if (left + width > vw - gap)
			left = x - width;
		if (top + height > vh - gap)
			top = y - height;

		left = Math.max(gap, Math.min(left, vw - width - gap));
		top = Math.max(gap, Math.min(top, vh - height - gap));

		menu.style.left = Math.round(left) + 'px';
		menu.style.top = Math.round(top) + 'px';
		menu.style.visibility = '';
	},

	show_context_menu: function (ev, item) {
		var self = this;
		var old = document.getElementById('fm_ctx_menu');

		if (old)
			old.parentNode.removeChild(old);

		/*
		 * 菜单项分四组，组间用分隔线：操作（打开/下载…）｜ 新建（仅目录）｜ 整理（复制到/移动到/压缩/解压）｜ 属性/重命名/权限/删除。
		 * 删除项标 .is-danger，样式里用危险色区分。
		 */
		var groups = [];
		var is_dir = item.type === 'directory';

		if (is_dir) {
			groups.push([
				[ _('Open'), function () { self.refresh(item.path); }, false ]
			]);
			groups.push([
				[ _('Upload files'), function () { self.do_upload(item.path); }, false ],
				[ _('New folder'), function () { self.prompt_create(item.path, 'dir'); }, false ],
				[ _('New file'), function () { self.prompt_create(item.path, 'file'); }, false ]
			]);
			groups.push([
				[ _('Copy to'), function () { self.prompt_transfer(item, false); }, false ],
				[ _('Move to'), function () { self.prompt_transfer(item, true); }, false ],
				[ _('Compress'), function () { self.do_archive(item); }, false ]
			]);
		}
		else {
			groups.push([
				[ _('Open'), function () { self.open_item(item); }, false ],
				[ _('Download'), function () { self.do_download(item); }, false ]
			]);
			groups.push([
				[ _('Copy to'), function () { self.prompt_transfer(item, false); }, false ],
				[ _('Move to'), function () { self.prompt_transfer(item, true); }, false ]
			]);
			if (/\.(tar\.gz|tgz|zip)$/i.test(item.name))
				groups[1].push([ _('Extract'), function () { self.do_extract(item); }, false ]);
			groups[1].push([ _('Compress'), function () { self.do_archive(item); }, false ]);
		}

		groups.push([
			[ _('Properties'), function () { self.show_properties(item); }, false ],
			[ _('Rename'), function () { self.prompt_rename(item); }, false ],
			[ _('Permissions'), function () { self.prompt_chmod(item); }, false ],
			[ _('Delete'), function () { self.confirm_delete(item); }, true ]
		]);

		var close = function () {
			if (menu && menu.parentNode)
				menu.parentNode.removeChild(menu);
			document.removeEventListener('mousedown', on_down, true);
			document.removeEventListener('keydown', on_key, true);
			window.removeEventListener('resize', close);
			window.removeEventListener('scroll', on_scroll, true);
		};

		/* 点在菜单外或按 Esc 关闭；点菜单内交给按钮 click 处理 */
		var on_down = function (e) {
			if (menu && menu.contains(e.target))
				return;
			close();
		};

		var on_key = function (e) {
			if (e.key === 'Escape') {
				e.preventDefault();
				close();
			}
		};

		/* 列表滚动或窗口尺寸变化后菜单位置会错位，直接关闭 */
		var on_scroll = function (e) {
			if (menu && e.target && menu.contains(e.target))
				return;
			close();
		};

		var menu_nodes = [];
		groups.forEach(function (group, gi) {
			if (gi > 0)
				menu_nodes.push(E('div', { 'class': 'fm-context-menu-separator', 'role': 'separator' }));
			group.forEach(function (entry) {
				menu_nodes.push(E('button', {
					'type': 'button',
					'role': 'menuitem',
					'class': 'fm-context-menu-item' + (entry[2] ? ' is-danger' : ''),
					'click': function () {
						close();
						entry[1]();
					}
				}, E('span', {}, entry[0])));
			});
		});

		var menu = E('div', {
			'id': 'fm_ctx_menu',
			'class': 'fm-context-menu',
			'role': 'menu'
		}, menu_nodes);

		document.body.appendChild(menu);
		this.position_context_menu(menu, ev.clientX, ev.clientY);

		document.addEventListener('mousedown', on_down, true);
		document.addEventListener('keydown', on_key, true);
		window.addEventListener('resize', close);
		window.addEventListener('scroll', on_scroll, true);
	},

	/* ---------------- 操作对话框 ---------------- */

	prompt_create: function (dir, kind) {
		var self = this;
		var input = E('input', { 'class': 'cbi-input-text', 'type': 'text', 'style': 'width:100%' });

		ui.showModal(kind === 'dir' ? _('New folder') : _('New file'), [
			E('p', {}, dir),
			input,
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Cancel')),
				' ',
				E('button', {
					'class': 'cbi-button cbi-button-apply',
					'click': function () {
						var name = input.value.trim();
						var call = kind === 'dir' ? callCreateDirectory : callCreateFile;

						call(dir, name).then(function (r) {
							if (r && r.code === 0) {
								ui.hideModal();
								self.refresh(dir);
							}
							else {
								ui.addNotification(null, E('p', {}, (r && r.message) || _('Failed')), 'danger');
							}
						});
					}
				}, _('Create'))
			])
		]);

		input.focus();
	},

	prompt_rename: function (item) {
		var self = this;
		var input = E('input', {
			'class': 'cbi-input-text',
			'type': 'text',
			'style': 'width:100%',
			'value': item.name
		});

		ui.showModal(_('Rename'), [
			E('p', {}, item.path),
			input,
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Cancel')),
				' ',
				E('button', {
					'class': 'cbi-button cbi-button-apply',
					'click': function () {
						callRename(item.path, input.value.trim()).then(function (r) {
							if (r && r.code === 0) {
								ui.hideModal();
								self.refresh(self.__state.path);
							}
							else {
								ui.addNotification(null, E('p', {}, (r && r.message) || _('Failed')), 'danger');
							}
						});
					}
				}, _('Rename'))
			])
		]);

		input.focus();
		input.select();
	},

	/*
	 * 权限修改：用复选框矩阵代替直接输入数字，一眼能看出 rwx 对应什么权限。
	 *   - 三行：所有者 / 组 / 其他；三列：读 / 写 / 执行
	 *   - 另加特殊位：SUID / SGID / Sticky（4 位八进制的第一位）
	 *   - 底部实时显示等价的 ls -l 风格权限与 4 位八进制
	 * 符号链接：Linux 上 chmod 会作用到目标，后端已拒绝，这里直接禁用并说明。
	 */
	prompt_chmod: function (item) {
		var self = this;
		var raw = String(item.mode || '0644').trim();
		if (!/^[0-7]{3,4}$/.test(raw))
			raw = '0644';
		if (raw.length === 3)
			raw = '0' + raw;

		var special = parseInt(raw.charAt(0), 8) || 0;
		var owner = parseInt(raw.charAt(1), 8) || 0;
		var group = parseInt(raw.charAt(2), 8) || 0;
		var other = parseInt(raw.charAt(3), 8) || 0;

		var bits = [
			[ 'owner', 'r', 4, owner ], [ 'owner', 'w', 2, owner ], [ 'owner', 'x', 1, owner ],
			[ 'group', 'r', 4, group ], [ 'group', 'w', 2, group ], [ 'group', 'x', 1, group ],
			[ 'other', 'r', 4, other ], [ 'other', 'w', 2, other ], [ 'other', 'x', 1, other ],
			[ 'special', 'setuid', 4, special ], [ 'special', 'setgid', 2, special ], [ 'special', 'sticky', 1, special ]
		];

		var is_link = !!item.is_link;
		var inputs = {};

		function build_mode() {
			var o = 0, g = 0, t = 0, s = 0;
			bits.forEach(function (b) {
				var checked = inputs[b[0] + '-' + b[1]].checked;
				if (!checked)
					return;
				if (b[0] === 'owner') o |= b[2];
				else if (b[0] === 'group') g |= b[2];
				else if (b[0] === 'other') t |= b[2];
				else s |= b[2];
			});
			return '' + s + o + g + t;
		}

		function preview_mode() {
			var mode = build_mode();
			var node = document.getElementById('fm_perm_preview');
			if (node)
				node.textContent = format_mode({ mode: mode, type: item.type, special: item.special });
		}

		function row(label, prefix, cells) {
			return E('tr', {}, [
				E('td', { 'class': 'fm-perm-label' }, label)
			].concat(cells.map(function (cell) {
				return E('td', { 'class': 'fm-perm-cell' }, cell);
			})));
		}

		function checkbox(key, checked, disabled) {
			var box = E('input', {
				'type': 'checkbox',
				'class': 'fm-perm-check',
				'data-bit': key,
				'disabled': disabled ? 'disabled' : null
			});
			box.checked = !!checked;
			box.addEventListener('change', preview_mode);
			inputs[key] = box;
			return box;
		}

		var matrix = E('table', { 'class': 'fm-perm-table' }, [
			E('thead', {}, E('tr', {}, [
				E('th', {}, ''),
				E('th', {}, _('Read permission')),
				E('th', {}, _('Write permission')),
				E('th', {}, _('Execute permission'))
			])),
			E('tbody', {}, [
				row(_('File owner'), 'owner', [
					checkbox('owner-r', owner & 4, is_link),
					checkbox('owner-w', owner & 2, is_link),
					checkbox('owner-x', owner & 1, is_link)
				]),
				row(_('Group'), 'group', [
					checkbox('group-r', group & 4, is_link),
					checkbox('group-w', group & 2, is_link),
					checkbox('group-x', group & 1, is_link)
				]),
				row(_('Others'), 'other', [
					checkbox('other-r', other & 4, is_link),
					checkbox('other-w', other & 2, is_link),
					checkbox('other-x', other & 1, is_link)
				])
			])
		]);

		var specials = E('div', { 'class': 'fm-perm-specials' }, [
			E('label', { 'class': 'fm-perm-special' }, [ checkbox('special-setuid', special & 4, is_link), E('span', {}, 'SUID') ]),
			E('label', { 'class': 'fm-perm-special' }, [ checkbox('special-setgid', special & 2, is_link), E('span', {}, 'SGID') ]),
			E('label', { 'class': 'fm-perm-special' }, [ checkbox('special-sticky', special & 1, is_link), E('span', {}, 'Sticky') ])
		]);

		var preview = E('div', { 'class': 'fm-perm-preview' }, [
			E('span', { 'class': 'fm-perm-preview-label' }, _('Octal')),
			E('code', { 'id': 'fm_perm_preview', 'class': 'fm-perm-preview-value' }, format_mode(item))
		]);

		var body = [];
		body.push(E('p', { 'class': 'fm-perm-path' }, item.path));
		if (is_link)
			body.push(E('p', { 'class': 'fm-alert-inline' }, _('Cannot change permissions of a symbolic link')));
		body.push(matrix);
		body.push(specials);
		body.push(preview);

		ui.showModal(_('Permissions'), body.concat([
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Cancel')),
				' ',
				E('button', {
					'class': 'cbi-button cbi-button-apply',
					'disabled': is_link ? 'disabled' : null,
					'click': function () {
						var mode = build_mode();
						callChmod(item.path, mode).then(function (r) {
							if (r && r.code === 0) {
								ui.hideModal();
								ui.addNotification(null, E('p', {}, _('Permissions updated')), 'info');
								self.refresh(self.__state.path);
							}
							else {
								ui.addNotification(null, E('p', {}, (r && r.message) || _('Failed')), 'danger');
							}
						});
					}
				}, _('Save'))
			])
		]));

		preview_mode();
	},

	/*
	 * 下载：分块拉取（read_chunk），拼成 Blob 后触发浏览器保存。
	 * 不直接挂 /cgi-bin 的文件直出，是因为那需要额外的 uhttpd 路由与 ACL。
	 */
	do_download: function (item) {
		var self = this;
		var chunk = 131072;
		var blobs = [];

		function step(offset) {
			return callReadChunk(item.path, offset, chunk).then(function (res) {
				if (!res || res.code !== 0) {
					ui.addNotification(null, E('p', {}, (res && res.message) || _('Download failed')), 'danger');
					return;
				}

				var data = res.data;
				var raw = atob(data.data || '');
				var arr = new Uint8Array(raw.length);
				for (var i = 0; i < raw.length; i++)
					arr[i] = raw.charCodeAt(i);
				blobs.push(arr);

				var next = offset + data.bytes;
				if (data.bytes > 0 && next < data.size)
					return step(next);

				var blob = new Blob(blobs, { type: 'application/octet-stream' });
				var url = URL.createObjectURL(blob);
				var a = document.createElement('a');
				a.href = url;
				a.download = item.name;
				document.body.appendChild(a);
				a.click();
				setTimeout(function () {
					URL.revokeObjectURL(url);
					if (a.parentNode) a.parentNode.removeChild(a);
				}, 1000);
			});
		}

		return step(0);
	},

	/* 上传：把 File 读成 base64 分块写入，append 逐块拼接 */
	do_upload: function (target_dir) {
		var self = this;
		var input = document.getElementById('fm_upload_file');
		if (!input) return;

		input.onchange = function () {
			var files = Array.prototype.slice.call(this.files || []);
			if (!files.length) return;

			var chain = Promise.resolve();
			files.forEach(function (file) {
				chain = chain.then(function () {
					return file.arrayBuffer().then(function (buf) {
						var bytes = new Uint8Array(buf);
						var step = 0, chunk = 131072, first = true;

						function writeChunk() {
							if (step >= bytes.length) {
								/*
								 * 0 字节文件也必须调一次 write_chunk（data 为空、append=false），
								 * 否则后端永远不会创建这个文件。非空文件最后一块写完后直接结束，
								 * 由外层 chain 统一 refresh 一次。
								 */
								if (first)
									return callWriteChunk(target_dir + '/' + file.name, '', false).then(function (res) {
										if (!res || res.code !== 0)
											ui.addNotification(null, E('p', {}, (res && res.message) || _('Upload failed')), 'danger');
									});
								return Promise.resolve();
							}
							var slice = bytes.subarray(step, step + chunk);
							var bin = '';
							for (var i = 0; i < slice.length; i++)
								bin += String.fromCharCode(slice[i]);

							return callWriteChunk(target_dir + '/' + file.name, btoa(bin), !first).then(function (res) {
								if (!res || res.code !== 0) {
									ui.addNotification(null, E('p', {}, (res && res.message) || _('Upload failed')), 'danger');
									return;
								}
								step += slice.length;
								first = false;
								return writeChunk();
							});
						}

						return writeChunk();
					});
				});
			});

			chain.then(function () {
				input.value = '';
				self.refresh(target_dir);
			});
		};

		input.click();
	},

	/* 复制/移动对话框：输入目标目录 */
	prompt_transfer: function (item, move) {
		var self = this;
		var input = E('input', {
			'class': 'cbi-input-text',
			'type': 'text',
			'style': 'width:100%',
			'value': self.__state.path
		});

		ui.showModal(move ? _('Move to') : _('Copy to'), [
			E('p', {}, item.path),
			input,
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Cancel')),
				' ',
				E('button', {
					'class': 'cbi-button cbi-button-apply',
					'click': function () {
						var raw_dest = input.value.trim();
						if (!raw_dest || raw_dest.charAt(0) !== '/') {
							ui.addNotification(null, E('p', {}, _('Invalid path')), 'danger');
							return;
						}
						var dest_dir = raw_dest.replace(/\/+$/, '') || '/';
						var dest = dest_dir === '/' ? '/' + item.name : dest_dir + '/' + item.name;

						callCopyMove(item.path, dest, move).then(function (r) {
							if (r && r.code === 0) {
								ui.hideModal();
								self.refresh(self.__state.path);
							}
							else {
								ui.addNotification(null, E('p', {}, (r && r.message) || _('Failed')), 'danger');
							}
						});
					}
				}, move ? _('Move') : _('Copy'))
			])
		]);

		input.focus();
		input.select();
	},

	/* 压缩：把选中项打成 tar.gz 放到当前目录 */
	do_archive: function (item) {
		var self = this;
		var base = self.__state.path.replace(/\/+$/, '');
		var dest = (base === '/' ? '' : base) + '/' + (item.name || 'archive') + '.tar.gz';

		callArchive([ item.path ], dest).then(function (r) {
			if (r && r.code === 0) {
				ui.addNotification(null, E('p', {}, _('Compressed')), 'info');
				self.refresh(self.__state.path);
			}
			else {
				ui.addNotification(null, E('p', {}, (r && r.message) || _('Failed')), 'danger');
			}
		});
	},

	/* 解压到当前目录 */
	do_extract: function (item) {
		var self = this;

		callExtract(item.path, self.__state.path).then(function (r) {
			if (r && r.code === 0) {
				ui.addNotification(null, E('p', {}, _('Extracted')), 'info');
				self.refresh(self.__state.path);
			}
			else {
				ui.addNotification(null, E('p', {}, (r && r.message) || _('Failed')), 'danger');
			}
		});
	},

	/* 属性：展示路径、大小、类型、权限、所有者、组、修改时间 */
	show_properties: function (item) {
		var rows = [
			[ _('Name'), item.name ],
			[ _('Path'), item.path ],
			[ _('Size'), item.type === 'directory' ? '-' : format_size(item.size) ],
			[ _('Permissions'), format_mode(item) ],
			[ _('File owner'), item.owner || '-' ],
			[ _('Group'), item.group || '-' ],
			[ _('Modified'), format_time(item.mtime) ],
			[ _('Type'), file_type_info(item).label ]
		];

		if (item.is_link)
			rows.push([ _('Link target'), item.link_target || '?' ]);

		ui.showModal(item.name, [
			E('table', { 'class': 'table' }, rows.map(function (row) {
				return E('tr', { 'class': 'tr' }, [
					E('td', { 'class': 'td', 'style': 'width:30%' }, E('strong', {}, row[0])),
					E('td', { 'class': 'td' }, row[1])
				]);
			})),
			E('div', { 'class': 'right' },
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close')))
		]);
	},

	confirm_delete: function (item) {
		var self = this;

		ui.showModal(_('Delete'), [
			E('p', {}, _('Delete %s ?').format(item.name)),
			E('p', { 'class': 'alert-message warning' }, item.path),
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Cancel')),
				' ',
				E('button', {
					'class': 'cbi-button cbi-button-remove',
					'click': function () {
						callDelete(item.path).then(function (r) {
							if (r && r.code === 0) {
								ui.hideModal();
								self.refresh(self.__state.path);
							}
							else {
								ui.addNotification(null, E('p', {}, (r && r.message) || _('Failed')), 'danger');
							}
						});
					}
				}, _('Delete'))
			])
		]);
	},

	/* ---------------- 页面骨架 ---------------- */

	/*
	 * 样式表只插一次；LuCI 的 require 会把 file.file 当成 JS 模块，所以只能手动加载。
	 *
	 * 不能直接用 <link href="file/file.css">：uhttpd 对静态文件不发 Cache-Control，
	 * 而 Last-Modified 是镜像构建时间，换 apk 不会改变它；URL 里又没有版本参数，
	 * 浏览器会一直命中旧缓存的 file.css，导致新 JS 配旧 CSS（表头错位、选中竖条压图标）。
	 * 这里用 no-store 取回最新 CSS 文本再注入 <style>，确保与当前 JS 同版本生效。
	 */
	ensure_stylesheet: function () {
		if (document.getElementById('fm-stylesheet'))
			return;

		var style = document.createElement('style');
		style.id = 'fm-stylesheet';
		document.head.appendChild(style);

		fetch(L.resource('file/file.css') + '?v=' + Date.now(), { cache: 'no-store' })
			.then(function (response) {
				if (!response.ok)
					throw new Error('stylesheet ' + response.status);
				return response.text();
			})
			.then(function (css) {
				style.textContent = css;
			})
			.catch(function () {
				/* 取不到时退回普通 <link>，至少不阻塞页面 */
				var link = document.createElement('link');
				link.rel = 'stylesheet';
				link.href = L.resource('file/file.css');
				document.head.appendChild(link);
			});
	},

	render: function () {
		var self = this;
		var state = this.__state;

		this.ensure_stylesheet();

		var path_input = E('input', {
			'id': 'fm_path_input',
			'type': 'text',
			'class': 'fm-path-input',
			'readonly': 'readonly',
			'spellcheck': 'false',
			'value': state.path
		});

		path_input.addEventListener('focus', function () { this.select(); });
		path_input.addEventListener('click', function () { this.select(); });

		var file_input = E('input', {
			'id': 'fm_upload_file',
			'type': 'file',
			'multiple': 'multiple',
			'style': 'display:none'
		});

		return E('div', { 'class': 'fm-page' }, [
			E('h2', { 'name': 'content' }, _('File management')),

			E('div', { 'class': 'fm-toolbar' }, [
				E('div', { 'class': 'fm-address' }, path_input),
				E('button', {
					'class': 'cbi-button cbi-button-action',
					'title': _('Upload files'),
					'click': function () { self.do_upload(state.path); }
				}, E('img', {
					'src': icon_url('upload'),
					'style': 'width:16px;height:16px;vertical-align:middle;filter:none',
					'alt': ''
				})),
				file_input
			]),

			E('div', { 'id': 'fm_content', 'class': 'fm-content' }, this.render_list())
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
