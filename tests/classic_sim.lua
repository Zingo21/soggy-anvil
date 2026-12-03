-- Two clients using the Classic profession API, checking recipe and crafted-item sync.
-- Usage (from the repo root):  lua5.1 tests/classic_sim.lua [SoggyAnvil]
local ADDON_DIR = arg[1] or "SoggyAnvil"
local now = 0
local timers = {}
local clients = {}
local log = {}

local function strsplit(sep, s)
    local out, start = {}, 1
    while true do
        local i = s:find(sep, start, true)
        if not i then out[#out + 1] = s:sub(start); break end
        out[#out + 1] = s:sub(start, i - 1)
        start = i + 1
    end
    return unpack(out)
end

local function NewClient(name, opts)
    local env = setmetatable({}, { __index = _G })
    env._G = env
    local cl = { name = name, env = env, frames = {}, sent = {}, opts = opts }
    local key = name .. "-Realm"
    cl.key = key
    env.strsplit = strsplit
    env.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
    env.GetTime = function() return now end
    env.GetServerTime = function() return math.floor(1000000 + now) end
    env.InCombatLockdown = function() return false end
    env.IsInGuild = function() return true end
    env.GetGuildInfo = function() return "Murlock Bath Water" end
    env.UnitName = function() return name end
    env.UnitClass = function() return "Mage", "MAGE" end
    env.GetNormalizedRealmName = function() return "Realm" end
    env.GetRealmName = function() return "Realm" end
    env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) log[#log + 1] = name .. ": " .. m end }
    env.SlashCmdList = {}
    env.GetSpellInfo = function(id) return "Spell" .. id end
    env.C_Timer = {
        After = function(d, fn) timers[#timers + 1] = { t = now + d, fn = fn } end,
        NewTicker = function(d, fn) timers[#timers + 1] = { t = now + d, fn = fn, every = d } end,
    }
    env.C_ChatInfo = {
        RegisterAddonMessagePrefix = function() end,
        SendAddonMessage = function(prefix, msg, chan)
            assert(#msg <= 255, "message too long: " .. #msg)
            cl.sent[#cl.sent + 1] = msg
            for _, other in ipairs(clients) do
                if other ~= cl then
                    other:Fire("CHAT_MSG_ADDON", prefix, msg, chan, name)
                end
            end
            return true
        end,
    }
    env.GetNumGuildMembers = function() return #clients end
    env.GetGuildRosterInfo = function(i)
        local c = clients[i]
        return c.name .. "-Realm", nil, nil, nil, nil, nil, nil, nil, true, nil, "MAGE"
    end
    cl.rosterRequests = 0
    env.C_GuildInfo = {
        GuildRoster = function()
            cl.rosterRequests = cl.rosterRequests + 1
            env.C_Timer.After(0.5, function() cl:Fire("GUILD_ROSTER_UPDATE") end)
        end,
    }
    env.CreateFrame = function()
        local fr = { events = {} }
        function fr:RegisterEvent(e) self.events[e] = true end
        function fr:SetScript(_, fn) self.onEvent = fn end
        cl.frames[#cl.frames + 1] = fr
        return fr
    end
    -- Classic profession window
    local prof = opts.prof
    env.GetTradeSkillLine = function() return prof.name, 150, 300 end
    env.GetNumTradeSkills = function() return #prof.rows end
    env.GetTradeSkillInfo = function(i) return prof.rows[i].name, "optimal", 0, true end
    env.GetTradeSkillRecipeLink = function(i)
        local r = prof.rows[i]
        return r.spell and ("|cffffd000|Henchant:%d|h[%s]|h|r"):format(r.spell, r.name) or nil
    end
    env.GetTradeSkillItemLink = function(i)
        local r = prof.rows[i]
        return r.item and ("|cffffffff|Hitem:%d::::::::60:::::|h[%s]|h|r"):format(r.item, r.name) or nil
    end
    env.IsTradeSkillLinked = function() return false end

    function cl:Fire(event, ...)
        for _, fr in ipairs(self.frames) do
            if fr.events[event] and fr.onEvent then fr.onEvent(fr, event, ...) end
        end
    end

    local chunk = assert(loadfile(ADDON_DIR .. "/Core.lua"))
    setfenv(chunk, env)
    cl.ns = {}
    chunk("SoggyAnvil", cl.ns)
    clients[#clients + 1] = cl
    return cl
end

local function Run(seconds)
    local stop = now + seconds
    while now < stop do
        now = now + 0.05
        local due = {}
        for i = #timers, 1, -1 do
            if timers[i].t <= now then due[#due + 1] = table.remove(timers, i) end
        end
        table.sort(due, function(a, b) return a.t < b.t end)
        for _, tm in ipairs(due) do
            tm.fn()
            if tm.every then tm.t = tm.t + tm.every; timers[#timers + 1] = tm end
        end
    end
end

local function Count(cl, pattern)
    local n = 0
    for _, m in ipairs(cl.sent) do if m:match(pattern) then n = n + 1 end end
    return n
end

local ok, fail = 0, 0
local function Check(cond, what)
    if cond then ok = ok + 1; print("PASS " .. what) else fail = fail + 1; print("FAIL " .. what) end
end

-- Anna: tailoring with 300 recipes, every third makes no item, plus one name-only recipe
local rows = {}
for i = 1, 300 do
    rows[i] = { name = "Recipe " .. i, spell = 10000 + i, item = (i % 3 ~= 0) and (20000 + i) or nil }
end
rows[#rows + 1] = { name = "Transmute: Arcanite", item = 12360 }
local anna = NewClient("Anna", { prof = { name = "Tailoring", rows = rows } })
local bert = NewClient("Bert", { prof = { name = "Cooking", rows = { { name = "Bread", spell = 5, item = 6 } } } })

for _, c in ipairs(clients) do c:Fire("PLAYER_LOGIN") end
Run(15)
local rBefore = Count(anna, "^R") + Count(bert, "^R")
Run(120)
local rAfter = Count(anna, "^R") + Count(bert, "^R")
Check(rAfter - rBefore == 0, ("no repeated roll calls after startup (extra R: %d, roster requests Anna: %d)"):format(rAfter - rBefore, anna.rosterRequests))

-- Anna opens her profession window
anna:Fire("TRADE_SKILL_SHOW")
bert:Fire("TRADE_SKILL_SHOW")
Run(60)
local aDB = anna.env.SoggyAnvilDB
local ap = aDB.chars["Anna-Realm"].profs.Tailoring
Check(ap and #ap.recipes == 301, "Anna stored 301 recipes")
local n = 0; for _ in pairs(ap.items) do n = n + 1 end
Check(n == 201, "Anna stored 201 crafted items (got " .. n .. ")")

local bp = bert.env.SoggyAnvilDB.chars["Anna-Realm"] and bert.env.SoggyAnvilDB.chars["Anna-Realm"].profs.Tailoring
Check(bp and #bp.recipes == 301, "Bert received Anna's recipes")
Check(bp and bp.items and bp.items["#10001"] == 20001, "Bert knows recipe 10001 makes item 20001")
Check(bp and bp.items and bp.items["#10003"] == nil, "recipe without item has no entry")
Check(bp and bp.items and bp.items["~Transmute: Arcanite"] == 12360, "name-only recipe keeps its item")
local cr = bert.ns.CraftersForItem(20001)
Check(cr and #cr == 1 and cr[1] == "Anna-Realm", "CraftersForItem(20001) on Bert = Anna")
Check(bert.ns.CraftersForItem(6) and bert.ns.CraftersForItem(6)[1] == "Bert-Realm", "Bert sees his own bread")
Check(bert.ns.CraftersForItem(99999) == nil, "unknown item has no crafters")
print(("  Anna sent %d D and %d I messages"):format(Count(anna, "^D%^"), Count(anna, "^I%^")))

-- Upgrade case: Bert has Anna's recipes (same ts) from an old version, without items
bp.items = nil
local dBefore, iBefore = Count(anna, "^D%^"), Count(anna, "^I%^")
bert.ns.Sync()
Run(60)
Check(bp.items and bp.items["#10001"] == 20001, "Bert fetched items only after the V flag")
Check(Count(anna, "^D%^") == dBefore, "no recipe list resent for an items-only request")
Check(Count(anna, "^I%^") > iBefore, "items were resent")
Check(bert.ns.CraftersForItem(20001) and bert.ns.CraftersForItem(20001)[1] == "Anna-Realm", "item index rebuilt after items arrived")

-- Old-version message without the flag must not trigger a request
bp.items = nil
local qBefore = Count(bert, "^Q%^")
bert:Fire("CHAT_MSG_ADDON", "SoggyAnvil1", ("V^Anna-Realm^Tailoring^%d^150^300"):format(bp.ts), "GUILD", "Anna")
Run(10)
Check(Count(bert, "^Q%^") == qBefore, "V without the flag doesn't ask for items")

-- Malformed I message must not crash
local okCall = pcall(bert.Fire, bert, "CHAT_MSG_ADDON", "SoggyAnvil1", "I^Anna-Realm^Tailoring^1^5^2^abc", "GUILD", "Anna")
Check(okCall, "I chunk index outside total is ignored")

print(("%d passed, %d failed"):format(ok, fail))
os.exit(fail == 0 and 0 or 1)
