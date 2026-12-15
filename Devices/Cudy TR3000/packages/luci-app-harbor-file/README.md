# luci-app-harbor-file（AutoBuild-ImmortalWrt 精简中文版）

基于 [destan19/luci-app-harbor-file](https://github.com/destan19/luci-app-harbor-file)（提交 `385151f`）维护的**完整 LuCI 应用源码**。本目录可直接作为标准 `luci-app` 放进 OpenWrt/ImmortalWrt 源码树的 `package/` 下编译。

## 与上游的差异（2026-12-15）

- **精简 UI**：移除侧边栏、快速访问与「此设备」两个虚拟视图及 `navigation` 调用，只保留目录浏览。启动直接打开 `/`；面包屑从「系统磁盘」开始；根目录时「上一级」置灰。主目录设置项改为缩略图缓存说明。
- **Argon 主题**：附 `htdocs/luci-static/resources/harbor_file/argon-skin.css`，把插件样式变量映射到 Argon 3.x token（明暗模式由 Argon 切换），模板已在 `</style>` 后引用。
- **中文界面**：`po/zh_Hans/harbor_file.po` 已补齐上游缺失文案；`root/usr/lib/lua/luci/i18n/harbor_file_bundled.zh-cn.lmo` 由该 po 经 LuCI 的 `po2lmo` 编译，随**主包**安装。独立文件名避免与 `luci-i18n-harbor-file-zh-cn` 包冲突；中文已内置，无需再启用该 i18n 包。

上游原有能力（目录浏览、上传下载、新建/重命名/删除/复制/移动、文本与二进制查看、图片/PDF/视频预览、归档、包安装、终端联动、权限保护等）保留。

## 目录结构

```
Makefile                                 标准 LuCI 应用 Makefile（include $(TOPDIR)/feeds/luci/luci.mk）
luasrc/controller/harbor_file.lua        上游 controller
luasrc/view/harbor_file/index.htm        精简 UI + Argon 皮肤引用后的模板
htdocs/luci-static/resources/harbor_file/  jquery、图标、common.css、argon-skin.css
po/zh_Hans/harbor_file.po                完整中文翻译源（上游 + 补充）
root/usr/lib/lua/luci/i18n/…lmo          随主包安装的编译后语言包
tests/verify-template.sh / .lua          真实 LuCI 模板解析器 + lmo 验证
tests/sdk-package.mk                     不带 feeds 的独立 SDK 打包 Makefile
LICENSE                                  上游 MIT 许可
```

## 编译

完整 OpenWrt/ImmortalWrt 源码树（feeds 已执行 install，存在 `feeds/luci/luci.mk`）：

```sh
# 把本目录复制到源码树 package/ 下
make package/luci-app-harbor-file/compile V=s
```

独立 SDK（本仓库的 `tests/sdk-package.mk` 方式）：

```sh
# 把本目录整份放到 $SDK/package/harbor/src/，tests/sdk-package.mk 复制为 $SDK/package/harbor/Makefile
cd $SDK && make package/harbor/compile
```

## 验证

在 WSL Debian（或 Linux）执行：

```sh
bash tests/verify-template.sh
```

依赖 `lua5.1`、`liblua5.1-0-dev`、`gcc`、`python3`、`curl`。脚本会从 `immortalwrt/luci` 固定提交编译真实模板解析器与 `po2lmo`，用 po 重编 lmo 与仓库内文件逐字节比对，再断言皮肤、精简 UI 与中文渲染。

## 许可证

MIT，见 `LICENSE`。上游作者 destan19；本仓库修改：Argon 适配、精简 UI 与中文化。
