-- DearLord Stats 2.0 : right-click menu and slash commands
local ADDON, ns = ...

local function toggle(key, after)
    return function()
        ns.db[key] = not ns.db[key]
        if after then after() end
    end
end
local function resetLayout()
    local db, d = ns.db, ns.defaults
    for _, k in ipairs({ "xp", "threat", "meter", "growl", "ready", "shieldPos", "panel" }) do db[k] = { point = d[k].point, x = d[k].x, y = d[k].y } end
    db.scale, db.alpha, db.fontSize = d.scale, d.alpha, d.fontSize
    db.panelSize = nil
    for _, k in ipairs({ "meterW", "meterH", "threatW", "threatH" }) do db[k] = d[k] end
    ns.ApplyHudSettings()
    ns.say("positions and look reset")
end
local function applyAndRefresh() ns.ApplyHudSettings(); if ns.RefreshXP then ns.RefreshXP() end end

local ITEMS = {
    { text = "Open report", fn = function() ns.OpenPanel() end },
    { text = "Add a note…", fn = function() ns.OpenPanel("journal") end },
    { text = "Settings…", fn = function() ns.OpenPanel("settings") end },
    { text = "Reset session", fn = function() ns.ResetSession() end },
    { text = "Print level log", fn = function() ns.PrintLevelLog() end },
    { divider = true },
    { text = "Show XP window", key = "showXP", after = applyAndRefresh },
    { text = "Show threat window", key = "showThreat", after = function() if ns.RefreshThreat then ns.RefreshThreat() end end },
    { text = "Show damage meter", key = "showMeter", after = function() if ns.RefreshMeter then ns.RefreshMeter() end end },
    { text = "Fight recap after combat", key = "showRecap" },
    { text = "Gentle reminders", key = "nudges" },
    { text = "Dark background", key = "background", after = applyAndRefresh },
    { text = "Lock windows", key = "locked" },
    { divider = true },
    { text = "Reset positions", fn = function() ns.ResetLayout() end },
}

local legacy
function ns.ShowMenu(owner)
    if MenuUtil and MenuUtil.CreateContextMenu then
        MenuUtil.CreateContextMenu(owner, function(_, root)
            root:CreateTitle("DearLord Stats")
            for _, item in ipairs(ITEMS) do
                if item.divider then
                    if root.CreateDivider then root:CreateDivider() end
                elseif item.key then
                    root:CreateCheckbox(item.text, function() return ns.db[item.key] end, toggle(item.key, item.after))
                else
                    root:CreateButton(item.text, item.fn)
                end
            end
        end)
        return
    end
    if not (UIDropDownMenu_Initialize and ToggleDropDownMenu) then return end
    if not legacy then
        legacy = CreateFrame("Frame", "DearLordStatsMenu", UIParent, "UIDropDownMenuTemplate")
        UIDropDownMenu_Initialize(legacy, function()
            for _, item in ipairs(ITEMS) do
                if not item.divider then
                    local info = UIDropDownMenu_CreateInfo()
                    info.text = item.text
                    if item.key then info.checked, info.isNotRadio, info.func = ns.db[item.key], true, toggle(item.key, item.after)
                    else info.notCheckable, info.func = true, item.fn end
                    UIDropDownMenu_AddButton(info)
                end
            end
        end, "MENU")
    end
    ToggleDropDownMenu(1, nil, legacy, "cursor", 0, 0)
end

local HELP = "/dls (report) | settings | economy | loot | prices [name] | census | perf [on|off] | scan [force] | resetloot | note <text> | levels | summary | resetxp | lock | xp | threat [test|on|off] | meter [test|on|off|reset|copy|say|party|raid|guild] | ready | shield | windfury [test|on|off] | check | recap | nudges | bg | size <9-24> | scale <0.5-3> | alpha <0.2-1> | reset | errors"

