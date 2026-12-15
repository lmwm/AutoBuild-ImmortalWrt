-- 用真实 LuCI 模板解析器（C 实现 lmo/lexer，Lua 5.1）渲染 harbor-file 模板
-- 目的：验证构建期注入没有破坏模板语法，且注入的皮肤 <link> 进入渲染输出
-- 运行环境：WSL Debian（lua5.1 + gcc），解析器源码取自 immortalwrt/luci d6167ea0
--
-- 用法: lua tpl-check.lua <parser.so> <模板文件> [--expect-skin]
-- 退出码 0 = 编译+执行通过且满足断言；非 0 = 失败
--
-- 说明：真实 LuCI 渲染时 resource=<resourcebase>（/luci-static/resources），
-- 本脚本的 viewns 也按此设。上游注释里说 <%=resource%> 在部分环境被解析成
-- 空串属宿主环境差异，不是模板缺陷 —— 判据只看「注入片段存在与否」。

local so, tpl, expect = arg[1], arg[2], arg[3]
local P = assert(package.loadlib(so, "luaopen_luci_template_parser"))()
local fn, _, err = P.parse(tpl)
if not fn then
  io.write("COMPILE FAIL: " .. tostring(err) .. "\n")
  os.exit(1)
end
io.write("COMPILE OK: " .. tpl .. "\n")

local chunks = {}
local includes = {}
local viewns = setmetatable({
  resource = "/luci-static/resources",
  media    = "/luci-static/argon",
  theme    = "argon",
  _          = function(s) return s end,
  translate  = function(s) return s end,
  translatef = function(s) return s end,
  include = function(name) includes[#includes+1] = name; return "" end,
  write   = function(s) chunks[#chunks+1] = tostring(s or "") end,
  attr    = function() return "" end,
  ifattr  = function() return "" end,
  url     = function(...) return "/cgi-bin/luci/" .. table.concat({...}, "/") end,
  pcdata  = function(s) return s end,
  striptags = function(s) return s end,
  http    = { getenv = function() return "" end },
}, { __index = function(_, k) return function() return "" end end })

setfenv(fn, setmetatable({}, { __index = function(tbl, key)
  return rawget(tbl, key) or viewns[key]
end }))

local ok, err2 = pcall(fn)
if not ok then
  io.write("EXEC FAIL: " .. tostring(err2) .. "\n")
  os.exit(1)
end
local out = table.concat(chunks)
io.write("EXEC OK: 输出字节=" .. #out .. ", include 序列=" .. table.concat(includes, " -> ") .. "\n")

if expect == "--expect-skin" then
  local m = out:find("<!-- ARGON_SKIN -->", 1, true)
  local l = out:find("argon-skin.css", 1, true)
  local s = out:find("data-argon-dark", 1, true)
  io.write("输出含 ARGON_SKIN 标记: " .. tostring(m ~= nil) .. "\n")
  io.write("输出含 argon-skin.css 引用: " .. tostring(l ~= nil) .. "\n")
  io.write("输出含深色判定脚本: " .. tostring(s ~= nil) .. "\n")
  if not (m and l and s) then
    io.write("ASSERT FAIL\n")
    os.exit(1)
  end
  io.write("ASSERT PASS\n")
end
os.exit(0)
