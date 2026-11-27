-- DearLord Stats : dungeon runs
-- Each visit to a dungeon or raid is counted on its own, from walking in to walking out: XP, looted
-- coin, grey items at a vendor, the other items at a vendor and at the auction house, and the profit;
-- with the fights, kills, deaths, damage, quests, levels, group and best drop on the side. Leaving
-- files the run in a log kept for every character of the account.
-- Coming back into the same dungeon within 15 minutes (a corpse run, a trip to a vendor) carries the
-- same run on, and the time outside is not counted. A /reload or a logout inside keeps it open.
local ADDON, ns = ...
local N, S, B = ns.N, ns.S, ns.B

local REJOIN = 15 * 60        -- seconds away after which a run is over
local LATE = 10               -- loot or XP that arrives just after the loading screen still counts
local KEEP = 500              -- runs kept in the log

local function store()
    local db = ns.db
    if not db then return nil end
    if type(db.runs) ~= "table" then db.runs = {} end
    db.runs.list = db.runs.list or {}
    return db.runs
end

-- the run still going: always the newest, marked open
local function openRun()
    local r = store()
    local last = r and r.list[#r.list]
    return (last and last.open) and last or nil
end
ns.OpenRun = openRun

-- the dungeon or raid you are in, or nil
local function where()
    if not IsInInstance then return nil end
    local ok, inside, kind = pcall(IsInInstance)
    if not ok or not B(inside) then return nil end
    kind = S(kind)
    if kind ~= "party" and kind ~= "raid" then return nil end
    local name, id
    if GetInstanceInfo then
        local ok2, n, _, _, _, _, _, _, iid = pcall(GetInstanceInfo)
        if ok2 then name, id = S(n), N(iid) end
    end
    if not name or name == "" then name = (GetRealZoneText and S(GetRealZoneText())) or (ns.zone and ns.zone()) end
    return (name and name ~= "") and name or "?", kind, id
end

local function empty(run)
    return (run.xp or 0) == 0 and (run.coin or 0) == 0 and next(run.items or {}) == nil and (run.fights or 0) == 0 and (run.secs or 0) < 60
end

local function close(run)
    run.open, run.inside = nil, nil
    run.ended = run.seen or run.started
    local r = store()
    if empty(run) and r.list[#r.list] == run then table.remove(r.list) end      -- walked in and straight out: nothing to keep
    if ns.PanelDirty then ns.PanelDirty() end
end

local function noteGroup(run)
    if not (GetNumGroupMembers and UnitName) then return end
    local n = N(GetNumGroupMembers()) or 0
    if n <= 1 then return end
    local raid = IsInRaid and B(IsInRaid())
    run.group = run.group or {}
    local count = 0
    for _ in pairs(run.group) do count = count + 1 end
    for i = 1, raid and n or n - 1 do
        local unit = (raid and "raid" or "party") .. i
        local name = S((UnitName(unit)))
        if name and name ~= "" and not run.group[name] and count < 40 and name ~= S((UnitName("player"))) then
            local _, class = UnitClass(unit)
            run.group[name] = S(class) or "?"
            count = count + 1
        end
    end
end

local function start(name, kind, id)
    local r = store()
    local now = time()
    local run = { open = true, inside = true, char = ns.charKey, dungeon = name, kind = kind, map = id, started = now, seen = now,
        secs = 0, level = ns.curLevel, levelEnd = ns.curLevel, xp = 0, coin = 0, grey = 0, vendor = 0, items = {},
        fights = 0, kills = 0, deaths = 0, close = 0, dmg = 0, taken = 0, combat = 0, bigPull = 0, quests = 0 }
    noteGroup(run)
    r.list[#r.list + 1] = run
    while #r.list > KEEP do table.remove(r.list, 1) end
    if ns.PanelDirty then ns.PanelDirty() end
    return run
end

-- where are we now: start, carry on, step out or close
local function check()
    if not ns.db or not ns.charKey then return end
    local run = openRun()
    local now = time()
    local name, kind, id = where()
    if run and (run.char ~= ns.charKey or now - (run.seen or run.started) > REJOIN or (name and name ~= run.dungeon)) then
        close(run); run = nil
    end
    if name then
        if run then
            if not run.inside then run.inside, run.left = true, nil end
            run.seen = now
            noteGroup(run)
        else
            start(name, kind, id)
        end
    elseif run and run.inside then
        run.inside, run.left = false, now
    end
end
ns.RunsCheck = check

-- "Ruins of Lordaeron has been reset.": a fresh copy, so going back in starts a new run. Only the
-- player who resets gets that line; the others end theirs with the button on the run's page.
local RESET = (function()
    local s = type(INSTANCE_RESET_SUCCESS) == "string" and INSTANCE_RESET_SUCCESS or "%s has been reset."
    return "^" .. s:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%s", "(.+)") .. "$"
end)()
ns.On("CHAT_MSG_SYSTEM", function(msg)
    msg = S(msg)
    local name = msg and msg:match(RESET)
    local run = name and openRun()
    if run and not run.inside and name:lower() == (run.dungeon or ""):lower() then
        run.reset = true
        close(run)
    end
end, "runs:reset")

-- the button: end the open run now; standing inside, a new one starts at once
function ns.EndRun()
    local run = openRun()
    if not run then return false end
    run.endedByHand = true
    close(run)
    check()
    return true
end

-- the run that loot, XP or a fight belongs to, if any
local function current()
    local run = openRun()
    if not run or run.char ~= ns.charKey then return nil end
    if run.inside or (run.left and time() - run.left <= LATE) then return run end
end

function ns.RunAddXP(gain)
    local run = current()
    if run and gain and gain > 0 then run.xp = run.xp + gain end
end

function ns.RunAddCoin(copper)
    local run = current()
    if run and copper and copper > 0 then run.coin = run.coin + copper end
end

function ns.RunAddItem(id, quality, price, count, name)
    local run = current()
    if not run then return end
    count, price, quality = count or 1, price or 0, quality or 1
    local value = price * count
    if quality == 0 then run.grey = run.grey + value else run.vendor = run.vendor + value end
    if id then
        local it = run.items[id] or { n = 0, q = quality, p = price, name = name }
        it.n, it.p = it.n + count, price
        run.items[id] = it
    end
    if quality >= 2 then
        local b = run.best
        if not b or quality > b.q or (quality == b.q and price > (b.p or 0)) then run.best = { id = id, name = name, q = quality, p = price } end
    end
end

function ns.RunAddFight(f)
    local run = current()
    if not run or not f then return end
    run.fights = run.fights + 1
    run.kills = run.kills + (f.kills or 0)
    run.combat = run.combat + (f.duration or 0)
    run.dmg = run.dmg + (f.dmg or 0) + (f.petDmg or 0)
    run.taken = run.taken + (f.taken or 0)
    if f.close then run.close = run.close + 1 end
    if (f.mobs or 0) > run.bigPull then run.bigPull = f.mobs end
end

function ns.RunAddDeath()
    local run = current()
    if run then run.deaths = run.deaths + 1 end
end

----------------------------------------------------------------------
-- what a run was worth
----------------------------------------------------------------------
-- the auction house's net for a stack: only a backed price counts (a lone listing is no price)
local function auctionNet(id, n)
    if type(id) ~= "number" or not (ns.AuctionBacked and ns.AuctionFairPrice and ns.AuctionNet) then return nil end
    local ok, backed = pcall(ns.AuctionBacked, id)
    if not ok or not backed then return nil end
    local ok2, fair = pcall(ns.AuctionFairPrice, id)
    return (ok2 and fair and fair > 0) and ns.AuctionNet(fair, n) or nil
end

function ns.RunItems(run)
    local list = {}
    for id, it in pairs(run.items or {}) do
        local vendor = (it.p or 0) * it.n
        local net = it.q >= 1 and auctionNet(id, it.n) or nil
        list[#list + 1] = { id = id, name = it.name or "?", q = it.q, n = it.n, vendor = vendor, net = net, best = math.max(vendor, net or 0),
            sellAt = net and (net > vendor and "ah" or "vendor") or nil }
    end
    table.sort(list, function(a, b) if a.best ~= b.best then return a.best > b.best end return a.name < b.name end)
    return list
end

-- coin + grey + every other stack at the better of vendor and auction house; per hour over the time inside
function ns.RunValue(run)
    local v = { coin = run.coin or 0, grey = run.grey or 0, vendor = run.vendor or 0, ah = 0, ahItems = 0, unpriced = 0, best = 0 }
    for _, it in ipairs(ns.RunItems(run)) do
        if it.q >= 1 then
            if it.net then v.ah, v.ahItems = v.ah + it.net, v.ahItems + 1 else v.unpriced = v.unpriced + 1 end
            v.best = v.best + it.best
        end
    end
    v.profit = v.coin + v.grey + v.best
    local secs = run.secs or 0
    v.gph = secs >= 60 and v.profit / secs * 3600 or nil
    v.xph = (run.xp or 0) > 0 and secs >= 60 and run.xp / secs * 3600 or nil
    return v
end

-- runs of one character (or all), newest first
function ns.RunsFor(charKey)
    local out, r = {}, store()
    if not r then return out end
    for i = #r.list, 1, -1 do
        local run = r.list[i]
        if not charKey or run.char == charKey then out[#out + 1] = run end
    end
    return out
end

-- the characters that have runs, most runs first
function ns.RunChars()
    local count, r = {}, store()
    for _, run in ipairs(r and r.list or {}) do if run.char then count[run.char] = (count[run.char] or 0) + 1 end end
    local keys = {}
    for k in pairs(count) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) if count[a] ~= count[b] then return count[a] > count[b] end return a < b end)
    return keys, count
end

-- the middle value (the mean of the two middle ones for an even count); nil for an empty list
local function median(list)
    local n = #list
    if n == 0 then return nil end
    table.sort(list)
    if n % 2 == 1 then return list[(n + 1) / 2] end
    return (list[n / 2] + list[n / 2 + 1]) / 2
end
ns.Median = median

-- per dungeon: runs, time, profit and XP (the XP only over the runs that gave some), the median run
-- (a run cut short, the tank gone after the first pull, hardly moves it) and the best run by profit
function ns.RunsByDungeon(runs)
    local by, order = {}, {}
    for _, run in ipairs(runs) do
        local d = by[run.dungeon]
        if not d then
            d = { name = run.dungeon, runs = 0, secs = 0, profit = 0, xp = 0, xpSecs = 0, deaths = 0, m = { secs = {}, profit = {}, gph = {}, xp = {}, xph = {} } }
            by[run.dungeon] = d; order[#order + 1] = d
        end
        local v = ns.RunValue(run)
        d.runs, d.secs, d.profit, d.deaths = d.runs + 1, d.secs + (run.secs or 0), d.profit + v.profit, d.deaths + (run.deaths or 0)
        if (run.xp or 0) > 0 then
            d.xp, d.xpSecs = d.xp + run.xp, d.xpSecs + (run.secs or 0)
            table.insert(d.m.xp, run.xp)
            if v.xph then table.insert(d.m.xph, v.xph) end
        end
        table.insert(d.m.secs, run.secs or 0); table.insert(d.m.profit, v.profit)
        if v.gph then table.insert(d.m.gph, v.gph) end
        if not d.best or v.profit > d.bestValue.profit then d.best, d.bestValue = run, v end
    end
    for _, d in ipairs(order) do
        d.avgSecs, d.avgProfit = d.secs / d.runs, d.profit / d.runs
        d.gph = d.secs >= 60 and d.profit / d.secs * 3600 or nil
        d.xph = d.xpSecs >= 60 and d.xp / d.xpSecs * 3600 or nil
        d.median = { secs = median(d.m.secs), profit = median(d.m.profit), gph = median(d.m.gph), xp = median(d.m.xp), xph = median(d.m.xph) }
        d.m = nil
    end
    -- the typical run decides the order: the median gold per hour, the overall one while there is none
    table.sort(order, function(a, b) return (a.median.gph or a.gph or 0) > (b.median.gph or b.gph or 0) end)
    return order
end

-- for the XP window: the run you are in, or nil
function ns.RunHud()
    if not ns.db or ns.db.showRun == false then return nil end
    local run = openRun()
    if not run or not run.inside or run.char ~= ns.charKey then return nil end
    local v = ns.RunValue(run)
    return { name = run.dungeon, secs = run.secs or 0, xp = run.xp or 0, xph = v.xph, profit = v.profit, gph = v.gph }
end

----------------------------------------------------------------------
-- events
----------------------------------------------------------------------
for _, ev in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }) do
    ns.On(ev, function() check() end, "runs:" .. ev)
end
ns.On("GROUP_ROSTER_UPDATE", function() local run = current(); if run and run.inside then noteGroup(run) end end, "runs:group")
ns.On("QUEST_TURNED_IN", function() local run = current(); if run then run.quests = run.quests + 1 end end, "runs:quest")
ns.On("PLAYER_LEVEL_UP", function(level) local run = current(); if run then run.levelEnd = N(level) or ((run.levelEnd or 0) + 1) end end, "runs:level")
ns.Every(1, function(dt)
    local run = openRun()
    if not run then return end
    local now = time()
    if run.inside and run.char == ns.charKey then
        run.secs, run.seen = run.secs + dt, now
    elseif not run.inside and now - (run.seen or run.started) > REJOIN then
        close(run)
    end
end, "runs:tick")