SLASH_DEARLORDSTATS1 = "/dls"
SLASH_DEARLORDSTATS2 = "/dearlordstats"
SlashCmdList["DEARLORDSTATS"] = function(msg)
    ns.safe("slash", function()
        local raw = msg or ""
        local cmd, arg = raw:match("^(%S*)%s*(.-)$")
        cmd = (cmd or ""):lower()
        local db = ns.db
        if cmd == "" then ns.TogglePanel()
        elseif cmd == "note" then
            if ns.AddNote(arg) then ns.say("noted") else ns.OpenPanel("journal") end
        elseif cmd == "levels" or cmd == "log" then ns.PrintLevelLog()
        elseif cmd == "summary" then ns.OpenPanel("summary")
        elseif cmd == "resetxp" or cmd == "session" then ns.ResetSession()
        elseif cmd == "lock" then db.locked = not db.locked; ns.say(db.locked and "locked" or "unlocked")
        elseif cmd == "xp" then db.showXP = not db.showXP; applyAndRefresh()
        elseif cmd == "check" or cmd == "checks" or cmd == "health" then
            ns.say("client checks: " .. (ns.HealthSummary()))
            ns.OpenChecks()
        elseif cmd == "windfury" or cmd == "wf" then
            if arg == "test" or arg == "preview" then ns.WindfuryPreview(); ns.say("three made-up Windfury procs under the main window; nothing is kept")
            elseif arg == "off" or arg == "on" then db.windfury = arg == "on"; ns.say("Windfury line " .. arg)
            else ns.WindfurySay() end
        elseif cmd == "shield" then
            ns.ShieldPreview(20); ns.say("shield bar preview for 20 s: drag it where you want it (it can also be moved in the game's Edit Mode)")
        elseif cmd == "ready" then
            local missing = ns.ReadyShow(30)
            ns.say(missing == 0 and "ready: nothing missing" or ("ready: " .. missing .. " thing" .. (missing == 1 and "" or "s") .. " missing"))
        elseif cmd == "threat" then
            if arg == "test" or arg == "preview" then ns.ThreatPreview(20); ns.say("threat preview for 20 s: drag it where you want it")
            elseif arg == "off" or arg == "on" then db.showThreat = arg == "on"; ns.RefreshThreat(); ns.say("threat window " .. arg)
            elseif db.showThreat == false then ns.say("the threat window is off: /dls threat on")
            elseif not ns.ToggleThreat() then ns.say("threat window closed; it opens with your next fight (with a pet out or in a group)") end
        elseif cmd == "meter" or cmd == "dps" then
            if arg == "test" or arg == "preview" then ns.MeterPreview(20); ns.say("damage meter preview for 20 s: drag it, size it by the corner, point at a bar")
            elseif arg == "off" or arg == "on" then db.showMeter = arg == "on"; ns.RefreshMeter(); ns.say("damage meter " .. arg)
            elseif arg == "reset" then ns.MeterReset()
            elseif arg == "copy" or arg == "report" then ns.MeterCopyBox()
            elseif arg == "say" or arg == "party" or arg == "raid" or arg == "guild" then ns.MeterSend(arg:upper())
            elseif not ns.MeterAvailable() then ns.say("this client has no damage meter to read")
            else ns.say("damage meter " .. (ns.ToggleMeter() and "shown" or "hidden")) end
        elseif cmd == "recap" then db.showRecap = not db.showRecap; ns.say("fight recap " .. (db.showRecap and "on" or "off"))
        elseif cmd == "nudges" then db.nudges = not db.nudges; ns.say("reminders " .. (db.nudges and "on" or "off"))
        elseif cmd == "bg" then db.background = not db.background; applyAndRefresh()
        elseif cmd == "reset" then ns.ResetLayout()
        elseif cmd == "settings" or cmd == "config" or cmd == "options" then ns.OpenPanel("settings")
        elseif cmd == "loot" then ns.OpenPanel("loot")
        elseif cmd == "economy" or cmd == "advice" or cmd == "money" then ns.OpenPanel("economy")
        elseif cmd == "census" then ns.OpenPanel("census")
        elseif (cmd == "runs" or cmd == "dungeons" or cmd == "dungeon") and arg == "end" then ns.say(ns.EndRun() and "run ended" or "no run going")
        elseif cmd == "runs" or cmd == "dungeons" or cmd == "dungeon" then ns.OpenPanel("dungeons")
        elseif cmd == "perf" then
            if arg == "off" or arg == "on" then db.perfWarn = arg == "on"; ns.say("slow-work warnings " .. arg); return end
            local list = {}
            for label, e in pairs((db.diag and db.diag.slow) or {}) do list[#list + 1] = { label = label, e = e } end
            table.sort(list, function(a, b) return a.e.max > b.e.max end)
            if #list == 0 then ns.say("nothing in this addon has taken 50 ms or more") end
            for i = 1, math.min(8, #list) do
                local e = list[i].e
                print(string.format("   %s: %d times over 50 ms, slowest %d ms, last %d ms %s", list[i].label, e.n, e.max, e.lastMs or 0, e.last and date("%H:%M:%S", e.last) or ""))
            end
            if collectgarbage then print(string.format("   Lua memory (all addons): %.1f MB", collectgarbage("count") / 1024)) end
        elseif cmd == "prices" or cmd == "price" or cmd == "ah" then ns.OpenPanel("prices", arg ~= "" and arg or nil)
        elseif cmd == "resetloot" then ns.ResetLoot()
        elseif cmd == "scan" then
            local ok, why, wait = ns.AuctionScan(arg == "force", "slash")
            if ok then ns.say("auction scan requested")
            elseif why == "noapi" then ns.say("this client has no auction house scan API")
            elseif why == "closed" then ns.say("open the auction house first")
            elseif why == "busy" then ns.say("a scan is already running")
            elseif why == "throttled" then ns.say("next scan possible in " .. ns.shortTime(wait) .. " (the game allows one every 15 minutes); /dls scan force to try anyway") end
        elseif cmd == "size" and tonumber(arg) then db.fontSize = math.min(24, math.max(9, math.floor(tonumber(arg)))); applyAndRefresh()
        elseif cmd == "scale" and tonumber(arg) then db.scale = math.min(3, math.max(0.5, tonumber(arg))); applyAndRefresh()
        elseif cmd == "alpha" and tonumber(arg) then db.alpha = math.min(1, math.max(0.2, tonumber(arg))); applyAndRefresh()
        elseif cmd == "errors" then
            local errs = db.errors or {}
            if #errs == 0 then ns.say("no errors logged") return end
            ns.say(#errs .. " logged error(s), newest last:")
            for i = math.max(1, #errs - 4), #errs do print("   x" .. errs[i].count .. " [" .. errs[i].where .. "] " .. (errs[i].msg:match("^[^\n]*") or "")) end
        else ns.say(HELP) end
    end)
end
