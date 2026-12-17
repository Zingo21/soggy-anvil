-- Loads the whole addon (every file in SoggyAnvil.toc, in order) in a fake game and checks:
--   * every file loads and logs in without errors
--   * the anvil button on the game's profession window: both window types, what the tooltip shows,
--     what clicks do, and that shift-dragging it is remembered
-- Anything the test doesn't fake answers with a harmless stand-in, so this checks the addon's own
-- logic, not how the game draws it.
-- Usage (from the repo root):  lua5.1 tests/addon_test.lua [SoggyAnvil]
local DIR = arg[1] or "SoggyAnvil"

local pass, fail = 0, 0
local function Check(cond, what)
    if cond then pass = pass + 1; print("  PASS " .. what) else fail = fail + 1; print("  FAIL " .. what) end
end

---------------------------------------------------------------------------
-- The fake game
---------------------------------------------------------------------------
local env = setmetatable({}, { __index = _G })
env._G = env

-- A stand-in that accepts any method call.
local mockMT = {}
local function Mock() return setmetatable({}, mockMT) end
mockMT.__index = function(_, k)
    if k:match("Level$") or k:match("Width$") or k:match("Height$") or k:match("Scale$") then
        return function() return 1 end
    end
    if k:match("^Is") or k:match("^Has") or k:match("^Get") then return function() return nil end end
    return function() return Mock() end
end

