# AutoBuild ImmortalWrt

使用 GitHub Actions 自动编译 [ImmortalWrt](https://github.com/immortalwrt/immortalwrt) 固件

- 仓库：`lmwm/AutoBuild-ImmortalWrt`
- 全量编译工作流：**编译 ImmortalWrt 固件（全量编译）**（`FullBuild.yml`）
- 标签同步工作流：**同步版本标签**（`SyncVersions.yml`）
- 编译模式：**仅保留全量编译（full）**。早期用于分钟级出固件的 ImageBuilder
  快速组装模式已于 2026-10-20 移除（对应 `ImageBuilder.yml` 已删除）

## 项目结构

```
.
├── .github/
│   ├── workflows/
│   │   ├── FullBuild.yml      # 全量编译工作流（从源码编译，可改内核/DTS）
│   │   └── SyncVersions.yml   # 版本标签同步工作流（定期维护下拉选项）
│   └── scripts/SyncTags.py    # 下拉选项写入脚本，由 SyncVersions.yml 调用
├── Devices/                   # 设备目录（每个设备一个文件夹）
│   └── Cudy TR3000/           # 目录名与 device 下拉选项值完全一致（含空格）
│       ├── Device.yaml        # 设备参数（型号、TARGET）+ 软件包列表（启用/禁用）
│       ├── Build.sh           # 构建脚本（外部包克隆 + 设备定制，如改 DTS）
│       └── files/             # 用户态文件覆盖（与固件根目录一一对应）
│           ├── etc/uci-defaults/99-cudy-tr3000-defaults      # 默认 lan IP、网口归属、Argon 壁纸来源
│           └── www/luci-static/argon/
│               ├── background/bg1.png   # 登录页默认壁纸（主题扫描该目录）
│               └── img/bg1.jpg          # 同图兜底（主题写死的回退路径）
├── README.md
└── .gitignore
```

## 使用方法

1. Fork 本仓库（首次使用建议先手动跑一次 **同步版本标签**，把版本列表补全）
2. 进入 **Actions** -> **编译 ImmortalWrt 固件（全量编译）**
3. 从下拉列表选择设备与版本 -> 点击 **Run workflow**
4. 等待编译完成（约 2-3 小时）
5. 在 Actions 页面 **Artifacts** 下载固件

## 工作流参数

### FullBuild.yml（全量编译）

| 参数 | 说明 | 默认值 |
|------|------|--------|
| `device` | 目标设备（下拉选择，值与 `Devices/<名>` 目录名一致） | `Cudy TR3000` |
| `tag` | ImmortalWrt 版本标签（下拉选择） | `latest` |
| `cache_enabled` | 启用编译缓存（ccache + 源码下载 dl） | `true` |
| `skip_compile` | 跳过编译（调试模式；同时跳过缓存恢复/保存，防止空缓存占住缓存键） | `false` |

### 版本标签（下拉选择，自动同步）

**全部参数都是下拉选择，不需要手动输入任何内容**，因此不会输错版本号。

实现方式说明：GitHub Actions 的 `workflow_dispatch` 下拉选项（`type: choice`）**必须静态写在工作流文件里**，官方不支持运行时动态生成。所以本仓库用 `SyncVersions.yml` 这个定时工作流来维护列表：

| 项目 | 说明 |
|------|------|
| 运行时机 | 每周一 03:00 UTC 自动运行，也可手动触发 |
| 行为 | 从上游拉取全部正式标签（排除 `-rc` 等预发布），取最新 `KEEP_COUNT`（当前 4）个写入 `FullBuild.yml` 的 `tag.options` |
| 提交 | 仅在有变化时提交，提交信息为 `配置: 同步 ImmortalWrt 版本标签` |
| 无变化 | 不产生任何提交 |

因此上游发布新版本后，下拉列表会在下一周自动更新，无需人工维护。

编译工作流仍会做双重保险：`[2.2]` 实时拉取并打印上游全部可用标签，`[2.3]` 校验所选标签确实存在，不存在则报错并列出可用标签。

> 若发现下拉列表长期未更新：GitHub 对长期无活动的仓库会停用定时工作流，手动触发一次 **同步版本标签** 即可恢复。

### 编译缓存（可选）

`cache_enabled` 控制两类相互独立的缓存，默认开启：

| 缓存 | 路径 | 作用 |
|------|------|------|
| ccache | `immortalwrt/.ccache` | 缓存 C/C++ 编译产物，重复编译同一版本可大幅提速 |
| dl | `immortalwrt/dl` | 缓存源码包，避免重复下载，降低上游下载失败风险 |

- **已不再缓存构建树**（`build_dir` + `staging_dir`）。此前那份缓存单独就有 **10.24GB**，超出 GitHub 每仓库 10GB 的配额，会把 ccache 与 dl 一起挤掉；保存一次要 6.5 分钟；而且其配套的 `[5.6]` 裁剪用 `-name 'core.*'` 误删了内核源码里的 `core.h`（`include/net/netns/core.h`），使下一次全量编译恢复该缓存后**必然报错失败**。因此构建树缓存连同配套的 `[2.7]` 时间戳重置、`[5.6]` 裁剪、`[5.7]` 保存一并移除
- **`FullBuild.yml` 是纯全量编译**：每次从零编译，不再有「增量命中后 15-30 分钟」这一档。加速完全由 ccache 承担——它按 `系统-平台-版本-compiler_check 版本`（当前末尾为 `-cc2`）分键，同平台同版本精确命中；跨版本保留 `restore-keys`，因为 ccache 用源码与命令行哈希校验，版本不符只会失效、不会用错
- **实测基线**（v25.12.2，冷缓存）：不干预 YJIT 时整轮 4 小时 52 分（run `45388406468`），关掉 YJIT 时 2 小时 41 分（run `45492418518`），差值约 2 小时 11 分就是 `rust/host` 工具链。`feeds/packages/lang/ruby` 与 `rust/host` **不走 ccache**，缓存对这段无效。工作流现不再关闭 YJIT（见下文「ruby YJIT」）
- dl 按 `系统-平台-版本` 分键且**不跨版本复用**：dl 里是未校验的压缩包，跨版本混用可能导致某个包源码与目标版本不匹配而报校验失败。代价是每个版本各存一份
- 两个缓存都带平台维度，将来新增不同平台的设备时不会互相污染
- GitHub 单个缓存上限 10GB（所有缓存条目共享，超出按 LRU 淘汰）；若提示超限，编译不受影响，仅本次不保存对应缓存。`[4.3]` 会打印各构建目录的精确体积
- 启用缓存时会在 `.config` 写入 `CONFIG_DEVEL=y` + `CONFIG_CCACHE=y`（`CONFIG_CCACHE` 的可见性依赖 `CONFIG_DEVEL`），缓存目录沿用 OpenWrt 默认的 `$(TOPDIR)/.ccache`
- **ccache 的编译器校验方式必须显式指定**：ccache 默认以「编译器二进制的 mtime + size」校验，而本工作流每次运行都会重新编译交叉工具链，mtime 必然变化，恢复回来的缓存对 target 侧会全部失效——表现为缓存显示已命中、编译时间却几乎不变。因此 `[3.5.1]` 会在缓存恢复之后写入 `immortalwrt/.ccache/ccache.conf`：

  ```ini
  compiler_check = content
  depend_mode = true
  sloppiness = file_macro,locale,time_macros,include_file_ctime,include_file_mtime
  max_size = 5G
  ```

  上游依据：openwrt/openwrt 提交 `39562875`（`build: do not set CCACHE_COMPILERCHECK`）指出 CI 必须额外写 `compiler_check`，因为 "compiler mtimes would not match after restoring a cache archive"。以上判断已按 **ImmortalWrt v25.12.2** 源码核实：其 `rules.mk` 同样不设置 `CCACHE_COMPILERCHECK`、`CCACHE_DIR` 同样默认回落到 `$(TOPDIR)/.ccache`，打包的 ccache 为 4.12.1。另注意官方 CI 的 `compiler_type=gcc` **不可照搬**——ImmortalWrt 25.12 起内核使用 clang 编译，本工作流交给 ccache 自动识别编译器类型
- `[3.5.1]` 必须排在 `[3.4]` 之后，否则写好的配置会被恢复出来的缓存覆盖；该改动生效后的**第一次**编译仍是全量（旧缓存条目因校验方式变化而失效），从第二次同版本编译开始才体现加速
- 编译结束后 `[4.2]` 打印 ccache 统计，用的是 OpenWrt 自编译的 `staging_dir/host/bin/ccache`（版本与写入缓存者一致，v25.12.2 为 4.12.1）并显式指定 `CCACHE_DIR`。系统自带的 `ccache -s` 会去读空的 `~/.ccache`，永远显示 `0.00%`，不能用来判断命中率
- 关闭该开关则每次都从零编译，用于排查缓存引入的疑难问题
- `skip_compile=true` 时缓存的恢复/保存也整体跳过：调试运行不编译，缓存里只有空目录，而 `actions/cache` 主键命中后不再保存，空缓存占住主键会让后续正常构建的缓存永久失效

## 编译流程

### FullBuild.yml（全量编译）

```
阶段 1: 系统环境初始化
  [1.1] 系统信息
  [1.2] 克隆配置仓库
  [1.3] 加载设备配置

阶段 2: 源码准备
  [2.1] 安装编译环境
  [2.2] 获取版本标签（实时）
  [2.3] 确定版本标签（解析 + 校验）
  [2.4] 克隆 ImmortalWrt 源码
  [2.5] 更新 feeds
  [2.6] 安装 feeds

阶段 3: 自定义固件
  [3.1] 执行 Build.sh（外部包克隆 + 设备定制）
  [3.3] 生成编译配置（Device.yaml 的包列表）
  [3.4] 恢复 ccache 缓存（可选）
  [3.5] 恢复源码下载缓存（可选）
  [3.5.1] 配置 ccache 校验方式（可选）
  [3.6] 同步配置（make defconfig）
  [3.7] 修复 Rust LLVM CI 下载（无条件执行）

阶段 4: 编译固件
  [4.1] 预下载资源
  [4.2] 编译固件（多线程 -> 单线程 -> 详细日志三级重试）
  [4.3] 编译后磁盘使用

阶段 5: 上传固件
  [5.1] 整理固件（重命名：编译时间 YYYYMMDD-HHMM 前缀在最前 + 定位编译产物目录）
  [5.2] 上传 sysupgrade 固件
  [5.3] 上传 recovery/factory 固件
  [5.4] 上传配置文件
  [5.5] 上传完整编译产物（整个 bin 目录）
```

另有独立 job `yuzhii-uboot`（仅 Cudy TR3000、非 `skip_compile` 时运行）：

```
  [U1] 安装依赖
  [U2] 克隆 Yuzhii0718/bl-mt798x-dhcpd（master）
  [U3] 编译 U-Boot（BOARD=cudy_tr3000-v1 VERSION=2025 VARIANT=ubootmod）
  [U4] 上传 Yuzhii U-Boot 产物（artifact: yuzhii-uboot-<run_id>）
  [U5] 失败时上传日志
```

官方源码树的 U-Boot（`preloader.bin` / `bl31-uboot.fip`）仍随 `bin/` 上传；
Yuzhii 版是额外一份，不覆盖官方产物。

## 构建方式：仅全量编译

本仓库**只保留全量编译（full）一种模式**，直接手动触发 `FullBuild.yml`：

| 工作流 | 耗时 | 适用场景 |
|--------|------|----------|
| `FullBuild.yml`（全量编译） | 约 2–3 小时（纯全量，ccache 只能部分加速） | 任何改动：调软件包列表、改内核、改 DTS、改设备定制 |

> 早期还有一个 `ImageBuilder.yml`（下载官方预编译产物 + SDK 组装固件，约 10–15 分钟，
> 但不能改内核/补丁、不能自编 kmod）。该模式已于 **2026-10-20 按需求移除**，
> 工作流文件已从仓库删除；如需恢复，从 git 历史取回 `ImageBuilder.yml` 并
> 在 `SyncTags.py` 的 `EXPECTED_INPUTS_BY_FILE` 中重新登记其输入项。

### 设备型号（dtb 层改名）

型号显示的真实链路（已按 ImmortalWrt v25.12.2 核实）：

```
dtb 的 model 属性
  → /proc/device-tree/model
    → /tmp/sysinfo/model        （preinit 02_sysinfo 写入）
      → ubus system.board.model （procd 优先读 /tmp/sysinfo/model）
        → LuCI 概览页「型号」
```

**改 dtb 的 model 才是全链路生效的做法。** 用户态补丁（改 `/etc/board.json`、
`/etc/openwrt_release`、`/etc/banner`）不在这条链路上，改了也不会反映到概览页；
且 `/tmp/sysinfo/model` 位于 tmpfs、每次启动由 `02_sysinfo` 重新生成，用户态
一次性补丁无法持久生效。

做法：仓库自带 `Devices/<设备>/dts/` 下的 DTS 副本（型号直接写在副本的 `model` 里），
`Build.sh` 在构建时把副本复制进源码树 `target/linux/mediatek/dts/`，并把
`target/linux/mediatek/image/filogic.mk` 中对应设备的 `DEVICE_DTS` 指向副本；
上游原 DTS 不改动，型号在 dtb 层生效。

- 设备 profile 可在 `Devices/<设备>/filogic-*.mk` 中新增（整段复制上游设备定义），
  `Build.sh` 追加到 `filogic.mk` 末尾；本仓库当前新增 `cudy_tr3000-128mb-v1`
- `Device.yaml` 的 `Target` 指向实际编译的 profile；型号字符串只维护在 DTS 副本里

### 注意事项

- 内核模块类第三方包（`kmod-xxx`）需与源码树内核 ABI 匹配；当前配置已移除 `kmod-oaf`，若将来加回请自行评估
- `[4.2]` 编译失败时会把构建日志末尾与 `V=s` 详细日志打印出来，不会静默失败
- `[5.1]` 会校验固件产物目录存在；`[5.5]` 上传整个 `bin` 目录（含安装包与 manifest）

### ruby YJIT（不再由工作流覆盖，2026-11-26）

`luci-app-openclash` 硬依赖 `ruby` + `ruby-yaml`，且其脚本大量用到它们：启动前的配置校验
（`config_check`，ruby 失败直接 `start_fail`）、订阅更新时的校验与节点筛选、界面上的分组/规则编辑、
自定义覆盖脚本、看门狗跳过地址等。**因此不能去掉 ruby**，工作流也不再改它的编译配置。

ruby 的 `RUBY_ENABLE_YJIT` 在 aarch64 上默认开启，而 YJIT 是用 Rust 实现的，其构建依赖
`PKG_BUILD_DEPENDS: RUBY_ENABLE_YJIT:rust/host`，会把整个 Rust/LLVM 工具链拉进构建图。
早期版本用 `ruby_yjit=false` 关掉它省时间；**2026-11-26 起取消该覆盖**——删除 `ruby_yjit` 输入项
与 `[3.5.2]` 步骤，保持上游默认。

- 代价：每次全量都要编 `rust/host`，冷缓存约 4 小时 52 分（job 超时上限 480 分钟）；
- `[3.7]` 因此改为**无条件执行**：把 rust Makefile 的 `--set=llvm.download-ci-llvm=true` 改成 `false`，
  否则会去 rust CI 拉预编译 LLVM 并拿到 404（run `45495817180` 三级重试全败）；
- 若将来要甩掉 Rust 工具链：必须在 `[3.6]` defconfig **之前**改
  `feeds/packages/lang/ruby/Makefile` 的 `default y` 为 `default n`，并在 `.config` 写入
  `# CONFIG_RUBY_ENABLE_YJIT is not set`（依赖解析发生在 defconfig，晚了拦不住 `rust/host`）。

## 配置文件说明

### Device.yaml

设备目录下的唯一配置文件，分两部分：设备参数（键名首字母大写）与软件包列表（见下节）：

```yaml
# 设备型号（用于固件命名与 Artifact 命名）
Model: "Cudy TR3000"

# 设备 TARGET（用于 make defconfig）
# cudy_tr3000-128mb-v1 由 Build.sh 追加到 filogic.mk
Target: "CONFIG_TARGET_mediatek_filogic_DEVICE_cudy_tr3000-128mb-v1=y"
```

### 软件包列表（写在 Device.yaml 末尾）

管理启用和禁用的包。**结构约定**（`[3.3]` 解析依赖，勿改动）：包列表段放文件最后、顺序为 `enable` → `disable` → `disable_components`，段内条目一律 `  - 名称` 形式（解析只认 `- ` 列表行，注释行会被跳过）：

```yaml
# 启用的包
enable:
  # LuCI 中文支持（翻译按包分发，各 luci-app 的中文是独立的 luci-i18n-<名>-zh-cn）
  - luci-i18n-base-zh-cn
  - luci-i18n-mwan3-zh-cn
  - luci-i18n-ttyd-zh-cn
  - luci-theme-argon
  - luci-app-mwan3
  - luci-app-ttyd
  - luci-app-openclash
  - luci-app-oaf
  - kmod-mtd-rw
  - kmod-usb-net-rndis
  - usbutils

# 禁用的包（本体）
disable:
  - luci-app-passwall
  - luci-app-rclone

# 禁用的子组件
disable_components:
  luci-app-passwall:
    - INCLUDE_Haproxy
    - INCLUDE_SingBox
    - INCLUDE_Xray
```

> 上面是**格式示例**，无需逐项对应实际配置；当前设备真正启用的包以
> `Devices/Cudy TR3000/Device.yaml` 为准（`luci-app-oaf` 等已移除的包不要照抄进来）。

> `usbutils` 提供 `lsusb` 命令，用于查看 USB 设备信息（调试 USB 网卡/RNDIS 时常用）。

> **中文翻译的分包规则**：LuCI 翻译按包分发，`luci-i18n-base-zh-cn` 只覆盖
> `luci-base` 的界面文案（核心模块 `luci-mod-status`/`system`/`network` 的字符串
> 也收录在 `base.po`，没有独立语言包）；各 `luci-app-*` 与 `luci-mod-dashboard`
> 的翻译是独立的 `luci-i18n-<名>-zh-cn` 包，不安装对应页面就是英文。`zh-cn` 是
> `zh_Hans` 的别名（`luci.mk` 的 `LUCI_LC_ALIAS`）。启用新 `luci-app` 时记得同步
> 补它的 `luci-i18n-<名>-zh-cn`；这些包必须在官方源中存在，否则 `make image`
> 会因找不到包而失败。
>
> **例外**：`luci-i18n-openclash-zh-cn` 在官方源中不存在，**禁止启用**——
> OpenClash 的 po 目录名是旧式 `zh-cn`，不在 `luci.mk` 的 `LUCI_LANG` 白名单
> （只有 `zh_Hans`），官方构建不生成它的语言包，启用必报
> `no such package` 失败（2026-09-26 实测）。

### Build.sh

设备目录下的唯一脚本，两段内容（顺序即执行顺序）：

1. **外部软件包**：克隆 GitHub 版本到 `package/app/`，并对外部包打必要补丁。**带版本门控**——先比较外部与源码 feeds 自带的 `PKG_VERSION`：
   - feeds 没有该包 → 克隆外部版本
   - 外部版本**更新** → 删 feeds 链接后克隆替换
   - 版本相同或外部更旧 → **不拉取不编译**，直接用 feeds 自带
   - 任一侧版本无法提取 → 无法证明相同，采用外部版本
2. **设备定制**：合并 `files/` 用户态文件、复制自带 DTS、追加设备 profile 等（目标文件带 `if [ -f ]` 防护，不存在时跳过）

`files/` 的内容与**固件根目录**一一对应，由 `[3.1]` 的 `Build.sh` 并进源码树
`package/base-files/files/`（base-files 的 `Package/install` 会 `cp ./files/*` 收集，
已按 v25.12.2 核实），随 base-files 一起打进固件。合并后脚本会逐个核对文件是否
真的落地，缺失即失败。

`Build.sh` 的 `files/` 来源路径按脚本自身位置推导，也接受工作流传入的
`DEVICE_DIR` / `DEVICE_FILES` 环境变量覆盖：

```bash
#!/bin/bash
set -e

OPENWRT_DIR="$(pwd)"

# ---- 1) 外部软件包：版本门控（add_or_keep 定义见脚本）----
# feeds 无此包 -> 克隆；外部更新 -> 替换；相同/更旧 -> 用自带
add_or_keep luci-theme-argon \
    https://github.com/jerrykuku/luci-theme-argon.git luci-theme-argon
add_or_keep luci-app-openclash \
    https://github.com/vernesong/OpenClash.git OpenClash

# ---- 2) 设备定制：合并用户态文件 + 复制自带 DTS / 追加设备 profile ----
BUILD_SH_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEVICE_DIR="${DEVICE_DIR:-$BUILD_SH_DIR}"
DEVICE_FILES="${DEVICE_FILES:-$DEVICE_DIR/files}"
if [ -d "$DEVICE_FILES" ]; then
    cp -a "$DEVICE_FILES/." "$OPENWRT_DIR/package/base-files/files/"
fi

# 型号字符串直接写在 Devices/<设备>/dts/ 的副本里
```

#### 默认网络配置（lan IP 与网口归属）

当前设备的默认项由 `Devices/Cudy TR3000/files/etc/uci-defaults/99-cudy-tr3000-defaults` 在**首次启动**时设置（uci-defaults 执行一次即删除）：

| 项目 | 默认值 | 说明 |
|------|--------|------|
| lan 地址 | `10.0.0.1/8`（netmask `255.0.0.0`） | 首次启动时写入 `/etc/config/network` |
| 网口归属 | `eth0`、`eth1` **都**属于 lan（`br-lan`） | 上游默认是 `lan=eth1`、`wan=eth0`；本固件把两个口都收进 lan，`wan` 不再占用物理口 |
| wan 接口 | 保留但不绑定设备（`proto=none`） | 不删除 `network.wan`，因为 `/etc/config/firewall` 的 wan 区域引用它 |
| Argon 壁纸来源 | `online_wallpaper='none'`（界面显示「本地 / Built-in」） | 不设的话默认是 `bing`（在线壁纸），本地图不会被使用 |

依据（已按 ImmortalWrt v25.12.2 核实）：上游 `target/linux/mediatek/filogic/base-files/etc/board.d/02_network` 对 `cudy,tr3000-v1-ubootmod` 的默认分配是 `ucidef_set_interfaces_lan_wan eth1 eth0`；`bin/config_generate` 对 lan 强制建 bridge 并生成 `network.@device[0]`（`br-lan`）。两个网口是直连 MAC/PHY（无 switch 芯片）：`eth0`=`gmac0`（外置 2.5G PHY）、`eth1`=`gmac1`（内置千兆 PHY）。

> 用 uci-defaults 而不是改 `02_network`/`config_generate` 源码，是因为 `files/` 注入方式对全量编译有效且只需维护一份配置，改上游源码则要跟随版本重新打补丁。

> DHCP 池未改动：`config_generate` 生成的 `dhcp.lan` 仍是起始 `100`、数量 `150`（即 `10.0.0.100` 起分配 150 个地址）。在 /8 网段下够用；要扩池在 LuCI 的 **网络 → 接口 → lan → DHCP 服务器**里改。

#### Argon 主题默认壁纸

默认壁纸文件是 `Devices/Cudy TR3000/files/www/luci-static/argon/background/bg1.png`（1920×1080，PNG 原图，源图 `Wapper.png`，未做任何转码）：

- **放在 `background/` 目录即可，不需要改主题代码**：Argon 的登录页模板 `ucode/template/themes/argon/sysauth.ut` 会用 `fetchMedia("/www/luci-static/argon/background/")` 列出该目录下所有图片/视频（`jpg jpeg png gif webp mp4 webm`）并**随机取一张**作为登录页背景；目录里只有一张就是它。这也是 LuCI「Argon 主题设置 → 上传背景」使用的同一个目录（该目录的读写权限由 `luci-app-argon-config` 的 ACL 授予）。
- **壁纸来源要选「本地/内置」**：`luci-app-argon-config` 的 `/etc/config/argon` 默认值是 `option online_wallpaper 'bing'`（必应在线壁纸），此时本地图不会被使用。`99-cudy-tr3000-defaults` 会把它设为 `none`——即设置界面里的 **本地（Built-in）**。
- 同一个文件也放在 `www/luci-static/argon/img/bg1.jpg`（Argon 写死的路径，用于图片加载失败时的 `data-fallback` 兜底、以及视频背景的 poster）。它内容同样是 PNG 原图，只是文件名沿用主题约定；浏览器按内容识别格式，渲染正常。
- 生成文件体积：两个副本各 2.3 MB。想缩小体积可转成同尺寸 JPEG（约 1/5，肉眼无差）；源图 `Wapper.png` 曾放在工作区根目录，**已不在仓库内**，需要重新生成请自备源图。
- **主界面（登录后的 LuCI 页面）不走这套背景**：主题只为登录页渲染背景，`cascade.css` 里没有任何指向 `background/` 或 `img/bg1.jpg` 的规则，登录后的页面用主题色填充。

#### LuCI 主题精简（只保留 Argon）

固件只打包 **`luci-theme-argon`** 一个主题，bootstrap / material / openwrt / openwrt-2020 / footstrap 全部不进固件。这件事不能只靠在 `Device.yaml` 的 `disable` 段里写包名，原因是依赖链：

```
include/target.mk:66        DEFAULT_PACKAGES.tweak 含 luci
collections/luci            LUCI_DEPENDS = +luci-light +luci-app-package-manager
collections/luci-light      LUCI_DEPENDS 含 +luci-theme-bootstrap   ← 硬依赖
```

已按 ImmortalWrt v25.12.2 核实（`include/target.mk` 第 66 行；`feeds/luci` 提交 `d6167ea0` 的 `collections/luci-light/Makefile`）。

**只禁用 bootstrap 而不动集合依赖，后果不是「报错」而是「静默无效」**：`+` 前缀的依赖会被 `scripts/package-metadata.pl` 的 `mconf_depends()`（第 181-213 行）转成 Kconfig 的 `select`，而 `select` 会**强制把目标符号置为 `y`、覆盖 `.config` 里的 `is not set`**。所以 `# CONFIG_PACKAGE_luci-theme-bootstrap is not set` 会被 `make defconfig` 直接抹掉，bootstrap 仍然进固件。

实测印证：20261210 那次构建的产物 `.config` 里，`Device.yaml` 当时**根本没有 bootstrap**，它却是 `CONFIG_PACKAGE_luci-theme-bootstrap=y`（同批的 material/footstrap-footstrap 等才是 `is not set`）。这也解释了为什么路由器上会看到「4 个主题」——bootstrap 一个包注册了 `Bootstrap`/`BootstrapDark`/`BootstrapLight` 三条（`30_luci-theme-bootstrap` 脚本），加 argon 的一条正好 4 条。

因此 `Build.sh` 增加了 `prune_extra_themes()`，在 feeds 装好、`[3.3]` 生成配置之前执行：

1. 把 `feeds/luci/collections/*/Makefile` 里所有 `+luci-theme-bootstrap` 换成 `+luci-theme-argon`；
2. 替换后仍有残留（说明上游新增了别的集合也依赖 bootstrap）→ **显式失败**，不静默放过；
3. 校验 `luci-theme-argon` 包目录确实存在，否则集合依赖同样不可满足，显式失败；
4. 完全没有集合依赖 bootstrap 时只告警（上游可能换了默认主题），由人复核。

配合两处落地：

- `Device.yaml` 的 `disable` 段显式列出 5 个多余主题，防上游默认值回潮；
- `99-cudy-tr3000-defaults` 把 `luci.themes.Argon` 与 `luci.main.mediaurlbase` 指到 `/luci-static/argon`，并删掉 `luci.themes.Bootstrap*` 三项 —— `luci-base` 的 `/etc/config/luci` 默认 `mediaurlbase` 就是 `/luci-static/bootstrap`，不改成 argon 会让页面去加载一个固件里不存在的主题资源。序号 `99-` 晚于主题包自带的 `30_luci-theme-bootstrap` / `30_luci-theme-argon`，覆盖顺序有保证。

#### File 文件管理插件（仓库根目录自带完整可编译 LuCI 应用）

从 2026-12-15 晚起，插件改名为 `file`（包名 `luci-app-file`，上游 `destan19/luci-app-harbor-file`），不再依赖上游克隆 + 构建期补丁，而是以**完整应用源码**放在仓库根目录 `luci-app-file/`：

```
luci-app-file/
├── Makefile                    # 标准 LuCI 应用：include $(TOPDIR)/feeds/luci/luci.mk，PKG_RELEASE:=4
├── luasrc/controller/file.lua
├── luasrc/view/file/index.htm               # 已内置精简 UI + Argon 皮肤 link
├── htdocs/luci-static/resources/file/       # 原资源 + argon-skin.css
├── po/zh_Hans/file.po                       # 上游 290 条 + 补充 5 条（已合并）
├── root/usr/lib/lua/luci/i18n/file_bundled.zh-cn.lmo  # 编译产物，随主包安装
├── root/etc/config/file                     # UCI 默认配置
├── LICENSE / README.md
└── tests/verify-template.sh、tests/verify-template.lua、tests/sdk-package.mk
```

**怎么编译**：

- 完整 OpenWrt/ImmortalWrt 源码树：把 `luci-app-file/` 放到源码树 `package/` 下，按标准 LuCI 应用执行 `make package/luci-app-file/compile V=s`。`Build.sh` 的 `1.4)` 段就是把这份源码用 `cp -a` 复制到 `package/app/luci-app-file`（同时清掉同名 feeds 链接与旧 `luci-app-harbor-file` 目录）——**不再从 GitHub 克隆，也不再运行补丁脚本**。
- 独立 SDK（不带 feeds/luci.mk）：用 `tests/sdk-package.mk` 作为 `package/file/Makefile`，应用整包作为 `package/file/src`，`make package/file/compile`。

**已内置的改造**：

- **Argon 3.x 皮肤**：`argon-skin.css` 把 `--fm-*` 映射到 Argon 3.x 的 `--surface-color` / `--text-strong` / `--focus-ring` 等 token（明暗由 Argon 自己切换，皮肤不写暗色值）；模板 `</style>` 后带 `<link ... argon-skin.css>`。
- **精简 UI**：模板已移除侧栏 DOM/CSS/JS、`quick_access` 与 `this_pc` 两个虚拟视图及 `navigation` 调用，只保留目录浏览；启动直接打开 `/`，面包屑从「系统磁盘」开始，根目录时「上一级」置灰；主目录设置说明改为缩略图缓存说明。
- **改名为 file**：controller 模块 `luci.controller.file`、模板 `view/file/index.htm`、静态资源 `/luci-static/resources/file/`、UCI `/etc/config/file`、路由 `admin/system/file`（别名 `admin/file`，FanchmWrt 的入口为 `admin/fwx_file`）；菜单与「关于」显示名均改为 File。
- **中文界面**：`po/zh_Hans/file.po` 已补齐上游缺的 4 条（视频 Range 2 条、缩略图 2 条）+ 新主目录说明 1 条，并加入改名后的显示文案；`file_bundled.zh-cn.lmo` 由该 po 经 luci 的 `po2lmo` 编译，随主包安装到 `/usr/lib/lua/luci/i18n/`（独立文件名，避免与 `luci-i18n-file-zh-cn` 包的同名文件冲突；中文已内置，无需启用该 i18n 包）。

**验证**：`bash luci-app-file/tests/verify-template.sh`（WSL Debian；依赖 `lua5.1`、`liblua5.1-0-dev`、`gcc`、`python3`）。脚本用真实 LuCI 模板解析器（luci `d6167ea0`）+ `po2lmo` 从 po 重编 lmo 与仓库逐字节比对，并断言皮肤/精简/中文。实测与结果见 `Guides/HARBOR_FILE_DEV.md` §6.8–6.10。

#### IPv6 修复（`luci-app-ipv6fix`）

仓库根目录 `luci-app-ipv6fix/` 是完整的 LuCI 应用源码，由 `Build.sh` 的 `1.4.1)` 段复制到
`package/app/luci-app-ipv6fix` 编译；入口在 LuCI「服务」分类下的「IPv6 修复」。

- `root/usr/sbin/ipv6fix`：从防火墙 `wan` 区域解析 WAN 网络与设备（不写死 `usb0`），检查 WAN IPv6、`odhcpd` CPU 与 `proxy_ndp`，按需执行 `ifup` / `odhcpd restart`。
- `root/etc/init.d/ipv6fix`：procd 托管 watchdog，默认每 60 秒检查一次；可在页面关闭自动修复。
- `root/etc/hotplug.d/iface/90-ipv6fix`：WAN 区域接口 `ifup` 后触发一次修复。
- 页面提供当前状态、手动「立即修复」、启用/停用自动修复及阈值配置。
- 「IPv6 防火墙」页面按设备 MAC 添加/删除 IPv6 规则：入站按解析到的当前全球地址放行
  `wan -> lan`，出站按 `src_mac` 放行 `lan -> wan`；地址变化后可点击「全部同步」或由 watchdog 自动更新。

#### OpenAppFilter 内核模块补丁（历史案例，已移除）

> **现状（重要）**：`luci-app-oaf` 及相关克隆与补丁**已从本仓库移除**——
> `Device.yaml` 中没有该包，`Build.sh` 中对应的 `git clone` 与 KCFLAGS 补丁
> 也一并删除（脚本里只留一段说明性注释）。下面内容仅作历史背景，照抄不会生效。

曾用于 [OpenAppFilter](https://github.com/destan19/OpenAppFilter)：`Build.sh`（原 `Packages.sh`）除了克隆它，还会修补其 `oaf/Makefile`。

该仓库提供三个包，三者都启用才能工作：

| 包 | 作用 | 依赖 |
|----|------|------|
| `luci-app-oaf` | LuCI 界面 | `appfilter` + `kmod-oaf` |
| `appfilter` | `oafd` 用户态服务程序 | `libubox`、`libuci`、`libjson-c` 等 |
| `kmod-oaf` | oaf 内核模块 | `kmod-ipt-conntrack` |

因此 `Device.yaml` 中只需写 `luci-app-oaf`，`make defconfig` 会自动通过依赖链选中另外两个。

**为什么需要补丁**：OpenWrt/ImmortalWrt 25.12 起内核为 6.12，编译时把 `-Wstrict-prototypes` 等告警视为错误，而 `oaf/src/k_json.c` 存在大量 `cJSON *func()` 形式的无原型声明，编译时直接报错：

```
error: a function declaration without a prototype is deprecated
       in all versions of C [-Werror,-Wstrict-prototypes]
```

这会导致 `kmod-oaf` 编译失败，进而出现 `kmod-oaf (no such package)` 的依赖报错（上游 issue #378，截至 master 仍存在）。

补丁用 awk 找到 `Build/Compile` 中 `KCFLAGS="$(KCFLAGS)"` 赋值行，在引号闭合前插入降级选项：

```makefile
KCFLAGS="$(KCFLAGS) -Wno-error=strict-prototypes"
```

注意：`$(MAKE)` 和 `KCFLAGS=` 在 Makefile 中是**不同行**（`KCFLAGS` 是续行），不能用 `$(MAKE).*KCFLAGS` 模式匹配。补丁带有幂等检查与生效校验，未生效则直接报错退出。

> 注意：这仅是**编译期**修复。上游该模块在新内核上另有运行时风险（issue #372：6.12 内核下 `memcpy` 缓冲区溢出可触发内核 panic），是否长期启用请自行评估。

## 添加新设备

以 `NanoPi R4S` 为例：

### 1. 创建设备目录

目录名**与下拉选项值完全一致（保留空格）**：

```bash
mkdir -p "Devices/NanoPi R4S"
```

工作流直接用 `device` 下拉值拼路径（`Devices/${DEVICE}`），所以目录名必须与选项值一字不差（含空格）。新增设备时保持一致即可，无需额外注册。

### 2. 创建 Device.yaml

设备参数与软件包列表写在同一文件：

```yaml
Model: "NanoPi R4S"
Target: "CONFIG_TARGET_rockchip_armv8_DEVICE_friendlyarm_nanopi-r4s=y"

# 软件包列表（写在同一文件末尾）
enable:
  - luci-i18n-base-zh-cn
  - luci-i18n-mwan3-zh-cn
  - luci-app-mwan3
  - luci-app-ttyd

disable:
  - luci-app-passwall
```

### 3. 编写 Build.sh（可选）

需要克隆外部包或做设备定制时才写，两段合一：

```bash
#!/bin/bash
set -e
OPENWRT_DIR="$(pwd)"

# 1) 外部包
git clone --depth 1 https://github.com/vernesong/OpenClash.git \
    "$OPENWRT_DIR/package/app/OpenClash"

# 2) 设备定制
DTS_FILE="target/linux/rockchip/dts/rk3399-nanopi-r4s.dts"
if [ -f "$DTS_FILE" ]; then
    sed -i 's/FriendlyARM NanoPi R4S/NanoPi R4S/g' "$DTS_FILE"
fi
```

### 4. 注册设备

编辑 `.github/workflows/FullBuild.yml`，在 `device` 的 `options` 中添加：

```yaml
device:
  type: choice
  options:
    - "Cudy TR3000"
    - "NanoPi R4S"
```

## 已支持设备

| 设备 | TARGET | 状态 |
|------|--------|------|
| Cudy TR3000 | `CONFIG_TARGET_mediatek_filogic_DEVICE_cudy_tr3000-128mb-v1=y`（本地 profile，复制自 ubootmod） | 支持 |

## 输出文件

编译完成后最多上传 5 个 Artifact（前 4 个来自 `build`，最后 1 个来自 `yuzhii-uboot`）。前 4 个 Artifact 名称以**编译时间** `YYYYMMDD-HHMM` 开头（时区取 job 的 `TZ`，当前 `Asia/Shanghai`），便于在 Actions 页面按编译先后排序；设备型号中的**空格去掉**（如 `CudyTR3000`），避免下载的 zip 文件名带空格。下载后的压缩包名即 `<Artifact 名称>.zip`。

| Artifact | 下载后文件名 | 内容 |
|----------|--------------|------|
| `...-sysupgrade` | `20260922-1930-ImmortalWrt-CudyTR3000-v25.12.2-sysupgrade.zip` | 系统升级固件（匹配 `*sysupgrade*`） |
| `...-recovery` | `20260922-1930-ImmortalWrt-CudyTR3000-v25.12.2-recovery.zip` | 恢复/工厂固件（匹配 `*recovery*`、`*factory*`），无此产物时跳过 |
| `...-config` | `20260922-1930-ImmortalWrt-CudyTR3000-v25.12.2-config.zip` | 编译配置，文件名为 `编译时间-设备型号-ImmortalWrt-V版本-构建号-config.config` |
| `...-full` | `20260922-1930-ImmortalWrt-CudyTR3000-v25.12.2-full.zip` | **完整编译产物**（见下） |
| `yuzhii-uboot-<run_id>` | `yuzhii-uboot-<run_id>.zip` | 额外编译的 Yuzhii U-Boot（`fip-...-fit.bin` 与 `bl2-...-fit.img`，TR3000 ubootmod） |

> 全量编译对该设备会正常产出 `initramfs-recovery.itb`。若某次没有 recovery 产物，
> `[5.3]` 输出一条 `No files were found ...` 的警告并上传 0 个文件，属预期现象。

其中 `-full` 上传的是**整个 `bin` 输出目录**（`bin/`）内的全部内容，而不是单独的几个固件，包含：

- `bin/targets/<平台>/`：固件镜像（含本设备与同平台其他设备的镜像）、内核与设备树（`*Image`、`*.dtb`）、`profiles.json`、`sha256sums`、`*.manifest`
- `bin/packages/<架构>/`：编译出的全部安装包（v25.12.x 为 `.apk`，v24.10.x 为 `.ipk`）

该步骤显式启用了 `include-hidden-files`（隐藏文件默认不上传）。此参数需要 `actions/upload-artifact` v4.4.0+，`@v4` 已满足；若日志报 `Unexpected input(s) 'include-hidden-files'`，说明所用 v4 版本过旧。

已重命名的固件统一格式为 `编译时间-设备型号-ImmortalWrt-V版本-构建号-类型.扩展名`，例如
`20260922-1930-Cudy TR3000-ImmortalWrt-V25.12.2-r1234-abcd123-squashfs-sysupgrade.itb`。

编译时间前缀为 `YYYYMMDD-HHMM`（取 `[5.1]` 的执行时刻，时区为 job 的 `TZ`），放在文件名最前面便于按编译先后排序；配置文件与各 Artifact 名称使用同一前缀。

设备型号保留原有空格（如 `Cudy TR3000`）；仅在 Artifact 名称中去掉空格（`CudyTR3000`），避免下载的 zip 文件名带空格。

支持的固件格式：`.itb`、`.bin`、`.img.gz`、`.squashfs`

## 许可证

本项目为个人配置仓库，未单独声明开源许可证；所编译的 ImmortalWrt 源码遵循其上游许可证。
