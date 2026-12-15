#!/usr/bin/env python3
# -*- coding: utf-8 -*-
#
# Harbor File 精简 UI 补丁（构建期注入）
#
# 用户 2026-12-15 要求：只保留简单的目录浏览，移除侧边栏与快速访问，并要中文界面。
# 本脚本在 Build.sh 的 1.4) 段 apply-argon-skin.sh 之后调用，改的是 add_or_keep
# 克隆出来的临时包副本，不写回上游 destan19/luci-app-harbor-file。
#
# 具体做的事：
#   1. 删除模板里的侧栏 DOM、侧栏 CSS（桌面端 + 移动端）、侧栏 JS 与两个虚拟视图
#      （quick_access / this_pc），只保留目录浏览；
#   2. 启动直接打开根目录 /，面包屑从「系统磁盘」开始，根目录时「上一级」置灰；
#   3. 去掉页面里对 navigation 接口的调用（快速访问数据来源）；
#   4. 把随补丁保存的合并中文语言包放进包内的 root/usr/lib/lua/luci/i18n/，
#      随 luci-app-harbor-file 主包一起安装（SDK 独立打包与完整固件构建都生效）。
#
# 幂等：模板含 MARKER 则跳过模板改写（仍确保语言包就位）。
# 失败即中止：上游模板结构变化导致某条替换不是「恰好一处」时，报错且不写任何文件；
# 所有校验在内存里完成，模板与语言包都校验通过后才落地。
#
# 用法（Linux / WSL）：
#   python3 apply-simplify-ui.py <luci-app-harbor-file 包目录>
#

import hashlib
import os
import sys
from pathlib import Path

MARKER = "<!-- HARBOR_SIMPLE_UI -->"
BUNDLED_LMO = "harbor_file_bundled.zh-cn.lmo"
LMO_DEST_REL = Path("root/usr/lib/lua/luci/i18n") / BUNDLED_LMO
TEMPLATE_REL = Path("luasrc/view/harbor_file/index.htm")

# 改完后必须从模板里消失的标识（防止只改了一半）。
# 注意 "quick_access" 同时覆盖 quick_access 虚拟视图与 state.navigation.quick_access。
FORBIDDEN_AFTER_PATCH = [
    "fm_sidebar",
    "fm-sidebar",
    "fm-nav-",
    "render_sidebar",
    "create_sidebar_button",
    "show_virtual",
    "quick_access",
    "this_pc",
    "state.navigation",
    "refresh_navigation",
    "render_group",
    "prepare_drive_item",
    "prepare_folder_item",
    "Quick access",
    "This device",
    "Common folders are created under this directory",
]

# 精简后必须仍然存在的关键标识（防止误删整个页面功能）
REQUIRED_AFTER_PATCH = [
    "id=\"fm_content\"",
    "id=\"fm_address\"",
    "id=\"fm_up\"",
    "function open_path(path, add_history, select_path)",
    "function render_directory(data)",
    "function render_breadcrumb()",
    "open_path('/', true);",
    "labels.system_disk",
    "argon-skin.css",
]


class PatchError(Exception):
    pass


def replace_once(text, old, new, label):
    count = text.count(old)
    if count != 1:
        raise PatchError("%s: 期望原文恰好出现 1 次，实际 %d 次（上游模板可能已变化）" % (label, count))
    return text.replace(old, new)


def remove_once(text, old, label):
    return replace_once(text, old, "", label)


def remove_between(text, start, end, label, required_tokens=()):
    first = text.find(start)
    if first < 0:
        raise PatchError("%s: 找不到起点 %r" % (label, start[:60]))
    if text.find(start, first + 1) >= 0:
        raise PatchError("%s: 起点出现不止一次 %r" % (label, start[:60]))
    last = text.find(end, first + len(start))
    if last < 0:
        raise PatchError("%s: 找不到终点 %r" % (label, end[:60]))
    chunk = text[first:last]
    for token in required_tokens:
        if token not in chunk:
            raise PatchError("%s: 待删除区段内缺少预期内容 %r，拒绝继续" % (label, token))
    return text[:first] + text[last:]


