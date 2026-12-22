#!/bin/bash
#
# Cudy TR3000 构建脚本：外部软件包 + 设备定制
# 由 FullBuild.yml [3.1] 在 feeds install 之后、cd 进源码树后以绝对路径调用。
#

set -e

OPENWRT_DIR="$(pwd)"

# 脚本自身所在目录：后面多处需要按位置定位本仓库里的资源（files/、根目录的 luci-app-file/）。
# 必须在最前面定好，因为脚本是在 cd 进源码树之后以绝对路径调用的，不能用相对路径。
BUILD_SH_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 1) 外部软件包：feeds 无此包则克隆；外部 PKG_VERSION 更新才删链接替换，否则用自带。

EXT_TMP_DIR="${TMPDIR:-/tmp}/ext-pkg-src"

# 取 Makefile 的 PKG_VERSION（去引号、空白与 v 前缀）
ext_pkg_version() {
    sed -n 's/^[[:space:]]*PKG_VERSION[[:space:]]*:*=[[:space:]]*//p' "$1" 2>/dev/null \
        | head -1 | tr -d ' "' | sed 's/^[vV]//' | tr -d '[:space:]'
}

# 定位包定义 Makefile：优先仓库根，其次一级子目录
ext_pkg_makefile() {
    if grep -qE 'BuildPackage|/package\.mk|/luci\.mk' "$1/Makefile" 2>/dev/null; then
        printf '%s\n' "$1/Makefile"
        return 0
    fi
    find "$1" -mindepth 2 -maxdepth 2 -name Makefile -type f 2>/dev/null \
        | while IFS= read -r mk; do
            if grep -qE 'BuildPackage|/package\.mk|/luci\.mk' "$mk" 2>/dev/null; then
                printf '%s\n' "$mk"
                break
            fi
        done
}

# $1 是否比 $2 新（相等不算新）
ext_ver_newer() {
    [ -n "$1" ] && [ -n "$2" ] && [ "$1" != "$2" ] \
        && [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | tail -1)" = "$1" ]
}

# add_or_keep <feeds 包名> <git URL> <目标目录名>
add_or_keep() {
    local name="$1" url="$2" dest="$3"
    local feed_dir feed_mk feed_ver ext_mk ext_ver clone_dir

    # feeds 自带版本（feeds install 创建的符号链接，目录名即包名）
    feed_ver=""
    feed_dir=$(find "$OPENWRT_DIR/package/feeds" -maxdepth 3 -type l -name "$name" 2>/dev/null | head -1)
    if [ -n "$feed_dir" ]; then
        feed_mk=$(ext_pkg_makefile "$feed_dir")
        if [ -n "$feed_mk" ]; then
            feed_ver=$(ext_pkg_version "$feed_mk")
        fi
    fi

    clone_dir="$EXT_TMP_DIR/$dest"
    rm -rf "$clone_dir"
    if ! git clone --depth 1 "$url" "$clone_dir" >/dev/null 2>&1; then
        echo "[WARN] 克隆失败: $url（保留源码自带: ${feed_ver:-无}）"
        return 0
    fi
    ext_mk=$(ext_pkg_makefile "$clone_dir")
    ext_ver=""
    if [ -n "$ext_mk" ]; then
        ext_ver=$(ext_pkg_version "$ext_mk")
    fi

    if [ -z "$feed_dir" ]; then
        echo "[OK] $name: 源码不自带，采用外部版本 ${ext_ver:-未知}"
    elif [ -z "$feed_ver" ] || [ -z "$ext_ver" ]; then
        echo "[OK] $name: 版本无法比对（自带:${feed_ver:-?} 外部:${ext_ver:-?}），采用外部版本"
    elif ext_ver_newer "$ext_ver" "$feed_ver"; then
        echo "[OK] $name: 外部 $ext_ver 比源码自带 $feed_ver 新，替换"
    else
        echo "[INFO] $name: 外部 $ext_ver 不比源码自带 $feed_ver 新，直接用自带（跳过拉取编译）"
        rm -rf "$clone_dir"
        return 0
    fi

    # 采用外部版本：删掉 feeds 旧链接，移入 package/app/
    find "$OPENWRT_DIR/package/feeds/" -name "$name" -exec rm -rf {} + 2>/dev/null || true
    mkdir -p "$OPENWRT_DIR/package/app"
    mv "$clone_dir" "$OPENWRT_DIR/package/app/$dest"
    echo "[OK] 已添加: $dest ($name ${ext_ver:-未知})"
}

