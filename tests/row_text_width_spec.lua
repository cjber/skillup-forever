-- Run from the repository root: luajit tests/row_text_width_spec.lua
-- Recipe names scale to keep the chance visible alongside the native count.
local function noop() end

local rowCallback
local craftable = 0
local unknown = false
local box = {}
function box.RegisterCallback(_) end
function box.GetDataProvider()
	return nil
end
function box.SetDataProvider(_) end
function box.ForEachFrame(_) end

local recipeList = { ScrollBox = box, width = 304, visible = true }
function recipeList:GetWidth()
	return self.width
end
function recipeList:IsVisible()
	return self.visible
end
function recipeList.CreateFontString()
	return { Hide = noop }
end

local frame = { CraftingPage = { RecipeList = recipeList }, width = 673 }
function frame:GetWidth()
	return self.width
end
function frame:SetWidth(width)
	self.width = width
end

local ns = {
	Art = { Fit = function() end, Icon = function() end },
	L = {},
	db = { showRowText = true },
	Readable = function(value)
		return value
	end,
	GamepadUI = function()
		return false
	end,
	WhenEvent = noop,
	WhenStale = noop,
	Describe = function()
		return unknown and {} or { chance = 1, perSkillUp = 8 }
	end,
	FormatRow = function(_, chanceOnly)
		return unknown and "?" or chanceOnly and "63%" or "63% · -5"
	end,
	RowColor = function()
		return { GetRGB = noop }
	end,
	SkillContext = function()
		return {}
	end,
	ShowRecipeTooltip = noop,
	AttachRoute = noop,
	AttachGear = noop,
	AttachAuctionSearch = noop,
	AttachDetailsBar = noop,
	AttachRecipePreview = function()
		return noop
	end,
	AttachRecipeRows = function()
		return { OnProviderChanged = noop, OnFrameChanged = noop, Invalidate = noop }
	end,
	Print = function(message)
		error(message)
	end,
}

local env = setmetatable({
	ProfessionsFrame = frame,
	Professions = {
		GetHighestLearnedRecipe = function(info)
			return info
		end,
	},
	C_TradeSkillUI = {
		GetCraftableCount = function()
			return craftable
		end,
	},
	ScrollUtil = {
		AddInitializedFrameCallback = function(_, callback)
			rowCallback = callback
		end,
		AddReleasedFrameCallback = noop,
	},
	EventRegistry = { RegisterCallback = noop },
	Menu = { ModifyMenu = noop },
	hooksecurefunc = function()
		error("native recipe methods must stay unhooked")
	end,
}, { __index = _G })

setfenv(assert(loadfile("UI/RecipeList.lua")), env)("SkillUpForever", ns)
ns.AttachRecipeList()
assert(rowCallback, "the row callback must be registered")

