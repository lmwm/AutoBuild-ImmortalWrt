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

var callExecuteScript = rpc.declare({
	object: 'filemgmt',
	method: 'execute_script',
	params: [ 'path' ],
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

var callPackageInstallStart = rpc.declare({
	object: 'filemgmt',
	method: 'package_install_start',
	params: [ 'path' ],
	expect: { '': {} }
});

var callPackageInstallStatus = rpc.declare({
	object: 'filemgmt',
	method: 'package_install_status',
	params: [ 'task_id' ],
	expect: { '': {} }
});

/* ---------------- 图标 ---------------- */

/*
 * 图标全部为内联 SVG（纯色描边，stroke="currentColor"），直接随 DOM 渲染：
 * - 图标数据内嵌在本文件，不再为每个图标单独发 HTTP 请求，手机慢网刷新时不会延迟或逐个弹出；
 * - 内联 SVG 的 currentColor 会继承 CSS color，目录/链接/断链按主题着色，暗色模式也正确；
 * - 与 resources/filemanage/icons/*.svg 同源（verify.sh 校验两者路径一致）；
 * - 源 SVG 原先多条子路径用 | 连接（非法路径数据，浏览器只画第一段），已改为合法 M 子路径。
 * 链接优先判定：链接到目录 folder_link、链接到文件 link、断链 link_broken。
 * 其余按文件具体类型取图标（文件夹 / 图片 / 视频 / 音频 / PDF / 压缩包 / 软件包 / 脚本 / 配置 / 文本 / 设备 / 普通文件）。
 */
var ICON_SVG = {
	'archive': { vb: '0 0 48 48', sw: '2.2', paths: [
		'M8 3h16l8 8v26a2 2 0 01-2 2H8a2 2 0 01-2-2V5a2 2 0 012-2zM24 3v10h8M17 20h6M17 26h6M17 32h6'
	] },
	'audio': { vb: '0 0 48 48', sw: '2.2', paths: [
		'M8 3h16l8 8v26a2 2 0 01-2 2H8a2 2 0 01-2-2V5a2 2 0 012-2zM24 3v10h8M17 34V23l13-2v11M17 34a3 3 0 11-6 0 3 3 0 016 0zM30 32a3 3 0 11-6 0 3 3 0 016 0z'
	] },
	'config': { vb: '0 0 48 48', sw: '2.2', paths: [
		'M8 3h16l8 8v26a2 2 0 01-2 2H8a2 2 0 01-2-2V5a2 2 0 012-2zM24 3v10h8M12 22h9M27 22h9M12 28h3M21 28h15M12 34h11M29 34h7',
		'M21 22m-2 0a2 2 0 104 0a2 2 0 10-4 0M25 28m-2 0a2 2 0 104 0a2 2 0 10-4 0M25 34m-2 0a2 2 0 104 0a2 2 0 10-4 0'
	] },
	'device': { vb: '0 0 48 48', sw: '2.2', paths: [
		'M14 14h20v20H14zM19 14V8M24 14V8M29 14V8M19 34v6M24 34v6M29 34v6M14 19H8M14 24H8M14 29H8M34 19h6M34 24h6M34 29h6'
	] },
	'file': { vb: '0 0 48 48', sw: '2.2', paths: [
		'M8 3h16l8 8v26a2 2 0 01-2 2H8a2 2 0 01-2-2V5a2 2 0 012-2zM24 3v10h8'
	] },
	'folder': { vb: '0 0 48 48', sw: '2.2', paths: [
		'M6 12a3 3 0 013-3h9l3 4h14a3 3 0 013 3v18a3 3 0 01-3 3H9a3 3 0 01-3-3z'
	] },
	'folder_dir': { vb: '0 0 48 48', sw: '2.2', paths: [
		'M6 12a3 3 0 013-3h9l3 4h14a3 3 0 013 3v18a3 3 0 01-3 3H9a3 3 0 01-3-3z'
	] },
	'folder_link': { vb: '0 0 48 48', sw: '2.2', paths: [
		'M6 12a3 3 0 013-3h9l3 4h14a3 3 0 013 3v18a3 3 0 01-3 3H9a3 3 0 01-3-3zM22 30a4 4 0 010-6l3-3a4 4 0 016 0M26 24a4 4 0 010 6l-3 3a4 4 0 01-6 0'
	] },
	'image': { vb: '0 0 48 48', sw: '2.2', paths: [
		'M8 3h16l8 8v26a2 2 0 01-2 2H8a2 2 0 01-2-2V5a2 2 0 012-2zM24 3v10h8M12 34l7-8 5 6 3-3 6 5'
	] },
	'link': { vb: '0 0 48 48', sw: '2.2', paths: [
		'M20 28a7 7 0 010-10l5-5a7 7 0 0110 10l-3 3M28 20a7 7 0 010 10l-5 5a7 7 0 01-10-10l3-3'
	] },
	'link_broken': { vb: '0 0 48 48', sw: '2.2', paths: [
		'M20 28a7 7 0 010-10l5-5a7 7 0 0110 10l-3 3M28 20a7 7 0 010 10l-5 5a7 7 0 01-10-10l3-3M12 36l24-24'
	] },
	'package': { vb: '0 0 48 48', sw: '2.2', paths: [
		'M24 5l16 9v20l-16 9-16-9V14zM8 14l16 9 16-9M24 23v20M16 9.5l16 9'
	] },
	'pdf': { vb: '0 0 48 48', sw: '2.2', paths: [
		'M8 3h16l8 8v26a2 2 0 01-2 2H8a2 2 0 01-2-2V5a2 2 0 012-2zM24 3v10h8M13 24h3a3 3 0 010 6h-3zM13 24v12M22 36V24h4a3 3 0 010 6h-4M31 36V24h5'
	] },
	'program': { vb: '0 0 48 48', sw: '2.2', paths: [
		'M14 6h20a2 2 0 012 2v32a2 2 0 01-2 2H14a2 2 0 01-2-2V8a2 2 0 012-2zM18 14h12M18 20h12M18 26h8M18 34l4-3 4 3'
	] },
	'script': { vb: '0 0 48 48', sw: '2.2', paths: [
		'M8 3h16l8 8v26a2 2 0 01-2 2H8a2 2 0 01-2-2V5a2 2 0 012-2zM24 3v10h8M13 22l5 5-5 5M21 32h11'
	] },
	'text': { vb: '0 0 48 48', sw: '2.2', paths: [
		'M8 3h16l8 8v26a2 2 0 01-2 2H8a2 2 0 01-2-2V5a2 2 0 012-2zM24 3v10h8M14 24h16M14 30h16M14 36h10'
	] },
	'upload': { vb: '0 0 24 24', sw: '1.7', paths: [
		'M12 16.2V5.2',
		'M8.4 8.8L12 5.2L15.6 8.8',
		'M5 13.2V18.8H19V13.2'
	] },
	'video': { vb: '0 0 48 48', sw: '2.2', paths: [
		'M8 3h16l8 8v26a2 2 0 01-2 2H8a2 2 0 01-2-2V5a2 2 0 012-2zM24 3v10h8M20 24l8 5-8 5z'
	] }
};

/*
 * 内联 SVG 必须用 createElementNS 创建（createElement 会落到 HTML 命名空间不渲染）；
 * width/height 同时写属性与内联样式，CSS 尚未注入时也不会变成默认 300x150 的巨幅图标。
 */
function make_icon(name, size, cls, extra_style) {
	var def = ICON_SVG[name] || ICON_SVG.file;
	var ns = 'http://www.w3.org/2000/svg';
	var svg = document.createElementNS(ns, 'svg');
	svg.setAttribute('class', cls || '');
	svg.setAttribute('viewBox', def.vb);
	svg.setAttribute('width', String(size));
	svg.setAttribute('height', String(size));
	svg.setAttribute('fill', 'none');
	svg.setAttribute('stroke', 'currentColor');
	svg.setAttribute('stroke-width', def.sw);
	svg.setAttribute('stroke-linecap', 'round');
	svg.setAttribute('stroke-linejoin', 'round');
	svg.setAttribute('aria-hidden', 'true');
	svg.setAttribute('focusable', 'false');
	svg.setAttribute('data-icon', name);
	if (extra_style)
		svg.setAttribute('style', extra_style);
	def.paths.forEach(function (d) {
		var path = document.createElementNS(ns, 'path');
		path.setAttribute('d', d);
		svg.appendChild(path);
	});
	return svg;
}

function icon_name_for(item) {
	if (item.is_link) {
		if (item.link_broken)
			return 'link_broken';
		return item.type === 'directory' ? 'folder_link' : 'link';
	}

	return file_type_info(item).icon || 'file';
}

/*
 * 后端返回的 message 是英文（如 'Target already exists'），po 里已有对应中文译文，
 * 但前端直接显示 res.message 时不会经过翻译函数。统一用本函数取错误文案：
 * 有后端消息先按当前语言翻译，翻译不到（或为空）回退到前端自带的 _() 文案。
 */
function backend_message(res, fallback) {
	var raw = res && res.message;
	if (raw)
		return _(String(raw));
	return fallback;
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

/* 扩展名 → 语言（用于关键字/标签/键名等着色；不在表里的走 auto） */
var HL_EXT_LANG = {
	sh: 'shell', bash: 'shell', ash: 'shell', zsh: 'shell', ksh: 'shell', rc: 'shell',
	conf: 'conf', cfg: 'conf', ini: 'conf', env: 'conf', service: 'conf', socket: 'conf', unit: 'conf', properties: 'conf', toml: 'conf', desktop: 'conf',
	lua: 'lua',
	js: 'js', mjs: 'js', cjs: 'js', jsx: 'js', ts: 'js', tsx: 'js',
	py: 'python', python: 'python', rb: 'python', pl: 'python',
	sql: 'sql',
	c: 'c', h: 'c', cc: 'c', cpp: 'c', cxx: 'c', hpp: 'c', java: 'c', go: 'c', rs: 'c', cs: 'c', swift: 'c', kt: 'c', scala: 'c', php: 'c',
	css: 'css', scss: 'css', less: 'css',
	yaml: 'yaml', yml: 'yaml',
	json: 'json', jsonc: 'json', json5: 'json',
	html: 'html', htm: 'html',
	xml: 'xml', svg: 'xml', xhtml: 'xml', plist: 'xml',
	txt: 'plain', log: 'plain', csv: 'plain', md: 'plain', markdown: 'plain', rst: 'plain'
};

/*
 * 各语言定义：
 *   line  ：行注释前缀；block：块注释 [开始, 结束] 对；
 *   kw    ：关键字；bool：布尔/空值常量（在 kw 里时着色为 bool）；
 *   ci    ：关键字大小写不敏感（SQL）；kv：键=值 / 键: 值 的键着色（conf/yaml/css）；
 *   vars  ：$VAR / ${VAR} 变量着色（shell）；tags：HTML/XML 标签扫描。
 */
var HL_LANGS = {
	shell: {
		line: [ '#' ],
		kw: { if: 1, then: 1, else: 1, elif: 1, fi: 1, for: 1, while: 1, until: 1, do: 1, done: 1, case: 1, esac: 1, in: 1, function: 1, return: 1, local: 1, export: 1, readonly: 1, unset: 1, exit: 1, break: 1, continue: 1, source: 1 },
		bool: { true: 1, false: 1 },
		vars: true
	},
	conf: {
		line: [ '#', ';' ],
		kv: true,
		kw: { true: 1, false: 1, yes: 1, no: 1, on: 1, off: 1, enable: 1, disable: 1 },
		bool: { true: 1, false: 1, yes: 1, no: 1, on: 1, off: 1, enable: 1, disable: 1 }
	},
	lua: {
		line: [ '--' ],
		block: [ [ '--[[', ']]' ] ],
		kw: { and: 1, break: 1, do: 1, else: 1, elseif: 1, end: 1, for: 1, function: 1, goto: 1, if: 1, in: 1, local: 1, not: 1, or: 1, repeat: 1, return: 1, then: 1, until: 1, while: 1 },
		bool: { true: 1, false: 1, nil: 1 }
	},
	js: {
		line: [ '//' ],
		block: [ [ '/*', '*/' ] ],
		kw: { var: 1, let: 1, const: 1, function: 1, return: 1, if: 1, else: 1, for: 1, while: 1, do: 1, switch: 1, case: 1, default: 1, break: 1, continue: 1, new: 1, this: 1, typeof: 1, instanceof: 1, class: 1, extends: 1, import: 1, export: 1, async: 1, await: 1, try: 1, catch: 1, finally: 1, throw: 1, delete: 1, void: 1, in: 1, of: 1 },
		bool: { true: 1, false: 1, null: 1, undefined: 1 }
	},
	python: {
		line: [ '#' ],
		kw: { def: 1, class: 1, if: 1, elif: 1, else: 1, for: 1, while: 1, in: 1, return: 1, import: 1, from: 1, as: 1, with: 1, try: 1, except: 1, finally: 1, raise: 1, lambda: 1, and: 1, or: 1, not: 1, is: 1, pass: 1, break: 1, continue: 1, global: 1, nonlocal: 1, yield: 1, async: 1, await: 1, del: 1, assert: 1 },
		bool: { True: 1, False: 1, None: 1 }
	},
	sql: {
		line: [ '--' ],
		block: [ [ '/*', '*/' ] ],
		kw: { select: 1, from: 1, where: 1, insert: 1, into: 1, values: 1, update: 1, set: 1, delete: 1, create: 1, table: 1, drop: 1, alter: 1, index: 1, join: 1, left: 1, right: 1, inner: 1, outer: 1, on: 1, and: 1, or: 1, not: 1, is: 1, in: 1, like: 1, order: 1, by: 1, group: 1, having: 1, limit: 1, offset: 1, as: 1, distinct: 1, union: 1, all: 1, exists: 1, between: 1, case: 1, when: 1, then: 1, else: 1, end: 1 },
		bool: { null: 1 },
		ci: true
	},
	c: {
		line: [ '//' ],
		block: [ [ '/*', '*/' ] ],
		kw: { int: 1, char: 1, long: 1, short: 1, unsigned: 1, signed: 1, float: 1, double: 1, void: 1, struct: 1, union: 1, enum: 1, typedef: 1, static: 1, const: 1, extern: 1, volatile: 1, register: 1, auto: 1, if: 1, else: 1, for: 1, while: 1, do: 1, switch: 1, case: 1, default: 1, break: 1, continue: 1, return: 1, sizeof: 1, goto: 1 },
		bool: { NULL: 1, true: 1, false: 1 }
	},
	css: {
		block: [ [ '/*', '*/' ] ],
		kv: true
	},
	yaml: {
		line: [ '#' ],
		kv: true,
		kw: { true: 1, false: 1, yes: 1, no: 1, on: 1, off: 1, null: 1 },
		bool: { true: 1, false: 1, yes: 1, no: 1, on: 1, off: 1, null: 1 }
	},
	json: {
		line: [ '//' ],
		block: [ [ '/*', '*/' ] ],
		bool: { true: 1, false: 1, null: 1 }
	},
	html: { tags: true },
	xml: { tags: true },
	plain: {},
	auto: {
		line: [ '//', '#', '--' ],
		block: [ [ '/*', '*/' ], [ '{#', '#}' ], [ '<!--', '-->' ] ]
	}
};

function hl_lang_of(ext) {
	return HL_LANGS[HL_EXT_LANG[String(ext || '').toLowerCase()] || 'auto'] || HL_LANGS.auto;
}

function hl_escape(s) {
	return String(s == null ? '' : s)
		.replace(/&/g, '&amp;')
		.replace(/</g, '&lt;')
		.replace(/>/g, '&gt;')
		.replace(/"/g, '&quot;');
}

/* 当前行到 i 之前是否只有空白（用于 conf/yaml/css 的行首键识别） */
function hl_line_prefix_blank(src, at) {
	var k = at - 1;
	while (k >= 0) {
		var ch = src.charAt(k);
		if (ch === '\n')
			return true;
		if (ch !== ' ' && ch !== '\t' && ch !== '\r')
			return false;
		k--;
	}
	return true;
}

/* CSS 属性键可以出现在行首，也可以紧跟在 { 或 ; 之后（允许空白） */
function hl_css_key_prefix(src, at) {
	var k = at - 1;
	while (k >= 0) {
		var ch = src.charAt(k);
		if (ch === ' ' || ch === '\t' || ch === '\r' || ch === '\n') {
			k--;
			continue;
		}
		return ch === '{' || ch === ';' || ch === '}';
	}
	return true;
}

/*
 * 扫描文本生成 HTML。按扩展名取语言定义（HL_LANGS），支持：
 *   注释（行/块）、字符串（含转义）、数字、JSON 键名、
 *   关键字与布尔常量、conf/yaml/css 行首键、shell $变量、HTML/XML 标签与属性。
 * 任何文本都先经 hl_escape 转义再加 span；未识别的扩展名走 auto，只识别注释/字符串/数字。
 */
function highlight_text(text, ext) {
	var src = String(text == null ? '' : text);
	var lang = hl_lang_of(ext);
	var out = '';
	var i = 0;
	var n = src.length;
	var is_json = lang === HL_LANGS.json;

	function push(cls, raw) {
		if (cls)
			out += '<span class="fm-hl-' + cls + '">' + hl_escape(raw) + '</span>';
		else
			out += hl_escape(raw);
	}

	function starts_with(s, at) {
		return src.substr(at, s.length) === s;
	}

	function skip_string(q) {
		/* 返回字符串结束后的位置（不含引号） */
		var j = q + 1;
		while (j < n) {
			var ch = src.charAt(j);
			if (ch === '\\') {
				j += 2;
				continue;
			}
			if (ch === src.charAt(q)) {
				j++;
				break;
			}
			if (ch === '\n' && src.charAt(q) !== '`')
				break;
			j++;
		}
		return j;
	}

	function match_comment() {
		/* 返回 [结束位置, 是否块注释] 或 null */
		if (lang.tags && starts_with('<!--', i)) {
			var e = src.indexOf('-->', i + 4);
			return [ e < 0 ? n : e + 3 ];
		}
		if (lang.block) {
			for (var bi = 0; bi < lang.block.length; bi++) {
				var pair = lang.block[bi];
				if (starts_with(pair[0], i)) {
					if (pair[0] === '<!--') {
						var e2 = src.indexOf('-->', i + 4);
						return [ e2 < 0 ? n : e2 + 3 ];
					}
					var e3 = src.indexOf(pair[1], i + pair[0].length);
					return [ e3 < 0 ? n : e3 + pair[1].length ];
				}
			}
		}
		if (lang.line) {
			for (var li = 0; li < lang.line.length; li++) {
				if (starts_with(lang.line[li], i)) {
					var nl = src.indexOf('\n', i);
					return [ nl < 0 ? n : nl ];
				}
			}
		}
		return null;
	}

	while (i < n) {
		var c = src.charAt(i);
		var cm = match_comment();
		if (cm) {
			push('comment', src.slice(i, cm[0]));
			i = cm[0];
			continue;
		}

		/* ---- HTML / XML 标签与属性 ---- */
		if (lang.tags && c === '<') {
			var tm = /^<\/?[!?]?[A-Za-z][\w:.-]*/.exec(src.slice(i, i + 100));
			if (tm) {
				/* 无属性的简单标签（<p> </p> <br/>）整体着色 */
				var simple_end = /^[ \t]*\/?>/.exec(src.slice(i + tm[0].length, i + tm[0].length + 6));
				if (simple_end) {
					push('tag', src.slice(i, i + tm[0].length) + simple_end[0]);
					i += tm[0].length + simple_end[0].length;
					continue;
				}
				/* 找标签结束 >（引号内的不算） */
				var j = i + tm[0].length;
				var q = -1;
				while (j < n) {
					var ch2 = src.charAt(j);
					if (q >= 0) {
						if (ch2 === '\\')
							j += 2;
						else if (ch2 === q) { q = -1; j++; }
						else j++;
						continue;
					}
					if (ch2 === '"' || ch2 === "'") { q = ch2; j++; continue; }
					if (ch2 === '>') break;
					j++;
				}
				var tag_end = j < n ? j + 1 : n;
				push('tag', tm[0]);
				var k = i + tm[0].length;
				while (k < tag_end) {
					var ck = src.charAt(k);
					if (ck === '>') { push(null, '>'); k++; break; }
					if (ck === ' ' || ck === '\t' || ck === '\n' || ck === '\r') {
						var ws0 = k;
						while (k < tag_end && /[ \t\n\r]/.test(src.charAt(k))) k++;
						push(null, src.slice(ws0, k));
						continue;
					}
					if (ck === '/' || ck === '=') { push(null, ck); k++; continue; }
					if (ck === '"' || ck === "'") {
						var q0 = k;
						k++;
						while (k < tag_end && src.charAt(k) !== ck) {
							if (src.charAt(k) === '\\') k++;
							k++;
						}
						if (k < tag_end) k++;
						push('string', src.slice(q0, k));
						continue;
					}
					var am = /^[^\s=/>]+/.exec(src.slice(k, tag_end));
					if (!am) { push(null, ck); k++; continue; }
					var after = k + am[0].length;
					var is_attr = /^\s*=/.test(src.slice(after, Math.min(after + 8, tag_end)));
					push(is_attr ? 'attr' : 'string', am[0]);
					k = after;
				}
				i = tag_end;
				continue;
			}
		}

		/* ---- 字符串（内部不解析注释） ---- */
		if (c === '"' || c === "'" || c === '`') {
			var j2 = skip_string(i);
			var raw = src.slice(i, j2);
			var rest = src.slice(j2, j2 + 20);
			var is_key = /^\s*:/.test(rest) && (is_json || lang.kv || lang.kw === HL_LANGS.lua.kw);
			push(is_key ? 'key' : 'string', raw);
			i = j2;
			continue;
		}

		/* ---- conf/yaml/css 键：key = value / key: value / UCI option name value ---- */
		if (lang.kv && (hl_line_prefix_blank(src, i) || (lang === HL_LANGS.css && hl_css_key_prefix(src, i)))) {
			var km = /^((?:-\s+)?)([A-Za-z_][A-Za-z0-9_.\-]*)(\s*[:=])/.exec(src.slice(i, i + 160));
			if (km) {
				if (km[1])
					push(null, km[1]);
				push('key', km[2]);
				i += km[1].length + km[2].length;
				continue;
			}
			/* OpenWrt UCI 配置：option key value / list key value（无 = :） */
			var um = /^(option|list)([ \t]+)([A-Za-z_][A-Za-z0-9_.\-]*)/.exec(src.slice(i, i + 160));
			if (um) {
				push('keyword', um[1]);
				push(null, um[2]);
				push('key', um[3]);
				i += um[1].length + um[2].length + um[3].length;
				continue;
			}
		}

		/* ---- shell 变量 $VAR / ${...} / $1 ---- */
		if (lang.vars && c === '$') {
			var vm = /^\$\{[^}\n]*\}|^\$[A-Za-z_][A-Za-z0-9_]*|^\$[0-9@#?*!-]/.exec(src.slice(i, i + 200));
			if (vm) {
				push('var', vm[0]);
				i += vm[0].length;
				continue;
			}
		}

		/* ---- 关键字 / 布尔常量（完整词） ---- */
		if (lang.kw || lang.bool) {
			var wm = /^[A-Za-z_][A-Za-z0-9_]*/.exec(src.slice(i, i + 100));
			if (wm) {
				var word = wm[0];
				var lw = lang.ci ? word.toLowerCase() : word;
				if (lang.bool && lang.bool[lw]) {
					push('bool', word);
					i += word.length;
					continue;
				}
				if (lang.kw && lang.kw[lw]) {
					push('keyword', word);
					i += word.length;
					continue;
				}
				/* 不是关键字：整词按普通文本输出，避免词内片段被误判 */
				push(null, word);
				i += word.length;
				continue;
			}
		}

		/* ---- 数字（带词边界） ---- */
		if (c >= '0' && c <= '9') {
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
		if (lang.kv && (c === '{' || c === ';' || c === '}')) {
			push(null, c);
			i++;
			continue;
		}
		var start = i;
		i++;
		while (i < n) {
			var cc = src.charAt(i);
			if (cc === '"' || cc === "'" || cc === '`' || cc === '#' || cc === '$' || (cc >= '0' && cc <= '9'))
				break;
			if (cc === '\n')
				break;
			if (lang.tags && cc === '<')
				break;
			if (lang.kv && (cc === '{' || cc === ';' || cc === '}'))
				break;
			if (lang.kv && /[A-Za-z_]/.test(cc))
				break;
			if (cc === '<' && lang.block)
				break;
			if (cc === '{' && lang.block)
				break;
			if (cc === ';' && lang.line && lang.line.indexOf(';') >= 0)
				break;
			if ((lang.kw || lang.bool) && /[A-Za-z_]/.test(cc))
				break;
			if (cc === '/' || cc === '-')
				break;
			if (lang.block && cc === '{')
				break;
			i++;
		}
		out += hl_escape(src.slice(start, i));
	}

	return out;
}

/*
 * JSON 美化：先 JSON.parse 校验合法性（JSONC/语法错误返回 null），但输出不经
 * JSON.stringify(parsed)——那会把数字转成 JS 双精度并重新序列化：大整数
 * 9007199254740993 会变成 9007199254740992、1e400 变 null、1.0 变 1，
 * 还会丢掉重复键与 \uXXXX 转义；而保存时写回的是格式化后的文本，等于损坏数据。
 * 所以只做文本级缩进重排：字符串、数字、true/false/null 原样保留，仅调整空白。
 */
function format_json_text(text) {
	var source = String(text == null ? '' : text);
	if (!/^\s*[\[{]/.test(source))
		return null;
	try {
		JSON.parse(source);
	}
	catch (e) {
		return null;
	}

	var out = '';
	var depth = 0;
	var i = 0;
	var n = source.length;

	function indent(level) {
		var s = '';
		for (var k = 0; k < level; k++)
			s += '  ';
		return s;
	}

	while (i < n) {
		var c = source.charAt(i);
		if (c === ' ' || c === '\t' || c === '\n' || c === '\r') {
			i++;
			continue;
		}
		if (c === '"') {
			/* 字符串原样复制（含转义与 \uXXXX），只找结束引号 */
			var j = i + 1;
			while (j < n) {
				var ch = source.charAt(j);
				if (ch === '\\') {
					j += 2;
					continue;
				}
				if (ch === '"') {
					j++;
					break;
				}
				j++;
			}
			out += source.slice(i, j);
			i = j;
			continue;
		}
		if (c === '{' || c === '[') {
			var close = c === '{' ? '}' : ']';
			var k2 = i + 1;
			while (k2 < n && /\s/.test(source.charAt(k2)))
				k2++;
			if (source.charAt(k2) === close) {
				/* 空对象/空数组保持一行 */
				out += c + close;
				i = k2 + 1;
				continue;
			}
			depth++;
			out += c + '\n' + indent(depth);
			i++;
			continue;
		}
		if (c === '}' || c === ']') {
			depth--;
			out += '\n' + indent(depth) + c;
			i++;
			continue;
		}
		if (c === ',') {
			out += ',\n' + indent(depth);
			i++;
			continue;
		}
		if (c === ':') {
			out += ': ';
			i++;
			continue;
		}
		/* 数字 / true / false / null：原样复制到下一个分隔符或空白 */
		var s0 = i;
		while (i < n) {
			var cc = source.charAt(i);
			if (cc === ',' || cc === '}' || cc === ']' || cc === ':' ||
			    cc === ' ' || cc === '\t' || cc === '\n' || cc === '\r')
				break;
			i++;
		}
		out += source.slice(s0, i);
	}
	return out;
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

/*
 * 是否提供「执行脚本」入口：脚本扩展名（含 ucode 的 uc），或无扩展名但属主有执行位
 * 且后端预览标为文本的文件（/etc/init.d/* 这类带 shebang 的脚本，避免对二进制可执行文件
 * 误显示）。最终是否可执行由后端按 shebang / 扩展名判定，非脚本会被拒绝并提示。
 */
function is_script_file(item) {
	if (!item || item.type === 'directory' || item.special || item.virtual)
		return false;
	var ext = String(item.ext || '').toLowerCase();
	if (ext === 'uc' || TYPE_SCRIPT_EXTS[ext])
		return true;
	if (ext === '' && item.preview === 'text' && /^[0-7]{3,4}$/.test(String(item.mode || ''))) {
		var owner = parseInt(String(item.mode).charAt(String(item.mode).length - 3), 8);
		if (owner & 1)
			return true;
	}
	return false;
}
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

		/*
		 * 样式表与偏好/列表 RPC 并行加载，并等样式就绪后才让 load() 完成：
		 * LuCI 会等 load() 返回的 Promise 结束才调用 render()，这样页面第一次插入 DOM 时
		 * 完整 file.css 已经注入 <head>，慢网手机刷新不会再出现无样式列表的闪烁/错位。
		 */
		var css_ready = self.ensure_stylesheet();

		return L.resolveDefault(callPreferences(), {}).then(function () {
			return self.refresh('/');
		}).then(function () {
			return css_ready;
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
				ui.addNotification(null, E('p', {}, backend_message(res, _('Failed'))), 'danger');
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

		if (!items.length)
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
				make_icon('folder_dir', 24, 'fm-item-icon', 'width:24px;height:24px;flex:0 0 auto'),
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
				make_icon(icon_name_for(item), 24, 'fm-item-icon', 'width:24px;height:24px;flex:0 0 auto'),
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
				ui.addNotification(null, E('p', {}, backend_message(res, _('Failed'))), 'danger');
				return;
			}

			var data = res.data;

			if (data.binary) {
				/*
				 * 虚拟文件系统不能走 read_binary（/proc/kmsg 等会阻塞 rpcd），
				 * 之前这里的二进制虚拟文件会落到 read_binary 被拒，只弹出误导性的
				 * 「仅虚拟文件系统为只读」；改为直接提示不支持二进制预览。
				 */
				if (data.virtual || item.virtual)
					ui.addNotification(null, E('p', {}, _('Binary preview is not available for virtual files')), 'info');
				else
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

			var ro = null;
			if (typeof window.ResizeObserver === 'function') {
				try {
					ro = new window.ResizeObserver(fit);
					ro.observe(area);
				} catch (e) { ro = null; }
			}
			window.addEventListener('resize', reflow);

			/*
			 * 弹窗关闭后清理资源：ResizeObserver 与 window resize 监听器若不注销，
			 * 每次打开文本都会累积一个监听器，长时间使用会泄漏。
			 *
			 * LuCI 的 ui.hideModal() 只是移除 body 的 modal-overlay-active 类，
			 * 并不会移除 .modal 里的 DOM 节点（下一次 showModal 才复用清空），
			 * 所以不能只靠 MutationObserver 判断 area.isConnected。
			 * 这里同时观察 body 的 class 变化：一旦 modal-overlay-active 消失就清理。
			 */
			var closed = false;
			var modal_el = null;
			function cleanup() {
				if (closed)
					return;
				closed = true;
				if (ro) {
					try { ro.disconnect(); } catch (e) {}
					ro = null;
				}
				window.removeEventListener('resize', reflow);
				if (paint_timer) {
					clearTimeout(paint_timer);
					paint_timer = null;
				}
				if (modal_observer) {
					modal_observer.disconnect();
					modal_observer = null;
				}
				if (modal_el) {
					/* 恢复 LuCI 共享 .modal 的原始样式，避免影响其它弹窗 */
					modal_el.style.width = '';
					modal_el.style.maxWidth = '';
					modal_el.style.height = '';
					modal_el.style.maxHeight = '';
					modal_el.style.margin = '';
					modal_el.style.position = '';
					modal_el.style.top = '';
				}
				if (editor) {
					editor.style.height = '';
					editor.style.flex = '';
					editor.style.minHeight = '';
				}
			}

			var modal_observer = null;
			if (typeof window.MutationObserver === 'function') {
				modal_observer = new window.MutationObserver(function () {
					if (!document.body.classList.contains('modal-overlay-active') || !area.isConnected)
						cleanup();
				});
				modal_observer.observe(document.body, { childList: true, subtree: true, attributes: true, attributeFilter: [ 'class' ] });
			}

			function hide_modal() {
				cleanup();
				ui.hideModal();
			}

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

			/*
			 * 文本编辑弹窗以 720p（1280×720，16:9）为基准比例，随浏览器窗口自适应并居中：
			 * - 取当前视口内可用的最大 16:9 矩形（四周至少留 16px）：浏览器窗口为
			 *   1280×720 级别时约为 1280×720；窗口放大时同步等比放大（不再封顶 1280×720），
			 *   窗口缩小时同步等比缩小；
			 * - 窄竖屏下 16:9 算出的高度过小（编辑区几乎不可见），保持宽度、
			 *   高度至少 400px，保证编辑区与底部按钮可用。
			 * 编辑区用 flex 撑满弹窗剩余高度；不提供拖拽/滚轮/双击等缩放。
			 */
			var BASE_W = 1280;
			var BASE_H = 720;
			var WIN_MARGIN = 16;
			var MIN_WIN_H = 400;

			function layout_modal() {
				if (!modal_el || !editor)
					return;
				var vw = window.innerWidth || (document.documentElement && document.documentElement.clientWidth) || BASE_W;
				var vh = window.innerHeight || (document.documentElement && document.documentElement.clientHeight) || BASE_H;
				var avail_w = Math.max(0, vw - WIN_MARGIN * 2);
				var avail_h = Math.max(0, vh - WIN_MARGIN * 2);
				var w = Math.min(avail_w, avail_h * 16 / 9);
				var h = w * 9 / 16;
				if (h < MIN_WIN_H)
					h = Math.min(avail_h, MIN_WIN_H);
				w = Math.max(0, Math.round(w));
				h = Math.max(0, Math.round(h));
				modal_el.style.width = w + 'px';
				modal_el.style.maxWidth = w + 'px';
				modal_el.style.height = h + 'px';
				modal_el.style.maxHeight = h + 'px';
				modal_el.style.margin = Math.max(WIN_MARGIN, Math.round((vh - h) / 2)) + 'px auto';
				editor.style.height = 'auto';
				editor.style.flex = '1 1 auto';
				editor.style.minHeight = '0';
				fit();
			}

			function reflow() {
				if (modal_el)
					layout_modal();
				else
					fit();
			}
			apply_wrap();
			fit();

			var tip = item.path;
			if (data.truncated)
				tip += '  (' + _('Content truncated') + ')';
			if (readonly && !data.truncated)
				tip += '  (' + _('Read-only') + ')';
			if (json_formatted)
				tip += '  (' + _('JSON formatted') + ')';

			var buttons = [ E('button', { 'class': 'btn', 'click': hide_modal }, _('Close')) ];

			if (!readonly) {
				buttons.push(' ');
				buttons.push(E('button', {
					'class': 'cbi-button cbi-button-apply',
					'click': function () {
						callSaveText(item.path, area.value).then(function (r) {
							if (r && r.code === 0) {
								hide_modal();
								ui.addNotification(null, E('p', {}, _('Saved')), 'info');
								self.refresh(self.__state.path);
							}
							else {
								ui.addNotification(null, E('p', {}, backend_message(r, _('Failed'))), 'danger');
							}
						}).catch(function (e) {
							ui.addNotification(null, E('p', {}, (e && e.message) || _('Failed')), 'danger');
						});
					}
				}, _('Save')));
			}

			ui.showModal(item.name, [
				E('p', {}, tip),
				editor,
				E('div', { 'class': 'fm-text-actions' }, [
					E('div', { 'class': 'fm-text-tools' }, [ wrap_label ]),
					E('div', { 'class': 'fm-text-buttons' }, buttons)
				])
			]);
			/* showModal 之后内容才挂到 .modal 上，此时按视口计算默认窗口大小并聚焦编辑框 */
			modal_el = editor.closest ? editor.closest('.modal') : null;
			if (modal_el)
				layout_modal();
			try {
				area.focus();
				area.setSelectionRange(0, 0);
				area.scrollTop = 0;
				sync_scroll();
			} catch (e) {}
		}).catch(function (e) {
			ui.addNotification(null, E('p', {}, (e && e.message) || _('Failed')), 'danger');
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
				ui.addNotification(null, E('p', {}, backend_message(res, _('Failed'))), 'danger');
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
		}).catch(function (e) {
			ui.addNotification(null, E('p', {}, (e && e.message) || _('Failed')), 'danger');
		});
	},

	/*
	 * 打开分派：不同类型走不同路径，不再让所有非文本文件都去调会超时的 read_binary。
	 *   目录 → 进入；设备/FIFO/socket → 提示设备节点；断链 → 提示已失效；
	 *   虚拟文件（/proc /sys /dev）→ 只读文本查看（后端带 timeout 保护）；
	 *   文本类 → 文本编辑器；图片/PDF/视频 → 提示暂不支持预览（可下载）；
	 *   软件包 → apk 走安装确认，其它（ipk 等）提示仅支持 APK + 下载；其余（二进制/无扩展名可执行文件）→ 十六进制预览前 4KB。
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
			if (/\.apk$/i.test(item.name))
				self.open_package_install(item);
			else
				self.open_package_unsupported(item);
			return;
		}

		self.open_binary(item);
	},

	/* 非 apk 软件包（如 ipk）：此视图不提供安装，给提示 + 下载 */
	open_package_unsupported: function (item) {
		var self = this;

		ui.showModal(item.name, [
			E('p', {}, item.path + '  (' + format_size(item.size) + ')'),
			E('p', {}, _('Only APK packages can be installed here.')),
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

	/*
	 * apk 手动安装：确认对话框 → package_install_start 后台执行 apk add --allow-untrusted
	 * → 进度/日志对话框轮询 package_install_status（1 秒一次）→ 完成后通知并刷新列表。
	 * 安装过程中可随时关闭进度对话框（停止轮询）；任务本身在后端后台运行，关页不中断。
	 */
	open_package_install: function (item) {
		var self = this;

		ui.showModal(_('Install package'), [
			E('p', { 'class': 'fm-pkg-confirm-copy' }, _('Install this package now?')),
			E('table', { 'class': 'table fm-pkg-table' }, [
				E('tr', {}, [ E('td', { 'class': 'fm-pkg-label' }, _('Name')), E('td', {}, item.name) ]),
				E('tr', {}, [ E('td', { 'class': 'fm-pkg-label' }, _('Path')), E('td', {}, item.path) ]),
				E('tr', {}, [ E('td', { 'class': 'fm-pkg-label' }, _('Size')), E('td', {}, format_size(item.size)) ]),
				E('tr', {}, [ E('td', { 'class': 'fm-pkg-label' }, _('Installer')), E('td', {}, 'apk add --allow-untrusted') ])
			]),
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Cancel')),
				' ',
				E('button', {
					'class': 'cbi-button cbi-button-apply',
					'click': function () {
						ui.hideModal();
						self.start_package_install(item);
					}
				}, _('Install'))
			])
		]);
	},

	start_package_install: function (item) {
		var self = this;

		callPackageInstallStart(item.path).then(function (res) {
			if (!res || res.code !== 0) {
				ui.addNotification(null, E('p', {}, backend_message(res, _('Package installation failed'))), 'danger');
				return;
			}
			self.show_package_install_progress(item, res.data);
		}).catch(function (e) {
			ui.addNotification(null, E('p', {}, (e && e.message) || _('Package installation failed')), 'danger');
		});
	},

	show_package_install_progress: function (item, initial) {
		var self = this;
		var task_id = initial && initial.task_id;
		if (!task_id) {
			ui.addNotification(null, E('p', {}, _('Package installation failed')), 'danger');
			return;
		}

		var status_node = E('div', { 'class': 'fm-pkg-status' }, backend_message(initial, _('Installing package')));
		var log_node = E('pre', { 'class': 'fm-pkg-log' }, initial.log || _('No log yet'));
		var detail_node = E('div', { 'class': 'fm-pkg-detail' }, '');

		function render(task) {
			var done = !!task.done;
			var success = !!task.success;
			status_node.textContent = done
				? (success ? _('Package installed successfully') : _('Package installation failed'))
				: _('Installing package');
			status_node.className = 'fm-pkg-status ' + (done ? (success ? 'is-success' : 'is-error') : 'is-running');
			log_node.textContent = task.log || _('No log yet');
			detail_node.textContent = (task.exit_code === undefined || task.exit_code === null ? '' : _('Exit code') + ': ' + task.exit_code + '  ');
		}
		render(initial || {});

		ui.showModal(_('Installing package'), [
			E('p', {}, item.path),
			status_node,
			detail_node,
			log_node,
			E('div', { 'class': 'right' }, [
				E('button', {
					'class': 'btn fm-pkg-close',
					'click': function () {
						stop_poll();
						ui.hideModal();
					}
				}, _('Close'))
			])
		]);

		var timer = null;
		var stopped = false;
		var failures = 0;
		var progress_observer = null;
		function stop_poll() {
			stopped = true;
			if (timer) {
				clearTimeout(timer);
				timer = null;
			}
			if (progress_observer) {
				progress_observer.disconnect();
				progress_observer = null;
			}
		}

		/*
		 * 弹窗被其他方式关闭时也要停止轮询（LuCI 的 hideModal 只移除 body 类、
		 * 不移除 DOM，所以观察 modal-overlay-active 类是否消失）。
		 */
		if (typeof window.MutationObserver === 'function') {
			progress_observer = new window.MutationObserver(function () {
				if (!document.body.classList.contains('modal-overlay-active'))
					stop_poll();
			});
			progress_observer.observe(document.body, { attributes: true, attributeFilter: [ 'class' ] });
		}

		function poll() {
			if (stopped)
				return;
			callPackageInstallStatus(task_id).then(function (res) {
				if (stopped)
					return;
				if (!res || res.code !== 0) {
					/*
					 * 安装过程中 rpcd 可能被重载（如软件包安装后 postinst reload），
					 * 轮询会短暂失败：继续重试，不把界面直接判为失败。
					 * 连续失败超过 60 次（约 2 分钟）才提示请求失败。
					 */
					failures++;
					if (failures > 60) {
						status_node.textContent = _('Request failed');
						status_node.className = 'fm-pkg-status is-error';
						return;
					}
					timer = setTimeout(poll, 1500);
					return;
				}
				failures = 0;
				var task = res.data || {};
				render(task);
				if (!task.done) {
					timer = setTimeout(poll, 1000);
					return;
				}
				if (task.success)
					ui.addNotification(null, E('p', {}, _('Package installed successfully')), 'info');
				else
					ui.addNotification(null, E('p', {}, _('Package installation failed')), 'danger');
				self.refresh(self.__state.path);
			}).catch(function (e) {
				if (stopped)
					return;
				failures++;
				if (failures > 60) {
					status_node.textContent = (e && e.message) || _('Request failed');
					status_node.className = 'fm-pkg-status is-error';
					return;
				}
				timer = setTimeout(poll, 1500);
			});
		}
		poll();
	},

	/*
	 * 执行脚本：确认对话框 → execute_script（后端 timeout 15 秒、输出最多 64KB）→
	 * 结果对话框显示输出与退出码。以 root 运行，只对脚本文件（shebang 或脚本扩展名）开放。
	 */
	open_execute_script: function (item) {
		var self = this;

		ui.showModal(_('Execute script'), [
			E('p', { 'class': 'fm-pkg-confirm-copy' }, _('Run this script as root?')),
			E('table', { 'class': 'table fm-pkg-table' }, [
				E('tr', {}, [ E('td', { 'class': 'fm-pkg-label' }, _('Name')), E('td', {}, item.name) ]),
				E('tr', {}, [ E('td', { 'class': 'fm-pkg-label' }, _('Path')), E('td', {}, item.path) ]),
				E('tr', {}, [ E('td', { 'class': 'fm-pkg-label' }, _('Size')), E('td', {}, format_size(item.size)) ])
			]),
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Cancel')),
				' ',
				E('button', {
					'class': 'cbi-button cbi-button-remove',
					'click': function () {
						ui.hideModal();
						self.do_execute_script(item);
					}
				}, _('Execute script'))
			])
		]);
	},

	do_execute_script: function (item) {
		var self = this;
		ui.addNotification(null, E('p', {}, _('Executing script') + ' — ' + item.path), 'info');
		callExecuteScript(item.path).then(function (res) {
			if (!res || res.code !== 0) {
				ui.addNotification(null, E('p', {}, backend_message(res, _('Execute failed'))), 'danger');
				return;
			}
			self.show_execute_result(item, res.data || {});
		}).catch(function (e) {
			ui.addNotification(null, E('p', {}, (e && e.message) || _('Execute failed')), 'danger');
		});
	},

	show_execute_result: function (item, data) {
		var code = data.exit_code;
		var ok = (code === 0);
		var status = data.timeout
			? _('Script timed out after 15 seconds')
			: (ok ? _('Script finished') : _('Script exited with code') + ' ' + (code == null ? '?' : code));
		var out = data.output || '';
		if (data.truncated)
			out += '\n… (' + _('Output truncated') + ')';
		ui.showModal(_('Execute script') + ' — ' + item.name, [
			E('p', { 'class': 'fm-pkg-status ' + (ok && !data.timeout ? 'is-success' : 'is-error') }, status),
			E('pre', { 'class': 'fm-pkg-log' }, out || _('No output')),
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close'))
			])
		]);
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

		/*
		 * 已有菜单打开时再次触发（键盘菜单键、连续右键等）：先调用上一次的 close，
		 * 把它的 document/window 监听器一并注销，只删 DOM 会留下泄漏的监听器。
		 */
		if (this.__state.ctx_close) {
			this.__state.ctx_close();
			this.__state.ctx_close = null;
		}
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
				/* 上传/新建始终作用于当前正在查看的目录，而不是右键选中的那个文件夹 */
				[ _('Upload files'), function () { self.do_upload(self.__state.path); }, false ],
				[ _('New folder'), function () { self.prompt_create(self.__state.path, 'dir'); }, false ],
				[ _('New file'), function () { self.prompt_create(self.__state.path, 'file'); }, false ]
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
			if (/\.apk$/i.test(item.name))
				groups[0].push([ _('Install package'), function () { self.open_package_install(item); }, false ]);
			if (is_script_file(item))
				groups[0].push([ _('Execute script'), function () { self.open_execute_script(item); }, false ]);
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
			if (self.__state.ctx_close === close)
				self.__state.ctx_close = null;
		};
		this.__state.ctx_close = close;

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
								ui.addNotification(null, E('p', {}, backend_message(r, _('Failed'))), 'danger');
							}
						}).catch(function (e) {
							ui.addNotification(null, E('p', {}, (e && e.message) || _('Failed')), 'danger');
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
								ui.addNotification(null, E('p', {}, backend_message(r, _('Failed'))), 'danger');
							}
						}).catch(function (e) {
							ui.addNotification(null, E('p', {}, (e && e.message) || _('Failed')), 'danger');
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
				node.textContent = format_mode({ mode: mode, type: item.type, special: item.special, is_link: item.is_link });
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
								ui.addNotification(null, E('p', {}, backend_message(r, _('Failed'))), 'danger');
							}
						}).catch(function (e) {
							ui.addNotification(null, E('p', {}, (e && e.message) || _('Failed')), 'danger');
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
					ui.addNotification(null, E('p', {}, backend_message(res, _('Download failed'))), 'danger');
					return;
				}

				var data = res.data;
				var raw = atob(data.data || '');
				var arr = new Uint8Array(raw.length);
				for (var i = 0; i < raw.length; i++)
					arr[i] = raw.charCodeAt(i);
				blobs.push(arr);

				var next = offset + data.bytes;
				/* 读到 0 字节但还有剩余：文件被截断/读失败，明确报错而不是静默产出残缺文件 */
				if (data.bytes <= 0 && next < data.size) {
					ui.addNotification(null, E('p', {}, _('Download failed')), 'danger');
					return;
				}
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

		return step(0).catch(function (e) {
			ui.addNotification(null, E('p', {}, (e && e.message) || _('Download failed')), 'danger');
		});
	},

	/* 上传：把 File 读成 base64 分块写入，append 逐块拼接 */
	do_upload: function (target_dir) {
		var self = this;
		var input = document.getElementById('fm_upload_file');
		if (!input) return;

		input.onchange = function () {
			var files = Array.prototype.slice.call(this.files || []);
			if (!files.length) return;

			/*
			 * 上传前先看目标目录已有条目：同名普通文件要用户确认替换（旧版行为，
			 * po 里已有文案）；同名目录或符号链接等非普通文件一律拒绝，
			 * 避免 write_chunk 把目录当文件写或静默覆盖。list 失败时直接上传。
			 */
			callList(target_dir).then(function (res) {
				var existing = {};
				if (res && res.code === 0 && res.data && res.data.items) {
					res.data.items.forEach(function (it) { existing[it.name] = it; });
				}
				var conflicts = [];
				var blocked = [];
				files.forEach(function (file) {
					var it = existing[file.name];
					if (!it) return;
					if (it.type === 'directory' || it.is_link || it.special)
						blocked.push(file.name);
					else
						conflicts.push(file.name);
				});
				if (blocked.length) {
					ui.addNotification(null, E('p', {},
						_('A directory or special file already uses this name') + ': ' + blocked.join(', ')), 'danger');
					input.value = '';
					return;
				}
				if (conflicts.length) {
					ui.showModal(_('Upload files'), [
						E('p', {}, _('The following files already exist. Replace them with the uploaded files?')),
						E('ul', {}, conflicts.map(function (n) { return E('li', {}, n); })),
						E('div', { 'class': 'right' }, [
							E('button', { 'class': 'btn', 'click': function () { ui.hideModal(); input.value = ''; } }, _('Cancel')),
							' ',
							E('button', {
								'class': 'cbi-button cbi-button-apply',
								'click': function () { ui.hideModal(); start_upload(files); }
							}, _('Replace'))
						])
					]);
					return;
				}
				start_upload(files);
			}).catch(function () {
				/* 预检请求失败不阻断上传（如权限受限），交给后端返回错误 */
				start_upload(files);
			});

			function start_upload(list) {
				var chain = Promise.resolve();
				list.forEach(function (file) {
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
												ui.addNotification(null, E('p', {}, backend_message(res, _('Upload failed'))), 'danger');
										});
									return Promise.resolve();
								}
								var slice = bytes.subarray(step, step + chunk);
								var bin = '';
								for (var i = 0; i < slice.length; i++)
									bin += String.fromCharCode(slice[i]);

								return callWriteChunk(target_dir + '/' + file.name, btoa(bin), !first).then(function (res) {
									if (!res || res.code !== 0) {
										ui.addNotification(null, E('p', {}, backend_message(res, _('Upload failed'))), 'danger');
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
				}).catch(function (e) {
					/* 读文件或写入中途抛异常：提示并刷新，避免界面无反馈且输入框残留旧值 */
					ui.addNotification(null, E('p', {}, (e && e.message) || _('Upload failed')), 'danger');
					input.value = '';
					self.refresh(target_dir);
				});
			}
		};

		input.click();
	},

	/*
	 * 目录选择器（Win 风格）：弹窗内显示当前路径、上一级按钮与目录列表，
	 * 点击目录进入，底部「选择此文件夹」确认当前路径、「取消」关闭。
	 * 供复制到 / 移动到 / 解压使用；不依赖手动输入路径。
	 */
	open_dir_picker: function (title, start_path, on_pick) {
		var self = this;
		var cur = start_path || self.__state.path || '/';

		var path_node = E('div', { 'class': 'fm-dir-picker-path' }, cur);
		var list_node = E('div', { 'class': 'fm-dir-picker-list' });
		var up_btn = E('button', {
			'type': 'button',
			'class': 'btn fm-dir-picker-up',
			'click': function () { if (cur !== '/') load(parent_of(cur)); }
		}, _('Up'));

		function render() {
			path_node.textContent = cur;
			up_btn.disabled = (cur === '/');
		}

		function load(path) {
			list_node.innerHTML = '';
			list_node.appendChild(E('div', { 'class': 'fm-dir-picker-loading' }, _('Loading') + '…'));
			callList(path).then(function (res) {
				if (!res || res.code !== 0) {
					list_node.innerHTML = '';
					list_node.appendChild(E('div', { 'class': 'fm-dir-picker-empty' }, backend_message(res, _('Failed'))));
					return;
				}
				var data = res.data || {};
				cur = data.path || path;
				render();
				list_node.innerHTML = '';
				var dirs = (data.items || []).filter(function (it) {
					return it.type === 'directory' && !it.is_link && !it.virtual && !it.special;
				});
				if (!dirs.length) {
					list_node.appendChild(E('div', { 'class': 'fm-dir-picker-empty' }, _('No subfolders')));
					return;
				}
				dirs.forEach(function (it) {
					var row = E('button', {
						'type': 'button',
						'class': 'fm-dir-picker-row',
						'click': function () { load(it.path); }
					}, [
						make_icon('folder_dir', 18, 'fm-dir-picker-icon', 'width:18px;height:18px;flex:0 0 auto'),
						E('span', { 'class': 'fm-dir-picker-name' }, it.name)
					]);
					list_node.appendChild(row);
				});
			}).catch(function (e) {
				list_node.innerHTML = '';
				list_node.appendChild(E('div', { 'class': 'fm-dir-picker-empty' }, (e && e.message) || _('Failed')));
			});
		}

		ui.showModal(title, [
			E('div', { 'class': 'fm-dir-picker-bar' }, [ up_btn, path_node ]),
			list_node,
			E('div', { 'class': 'right fm-dir-picker-actions' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Cancel')),
				' ',
				E('button', {
					'class': 'cbi-button cbi-button-apply',
					'click': function () {
						var chosen = cur;
						ui.hideModal();
						on_pick(chosen);
					}
				}, _('Select this folder'))
			])
		]);

		render();
		load(cur);
	},

	/* 复制/移动：先弹出目录选择器，选中后执行 copy_move */
	prompt_transfer: function (item, move) {
		var self = this;

		self.open_dir_picker(move ? _('Move to') : _('Copy to'), self.__state.path, function (dest_dir) {
			var dest = dest_dir === '/' ? '/' + item.name : dest_dir + '/' + item.name;
			callCopyMove(item.path, dest, move).then(function (r) {
				if (r && r.code === 0) {
					ui.addNotification(null, E('p', {}, _('Done')), 'info');
					self.refresh(self.__state.path);
				}
				else {
					ui.addNotification(null, E('p', {}, backend_message(r, _('Failed'))), 'danger');
				}
			}).catch(function (e) {
				ui.addNotification(null, E('p', {}, (e && e.message) || _('Failed')), 'danger');
			});
		});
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
				ui.addNotification(null, E('p', {}, backend_message(r, _('Failed'))), 'danger');
			}
		}).catch(function (e) {
			ui.addNotification(null, E('p', {}, (e && e.message) || _('Failed')), 'danger');
		});
	},

	/* 解压：先弹出目录选择器，选中后解压到该目录 */
	do_extract: function (item) {
		var self = this;

		self.open_dir_picker(_('Extract'), self.__state.path, function (target_dir) {
			callExtract(item.path, target_dir).then(function (r) {
				if (r && r.code === 0) {
					ui.addNotification(null, E('p', {}, _('Extracted')), 'info');
					self.refresh(self.__state.path);
				}
				else {
					ui.addNotification(null, E('p', {}, backend_message(r, _('Failed'))), 'danger');
				}
			}).catch(function (e) {
				ui.addNotification(null, E('p', {}, (e && e.message) || _('Failed')), 'danger');
			});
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
								ui.addNotification(null, E('p', {}, backend_message(r, _('Failed'))), 'danger');
							}
						}).catch(function (e) {
							ui.addNotification(null, E('p', {}, (e && e.message) || _('Failed')), 'danger');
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
	 * 返回一个 Promise：load() 会等它完成再让页面渲染，避免慢网下先出现无样式列表。
	 */
	ensure_stylesheet: function () {
		if (this.__stylesheet_promise)
			return this.__stylesheet_promise;

		var self = this;
		self.__stylesheet_promise = new Promise(function (resolve) {
			if (document.getElementById('fm-stylesheet')) {
				resolve();
				return;
			}

			var style = document.createElement('style');
			style.id = 'fm-stylesheet';
			/*
			 * 关键内联样式：CSS 通过 fetch 异步取回，慢网络下先写入几条防止布局失控的关键规则
			 * （图标固定尺寸），等完整样式到达后整体替换。正常路径下 load() 会等样式就绪才
			 * 渲染页面，这里保留作为异常/复用的兜底。
			 */
			style.textContent =
				'.fm-item-icon{width:24px;height:24px;flex:0 0 auto}';
			document.head.appendChild(style);

			fetch(L.resource('filemanage/file.css') + '?v=' + Date.now(), { cache: 'no-store' })
				.then(function (response) {
					if (!response.ok)
						throw new Error('stylesheet ' + response.status);
					return response.text();
				})
				.then(function (css) {
					style.textContent = css;
					resolve();
				})
				.catch(function () {
					/* 取不到时退回普通 <link>（同样带防缓存参数），加载完成/失败后放行渲染 */
					style.textContent = '';
					var link = document.createElement('link');
					link.rel = 'stylesheet';
					link.href = L.resource('filemanage/file.css') + '?v=' + Date.now();
					link.addEventListener('load', function () { resolve(); });
					link.addEventListener('error', function () { resolve(); });
					document.head.appendChild(link);
				});
		});
		return self.__stylesheet_promise;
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
			E('h2', { 'name': 'content' }, _('FileManage')),

			E('div', { 'class': 'fm-toolbar' }, [
				E('div', { 'class': 'fm-address' }, path_input),
				E('button', {
					'class': 'cbi-button cbi-button-action',
					'title': _('Upload files'),
					'click': function () { self.do_upload(state.path); }
				}, make_icon('upload', 16, 'fm-upload-icon', 'width:16px;height:16px;vertical-align:middle;filter:none')),
				file_input
			]),

			E('div', { 'id': 'fm_content', 'class': 'fm-content' }, this.render_list())
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
