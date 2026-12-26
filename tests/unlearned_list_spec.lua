-- Run from the repository root: luajit tests/unlearned_list_spec.lua
-- The recipe list's unlearned rows: the setting off leaves the client's order alone; on, the bundle's
-- unlearned recipes follow the learned ones, and one the client already lists is not added twice. The
-- added row shows its source and skill while the recipe preview owns its click.
local Client = dofile("tests/client.lua")
local client = Client.load({
	boot = false,
	data = {
		RecipeData = {
			[20] = { skillLine = 165, reagents = {}, output = { itemID = 100, quantity = 1 } },
			[30] = { skillLine = 165, reagents = {}, output = { itemID = 200, quantity = 1 } },
		},
	},
})
local function noop() end

local function Font()
	local font = { text = "", shown = true }
	function font:SetText(text)
		self.text = text
	end
	function font:SetFormattedText(format, value)
		self.text = string.format(format, value)
	end
	function font:GetStringWidth()
		return #self.text * 6
	end
	-- The string's own width, which a capped value answers with when GetStringWidth reports the truncated one.
	function font:GetUnboundedStringWidth()
		return #self.text * 6
	end
	function font:GetWidth()
		return self.width or 0
	end
	function font:Hide()
		self.shown = false
	end
	function font:Show()
		self.shown = true
	end
	function font:IsShown()
		return self.shown
	end
	function font:SetWidth(width)
		self.width = width
	end
	function font.SetJustifyH() end
	function font.SetTextColor() end
	function font.ClearAllPoints() end
	function font.SetPoint() end
	return font
end

