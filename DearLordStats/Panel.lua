-- DearLord Stats 2.0 : Report panel
-- One quiet window for everything that does not belong on screen all the time.
-- Flat dark surface, thin hairline border, text only. Opens with a click on the HUD,
-- closes with Escape, remembers its place, scrolls with the mouse wheel.
local ADDON, ns = ...
local L, W = ns.LABEL, ns.WHITE

local WIDTH, HEIGHT, PAD = 540, 460, 14          -- default size; the panel can be resized by its corner
local MIN_W, MIN_H, MAX_W, MAX_H = 500, 260, 1100, 1300
-- the largest the panel may be on this screen: never taller or wider than what is visible
local function screenMax()
    local w = UIParent and UIParent.GetWidth and UIParent:GetWidth()
    local h = UIParent and UIParent.GetHeight and UIParent:GetHeight()
    return math.min(MAX_W, (w and w > 0) and (w - 20) or MAX_W), math.min(MAX_H, (h and h > 0) and (h - 20) or MAX_H)
end
local function clampSize(w, h)
    local maxW, maxH = screenMax()
    return math.max(MIN_W, math.min(maxW, w or WIDTH)), math.max(MIN_H, math.min(maxH, h or HEIGHT))
end
local panel, scroll, child, footer, noteBox, summaryBox, selectAll, searchBox
local function innerWidth() return ((panel and panel:GetWidth()) or WIDTH) - PAD * 2 - 8 end
local FONT = STANDARD_TEXT_FONT
local TABS = { { key = "combat", text = "Combat" }, { key = "abilities", text = "Abilities" },
    { key = "professions", text = "Professions" }, { key = "economy", text = "Economy" }, { key = "dungeons", text = "Dungeons" }, { key = "prices", text = "Prices" }, { key = "census", text = "Census" }, { key = "journal", text = "Journal" },
    { key = "summary", text = "Summary" }, { key = "settings", text = "Settings" } }
local SCOPES = {
    combat = { { key = "session", text = "Session" }, { key = "level", text = "Level" }, { key = "character", text = "Total" } },
    abilities = { { key = "session", text = "Session" }, { key = "level", text = "Level" }, { key = "character", text = "Total" } },
    summary = { { key = "one", text = "Current" }, { key = "all", text = "All characters" }, { key = "text", text = "Copy text" }, { key = "checks", text = "Client checks" } },
    economy = { { key = "advice", text = "Advice" }, { key = "session", text = "Session" }, { key = "history", text = "History" } },
    census = { { key = "classes", text = "Classes" }, { key = "races", text = "Races" }, { key = "places", text = "Guilds & zones" } },
    dungeons = { { key = "mine", text = "This character" }, { key = "all", text = "All characters" } },
}

local tabButtons, scopeButtons = {}, {}
local rows, used = {}, 0
local state = { tab = "combat", scope = { combat = "session", abilities = "session", summary = "one", economy = "advice", census = "classes", dungeons = "mine" }, dirty = true, offset = 0 }
local cursor = 0
-- the column rows are drawn into: x offset and width inside the scroll child (see COLUMNS / SECTION)
local colX, colW = 0, nil
local function colWidth() return colW or innerWidth() end
local renderNow
local settingsPage
local function fsize(delta) return ((ns.db and ns.db.panelFontSize) or 12) + (delta or 0) end

local function ago(t)
    local d = time() - (t or 0)
    if d < 90 then return "just now" end
    if d < 3600 then return math.floor(d / 60) .. " min ago" end
    if d < 86400 then return math.floor(d / 3600) .. " h ago" end
    return math.floor(d / 86400) .. " d ago"
end
local function m(c) return ns.strip(ns.money(c)) end
local function pctText(v) return v and string.format("%d%%", math.floor(v * 100 + 0.5)) or "-" end

----------------------------------------------------------------------
-- small building blocks
----------------------------------------------------------------------
local function textButton(parent, size)
    local b = CreateFrame("Button", nil, parent)
    local fs = b:CreateFontString(nil, "OVERLAY")
    fs:SetFont(FONT, size or 12, "")
    fs:SetPoint("CENTER")
    b.fs = fs
    local line = b:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(0.5, 0.7, 1, 0.9)
    line:SetHeight(1)
    line:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, -3)
    line:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, -3)
    line:Hide()
    b.line = line
    function b:SetLabel(text) self.fs:SetText(text); self:SetSize(self.fs:GetStringWidth() + 2, 16) end
    function b:SetActive(on)
        self.active = on
        if not on and self.color then self.fs:SetTextColor(self.color[1], self.color[2], self.color[3])
        else self.fs:SetTextColor(on and 1 or 0.62, on and 1 or 0.62, on and 1 or 0.62) end
        self.line:SetShown(on)
    end
    b:SetScript("OnEnter", function(self) if not self.active then self.fs:SetTextColor(0.9, 0.9, 0.9) end end)
    b:SetScript("OnLeave", function(self) self:SetActive(self.active) end)
    return b
end

local function getRow()
    used = used + 1
    local r = rows[used]
    if not r then
        r = CreateFrame("Frame", nil, child)
        r.hl = r:CreateTexture(nil, "BACKGROUND")
        r.hl:SetAllPoints(); r.hl:SetColorTexture(1, 1, 1, 0.05); r.hl:Hide()
        r.bar = r:CreateTexture(nil, "BORDER")
        r.bar:SetColorTexture(0.5, 0.7, 1, 0.16)
        r.bar:SetPoint("TOPLEFT"); r.bar:SetPoint("BOTTOMLEFT")
        r.rule = r:CreateTexture(nil, "BORDER")
        r.rule:SetColorTexture(1, 1, 1, 0.08); r.rule:SetHeight(1)
        r.rule:SetPoint("BOTTOMLEFT"); r.rule:SetPoint("BOTTOMRIGHT")
        r.left = r:CreateFontString(nil, "OVERLAY")
        r.left:SetFont(FONT, fsize(), "")            -- the client refuses SetText on a label without a font
        r.left:SetJustifyH("LEFT"); r.left:SetJustifyV("TOP")
        r.right = r:CreateFontString(nil, "OVERLAY")
        r.right:SetFont(FONT, fsize(), "")
        r.right:SetJustifyH("RIGHT")
        r:SetScript("OnEnter", function(self)
            if self.tip or self.onRight or self.onClick or self.link then self.hl:Show() end
            if self.link then                                    -- an item: the game's own tooltip, then our reasoning under it
                GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
                local ok = pcall(GameTooltip.SetHyperlink, GameTooltip, self.link)
                if self.tip then
                    if ok then GameTooltip:AddLine(" ") end
                    for line in tostring(self.tip):gmatch("[^\n]+") do GameTooltip:AddLine(line, 0.9, 0.9, 0.9, true) end
                    GameTooltip:Show()
                elseif not ok then GameTooltip:Hide() end
            elseif self.tip then
                GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
                GameTooltip:AddLine(self.tip, 0.9, 0.9, 0.9, true)
                GameTooltip:Show()
            end
        end)
        r:SetScript("OnLeave", function(self) self.hl:Hide(); GameTooltip:Hide() end)
        r:SetScript("OnMouseUp", function(self, button)
            if button == "RightButton" and self.onRight then ns.safe("panel:row", self.onRight)
            elseif button == "LeftButton" and self.onClick then ns.safe("panel:row", self.onClick) end
        end)
        rows[used] = r
    end
    r.tip, r.onRight, r.onClick, r.link = nil, nil, nil, nil
    r.bar:Hide(); r.rule:Hide(); r.hl:Hide()
    r.bar:SetColorTexture(0.5, 0.7, 1, 0.16)
    r.left:SetText(""); r.right:SetText("")
    r.left:ClearAllPoints(); r.right:ClearAllPoints()
    if r.cells then for _, c in ipairs(r.cells) do c:Hide() end end
    if r.chart then
        for _, t in ipairs(r.chart.bars) do t:Hide() end
        for _, l in ipairs(r.chart.labels) do l:Hide() end
        for _, ln in ipairs(r.chart.lines) do ln:Hide() end
    end
    r.left:SetWordWrap(false)
    r:EnableMouse(false)
    r:Show()
    return r
end

local function place(r, height, indent)
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", child, "TOPLEFT", colX + (indent or 0), -cursor)
    r:SetSize(colWidth() - (indent or 0), height)
    r.colX = colX
    cursor = cursor + height
end

local function GAP(h) cursor = cursor + (h or 8) end

local function H(text)
    if cursor > 0 then GAP(12) end
    local r = getRow()
    r.left:SetFont(FONT, fsize(-2), "")
    r.left:SetPoint("BOTTOMLEFT", r, "BOTTOMLEFT", 0, 4)
    r.left:SetText("|cff8fa3b8" .. text:upper() .. "|r")
    r.rule:Show()
    place(r, fsize(-2) + 8)
    GAP(4)
end

-- real buttons for the "show all / show less" toggles: a row's own click handler proved unreliable in the client
local toggles, usedToggles = {}, 0
local function toggleButton()
    usedToggles = usedToggles + 1
    local b = toggles[usedToggles]
    if not b then
        b = textButton(child, fsize(-2))
        b:SetScript("OnClick", function(self) if self.onToggle then ns.safe("panel:toggle", self.onToggle) end end)
        toggles[usedToggles] = b
    end
    b.fs:SetFont(FONT, fsize(-2), "")
    b.color = nil
    -- above the rows: a row takes the mouse for its tooltip, and at the same level it can swallow the click
    if b.SetFrameLevel and child.GetFrameLevel then b:SetFrameLevel((child:GetFrameLevel() or 0) + 5) end
    if b.SetHitRectInsets then b:SetHitRectInsets(-6, -6, -4, -4) end
    b:SetActive(false); b:ClearAllPoints(); b:Show()
    return b
end

-- a header for a list that keeps growing: collapsed it shows the newest `few`, the button on its right
-- shows everything (remembered per list in the saved settings). Returns how many entries to draw.
local function HX(text, key, total, few, word)
    if total <= few then H(text); return total end
    ns.db.panelOpen = ns.db.panelOpen or {}
    local open = ns.db.panelOpen[key] and true or false
    if cursor > 0 then GAP(12) end
    local r = getRow()
    r.left:SetFont(FONT, fsize(-2), ""); r.right:SetFont(FONT, fsize(-2), "")
    r.left:SetPoint("BOTTOMLEFT", r, "BOTTOMLEFT", 0, 4)
    r.left:SetText("|cff8fa3b8" .. text:upper() .. "|r")
    r.rule:Show()
    place(r, fsize(-2) + 8)
    local toggle = function() ns.db.panelOpen[key] = (not open) or nil; renderNow() end
    local b = toggleButton()
    b:SetLabel(open and "show less" or "show all")
    b:SetPoint("RIGHT", r, "RIGHT", -4, 0)
    b.onToggle = toggle
    r.right:SetPoint("RIGHT", b, "LEFT", -8, 0)
    r.right:SetText(L .. (open and ("all " .. total) or ((word or "newest") .. " " .. few .. " of " .. total)) .. "|r")
    r.onClick = toggle                                        -- the row too, for good measure
    r:EnableMouse(true)
    GAP(4)
    return open and total or few
end

-- opts: tip, onRight, indent, bar (0..1)
local function KV(left, right, opts)
    opts = opts or {}
    local r = getRow()
    r.left:SetFont(FONT, fsize(), ""); r.right:SetFont(FONT, fsize(), "")
    r.right:SetPoint("RIGHT", r, "RIGHT", -4, 0)
    r.left:SetText(left or ""); r.right:SetText(right or "")
    r.left:SetPoint("LEFT", r, "LEFT", 4, 0)
    r.left:SetPoint("RIGHT", r.right, "LEFT", -12, 0)      -- a long label is cut off cleanly instead of overlapping
    r.tip, r.onRight, r.onClick, r.link = opts.tip, opts.onRight, opts.onClick, opts.link
    if opts.tip or opts.onRight or opts.onClick or opts.link then r:EnableMouse(true) end
    place(r, fsize() + 6, opts.indent)
    if opts.bar then
        if opts.barColor then r.bar:SetColorTexture(opts.barColor[1], opts.barColor[2], opts.barColor[3], opts.barColor[4] or 0.3) end
        r.bar:SetWidth(math.max(1, (r:GetWidth()) * math.min(1, opts.bar)))
        r.bar:Show()
    end
    return r
end

-- a label on the left and right-aligned columns on the right; opts.widths (per column) or opts.width, plus the KV opts
local function CELLS(left, cells, opts)
    opts = opts or {}
    local r = getRow()
    r.left:SetFont(FONT, opts.small and fsize(-2) or fsize(), "")
    r.cells = r.cells or {}
    local offset = 4
    for i = #cells, 1, -1 do
        local c = r.cells[i]
        if not c then
            c = r:CreateFontString(nil, "OVERLAY")
            c:SetFont(FONT, fsize(), ""); c:SetJustifyH("RIGHT"); c:SetWordWrap(false)
            r.cells[i] = c
        end
        local w = (opts.widths and opts.widths[i]) or opts.width or fsize() * 6.4
        c:SetFont(FONT, opts.small and fsize(-2) or fsize(), "")
        c:ClearAllPoints(); c:SetPoint("RIGHT", r, "RIGHT", -offset, 0); c:SetWidth(w - 6)
        c:SetText(cells[i] or ""); c:Show()
        offset = offset + w
    end
    r.left:SetText(left or "")
    r.left:SetPoint("LEFT", r, "LEFT", 4, 0)
    r.left:SetPoint("RIGHT", r, "RIGHT", -offset - 6, 0)
    r.tip, r.onRight, r.onClick, r.link = opts.tip, opts.onRight, opts.onClick, opts.link
    if opts.tip or opts.onRight or opts.onClick or opts.link then r:EnableMouse(true) end
    if opts.rule then r.rule:Show() end
    place(r, (opts.small and fsize(-2) or fsize()) + 6, opts.indent)
    return r
end

