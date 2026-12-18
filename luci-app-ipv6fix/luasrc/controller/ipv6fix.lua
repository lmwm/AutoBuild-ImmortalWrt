module("luci.controller.ipv6fix", package.seeall)

local http = require "luci.http"
local sys = require "luci.sys"
local jsonc = require "luci.jsonc"
local util = require "luci.util"

local function write_json(data)
	http.prepare_content("application/json")
	http.write(jsonc.stringify(data))
end

local function status_data()
	local raw = sys.exec("/usr/sbin/ipv6fix status 2>/dev/null") or ""
	local data = {}
	for line in raw:gmatch("[^\r\n]+") do
		local key, value = line:match("^([%w_%-]+)=(.*)$")
		if key then
			data[key] = value
		end
	end
	return data
end

local function clamp_int(value, default, minimum, maximum)
	local number = tonumber(value)
	if not number then
		return default
	end
	number = math.floor(number)
	if number < minimum then
		return minimum
	end
	if number > maximum then
		return maximum
	end
	return number
end

local function normalize_mac(mac)
	local clean = (mac or ""):lower():gsub("[-:]", "")
	if #clean ~= 12 or not clean:match("^[0-9a-f]+$") then
		return nil
	end
	return clean:gsub("(..)(..)(..)(..)(..)(..)", "%1:%2:%3:%4:%5:%6")
end

function index()
	-- 单一入口：两个功能用顶部标签区分
	entry({"admin", "services", "ipv6fix"}, template("ipv6fix/index"), _("IPv6 修复"), 60)

	-- 兼容旧地址：IPv6 防火墙曾经是独立菜单项，现在跳到同一页面的防火墙标签
	entry({"admin", "services", "ipv6fix_firewall"}, call("action_redirect_firewall"), nil).leaf = true

	entry({"admin", "services", "ipv6fix", "status"}, call("action_status"), nil).leaf = true
	entry({"admin", "services", "ipv6fix", "repair"}, call("action_repair"), nil).leaf = true
	entry({"admin", "services", "ipv6fix", "save"}, call("action_save"), nil).leaf = true
	entry({"admin", "services", "ipv6fix", "hosts"}, call("action_hosts"), nil).leaf = true
	entry({"admin", "services", "ipv6fix", "firewall_status"}, call("action_fw_status"), nil).leaf = true
	entry({"admin", "services", "ipv6fix", "firewall_add"}, call("action_fw_add"), nil).leaf = true
	entry({"admin", "services", "ipv6fix", "firewall_delete"}, call("action_fw_delete"), nil).leaf = true
	entry({"admin", "services", "ipv6fix", "firewall_sync"}, call("action_fw_sync"), nil).leaf = true
end

function action_redirect_firewall()
	http.redirect(luci.dispatcher.build_url("admin", "services", "ipv6fix") .. "?tab=firewall")
end

function action_status()
	local data = status_data()
	data.ok = true
	write_json(data)
end

function action_repair()
	sys.call("/usr/sbin/ipv6fix repair manual >/tmp/ipv6fix-repair.log 2>&1 &")
	write_json({ ok = true, message = "修复任务已启动" })
end

