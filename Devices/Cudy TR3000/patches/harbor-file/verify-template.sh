#!/bin/bash
#
# Harbor File 构建期补丁的「真实模板引擎 + 真实 lmo」验证脚本
#
# 做什么：
#   1. 从 immortalwrt/luci 固定提交拉取模板解析器与 po2lmo 的 C 源码并编译
#   2. 取 luci-app-harbor-file 模板，先跑 apply-argon-skin.sh，再跑 apply-simplify-ui.py
#   3. 用上游 po + zh_Hans.extra.po 重新编译语言包，与仓库里保存的 lmo 逐字节比对
#   4. 用真实解析器编译并执行补丁后的模板，断言：
#      - 皮肤标记/argon-skin.css 进入输出
#      - 侧栏/快速访问/虚拟视图痕迹全部移除，目录浏览关键代码仍在
#      - 用真实 C 运行时加载 lmo 后，模板里每条 <%:...%> 都能翻成中文
#
# 为什么要它：
#   本机 Windows 没有 Lua 解释器；这个脚本补上「模板引擎层 + lmo 运行时层」验证，
#   比只跑浏览器或只 grep 字符串有鉴别力：源码变化的报错会真正暴露。
#
# 运行环境：Linux（WSL Debian 或 GitHub Actions runner），需要 bash/curl/gcc/lua5.1/make/python3/git。
# 用法（在 WSL 中，用 Linux 路径）：
#   bash verify-template.sh [工作目录]
#   默认工作目录 /tmp/harbor-verify
#
# 该脚本不修改仓库文件，所有中间产物放工作目录并在成功/失败后清理。
#

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="${1:-/tmp/harbor-verify}"
LUCI_COMMIT="d6167ea0645cbd1327708d85f94824f42d0eb872"   # immortalwrt/luci, 与 v25.12.2 feed 一致
RAW="https://raw.githubusercontent.com/immortalwrt/luci/$LUCI_COMMIT/modules/luci-lua-runtime/src"
RAW_BASE="https://raw.githubusercontent.com/immortalwrt/luci/$LUCI_COMMIT/modules/luci-base/src"
PLUGIN_REPO="${PLUGIN_REPO:-https://github.com/destan19/luci-app-harbor-file.git}"
PLUGIN_REF="${PLUGIN_REF:-main}"

cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

rm -rf "$WORK"
mkdir -p "$WORK/tpl/contrib" "$WORK/plugin" "$WORK/po2lmo/lib" "$WORK/i18n"

echo "== [1/6] 拉取模板解析器与 po2lmo 源码 (immortalwrt/luci @ ${LUCI_COMMIT:0:12}) =="
for f in template_lmo.c template_lmo.h template_lualib.c template_lualib.h \
         template_parser.c template_parser.h template_utils.c template_utils.h \
         plural_formula.y; do
    curl -fsSL --retry 3 -o "$WORK/tpl/$f" "$RAW/$f"
done
for f in lemon.c lempar.c; do
    curl -fsSL --retry 3 -o "$WORK/tpl/contrib/$f" "$RAW/contrib/$f"
done
curl -fsSL --retry 3 -o "$WORK/po2lmo/po2lmo.c" "$RAW_BASE/po2lmo.c"
curl -fsSL --retry 3 -o "$WORK/po2lmo/lib/lmo.c" "$RAW_BASE/lib/lmo.c"
curl -fsSL --retry 3 -o "$WORK/po2lmo/lib/lmo.h" "$RAW_BASE/lib/lmo.h"

echo "== [2/6] 编译 parser.so 与 po2lmo =="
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
# po2lmo 用到 lib/lmo.c，后者 include "plural_formula.h"（由 lemon 刚生成在 $WORK/tpl）
gcc -std=gnu17 -O2 -I"$WORK/tpl" -o "$WORK/po2lmo/po2lmo" \
    "$WORK/po2lmo/po2lmo.c" "$WORK/po2lmo/lib/lmo.c" plural_formula.c
ls -l "$WORK/po2lmo/po2lmo"

echo "== [3/6] 取插件模板并注入 Argon 皮肤 =="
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
PKG_OUT="$WORK/out/package/app/luci-app-harbor-file"
mkdir -p "$PKG_OUT"
cp -a "$WORK/plugin/luasrc" "$WORK/plugin/htdocs" "$WORK/plugin/root" "$PKG_OUT/"
TEMPLATE="$PKG_OUT/luasrc/view/harbor_file/index.htm"

