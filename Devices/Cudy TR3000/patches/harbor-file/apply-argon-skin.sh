#!/bin/bash
#
# Harbor File 的 Argon 主题适配：构建期注入
#
# 由 Build.sh 在 add_or_keep 克隆完 luci-app-harbor-file 之后调用。
# 做两件事：
#   1. 把 argon-skin.css 复制进包的 htdocs 资源目录，随包安装到 /www/luci-static/resources/harbor_file/
#   2. 在 luasrc/view/harbor_file/index.htm 的 </style> 之后插入一行 <link>，让皮肤后于原样式加载
#
# 为什么改的是构建期副本而不是上游仓库：
#   插件是 add_or_keep 每次构建重新克隆的临时副本（见 Build.sh 的 EXT_TMP_DIR 逻辑），
#   在这里改完随编译进固件，Actions 结束即丢弃，不写回 destan19/luci-app-harbor-file，
#   也不产生需要长期维护的 fork。皮肤本体（CSS）保存在本仓库 patches/harbor-file/ 下。
#
# 幂等：重复执行不会重复插入 <link>（靠标记字符串判断）。
# 失败即中止：上游模板结构变化导致注入点找不到时，显式报错而不是静默产出「未换肤」的固件。
#
# 原子性约定（2026-12-15 修正）：
#   所有校验（模板含 </style>、注入点必须早于 .file-manager 容器）都在「落地任何文件之前」
#   完成。空跑阶段只写 $TMP_FILE（失败即删），校验全过之后才复制 CSS 并替换模板。
#   这样任何失败都不会在包目录留下「有样式没引用」或「有引用没样式」的半成品。
#

set -e

# $1 = 源码树根（Build.sh 的 OPENWRT_DIR）
# $2 = 皮肤 CSS 的绝对路径
# $3 = 包目录名（package/app/ 下）
# $4 = 注入片段路径（可选，缺省为同目录的 inject-snippet.html）
OPENWRT_DIR="${1:?缺少参数：源码树根目录}"
SKIN_CSS="${2:?缺少参数：皮肤 CSS 路径}"
PKG_DIR_NAME="${3:-luci-app-harbor-file}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SNIPPET="${4:-$SCRIPT_DIR/inject-snippet.html}"

# add_or_keep 可能把包放在子目录里（如 OpenClash 的 luci-app-openclash/），这里按实际结构定位
PKG_DIR="$OPENWRT_DIR/package/app/$PKG_DIR_NAME"
if [ ! -d "$PKG_DIR/luasrc/view/harbor_file" ]; then
    ALT=$(find "$OPENWRT_DIR/package/app/$PKG_DIR_NAME" -maxdepth 2 -type d -path '*luasrc/view/harbor_file' 2>/dev/null | head -1)
    if [ -n "$ALT" ]; then
        PKG_DIR="${ALT%/luasrc/view/harbor_file}"
    fi
fi

TEMPLATE="$PKG_DIR/luasrc/view/harbor_file/index.htm"
RES_DIR="$PKG_DIR/htdocs/luci-static/resources/harbor_file"
MARKER='<!-- ARGON_SKIN -->'

if [ ! -f "$TEMPLATE" ]; then
    echo "[ERROR] 未找到插件模板: $TEMPLATE"
    exit 1
fi
if [ ! -f "$SKIN_CSS" ]; then
    echo "[ERROR] 未找到皮肤 CSS: $SKIN_CSS"
    exit 1
fi
if [ ! -f "$SNIPPET" ]; then
    echo "[ERROR] 未找到注入片段: $SNIPPET"
    exit 1
fi

# ===== 阶段一：空跑校验（不落地任何文件） =====

NEED_INJECT=1
if grep -qF "$MARKER" "$TEMPLATE"; then
    NEED_INJECT=0
    echo "[INFO] 模板已注入过（标记存在），跳过: ${TEMPLATE#$OPENWRT_DIR/}"
fi

