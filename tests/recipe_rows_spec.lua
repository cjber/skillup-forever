-- Run from the repository root: luajit tests/recipe_rows_spec.lua
-- Focused unit spec for UI/RecipeRows.lua and the sortGameRows attach-time mode lock.
local function noop() end

local function makeRegion()
	local r = {
		shown = true,
		alpha = 1,
		points = {},
		width = 240,
		height = 20,
		text = "",
		mouse = true,
		motion = true,
		hitInsets = { 0, 0, 0, 0 },
		scripts = {},
		hooks = {},
		callbacks = {},
		children = {},
	}
	function r:Show()
		self.shown = true
	end
	function r:Hide()
		self.shown = false
	end
	function r:SetShown(v)
		self.shown = not not v
	end
	function r:IsShown()
		return self.shown
	end
	function r:IsVisible()
		return self.shown
	end
	function r:SetAlpha(a)
		self.alpha = a
	end
	function r:GetAlpha()
		return self.alpha
	end
	function r:ClearAllPoints()
		self.points = {}
	end
	function r:SetPoint(...)
		self.points[#self.points + 1] = { ... }
	end
	function r:GetNumPoints()
		return #self.points
	end
	function r:GetPoint(index)
		local p = self.points[index or 1]
		if p then
			return unpack(p)
		end
	end
	r.SetAllPoints = noop
	function r:SetSize(w, h)
		self.width, self.height = w, h
	end
	function r:SetWidth(w)
		self.width = w
	end
	function r:SetHeight(h)
		self.height = h
	end
	function r:GetWidth()
		return self.width
	end
	function r:GetHeight()
		return self.height
	end
	function r.GetLeft()
		return 0
	end
	function r:GetRight()
		return self.width
	end
	function r:SetText(t)
		self.text = t or ""
	end
	function r:GetText()
		return self.text
	end
	function r:SetFormattedText(fmt, ...)
		self.text = fmt:format(...)
	end
	function r:GetStringWidth()
		return #self.text * 6
	end
	function r:GetUnboundedStringWidth()
		return #self.text * 6
	end
	function r.IsTruncated()
		return false
	end
	r.SetJustifyH = noop
	r.SetWordWrap = noop
	r.SetTextColor = noop
	r.SetColorTexture = noop
	r.SetAtlas = noop
	function r:SetFrameLevel(l)
		self.level = l
	end
	function r:GetFrameLevel()
		return self.level or 1
	end
	function r:SetClipsChildren(v)
		self.clip = not not v
	end
	function r:DoesClipChildren()
		return self.clip == true
	end
	function r:EnableMouse(v)
		self.mouse = not not v
		if not v then
			self.motion = false
		end
	end
	function r:IsMouseEnabled()
		return self.mouse
	end
	function r:SetMouseMotionEnabled(v)
		self.motion = not not v
	end
	function r:IsMouseMotionEnabled()
		return self.motion
	end
	function r:EnableMouseWheel(v)
		self.wheel = not not v
	end
	function r:SetHitRectInsets(l, ri, t, b)
		self.hitInsets = { l, ri, t, b }
	end
	r.RegisterForClicks = noop
	function r.CreateTexture()
		return makeRegion()
	end
	function r.CreateFontString()
		return makeRegion()
	end
	function r:SetScript(name, fn)
		self.scripts[name] = fn
	end
	function r:GetScript(name)
		return self.scripts[name]
	end
	function r:HookScript(name, fn)
		self.hooks[name] = self.hooks[name] or {}
		self.hooks[name][#self.hooks[name] + 1] = fn
	end
	function r:FireHook(name, ...)
		for _, fn in ipairs(self.hooks[name] or {}) do
			fn(self, ...)
		end
	end
	function r:RegisterCallback(event, fn, owner)
		self.callbacks[event] = self.callbacks[event] or {}
		self.callbacks[event][owner or fn] = fn
	end
	function r:FireCallback(event, ...)
		for owner, fn in pairs(self.callbacks[event] or {}) do
			fn(owner, ...)
		end
	end
	-- MinimalScrollBar methods for addon scrollbar stubs.
	function r:SetHideIfUnscrollable(v)
		self.hideIfUnscrollable = v
	end
	function r:SetPanExtentPercentage(v)
		self.panPct = v
	end
	function r:SetVisibleExtentPercentage(v)
		self.visiblePct = v
		if self.hideIfUnscrollable then
			self.shown = v > 0 and v < 1
		end
	end
	function r:SetScrollAllowed(v)
		self.scrollAllowed = v
	end
	function r:SetScrollPercentage(v)
		self.scrollPct = v
	end
	function r:GetScrollPercentage()
		return self.scrollPct or 0
	end
	return r
end

local function makeNode(data)
	local node = { data = data or {}, children = {}, collapsed = false }
	function node:GetData()
		return self.data
	end
	function node:GetNodes()
		return self.children
	end
	function node:Insert(childData)
		local child = makeNode(childData)
		self.children[#self.children + 1] = child
		return child
	end
	function node:IsCollapsed()
		return self.collapsed
	end
	function node:SetCollapsed(v)
		self.collapsed = not not v
	end
	return node
end

local function makeProvider()
	local root = makeNode({})
	local p = {}
	function p.GetRootNode()
		return root
	end
	function p.Insert(_, data)
		return root:Insert(data)
	end
	return p
end

local function makeNativeRow(node, scrollTarget, y)
	local row = makeRegion()
	row.Label = makeRegion()
	row.Count = makeRegion()
	row.LockedIcon = makeRegion()
	row.LockedIcon:Hide()
	row.SkillUps = makeRegion()
	row.SelectedOverlay = makeRegion()
	row:SetPoint("TOPLEFT", scrollTarget, "TOPLEFT", 0, y)
	row:SetPoint("TOPRIGHT", scrollTarget, "TOPRIGHT", 0, y)
	-- Guard against writing any new field onto Blizzard's row table.
	local frozen = {}
	local keys = {}
	for k in pairs(row) do
		keys[k] = true
	end
	return setmetatable(frozen, {
		__index = row,
		__newindex = function(_, k, v)
			if not keys[k] then
				error("wrote new field onto Blizzard row: " .. tostring(k))
			end
			row[k] = v
		end,
	}),
		node
end

local function Harness(dbInit)
	local setDataProviderCalls = 0
	local selectRecipeCalls = 0
	local createdFrames = {}
	local staleHandlers = {}
	local eventHandlers = {}
	local isLinked, isGuild, isGamepad = false, false, false
	local searchFilter = ""
	local previewedID

	local list = makeRegion()
	list:SetSize(300, 140) -- viewportHeight = 140 - 40 = 100
	list.ScrollBar = makeRegion()
	list.ScrollBar.Back = makeRegion()
	list.ScrollBar.Forward = makeRegion()
	list.ScrollBar.Track = makeRegion()
	list.ScrollBar.Track.Thumb = makeRegion()
	list.NoResultsText = makeRegion()

	local scrollTarget = makeRegion()
	local box = makeRegion()
	box:SetPoint("TOPLEFT", list, "TOPLEFT", 8, -35)
	box:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", -20, 5)
	local currentProvider
	local realized = {}
	function box.GetScrollTarget()
		return scrollTarget
	end
	function box.GetDataProvider()
		return currentProvider
	end
	function box:SetDataProvider(p)
		setDataProviderCalls = setDataProviderCalls + 1
		currentProvider = p
		self:FireCallback("OnDataProviderReassigned")
	end
	function box.GetDerivedExtent()
		return #realized * 21
	end
	function box.ForEachFrame(_, fn)
		for _, pair in ipairs(realized) do
			fn(pair[1], pair[2])
		end
	end
	list.ScrollBox = box
	function list.SelectRecipe()
		selectRecipeCalls = selectRecipeCalls + 1
	end

	local ns = {
		L = setmetatable({}, {
			__index = function(_, k)
				return k
			end,
		}),
		db = dbInit,
		RecipeData = {},
		SkillContext = function()
			return { skillLine = 185, skill = 50, max = 75 }
		end,
		GamepadUI = function()
			return isGamepad
		end,
		Readable = function(v)
			return v
		end,
		Describe = function(info)
			return { chance = 1, perSkillUp = info.recipeID * 10 }
		end,
		RangeThresholds = function(_, id)
			return { id, id + 10, id + 20, id + 30 }
		end,
		NetCost = function(id)
			return id * 10
		end,
		FormatRow = function()
			return "100%"
		end,
		RowColor = function()
			return {
				GetRGB = function()
					return 1, 1, 1
				end,
			}
		end,
		LearnSourceText = function(entry)
			return "Trainer (" .. tostring(entry.skill or 1) .. ")"
		end,
		UnlearnedRecipes = function()
			return {
				{ recipeID = 9001, name = "Bundled Stew", skill = 60, thresholds = { 60, 70, 80, 90 } },
			}
		end,
		BuffProfessionLines = function()
			return {}
		end,
		ProfessionSkillLine = function()
			return 185
		end,
		HideOwnedTooltip = noop,
		ShowRecipeTooltip = noop,
		OwnTooltip = function()
			return makeRegion()
		end,
		HandleRecipeShortcut = noop,
		ShowUnlearnedRecipePreview = function(_, id)
			previewedID = id
		end,
		PreviewRecipeID = function()
			return previewedID
		end,
		SetRecipeRowInView = noop,
		AttachRecipePreview = function()
			return noop
		end,
		AttachRoute = noop,
		AttachGear = noop,
		AttachBuffs = noop,
		AttachAuctionSearch = noop,
		AttachDetailsBar = noop,
		SetOption = function(k, v)
			dbInit[k] = v
		end,
		Print = noop,
		WhenEvent = function(ev, fn)
			eventHandlers[ev] = fn
		end,
		WhenStale = function(name, fn)
			staleHandlers[name] = fn
		end,
	}

	local env = setmetatable({
		CreateFrame = function(kind, name, parent, template)
			local f = makeRegion()
			f.kind, f.name, f.parent, f.template = kind, name, parent, template
			createdFrames[#createdFrames + 1] = f
			return f
		end,
		CreateTreeDataProvider = makeProvider,
		ScrollBoxConstants = { RetainScrollPosition = true },
		ScrollUtil = {
			AddInitializedFrameCallback = noop,
			AddReleasedFrameCallback = function(_, fn, owner)
				box:RegisterCallback("OnReleasedFrame", fn, owner)
			end,
		},
		EventRegistry = { RegisterCallback = noop },
		Menu = { ModifyMenu = noop },
		ProfessionsFrame = { CraftingPage = { RecipeList = list }, professionInfo = { professionID = 185 } },
		Professions = {
			GetHighestLearnedRecipe = function(info)
				return info
			end,
		},
		ForeverCore = {
			ProfessionTabs = {
				Selected = function()
					return false
				end,
			},
		},
		C_TradeSkillUI = {
			GetCraftableCount = function()
				return 0
			end,
			GetRecipeItemNameFilter = function()
				return searchFilter
			end,
			GetBaseProfessionInfo = function()
				return { professionID = 185, professionName = "Cooking" }
			end,
			IsTradeSkillLinked = function()
				return isLinked
			end,
			IsTradeSkillGuild = function()
				return isGuild
			end,
		},
		C_Item = { GetItemInfo = noop },
		UnitLevel = function()
			return 60
		end,
		IsModifiedClick = function()
			return false
		end,
		GRAY_FONT_COLOR = {
			GetRGB = function()
				return 0.5, 0.5, 0.5
			end,
		},
		HIGHLIGHT_FONT_COLOR = {
			GetRGB = function()
				return 1, 1, 1
			end,
		},
		strfind = string.find,
		strlower = string.lower,
		strcmputf8i = function(a, b)
			return a < b and -1 or (a > b and 1 or 0)
		end,
	}, { __index = _G })

	setfenv(assert(loadfile("UI/RecipeList.lua")), env)("SkillUpForever", ns)
	setfenv(assert(loadfile("UI/RecipeRows.lua")), env)("SkillUpForever", ns)
	ns.AttachRecipeList()

	local function flush()
		for _, f in ipairs(createdFrames) do
			local onUpdate = f:GetScript("OnUpdate")
			if onUpdate then
				onUpdate(f, 0.016)
			end
		end
	end

	local function activeUpdaters()
		local count = 0
		for _, f in ipairs(createdFrames) do
			if f:GetScript("OnUpdate") then
				count = count + 1
			end
		end
		return count
	end

	local function setNativeProvider(provider, rows)
		currentProvider = provider
		realized = rows
		box:FireCallback("OnDataProviderReassigned")
	end

	return {
		ns = ns,
		list = list,
		box = box,
		scrollTarget = scrollTarget,
		createdFrames = createdFrames,
		flush = flush,
		activeUpdaters = activeUpdaters,
		setNativeProvider = setNativeProvider,
		stale = staleHandlers,
		events = eventHandlers,
		setFlags = function(l, g, gp)
			isLinked, isGuild, isGamepad = l, g, gp
		end,
		counts = function()
			return setDataProviderCalls, selectRecipeCalls
		end,
		previewed = function()
			return previewedID
		end,
	}
end

-- 1. sortGameRows=false is locked at attach time; flipping it mid-session does not switch modes.
do
	local h = Harness({ sortMode = "skill", unlearnedSortMode = "skill", sortGameRows = false })
	local p = makeProvider()
	p:Insert({ recipeInfo = { recipeID = 30, name = "Beta", learned = true } })
	p:Insert({ recipeInfo = { recipeID = 10, name = "Alpha", learned = true } })
	h.ns.db.sortGameRows = true
	h.setNativeProvider(p, {})
	local calls = h.counts()
	assert(calls == 1, "flipping sortGameRows on mid-session still uses provider replacement")
end

-- 2. sortGameRows=true is locked at attach time, never calls SetDataProvider or SelectRecipe,
--    and leaves zero OnUpdate scripts running once settled.
do
	local h = Harness({ sortMode = "skill", unlearnedSortMode = "skill", sortGameRows = true })
	local p = makeProvider()
	local cat = p:Insert({ categoryInfo = { categoryID = 1, name = "Food" } })
	local rows = { { makeNativeRow(cat, h.scrollTarget, 0) } }
	local byID = {}
	for i, id in ipairs({ 80, 20, 60, 10, 50, 30, 70, 40 }) do
		local n = cat:Insert({ recipeInfo = { recipeID = id, name = "Recipe " .. id, learned = true } })
		local r = makeNativeRow(n, h.scrollTarget, -25 - (i - 1) * 21)
		rows[#rows + 1] = { r, n }
		byID[id] = r
	end
	h.ns.db.sortGameRows = false -- changing mid-session must not switch modes
	h.setNativeProvider(p, rows)
	assert(h.activeUpdaters() == 1, "one deferred flush is queued after provider change")
	h.flush()
	assert(h.activeUpdaters() == 0, "driver clears OnUpdate once layout settles (zero per-frame work)")
	local sdpCalls, selCalls = h.counts()
	assert(sdpCalls == 0 and selCalls == 0, "sortGameRows never calls SetDataProvider or SelectRecipe")

	-- Viewport is 100px tall (5 rows fit at y=0,-21,-42,-63,-84; 6th at -105 is offscreen).
	local _, _, _, _, y10 = byID[10]:GetPoint(1)
	local _, _, _, _, y20 = byID[20]:GetPoint(1)
	local _, _, _, _, y50 = byID[50]:GetPoint(1)
	assert(y10 == 0 and y20 == -21 and y50 == -84, "sorted rows are positioned by rank")
	assert(byID[10]:IsMouseEnabled() and byID[10]:GetAlpha() == 1, "in-view row is clickable and visible")
	assert(
		not byID[60]:IsMouseEnabled() and not byID[60]:IsMouseMotionEnabled(),
		"offscreen row disables mouse and hover"
	)
	assert(byID[60]:GetAlpha() == 0, "offscreen row is hidden via alpha")
	assert(not rows[1][1]:IsMouseEnabled() and rows[1][1]:GetAlpha() == 0, "category header is parked in flat sort")

	-- Scrollbar mid-row scroll trims top and bottom hitRectInsets on partially clipped rows.
	local addonBar
	for _, f in ipairs(h.createdFrames) do
		if f.template == "MinimalScrollBar" then
			addonBar = f
		end
	end
	assert(addonBar, "SkillUp creates its own MinimalScrollBar")
	addonBar:FireCallback("OnScroll", 0.5) -- scrollOffset = 33.5px: row 2 (y=21) top-clipped, row 7 (y=126) bottom-clipped
	assert(byID[20].hitInsets[3] > 0, "partially clipped top row trims top hit rect")
	assert(byID[70].hitInsets[4] > 0, "partially clipped bottom row trims bottom hit rect")
	-- Mouse wheel scrolls and clamps cleanly.
	h.box:FireHook("OnMouseWheel", -1) -- clamps at maxScroll = 67
	assert(byID[80]:IsMouseEnabled() and byID[80]:GetAlpha() == 1, "wheel scroll brings bottom row into view")
	assert(not byID[10]:IsMouseEnabled() and byID[10]:GetAlpha() == 0, "wheel scroll parks top rows offscreen")
	-- Scroll past end stays clamped.
	h.box:FireHook("OnMouseWheel", -10)
	local _, _, _, _, y80 = byID[80]:GetPoint(1)
	assert(y80 == -(147 - 67), "scroll clamps cleanly to maxScroll: got " .. tostring(y80))

	-- MayReorder false (linked / guild / gamepad) restores native anchors and scrollbar.
	h.setFlags(true, false, false)
	h.stale.recipeList()
	h.flush()
	assert(h.list.ScrollBar:GetAlpha() == 1, "linked trade skill restores native scrollbar")
	local _, relAfter = byID[80]:GetPoint(1)
	assert(relAfter == h.scrollTarget, "linked trade skill restores native row anchor to ScrollTarget")
	assert(byID[60]:IsMouseEnabled() and byID[60]:GetAlpha() == 1, "native rows regain mouse and alpha on restore")
	h.setFlags(false, false, false)
	h.stale.recipeList()
	h.flush()
	assert(h.list.ScrollBar:GetAlpha() == 0, "returning to own profession resumes SkillUp layout")
end

-- 3. Collapsed categories: collapsed Favourites stays active in flat sort; collapsed real category falls back.
do
	local h = Harness({ sortMode = "skill", unlearnedSortMode = "skill", sortGameRows = true })
	local p = makeProvider()
	local fav = p:Insert({ categoryInfo = { categoryID = -1, name = "Favorites" } })
	fav:SetCollapsed(true)
	fav:Insert({ recipeInfo = { recipeID = 20, name = "Fav Copy", learned = true, favoritesInstance = true } })
	local cat = p:Insert({ categoryInfo = { categoryID = 1, name = "Food" } })
	local n1 = cat:Insert({ recipeInfo = { recipeID = 20, name = "Soup", learned = true } })
	local n2 = cat:Insert({ recipeInfo = { recipeID = 10, name = "Bread", learned = true } })
	local rows = {
		{ makeNativeRow(fav, h.scrollTarget, 0) },
		{ makeNativeRow(cat, h.scrollTarget, -26) },
		{ makeNativeRow(n1, h.scrollTarget, -52) },
		{ makeNativeRow(n2, h.scrollTarget, -73) },
	}
	h.setNativeProvider(p, rows)
	h.flush()
	assert(h.list.ScrollBar:GetAlpha() == 0, "collapsed Favorites category does not block flat sort")
	local _, _, _, _, yBread = rows[4][1]:GetPoint(1)
	assert(yBread == 0, "Bread moves to row 1 even with Favorites collapsed")

	-- Now collapse the real Food category: flat sort falls back cleanly without mutating node:SetCollapsed.
	cat:SetCollapsed(true)
	h.box:FireCallback("OnLayout")
	h.flush()
	assert(cat:IsCollapsed(), "SkillUp never mutates Blizzard's collapsed flag")
	assert(h.list.ScrollBar:GetAlpha() == 1, "collapsed recipe category falls back to the client's own order")
end

-- 4. Blizzard sort + showUnlearned keeps a collapsed learned category header and draws SkillUp's unlearned row.
do
	local h = Harness({ sortMode = "blizzard", unlearnedSortMode = "skill", showUnlearned = true, sortGameRows = true })
	local p = makeProvider()
	local cat = p:Insert({ categoryInfo = { categoryID = 1, name = "Food" } })
	cat:SetCollapsed(true)
	cat:Insert({ recipeInfo = { recipeID = 10, name = "Bread", learned = true } })
	local headerRow = makeNativeRow(cat, h.scrollTarget, 0)
	h.setNativeProvider(p, { { headerRow, cat } })
	h.flush()
	assert(
		h.list.ScrollBar:GetAlpha() == 0,
		"default sort + showUnlearned stays active with a collapsed learned category"
	)
	assert(headerRow:IsMouseEnabled() and headerRow:GetAlpha() == 1, "collapsed learned category header stays visible")
	local unlearnedBtn
	for _, f in ipairs(h.createdFrames) do
		if f.data and f.data.recipeInfo and f.data.recipeInfo.recipeID == 9001 and f:IsShown() then
			unlearnedBtn = f
		end
	end
	assert(unlearnedBtn, "SkillUp draws its own unlearned recipe frame under the collapsed category")
	unlearnedBtn:GetScript("OnClick")(unlearnedBtn)
	assert(h.previewed() == 9001, "clicking SkillUp's unlearned frame opens RecipePreview")
end

print("recipe_rows_spec: ok")
