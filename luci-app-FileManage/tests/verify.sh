#!/bin/bash
#
# luci-app-file 结构自检（ucode + JS 版，2026-12-21 起）
#
# 原来的 verify-template.sh 检查的是 luasrc/view/file/index.htm 的模板渲染，
# 迁到 ucode + JS 后模板已删除，改为检查：
#   1. 目录结构：ucode 后端 / JS 视图 / menu.d / acl.d / 静态资源 都在，旧 Lua 文件已移除
#   2. 包描述：Makefile 与 sdk-package.mk 依赖 ucode/rpcd，不再依赖 luci-compat
#   3. 后端：ucode -c 编译通过；导出 19 个方法；关键安全点（虚拟目录只读、断链兜底）

#   4. 前端：node --check 通过；不引用已删除的文件；关键函数存在；排序引擎单元测试（tests/sort-engine.test.js）
#   5. 图标：全部为纯色 SVG（stroke=currentColor，无 fill="#..."）
#   6. 翻译：po 与内置 lmo 一致；无未翻译 msgid
#
# 用法： bash tests/verify.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$(cd "$HERE/.." && pwd)"
PASS=0; FAIL=0

ok()   { PASS=$((PASS+1)); echo "PASS $1"; }
bad()  { FAIL=$((FAIL+1)); echo "FAIL $1"; }
chk()  { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

echo "== [1/5] 目录结构 =="
chk "rpcd ucode 后端存在"       "[ -f '$APP/root/usr/share/rpcd/ucode/filemgmt.uc' ]"
chk "顶层 ucode/ 已删除（luci.mk 会装错目录）" "[ ! -e '$APP/ucode' ]"
chk "JS 视图存在"               "[ -f '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' ]"
chk "独立样式表存在"            "[ -f '$APP/htdocs/luci-static/resources/filemanage/file.css' ]"
chk "menu.d 路由存在"           "[ -f '$APP/root/usr/share/luci/menu.d/luci-app-FileManage.json' ]"
chk "rpcd ACL 存在"             "[ -f '$APP/root/usr/share/rpcd/acl.d/luci-app-FileManage.json' ]"
chk "旧 Lua 控制器已删除"       "[ ! -e '$APP/luasrc/controller/file.lua' ]"
chk "旧 htm 模板已删除"         "[ ! -e '$APP/luasrc/view/file/index.htm' ]"
chk "旧的 jquery 已删除"        "[ ! -e '$APP/htdocs/luci-static/resources/file/jquery.min.js' ]"
chk "旧 argon-skin.css 已删除"  "[ ! -e '$APP/htdocs/luci-static/resources/file/argon-skin.css' ]"
chk "内置中文语言包存在"        "[ -f '$APP/root/usr/lib/lua/luci/i18n/file_bundled.zh-cn.lmo' ]"

echo "== [2/5] 包描述 =="
chk "标准 Makefile 依赖 ucode/rpcd"   "grep -q '^LUCI_DEPENDS:=.*rpcd-mod-ucode' '$APP/Makefile' && grep -q '^LUCI_DEPENDS:=.*ucode-mod-fs' '$APP/Makefile'"
chk "标准 Makefile 不再依赖 luci-compat" "! grep -qE '^LUCI_DEPENDS:=.*luci-compat' '$APP/Makefile' && ! grep -qE '^LUCI_DEPENDS:=.*luci-lua-runtime' '$APP/Makefile'"
chk "SDK Makefile 依赖 ucode/rpcd"    "grep -q '^  DEPENDS:=.*rpcd-mod-ucode' '$APP/tests/sdk-package.mk' && grep -q '^  DEPENDS:=.*ucode-mod-fs' '$APP/tests/sdk-package.mk'"
chk "SDK Makefile 安装 rpcd 插件"     "grep -q 'usr/share/rpcd/ucode/filemgmt.uc' '$APP/tests/sdk-package.mk'"
chk "SDK Makefile 不装 luasrc"        "! grep -q 'CP .*luasrc' '$APP/tests/sdk-package.mk'"
chk "两边版本号一致"                  "[ \"\$(grep -oP 'PKG_RELEASE:=\K[0-9]+' '$APP/Makefile')\" = \"\$(grep -oP 'PKG_RELEASE:=\K[0-9]+' '$APP/tests/sdk-package.mk')\" ]"
chk "安装规则显式收紧权限 chmod 644"   "grep -q 'chmod 644' '$APP/tests/sdk-package.mk'"

echo "== [3/5] ucode 后端 =="
if command -v ucode >/dev/null 2>&1; then
  if ucode -c "$APP/root/usr/share/rpcd/ucode/filemgmt.uc" >/dev/null 2>&1; then ok "ucode -c 编译通过"; else bad "ucode -c 编译通过"; fi
else
  echo "SKIP ucode -c（本机没有 ucode）"
fi
for m in list preferences navigation read_text save_text read_binary create_directory create_file rename delete batch_delete chmod read_chunk write_chunk copy_move archive extract terminal_info space_info package_install_start package_install_status execute_script; do
  chk "导出方法 $m" "grep -qE \"^[[:space:]]$m: \\\{\" '$APP/root/usr/share/rpcd/ucode/filemgmt.uc'"
done
chk "导出 22 个方法" "[ \"\$(grep -cE '^[[:space:]][a-z_]+: \\{' '$APP/root/usr/share/rpcd/ucode/filemgmt.uc')\" -eq 22 ]"
# ---- 2027-01-01 代码审计修复的回归断言 ----
UC="$APP/root/usr/share/rpcd/ucode/filemgmt.uc"
chk "normalize_path 字面消解 . 与 ..（防 /tmp/../proc 绕过只读）" "grep -q \"seg == '\\.\\.'\" '$UC' && grep -q 'pop(segs)' '$UC' && ! grep -q 'replace(path, /\\\\\\\\/g' '$UC'"
chk "只读保护同时检查真实落点（符号链接指向 /proc /sys /dev）" "grep -q 'function resolved_path' '$UC' && grep -q 'function is_virtual_path' '$UC' && grep -q 'function is_virtual_entry' '$UC' && grep -q 'is_lexical_virtual(rp)' '$UC'"
chk "fs 失败用返回值判定（不靠 catch）" "grep -q 'try { r = unlink(path); } catch (e) { r = null; }' '$UC' && grep -q 'return r != null;' '$UC' && ! grep -q 'function transfer_tree' '$UC'"
chk "save_text 保留原权限且不替换符号链接" "grep -q 'let mode = (st != null) ? (st.mode & 0o7777) : 0o644;' '$UC' && grep -q 'chmod(tmp, mode)' '$UC' && grep -q 'lst.type == .link.' '$UC'"
chk "create_file/create_directory 不覆盖已存在项" "grep -q \"fail('Already exists')\" '$UC' && grep -q 'chmod(target, 0o755)' '$UC' && grep -q 'chmod(target, 0o644)' '$UC'"
chk "write_chunk 追加用 O_APPEND 并处理空文件" "grep -q \"open(path, 'a')\" '$UC' && grep -q \"if (raw == '' && exist == null)\" '$UC'"
chk "copy_move 不覆盖已有目标、同盘 move 用 rename、仅目录禁止复制进自身" "grep -q \"fail('Target already exists')\" '$UC' && grep -q 'rn = rename(src, dst)' '$UC' && grep -q \"st.type == 'directory' && is_child_path\" '$UC'"
chk "archive 用公共父目录加相对路径打包并 chmod 0644" "grep -q 'push(dirs, parent_path(path))' '$UC' && grep -q 'shell_quote(common)' '$UC' && grep -q 'chmod(dest, 0o644)' '$UC'"
chk "rename 检查返回值并拒绝覆盖已有目标" "grep -q 'if (rn == null)' '$UC' && grep -q 'lstat(target)' '$UC'"
chk "read_text 大文件只读上限而非整文件读入" "grep -q 'fp.read(MAX_TEXT_BYTES)' '$UC' && ! grep -q 'content = substr(content, 0, MAX_TEXT_BYTES)' '$UC'"
chk "前端右键打开走 open_item（设备节点不再进二进制读取）" "grep -q 'function open() { self.open_item(item); }' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -qF \"item.preview === 'image'\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -qF \"item.preview === 'pdf'\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "前端上传空文件会调用一次 write_chunk" "grep -q 'if (first)' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q \"callWriteChunk(target_dir + '/' + file.name, '', false)\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "前端复制/移动改走目录选择器（不再校验手输路径）" "grep -q 'open_dir_picker(move ? _(.Move to.) : _(.Copy to.)' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && ! grep -q 'raw_dest' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "后端错误文案已补中文翻译（po 与 lmo）" "grep -q 'msgid \"Already exists\"' '$APP/po/zh_Hans/file.po' && grep -q 'msgid \"Target already exists\"' '$APP/po/zh_Hans/file.po' && grep -q 'msgid \"Cannot change permissions of a symbolic link\"' '$APP/po/zh_Hans/file.po'"
chk "虚拟目录只读判定存在"             "grep -q 'VIRTUAL_ROOTS' '$APP/root/usr/share/rpcd/ucode/filemgmt.uc' && grep -q \"Only virtual filesystems are read-only\" '$APP/root/usr/share/rpcd/ucode/filemgmt.uc'"
chk "断链用 lstat 兜底"                "grep -q 'is_link' '$APP/root/usr/share/rpcd/ucode/filemgmt.uc' && grep -q 'link_broken' '$APP/root/usr/share/rpcd/ucode/filemgmt.uc'"
chk "所有者/组从 passwd/group 解析"     "grep -q '/etc/passwd' '$APP/root/usr/share/rpcd/ucode/filemgmt.uc' && grep -q '/etc/group' '$APP/root/usr/share/rpcd/ucode/filemgmt.uc'"
chk "acl 授予 filemgmt 对象"            "grep -q '\"filemgmt\"' '$APP/root/usr/share/rpcd/acl.d/luci-app-FileManage.json'"
chk "menu.d 指向 JS 视图"               "grep -q '\"path\": \"filemanage/overview\"' '$APP/root/usr/share/luci/menu.d/luci-app-FileManage.json'"
chk "menu.d 只有视图入口（无旧 local_fs 路由）" "! grep -q 'local_fs' '$APP/root/usr/share/luci/menu.d/luci-app-FileManage.json'"

echo "== [4/5] 前端 JS =="
CSS="$APP/htdocs/luci-static/resources/filemanage/file.css"
if command -v node >/dev/null 2>&1; then
  if node --check "$APP/htdocs/luci-static/resources/view/filemanage/overview.js" >/dev/null 2>&1; then ok "node --check 通过"; else bad "node --check 通过"; fi
else
  echo "SKIP node --check（本机没有 node）"
fi
chk "require 只有内置模块"        "! grep -q \"'require dom'\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "require file.file 已移除"    "! grep -q \"require file\\.file\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "全部 RPC 走 filemgmt 对象"   "[ \"\$(grep -c \"object: 'filemgmt'\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js')\" -ge 19 ] && [ \"\$(grep -c 'object:' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js')\" -eq \"\$(grep -c \"object: 'filemgmt'\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js')\" ] && [ \"\$(grep -c 'method:' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js')\" -ge 19 ]"
chk "图标为内联 SVG（ICON_SVG 内嵌于 JS，无 img src 请求）"  "grep -q 'var ICON_SVG = {' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q \"function make_icon(name, size, cls, extra_style)\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q \"createElementNS(ns, 'svg')\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && ! grep -q 'icon_url(' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && ! grep -q 'ICON_DIR' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && ! grep -q \"E('img'\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
# 权限显示改为 ls -l 风格 10 字符（类型位 + rwxrwxrwx + setuid/setgid/sticky）+ [4位八进制]
chk "权限用 ls -l 风格（含 s/S/t/T 特殊位）" "grep -q \"special_index === 's'\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q \"type_char + rwx\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "权限后附 [4位八进制] 数值"       "grep -q \"+ '\\[' + digits + '\\]'\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "后端 mode 返回 4 位八进制（保留特殊位）" "grep -q \"sprintf('%04o', mode & 0o7777)\" '$APP/root/usr/share/rpcd/ucode/filemgmt.uc'"
# 类型列已恢复（仅说明文字、不可排序）；所有排序先按类型分组，每组内单独排
chk "类型列已恢复（表头与数据行都有）" "grep -q 'fm-col-type' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q 'fm-item-type' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "类型列标题不可点击排序"         "grep -qF \"E('div', { 'class': 'fm-col-type' }, _('Type'))\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "类型列位于名称与大小之间"       "awk '/fm-col-name/{a=NR} /fm-col-type/{b=NR} /fm-col-size/{c=NR} END{exit !(a<b && b<c)}' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "具体类型分类存在（脚本/图片/视频/音频/配置/程序）" "grep -q 'TYPE_SCRIPT_EXTS' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q 'TYPE_IMAGE_EXTS' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q 'TYPE_AUDIO_EXTS' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q 'TYPE_CONFIG_EXTS' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q 'TYPE_PROGRAM_EXTS' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "类型图标映射存在"               "grep -q \"icon: 'script'\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q \"icon: 'image'\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q 'file_type_info(item).icon' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
for icon in script image video audio pdf archive package config text device program file; do
  chk "图标文件 $icon.svg 存在" "[ -f '$APP/htdocs/luci-static/resources/filemanage/icons/$icon.svg' ]"
done
chk "文件类型函数仍用于排序分组且含压缩包分类" "grep -q 'function file_type_info' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q 'TYPE_ARCHIVE_EXTS' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "统一排序入口 sort_entries，按类型分组后组内排序" "grep -q 'function sort_entries' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q 'var SORT_FIELDS' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q 'decorated.sort' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "符号链接排在文件之后"           "grep -q \"'zz:link'\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
# 名称列标题对齐名称文字；表头对齐方式与数据列一致（大小/权限/修改时间居中）
chk "名称列表头对齐名称文字"         "awk '/\\.fm-detail-header > div\\.fm-col-name \\{/,/\\}/' '$CSS' | grep -q 'padding-left: 43px'"
chk "数据大小/权限列居中"            "awk '/\\.fm-item-size,/,/\\}/' '$CSS' | grep -q 'text-align: center'"
chk "数据修改时间列居中"             "grep -q '\\.fm-item-mtime,' '$CSS'"
chk "表头大小列居中（与数据一致）"   "awk '/\\.fm-detail-header > div\\.fm-col-size \\.fm-sort-button/,/\\}/' '$CSS' | grep -q 'justify-content: center'"
chk "表头修改时间列居中（与数据一致）" "awk '/\\.fm-detail-header > div\\.fm-col-mtime \\.fm-sort-button/,/\\}/' '$CSS' | grep -q 'justify-content: center'"
chk "表头修改时间可点击排序"         "grep -q \"sort_header(_('Modified'), 'mtime')\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "按修改时间排序规则存在"         "grep -q '	mtime: {' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q 'compare_number(a.mtime, b.mtime, dir)' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "render_list 只调用 sort_entries，旧 compare_items 已删除" "grep -q 'var items = sort_entries(state.items, state.sort_key, state.sort_dir);' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && ! grep -q 'compare_items' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "类型不参与排序：组间顺序固定，仅组内按方向" "grep -q 'function sort_group_id(item)' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q '0:folder' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && ! grep -q 'decorated.reverse()' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && ! grep -q 'mode: .reverse.' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "删除旧模式表与文件夹位置补丁分支" "! grep -q 'folderGroup' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && ! grep -q 'a_dir' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && ! grep -q 'foldersLast' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && ! grep -q 'folderPlacement' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "中文与英文分开排序（含 CJK 判定）"  "grep -q 'function is_cjk_name' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q 'return ac ? 1 : -1' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "名称本地化自然排序（Intl.Collator）" "grep -q 'new Intl.Collator(.zh-CN., { numeric: true' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "排序字段规则表含 name/mtime/size 三项" "grep -q '	name: {' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q '	mtime: {' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q '	size: {' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "切换文件夹时重置排序（回到名称升序）"  "grep -q 'if (new_path !== self.__state.path)' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' && grep -q 'self.__state.sort_key = .name.' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "六列网格（类型在名称与大小之间）" "grep -q '6 列：名称 | 类型 | 大小 | 权限 | 所有者/组 | 修改时间' '$CSS'"
chk "数据行去掉左右透明边框以对齐网格" "awk '/\\.fm-view-details \\.fm-item \\{/,/\\}/' '$CSS' | grep -q 'border-left: 0'"
chk "链接图标优先于目录判定"      "grep -q 'if (item.is_link)' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "无 dom.content 调用"         "! grep -q 'dom\\.content' '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
# 上级项「..」只应有一个单元格（.fm-item-main），不得再塞 5 个 '-' 列格
chk "上级项不再塞占位列格"         "! grep -q \"'-', '-', '-', '-', '-'\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"

# Argon 主题会给全局 button/h2 套样式，插件必须显式重置，否则表头错位/标题变卡片
chk "排序按钮重置 Argon 的 button 高度" "awk '/\\.fm-sort-button \\{/,/\\}/' '$CSS' | grep -q 'height: auto'"
chk "页头标题重置 Argon 的 h2 卡片样式"   "awk '/\\.fm-page > h2 \\{/,/\\}/' '$CSS' | grep -q 'box-shadow: none'"
chk "首列左侧留白避让选中竖条"           "grep -q 'padding-left: 10px' '$CSS'"
chk "上级项横跨整行（不折出多余行）"       "grep -q 'grid-column: 1 / -1' '$CSS'"
# 表头滚动时固定：sticky + 父级固定高度让 #fm_content 成为滚动容器
chk "表头 sticky 固定在滚动区顶部"         "awk '/\\.fm-detail-header \\{/,/\\}/' '$CSS' | grep -q 'position: sticky'"
chk "内容区自己成为滚动容器（父级固定高度）" "awk '/\\.fm-page \\{/,/\\}/' '$CSS' | grep -q 'height: calc(100vh'"
# 样式必须走 no-store 拉取后注入，否则浏览器会命中旧缓存 CSS
chk "样式表用 no-store 拉取注入"           "grep -q \"cache: 'no-store'\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"
chk "样式表 URL 带防缓存参数"              "grep -q \"file.css') + '?v='\" '$APP/htdocs/luci-static/resources/view/filemanage/overview.js'"

# 右键菜单：必须套用 .fm-context-menu 样式（不再用内联样式），并在视口内翻转/夹紧
OV="$APP/htdocs/luci-static/resources/view/filemanage/overview.js"
chk "右键菜单套用 .fm-context-menu 类（不再内联样式）" "grep -q \"'class': 'fm-context-menu'\" '$OV' && ! grep -q \"left:' + ev.clientX\" '$OV'"
chk "右键菜单定位先翻转再夹紧到视口内"     "grep -q 'position_context_menu: function (menu, x, y)' '$OV' && grep -q 'left = x - width' '$OV' && grep -q 'top = y - height' '$OV' && grep -q 'Math.max(gap, Math.min(left, vw - width - gap))' '$OV' && grep -q 'Math.max(gap, Math.min(top, vh - height - gap))' '$OV'"
chk "右键菜单分组分隔线与危险项标识"       "grep -q 'fm-context-menu-separator' '$OV' && grep -q 'is-danger' '$OV'"
chk "右键菜单支持 Esc/外部点击/滚动关闭"   "grep -q \"e.key === 'Escape'\" '$OV' && grep -q \"document.addEventListener('mousedown', on_down, true)\" '$OV' && grep -q \"window.addEventListener('scroll', on_scroll, true)\" '$OV'"
chk "菜单项悬停/聚焦/当前项统一淡强调底高亮" "awk '/\\.fm-context-menu button:hover:not\\(:disabled\\),/,/\\}/' '$CSS' | grep -q 'background: var(--fm-accent-soft)' && awk '/\\.fm-context-menu button:hover:not\\(:disabled\\),/,/\\}/' '$CSS' | grep -q 'color: var(--fm-accent-text)'"
chk "菜单项危险项使用危险色"               "awk '/\\.fm-context-menu button\\.is-danger \\{/,/\\}/' '$CSS' | grep -q 'color: var(--fm-danger)'"
chk "菜单宽度/高度受视口约束并允许滚动"    "awk '/\\.fm-context-menu \\{/,/\\}/' '$CSS' | grep -q 'max-width: calc(100vw - 16px)' && awk '/\\.fm-context-menu \\{/,/\\}/' '$CSS' | grep -q 'max-height: calc(100vh - 16px)' && awk '/\\.fm-context-menu \\{/,/\\}/' '$CSS' | grep -q 'overflow-y: auto'"

# ---- 2027-01-02 r36：属性权限去重、权限修改复选框、打开文件按类型区分 ----
PO="$APP/po/zh_Hans/file.po"
chk "属性弹窗权限只显示一次（不再拼 item.mode 重复数字）" "grep -q \"\\\\[ _('Permissions'), format_mode(item) \\\\],\" '$OV' && ! grep -q \"format_mode(item) + ' (' + (item.mode\" '$OV'"
chk "权限修改使用复选框矩阵（读/写/执行 × 所有者/组/其他）" "grep -q \"'fm-perm-table'\" '$OV' && grep -q 'fm-perm-check' '$OV' && grep -q \"checkbox('owner-r'\" '$OV' && grep -q \"checkbox('other-x'\" '$OV'"
chk "权限修改含 SUID/SGID/Sticky 特殊位"    "grep -q \"checkbox('special-setuid'\" '$OV' && grep -q \"checkbox('special-setgid'\" '$OV' && grep -q \"checkbox('special-sticky'\" '$OV'"
chk "权限修改实时预览 ls 风格权限串"        "grep -q \"'id': 'fm_perm_preview'\" '$OV' && grep -q 'preview_mode' '$OV'"
chk "符号链接权限对话框禁用保存并说明"      "grep -q 'var is_link = !!item.is_link;' '$OV' && grep -q 'Cannot change permissions of a symbolic link' '$OV'"
chk "权限矩阵有对应 CSS（表格/复选框/预览）" "grep -q '\\.fm-perm-table' '$CSS' && grep -q '\\.fm-perm-check' '$CSS' && grep -q '\\.fm-perm-preview' '$CSS'"
chk "打开分派：虚拟文件走只读 open_text"    "grep -q 'if (item.virtual) {' '$OV' && grep -q 'self.open_text(item);' '$OV'"
chk "打开分派：apk 走安装确认、ipk 走不支持提示、断链提示" "grep -q \"item.preview === 'package'\" '$OV' && grep -q 'self.open_package_install(item);' '$OV' && grep -q 'Only APK packages can be installed here.' '$OV' && grep -q 'item.is_link && item.link_broken' '$OV'"
chk "打开分派：二进制预览含下载按钮与截断提示" "grep -q 'Showing first %s of %s' '$OV' && grep -q \"_('Download')\" '$OV' && grep -q 'self.do_download(item)' '$OV'"
chk "文本查看：虚拟/截断只读，不提供保存"    "grep -q 'var readonly = !!data.truncated || !!data.virtual || !!item.virtual;' '$OV' && grep -q 'if (!readonly) {' '$OV'"
chk "后端二进制预览上限 4KB（避免 128KB 慢请求）" "grep -q 'const MAX_BINARY_CHUNK = 4 \\* 1024;' '$UC'"
chk "后端 read_text 虚拟文件用 timeout 子进程读" "grep -q 'timeout 2 head -c ' '$UC' && grep -q \"fp.read('line')\" '$UC' && grep -q 'popen(' '$UC'"
chk "后端 read_binary/read_chunk 拦截虚拟路径" "awk '/^\\tread_binary: \\{/,/^\\t\\},/' '$UC' | grep -q 'is_virtual_path(path)' && awk '/^\\tread_chunk: \\{/,/^\\t\\},/' '$UC' | grep -q 'is_virtual_path(path)'"
chk "后端不再用 Math.min（ucode 无 Math 对象）" "! grep -q 'Math\\.min' '$UC'"
chk "新增文案已补中文翻译"                  "grep -q 'msgid \"Read-only\"' '$PO' && grep -q 'msgid \"Showing first %s of %s\"' '$PO' && grep -q 'msgid \"Package installation is not available in this view yet.\"' '$PO' && grep -q 'msgid \"Read permission\"' '$PO'"

# ---- 2027-01-02 r37：文本查看自动换行开关 ----
chk "文本弹窗有自动换行复选框（默认开启）"  "grep -q \"'id': 'fm_text_wrap'\" '$OV' && grep -q \"wrap_box.checked = stored_wrap !== '0';\" '$OV' && grep -q 'apply_wrap()' '$OV'"
chk "关闭换行用 wrap=off 且 white-space:pre 可横向滚动" "grep -q \"area.setAttribute('wrap', 'off')\" '$OV' && grep -q \"area.style.whiteSpace = 'pre'\" '$OV' && grep -q \"area.style.overflowX = 'auto'\" '$OV'"
chk "开启换行恢复 wrap=soft 软换行"          "grep -q \"area.setAttribute('wrap', 'soft')\" '$OV' && grep -q \"area.style.whiteSpace = 'pre-wrap'\" '$OV' && grep -q \"pre.style.whiteSpace = 'pre-wrap'\" '$OV'"
chk "换行选择记在 localStorage"             "grep -q \"localStorage.setItem('fm_text_wrap'\" '$OV' && grep -q \"localStorage.getItem('fm_text_wrap')\" '$OV'"
chk "换行开关有中文译文 Wrap lines→自动换行" "grep -q 'msgid \"Wrap lines\"' '$PO' && grep -q 'msgstr \"自动换行\"' '$PO'"
chk "文本弹窗底部操作栏样式存在"            "grep -q '\\.fm-text-actions' '$CSS' && grep -q '\\.fm-text-wrap-toggle' '$CSS' && grep -q '\\.fm-text-wrap-check' '$CSS'"

# ---- 2027-01-02 r38：文本查看语法着色与 JSON 美化 ----
chk "存在 highlight_text 与 format_json_text"  "grep -q 'function highlight_text(text, ext)' '$OV' && grep -q 'function format_json_text(text)' '$OV'"
chk "着色层 pre 与透明 textarea 叠加（fm-code-editor）" "grep -q \"'id': 'fm_text_highlight'\" '$OV' && grep -q \"'class': 'fm-code-highlight'\" '$OV' && grep -q \"'class': 'fm-code-input'\" '$OV' && grep -q \"'class': 'fm-code-editor'\" '$OV'"
chk "着色层滚动同步与宽度对齐"              "grep -q 'pre.scrollTop = area.scrollTop' '$OV' && grep -q 'pre.style.width = w' '$OV' && grep -q 'function fit()' '$OV'"
chk "JSON 合法时格式化 2 空格缩进"          "grep -q 'JSON.parse(source);' '$OV' && grep -q \"ext === 'json'\" '$OV' && grep -q 'JSON formatted' '$OV' && grep -q \"s += '  ';\" '$OV'"
chk "着色器转义 HTML 防注入"                "grep -q 'function hl_escape(s)' '$OV' && grep -q \"replace(/</g, '&lt;')\" '$OV' && grep -q \"replace(/>/g, '&gt;')\" '$OV'"
chk "着色样式：注释/字符串/键/数字"          "grep -q '\\.fm-hl-comment' '$CSS' && grep -q '\\.fm-hl-string' '$CSS' && grep -q '\\.fm-hl-key' '$CSS' && grep -q '\\.fm-hl-number' '$CSS'"
chk "编辑器字体行高 tab-size 一致"          "awk '/\\.fm-code-highlight,/,/\\}/' '$CSS' | grep -q 'tab-size: 4' && awk '/\\.fm-code-highlight,/,/\\}/' '$CSS' | grep -q 'white-space: pre-wrap' && awk '/\\.fm-code-highlight,/,/\\}/' '$CSS' | grep -q 'line-height: 1.55'"
chk "高亮层不显示滚动条（overflow hidden）"  "awk '/\\.fm-code-highlight \\{/,/\\}/' '$CSS' | grep -q 'overflow: hidden' && awk '/\\.fm-code-input \\{/,/\\}/' '$CSS' | grep -q 'overflow: auto'"
chk "JSON formatted 有中文译文"            "grep -q 'msgid \"JSON formatted\"' '$PO' && grep -q 'msgstr \"已格式化\"' '$PO'"

# ---- 2027-01-02 r39：高亮多格式增强 + apk 手动安装 ----
chk "高亮语言定义表 HL_LANGS / HL_EXT_LANG 存在" "grep -q 'var HL_LANGS = {' '$OV' && grep -q 'var HL_EXT_LANG = {' '$OV' && grep -q 'function hl_lang_of' '$OV'"
chk "支持 shell 关键字与变量着色"           "grep -q 'shell: {' '$OV' && grep -q 'vars: true' '$OV' && grep -q \"push('var', vm\\[0\\])\" '$OV'"
chk "支持 conf/yaml/css 键与 UCI option/list" "grep -q 'kv: true' '$OV' && grep -q 'hl_css_key_prefix' '$OV' && grep -q 'option|list' '$OV'"
chk "支持 HTML/XML 标签与属性着色"          "grep -q 'tags: true' '$OV' && grep -q \"push('tag', tm\\[0\\])\" '$OV' && grep -q \"push(is_attr ? 'attr' : 'string'\" '$OV'"
chk "支持关键字/布尔着色（js/python/sql/c/lua）" "grep -q \"push('keyword', word)\" '$OV' && grep -q \"push('bool', word)\" '$OV' && grep -q 'ci: true' '$OV'"
chk "新增 token 样式 keyword/bool/tag/attr/var" "grep -q '\\.fm-hl-keyword' '$CSS' && grep -q '\\.fm-hl-bool' '$CSS' && grep -q '\\.fm-hl-tag' '$CSS' && grep -q '\\.fm-hl-attr' '$CSS' && grep -q '\\.fm-hl-var' '$CSS'"
chk "后端新增 package_install_start（校验 .apk 常规文件 + 后台 apk add）" "grep -q 'package_install_start: {' '$UC' && grep -q 'apk\$/i' '$UC' && grep -q 'add --allow-untrusted' '$UC'"
chk "后端新增 package_install_status（task_id 校验 + 日志/退出码）" "grep -q 'package_install_status: {' '$UC' && grep -q 'Package install task not found' '$UC' && grep -q 'function pkg_finalize_state' '$UC'"
chk "后端安装任务状态/日志/退出码落盘 /tmp"    "grep -q \"const PKG_STATE_FILE = '/tmp/fm_pkg_state.json'\" '$UC' && grep -q \"const PKG_LOG_FILE = '/tmp/fm_pkg_install.log'\" '$UC' && grep -q \"const PKG_EXIT_FILE = '/tmp/fm_pkg_exit'\" '$UC'"
chk "后端拒绝虚拟路径与符号链接安装"        "awk '/package_install_start: \\{/,/^\\t\\},/' '$UC' | grep -q 'is_virtual_path(path)' && awk '/package_install_start: \\{/,/^\\t\\},/' '$UC' | grep -q \"lst.type != 'file'\""
chk "后端并发保护（已有任务运行中拒绝）"    "grep -q \"Another package installation is already running\" '$UC' && grep -q \"cur.state == 'running'\" '$UC'"
chk "前端声明 package_install_start/status RPC" "grep -q \"method: 'package_install_start'\" '$OV' && grep -q \"method: 'package_install_status'\" '$OV' && grep -q 'callPackageInstallStart' '$OV' && grep -q 'callPackageInstallStatus' '$OV'"
chk "前端 apk 确认弹窗 + 进度/日志轮询对话框" "grep -q 'open_package_install: function' '$OV' && grep -q 'show_package_install_progress: function' '$OV' && grep -q 'fm-pkg-log' '$OV' && grep -q 'timer = setTimeout(poll, 1000)' '$OV'"
chk "右键菜单对 .apk 提供安装软件包入口"    "grep -q \"_('Install package')\" '$OV' && grep -q 'groups\\[0\\].push' '$OV'"
chk "安装对话框样式存在"                   "grep -q '\\.fm-pkg-status' '$CSS' && grep -q '\\.fm-pkg-log' '$CSS' && grep -q '\\.fm-pkg-table' '$CSS'"
chk "apk 安装相关中文译文齐全"             "grep -q 'msgid \"Only APK packages can be installed here.\"' '$PO' && grep -q 'msgid \"Install package\"' '$PO' && grep -q 'msgid \"Installing package\"' '$PO'"

# ---- 2027-01-02 r40：改名 FileManage、移动端图标闪烁修复、代码审查修复 ----
chk "插件显示名恢复「文件管理」（menu.d title / 页头 po 译文 / acl / 包标题）" "grep -q '\"title\": \"文件管理\"' '$APP/root/usr/share/luci/menu.d/luci-app-FileManage.json' && grep -q \"_('FileManage')\" '$OV' && grep -q 'msgid \"FileManage\"' '$PO' && grep -q 'msgstr \"文件管理\"' '$PO' && grep -q 'Grant access to File management (文件管理)' '$APP/root/usr/share/rpcd/acl.d/luci-app-FileManage.json' && grep -q '^LUCI_TITLE:=文件管理' '$APP/Makefile' && ! grep -q '\"title\": \"FileManage\"' '$APP/root/usr/share/luci/menu.d/luci-app-FileManage.json'"
chk "包名统一为 luci-app-FileManage（Makefile/sdk-package/Build.sh/Device.yaml/menu/ACL），路由 admin/system/filemanage" "grep -q '^PKG_NAME:=luci-app-FileManage' '$APP/Makefile' && grep -q '^PKG_NAME:=luci-app-FileManage' '$APP/tests/sdk-package.mk' && grep -q 'install_local_luci_app luci-app-FileManage' '$APP/../Devices/Cudy TR3000/Build.sh' && grep -q '^  - luci-app-FileManage' '$APP/../Devices/Cudy TR3000/Device.yaml' && grep -q '\"admin/system/filemanage\"' '$APP/root/usr/share/luci/menu.d/luci-app-FileManage.json' && grep -q '\"path\": \"filemanage/overview\"' '$APP/root/usr/share/luci/menu.d/luci-app-FileManage.json' && grep -q '\"acl\": \\[ \"luci-app-FileManage\" \\]' '$APP/root/usr/share/luci/menu.d/luci-app-FileManage.json' && grep -q '\"luci-app-FileManage\": {' '$APP/root/usr/share/rpcd/acl.d/luci-app-FileManage.json'"
chk "旧名 File management 已从菜单/页头/po 清除" "! grep -q 'File management' '$APP/root/usr/share/luci/menu.d/luci-app-FileManage.json' && ! grep -q \"_('File management')\" '$OV' && ! grep -q 'msgid \"File management\"' '$PO'"
chk "内联 SVG 图标显式 width/height 与内联尺寸（防 CSS 未到时巨大图标）" "grep -q \"svg.setAttribute('width', String(size));\" '$OV' && grep -q \"svg.setAttribute('height', String(size));\" '$OV' && grep -q \"make_icon('folder_dir', 24, 'fm-item-icon', 'width:24px;height:24px;flex:0 0 auto')\" '$OV' && grep -q \"make_icon(icon_name_for(item), 24, 'fm-item-icon', 'width:24px;height:24px;flex:0 0 auto')\" '$OV'"
chk "样式表注入前先写关键内联样式（图标固定尺寸），load() 等样式就绪再渲染" "grep -q \"style.textContent =\" '$OV' && grep -q \"'.fm-item-icon{width:24px;height:24px;flex:0 0 auto}'\" '$OV' && grep -q 'var css_ready = self.ensure_stylesheet();' '$OV' && grep -q 'return css_ready;' '$OV' && grep -q 'return this.__stylesheet_promise;' '$OV'"
chk "样式表 fallback link 也带防缓存参数"  "grep -q \"link.href = L.resource('filemanage/file.css') + '?v=' + Date.now()\" '$OV'"
chk "open_text 关闭后清理 ResizeObserver 与 resize 监听" "grep -q 'function cleanup()' '$OV' && grep -q 'ro.disconnect()' '$OV' && grep -q \"window.removeEventListener('resize', reflow)\" '$OV' && grep -q 'MutationObserver' '$OV'"
chk "下载读到 0 字节但还有剩余时报错不静默截断" "grep -q 'data.bytes <= 0 && next < data.size' '$OV'"
chk "后端 task_id 唯一（时间戳-序号）"    "grep -q \"sprintf('%d-%d', started, pkg_seq)\" '$UC' && grep -q 'pkg_seq++' '$UC'"
chk "后端用 pgrep 检测残留 running 任务（实际调用行用方括号模式避免自匹配）"   "awk '/let rc_probe = system/' '$UC' | grep -qF \"[a]pk add\" && grep -q 'Install task ended unexpectedly' '$UC'"
chk "space_info 单次 popen 读两行（df 只调用一次）" "grep -q 'let first = fp.read(.line.)' '$UC' && grep -q 'let second = fp.read(.line.)' '$UC' && [ \"\$(grep -c 'df -Pk' '$UC')\" -eq 1 ]"

# ---- 2027-01-02 r41：第二轮代码审查修复 ----
chk "open_text 清理同时观察 body modal-overlay-active 类（LuCI hideModal 不移除 DOM）" "grep -q 'modal-overlay-active' '$OV' && grep -q 'function hide_modal()' '$OV' && grep -q 'attributeFilter: \\[ .class. \\]' '$OV'"
chk "文本弹窗关闭/保存按钮走 hide_modal（确保清理）" "grep -q \"'click': hide_modal\" '$OV' && grep -q 'hide_modal();' '$OV'"
chk "进度对话框轮询在弹窗关闭时停止（MutationObserver）" "grep -q 'progress_observer' '$OV' && grep -q 'progress_observer.disconnect()' '$OV'"
chk "空目录在任意目录都显示提示（不再只限根目录）" "grep -q 'if (!items.length)' '$OV' && ! grep -q \"if (!items.length && state.path === '/')\" '$OV'"
chk "copy_tree 普通文件分块复制（64KB，避免整文件读入内存）" "grep -q 'fp.read(65536)' '$UC' && grep -q \"out = open(dst, 'w')\" '$UC' && ! grep -q 'data = readfile(src)' '$UC'"
chk "archive 拒绝覆盖已存在目标"            "awk '/^\\tarchive: \\{/,/^\\t\\},/' '$UC' | grep -q 'Target already exists'"
chk "pkg_finalize_state 启动 5 秒宽限期（避免 pgrep 尚未看到进程时误判失败）" "grep -q 'age > 5' '$UC' && grep -q 'let age = started > 0 ? time() - started : 0;' '$UC'"

# ---- 2027-01-02 r42：第三轮代码审查修复 ----
chk "后端消息统一经 backend_message() 翻译（不再直接显示英文 res.message）" "grep -q 'function backend_message(res, fallback)' '$OV' && [ \"\$(grep -c 'backend_message(' '$OV')\" -ge 16 ] && ! grep -qE '\\((res|r) && (res|r)\\.message\\) \\|\\| _\\(' '$OV'"
chk "安装进度初始状态消息也经翻译"          "grep -q 'backend_message(initial, _(.Installing package.))' '$OV'"
chk "新增 6 条后端消息中文译文齐全（含 Name too long 等）" "grep -q 'msgid \"Name too long\"' '$PO' && grep -q 'msgid \"Name is required\"' '$PO' && grep -q 'msgid \"Invalid name\"' '$PO' && grep -q 'msgid \"Path is not a directory\"' '$PO' && grep -q 'msgid \"Read directory failed\"' '$PO' && grep -q 'msgid \"Only virtual filesystems are read-only\"' '$PO'"
chk "po 末尾有结尾空行（po2lmo 才能编入最后一条）" "tail -c 2 '$PO' | od -An -c | grep -q '\\\\n  \\\\n'"
chk "右键菜单重复打开先调用旧 close（监听器不泄漏）" "grep -q 'this.__state.ctx_close' '$OV' && grep -q 'this.__state.ctx_close = close;' '$OV'"
chk "上传链路有 catch 保护（读文件异常也提示并刷新）" "grep -q 'chain.then(function () {' '$OV' && grep -q '}).catch(function (e) {' '$OV' && grep -q '读文件或写入中途抛异常' '$OV'"

# ---- 2027-01-02 r43：第四轮代码审查修复 ----
chk ".fm-text-actions 只有一处顶层定义且 justify-content: space-between（旧遗留规则不再覆盖）" "[ \"\$(grep -c '^\\.fm-text-actions {' '$CSS')\" -eq 1 ] && awk '/^\\.fm-text-actions \\{/,/\\}/' '$CSS' | grep -q 'justify-content: space-between'"
chk "旧模板遗留的 .fm-text-actions .fm-dialog-action 规则已删除" "! grep -q '\\.fm-text-actions \\.fm-dialog-action' '$CSS'"
chk "CSS 花括号平衡（删除规则后不破坏语法）" "[ \"\$(tr -cd '{' < '$CSS' | wc -c)\" -eq \"\$(tr -cd '}' < '$CSS' | wc -c)\" ]"
chk "open_item 注释与 apk 安装行为一致（不再写提示不提供安装）" "! grep -q '软件包 → 提示不提供安装' '$OV' && grep -q 'apk 走安装确认' '$OV'"

# ---- 2027-01-02 r44：第五轮代码审查修复 ----
chk "虚拟文件 read_text 未知大小按 64KB 上限并多读 1 字节判断截断" "grep -q 'limit = 65536;' '$UC' && grep -q '(limit + 1)' '$UC' && grep -q 'let truncated = length(raw) > limit;' '$UC'"
chk "虚拟文件 read_text 截断后裁到 limit 并如实返回 truncated" "grep -q 'if (length(raw) > limit)' '$UC' && grep -q 'raw = substr(raw, 0, limit);' '$UC' && ! grep -q 'truncated: false,' '$UC'"
chk "虚拟二进制文件走专门提示而非误报只读（前端）" "grep -q 'Binary preview is not available for virtual files' '$OV' && grep -q 'if (data.virtual || item.virtual)' '$OV'"
chk "虚拟二进制提示有中文译文" "grep -q 'msgid \"Binary preview is not available for virtual files\"' '$PO' && grep -q 'msgstr \"虚拟文件不支持二进制预览\"' '$PO'"
chk "权限弹窗预览保留符号链接类型位（is_link 传入 format_mode）" "grep -q 'special: item.special, is_link: item.is_link' '$OV'"
chk "保存文本成功后刷新列表（大小/修改时间不残留旧值）" "grep -A12 'callSaveText(item.path, area.value).then' '$OV' | grep -q 'self.refresh(self.__state.path);'"
chk "各操作 RPC 链有 catch（读/保存/打开/新建/改名/权限/复制移动/压缩/解压/删除/下载）" "[ \"\$(grep -c '}).catch(function (e) {' '$OV')\" -ge 15 ] && grep -q 'return step(0).catch(function (e) {' '$OV' && grep -q '|| _(.Download failed.)' '$OV'"

# ---- 2027-01-02 r45：第六轮代码审查修复 ----
chk "JSON 格式化改为文本级重排（不再 JSON.stringify(parsed) 改写数字/丢重复键）" "grep -q 'JSON.parse(source);' '$OV' && ! grep -q 'JSON.stringify(parsed, null, 2)' '$OV' && grep -q 'JSON 美化：先 JSON.parse 校验合法性' '$OV'"
chk "JSON 格式化仍先校验合法性（非法/JSONC 返回 null）" "awk '/function format_json_text/,/^}/' '$OV' | grep -q 'JSON.parse(source);' && awk '/function format_json_text/,/^}/' '$OV' | grep -q 'return null;'"
chk "残留 running 检测的 pgrep 模式不自匹配（方括号写法）" "awk '/let rc_probe = system/' '$UC' | grep -qF \"[a]pk add\" && ! awk '/let rc_probe = system/' '$UC' | grep -qF \"apk add\" && grep -q 'Install task ended unexpectedly' '$UC'"
chk "copy_move 自包含检查按真实落点（符号链接父目录不能绕过）" "awk '/^\\tcopy_move: \\{/,/^\\t\\},/' '$UC' | grep -q 'let src_real = resolved_path(src);' && awk '/^\\tcopy_move: \\{/,/^\\t\\},/' '$UC' | grep -q 'let dst_real = resolved_path(dst);' && awk '/^\\tcopy_move: \\{/,/^\\t\\},/' '$UC' | grep -q 'is_child_path(dst_real, src_real)'"
chk "archive 目标写入源目录检查按真实落点（符号链接父目录不能绕过）" "awk '/^\\tarchive: \\{/,/^\\t\\},/' '$UC' | grep -q 'let dest_real = resolved_path(dest);' && awk '/^\\tarchive: \\{/,/^\\t\\},/' '$UC' | grep -q 'is_child_path(dest_real, src_real)'"
chk "save_text 恢复原属主/属组（先 chown 后 chmod，root 属主不 chown，失败不阻断）" "awk '/^\\tsave_text: \\{/,/^\\t\\},/' '$UC' | grep -q 'let need_chown = old_uid != null && old_gid != null && (old_uid != 0 || old_gid != 0);' && awk '/^\\tsave_text: \\{/,/^\\t\\},/' '$UC' | grep -q 'try { chown(tmp, old_uid, old_gid); } catch (e) {}' && awk '/^\\tsave_text: \\{/,/^\\t\\},/' '$UC' | awk '/chown\\(tmp, old_uid, old_gid\\)/{c=NR} /chmod\\(tmp, mode\\)/{m=NR} END{exit !(c>0 && m>0 && c<m)}' && grep -q 'chmod, chown, access' '$UC'"
chk "虚拟文件 read_text 不再有 20000 行上限（只按字节上限判断截断）" "! grep -q 'guard >= 20000' '$UC' && ! grep -q 'let guarded' '$UC' && ! grep -q 'guarded ||' '$UC'"

# ---- 2027-01-02 r46：第七轮代码审查修复 ----
chk "save_text 先 chown 后 chmod（避免 chown 清掉 setuid/setgid 位）" "awk '/^\\tsave_text: \\{/,/^\\t\\},/' '$UC' | awk '/chown\\(tmp, old_uid, old_gid\\)/{c=NR} /chmod\\(tmp, mode\\)/{m=NR} END{exit !(c>0 && m>0 && c<m)}'"
chk "save_text 仅在原属主/属组非 root 时才 chown（root 文件不做无谓 chown）" "awk '/^\\tsave_text: \\{/,/^\\t\\},/' '$UC' | grep -q 'let need_chown = old_uid != null && old_gid != null && (old_uid != 0 || old_gid != 0);' && awk '/^\\tsave_text: \\{/,/^\\t\\},/' '$UC' | grep -q 'if (need_chown) {'"
chk "save_text chown 失败不阻断保存（try/catch 忽略）" "awk '/^\\tsave_text: \\{/,/^\\t\\},/' '$UC' | grep -q 'try { chown(tmp, old_uid, old_gid); } catch (e) {}'"
chk "extract 有成员列表函数（tar -tzf / unzip -Z1）" "grep -q 'function list_archive_members(path)' '$UC' && grep -q \"tar -tzf \" '$UC' && grep -q \"unzip -Z1 \" '$UC'"
chk "extract 解压前预检同名冲突并拒绝覆盖（Target already exists）" "grep -q 'function archive_member_rel(name)' '$UC' && awk '/^\\textract: \\{/,/^\\t\\},/' '$UC' | grep -q 'let members = list_archive_members(path);' && awk '/^\\textract: \\{/,/^\\t\\},/' '$UC' | grep -q \"return fail('Target already exists');\""
chk "extract 逐级组件检查：已存在符号链接/非目录中间组件一律拒绝（防写到目标目录外）" "grep -qF \"if (ex.type == 'link') {\" '$UC' && grep -qF \"if (ex.type != 'directory') {\" '$UC' && grep -qF \"let parts = split(rel, '/')\" '$UC' && grep -qF 'cur = join_path(cur, parts[idx]);' '$UC'"
chk "extract 目录条目与已存在真实目录允许合并（symlink 不算目录）" "awk '/^\\textract: \\{/,/^\\t\\},/' '$UC' | grep -q \"if (ex.type == 'directory' && is_dir_member)\" && awk '/^\\textract: \\{/,/^\\t\\},/' '$UC' | grep -q \"if (ex.type == 'link') {\""

# ---- 2027-01-02 r47：第八轮代码审查修复 ----
chk "上传前先列目标目录并检查同名冲突" "awk '/^\\tdo_upload: function \\(target_dir\\)/,/^\\t\\},/' '$OV' | grep -q 'callList(target_dir).then(function (res) {' && awk '/^\\tdo_upload: function \\(target_dir\\)/,/^\\t\\},/' '$OV' | grep -q 'var conflicts = \\[\\];'"
chk "上传同名普通文件弹确认框（旧版 Replace 文案），按钮 Cancel/Replace" "awk '/^\\tdo_upload: function \\(target_dir\\)/,/^\\t\\},/' '$OV' | grep -q 'The following files already exist. Replace them with the uploaded files?' && awk '/^\\tdo_upload: function \\(target_dir\\)/,/^\\t\\},/' '$OV' | grep -q \"_('Replace')\" && grep -q 'msgid \"Replace\"' '$PO' && grep -q 'msgid \"The following files already exist. Replace them with the uploaded files?\"' '$PO'"
chk "上传同名目录/符号链接/特殊文件被拒绝并提示" "awk '/^\\tdo_upload: function \\(target_dir\\)/,/^\\t\\},/' '$OV' | grep -q \"if (it.type === 'directory' || it.is_link || it.special)\" && awk '/^\\tdo_upload: function \\(target_dir\\)/,/^\\t\\},/' '$OV' | grep -q \"_('A directory or special file already uses this name')\" && grep -q 'msgid \"A directory or special file already uses this name\"' '$PO'"
chk "extract 成员相对路径解析处理 ../ 与绝对路径" "grep -q 'function archive_member_rel(name)' '$UC' && grep -q \"if (seg == '..')\" '$UC' && grep -q \"return join('/', stack);\" '$UC'"

# ---- 排序引擎单元测试（Node 直接执行 overview.js 的排序段，不依赖浏览器）----
if command -v node >/dev/null 2>&1; then
  SORT_LOG=/tmp/fm-sort-engine-test.log
  if node "$HERE/sort-engine.test.js" "$APP/htdocs/luci-static/resources/view/filemanage/overview.js" >"$SORT_LOG" 2>&1; then
    while IFS= read -r line; do
      case "$line" in
        "PASS "*) ok "排序引擎 ${line#PASS }" ;;
      esac
    done < "$SORT_LOG"
    grep -q '排序引擎单元测试：PASS=' "$SORT_LOG" || bad "排序引擎单元测试未产出汇总"
  else
    while IFS= read -r line; do
      case "$line" in
        "PASS "*) ok "排序引擎 ${line#PASS }" ;;
        "FAIL "*) bad "排序引擎 ${line#FAIL }" ;;
      esac
    done < "$SORT_LOG"
    tail -n 3 "$SORT_LOG"
    bad "排序引擎单元测试执行失败"
  fi
  rm -f "$SORT_LOG"
