-- Reviewed sites in the pinned Blizzard UI. Each entry covers the named operation's individual writes.
-- SkillUp writes to these callback registrations, widget internals or display caches through their APIs.
local native = {}
local function permit(file, lines, reason)
	for _, line in ipairs(lines) do
		native[file .. ":" .. line] = reason
	end
end

permit("Blizzard_SharedXMLBase/CallbackRegistry.lua", { 138, 178, 237 }, "Register, reconcile or unregister callbacks.")
permit("Blizzard_Menu/Menu.lua", { 214, 2371, 630, 962 }, "Menu descriptions and proxy bookkeeping.")
permit("Blizzard_SharedXMLBase/ProxyUtil.lua", { 109, 116 }, "Create or release menu and widget proxies.")
permit("Blizzard_SharedXMLBase/Pools.lua", { 200, 445 }, "Object pool bookkeeping on acquisition and release.")
permit(
	"Blizzard_SharedXMLBase/SecureTypes.lua",
	{ 36, 40, 118, 288 },
	"Private collection bookkeeping for widget construction."
)
permit(
	"Blizzard_SharedXMLBase/TemplateInfoCache.lua",
	{ 15 },
	"Template metadata cache populated by widget construction."
)
permit("Blizzard_SharedXMLBase/FrameUtil.lua", { 29 }, "Initialize the widget template's update latch.")
permit("Blizzard_SharedXML/TimeUtil.lua", { 183 }, "Update interval for frame rendering.")
permit("Blizzard_SharedXML/SharedTooltipTemplates.lua", { 44 }, "Clear display-only tooltip frame insertions.")
permit("Blizzard_GameTooltip/Mainline/GameTooltip.lua", { 414, 435 }, "Native tooltip hide resets display flags.")
permit(
	"Blizzard_SharedXMLGame/Tooltip/TooltipDataHandler.lua",
	{ 354, 355 },
	"Native tooltip hide clears its display data."
)
permit(
	"Blizzard_Settings_Shared/Blizzard_Setting.lua",
	{ 164, 165, 254 },
	"Persist and notify the selected settings value."
)
permit("Blizzard_MoneyFrame/Mainline/MoneyFrame.lua", { 168, 232, 233, 234, 235, 274, 275 }, "Money widget rendering.")
permit(
	"Blizzard_ObjectAPI/Mainline/AsyncCallbackSystem.lua",
	{ 88, 99 },
	"Register and remove asynchronous item data waits."
)
permit("Blizzard_SharedXML/InputUtil.lua", { 130 }, "Speculative gamepad icon display cache.")
permit("Blizzard_SharedXML/LayoutFrame.lua", { 109 }, "Menu template layout bookkeeping.")
permit("Blizzard_SharedXML/Shared/InputIcons/InputIconTexture.lua", { 716, 724 }, "Display the current input icon.")
permit("Blizzard_SharedXML/Shared/InputBox/InputBoxTemplates.lua", { 269 }, "Native numeric input value.")
permit("Blizzard_GamepadSmartNavigation/SmartNavigation.lua", { 1642 }, "Invalidate cached navigation button groups.")
permit("Blizzard_ItemButton/Shared/ItemButtonTemplate.lua", { 55 }, "Refresh item context highlights.")
permit("Blizzard_ItemButton/Mainline/ItemButtonTemplate.lua", { 18, 185, 186, 335, 338 }, "Refresh item display state.")
permit(
	"Blizzard_UIPanels_Game/Mainline/ContainerFrame.lua",
	{ 59, 71, 1130, 1168, 1178 },
	"Coalesce simulated bag layout refreshes."
)
permit(
	"Blizzard_UIPanels_Game/Mainline/ContainerFrame.lua",
	{ 1915, 1917, 1926, 1960 },
	"Native bag button display updates."
)
permit("Blizzard_SharedXML/Shared/Scroll/ScrollBar.lua", { 134 }, "Update the scrollbar's displayed extent.")
permit("Blizzard_SharedXML/Shared/Scroll/ScrollBox.lua", { 147 }, "Update scroll layout.")
permit("Blizzard_SharedXML/Shared/Scroll/ScrollController.lua", { 149, 177 }, "Update scrolling extent and percentage.")
permit("Blizzard_SharedXML/Shared/Scroll/ScrollUtil.lua", { 420 }, "Update scroll selection bookkeeping.")

