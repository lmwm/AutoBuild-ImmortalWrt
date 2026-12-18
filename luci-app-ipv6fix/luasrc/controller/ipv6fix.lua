module("luci.controller.ipv6fix", package.seeall)

local http = require "luci.http"
local sys = require "luci.sys"
local jsonc = require "luci.jsonc"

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

function index()
	entry({"admin", "services", "ipv6fix"}, template("ipv6fix/index"), "IPv6 修复", 60)
	entry({"admin", "services", "ipv6fix", "status"}, call("action_status"), nil).leaf = true
	entry({"admin", "services", "ipv6fix", "repair"}, call("action_repair"), nil).leaf = true
	entry({"admin", "services", "ipv6fix", "save"}, call("action_save"), nil).leaf = true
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
	local interval = clamp_int(http.formvalue("interval"), 60, 15, 3600)
	local cooldown = clamp_int(http.formvalue("cooldown"), 300, 30, 86400)
	local wan_retry = clamp_int(http.formvalue("wan_retry"), 300, 30, 86400)
	local cpu_threshold = clamp_int(http.formvalue("cpu_threshold"), 80, 10, 100)
	local wan_zone = http.formvalue("wan_zone") or "wan"
	if not wan_zone:match("^[%w_%-]+$") then
		wan_zone = "wan"
	end

	uci:set("ipv6fix", "main", "enabled", enabled)
	uci:set("ipv6fix", "main", "interval", tostring(interval))
	uci:set("ipv6fix", "main", "cooldown", tostring(cooldown))
	uci:set("ipv6fix", "main", "wan_retry", tostring(wan_retry))
	uci:set("ipv6fix", "main", "cpu_threshold", tostring(cpu_threshold))
	uci:set("ipv6fix", "main", "wan_zone", wan_zone)
	uci:commit("ipv6fix")
	sys.call("/etc/init.d/ipv6fix reload >/dev/null 2>&1")

	write_json({ ok = true, message = "设置已保存" })
end
