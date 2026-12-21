-- 用真实 LuCI 模板解析器（C 实现 lmo/lexer，Lua 5.1）渲染 file 模板
-- 目的：验证构建期注入（Argon 皮肤、精简 UI）没有破坏模板语法，注入的皮肤与中文翻译进入渲染输出
-- 运行环境：WSL Debian（lua5.1 + gcc），解析器源码取自 immortalwrt/luci d6167ea0
--
-- 用法: lua verify-template.lua <parser.so> <模板文件> [选项...]
--   --expect-skin        断言 ARGON_SKIN 标记与 argon-skin.css 引用进入输出
--   --expect-simplified  断言侧边栏/快速访问/虚拟视图已移除，且关键目录浏览代码仍在
--   --i18n <目录>        加载该目录下的 *.zh-cn.lmo（真实 C 运行时 lmo_load_catalog）
--   --expect-zh          断言模板里每条 <%:...%> 都能翻译成中文，且关键中文文案进入输出
--   --expect-heading     断言顶部有 <h2 name="content"> 页头标题行且位于主面板之前
--   --expect-no-about    断言「关于」整块（按钮/对话框/作者/版权）已删除
--   --expect-no-settings 断言设置页整块（对话框/齿轮/nginx/uhttpd/缩略图控件）已删除
--   --dump <文件>        把渲染后的 HTML 写到文件（供浏览器验证使用）
-- 退出码 0 = 编译+执行通过且满足全部断言；非 0 = 失败
--
-- 说明：真实 LuCI 渲染时 resource=<resourcebase>（/luci-static/resources），
-- 本脚本的 viewns 也按此设。上游注释里说 <%=resource%> 在部分环境被解析成
-- 空串属宿主环境差异，不是模板缺陷 —— 判据只看「注入片段存在与否」。

local so, tpl = arg[1], arg[2]
local opts = {}
do
  local i = 3
  while arg[i] ~= nil do
    local a = arg[i]
    if a == "--expect-skin" then
      opts.skin = true
    elseif a == "--expect-simplified" then
      opts.simplified = true
    elseif a == "--i18n" then
      i = i + 1
      opts.i18n = arg[i]
    elseif a == "--expect-zh" then
      opts.zh = true
    elseif a == "--expect-heading" then
      opts.heading = true
    elseif a == "--expect-no-about" then
      opts.no_about = true
    elseif a == "--expect-no-settings" then
      opts.no_settings = true
    elseif a == "--dump" then
      i = i + 1
      opts.dump = arg[i]
    else
      io.write("UNKNOWN OPTION: " .. tostring(a) .. "\n")
      os.exit(2)
    end
    i = i + 1
  end
end

local P = assert(package.loadlib(so, "luaopen_luci_template_parser"))()

-- 注意：真实 LuCI 的 <%:...%> 翻译发生在模板编译期（template_utils.c 的
-- luastr_translate 在 template_parser 回调里查当前 lmo 目录），所以必须先加载
-- 语言包、再调用 P.parse(tpl)；渲染期改 viewns.translate 对它不起作用。
if opts.i18n then
  local loaded = P.load_catalog("zh-cn", opts.i18n)
  io.write("LOAD_CATALOG zh-cn: " .. tostring(loaded) .. "\n")
  if not loaded then
    io.write("ASSERT FAIL: 无法加载中文语言包目录 " .. tostring(opts.i18n) .. "\n")
    os.exit(1)
  end
  local changed = P.change_catalog("zh-cn")
  io.write("CHANGE_CATALOG zh-cn: " .. tostring(changed) .. "\n")
  if not changed then
    io.write("ASSERT FAIL: 无法切换语言包到 zh-cn\n")
    os.exit(1)
  end
end

local fn, _, err = P.parse(tpl)
if not fn then
  io.write("COMPILE FAIL: " .. tostring(err) .. "\n")
  os.exit(1)
end
io.write("COMPILE OK: " .. tpl .. "\n")

local function identity(s) return s end