TMP_FILE="$TEMPLATE.argon-skin.tmp"
if [ "$NEED_INJECT" -eq 1 ]; then
    if ! grep -qF '</style>' "$TEMPLATE"; then
        echo "[ERROR] 模板里没有 </style>，无法注入皮肤: $TEMPLATE"
        exit 1
    fi

    # 注入点：第一个 </style> 之后。模板第 5 行 <style> 到第 2819 行 </style>，
    # 其后紧跟 <div class="file-manager">，皮肤必须在这之后加载才能覆盖原样式。
    # 用 awk 只处理第一次出现的 </style>，其余保持原样；
    # 片段内容由 inject-snippet.html 提供（含皮肤 link 与 argon 模式标记），
    # 不在这里硬编码，便于单独审阅与修改。
    # 注意：awk 保持输入换行原样输出，不改变整个文件的换行风格。
    awk -v snippet="$SNIPPET" '
        !done && /<\/style>/ {
            print
            while ((getline line < snippet) > 0) print line
            close(snippet)
            done = 1
            next
        }
        { print }
    ' "$TEMPLATE" > "$TMP_FILE"

    # 校验注入已产生标记
    if ! grep -qF "$MARKER" "$TMP_FILE"; then
        rm -f "$TMP_FILE"
        echo "[ERROR] 模板里没有 </style>，无法注入皮肤: $TEMPLATE"
        exit 1
    fi
    # 校验插入位置：标记必须出现在 file-manager 容器之前，否则样式会被容器内规则反压
    MARK_LINE=$(grep -nF "$MARKER" "$TMP_FILE" | head -1 | cut -d: -f1)
    FM_LINE=$(grep -n 'class="file-manager"' "$TMP_FILE" | head -1 | cut -d: -f1)
    if [ -n "$FM_LINE" ] && [ -n "$MARK_LINE" ] && [ "$MARK_LINE" -gt "$FM_LINE" ]; then
        rm -f "$TMP_FILE"
        echo "[ERROR] 注入点位于 .file-manager 之后（标记第 $MARK_LINE 行 / 容器第 $FM_LINE 行），皮肤会失效"
        exit 1
    fi
fi

# 校验注入后的模板确实引用皮肤（未注入时看候选文件，已注入时看现有文件）
if [ "$NEED_INJECT" -eq 1 ]; then
    if ! grep -qF 'argon-skin.css' "$TMP_FILE"; then
        rm -f "$TMP_FILE"
        echo "[ERROR] 注入后模板里没有 argon-skin.css 引用"
        exit 1
    fi
elif ! grep -qF 'argon-skin.css' "$TEMPLATE"; then
    echo "[ERROR] 模板声称已注入（有标记）但没有 argon-skin.css 引用: $TEMPLATE"
    exit 1
fi

# ===== 阶段二：全部校验通过，才落地 =====

# 2) 放置皮肤资源
mkdir -p "$RES_DIR"
cp -f "$SKIN_CSS" "$RES_DIR/argon-skin.css"
echo "[OK] 皮肤已放入包资源目录: ${RES_DIR#$OPENWRT_DIR/}/argon-skin.css"

# 3) 替换模板（仅在需要注入时）
if [ "$NEED_INJECT" -eq 1 ]; then
    mv "$TMP_FILE" "$TEMPLATE"
    echo "[OK] 已注入皮肤引用: ${TEMPLATE#$OPENWRT_DIR/}（第 ${MARK_LINE} 行，早于 .file-manager 第 ${FM_LINE} 行）"
fi

# 4) 最终落地校验
if ! grep -qF 'argon-skin.css' "$TEMPLATE"; then
    echo "[ERROR] 最终校验失败：模板里没有 argon-skin.css 引用"
    exit 1
fi
if [ ! -f "$RES_DIR/argon-skin.css" ]; then
    echo "[ERROR] 最终校验失败：皮肤资源未落地: $RES_DIR/argon-skin.css"
    exit 1
fi

echo "[OK] Harbor File 的 Argon 皮肤注入完成"