-- price over time: the lowest buyout per scan day as a line (oldest left), each segment green when the price
-- rose, red when it fell; the median as a dim line behind it. At most POINTS days are drawn, evenly picked.
local POINTS = 10
local function CHART(hist, dayText)
    local pts = {}
    local n = #hist
    if n > POINTS then                                        -- thin out evenly, always keeping the oldest and newest
        for k = 0, POINTS - 1 do pts[#pts + 1] = hist[n - math.floor(k * (n - 1) / (POINTS - 1))] end
    else
        for i = n, 1, -1 do pts[#pts + 1] = hist[i] end
    end
    n = #pts
    local r = getRow()
    local height = math.floor(fsize() * 9)
    local labelH = fsize(-2) + 6
    local axisW = fsize() * 4.2
    local avail = colWidth() - 12 - axisW
    local slot = avail / n
    local lo, hi = math.huge, 0
    for _, h in ipairs(pts) do
        local mn, md = h.min or h.med, h.med or h.min
        if mn then lo = math.min(lo, mn); hi = math.max(hi, mn, md or mn) end
    end
    if lo == math.huge then lo, hi = 0, 1 end
    local pad = math.max(1, (hi - lo) * 0.15)
    lo, hi = math.max(0, math.floor(lo - pad)), hi + pad
    local plotH = height - labelH - 8
    local function y(v) return labelH + plotH * (math.min(hi, math.max(lo, v or lo)) - lo) / (hi - lo) end
    r.chart = r.chart or { bars = {}, labels = {}, lines = {} }
    local ch, nb, nl, nn = r.chart, 0, 0, 0
    local function bar(cr, cg, cb, a)
        nb = nb + 1
        local t = ch.bars[nb]
        if not t then t = r:CreateTexture(nil, "ARTWORK"); ch.bars[nb] = t end
        t:ClearAllPoints(); t:SetColorTexture(cr, cg, cb, a); t:Show()
        return t
    end
    local function label(text, point, x, yy, justify)
        nl = nl + 1
        local l = ch.labels[nl]
        if not l then l = r:CreateFontString(nil, "OVERLAY"); l:SetFont(FONT, fsize(-2), ""); l:SetWordWrap(false); ch.labels[nl] = l end
        l:SetFont(FONT, fsize(-2), ""); l:SetJustifyH(justify or "CENTER")
        l:ClearAllPoints(); l:SetPoint(point, r, "BOTTOMLEFT", x, yy); l:SetText(text); l:Show()
        return l
    end
    local canLine = r.CreateLine ~= nil
    local function segment(x1, y1, x2, y2, cr, cg, cb, a, thick)
        if canLine then
            nn = nn + 1
            local ln = ch.lines[nn]
            if not ln then ln = r:CreateLine(nil, "ARTWORK"); ch.lines[nn] = ln end
            ln:SetColorTexture(cr, cg, cb, a); ln:SetThickness(thick)
            ln:SetStartPoint("BOTTOMLEFT", r, x1, y1); ln:SetEndPoint("BOTTOMLEFT", r, x2, y2); ln:Show()
        else                                                  -- no Line widgets: a flat step at the newer price
            local t = bar(cr, cg, cb, a); t:SetPoint("BOTTOMLEFT", r, "BOTTOMLEFT", x1, y2 - thick / 2); t:SetSize(math.max(1, x2 - x1), thick)
        end
    end
    for _, ln in ipairs(ch.lines) do ln:Hide() end
    local grid = bar(1, 1, 1, 0.06); grid:SetPoint("BOTTOMLEFT", r, "BOTTOMLEFT", axisW, labelH); grid:SetSize(math.max(1, avail), 1)
    local top = bar(1, 1, 1, 0.06); top:SetPoint("BOTTOMLEFT", r, "BOTTOMLEFT", axisW, labelH + plotH); top:SetSize(math.max(1, avail), 1)
    label(L .. ns.strip(ns.money(math.floor(hi))) .. "|r", "TOPLEFT", 4, labelH + plotH + 3, "LEFT")
    label(L .. ns.strip(ns.money(lo)) .. "|r", "BOTTOMLEFT", 4, labelH - 3, "LEFT")
    local every = math.max(1, math.ceil((fsize(-2) * 4.2) / slot))   -- day labels only where they fit
    local px, pmin, pmed
    for i, h in ipairs(pts) do
        local cx = axisW + (i - 0.5) * slot
        local mn, md = h.min or h.med, h.med or h.min
        if mn then
            if pmed and md then segment(px, y(pmed), cx, y(md), 1, 1, 1, 0.22, 1.5) end
            if pmin then
                local cr, cg, cb = 0.85, 0.85, 0.85
                if mn > pmin then cr, cg, cb = 0.45, 0.9, 0.45 elseif mn < pmin then cr, cg, cb = 0.95, 0.4, 0.4 end
                segment(px, y(pmin), cx, y(mn), cr, cg, cb, 1, 3)
            end
            local dot = bar(1, 1, 1, 1); dot:SetPoint("CENTER", r, "BOTTOMLEFT", cx, y(mn)); dot:SetSize(5, 5)
            if (n - i) % every == 0 then
                local day = dayText(h.day)
                label(L .. (slot < 52 and day:match("^%d+") or day) .. "|r", "BOTTOM", cx, 2)
            end
            px, pmin, pmed = cx, mn, md
        end
    end
    r.tip = "Lowest buyout per unit on each scan day, oldest on the left: green where it rose since the previous point, red where it fell. The faint line is the median. Up to " .. POINTS .. " days are drawn."
    r:EnableMouse(true)
    place(r, height)
    return r
end

local function P(text, indent)
    local r = getRow()
    local width = colWidth() - 8 - (indent or 0)
    r.left:SetFont(FONT, fsize(), "")
    r.left:SetWordWrap(true)
    r.left:SetPoint("TOPLEFT", r, "TOPLEFT", 4, -2)
    r.left:SetWidth(width)
    r.left:SetText(text)
    local h = math.max(16, (r.left:GetStringHeight() or 14) + 4)
    place(r, h, indent)
    return r
end

-- a row of small switches: groups of { options = { {key, text} }, current = key, pick = function(key) }
local function CHIPS(groups)
    local rowH = fsize(-2) + 10
    local r = getRow()
    place(r, rowH)
    local x, limit = 4, colWidth() - 4
    for gi, grp in ipairs(groups) do
        if gi > 1 then x = x + 14 end
        for _, o in ipairs(grp.options) do
            local b = toggleButton()
            b:SetLabel(o.text)
            if x > 4 and x + b:GetWidth() > limit then          -- no room left on this line: carry on below
                r = getRow(); place(r, rowH); x = 4
            end
            b:SetActive(grp.current == o.key)
            b:SetPoint("LEFT", r, "LEFT", x, 0)
            b.onToggle = function() grp.pick(o.key) end
            b.chipKey = o.key
            x = x + b:GetWidth() + 9
        end
    end
    return r
end

-- vertical bars with the count on top and a label under each: values = { {label, n, highlight} }
local function HIST(values)
    local r = getRow()
    local height = math.floor(fsize() * 8)
    local labelH = fsize(-2) + 4
    local n = #values
    local avail = colWidth() - 8
    local slot = avail / math.max(1, n)
    local top = 1
    for _, v in ipairs(values) do top = math.max(top, v[2]) end
    r.chart = r.chart or { bars = {}, labels = {}, lines = {} }
    local ch, nb, nl = r.chart, 0, 0
    local function label(text, x, yy)
        nl = nl + 1
        local l = ch.labels[nl]
        if not l then l = r:CreateFontString(nil, "OVERLAY"); l:SetWordWrap(false); ch.labels[nl] = l end
        l:SetFont(FONT, fsize(-2), ""); l:SetJustifyH("CENTER")
        l:ClearAllPoints(); l:SetPoint("BOTTOM", r, "BOTTOMLEFT", x, yy); l:SetText(text); l:Show()
    end
    local plotH = height - labelH * 2 - 6
    local every = math.max(1, math.ceil((fsize(-2) * 2.6) / slot))
    for i, v in ipairs(values) do
        nb = nb + 1
        local t = ch.bars[nb]
        if not t then t = r:CreateTexture(nil, "ARTWORK"); ch.bars[nb] = t end
        local h = math.max(1, plotH * v[2] / top)
        local cx = 4 + (i - 0.5) * slot
        t:ClearAllPoints()
        if v[3] then t:SetColorTexture(0.85, 0.72, 0.45, 0.9) else t:SetColorTexture(0.42, 0.55, 1, 0.75) end
        t:SetPoint("BOTTOM", r, "BOTTOMLEFT", cx, labelH)
        t:SetSize(math.max(1, slot - math.max(2, slot * 0.18)), h)
        t:Show()
        if (n - i) % every == 0 or v[3] then
            label(L .. v[1] .. "|r", cx, 1)
            if v[2] > 0 and slot >= fsize(-2) * 2.2 then label(W .. (v[4] or ns.shortNumber(v[2])) .. "|r", cx, labelH + h + 1) end
        end
    end
    place(r, height)
    return r
end

-- a big name line: left in a large font, a dimmed line under it
local function TITLE(text, sub)
    local r = getRow()
    r.left:SetFont(FONT, fsize(8), ""); r.right:SetFont(FONT, fsize(-1), "")
    r.left:SetPoint("TOPLEFT", r, "TOPLEFT", 4, -2)
    r.left:SetText(text or "")
    r.right:SetJustifyH("LEFT")
    r.right:SetPoint("TOPLEFT", r, "TOPLEFT", 4, -(fsize(8) + 6))
    r.right:SetText(sub or "")
    place(r, fsize(8) + fsize(-1) + 14)
    r.right:SetJustifyH("RIGHT")
    return r
end

-- a strip of number tiles: items = { {value, label, tip} }; wraps to more rows on a narrow window
local function TILES(items)
    local w = colWidth()
    local perRow = math.max(1, math.min(#items, math.floor(w / (fsize() * 7.2))))
    local valueSize, labelSize = fsize(5), fsize(-2)
    local h = valueSize + labelSize + 20
    for first = 1, #items, perRow do
        local r = getRow()
        r.chart = r.chart or { bars = {}, labels = {}, lines = {} }
        local ch, nb, nl = r.chart, 0, 0
        local slot = w / perRow
        local function text(s, size, x, y, width)
            nl = nl + 1
            local l = ch.labels[nl]
            if not l then l = r:CreateFontString(nil, "OVERLAY"); l:SetWordWrap(false); ch.labels[nl] = l end
            l:SetFont(FONT, size, ""); l:SetJustifyH("LEFT")
            l:ClearAllPoints(); l:SetPoint("TOPLEFT", r, "TOPLEFT", x, -y); l:SetWidth(width); l:SetText(s); l:Show()
        end
        for i = first, math.min(#items, first + perRow - 1) do
            local it = items[i]
            local x = (i - first) * slot
            nb = nb + 1
            local t = ch.bars[nb]
            if not t then t = r:CreateTexture(nil, "BACKGROUND"); ch.bars[nb] = t end
            t:ClearAllPoints(); t:SetColorTexture(1, 1, 1, 0.045)
            t:SetPoint("TOPLEFT", r, "TOPLEFT", x + 2, -2); t:SetSize(math.max(1, slot - 6), h - 6); t:Show()
            text(W .. tostring(it[1]) .. "|r", valueSize, x + 10, 7, slot - 16)
            text(L .. it[2] .. "|r", labelSize, x + 10, 9 + valueSize, slot - 16)
        end
        local tips = {}
        for i = first, math.min(#items, first + perRow - 1) do if items[i][3] then tips[#tips + 1] = items[i][2] .. ": " .. items[i][3] end end
        if #tips > 0 then r.tip = table.concat(tips, "\n"); r:EnableMouse(true) end
        place(r, h)
    end
end

-- side-by-side sections when the window is wide: COLUMNS(max) starts a flow, each SECTION(fn) is drawn into
-- the shortest column, ENDCOLUMNS() continues below the tallest. One column (a narrow window) draws exactly
-- as if none of this were here.
local cols
local COL_GAP = 18
local function COLUMNS(max)
    local inner = innerWidth()
    local n = math.max(1, math.min(max or 3, math.floor((inner + COL_GAP) / (fsize() * 26 + COL_GAP))))
    if n == 1 then cols = nil; return 1 end
    cols = { n = n, w = math.floor((inner - COL_GAP * (n - 1)) / n), start = cursor, y = {} }
    for i = 1, n do cols.y[i] = cursor end
    return n
end
local function SECTION(fn)
    if not cols then fn(); return end
    local best = 1
    for i = 2, cols.n do if cols.y[i] < cols.y[best] - 1 then best = i end end
    cursor, colX, colW = cols.y[best], (best - 1) * (cols.w + COL_GAP), cols.w
    fn()
    cols.y[best] = cursor
    colX, colW = 0, nil
end
local function ENDCOLUMNS()
    if not cols then return end
    local m = cols.start
    for i = 1, cols.n do m = math.max(m, cols.y[i]) end
    cursor, cols, colX, colW = m, nil, 0, nil
end

----------------------------------------------------------------------
-- tab contents
----------------------------------------------------------------------
local render = {}

local function recentReminders(tab)
    local list = {}
    for i = #ns.recentNudges, 1, -1 do
        if ns.recentNudges[i].tab == tab then list[#list + 1] = ns.recentNudges[i] end
    end
    if #list == 0 then return end
    local show = HX("Recent reminders", "nudges:" .. tostring(tab), #list, 5)
    for i = 1, show do KV(list[i].text, L .. ago(list[i].t) .. "|r") end
end


-- the level being looked at in the "Level" view; nil means the current one
local function viewLevel() return state.level or ns.curLevel or 1 end
local function aggregateFor(scope)
    if scope == "character" then return ns.char.combat
    elseif scope == "level" then return ns.LevelAggregate(ns.char, viewLevel()) or ns.newAggregate() end
    return ns.session.combat
end
-- every level with fights, newest first: the current one, the one before it, and any older one, one click each
local function levelStepper()
    local cur = ns.curLevel
    local seen, levels = {}, {}
    for lvl, a in pairs(ns.char.byLevel or {}) do if (a.fights or 0) > 0 then seen[lvl] = true end end
    if cur then seen[cur] = true end
    for lvl in pairs(seen) do levels[#levels + 1] = lvl end
    table.sort(levels, function(a, b) return a > b end)
    local prev
    for _, lvl in ipairs(levels) do if cur and lvl < cur then prev = lvl; break end end
    local options = {}
    for _, lvl in ipairs(levels) do
        options[#options + 1] = { key = lvl, text = tostring(lvl) .. (lvl == cur and " now" or (lvl == prev and " last" or "")) }
    end
    CHIPS({ { options = options, current = viewLevel(), pick = function(lvl) state.level, state.offset = lvl, 0; renderNow() end } })
end
local function sliceLine(z)
    local parts = { z.fights .. (z.fights == 1 and " fight" or " fights") }
    if z.ttk then parts[#parts + 1] = ns.seconds(z.ttk) .. " per kill" end
    if z.dps then parts[#parts + 1] = string.format("%.1f dps", z.dps) end
    if z.takenPct then parts[#parts + 1] = "costs " .. pctText(z.takenPct) .. " health" end
    if (z.deaths or 0) > 0 then parts[#parts + 1] = ns.RED .. z.deaths .. (z.deaths == 1 and " death" or " deaths") .. "|r" end
    return W .. table.concat(parts, L .. "  ·  |r" .. W) .. "|r"
end

function render.combat(scope)
    local agg = aggregateFor(scope)
    local v = ns.CombatView(agg)
    if scope == "level" then levelStepper() end
    if v.fights == 0 then
        local where = scope == "session" and " this session" or (scope == "level" and (" at level " .. viewLevel()) or "")
        P(L .. "No fights recorded yet" .. where .. ". Go and hit something.|r")
        return
    end
    COLUMNS(3)
    SECTION(function()
    H("Overview")
    KV(L .. "Fights|r", W .. v.fights .. "|r  " .. L .. "(" .. v.kills .. (v.kills == 1 and " kill)|r" or " kills)|r"))
    KV(L .. "Time per kill|r", W .. ns.seconds(v.ttk) .. "|r", { tip = "Fight time divided by mobs killed. The plain feel of how fast things die." })
    KV(L .. "Damage per second|r", v.dps and (W .. string.format("%.1f", v.dps) .. "|r" .. (v.petShare and ("  " .. L .. "pet " .. pctText(v.petShare) .. "|r") or "")) or "-",
        { tip = "From the game's built-in damage meter, read after each fight." })
    KV(L .. "In combat|r", W .. pctText(v.combatShare) .. "|r " .. L .. "of played time|r")
    KV(L .. "Rest between pulls|r", W .. ns.seconds(v.rest) .. "|r", { tip = "Average pause between one fight and the next, counting only pauses under 90 s. High numbers mean eating, drinking or bandaging a lot." })
    local wf = ns.WindfuryView and ns.WindfuryView()
    if wf and wf.on and (wf.shaman or wf.procs > 0 or wf.fights > 0) then          -- shaman: Windfury procs and the biggest of them
        KV(L .. "Windfury procs seen|r", W .. wf.procs .. "|r  " .. L .. "(" .. wf.sessionProcs .. " this session)|r",
            { tip = "A proc is read from the hits: the swing that set it off and the extra attacks land within half a second. In a group other people's swings on your target get mixed in, so this count is a guess there." })
        local fight = wf.fightTop[1]
        if fight then
            KV(L .. "Most Windfury damage in a fight|r", W .. fight.total .. "|r" .. (fight.mob and ("  " .. L .. "on " .. fight.mob .. "|r") or ""),
                { tip = "From the game's own damage meter after each fight: exact, and yours only. " .. wf.fights .. " fights with Windfury damage so far. /dls windfury lists the five biggest." })
        end
        local best = wf.top[1]
        if best then
            KV(L .. "Biggest Windfury|r", W .. best.total .. "|r  " .. L .. best.hits .. " hits" .. ((best.crits or 0) > 0 and (", " .. best.crits .. " crit") or "") .. (best.mob and (" on " .. best.mob) or "") .. "|r",
                { tip = "/dls windfury lists the five biggest." })
        end
        if wf.hit then KV(L .. "Biggest single hit in a proc|r", W .. wf.hit.amount .. "|r" .. (wf.hit.crit and ("  " .. L .. "crit|r") or "")) end
    end
    end)

    SECTION(function()
    H("Safety")
    KV(L .. "Damage taken per fight|r", W .. pctText(v.takenPct) .. "|r " .. L .. "of your health pool|r",
        { tip = "This client hides your current health from addons, so danger is measured as how much of your total health an average fight costs you." })
    if v.healedPct then KV(L .. "Healed back during fights|r", W .. pctText(v.healedPct) .. "|r " .. L .. "of your health pool|r") end
    if v.endHP then KV(L .. "Health after a fight|r", W .. pctText(v.endHP) .. "|r") end
    if v.endMana then KV(L .. "Mana after a fight|r", W .. pctText(v.endMana) .. "|r") end
    KV(L .. "Close calls|r", (v.close > 0 and ns.AMBER or W) .. v.close .. "|r", { tip = "Fights where the low-health warning came up, or where you took most of your health pool in damage." })
    KV(L .. "Ran out of mana, rage or energy|r", W .. v.oomFights .. "|r " .. L .. (v.oomFights == 1 and "fight|r" or "fights|r"))
    KV(L .. "Deaths|r", (v.deaths > 0 and ns.RED or W) .. v.deaths .. "|r" .. (v.deathsPerHour and ("  " .. L .. string.format("%.1f per hour", v.deathsPerHour) .. "|r") or ""))
    end)

    local label = { "One mob", "Two mobs", "Three or more" }
    local any = false
    for b = 1, 3 do if v.size[b] then any = true end end
    if any then SECTION(function()
        H("By pull size")
        for b = 1, 3 do
            local z = v.size[b]
            if z then
                local parts = { z.fights .. (z.fights == 1 and " fight" or " fights") }
                if z.ttk then parts[#parts + 1] = ns.seconds(z.ttk) .. " per kill" end
                if z.endHP then parts[#parts + 1] = "health " .. pctText(z.endHP)
                elseif z.takenPct then parts[#parts + 1] = "costs " .. pctText(z.takenPct) .. " health" end
                if z.deaths > 0 then parts[#parts + 1] = ns.RED .. z.deaths .. (z.deaths == 1 and " death" or " deaths") .. "|r" end
                KV(L .. label[b] .. "|r", W .. table.concat(parts, L .. "  ·  |r" .. W) .. "|r")
            end
        end
    end) end

    if scope == "character" then
        local levels = {}
        for lvl, a in pairs(ns.char.byLevel) do if a.fights > 0 then levels[#levels + 1] = lvl end end
        table.sort(levels, function(a, b) return a > b end)
        if #levels > 0 then SECTION(function()
            local show = HX("By level", "combat:levels", #levels, 10)
            for i = 1, show do
                local lvl = levels[i]
                KV(L .. "Level " .. lvl .. "|r", sliceLine(ns.CombatView(ns.LevelAggregate(ns.char, lvl))),
                    { onClick = function() state.scope.combat, state.level, state.offset = "level", lvl, 0; renderNow() end,
                      tip = "Click to look at this level on its own." })
            end
        end) end
        local order, names = { "lower", "even", "higher" }, { lower = "Lower level", even = "About your level", higher = "Higher level" }
        local tips = { lower = "Mobs three or more levels below you.", even = "Mobs from two levels below you to one above.", higher = "Mobs two or more levels above you." }
        local anyDiff = false
        for _, k in ipairs(order) do if ns.char.byDiff[k] and ns.char.byDiff[k].fights > 0 then anyDiff = true end end
        if anyDiff then SECTION(function()
            H("By mob level")
            for _, k in ipairs(order) do
                local a = ns.char.byDiff[k]
                if a and a.fights > 0 then KV(L .. names[k] .. "|r", sliceLine(ns.CombatView(a)), { tip = tips[k] }) end
            end
        end) end
        local zones = {}
        for zone, a in pairs(ns.char.byZone) do if a.fights > 0 then zones[#zones + 1] = zone end end
        table.sort(zones, function(a, b) return ns.char.byZone[a].fights > ns.char.byZone[b].fights end)
        if #zones > 0 then SECTION(function()
            local show = HX("By zone", "combat:zones", #zones, 8, "top")
            for i = 1, show do KV(L .. zones[i] .. "|r", sliceLine(ns.CombatView(ns.char.byZone[zones[i]]))) end
        end) end
        local tough = ns.ToughestMobs(5)
        if #tough > 0 then SECTION(function()
            H("Toughest opponents")
            for _, m in ipairs(tough) do
                KV(W .. m.name .. "|r" .. (m.level and ("  " .. L .. "level " .. m.level .. "|r") or ""),
                    W .. "costs " .. pctText(m.cost) .. " health|r" .. L .. "  ·  " .. m.fights .. " fights" .. (m.ttk and ("  ·  " .. ns.seconds(m.ttk)) or "") .. "|r",
                    { tip = "Average share of your health pool lost per fight against this mob, single pulls only, at least two fights." })
            end
        end) end
    end

    if scope == "character" and #ns.char.deathLog > 0 then SECTION(function()
        local show = HX("Recent deaths", "combat:deaths", #ns.char.deathLog, 5)
        for i = #ns.char.deathLog, #ns.char.deathLog - show + 1, -1 do
            local d = ns.char.deathLog[i]
            KV(L .. "Level " .. tostring(d.level or "?") .. "|r  " .. W .. (d.zone or "?") .. ((d.sub and d.sub ~= "") and (", " .. d.sub) or "") .. "|r", L .. ago(d.t) .. "|r")
        end
    end) end
    ENDCOLUMNS()
end

function render.abilities(scope)
    local agg = aggregateFor(scope)
    local casts = scope == "character" and ns.char.casts or (scope == "session" and ns.session.casts or nil)
    if scope == "level" then levelStepper() end
    local list, total = ns.AbilityView(agg, casts)
    COLUMNS(2)
    SECTION(function()
    H("Where your damage comes from")
    if #list == 0 then
        P(L .. "Nothing yet. The breakdown fills in after each fight.|r")
    else
        for i = 1, math.min(14, #list) do
            local a = list[i]
            local right = W .. pctText(a.share) .. "|r  " .. L .. ns.shortNumber(a.dmg) .. "|r" .. (a.casts and ("  " .. L .. "×" .. a.casts .. "|r") or "")
            KV(W .. a.name .. "|r", right, { bar = a.share, tip = "Share of your total damage, total damage, and how many times you used it." })
        end
        GAP(2)
        KV(L .. "Total|r", W .. ns.shortNumber(total) .. "|r")
    end
    end)

    local missing, unused = ns.spells.missing, ns.spells.unused
    if #missing > 0 then SECTION(function()
        local show = HX("Learned, but not on your bars", "abilities:missing", #missing, 8, "first")
        for i = 1, show do
            local name = missing[i]
            KV(W .. name .. "|r", L .. "right-click to ignore|r", { onRight = function() ns.IgnoreSpell(name) end,
                tip = "This spell is in your spellbook but on no action bar or macro." })
        end
    end) end
    SECTION(function() recentReminders("abilities") end)
    if #unused > 0 and ns.UnusedIsMeaningful() then SECTION(function()
        local show = HX("On your bars, never pressed this session", "abilities:unused", #unused, 8, "first")
        for i = 1, show do
            local name = unused[i]
            KV(W .. name .. "|r", L .. "right-click to ignore|r", { onRight = function() ns.IgnoreSpell(name) end })
        end
    end) end
    ENDCOLUMNS()
end

function render.professions()
    local profs = ns.ProfessionsView()
    if #profs == 0 then
        P(L .. "No professions on this character yet.|r")
    end
    COLUMNS(3)
    for _, p in ipairs(profs) do SECTION(function()
        H(p.name .. "   " .. p.rank .. " / " .. p.max)
        if p.ups > 0 or p.gathers > 0 then
            local parts = {}
            if p.ups > 0 then parts[#parts + 1] = ns.GREEN .. "+" .. p.ups .. "|r" .. W .. (p.ups == 1 and " point" or " points") end
            if p.rate then parts[#parts + 1] = string.format("%.0f per hour", p.rate) end
            if p.gathers > 0 then parts[#parts + 1] = p.gathers .. " gathers" end
            KV(L .. "This session|r", W .. table.concat(parts, L .. "  ·  |r" .. W) .. "|r")
        end
        if p.craft then
            local c = p.craft
            local DIFF = { [0] = "|cffff8040", [1] = "|cffffff00", [2] = "|cff40c040" }      -- the game's own recipe colours
            if c.orange + c.yellow + c.green > 0 then
                local parts = {}
                if c.orange > 0 then parts[#parts + 1] = DIFF[0] .. c.orange .. " sure|r" end
                if c.yellow > 0 then parts[#parts + 1] = DIFF[1] .. c.yellow .. " likely|r" end
                if c.green > 0 then parts[#parts + 1] = DIFF[2] .. c.green .. " maybe|r" end
                KV(L .. "Craft now from your bags|r", table.concat(parts, L .. "  ·  |r") .. L .. string.format("   about %.0f points|r", math.max(1, c.expected)),
                    { tip = "Orange recipes always give a point, yellow ones usually do, green ones only now and then. Based on the recipes seen when you last opened this profession window." })
                for i = 1, math.min(5, #c.list) do
                    local item = c.list[i]
                    KV((DIFF[item.diff] or W) .. item.times .. " ×|r  " .. W .. item.name .. "|r", "", { indent = 12 })
                end
            else
                KV(L .. "Craft now from your bags|r", L .. "nothing that gives points|r")
            end
        elseif p.name ~= "Mining" and p.name ~= "Herbalism" and p.name ~= "Skinning" and p.name ~= "Fishing" then
            P(L .. "Open the " .. p.name .. " window once and your recipes will be remembered.|r")
        end
        local s = p.shopping
        if s and s.recipe then
            KV(L .. "To reach " .. s.target .. "|r  " .. L .. "(" .. s.reason .. ")|r", W .. s.crafts .. " × " .. s.recipe .. "|r",
                { tip = "An estimate using the cheapest recipe you know that still gives points. Recipes turn yellow and green as you go, so treat it as a guide." })
            for _, m in ipairs(s.mats) do
                local right = m.short > 0 and (ns.AMBER .. "need " .. m.short .. " more|r  " .. L .. "have " .. m.have .. "|r") or (ns.GREEN .. "have enough|r")
                KV(W .. m.total .. " ×|r  " .. W .. m.name .. "|r", right, { indent = 12 })
            end
        end
        for _, u in ipairs(p.unlocks) do
            KV((u.ready and ns.GREEN or L) .. "at " .. u.req .. "|r  " .. W .. u.service .. "|r", u.ready and (ns.GREEN .. "trainable|r") or "", { indent = 12 })
        end
    end) end

    local zones = {}
    for zone, byProf in pairs(ns.char.gather) do zones[#zones + 1] = zone end
    table.sort(zones)
    if #zones > 0 then SECTION(function()
        H("Gathered by zone")
        for _, zone in ipairs(zones) do
            for prof, rec in pairs(ns.char.gather[zone]) do
                local items = {}
                for name, count in pairs(rec.items) do items[#items + 1] = { name = name, count = count } end
                table.sort(items, function(a, b) return a.count > b.count end)
                local text = {}
                for i = 1, math.min(3, #items) do text[#text + 1] = items[i].count .. " " .. items[i].name end
                KV(W .. zone .. "|r  " .. L .. prof .. ", " .. rec.gathers .. " gathers|r", L .. table.concat(text, ", ") .. "|r")
            end
        end
    end) end

    SECTION(function() recentReminders("professions") end)

    if #ns.char.lowskill > 0 then SECTION(function()
        H("Skill was too low for")
        for i = #ns.char.lowskill, math.max(1, #ns.char.lowskill - 7), -1 do
            local e = ns.char.lowskill[i]
            KV(W .. (e.node or "something") .. "|r  " .. L .. e.zone .. "|r",
                ns.AMBER .. e.skill .. " " .. e.req .. "|r" .. (e.had and ("  " .. L .. "you had " .. e.had .. "|r") or ""),
                { onRight = function() table.remove(ns.char.lowskill, i); ns.PanelDirty() end, tip = "Right-click to remove this entry." })
        end
    end) end
    ENDCOLUMNS()
end

-- the auction scan in one line: each house's age, and the scan action (or its progress) on the right
local function scanStatusRow()
    local st = ns.AuctionStatus and ns.AuctionStatus()
    if not (st and st.api) then return end
    local parts, tip = {}, {}
    local order = { [true] = 1, Neutral = 2 }
    table.sort(st.realms, function(a, b) return (order[a.mine] or order[a.faction] or 3) < (order[b.mine] or order[b.faction] or 3) end)
    for _, r in ipairs(st.realms) do
        local age = r.count > 0 and ago(r.scanned):gsub(" ago", ""):gsub("just now", "now") or "never"
        parts[#parts + 1] = (r.mine and W or L) .. r.faction .. "|r " .. L .. age .. "|r"
        tip[#tip + 1] = r.faction .. (r.open and " (open now)" or (r.mine and "" or (r.faction == "Neutral" and " (goblins, both factions)" or " (other faction)")))
            .. ": " .. (r.count > 0 and (r.count .. " items, scanned " .. ago(r.scanned)) or "not scanned yet")
    end
    if #parts == 0 then parts[1] = L .. "no house scanned yet|r" end
    local status
    if st.state ~= "idle" then
        status = W .. (st.state == "queued" and "waiting for the auction house to be free" or st.state == "requested" and "waiting for the list"
            or ("scanning " .. st.done .. " / " .. st.total)) .. "|r"
    elseif st.armed then
        status = W .. "scans on your next key press|r"
    elseif st.silent and st.ahOpen then
        status = ns.AMBER .. "no answer from the server|r" .. L .. (st.nextIn > 0 and (" · ready in " .. ns.shortTime(st.nextIn)) or "") .. "|r"
    elseif not st.ahOpen then
        status = L .. "open the auction house to scan" .. (st.nextIn > 0 and (" · ready in " .. ns.shortTime(st.nextIn)) or "") .. "|r"
    elseif st.nextIn > 0 then
        status = L .. "ready in " .. ns.shortTime(st.nextIn) .. "|r"
    else
        status = ""
    end
    local r = KV(table.concat(parts, L .. "  ·  |r"), status, { tip = table.concat(tip, "\n")
        .. "\n\nWith the auction house open every auction is read once and the lowest buyout per item is kept, per realm and faction. "
        .. "The game allows one full scan per 15 minutes for the whole account, whichever addon asks: an Auctionator Full Scan counts, and its list is read here too." })
    -- a real button: tries even when the 15 minutes are not over (the server decides; a refused try costs nothing)
    if st.ahOpen and st.state == "idle" then
        local b = toggleButton()
        b:SetLabel(st.nextIn > 0 and "Try now" or "Scan now")
        b.color = { 0.5, 0.7, 1 }; b:SetActive(false)
        b:SetPoint("RIGHT", r, "RIGHT", -4, 0)
        b.onToggle = function()
            local ok, why = ns.AuctionScan(true, "panel")
            if ok then ns.say("auction scan requested" .. (st.nextIn > 0 and " (before the 15 minutes are over: the server may not answer)" or ""))
            elseif why == "busy" then ns.say("a scan is already running") end
            renderNow()
        end
        r.right:ClearAllPoints()
        r.right:SetPoint("RIGHT", b, "LEFT", -8, 0)
    end
end

local ADVICE = {
    { key = "sell", title = "Sell from your bags", empty = "Nothing in your bags earns more at the auction house than at a vendor." },
    { key = "craft", title = "Craft for profit", empty = "None of your known recipes makes a profit at the last scan's prices." },
    { key = "gather", title = "Gather", empty = "No gathering profession on this character." },
    { key = "flips", title = "Vendor flips", empty = "Nothing a vendor you met sells for less than the auction house pays. Talk to vendors: their prices are remembered." },
    { key = "bargains", title = "Bargains", empty = "No auction below what a vendor pays for it." },
}

local function renderAdvice()
    local adv = ns.Advice()
    local view = ns.LootView()
    local s = ns.session
    local elapsed = math.max(1, time() - (s.start or time()))
    local earned, spent = s.earned or 0, s.spent or 0
    -- the strip at the top: this session's money and what the bags are worth
    local widths = { fsize() * 7, fsize() * 7, fsize() * 12 }
    CELLS(L .. "This session|r", { L .. "gold / hour|r", L .. "net|r", L .. "bags: vendor · best|r" }, { widths = widths, small = true, rule = true })
    CELLS(L .. ns.shortTime(elapsed) .. "|r", { (earned > 0 and elapsed >= 30) and (W .. ns.money(earned / elapsed * 3600) .. "|r") or (L .. "-|r"),
        W .. ns.money(earned - spent, true) .. "|r",
        adv.bagsVendor and (W .. m(adv.bagsVendor) .. "|r" .. L .. " · |r" .. ns.GREEN .. m(adv.bagsBest or 0) .. "|r") or (L .. "-|r") },
        { widths = widths, tip = "Gold per hour counts every copper that came in this session (loot, quests, sales). Net is what came in minus what went out.\nBags: what a vendor pays for everything in your bags, and the value when each stack goes wherever pays more."
            .. (view and view.perHour and ("\nLoot alone (coin plus vendor value): " .. ns.strip(ns.money(view.perHour)) .. " per hour.") or "") })
    scanStatusRow()
    if not adv.hasPrices then
        GAP(6)
        P(L .. "No auction prices for your faction yet. Open the auction house once: the scan runs by itself and every hint below needs it.|r")
    elseif adv.age and adv.age >= 3 then
        GAP(6)
        P(ns.AMBER .. "Prices are from a scan " .. adv.age .. " days old. Open the auction house for fresh ones.|r")
    end
    for _, note in ipairs(adv.notes) do P(L .. note.text .. "|r") end

    COLUMNS(3)
    for _, sec in ipairs(ADVICE) do
        local list = adv[sec.key] or {}
        local show
        if not adv.hasPrices and (sec.key ~= "sell" or (#list == 0 and not adv.vendor)) then list = nil end
        if list then
            SECTION(function()
                show = HX(sec.title, "adv:" .. sec.key, #list, 4, "top")
                for i = 1, show do
                    local e = list[i]
                    KV(e.left, e.right, { link = e.link, tip = e.tip,
                        onClick = e.id and function() state.tab, state.priceItem, state.offset = "prices", e.id, 0; renderNow() end or nil,
                        onRight = function() ns.HideAdvice(e.kind, e.id); ns.PanelDirty() end })
                end
                if sec.key == "sell" and adv.vendor then
                    local v = adv.vendor
                    KV(L .. "To a vendor|r" .. L .. "  " .. v.stacks .. (v.stacks == 1 and " stack|r" or " stacks|r"), W .. m(v.value) .. "|r",
                        { tip = "Junk, and stacks a vendor pays at least as much for as the auction house would after its cut:\n" .. table.concat(v.names, "\n") })
                end
                if sec.key == "craft" and adv.craftSkipped then
                    KV(L .. adv.craftSkipped.n .. (adv.craftSkipped.n == 1 and " recipe" or " recipes") .. " without prices|r", "",
                        { tip = "Left out because a material has no auction price and no vendor you met sells it: " .. table.concat(adv.craftSkipped.names, ", ") .. "." })
                end
                if #list == 0 and not (sec.key == "sell" and adv.vendor) and not (sec.key == "craft" and adv.craftSkipped) then
                    local empty = sec.empty
                    if sec.key == "bargains" and adv.age and adv.age > 1 then empty = "Needs a scan from today or yesterday." end
                    if sec.key == "craft" and not next(ns.char.recipes or {}) then empty = "No recipes remembered yet: open a profession window once." end
                    P(L .. empty .. "|r")
                end
            end)
        end
    end
    ENDCOLUMNS()
end

local function renderSession()
    local view = ns.LootView()
    local loot = view and view.loot
    if not loot or (loot.items == 0 and loot.coin == 0) then
        P(L .. "Nothing looted yet this session.|r")
        KV(ns.BLUE .. "Reset the loot session|r", L .. "click|r", { onClick = function() ns.ResetLoot(); renderNow() end })
        return
    end
    COLUMNS(2)
    SECTION(function()
        H("This session")
        KV(L .. "Looted coin|r", W .. ns.money(loot.coin) .. "|r")
        KV(L .. "Vendor value of looted items|r", W .. ns.money(loot.vendor) .. "|r" .. (loot.junk > 0 and ("  " .. L .. "of which junk " .. ns.strip(ns.money(loot.junk)) .. "|r") or ""),
            { tip = "What a vendor would pay for everything you looted, whether or not you kept it." })
        KV(L .. "Items looted|r", W .. loot.items .. "|r")
        if view.hasAH then
            if view.priced > 0 then
                local age = view.ahAge and (view.ahAge >= 1 and string.format(", from a scan %d day%s old", view.ahAge, view.ahAge == 1 and "" or "s") or ", from today's scan") or ""
                KV(L .. "Worth with the auction house|r", W .. ns.money(view.bestValue) .. "|r" ..
                    (view.ahGain > 0 and ("  " .. ns.GREEN .. "+" .. ns.strip(ns.money(view.ahGain)) .. "|r") or ""),
                    { tip = "Every stack counted at whichever pays more: the vendor, or the last scanned auction buyout minus the 5% cut. Deposits are not counted"
                        .. age .. "." .. (view.unpriced > 0 and (" " .. view.unpriced .. (view.unpriced == 1 and " item has" or " items have") .. " no scanned price and count as vendor value.") or "") })
            elseif loot.items > 0 then
                KV(L .. "Auction prices|r", L .. "none scanned yet|r", { tip = "Open the auction house: prices are scanned once every 15 minutes (the game's limit), or type /dls scan." })
            end
        end
        KV(L .. "Coin and vendor value per hour|r", view.perHour and (W .. ns.money(view.perHour) .. "|r") or (L .. "-|r"))
        H("By quality")
        for q = 0, 5 do
            local b = loot.byQ[q]
            if b then
                KV(ns.QualityColor(q) .. (ns.QUALITY_NAME[q] or "?") .. "|r", W .. b.n .. "|r " .. L .. (b.n == 1 and "item" or "items") .. "  ·  |r" .. W .. ns.money(b.value) .. "|r")
            end
        end
        GAP(6)
        KV(ns.BLUE .. "Reset the loot session|r", L .. "click|r", { onClick = function() ns.ResetLoot(); renderNow() end,
            tip = "Files this session under History and starts counting again. XP and combat are not touched." })
    end)
    if #view.stacks > 0 then
        SECTION(function()
            local show = HX(view.hasAH and view.priced > 0 and "Most valuable" or "Most valuable to a vendor", "loot:valuable", #view.stacks, 6, "top")
            for i = 1, show do
                local e = view.stacks[i]
                local right = W .. ns.money(e.value) .. "|r"
                if e.net then
                    right = (e.sellAt == "ah" and (L .. "vendor " .. ns.strip(ns.money(e.value)) .. "  ·  |r" .. ns.GREEN .. "AH " .. ns.strip(ns.money(e.net)) .. "|r")
                        or (W .. "vendor " .. ns.strip(ns.money(e.value)) .. "|r" .. L .. "  ·  AH " .. ns.strip(ns.money(e.net)) .. "|r"))
                end
                KV(ns.QualityColor(e.q) .. e.name .. "|r" .. L .. "  ×" .. e.n .. "|r", right, { link = e.link,
                    tip = e.net and (e.sellAt == "ah" and "Worth more on the auction house (buyout minus the 5% cut)." or "A vendor pays more than the last scanned auction price. Sell it to a vendor.") or nil })
            end
        end)
    end
    if #loot.drops > 0 then
        SECTION(function()
            local list = {}
            for i = #loot.drops, 1, -1 do list[#list + 1] = loot.drops[i] end
            local show = HX("Notable drops", "loot:drops", #list, 6)
            for i = 1, show do
                local d = list[i]
                KV(ns.QualityColor(d.q) .. d.name .. "|r" .. (d.n > 1 and (L .. "  ×" .. d.n .. "|r") or ""),
                    (d.value > 0 and (W .. ns.money(d.value) .. "|r  ") or "") .. L .. ago(d.t) .. "|r", { link = d.link })
            end
        end)
    end
    ENDCOLUMNS()
end

local function renderHistory()
    local history = ns.db.lootHistory or {}
    if #history == 0 then P(L .. "Earlier loot sessions land here: one line each, kept for the last 30.|r"); return end
    local total, secs = 0, 0
    for _, s in ipairs(history) do
        total = total + (s.coin or 0) + (s.vendor or 0)
        secs = secs + math.max(0, (s.ended or 0) - (s.started or 0))
    end
    H("All sessions")
    KV(L .. #history .. (#history == 1 and " session|r" or " sessions|r") .. L .. "  ·  " .. ns.shortTime(secs) .. "|r", W .. ns.money(total) .. "|r" ..
        (secs >= 600 and (L .. "  ·  " .. ns.strip(ns.money(total / secs * 3600)) .. " per hour|r") or ""), { tip = "Coin plus vendor value of what was looted." })
    local show = HX("Previous sessions", "loot:sessions", #history, 12)
    for i = #history, #history - show + 1, -1 do
        local s = history[i]
        local parts = {}
        for q = 2, 5 do if s.byQ and s.byQ[q] then parts[#parts + 1] = ns.QualityColor(q) .. s.byQ[q] .. " " .. (ns.QUALITY_NAME[q] or ""):lower() .. "|r" end end
        local who = s.char and s.char:match("^(.-)%-") or "?"
        KV(L .. date("%d %b %H:%M", s.started or s.ended) .. "  ·  " .. ns.shortTime((s.ended or 0) - (s.started or 0)) .. "  ·  " .. who .. "|r",
            W .. ns.money((s.coin or 0) + (s.vendor or 0)) .. "|r" .. (#parts > 0 and ("  " .. table.concat(parts, L .. ", |r")) or ""),
            { tip = "Coin plus vendor value. " .. (s.items or 0) .. " items looted" .. (s.best and (", best drop: " .. s.best.name) or "") .. "." })
    end
end

function render.economy(scope)
    if scope == "session" then renderSession()
    elseif scope == "history" then renderHistory()
    else renderAdvice() end
end

local function dayText(day)
    local t = 1577836800 + day * 86400
    return date("%d %b", t)
end

function render.prices()
    if not (ns.AuctionStatus and ns.AuctionStatus().api) then P(L .. "This client has no auction house scan API.|r"); return end
    if not ns.HasAuctionPrices() then
        scanStatusRow()
        GAP(6)
        P(L .. "No prices yet for this faction. Open the auction house once: the scan runs by itself.|r")
        return
    end
    local own = (ns.AuctionKey() or ""):match("%-(%a+)$") or "Yours"
    local other = (ns.AuctionOtherKey() or ""):match("%-(%a+)$") or "Other"
    local houses = { { own, ns.AuctionKey() }, { "Neutral", ns.AuctionNeutralKey() }, { other, ns.AuctionOtherKey() } }
    if state.priceItem then
        local id = state.priceItem
        local _, e = ns.AuctionHistory(id)
        local name = ns.AuctionItemName(id, e)
        if not name then for _, h in ipairs(houses) do local _, he = ns.AuctionHistory(id, h[2]); name = name or ns.AuctionItemName(id, he) end end
        KV(ns.BLUE .. "‹ back to the list|r", "", { onClick = function() state.priceItem = nil; state.offset = 0; renderNow() end })
        H(name or ("item " .. id))
        -- every house in one table: lowest, that scan's median, how many were up, the usual price, the age
        local widths = { fsize() * 6, fsize() * 6, fsize() * 4, fsize() * 4, fsize() * 6.5 }
        CELLS(L .. "House|r", { L .. "lowest|r", L .. "median|r", L .. "on AH|r", L .. "usual|r", L .. "seen|r" }, { widths = widths, small = true, rule = true })
        local sv = ns.SellPrice and ns.SellPrice(id)
        for _, house in ipairs(houses) do
            local p, age, seen, secs = ns.AuctionPriceByID(id, house[2])
            if p then
                local hh = ns.AuctionHistory(id, house[2])
                local usual = ns.AuctionUsual(id, house[2])
                CELLS(W .. house[1] .. "|r", { W .. m(p) .. "|r", L .. (hh[1] and hh[1].med and m(hh[1].med) or "-") .. "|r", L .. (seen or 0) .. "|r",
                    usual and (W .. m(usual) .. "|r") or (L .. "-|r"), L .. ns.AuctionAgeText(age, secs) .. "|r" },
                    { widths = widths, link = "item:" .. id, tip = "Lowest and median buyout per unit when this house was last scanned or the item was last looked up there, units up for sale, and the usual price: the middle one of the last week's daily lows (known after three days)." })
            end
        end
        if sv and sv > 0 then CELLS(L .. "Vendor pays|r", { W .. m(sv) .. "|r", "", "", "", "" }, { widths = widths }) end
        -- one history per house that has one, side by side when the window is wide
        local any = false
        COLUMNS(3)
        for _, house in ipairs(houses) do
            local hh = house[2] and ns.AuctionHistory(id, house[2]) or {}
            if #hh > 0 then
                any = true
                SECTION(function()
                    local show = HX(house[1] .. " history", "prices:" .. house[1], #hh, 1)
                    if #hh >= 2 then CHART(hh, dayText); GAP(6) end
                    for i = 1, show do
                        local h = hh[i]
                        local prev = hh[i + 1]
                        local t = prev and prev.min and prev.min > 0 and ns.AuctionTrendText(math.floor((h.min - prev.min) / prev.min * 100 + 0.5))
                        KV(L .. dayText(h.day) .. "|r", W .. ns.money(h.min) .. "|r" .. L .. "  ·  " .. m(h.med) .. "|r" .. (t and ("  " .. t) or ""),
                            { tip = "Lowest · median buyout per unit on that day, and the change of the lowest since the day before." })
                    end
                end)
            end
        end
        ENDCOLUMNS()
        if not any then H("History"); P(L .. "No history yet.|r") end
        return
    end
    scanStatusRow()
    local q = state.priceQuery or ""
    local list = ns.AuctionSearch(q, 60)
    if #list == 0 then P(L .. (q == "" and "Nothing scanned yet." or ("Nothing called \"" .. q .. "\" in the last scans.")) .. "|r"); return end
    H((q == "" and "All items" or ("Matching \"" .. q .. "\"")) .. "  ·  " .. #list .. (#list >= 60 and "+" or ""))
    -- one column per auction house, your own first: the lowest buyout per unit at that house's last scan
    local widths = { fsize() * 6.6, fsize() * 6.6, fsize() * 6.6, fsize() * 6.6 }
    CELLS(L .. "Item|r", { L .. own .. "|r", L .. "Neutral|r", L .. other .. "|r", L .. "usual|r" }, { widths = widths, small = true, rule = true })
    local function cell(p) return p and (W .. ns.money(p) .. "|r") or (L .. "–|r") end
    for _, it in ipairs(list) do
        CELLS(W .. it.name .. "|r", { cell(it.p), cell(it.neutral), cell(it.other), it.usual and (L .. ns.strip(ns.money(it.usual)) .. "|r") or " " },
            { widths = widths, link = "item:" .. it.id, onClick = function() state.priceItem = it.id; state.offset = 0; renderNow() end,
              tip = "Lowest buyout per unit at each house's last scan; usual is what it normally goes for at your own house (the middle of the last week's daily lows). Click for the history." })
    end
end

-- 14810 -> "14,810"
local function comma(n) local s = tostring(math.floor(n + 0.5)); while true do local k; s, k = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2"); if k == 0 then return s end end end
local SHORT_CLASS = { WARRIOR = "War", PALADIN = "Pal", HUNTER = "Hun", ROGUE = "Rog", PRIEST = "Pri", SHAMAN = "Sha", MAGE = "Mag", WARLOCK = "Wlk", DRUID = "Dru",
    DEATHKNIGHT = "DK", MONK = "Mon", DEMONHUNTER = "DH", EVOKER = "Evo" }
local function classHex(token)
    local cr, cg, cb = ns.CensusClassColor(token)
    return string.format("|cff%02x%02x%02x", math.floor(cr * 255), math.floor(cg * 255), math.floor(cb * 255))
end

function render.census(scope)
    if not ns.CensusView then return end
    ns.db.censusFilter = ns.db.censusFilter or { faction = "both", range = "all", days = 7 }
    local f = ns.db.censusFilter
    local top = ns.CensusTopLevel()
    local ranges = { all = { 1, 999, "All levels" }, low = { 1, 9, "1-9" }, mid = { 10, top - 1, "10-" .. (top - 1) }, top = { top, top, tostring(top) } }
    local rg = ranges[f.range] or ranges.all
    local v = ns.CensusView({ faction = f.faction, lo = rg[1], hi = rg[2], days = f.days })
    local st = ns.CensusStatus()
    -- what the census is doing, in one line
    local who
    if not st.api then who = "passive only (no /who on this client)"
    elseif st.blocked then who = ns.AMBER .. "/who blocked by the game|r" .. L .. ", passive only"
    elseif not st.on then who = "/who off in Settings"
    elseif st.pending then who = "asking: " .. st.pending
    else who = "/who " .. st.fresh .. " of " .. st.leaves .. " checked today" end
    KV(W .. comma(v.total) .. "|r" .. L .. " characters" .. (v.total ~= v.all and ("  ·  " .. comma(v.all) .. " counted") or "") .. (v.newToday > 0 and ("  ·  " .. ns.GREEN .. "+" .. comma(v.newToday) .. "|r" .. L .. " new today") or "") .. "|r",
        L .. who .. "|r", { tip = "Each character is counted once: seen again, it moves to its new level, guild and zone.\n"
            .. "Players you see (mouseover, target, nameplates, your group) are counted as you meet them. Now and then a /who is sent while you are pressing keys anyway (the game only allows /who from a key press or click): never in combat, never while you use the Who window, and hidden from chat. "
            .. "It goes one level at a time; a level with 50 answers, the most /who gives, is split by class, then race, then zone. The oldest checks go first."
            .. (st.last and ("\nLast: " .. st.last.filter .. ", " .. st.last.n .. " answers" .. ((st.last.total or 0) > st.last.n and (" of " .. st.last.total) or "")) or "") })
    local function pick(field) return function(key) f[field] = key; state.offset = 0; renderNow() end end
    CHIPS({ { options = { { key = "both", text = "Both" }, { key = "Alliance", text = "Alliance" }, { key = "Horde", text = "Horde" } }, current = f.faction, pick = pick("faction") },
        { options = { { key = "all", text = "All" }, { key = "low", text = ranges.low[3] }, { key = "mid", text = ranges.mid[3] }, { key = "top", text = ranges.top[3] } }, current = f.range, pick = pick("range") },
        { options = { { key = 1, text = "today" }, { key = 7, text = "7 days" }, { key = 0, text = "ever" } }, current = f.days, pick = pick("days") } })
    if v.total == 0 then
        GAP(6)
        P(L .. (v.all == 0 and "Nobody counted yet. Players fill in as you meet them, and /who runs by itself while you play." or "Nobody matches these filters yet.") .. "|r")
        return
    end
    if scope == "races" then
        local classes = v.classes
        local widths, cells, head = {}, {}, {}
        for i, c in ipairs(classes) do widths[i] = fsize() * 3.3; head[i] = classHex(c.token) .. (SHORT_CLASS[c.token] or c.token:sub(1, 3)) .. "|r" end
        widths[#classes + 1] = fsize() * 4.4; head[#classes + 1] = L .. "Total|r"
        H("Race × class")
        CELLS(L .. "Race|r", head, { widths = widths, small = true, rule = true })
        for _, race in ipairs(v.raceList) do
            local row, tip = {}, { race.name .. ": " .. comma(race.n) .. " (" .. string.format("%.1f%%", race.n / v.total * 100) .. ")" }
            for i, c in ipairs(classes) do
                local n = race[c.token] or 0
                row[i] = n > 0 and (classHex(c.token) .. comma(n) .. "|r") or (L .. "-|r")
                if n > 0 then tip[#tip + 1] = ns.CensusClassName(c.token) .. ": " .. comma(n) .. ", " .. string.format("%.0f%%", n / c.n * 100) .. " of all " .. ns.CensusClassName(c.token) .. "s" end
            end
            row[#classes + 1] = W .. comma(race.n) .. "|r"
            CELLS(W .. race.name .. "|r" .. L .. "  " .. string.format("%.0f%%", race.n / v.total * 100) .. "|r", row, { widths = widths, tip = table.concat(tip, "\n") })
        end
        local tot = {}
        for i, c in ipairs(classes) do tot[i] = W .. comma(c.n) .. "|r" end
        tot[#classes + 1] = ns.AMBER .. comma(v.total) .. "|r"
        CELLS(W .. "Total|r", tot, { widths = widths, rule = true })
        return
    end
    if scope == "places" then
        COLUMNS(2)
        SECTION(function()
            local widths = { fsize() * 4.2, fsize() * 4.2, fsize() * 4.2 }
            local show = HX("Guilds", "census:guilds", #v.guilds, 10, "top")
            if #v.guilds == 0 then P(L .. "No guild seen yet.|r"); return end
            CELLS(L .. "Guild|r", { L .. "avg lvl|r", L .. "at " .. v.maxLevel .. "|r", L .. "chars|r" }, { widths = widths, small = true, rule = true })
            for i = 1, show do
                local g = v.guilds[i]
                CELLS(W .. g.name .. "|r", { L .. string.format("%.1f", g.lv / g.n) .. "|r", L .. g.top .. "|r", W .. comma(g.n) .. "|r" }, { widths = widths,
                    tip = "Characters of this guild counted so far, not its full roster." })
            end
        end)
        SECTION(function()
            local widths = { fsize() * 4.2, fsize() * 4.2, fsize() * 4.2 }
            local show = HX("Zones", "census:zones", #v.zones, 10, "top")
            CELLS(L .. "Zone|r", { L .. "share|r", L .. "avg lvl|r", L .. "chars|r" }, { widths = widths, small = true, rule = true })
            for i = 1, show do
                local z = v.zones[i]
                CELLS(W .. z.name .. "|r", { L .. string.format("%.1f%%", z.n / v.total * 100) .. "|r", L .. string.format("%.1f", z.lv / z.n) .. "|r", W .. comma(z.n) .. "|r" },
                    { widths = widths, tip = "Where each character was last seen." })
            end
        end)
        ENDCOLUMNS()
        return
    end
    COLUMNS(2)
    SECTION(function()
        H("Classes")
        local best = v.classes[1] and v.classes[1].n or 1
        for _, c in ipairs(v.classes) do
            local cr, cg, cb = ns.CensusClassColor(c.token)
            KV(classHex(c.token) .. ns.CensusClassName(c.token) .. "|r", W .. string.format("%.1f%%", c.n / v.total * 100) .. "|r" .. L .. "   " .. comma(c.n) .. "|r",
                { bar = c.n / best, barColor = { cr, cg, cb, 0.28 } })
        end
    end)
    SECTION(function()
        H("Levels")
        local lo, hi = math.max(1, rg[1]), math.min(v.maxLevel, rg[2])
        local values = {}
        for lv = lo, hi do values[#values + 1] = { tostring(lv), v.levels[lv] or 0, lv == v.maxLevel } end
        HIST(values)
        local atTop = v.levels[v.maxLevel] or 0
        if atTop > 0 then KV(L .. "At level " .. v.maxLevel .. "|r", W .. comma(atTop) .. "|r" .. L .. "  " .. string.format("%.1f%%", atTop / v.total * 100) .. "|r") end
    end)
    ENDCOLUMNS()
end

----------------------------------------------------------------------
-- dungeon runs
----------------------------------------------------------------------
local function charLabel(key)
    local c = key and ns.db.chars[key]
    return classHex(c and c.classFile or "") .. (key and key:match("^(.-)%-") or key or "?") .. "|r"
end

local function runBreakdown(run, v)
    local t = { "Coin looted: " .. m(v.coin), "Grey items at a vendor: " .. m(v.grey), "Other items at a vendor: " .. m(v.vendor) }
    if v.ahItems > 0 then t[#t + 1] = "Other items at the auction house: " .. m(v.ah) .. " (" .. v.ahItems .. (v.ahItems == 1 and " item" or " items") .. ", after the 5% cut)" end
    if v.unpriced > 0 then t[#t + 1] = v.unpriced .. (v.unpriced == 1 and " item has" or " items have") .. " no auction price, counted at the vendor" end
    t[#t + 1] = "Profit: " .. m(v.profit) .. ", each item at the better of vendor and auction house"
    if (run.deaths or 0) > 0 then t[#t + 1] = run.deaths .. (run.deaths == 1 and " death" or " deaths") end
    t[#t + 1] = "Click for the whole run."
    return table.concat(t, "\n")
end

local function runPage(run)
    local v = ns.RunValue(run)
    KV(ns.BLUE .. "< all runs|r", "", { onClick = function() state.run = nil; renderNow() end })
    local when = date("%d %b %H:%M", run.started or 0)
    TITLE(W .. (run.dungeon or "?") .. "|r", charLabel(run.char) .. L .. "  ·  " .. when .. "  ·  " .. ns.shortTime(run.secs or 0) .. " inside" ..
        (run.open and (run.inside and "  ·  now" or "  ·  stepped out") or "") .. "|r")
    GAP(4)
    local tiles = {}
    if (run.xp or 0) > 0 then
        tiles[#tiles + 1] = { ns.shortNumber(run.xp), "xp" }
        tiles[#tiles + 1] = { v.xph and ns.shortNumber(v.xph) or "-", "xp / hour" }
    end
    tiles[#tiles + 1] = { m(v.profit), "profit", "coin, grey items, and the other items at the better of vendor and auction house" }
    tiles[#tiles + 1] = { v.gph and m(v.gph) or "-", "gold / hour" }
    TILES(tiles)
    COLUMNS(2)
    SECTION(function()
        H("Gold")
        KV(L .. "Coin looted|r", W .. ns.money(v.coin) .. "|r")
        KV(L .. "Grey items, at a vendor|r", W .. ns.money(v.grey) .. "|r")
        KV(L .. "Other items, at a vendor|r", W .. ns.money(v.vendor) .. "|r")
        KV(L .. "Other items, at the auction house|r", v.ahItems > 0 and (W .. ns.money(v.ah) .. "|r" .. L .. "  " .. v.ahItems .. (v.ahItems == 1 and " item" or " items") .. "|r") or (L .. "no prices|r"),
            { tip = "The fair price (the lowest buyout, capped by what it went for lately) less the 5% cut, for items seen on three scan days or listed three times."
                .. (v.unpriced > 0 and ("\n" .. v.unpriced .. (v.unpriced == 1 and " item has" or " items have") .. " no such price and count at the vendor.") or "") })
        KV(L .. "Profit|r", ns.GREEN .. ns.strip(ns.money(v.profit)) .. "|r", { tip = "Coin plus grey items plus every other stack at the better of vendor and auction house. Repairs are not taken off." })
        H("The run")
        if (run.xp or 0) > 0 then KV(L .. "XP|r", W .. ns.shortNumber(run.xp) .. "|r" .. (v.xph and (L .. "  ·  " .. ns.shortNumber(v.xph) .. " per hour|r") or "")) end
        if run.levelEnd and run.level and run.levelEnd > run.level then KV(L .. "Levels|r", W .. run.level .. " > " .. run.levelEnd .. "|r")
        elseif run.level then KV(L .. "Level|r", W .. run.level .. "|r") end
        KV(L .. "Fights  ·  kills|r", W .. (run.fights or 0) .. "|r" .. L .. "  ·  |r" .. W .. (run.kills or 0) .. "|r")
        if (run.combat or 0) > 0 then
            KV(L .. "In combat|r", W .. ns.shortTime(run.combat) .. "|r" .. ((run.secs or 0) > 0 and (L .. "  ·  " .. pctText(math.min(1, run.combat / run.secs)) .. " of the time|r") or ""))
        end
        if (run.dmg or 0) > 0 then KV(L .. "Damage done  ·  taken|r", W .. ns.shortNumber(run.dmg) .. "|r" .. L .. "  ·  |r" .. W .. ns.shortNumber(run.taken or 0) .. "|r", { tip = "Your damage and your pet's, and the damage you took." }) end
        if (run.bigPull or 0) > 1 then KV(L .. "Biggest pull|r", W .. run.bigPull .. "|r" .. L .. " mobs|r") end
        KV(L .. "Deaths|r", (run.deaths or 0) > 0 and (ns.RED .. run.deaths .. "|r") or (W .. "0|r"))
        if (run.close or 0) > 0 then KV(L .. "Close calls|r", ns.AMBER .. run.close .. "|r", { tip = "Fights that took you under 20% health, or where the low-health warning came up." }) end
        if (run.quests or 0) > 0 then KV(L .. "Quests handed in|r", W .. run.quests .. "|r") end
        if run.best then KV(L .. "Best drop|r", ns.QualityColor(run.best.q) .. (run.best.name or "?") .. "|r", { link = run.best.id and ("item:" .. run.best.id) or nil }) end
        if run.group and next(run.group) then
            local names = {}
            for name, class in pairs(run.group) do names[#names + 1] = classHex(class) .. name .. "|r" end
            table.sort(names)
            H("Group")
            P(table.concat(names, L .. ", |r"))
        end
    end)
    local items = ns.RunItems(run)
    if #items > 0 then
        SECTION(function()
            local show = HX("Loot", "runs:items", #items, 12, "top")
            for i = 1, show do
                local e = items[i]
                local right = W .. ns.money(e.vendor) .. "|r"
                if e.net then
                    right = e.sellAt == "ah" and (L .. "vendor " .. ns.strip(ns.money(e.vendor)) .. "  ·  |r" .. ns.GREEN .. "AH " .. ns.strip(ns.money(e.net)) .. "|r")
                        or (W .. "vendor " .. ns.strip(ns.money(e.vendor)) .. "|r" .. L .. "  ·  AH " .. ns.strip(ns.money(e.net)) .. "|r")
                end
                KV(ns.QualityColor(e.q) .. e.name .. "|r" .. L .. "  x" .. e.n .. "|r", right, { link = type(e.id) == "number" and ("item:" .. e.id) or nil })
            end
        end)
    end
    ENDCOLUMNS()
    if run.open then
        GAP(8)
        KV(ns.BLUE .. "End this run|r", L .. "after a reset|r", { onClick = function() ns.EndRun(); state.run = nil; renderNow() end,
            tip = "For a dungeon that was reset: going back in should count as a new run. Whoever resets gets the game's message and the run ends by itself; the rest of the group ends it here (or /dls runs end). Standing inside, a new run starts at once." })
    end
end

function render.dungeons(scope)
    if state.run then runPage(state.run); return end
    local all = scope == "all"
    if all then
        local keys, count = ns.RunChars()
        if #keys > 1 then
            local options = { { key = "*", text = "Everyone" } }
            for _, k in ipairs(keys) do options[#options + 1] = { key = k, text = charLabel(k) .. L .. " " .. count[k] .. "|r" } end
            CHIPS({ { options = options, current = state.runChar or "*", pick = function(k) state.runChar = k ~= "*" and k or nil; state.offset = 0; renderNow() end } })
            GAP(4)
        end
    end
    local runs = ns.RunsFor(all and state.runChar or (not all and ns.charKey) or nil)
    if #runs == 0 then
        P(L .. "Each dungeon or raid you walk into is counted here, from going in to coming out: XP, coin, loot at a vendor and at the auction house, and the profit per hour. "
            .. "Coming back in within 15 minutes (after a death, or a trip to a vendor) carries the same run on.|r")
        return
    end
    local secs, profit, xp, xpSecs = 0, 0, 0, 0
    local values = {}
    for i, run in ipairs(runs) do
        local v = ns.RunValue(run)
        values[i] = v
        secs, profit = secs + (run.secs or 0), profit + v.profit
        if (run.xp or 0) > 0 then xp, xpSecs = xp + run.xp, xpSecs + (run.secs or 0) end
    end
    local tiles = { { tostring(#runs), #runs == 1 and "run" or "runs" }, { ns.shortTime(secs), "inside" } }
    if xp > 0 then tiles[#tiles + 1] = { xpSecs >= 60 and ns.shortNumber(xp / xpSecs * 3600) or "-", "xp / hour", "over the runs that gave XP" } end     -- no XP anywhere: only the gold matters
    tiles[#tiles + 1] = { secs >= 60 and m(profit / secs * 3600) or "-", "gold / hour", "coin, grey items, and the other items at the better of vendor and auction house" }
    tiles[#tiles + 1] = { m(profit), "profit" }
    TILES(tiles)
    COLUMNS(2)
    SECTION(function()
        local show = HX("Runs", "runs:list", #runs, 15)
        for i = 1, show do
            local run, v = runs[i], values[i]
            local left = L .. date("%d %b %H:%M", run.started or 0) .. "  |r" .. W .. (run.dungeon or "?") .. "|r"
                .. (all and ("  " .. charLabel(run.char)) or "") .. L .. "  " .. ns.shortTime(run.secs or 0) .. "|r"
                .. (run.open and (run.inside and (ns.GREEN .. "  now|r") or (ns.AMBER .. "  out|r")) or "")
            local right = {}
            if (run.xp or 0) > 0 then right[#right + 1] = W .. ns.shortNumber(run.xp) .. "|r" .. L .. " xp" .. (v.xph and (" · " .. ns.shortNumber(v.xph) .. "/h") or "") .. "|r" end
            right[#right + 1] = W .. m(v.profit) .. "|r" .. (v.gph and (L .. " · " .. m(v.gph) .. "/h|r") or "")
            KV(left, table.concat(right, L .. "   |r"), { tip = runBreakdown(run, v), onClick = function() state.run = run; state.offset = 0; renderNow() end })
        end
    end)
    local by = ns.RunsByDungeon(runs)
    SECTION(function()
        H("By dungeon")
        for _, d in ipairs(by) do
            local md = d.median
            local function rates(xph, gph)
                local right = {}
                if xph then right[#right + 1] = W .. ns.shortNumber(xph) .. "|r" .. L .. " xp/h|r" end
                right[#right + 1] = W .. (gph and m(gph) or "-") .. "|r" .. L .. "/h|r"
                return table.concat(right, L .. "   |r")
            end
            local multi = d.runs >= 2
            KV(W .. d.name .. "|r" .. L .. "  " .. d.runs .. (d.runs == 1 and " run" or " runs") .. "|r",
                multi and "" or rates(d.xph, d.gph),
                { tip = d.runs .. (d.runs == 1 and " run" or " runs") .. ", " .. ns.shortTime(d.secs) .. " inside.\nAverage: " .. ns.shortTime(d.avgSecs) .. " and " .. m(d.avgProfit) .. " a run"
                    .. (d.gph and (", " .. m(d.gph) .. " per hour over all of them") or "")
                    .. (d.deaths > 0 and (".\n" .. d.deaths .. (d.deaths == 1 and " death" or " deaths") .. " in all") or "")
                    .. ".\nSorted by the median run's gold per hour.",
                    onClick = not multi and function() state.run = d.best; state.offset = 0; renderNow() end or nil })
            if multi then
                KV(L .. "median run  " .. ns.shortTime(md.secs or 0) .. "  ·  |r" .. W .. m(md.profit or 0) .. "|r" .. (md.xp and (L .. "  ·  " .. ns.shortNumber(md.xp) .. " xp|r") or ""),
                    rates(md.xph, md.gph), { indent = 12, tip = "The middle run: half went better, half worse. A run cut short (the tank gone after the first pull) hardly moves it, where it would drag an average down." })
                local b, bv = d.best, d.bestValue
                KV(L .. "best run  " .. date("%d %b", b.started or 0) .. "  " .. ns.shortTime(b.secs or 0) .. "  ·  |r" .. ns.GREEN .. m(bv.profit) .. "|r"
                    .. ((b.xp or 0) > 0 and (L .. "  ·  " .. ns.shortNumber(b.xp) .. " xp|r") or ""),
                    rates(bv.xph, bv.gph), { indent = 12, tip = "The run that made the most. Click for its page.", onClick = function() state.run = b; state.offset = 0; renderNow() end })
            end
        end
    end)
    ENDCOLUMNS()
end

function render.settings() end     -- a page of controls, handled in renderNow

function render.journal()
    local notes = ns.char.journal
    if #notes == 0 then
        P(L .. "Thoughts go here. Type below, or use |r" .. W .. "/dls note your text|r" .. L .. " while playing. Each note is stamped with your level and zone, and lands in the summary.|r")
        return
    end
    local show = HX("Notes", "journal", #notes, 5)
    for i = #notes, #notes - show + 1, -1 do
        local n = notes[i]
        KV(L .. "Level " .. tostring(n.level or "?") .. "  ·  " .. (n.zone or "?") .. "|r", L .. ago(n.t) .. "|r",
            { onRight = function() ns.RemoveNote(i) end, tip = "Right-click to delete this note." })
        P(W .. n.text .. "|r", 8)
        GAP(6)
    end
end

-- one character's numbers, summed over its levels
local function charTotals(c)
    local t = { seconds = 0, xp = 0, kills = 0, quests = 0, money = 0, levels = 0 }
    for _, r in pairs(c.levels or {}) do
        t.seconds, t.xp, t.kills, t.quests, t.money = t.seconds + (r.seconds or 0), t.xp + (r.xp or 0), t.kills + (r.kills or 0),
            t.quests + (r.quests or 0), t.money + (r.money or 0)
        t.levels = t.levels + 1
    end
    t.xph = t.seconds >= 60 and t.xp / t.seconds * 3600 or nil
    return t
end
local function nameOf(key) return key and key:match("^(.-)%-") or key or "?" end

local function summaryOne()
    local c, key = ns.char, ns.charKey
    local t = charTotals(c)
    local v = ns.CombatView(c.combat or ns.newAggregate())
    local realm = key and key:match("%-(.*)$")
    TITLE(classHex(c.classFile or "") .. nameOf(key) .. "|r",
        L .. (c.race or "") .. " " .. (c.class or "") .. "  ·  level " .. tostring(c.level or ns.curLevel or "?") .. (realm and ("  ·  " .. realm) or "") .. "|r")
    GAP(4)
    TILES({
        { t.seconds > 0 and ns.shortTime(t.seconds) or "-", "played", "time in game since the addon was installed, AFK not counted" },
        { t.xph and ns.shortNumber(t.xph) or "-", "xp / hour" },
        { comma(t.kills), "kills" },
        { comma(t.quests), "quests" },
        { tostring(v.deaths or 0), "deaths" },
        { m(t.money), "gold, net", "money gained minus money spent, over every level" },
    })
    COLUMNS(2)
    -- levelling: time per level as bars
    local levels = {}
    for lvl, r in pairs(c.levels or {}) do if (r.seconds or 0) > 0 then levels[#levels + 1] = lvl end end
    table.sort(levels)
    if #levels > 0 then
        SECTION(function()
            H("Levelling")
            if #levels >= 2 then
                local values, fastest, total, full = {}, nil, 0, 0
                for _, lvl in ipairs(levels) do
                    local r = c.levels[lvl]
                    values[#values + 1] = { tostring(lvl), r.seconds, lvl == ns.curLevel, ns.shortTime(r.seconds) }
                    if lvl ~= ns.curLevel and not r.partial then
                        total, full = total + r.seconds, full + 1
                        if not fastest or r.seconds < c.levels[fastest].seconds then fastest = lvl end
                    end
                end
                HIST(values)
                if fastest then KV(L .. "Fastest level|r", W .. "L" .. fastest .. "|r" .. L .. "  " .. ns.shortTime(c.levels[fastest].seconds) .. "|r") end
                if full > 0 then KV(L .. "Average level|r", W .. ns.shortTime(total / full) .. "|r") end
            end
            local cur = ns.curLevel and c.levels[ns.curLevel]
            if cur then KV(L .. "Level " .. ns.curLevel .. " so far|r", W .. ns.shortTime(cur.seconds) .. "|r" .. L .. "  ·  " .. cur.kills .. " kills, " .. cur.quests .. " quests|r") end
        end)
    end
    if v.fights > 0 then
        SECTION(function()
            H("Combat")
            KV(L .. "Fights|r", W .. comma(v.fights) .. "|r" .. L .. "  (" .. comma(v.kills) .. " kills)|r")
            if v.ttk then KV(L .. "Time per kill|r", W .. ns.seconds(v.ttk) .. "|r") end
            if v.dps then KV(L .. "Damage per second|r", W .. string.format("%.1f", v.dps) .. "|r" .. (v.petShare and (L .. "  pet " .. pctText(v.petShare) .. "|r") or "")) end
            if v.combatShare then KV(L .. "In combat|r", W .. pctText(v.combatShare) .. "|r" .. L .. " of played time|r") end
            if v.rest then KV(L .. "Rest between pulls|r", W .. ns.seconds(v.rest) .. "|r") end
            H("Safety")
            if v.takenPct then KV(L .. "A fight costs|r", W .. pctText(v.takenPct) .. "|r" .. L .. " of your health|r") end
            KV(L .. "Close calls|r", (v.close > 0 and ns.AMBER or W) .. v.close .. "|r" .. (v.oomFights > 0 and (L .. "  ·  ran dry " .. v.oomFights .. "x|r") or ""))
            KV(L .. "Deaths|r", (v.deaths > 0 and ns.RED or W) .. v.deaths .. "|r" .. (v.deathsPerHour and (L .. string.format("  ·  %.1f per hour", v.deathsPerHour) .. "|r") or ""))
        end)
        local byLevel = {}
        for lvl, a in pairs(c.byLevel or {}) do if a.fights >= 3 then byLevel[#byLevel + 1] = lvl end end
        table.sort(byLevel, function(a, b) return a > b end)
        if #byLevel > 0 then
            SECTION(function()
                local show = HX("By level", "summary:levels", #byLevel, 6, "newest")
                local widths = { fsize() * 4, fsize() * 4.4, fsize() * 4.4, fsize() * 4.4 }
                CELLS(L .. "Level|r", { L .. "fights|r", L .. "per kill|r", L .. "dps|r", L .. "health|r" }, { widths = widths, small = true, rule = true })
                for i = 1, show do
                    local lv = ns.CombatView(ns.LevelAggregate(c, byLevel[i]))
                    CELLS(W .. byLevel[i] .. "|r", { L .. lv.fights .. "|r", W .. (lv.ttk and ns.seconds(lv.ttk) or "-") .. "|r",
                        W .. (lv.dps and string.format("%.1f", lv.dps) or "-") .. "|r", L .. (lv.takenPct and pctText(lv.takenPct) or "-") .. "|r" }, { widths = widths })
                end
                local label = { "1 mob", "2 mobs", "3+ mobs" }
                H("By pull size")
                CELLS(L .. "Pull|r", { L .. "fights|r", L .. "per kill|r", L .. "health|r", L .. "deaths|r" }, { widths = widths, small = true, rule = true })
                for b = 1, 3 do
                    local z = v.size[b]
                    if z then CELLS(W .. label[b] .. "|r", { L .. z.fights .. "|r", W .. (z.ttk and ns.seconds(z.ttk) or "-") .. "|r",
                        L .. (z.takenPct and pctText(z.takenPct) or "-") .. "|r", (z.deaths > 0 and ns.RED or L) .. z.deaths .. "|r" }, { widths = widths }) end
                end
            end)
        end
        local abilities = ns.AbilityView(c.combat)
        if #abilities > 0 then
            SECTION(function()
                H("Where the damage comes from")
                for i = 1, math.min(6, #abilities) do
                    local a = abilities[i]
                    KV(W .. a.name .. "|r", W .. pctText(a.share) .. "|r" .. L .. "  " .. ns.shortNumber(a.dmg) .. "|r", { bar = a.share })
                end
            end)
        end
    end
    local profs = {}
    for pname, p in pairs(c.prof or {}) do profs[#profs + 1] = { name = pname, rank = p.rank or 0, max = p.max or 0, primary = p.primary } end
    table.sort(profs, function(a, b) if (a.primary and 1 or 0) ~= (b.primary and 1 or 0) then return a.primary end return a.rank > b.rank end)
    if #profs > 0 then
        SECTION(function()
            H("Professions")
            for _, p in ipairs(profs) do
                KV(W .. p.name .. "|r", W .. p.rank .. "|r" .. L .. " / " .. p.max .. "|r", { bar = p.max > 0 and p.rank / p.max or 0, barColor = { 0.55, 0.85, 0.55, 0.22 } })
            end
        end)
    end
    SECTION(function()
        H("Money and loot")
        local s = ns.session
        KV(L .. "This session|r", W .. ns.money(s.earned or 0) .. "|r" .. L .. " in  ·  " .. ns.strip(ns.money(s.spent or 0)) .. " out|r")
        local loot = s.loot
        if loot and (loot.items > 0 or loot.coin > 0) then
            KV(L .. "Looted this session|r", W .. ns.money(loot.coin + loot.vendor) .. "|r" .. L .. "  ·  " .. loot.items .. " items|r",
                { tip = "Coin plus what a vendor pays for the items." })
        end
        local hist, n, value, best = ns.db.lootHistory or {}, 0, 0, nil
        for _, h in ipairs(hist) do
            if h.char == key then
                n, value = n + 1, value + (h.coin or 0) + (h.vendor or 0)
                if h.best and (not best or (h.best.q or 0) > (best.q or 0)) then best = h.best end
            end
        end
        if n > 0 then KV(L .. "Earlier sessions|r", W .. ns.money(value) .. "|r" .. L .. "  ·  " .. n .. (n == 1 and " session|r" or " sessions|r")) end
        if best then KV(L .. "Best drop|r", ns.QualityColor(best.q or 1) .. best.name .. "|r") end
    end)
    SECTION(function()
        H("Highlights")
        local tough = ns.ToughestMobs and ns.ToughestMobs(1)[1]
        if tough then KV(L .. "Toughest opponent|r", W .. tough.name .. "|r" .. L .. "  costs " .. pctText(tough.cost) .. " health|r") end
        local zone, zf = nil, 0
        for z, a in pairs(c.byZone or {}) do if a.fights > zf then zone, zf = z, a.fights end end
        if zone then KV(L .. "Most fights in|r", W .. zone .. "|r" .. L .. "  ·  " .. zf .. " fights|r") end
        local lastDeath = c.deathLog and c.deathLog[#c.deathLog]
        if lastDeath then KV(L .. "Last death|r", W .. (lastDeath.zone or "?") .. "|r" .. L .. "  ·  level " .. tostring(lastDeath.level or "?") .. ", " .. ago(lastDeath.t) .. "|r") end
        KV(L .. "Notes|r", W .. #(c.journal or {}) .. "|r", { tip = "Notes from the Journal tab; they are part of the copied text." })
    end)
    ENDCOLUMNS()
end

local function summaryAll()
    local keys = {}
    for k, c in pairs(ns.db.chars) do if c.class then keys[#keys + 1] = k end end
    table.sort(keys, function(a, b) return (ns.db.chars[a].lastSeen or 0) > (ns.db.chars[b].lastSeen or 0) end)
    local sum = { seconds = 0, kills = 0, quests = 0, money = 0 }
    local rows = {}
    for _, k in ipairs(keys) do
        local c = ns.db.chars[k]
        local t = charTotals(c)
        sum.seconds, sum.kills, sum.quests, sum.money = sum.seconds + t.seconds, sum.kills + t.kills, sum.quests + t.quests, sum.money + t.money
        rows[#rows + 1] = { key = k, c = c, t = t, v = ns.CombatView(c.combat or ns.newAggregate()) }
    end
    TITLE(W .. "All characters|r", L .. #keys .. (#keys == 1 and " character" or " characters") .. ", newest first|r")
    GAP(4)
    TILES({ { tostring(#keys), "characters" }, { ns.shortTime(sum.seconds), "played" }, { comma(sum.kills), "kills" },
        { comma(sum.quests), "quests" }, { m(sum.money), "gold, net" } })
    H("Roster")
    local widths = { fsize() * 3, fsize() * 4.6, fsize() * 4.4, fsize() * 3.6, fsize() * 3.4 }
    CELLS(L .. "Character|r", { L .. "lvl|r", L .. "played|r", L .. "kills|r", L .. "dps|r", L .. "deaths|r" }, { widths = widths, small = true, rule = true })
    for _, row in ipairs(rows) do
        local c, t, v = row.c, row.t, row.v
        local profs = {}
        for pname, p in pairs(c.prof or {}) do profs[#profs + 1] = pname .. " " .. (p.rank or 0) end
        table.sort(profs)
        CELLS(classHex(c.classFile or "") .. nameOf(row.key) .. "|r" .. L .. "  " .. (c.race or "") .. " " .. (c.class or "") .. "|r",
            { W .. tostring(c.level or "?") .. "|r", L .. (t.seconds > 0 and ns.shortTime(t.seconds) or "-") .. "|r", L .. comma(t.kills) .. "|r",
              L .. (v.dps and string.format("%.1f", v.dps) or "-") .. "|r", ((v.deaths or 0) > 0 and ns.RED or L) .. (v.deaths or 0) .. "|r" },
            { widths = widths, tip = (#profs > 0 and ("Professions: " .. table.concat(profs, ", ") .. "\n") or "") .. "Last played " .. ago(c.lastSeen) .. "." })
    end
end

-- what works on this client: one row per part of the addon that leans on something a patch can change
local function clientChecks()
    local text, n = ns.HealthSummary()
    H("Client checks  ·  " .. text)
    P(L .. "Each part of the addon notes what the game gave it the last time it ran. \"Not tried yet\" means it has not run yet.|r")
    GAP(6)
    local widths = { fsize() * 8 }
    for _, r in ipairs(ns.HealthRows()) do
        CELLS(W .. r.name .. "|r", { ns.HealthColor(r.state) .. ns.HealthWord(r.state) .. "|r" }, { widths = widths })
        if r.detail then P(L .. r.detail .. "|r", 14) end
    end
end

function render.summary(scope)
    if scope == "checks" then clientChecks() elseif scope == "all" then summaryAll() else summaryOne() end
end
function ns.OpenChecks()
    state.scope.summary, state.offset = "checks", 0
    ns.OpenPanel("summary")
end

----------------------------------------------------------------------
-- frame construction
----------------------------------------------------------------------
local function hairline(parent, p1, p2, horizontal)
    local t = parent:CreateTexture(nil, "BORDER")
    t:SetColorTexture(1, 1, 1, 0.10)
    t:SetPoint(p1); t:SetPoint(p2)
    if horizontal then t:SetHeight(1) else t:SetWidth(1) end
    return t
end

local function applyScroll()
    local view = scroll:GetHeight() or 0
    local maxOffset = math.max(0, cursor - view)
    state.offset = math.max(0, math.min(state.offset, maxOffset))
    scroll:SetVerticalScroll(state.offset)
    if maxOffset > 0 then
        local track = view
        local size = math.max(24, track * view / cursor)
        panel.thumb:SetHeight(size)
        panel.thumb:ClearAllPoints()
        panel.thumb:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", 6, -(track - size) * (state.offset / maxOffset))
        panel.thumb:Show()
    else
        panel.thumb:Hide()
    end
end

local function build()
    panel = CreateFrame("Frame", "DearLordStatsPanel", UIParent)
    panel:SetSize(WIDTH, HEIGHT)
    panel:SetFrameStrata("MEDIUM")
    panel:SetToplevel(true)
    panel:SetClampedToScreen(true)
    panel:SetMovable(true)
    panel:EnableMouse(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart", function(self) self:StartMoving() end)
    panel:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, _, x, y = self:GetPoint(1)
        ns.db.panel = { point = point, x = x, y = y }
    end)
    panel:SetResizable(true)
    function panel:ApplyBounds()
        local maxW, maxH = screenMax()
        if self.SetResizeBounds then self:SetResizeBounds(MIN_W, MIN_H, maxW, maxH)
        elseif self.SetMinResize then self:SetMinResize(MIN_W, MIN_H); self:SetMaxResize(maxW, maxH) end
    end
    panel:ApplyBounds()
    panel:Hide()
    ns.ApplyPanelEsc()                                 -- Escape closes it, unless switched off in Settings

    local bg = panel:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(); bg:SetColorTexture(0.04, 0.05, 0.07, (ns.db and ns.db.panelAlpha) or 0.92)
    panel.bgTex = bg
    hairline(panel, "TOPLEFT", "TOPRIGHT", true); hairline(panel, "BOTTOMLEFT", "BOTTOMRIGHT", true)
    hairline(panel, "TOPLEFT", "BOTTOMLEFT", false); hairline(panel, "TOPRIGHT", "BOTTOMRIGHT", false)

    local title = panel:CreateFontString(nil, "OVERLAY")
    title:SetFont(FONT, 13, ""); title:SetPoint("TOPLEFT", PAD, -12)
    title:SetText(W .. "DearLord Stats|r")
    panel.who = panel:CreateFontString(nil, "OVERLAY")
    panel.who:SetFont(FONT, 11, ""); panel.who:SetJustifyH("LEFT"); panel.who:SetWordWrap(false)
    panel.title = title

    local close = textButton(panel, 16)
    close:SetLabel("×"); close:SetSize(20, 20)
    close:SetPoint("TOPRIGHT", -8, -8)
    close:SetActive(false); close.line:Hide()
    close:SetScript("OnClick", function() panel:Hide() end)
    panel.close = close

    -- one obvious way back when the window has grown too big or wandered off: fit / default size
    local fit = textButton(panel, 11)                 -- plain text: the game's fonts have no glyph for this
    fit:SetLabel("fit"); fit:SetSize(fit:GetWidth() + 6, 20)
    fit:SetPoint("RIGHT", close, "LEFT", -6, 0)
    fit:SetActive(false); fit.line:Hide()
    fit.fs:SetTextColor(0.6, 0.66, 0.74)
    fit:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    fit:SetScript("OnClick", function(_, button)
        if button == "RightButton" then ns.ResetPanelSize() else ns.FitPanel() end
    end)
    fit:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
        GameTooltip:AddLine("Fit the window to its content", 1, 1, 1)
        GameTooltip:AddLine("Right-click: default size and position", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("/dls reset does the same for every window", 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    fit:SetScript("OnLeave", function() GameTooltip:Hide() end)
    panel.fit = fit

    for i, tab in ipairs(TABS) do
        local b = textButton(panel, 12)
        b:SetLabel(tab.text)
        b:SetScript("OnClick", function() ns.OpenPanel(tab.key) end)
        tabButtons[tab.key] = b
    end
    for i = 1, 4 do
        local b = textButton(panel, 11)
        b:SetScript("OnClick", function(self)
            state.scope[state.tab] = self.scopeKey
            state.offset, state.run = 0, nil
            renderNow()
        end)
        scopeButtons[i] = b
    end
    local rule = panel:CreateTexture(nil, "BORDER")
    rule:SetColorTexture(1, 1, 1, 0.08); rule:SetHeight(1)
    rule:SetPoint("TOPLEFT", PAD, -62); rule:SetPoint("TOPRIGHT", -PAD, -62)

    scroll = CreateFrame("ScrollFrame", nil, panel)
    scroll:SetPoint("TOPLEFT", PAD, -70)
    scroll:SetPoint("BOTTOMRIGHT", -PAD - 4, 34)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(_, delta)
        state.offset = state.offset - delta * 36
        applyScroll()
    end)
    child = CreateFrame("Frame", nil, scroll)
    child:SetSize(innerWidth(), 10)
    scroll:SetScrollChild(child)
    panel.thumb = panel:CreateTexture(nil, "ARTWORK")
    panel.thumb:SetColorTexture(1, 1, 1, 0.18); panel.thumb:SetWidth(2)
    panel.thumb:Hide()

    footer = panel:CreateFontString(nil, "OVERLAY")
    footer:SetFont(FONT, 10, ""); footer:SetPoint("BOTTOMLEFT", PAD, 12)
    footer:SetTextColor(0.5, 0.55, 0.6)

    -- journal input
    noteBox = CreateFrame("EditBox", nil, panel)
    noteBox:SetFont(FONT, 12, ""); noteBox:SetAutoFocus(false)
    noteBox:SetPoint("BOTTOMLEFT", PAD + 4, 8); noteBox:SetPoint("BOTTOMRIGHT", -PAD - 4, 8)
    noteBox:SetHeight(20); noteBox:SetMaxLetters(240)
    noteBox.bg = noteBox:CreateTexture(nil, "BACKGROUND")
    noteBox.bg:SetPoint("TOPLEFT", -4, 2); noteBox.bg:SetPoint("BOTTOMRIGHT", 4, -2)
    noteBox.bg:SetColorTexture(1, 1, 1, 0.06)
    noteBox.hint = noteBox:CreateFontString(nil, "OVERLAY")
    noteBox.hint:SetFont(FONT, 12, ""); noteBox.hint:SetPoint("LEFT", 0, 0)
    noteBox.hint:SetTextColor(0.5, 0.55, 0.6); noteBox.hint:SetText("Write a note and press Enter")
    noteBox:SetScript("OnTextChanged", function(self) self.hint:SetShown(self:GetText() == "") end)
    noteBox:SetScript("OnEnterPressed", function(self)
        if ns.AddNote(self:GetText()) then self:SetText("") end
        state.offset = 0
        renderNow()
    end)
    noteBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    noteBox:Hide()

    -- price browser: a search box at the bottom of the Prices tab
    searchBox = CreateFrame("EditBox", nil, panel)
    searchBox:SetFont(FONT, 12, ""); searchBox:SetAutoFocus(false)
    searchBox:SetPoint("BOTTOMLEFT", PAD + 4, 8); searchBox:SetPoint("BOTTOMRIGHT", -PAD - 4, 8)
    searchBox:SetHeight(20); searchBox:SetMaxLetters(60)
    searchBox.bg = searchBox:CreateTexture(nil, "BACKGROUND")
    searchBox.bg:SetPoint("TOPLEFT", -4, 2); searchBox.bg:SetPoint("BOTTOMRIGHT", 4, -2)
    searchBox.bg:SetColorTexture(1, 1, 1, 0.06)
    searchBox.hint = searchBox:CreateFontString(nil, "OVERLAY")
    searchBox.hint:SetFont(FONT, 12, ""); searchBox.hint:SetPoint("LEFT", 0, 0)
    searchBox.hint:SetTextColor(0.5, 0.55, 0.6); searchBox.hint:SetText("Search items  ·  click one for its history")
    searchBox:SetScript("OnTextChanged", function(self, userInput)
        self.hint:SetShown(self:GetText() == "")
        -- only typing starts a new search: the client also fires this when the box is shown, which used to
        -- throw away the item a click elsewhere (an Economy hint) had just opened
        if not userInput then return end
        state.priceQuery, state.priceItem, state.offset = self:GetText(), nil, 0
        state.dirty = true
    end)
    searchBox:SetScript("OnEnterPressed", function(self) self:ClearFocus(); renderNow() end)
    searchBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    searchBox:Hide()

    -- summary text (read-only, selectable)
    summaryBox = CreateFrame("EditBox", nil, child)
    summaryBox:SetMultiLine(true); summaryBox:SetAutoFocus(false)
    summaryBox:SetFont(FONT, 12, "")
    summaryBox:SetPoint("TOPLEFT", 4, -2)
    summaryBox:SetWidth(innerWidth() - 12)
    summaryBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    summaryBox:SetScript("OnTextChanged", function(self, user)
        if user then self:SetText(self.original or ""); self:HighlightText() end       -- read-only
    end)
    summaryBox:Hide()
    selectAll = textButton(panel, 11)
    selectAll:SetLabel("Select all"); selectAll:SetActive(false)
    selectAll:SetPoint("BOTTOMRIGHT", -PAD - 16, 10)
    selectAll:SetScript("OnClick", function() summaryBox:SetFocus(); summaryBox:HighlightText() end)
    selectAll:Hide()

    -- resize handle: drag to resize, double-click to fit the height to the content
    local grip = CreateFrame("Button", nil, panel)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -2, 2)
    grip.marks = {}
    for i = 1, 3 do                                   -- three short diagonal-looking ticks, brighter on hover
        local m = grip:CreateTexture(nil, "OVERLAY")
        m:SetColorTexture(1, 1, 1, 0.28)
        m:SetSize(2 + i * 3, 1)
        m:SetPoint("BOTTOMRIGHT", grip, "BOTTOMRIGHT", -2, 1 + (3 - i) * 3)
        grip.marks[i] = m
    end
    local function shade(a) for _, m in ipairs(grip.marks) do m:SetColorTexture(1, 1, 1, a) end end
    local function saveGeometry()
        local point, _, _, x, y = panel:GetPoint(1)
        ns.db.panel = { point = point, x = x, y = y }
        ns.db.panelSize = { w = math.floor(panel:GetWidth() + 0.5), h = math.floor(panel:GetHeight() + 0.5) }
    end
    grip:SetScript("OnEnter", function(self)
        shade(0.7)
        GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
        GameTooltip:AddLine("Drag to resize", 1, 1, 1)
        GameTooltip:AddLine("Double-click to fit the height to the content", 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    grip:SetScript("OnLeave", function() shade(0.28); GameTooltip:Hide() end)
    grip:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" then panel.sizing = true; panel:StartSizing("BOTTOMRIGHT") end
    end)
    grip:SetScript("OnMouseUp", function()
        if not panel.sizing then return end
        panel.sizing = nil
        panel:StopMovingOrSizing()
        saveGeometry()
        renderNow()
    end)
    -- fit the height to the content, staying on screen; keeps the top-left corner where it is
    function ns.FitPanel()
        local chrome = 70 + 34                         -- title, tabs and footer around the scroll area
        local maxW, maxH = screenMax()
        local top = panel:GetTop() or 0
        local room = math.max(MIN_H, math.min(maxH, top - 8))   -- never grow past the bottom of the screen
        local h = math.max(MIN_H, math.min(maxH, room, cursor + chrome + 6))
        local left = math.max(0, panel:GetLeft() or 0)
        panel:ClearAllPoints()
        panel:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
        panel:SetSize(math.min(maxW, panel:GetWidth() or WIDTH), h)
        state.offset = 0
        saveGeometry()
        renderNow()
    end
    function ns.ResetPanelSize()
        local d = ns.defaults.panel
        ns.db.panel, ns.db.panelSize = { point = d.point, x = d.x, y = d.y }, nil
        ns.OpenPanel()
    end
    grip:SetScript("OnDoubleClick", function() ns.FitPanel() end)
    panel.grip = grip
    local sizeTick = 0
    panel:SetScript("OnSizeChanged", function()
        local now = GetTime()                          -- re-flow the text whenever the size changes, however it changed
        if now - sizeTick > 0.04 then sizeTick = now; renderNow() else state.dirty = true end
    end)
end

local FOOT = {
    combat = "Numbers come from the game's own damage meter, read after each fight.",
    abilities = "Right-click a spell in the lists to stop being reminded of it.",
    professions = "Open a profession window or talk to a trainer once and the details fill in.",
    journal = "",
    economy = "Hover a hint for the numbers behind it; click an item for its price history, right-click to hide a hint.",
    prices = "",                                   -- the search box sits where the footer would be
    census = "Every character counted once. Filters: faction, level range, and how recently they were seen.",
    settings = "Changes apply immediately. Drag a slider or use the mouse wheel on any row.",
    summary = "Copy text: the same, as plain text for Discord or a forum post. Select all, then Ctrl+C.",
}

renderNow = function()
    if not panel or not ns.char or not ns.session then return end
    state.dirty = false
    used, cursor = 0, 0
    cols, colX, colW = nil, 0, nil
    for _, b in ipairs(toggles) do b:Hide() end
    usedToggles = 0
    child:SetWidth(innerWidth())
    summaryBox:SetWidth(innerWidth() - 12)
    -- the tab row: tighter (smaller text, smaller gaps) when a narrow window cannot fit it
    local tabSize, tabGap = 12, 14
    for pass = 1, 2 do
        local total = 0
        for _, tab in ipairs(TABS) do
            local b = tabButtons[tab.key]
            b.fs:SetFont(FONT, tabSize, ""); b:SetLabel(tab.text)
            total = total + b:GetWidth() + tabGap
        end
        if total - tabGap <= (panel:GetWidth() or WIDTH) - PAD * 2 then break end
        tabSize, tabGap = 11, 9
    end
    local x = PAD
    for _, tab in ipairs(TABS) do
        local b = tabButtons[tab.key]
        b:ClearAllPoints(); b:SetPoint("TOPLEFT", panel, "TOPLEFT", x, -38)
        x = x + b:GetWidth() + tabGap
        b:SetActive(tab.key == state.tab)
    end
    local scopes = SCOPES[state.tab]
    for i, b in ipairs(scopeButtons) do
        local sc = scopes and scopes[i]
        b:SetShown(sc ~= nil)
        if sc then
            b.scopeKey = sc.key
            b:SetLabel(sc.text)
            b:SetActive(state.scope[state.tab] == sc.key)
        end
    end
    if scopes then                                             -- laid out right to left on the title row
        local anchor
        for i = #scopes, 1, -1 do
            local b = scopeButtons[i]
            if scopes[i].key == "level" then b:SetLabel("Level " .. viewLevel()) end
            b:ClearAllPoints()
            if anchor then b:SetPoint("RIGHT", anchor, "LEFT", -12, 0)
            else b:SetPoint("RIGHT", panel.fit, "LEFT", -14, 0) end
            anchor = b
        end
    end
    -- the character label takes whatever room is left on the title row and truncates instead of overlapping
    panel.who:ClearAllPoints()
    panel.who:SetPoint("LEFT", panel.title, "RIGHT", 10, 0)
    panel.who:SetPoint("RIGHT", scopes and scopeButtons[1] or panel.fit, "LEFT", -14, 0)
    panel.who:SetText(L .. (ns.charKey and ns.charKey:match("^(.-)%-") or "") .. "  ·  level " .. tostring(ns.curLevel or "?") .. "  ·  " .. (ns.char.class or "") .. "|r")

    local isSummary, isJournal, isSettings = state.tab == "summary" and state.scope.summary == "text", state.tab == "journal", state.tab == "settings"
    if state.tab == "summary" and state.scope.summary ~= "text" then state.summaryAll = state.scope.summary == "all" end
    summaryBox:SetShown(isSummary); selectAll:SetShown(isSummary)
    summaryBox:SetFont(FONT, fsize(), "")
    if isSettings and not settingsPage then
        settingsPage = ns.SettingsPage(child)
        settingsPage:SetPoint("TOPLEFT", child, "TOPLEFT", 0, 0)
    end
    if settingsPage then settingsPage:SetShown(isSettings) end
    noteBox:SetShown(isJournal)
    if searchBox then searchBox:SetShown(state.tab == "prices") end
    footer:SetText(FOOT[state.tab] or "")
    if isSettings then
        cursor = settingsPage:Layout(innerWidth()) + 8
    elseif isSummary then
        local text = ns.SummaryText(state.summaryAll)
        summaryBox.original = text
        summaryBox:SetText(text)
        cursor = (summaryBox:GetHeight() or 200) + 8
    else
        ns.safe("panel:" .. state.tab, function() render[state.tab](state.scope[state.tab]) end)
        ENDCOLUMNS()
    end
    for i = used + 1, #rows do rows[i]:Hide() end
    child:SetHeight(math.max(10, cursor))
    applyScroll()
    panel.renderedWidth = panel:GetWidth()
end

-- the game closes whatever is listed in UISpecialFrames when Escape is pressed
function ns.ApplyPanelEsc()
    if not UISpecialFrames then return end
    local want = not ns.db or ns.db.panelEsc ~= false
    for i = #UISpecialFrames, 1, -1 do if UISpecialFrames[i] == "DearLordStatsPanel" then table.remove(UISpecialFrames, i) end end
    if want then table.insert(UISpecialFrames, "DearLordStatsPanel") end
end
function ns.ApplyPanelStyle()
    if panel and panel.bgTex then panel.bgTex:SetColorTexture(0.04, 0.05, 0.07, ns.db.panelAlpha or 0.92) end
    ns.ApplyPanelEsc()
end

function ns.PanelDirty() state.dirty = true end

function ns.OpenPanel(tab, query)
    if not panel then build() end
    if tab == "loot" then tab, state.scope.economy = "economy", "session" end        -- the Loot tab grew into Economy (2.7)
    if tab and tab ~= state.tab then state.tab, state.offset, state.run = tab, 0, nil end
    if query ~= nil and searchBox then searchBox:SetText(query); state.priceQuery, state.priceItem = query, nil end
    local pos = ns.db.panel or ns.defaults.panel
    local size = ns.db.panelSize
    panel:ApplyBounds()
    local w, h = clampSize(size and size.w, size and size.h)
    if size and (w ~= size.w or h ~= size.h) then ns.db.panelSize = { w = w, h = h } end     -- saved on a bigger screen, or grown past this one
    panel:SetSize(w, h)
    panel:ClearAllPoints()
    panel:SetPoint(pos.point, UIParent, pos.point, pos.x, pos.y)
    panel:Show()
    renderNow()
end

function ns.TogglePanel(tab)
    if tab == "loot" then tab = "economy" end
    if panel and panel:IsShown() and (not tab or tab == state.tab) then panel:Hide() else ns.OpenPanel(tab) end
end

local sinceRender = 0
ns.Every(0.5, function(dt)
    if not panel or not panel:IsShown() then return end
    sinceRender = sinceRender + dt
    if state.tab == "summary" and state.scope.summary == "text" and summaryBox:HasFocus() then return end       -- do not disturb a selection
    if settingsPage and settingsPage.dragging then return end                  -- nor a slider being dragged
    local drawn = (panel.GetRight and panel.GetLeft and panel:GetRight() and panel:GetLeft()) and (panel:GetRight() - panel:GetLeft()) or nil
    local stale = panel.renderedWidth and (math.abs(panel.renderedWidth - panel:GetWidth()) > 0.5 or (drawn and drawn > 1 and math.abs(panel.renderedWidth - drawn) > 0.5))
    if state.dirty or stale or sinceRender >= 2 then sinceRender = 0; renderNow() end
end, "panel:refresh")