mkdir -p "$EXT_TMP_DIR"

# 各外部包
add_or_keep luci-theme-argon \
    https://github.com/jerrykuku/luci-theme-argon.git luci-theme-argon

add_or_keep luci-app-argon-config \
    https://github.com/jerrykuku/luci-app-argon-config.git luci-app-argon-config

add_or_keep luci-app-openclash \
    https://github.com/vernesong/OpenClash.git OpenClash

# OpenClash 内核：每次构建都拉取 core 分支 master 目录下的最新 Meta 内核（arm64），
# 放入包内 root/etc/openclash/core/clash_meta，随固件安装，首次启动无需联网下载。
# clash_meta 是 OpenClash 固定查找路径（见 openclash_core.sh）；下载/解压失败即中止构建。
install_openclash_core() {
    local pkg_dir="$OPENWRT_DIR/package/app/OpenClash/luci-app-openclash"
    local core_dir="$pkg_dir/root/etc/openclash/core"
    local core_url="https://raw.githubusercontent.com/vernesong/OpenClash/core/master/meta/clash-linux-arm64.tar.gz"
    local tar_file="$EXT_TMP_DIR/clash-linux-arm64.tar.gz"
    local extract_dir="$EXT_TMP_DIR/openclash-core"
    local i ok=0

    [ -d "$pkg_dir" ] || { echo "[ERROR] 未找到 OpenClash 包目录: $pkg_dir"; exit 1; }
    mkdir -p "$core_dir"
    rm -rf "$extract_dir"
    mkdir -p "$extract_dir"

    for i in 1 2 3; do
        if curl -fsSL --retry 3 --connect-timeout 20 -o "$tar_file" "$core_url"; then
            ok=1
            break
        fi
        echo "[WARN] OpenClash 内核下载失败（第 $i/3 次）: $core_url"
        sleep 5
    done
    [ "$ok" -eq 1 ] || { echo "[ERROR] 无法下载 OpenClash 内核: $core_url"; exit 1; }

    tar -xzf "$tar_file" -C "$extract_dir"
    [ -f "$extract_dir/clash" ] || { echo "[ERROR] 内核压缩包内未找到 clash 可执行文件"; exit 1; }
    install -m 0755 "$extract_dir/clash" "$core_dir/clash_meta"
    rm -rf "$tar_file" "$extract_dir"
    echo "[OK] OpenClash 内核已内置: $core_dir/clash_meta ($(du -h "$core_dir/clash_meta" | cut -f1))"
}

install_openclash_core

# 1.4) File（luci-app-file）：仓库根目录自带的完整 LuCI 应用源码（标准可编译的 luci-app 包）
#
# 源码位于 <仓库根>/luci-app-file/：
#   Makefile（标准 luci.mk 形式）+ luasrc/ + htdocs/ + po/zh_Hans/ + root/
# 已内置上游 385151f 的代码与我们的改造：Argon 3.x 皮肤、精简 UI
# （移除侧边栏/快速访问/「此设备」虚拟视图，启动直接进根目录）、完整中文翻译
# 与随主包安装的 file_bundled.zh-cn.lmo。
# 构建时不再从 GitHub 克隆上游、也不再打补丁；直接复制到 package/app/luci-app-file 作为标准包编译。
FILE_APP_SRC="$(cd "$BUILD_SH_DIR/../.." && pwd)/luci-app-file"
if [ ! -f "$FILE_APP_SRC/Makefile" ] || [ ! -f "$FILE_APP_SRC/luasrc/view/file/index.htm" ]; then
    echo "[ERROR] 未找到自带的 File 应用源码: $FILE_APP_SRC"
    exit 1
