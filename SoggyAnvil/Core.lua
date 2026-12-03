-- The Soggy Anvil: share profession recipes with your guild (made for Murloc Bath Water).
--
-- How syncing works (all over the hidden GUILD addon channel):
--   R^ver                              "roll call" - everyone online announces what they have
--   H^ver                              "hello, I run this version" (reply to R)
--   V^char^prof^ts^skill^max^r         "I have data for char/prof, last changed at ts"
--                                      (r = "r" if I'm passing on someone else's data)
--   Q^char^prof                        "please send char/prof" (only sent if your copy is older)
--   D^char^prof^ts^skill^max^i^n^ids   one chunk (i of n) of the recipe list
--   L^char^prof1,prof2^ts              the full list of professions that char has, made at ts
--
-- Passing data on: when someone sends R, everyone also announces what they hold for
-- guildmates who are offline, and answers Q for them. That way two people who are never
-- online at the same time still get each other's recipes. To keep traffic down, each copy
-- waits a random moment and skips a message if someone else already sent it.
--
-- Recipe IDs are spell IDs sent in base 36 to keep messages short. If an ID can't be
-- found (some Classic recipes), the recipe name is sent instead, prefixed with "~".
-- Version 1.1 ignores H and extra fields at the end of a message, so 1.1 and 1.2 can
-- share the same PREFIX.

local ADDON, ns = ...
_G.SoggyAnvil = ns

local PREFIX = "SoggyAnvil2"
local MAX_MSG = 250

local function AddonVersion()
    local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local v = get and get(ADDON, "Version")
    return (v and v ~= "") and v or "1.2.0"
end
local VERSION = AddonVersion()
ns.VERSION = VERSION

local floor, tinsert, tremove, concat = math.floor, table.insert, table.remove, table.concat

ns.roster = {}
ns.guild = nil

local DB, myKey, myRealm

---------------------------------------------------------------------------
-- Client compatibility helpers
---------------------------------------------------------------------------
local SendAddon = (C_ChatInfo and C_ChatInfo.SendAddonMessage) or SendAddonMessage
local RegisterPrefix = (C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix) or RegisterAddonMessagePrefix

local nameCache = {}
function ns.SpellName(id)
    local n = nameCache[id]
    if n then return n end
    if C_Spell and C_Spell.GetSpellName then
        n = C_Spell.GetSpellName(id)
    elseif GetSpellInfo then
        n = GetSpellInfo(id)
    end
    if not n and C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo then
        local ok, info = pcall(C_TradeSkillUI.GetRecipeInfo, id)
        if ok and info then n = info.name end
    end
    if n then nameCache[id] = n end
    return n
end

local iconCache = {}
function ns.RecipeIcon(id)
    local t = iconCache[id]
    if t then return t end
    if C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo then
        local ok, info = pcall(C_TradeSkillUI.GetRecipeInfo, id)
        if ok and info and info.icon then t = info.icon end
    end
    if not t then
        if C_Spell and C_Spell.GetSpellTexture then t = C_Spell.GetSpellTexture(id)
        elseif GetSpellTexture then t = GetSpellTexture(id) end
    end
    if t then iconCache[id] = t end
    return t
end

function ns.SpellLink(id)
    if C_Spell and C_Spell.GetSpellLink then return C_Spell.GetSpellLink(id) end
    if GetSpellLink then return GetSpellLink(id) end
end

function ns.RequestRoster()
    if C_GuildInfo and C_GuildInfo.GuildRoster then
        C_GuildInfo.GuildRoster()
    elseif GuildRoster then
        GuildRoster()
    end
end

ns.debug = false
function ns.Debug(msg)
    if ns.debug then DEFAULT_CHAT_FRAME:AddMessage("|cff888888[Soggy Anvil debug]|r " .. tostring(msg)) end
end

function ns.Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cffffc75cThe Soggy Anvil:|r " .. tostring(msg))
end

local function NormalizeName(name)
    if not name or name == "" then return nil end
    return (name:match("^[^-]+")) or name
end
ns.NormalizeName = NormalizeName

---------------------------------------------------------------------------
-- Encoding
---------------------------------------------------------------------------
local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"
local function EncodeToken(t)
    if type(t) == "number" then
        local s, n = "", t
        repeat
            local d = n % 36
            s = DIGITS:sub(d + 1, d + 1) .. s
            n = floor(n / 36)
        until n == 0
        return s
    end
    return "~" .. t
end

local function DecodeToken(s)
    if s:sub(1, 1) == "~" then return s:sub(2) end
    return tonumber(s, 36)
end

local function CleanName(s)
    return (s:gsub("[,%^~|]", ""))
end

local function TokenKey(t)
    return type(t) == "number" and ("#" .. t) or ("~" .. t)
end
ns.TokenKey = TokenKey

