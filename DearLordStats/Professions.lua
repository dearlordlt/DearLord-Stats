-- DearLord Stats 2.0 : Professions
-- Skill-ups per hour, gathering per zone, trainer reminders, "craft now", a shopping list to
-- the next milestone, gentle nudges for forgotten professions, and a too-low-skill log.
local ADDON, ns = ...
local N, S, T, B = ns.N, ns.S, ns.T, ns.B
local TS = C_TradeSkillUI

local GATHER_CAST = { ["Mining"] = "Mining", ["Herb Gathering"] = "Herbalism", ["Skinning"] = "Skinning", ["Fishing"] = "Fishing" }
local CLOTH = { { id = 2589, name = "Linen Cloth", upTo = 80 }, { id = 2592, name = "Wool Cloth", upTo = 150 },
    { id = 4306, name = "Silk Cloth", upTo = 210 }, { id = 4338, name = "Mageweave Cloth", upTo = 260 },
    { id = 14047, name = "Runecloth", upTo = 300 } }
local RANK_CAP = 300

local ranks = {}                   -- name -> { rank, max, primary }
local pendingGather
local lastActive                   -- { name, t } most recent profession activity

----------------------------------------------------------------------
-- current professions and skill-ups
----------------------------------------------------------------------
local function scanProfessions()
    local out = {}
    if not (GetProfessions and GetProfessionInfo) then return out end
    local idx = { GetProfessions() }
    for pos = 1, 6 do
        local i = N(idx[pos])
        if i then
            local name, _, rank, max = GetProfessionInfo(i)
            name, rank, max = S(name), N(rank), N(max)
            if name and rank and max then out[name] = { rank = rank, max = max, primary = pos <= 2 } end
        end
    end
    return out
end

local function sessionProf(name)
    local p = ns.session.prof[name]
    if not p then
        p = { ups = 0, gathers = 0, first = time() }
        ns.session.prof[name] = p
    end
    return p
end

local function checkMilestones(name, info)
    local char = ns.char
    if info.rank >= info.max and info.max < RANK_CAP then
        ns.Nudge("cap:" .. name .. info.max, string.format("%s%s|r %sis capped at %d. Skill-ups are lost until you train the next rank.|r",
            ns.AMBER, name, ns.LABEL, info.max), "professions")
    elseif info.max - info.rank <= 10 and info.max < RANK_CAP then
        ns.Nudge("near:" .. name .. info.max, string.format("%s%s %d/%d|r %s. Train the next rank soon so you don't cap.|r",
            ns.WHITE, name, info.rank, info.max, ns.LABEL), "professions")
    end
    local unlocks = char.unlocks[name]
    if unlocks then
        for service, req in pairs(unlocks) do
            local flag = "unlock:" .. name .. ":" .. service
            if info.rank >= req and not char.flags[flag] then
                if ns.Nudge(flag, string.format("%s%s %d|r%s:|r %s%s|r %scan be trained now|r",
                    ns.WHITE, name, info.rank, ns.LABEL, ns.BLUE, service, ns.LABEL), "professions") then
                    char.flags[flag] = true
                end
            end
        end
    end
end

local function refreshRanks(quiet)
    if not ns.char or not ns.session then return end
    local now = scanProfessions()
    for name, info in pairs(now) do
        local before = ranks[name]
        if before and info.rank > before.rank then
            local p = sessionProf(name)
            p.ups, p.last = p.ups + (info.rank - before.rank), time()
            lastActive = { name = name, t = GetTime() }
        end
        ns.char.prof[name] = { rank = info.rank, max = info.max, primary = info.primary }
        if not quiet then checkMilestones(name, info) end
    end
    for name in pairs(ns.char.prof) do if not now[name] then ns.char.prof[name] = nil end end   -- unlearned
    ranks = now
    if ns.PanelDirty then ns.PanelDirty() end
end

-- the profession being worked on right now (for the XP window), or nil after 5 idle minutes
function ns.ProfessionHudInfo()
    if not lastActive or GetTime() - lastActive.t > 300 then return nil end
    local name = lastActive.name
    local info, p = ranks[name], ns.session.prof[name]
    if not p then return nil end
    local elapsed = time() - (p.first or time())
    return { name = name, rank = info and info.rank, max = info and info.max, ups = p.ups, gathers = p.gathers,
        rate = (p.ups > 0 and elapsed >= 300) and (p.ups / elapsed * 3600) or nil }
end