fi
# 同名 feeds 链接与旧的 harbor-file 包目录若存在要清掉，避免 package 重名或残留旧插件
find "$OPENWRT_DIR/package/feeds/" \( -name "luci-app-file" -o -name "luci-app-harbor-file" \) -exec rm -rf {} + 2>/dev/null || true
rm -rf "$OPENWRT_DIR/package/app/luci-app-file" "$OPENWRT_DIR/package/app/luci-app-harbor-file"
mkdir -p "$OPENWRT_DIR/package/app"
cp -a "$FILE_APP_SRC" "$OPENWRT_DIR/package/app/luci-app-file"
[ -f "$OPENWRT_DIR/package/app/luci-app-file/Makefile" ] || {
    echo "[ERROR] File 应用源码复制失败"
    exit 1
}
grep -q '^include $(TOPDIR)/feeds/luci/luci.mk' \
    "$OPENWRT_DIR/package/app/luci-app-file/Makefile" || {
    echo "[ERROR] File 的 Makefile 不是标准 LuCI 应用形式"
    exit 1
}
echo "[OK] File 本地应用源码已加入 package/app/luci-app-file（Argon 皮肤 + 精简 UI + 中文语言包）"

# 1.4.1) IPv6 修复（luci-app-ipv6fix）：仓库根目录自带完整 LuCI 应用源码
#
# 应用从防火墙 wan 区域解析 WAN 网络，检查 WAN IPv6 与 odhcpd 状态；
# 可手动或由 procd watchdog 自动修复。
IPV6FIX_APP_SRC="$(cd "$BUILD_SH_DIR/../.." && pwd)/luci-app-ipv6fix"
if [ ! -f "$IPV6FIX_APP_SRC/Makefile" ] || [ ! -f "$IPV6FIX_APP_SRC/luasrc/view/ipv6fix/index.htm" ]; then
    echo "[ERROR] 未找到自带的 IPv6 Fix 应用源码: $IPV6FIX_APP_SRC"
    exit 1
fi
find "$OPENWRT_DIR/package/feeds/" -name "luci-app-ipv6fix" -exec rm -rf {} + 2>/dev/null || true
rm -rf "$OPENWRT_DIR/package/app/luci-app-ipv6fix"
cp -a "$IPV6FIX_APP_SRC" "$OPENWRT_DIR/package/app/luci-app-ipv6fix"
[ -f "$OPENWRT_DIR/package/app/luci-app-ipv6fix/Makefile" ] || {
    echo "[ERROR] IPv6 Fix 应用源码复制失败"
    exit 1
}
grep -q '^include $(TOPDIR)/feeds/luci/luci.mk' \
    "$OPENWRT_DIR/package/app/luci-app-ipv6fix/Makefile" || {
    echo "[ERROR] IPv6 Fix 的 Makefile 不是标准 LuCI 应用形式"
    exit 1
}
echo "[OK] IPv6 Fix 本地应用源码已加入 package/app/luci-app-ipv6fix"

# 1.4.2) adb / fastboot（android-tools 35.x）
#
# 为什么不启用源码树自带的 package/utils/adb：那是 Android 5.0.2 的旧实现
# （PKG_VERSION 5.0.2~6fe92d1a），对现代 Android 设备会反复要求授权。
# 这里改用 nmeum/android-tools（Alpine/Arch 同源的 Linux 移植，35.0.2），
# 配方取自 vjt/openwrt-android-tools 的 openwrt/{android-tools,brotli}。
#
# 为什么还要带 brotli：android-tools >= 34 通过 pkg-config 链接
# libbrotli{common,dec,enc}，而 ImmortalWrt 25.12 的 feeds 里没有 brotli 包
# （2026-12-22 按 packages feed 的 openwrt-25.12 分支与主树逐层核实）。
ANDROID_TOOLS_REPO="https://github.com/vjt/openwrt-android-tools.git"
# 已核实的提交（2026-04-27），固定使用以保证构建可复现
ANDROID_TOOLS_REF="f24c1999231b53c204a427aa819dcaf6e70ed6fc"
ANDROID_TOOLS_SRC="$EXT_TMP_DIR/openwrt-android-tools"

rm -rf "$ANDROID_TOOLS_SRC"
if ! git clone "$ANDROID_TOOLS_REPO" "$ANDROID_TOOLS_SRC" >/dev/null 2>&1; then
    echo "[ERROR] 克隆失败: $ANDROID_TOOLS_REPO"
    exit 1
fi
if ! git -C "$ANDROID_TOOLS_SRC" checkout -q "$ANDROID_TOOLS_REF"; then
    echo "[ERROR] 无法切换到 android-tools 配方提交: $ANDROID_TOOLS_REF"
    exit 1
fi

