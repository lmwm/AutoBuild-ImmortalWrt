/*
 * 文本高亮 / JSON 美化单元测试：从 overview.js 抽取「文本高亮与 JSON 美化」段落在 Node 里执行。
 * 覆盖：行注释（// # -- ;）、块注释（/* *\/ <!-- --> {# #}）、字符串内不误判注释、
 * JSON 键识别、数字词边界、HTML 转义防注入、JSON 2 空格格式化与非法 JSON 返回 null。
 *
 * 用法：node tests/highlight.test.js htdocs/luci-static/resources/view/filemanage/overview.js
 */
'use strict';

const fs = require('fs');
const path = require('path');

const srcPath = process.argv[2] || path.join(__dirname, '..', 'htdocs/luci-static/resources/view/filemanage/overview.js');
const src = fs.readFileSync(srcPath, 'utf8');

const start = src.indexOf('/* ==================== 文本高亮与 JSON 美化 ==================== */');
const end = src.indexOf('/* ---------------- 视图 ---------------- */');
if (start < 0 || end < 0 || start >= end) {
	console.error('无法在 overview.js 中定位「文本高亮与 JSON 美化」段落');
	process.exit(1);
}
const body = src.slice(start, end);
const api = new Function(body + '\nreturn { highlight_text, format_json_text, hl_escape, HL_EXT_KIND, HL_EXT_LANG, HL_LANGS };')();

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
eq('lua: -- 行注释被着色', api.highlight_text('local a = 1 -- note', 'lua'), '<span class="fm-hl-keyword">local</span> a = <span class="fm-hl-number">1</span> <span class="fm-hl-comment">-- note</span>');
eq('js: // 行注释被着色', api.highlight_text('let a = 1; // note', 'js'), '<span class="fm-hl-keyword">let</span> a = <span class="fm-hl-number">1</span>; <span class="fm-hl-comment">// note</span>');
eq('ini: ; 行注释被着色', api.highlight_text('key=value ; comment', 'conf'), '<span class="fm-hl-key">key</span>=value <span class="fm-hl-comment">; comment</span>');

/* ---------------- 块注释 ---------------- */
eq('css: /* */ 块注释被着色', api.highlight_text('/* multi\nline */ body {}', 'css'), '<span class="fm-hl-comment">/* multi\nline */</span> body {}');
eq('html: <!-- --> 注释被着色', api.highlight_text('<p>hi</p><!-- c -->', 'html'), '<span class="fm-hl-tag">&lt;p&gt;</span>hi<span class="fm-hl-tag">&lt;/p&gt;</span><span class="fm-hl-comment">&lt;!-- c --&gt;</span>');
eq('块注释未闭合时着色到行尾', api.highlight_text('a /* no end', 'js'), 'a <span class="fm-hl-comment">/* no end</span>');

/* ---------------- 字符串内不误判注释 ---------------- */
eq('字符串里的 // 不是注释', api.highlight_text('var u = "http://x.com"; var b = 2;', 'js'), '<span class="fm-hl-keyword">var</span> u = <span class="fm-hl-string">&quot;http://x.com&quot;</span>; <span class="fm-hl-keyword">var</span> b = <span class="fm-hl-number">2</span>;');
eq('字符串里的 # 不是注释', api.highlight_text('x = "a # b" # real', 'sh'), 'x = <span class="fm-hl-string">&quot;a # b&quot;</span> <span class="fm-hl-comment"># real</span>');
eq('转义引号不截断字符串', api.highlight_text('s = "a \\" b" // c', 'js'), 's = <span class="fm-hl-string">&quot;a \\&quot; b&quot;</span> <span class="fm-hl-comment">// c</span>');

/* ---------------- JSON 键 / 字符串 / 数字 ---------------- */
eq('JSON 键被着色为 key', api.highlight_text('{"name": "x", "n": 1}', 'json'), '{<span class="fm-hl-key">&quot;name&quot;</span>: <span class="fm-hl-string">&quot;x&quot;</span>, <span class="fm-hl-key">&quot;n&quot;</span>: <span class="fm-hl-number">1</span>}');
eq('JSONC 带注释仍识别', api.highlight_text('{\n  // c\n  "a": 1\n}', 'jsonc'), '{\n  <span class="fm-hl-comment">// c</span>\n  <span class="fm-hl-key">&quot;a&quot;</span>: <span class="fm-hl-number">1</span>\n}');
eq('JSON 数组字符串不是键', api.highlight_text('["a", "b"]', 'json'), '[<span class="fm-hl-string">&quot;a&quot;</span>, <span class="fm-hl-string">&quot;b&quot;</span>]');