function ns.ProfessionHudLine()
    if not lastActive or GetTime() - lastActive.t > 300 then return nil end
    local name = lastActive.name
    local info, p = ranks[name], ns.session.prof[name]
    if not p then return nil end
    local L, W = ns.LABEL, ns.WHITE
    local parts = {}
    if info then parts[#parts + 1] = string.format("%s%s|r %s%d/%d|r", L, name, W, info.rank, info.max)
    else parts[#parts + 1] = L .. name .. "|r" end
    if p.ups > 0 then
        local elapsed = time() - p.first
        local rate = elapsed >= 300 and string.format("  %s%.0f/h|r", L, p.ups / elapsed * 3600) or ""
        parts[#parts + 1] = string.format("%s+%d|r%s", ns.GREEN, p.ups, rate)
    end
    if p.gathers > 0 then parts[#parts + 1] = string.format("%s%d|r %sgathers|r", W, p.gathers, L) end
    return table.concat(parts, "   ")
end

----------------------------------------------------------------------
-- gathering and the too-low-skill log
----------------------------------------------------------------------
local lootPrefix = type(LOOT_ITEM_SELF) == "string" and LOOT_ITEM_SELF:match("^(.-)%%s") or "You receive loot"

ns.On("UNIT_SPELLCAST_SUCCEEDED", function(unit, _, spellID)
    if S(unit) ~= "player" then return end
    local prof = GATHER_CAST[ns.spellName(spellID) or ""]
    if not prof or not ns.char then return end
    local zone = ns.zone()
    pendingGather = { prof = prof, zone = zone, t = GetTime() }
    local p = sessionProf(prof)
    p.gathers, p.last = p.gathers + 1, time()
    lastActive = { name = prof, t = GetTime() }
    local z = ns.char.gather[zone] or {}
    ns.char.gather[zone] = z
    z[prof] = z[prof] or { gathers = 0, items = {} }
    z[prof].gathers = z[prof].gathers + 1
end, "prof:gather")

ns.On("CHAT_MSG_LOOT", function(msg)
    msg = S(msg)
    if not msg or not pendingGather or GetTime() - pendingGather.t > 5 then return end
    if lootPrefix and msg:sub(1, #lootPrefix) ~= lootPrefix then return end
    local item = msg:match("%[(.-)%]")
    if not item then return end
    local count = tonumber(msg:match("x(%d+)%.?%s*$")) or 1
    local rec = ns.char.gather[pendingGather.zone] and ns.char.gather[pendingGather.zone][pendingGather.prof]
    if rec then rec.items[item] = (rec.items[item] or 0) + count end
end, "prof:loot")

local lowSkillPattern
do
    local s = ERR_USE_LOCKED_WITH_SPELL_KNOWN_SI
    if type(s) == "string" then
        s = s:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
        lowSkillPattern = "^" .. s .. "$"
    end
end

ns.On("UI_ERROR_MESSAGE", function(_, msg)
    msg = S(msg)
    if not msg or not lowSkillPattern or not ns.char then return end
    local skill, req = msg:match(lowSkillPattern)
    req = tonumber(req)
    if not skill or not req then return end
    local node
    if GameTooltip and GameTooltip:IsShown() and GameTooltipTextLeft1 then node = S(GameTooltipTextLeft1:GetText()) end
    local zone = ns.zone()
    local key = zone .. "|" .. (node or "?") .. "|" .. req
    for _, e in ipairs(ns.char.lowskill) do if e.key == key then e.t = time(); return end end
    table.insert(ns.char.lowskill, { key = key, zone = zone, node = node, skill = skill, req = req, t = time(),
        had = ranks[skill] and ranks[skill].rank })
    if #ns.char.lowskill > 40 then table.remove(ns.char.lowskill, 1) end
    if ns.PanelDirty then ns.PanelDirty() end
end, "prof:lowskill")

----------------------------------------------------------------------
-- trainer memory: visit a profession trainer once and the addon remembers what unlocks when
----------------------------------------------------------------------
local CATEGORY = { available = true, unavailable = true, used = true }
local function scanTrainer()
    if not (GetNumTrainerServices and GetTrainerServiceInfo and GetTrainerServiceSkillReq) or not ns.char then return end
    if IsTradeskillTrainer and B(IsTradeskillTrainer()) == false then return end
    local n = N(GetNumTrainerServices()) or 0
    ns.diagOnce("trainerSample", function()
        local out = {}
        for i = 1, math.min(n, 6) do out[i] = ns.dump({ GetTrainerServiceInfo(i) }) .. " req=" .. ns.dump({ GetTrainerServiceSkillReq(i) }) end
        return table.concat(out, " ;; ")
    end)
    for i = 1, n do
        local info = { GetTrainerServiceInfo(i) }
        local name, category = S(info[1]), nil
        for j = 2, 4 do local v = S(info[j]); if v and CATEGORY[v] then category = v; break end end
        local skill, req = GetTrainerServiceSkillReq(i)
        skill, req = S(skill), N(req)
        if name and category and skill and req and req > 0 then
            ns.char.unlocks[skill] = ns.char.unlocks[skill] or {}
            if category == "used" then ns.char.unlocks[skill][name] = nil
            else ns.char.unlocks[skill][name] = req end
        end
    end
    if ns.PanelDirty then ns.PanelDirty() end
end

----------------------------------------------------------------------
-- recipe memory: open a profession window and the addon remembers your recipes
----------------------------------------------------------------------
-- the materials a recipe always needs: { { id, qty } }
local function reagentsOf(sch)
    local reagents = {}
    for _, slot in ipairs(sch and T(sch.reagentSlotSchematics) or {}) do
        slot = T(slot)
        local first = slot and T(slot.reagents) and T(slot.reagents[1])
        local itemID, qty = first and N(first.itemID), slot and N(slot.quantityRequired)
        if itemID and qty and qty > 0 and B(slot.required) ~= false and (N(slot.reagentType) or 1) == 1 then
            reagents[#reagents + 1] = { id = itemID, qty = qty }
        end
    end
    return reagents
end

-- returns nil when done, or a short reason when the window was not ready yet (the caller retries)
local function scanRecipes()
    TS = TS or C_TradeSkillUI
    if not (TS and TS.GetAllRecipeIDs and TS.GetRecipeInfo and TS.GetBaseProfessionInfo) then return "api missing", true end
    if not ns.char then return "no character yet" end
    for _, fn in ipairs({ "IsTradeSkillLinked", "IsTradeSkillGuild" }) do
        if TS[fn] and B((TS[fn]())) then return fn, true end        -- someone else's recipes: do not retry
    end
    local base = T(TS.GetBaseProfessionInfo())
    local prof = base and S(base.professionName)
    if not prof or prof == "" then return "no profession name" end
    local ids = T(TS.GetAllRecipeIDs())
    if not ids or #ids == 0 then return "no recipe ids" end
    local list = {}
    for _, id in ipairs(ids) do
        local info = T(TS.GetRecipeInfo(id))
        if info and B(info.learned) and not B(info.isGatheringRecipe) and not B(info.isDummyRecipe) then
            local sch = TS.GetRecipeSchematic and T(TS.GetRecipeSchematic(id, false))
            local reagents = reagentsOf(sch)
            -- what it makes and how many: the advisor prices the product against its materials
            local out = sch and N(sch.outputItemID)
            local qmin, qmax = sch and N(sch.quantityMin), sch and N(sch.quantityMax)
            list[#list + 1] = { id = id, name = S(info.name) or "?", diff = N(info.relativeDifficulty) or 3,
                trivial = N(info.maxTrivialLevel), reagents = reagents, out = out,
                qmin = (qmin and qmin > 1) and qmin or nil, qmax = (qmax and qmax > 1) and qmax or nil }
        end
    end
    ns.diagOnce("recipeSample", function() return ns.dump(T(TS.GetRecipeSchematic and TS.GetRecipeSchematic(ids[1], false))) end)
    ns.char.recipes[prof] = { scanned = time(), rank = N(base.skillLevel), max = N(base.maxSkillLevel), list = list, outputs = true }
    if ns.AdviceDirty then ns.AdviceDirty() end
    if ns.PanelDirty then ns.PanelDirty() end
end

-- what can be crafted for skill-ups right now from the bags: orange always gives a point,
-- yellow usually does, green only sometimes (still worth it when the materials are just sitting there)
function ns.CraftNow(prof)
    local cache = ns.char and ns.char.recipes[prof]
    if not cache then return nil end
    local have, order = {}, {}
    for _, r in ipairs(cache.list) do
        if r.diff <= 2 and #r.reagents > 0 then order[#order + 1] = r end
    end
    table.sort(order, function(a, b)
        if a.diff ~= b.diff then return a.diff < b.diff end
        local qa, qb = 0, 0
        for _, x in ipairs(a.reagents) do qa = qa + x.qty end
        for _, x in ipairs(b.reagents) do qb = qb + x.qty end
        return qa < qb
    end)
    local out = { orange = 0, yellow = 0, green = 0, list = {}, scanned = cache.scanned, rank = cache.rank }
    for _, r in ipairs(order) do
        local times = math.huge
        for _, x in ipairs(r.reagents) do
            if have[x.id] == nil then have[x.id] = ns.itemCount(x.id) end
            times = math.min(times, math.floor(have[x.id] / x.qty))
        end
        if times ~= math.huge and times > 0 then
            for _, x in ipairs(r.reagents) do have[x.id] = have[x.id] - x.qty * times end
            if r.diff == 0 then out.orange = out.orange + times
            elseif r.diff == 1 then out.yellow = out.yellow + times
            else out.green = out.green + times end
            out.list[#out.list + 1] = { name = r.name, times = times, diff = r.diff }
        end
    end
    out.expected = out.orange + out.yellow * 0.75 + out.green * 0.3      -- rough number of points to expect
    return out
end

-- materials to reach the next milestone (rank cap or a remembered trainer unlock)
function ns.ShoppingList(prof)
    local cache, info = ns.char and ns.char.recipes[prof], ranks[prof]
    if not cache or not info or info.rank >= info.max then return nil end
    local target, reason = info.max, "rank cap"
    for service, req in pairs(ns.char.unlocks[prof] or {}) do
        if req > info.rank and req < target then target, reason = req, service end
    end
    local need = target - info.rank
    local best, bestCost
    for pass = 0, 1 do
        for _, r in ipairs(cache.list) do
            if r.diff == pass and #r.reagents > 0 and (not r.trivial or r.trivial >= target) then
                local cost = 0
                for _, x in ipairs(r.reagents) do cost = cost + x.qty end
                if not best or cost < bestCost then best, bestCost = r, cost end
            end
        end
        if best then break end
    end
    if not best then return { target = target, reason = reason, need = need } end
    local crafts = best.diff == 0 and need or math.ceil(need * 1.5)
    local mats = {}
    for _, x in ipairs(best.reagents) do
        local total, have = x.qty * crafts, ns.itemCount(x.id)
        mats[#mats + 1] = { name = ns.itemName(x.id), total = total, have = have, short = math.max(0, total - have) }
    end
    return { target = target, reason = reason, need = need, recipe = best.name, crafts = crafts, yellow = best.diff ~= 0, mats = mats }
end

----------------------------------------------------------------------
-- gentle nudges, checked once a minute out of combat, at most one at a time
----------------------------------------------------------------------
local function checkNudges()
    local char = ns.char
    if not char or not ns.db.nudges then return end
    for name, info in pairs(ranks) do
        if info.rank < info.max then
            local cn = ns.CraftNow(name)
            if cn and cn.orange >= 5 then
                if ns.Nudge("craft:" .. name, string.format("%s%s|r%s:|r %s%d|r %sskill-ups craftable from your bags|r",
                    ns.WHITE, name, ns.LABEL, ns.GREEN, cn.orange, ns.LABEL), "professions") then return end
            end
        end
    end
    local fa = ranks["First Aid"]
    if fa and fa.rank < fa.max and not char.recipes["First Aid"] then
        for _, c in ipairs(CLOTH) do
            if fa.rank < c.upTo then
                local count = ns.itemCount(c.id)
                if count >= 10 then
                    if ns.Nudge("cloth:" .. c.id, string.format("%s%d %s|r %sin bags: about %d First Aid bandages|r",
                        ns.WHITE, count, c.name, ns.LABEL, math.floor(count / 2)), "professions") then return end
                end
                break
            end
        end
    end
    local level = N(UnitLevel("player")) or 0
    if level >= 10 and next(ranks) ~= nil then
        for _, sec in ipairs({ "First Aid", "Cooking" }) do
            local flag = "nosecondary:" .. sec
            if not ranks[sec] and not char.flags[flag] then
                if ns.Nudge(flag, string.format("%sNo %s yet on this character. Any trainer in a starting town teaches it.|r", ns.LABEL, sec), "professions") then
                    char.flags[flag] = true
                    return
                end
            end
        end
    end
end

----------------------------------------------------------------------
-- a view for the report and the summary
----------------------------------------------------------------------
function ns.ProfessionsView()
    local out = {}
    for name, info in pairs(ranks) do
        local p = ns.session.prof[name]
        local unlocks = {}
        for service, req in pairs(ns.char.unlocks[name] or {}) do unlocks[#unlocks + 1] = { service = service, req = req, ready = info.rank >= req } end
        table.sort(unlocks, function(a, b) return a.req < b.req end)
        out[#out + 1] = { name = name, rank = info.rank, max = info.max, primary = info.primary,
            ups = p and p.ups or 0, gathers = p and p.gathers or 0,
            rate = (p and p.ups > 0 and time() - p.first >= 300) and p.ups / (time() - p.first) * 3600 or nil,
            craft = ns.CraftNow(name), shopping = ns.ShoppingList(name), unlocks = unlocks }
    end
    table.sort(out, function(a, b)
        if a.primary ~= b.primary then return a.primary end
        return a.name < b.name
    end)
    return out
end

----------------------------------------------------------------------
-- the profession window: under the materials of the selected recipe, what one craft costs and what it
-- brings in, from the addon's own auction scans and the vendors it has met
----------------------------------------------------------------------
local craftInfo, craftHooked
local function schematicForm()
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    return page and page.SchematicForm or nil
end
local function coin(c) return ns.money(c) end
local function craftMoney(form, info)
    info = T(info) or (form.GetRecipeInfo and T(form:GetRecipeInfo()))
    local id = info and N(info.recipeID)
    TS = TS or C_TradeSkillUI
    if not (id and TS and TS.GetRecipeSchematic and ns.RecipeMoney) then return nil end
    local sch = T(TS.GetRecipeSchematic(id, false))
    if not sch then return nil end
    local reagents = reagentsOf(sch)
    if #reagents == 0 then return nil end
    local qmin, qmax = N(sch.quantityMin) or 1, N(sch.quantityMax) or 1
    local m = ns.RecipeMoney(reagents, N(sch.outputItemID), (math.max(1, qmin) + math.max(qmin, qmax, 1)) / 2)
    m.recipe = S(info.name) or "Recipe"
    return m
end
local function craftLines(m)
    local L, W = ns.LABEL, ns.WHITE
    local one
    if #m.missing == 0 then one = L .. "Materials|r " .. W .. coin(m.cost) .. "|r"
    elseif #m.missing == #m.parts then one = L .. "Materials:|r " .. ns.AMBER .. "no price yet|r"
    else one = L .. "Materials|r " .. W .. coin(m.cost) .. "|r" .. L .. " + |r" .. ns.AMBER .. "no price for " .. table.concat(m.missing, ", ") .. "|r" end
    -- what it sells for, then the difference: a line that says "loss" alone does not say against what
    local where = m.where == "AH" and "at the auction house" or "to a vendor"
    local two, three
    if m.rev then two = L .. "Sells for|r " .. W .. coin(m.rev) .. "|r" .. L .. "  " .. where .. "|r"
    elseif m.out then two = L .. "No sale price known for what it makes|r" end
    if m.profit then
        three = (m.profit >= 0 and (ns.GREEN .. "Profit|r ") or (ns.RED .. "Loss|r ")) .. W .. coin(math.abs(m.profit)) .. "|r"
            .. L .. "  if you make it to sell|r"
    end
    return one, two, three
end
local function craftTip(self)
    local m = self.money
    if not m then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(m.recipe .. (m.qty ~= 1 and ("  (makes " .. m.qty .. ")") or ""))
    for _, p in ipairs(m.parts) do
        local right
        if p.cost then right = ns.strip(ns.money(p.cost)) .. (p.from == "vendor" and "  vendor" or ("  auction, " .. (p.age or "?")))
        else right = "no price" end
        GameTooltip:AddDoubleLine(p.qty .. " " .. p.name, right, 0.86, 0.88, 0.92, p.cost and 1 or 1, p.cost and 1 or 0.7, p.cost and 1 or 0.3)
    end
    if m.out then
        GameTooltip:AddLine(" ")
        if m.ahPrice then
            GameTooltip:AddDoubleLine("Auction house", ns.strip(ns.money(m.ahPrice)) .. " each, " .. ns.strip(ns.money(m.ahRev)) .. " after the cut", 0.86, 0.88, 0.92, 1, 1, 1)
            if m.ahStray then
                GameTooltip:AddLine("A listing at " .. ns.strip(ns.money(m.ahStray)) .. " is left out: far under what the others ask, it gets bought, not matched.", 0.6, 0.6, 0.6, true)
            elseif m.ahLowest and m.ahLowest ~= m.ahPrice then
                GameTooltip:AddLine("The lowest today is " .. ns.strip(ns.money(m.ahLowest)) .. "; it went for less on recent days, so less is counted.", 0.6, 0.6, 0.6, true)
            end
        elseif m.ahUnproven then
            GameTooltip:AddLine("Listed at " .. ns.strip(ns.money(m.ahUnproven)) .. " at the auction house, not counted: " .. tostring(m.ahWhy) .. ".", 0.6, 0.6, 0.6, true)
        else
            GameTooltip:AddLine("Not on the auction house at your last scan.", 0.6, 0.6, 0.6, true)
        end
        if (m.vendorRev or 0) > 0 then GameTooltip:AddDoubleLine("A vendor pays", ns.strip(ns.money(m.vendorRev)), 0.86, 0.88, 0.92, 1, 1, 1) end
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Profit or loss: what it sells for, less what the materials cost to buy today. Materials already in your bags count too, as you could sell them instead.", 0.6, 0.6, 0.6, true)
    GameTooltip:AddLine("Auction prices come from your own scans (the Scan button at the auction house, or /dls scan).", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
end
local function placeCraftInfo(f, form)
    f:ClearAllPoints()
    -- Auctionator writes its own two lines in this place: while it is installed, ours go under them
    local other = _G.AuctionatorCraftingInfoProfessionsFrame
    if other and other.Total and other.IsShown and other:IsShown() then
        f:SetPoint("TOPLEFT", other.Total, "BOTTOMLEFT", 0, -6)
        return
    end
    local reagents = form.Reagents
    if type(reagents) ~= "table" then f:SetPoint("BOTTOMLEFT", form, "BOTTOMLEFT", 28, 64); return end
    local low, lowY = reagents, N(reagents:GetBottom())
    local list = {}
    if type(form.OptionalReagents) == "table" then list[#list + 1] = form.OptionalReagents end
    for _, x in ipairs(type(form.extraSlotFrames) == "table" and form.extraSlotFrames or {}) do
        if type(x) == "table" then list[#list + 1] = x end
    end
    for _, x in ipairs(list) do
        local y = x.IsShown and x:IsShown() and x.GetBottom and N(x:GetBottom())
        if y and lowY and y < lowY then low, lowY = x, y end
    end
    local dx = (N(reagents:GetLeft()) or 0) - (N(low:GetLeft()) or N(reagents:GetLeft()) or 0)
    f:SetPoint("TOPLEFT", low, "BOTTOMLEFT", dx, -8)
end
local function updateCraftInfo(info)
    local form = schematicForm()
    if not form then return end
    if ns.db and ns.db.craftInfo == false then if craftInfo then craftInfo:Hide() end return end
    local m = craftMoney(form, info)
    if not m then if craftInfo then craftInfo:Hide() end return end
    if not craftInfo then
        craftInfo = CreateFrame("Frame", "DearLordStatsCraftInfo", form)
        craftInfo:SetSize(320, 30)
        craftInfo.text = craftInfo:CreateFontString(nil, "OVERLAY")
        craftInfo.text:SetPoint("TOPLEFT", craftInfo, "TOPLEFT", 0, 0)
        craftInfo.text:SetJustifyH("LEFT")
        craftInfo.text:SetWidth(320)
        if craftInfo.text.SetSpacing then craftInfo.text:SetSpacing(3) end
        craftInfo:EnableMouse(true)
        craftInfo:SetScript("OnEnter", function(self) ns.safe("craftinfo:tip", function() craftTip(self) end) end)
        craftInfo:SetScript("OnLeave", function() GameTooltip:Hide() end)
        ns.craftInfo = craftInfo
    end
    craftInfo.text:SetFont(ns.FontPath(), 12, "")
    craftInfo.text:SetShadowColor(0, 0, 0, 1); craftInfo.text:SetShadowOffset(1, -1)
    local one, two, three = craftLines(m)
    craftInfo.money = m
    craftInfo.text:SetText(one .. (two and ("\n" .. two) or "") .. (three and ("\n" .. three) or ""))
    craftInfo:SetHeight(16 * (1 + (two and 1 or 0) + (three and 1 or 0)))
    placeCraftInfo(craftInfo, form)
    craftInfo:Show()
end
function ns.RefreshCraftInfo()
    local form = schematicForm()
    if form and form.IsShown and form:IsShown() then ns.safe("craftinfo", updateCraftInfo) end
end
local function hookCraftInfo()
    local form = schematicForm()
    if not form then return end
    if not craftHooked and hooksecurefunc and type(form.Init) == "function" then
        craftHooked = true
        -- the window calls Init each time a recipe is picked
        hooksecurefunc(form, "Init", function(_, info) ns.safe("craftinfo", function() updateCraftInfo(info) end) end)
    end
    ns.After(0.1, ns.RefreshCraftInfo, "prof:craftinfo")
end
ns.On("TRADE_SKILL_SHOW", hookCraftInfo, "prof:craftinfo")

local queuedRecipes, queuedTrainer = false, false
local function tryRecipes(attempt)
    local reason, final = scanRecipes()
    ns.db.diag.recipeScan = reason or "ok"
    if reason and not final and attempt < 6 then
        ns.After(0.7, function() tryRecipes(attempt + 1) end, "prof:recipes")
    else
        queuedRecipes = false
    end
end
local function queueRecipes()
    if queuedRecipes then return end
    queuedRecipes = true
    ns.After(0.5, function() tryRecipes(1) end, "prof:recipes")
end
ns.On("TRADE_SKILL_SHOW", queueRecipes, "prof:show")
ns.On("TRADE_SKILL_LIST_UPDATE", queueRecipes, "prof:list")
ns.On("NEW_RECIPE_LEARNED", queueRecipes, "prof:learned")
local function queueTrainer()
    if queuedTrainer then return end
    queuedTrainer = true
    ns.After(0.5, function() queuedTrainer = false; scanTrainer() end, "prof:trainer")
end
ns.On("TRAINER_SHOW", queueTrainer, "prof:trainershow")
ns.On("TRAINER_UPDATE", queueTrainer, "prof:trainerupdate")
ns.On("SKILL_LINES_CHANGED", function() refreshRanks(false) end, "prof:skilllines")
ns.On("CHAT_MSG_SKILL", function() ns.After(0.2, function() refreshRanks(false) end, "prof:skillmsg") end, "prof:skillmsg")
ns.OnLogin(function() ranks = {}; refreshRanks(true); ranks = scanProfessions() end, "prof:login")
ns.Every(60, function() if not (InCombatLockdown and InCombatLockdown()) then checkNudges() end end, "prof:nudges")

----------------------------------------------------------------------
-- herb and ore names in tooltips (the node in the world; on this client the minimap's text is secret): coloured by what this
-- character's skill makes of them, with the skill the node needs. Red: cannot gather it yet;
-- orange, yellow, green: a skill-up for sure, likely, unlikely; grey: no skill-up any more.
----------------------------------------------------------------------
local NODES = {
    Mining = { ["Copper Vein"] = 1, ["Tin Vein"] = 65, ["Incendicite Mineral Vein"] = 65, ["Silver Vein"] = 75,
        ["Ooze Covered Silver Vein"] = 75, ["Lesser Bloodstone Deposit"] = 75, ["Iron Deposit"] = 125,
        ["Indurium Mineral Vein"] = 150, ["Gold Vein"] = 155, ["Ooze Covered Gold Vein"] = 155, ["Mithril Deposit"] = 175,
        ["Ooze Covered Mithril Deposit"] = 175, ["Truesilver Deposit"] = 230, ["Ooze Covered Truesilver Deposit"] = 230,
        ["Dark Iron Deposit"] = 230, ["Small Thorium Vein"] = 245, ["Ooze Covered Thorium Vein"] = 245,
        ["Rich Thorium Vein"] = 275, ["Ooze Covered Rich Thorium Vein"] = 275, ["Small Obsidian Chunk"] = 305,
        ["Large Obsidian Chunk"] = 305 },
    Herbalism = { ["Peacebloom"] = 1, ["Silverleaf"] = 1, ["Earthroot"] = 15, ["Mageroyal"] = 50, ["Briarthorn"] = 70,
        ["Stranglekelp"] = 85, ["Bruiseweed"] = 100, ["Wild Steelbloom"] = 115, ["Grave Moss"] = 120, ["Kingsblood"] = 125,
        ["Liferoot"] = 150, ["Fadeleaf"] = 160, ["Goldthorn"] = 170, ["Khadgar's Whisker"] = 185, ["Wintersbite"] = 195,
        ["Firebloom"] = 205, ["Purple Lotus"] = 210, ["Arthas' Tears"] = 220, ["Sungrass"] = 230, ["Blindweed"] = 235,
        ["Ghost Mushroom"] = 245, ["Gromsblood"] = 250, ["Golden Sansam"] = 260, ["Dreamfoil"] = 270,
        ["Mountain Silversage"] = 280, ["Plaguebloom"] = 285, ["Icecap"] = 290, ["Black Lotus"] = 300 },
}
local NODE = {}
for prof, list in pairs(NODES) do for name, need in pairs(list) do NODE[name] = { prof = prof, need = need } end end
ns.GATHER_NODES = NODE
local NODE_HEX = { red = "ffff3030", orange = "ffff8040", yellow = "ffffff00", green = "ff40c040", grey = "ff9d9d9d" }
local NODE_WORD = { orange = "skill-up", yellow = "likely skill-up", green = "unlikely skill-up", grey = "no skill-up" }

-- the gathering colours: orange up to 25 points past the requirement, yellow to 50, green to 100, then grey
-- (the first nodes count from 0: Copper Vein turns yellow at 25 and grey at 100)
function ns.NodeDifficulty(need, rank)
    if not rank or rank < need then return "red" end
    if need == 1 then need = 0 end
    if rank < need + 25 then return "orange" end
    if rank < need + 50 then return "yellow" end
    if rank < need + 100 then return "green" end
    return "grey"
end

local function nodePiece(piece, profs)
    local bare = piece:gsub("|T.-|t", ""):gsub("|A.-|a", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    bare = bare:match("^%s*(.-)%s*$")
    local node = NODE[bare]
    if not node then return piece end
    local info = profs[node.prof]
    local rank = info and info.rank
    local level = ns.NodeDifficulty(node.need, rank)
    local tag = level ~= "red" and NODE_WORD[level] or rank and ("you " .. rank) or ("no " .. node.prof)
    local s, e = piece:find(bare, 1, true)
    return piece:sub(1, s - 1) .. "|c" .. NODE_HEX[level] .. bare .. "  " .. node.need .. " · " .. tag .. "|r" .. piece:sub(e + 1)
end

-- a tooltip line, which may hold several names (one per dot under the mouse): nil when nothing in it is a node
function ns.NodeTipText(text, profs)
    local out, pos, changed = {}, 1, false
    while true do
        local s, e = text:find("\n", pos, true)
        local s2, e2 = text:find("|n", pos, true)
        if s2 and (not s or s2 < s) then s, e = s2, e2 end
        local piece = text:sub(pos, s and s - 1 or -1)
        local new = nodePiece(piece, profs)
        if new ~= piece then changed = true end
        out[#out + 1] = new
        if not s then break end
        out[#out + 1] = text:sub(s, e)
        pos = e + 1
    end
    return changed and table.concat(out) or nil
end

local function decorateNodes(tt)
    if not (ns.db and ns.db.nodeTips ~= false and ns.char) or not tt:IsShown() then return end
    if tt.IsForbidden and tt:IsForbidden() then return end
    local name = tt.GetName and tt:GetName()
    if not name then return end
    local changed = false
    for i = 1, math.min(N(tt:NumLines()) or 0, 30) do
        local fs = _G[name .. "TextLeft" .. i]
        local text = fs and fs.GetText and S(fs:GetText())
        local new = text and ns.NodeTipText(text, ns.char.prof or {})
        if new then fs:SetText(new); changed = true end
    end
    if changed then pcall(tt.Show, tt) end                      -- widen it to the longer text
end
ns.DecorateNodeTip = decorateNodes
if GameTooltip and GameTooltip.HookScript then
    GameTooltip:HookScript("OnShow", function(tt) ns.safe("prof:nodetip", function() decorateNodes(tt) end) end)
end
-- the client's own call for the minimap's tooltip, where there is one
if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType and Enum.TooltipDataType.MinimapMouseover ~= nil then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.MinimapMouseover, function(tooltip)
        ns.safe("prof:nodetip", function() decorateNodes(tooltip) end)
    end)
end

-- the minimap rewrites its tooltip while the mouse moves over the dots: look again often
ns.Every(0.1, function() if GameTooltip and GameTooltip:IsShown() then decorateNodes(GameTooltip) end end, "prof:nodetip")
ns.OnLogin(function() if ns.db.diag then ns.db.diag.nodeTip, ns.db.diag.nodeTipData = nil, nil end end, "prof:nodetip:login")

----------------------------------------------------------------------
-- the trainer window, sorted: what you can train now first, then what you cannot yet, then what
-- you already know; within each by the skill (professions) or level it needs. In the pet's own
-- training window ("Train Beast") the game offers every rank as if new: the ranks your pet already
-- knows (read from its spellbook) count as known, hidden unless the "Already Known" filter is on,
-- otherwise faded. Only the order and the fading change: each row still trains its own service.
----------------------------------------------------------------------
local TYPE_ORDER = { available = 1, unavailable = 2, used = 3 }
local PET_TRAINER = 3                                           -- C_Trainer.GetTrainerType() of the pet's own window
local trainer = { hookedUpdate = false, hookedInit = false, known = {}, sorting = false }
ns.trainerSort = trainer

local function rankOf(text) return tonumber(type(text) == "string" and text:match("(%d+)") or nil) or 0 end

-- the pet's spellbook: name -> highest rank (0 for a spell without ranks)
local function petRanks()
    local out = {}
    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Pet
    for i = 1, 80 do
        local ok, name, sub
        if C_SpellBook and C_SpellBook.GetSpellBookItemName and bank then ok, name, sub = pcall(C_SpellBook.GetSpellBookItemName, i, bank)
        elseif GetSpellBookItemName then ok, name, sub = pcall(GetSpellBookItemName, i, "pet")
        else break end
        if not ok or name == nil then break end
        name = S(name)
        if name then out[name] = math.max(out[name] or 0, rankOf(S(sub))) end
    end
    return out
end

local function trainerType()
    if C_Trainer and C_Trainer.GetTrainerType then return N((C_Trainer.GetTrainerType())) end
end

local function nodeData(node) return type(node) == "table" and (node.GetData and node:GetData() or node.data) or nil end

-- each service in the list: its state, what it needs, and whether the pet already knows it
local function serviceFacts(index, pet)
    local name, kind, _, _, rank = GetTrainerServiceInfo(index)
    name, kind, rank = S(name), S(kind), S(rank)
    local need = 0
    if GetTrainerServiceSkillReq then need = N((select(2, GetTrainerServiceSkillReq(index)))) or 0 end
    local level = GetTrainerServiceLevelReq and N((GetTrainerServiceLevelReq(index))) or 0
    local r = rankOf(rank)
    local knows = pet and name and pet[name] ~= nil and (r <= pet[name] or (pet[name] == 0 and r <= 1))
    if knows then kind = "used" end
    return { name = name or "", order = TYPE_ORDER[kind] or 2, need = need, level = level, rank = r, known = knows and true or false }
end

local function fade(button)
    local data = button and button.GetElementData and button:GetElementData()
    local index = type(data) == "table" and N(data.skillIndex)
    button:SetAlpha(index and trainer.known[index] and 0.45 or 1)
end

local function sortTrainer()
    if trainer.sorting or not ns.db or ns.db.trainerSort == false then return end
    local frame = _G.ClassTrainerFrame
    local box = type(frame) == "table" and frame.ScrollBox
    local dp = box and box.GetDataProvider and box:GetDataProvider()
    if not (dp and dp.Enumerate and dp.SetSortComparator) or not GetTrainerServiceInfo then return end
    trainer.sorting = true
    local pet = trainerType() == PET_TRAINER and petRanks() or nil
    local facts, nodes = {}, {}
    trainer.known = {}
    for _, node in dp:Enumerate(nil, nil, false) do
        local data = nodeData(node)
        local index = type(data) == "table" and N(data.skillIndex)
        if index then
            facts[index] = serviceFacts(index, pet)
            if facts[index].known then trainer.known[index] = true; nodes[#nodes + 1] = node end
        end
    end
    -- known pet ranks: gone unless the "Already Known" filter asks for them
    local showKnown = GetTrainerServiceTypeFilter and B(GetTrainerServiceTypeFilter("used")) == true
    if pet and not showKnown and dp.Remove then
        for _, node in ipairs(nodes) do pcall(dp.Remove, dp, node) end
    end
    local function key(node)
        local data = nodeData(node)
        local index = type(data) == "table" and N(data.skillIndex) or 0
        return facts[index], index
    end
    dp:SetSortComparator(function(a, b)
        local fa, ia = key(a)
        local fb, ib = key(b)
        if not (fa and fb) then return ia < ib end
        if fa.order ~= fb.order then return fa.order < fb.order end
        if fa.need ~= fb.need then return fa.need < fb.need end
        if fa.level ~= fb.level then return fa.level < fb.level end
        if fa.name ~= fb.name then return fa.name < fb.name end
        if fa.rank ~= fb.rank then return fa.rank < fb.rank end
        return ia < ib
    end, true)
    if box.ForEachFrame then box:ForEachFrame(fade) end
    trainer.sorted = (trainer.sorted or 0) + 1
    trainer.sorting = false
end
ns.SortTrainer = function() local ok = ns.safe("prof:trainersort", sortTrainer); if not ok then trainer.sorting = false end end

local function hookTrainer()
    if not hooksecurefunc then return end
    if not trainer.hookedUpdate and type(_G.ClassTrainerFrame_Update) == "function" then
        trainer.hookedUpdate = true
        hooksecurefunc("ClassTrainerFrame_Update", function() ns.SortTrainer() end)
    end
    if not trainer.hookedInit and type(_G.ClassTrainerFrame_InitServiceButton) == "function" then
        trainer.hookedInit = true
        hooksecurefunc("ClassTrainerFrame_InitServiceButton", function(button) ns.safe("prof:trainerfade", fade, button) end)
    end
end
-- every click on Train, for the saved variables (diag.trainClicks): which service it asked for, with
-- what the list said about it, and whether the server answered within three seconds. If Train ever
-- does nothing, this tells a wrong row (the sorting) from a stuck window (the game)
local lastClick
local function noteTrainClick()
    local d = ns.db and ns.db.diag
    local frame = _G.ClassTrainerFrame
    if not d or type(frame) ~= "table" then return end
    local sel = N(frame.selectedService)
    local name, kind, rank
    if sel and GetTrainerServiceInfo then
        local n, k, _, _, r = GetTrainerServiceInfo(sel)
        name, kind, rank = S(n), S(k), S(r)
    end
    lastClick = { t = time(), sel = sel, name = name, kind = kind, rank = rank, sorted = ns.db.trainerSort ~= false,
        type = trainerType(), services = GetNumTrainerServices and N(GetNumTrainerServices()) or nil, answer = "none" }
    d.trainClicks = d.trainClicks or {}
    table.insert(d.trainClicks, lastClick)
    while #d.trainClicks > 10 do table.remove(d.trainClicks, 1) end
end
local function noteAnswer(what)
    if lastClick and lastClick.answer == "none" and time() - lastClick.t <= 3 then lastClick.answer = what end
end
ns.On("TRAINER_UPDATE", function() noteAnswer("list updated") end, "prof:trainclick:update")
ns.On("CHAT_MSG_SYSTEM", function(msg) msg = S(msg); if msg then noteAnswer(msg:sub(1, 80)) end end, "prof:trainclick:sys")
ns.On("UI_ERROR_MESSAGE", function(_, msg) msg = S(msg); if msg then noteAnswer("error: " .. msg:sub(1, 80)) end end, "prof:trainclick:err")
local function hookTrainButton()
    local frame = _G.ClassTrainerFrame
    local button = type(frame) == "table" and frame.TrainButton
    if trainer.hookedButton or not (button and button.HookScript) then return end
    trainer.hookedButton = true
    button:HookScript("OnClick", function() ns.safe("prof:trainclick", noteTrainClick) end)
end

ns.On("ADDON_LOADED", function(name) if name == "Blizzard_TrainerUI" then hookTrainer(); hookTrainButton() end end, "prof:trainerhook")
ns.On("TRAINER_SHOW", hookTrainButton, "prof:trainclick:show")
ns.On("TRAINER_SHOW", function() hookTrainer(); ns.After(0, ns.SortTrainer, "prof:trainersort") end, "prof:trainersort:show")
ns.On("TRAINER_UPDATE", function() ns.After(0, ns.SortTrainer, "prof:trainersort") end, "prof:trainersort:update")
ns.OnLogin(function() hookTrainer(); if ns.db.diag then ns.db.diag.trainerProbe = nil end end, "prof:trainerhook:login")
