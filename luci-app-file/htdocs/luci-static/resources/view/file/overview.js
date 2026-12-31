'use strict';
'require view';
'require rpc';
'require ui';

/*
 * 文件管理 —— 主视图
 *
 * 2026-12-21 由 Lua + htm 模板整体迁到 ucode + JS：
 *   - 后端：/usr/share/rpcd/ucode/filemgmt.uc（ubus 对象 filemgmt）
 *   - 前端：本文件，通过 rpc.declare 调用上面的 ubus 方法
 *
 * 与旧版的界面行为保持一致：桌面端单击选中、双击打开；触屏单击打开；
 * 路径行显示真实路径可复制；右侧上传按钮；详情视图列为
 * 名称 | 大小 | 权限[八进制] | 所有者 | 组 | 修改时间；图标为纯色 SVG。
 */

/* ---------------- 后端调用 ---------------- */

var callList = rpc.declare({
	object: 'filemgmt',
	method: 'list',
	params: [ 'path' ],
	expect: { '': {} }
});

var callPreferences = rpc.declare({
	object: 'filemgmt',
	method: 'preferences',
	expect: { '': {} }
});

var callReadText = rpc.declare({
	object: 'filemgmt',
	method: 'read_text',
	params: [ 'path' ],
	expect: { '': {} }
});

var callSaveText = rpc.declare({
	object: 'filemgmt',
	method: 'save_text',
	params: [ 'path', 'content' ],
	expect: { '': {} }
});

var callReadBinary = rpc.declare({
	object: 'filemgmt',
	method: 'read_binary',
	params: [ 'path', 'offset' ],
	expect: { '': {} }
});

var callCreateDirectory = rpc.declare({
	object: 'filemgmt',
	method: 'create_directory',
	params: [ 'target_dir', 'name' ],
	expect: { '': {} }
});

var callCreateFile = rpc.declare({
	object: 'filemgmt',
	method: 'create_file',
	params: [ 'target_dir', 'name' ],
	expect: { '': {} }
});

var callRename = rpc.declare({
	object: 'filemgmt',
	method: 'rename',
	params: [ 'path', 'name' ],
	expect: { '': {} }
});

var callDelete = rpc.declare({
	object: 'filemgmt',
	method: 'delete',
	params: [ 'path' ],
	expect: { '': {} }
});

var callBatchDelete = rpc.declare({
	object: 'filemgmt',
	method: 'batch_delete',
	params: [ 'paths' ],
	expect: { '': {} }
});

var callChmod = rpc.declare({
	object: 'filemgmt',
	method: 'chmod',
	params: [ 'path', 'mode' ],
	expect: { '': {} }
});

var callReadChunk = rpc.declare({
	object: 'filemgmt',
	method: 'read_chunk',
	params: [ 'path', 'offset', 'length' ],
	expect: { '': {} }
});

var callWriteChunk = rpc.declare({
	object: 'filemgmt',
	method: 'write_chunk',
	params: [ 'path', 'data', 'append' ],
	expect: { '': {} }
});

var callCopyMove = rpc.declare({
	object: 'filemgmt',
	method: 'copy_move',
	params: [ 'src', 'dest', 'move' ],
	expect: { '': {} }
});

var callArchive = rpc.declare({
	object: 'filemgmt',
	method: 'archive',
	params: [ 'paths', 'dest' ],
	expect: { '': {} }
});

var callExtract = rpc.declare({
	object: 'filemgmt',
	method: 'extract',
	params: [ 'path', 'target' ],
	expect: { '': {} }
});

var callSpaceInfo = rpc.declare({
	object: 'filemgmt',
	method: 'space_info',
	params: [ 'path' ],
	expect: { '': {} }
});

/* ---------------- 图标 ---------------- */

/* L.resource() 会把尾部斜杠规范化掉，所以这里存目录名、拼接时再补 / */
var ICON_DIR = 'file/icons';

/*
 * 图标全部是纯色描边 SVG（stroke=currentColor），暗色主题自动跟随。
 * 链接优先判定：链接到目录 folder_link、链接到文件 link、断链 link_broken。
 */
function icon_name_for(item) {
	if (item.is_link) {
		if (item.link_broken)
			return 'link_broken';
		return item.type === 'directory' ? 'folder_link' : 'link';
	}

	if (item.type === 'directory')
		return 'folder_dir';

	switch (item.preview) {
	case 'text':
	case 'image':
	case 'video':
	case 'pdf':
		return item.preview;
	default:
		return 'file';
	}
}

function icon_url(name) {
	return L.resource(ICON_DIR + '/' + name + '.svg');
}

/* ---------------- 路径与权限 ---------------- */

function parent_of(path) {
	var p = String(path || '/');
	if (p === '/' || p === '')
		return '/';

	var idx = p.lastIndexOf('/');
	return idx <= 0 ? '/' : p.substring(0, idx);
}

function base_of(path) {
	var p = String(path || '/');
	if (p === '/' || p === '')
		return '/';

	return p.substring(p.lastIndexOf('/') + 1);
}

