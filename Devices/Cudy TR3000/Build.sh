#!/bin/bash
#
# Cudy TR3000 构建脚本：外部软件包 + 设备定制
# 由 FullBuild.yml [3.1] 在 feeds install 之后、cd 进源码树后以绝对路径调用。
#

set -e

# 用物理路径：工作流里 immortalwrt 是指向 /tmp/immortalwrt 的符号链接，
# 若保留逻辑路径（pwd 默认），find "$OPENWRT_DIR" -type d 不会跟随链接本身，
# 会找不到 package/app 下的包目录（2026-12-23 run 51136818382 实测）。
OPENWRT_DIR="$(pwd -P)"

# 脚本自身所在目录：后面多处需要按位置定位本仓库里的资源（files/、根目录的 luci-app-file/）。
# 必须在最前面定好，因为脚本是在 cd 进源码树之后以绝对路径调用的，不能用相对路径。
BUILD_SH_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 仓库根目录：/Devices/<设备>/ 往上两级
REPO_ROOT="$(cd "$BUILD_SH_DIR/../.." && pwd)"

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
    find "$1" -mindepth 2 -maxdepth 2 -name Makefile -type f \
        -exec grep -lE 'BuildPackage|/package\.mk|/luci\.mk' {} + 2>/dev/null | head -1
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
trap 'rm -rf "$EXT_TMP_DIR"' EXIT

# 本地 LuCI 应用：<包名> <源码目录> <校验文件> [旧别名]
install_local_luci_app() {
    local name="$1" src="$2" probe="$3" alias="${4:-}"

    if [ ! -f "$src/Makefile" ] || [ ! -f "$src/$probe" ]; then
        echo "[ERROR] 未找到自带的 $name 应用源码: $src"
        exit 1
    fi
    find "$OPENWRT_DIR/package/feeds/" \( -name "$name" -o -name "${alias:-$name}" \) \
        -exec rm -rf {} + 2>/dev/null || true
    rm -rf "$OPENWRT_DIR/package/app/$name" "$OPENWRT_DIR/package/app/${alias:-$name}"
    mkdir -p "$OPENWRT_DIR/package/app"
    cp -a "$src" "$OPENWRT_DIR/package/app/$name"
    [ -f "$OPENWRT_DIR/package/app/$name/Makefile" ] || {
        echo "[ERROR] $name 源码复制失败"
        exit 1
    }
    grep -q '^include $(TOPDIR)/feeds/luci/luci.mk' "$OPENWRT_DIR/package/app/$name/Makefile" || {
        echo "[ERROR] $name 的 Makefile 不是标准 LuCI 应用形式"
        exit 1
    }
    echo "[OK] $name 本地应用源码已加入 package/app/$name"
}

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
    # 包可能来自外部克隆（package/app/OpenClash）或 feeds 自带，按实际路径定位
    local pkg_dir
    pkg_dir=$(find -L "$OPENWRT_DIR/package" -maxdepth 4 -type d -name luci-app-openclash 2>/dev/null | head -1)
    local core_dir="$pkg_dir/root/etc/openclash/core"
    local core_url="https://raw.githubusercontent.com/vernesong/OpenClash/core/master/meta/clash-linux-arm64.tar.gz"
    local tar_file="$EXT_TMP_DIR/clash-linux-arm64.tar.gz"
    local extract_dir="$EXT_TMP_DIR/openclash-core"
    local i ok=0

    [ -n "$pkg_dir" ] && [ -d "$pkg_dir" ] || { echo "[ERROR] 未找到 OpenClash 包目录"; exit 1; }
    mkdir -p "$core_dir"
    rm -rf "$extract_dir"
    mkdir -p "$extract_dir"

    for i in 1 2 3; do
        if curl -fsSL --connect-timeout 20 -o "$tar_file" "$core_url"; then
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

# 1.4) 本地 LuCI 应用：仓库根目录自带完整源码（标准 luci.mk 包），直接复制到 package/app
#   luci-app-FileManage（Makefile + htdocs/ + po/ + root/，后端在 root/usr/share/rpcd/ucode/）
#   luci-app-ipv6fix（Makefile + luasrc/ + root/）
#   构建时不再克隆上游、也不打补丁；旧别名 luci-app-file / luci-app-harbor-file 一并清理。
install_local_luci_app luci-app-FileManage "$REPO_ROOT/luci-app-FileManage" "root/usr/share/rpcd/ucode/filemgmt.uc" "luci-app-file"
install_local_luci_app luci-app-ipv6fix "$REPO_ROOT/luci-app-ipv6fix" "luasrc/view/ipv6fix/index.htm"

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
    if ! find -L "$OPENWRT_DIR" -maxdepth 5 -type d -name luci-theme-argon 2>/dev/null | grep -q .; then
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
# BUILD_SH_DIR 已在脚本开头按位置推导（../../luci-app-FileManage 与 files/ 定位需要它）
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

