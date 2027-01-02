/*
 * 文本高亮 / JSON 美化单元测试：从 overview.js 抽取「文本高亮与 JSON 美化」段落在 Node 里执行。
 * 覆盖：行注释（// # -- ;）、块注释（/* *\/ <!-- --> {# #}）、字符串内不误判注释、
 * JSON 键识别、数字词边界、HTML 转义防注入、JSON 2 空格格式化与非法 JSON 返回 null。
 *
 * 用法：node tests/highlight.test.js htdocs/luci-static/resources/view/file/overview.js
 */
'use strict';

const fs = require('fs');
const path = require('path');

const srcPath = process.argv[2] || path.join(__dirname, '..', 'htdocs/luci-static/resources/view/file/overview.js');
const src = fs.readFileSync(srcPath, 'utf8');

const start = src.indexOf('/* ==================== 文本高亮与 JSON 美化 ==================== */');
const end = src.indexOf('/* ---------------- 视图 ---------------- */');
if (start < 0 || end < 0 || start >= end) {
	console.error('无法在 overview.js 中定位「文本高亮与 JSON 美化」段落');
	process.exit(1);
}
const body = src.slice(start, end);
const api = new Function(body + '\nreturn { highlight_text, format_json_text, hl_escape, HL_EXT_KIND };')();

let pass = 0, fail = 0;
function eq(name, actual, expected) {
	const a = JSON.stringify(actual), e = JSON.stringify(expected);
	if (a === e) { pass++; console.log('PASS ' + name); }
	else { fail++; console.log('FAIL ' + name + '\n  got:      ' + a + '\n  expected: ' + e); }
}
function has(name, html, cls, fragment) {
	const ok = html.indexOf('<span class="fm-hl-' + cls + '">' + fragment + '</span>') >= 0;
	if (ok) { pass++; console.log('PASS ' + name); }
	else { fail++; console.log('FAIL ' + name + '\n  got:      ' + html + '\n  wanted:   fm-hl-' + cls + ' containing ' + fragment); }
}
function notHas(name, html, cls) {
	const ok = html.indexOf('fm-hl-' + cls) < 0;
	if (ok) { pass++; console.log('PASS ' + name); }
	else { fail++; console.log('FAIL ' + name + '\n  got:      ' + html); }
}

/* ---------------- 行注释 ---------------- */
eq('sh: # 行注释被着色', api.highlight_text('echo hi # comment\necho x', 'sh'), 'echo hi <span class="fm-hl-comment"># comment</span>\necho x');
eq('lua: -- 行注释被着色', api.highlight_text('local a = 1 -- note', 'lua'), 'local a = <span class="fm-hl-number">1</span> <span class="fm-hl-comment">-- note</span>');
eq('js: // 行注释被着色', api.highlight_text('let a = 1; // note', 'js'), 'let a = <span class="fm-hl-number">1</span>; <span class="fm-hl-comment">// note</span>');
eq('ini: ; 行注释被着色', api.highlight_text('key=value ; comment', 'conf'), 'key=value <span class="fm-hl-comment">; comment</span>');

/* ---------------- 块注释 ---------------- */
eq('css: /* */ 块注释被着色', api.highlight_text('/* multi\nline */ body {}', 'css'), '<span class="fm-hl-comment">/* multi\nline */</span> body {}');
eq('html: <!-- --> 注释被着色', api.highlight_text('<p>hi</p><!-- c -->', 'html'), '&lt;p&gt;hi&lt;/p&gt;<span class="fm-hl-comment">&lt;!-- c --&gt;</span>');
eq('块注释未闭合时着色到行尾', api.highlight_text('a /* no end', 'js'), 'a <span class="fm-hl-comment">/* no end</span>');

/* ---------------- 字符串内不误判注释 ---------------- */
eq('字符串里的 // 不是注释', api.highlight_text('var u = "http://x.com"; var b = 2;', 'js'), 'var u = <span class="fm-hl-string">&quot;http://x.com&quot;</span>; var b = <span class="fm-hl-number">2</span>;');
eq('字符串里的 # 不是注释', api.highlight_text('x = "a # b" # real', 'sh'), 'x = <span class="fm-hl-string">&quot;a # b&quot;</span> <span class="fm-hl-comment"># real</span>');
eq('转义引号不截断字符串', api.highlight_text('s = "a \\" b" // c', 'js'), 's = <span class="fm-hl-string">&quot;a \\&quot; b&quot;</span> <span class="fm-hl-comment">// c</span>');

