-- The recipe list plan sorts and filters the client's own tree for UI/RecipeRows.lua to lay out.
local function noop() end
local searchText
local function tree(data)
	local nodes = {}
	local branch = {}
	function branch.Insert(_, value)
		local child = tree(value)
		nodes[#nodes + 1] = child
		return child
	end
	function branch.GetData()
		return data
	end
	function branch.GetNodes()
		return nodes
	end
	function branch:GetRootNode()
		return self
	end
	return branch
end
local ns = {
	L = {},
	db = { sortMode = "skill", unlearnedSortMode = "skill", wideRecipeList = true },
	Model = {
		Get = function(id)
			return { id }
		end,
	},
	SkillContext = noop,
	GamepadUI = function()
		return false
	end,
	Readable = function(value)
		return value
	end,
	Print = function(msg)
		error(msg)
	end,
	SetOption = function()
		error("unexpected sort failure")
	end,
}
-- The range start the list sorts by: the recipe's learn skill, as Core/Plan.lua's RangeThresholds gives it
-- (#519). A recipe with no known source keeps the data's first threshold.
local learnedAt = {}
ns.RangeThresholds = function(_, id)
	local t = ns.Model.Get(id)
	local learnAt = learnedAt[id] or 0
	if not t or learnAt <= t[1] then
		return t
	end
	return { learnAt, t[2], t[3], t[4] }
end
local linkedView = false
local gamepad = false
local env = setmetatable({
	C_TradeSkillUI = {
		IsTradeSkillLinked = function()
			return linkedView
		end,
		IsTradeSkillGuild = function()
			return false
		end,
		GetRecipeItemNameFilter = function()
			return searchText
		end,
	},
	strlower = string.lower,
	strfind = string.find,
	strcmputf8i = function(a, b)
		if a == b then
			return 0
		end
		return a < b and -1 or 1
	end,
}, { __index = _G })
setfenv(assert(loadfile("UI/RecipeList.lua")), env)("SkillUpForever", ns)
ns.GamepadUI = function()
	return gamepad
end

local function IDs(list)
	local ids = {}
	for index, data in ipairs(list) do
		ids[index] = data.recipeInfo.recipeID
	end
	return table.concat(ids, ",")
end

local input = tree()
input:Insert({ recipeInfo = { recipeID = 30, learned = true } })
input:Insert({ recipeInfo = { recipeID = 10, learned = true } })
local ctx = {}
local plan = ns.PlanRecipeList(input, ctx)
assert(plan.mode == "flat", "a chosen sort plans the flat list")
assert(IDs(plan.learned) == "10,30", "the skill sort orders the learned recipes")
assert(#plan.unlearned == 0, "no unlearned recipes are added")
ns.db.sortMode = "blizzard"
plan = ns.PlanRecipeList(input, ctx)
assert(plan.mode == "native", "default sort keeps the client's own order")
assert(IDs(plan.learned) == "30,10", "in the client's own order")

-- Newest recipes first: the skill range start descending, learned recipes only, with the unlearned ones
-- still in their own list.
local skills = { [10] = 50, [20] = 75, [30] = 25, [40] = 100 }
ns.Model.Get = function(id)
	local skill = skills[id] or 0
	return { skill, skill + 70, skill + 85, skill + 100 }
end
ns.SkillContext = function()
	return {}
end
ns.UnlearnedRecipes = function()
	return {}
end
ns.db.showUnlearned = true
ns.db.unlearnedSortMode = "skill"
local newest = tree()
newest:Insert({ recipeInfo = { recipeID = 10, name = "Ten", learned = true } })
newest:Insert({ recipeInfo = { recipeID = 20, name = "Twenty", learned = true } })
newest:Insert({ recipeInfo = { recipeID = 30, name = "Thirty", learned = true } })
newest:Insert({ recipeInfo = { recipeID = 40, name = "Forty", learned = false } })
ns.db.sortMode = "newest"
plan = ns.PlanRecipeList(newest, ctx)
assert(plan.mode == "flat", "newest sort plans the flat list")
assert(IDs(plan.learned) == "20,10,30", "the highest skill range start comes first")
assert(#plan.unlearned == 1 and plan.unlearned[1].recipeInfo.recipeID == 40, "the unlearned recipe stays unlearned")
assert(plan.unlearned[1].recipeInfo.learned == false, "and is marked unlearned")

-- #519: the start is where the recipe is learned, so one the client starts at 1 but a trainer teaches at 60
-- comes before one that starts at 40.
ns.Model.Get = function(id)
	local skill = skills[id] or 0
	return { skill, skill + 100, skill + 120, skill + 150 }
end
skills[50], skills[60] = 1, 40
learnedAt[50], learnedAt[60] = 60, 40
local late = tree()
late:Insert({ recipeInfo = { recipeID = 60, name = "Sixty", learned = true } })
late:Insert({ recipeInfo = { recipeID = 50, name = "Fifty", learned = true } })
plan = ns.PlanRecipeList(late, ctx)
assert(IDs(plan.learned) == "50,60", "the recipe learned at 60 comes before the one learned at 40")

-- The client's search filters the bundled unlearned recipes in a sorted list too: only a matching added
-- recipe follows the learned ones, no match leaves the client's rows, and clearing it brings both back.
ns.UnlearnedRecipes = function()
	return {
		{ recipeID = 70, name = "Potion of Speed", kind = "trainer", skill = 90, thresholds = { 1, 25, 50, 75 } },
		{ recipeID = 80, name = "Elixir of Might", kind = "trainer", skill = 95, thresholds = { 1, 25, 50, 75 } },
	}
end
local searched = tree()
searched:Insert({ recipeInfo = { recipeID = 10, name = "Ten", learned = true } })
searchText = "POTION"
plan = ns.PlanRecipeList(searched, ctx)
assert(IDs(plan.learned) == "10", "the learned recipe stays")
assert(
	#plan.unlearned == 1 and plan.unlearned[1].recipeInfo.recipeID == 70,
	"the added recipe whose name matches stays"
)
searchText = "missing"
plan = ns.PlanRecipeList(searched, ctx)
assert(IDs(plan.learned) == "10" and #plan.unlearned == 0, "no match leaves only the client's rows")
searchText = ""
plan = ns.PlanRecipeList(searched, ctx)
assert(#plan.unlearned == 2, "clearing the search brings both added recipes back")
searchText = nil
-- Learned and unlearned recipes can use opposing skill orders.
ns.db.sortMode, ns.db.unlearnedSortMode = "skill", "newest"
ns.Model.Get = function(id)
	return { id == 10 and 90 or id == 20 and 20 or id == 70 and 90 or id == 80 and 20 or 0, 100, 100, 100 }
end
local split = tree()
split:Insert({ recipeInfo = { recipeID = 10, name = "Learned expensive", learned = true } })
split:Insert({ recipeInfo = { recipeID = 20, name = "Learned cheap", learned = true } })
plan = ns.PlanRecipeList(split, ctx)
assert(IDs(plan.learned) == "20,10", "learned recipes retain their selected sort")
assert(IDs(plan.unlearned) == "70,80", "unlearned recipes use their independent sort key")

-- Blizzard mode retains learned categories while sorting native unlearned rows,
-- even when the bundle has no missing recipes to add.
ns.db.sortMode, ns.db.unlearnedSortMode = "blizzard", "skill"
ns.db.showUnlearned = false -- this controls bundle additions, not the native rows already present
ns.UnlearnedRecipes = function()
	return {}
end
local categorized = tree()
local category = categorized:Insert({ categoryInfo = { name = "Native category" } })
category:Insert({ recipeInfo = { recipeID = 10, name = "Learned first", learned = true } })
category:Insert({ recipeInfo = { recipeID = 20, name = "Learned second", learned = true } })
category:Insert({ isDivider = true, dividerHeight = 70 })
category:Insert({ recipeInfo = { recipeID = 70, name = "Unlearned high", learned = false } })
category:Insert({ recipeInfo = { recipeID = 80, name = "Unlearned low", learned = false } })
plan = ns.PlanRecipeList(categorized, ctx)
assert(plan.mode == "categories", "native learned categories stay")
assert(IDs(plan.learned) == "10,20", "native learned ordering stays")
assert(IDs(plan.unlearned) == "80,70", "native unlearned rows use ascending independent skill")
ns.db.unlearnedSortMode = "newest"
plan = ns.PlanRecipeList(categorized, ctx)
assert(IDs(plan.unlearned) == "70,80", "changing unlearned order sorts native rows again")

-- Profit is net per craft, including grey recipes, with unknowns last.
ns.db.sortMode = "profit"
ns.NetCost = function(id)
	return ({ [10] = -200, [20] = -500, [30] = 100 })[id]
end
local profits = tree()
for _, id in ipairs({ 10, 30, 40, 20 }) do
	profits:Insert({ recipeInfo = { recipeID = id, name = tostring(id), learned = true, canSkillUp = id ~= 20 } })
end
plan = ns.PlanRecipeList(profits, ctx)
assert(IDs(plan.learned) == "20,10,30,40", "profit orders every learned recipe, grey included, unknown last")

-- A linked or guild window keeps the client's own list: SkillUp's rows open recipes in this character's profession.
linkedView = true
assert(ns.MayReorderRecipeList() == false, "a linked profession keeps the client's list")
linkedView = false
assert(ns.MayReorderRecipeList() == true, "an own profession may reorder")
gamepad = true
assert(ns.MayReorderRecipeList() == false, "the gamepad interface keeps the client's list")
gamepad = false

print("recipelist_spec: plan sort, newest first, search, unlearned ordering, profit and reorder guard passed")
