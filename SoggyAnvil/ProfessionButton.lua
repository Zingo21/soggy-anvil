local ADDON, ns = ...

-- A small anvil button on the game's own profession window. It follows the recipe selected there:
--   hover        who in the guild can craft it, materials, open guild orders for it, the wishlist
--   left-click   open The Soggy Anvil, searched for that recipe
--   right-click  order it from a guildmate
--   shift-drag   move the button (remembered in SoggyAnvilDB.profButton)
--
-- WoW Forever runs on the modern client, which has ProfessionsFrame; older clients have TradeSkillFrame.
-- Both are loaded on demand, so the button is made the first time one of them exists. If neither does,
-- there is simply no button.

local ICON = "Interface\\Icons\\Trade_BlackSmithing"
local SIZE = 20
-- Where the button sits by default, from the window's top right corner (left of the close button).
local DEFAULT_POS = {
    ProfessionsFrame = { x = -58, y = -2 },
    TradeSkillFrame = { x = -60, y = -14 },
}

local buttons = {}

-- The selected recipe as a recipe token (spell ID, or the name for old recipes without one),
-- plus the name of the open profession. nil when nothing is selected.
local function SelectedRecipe()
    local T = C_TradeSkillUI
    local profName
    if T and T.GetBaseProfessionInfo then
        local ok, info = pcall(T.GetBaseProfessionInfo)
        if ok and type(info) == "table" and type(info.professionName) == "string" and info.professionName ~= "" then
            profName = info.professionName
        end
    end

    -- modern profession window
    local pf = ProfessionsFrame
    if pf and pf:IsShown() then
        local page = pf.CraftingPage
        local form = type(page) == "table" and page.SchematicForm
        if type(form) == "table" then
            local ok, info = pcall(function() return form.GetRecipeInfo and form:GetRecipeInfo() end)
            local id = ok and type(info) == "table" and info.recipeID
            if not id and type(form.currentRecipeInfo) == "table" then id = form.currentRecipeInfo.recipeID end
            if type(id) == "number" then return id, profName end
        end
    end

    local tf = TradeSkillFrame
    if tf and tf:IsShown() then
        -- the 7.x - 9.x window
        local list = tf.RecipeList
        if type(list) == "table" and list.GetSelectedRecipeID then
            local ok, id = pcall(list.GetSelectedRecipeID, list)
            if ok and type(id) == "number" then return id, profName end
        end
        -- the Classic window
        if GetTradeSkillSelectionIndex and GetTradeSkillRecipeLink then
            local idx = GetTradeSkillSelectionIndex()
            if idx and idx > 0 then
                local name = GetTradeSkillInfo and GetTradeSkillInfo(idx)
                if not profName and GetTradeSkillLine then profName = GetTradeSkillLine() end
                local tok = ns.TokenFromLink(GetTradeSkillRecipeLink(idx), name)
                if tok then return tok, profName end
            end
        end
    end
end

local HINTS = {
    "Click: open The Soggy Anvil for this recipe",
    "Right-click: order it from a guildmate",
    "Shift-drag: move this button",
}

local function OnEnter(self)
    if not ns.DB() then return end
    local tok, profName = SelectedRecipe()
    if not tok then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("The Soggy Anvil", 1, 0.78, 0.36)
        GameTooltip:AddLine("Select a recipe to see who in the guild can craft it.", 1, 1, 1, true)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Click: open The Soggy Anvil", 0.6, 0.6, 0.6)
        GameTooltip:AddLine("Shift-drag: move this button", 0.6, 0.6, 0.6)
        GameTooltip:Show()
        return
    end
    ns.ShowRecipeTip(self, ns.RecipeEntry(tok, profName), HINTS)
end

local function OnClick(self, button)
    if not ns.DB() then return end
    ns.HideRecipeTip()
    local tok, profName = SelectedRecipe()
    if not tok then
        ns.ShowUI()
        return
    end
    local e = ns.RecipeEntry(tok, profName)
    if button == "RightButton" then
        ns.OrderRecipe(e)
    else
        ns.ShowUI(e.name)
    end
end

-- Position: saved as an offset from the window's top right corner.
local function SavedPos(frameName)
    local db = ns.DB()
    local saved = db and db.profButton and db.profButton[frameName]
    return saved or DEFAULT_POS[frameName]
end

local function Place(b)
    local pos = SavedPos(b.frameName)
    b:ClearAllPoints()
    b:SetPoint("TOPRIGHT", b:GetParent(), "TOPRIGHT", pos.x, pos.y)
end

local function OnDragStart(self)
    if IsShiftKeyDown() then
        GameTooltip:Hide()
        self:StartMoving()
        self.moving = true
    end
end

local function OnDragStop(self)
    if not self.moving then return end
    self.moving = false
    self:StopMovingOrSizing()
    local parent = self:GetParent()
    local db = ns.DB()
    if db and self:GetRight() and parent:GetRight() then
        db.profButton = db.profButton or {}
        db.profButton[self.frameName] = {
            x = math.floor(self:GetRight() - parent:GetRight() + 0.5),
            y = math.floor(self:GetTop() - parent:GetTop() + 0.5),
        }
    end
    Place(self) -- anchored to the window again, so it moves with it
end

local function MakeButton(frameName)
    local parent = _G[frameName]
    if buttons[frameName] or not parent then return end
    local b = CreateFrame("Button", "SoggyAnvilProfButton" .. frameName, parent)
    buttons[frameName] = b
    b.frameName = frameName
    b:SetSize(SIZE, SIZE)
    b:SetFrameLevel(parent:GetFrameLevel() + 10)
    b:SetNormalTexture(ICON)
    b:GetNormalTexture():SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetMovable(true)
    b:SetClampedToScreen(true)
    b:RegisterForDrag("LeftButton")
    b:SetScript("OnEnter", OnEnter)
    b:SetScript("OnLeave", function() ns.HideRecipeTip() end)
    b:SetScript("OnClick", OnClick)
    b:SetScript("OnDragStart", OnDragStart)
    b:SetScript("OnDragStop", OnDragStop)
    Place(b)
    ns.Log("Added the Soggy Anvil button to %s", frameName)
end

local function TryAttach()
    for frameName in pairs(DEFAULT_POS) do MakeButton(frameName) end
end

local f = CreateFrame("Frame")
for _, ev in ipairs({ "PLAYER_LOGIN", "ADDON_LOADED", "TRADE_SKILL_SHOW" }) do pcall(f.RegisterEvent, f, ev) end
f:SetScript("OnEvent", function() pcall(TryAttach) end)