def patch_template(text):
    # 统一成 LF：构建在 Linux 上本来就是 LF；Windows 工作区检出可能是 CRLF。
    text = text.replace("\r\n", "\n").replace("\r", "\n")

    # ---------- 1. CSS：单列布局，删掉侧栏样式 ----------
    text = replace_once(
        text,
        ".fm-layout {\n"
        "    display: grid;\n"
        "    grid-template-columns: 236px minmax(0, 1fr);\n"
        "    min-height: 590px;\n"
        "}\n",
        ".fm-layout {\n"
        "    display: grid;\n"
        "    grid-template-columns: minmax(0, 1fr);\n"
        "    min-height: 590px;\n"
        "}\n",
        "布局改为单列",
    )
    # 桌面端侧栏块：.fm-sidebar / .fm-nav-* 一直到 .fm-main 之前
    text = remove_between(
        text,
        ".fm-sidebar {\n    padding: 14px 10px;\n",
        ".fm-main {\n",
        "删除桌面端侧栏 CSS",
        required_tokens=(".fm-nav-divider {", ".fm-nav-drive-meta {", "--fm-border"),
    )
    # 移动端 (@media max-width:760px) 的侧栏横排规则
    text = remove_between(
        text,
        "    .fm-sidebar {\n        display: flex;",
        "    .fm-content {\n",
        "删除移动端侧栏 CSS",
        required_tokens=("    .fm-nav-divider {", "    .fm-nav-heading,"),
    )
    # 侧栏专用的 --fm-sidebar 变量（明/暗各一处）
    text = remove_once(text, "    --fm-sidebar: #edf3f9;\n", "删除亮色 --fm-sidebar 变量")
    text = remove_once(text, "    --fm-sidebar: #141d26;\n", "删除暗色 --fm-sidebar 变量")

    # ---------- 2. HTML：去掉侧栏容器 ----------
    text = remove_once(
        text,
        '        <aside id="fm_sidebar" class="fm-sidebar"></aside>\n',
        "删除侧栏容器",
    )

    # ---------- 3. JS：删掉侧栏与虚拟视图相关函数 ----------
    text = remove_between(
        text,
        "    function create_sidebar_button(label, icon, class_name, on_click) {\n",
        "    function create_item(item, kind) {\n",
        "删除侧栏渲染函数",
        required_tokens=("function render_sidebar()", "state.navigation.quick_access", "show_virtual('this_pc'"),
    )
    text = remove_between(
        text,
        "    function render_group(container, title, items, kind) {\n",
        "    function prepare_file_item(item) {\n",
        "删除分组渲染与虚拟视图函数",
        required_tokens=("function prepare_folder_item(item)", "function prepare_drive_item(item)", "function show_virtual(kind, add_history)"),
    )
    text = remove_between(
        text,
        "    function refresh_navigation(on_done) {\n",
        "    document.getElementById('fm_back').addEventListener('click', function() {\n",
        "删除 navigation 刷新函数",
        required_tokens=("request_json(api.navigation", "render_sidebar()", "state.navigation.quick_access",
                         "state.navigation.drives"),
    )

    # 剩下唯一一处 render_sidebar() 调用在 open_path 里
    text = remove_once(text, "            render_sidebar();\n", "删除 open_path 的侧栏刷新")

    # api 表与 state 里的 navigation 数据源
    text = remove_once(
        text,
        "        navigation: '<%=url(\"admin/local_fs/navigation\")%>',\n",
        "删除 api.navigation",
    )
    text = remove_once(
        text,
        "        navigation: { quick_access: [], folders: [], drives: [] },\n",
        "删除 state.navigation",
    )

    # labels：只删已成死代码的侧栏/虚拟视图标签
    text = replace_once(
        text,
        "        quick_access: '<%:Quick access%>',\n"
        "        this_pc: '<%:This device%>',\n"
        "        frequent_folders: '<%:Frequent folders%>',\n"
        "        folders: '<%:Folders%>',\n"
        "        drives: '<%:Storage space%>',\n",
        "",
        "删除侧栏/虚拟视图标签",
    )
    text = remove_once(
        text,
        "        home_dir_desc: '<%:Common folders are created under this directory and shown in Quick access.%>',\n",
        "删除旧的主目录说明标签",
    )
    text = replace_once(
        text,
        "Common folders are created under this directory and shown in Quick access.",
        "Thumbnail caches are stored under .cache/pictures in this directory.",
        "更新主目录说明文字",
    )

    # ---------- 4. JS：只保留目录浏览 ----------
    # 框选只应在目录视图生效（原本还允许 quick_access / this_pc 两个虚拟视图）
    text = replace_once(
        text,
        "        if (!state.current || (state.current.kind !== 'directory' && state.current.kind !== 'quick_access' && state.current.kind !== 'this_pc')) {\n",
        "        if (!state.current || state.current.kind !== 'directory') {\n",
        "简化框选前置判断",
    )
    text = replace_once(
        text,
        "    function navigate(entry, add_history) {\n"
        "        if (entry.kind === 'directory') {\n"
        "            open_path(entry.path, add_history);\n"
        "        } else {\n"
        "            show_virtual(entry.kind, add_history);\n"
        "        }\n"
        "    }\n",
        "    function navigate(entry, add_history) {\n"
        "        if (entry && entry.kind === 'directory') {\n"
        "            open_path(entry.path, add_history);\n"
        "        }\n"
        "    }\n",
        "简化 navigate",
    )
    text = replace_once(
        text,
        "        document.getElementById('fm_up').disabled = !state.current || state.current.kind !== 'directory';\n",
        "        document.getElementById('fm_up').disabled = !state.current || state.current.kind !== 'directory' || state.current.path === '/';\n",
        "根目录时禁用上一级按钮",
    )
    text = replace_once(
        text,
        "    function refresh_after_write(select_path) {\n"
        "        var current = state.current ? { kind: state.current.kind, path: state.current.path } : null;\n"
        "        refresh_navigation(function() {\n"
        "            if (current && current.kind === 'directory') {\n"
        "                open_path(current.path, false, select_path);\n"
        "            } else {\n"
        "                show_virtual(current ? current.kind : 'quick_access', false);\n"
        "            }\n"
        "        });\n"
        "    }\n",
        "    function refresh_after_write(select_path) {\n"
        "        if (state.current && state.current.kind === 'directory') {\n"
        "            open_path(state.current.path, false, select_path);\n"
        "        }\n"
        "    }\n",
        "简化 refresh_after_write",
    )
    text = replace_once(
        text,
        "    function refresh_current() {\n"
        "        if (state.current && state.current.kind === 'directory') {\n"
        "            refresh_navigation(function() {\n"
        "                open_path(state.current.path, false);\n"
        "            });\n"
        "            return;\n"
        "        }\n"
        "        refresh_navigation(function() {\n"
        "            show_virtual(state.current ? state.current.kind : 'quick_access', false);\n"
        "        });\n"
        "    }\n",
        "    function refresh_current() {\n"
        "        if (state.current && state.current.kind === 'directory') {\n"
        "            open_path(state.current.path, false);\n"
        "        }\n"
        "    }\n",
        "简化 refresh_current",
    )
    text = replace_once(
        text,
        "    function path_title(path) {\n"
        "        if (path === '/') {\n"
        "            return labels.system_disk;\n"
        "        }\n"
        "        for (var i = 0; i < state.navigation.quick_access.length; i++) {\n"
        "            if (state.navigation.quick_access[i].path === path) {\n"
        "                return state.navigation.quick_access[i].name;\n"
        "            }\n"
        "        }\n"
        "        var match = String(path || '').match(/[^/]+$/);\n"
        "        return match ? match[0] : path;\n"
        "    }\n",
        "    function path_title(path) {\n"
        "        if (path === '/') {\n"
        "            return labels.system_disk;\n"
        "        }\n"
        "        var match = String(path || '').match(/[^/]+$/);\n"
        "        return match ? match[0] : path;\n"
        "    }\n",
        "简化 path_title",
    )
    text = replace_once(
        text,
        "    document.getElementById('fm_up').addEventListener('click', function() {\n"
        "        if (!state.current || state.current.kind !== 'directory') {\n"
        "            return;\n"
        "        }\n"
        "        if (state.current.path === '/') {\n"
        "            show_virtual('this_pc', true);\n"
        "        } else {\n"
        "            open_path(state.current.parent || '/', true);\n"
        "        }\n"
        "    });\n",
        "    document.getElementById('fm_up').addEventListener('click', function() {\n"
        "        if (!state.current || state.current.kind !== 'directory' || state.current.path === '/') {\n"
        "            return;\n"
        "        }\n"
        "        open_path(state.current.parent || '/', true);\n"
        "    });\n",
        "简化上一级按钮",
    )
    text = replace_once(
        text,
        "    function render_breadcrumb() {\n"
        "        var address = document.getElementById('fm_address');\n"
        "        clear_node(address);\n"
        "        if (!state.current) {\n"
        "            return;\n"
        "        }\n"
        "        if (state.current.kind === 'quick_access') {\n"
        "            append_crumb(address, labels.quick_access, function() {});\n"
        "            return;\n"
        "        }\n"
        "        append_crumb(address, labels.this_pc, function() { show_virtual('this_pc', true); });\n"
        "        if (state.current.kind !== 'directory') {\n"
        "            return;\n"
        "        }\n"
        "        var parts = state.current.path.split('/').filter(function(part) { return part !== ''; });\n"
        "        var current_path = '';\n"
        "        if (!parts.length) {\n"
        "            append_crumb(address, labels.system_disk, function() { open_path('/', true); });\n"
        "            return;\n"
        "        }\n"
        "        parts.forEach(function(part) {\n"
        "            current_path += '/' + part;\n"
        "            var target = current_path;\n"
        "            append_crumb(address, part, function() { open_path(target, true); });\n"
        "        });\n"
        "    }\n",
        "    function render_breadcrumb() {\n"
        "        var address = document.getElementById('fm_address');\n"
        "        clear_node(address);\n"
        "        if (!state.current || state.current.kind !== 'directory') {\n"
        "            return;\n"
        "        }\n"
        "        var parts = state.current.path.split('/').filter(function(part) { return part !== ''; });\n"
        "        var current_path = '';\n"
        "        if (!parts.length) {\n"
        "            append_crumb(address, labels.system_disk, function() { open_path('/', true); });\n"
        "            return;\n"
        "        }\n"
        "        append_crumb(address, labels.system_disk, function() { open_path('/', true); });\n"
        "        parts.forEach(function(part) {\n"
        "            current_path += '/' + part;\n"
        "            var target = current_path;\n"
        "            append_crumb(address, part, function() { open_path(target, true); });\n"
        "        });\n"
        "    }\n",
        "简化面包屑",
    )
    text = replace_once(
        text,
        "            apply_preferences(data);\n"
        "            refresh_navigation(refresh_current);\n",
        "            apply_preferences(data);\n"
        "            refresh_current();\n",
        "简化保存设置后的刷新",
    )
    text = replace_once(
        text,
        "    load_preferences(function() {\n"
        "        refresh_navigation(function() {\n"
        "            show_virtual('quick_access', true);\n"
        "        });\n"
        "    });\n",
        "    load_preferences(function() {\n"
        "        open_path('/', true);\n"
        "    });\n",
        "启动直接打开根目录",
    )

    # ---------- 5. 标记 + 校验 ----------
    text = replace_once(text, "<%+header%>\n", "<%+header%>\n" + MARKER + "\n", "插入精简标记")

    for token in FORBIDDEN_AFTER_PATCH:
        if token in text:
            raise PatchError("精简后模板里仍残留 %r，改动不完整" % token)
    for token in REQUIRED_AFTER_PATCH:
        if token not in text:
            raise PatchError("精简后模板缺少必要的 %r，可能误删了页面功能" % token)

    return text