/*
 * 权限显示：与 ls -l 一致，10 个字符 = 类型位 + 9 位 rwxrwxrwx。
 *   drwxr-xr-x  目录
 *   -rwxr-xr-x  普通文件
 *   lrwxrwxrwx  符号链接
 *   crw-rw-rw-  字符设备 / brw------- 块设备 / prw------- FIFO / srw------- socket
 * 特殊位：setuid → 属主 x 位为 s/S，setgid → 属组 x 位为 s/S，sticky → 其他 x 位为 t/T。
 * 后端 mode 是 4 位八进制（含 0o7000 特殊位段）；3 位旧数据也兼容（按 0755 处理）。
 * 调用方传 item 可拿到 is_link/special/type 决定类型位；只传 mode 字符串时按普通文件处理。
 */
function format_mode(modeOrItem) {
	var item = (modeOrItem && typeof modeOrItem === 'object') ? modeOrItem : { mode: modeOrItem };
	var raw = String(item.mode == null ? '' : item.mode).trim();

	if (!/^[0-7]{3,4}$/.test(raw))
		return '-';

	var digits = raw.length === 4 ? raw : '0' + raw;
	var special = parseInt(digits.charAt(0), 8);
	var owner = parseInt(digits.charAt(1), 8);
	var group = parseInt(digits.charAt(2), 8);
	var other = parseInt(digits.charAt(3), 8);

	/* 文件类型位 */
	var type_char = '-';
	if (item.is_link)
		type_char = 'l';
	else if (item.special === 'char')
		type_char = 'c';
	else if (item.special === 'block')
		type_char = 'b';
	else if (item.special === 'fifo')
		type_char = 'p';
	else if (item.special === 'socket')
		type_char = 's';
	else if (item.type === 'directory')
		type_char = 'd';

	function rwx(bits, special_bit, special_index) {
		var out = '';
		out += (bits & 4) ? 'r' : '-';
		out += (bits & 2) ? 'w' : '-';
		if (bits & 1)
			out += special_bit ? special_index : 'x';
		else
			out += special_bit ? (special_index === 's' ? 'S' : 'T') : '-';
		return out;
	}

	var setuid = (special & 4) ? 1 : 0;
	var setgid = (special & 2) ? 1 : 0;
	var sticky = (special & 1) ? 1 : 0;

	return type_char + rwx(owner, setuid, 's') + rwx(group, setgid, 's') + rwx(other, sticky, 't');
}

function format_size(bytes) {
	var value = Number(bytes || 0);
	var units = [ 'B', 'KB', 'MB', 'GB', 'TB' ];
	var idx = 0;

	while (value >= 1024 && idx < units.length - 1) {
		value /= 1024;
		idx++;
	}

	return idx === 0 ? value + ' B' : value.toFixed(1) + ' ' + units[idx];
}

function format_time(ts) {
	if (!ts)
		return '-';

	var d = new Date(Number(ts) * 1000);

	function pad(n) { return n < 10 ? '0' + n : String(n); }

	return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) +
		' ' + pad(d.getHours()) + ':' + pad(d.getMinutes());
}


/* 压缩包扩展名（作为「压缩包」类型参与类型列显示与排序） */
var TYPE_ARCHIVE_EXTS = {
	zip: 1, tar: 1, gz: 1, tgz: 1, bz2: 1, xz: 1, '7z': 1, rar: 1, zst: 1
};

/*
 * 文件类型：仅内部用于排序分组（类型列已按用户要求撤回）。
 * 键以「序号:名称」开头，保证分组顺序稳定：文件夹 → 特殊设备 → 文本/图片/视频/PDF →
 * 压缩包 → 软件包 → 其他带扩展名的文件（按大写扩展名）→ 无扩展名文件 → 符号链接。
 * 符号链接排在所有文件之后（用户要求默认排序里链接在文件后面）。
 * 带扩展名但预览分类未知的文件显示成「EXT 文件」，例如 SH 文件、BIN 文件。
 */
function file_type_info(item) {
	if (item.is_link)
		return { key: 'zz:link', label: _('Symbolic link') };

	if (item.type === 'directory')
		return { key: '0:folder', label: _('Folder') };

	switch (item.special) {
		case 'char':   return { key: '2:char',   label: _('Char device') };
		case 'block':  return { key: '2:block',  label: _('Block device') };
		case 'fifo':   return { key: '2:fifo',   label: _('FIFO') };
		case 'socket': return { key: '2:socket', label: _('Socket') };
	}

	switch (item.preview) {
		case 'text':    return { key: '3:text',    label: _('Text') };
		case 'image':   return { key: '4:image',   label: _('Image') };
		case 'video':   return { key: '5:video',   label: _('Video') };
		case 'pdf':     return { key: '6:pdf',     label: 'PDF' };
		case 'package': return { key: '8:package', label: _('Package') };
	}

	var ext = String(item.ext || '').toLowerCase();

	if (ext && TYPE_ARCHIVE_EXTS[ext])
		return { key: '7:archive', label: _('Archive') };

	if (ext)
		return { key: '9:' + ext, label: ext.toUpperCase() + ' ' + _('File') };

	return { key: 'z:file', label: _('File') };
}

