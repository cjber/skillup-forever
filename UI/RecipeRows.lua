---@type string, SkillUpNamespace
local _, ns = ...

if ns.broken then
	return
end

-- Sorts and filters the crafting page's recipe list by moving the client's own row frames with
-- ClearAllPoints/SetPoint, leaving the client's ScrollBox data provider, tree nodes and selection untouched.
-- Opt-in behind ns.db.sortGameRows (read once on attach): keeps SchematicForm.currentRecipeInfo and
-- BankPanel.bankType untainted when the bank opens beside Professions (#1201, #1203).

local BOX_LEFT, BOX_TOP, BOX_RIGHT, BOX_BOTTOM = 8, -35, -20, 5
local ROW_HEIGHT = 20
local CATEGORY_HEIGHT = 25
local ROW_SPACING = 1
local ROW_STEP = ROW_HEIGHT + ROW_SPACING
local TOP_PADDING_HEIGHT = 1
local BOTTOM_PADDING_HEIGHT = 10
local INDENT_STEP = 10
local WHEEL_STEP = ROW_STEP * 3
local OFFSCREEN_Y = 10000
-- Matches ProfessionsRecipeListRecipeTemplate: SkillUps is 26 wide at LEFT -9, plus a 4px gap to Label.
local UNLEARNED_LABEL_LEFT = 21

---@class SkillUpUnlearnedRow : Button
---@field Label FontString
---@field Source FontString
---@field Hover Texture
---@field Selection Texture
---@field data? SkillUpRecipeNodeData

---@class SkillUpRecipeRowItem
---@field kind 'native'|'divider'|'unlearned'|'spacer'
---@field node? SkillUpTreeNode
---@field data? SkillUpRecipeNodeData
---@field y number
---@field height number
---@field indent number

---@param list SkillUpRecipeRowItem[]
---@param item SkillUpRecipeRowItem
local function PushItem(list, item)
	list[#list + 1] = item
end

---@param frame Frame
---@return table[]
local function SnapshotPoints(frame)
	local saved = {}
	for index = 1, frame:GetNumPoints() do
		saved[index] = { frame:GetPoint(index) }
	end
	return saved
end

---@param frame Frame
---@param points table[]
local function RestorePoints(frame, points)
	frame:ClearAllPoints()
	for _, point in ipairs(points) do
		frame:SetPoint(unpack(point))
	end
end

---@param frame Frame?
---@param enabled boolean
local function SetMouse(frame, enabled)
	if not frame then
		return
	end
	if frame.EnableMouse then
		frame:EnableMouse(enabled)
	end
	if frame.SetMouseMotionEnabled then
		frame:SetMouseMotionEnabled(enabled)
	end
end

---@param bar SkillUpScrollBar
---@param enabled boolean
local function SetNativeScrollBarEnabled(bar, enabled)
	bar:SetAlpha(enabled and 1 or 0)
	SetMouse(bar, enabled)
	SetMouse(bar.Back, enabled)
	SetMouse(bar.Forward, enabled)
	if bar.Track then
		SetMouse(bar.Track, enabled)
		SetMouse(bar.Track.Thumb, enabled)
	end
end

---@param row SkillUpRecipeRow
---@param enabled boolean
local function SetNativeRowMouse(row, enabled)
	SetMouse(row, enabled)
	SetMouse(row.SkillUps, enabled)
	SetMouse(row.LockedIcon, enabled)
	if ns.SetRecipeRowInView then
		ns.SetRecipeRowInView(row, enabled)
	end
end

---@param row SkillUpRecipeRow
---@param anchor Frame
---@param indent number
---@param y number
local function AnchorNativeRow(row, anchor, indent, y)
	local point, parent, relPoint, oldX, oldY = row:GetPoint(1)
	if point == "TOPLEFT" and parent == anchor and relPoint == "TOPLEFT" and oldX == indent and oldY == y then
		return
	end
	row:ClearAllPoints()
	row:SetPoint("TOPLEFT", anchor, "TOPLEFT", indent, y)
	row:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", 0, y)
end

---@param plan SkillUpRecipeListPlan
---@param list SkillUpRecipeNodeData[]
---@return boolean
local function HasCollapsedEntry(plan, list)
	for _, data in ipairs(list) do
		if plan.collapsedData[data] then
			return true
		end
	end
	return false
end

---@param source SkillUpTreeProvider
---@param plan SkillUpRecipeListPlan
---@return SkillUpRecipeRowItem[]?, table<SkillUpTreeNode, SkillUpRecipeRowItem>?, SkillUpRecipeRowItem[]?, number
local function BuildItems(source, plan)
	if plan.mode == "native" then
		return nil, nil, nil, 0
	end
	if plan.mode == "flat" then
		if HasCollapsedEntry(plan, plan.learned) or HasCollapsedEntry(plan, plan.unlearned) then
			return nil, nil, nil, 0
		end
	elseif HasCollapsedEntry(plan, plan.unlearned) then
		return nil, nil, nil, 0
	end

	---@type SkillUpRecipeRowItem[]
	local items = {}
	---@type table<SkillUpTreeNode, SkillUpRecipeRowItem>
	local byNode = {}
	---@type SkillUpRecipeRowItem[]
	local addonItems = {}

	local function AppendUnlearned(hasLearned)
		if #plan.unlearned == 0 then
			return
		end
		local divider = {
			kind = "divider",
			y = 0,
			height = hasLearned and 70 or 30,
			indent = 0,
		}
		PushItem(items, divider)
		PushItem(addonItems, divider)
		for _, data in ipairs(plan.unlearned) do
			local info = data.recipeInfo
			if info and info.skillUpUnlearned then
				local item = { kind = "unlearned", data = data, y = 0, height = ROW_HEIGHT, indent = 0 }
				PushItem(items, item)
				PushItem(addonItems, item)
			else
				local node = plan.nodeByData[data]
				if node then
					local item = { kind = "native", node = node, y = 0, height = ROW_HEIGHT, indent = 0 }
					PushItem(items, item)
					byNode[node] = item
				end
			end
		end
	end

	if plan.mode == "flat" then
		for _, data in ipairs(plan.learned) do
			local node = plan.nodeByData[data]
			if node then
				local item = { kind = "native", node = node, y = 0, height = ROW_HEIGHT, indent = 0 }
				PushItem(items, item)
				byNode[node] = item
			end
		end
		AppendUnlearned(#plan.learned > 0)
	else
		local learnedCount = 0
		---@param parentNode SkillUpTreeNode
		---@param depth integer
		local function Walk(parentNode, depth)
			local children, lastLearned = parentNode:GetNodes(), 0
			for index, child in ipairs(children) do
				local info = child:GetData().recipeInfo
				if (info and info.learned) or (not info and ns.HasLearnedRecipe(child)) then
					lastLearned = index
				end
			end
			for index, child in ipairs(children) do
				local data = child:GetData()
				if data.recipeInfo and data.recipeInfo.learned then
					learnedCount = learnedCount + 1
					local item =
						{ kind = "native", node = child, y = 0, height = ROW_HEIGHT, indent = depth * INDENT_STEP }
					PushItem(items, item)
					byNode[child] = item
				elseif data.categoryInfo then
					if ns.HasLearnedRecipe(child) then
						local item = {
							kind = "native",
							node = child,
							y = 0,
							height = CATEGORY_HEIGHT,
							indent = depth * INDENT_STEP,
						}
						PushItem(items, item)
						byNode[child] = item
						if not (child.IsCollapsed and child:IsCollapsed()) then
							Walk(child, depth + 1)
						end
					end
				elseif data.isDivider and index < lastLearned then
					PushItem(items, { kind = "spacer", y = 0, height = data.dividerHeight or 30, indent = 0 })
				elseif data.topPadding then
					PushItem(items, { kind = "spacer", y = 0, height = TOP_PADDING_HEIGHT, indent = 0 })
				elseif data.bottomPadding then
					PushItem(items, { kind = "spacer", y = 0, height = BOTTOM_PADDING_HEIGHT, indent = 0 })
				end
			end
		end
		Walk(source:GetRootNode(), 0)
		AppendUnlearned(learnedCount > 0)
	end

	local y = 0
	for _, item in ipairs(items) do
		item.y = y
		y = y + item.height + ROW_SPACING
	end
	local totalHeight = #items > 0 and (y - ROW_SPACING) or 0
	return items, byNode, addonItems, totalHeight
end

---@param button SkillUpUnlearnedRow
local function UpdateUnlearnedSelection(button)
	local info = button.data and button.data.recipeInfo
	local selectedID = ns.PreviewRecipeID and ns.PreviewRecipeID()
	local active = info ~= nil and selectedID ~= nil and info.recipeID == selectedID
	button.Selection:SetShown(active)
	button.Hover:SetShown(not active)
end

---@param button SkillUpUnlearnedRow
---@param width number
local function FitUnlearnedRow(button, width)
	local data = button.data
	local info = data and data.recipeInfo
	local entry = info and info.skillUpUnlearned
	if not (info and entry) then
		return
	end
	local available = math.max(1, width - UNLEARNED_LABEL_LEFT - 4)
	button.Label:SetText(info.name)
	local nameWidth = math.max(1, math.min(button.Label:GetUnboundedStringWidth(), available))
	button.Label:SetWidth(nameWidth)
	local remaining = available - nameWidth - 4
	local source = ns.LearnSourceText(entry)
	if source and remaining > 0 then
		button.Source:SetText(source)
		if button.Source:GetUnboundedStringWidth() <= remaining then
			button.Source:Show()
			return
		end
	end
	button.Source:Hide()
end

---@param page SkillUpCraftingPage
---@param recipeList SkillUpRecipeList
---@return SkillUpRecipeRowsController
function ns.AttachRecipeRows(page, recipeList)
	local box = recipeList.ScrollBox
	local nativeScrollBar = recipeList.ScrollBar
	local origClip = recipeList:DoesClipChildren()
	local origBoxPoints = SnapshotPoints(box)
	local callbackOwner = {}

	-- Addon-owned frame used only as a one-shot next-frame flush; its OnUpdate stays nil while idle.
	local driver = CreateFrame("Frame", nil, recipeList)

	-- Clipped viewport for SkillUp's own unlearned rows and divider. Mouse clicks pass through to native rows.
	local viewport = CreateFrame("Frame", nil, recipeList)
	viewport:SetPoint("TOPLEFT", recipeList, "TOPLEFT", BOX_LEFT, BOX_TOP)
	viewport:SetPoint("BOTTOMRIGHT", recipeList, "BOTTOMRIGHT", BOX_RIGHT, BOX_BOTTOM)
	viewport:SetClipsChildren(true)
	viewport:SetFrameLevel(box:GetFrameLevel() + 2)
	viewport:EnableMouse(false)
	viewport:EnableMouseWheel(true)

	local scrollBar = CreateFrame("EventFrame", nil, recipeList, "MinimalScrollBar") --[[@as SkillUpScrollBar]]
	scrollBar:SetPoint("TOPLEFT", recipeList, "TOPRIGHT", BOX_RIGHT, BOX_TOP)
	scrollBar:SetPoint("BOTTOMLEFT", recipeList, "BOTTOMRIGHT", BOX_RIGHT, BOX_BOTTOM)
	scrollBar:SetFrameLevel(box:GetFrameLevel() + 5)
	scrollBar:SetHideIfUnscrollable(true)
	scrollBar:Hide()

	local divider = CreateFrame("Frame", nil, viewport, "ProfessionsRecipeListDividerTemplate")
	divider:Hide()

	---@type SkillUpUnlearnedRow[]
	local unlearnedPool = {}
	---@type table<SkillUpRecipeRow, table[]>
	local nativePoints = setmetatable({}, { __mode = "k" })
	---@type table<SkillUpRecipeRow, true>
	local touchedRows = setmetatable({}, { __mode = "k" })

	local active = false
	local flushPending = false
	local planDirty = true
	local syncingScrollBar = false
	---@type number?
	local stretchedExtent
	local scrollOffset = 0
	local maxScroll = 0
	local totalHeight = 0
	local lastWidth = recipeList:GetWidth() or 0
	local lastHeight = recipeList:GetHeight() or 0
	local lastResetKey
	---@type SkillUpRecipeRowItem[]?
	local items
	---@type table<SkillUpTreeNode, SkillUpRecipeRowItem>?
	local itemByNode
	---@type SkillUpRecipeRowItem[]?
	local addonItems

	---@param button SkillUpUnlearnedRow
	local function OnUnlearnedEnter(button)
		local data = button.data
		if not (data and data.recipeInfo) then
			return
		end
		if ns.db.showTooltip then
			ns.ShowRecipeTooltip(ns, button --[[@as SkillUpRecipeRow]], data)
		elseif button.Label:IsTruncated() then
			local tooltip = ns.OwnTooltip(button, "ANCHOR_RIGHT")
			GameTooltip_AddHighlightLine(tooltip, data.recipeInfo.name)
			tooltip:Show()
		end
	end

	---@param button SkillUpUnlearnedRow
	local function OnUnlearnedClick(button)
		local info = button.data and button.data.recipeInfo
		if not info or ns.GamepadUI() or ForeverCore.ProfessionTabs.Selected() then
			return
		end
		if IsModifiedClick() then
			ns.HandleRecipeShortcut(info)
			return
		end
		ns.HideOwnedTooltip(button)
		ns.ShowUnlearnedRecipePreview(page, info.recipeID, info.name)
	end

	---@param index integer
	---@return SkillUpUnlearnedRow
	local function AcquireUnlearnedRow(index)
		local button = unlearnedPool[index]
		if button then
			return button
		end
		button = CreateFrame("Button", nil, viewport) --[[@as SkillUpUnlearnedRow]]
		button:SetHeight(ROW_HEIGHT)
		button:EnableMouse(true)
		button:RegisterForClicks("LeftButtonUp")
		button.Hover = button:CreateTexture(nil, "HIGHLIGHT")
		button.Hover:SetAllPoints()
		button.Hover:SetColorTexture(1, 1, 1, 0.1)
		button.Selection = button:CreateTexture(nil, "OVERLAY", nil, 2)
		button.Selection:SetAtlas("Professions_Recipe_Active", true)
		button.Selection:SetPoint("CENTER", button, "CENTER", 0, -1)
		button.Selection:Hide()
		button.Label = button:CreateFontString(nil, "OVERLAY", "GameFontHighlight_NoShadow")
		button.Label:SetJustifyH("LEFT")
		button.Label:SetWordWrap(false)
		button.Label:SetPoint("LEFT", button, "LEFT", UNLEARNED_LABEL_LEFT, 0)
		button.Label:SetTextColor(GRAY_FONT_COLOR:GetRGB())
		button.Source = button:CreateFontString(nil, "OVERLAY", "GameFontHighlight_NoShadow")
		button.Source:SetJustifyH("RIGHT")
		button.Source:SetPoint("RIGHT", button, "RIGHT", -4, 0)
		button.Source:SetTextColor(GRAY_FONT_COLOR:GetRGB())
		button:SetScript("OnEnter", OnUnlearnedEnter)
		button:SetScript("OnLeave", ns.HideOwnedTooltip)
		button:SetScript("OnHide", ns.HideOwnedTooltip)
		button:SetScript("OnClick", OnUnlearnedClick)
		unlearnedPool[index] = button
		return button
	end

	local function HideAddonRows()
		divider:Hide()
		for _, button in ipairs(unlearnedPool) do
			button.data = nil
			button:Hide()
		end
	end

	---@param row SkillUpRecipeRow
	local function ParkNativeRow(row)
		AnchorNativeRow(row, box, 0, OFFSCREEN_Y)
		row:SetAlpha(0)
		row:SetHitRectInsets(0, 0, 0, 0)
		SetNativeRowMouse(row, false)
		ns.HideOwnedTooltip(row)
	end

	local function ViewportHeight()
		return math.max(1, (recipeList:GetHeight() or 0) + BOX_TOP - BOX_BOTTOM)
	end

	local function SyncScrollBar()
		local vh = ViewportHeight()
		maxScroll = math.max(0, totalHeight - vh)
		scrollOffset = math.max(0, math.min(scrollOffset, maxScroll))
		local visiblePct = totalHeight > 0 and math.min(1, vh / totalHeight) or 1
		local panPct = maxScroll > 0 and math.min(1, WHEEL_STEP / maxScroll) or 0
		syncingScrollBar = true
		scrollBar:SetPanExtentPercentage(panPct)
		scrollBar:SetVisibleExtentPercentage(visiblePct)
		scrollBar:SetScrollAllowed(maxScroll > 0)
		scrollBar:SetScrollPercentage(maxScroll > 0 and (scrollOffset / maxScroll) or 0, true)
		syncingScrollBar = false
	end

	local function LayoutRows()
		if not (active and itemByNode) then
			return
		end
		local vh = ViewportHeight()
		local scrollTarget = box:GetScrollTarget()
		box:ForEachFrame(function(row, node)
			local _, rel = row:GetPoint(1)
			if rel == scrollTarget then
				nativePoints[row] = SnapshotPoints(row)
			end
			touchedRows[row] = true
			local item = itemByNode[node]
			if not item then
				ParkNativeRow(row)
				return
			end
			local relTop = item.y - scrollOffset
			local relBottom = relTop + item.height
			if relBottom <= 0 or relTop >= vh then
				ParkNativeRow(row)
				return
			end
			AnchorNativeRow(row, box, item.indent, -relTop)
			row:SetAlpha(1)
			row:SetHitRectInsets(0, 0, math.max(0, -relTop), math.max(0, relBottom - vh))
			SetNativeRowMouse(row, true)
		end)

		local used = 0
		local dividerShown = false
		local vpWidth = viewport:GetWidth() or math.max(1, (recipeList:GetWidth() or 0) - BOX_LEFT + BOX_RIGHT)
		for _, item in ipairs(addonItems or {}) do
			local relTop = item.y - scrollOffset
			local relBottom = relTop + item.height
			if relBottom > 0 and relTop < vh then
				if item.kind == "divider" then
					dividerShown = true
					divider:ClearAllPoints()
					divider:SetPoint("TOPLEFT", viewport, "TOPLEFT", 0, -relTop)
					divider:SetPoint("TOPRIGHT", viewport, "TOPRIGHT", 0, -relTop)
					divider:SetHeight(item.height)
					divider:Show()
				elseif item.kind == "unlearned" then
					used = used + 1
					local button = AcquireUnlearnedRow(used)
					button.data = item.data
					button:ClearAllPoints()
					button:SetPoint("TOPLEFT", viewport, "TOPLEFT", 0, -relTop)
					button:SetPoint("TOPRIGHT", viewport, "TOPRIGHT", 0, -relTop)
					button:SetHitRectInsets(0, 0, math.max(0, -relTop), math.max(0, relBottom - vh))
					FitUnlearnedRow(button, vpWidth)
					UpdateUnlearnedSelection(button)
					button:Show()
				end
			end
		end
		if not dividerShown then
			divider:Hide()
		end
		for index = used + 1, #unlearnedPool do
			unlearnedPool[index].data = nil
			unlearnedPool[index]:Hide()
		end

		if recipeList.NoResultsText then
			recipeList.NoResultsText:SetAlpha((items and #items > 0) and 0 or 1)
		end
	end

	local function Deactivate()
		if not active then
			return
		end
		active = false
		stretchedExtent = nil
		items, itemByNode, addonItems = nil, nil, nil
		totalHeight, maxScroll, scrollOffset = 0, 0, 0
		recipeList:SetClipsChildren(origClip)
		RestorePoints(box, origBoxPoints)
		SetNativeScrollBarEnabled(nativeScrollBar, true)
		if recipeList.NoResultsText then
			recipeList.NoResultsText:SetAlpha(1)
		end
		scrollBar:Hide()
		HideAddonRows()
		for row in pairs(touchedRows) do
			row:SetAlpha(1)
			row:SetHitRectInsets(0, 0, 0, 0)
			SetNativeRowMouse(row, true)
			local saved = nativePoints[row]
			if saved then
				RestorePoints(row, saved)
			end
			touchedRows[row] = nil
		end
	end

	---@return string
	local function ResetKey()
		local base = C_TradeSkillUI.GetBaseProfessionInfo()
		local line = base and base.professionID or 0
		local search = C_TradeSkillUI.GetRecipeItemNameFilter() or ""
		return ("%s|%s|%s|%s"):format(tostring(line), search, tostring(ns.db.sortMode), tostring(ns.db.buffsOnly))
	end

	local function Refresh()
		if not recipeList:IsVisible() then
			return
		end
		local source = box:GetDataProvider()
		if not (source and source.GetRootNode) then
			Deactivate()
			return
		end
		if not ns.MayReorderRecipeList() then
			Deactivate()
			return
		end

		local key = ResetKey()
		if key ~= lastResetKey then
			lastResetKey = key
			scrollOffset = 0
			planDirty = true
		end

		if planDirty or not items then
			planDirty = false
			local ok, plan = pcall(ns.PlanRecipeList, source, ns.SkillContext())
			if not ok then
				ns.ReportRecipeListFailure(plan)
				Deactivate()
				return
			end
			---@cast plan SkillUpRecipeListPlan
			items, itemByNode, addonItems, totalHeight = BuildItems(source, plan)
		end

		if not (items and itemByNode) then
			Deactivate()
			return
		end

		if not active then
			active = true
			recipeList:SetClipsChildren(true)
			SetNativeScrollBarEnabled(nativeScrollBar, false)
		end

		local vh = ViewportHeight()
		local neededExtent = math.max(vh, (box:GetDerivedExtent() or 0) + 2)
		if stretchedExtent ~= neededExtent then
			stretchedExtent = neededExtent
			box:ClearAllPoints()
			box:SetPoint("TOPLEFT", recipeList, "TOPLEFT", BOX_LEFT, BOX_TOP)
			box:SetPoint("BOTTOMRIGHT", recipeList, "TOPRIGHT", BOX_RIGHT, BOX_TOP - neededExtent)
		end

		SyncScrollBar()
		LayoutRows()
	end

	local function ScheduleFlush()
		if flushPending or not recipeList:IsVisible() then
			return
		end
		flushPending = true
		driver:SetScript("OnUpdate", function()
			driver:SetScript("OnUpdate", nil)
			flushPending = false
			Refresh()
		end)
	end

	---@param offset number
	---@param fromScrollBar? boolean
	local function SetScrollOffset(offset, fromScrollBar)
		local clamped = math.max(0, math.min(offset, maxScroll))
		if math.abs(clamped - scrollOffset) < 0.01 then
			return
		end
		scrollOffset = clamped
		if not fromScrollBar then
			SyncScrollBar()
		end
		LayoutRows()
	end

	---@param _ Frame
	---@param delta number
	local function OnWheel(_, delta)
		if not active or maxScroll <= 0 then
			return
		end
		SetScrollOffset(scrollOffset - delta * WHEEL_STEP, false)
	end

	box:HookScript("OnMouseWheel", OnWheel)
	viewport:SetScript("OnMouseWheel", OnWheel)
	scrollBar:RegisterCallback("OnScroll", function(_, percentage)
		if syncingScrollBar or not active then
			return
		end
		SetScrollOffset(percentage * maxScroll, true)
	end, callbackOwner)

	-- ScrollBox fires OnUpdate/OnLayout whenever Blizzard runs Update/FullUpdate (new rows, collapse toggle, resize).
	box:RegisterCallback("OnUpdate", ScheduleFlush, callbackOwner)
	box:RegisterCallback("OnLayout", function()
		planDirty = true
		ScheduleFlush()
	end, callbackOwner)
	ScrollUtil.AddReleasedFrameCallback(box, function(_, row)
		if touchedRows[row] then
			row:SetAlpha(1)
			row:SetHitRectInsets(0, 0, 0, 0)
			SetNativeRowMouse(row, true)
			touchedRows[row] = nil
		end
		nativePoints[row] = nil
		if active then
			ScheduleFlush()
		end
	end, callbackOwner)

	recipeList:HookScript("OnSizeChanged", function(_, width, height)
		if width == lastWidth and height == lastHeight then
			return
		end
		local widthChanged = width ~= lastWidth
		lastWidth, lastHeight = width, height
		if active and widthChanged then
			ns.RedecorateRecipeList()
		end
		ScheduleFlush()
	end)
	recipeList:HookScript("OnShow", function()
		planDirty = true
		ScheduleFlush()
	end)
	recipeList:HookScript("OnHide", function()
		if flushPending then
			driver:SetScript("OnUpdate", nil)
			flushPending = false
		end
	end)

	ns.WhenStale("previewSelection", function()
		if not active then
			return
		end
		for _, button in ipairs(unlearnedPool) do
			if button:IsShown() then
				UpdateUnlearnedSelection(button)
			end
		end
	end)

	return {
		OnProviderChanged = function()
			planDirty = true
			ScheduleFlush()
		end,
		OnFrameChanged = function()
			ScheduleFlush()
		end,
		Invalidate = function()
			planDirty = true
			ScheduleFlush()
		end,
	}
end
