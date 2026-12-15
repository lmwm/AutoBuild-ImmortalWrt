#!/bin/bash
#
# Harbor File 应用包的「真实模板引擎 + 真实 lmo」验证脚本
#
# 验证对象就是本应用包自身（tests/ 的上一级目录），不是临时打补丁的副本：
#   ../Makefile                              标准 LuCI 应用 Makefile（luci.mk）
#   ../luasrc/view/harbor_file/index.htm     精简 UI + 注入 Argon 皮肤后的模板
#   ../po/zh_Hans/harbor_file.po             合并后的完整中文翻译源
#   ../root/usr/lib/lua/luci/i18n/harbor_file_bundled.zh-cn.lmo  随主包安装的语言包
#
# 做什么：
#   1. 从 immortalwrt/luci 固定提交拉取模板解析器与 po2lmo 的 C 源码并编译
#   2. 检查应用包结构（标准 Makefile、luasrc/htdocs/po/root 必要文件）
#   3. 用 po/zh_Hans/harbor_file.po 重新编译语言包，与仓库内的 lmo 逐字节比对
#   4. 用真实 LuCI 模板解析器编译并执行模板，断言：
#      - 皮肤标记/argon-skin.css 进入输出
#      - 侧栏/快速访问/虚拟视图痕迹全部移除，目录浏览关键代码仍在
#      - 用真实 C 运行时加载 lmo 后，模板里每条 <%:...%> 都能翻成中文
#
# 运行环境：Linux（WSL Debian 或 GitHub Actions runner），需要 bash/curl/gcc/lua5.1/make/python3/git。
# 用法（在 WSL 中，用 Linux 路径）：
#   bash <应用包>/tests/verify-template.sh [工作目录]
#   默认工作目录 /tmp/harbor-verify
#
# 该脚本不修改应用包文件，所有中间产物放工作目录并在成功/失败后清理。
#

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$(cd "$HERE/.." && pwd)"
WORK="${1:-/tmp/harbor-verify}"
LUCI_COMMIT="d6167ea0645cbd1327708d85f94824f42d0eb872"   # immortalwrt/luci, 与 v25.12.2 feed 一致
RAW="https://raw.githubusercontent.com/immortalwrt/luci/$LUCI_COMMIT/modules/luci-lua-runtime/src"
RAW_BASE="https://raw.githubusercontent.com/immortalwrt/luci/$LUCI_COMMIT/modules/luci-base/src"
# 下载小文件；加连接/总时长上限，避免网络抽风时无限挂起（曾实测 curl 卡住 6 分钟）
CURL="curl -fsSL --retry 3 --connect-timeout 15 --max-time 90"

cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

rm -rf "$WORK"
mkdir -p "$WORK/tpl/contrib" "$WORK/po2lmo/lib" "$WORK/i18n"

echo "== [1/4] 拉取模板解析器与 po2lmo 源码 (immortalwrt/luci @ ${LUCI_COMMIT:0:12}) =="
for f in template_lmo.c template_lmo.h template_lualib.c template_lualib.h \
         template_parser.c template_parser.h template_utils.c template_utils.h \
         plural_formula.y; do
    $CURL -o "$WORK/tpl/$f" "$RAW/$f"
done
for f in lemon.c lempar.c; do
    $CURL -o "$WORK/tpl/contrib/$f" "$RAW/contrib/$f"
done
$CURL -o "$WORK/po2lmo/po2lmo.c" "$RAW_BASE/po2lmo.c"
$CURL -o "$WORK/po2lmo/lib/lmo.c" "$RAW_BASE/lib/lmo.c"
$CURL -o "$WORK/po2lmo/lib/lmo.h" "$RAW_BASE/lib/lmo.h"

echo "== [2/4] 编译 parser.so 与 po2lmo =="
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

echo "== [3/4] 检查应用包结构（标准可编译 LuCI 应用） =="
TEMPLATE="$APP/luasrc/view/harbor_file/index.htm"
LMO="$APP/root/usr/lib/lua/luci/i18n/harbor_file_bundled.zh-cn.lmo"
PO="$APP/po/zh_Hans/harbor_file.po"
for f in "$APP/Makefile" "$APP/luasrc/controller/harbor_file.lua" "$TEMPLATE" "$PO" "$LMO" \
         "$APP/htdocs/luci-static/resources/harbor_file/argon-skin.css" \
         "$APP/htdocs/luci-static/resources/harbor_file/jquery.min.js" \
         "$HERE/sdk-package.mk"; do
    [ -f "$f" ] || { echo "[ERROR] 应用包缺少文件: $f"; exit 1; }
done
# 主 Makefile 必须是标准 LuCI 应用形式（使用 luci.mk，可被 OpenWrt/ImmortalWrt buildroot 直接编译）
if ! grep -q '^include \$(TOPDIR)/feeds/luci/luci.mk' "$APP/Makefile"; then
    echo "[ERROR] Makefile 不是标准 LuCI 应用 Makefile（没有 include \$(TOPDIR)/feeds/luci/luci.mk）"
    exit 1
fi
grep -q '^LUCI_TITLE:=' "$APP/Makefile" || { echo "[ERROR] Makefile 缺 LUCI_TITLE"; exit 1; }
grep -q '^PKG_NAME:=luci-app-harbor-file' "$APP/Makefile" || { echo "[ERROR] Makefile 缺 PKG_NAME"; exit 1; }
echo "[OK] 应用包结构：标准 LuCI Makefile + luasrc + htdocs + po + root"

echo "== [4/4] 由 po 源重编语言包 + 真实模板引擎渲染 =="
# 统一 LF 处理（Windows 工作区可能有 CRLF 检出，真实构建在 Linux 上是 LF）
tr -d '\r' < "$PO" > "$WORK/merged.po"
"$WORK/po2lmo/po2lmo" "$WORK/merged.po" "$WORK/i18n/harbor_file_bundled.zh-cn.lmo"
if ! cmp -s "$WORK/i18n/harbor_file_bundled.zh-cn.lmo" "$LMO"; then
    echo "[FAIL] 由 po 源重编出的 lmo 与仓库保存的 harbor_file_bundled.zh-cn.lmo 不一致"
    echo "       改了 po 之后必须重编并更新 root/usr/lib/lua/luci/i18n/harbor_file_bundled.zh-cn.lmo"
    ls -l "$WORK/i18n/harbor_file_bundled.zh-cn.lmo" "$LMO"
    exit 1
fi
echo "po2lmo 重编产物与仓库 lmo 一致 ($(wc -c < "$LMO") 字节)"

lua "$HERE/verify-template.lua" "$WORK/tpl/parser.so" "$TEMPLATE" \
    --expect-skin --expect-simplified --i18n "$WORK/i18n" --expect-zh

echo "[OK] 应用包结构 + 模板引擎 + 精简 UI + 中文语言包验证全部通过"