local function SortTokens(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then return ta == "number" end
    return a < b
end

---------------------------------------------------------------------------
-- Database
---------------------------------------------------------------------------
function ns.GetChar(key, create)
    local c = DB.chars[key]
    if not c and create then
        c = { profs = {} }
        DB.chars[key] = c
    end
    return c
end

function ns.IsMine(key) return DB.mine[key] == true end
function ns.MyKey() return myKey end
function ns.DB() return DB end

-- Whether a character belongs to the current guild and should be shown.
function ns.IsVisible(key, c)
    c = c or DB.chars[key]
    if not c or not ns.guild or c.guild ~= ns.guild or not next(c.profs) then return false end
    -- Only trust the roster for filtering out ex-members if it actually lists offline people.
    return not ns.rosterHasOffline or ns.roster[key] ~= nil or DB.mine[key] == true
end

function ns.VisibleChars()
    local out = {}
    if not ns.guild then return out end
    local me = DB.chars[myKey]
    if me then me.guild = ns.guild end
    for key, c in pairs(DB.chars) do
        if ns.IsVisible(key, c) then out[#out + 1] = { key = key, c = c } end
    end
    return out
end

function ns.IsOnline(key)
    if key == myKey then return true end
    local r = ns.roster[key]
    return r and r.online
end

-- True if the player who owns this character is online, possibly on another character
-- (they announce their alts themselves).
function ns.OwnerOnline(key)
    if ns.IsOnline(key) then return true end
    local c = DB.chars[key]
    return c and c.ownerChar and ns.IsOnline(c.ownerChar) or false
end

---------------------------------------------------------------------------
-- Timers
---------------------------------------------------------------------------
local pendingTimers = {}
local function Debounce(key, delay, fn)
    if pendingTimers[key] then return end
    pendingTimers[key] = true
    C_Timer.After(delay, function()
        pendingTimers[key] = nil
        fn()
    end)
end
ns.Debounce = Debounce

local function RefreshUISoon()
    Debounce("ui", 0.3, function() if ns.RefreshUI then ns.RefreshUI() end end)
end

---------------------------------------------------------------------------
-- Send queue (1 message per second to stay under Blizzard's addon throttle)
---------------------------------------------------------------------------
local ctrlQ, dataQ, queuedData = {}, {}, {}
local backoffUntil = 0

-- What we've recently heard others send, so we don't repeat it.
local seenV = {} -- "char^prof" -> { ts =, t = }   newest V heard
local seenL = {} -- "char" -> { ts =, t = }        newest L heard
local seenD = {} -- "char^prof^ts" -> { t = }      someone is sending this recipe list
local lastRollAt = 0 -- when we last got a roll call; relays only skip what was sent after it

local stats = { sent = 0, failed = 0, recv = {} }
ns.stats = stats

local resultNames
local function ResultName(r)
    if type(r) ~= "number" then return tostring(r) end
    if not resultNames then
        resultNames = {}
        local e = Enum and Enum.SendAddonMessageResult
        if e then for k, v in pairs(e) do resultNames[v] = k end end
    end
    return resultNames[r] or ("code " .. r)
end

local failStreak, warnedFail = 0, false
local function RawSend(msg)
    local ok, r = pcall(SendAddon, PREFIX, msg, "GUILD")
    if ok and r ~= false and not (type(r) == "number" and r ~= 0) then
        stats.sent = stats.sent + 1
        failStreak = 0
        if warnedFail then
            warnedFail = false
            ns.Print("Sending to the guild works again.")
        end
        return true
    end
    stats.failed = stats.failed + 1
    stats.lastFail = ok and ResultName(r) or tostring(r)
    failStreak = failStreak + 1
    ns.Debug("Send failed (" .. stats.lastFail .. "), retrying in 5s")
    if failStreak >= 3 and not warnedFail then
        warnedFail = true
        ns.Print("Can't send to the guild right now (" .. stats.lastFail .. "), so guildmates won't get your recipes. "
            .. "It keeps trying. Type /anvil status for details.")
    end
    return false
end

-- skip: optional function; if it returns true when the message's turn comes, it's dropped.
local function QueueCtrl(msg, skip)
    for _, e in ipairs(ctrlQ) do if e.msg == msg then return end end
    ctrlQ[#ctrlQ + 1] = { msg = msg, skip = skip }
end

function ns.QueueLength() return #ctrlQ + #dataQ end

local function NextItem(q)
    while q[1] and q[1].skip and q[1].skip() do
        local e = tremove(q, 1)
        if e.done then queuedData[e.done] = nil end
    end
    return q[1]
end

local lastWasCtrl = false
local function ProcessQueue()
    if not IsInGuild() then
        wipe(ctrlQ); wipe(dataQ); wipe(queuedData)
        return
    end
    if GetTime() < backoffUntil or InCombatLockdown() then return end
    -- Short control messages go first, but take turns with data when both are waiting,
    -- so a busy control queue can never hold back recipe lists.
    local e = NextItem(ctrlQ)
    local q = ctrlQ
    if not e or (lastWasCtrl and NextItem(dataQ)) then
        e, q = NextItem(dataQ), dataQ
    end
    if not e then return end
    lastWasCtrl = (q == ctrlQ)
    ns.Debug("-> guild: " .. e.msg:sub(1, 60) .. (#e.msg > 60 and "..." or ""))
    if RawSend(e.msg) then
        tremove(q, 1)
        if e.done then queuedData[e.done] = nil end
    else
        backoffUntil = GetTime() + 5
    end
end

-- relay = true when sending someone else's data: stop if another guildmate is already sending it
-- (receivers can combine chunks from different senders, since the data is identical).
local function SendProf(char, prof, relay)
    local key = char .. "^" .. prof
    if queuedData[key] then return end
    local c = DB.chars[char]
    local p = c and c.profs[prof]
    if not p then return end

    local head = ("D^%s^%s^%d^%d^%d^"):format(char, prof, p.ts or 0, p.skill or 0, p.max or 0)
    local budget = MAX_MSG - #head - 8
    local chunks, cur, curLen = {}, {}, 0
    for _, t in ipairs(p.recipes or {}) do
        local s = EncodeToken(t)
        local add = #s + (curLen > 0 and 1 or 0)
        if curLen + add > budget and #cur > 0 then
            chunks[#chunks + 1] = concat(cur, ",")
            cur, curLen, add = {}, 0, #s
        end
        cur[#cur + 1] = s
        curLen = curLen + add
    end
    chunks[#chunks + 1] = concat(cur, ",")

    local skip
    if relay then
        local tkey = key .. "^" .. (p.ts or 0)
        skip = function()
            local s = seenD[tkey]
            return s and GetTime() - s.t < 15
        end
    end
    queuedData[key] = true
    local total = #chunks
    for i, chunk in ipairs(chunks) do
        dataQ[#dataQ + 1] = { msg = head .. i .. "^" .. total .. "^" .. chunk, done = (i == total) and key or nil, skip = skip }
    end
end

local function Announce(char, prof, relay)
    local c = DB.chars[char]
    local p = c and c.profs[prof]
    if not p or not IsInGuild() then return end
    local msg = ("V^%s^%s^%d^%d^%d"):format(char, prof, p.ts or 0, p.skill or 0, p.max or 0)
    if not relay then return QueueCtrl(msg) end
    local key, ts = char .. "^" .. prof, p.ts or 0
    QueueCtrl(msg .. "^r", function()
        local s = seenV[key]
        return s and s.ts >= ts and s.t >= lastRollAt
    end)
end

local function AnnounceList(char, relay)
    local c = DB.chars[char]
    if not c or not c.profList or not c.profListTs then return end
    local msg = ("L^%s^%s^%d"):format(char, concat(c.profList, ","), c.profListTs)
    if not relay then return QueueCtrl(msg) end
    local ts = c.profListTs
    QueueCtrl(msg, function()
        local s = seenL[char]
        return s and s.ts >= ts and s.t >= lastRollAt
    end)
end

local function AnnounceAll()
    for char in pairs(DB.mine) do
        local c = DB.chars[char]
        if c and c.guild == ns.guild then
            AnnounceList(char)
            for prof in pairs(c.profs) do Announce(char, prof) end
        end
    end
end

-- Announce what we hold for guildmates whose owner is offline right now.
local function RelayAll()
    local list = {}
    for _, v in ipairs(ns.VisibleChars()) do
        if not DB.mine[v.key] and not ns.OwnerOnline(v.key) then list[#list + 1] = v.key end
    end
    -- Shuffle, so that different guildmates start with different characters.
    for i = #list, 2, -1 do
        local j = math.random(i)
        list[i], list[j] = list[j], list[i]
    end
    for _, char in ipairs(list) do
        AnnounceList(char, true)
        for prof in pairs(DB.chars[char].profs) do Announce(char, prof, true) end
    end
end

---------------------------------------------------------------------------
-- Storing my own scans
---------------------------------------------------------------------------
function ns.StoreMine(prof, skill, max, list, merge)
    if not prof or prof == "" then return end
    prof = CleanName(prof)
    if not ns.guild and IsInGuild() then ns.guild = GetGuildInfo("player") end
    local c = ns.GetChar(myKey, true)
    c.guild = ns.guild or c.guild
    local p = c.profs[prof]

    local seen, out = {}, {}
    local function add(t)
        local k = TokenKey(t)
        if not seen[k] then seen[k] = true; out[#out + 1] = t end
    end
    if merge and p and p.recipes then for _, t in ipairs(p.recipes) do add(t) end end
    for _, t in ipairs(list) do add(t) end
    table.sort(out, SortTokens)

    local oldSig = p and p.recipes and concat((function()
        local tmp = {}
        for i, t in ipairs(p.recipes) do tmp[i] = TokenKey(t) end
        return tmp
    end)(), ",")
    local newTmp = {}
    for i, t in ipairs(out) do newTmp[i] = TokenKey(t) end
    local newSig = concat(newTmp, ",")

    local changed = false
    if not p then
        p = {}
        c.profs[prof] = p
        changed = true
    end
    if oldSig ~= newSig then
        p.recipes = out
        p.ts = GetServerTime()
        changed = true
        ns.Print(("Saved %d %s recipes%s."):format(#out, prof,
            IsInGuild() and " - sharing with your guild" or " (join a guild to share them)"))
    end
    if p.skill ~= skill or p.max ~= max then
        p.skill, p.max = skill, max
        changed = true
    end
    if changed then
        Debounce("announce:" .. prof, 5, function() Announce(myKey, prof) end)
        RefreshUISoon()
    end
end

---------------------------------------------------------------------------
-- Scanning the profession window
---------------------------------------------------------------------------
local function TokenFromLink(link, name)
    if link then
        local id = link:match("enchant:(%d+)") or link:match("spell:(%d+)")
        if id then return tonumber(id) end
    end
    if name and name ~= "" then return CleanName(name) end
end

-- Skill level from the character's profession list (works even when the window's info is 0).
local function SkillFromProfessions(profName)
    if not GetProfessions or not GetProfessionInfo then return end
    for _, idx in pairs({ GetProfessions() }) do
        local name, _, rank, maxRank = GetProfessionInfo(idx)
        if name == profName then return rank, maxRank end
    end
end

-- Does this recipe belong to the profession that's open? Compares IDs first, then names.
local function RecipeBelongs(T, id, base)
    if not T.GetProfessionInfoByRecipeID then return true end
    local ok, pinfo = pcall(T.GetProfessionInfoByRecipeID, id)
    if not ok or not pinfo then return true end
    local baseID = base.professionID
    if baseID and baseID ~= 0 then
        if pinfo.professionID == baseID or pinfo.parentProfessionID == baseID then return true end
    end
    local want = base.professionName
    for _, n in ipairs({ pinfo.parentProfessionName or "", pinfo.professionName or "" }) do
        if n ~= "" and (n == want or n:find(want, 1, true) or want:find(n, 1, true)) then return true end
    end
    -- nothing to compare with: don't block the scan
    return not (pinfo.professionName and pinfo.professionName ~= "") and not (pinfo.parentProfessionName and pinfo.parentProfessionName ~= "")
end

local function ScanRetail()
    local T = C_TradeSkillUI
    if not T or not T.GetAllRecipeIDs then return end
    if (T.IsTradeSkillLinked and T.IsTradeSkillLinked())
        or (T.IsTradeSkillGuild and T.IsTradeSkillGuild()) then
        ns.Debug("Skipped: this is someone else's profession window.")
        return
    end
    local info = T.GetBaseProfessionInfo and T.GetBaseProfessionInfo()
    local profName = info and info.professionName
    if (not profName or profName == "") and GetTradeSkillLine then profName = GetTradeSkillLine() end
    if not profName or profName == "" or profName == "UNKNOWN" then
        ns.Debug("Profession window not ready yet (no name).")
        ns.scanRetries = (ns.scanRetries or 0) + 1
        if ns.scanRetries <= 5 then C_Timer.After(1, ns.Scan) end
        return
    end
    info = info or {}
    info.professionName = profName

    local ids = T.GetAllRecipeIDs()
    if not ids or #ids == 0 then
        ns.Debug(profName .. ": recipe list is empty so far, retrying...")
        ns.scanRetries = (ns.scanRetries or 0) + 1
        if ns.scanRetries <= 5 then C_Timer.After(1, ns.Scan) end
        return
    end

    -- Right after switching professions the list can still hold the previous one's recipes.
    -- Check a few recipes; if most don't belong, wait a moment and try again.
    local checked, wrong = 0, 0
    for i = 1, math.min(5, #ids) do
        checked = checked + 1
        if not RecipeBelongs(T, ids[i], info) then wrong = wrong + 1 end
    end
    if wrong > checked / 2 and (ns.scanRetries or 0) < 4 then
        ns.Debug(("%s: list still looks like another profession (%d/%d), retrying..."):format(profName, wrong, checked))
        ns.scanRetries = (ns.scanRetries or 0) + 1
        C_Timer.After(0.7, ns.Scan)
        return
    end
    ns.scanRetries = 0

    local learned = {}
    for _, id in ipairs(ids) do
        local ok, r = pcall(T.GetRecipeInfo, id)
        if ok and r and r.learned then learned[#learned + 1] = id end
    end

    local skill, max = info.skillLevel or 0, info.maxSkillLevel or 0
    local child = T.GetChildProfessionInfo and T.GetChildProfessionInfo()
    if child and child.maxSkillLevel and child.maxSkillLevel > 0 then
        skill, max = child.skillLevel or 0, child.maxSkillLevel
    end
    if (max or 0) == 0 then
        local r, m = SkillFromProfessions(profName)
        if r then skill, max = r, m end
    end

    ns.Debug(("%s: %d recipes in window, %d learned, skill %d/%d"):format(profName, #ids, #learned, skill or 0, max or 0))
    if #learned == 0 then
        ns.Debug(profName .. ": no learned recipes found - nothing to share.")
        return
    end
    ns.StoreMine(profName, skill, max, learned, false)
end

local function ScanClassicTrade()
    if not GetTradeSkillLine or not GetNumTradeSkills then return end
    if IsTradeSkillLinked and IsTradeSkillLinked() then return end
    local name, rank, max = GetTradeSkillLine()
    if not name or name == "UNKNOWN" then return end
    local n = GetNumTradeSkills()
    if not n or n == 0 then return end

    -- Collapsed categories hide their recipes, so expand everything first.
    for i = 1, n do
        local _, rtype, _, expanded = GetTradeSkillInfo(i)
        if (rtype == "header" or rtype == "subheader") and not expanded and ExpandTradeSkillSubClass then
            ExpandTradeSkillSubClass(0)
            return -- TRADE_SKILL_UPDATE will fire again and we rescan
        end
    end

    local list = {}
    for i = 1, n do
        local rname, rtype = GetTradeSkillInfo(i)
        if rname and rtype ~= "header" and rtype ~= "subheader" then
            local link = GetTradeSkillRecipeLink and GetTradeSkillRecipeLink(i)
            local tok = TokenFromLink(link, rname)
            if tok then list[#list + 1] = tok end
        end
    end
    -- merge=true: search/"have materials" filters can hide recipes, so never drop known ones.
    ns.StoreMine(name, rank or 0, max or 0, list, true)
end

local function ScanClassicCraft()
    if not GetCraftDisplaySkillLine or not GetNumCrafts then return end
    local name, rank, max = GetCraftDisplaySkillLine()
    if not name then return end -- e.g. Beast Training
    local list = {}
    for i = 1, GetNumCrafts() do
        local cname, _, ctype = GetCraftInfo(i)
        if cname and ctype ~= "header" then
            local link = (GetCraftRecipeLink and GetCraftRecipeLink(i)) or (GetCraftItemLink and GetCraftItemLink(i))
            local tok = TokenFromLink(link, cname)
            if tok then list[#list + 1] = tok end
        end
    end
    ns.StoreMine(name, rank or 0, max or 0, list, true)
end

local scanErrorShown = false
local function Scan()
    local fn = (C_TradeSkillUI and C_TradeSkillUI.GetAllRecipeIDs) and ScanRetail or ScanClassicTrade
    local ok, err = pcall(fn)
    if not ok and not scanErrorShown then
        scanErrorShown = true
        ns.Print("|cffff5555Couldn't read the profession window:|r " .. tostring(err))
        ns.Print("Please send this message to whoever maintains The Soggy Anvil.")
    end
end
ns.Scan = Scan

-- Drop professions this character no longer has (clients with GetProfessions only).
local function PruneMyProfs()
    if not GetProfessions or not GetProfessionInfo then return end
    local c = ns.GetChar(myKey, true)
    local have, list = {}, {}
    for _, idx in pairs({ GetProfessions() }) do
        local pname = GetProfessionInfo(idx)
        if pname then
            pname = CleanName(pname)
            have[pname] = true
            list[#list + 1] = pname
        end
    end
    if #list == 0 then return end -- data probably not loaded yet; don't wipe anything
    for prof in pairs(c.profs) do
        if not have[prof] then c.profs[prof] = nil end
    end
    table.sort(list)
    -- The timestamp lets others tell a newer list from an older copy someone passes on.
    if not c.profListTs or concat(list, ",") ~= concat(c.profList or {}, ",") then
        c.profListTs = GetServerTime()
    end
    c.profList = list
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
local incoming = {}
local seenQ = {}
local lastAnnounce = 0
ns.peers = {} -- name -> { version =, t = }  guildmates we've heard from this session

local function VersionNum(v)
    local a, b, c = tostring(v or ""):match("^(%d+)%.?(%d*)%.?(%d*)")
    if not a then return 0 end
    return tonumber(a) * 10000 + (tonumber(b) or 0) * 100 + (tonumber(c) or 0)
end

local warnedNewer = false
local function NotePeer(sender, version)
    local peer = ns.peers[sender]
    if not peer then
        peer = {}
        ns.peers[sender] = peer
    end
    peer.t = GetTime()
    if version and version ~= "" then
        peer.version = version
        if not warnedNewer and VersionNum(version) > VersionNum(VERSION) then
            warnedNewer = true
            ns.Print(("%s has a newer version (%s, you have %s). Updating helps everyone sync."):format(sender, version, VERSION))
        end
    end
end

local function HaveData(char, prof, ts)
    local c = DB.chars[char]
    local p = c and c.profs[prof]
    return p and p.ts and p.ts >= ts or false
end

-- True if chunks for this char/prof arrived in the last 10 seconds.
local function TransferActive(char, prof)
    local prefix = char .. "^" .. prof .. "^"
    for k, b in pairs(incoming) do
        if k:sub(1, #prefix) == prefix and GetTime() - b.last < 10 then return true end
    end
    return false
end

local retries = {}
local RequestProf

-- Called a while after asking: if the data still hasn't arrived (a chunk got lost, or
-- whoever had it logged off), ask again, up to 3 times.
local function CheckRequest(char, prof, ts)
    local key = char .. "^" .. prof
    if HaveData(char, prof, ts) then
        retries[key] = nil
        return
    end
    if TransferActive(char, prof) then
        Debounce("retry:" .. key, 15, function() CheckRequest(char, prof, ts) end)
        return
    end
    local n = (retries[key] or 0) + 1
    if n > 3 then
        retries[key] = nil
        ns.Debug(("Gave up on %s %s after 3 tries."):format(char, prof))
        return
    end
    retries[key] = n
    seenQ[key] = nil
    ns.Debug(("%s %s didn't arrive, asking again (try %d)."):format(char, prof, n))
    RequestProf(char, prof, ts)
end

function RequestProf(char, prof, ts)
    local key = char .. "^" .. prof
    -- Small random delay so that if several people need it, only one asks.
    Debounce("req:" .. key, 1 + math.random() * 3, function()
        if HaveData(char, prof, ts) then return end
        local t = seenQ[key]
        if not (t and GetTime() - t < 60) then
            seenQ[key] = GetTime()
            QueueCtrl("Q^" .. key)
        end
        Debounce("retry:" .. key, 30, function() CheckRequest(char, prof, ts) end)
    end)
end

-- True if this char dropped prof at or after ts (so data from ts is outdated).
local function Dropped(c, prof, ts)
    local d = c and c.dropped and c.dropped[prof]
    return d ~= nil and ts <= d
end

-- One chat line for everything that arrived in the last few seconds, not one per profession.
local gotList = {}
local function NoteReceived(char, prof, count)
    gotList[#gotList + 1] = ("%s's %s (%d)"):format(char, prof, count)
    Debounce("gotprint", 5, function()
        local shown = concat(gotList, ", ", 1, math.min(#gotList, 6))
        if #gotList > 6 then shown = shown .. (" and %d more"):format(#gotList - 6) end
        ns.Print("Got recipes: " .. shown .. ".")
        wipe(gotList)
    end)
end

local handlers = {}

local rollFrom = {}
handlers.R = function(sender)
    -- Answer each person at most every 30 seconds, in case someone sends R in a loop.
    if rollFrom[sender] and GetTime() - rollFrom[sender] < 30 then return end
    rollFrom[sender] = GetTime()
    lastRollAt = GetTime()
    -- Wait a random moment, so replies from the whole guild don't arrive at once.
    Debounce("rollreply", 1 + math.random() * 5, function()
        if GetTime() - lastAnnounce < 3 then return end
        lastAnnounce = GetTime()
        QueueCtrl("H^" .. VERSION)
        AnnounceAll()
        RelayAll()
    end)
end

handlers.H = function() end -- only tells us the sender's version (see NotePeer)

handlers.V = function(sender, char, prof, ts, skill, max, relayed)
    ts, skill, max = tonumber(ts), tonumber(skill), tonumber(max)
    if not char or not prof or not ts or DB.mine[char] then return end
    local key = char .. "^" .. prof
    local s = seenV[key]
    if not s or ts >= s.ts then seenV[key] = { ts = ts, t = GetTime() } end
    local c = ns.GetChar(char, true)
    c.guild = ns.guild
    if relayed ~= "r" then c.ownerChar = sender end
    if Dropped(c, prof, ts) then return end
    local p = c.profs[prof]
    if p and p.ts and p.ts >= ts then
        if p.ts == ts and (p.skill ~= skill or p.max ~= max) then
            p.skill, p.max = skill, max
            RefreshUISoon()
        end
        return
    end
    RequestProf(char, prof, ts)
end

handlers.Q = function(sender, char, prof)
    if not char or not prof then return end
    local key = char .. "^" .. prof
    seenQ[key] = GetTime()
    if DB.mine[char] then
        SendProf(char, prof)
        return
    end
    -- Someone else's character: help out if its owner is offline and our copy is the newest we know of.
    local c = DB.chars[char]
    local p = c and c.profs[prof]
    if not p or not p.ts or ns.OwnerOnline(char) or not ns.IsVisible(char, c) then return end
    local s = seenV[key]
    if s and s.ts > p.ts then return end
    Debounce("relay:" .. key, 1 + math.random() * 3, function() SendProf(char, prof, true) end)
end

handlers.L = function(sender, char, list, ts)
    if not char or DB.mine[char] then return end
    ts = tonumber(ts)
    if ts then
        local s = seenL[char]
        if not s or ts >= s.ts then seenL[char] = { ts = ts, t = GetTime() } end
    end
    local c = DB.chars[char]
    if not c then return end
    local have, arr = {}, {}
    for prof in (list or ""):gmatch("[^,]+") do
        have[prof] = true
        arr[#arr + 1] = prof
    end
    if ts then
        if c.profListTs and ts <= c.profListTs then return end
        c.profList, c.profListTs = arr, ts
    else
        c.ownerChar = sender -- version 1.1 only sends L for its own characters
    end
    c.dropped = c.dropped or {}
    local changed = false
    for prof, p in pairs(c.profs) do
        -- A profession learned after this list was made has a newer ts; keep it.
        if not have[prof] and (not ts or (p.ts or 0) < ts) then
            c.dropped[prof] = math.max(c.dropped[prof] or 0, ts or p.ts or 0)
            c.profs[prof] = nil
            changed = true
        end
    end
    if changed then RefreshUISoon() end
end

handlers.D = function(sender, char, prof, ts, skill, max, idx, total, data)
    ts, skill, max, idx, total = tonumber(ts), tonumber(skill), tonumber(max), tonumber(idx), tonumber(total)
    if not char or not prof or not ts or not idx or not total or DB.mine[char] then return end
    if idx < 1 or idx > total then return end
    local key = char .. "^" .. prof .. "^" .. ts
    seenD[key] = { t = GetTime() }
    local c = ns.GetChar(char, true)
    if Dropped(c, prof, ts) then return end
    local p = c.profs[prof]
    if p and p.ts and p.ts >= ts then return end

    local buf = incoming[key]
    if not buf then
        buf = { parts = {}, n = 0, t = GetTime() }
        incoming[key] = buf
    end
    buf.last = GetTime()
    if buf.parts[idx] == nil then
        buf.parts[idx] = data or ""
        buf.n = buf.n + 1
    end
    if buf.n < total then return end

    incoming[key] = nil
    local recipes = {}
    for i = 1, total do
        for tok in (buf.parts[i] or ""):gmatch("[^,]+") do
            local v = DecodeToken(tok)
            if v then recipes[#recipes + 1] = v end
        end
    end
    c.guild, c.updated = ns.guild, GetServerTime()
    c.profs[prof] = { ts = ts, skill = skill, max = max, recipes = recipes }
    NoteReceived(char, prof, #recipes)
    RefreshUISoon()
end

local function OnAddonMessage(prefix, msg, channel, sender)
    if prefix ~= PREFIX or channel ~= "GUILD" or not msg or not DB then return end
    sender = NormalizeName(sender)
    if not sender or sender == myKey then return end
    -- Data received before we know our guild name would be saved without it and never show.
    -- Skip it; it gets sent again after our own roll call.
    if not ns.guild then
        ns.guild = IsInGuild() and GetGuildInfo("player") or nil
        if not ns.guild then
            ns.Debug("Ignored a message from " .. sender .. ": guild name not loaded yet.")
            return
        end
    end
    local fields = { strsplit("^", msg) }
    local kind = fields[1]
    if kind == "D" then
        ns.Debug(("<- %s: recipes for %s %s (part %s of %s)"):format(sender, tostring(fields[2]), tostring(fields[3]), tostring(fields[7]), tostring(fields[8])))
    else
        ns.Debug(("<- %s: %s"):format(sender, msg:sub(1, 80)))
    end
    stats.recv[kind] = (stats.recv[kind] or 0) + 1
    NotePeer(sender, (kind == "R" or kind == "H") and fields[2] or nil)
    local h = handlers[kind]
    if h then h(sender, unpack(fields, 2)) end
end

-- Forget half-received transfers and old "seen" notes after 2 minutes.
local function CleanIncoming()
    local now = GetTime()
    for _, tbl in ipairs({ incoming, seenV, seenL, seenD }) do
        for k, b in pairs(tbl) do
            if now - b.t > 120 then tbl[k] = nil end
        end
    end
end

---------------------------------------------------------------------------
-- Guild roster
---------------------------------------------------------------------------
local Startup
local started = false
local function RebuildRoster()
    wipe(ns.roster)
    ns.rosterHasOffline = false
    ns.guild = IsInGuild() and GetGuildInfo("player") or nil
    local n = GetNumGuildMembers() or 0
    for i = 1, n do
        local name, _, _, _, _, _, _, _, online, _, class = GetGuildRosterInfo(i)
        if name then
            ns.roster[NormalizeName(name)] = { online = online and true or false, class = class }
            if not online then ns.rosterHasOffline = true end
        end
    end
    if ns.guild and not started and myKey then Startup() end
    RefreshUISoon()
end

---------------------------------------------------------------------------
-- Startup & events
---------------------------------------------------------------------------
function ns.Sync()
    if not IsInGuild() then
        ns.Print("You're not in a guild.")
        return
    end
    ns.guild = GetGuildInfo("player")
    QueueCtrl("R^" .. VERSION)
    AnnounceAll()
end

local startupTries = 0
function Startup()
    ns.guild = IsInGuild() and GetGuildInfo("player") or nil
    if not ns.guild then
        -- Right after login the guild name can still be missing. Ask for the roster and try again.
        if IsInGuild() and startupTries < 12 then
            startupTries = startupTries + 1
            ns.RequestRoster()
            C_Timer.After(5, function() if not started then Startup() end end)
        end
        return
    end
    started = true
    local c = ns.GetChar(myKey, true)
    c.guild = ns.guild
    c.class = select(2, UnitClass("player"))
    PruneMyProfs()
    ns.RequestRoster()
    ns.Sync()
end

local f = CreateFrame("Frame")
local function SafeRegister(ev) pcall(f.RegisterEvent, f, ev) end

f:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_LOGIN" then
        SoggyAnvilDB = SoggyAnvilDB or {}
        DB = SoggyAnvilDB
        DB.chars = DB.chars or {}
        DB.mine = DB.mine or {}
        myRealm = ""
        myKey = NormalizeName(UnitName("player"))
        -- older saves used "Name-Server" keys (or "Name-" on Forever): fold them into plain names
        for _, tbl in ipairs({ DB.chars, DB.mine }) do
            local old = {}
            for key in pairs(tbl) do
                if NormalizeName(key) ~= key then old[#old + 1] = key end
            end
            for _, key in ipairs(old) do
                local short = NormalizeName(key)
                if tbl[short] == nil then tbl[short] = tbl[key] end
                tbl[key] = nil
            end
        end
        DB.mine[myKey] = true
        RegisterPrefix(PREFIX)
        ns.RequestRoster()
        if ns.CreateMinimapButton then ns.CreateMinimapButton() end
        C_Timer.NewTicker(1, ProcessQueue)
        C_Timer.NewTicker(60, CleanIncoming)
        C_Timer.After(10, Startup)
    elseif event == "CHAT_MSG_ADDON" then
        OnAddonMessage(...)
    elseif event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_UPDATE"
        or event == "TRADE_SKILL_LIST_UPDATE" or event == "TRADE_SKILL_DATA_SOURCE_CHANGED" then
        Debounce("scan", 1, Scan)
    elseif event == "CRAFT_SHOW" or event == "CRAFT_UPDATE" then
        Debounce("scanCraft", 1, ScanClassicCraft)
    elseif event == "GUILD_ROSTER_UPDATE" then
        Debounce("roster", 1, RebuildRoster)
    elseif event == "PLAYER_GUILD_UPDATE" then
        Debounce("guild", 3, function()
            local old = ns.guild
            ns.guild = IsInGuild() and GetGuildInfo("player") or nil
            if ns.guild and ns.guild ~= old then Startup() end
        end)
    end
end)

for _, ev in ipairs({
    "PLAYER_LOGIN", "CHAT_MSG_ADDON", "GUILD_ROSTER_UPDATE", "PLAYER_GUILD_UPDATE",
    "TRADE_SKILL_SHOW", "TRADE_SKILL_UPDATE", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_DATA_SOURCE_CHANGED",
    "CRAFT_SHOW", "CRAFT_UPDATE",
}) do SafeRegister(ev) end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
SLASH_SOGGYANVIL1 = "/anvil"
SLASH_SOGGYANVIL2 = "/soggy"
SLASH_SOGGYANVIL3 = "/gp"
SlashCmdList.SOGGYANVIL = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if msg == "" then
        ns.ToggleUI()
    elseif msg == "sync" then
        ns.Sync()
        ns.Print("Asking guild for updates...")
    elseif msg == "clear" then
        for key in pairs(DB.chars) do
            if not DB.mine[key] then DB.chars[key] = nil end
        end
        ns.Print("Cleared all guildmates' data. Type /anvil sync to fetch it again.")
        RefreshUISoon()
    elseif msg == "debug" then
        ns.debug = not ns.debug
        ns.Print("Debug mode " .. (ns.debug and "ON - sync messages and scans will show in chat." or "off."))
        if ns.debug then ns.Scan() end
    elseif msg == "status" then
        ns.Print(("Version %s - you are '%s', guild: %s, messages waiting to send: %d"):format(
            VERSION, tostring(myKey), tostring(ns.guild), ns.QueueLength()))
        local recv = {}
        for kind, count in pairs(stats.recv) do recv[#recv + 1] = kind .. "=" .. count end
        table.sort(recv)
        ns.Print(("  Sent %d messages, %d failed%s. Received: %s"):format(stats.sent, stats.failed,
            stats.lastFail and (" (last failure: " .. stats.lastFail .. ")") or "",
            #recv > 0 and concat(recv, " ") or "nothing yet"))
        local peers = 0
        for _ in pairs(ns.peers) do peers = peers + 1 end
        ns.Print(("  Heard from %d guildmates with the addon this session (/anvil who lists them)."):format(peers))
        local n = 0
        for _, v in ipairs(ns.VisibleChars()) do
            n = n + 1
            for prof, p in pairs(v.c.profs) do
                ns.Print(("  %s - %s: %d recipes"):format(v.key, prof, #(p.recipes or {})))
            end
        end
        if n == 0 then ns.Print("  No recipes saved yet. Open a profession window.") end
    elseif msg == "who" then
        local list = {}
        for key, peer in pairs(ns.peers) do list[#list + 1] = { key = key, peer = peer } end
        table.sort(list, function(a, b) return a.key < b.key end)
        ns.Print(("Guildmates heard from this session (you have %s):"):format(VERSION))
        local heard = {}
        for _, e in ipairs(list) do
            heard[e.key] = true
            ns.Print(("  %s - %s%s"):format(e.key, e.peer.version or "1.1 or older",
                ns.IsOnline(e.key) and "" or " (offline now)"))
        end
        if #list == 0 then ns.Print("  Nobody yet. Try /anvil sync and check again in a few seconds.") end
        local silent = {}
        for key, r in pairs(ns.roster) do
            if r.online and key ~= myKey and not heard[key] then silent[#silent + 1] = key end
        end
        table.sort(silent)
        if #silent > 0 then
            ns.Print(("  Online but not heard from (%d): %s"):format(#silent, concat(silent, ", ", 1, math.min(#silent, 15))
                .. (#silent > 15 and ", ..." or "")))
            ns.Print("  They probably don't have the addon, or haven't opened a profession window yet.")
        end
    elseif msg == "minimap" then
        ns.ToggleMinimapButton()
    elseif msg:match("^search ") then
        ns.ShowUI(msg:match("^search (.+)"))
    else
        ns.Print("Commands:")
        ns.Print("  /anvil - open the window")
        ns.Print("  /anvil search <text> - open the window and search")
        ns.Print("  /anvil sync - ask the guild for fresh data")
        ns.Print("  /anvil clear - forget all guildmates' data (keeps yours)")
        ns.Print("  /anvil minimap - show/hide the minimap button")
        ns.Print("  /anvil status - show what's saved and syncing")
        ns.Print("  /anvil who - show which guildmates run the addon, and which version")
        ns.Print("  /anvil debug - show sync messages in chat (for troubleshooting)")
    end
end
