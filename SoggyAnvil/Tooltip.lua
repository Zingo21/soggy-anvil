local ADDON, ns = ...

-- Adds "Guild crafters: ..." to item tooltips (bags, auction house, chat links, ...).
-- Toggle with /anvil tooltip.

local MAX_NAMES = 6
local clearHooked = {}

local function SortCrafters(a, b)
    local oa, ob = ns.IsOnline(a) and 1 or 0, ns.IsOnline(b) and 1 or 0
    if oa ~= ob then return oa > ob end
    return a < b
end

local function AddCrafters(tooltip, itemID)
    if not itemID or tooltip.soggyAnvilDone then return end
    local db = ns.DB()
    if not db or db.hideItemTooltip then return end
    local crafters = ns.CraftersForItem(itemID)
    if not crafters or #crafters == 0 then return end

    -- Some clients run the item hook more than once per tooltip; only add our lines once.
    tooltip.soggyAnvilDone = true
    if not clearHooked[tooltip] then
        clearHooked[tooltip] = true
        tooltip:HookScript("OnTooltipCleared", function(self) self.soggyAnvilDone = nil end)
    end

    local sorted = {}
    for i, key in ipairs(crafters) do sorted[i] = key end
    table.sort(sorted, SortCrafters)

    local names = {}
    for i = 1, math.min(#sorted, MAX_NAMES) do names[i] = ns.ColoredName(sorted[i]) end
    local line = table.concat(names, ", ")
    if #sorted > MAX_NAMES then line = line .. (" |cff998a75+%d more|r"):format(#sorted - MAX_NAMES) end

    tooltip:AddLine("The Soggy Anvil - guild crafters:", 1.00, 0.78, 0.36)
    tooltip:AddLine(line, 1, 1, 1, true)
    tooltip:Show()
end

local function HookTooltips()
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall
        and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
        -- Newer clients: one hook covers every tooltip that shows an item.
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
            if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
            local id = data and data.id
            if not id and tooltip.GetItem then
                local _, link = tooltip:GetItem()
                id = ns.ItemIDFromLink(link)
            end
            AddCrafters(tooltip, id)
        end)
        return
    end
    -- Older clients: hook each tooltip we care about.
    for _, tooltip in ipairs({ GameTooltip, ItemRefTooltip }) do
        if tooltip then
            pcall(tooltip.HookScript, tooltip, "OnTooltipSetItem", function(self)
                local _, link = self:GetItem()
                AddCrafters(self, ns.ItemIDFromLink(link))
            end)
        end
    end
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", HookTooltips)
