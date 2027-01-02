# luci-app-FileManage（文件管理，AutoBuild-ImmortalWrt 精简中文版）

基于 [destan19/luci-app-harbor-file](https://github.com/destan19/luci-app-harbor-file)（提交 `385151f`）维护的**完整 LuCI 应用源码**。本目录可直接作为标准 `luci-app` 放进 OpenWrt/ImmortalWrt 源码树的 `package/` 下编译。

## 2026-12-21：整体由 Lua 迁到 ucode + JS

LuCI 上游正在把模块从 Lua 迁向 ucode / JS。本插件不再使用 Lua 控制器与 htm 模板：

| 层 | 迁移前 | 迁移后 |
|---|---|---|
| 后端 | `luasrc/controller/file.lua`（3688 行，30 个接口） | `root/usr/share/rpcd/ucode/filemgmt.uc`（rpcd 插件，ubus 对象 `filemgmt`，22 个方法） |
| 前端 | `luasrc/view/file/index.htm`（6349 行，内联 CSS + JS） | `htdocs/luci-static/resources/view/filemanage/overview.js`（JS 视图）+ `filemanage/file.css` |
| 路由 | 控制器里 `entry(...)` | `root/usr/share/luci/menu.d/luci-app-FileManage.json`（view 类型，路由 `admin/system/filemanage`） |
| 权限 | 无 | `root/usr/share/rpcd/acl.d/luci-app-FileManage.json`（ACL 组 `luci-app-FileManage`，授予 `filemgmt`） |
| 依赖 | `luci-compat` + `luci-lua-runtime` | `rpcd` + `rpcd-mod-ucode` + `ucode` + `ucode-mod-fs` + `ucode-mod-uci` |

**为什么后端走 rpcd 而不是 LuCI controller**：LuCI 的 menu.d `function` action 拿不到 HTTP 请求/应答对象（`http` 是 dispatcher 的模块级变量，函数返回值被当作模板作用域渲染），无法自己写 JSON 应答；rpcd 的 ucode 插件才是标准做法，前端用 `rpc.declare` 调用。实测发现 `call` 类型 action 要过 Lua 兼容层，也不适用。

**新增的 ubus 方法**（`filemgmt`）：`list` / `preferences` / `navigation` / `read_text` / `save_text` / `read_binary` / `read_chunk` / `write_chunk` / `create_directory` / `create_file` / `rename` / `delete` / `batch_delete` / `chmod` / `copy_move` / `archive` / `extract` / `terminal_info` / `space_info`。

### 迁移时踩到的四个坑（判据留档）

1. **rpcd 只扫描 `.uc` 后缀的文件**：装成 `/usr/share/rpcd/ucode/filemgmt`（无后缀）时 `ubus -v list filemgmt` 报 `Not found`；`ucode -c` 却能编译通过。
2. **rpcd 忽略全局可写的 ucode 插件**：日志 `Ignoring ucode script ... because it is world writable`。Windows 挂载盘复制出来的文件是 `0666/0777`，必须在打包安装段与 postinst 都 `chmod 644`。
3. **ucode 模块不能用 `export`**：`require` 加载的模块要 `return { ... }` 导出（与 `index.uc` 一致）；用 `import` 会让文件切到 ES module 模式，那样 `return` 反而非法。
4. **LuCI JS 没有 `dom` 模块**：`require dom` 是 404（`DOM` 只是全局对象）；`view`/`rpc`/`ui` 才是内置模块。
5. **后端不能放顶层 `ucode/` 目录**（2027-01-01 修复，r19）：`luci.mk` 会把顶层 `ucode/` 整个装到 `/usr/share/ucode/luci`（LuCI 模块目录），而 rpcd 只扫描 `/usr/share/rpcd/ucode/`。独立 SDK 打包时 `tests/sdk-package.mk` 手动指定了安装路径所以一直正常，随固件编译后 `filemgmt` 对象没有注册，页面报 `RPC call to filemgmt/list failed ... -32000: Object not found`。正确位置是 `root/usr/share/rpcd/ucode/filemgmt.uc`，由 `luci.mk` 的 `cp -pR root/*` 原样安装。

### 保留的全部界面行为

- 包名 `luci-app-FileManage`、显示名「文件管理」，路由 `admin/system/filemanage`
- 桌面端单击选中、双击打开；触屏单击打开；支持 `..` 上级项
- 路径行显示真实路径（只读可复制，不显示闪烁光标、聚焦无框），右侧有上传按钮
- 详情视图列为 名称 | 大小 | 权限 | 所有者/组 | 修改时间；权限固定三位字母占位 `r-x[555]`（缺位用 `-`）
- 图标全部为内联纯色 SVG（`currentColor`，随列表 DOM 直接渲染、无 HTTP 请求延迟），区分普通目录、链接到目录、链接到文件、断链
- 右键菜单：打开 / 上传文件 / 新建文件夹 / 新建文件 / 复制到 / 移动到 / 压缩 / 解压 / 属性 / 重命名 / 权限 / 删除；上传文件与新建始终作用于当前查看的目录（不是右键选中的文件夹）；复制到/移动到/解压弹出 Win 风格目录选择器（可浏览目录、上一级、选择当前文件夹）；脚本文件额外有「执行脚本」（确认后以 root 运行，15 秒超时，结果显示输出与退出码）；按视口边界自动翻转/夹紧，菜单项悬停高亮，支持 Esc、外部点击与滚动关闭
- 属性弹窗权限只显示一次 `drwxr-xr-x[0755]` 风格权限串；权限修改为复选框矩阵（所有者/组/其他 × 读/写/执行 + SUID/SGID/Sticky），实时预览等价权限
- 打开文件按类型区分：虚拟文件（/proc /sys /dev）只读文本查看；文本可编辑（截断/虚拟只读不保存）；图片/PDF/视频给提示+下载；**apk 软件包可右键「安装软件包」或双击手动安装**（确认弹窗 → 进度/日志对话框）；非 apk 软件包提示仅支持 APK；二进制只预览前 4KB 并带下载与「仅显示前 X（共 Y）」提示
- 文本查看/编辑：打开即聚焦编辑框并显示光标；点击编辑框无焦点边框/阴影；弹窗底部「自动换行」复选框（默认开启；取消后长行不折断、可横向滚动）；默认以 16:9/720p（1280×720）为基准，随浏览器窗口等比放大/缩小并居中（取视口内可用最大 16:9 矩形，四周留 16px；视口越大窗口越大、越小越紧凑；窄竖屏高度保底 400px；打开状态下随窗口 resize 实时重算）；不提供拖拽/滚轮/双击缩放，不保存窗口尺寸
- 文本查看着色：按语言着色（shell/conf/ini/lua/js/ts/python/sql/c/css/yaml/json/html/xml）；注释灰斜体、字符串绿、JSON 键蓝、数字橙、关键字紫、布尔红、标签红、属性橙、变量青，明暗主题跟随；合法 JSON 按 2 空格缩进格式化显示并提示「已格式化」（JSONC/非法 JSON 保留原文只着色）
- apk 手动安装：右键/双击 `.apk` → 确认（名称/路径/大小/安装器）→ 后台 `apk add --allow-untrusted` → 进度/日志对话框（每秒轮询、完成通知并刷新列表）
- `/proc` `/sys` `/dev` 三个虚拟文件系统永远只读；其余系统目录可编辑（用户指定）
- 设置页已删除，配置固化为常量（`view_mode=4`、`allow_system_operations=1`、`show_hidden_files=1`、`enable_thumbnails=0`、`home_dir=/tmp/root`）
- uhttpd 超时不由本插件管理，沿用 uhttpd 包默认值 `60/30`

### 尚未实现的旧版能力

以下旧 Lua 版有、ucode 版**暂未实现**（页面里以提示代替）：

- 图片 / PDF / 视频预览（旧版走 `/cgi-bin` 文件直出 + 视频 Range 流；新视图目前显示「暂不可用」）
- ipk / apk 包安装（旧版通过 `opkg` / `apk` 命令；新后端未提供安装方法）
- 文本文件保存已实现（`save_text`），但新视图编辑器只做保存，不提供旧的格式化工具栏
- 终端联动（`terminal_info` 只返回工具可用性）

## 早前的界面迭代（2026-12-15 / 2026-12-21）

- **视图固定为详细列表**（2026-12-21）：删掉工具栏的视图切换下拉框（大图标/中图标/平铺等），始终按详细信息列显示。
- **表头排序**（2026-12-21）：名称与大小两列表头可点击排序（▲/▼ 小箭头表示方向，无背景块）；文件夹永远排在文件前面，同值按名称。

- **权限列固定三位对齐**（2026-12-21）：`rx[555]` 改成 `r-x[555]`，没有的权限用 `-` 占位，等宽字体保证整列对齐。
- **所有者与组合并**（2026-12-21）：合成一列 `root/root`，表头「所有者/组」，详情视图 6 列变 5 列。
- **选中态**（2026-12-21）：左侧 3px 强调色条 + 淡底，不再用四周描边。
- **虚拟 / 内存 / 设备徽标**（2026-12-21）：名称后按文件系统类型显示徽标——内核虚拟文件系统（/proc /sys /dev）标「虚拟」，tmpfs（/tmp /run /var）标「内存」，设备节点（char/block/fifo）标「设备」；三者互斥。
- **列对齐**（2026-12-21）：表头与数据列统一 gap / padding / box-sizing，左右沿误差在 1px 内。
- **路径行上传按钮**：工具栏最右侧有上传按钮，上传到当前目录；右键菜单里的两个上传项已删除
- **纯色 SVG 图标 + 链接区分**：文件类型图标统一为单色描边；`folder_dir`/`folder_link`/`link`/`link_broken`
- **详情视图列与权限格式**：名称 | 大小 | 权限 | 所有者/组 | 修改时间；权限固定三位占位 `r-x[555]`，大小与权限右对齐；所有者与组从 `/etc/passwd`、`/etc/group` 解析
- **底部详情栏已删**：权限改为详情视图第 3 列（在「大小」之后）
- **去掉目录大标题**：「..」项改用文件夹图标
- **地址栏显示真实路径**：只读输入框，点击即全选，caret-color 透明不闪光标
- **工具栏精简**：删除返回/前进/上一级三个按钮，上级改为列表顶部 `..` 项
- **包名 luci-app-FileManage / 显示名「文件管理」/ 路由 admin/system/filemanage**：2027-01-02 r50 起包名统一 `luci-app-xxx` 格式（xxx=FileManage，PKG_NAME/apk 名 `luci-app-FileManage`），菜单/页头/LUCI_TITLE 显示「文件管理」；视图与资源目录改为 `view/filemanage`、`resources/filemanage`，menu.d/ACL 文件名改为 `luci-app-FileManage.json`；ubus 对象 `filemgmt` 不变
- **文本编辑弹窗 16:9 自适应窗口（r52 引入、r53 随窗口放大）**：去掉 r51 的双击标题栏放大/还原（以及更早的拖拽/滚轮缩放），窗口以 16:9/720p（1280×720）为基准，随浏览器窗口等比放大/缩小：取视口内可用最大 16:9 矩形（四周至少留 16px）并居中，窗口放大时编辑窗同步放大、缩小时同步缩小，窄竖屏下高度保底 400px 保证编辑区与底部按钮可用；窗口 resize 时实时重算，关闭时清理监听并恢复共享 `.modal`/编辑区样式，不持久化尺寸
- **手机刷新图标延迟/错乱修复（r53）**：① 修复 15 个 SVG 源文件 `d` 属性用 `|` 连接多条子路径的非法写法（浏览器只画第一段）；② 图标改为内联 SVG（18 个图标定义内嵌 JS、`createElementNS` 生成、`data-icon` 着色），不再逐个请求图标文件，目录/链接/断链 `currentColor` 正确生效；③ 样式表在 `load()` 中与 RPC 并行启动并等待就绪后才渲染页面，慢网刷新不再先出现无样式列表；④ 去掉列表逐项淡入动画；⑤ 窄屏（≤760px）详情表给表头与数据行统一最小宽 820px、在 `.fm-content` 内横向滚动，六列完整保留且表头与行始终对齐，页面不被撑破
- **单击选中 / 双击打开**：桌面端单击只选中、双击才打开（修掉双击触发三次 `open_item` 的缺陷）
- **Argon 主题**：配色全部引用 Argon 3.x token，明暗由主题切换
- **中文界面**：`po/zh_Hans/file.po` 已补齐；`root/usr/lib/lua/luci/i18n/file_bundled.zh-cn.lmo` 随主包安装

## 目录结构

```
Makefile                                 标准 LuCI 应用 Makefile（include $(TOPDIR)/feeds/luci/luci.mk）
root/usr/share/rpcd/ucode/filemgmt.uc    rpcd ucode 后端（ubus 对象 filemgmt，22 个方法）
htdocs/luci-static/resources/view/filemanage/overview.js   LuCI JS 视图
htdocs/luci-static/resources/filemanage/file.css          样式表（Argon token 配色）
htdocs/luci-static/resources/filemanage/icons/*.svg       18 个纯色图标源文件（与 overview.js 内联 ICON_SVG 同源）
root/usr/share/luci/menu.d/luci-app-FileManage.json       菜单路由（admin/system/filemanage，view 类型）
root/usr/share/rpcd/acl.d/luci-app-FileManage.json         ACL（组 luci-app-FileManage，授予 filemgmt）
root/usr/lib/lua/luci/i18n/file_bundled.zh-cn.lmo   内置中文语言包（LuCI 的 i18n 目录仍沿用 lua 路径）
root/etc/config/file                    UCI 默认值（不再被读取，仅保留兼容）
po/zh_Hans/file.po                      中文翻译源
tests/verify.sh                         结构 / 安全 / 翻译自检
tests/sdk-package.mk                    不带 feeds 的独立 SDK 打包 Makefile
LICENSE                                 上游 MIT 许可
```

## 编译

完整 OpenWrt/ImmortalWrt 源码树（feeds 已执行 install，存在 `feeds/luci/luci.mk`）：

```sh
# 把本目录复制到源码树 package/ 下
make package/luci-app-FileManage/compile V=s
```

独立 SDK（本仓库的 `tests/sdk-package.mk` 方式）：

```sh
# 把本目录整份放到 $SDK/package/file/src/，tests/sdk-package.mk 复制为 $SDK/package/file/Makefile
cd $SDK && make package/file/compile
```

## 验证

在 WSL Debian（或 Linux）执行：

```sh
bash tests/verify.sh
```

脚本检查目录结构、包依赖、ucode 编译、22 个方法导出、前端 JS 语法与关键函数、排序引擎单测、代码审计回归、右键菜单回归、属性/权限/打开回归、自动换行回归、着色与 JSON 回归/高亮单测（75 项）、apk 安装回归、改名/移动端图标闪烁/审查回归、第二轮代码审查回归、第三轮代码审查回归、第四轮代码审查回归、第五轮代码审查回归、第六轮代码审查回归、第七轮代码审查回归、第八轮代码审查回归、脚本执行与文本编辑光标/缩放回归、六项体验优化回归、包名/路由同步回归、r51 标题栏双击全屏/还原回归、r52 16:9 自适应默认窗口与无缩放回归、r53 编辑窗随窗口放大与内联图标/样式就绪/无淡入/窄屏滚动回归、图标纯色、po 与 lmo 一致，共 401 项断言。需要 `ucode`、`node` 与 `po2lmo`（`/root/tplbuild/po2lmo/po2lmo`），缺失时自动跳过对应项。

## 许可证

MIT，见 `LICENSE`。上游作者 destan19；本仓库修改：Argon 适配、精简 UI、中文化与 ucode + JS 迁移。