def write_bytes_atomic(dest, data):
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_name(dest.name + ".harbor-tmp")
    try:
        tmp.write_bytes(data)
        os.replace(str(tmp), str(dest))
    finally:
        if tmp.exists():
            tmp.unlink()


def main():
    if len(sys.argv) != 2:
        print("用法: python3 apply-simplify-ui.py <luci-app-harbor-file 包目录>")
        return 2

    pkg_dir = Path(sys.argv[1])
    template = pkg_dir / TEMPLATE_REL
    lmo_src = Path(__file__).resolve().parent / BUNDLED_LMO
    lmo_dest = pkg_dir / LMO_DEST_REL

    if not template.is_file():
        print("[ERROR] 未找到插件模板: %s" % template)
        return 1
    if not lmo_src.is_file():
        print("[ERROR] 未找到随补丁的中文语言包: %s" % lmo_src)
        return 1

    raw = template.read_bytes()
    try:
        original = raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        print("[ERROR] 模板不是合法 UTF-8: %s" % exc)
        return 1

    lmo_bytes = lmo_src.read_bytes()
    if len(lmo_bytes) < 16:
        print("[ERROR] 语言包内容异常（过小）: %s" % lmo_src)
        return 1

    if MARKER in original:
        print("[INFO] 模板已包含精简标记，跳过模板改写: %s" % TEMPLATE_REL.as_posix())
        # 已注入过的模板也必须通过残留校验，避免半成品被当成完成
        for token in FORBIDDEN_AFTER_PATCH:
            if token in original:
                print("[ERROR] 已标记精简的模板里仍残留 %r" % token)
                return 1
    else:
        try:
            patched = patch_template(original)
        except PatchError as exc:
            print("[ERROR] %s" % exc)
            print("[ERROR] 未写入任何文件；上游 index.htm 可能已变化，需要复核补丁")
            return 1
        write_bytes_atomic(template, patched.encode("utf-8"))
        print("[OK] 已精简模板（移除侧边栏/快速访问/此设备虚拟视图）: %s" % TEMPLATE_REL.as_posix())
        print("     原始 %d 字节 -> 精简后 %d 字节" % (len(raw), len(patched.encode("utf-8"))))

    # 语言包（独立文件名，避免与 luci-i18n-harbor-file-zh-cn 包的同名文件冲突）
    write_bytes_atomic(lmo_dest, lmo_bytes)
    got = hashlib.sha256(lmo_dest.read_bytes()).hexdigest()
    want = hashlib.sha256(lmo_bytes).hexdigest()
    if got != want:
        print("[ERROR] 语言包落地校验失败: %s" % lmo_dest)
        return 1
    print("[OK] 中文语言包已就位: %s（%d 字节, sha256 %s）" % (LMO_DEST_REL.as_posix(), len(lmo_bytes), got[:16]))
    print("[OK] Harbor File 精简 UI 补丁完成")
    return 0


if __name__ == "__main__":
    sys.exit(main())