-- These public API notifications synchronously dispatch display or add-on settings events.
-- Keep the permissions on the exact registry slots. Private registries and other event keys fail.
local notifications = {
	["Tooltip.OnShown"] = "Notify narration that a tooltip opened.",
	["Tooltip.OnHidden"] = "Notify narration that a tooltip closed.",
	["ContainerFrameItemButton.EnterButton"] = "Notify listeners when a native item tooltip opens.",
	["MenuProxy.OnShow"] = "Notify clients that a menu opened.",
	["MenuProxy.OnHide"] = "Notify clients that a menu hid.",
	["MenuProxy.OnClose"] = "Notify clients that a menu closed.",
	["UIParentPanelManager.HideUIPanel"] = "Notify clients that a panel closed.",
}
local dispatch = { [163] = true, [196] = true, [219] = true }

local previewRegions = {
	ProfessionsFrameCount = true,
	ProfessionsFrameIconTexture = true,
	ProfessionsFrameNormalTexture = true,
	ProfessionsFrameSearchOverlay = true,
	ProfessionsFrameStock = true,
}

local globals = {
	SLASH_SKILLUPFOREVER1 = "SkillUp's slash alias.",
	SkillUpForever = "SkillUp's public API.",
	SkillUpForeverDB = "SkillUp's SavedVariables.",
	SkillUpForever_OnAddonCompartmentClick = "SkillUp's registered compartment callback.",
}

return function(target, key, writer, createdFrame)
	if target == "_G" then
		if globals[key] then
			return globals[key]
		end
		if writer.file == "tools/forever_sim/widgets.lua" then
			if
				key:match("^GameTooltipTextLeft%d+$")
				or key:match("^GameTooltipTextRight%d+$")
				or key:match("^SkillUpForeverListTooltipText[LR]%l+%d+$")
			then
				return "Simulator regenerates native tooltip text regions on demand."
			end
			local source = writer.origin and writer.origin.file
			if previewRegions[key] and (source == "SkillUpForever/UI/RecipePreview.lua") then
				return "Simulator resolves the unnamed preview item template's child name via its named ancestor."
			end
			if
				key == "ProfessionsFrameText"
				and (source == "SkillUpForever/UI/Route.lua" or source == "SkillUpForever/UI/Gear.lua")
			then
				return "Simulator resolves the unnamed checkbox template's child name via its named ancestor."
			end
		end
		return createdFrame and "New global name for an addon-created widget."
	end
	if target == "SlashCmdList" and key == "SKILLUPFOREVER" then
		return "Register SkillUp's slash command."
	end
	if target == "UISpecialFrames" and writer.file == "SkillUpForever/UI/ShoppingList.lua" then
		return "Register SkillUp's own shopping window for Escape."
	end
	if target:find("ItemButtonUtilRegistry", 1, true) then
		return
	end
	if writer.file == "Blizzard_SharedXMLBase/CallbackRegistry.lua" and dispatch[writer.line] then
		if target == "EventRegistry.executingEvents" or target == "EventRegistry.deferredCallbacks" then
			return notifications[key]
		end
		if
			(
				target == "SettingsCallbackRegistry.executingEvents"
				or target == "SettingsCallbackRegistry.deferredCallbacks"
			) and key == "SkillUpForever_showTracker"
		then
			return "Notify listeners of SkillUp's own tracker setting."
		end
		return
	end
	local site = writer.file .. ":" .. writer.line
	return native[site]
end