else
  echo "SKIP 排序引擎单元测试（本机没有 node）"
fi

# ---- 高亮 / JSON 格式化单元测试（Node 直接执行 overview.js 的高亮段）----
if command -v node >/dev/null 2>&1; then
  HL_LOG=/tmp/fm-highlight-test.log
  if node "$HERE/highlight.test.js" "$APP/htdocs/luci-static/resources/view/filemanage/overview.js" >"$HL_LOG" 2>&1; then
    while IFS= read -r line; do
      case "$line" in
        "PASS "*) ok "高亮 ${line#PASS }" ;;
      esac
    done < "$HL_LOG"
    grep -q '高亮单元测试：PASS=' "$HL_LOG" || bad "高亮单元测试未产出汇总"
  else
    while IFS= read -r line; do
      case "$line" in
        "PASS "*) ok "高亮 ${line#PASS }" ;;
        "FAIL "*) bad "高亮 ${line#FAIL }" ;;
      esac
    done < "$HL_LOG"
    tail -n 3 "$HL_LOG"
    bad "高亮单元测试执行失败"
  fi
  rm -f "$HL_LOG"
else
  echo "SKIP 高亮单元测试（本机没有 node）"
fi
echo "== [5/5] 图标与翻译 =="
ICON_DIR="$APP/htdocs/luci-static/resources/filemanage/icons"
chk "图标目录存在"     "[ -d '$ICON_DIR' ]"
chk "全部图标为纯色（无 fill=\"#）" "! grep -l 'fill=\"#' '$ICON_DIR'/*.svg 2>/dev/null | grep -q ."
chk "四种链接/目录图标齐全" "[ -f '$ICON_DIR/folder_dir.svg' ] && [ -f '$ICON_DIR/folder_link.svg' ] && [ -f '$ICON_DIR/link.svg' ] && [ -f '$ICON_DIR/link_broken.svg' ]"
chk "图标用 currentColor"      "grep -lq 'currentColor' '$ICON_DIR'/folder_dir.svg '$ICON_DIR'/link.svg '$ICON_DIR'/link_broken.svg"
chk "po 含 File owner 译文"    "grep -q 'msgid \"File owner\"' '$APP/po/zh_Hans/file.po'"
chk "po 含 Broken link 译文"   "grep -q 'msgid \"Broken link\"' '$APP/po/zh_Hans/file.po'"
if [ -x /root/tplbuild/po2lmo/po2lmo ]; then
  tr -d '\r' < "$APP/po/zh_Hans/file.po" > /tmp/fm-verify.po
  /root/tplbuild/po2lmo/po2lmo /tmp/fm-verify.po /tmp/fm-verify.lmo >/dev/null 2>&1
  if cmp -s /tmp/fm-verify.lmo "$APP/root/usr/lib/lua/luci/i18n/file_bundled.zh-cn.lmo"; then
    ok "po 与内置 lmo 一致"
  else
    bad "po 与内置 lmo 一致（需要 po2lmo 重编）"
  fi
  rm -f /tmp/fm-verify.po /tmp/fm-verify.lmo
