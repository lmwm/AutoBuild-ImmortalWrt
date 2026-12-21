# luci-app-file（AutoBuild-ImmortalWrt 精简中文版）

基于 [destan19/luci-app-harbor-file](https://github.com/destan19/luci-app-harbor-file)（提交 `385151f`）维护的**完整 LuCI 应用源码**。本目录可直接作为标准 `luci-app` 放进 OpenWrt/ImmortalWrt 源码树的 `package/` 下编译。

## 与上游的差异（2026-12-15 / 2026-12-21）

- **路径行上传按钮**（2026-12-21）：工具栏最右侧有上传按钮，上传到当前目录；右键菜单里的两个上传项已删除。
- **纯色 SVG 图标 + 链接区分**（2026-12-21）：文件类型图标统一为单色描边（`currentColor`，暗色自动跟随）；新增 `folder_dir`/`folder_link`/`link`/`link_broken`，区分普通目录、链接到目录、链接到文件与断链（链接蓝色、断链红色）。
- **详情视图列与权限格式**（2026-12-21）：列为 名称 | 大小 | 权限 | 所有者 | 组 | 修改时间，删除「类型」列；权限显示 `rwx[755]`（方括号），大小与权限右对齐；新增所有者与组列（从 `/etc/passwd`、`/etc/group` 解析）。
- **底部详情栏已删、权限改为列**（2026-12-21）：删除底部那块「名称/路径/类型/大小/权限/修改时间」详情区；权限改成详情视图的第 3 列（在「大小」之后），显示为 `rwx(755)` / `rw(644)`；同时删除工具栏的刷新按钮，工具栏只剩「查看」。
- **去掉目录大标题**（2026-12-21）：内容区不再显示当前目录名（顶部地址栏已有完整路径）；「..」项改用文件夹图标，不再用向上箭头。
- **地址栏显示真实路径**（2026-12-21）：地址栏改为只读输入框，内容就是原始绝对路径（如 `/overlay/work`），点击即全选，可直接复制。
- **工具栏精简**（2026-12-21）：删除返回/前进/上一级三个按钮，只留刷新与视图；上一级改为目录列表顶部的 `..` 项（根目录不显示）。
- **显示名「文件管理」**（2026-12-21）：菜单项、页头标题、`LUCI_TITLE` 均改为「文件管理」；路由 `admin/system/file`、包名 `luci-app-file`、控制器模块名都不变。
- **单击选中 / 双击打开**（2026-12-21）：桌面端单击只选中、双击才打开（顺带修掉双击会把 `open_item` 触发三次的问题）；触屏没有双击手势，仍为单击直接打开。
- **页头标题行**：模板在 `<%+header%>` 之后输出 `<h2 name="content" class="fm-page-heading">文件</h2>`，与 LuCI 官方模板（`ucode/template/error404.ut`）一致，即「系统」等页面顶部那一行标题。
- **精简 UI**：移除侧边栏、快速访问与「此设备」两个虚拟视图及 `navigation` 调用，只保留目录浏览。启动直接打开 `/`；面包屑从「系统磁盘」开始；根目录时「上一级」置灰。主目录设置项改为缩略图缓存说明。
- **删除「关于」**：按用户要求整块移除（工具栏按钮、对话框、`.fm-about-*` 样式、作者/网站/版权文案及其 po 条目）。
- **删除设置页**（2026-12-21）：设置项全部固化为常量，界面不再提供设置入口：
  - 默认显示方式 `view_mode=4`（详情）；工具栏「查看」仍可临时切换，但不再记忆
  - 系统目录操作 `allow_system_operations=1`，可编辑**所有真实文件**；只有 `/proc`、`/sys`、`/dev`
    三个虚拟文件系统保持只读（写入会触发内核错误甚至死机，不属于可编辑的真实文件）
  - 显示隐藏文件 `show_hidden_files=1`
  - 缩略图 `enable_thumbnails=0`（依赖的 graphicsmagick 未随固件安装，该功能不可用）
  - uhttpd 超时**不由本插件管理**：沿用 uhttpd 包自带的默认值（`script_timeout=60`、
    `network_timeout=30`），插件既不读也不写这两个配置
- **Argon 主题**：插件配色整体改为引用 Argon 3.x token（`--surface-color`、`--text-strong`、`--accent-fill`、`--focus-ring` 等），明暗模式由主题切换，插件不再自带配色、也不再检测深色。模板内联样式是唯一配色来源；`argon-skin.css` 只补页头间距、文字型强调色与控件圆角。
- **中文界面**：`po/zh_Hans/file.po` 已补齐上游缺失文案；`root/usr/lib/lua/luci/i18n/file_bundled.zh-cn.lmo` 由该 po 经 LuCI 的 `po2lmo` 编译，随**主包**安装。独立文件名避免与 `luci-i18n-file-zh-cn` 包冲突；中文已内置，无需再启用该 i18n 包。

上游原有能力（目录浏览、上传下载、新建/重命名/删除/复制/移动、文本与二进制查看、图片/PDF/视频预览、归档、包安装、终端联动、权限保护等）保留。

> 2026-12-21 删除了上游遗留的 `htdocs/luci-static/resources/file/common.css`：其中
> `h1,h2{color:#333}` 会让页头标题在 Argon 暗色下与底色 `--surface-raised`（同为 #333）
> 对比度降到 1.00、完全不可见（真机实测），`body{font-family:Arial}` 也会覆盖主题字体；
> 其余类模板一个都没用。

## 目录结构

```
Makefile                                 标准 LuCI 应用 Makefile（include $(TOPDIR)/feeds/luci/luci.mk）
luasrc/controller/file.lua        上游 controller
luasrc/view/file/index.htm        精简 UI + Argon 皮肤引用后的模板
htdocs/luci-static/resources/file/  jquery、图标、argon-skin.css
po/zh_Hans/file.po                完整中文翻译源（上游 + 补充）
root/usr/lib/lua/luci/i18n/…lmo          随主包安装的编译后语言包
tests/verify-template.sh / .lua          真实 LuCI 模板解析器 + lmo 验证
tests/sdk-package.mk                     不带 feeds 的独立 SDK 打包 Makefile
LICENSE                                  上游 MIT 许可
```

## 编译

完整 OpenWrt/ImmortalWrt 源码树（feeds 已执行 install，存在 `feeds/luci/luci.mk`）：

```sh
# 把本目录复制到源码树 package/ 下
make package/luci-app-file/compile V=s
```

独立 SDK（本仓库的 `tests/sdk-package.mk` 方式）：

```sh
# 把本目录整份放到 $SDK/package/file/src/，tests/sdk-package.mk 复制为 $SDK/package/file/Makefile
cd $SDK && make package/file/compile
```

## 验证

在 WSL Debian（或 Linux）执行：

```sh
bash tests/verify-template.sh
```

依赖 `lua5.1`、`liblua5.1-0-dev`、`gcc`、`python3`、`curl`。脚本会从 `immortalwrt/luci` 固定提交编译真实模板解析器与 `po2lmo`，用 po 重编 lmo 与仓库内文件逐字节比对，再断言页头标题行、皮肤、精简 UI、关于已删除与中文渲染。

## 许可证

MIT，见 `LICENSE`。上游作者 destan19；本仓库修改：Argon 适配、精简 UI 与中文化。