local chunks = {}
local includes = {}
local viewns = setmetatable({
  resource = "/luci-static/resources",
  media    = "/luci-static/argon",
  theme    = "argon",
  _          = identity,
  translate  = identity,
  translatef = identity,
  include = function(name) includes[#includes+1] = name; return "" end,
  write   = function(s) chunks[#chunks+1] = tostring(s or "") end,
  attr    = function() return "" end,
  ifattr  = function() return "" end,
  url     = function(...) return "/cgi-bin/luci/" .. table.concat({...}, "/") end,
  pcdata  = function(s) return s end,
  striptags = function(s) return s end,
  http    = { getenv = function() return "" end },
}, { __index = function(_, k) return function() return "" end end })

if opts.i18n then
  local translate = function(s)
    local t = P.translate(s)
    if t == nil then return s end
    return t
  end
  viewns.translate = translate
  viewns.translatef = function(s, ...)
    local ok, res = pcall(string.format, translate(s), ...)
    if ok then return res end
    return translate(s)
  end
  viewns._ = translate
end

-- 模板里的 <%=...%> 会用到 LuCI 提供的 resource/url 等变量，也会用到 Lua 标准库
-- （如 tostring）。所以查不到 viewns 时必须回落 _G，不能用一个「返回空串的伪函数」
-- 兜底 —— 那样会把 tostring(resource) 变成空串（曾导致渲染出来的资源/API URL 全是空）。
setfenv(fn, setmetatable({}, { __index = function(tbl, key)
  local v = rawget(tbl, key)
  if v ~= nil then return v end
  v = rawget(viewns, key)
  if v ~= nil then return v end
  return _G[key]
end }))

local ok, err2 = pcall(fn)
if not ok then
  io.write("EXEC FAIL: " .. tostring(err2) .. "\n")
  os.exit(1)
end
local out = table.concat(chunks)
io.write("EXEC OK: 输出字节=" .. #out .. ", include 序列=" .. table.concat(includes, " -> ") .. "\n")

if opts.dump then
  local f = assert(io.open(opts.dump, "wb"))
  f:write(out)
  f:close()
  io.write("DUMPED: " .. opts.dump .. " (" .. #out .. " 字节)\n")
end

local failed = false
local function check(cond, label)
  io.write((cond and "PASS " or "FAIL ") .. label .. "\n")
  if not cond then failed = true end
end

if opts.skin then
  local m = out:find("<!-- ARGON_SKIN -->", 1, true)
  local l = out:find("argon-skin.css", 1, true)
  io.write("输出含 ARGON_SKIN 标记: " .. tostring(m ~= nil) .. "\n")
  io.write("输出含 argon-skin.css 引用: " .. tostring(l ~= nil) .. "\n")
  check(m ~= nil, "输出含 ARGON_SKIN 标记")
  check(l ~= nil, "输出含 argon-skin.css 引用")
end

if opts.simplified then
  -- 不应再出现的侧栏/虚拟视图痕迹
  local forbidden = {
    "fm_sidebar", "fm-sidebar", "fm-nav-", "render_sidebar", "create_sidebar_button",
    "show_virtual", "quick_access", "this_pc", "state.navigation", "refresh_navigation",
    "render_group", "prepare_drive_item", "prepare_folder_item", "Quick access", "This device",
    "Common folders are created under this directory",
  }
  for _, token in ipairs(forbidden) do
    check(out:find(token, 1, true) == nil, "已移除 " .. token)
  end
  -- 目录浏览必需的东西仍在
  -- fm_up 按钮已在 2026-12-21 删除，上一级改由列表顶部「..」项承担
  local required = {
    'id="fm_content"', 'id="fm_address"',
    "function open_path(path, add_history, select_path)",
    "function render_breadcrumb()",
    "open_path('/', true);",
    "grid-template-columns: minmax(0, 1fr);",
  }
  for _, token in ipairs(required) do
    check(out:find(token, 1, true) ~= nil, "保留 " .. token)
  end
end

-- 页头标题行：与 LuCI 官方模板一致，用 <h2 name="content"> 位于主面板之前
-- （依据 ucode/template/error404.ut：{% include('header') %} 后紧跟 <h2 name="content">）
if opts.heading then
  local head_pos = out:find('<h2 name="content"', 1, true)
  local box_pos = out:find('<div class="file-manager">', 1, true)
  local heading_pos = out:find('class="fm-page-heading"', 1, true)
  check(head_pos ~= nil, "输出含 h2[name=content] 页头标题行")
  check(heading_pos ~= nil, "页头标题行带 fm-page-heading 类")
  check(head_pos ~= nil and box_pos ~= nil and head_pos < box_pos, "页头标题行在主面板之前")
end

-- 「关于」整块已按用户要求删除：工具栏按钮、对话框、专属样式都不得残留
-- 注意：不要断言 FanchmWrt —— 设置页「Web 服务」的功能说明里本来就会出现该系统名，
-- 它属于设置有功能文案，与「关于」无关。
if opts.no_about then
  for _, token in ipairs({
    'id="fm_about"', "fm_about_dialog", "fm-about-", "www.fanchmwrt.com",
    "All rights reserved",
  }) do
    check(out:find(token, 1, true) == nil, "已移除「关于」的 " .. token)
  end
end

if opts.zh then
  local f = assert(io.open(tpl, "rb"))
  local raw = f:read("*a")
  f:close()
  local missing, total = {}, 0
  for msg in raw:gmatch("<%%:(.-)%%>") do
    total = total + 1
    -- "ASCII" 是术语，上游 po 的译文就是 ASCII 本身；po2lmo 会省略「译文与原文相同」
    -- 的条目，因此查不到属正常，其余任何 nil 都算未翻译。
    if P.translate(msg) == nil and msg ~= "ASCII" then missing[msg] = true end
  end
  local missing_count = 0
  for msg in pairs(missing) do
    missing_count = missing_count + 1
    if missing_count <= 20 then io.write("  UNTRANSLATED: " .. msg .. "\n") end
  end
  io.write(string.format("模板翻译标记 %d 处，未翻译 %d 种\n", total, missing_count))
  check(missing_count == 0, "模板里的 <%:...%> 全部有中文翻译")
  -- 关键界面文案确实进入渲染输出
  -- 注意：不要断言「缩略图缓存保存在该目录」——那是已删除的「主目录」设置项说明。
  for _, zh in ipairs({ "系统磁盘", "新建文件夹", "设置", "属性" }) do
    check(out:find(zh, 1, true) ~= nil, "输出含中文文案 " .. zh)
  end
  check(out:find("<%:", 1, true) == nil, "输出没有未渲染的 <%: 标记")
end

-- 设置页已整体删除：对话框、齿轮按钮、设置/nginx/uhttpd/缩略图相关控件都不得残留
if opts.no_settings then
  for _, token in ipairs({
    'id="fm_settings_dialog"', 'id="fm_settings"', "fm-settings-", "fm_nginx_",
    "fm_thumbnail_", 'id="fm_thumbnail_dialog"', "save_preferences",
    "nginx_install_start", "thumbnail_generate_start", "uhttpd_script_timeout",
    "uhttpd_network_timeout",
  }) do
    check(out:find(token, 1, true) == nil, "已移除设置页的 " .. token)
  end
  -- 文件管理主功能必须仍在
  -- 注意：fm_back/fm_forward/fm_up 与 fm_refresh 均已在 2026-12-21 删除
  -- （工具栏只留「查看」），上一级改由目录列表顶部的「..」项承担。
  -- 底部详情栏（.fm-details）同时删除，权限改为详情视图里的一列。
  for _, token in ipairs({
    'id="fm_content"', 'id="fm_address"', 'id="fm_view"',
    "function render_directory(data)", "function create_parent_item(parent_path)",
    "fm-path-input", "function format_permission_label(mode)", "fm-item-mode",
    'id="fm_upload"', "fm-item-owner", "fm-item-group", "labels.owner", "labels.group",
    "function item_icon_name(item, kind)", "link_broken",
  }) do
    check(out:find(token, 1, true) ~= nil, "仍保留 " .. token)
  end
  -- 已删除的工具栏按钮与底部详情栏不得回归
  for _, token in ipairs({
    'id="fm_back"', 'id="fm_forward"', 'id="fm_up"', 'id="fm_refresh"',
    "fm-crumb", "append_crumb", "fm-details", "fm_detail_", "render_details",
    "fm_menu_upload", "fm-item-type",
  }) do
    check(out:find(token, 1, true) == nil, "已移除 " .. token)
  end
end

if failed then
  io.write("ASSERT FAIL\n")
  os.exit(1)
end
io.write("ASSERT PASS\n")
os.exit(0)