else
  echo "SKIP po2lmo 比对（需要 /root/tplbuild/po2lmo/po2lmo）"
fi


# ---- 2027-01-02 r48：脚本执行 + 文本编辑光标/缩放 ----
chk "后端新增 execute_script（22 个方法）" "grep -qE '^[[:space:]]execute_script: \\{' '$UC' && grep -q 'const SCRIPT_TIMEOUT = 15;' '$UC' && grep -q 'const SCRIPT_OUTPUT_LIMIT = 64 \\* 1024;' '$UC'"
chk "execute_script 只执行常规文件并拒绝虚拟/符号链接路径" "awk '/^\\texecute_script: \\{/,/^\\t\\},/' '$UC' | grep -q 'is_virtual_path(path) || is_virtual_entry(path)' && awk '/^\\texecute_script: \\{/,/^\\t\\},/' '$UC' | grep -q \"st.type != 'file'\""
chk "execute_script 支持 shebang 与脚本扩展名（拒绝非脚本）" "grep -q 'function script_run_command(path, ext)' '$UC' && grep -q \"substr(first, 0, 2) == '#!'\" '$UC' && grep -q \"return { error: 'Unsupported script type' };\" '$UC' && grep -q \"return { error: 'Script interpreter not found' };\" '$UC'"
chk "execute_script 用 timeout 15 秒并合并 stderr、输出上限 64KB" "grep -q \"timeout ' + SCRIPT_TIMEOUT\" '$UC' && awk '/^\\texecute_script: \\{/,/^\\t\\},/' '$UC' | grep -q '2>&1' && grep -q 'SCRIPT_OUTPUT_LIMIT' '$UC'"
chk "execute_script 返回 exit_code/timeout/truncated" "awk '/^\\texecute_script: \\{/,/^\\t\\},/' '$UC' | grep -q 'timeout: code == 124' && awk '/^\\texecute_script: \\{/,/^\\t\\},/' '$UC' | grep -q 'exit_code: code' && awk '/^\\texecute_script: \\{/,/^\\t\\},/' '$UC' | grep -q 'truncated,'"
chk "前端声明 execute_script RPC 与执行/结果对话框" "grep -q \"method: 'execute_script'\" '$OV' && grep -q 'open_execute_script: function' '$OV' && grep -q 'do_execute_script: function' '$OV' && grep -q 'show_execute_result: function' '$OV'"
chk "右键菜单对脚本提供执行入口（apk/脚本/压缩包互不遮挡）" "grep -q 'function is_script_file(item)' '$OV' && grep -q \"_('Execute script')\" '$OV' && grep -q 'if (is_script_file(item))' '$OV' && grep -q 'groups\\[0\\].push' '$OV'"
chk "脚本执行相关中文译文齐全" "grep -q 'msgid \"Execute script\"' '$PO' && grep -q 'msgstr \"执行脚本\"' '$PO' && grep -q 'msgid \"Script interpreter not found\"' '$PO' && grep -q 'msgid \"Script timed out after 15 seconds\"' '$PO' && grep -q 'msgid \"Unsupported script type\"' '$PO' && grep -q 'msgid \"Script finished\"' '$PO'"
chk "文本弹窗内补 Argon token（.modal 与 .fm-dialog 共享），光标 caret-color 有值" "grep -q '^\\.fm-dialog,$' '$CSS' && grep -q '^\\.modal {' '$CSS' && awk '/^\\.fm-dialog,/,/^}/' '$CSS' | grep -q -- '--fm-text: var(--text-strong' && awk '/^\\.fm-dialog,/,/^}/' '$CSS' | grep -q -- '--fm-accent: var(--accent-fill'"
chk "文本编辑器打开后聚焦并设置光标（focus + setSelectionRange）" "grep -q 'area.focus();' '$OV' && grep -q 'area.setSelectionRange(0, 0);' '$OV'"
chk "编辑框不再提供拖拽/滚轮缩放（无把手、无 Ctrl+滚轮、无档位）" "! grep -q 'add_resize_handle' '$OV' && ! grep -q 'on_editor_wheel' '$OV' && ! grep -q 'Math.exp(-dy' '$OV' && ! grep -q 'fm-resize-handle' '$OV' && ! grep -q 'ZOOM_LEVELS' '$OV' && ! grep -q 'fm-text-zoom-btn' '$OV'"
chk "编辑窗尺寸不持久化，无双击/标题栏放大逻辑，关闭恢复共享 .modal/编辑区样式" "! grep -q \"localStorage.getItem('fm_text_w')\" '$OV' && ! grep -q \"localStorage.getItem('fm_text_h')\" '$OV' && ! grep -q 'on_title_dblclick' '$OV' && ! grep -q 'apply_expanded' '$OV' && ! grep -q 'fm-text-title' '$OV' && ! grep -q 'Double-click title' '$OV' && grep -q \"modal_el.style.width = ''\" '$OV' && grep -q \"modal_el.style.height = ''\" '$OV' && grep -q \"modal_el.style.maxWidth = ''\" '$OV' && grep -q \"modal_el.style.maxHeight = ''\" '$OV' && grep -q \"modal_el.style.margin = ''\" '$OV' && grep -q \"editor.style.height = ''\" '$OV'"
chk "底部工具组只剩自动换行（无缩放提示/按钮），无标题栏手型光标样式" "grep -q '^\\.fm-text-tools {' '$CSS' && ! grep -q 'fm-text-title' '$CSS' && ! grep -q 'fm-text-zoom-hint' '$CSS' && ! grep -q 'fm-text-zoom-btn' '$CSS' && ! grep -q 'fm-resize-handle' '$CSS' && ! grep -q 'fm-text-zoom-hint' '$OV' && ! grep -q 'fm-text-title' '$OV'"
chk "新增缩放/脚本文案中文译文" "grep -q 'msgid \"Zoom in\"' '$PO' && grep -q 'msgid \"Zoom out\"' '$PO' && grep -q 'msgstr \"放大编辑框\"' '$PO' && grep -q 'msgid \"Executing script\"' '$PO' && grep -q 'msgid \"Execute failed\"' '$PO'"


