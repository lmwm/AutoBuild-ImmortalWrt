/*
 * 排序引擎单元测试：从 overview.js 抽取「类型判定 + 排序引擎」段落在 Node 里执行，
 * 不依赖浏览器。覆盖：名称/修改时间/大小三个字段的升序与降序、文件夹组随方向换端
 * （reverse）与大小列文件夹固定末尾（direct）、中文与英文分组、数字自然序、稳定性、
 * 未知字段/方向兜底与不改动入参。
 *
 * 用法：node tests/sort-engine.test.js htdocs/luci-static/resources/view/file/overview.js
 */
'use strict';

const fs = require('fs');
const path = require('path');

const srcPath = process.argv[2] || path.join(__dirname, '..', 'htdocs/luci-static/resources/view/file/overview.js');
const src = fs.readFileSync(srcPath, 'utf8');

const typesStart = src.indexOf('/* 各具体类型的扩展名集合');
const engineStart = src.indexOf('/* ============================ 排序引擎 ============================ */');
const engineEnd = src.indexOf('/* ---------------- 视图 ---------------- */');
if (typesStart < 0 || engineStart < 0 || engineEnd < 0 || !(typesStart < engineStart && engineStart < engineEnd))
	throw new Error('无法在 overview.js 中定位排序引擎（类型段/引擎段/视图段标记缺失）');

const body = src.slice(typesStart, engineEnd);
const api = new Function('_', body + '\nreturn { file_type_info, compare_names, sort_entries, sort_field_key, sort_direction, sort_group_id, SORT_FIELDS, SORT_DEFAULT };')((s) => s);

let pass = 0;
let fail = 0;

function eq(name, actual, expected) {
	const a = JSON.stringify(actual);
	const e = JSON.stringify(expected);
	if (a === e) {
		pass++;
		console.log('PASS ' + name);
	} else {
		fail++;
		console.log('FAIL ' + name + '\n  got:      ' + a + '\n  expected: ' + e);
	}
}

function names(items) {
	return items.map(i => i.name);
}

function dir(name, mtime) {
	return { name: name, type: 'directory', size: 4096, mtime: mtime == null ? 0 : mtime };
}

function file(name, ext, size, mtime) {
	return { name: name, type: 'file', ext: ext, size: size == null ? 0 : size, mtime: mtime == null ? 0 : mtime };
}

/* ---------------- 测试数据：英文/中文文件夹 + 多类型文件 + 符号链接 ---------------- */

const folders = [
	dir('bin', 30),
	dir('etc', 10),
	dir('usr', 20),
	dir('Zebra', 40),
	dir('橙子', 50),
	dir('苹果', 60)
];
const files = [
	file('a.txt', 'txt', 100, 500),
	file('b.txt', 'txt', 300, 100),
	file('c.txt', 'txt', 200, 300),
	file('run.sh', 'sh', 50, 200),
	file('x.bin', 'bin', 999, 400),
	{ name: 'link', type: 'file', is_link: true, size: 10, mtime: 600 }
];
const all = folders.concat(files);

/* ============ 名称排序：reverse（升降序互为完整逆序） ============ */

let r = api.sort_entries(all, 'name', 1);
eq('名称升序：文件夹组在最前（英文在前、中文按拼音）', names(r.slice(0, 6)), ['bin', 'etc', 'usr', 'Zebra', '橙子', '苹果']);
eq('名称升序：文件/符号链接全部在文件夹之后', r.slice(6).every(i => !(i.type === 'directory' && !i.is_link)), true);
eq('名称升序：符号链接排最后', r[r.length - 1].name, 'link');
eq('名称升序：同类型组内按名称', names(r.filter(i => i.ext === 'txt')), ['a.txt', 'b.txt', 'c.txt']);

r = api.sort_entries(all, 'name', -1);
eq('名称降序：文件夹组落到最后并按名称降序', names(r.slice(-6)), ['苹果', '橙子', 'Zebra', 'usr', 'etc', 'bin']);
eq('名称降序：符号链接反转到最前', r[0].name, 'link');
eq('名称降序：文本组内逆序', names(r.filter(i => i.ext === 'txt')), ['c.txt', 'b.txt', 'a.txt']);
eq('名称降序 = 名称升序的完整逆序', names(r), names(api.sort_entries(all, 'name', 1)).reverse());

/* 名称比较器本身 */
eq('名称比较：英文 a→z 忽略大小写', api.compare_names('alpha', 'Beta') < 0, true);
eq('名称比较：英文组整体在中文组之前', api.compare_names('zzz', '中文') < 0, true);
eq('名称比较：中文按拼音（橙 c 在 苹 p 之前）', api.compare_names('橙子', '苹果') < 0, true);
eq('名称比较：数字自然序（文件2 < 文件10）', api.compare_names('文件2', '文件10') < 0, true);
eq('名称比较：相同名称返回 0', api.compare_names('same', 'same'), 0);
eq('名称比较：空值不抛错', api.compare_names(null, undefined), 0);

