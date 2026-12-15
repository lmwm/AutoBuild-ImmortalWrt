#!/bin/bash
#
# Harbor File Argon 适配的「真实模板引擎」验证脚本
#
# 做什么：
#   1. 从 immortalwrt/luci 固定提交拉取模板解析器 C 源码并编译 parser.so（Lua 5.1 模块）
#   2. 取 luci-app-harbor-file 模板，跑一次 apply-argon-skin.sh 注入
#   3. 用真实解析器编译并执行注入后的模板，断言皮肤 <link>/标记/深色脚本进入输出
#
# 为什么要它：
#   本机 Windows 没有 Lua 解释器时，只能退而用浏览器渲染 CSS 效果；这个脚本补上
#   「模板引擎层」验证——注入的 <%...%> 语法是否被上游解析器接受、渲染输出是否含皮肤。
#
# 运行环境：Linux（WSL Debian 或 GitHub Actions runner），需要 bash/curl/gcc/lua5.1/make。
# 用法（在 WSL 中，用 Linux 路径）：
#   bash verify-template.sh [工作目录]
#   默认工作目录 /tmp/harbor-verify
#
# 该脚本不修改仓库文件，所有中间产物放工作目录并在成功/失败后清理（try/finally 风格）。
#

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="${1:-/tmp/harbor-verify}"
LUCI_COMMIT="d6167ea0645cbd1327708d85f94824f42d0eb872"   # immortalwrt/luci, 与 v25.12.2 feed 一致
RAW="https://raw.githubusercontent.com/immortalwrt/luci/$LUCI_COMMIT/modules/luci-lua-runtime/src"
PLUGIN_REPO="${PLUGIN_REPO:-https://github.com/destan19/luci-app-harbor-file.git}"
PLUGIN_REF="${PLUGIN_REF:-main}"

cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

rm -rf "$WORK"
mkdir -p "$WORK/tpl/contrib" "$WORK/plugin"

echo "== [1/5] 拉取模板解析器源码 (immortalwrt/luci @ ${LUCI_COMMIT:0:12}) =="
for f in template_lmo.c template_lmo.h template_lualib.c template_lualib.h \
         template_parser.c template_parser.h template_utils.c template_utils.h \
         plural_formula.y; do
    curl -fsSL --retry 3 -o "$WORK/tpl/$f" "$RAW/$f"
done
for f in lemon.c lempar.c; do
    curl -fsSL --retry 3 -o "$WORK/tpl/contrib/$f" "$RAW/contrib/$f"
done

echo "== [2/5] 编译 parser.so =="
# Lua 5.1 头文件：Debian 下是 /usr/include/lua5.1（liblua5.1-0-dev 提供）
LUA_INC=""
for d in /usr/include/lua5.1 /usr/local/include/lua5.1; do
    [ -f "$d/lua.h" ] && { LUA_INC="-I$d"; break; }
done
if [ -z "$LUA_INC" ]; then
    echo "[ERROR] 未找到 lua.h，请安装 liblua5.1-0-dev（apt-get install -y liblua5.1-0-dev）"
    exit 1
fi
echo "使用 Lua 头文件: $LUA_INC"
cd "$WORK/tpl"
cc -std=gnu17 -o contrib/lemon contrib/lemon.c
./contrib/lemon -q plural_formula.y
gcc -std=gnu17 -shared -fPIC -DNDEBUG $LUA_INC -o parser.so \
    template_lmo.c template_parser.c template_utils.c template_lualib.c plural_formula.c
ls -l parser.so

echo "== [3/5] 取插件模板并注入皮肤 =="
# 优先用工作区里已有的只读参考仓库（References/luci-app-harbor-file），
# 避免网络；也保证验证的模板与构建时 add_or_keep 拉到的同一来源。
# 脚本位置: <repo>/Devices/Cudy TR3000/patches/harbor-file/
# 工作区根: 往上 5 级（harbor-file -> patches -> Cudy TR3000 -> Devices -> repo -> 工作区根）
WS_ROOT="$(cd "$HERE/../../../../.." && pwd)"
if [ -d "$WS_ROOT/References/luci-app-harbor-file" ]; then
    SRC="$WS_ROOT/References/luci-app-harbor-file"
    echo "使用本地参考仓库: $SRC"
    git -C "$SRC" archive HEAD | tar -x -C "$WORK/plugin"
else
    echo "本地无参考仓库，改从 GitHub 克隆 $PLUGIN_REPO"
    git clone --depth 1 "$PLUGIN_REPO" "$WORK/plugin"
fi
mkdir -p "$WORK/out/package/app/luci-app-harbor-file"
cp -a "$WORK/plugin/luasrc" "$WORK/plugin/htdocs" "$WORK/out/package/app/luci-app-harbor-file/"

ORIG="$WORK/out/package/app/luci-app-harbor-file/luasrc/view/harbor_file/index.htm"
ORIG_BYTES=$(wc -c < "$ORIG")
bash "$HERE/apply-argon-skin.sh" "$WORK/out" "$HERE/argon-skin.css" "luci-app-harbor-file"
NEW_BYTES=$(wc -c < "$ORIG")
echo "原始模板 $ORIG_BYTES 字节 -> 注入后 $NEW_BYTES 字节（差 $((NEW_BYTES - ORIG_BYTES))）"

echo "== [4/5] 幂等：二次注入应跳过 =="
OUT2=$(bash "$HERE/apply-argon-skin.sh" "$WORK/out" "$HERE/argon-skin.css" "luci-app-harbor-file" 2>&1)
echo "$OUT2"
echo "$OUT2" | grep -q '已注入过' || { echo "[FAIL] 二次注入未走幂等路径"; exit 1; }
[ "$(wc -c < "$ORIG")" = "$NEW_BYTES" ] || { echo "[FAIL] 二次注入改变了文件大小"; exit 1; }

echo "== [5/5] 用真实 LuCI 模板解析器渲染 =="
# 对照：未注入的原始模板（$WORK/plugin 是注入前的干净副本）先跑一次，确认解析器本身能用
cp "$WORK/plugin/luasrc/view/harbor_file/index.htm" "$WORK/orig.htm"
lua "$HERE/verify-template.lua" "$WORK/tpl/parser.so" "$WORK/orig.htm" >/dev/null
echo "对照组（未注入模板）编译+执行通过"
lua "$HERE/verify-template.lua" "$WORK/tpl/parser.so" "$ORIG" --expect-skin

echo "[OK] 模板引擎验证全部通过"