/*
 * 排序：
 *   by name（默认）：文件夹在前 → 文件按类型分组（同类聚在一起）→ 符号链接最后；
 *                   组内按名称不分大小写字典序。
 *   by size：不按类型分组、文件夹不再固定压在最前（用户要求优化文件夹干扰）——
 *            所有文件严格按字节数排，文件夹没有可比的显示大小（显示 '-'），统一排到末尾。
 *   by mtime：所有条目按修改时间排序（文件夹也有修改时间，正常参与），同时间按名称。
 * 同值时统一再按名称升序，保证顺序稳定。
 */
function compare_items(a, b, key, dir) {
	var a_dir = !a.is_link && a.type === 'directory';
	var b_dir = !b.is_link && b.type === 'directory';
	var an = String(a.name || '').toLowerCase();
	var bn = String(b.name || '').toLowerCase();

	if (key === 'size') {
		/* 文件夹排到末尾，文件按真实大小比较 */
		if (a_dir !== b_dir)
			return a_dir ? 1 : -1;
		var av = a_dir ? 0 : Number(a.size || 0);
		var bv = b_dir ? 0 : Number(b.size || 0);
		var size_cmp = av - bv;
		if (size_cmp === 0)
			size_cmp = an < bn ? -1 : (an > bn ? 1 : 0);
		return size_cmp * dir;
	}

	if (key === 'mtime') {
		var am = Number(a.mtime || 0);
		var bm = Number(b.mtime || 0);
		var time_cmp = am - bm;
		if (time_cmp === 0)
			time_cmp = an < bn ? -1 : (an > bn ? 1 : 0);
		return time_cmp * dir;
	}

	/* 默认按名称：文件夹 → 同类型文件 → 符号链接 */
	var ta = file_type_info(a).key;
	var tb = file_type_info(b).key;

	if (a_dir !== b_dir)
		return a_dir ? -1 : 1;

	if (ta !== tb)
		return ta < tb ? -1 : 1;

	return (an < bn ? -1 : (an > bn ? 1 : 0)) * dir;
}

/* ---------------- 视图 ---------------- */