/* ============ 修改时间排序：reverse ============ */

r = api.sort_entries(all, 'mtime', 1);
eq('修改时间升序：文件夹组在最前', r.slice(0, 6).every(i => i.type === 'directory'), true);
eq('修改时间升序：文件夹按时间 etc(10)→usr(20)→bin(30)→Zebra(40)→橙子(50)→苹果(60)',
	names(r.slice(0, 6)), ['etc', 'usr', 'bin', 'Zebra', '橙子', '苹果']);
eq('修改时间升序：文本组按时间 b(100)→c(300)→a(500)', names(r.filter(i => i.ext === 'txt')), ['b.txt', 'c.txt', 'a.txt']);

r = api.sort_entries(all, 'mtime', -1);
eq('修改时间降序：文件夹组落到最后并按时间降序', names(r.slice(-6)), ['苹果', '橙子', 'Zebra', 'bin', 'usr', 'etc']);
eq('修改时间降序：文本组按时间 a(500)→c(300)→b(100)', names(r.filter(i => i.ext === 'txt')), ['a.txt', 'c.txt', 'b.txt']);
eq('修改时间降序 = 修改时间升序的完整逆序', names(r), names(api.sort_entries(all, 'mtime', 1)).reverse());

/* 修改时间相同按名称升序兜底 */
const sameTime = [file('z.txt', 'txt', 1, 777), file('a.txt', 'txt', 1, 777), file('m.txt', 'txt', 1, 777)];
eq('修改时间相同：升序时名称升序兜底', names(api.sort_entries(sameTime, 'mtime', 1)), ['a.txt', 'm.txt', 'z.txt']);
eq('修改时间相同：降序为升序完整逆序', names(api.sort_entries(sameTime, 'mtime', -1)), ['z.txt', 'm.txt', 'a.txt']);

/* ============ 大小排序：direct（组位置固定，组内按方向） ============ */

r = api.sort_entries(all, 'size', 1);
eq('大小升序：文件夹组在最后且按名称升序', names(r.slice(-6)), ['bin', 'etc', 'usr', 'Zebra', '橙子', '苹果']);
eq('大小升序：文本组按字节数 a(100)→c(200)→b(300)', names(r.filter(i => i.ext === 'txt')), ['a.txt', 'c.txt', 'b.txt']);
eq('大小升序：符号链接在文件组之后、文件夹组之前', names(r.slice(r.length - 7, r.length - 6)), ['link']);

r = api.sort_entries(all, 'size', -1);
eq('大小降序：文件夹组固定在最后且仍按名称升序', names(r.slice(-6)), ['bin', 'etc', 'usr', 'Zebra', '橙子', '苹果']);
eq('大小降序：文本组按字节数 b(300)→c(200)→a(100)', names(r.filter(i => i.ext === 'txt')), ['b.txt', 'c.txt', 'a.txt']);
eq('大小降序：符号链接仍在文件组之后、文件夹组之前', names(r.slice(r.length - 7, r.length - 6)), ['link']);
eq('大小升序/降序：文件夹组位置与顺序完全相同', names(api.sort_entries(all, 'size', 1)).slice(-6), names(r.slice(-6)));

/* 大小相同按名称升序（升序基准） */
const sameSize = [file('z.txt', 'txt', 10, 0), file('a.txt', 'txt', 10, 0), file('m.txt', 'txt', 10, 0)];
eq('大小相同：升序时名称升序兜底', names(api.sort_entries(sameSize, 'size', 1)), ['a.txt', 'm.txt', 'z.txt']);
eq('大小相同：降序时仍按名称升序兜底（direct 模式不整体逆序）', names(api.sort_entries(sameSize, 'size', -1)), ['a.txt', 'm.txt', 'z.txt']);

/* ============ 字段/方向兜底、稳定性、入参保护 ============ */