for pkg in android-tools brotli; do
    if [ ! -f "$ANDROID_TOOLS_SRC/openwrt/$pkg/Makefile" ]; then
        echo "[ERROR] 配方缺少 $pkg/Makefile: $ANDROID_TOOLS_SRC/openwrt/$pkg"
        exit 1
    fi
    rm -rf "$OPENWRT_DIR/package/app/$pkg"
    cp -a "$ANDROID_TOOLS_SRC/openwrt/$pkg" "$OPENWRT_DIR/package/app/$pkg"
done

# 源码树自带的 package/utils/adb 与本包 PKG_NAME 都是 adb，同时存在会重名；
# 只删源码树副本（每次构建都是新克隆，不回写仓库）。
rm -rf "$OPENWRT_DIR/package/utils/adb"

# 配方里的 Build/Configure 假定 protobuf 在 package/protobuf，
# 但 feeds 安装后实际在 package/feeds/packages/protobuf；改成正确路径。
AT_MK="$OPENWRT_DIR/package/app/android-tools/Makefile"
sed -i 's|package/protobuf/host/compile|package/feeds/packages/protobuf/host/compile|' "$AT_MK"
grep -q 'package/feeds/packages/protobuf/host/compile' "$AT_MK" || {
    echo "[ERROR] android-tools 的 protobuf host 构建路径修补失败"
    exit 1
}
echo "[OK] android-tools(adb/fastboot) + brotli 已加入 package/app"

# OpenAppFilter（luci-app-oaf）已移除，克隆与 KCFLAGS 补丁一并删除；见 README。