-- One recipe row, with a value FontString whose natural (drawn) width is what the spec sets.
local function Row(valueWidth, name, countWidth, locked)
	local row = { valueWidth = valueWidth, HookScript = noop, EnableMouse = noop, SetMouseMotionEnabled = noop }
	function row.GetRight()
		return name and 276 or 304
	end
	row.GetWidth = row.GetRight
	row.Label = { width = name and #name * 7 or 100, name = name, scale = 1 }
	function row.Label.GetLeft()
		return 21
	end
	function row.Label:SetTextScale(scale)
		self.scale = scale
	end
	function row.Label:GetUnboundedStringWidth()
		return (self.name and #self.name * 7 or 100) * self.scale
	end
	function row.Label:GetWidth()
		return self.width
	end
	function row.Label:SetWidth(width)
		self.width = width
	end
	row.Count = { shown = false }
	function row.Count:IsShown()
		return self.shown
	end
	function row.Count.GetStringWidth()
		return countWidth or 0
	end
	row.Count.SetFormattedText = noop
	function row.Count:Show()
		self.shown = true
	end
	function row.Count:Hide()
		self.shown = false
	end
	row.LockedIcon = {
		IsShown = function()
			return locked == true
		end,
		GetWidth = function()
			return 17
		end,
		GetLeft = function()
			return row:GetRight() - 17
		end,
	}
	row.SkillUps = {
		GetWidth = function()
			return 0
		end,
	}
	function row.CreateFontString()
		local text = {}
		function text.ClearAllPoints() end
		function text:SetPoint(_, anchor, edge, x)
			self.right = (edge == "LEFT" and anchor:GetLeft() or anchor:GetRight()) + x
		end
		function text.SetJustifyH() end
		function text:SetText(value)
			self.value = value
		end
		function text.SetTextColor() end
		function text:Show()
			self.shown = true
		end
		function text:Hide()
			self.shown = false
		end
		function text:GetUnboundedStringWidth()
			return self.value == "63%" and 21 or row.valueWidth
		end
		text.SetWidth = noop
		row.text = text
		return text
	end
	return row
end

local strength = "Enchant Bracer - Minor Strength"
local stamina = "Enchant Bracer - Minor Stamina"
local function VisibleName(name)
	local row = Row(105, name)
	rowCallback(box, row, {
		GetData = function()
			return { recipeInfo = { recipeID = 1, name = name, learned = true } }
		end,
	})
	return name:sub(1, math.floor(row.Label:GetWidth() / (7 * row.Label.scale))), row
end

local visibleStrength, strengthRow = VisibleName(strength)
local visibleStamina, staminaRow = VisibleName(stamina)
assert(visibleStrength ~= visibleStamina, "both native rows display the same prefix: " .. visibleStrength)
assert(visibleStrength == strength and visibleStamina == stamina, "both native names fit in full alongside the chance")
local function AssertFit(row, expected)
	assert(row.text.shown and row.text.value == expected, "the row draws the annotation that fits")
	local count = row.Count:IsShown() and row.Count:GetStringWidth() or 0
	local labelEnd = row.Label:GetLeft() + row.Label:GetWidth() + count
	assert(
		labelEnd + 4 <= row.text.right - row.text:GetUnboundedStringWidth(),
		"annotation never overlaps the name or count"
	)
end
AssertFit(strengthRow, "63%")
AssertFit(staminaRow, "63%")

local data = {
	GetData = function()
		return { recipeInfo = { recipeID = 1, name = "Elixir of a Very Long Name", learned = true } }
	end,
}

local roomy = Row(100, nil, 30, true)
craftable = 30
rowCallback(box, roomy, data)
AssertFit(roomy, "63% · -5")
assert(roomy.text.right == roomy.LockedIcon:GetLeft() - 2, "annotation leaves room for the lock")

local tight = Row(105, strength, 20)
rowCallback(box, tight, data)
AssertFit(tight, "63%")
assert(tight.Label.scale == 11 / 12 and tight.Label:GetWidth() == #strength * 7 * 11 / 12, "the whole name fits")

local priced = Row(52, strength)
rowCallback(box, priced, data)
AssertFit(priced, "63% · -5")
assert(priced.Label.scale == 10 / 12, "a smaller name keeps the cost")

tight.Label.name = "Ink"
rowCallback(box, tight, data)
AssertFit(tight, "63% · -5")
assert(tight.Label.scale == 1 and tight.Label:GetWidth() == 21, "a recycled short name uses its natural size")

tight.Label.name = string.rep("W", 60)
rowCallback(box, tight, data)
AssertFit(tight, "63%")
assert(tight.Label.scale == 8 / 12 and tight.Label:GetWidth() == 206, "only the name is clipped at the floor")

ns.db.showRowText = false
rowCallback(box, tight, data)
assert(not tight.text.shown, "disabling row text clears the annotation")
assert(tight.Label.scale == 1 and tight.Label:GetWidth() == 231, "the name reclaims the available width")
tight.Label.name = "Ink"
rowCallback(box, tight, data)
assert(tight.Label:GetWidth() == 21, "the disabled row still follows the current name")

ns.db.showRowText = true
unknown = true
local missing = Row(7, string.rep("W", 40), 20)
rowCallback(box, missing, data)
AssertFit(missing, "?")
assert(missing.Label.scale == 9 / 12 and missing.Label:GetWidth() == 210, "a lone question mark gets the full range")
missing.Label.GetLeft = noop
rowCallback(box, missing, data)
assert(missing.Label.scale == 1 and not missing.text.shown, "even an unpositioned row resets its scale")

print("row_text_width_spec: native names, no overlap, annotation fallback and row reuse: ok")
