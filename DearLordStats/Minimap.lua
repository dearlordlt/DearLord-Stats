-- DearLord Stats : the minimap stays where you drag it, per character
-- Only while BasicMinimap is loaded: it makes the minimap draggable and saves the spot, but on
-- this client the game's own layout puts the minimap back afterwards when you log in. This
-- remembers the spot you last dragged it to on each character and puts it back there after the
-- game is done, and again whenever it is moved away. Without BasicMinimap it does nothing.
-- Only out of combat.
local ADDON, ns = ...
local N, S, B = ns.N, ns.S, ns.B

local state = { hooked = nil, dragging = false, applied = 0, pending = false }
ns.minimapKeep = state

local function hasBasicMinimap()
    local loaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
    return loaded and B(loaded("BasicMinimap")) == true or false
end

local function active()
    return ns.db and ns.char and ns.db.minimapKeep ~= false and type(_G.Minimap) == "table" and hasBasicMinimap()
end

local function inCombat() return InCombatLockdown and B(InCombatLockdown()) == true end

-- where the minimap is now: point, the point on UIParent, x, y (nil when it hangs off another frame)
local function current()
    local mm = _G.Minimap
    local p, rel, rp, x, y = mm:GetPoint(1)
    p, rp, x, y = S(p), S(rp), N(x), N(y)
    local onParent = rel == nil or rel == UIParent
    return p, rp, x, y, onParent
end

-- the spot for this character: its own, else the one BasicMinimap saved last
local function wanted()
    if ns.char.minimapPos then return ns.char.minimapPos end
    local sv = type(_G.BasicMinimapSV) == "table" and _G.BasicMinimapSV
    local profiles = sv and type(sv.profiles) == "table" and sv.profiles
    if not profiles then return nil end
    local key = sv.profileKeys and UnitName and GetRealmName and sv.profileKeys[(S(UnitName("player")) or "") .. " - " .. (S(GetRealmName()) or "")]
    local prof = profiles[key or "Default"] or profiles.Default
    local pos = prof and prof.position
    if type(pos) == "table" and type(pos[1]) == "string" and type(pos[3]) == "number" then return { pos[1], pos[2], pos[3], pos[4] } end
end

local function save()
    if not active() then return end
    local p, rp, x, y, onParent = current()
    if p and rp and x and y and onParent then ns.char.minimapPos = { p, rp, math.floor(x * 10 + 0.5) / 10, math.floor(y * 10 + 0.5) / 10 } end
end

local function apply()
    if not active() or state.dragging then return end
    if inCombat() then state.pending = true; return end
    state.pending = false
    local pos = wanted()
    if not pos then return end
    local p, rp, x, y, onParent = current()
    if onParent and p == pos[1] and rp == pos[2] and x and y and math.abs(x - pos[3]) < 1 and math.abs(y - pos[4]) < 1 then return end
    local mm = _G.Minimap
    mm:ClearAllPoints()
    mm:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    state.applied = state.applied + 1
end
ns.ApplyMinimapPlace = apply

-- BasicMinimap sets its drag scripts when it starts, and again when its options change: hook them
-- each time they are new
local function hook()
    local mm = _G.Minimap
    if type(mm) ~= "table" or not (mm.GetScript and mm.HookScript) then return false end
    local stop = mm:GetScript("OnDragStop")
    if not stop then return false end
    if state.hooked == stop then return true end
    mm:HookScript("OnDragStart", function() state.dragging = true end)
    mm:HookScript("OnDragStop", function() state.dragging = false; ns.safe("minimap:save", save) end)
    state.hooked = mm:GetScript("OnDragStop")
    return true
end

-- where the minimap is at a few moments after logging in, for the saved variables
local function probe(label)
    local d = ns.db and ns.db.diag
    if not d or type(_G.Minimap) ~= "table" then return end
    local mm = _G.Minimap
    local p, rel, rp, x, y = mm:GetPoint(1)
    local relName = type(rel) == "table" and rel.GetName and rel:GetName() or tostring(rel)
    d.minimapProbe = d.minimapProbe or {}
    d.minimapProbe[#d.minimapProbe + 1] = string.format("%s: %s %s %s %s %s basic=%s mine=%s applied=%d", label, tostring(S(p)), tostring(relName), tostring(S(rp)),
        tostring(N(x) and math.floor(N(x))), tostring(N(y) and math.floor(N(y))), tostring(hasBasicMinimap()), tostring(ns.char and ns.char.minimapPos ~= nil), state.applied)
    while #d.minimapProbe > 8 do table.remove(d.minimapProbe, 1) end
end

ns.OnLogin(function()
    if ns.db.diag then ns.db.diag.minimapProbe = nil end
    probe("login")
    for _, t in ipairs({ 0.5, 2, 5 }) do
        ns.After(t, function() probe(t .. "s"); if active() then hook(); apply() end end, "minimap:place")
    end
end, "minimap:login")
for _, ev in ipairs({ "PLAYER_ENTERING_WORLD", "EDIT_MODE_LAYOUTS_UPDATED", "PLAYER_REGEN_ENABLED", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED" }) do
    ns.On(ev, function()
        if ev == "PLAYER_REGEN_ENABLED" and not state.pending then return end
        ns.After(0.2, apply, "minimap:place")
    end, "minimap:" .. ev)
end
-- moved away by something else since (the game's layout): back to its spot. Only once the drag is
-- watched, so a drag of yours is never pulled back halfway
ns.Every(1, function() if active() and hook() then apply() end end, "minimap:watch")
