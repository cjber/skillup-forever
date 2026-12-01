-- Observe the simulator's Lua slot model without changing the values the client reads.
local Reason = dofile("tests/sim/state_allowlist.lua")
local Secure = dofile("tests/sim/secure_flows.lua")

local function Watch(sim, addon, knownBankBlock)
	local T, G = sim.taint, sim.G
	local itemContextSlots = Secure.itemContextSlots(sim)
	local globalWriters = {}
	local owned = setmetatable({}, { __mode = "k" })
	local writes, reads, violations = {}, {}, {}
	local function claim(value)
		if type(value) ~= "table" or owned[value] or T.owners[value] == "addon" or value == sim.env then
			return
		end
		local frame = sim.widgets.state[value]
		if frame and frame.creator then
			return
		end
		owned[value] = true
		for _, child in next, value do
			claim(child)
		end
	end
	for _, value in next, G do
		claim(value)
	end
	for _, frame in ipairs(sim.widgets.all) do
		claim(frame)
	end

	local function path(target)
		local frame = sim.widgets.state[target]
		if target == itemContextSlots then
			return "ItemButtonUtilRegistry.executingEvents"
		end
		return (target == G.SlashCmdList and "SlashCmdList")
			or T.tablePath(target)
			or (frame and (frame.name or frame.kind))
			or "<client table>"
	end

	local function site(info)
		return ("%s:%s"):format(tostring(info.file), tostring(info.line))
	end

	local function slotKey(key)
		if type(key) == "table" then
			return path(key)
		end
		return tostring(key)
	end

	local function record(target, key, writer, createdFrame)
		local line = ("%s[%s] written at %s (%s)"):format(
			target,
			slotKey(key),
			site(writer),
			writer.origin and site(writer.origin) or "?"
		)
		local reason = Reason(target, slotKey(key), writer, createdFrame, knownBankBlock)
		if reason then
			writes[line .. " - " .. reason] = true
		else
			violations[line] = true
		end
	end

	local writeSlot = T.writeSlot
	T.writeSlot = function(target, key, writer)
		local frame = sim.widgets.state[target]
		if not writer then
			if not owned[target] and T.owners[target] ~= "addon" then
				claim(target)
			else
				claim(rawget(target, key))
			end
		elseif writer.addon == addon and (owned[target] or (frame and not frame.creator)) then
			record(path(target), key, writer)
		end
		return writeSlot(target, key, writer)
	end

	local env = debug.getmetatable(sim.env)
	local newindex = env.__newindex
	env.__newindex = function(target, key, value)
		local existed = rawget(G, key) ~= nil
		newindex(target, key, value)
		local writer = T.globalInfo[key]
		if writer and writer.addon == addon then
			local info = debug.getinfo(2, "Sl")
			local location = { file = T.shortSource(info.source), line = info.currentline, origin = writer.origin }
			globalWriters[key] = location
			local frame = sim.widgets.state[value]
			record("_G", key, location, not existed and frame and frame.creator == addon)
		else
			globalWriters[key] = nil
			if not writer then
				claim(value)
			end
		end
	end

	local function readAllowed(target, key, writer)
		local at = site(writer)
		if key == "matchesSearch" and at == "Blizzard_ItemButton/Shared/ItemButtonTemplate.lua:44" then
			return "The bag search highlight read is isolated from the protected purchase."
		end
		if knownBankBlock and at == "Blizzard_SharedXMLBase/CallbackRegistry.lua:219" then
			if target == "ItemButtonUtilRegistry.executingEvents" and key == "ItemContextChanged" then
				return "Existing #1061 reproduction."
			end
			if target == "BankFrame.executingEvents" and key == "TitleUpdateRequested" then
				return "Downstream of ItemContextChanged in the existing #1061 reproduction."
			end
		end
	end

	local probe
	local set = T.set
	T.set = function(taint, origin)
		if probe and not T.current and taint == addon and origin and origin.write then
			local target = origin.table and path(origin.table) or "_G"
			local key = origin.key or origin.global
			local writer = (origin.global and globalWriters[origin.global]) or origin.write
			local info = debug.getinfo(3, "Sl")
			local reader = origin.read or { file = T.shortSource(info.source), line = info.currentline }
			local line = ("%s: %s[%s] written at %s (%s), read at %s"):format(
				probe,
				target,
				slotKey(key),
				site(writer),
				writer.origin and site(writer.origin) or "?",
				site(reader)
			)
			local reason = readAllowed(target, key, writer)
			reads[line] = true
			if not reason then
				violations[line] = true
			end
		end
		return set(taint, origin)
	end

	local function sorted(set_)
		local lines = {}
		for line in pairs(set_) do
			lines[#lines + 1] = line
		end
		table.sort(lines)
		return lines
	end

	return {
		probe = function(label, action)
			probe = label
			action()
			probe = nil
		end,
		stop = function()
			T.writeSlot, T.set, env.__newindex = writeSlot, set, newindex
			return sorted(writes), sorted(reads), sorted(violations)
		end,
	}
end

return Watch