/* ---------------- 数字词边界 ---------------- */
eq('变量名中的数字不单独着色', api.highlight_text('var x1 = 2;', 'js'), '<span class="fm-hl-keyword">var</span> x1 = <span class="fm-hl-number">2</span>;');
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
/* r45：格式化必须文本保真，不能经 JSON.parse/stringify 改写数据（保存会写回格式化文本） */
eq('JSON 大整数不被双精度改写', api.format_json_text('{"id":9007199254740993}'), '{\n  "id": 9007199254740993\n}');
eq('JSON 超出 2^64 的整数原样保留', api.format_json_text('{"id":18446744073709551617}'), '{\n  "id": 18446744073709551617\n}');
eq('JSON 重复键不丢弃', api.format_json_text('{"a":1,"a":2}'), '{\n  "a": 1,\n  "a": 2\n}');
eq('JSON 数字写法原样保留（1.0/1e3/-0/1e400）', api.format_json_text('{"a":1.0,"b":1e3,"c":-0,"d":1e400}'), '{\n  "a": 1.0,\n  "b": 1e3,\n  "c": -0,\n  "d": 1e400\n}');
eq('JSON \\uXXXX 转义原样保留', api.format_json_text('{"s":"\\u4e2d"}'), '{\n  "s": "\\u4e2d"\n}');
eq('JSON 空对象/空数组保持一行', api.format_json_text('{"a":{},"b":[]}'), '{\n  "a": {},\n  "b": []\n}');
eq('JSON 嵌套缩进与键序保持', api.format_json_text('{"b":[1,{"c":2}],"a":"x"}'), '{\n  "b": [\n    1,\n    {\n      "c": 2\n    }\n  ],\n  "a": "x"\n}');

/* ---------------- 扩展名注释风格映射 ---------------- */
eq('sh 归 hash', api.HL_EXT_KIND['sh'], 'hash');
eq('lua 归 dash', api.HL_EXT_KIND['lua'], 'dash');
eq('js 归 slash', api.HL_EXT_KIND['js'], 'slash');
eq('html 归 html', api.HL_EXT_KIND['html'], 'html');

/* ==================== r39：多格式增强 ==================== */

/* ---- shell：关键字 / 变量 / 布尔 ---- */
eq('shell: 关键字着色', api.highlight_text('if [ -f x ]; then echo ok; fi', 'sh'), '<span class="fm-hl-keyword">if</span> [ -f x ]; <span class="fm-hl-keyword">then</span> echo ok; <span class="fm-hl-keyword">fi</span>');
eq('shell: $变量着色（引号外）', api.highlight_text('echo $HOME ${PATH} $1', 'sh'), 'echo <span class="fm-hl-var">$HOME</span> <span class="fm-hl-var">${PATH}</span> <span class="fm-hl-var">$1</span>');
eq('shell: 注释优先于关键字', api.highlight_text('echo ok # if then fi', 'sh'), 'echo ok <span class="fm-hl-comment"># if then fi</span>');
eq('shell: 非关键字的普通词不着色', api.highlight_text('echo hello world', 'sh'), 'echo hello world');

/* ---- conf / ini：行首键着色 ---- */
eq('conf: 行首键着色', api.highlight_text('option enabled 1\nlist key value', 'conf'), '<span class="fm-hl-keyword">option</span> <span class="fm-hl-key">enabled</span> <span class="fm-hl-number">1</span>\n<span class="fm-hl-keyword">list</span> <span class="fm-hl-key">key</span> value');
eq('conf: 布尔值着色', api.highlight_text('option enabled true', 'conf'), '<span class="fm-hl-keyword">option</span> <span class="fm-hl-key">enabled</span> <span class="fm-hl-bool">true</span>');

/* ---- js / ts：关键字与布尔 ---- */
eq('js: 关键字与布尔', api.highlight_text('const a = true; return null;', 'js'), '<span class="fm-hl-keyword">const</span> a = <span class="fm-hl-bool">true</span>; <span class="fm-hl-keyword">return</span> <span class="fm-hl-bool">null</span>;');
eq('ts: 箭头函数关键字', api.highlight_text('async function f() { await x; }', 'ts'), '<span class="fm-hl-keyword">async</span> <span class="fm-hl-keyword">function</span> f() { <span class="fm-hl-keyword">await</span> x; }');

/* ---- python：关键字与 True/False/None ---- */
eq('python: 关键字与布尔', api.highlight_text('def f():\n    return True', 'py'), '<span class="fm-hl-keyword">def</span> f():\n    <span class="fm-hl-keyword">return</span> <span class="fm-hl-bool">True</span>');