# ---- 2027-01-02 r49：六项体验优化（包名/显示名、右键目标、目录选择器、路径栏光标、编辑框焦点框、无极缩放） ----
chk "右键菜单上传/新建作用于当前文件夹（self.__state.path）" "grep -q 'self.do_upload(self.__state.path)' '$OV' && grep -q \"self.prompt_create(self.__state.path, 'dir')\" '$OV' && grep -q \"self.prompt_create(self.__state.path, 'file')\" '$OV' && ! grep -q 'self.do_upload(item.path)' '$OV' && ! grep -q 'self.prompt_create(item.path' '$OV'"
chk "目录选择器 open_dir_picker（浏览/上一级/选择当前目录）" "grep -q 'open_dir_picker: function (title, start_path, on_pick)' '$OV' && grep -q 'callList(path).then(function (res) {' '$OV' && grep -q 'parent_of(cur)' '$OV' && grep -q \"_('Select this folder')\" '$OV' && grep -q 'fm-dir-picker-row' '$OV' && grep -q 'fm-dir-picker-path' '$OV'"
chk "目录选择器样式与文案译文齐全" "grep -q '^\\.fm-dir-picker-list {' '$CSS' && grep -q '^\\.fm-dir-picker-row {' '$CSS' && grep -q 'msgid \"Select this folder\"' '$PO' && grep -q 'msgstr \"选择此文件夹\"' '$PO' && grep -q 'msgid \"No subfolders\"' '$PO' && grep -q 'msgstr \"没有子文件夹\"' '$PO' && grep -q 'msgid \"Loading\"' '$PO' && grep -q 'msgid \"Done\"' '$PO'"
chk "复制/移动到走目录选择器（无手动输入路径框）" "awk '/^\\tprompt_transfer: function \\(item, move\\)/,/^\\t\\},/' '$OV' | grep -q 'self.open_dir_picker(move ? _(.Move to.) : _(.Copy to.)' && awk '/^\\tprompt_transfer: function \\(item, move\\)/,/^\\t\\},/' '$OV' | grep -q 'callCopyMove(item.path, dest, move)' && ! awk '/^\\tprompt_transfer: function \\(item, move\\)/,/^\\t\\},/' '$OV' | grep -q 'cbi-input-text'"
chk "解压走目录选择器（可选目标目录）" "awk '/^\\tdo_extract: function \\(item\\)/,/^\\t\\},/' '$OV' | grep -q 'self.open_dir_picker(_(.Extract.)' && awk '/^\\tdo_extract: function \\(item\\)/,/^\\t\\},/' '$OV' | grep -q 'callExtract(item.path, target_dir)' && ! awk '/^\\tdo_extract: function \\(item\\)/,/^\\t\\},/' '$OV' | grep -q 'callExtract(item.path, self.__state.path)'"
chk "顶部路径栏不显示闪烁光标（caret-color: transparent，聚焦无焦点框）" "awk '/^\\.fm-path-input \\{/,/^}/' '$CSS' | grep -q 'caret-color: transparent' && awk '/^\\.fm-path-input:focus \\{/,/^}/' '$CSS' | grep -q 'box-shadow: none'"
chk "点击编辑框无焦点边框/阴影（覆盖 Argon textarea:focus 规则）" "grep -q '^\\.fm-code-editor \\.fm-code-input:focus-visible,' '$CSS' && awk '/^\\.fm-code-editor \\.fm-code-input,/,/^}/' '$CSS' | grep -q 'textarea:focus-visible' && awk '/^\\.fm-code-editor \\.fm-code-input,/,/^}/' '$CSS' | grep -q 'box-shadow: none !important;' && awk '/^\\.fm-code-editor \\.fm-code-input,/,/^}/' '$CSS' | grep -q 'border: 0 !important;'"
chk "旧缩放与双击全屏提示已从 po 移除，换行与脚本译文仍在" "! grep -q 'Double-click title bar to maximize' '$PO' && ! grep -q 'Drag window edges to resize' '$PO' && grep -q 'msgid \"Wrap lines\"' '$PO' && grep -q 'msgid \"Executing script\"' '$PO'"