/* ---------------- JSON 键 / 字符串 / 数字 ---------------- */
eq('JSON 键被着色为 key', api.highlight_text('{"name": "x", "n": 1}', 'json'), '{<span class="fm-hl-key">&quot;name&quot;</span>: <span class="fm-hl-string">&quot;x&quot;</span>, <span class="fm-hl-key">&quot;n&quot;</span>: <span class="fm-hl-number">1</span>}');
eq('JSONC 带注释仍识别', api.highlight_text('{\n  // c\n  "a": 1\n}', 'jsonc'), '{\n  <span class="fm-hl-comment">// c</span>\n  <span class="fm-hl-key">&quot;a&quot;</span>: <span class="fm-hl-number">1</span>\n}');
eq('JSON 数组字符串不是键', api.highlight_text('["a", "b"]', 'json'), '[<span class="fm-hl-string">&quot;a&quot;</span>, <span class="fm-hl-string">&quot;b&quot;</span>]');

/* ---------------- 数字词边界 ---------------- */
eq('变量名中的数字不单独着色', api.highlight_text('var x1 = 2;', 'js'), 'var x1 = <span class="fm-hl-number">2</span>;');
eq('十六进制数字被着色', api.highlight_text('chmod 0x1ff file', 'sh'), 'chmod <span class="fm-hl-number">0x1ff</span> file');
eq('小数被整体着色', api.highlight_text('pi = 3.14;', 'js'), 'pi = <span class="fm-hl-number">3.14</span>;');

/* ---------------- HTML 转义防注入 ---------------- */
eq('尖括号与引号被转义', api.highlight_text('<b>x</b>', 'txt'), '&lt;b&gt;x&lt;/b&gt;');
eq('script 标签被转义', api.highlight_text('<script>alert(1)</script>', 'txt'), '&lt;script&gt;alert(<span class="fm-hl-number">1</span>)&lt;/script&gt;');
eq('注释内容同样转义', api.highlight_text('// <img onerror=x>', 'js'), '<span class="fm-hl-comment">// &lt;img onerror=x&gt;</span>');

/* ---------------- 原文保真（着色不增删可见字符） ---------------- */
function strip(html) {
	return html.replace(/<span class="fm-hl-[a-z]+">/g, '').replace(/<\/span>/g, '').replace(/&quot;/g, '"').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
}
const samples = [
	'hover-preinit-json: [\n\t[ "case", "ACTION", {\n\t\t"add": [ 1, 2, 0xff, 3.5 ]\n\t} ]\n]',
	'for i in 1 2 3; do echo "$i" # loop\ndone',
	'<div class="x">a <!-- c --> b</div>',
	'{"a":"str","b":[true,false,null],"c":{"d":1.5}}',
	'-- lua comment\nlocal s = "x--y"\nlocal n = 0x10'
];
for (const s of samples) {
	const html = api.highlight_text(s, 'auto');
	eq('原文保真：' + s.slice(0, 24).replace(/\n/g, '\\n'), strip(html), s);
}

/* ---------------- JSON 格式化 ---------------- */
eq('紧凑 JSON 格式化 2 空格', api.format_json_text('{"a":1,"b":[1,2]}'), '{\n  "a": 1,\n  "b": [\n    1,\n    2\n  ]\n}');
eq('已格式化 JSON 保持语义一致', api.format_json_text('{\n  "a": 1\n}'), '{\n  "a": 1\n}');
eq('JSON 字符串值不被改写', api.format_json_text('{"a":"x y"}'), '{\n  "a": "x y"\n}');
eq('非法 JSON 返回 null', api.format_json_text('{bad json'), null);
eq('带注释的 JSONC 返回 null（保留原文）', api.format_json_text('{\n  // c\n  "a": 1\n}'), null);
eq('非 JSON 文本返回 null', api.format_json_text('hello world'), null);
eq('数组 JSON 格式化', api.format_json_text('[[1],[2]]'), '[\n  [\n    1\n  ],\n  [\n    2\n  ]\n]');

/* ---------------- 扩展名注释风格映射 ---------------- */
eq('sh 归 hash', api.HL_EXT_KIND['sh'], 'hash');
eq('lua 归 dash', api.HL_EXT_KIND['lua'], 'dash');
eq('js 归 slash', api.HL_EXT_KIND['js'], 'slash');
eq('html 归 html', api.HL_EXT_KIND['html'], 'html');

console.log('高亮单元测试：PASS=' + pass + ' FAIL=' + fail);
process.exit(fail ? 1 : 0);