local frames = {}
local Frame = {}
local FrameMT = { __index = function(t, k)
    local v = Frame[k]
    if v ~= nil then return v end
    return mockMT.__index(t, k)
end }
local function NewFrame(name, parent)
    local f = setmetatable({ name = name, parent = parent, scripts = {}, events = {}, shown = true,
        level = 5, right = 800, top = 600 }, FrameMT)
    if name then env[name] = f end
    frames[#frames + 1] = f
    return f
end
function Frame:RegisterEvent(e) self.events[e] = true end
function Frame:UnregisterEvent(e) self.events[e] = nil end
function Frame:SetScript(k, fn) self.scripts[k] = fn end
function Frame:GetScript(k) return self.scripts[k] end
function Frame:HookScript(k, fn) self.scripts[k] = fn end
function Frame:HasScript() return true end
function Frame:IsShown() return self.shown end
function Frame:IsVisible() return self.shown end
function Frame:Show() self.shown = true end
function Frame:Hide() self.shown = false end
function Frame:GetParent() return self.parent end
function Frame:GetFrameLevel() return self.level end
function Frame:GetRight() return self.right end
function Frame:GetTop() return self.top end
function Frame:SetPoint(...) self.point = { ... } end
function Frame:ClearAllPoints() self.point = false end
function Frame:StartMoving() self.movingNow = true end
function Frame:StopMovingOrSizing() self.movingNow = false end
function Frame:IsMouseOver() return false end
function Frame:GetName() return self.name end
function Frame:GetNormalTexture() return Mock() end

env.CreateFrame = function(_, name, parent) return NewFrame(name, parent) end

-- The tooltip remembers its lines.
local tip = setmetatable({ lines = {} }, { __index = function(t, k)
    local own = rawget(t, "_" .. k)
    if own then return own end
    return mockMT.__index(t, k)
end })
tip._SetOwner = function(self, owner) self.owner = owner; self.lines = {}; self.shown = false end
tip._GetOwner = function(self) return self.owner end
tip._SetText = function(self, text) self.lines = { tostring(text) } end
tip._AddLine = function(self, text) self.lines[#self.lines + 1] = tostring(text) end
tip._AddDoubleLine = function(self, l, r) self.lines[#self.lines + 1] = tostring(l) .. " | " .. tostring(r) end
tip._Show = function(self) self.shown = true end
tip._Hide = function(self) self.shown = false; self.owner = nil end
tip._SetHyperlink = function(self, link) self.lines = { "[game tooltip for " .. link .. "]" } end
tip._NumLines = function(self) return #self.lines end
tip._HookScript = function() end
tip._HasScript = function() return false end
local function TipText() return table.concat(tip.lines, "\n") end
local function TipHas(s) return TipText():find(s, 1, true) ~= nil end

env.GameTooltip = tip
for _, n in ipairs({ "UIParent", "ItemRefTooltip", "Minimap", "MailFrame", "SendMailFrame" }) do env[n] = NewFrame(n) end
env.DEFAULT_CHAT_FRAME = { AddMessage = function() end }
env.UISpecialFrames = {}
env.SlashCmdList = {}
env.strsplit = function(sep, s)
    local out, start = {}, 1
    while true do
        local i = s:find(sep, start, true)
        if not i then out[#out + 1] = s:sub(start); break end
        out[#out + 1] = s:sub(start, i - 1)
        start = i + 1
    end
    return unpack(out)
end
env.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
env.tinsert = table.insert
env.hooksecurefunc = function() end
env.GetTime = function() return 1000 end
env.GetServerTime = function() return 1700000000 end
env.time = env.GetServerTime
env.date = function(fmt, t) return os.date(fmt, t or env.GetServerTime()) end
env.C_Timer = { After = function() end, NewTicker = function() end }
env.C_AddOns = { GetAddOnMetadata = function(_, field) if field == "Version" then return "9.9.9" end end }
env.C_ChatInfo = { RegisterAddonMessagePrefix = function() return true end, SendAddonMessage = function() return 0 end }
env.IsInGuild = function() return true end
env.GetGuildInfo = function() return "Murloc Bath Water" end
env.UnitName = function() return "Zingo" end
env.UnitClass = function() return "Mage", "MAGE" end
env.GetRealmName = function() return "" end
env.InCombatLockdown = function() return false end
local shift = false
env.IsShiftKeyDown = function() return shift end
local SPELLS = { [17187] = "Transmute: Arcanite", [99999] = "Elixir of Nobody" }
env.C_Spell = { GetSpellName = function(id) return SPELLS[id] end }
env.GetNumGuildMembers = function() return 0 end

-- What the player has selected in the profession window (changed by the tests).
local selected, profName = nil, "Alchemy"
env.C_TradeSkillUI = {
    GetBaseProfessionInfo = function() return { professionName = profName } end,
}

local function Fire(event, ...)
    for _, f in ipairs(frames) do
        local h = f.scripts.OnEvent
        if f.events[event] and h then
            local ok, err = pcall(h, f, event, ...)
            if not ok then error(("%s handler of %s failed: %s"):format(event, tostring(f.name), tostring(err))) end
        end
    end
end

---------------------------------------------------------------------------
-- Load the addon in .toc order
---------------------------------------------------------------------------
print("1. The addon loads and logs in")
local files = {}
for line in io.lines(DIR .. "/SoggyAnvil.toc") do
    local file = line:match("^([%w_]+%.lua)%s*$")
    if file then files[#files + 1] = file end
end
Check(#files >= 6, ("SoggyAnvil.toc lists %d Lua files"):format(#files))

-- A guildmate who knows Transmute: Arcanite, an open order for it and a wish for it.
env.SoggyAnvilDB = {
    chars = { Anna = { guild = "Murloc Bath Water", profs = {
        Alchemy = { ts = 1, skill = 300, max = 300, recipes = { 17187 } } } } },
    orders = { o1 = { id = "o1", from = "Bert", to = "", by = "", recipe = 17187, qty = 2, status = "open",
        updated = 1700000000, placed = 1700000000, prof = "Alchemy", note = "" } },
    wishes = { w1 = { id = "w1", from = "Cleo", ts = 1, state = "open", text = "Transmute: Arcanite" } },
}

local ns = {}
for _, file in ipairs(files) do
    local chunk, err = loadfile(DIR .. "/" .. file)
    if not chunk then
        Check(false, file .. " compiles: " .. tostring(err))
    else
        setfenv(chunk, env)
        local ok, e = pcall(chunk, "SoggyAnvil", ns)
        Check(ok, file .. " loads" .. (ok and "" or (": " .. tostring(e))))
    end
end
local ok, err = pcall(Fire, "PLAYER_LOGIN")
Check(ok, "PLAYER_LOGIN runs without errors" .. (ok and "" or (": " .. tostring(err))))
ns.guild = "Murloc Bath Water" -- normally set once the roster arrives

---------------------------------------------------------------------------
print("2. Button on the modern profession window (ProfessionsFrame)")
Check(env.SoggyAnvilProfButtonProfessionsFrame == nil, "no button before the window exists")
local pf = NewFrame("ProfessionsFrame")
pf.CraftingPage = { SchematicForm = { GetRecipeInfo = function() return selected and { recipeID = selected } end } }
Fire("ADDON_LOADED", "Blizzard_Professions")
local b = env.SoggyAnvilProfButtonProfessionsFrame
Check(b ~= nil and b:GetParent() == pf, "the button is added once the window is loaded")
Fire("ADDON_LOADED", "Blizzard_Professions")
local count = 0
for _, f in ipairs(frames) do if f.name == "SoggyAnvilProfButtonProfessionsFrame" then count = count + 1 end end
Check(count == 1, "only one button, however often the event fires")
Check(b and b.point and b.point[1] == "TOPRIGHT" and b.point[2] == pf, "it sits at the window's top right")

if b then
    selected = nil
    b.scripts.OnEnter(b)
    Check(TipHas("Select a recipe"), "nothing selected: the tooltip says to select a recipe")

    selected = 17187
    b.scripts.OnEnter(b)
    Check(TipHas("spell:17187"), "the tooltip starts with the game's own tooltip for the recipe")
    Check(TipHas("Alchemy - can craft:") and TipHas("Anna"), "it lists who can craft it")
    Check(TipHas("Guild orders for this (1):") and TipHas("Bert x2"), "it lists open guild orders for it")
    Check(TipHas("On the guild wishlist, asked by Cleo"), "it says the recipe is on the wishlist")
    Check(TipHas("Right-click: order it"), "it explains the clicks")
    b.scripts.OnLeave(b)
    Check(not tip.shown, "the tooltip hides when the mouse leaves")

    local searched, ordered
    local realShow, realDialog = ns.ShowUI, ns.OpenOrderDialog
    ns.ShowUI = function(q) searched = q or "(no search)" end
    ns.OpenOrderDialog = function(e) ordered = e end
    b.scripts.OnClick(b, "LeftButton")
    Check(searched == "Transmute: Arcanite", "click opens the window searched for the recipe (got " .. tostring(searched) .. ")")
    searched = nil
    b.scripts.OnClick(b, "RightButton")
    Check(ordered and ordered.id == 17187 and ordered.prof == "Alchemy" and ordered.crafters[1] == "Anna",
        "right-click opens the order dialog for the recipe, with Anna as a crafter")
    Check(searched == "(no search)", "and opens the window around it")

    selected, ordered = 99999, nil
    b.scripts.OnEnter(b)
    Check(TipHas("Nobody in the guild has shared this recipe yet."), "a recipe nobody shared says so")
    b.scripts.OnClick(b, "RightButton")
    Check(ordered and ordered.prof == "Alchemy" and #ordered.crafters == 0,
        "ordering it still works, from anyone, under the open profession")
    ns.ShowUI, ns.OpenOrderDialog = realShow, realDialog

    -- shift-drag moves it and the spot is remembered
    shift = true
    b.scripts.OnDragStart(b)
    b.right, b.top = pf.right - 120, pf.top - 6
    b.scripts.OnDragStop(b)
    shift = false
    local saved = env.SoggyAnvilDB.profButton and env.SoggyAnvilDB.profButton.ProfessionsFrame
    Check(saved and saved.x == -120 and saved.y == -6, "shift-drag saves the new spot")
    Check(b.point and b.point[4] == -120 and b.point[5] == -6, "and it's anchored to the window there")
    b.right = 0
    b.scripts.OnDragStart(b) -- without shift: nothing moves
    b.scripts.OnDragStop(b)
    Check(env.SoggyAnvilDB.profButton.ProfessionsFrame.x == -120, "dragging without shift doesn't move it")
end

---------------------------------------------------------------------------
print("3. Button on the older profession window (TradeSkillFrame)")
pf.shown = false
local tf = NewFrame("TradeSkillFrame")
env.GetTradeSkillSelectionIndex = function() return 2 end
env.GetTradeSkillInfo = function() return "Transmute: Arcanite", "optimal" end
env.GetTradeSkillRecipeLink = function() return "|cffffd000|Henchant:17187|h[Transmute: Arcanite]|h|r" end
env.GetTradeSkillLine = function() return "Alchemy", 300, 300 end
Fire("TRADE_SKILL_SHOW")
local b2 = env.SoggyAnvilProfButtonTradeSkillFrame
Check(b2 ~= nil and b2:GetParent() == tf, "the button is added to TradeSkillFrame too")
if b2 then
    b2.scripts.OnEnter(b2)
    Check(TipHas("Anna") and TipHas("Alchemy - can craft:"), "it reads the selected recipe from the old window")
end

print(("%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