# 设备 profile：Cudy TR3000 128MB v1（复制上游 cudy_tr3000-v1-ubootmod）
#
# 上游只有 cudy_tr3000-v1-ubootmod 与 cudy_tr3000-256mb-v1 两个 U-Boot 布局设备。
# 这里新增 cudy_tr3000-128mb-v1：菜单显示 "Cudy TR3000 128MB v1"，DTS 用仓库自带的
# dts/mt7981b-cudy-tr3000-128mb-v1.dts（复制自 ubootmod，model 改为 "Cudy TR3000"）。
# 设备块追加到 filogic.mk 末尾，不改上游既有设备定义；dts/ 目录没有 Makefile，
# DTB 由 include/image.mk 的 Device/Build/dtb 按 DEVICE_DTS 指定的文件名直接编译。
DTS_NAME="mt7981b-cudy-tr3000-128mb-v1"
DTS_SRC="$BUILD_SH_DIR/dts/$DTS_NAME.dts"
DTS_DST_DIR="$OPENWRT_DIR/target/linux/mediatek/dts"
FILOGIC_MK="$OPENWRT_DIR/target/linux/mediatek/image/filogic.mk"
EXTRA_MK="$BUILD_SH_DIR/filogic-128mb.mk"

if [ ! -f "$DTS_SRC" ]; then
    echo "[ERROR] 未找到 128MB 版 DTS: $DTS_SRC"
    exit 1
fi
if [ ! -f "$EXTRA_MK" ]; then
    echo "[ERROR] 未找到 128MB 版设备定义: $EXTRA_MK"
    exit 1
fi
cp -a "$DTS_SRC" "$DTS_DST_DIR/$DTS_NAME.dts"

if grep -q 'Device/cudy_tr3000-128mb-v1' "$FILOGIC_MK"; then
    echo "[ERROR] filogic.mk 已存在 cudy_tr3000-128mb-v1，避免重复追加"
    exit 1
fi
cat "$EXTRA_MK" >> "$FILOGIC_MK"
grep -q 'TARGET_DEVICES += cudy_tr3000-128mb-v1' "$FILOGIC_MK" || {
    echo "[ERROR] 128MB 版设备定义追加失败: $FILOGIC_MK"
    exit 1
}
echo "[OK] 已加入设备 profile: cudy_tr3000-128mb-v1（DTS: $DTS_NAME）"

# U-Boot 包按 BUILD_DEVICES 决定是否默认选中：
# upstream 的 U-Boot/mt7981_cudy_tr3000-v1 只写了 cudy_tr3000-v1-ubootmod，
# 新 profile 若不补上，u-boot/trusted-firmware-a 不会被 defconfig 选中，
# 镜像阶段会缺 mt7981-cudy-ddr3-bl2.img 而失败（run 51137787430 实测）。
UBOOT_MK="$OPENWRT_DIR/package/boot/uboot-mediatek/Makefile"
if [ -f "$UBOOT_MK" ]; then
    sed -i '/define U-Boot\/mt7981_cudy_tr3000-v1$/,/^endef$/ {
        s/^\(  BUILD_DEVICES:=cudy_tr3000-v1-ubootmod\)$/\1 cudy_tr3000-128mb-v1/
    }' "$UBOOT_MK"
    if grep -q '^  BUILD_DEVICES:=cudy_tr3000-v1-ubootmod cudy_tr3000-128mb-v1$' "$UBOOT_MK"; then
        echo "[OK] 已把 cudy_tr3000-128mb-v1 加入 U-Boot BUILD_DEVICES"
    else
        echo "[WARN] U-Boot BUILD_DEVICES 未包含新 profile，检查上游结构是否变化"
    fi
else
    echo "[WARN] 未找到 uboot-mediatek Makefile: $UBOOT_MK"
fi

# 其他定制按需添加；默认 lan 地址与网口归属见 files/etc/uci-defaults/99-cudy-tr3000-defaults。

echo "[OK] Build.sh 执行完成"