# ---- 2027-01-02 r50：包名 luci-app-FileManage 与路由/资源同步 + 编辑框窗口边缘拖拽缩放 ----
chk "路由/视图/资源/菜单/ACL 全部同步为 filemanage（旧路径文件已不存在）" "grep -q '\"admin/system/filemanage\"' '$APP/root/usr/share/luci/menu.d/luci-app-FileManage.json' && grep -q '\"path\": \"filemanage/overview\"' '$APP/root/usr/share/luci/menu.d/luci-app-FileManage.json' && [ -f '$APP/htdocs/luci-static/resources/view/filemanage/overview.js' ] && [ -f '$APP/htdocs/luci-static/resources/filemanage/file.css' ] && [ ! -e '$APP/htdocs/luci-static/resources/view/file' ] && [ ! -e '$APP/htdocs/luci-static/resources/file' ] && [ ! -e '$APP/root/usr/share/luci/menu.d/luci-app-file.json' ] && [ ! -e '$APP/root/usr/share/rpcd/acl.d/luci-app-file.json' ]"
chk "样式表路径指向 filemanage 资源目录，图标已内联（ICON_DIR/icon_url 不再使用）" "grep -q \"L.resource('filemanage/file.css')\" '$OV' && ! grep -q \"L.resource('file/file.css')\" '$OV' && [ \"\$(grep -c 'filemanage/file.css' '$OV')\" -ge 2 ] && grep -q 'var ICON_SVG = {' '$OV' && grep -q 'data-icon' '$CSS' && grep -q 'folder_dir' '$OV'"
chk "包名 luci-app-xxx 格式（PKG_NAME / Build.sh 目录 / Device.yaml / ACL 组）" "grep -q '^PKG_NAME:=luci-app-FileManage' '$APP/Makefile' && grep -q '^PKG_NAME:=luci-app-FileManage' '$APP/tests/sdk-package.mk' && grep -q 'install_local_luci_app luci-app-FileManage' '$APP/../Devices/Cudy TR3000/Build.sh' && grep -q '^  - luci-app-FileManage' '$APP/../Devices/Cudy TR3000/Device.yaml' && grep -q '\"luci-app-FileManage\": {' '$APP/root/usr/share/rpcd/acl.d/luci-app-FileManage.json' && ! grep -q '^PKG_NAME:=FileManage' '$APP/Makefile'"
chk "编辑窗以 16:9/720p 为基准随浏览器窗口等比放大/缩小且有最小保底，无双击/拖拽缩放" "grep -q 'var BASE_W = 1280;' '$OV' && grep -q 'var BASE_H = 720;' '$OV' && grep -q 'var WIN_MARGIN = 16;' '$OV' && grep -q 'var MIN_WIN_H = 400;' '$OV' && grep -q 'function layout_modal()' '$OV' && grep -q 'avail_h \\* 16 / 9' '$OV' && grep -q 'h = w \\* 9 / 16;' '$OV' && grep -q 'var w = Math.min(avail_w, avail_h \\* 16 / 9);' '$OV' && ! grep -q 'Math.min(BASE_W, avail_w' '$OV' && grep -q 'function reflow()' '$OV' && grep -q \"modal_el.style.width = w + 'px'\" '$OV' && grep -q \"modal_el.style.height = h + 'px'\" '$OV' && ! grep -q 'on_title_dblclick' '$OV' && ! grep -q 'add_resize_handle' '$OV' && ! grep -q 'pointerdown' '$OV' && ! grep -q 'on_editor_wheel' '$OV'"
chk "resize 时按视口重排，关闭清理 resize 监听并恢复共享 .modal/编辑区样式" "grep -q \"window.addEventListener('resize', reflow)\" '$OV' && grep -q \"window.removeEventListener('resize', reflow)\" '$OV' && grep -q \"modal_el.style.maxWidth = ''\" '$OV' && grep -q \"modal_el.style.maxHeight = ''\" '$OV' && grep -q \"modal_el.style.margin = ''\" '$OV' && grep -q \"modal_el.style.position = ''\" '$OV' && grep -q \"editor.style.height = ''\" '$OV' && ! grep -q 'resize_handles' '$OV' && ! grep -q \"localStorage.getItem('fm_text_w')\" '$OV'"
chk "缩放把手与标题栏手型样式均已删除（CSS 无 fm-resize-* 与 fm-text-title）" "! grep -q 'fm-resize-handle' '$CSS' && ! grep -q 'fm-resize-n' '$CSS' && ! grep -q 'fm-resize-se' '$CSS' && ! grep -q 'nwse-resize' '$CSS' && ! grep -q 'fm-text-title' '$CSS' && ! grep -q 'fm-text-title' '$OV'"
chk "编辑窗无任何缩放/双击放大交互与提示（底部仅自动换行）" "! grep -q \"_('Drag window edges to resize')\" '$OV' && ! grep -q 'Ctrl + mouse wheel to zoom' '$OV' && ! grep -q 'Double-click title' '$OV' && ! grep -q 'fm-text-title' '$OV' && grep -q 'fm-text-tools' '$OV' && grep -q 'wrap_label' '$OV'"