local function Node(data, children)
	local node = { data = data, children = children or {} }
	function node:GetData()
		return self.data
	end
	function node:GetNodes()
		return self.children
	end
	function node:Insert(value)
		local child = Node(value)
		self.children[#self.children + 1] = child
		return child
	end
	return node
end

-- A provider whose Insert appends to its root and returns the new node, as Blizzard's tree does.
local function Provider(nodes)
	local root = Node(nil, nodes or {})
	local provider = { root = root }
	function provider:GetRootNode()
		return self.root
	end
	function provider:Insert(data)
		return self.root:Insert(data)
	end
	return provider
end

local box = {}
function box.RegisterCallback() end
function box.GetDataProvider()
	return nil
end
function box.SetDataProvider()
	error("the client's provider must never be replaced")
end

local recipeList = { ScrollBox = box, FilterDropdown = {}, width = 304, visible = true }
function recipeList:GetWidth()
	return self.width
end
function recipeList:SetWidth(width)
	self.width = width
end
function recipeList:IsVisible()
	return self.visible
end
function recipeList.CreateFontString()
	return Font()
end

local page = { RecipeList = recipeList }
page.Init = noop
local frame = { CraftingPage = page, width = 673, professionInfo = { professionID = 165 } }
function frame:GetWidth()
	return self.width
end
function frame:SetWidth(width)
	self.width = width
end

local onlySkillUps = false
local searchText
local decorate
local itemDataArrived
local previewRows = {}
local ctx = { skillLine = 165, skill = 50, base = 45, modifier = 5 }
local ns = {
	RecipeData = client.ns.RecipeData,
	L = setmetatable({}, {
		__index = function(_, key)
			return key
		end,
	}),
	db = {
		sortMode = "blizzard",
		unlearnedSortMode = "skill",
		wideRecipeList = false,
		showRowText = true,
		showUnlearned = true,
	},
	SkillContext = function()
		return ctx
	end,
	UnlearnedRecipes = function()
		return {
			{ recipeID = 20, name = "Ahead", kind = "trainer", skill = 60, thresholds = { 1, 25, 50, 75 } },
			{
				recipeID = 30,
				name = "Recipe item",
				kind = "scroll",
				skill = 80,
				itemID = 9001,
				thresholds = { 1, 25, 50, 75 },
			},
		}
	end,
	Model = {
		Chance = client.ns.Model.Chance,
		Get = function()
			return { 1, 25, 50, 75 }
		end,
	},
	RangeThresholds = function(_, id)
		local starts = { [10] = 1, [20] = 60, [30] = 80 }
		return { starts[id], 100, 100, 100 }
	end,
	LearnSourceText = function(source)
		local text = source.kind == "trainer" and "Trainer" or "Recipe item"
		if source.skill > 0 then
			text = string.format("%s %d", text, source.skill)
		end
		return text
	end,
	Describe = function()
		return { thresholds = { 1, 25, 50, 75 }, chance = 0.5, perSkillUp = 3 }
	end,
	FormatRow = function()
		return "50%"
	end,
	RowColor = function()
		return { GetRGB = noop }
	end,
	WhenStale = noop,
	RequestItemData = function(itemID)
		client.G.C_Item.RequestLoadItemDataByID(itemID)
	end,
	WhenEvent = function(event, handler)
		if event == "ITEM_DATA_LOAD_RESULT" then
			itemDataArrived = handler
		end
	end,
	GamepadUI = function()
		return false
	end,
	AttachRoute = noop,
	AttachGear = noop,
	AttachAuctionSearch = noop,
	AttachDetailsBar = noop,
	AttachRecipePreview = function()
		return function(row, data)
			previewRows[row] = data
		end
	end,
	AttachRecipeRows = function()
		return { OnProviderChanged = noop, OnFrameChanged = noop, Invalidate = noop }
	end,
	ShowRecipeTooltip = noop,
	Readable = function(value)
		return value
	end,
	Print = function(message)
		error(message)
	end,
	SetSortMode = function()
		error("unexpected sort failure")
	end,
}

local env = setmetatable({
	C_Item = client.G.C_Item,
	ProfessionsFrame = frame,
	Professions = {
		GetHighestLearnedRecipe = function(info)
			return info.learned and info or nil
		end,
	},
	C_TradeSkillUI = {
		IsTradeSkillLinked = function()
			return false
		end,
		IsTradeSkillGuild = function()
			return false
		end,
		GetCraftableCount = function()
			return 0
		end,
		GetOnlyShowSkillUpRecipes = function()
			return onlySkillUps
		end,
		GetRecipeItemLevelFilter = client.G.C_TradeSkillUI.GetRecipeItemLevelFilter,
		GetRecipeItemNameFilter = function()
			return searchText
		end,
		GetAllRecipeIDs = function()
			return { 10 }
		end,
		GetRecipeInfo = function(recipeID)
			return recipeID == 10 and { recipeID = 10, name = "Learned", learned = true } or nil
		end,
	},
	UIParent = {
		GetWidth = function()
			return 1920
		end,
	},
	InCombatLockdown = function()
		return false
	end,
	ScrollUtil = {
		AddReleasedFrameCallback = noop,
		AddInitializedFrameCallback = function(_, fn)
			decorate = fn
		end,
	},
	EventRegistry = { RegisterCallback = noop },
	Menu = { ModifyMenu = noop },
	ScrollBoxConstants = { RetainScrollPosition = true },
	GRAY_FONT_COLOR = { GetRGB = noop },
	HIGHLIGHT_FONT_COLOR = { GetRGB = noop },
	strlower = string.lower,
	strfind = string.find,
	hooksecurefunc = function()
		error("native recipe methods must stay unhooked")
	end,
}, { __index = _G })

setfenv(assert(loadfile("UI/RecipeList.lua")), env)("SkillUpForever", ns)
ns.AttachRecipeList()

local function IDs(list)
	local ids = {}
	for index, data in ipairs(list) do
		ids[index] = data.recipeInfo.recipeID
	end
	return table.concat(ids, ",")
end

-- The client's provider: a favourites category holding its favourite, then a learned recipe in a category.
local learned = Node({ recipeInfo = { recipeID = 10, name = "Learned", learned = true } })
local favourites = Node({ recipeInfo = { recipeID = 10, name = "Learned", learned = true, favoritesInstance = true } })
local input = Provider({
	Node({ categoryInfo = { name = "Favourites", group = 0, uiOrder = 0 } }, { favourites }),
	Node({ categoryInfo = { name = "Basics", group = 1, uiOrder = 1 } }, {
		Node({ topPadding = true }),
		learned,
		Node({ bottomPadding = true }),
	}),
})

-- Off, the client's own order stands.
ns.db.showUnlearned = false
local plan = ns.PlanRecipeList(input, ctx)
assert(plan.mode == "native" and IDs(plan.learned) == "10", "the setting off leaves the client's order alone")

-- On, the learned recipes stay and the unlearned recipes follow.
ns.db.showUnlearned = true
plan = ns.PlanRecipeList(input, ctx)
assert(plan.mode == "categories", "the setting on keeps the client's categories")
assert(IDs(plan.learned) == "10", "the learned recipe stays")
assert(#plan.unlearned == 2, "two unlearned recipes follow")
assert(IDs(plan.unlearned) == "20,30", "in skill order")
assert(plan.unlearned[1].recipeInfo.learned == false, "it is marked unlearned")
assert(plan.unlearned[1].recipeInfo.skillUpUnlearned.kind == "trainer", "and carries its source")

-- A recipe the client itself lists unlearned is not added again.
local nativeUnlearned = Node({ recipeInfo = { recipeID = 20, name = "Ahead", learned = false } })
local withUnlearned = Provider({
	Node({ categoryInfo = { name = "Unlearned", group = 2, uiOrder = 2 } }, { nativeUnlearned }),
})
ns.UnlearnedRecipes = function()
	return {
		{ recipeID = 20, name = "Ahead", kind = "trainer", skill = 60, thresholds = { 1, 25, 50, 75 } },
		{
			recipeID = 30,
			name = "Recipe item",
			kind = "scroll",
			skill = 80,
			itemID = 9001,
			thresholds = { 1, 25, 50, 75 },
		},
	}
end
plan = ns.PlanRecipeList(withUnlearned, ctx)
assert(#plan.unlearned == 2, "native and bundled unlearned rows share the sorted group")
assert(IDs(plan.unlearned) == "20,30", "the native unlearned recipe appears once in skill order")

-- The client's search filters the recipes the bundle adds, as it filters the client's own rows. A match
-- keeps only the matching added recipe, no match leaves the client's filtered list alone, and clearing the
-- search brings both added recipes back.
searchText = "RECIPE"
plan = ns.PlanRecipeList(input, ctx)
assert(
	#plan.unlearned == 1 and plan.unlearned[1].recipeInfo.recipeID == 30,
	"the added recipe whose name matches stays"
)
searchText = "missing"
plan = ns.PlanRecipeList(input, ctx)
assert(#plan.unlearned == 0, "no matching added recipe leaves the client's rows alone")
searchText = ""
plan = ns.PlanRecipeList(input, ctx)
assert(#plan.unlearned == 2, "clearing the search brings both added recipes back")
searchText = nil

-- Only the second bundled recipe can still grant a point at this skill.
ns.RangeThresholds = function(_, id)
	return id == 20 and { 60, 65, 65, 70 } or { 80, 85, 90, 100 }
end
ctx.skill = 85
onlySkillUps = true
plan = ns.PlanRecipeList(input, ctx)
assert(
	#plan.unlearned == 1 and plan.unlearned[1].recipeInfo.recipeID == 30,
	"Has skill up excludes grey bundled recipes"
)
ctx.capped = true
plan = ns.PlanRecipeList(input, ctx)
assert(#plan.unlearned == 0, "a capped profession has no bundled recipes that can grant skill")
onlySkillUps, ctx.capped, ctx.skill = false, nil, 50
plan = ns.PlanRecipeList(input, ctx)
assert(#plan.unlearned == 2, "clearing Has skill up brings both bundled recipes back")
ns.RangeThresholds = function(_, id)
	local starts = { [10] = 1, [20] = 60, [30] = 80 }
	return { starts[id], 100, 100, 100 }
end

-- Bounds are the client's parsed search state: N, ~N (+/-2), and N-M.
client.items[100] = { name = "Output A", level = 60 }
client.items[200] = { name = "Output B", level = 52 }
local function CheckLevels(low, high, expected)
	client.recipeItemLevelMin, client.recipeItemLevelMax = low, high
	local planNow = ns.PlanRecipeList(input, ctx)
	assert(IDs(planNow.unlearned) == expected, "numeric bounds " .. low .. "-" .. high)
end
CheckLevels(60, 60, "20")
CheckLevels(70, 70, "")
CheckLevels(58, 62, "20")
CheckLevels(50, 60, "20,30")
client.items[100].level = nil
CheckLevels(60, 60, "")
assert(client.requested[100], "an uncached output requests its client data")
assert(itemDataArrived(999) == nil, "unrelated item data does not rebuild the list")
client.items[100].level = 60
assert(itemDataArrived(100) == "recipeFilter", "the awaited level invalidates the recipe filter")
CheckLevels(60, 60, "20")
client.ns.RecipeData[20].output = false
CheckLevels(60, 60, "")
CheckLevels(0, 0, "20,30")
assert(itemDataArrived(100) == nil, "clearing the filter stops waiting on item levels")

-- Legacy wide-list settings no longer resize the shared host or native list.
ns.db.wideRecipeList = true
recipeList.width, frame.width = 304, 900
ns.PlanRecipeList(input, ctx)
assert(recipeList.width == 304 and frame.width == 900, "the unlearned row changed native list geometry")
recipeList.width, frame.width = 304, 673
ns.PlanRecipeList(input, ctx)
assert(recipeList.width == 304 and frame.width == 673, "at the client's width the list keeps its width")

-- An added recipe has grey source text, no craftable count, and no native click.
local function Row()
	local row = {
		Count = Font(),
		Label = Font(),
		LockedIcon = {
			IsShown = function()
				return false
			end,
		},
		SkillUps = {
			GetWidth = function()
				return 26
			end,
		},
		mouse = true,
		motion = true,
		width = 276,
		texts = {},
	}
	function row:GetWidth()
		return self.width
	end
	function row:GetRight()
		return self.width
	end
	function row.Label.GetLeft()
		return 0
	end
	row.HookScript = function() end
	function row:CreateFontString()
		local text = Font()
		self.texts[#self.texts + 1] = text
		return text
	end
	function row:EnableMouse(value)
		self.mouse, self.motion = value, value
	end
	function row:SetMouseMotionEnabled(value)
		self.motion = value
	end
	function row:GetText()
		return self.texts[#self.texts]
	end
	return row
end
local row = Row()
row.Label.width = 250 -- what the client's Init left the name
row.Label:SetText("Ahead")
decorate(ns, row, {
	GetData = function()
		return {
			recipeInfo = {
				recipeID = 20,
				name = "Ahead",
				learned = false,
				skillUpUnlearned = {
					recipeID = 20,
					name = "Ahead",
					kind = "trainer",
					skill = 60,
					thresholds = { 1, 25, 50, 75 },
				},
			},
		}
	end,
})
-- The Unlearned divider already says the row is not learned, so the row gives its width to the name (#854).
assert(row:GetText().text == "Trainer 60", "the row says only where and at what skill")
assert(row.Label:GetWidth() == #"Ahead" * 6, "the recipe name keeps its own width beside the source text")
assert(row.Count.shown == false, "an unlearned row has no craftable count")
assert(row.mouse == false, "the native recipe row takes no click")
assert(previewRows[row] and previewRows[row].recipeInfo.recipeID == 20, "the preview gets the unlearned record")
assert(row.motion == true, "but still takes mouse motion, so it can show its tooltip")

-- Recycled for a learned recipe, the same row shows the ordinary row text; the row layout restores its mouse state.
local learnedData = { recipeInfo = { recipeID = 10, name = "Learned", learned = true } }
decorate(ns, row, {
	GetData = function()
		return learnedData
	end,
})
assert(row.mouse == false, "decoration leaves the row's mouse state to the row layout")
assert(previewRows[row] == learnedData, "the preview gets the record after a row is recycled")
assert(row.motion == true, "and keeps mouse motion")
assert(row:GetText().text == "50%", "and shows the skill-up text")

-- With the row text off, an unlearned row still says where it is learned.
ns.db.showRowText = false
decorate(ns, row, {
	GetData = function()
		return {
			recipeInfo = {
				recipeID = 30,
				name = "Recipe item",
				learned = false,
				skillUpUnlearned = {
					recipeID = 30,
					name = "Recipe item",
					kind = "scroll",
					skill = 80,
					thresholds = { 1, 25, 50, 75 },
				},
			},
		}
	end,
})
assert(row:GetText().shown and row:GetText().text == "Recipe item 80", "the source stays")
assert(previewRows[row] and previewRows[row].recipeInfo.recipeID == 30, "the preview gets the new unlearned record")

print("unlearned_list_spec: setting, dedupe, width, marker, source and click: ok")
