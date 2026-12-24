---@type string, SkillUpNamespace
local _, ns = ...

if ns.broken then
	return
end

-- The recipe tooltip's skill bar on the crafting page itself (#172): the selected recipe's orange, yellow, green
-- and grey thresholds with the pip at your skill, on the recipe's page instead of only on the hover. It draws
-- the tooltip's own bar (ns.CreateSkillBar and ns.LayoutSkillBar) from the same numbers.

-- The details pane stacks the recipe's icon and name, the client's own description slot beneath them, then the
-- reagents header. The bar goes in the name's column, under the name or the tool requirement the client draws
-- below it, so it clears the icon; and it only draws where the client has left it that room above the reagents
-- header, so a wrapped name or a tool line that filled the space keeps it hidden instead of covering anything.
-- A native description takes that space too (#660, #674), so a described recipe, which is every enchant, has the bar
-- along the bottom of the pane instead (#1302). Straight under the reagents is where Auctionator and CraftProfit
-- draw their lines (#476).
local BAR_GAP = 6
-- The reagents' own left edge, clear above the client's Track Recipe checkbox, or above SkillUp's own auction house row
-- while it shows there.
local BOTTOM_X, BOTTOM_Y, ABOVE_AUCTION_ROW_Y = 28, 43, 70

---@class SkillUpDetailsBar : Frame
---@field bar SkillUpBar
---@field form SkillUpSchematicForm

---@type SkillUpDetailsBar?
local frame
---@type integer?
local recipeID
local waitingForLayout = false

-- Whether the client writes a description on the recipe's page. Asked of the client, not read off the pane, which
-- fills it in late while the recipe's items load. The minimized window has none.
---@param id integer?
---@return boolean
local function HasDescription(id)
	return id ~= nil
		and not ProfessionsUtil.IsCraftingMinimized()
		and (ns.Readable(C_TradeSkillUI.GetRecipeDescription(id, {})) or "") ~= ""
end

-- What the bar draws for a recipe at a skill: its four thresholds and where the player's skill sits on them.
-- Nothing without thresholds, a skill to place, or all four numbers.
---@param t number[]?
---@param skill number?
---@return number[]? thresholds
---@return number? skill
function ns.DetailsBar(t, skill)
	if not t or not skill or not t[1] or not t[2] or not t[3] or not t[4] then
		return nil
	end
	return t, skill
end

-- The recipe whose bar is drawn: the highest learned version of the selected one, as the recipe tooltip draws it.
---@param info TradeSkillRecipeInfo?
---@return integer?
function ns.DetailsBarRecipe(info)
	local recipeInfo = info and (Professions.GetHighestLearnedRecipe(info) or info)
	return recipeInfo and recipeInfo.recipeID or nil
end

-- The client's frame the bar sits under: the tool requirement when the recipe has one, else the recipe's name.
-- Both start at the icon's right edge, so the bar's column clears the icon; both are the client's own frames, so
-- a long name or a missing tool line moves the bar with them.
---@param form SkillUpSchematicForm
---@return FontString?
function ns.DetailsBarAnchor(form)
	local tools = form.RequiredTools
	if tools ~= nil and tools.IsShown ~= nil and tools:IsShown() then
		return tools
	end
	return form.OutputText
end

-- Whether the client leaves the bar its height between that frame's bottom and the reagents header, in the
-- pane's own coordinates. A recipe with no reagents has no header to clear; nil means the client has not laid
-- the pane out yet, so the caller keeps the bar rather than hiding it on a guess.
---@param form SkillUpSchematicForm
---@param anchor FontString
---@param height number
---@return boolean? room
function ns.DetailsBarRoom(form, anchor, height)
	local reagents = form.Reagents
	if reagents == nil or reagents.IsShown == nil or not reagents:IsShown() then
		return true
	end
	if anchor.GetBottom == nil or reagents.GetTop == nil then
		return nil
	end
	local bottom, top = anchor:GetBottom(), reagents:GetTop()
	if bottom == nil or top == nil then
		return nil
	end
	return bottom - top >= height + BAR_GAP
end

-- Whether the reagents, and an enchant's target slot under them, stop short of the bar along the pane's bottom.
-- nil before the client has laid the pane out.
---@param form SkillUpSchematicForm
---@param height number
---@param y number the bar's bottom above the pane's
---@return boolean? room
function ns.DetailsBarBottomRoom(form, height, y)
	local lowest = form.OptionalReagents
	if not lowest or not lowest:IsShown() then
		lowest = form.Reagents
	end
	if not lowest or not lowest:IsShown() then
		return true
	end
	local bottom, floor = lowest:GetBottom(), form:GetBottom()
	if bottom == nil or floor == nil then
		return nil
	end
	return bottom - floor >= y + height + BAR_GAP
end

function ns.RefreshDetailsBar()
	if not frame then
		return
	end
	local form = frame.form
	if waitingForLayout or not form:IsVisible() then
		frame:Hide()
		return
	end
	local ctx = ns.SkillContext()
	local t, skill = ns.DetailsBar(recipeID and ns.RangeThresholds(ctx, recipeID), ctx and ctx.skill)
	if t == nil or skill == nil or not ns.db.detailsBar then
		frame:Hide()
		return
	end
	local height = frame.bar:GetHeight()
	-- The description on the page is the open recipe's; the thresholds are its highest learned rank's.
	local info = form.GetRecipeInfo and form:GetRecipeInfo()
	local anchor = ns.DetailsBarAnchor(form)
	frame:ClearAllPoints()
	if HasDescription(info and info.recipeID) then
		local y = ns.IsAuctionRowShown() and ABOVE_AUCTION_ROW_Y or BOTTOM_Y
		-- A linked or guild window's bottom strip holds its own lines and other addons' rows (#1189).
		local taken = C_TradeSkillUI.IsTradeSkillLinked() or C_TradeSkillUI.IsTradeSkillGuild()
		if taken or ns.DetailsBarBottomRoom(form, height, y) == false then
			frame:Hide()
			return
		end
		frame:SetPoint("BOTTOMLEFT", form, "BOTTOMLEFT", BOTTOM_X, y)
	elseif anchor and ns.DetailsBarRoom(form, anchor, height) ~= false then
		frame:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -BAR_GAP)
	else
		frame:Hide()
		return
	end
	ns.LayoutSkillBar(frame.bar, t, skill)
	frame.bar:Show()
	frame:SetShown(true)
end

-- Parent the bar to the schematic so it shares the native recipe's visibility when the preview replaces it.
-- Its anchors follow the client's name and reagents.
function ns.AttachDetailsBar()
	local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
	---@cast page SkillUpCraftingPage
	local form = page and page.SchematicForm
	if frame or not form then
		return
	end
	local details = CreateFrame("Frame", nil, form) --[[@as SkillUpDetailsBar]]
	details.form = form
	details.bar = ns.LayoutSkillBar(ns.CreateSkillBar(), { 1, 26, 41, 56 }, 1)
	details:SetSize(250, details.bar:GetHeight())
	details.bar:SetParent(details)
	details.bar:ClearAllPoints()
	details.bar:SetPoint("TOPLEFT", details, "TOPLEFT")
	details:Hide()
	frame = details
	-- The selection is kept even while the bar is hidden, so turning the setting back on draws it again.
	local function SyncSelection()
		recipeID = ns.DetailsBarRecipe(form.GetRecipeInfo and form:GetRecipeInfo())
		ns.RefreshDetailsBar()
	end
	local function RefreshAfterLayout()
		if waitingForLayout then
			return
		end
		waitingForLayout = true
		details:Hide()
		C_Timer.After(0, function()
			waitingForLayout = false
			SyncSelection()
		end)
	end
	-- The child is still marked shown when an ancestor closes. Clear it before the next open can
	-- display the previous bar, and read the new recipe once Blizzard has laid out its pane.
	form:HookScript("OnHide", function()
		recipeID = nil
		details:Hide()
	end)
	form:HookScript("OnShow", RefreshAfterLayout)
	-- The client announces a selection before it lays that recipe out, so placing the bar then would place it by the
	-- last recipe's page (#1302).
	EventRegistry:RegisterCallback("ProfessionsRecipeListMixin.Event.OnRecipeSelected", RefreshAfterLayout, details)
	-- It writes the description once the recipe's items have loaded, which can be after that frame and moves the reagents.
	-- A frame over it reports its new size without a hook on the client's pane.
	local description = CreateFrame("Frame", nil, form)
	description:SetAllPoints(form.Description)
	description:SetScript("OnSizeChanged", function()
		C_Timer.After(0, ns.RefreshDetailsBar)
	end)
	ns.WhenEvent("TRADE_SKILL_SHOW", RefreshAfterLayout)
	ns.WhenStale("detailsBar", ns.RefreshDetailsBar)
	SyncSelection()
end