return view.extend({
	__state: {
		path: '/',
		items: [],
		parent: '/',
		selected: {},
		sort_key: 'name',
		sort_dir: 1,
		busy: false
	},

	/*
	 * 视图固定为详细列表（用户要求：删掉视图切换下拉，始终显示详细信息）。
	 * 偏好接口仍保留，但只用来取上传/权限相关的配置，不再决定视图模式。
	 */
	load: function () {
		var self = this;

		return L.resolveDefault(callPreferences(), {}).then(function () {
			return self.refresh('/');
		}).catch(function (e) {
			/* 任何一步失败都要把错误抛到界面上，否则页面永远停在「正在载入视图」 */
			ui.addNotification(null,
				E('p', {}, (e && e.message) || String(e) || _('Failed to load listing')), 'danger');
			return null;
		});
	},

	refresh: function (path) {
		var self = this;

		return callList(path || self.__state.path).then(function (res) {
			if (res && res.code !== 0) {
				ui.addNotification(null, E('p', {}, res.message || _('Failed')), 'danger');
				return;
			}

			var data = (res && res.data) || {};
			self.__state.path = data.path || '/';
			self.__state.parent = data.parent || parent_of(data.path || '/');
			self.__state.items = (data.items || []).map(function (item) {
				item.display_size = item.type === 'directory' ? '-' : format_size(item.size);
				item.display_mode = format_mode(item);
				item.display_mtime = format_time(item.mtime);
				/* 仅内部用于排序分组，不再有类型列 */
				item.type_key = file_type_info(item).key;
				/*
				 * 所有者与组合成一列（用户要求），用 / 分隔：root/root、nobody/nogroup。
				 * 任一侧缺失用 '-' 占位，保证列内容宽度稳定。
				 */
				item.display_owner_group =
					(item.owner || '-') + '/' + (item.group || '-');
				return item;
			});
			self.__state.selected = {};

			/* 路径框只在首次渲染时创建；切目录后要同步刷新它的值与宽度 */
			var path_input = document.getElementById('fm_path_input');
			if (path_input) {
				path_input.value = self.__state.path;
				path_input.title = self.__state.path;
			}

			self.render_content();
		}).catch(function (e) {
			ui.addNotification(null, E('p', {}, e.message || _('Failed')), 'danger');
		});
	},

	/* 只重画内容区，避免整页重建导致滚动位置与输入焦点丢失 */
	render_content: function () {
		var content = document.getElementById('fm_content');
		if (!content)
			return;

		/* DOM 在 LuCI 里是全局对象；这里用原生 DOM 操作，少一层依赖 */
		content.innerHTML = '';
		this.render_list().forEach(function (node) {
			content.appendChild(node);
		});
	},

	/*
	 * 始终按详细列表渲染（用户要求：删掉视图切换下拉，固定详细信息）。
	 * 排序：文件夹永远在文件前面；同类型聚在一起（见 compare_items）；按 sort_key 与 sort_dir 排。
	 * 表头「名称」「大小」「修改时间」可点击切换排序方向。
	 */
	render_list: function () {
		var self = this;
		var state = this.__state;
		var items = state.items.slice().sort(function (x, y) {
			return compare_items(x, y, state.sort_key, state.sort_dir);
		});
		var nodes = [];

		/*
		 * 表头排序按钮：文字 + 小三角。
		 * 刻意不加 title 属性——浏览器会弹原生提示框（截图里那个黑边「排序」框），
		 * 与页面样式不搭；箭头也单独用 span 控制字号，避免跟着文字一起放大。
		 */
		function sort_header(label, key) {
			var active = state.sort_key === key;
			var children = [ label ];

			if (active) {
				children.push(E('span', {
					'class': 'fm-sort-arrow',
					'aria-hidden': 'true'
				}, state.sort_dir > 0 ? '▲' : '▼'));
			}

			return E('button', {
				'type': 'button',
				'class': 'fm-sort-button' + (active ? ' is-active' : ''),
				'aria-label': label,
				'click': function () {
					if (state.sort_key === key)
						state.sort_dir = -state.sort_dir;
					else {
						state.sort_key = key;
						state.sort_dir = 1;
					}
					self.render_content();
				}
			}, children);
		}

		nodes.push(E('div', { 'class': 'fm-detail-header' }, [
			E('div', { 'class': 'fm-col-name' }, sort_header(_('Name'), 'name')),
			E('div', { 'class': 'fm-col-size' }, sort_header(_('Size'), 'size')),
			E('div', { 'class': 'fm-col-mode' }, _('Permissions')),
			E('div', { 'class': 'fm-col-owner' }, _('File owner') + '/' + _('Group')),
			E('div', { 'class': 'fm-col-mtime' }, sort_header(_('Modified'), 'mtime'))
		]));

		var grid = E('div', { 'class': 'fm-grid fm-view-details' });

		/* 上级目录项，根目录不生成 */
		if (state.path !== '/') {
			grid.appendChild(this.render_parent_item(true));
		}

		if (!items.length && state.path === '/')
			grid.appendChild(E('div', { 'class': 'fm-empty' }, _('Nothing here yet.')));

		items.forEach(function (item) {
			grid.appendChild(self.render_item(item, true));
		});

		nodes.push(grid);
		return nodes;
	},

	render_parent_item: function (is_details) {
		var self = this;
		var node = E('div', {
			'class': 'fm-item fm-item-parent',
			'tabindex': '0',
			'role': 'button'
		}, [
			E('div', { 'class': 'fm-item-main' }, [
				E('img', {
					'class': 'fm-item-icon',
					'src': icon_url('folder_dir'),
					'alt': ''
				}),
				E('div', { 'class': 'fm-item-copy' }, [
					E('div', { 'class': 'fm-item-name' }, '..')
				])
			])
		]);

		function go() { self.refresh(self.__state.parent); }

		node.addEventListener('click', function () {
			if ('ontouchstart' in window)
				go();
		});

		if (!('ontouchstart' in window)) {
			node.addEventListener('dblclick', function (ev) {
				ev.preventDefault();
				go();
			});
		}

		node.addEventListener('keydown', function (ev) {
			if (ev.key === 'Enter' || ev.key === ' ') {
				ev.preventDefault();
				go();
			}
		});

		return node;
	},

	render_item: function (item, is_details) {
		var self = this;

		var name_text = E('span', { 'class': 'fm-item-name-text' }, item.name);

		if (item.is_link) {
			name_text.appendChild(E('span', {
				'class': 'fm-item-link-target' + (item.link_broken ? ' is-broken' : '')
			}, ' -> ' + (item.link_target || '?') + (item.link_broken ? ' (' + _('Broken link') + ')' : '')));
		}

		var name_cell = E('div', { 'class': 'fm-item-name' }, name_text);

		/*
		 * 名称后面的徽标（用户要求：标明虚拟文件与内存映射的文件）：
		 *   虚拟 —— 内核虚拟文件系统里的内容（/proc /sys /dev）
		 *   内存 —— tmpfs/ramfs 上的内容（/tmp /run /var 等，掉电即失）
		 *   设备 —— 字符/块设备节点、FIFO、socket（不是普通文件）
		 * 徽标只是提示，不改条目本身的 type / 打开逻辑。
		 */
		/*
		 * 徽标互斥、只显示一个：设备节点（char/block/fifo）标「设备」更有信息量；
		 * 其余虚拟文件系统里的标「虚拟」；tmpfs 上的标「内存」。
		 */
		if (item.special)
			name_cell.appendChild(E('span', { 'class': 'fm-badge fm-badge-special', 'title': item.special }, _('Device')));
		else if (item.virtual)
			name_cell.appendChild(E('span', { 'class': 'fm-badge fm-badge-virtual', 'title': item.fstype || 'virtual' }, _('Virtual')));
		else if (item.memory)
			name_cell.appendChild(E('span', { 'class': 'fm-badge fm-badge-memory', 'title': item.fstype || 'tmpfs' }, _('Memory')));

		var node = E('div', {
			'class': 'fm-item',
			'tabindex': '0',
			'data-path': item.path,
			'data-virtual': (item.virtual || item.special) ? '1' : '0',
			'data-memory': item.memory ? '1' : '0'
		}, [
			E('div', { 'class': 'fm-item-main' }, [
				E('img', {
					'class': 'fm-item-icon',
					'src': icon_url(icon_name_for(item)),
					'alt': ''
				}),
				E('div', { 'class': 'fm-item-copy' }, [
					name_cell
				])
			])
		]);

		if (is_details) {
			[
				[ item.display_size, 'fm-item-size' ],
				[ item.display_mode, 'fm-item-mode' ],
				[ item.display_owner_group, 'fm-item-owner' ],
				[ item.display_mtime, 'fm-item-mtime' ]
			].forEach(function (col) {
				node.appendChild(E('div', { 'class': 'fm-item-column ' + col[1] }, col[0]));
			});
		}

		function open() {
			if (item.type === 'directory') {
				self.refresh(item.path);
				return;
			}

			/*
			 * 设备节点/FIFO 不能当普通文件读（读 /dev/null 会立刻 EOF，
			 * 读 /dev/console 或 FIFO 会阻塞）。只弹属性说明。
			 */
			if (item.special) {
				ui.addNotification(null, E('p', {},
					_('Device') + ' — ' + item.path + ' (' + item.special + ')'), 'info');
				return;
			}

			if (item.preview === 'text')
				self.open_text(item);
			else if (item.preview === 'image' || item.preview === 'pdf' || item.preview === 'video')
				self.open_preview(item);
			else
				self.open_binary(item);
		}

		function select() {
			var selected = {};
			selected[item.path] = true;
			self.__state.selected = selected;

			Array.prototype.forEach.call(
				document.querySelectorAll('#fm_content .fm-item'),
				function (n) { n.classList.remove('selected'); }
			);
			node.classList.add('selected');
		}

		node.addEventListener('click', function () {
			select();
			if ('ontouchstart' in window)
				open();
		});

		if (!('ontouchstart' in window)) {
			node.addEventListener('dblclick', function (ev) {
				ev.preventDefault();
				select();
				open();
			});
		}

		node.addEventListener('keydown', function (ev) {
			if (ev.key === 'Enter') {
				ev.preventDefault();
				select();
				open();
			}
		});

		node.addEventListener('contextmenu', function (ev) {
			ev.preventDefault();
			select();
			self.show_context_menu(ev, item);
		});

		return node;
	},

	/* ---------------- 打开文件 ---------------- */

	open_text: function (item) {
		var self = this;

		callReadText(item.path).then(function (res) {
			if (!res || res.code !== 0) {
				ui.addNotification(null, E('p', {}, (res && res.message) || _('Failed')), 'danger');
				return;
			}

			var data = res.data;

			if (data.binary) {
				self.open_binary(item);
				return;
			}

			var area = E('textarea', {
				'id': 'fm_text_editor',
				'class': 'cbi-input-textarea',
				'style': 'width:100%;height:60vh;font-family:Consolas,monospace'
			});
			area.value = data.content;

			ui.showModal(item.name, [
				E('p', {}, item.path + (data.truncated ? '  (' + _('Content truncated') + ')' : '')),
				area,
				E('div', { 'class': 'right' }, [
					E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close')),
					' ',
					E('button', {
						'class': 'cbi-button cbi-button-apply',
						'click': function () {
							callSaveText(item.path, area.value).then(function (r) {
								if (r && r.code === 0) {
									ui.hideModal();
									ui.addNotification(null, E('p', {}, _('Saved')), 'info');
								}
								else {
									ui.addNotification(null, E('p', {}, (r && r.message) || _('Failed')), 'danger');
								}
							});
						}
					}, _('Save'))
				])
			]);
		});
	},

	open_binary: function (item) {
		callReadBinary(item.path, 0).then(function (res) {
			if (!res || res.code !== 0) {
				ui.addNotification(null, E('p', {}, (res && res.message) || _('Failed')), 'danger');
				return;
			}

			var data = res.data;
			var hex = data.hex || '';
			var lines = [];

			for (var off = 0; off < hex.length; off += 32) {
				var chunk = hex.substring(off, off + 32);
				var text = '';

				for (var i = 0; i < chunk.length; i += 2) {
					var byte = parseInt(chunk.substring(i, i + 2), 16);
					text += (byte >= 32 && byte < 127) ? String.fromCharCode(byte) : '.';
				}

				lines.push(
					('0000000' + (data.offset + off / 2).toString(16)).slice(-8) + '  ' +
					chunk.match(/.{1,2}/g).join(' ') + '  ' + text
				);
			}

			ui.showModal(item.name, [
				E('p', {}, item.path + '  (' + format_size(data.size) + ')'),
				E('pre', {
					'style': 'max-height:60vh;overflow:auto;font-family:Consolas,monospace;font-size:12px',
					'class': 'fm-binary'
				}, lines.join('\n')),
				E('div', { 'class': 'right' },
					E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close')))
			]);
		});
	},

	open_item: function (item) {
		var self = this;

		if (item.type === 'directory') {
			self.refresh(item.path);
			return;
		}

		if (item.preview === 'text') {
			self.open_text(item);
			return;
		}

		if (item.preview === 'image' || item.preview === 'pdf' || item.preview === 'video') {
			self.open_preview(item);
			return;
		}

		self.open_binary(item);
	},

	open_preview: function (item) {
		/*
		 * 图片/PDF/视频直接指向 ubus 之外的原文件：这些类型浏览器要自己发 Range 请求，
		 * 走 RPC 拿不到流式响应。用 /cgi-bin/luci/ 下的文件直出由 uhttpd 处理更合适，
		 * 这里暂时用「提示 + 下载」兜底，避免把大文件塞进 RPC 应答。
		 */
		ui.showModal(item.name, [
			E('p', {}, item.path),
			E('p', {}, _('Binary preview is not available in this view yet.')),
			E('div', { 'class': 'right' },
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close')))
		]);
	},

	/* ---------------- 右键菜单 ---------------- */

	show_context_menu: function (ev, item) {
		var self = this;
		var menu = document.getElementById('fm_ctx_menu');

		if (menu)
			menu.parentNode.removeChild(menu);

		var entries = [];
		var is_dir = item.type === 'directory';

		if (is_dir) {
			entries.push([ _('Open'), function () { self.refresh(item.path); } ]);
			entries.push([ _('Upload files'), function () { self.do_upload(item.path); } ]);
			entries.push([ _('New folder'), function () { self.prompt_create(item.path, 'dir'); } ]);
			entries.push([ _('New file'), function () { self.prompt_create(item.path, 'file'); } ]);
			entries.push([ _('Copy to'), function () { self.prompt_transfer(item, false); } ]);
			entries.push([ _('Move to'), function () { self.prompt_transfer(item, true); } ]);
			entries.push([ _('Compress'), function () { self.do_archive(item); } ]);
		}
		else {
			entries.push([ _('Open'), function () { self.open_item(item); } ]);
			entries.push([ _('Download'), function () { self.do_download(item); } ]);
			entries.push([ _('Copy to'), function () { self.prompt_transfer(item, false); } ]);
			entries.push([ _('Move to'), function () { self.prompt_transfer(item, true); } ]);
			if (/\.(tar\.gz|tgz|zip)$/i.test(item.name))
				entries.push([ _('Extract'), function () { self.do_extract(item); } ]);
			entries.push([ _('Compress'), function () { self.do_archive(item); } ]);
		}

		entries.push([ _('Properties'), function () { self.show_properties(item); } ]);
		entries.push([ _('Rename'), function () { self.prompt_rename(item); } ]);
		entries.push([ _('Permissions'), function () { self.prompt_chmod(item); } ]);
		entries.push([ _('Delete'), function () { self.confirm_delete(item); } ]);

		menu = E('div', {
			'id': 'fm_ctx_menu',
			'style': 'position:fixed;z-index:9999;left:' + ev.clientX + 'px;top:' + ev.clientY +
				'px;background:var(--background-color,#fff);border:1px solid var(--border-color,#ccc);' +
				'border-radius:6px;box-shadow:0 4px 12px rgba(0,0,0,.15);padding:4px;min-width:140px'
		}, entries.map(function (entry) {
			return E('button', {
				'class': 'btn',
				'style': 'display:block;width:100%;text-align:left;border:0;background:none;padding:6px 10px',
				'click': function () {
					menu.parentNode.removeChild(menu);
					entry[1]();
				}
			}, entry[0]);
		}));

		document.body.appendChild(menu);

		var close = function () {
			if (menu.parentNode)
				menu.parentNode.removeChild(menu);
			document.removeEventListener('click', close);
		};

		setTimeout(function () { document.addEventListener('click', close); }, 0);
	},

	/* ---------------- 操作对话框 ---------------- */

	prompt_create: function (dir, kind) {
		var self = this;
		var input = E('input', { 'class': 'cbi-input-text', 'type': 'text', 'style': 'width:100%' });

		ui.showModal(kind === 'dir' ? _('New folder') : _('New file'), [
			E('p', {}, dir),
			input,
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Cancel')),
				' ',
				E('button', {
					'class': 'cbi-button cbi-button-apply',
					'click': function () {
						var name = input.value.trim();
						var call = kind === 'dir' ? callCreateDirectory : callCreateFile;

						call(dir, name).then(function (r) {
							if (r && r.code === 0) {
								ui.hideModal();
								self.refresh(dir);
							}
							else {
								ui.addNotification(null, E('p', {}, (r && r.message) || _('Failed')), 'danger');
							}
						});
					}
				}, _('Create'))
			])
		]);

		input.focus();
	},

	prompt_rename: function (item) {
		var self = this;
		var input = E('input', {
			'class': 'cbi-input-text',
			'type': 'text',
			'style': 'width:100%',
			'value': item.name
		});

		ui.showModal(_('Rename'), [
			E('p', {}, item.path),
			input,
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Cancel')),
				' ',
				E('button', {
					'class': 'cbi-button cbi-button-apply',
					'click': function () {
						callRename(item.path, input.value.trim()).then(function (r) {
							if (r && r.code === 0) {
								ui.hideModal();
								self.refresh(self.__state.path);
							}
							else {
								ui.addNotification(null, E('p', {}, (r && r.message) || _('Failed')), 'danger');
							}
						});
					}
				}, _('Rename'))
			])
		]);

		input.focus();
		input.select();
	},

	prompt_chmod: function (item) {
		var self = this;
		var input = E('input', {
			'class': 'cbi-input-text',
			'type': 'text',
			'style': 'width:100%',
			'value': String(item.mode || '644')
		});

		ui.showModal(_('Permissions'), [
			E('p', {}, item.path + '  (' + format_mode(item) + ')'),
			input,
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Cancel')),
				' ',
				E('button', {
					'class': 'cbi-button cbi-button-apply',
					'click': function () {
						callChmod(item.path, input.value.trim()).then(function (r) {
							if (r && r.code === 0) {
								ui.hideModal();
								self.refresh(self.__state.path);
							}
							else {
								ui.addNotification(null, E('p', {}, (r && r.message) || _('Failed')), 'danger');
							}
						});
					}
				}, _('Save'))
			])
		]);

		input.focus();
		input.select();
	},

	/*
	 * 下载：分块拉取（read_chunk），拼成 Blob 后触发浏览器保存。
	 * 不直接挂 /cgi-bin 的文件直出，是因为那需要额外的 uhttpd 路由与 ACL。
	 */
	do_download: function (item) {
		var self = this;
		var chunk = 131072;
		var blobs = [];

		function step(offset) {
			return callReadChunk(item.path, offset, chunk).then(function (res) {
				if (!res || res.code !== 0) {
					ui.addNotification(null, E('p', {}, (res && res.message) || _('Download failed')), 'danger');
					return;
				}

				var data = res.data;
				var raw = atob(data.data || '');
				var arr = new Uint8Array(raw.length);
				for (var i = 0; i < raw.length; i++)
					arr[i] = raw.charCodeAt(i);
				blobs.push(arr);

				var next = offset + data.bytes;
				if (data.bytes > 0 && next < data.size)
					return step(next);

				var blob = new Blob(blobs, { type: 'application/octet-stream' });
				var url = URL.createObjectURL(blob);
				var a = document.createElement('a');
				a.href = url;
				a.download = item.name;
				document.body.appendChild(a);
				a.click();
				setTimeout(function () {
					URL.revokeObjectURL(url);
					if (a.parentNode) a.parentNode.removeChild(a);
				}, 1000);
			});
		}

		return step(0);
	},

	/* 上传：把 File 读成 base64 分块写入，append 逐块拼接 */
	do_upload: function (target_dir) {
		var self = this;
		var input = document.getElementById('fm_upload_file');
		if (!input) return;

		input.onchange = function () {
			var files = Array.prototype.slice.call(this.files || []);
			if (!files.length) return;

			var chain = Promise.resolve();
			files.forEach(function (file) {
				chain = chain.then(function () {
					return file.arrayBuffer().then(function (buf) {
						var bytes = new Uint8Array(buf);
						var step = 0, chunk = 131072, first = true;

						function writeChunk() {
							if (step >= bytes.length) {
								self.refresh(target_dir);
								return Promise.resolve();
							}
							var slice = bytes.subarray(step, step + chunk);
							var bin = '';
							for (var i = 0; i < slice.length; i++)
								bin += String.fromCharCode(slice[i]);

							return callWriteChunk(target_dir + '/' + file.name, btoa(bin), !first).then(function (res) {
								if (!res || res.code !== 0) {
									ui.addNotification(null, E('p', {}, (res && res.message) || _('Upload failed')), 'danger');
									return;
								}
								step += slice.length;
								first = false;
								return writeChunk();
							});
						}

						return writeChunk();
					});
				});
			});

			chain.then(function () {
				input.value = '';
				self.refresh(target_dir);
			});
		};

		input.click();
	},

	/* 复制/移动对话框：输入目标目录 */
	prompt_transfer: function (item, move) {
		var self = this;
		var input = E('input', {
			'class': 'cbi-input-text',
			'type': 'text',
			'style': 'width:100%',
			'value': self.__state.path
		});

		ui.showModal(move ? _('Move to') : _('Copy to'), [
			E('p', {}, item.path),
			input,
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Cancel')),
				' ',
				E('button', {
					'class': 'cbi-button cbi-button-apply',
					'click': function () {
						var dest_dir = input.value.trim().replace(/\/+$/, '');
						var dest = dest_dir + '/' + item.name;

						callCopyMove(item.path, dest, move).then(function (r) {
							if (r && r.code === 0) {
								ui.hideModal();
								self.refresh(self.__state.path);
							}
							else {
								ui.addNotification(null, E('p', {}, (r && r.message) || _('Failed')), 'danger');
							}
						});
					}
				}, move ? _('Move') : _('Copy'))
			])
		]);

		input.focus();
		input.select();
	},

	/* 压缩：把选中项打成 tar.gz 放到当前目录 */
	do_archive: function (item) {
		var self = this;
		var dest = self.__state.path.replace(/\/+$/, '') + '/' + (item.name || 'archive') + '.tar.gz';

		callArchive([ item.path ], dest).then(function (r) {
			if (r && r.code === 0) {
				ui.addNotification(null, E('p', {}, _('Compressed')), 'info');
				self.refresh(self.__state.path);
			}
			else {
				ui.addNotification(null, E('p', {}, (r && r.message) || _('Failed')), 'danger');
			}
		});
	},

	/* 解压到当前目录 */
	do_extract: function (item) {
		var self = this;

		callExtract(item.path, self.__state.path).then(function (r) {
			if (r && r.code === 0) {
				ui.addNotification(null, E('p', {}, _('Extracted')), 'info');
				self.refresh(self.__state.path);
			}
			else {
				ui.addNotification(null, E('p', {}, (r && r.message) || _('Failed')), 'danger');
			}
		});
	},

	/* 属性：展示路径、大小、类型、权限、所有者、组、修改时间 */
	show_properties: function (item) {
		var rows = [
			[ _('Name'), item.name ],
			[ _('Path'), item.path ],
			[ _('Size'), item.type === 'directory' ? '-' : format_size(item.size) ],
			[ _('Permissions'), format_mode(item) + ' (' + (item.mode || '-') + ')' ],
			[ _('File owner'), item.owner || '-' ],
			[ _('Group'), item.group || '-' ],
			[ _('Modified'), format_time(item.mtime) ],
			[ _('Type'), item.type === 'directory' ? _('Folder') : (item.ext ? item.ext.toUpperCase() + ' ' + _('File') : _('File')) ]
		];

		if (item.is_link)
			rows.push([ _('Link target'), item.link_target || '?' ]);

		ui.showModal(item.name, [
			E('table', { 'class': 'table' }, rows.map(function (row) {
				return E('tr', { 'class': 'tr' }, [
					E('td', { 'class': 'td', 'style': 'width:30%' }, E('strong', {}, row[0])),
					E('td', { 'class': 'td' }, row[1])
				]);
			})),
			E('div', { 'class': 'right' },
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close')))
		]);
	},

	confirm_delete: function (item) {
		var self = this;

		ui.showModal(_('Delete'), [
			E('p', {}, _('Delete %s ?').format(item.name)),
			E('p', { 'class': 'alert-message warning' }, item.path),
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Cancel')),
				' ',
				E('button', {
					'class': 'cbi-button cbi-button-remove',
					'click': function () {
						callDelete(item.path).then(function (r) {
							if (r && r.code === 0) {
								ui.hideModal();
								self.refresh(self.__state.path);
							}
							else {
								ui.addNotification(null, E('p', {}, (r && r.message) || _('Failed')), 'danger');
							}
						});
					}
				}, _('Delete'))
			])
		]);
	},

	/* ---------------- 页面骨架 ---------------- */

	/*
	 * 样式表只插一次；LuCI 的 require 会把 file.file 当成 JS 模块，所以只能手动加载。
	 *
	 * 不能直接用 <link href="file/file.css">：uhttpd 对静态文件不发 Cache-Control，
	 * 而 Last-Modified 是镜像构建时间，换 apk 不会改变它；URL 里又没有版本参数，
	 * 浏览器会一直命中旧缓存的 file.css，导致新 JS 配旧 CSS（表头错位、选中竖条压图标）。
	 * 这里用 no-store 取回最新 CSS 文本再注入 <style>，确保与当前 JS 同版本生效。
	 */
	ensure_stylesheet: function () {
		if (document.getElementById('fm-stylesheet'))
			return;

		var style = document.createElement('style');
		style.id = 'fm-stylesheet';
		document.head.appendChild(style);

		fetch(L.resource('file/file.css') + '?v=' + Date.now(), { cache: 'no-store' })
			.then(function (response) {
				if (!response.ok)
					throw new Error('stylesheet ' + response.status);
				return response.text();
			})
			.then(function (css) {
				style.textContent = css;
			})
			.catch(function () {
				/* 取不到时退回普通 <link>，至少不阻塞页面 */
				var link = document.createElement('link');
				link.rel = 'stylesheet';
				link.href = L.resource('file/file.css');
				document.head.appendChild(link);
			});
	},

	render: function () {
		var self = this;
		var state = this.__state;

		this.ensure_stylesheet();

		var path_input = E('input', {
			'id': 'fm_path_input',
			'type': 'text',
			'class': 'fm-path-input',
			'readonly': 'readonly',
			'spellcheck': 'false',
			'value': state.path
		});

		path_input.addEventListener('focus', function () { this.select(); });
		path_input.addEventListener('click', function () { this.select(); });

		var file_input = E('input', {
			'id': 'fm_upload_file',
			'type': 'file',
			'multiple': 'multiple',
			'style': 'display:none'
		});

		return E('div', { 'class': 'fm-page' }, [
			E('h2', { 'name': 'content' }, _('File management')),

			E('div', { 'class': 'fm-toolbar' }, [
				E('div', { 'class': 'fm-address' }, path_input),
				E('button', {
					'class': 'cbi-button cbi-button-action',
					'title': _('Upload files'),
					'click': function () { self.do_upload(state.path); }
				}, E('img', {
					'src': icon_url('upload'),
					'style': 'width:16px;height:16px;vertical-align:middle;filter:none',
					'alt': ''
				})),
				file_input
			]),

			E('div', { 'id': 'fm_content', 'class': 'fm-content' }, this.render_list())
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