# 1.5) 系统精简：LuCI 只保留 Argon 一个主题
#
# 为什么必须改集合依赖：ImmortalWrt 的 include/target.mk 把 `luci` 放进
# DEFAULT_PACKAGES.tweak（v25.12.2 第 66 行），而 luci → luci-light 集合的
# LUCI_DEPENDS 里写死 `+luci-theme-bootstrap`。只把 bootstrap 写进 Device.yaml 的
# disable 段还不够：依赖不满足时 defconfig 会把整个 luci 集合判为不可选，
# 结果是固件里根本没有 LuCI。因此这里把集合对默认主题的依赖换成 argon，
# 再由 Device.yaml 禁用 bootstrap 等多余主题。
#
# 上游若改了集合写法，下面会显式失败/告警，不会静默保留多余主题。
prune_extra_themes() {
    local mk patched=0 left

    if [ ! -d "$OPENWRT_DIR/feeds/luci/collections" ]; then
        echo "[ERROR] 未找到 feeds/luci/collections，无法精简主题"
        exit 1
    fi

    for mk in "$OPENWRT_DIR"/feeds/luci/collections/*/Makefile; do
        [ -f "$mk" ] || continue
        grep -q '+luci-theme-bootstrap' "$mk" || continue
        sed -i 's/+luci-theme-bootstrap/+luci-theme-argon/g' "$mk"
        patched=1
        echo "[OK] 集合默认主题改为 argon: ${mk#$OPENWRT_DIR/}"
    done

    # 残留即说明还有集合依赖 bootstrap，禁用后依赖链会断，直接失败更安全
    left=$(grep -rl '+luci-theme-bootstrap' "$OPENWRT_DIR/feeds/luci/collections" 2>/dev/null || true)
    if [ -n "$left" ]; then
        echo "[ERROR] 仍有 LuCI 集合依赖 luci-theme-bootstrap，主题精简未完成:"
        printf '%s\n' "$left" | sed 's/^/  /'
        exit 1
    fi

    if [ "$patched" -eq 0 ]; then
        echo "[WARN] 没有集合依赖 +luci-theme-bootstrap（上游可能已改默认主题），请复核主题是否只剩 argon"
    fi

    # 替换后的依赖必须真的有包可满足，否则同样会打不出 LuCI
    if ! find "$OPENWRT_DIR" -maxdepth 5 -type d -name luci-theme-argon 2>/dev/null | grep -q .; then
        echo "[ERROR] 未找到 luci-theme-argon 包目录，集合依赖无法满足"
        exit 1
    fi
    echo "[OK] 主题精简完成：集合依赖 argon，bootstrap 等多余主题由 Device.yaml 禁用"
}

prune_extra_themes

# 2) 设备定制
# files/ 与固件根目录一一对应，合并进 base-files（其 Package/install 会 cp ./files/*），
# 随源码树一起编译。执行时工作目录是源码树，故按脚本位置推导设备目录，
# 并允许 DEVICE_DIR / DEVICE_FILES 覆盖；合并后逐项校验，缺失即失败。
# BUILD_SH_DIR 已在脚本开头按位置推导（../../luci-app-file 与 files/ 定位需要它）
DEVICE_DIR="${DEVICE_DIR:-$BUILD_SH_DIR}"
DEVICE_FILES="${DEVICE_FILES:-$DEVICE_DIR/files}"

if [ -d "$DEVICE_FILES" ]; then
    BASE_FILES_DIR="$OPENWRT_DIR/package/base-files/files"
    if [ -d "$BASE_FILES_DIR" ]; then
        # 逐项复制：files/ 只做整份替换，不删除上游自带内容
        cp -a "$DEVICE_FILES/." "$BASE_FILES_DIR/"
        echo "[OK] 已合并设备文件到 base-files: $DEVICE_FILES"

        # 校验文件真的落进 base-files/files，避免路径写错时静默继续
        missing_files=0
        while IFS= read -r rel; do
            [ -n "$rel" ] || continue
            if [ -e "$BASE_FILES_DIR/$rel" ]; then
                echo "  [FILE] /$rel"
            else
                echo "[ERROR] 设备文件未落地: $BASE_FILES_DIR/$rel"
                missing_files=1
            fi
        done <<EOF
$(cd "$DEVICE_FILES" && find . -type f | sed 's|^\./||')
EOF
        if [ "$missing_files" -ne 0 ]; then
            echo "[ERROR] 设备文件合并不完整，固件内的默认配置可能缺失"
            exit 1
        fi
    else
        # 源码树结构异常：没有 base-files 时无处合并，显式失败
        echo "[ERROR] 未找到 $BASE_FILES_DIR，无法合并设备文件"
        exit 1
    fi
else
    echo "[INFO] 无设备文件目录（$DEVICE_FILES），跳过用户态文件覆盖"
fi

# 修改设备型号：读 Device.yaml 的 Model_dts（DTS 原始名）-> Model（目标名）；
# 字段缺失/相同或 DTS 未找到原始名时跳过并提示。
DTS_FILE="target/linux/mediatek/dts/mt7981b-cudy-tr3000-v1-ubootmod.dts"

DEVICE_CONF="$DEVICE_DIR/Device.yaml"
YAML_MODEL=""
YAML_MODEL_DTS=""
if [ -f "$DEVICE_CONF" ]; then
    # 型号可能带空格，用 sed 而非 awk
    YAML_MODEL=$(grep '^Model:' "$DEVICE_CONF" | sed 's/^Model: *//' | tr -d '"' | tr -d "'")
    YAML_MODEL_DTS=$(grep '^Model_dts:' "$DEVICE_CONF" | sed 's/^Model_dts: *//' | tr -d '"' | tr -d "'")
fi

if [ -z "$YAML_MODEL_DTS" ] || [ "$YAML_MODEL_DTS" = "$YAML_MODEL" ]; then
    echo "[INFO] Device.yaml 未配置可用的 Model_dts（或与 Model 相同），跳过型号修改"
elif [ ! -f "$DTS_FILE" ]; then
    echo "[WARN] DTS 文件不存在: $DTS_FILE，跳过型号修改"
elif grep -qF "$YAML_MODEL_DTS" "$DTS_FILE"; then
    # 替换前转义 sed 元字符，避免型号名中的 . * [ ] \ / & 被当正则
    SED_FROM=$(printf '%s' "$YAML_MODEL_DTS" | sed 's/[][\\.*^$\/&]/\\&/g')
    SED_TO=$(printf '%s' "$YAML_MODEL" | sed 's/[&\/]/\\&/g')
    sed -i "s|$SED_FROM|$SED_TO|g" "$DTS_FILE"
    echo "[OK] 设备型号已修改: $YAML_MODEL_DTS -> $YAML_MODEL"
else
    # 多半是上游已改名：显式告警，不静默继续
    echo "[WARN] DTS 中未找到 \"$YAML_MODEL_DTS\"，型号未修改: $DTS_FILE"
fi

# 其他定制按需添加；默认 lan 地址与网口归属见 files/etc/uci-defaults/99-cudy-tr3000-defaults。

echo "[OK] Build.sh 执行完成"