eq('未知字段回落名称升序', names(api.sort_entries(all, 'bogus', 1)), names(api.sort_entries(all, 'name', 1)));
eq('字段为 undefined 回落名称升序', names(api.sort_entries(all, undefined, 1)), names(api.sort_entries(all, 'name', 1)));
eq('方向非 -1 一律升序（0）', names(api.sort_entries(all, 'size', 0)), names(api.sort_entries(all, 'size', 1)));
eq('方向非 -1 一律升序（undefined）', names(api.sort_entries(all, 'size', undefined)), names(api.sort_entries(all, 'size', 1)));
eq('sort_direction 仅 -1 为降序', [api.sort_direction(-1), api.sort_direction(1), api.sort_direction(0), api.sort_direction('x'), api.sort_direction(undefined)], [-1, 1, 1, 1, 1]);
eq('sort_field_key 未知字段回落 name', api.sort_field_key('nope'), 'name');
eq('SORT_DEFAULT 为名称升序', api.SORT_DEFAULT, { key: 'name', dir: 1 });
eq('SORT_FIELDS 含 name/mtime/size 三项', Object.keys(api.SORT_FIELDS).sort(), ['mtime', 'name', 'size']);
eq('模式：name/mtime 为 reverse，size 为 direct',
	[api.SORT_FIELDS.name.mode, api.SORT_FIELDS.mtime.mode, api.SORT_FIELDS.size.mode], ['reverse', 'reverse', 'direct']);

const before = names(all);
const snapshot = all.slice();
const sorted = api.sort_entries(all, 'name', 1);
eq('sort_entries 不改动入参数组内容', names(all), before);
eq('sort_entries 不改动入参数组顺序引用', all.every((x, i) => x === snapshot[i]), true);
eq('sort_entries 返回新数组', sorted !== all, true);
eq('空列表返回空数组', api.sort_entries([], 'name', 1), []);
eq('null 列表返回空数组', api.sort_entries(null, 'name', 1), []);

/* 完全相同的项保持原有顺序（稳定排序） */
const dupA = { name: 'same.txt', type: 'file', ext: 'txt', size: 5, mtime: 1, tag: 'first' };
const dupB = { name: 'same.txt', type: 'file', ext: 'txt', size: 5, mtime: 1, tag: 'second' };
const dupC = { name: 'other.txt', type: 'file', ext: 'txt', size: 5, mtime: 1, tag: 'third' };
const stable = api.sort_entries([dupA, dupB, dupC], 'name', 1);
eq('稳定排序：升序完全相同项保持原有相对顺序',
	stable.filter(i => i.name === 'same.txt').map(i => i.tag), ['first', 'second']);
const stableSize = api.sort_entries([dupA, dupB, file('other.txt', 'txt', 5, 1)], 'size', -1);
eq('稳定排序：大小降序相等项保持原有相对顺序',
	stableSize.filter(i => i.name === 'same.txt').map(i => i.tag), ['first', 'second']);

/* 符号链接即使指向目录也不算文件夹 */
const linkToDir = { name: 'zzz-dirlink', type: 'directory', is_link: true, link_broken: false, size: 0, mtime: 1 };
const realDir = dir('bbb-dir', 1);
eq('指向目录的符号链接归入符号链接组', api.file_type_info(linkToDir).key, 'zz:link');
eq('真实文件夹归入文件夹组', api.file_type_info(realDir).key, '0:folder');
r = api.sort_entries([linkToDir, realDir, file('a.txt', 'txt', 1, 1)], 'name', 1);
eq('名称升序：真实文件夹在前、文件居中、目录链接在符号链接组最后', names(r), ['bbb-dir', 'a.txt', 'zzz-dirlink']);
r = api.sort_entries([linkToDir, realDir], 'name', -1);
eq('名称降序：目录链接在前、真实文件夹在后', names(r), ['zzz-dirlink', 'bbb-dir']);
r = api.sort_entries([linkToDir, realDir], 'size', 1);
eq('大小升序：目录链接在真实文件夹之前（文件夹组固定末尾）', names(r), ['zzz-dirlink', 'bbb-dir']);
r = api.sort_entries([linkToDir, realDir], 'size', -1);
eq('大小降序：真实文件夹仍固定最后', names(r), ['zzz-dirlink', 'bbb-dir']);

/* 分组键：字段规则决定文件夹组的位置 */
eq('分组键：名称列文件夹组为 0:folder', api.sort_group_id(realDir, api.SORT_FIELDS.name), '0:folder');
eq('分组键：修改时间列文件夹组为 0:folder', api.sort_group_id(realDir, api.SORT_FIELDS.mtime), '0:folder');
eq('分组键：大小列文件夹组为 zzzz:folder', api.sort_group_id(realDir, api.SORT_FIELDS.size), 'zzzz:folder');
eq('分组键：指向目录的符号链接为 zz:link', api.sort_group_id(linkToDir, api.SORT_FIELDS.name), 'zz:link');
eq('分组键：普通文件按类型 key', api.sort_group_id(file('a.txt', 'txt', 1, 1), api.SORT_FIELDS.name), 'a:text');

console.log('\n排序引擎单元测试：PASS=' + pass + ' FAIL=' + fail);
process.exit(fail === 0 ? 0 : 1);