# ---- 2027-01-02 r53：编辑窗随浏览器窗口放大 + 手机刷新图标/布局修复 ----
chk "内联图标表含全部 18 个图标（含链接/目录/上传）" "grep -q \"'folder_dir': { vb: '0 0 48 48'\" '$OV' && grep -q \"'folder_link': { vb: '0 0 48 48'\" '$OV' && grep -q \"'link': { vb: '0 0 48 48'\" '$OV' && grep -q \"'link_broken': { vb: '0 0 48 48'\" '$OV' && grep -q \"'upload': { vb: '0 0 24 24'\" '$OV' && grep -q \"'archive': { vb: '0 0 48 48'\" '$OV' && grep -q \"'package': { vb: '0 0 48 48'\" '$OV'"
chk "icon 源文件子路径分隔符合法（无 |，每条 path 以 M 开头）" "! grep -l '|' '$ICON_DIR'/*.svg 2>/dev/null | grep -q . && for f in '$ICON_DIR'/*.svg; do grep -q 'd=\"[Mm]' \"\$f\" || exit 1; done"
chk "内联 SVG 用 data-icon 着色（链接/断链/目录）并显式块级无基线间隙" "grep -q '^\\.fm-item .fm-item-icon\[data-icon=\"link\"\] {' '$CSS' && grep -q '^\\.fm-item .fm-item-icon\[data-icon=\"link_broken\"\] {' '$CSS' && grep -q '^\\.fm-item .fm-item-icon\[data-icon=\"folder_dir\"\],' '$CSS' && ! grep -q 'src\$=\"link.svg' '$CSS' && awk '/^\\.fm-item-icon \{/,/^}/' '$CSS' | grep -q 'display: block;'"
chk "列表不再逐项淡入（无 fm-item-enter 动画），避免刷新时图标逐条冒出" "! grep -q 'animation: fm-item-enter' '$CSS' && ! grep -q '@keyframes fm-item-enter' '$CSS' && ! grep -q 'fm-item-enter' '$CSS'"
chk "窄屏详情表保持完整六列并在 .fm-content 内横向滚动（min-width 820px 表头与行对齐）" "awk '/@media \\(max-width: 760px\\) \\{/,/^}/' '$CSS' | grep -q 'min-width: 820px;' && awk '/@media \\(max-width: 760px\\) \\{/,/^}/' '$CSS' | grep -q 'overflow-x: auto;' && grep -q '^\\.fm-view-details {' '$CSS'"
chk "编辑窗随窗口放大（去掉 1280 上限）并保留最小高度保底 400" "awk '/function layout_modal\\(\\) \\{/,/^\t\t\t\\}/' '$OV' | grep -q 'var w = Math.min(avail_w, avail_h \\* 16 / 9);' && awk '/function layout_modal\\(\\) \\{/,/^\t\t\t\\}/' '$OV' | grep -q 'if (h < MIN_WIN_H)' && awk '/function layout_modal\\(\\) \\{/,/^\t\t\t\\}/' '$OV' | grep -q 'h = Math.min(avail_h, MIN_WIN_H);' && awk '/function layout_modal\\(\\) \\{/,/^\t\t\t\\}/' '$OV' | grep -q 'modal_el.style.margin = Math.max(WIN_MARGIN, Math.round((vh - h) / 2))'"
chk "load() 并行启动样式加载并在渲染前等待样式就绪（__stylesheet_promise 缓存）" "awk '/^\\tload: function \\(\\) \\{/,/^\\t\\},/' '$OV' | grep -q 'var css_ready = self.ensure_stylesheet();' && awk '/^\\tload: function \\(\\) \\{/,/^\\t\\},/' '$OV' | grep -q 'return css_ready;' && grep -q 'self.__stylesheet_promise = new Promise' '$OV' && grep -q 'if (this.__stylesheet_promise)' '$OV' && grep -q \"link.addEventListener('load', function () { resolve(); });\" '$OV'"
chk "上传按钮与目录选择器图标均用内联 make_icon" "grep -q \"make_icon('upload', 16, 'fm-upload-icon'\" '$OV' && grep -q \"make_icon('folder_dir', 18, 'fm-dir-picker-icon'\" '$OV' && grep -q '^\\.fm-dir-picker-icon {' '$CSS' && awk '/^\\.fm-dir-picker-icon \\{/,/^}/' '$CSS' | grep -q 'display: block;'"

echo
echo "=== 合计 PASS=$PASS FAIL=$FAIL ==="
[ "$FAIL" -eq 0 ]