function action_save()
	local uci = require("luci.model.uci").cursor()
	local enabled = http.formvalue("enabled") == "1" and "1" or "0"
	local interval = clamp_int(http.formvalue("interval"), 30, 10, 3600)
	local cooldown = clamp_int(http.formvalue("cooldown"), 300, 30, 86400)
	local wan_retry = clamp_int(http.formvalue("wan_retry"), 300, 30, 86400)
	local cpu_threshold = clamp_int(http.formvalue("cpu_threshold"), 80, 10, 100)
	local log_max_kb = clamp_int(http.formvalue("log_max_kb"), 256, 0, 10240)
	local log_keep = clamp_int(http.formvalue("log_keep"), 1, 0, 5)
	local wan_zone = http.formvalue("wan_zone") or "wan"
	if not wan_zone:match("^[%w_%-]+$") then
		wan_zone = "wan"
	end

	uci:set("ipv6fix", "main", "enabled", enabled)
	uci:set("ipv6fix", "main", "interval", tostring(interval))
	uci:set("ipv6fix", "main", "cooldown", tostring(cooldown))
	uci:set("ipv6fix", "main", "wan_retry", tostring(wan_retry))
	uci:set("ipv6fix", "main", "cpu_threshold", tostring(cpu_threshold))
	uci:set("ipv6fix", "main", "log_max_kb", tostring(log_max_kb))
	uci:set("ipv6fix", "main", "log_keep", tostring(log_keep))
	uci:set("ipv6fix", "main", "wan_zone", wan_zone)
	uci:commit("ipv6fix")
	sys.call("/etc/init.d/ipv6fix reload >/dev/null 2>&1")

	write_json({ ok = true, message = "设置已保存" })
end

function action_hosts()
	local raw = sys.exec("/usr/sbin/ipv6fix hosts 2>/dev/null") or ""
	local hosts = {}
	for line in raw:gmatch("[^\r\n]+") do
		local mac, name, ip = line:match("^host=([^|]*)|([^|]*)|(.*)$")
		if mac and #mac == 12 then
			local display = mac:gsub("(..)(..)(..)(..)(..)(..)", "%1:%2:%3:%4:%5:%6")
			table.insert(hosts, {
				mac = mac,
				mac_display = display:upper(),
				name = name or "",
				ip = ip or ""
			})
		end
	end
	write_json({ ok = true, hosts = hosts })
end

function action_fw_status()
	local raw = sys.exec("/usr/sbin/ipv6fix firewall-status 2>/dev/null") or ""
	local data = { devices = {} }
	for line in raw:gmatch("[^\r\n]+") do
		local key, value = line:match("^([%w_%-]+)=(.*)$")
		if key == "device" then
			-- 格式：section|name|mac|enabled|ipv6|in_state
			local section, name, mac, enabled, ipv6, in_state =
				value:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
			if section then
				table.insert(data.devices, {
					section = section,
					name = name,
					mac = mac,
					enabled = enabled,
					ipv6 = ipv6,
					in_state = in_state
				})
			end
		elseif key and key ~= "devices" then
			-- devices 保留为数组，不能被脚本输出的 "devices=N" 覆盖成字符串
			data[key] = value
		end
	end
	data.ok = true
	write_json(data)
end

function action_fw_add()
	local mac = normalize_mac(http.formvalue("mac"))
	local name = http.formvalue("name") or ""
	if not mac then
		write_json({ ok = false, message = "MAC 格式无效" })
		return
	end
	local rc = sys.call("/usr/sbin/ipv6fix firewall-add "
		.. util.shellquote(mac) .. " " .. util.shellquote(name)
		.. " >/tmp/ipv6fix-fw.log 2>&1")
	if rc == 0 then
		write_json({ ok = true, message = "已添加并应用规则" })
	else
		write_json({ ok = false, message = "添加失败，详情见 /tmp/ipv6fix-fw.log" })
	end
end

function action_fw_delete()
	local section = http.formvalue("section") or ""
	if not section:match("^[%w_%-]+$") then
		write_json({ ok = false, message = "规则标识无效" })
		return
	end
	local rc = sys.call("/usr/sbin/ipv6fix firewall-del " .. util.shellquote(section)
		.. " >/tmp/ipv6fix-fw.log 2>&1")
	if rc == 0 then
		write_json({ ok = true, message = "已删除规则" })
	else
		write_json({ ok = false, message = "删除失败" })
	end
end

function action_fw_sync()
	local rc = sys.call("/usr/sbin/ipv6fix firewall-sync >/tmp/ipv6fix-fw.log 2>&1")
	if rc == 0 then
		write_json({ ok = true, message = "规则已同步" })
	else
		write_json({ ok = false, message = "规则同步失败" })
	end
end