/* ---- sql：大小写不敏感关键字 ---- */
eq('sql: 大小写不敏感关键字', api.highlight_text('SELECT * FROM t WHERE a = 1', 'sql'), '<span class="fm-hl-keyword">SELECT</span> * <span class="fm-hl-keyword">FROM</span> t <span class="fm-hl-keyword">WHERE</span> a = <span class="fm-hl-number">1</span>');
eq('sql: -- 注释', api.highlight_text('select 1; -- q', 'sql'), '<span class="fm-hl-keyword">select</span> <span class="fm-hl-number">1</span>; <span class="fm-hl-comment">-- q</span>');

/* ---- c / java 系：关键字 ---- */
eq('c: 关键字', api.highlight_text('static int main(void) { return 0; }', 'c'), '<span class="fm-hl-keyword">static</span> <span class="fm-hl-keyword">int</span> main(<span class="fm-hl-keyword">void</span>) { <span class="fm-hl-keyword">return</span> <span class="fm-hl-number">0</span>; }');

/* ---- css：行首键 ---- */
eq('css: 属性键着色', api.highlight_text('body { color: red; }', 'css'), 'body { <span class="fm-hl-key">color</span>: red; }');
eq('css: 注释与键并存', api.highlight_text('/* c */\n.a {\n  margin: 0;\n}', 'css'), '<span class="fm-hl-comment">/* c */</span>\n.a {\n  <span class="fm-hl-key">margin</span>: <span class="fm-hl-number">0</span>;\n}');

/* ---- yaml：键与布尔 ---- */
eq('yaml: 键与布尔', api.highlight_text('name: foo\nenabled: true # on', 'yaml'), '<span class="fm-hl-key">name</span>: foo\n<span class="fm-hl-key">enabled</span>: <span class="fm-hl-bool">true</span> <span class="fm-hl-comment"># on</span>');

/* ---- html / xml：标签与属性 ---- */
eq('html: 简单标签整体着色', api.highlight_text('<p>hi</p>', 'html'), '<span class="fm-hl-tag">&lt;p&gt;</span>hi<span class="fm-hl-tag">&lt;/p&gt;</span>');
eq('html: 带属性标签（属性名 attr、值 string）', api.highlight_text('<div class="x" id=\'y\'>a</div>', 'html'), '<span class="fm-hl-tag">&lt;div</span> <span class="fm-hl-attr">class</span>=<span class="fm-hl-string">&quot;x&quot;</span> <span class="fm-hl-attr">id</span>=<span class="fm-hl-string">\'y\'</span>&gt;a<span class="fm-hl-tag">&lt;/div&gt;</span>');
eq('xml: 自闭合标签', api.highlight_text('<br/>', 'xml'), '<span class="fm-hl-tag">&lt;br/&gt;</span>');

/* ---- JSON：布尔与 null ---- */
eq('json: true/false/null 着色为 bool', api.highlight_text('{"a": true, "b": null}', 'json'), '{<span class="fm-hl-key">&quot;a&quot;</span>: <span class="fm-hl-bool">true</span>, <span class="fm-hl-key">&quot;b&quot;</span>: <span class="fm-hl-bool">null</span>}');

/* ---- 未识别扩展名 auto：仍只识别注释/字符串/数字 ---- */
eq('auto: 不误伤普通文本关键字', api.highlight_text('select from where 1', 'unknown'), 'select from where <span class="fm-hl-number">1</span>');
eq('auto: <!-- --> 注释整体识别', api.highlight_text('a <!-- c --> b', 'unknown'), 'a <span class="fm-hl-comment">&lt;!-- c --&gt;</span> b');

/* ---- 多格式原文保真 ---- */
const more_samples = [
	'if [ -f /etc/banner ]; then echo "$HOME"; fi # c',
	'option enabled \'1\'',
	'SELECT a, b FROM t WHERE x = \'y\'; -- c',
	'{"k": [true, false, null, 1.5]}',
	'<a href="x?a=1&b=2" title=\'t\'>y</a>',
	'def f(x):\n    return x + 1  # c'
];
for (const s of more_samples) {
	const html = api.highlight_text(s, 'auto');
	eq('原文保真2：' + s.slice(0, 24).replace(/\n/g, '\\n'), strip(html), s);
}

/* ---- 语言映射 ---- */
eq('sh 归 shell', api.HL_EXT_LANG['sh'], 'shell');
eq('py 归 python', api.HL_EXT_LANG['py'], 'python');
eq('yaml 归 yaml', api.HL_EXT_LANG['yml'], 'yaml');
eq('css 归 css', api.HL_EXT_LANG['css'], 'css');
eq('svg 归 xml', api.HL_EXT_LANG['svg'], 'xml');
eq('txt 归 plain', api.HL_EXT_LANG['txt'], 'plain');

console.log('高亮单元测试：PASS=' + pass + ' FAIL=' + fail);
process.exit(fail ? 1 : 0);