ORIG_BYTES=$(wc -c < "$TEMPLATE")
bash "$HERE/apply-argon-skin.sh" "$WORK/out" "$HERE/argon-skin.css" "luci-app-harbor-file"
SKIN_BYTES=$(wc -c < "$TEMPLATE")
echo "模板 $ORIG_BYTES 字节 -> 皮肤注入后 $SKIN_BYTES 字节（差 $((SKIN_BYTES - ORIG_BYTES))）"

echo "== [4/6] 精简 UI 补丁 + 幂等 =="
python3 "$HERE/apply-simplify-ui.py" "$PKG_OUT"
SIMPLE_BYTES=$(wc -c < "$TEMPLATE")
echo "精简后模板 $SIMPLE_BYTES 字节"
# 语言包已随补丁落地到包内，且与仓库保存的逐字节一致
cmp -s "$HERE/harbor_file_bundled.zh-cn.lmo" \
    "$PKG_OUT/root/usr/lib/lua/luci/i18n/harbor_file_bundled.zh-cn.lmo" \
    || { echo "[FAIL] 包内语言包与仓库保存的不一致"; exit 1; }
OUT2=$(python3 "$HERE/apply-simplify-ui.py" "$PKG_OUT" 2>&1)
echo "$OUT2"
echo "$OUT2" | grep -q '已包含精简标记' || { echo "[FAIL] 二次运行未走幂等路径"; exit 1; }
[ "$(wc -c < "$TEMPLATE")" = "$SIMPLE_BYTES" ] || { echo "[FAIL] 二次运行改变了文件大小"; exit 1; }
[ "$(grep -cF '<!-- HARBOR_SIMPLE_UI -->' "$TEMPLATE")" = "1" ] || { echo "[FAIL] 精简标记不是恰好一处"; exit 1; }

echo "== [5/6] 由 po 源重编语言包并与仓库 lmo 逐字节核对 =="
# 统一 LF：仓库 po 在 Windows 工作区可能是 CRLF 检出，Linux 构建拿到 LF
tr -d '\r' < "$WORK/plugin/po/zh_Hans/harbor_file.po" > "$WORK/merged.po"
printf '\n\n' >> "$WORK/merged.po"
tr -d '\r' < "$HERE/zh_Hans.extra.po" >> "$WORK/merged.po"
"$WORK/po2lmo/po2lmo" "$WORK/merged.po" "$WORK/i18n/harbor_file_bundled.zh-cn.lmo"
if ! cmp -s "$WORK/i18n/harbor_file_bundled.zh-cn.lmo" "$HERE/harbor_file_bundled.zh-cn.lmo"; then
    echo "[FAIL] 由 po 源重编出的 lmo 与仓库保存的 harbor_file_bundled.zh-cn.lmo 不一致"
    echo "       改了 po 之后必须重编并更新 patches/harbor-file/harbor_file_bundled.zh-cn.lmo"
    ls -l "$WORK/i18n/harbor_file_bundled.zh-cn.lmo" "$HERE/harbor_file_bundled.zh-cn.lmo"
    exit 1
fi
echo "po2lmo 重编产物与仓库 lmo 一致 ($(wc -c < "$HERE/harbor_file_bundled.zh-cn.lmo") 字节)"

echo "== [6/6] 用真实 LuCI 模板解析器渲染 =="
# 对照：未打任何补丁的原始模板（$WORK/plugin 是未改动的 git archive 副本）先跑一次，确认解析器本身能用
cp "$WORK/plugin/luasrc/view/harbor_file/index.htm" "$WORK/orig.htm"
lua "$HERE/verify-template.lua" "$WORK/tpl/parser.so" "$WORK/orig.htm" >/dev/null
echo "对照组（未注入模板）编译+执行通过"
lua "$HERE/verify-template.lua" "$WORK/tpl/parser.so" "$TEMPLATE" \
    --expect-skin --expect-simplified --i18n "$WORK/i18n" --expect-zh

echo "[OK] 模板引擎 + 精简 UI + 中文语言包验证全部通过"
