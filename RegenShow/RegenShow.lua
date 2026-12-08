-- RegenShow: displays your current health / mana regeneration rate.
-- Written to run on both the original 1.12 client (Lua 5.0) and the
-- modern Classic Era client, so it avoids the '#', '%' and '...' operators
-- and reads the 1.12 globals (this, event, arg1) as a fallback.

local ADDON = "RegenShow"
local HP_ICON = "Interface\\Icons\\Spell_Nature_Rejuvenation"
local MP_ICON = "Interface\\Icons\\Spell_Nature_ManaRegenTotem"
local FONT = "Fonts\\FRIZQT__.TTF"
local POLL = 0.1 -- seconds between samples

local defaults = {
    mode = "percent",   -- "percent" (of max) or "raw" points
    per = 1,            -- show rate per N seconds (1 = per sec, 2 = per tick, 5 = per 5)
    window = 6,         -- seconds of history to average over (3 regen ticks)
    boost = true,       -- turn the text gold when regen is well above normal
    scale = 1.0,
    iconSize = 18,
    locked = false,
    showHP = true,
    showMP = true,
    showBg = true,
    point = "CENTER", relPoint = "CENTER", x = 0, y = -150,
}

local db
local frame, hpRow, mpRow
local lastCast -- GetTime() of the player's last successful spell cast

------------------------------------------------------------------------
-- Rate tracking
------------------------------------------------------------------------
local function NewTracker()
    -- base: slow running average of the rate, to spot procs like Spirit Tap
    return { last = nil, gains = {}, start = GetTime(), base = nil, baseT = nil }
end

local trackers = { hp = NewTracker(), mp = NewTracker() }

-- WoW Forever can hand addons "secret" values that error on math/compare.
local function IsSecret(v)
    return issecretvalue and issecretvalue(v)
end

local function Num(v)
    -- usable number: present, numeric and not secret
    return type(v) == "number" and not IsSecret(v)
end

-- Percent APIs (Forever/modern) stay readable when raw values are secret.
local function Fraction(fn, a, b)
    if not fn then return nil end
    local curve = CurveConstants and CurveConstants.ScaleTo100
    local ok, v
    if curve then
        if b ~= nil then ok, v = pcall(fn, "player", a, b, curve)
        else ok, v = pcall(fn, "player", a, curve) end
        if ok and Num(v) then return v / 100 end
    end
    if b ~= nil then ok, v = pcall(fn, "player", a) else ok, v = pcall(fn, "player") end
    if ok and Num(v) then
        if v > 1.0001 then v = v / 100 end
        return v
    end
    return nil
end

-- Last resort for secret values: a status bar accepts them, and the width of
-- its fill shows the fraction. Off-screen and invisible.
local BAR_W = 10000
local bars = {}
local function BarFraction(key, cur, max)
    if cur == nil or max == nil then return nil end
    local bar = bars[key]
    if not bar then
        bar = CreateFrame("StatusBar", nil, UIParent)
        bar:SetWidth(BAR_W)
        bar:SetHeight(1)
        bar:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", 0, -50)
        bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
        bar:SetAlpha(0)
        bars[key] = bar
    end
    if not pcall(bar.SetMinMaxValues, bar, 0, max) then return nil end
    if not pcall(bar.SetValue, bar, cur) then return nil end
    local tex = bar:GetStatusBarTexture()
    if not tex then return nil end
    local ok, w = pcall(tex.GetWidth, tex)
    if ok and Num(w) and w > 0 then
        if w > BAR_W then w = BAR_W end
        return w / BAR_W
    end
    return nil
end

-- Returns cur, max, percentOnly. cur/max are always safe to do math on.
-- percentOnly means max is unknown and the values are in percent (0-100).
local function Read(cur, max, frac)
    if Num(cur) and Num(max) then return cur, max, false end
    if frac then
        if Num(max) and max > 0 then return frac * max, max, false end
        return frac * 100, 100, true
    end
    return nil
end

local function ReadHealth()
    local cur, max = UnitHealth("player"), UnitHealthMax("player")
    if Num(cur) and Num(max) then return cur, max, false end
    return Read(cur, max, Fraction(UnitHealthPercent, false) or BarFraction("hp", cur, max))
end

local function ReadMana()
    local cur, max
    if UnitPower then cur, max = UnitPower("player", 0), UnitPowerMax("player", 0)
    else cur, max = UnitMana("player"), UnitManaMax("player") end
    if Num(cur) and Num(max) then return cur, max, false end
    return Read(cur, max, Fraction(UnitPowerPercent, 0, false) or BarFraction("mp", cur, max))
end

local knownMana -- last definite answer, kept while combat hides it
local function HasMana()
    local ok, t = pcall(UnitPowerType, "player")
    if ok and Num(t) then
        if t == 0 then knownMana = true; return true end
        -- druid in a form: modern client can still read mana
        if UnitPower then
            local _, max = ReadMana()
            if max ~= nil then knownMana = max > 0; return knownMana end
        else
            knownMana = false; return false
        end
    end
    return knownMana or false
end

local function Sample(tr, cur, max, now)
    if tr.last and cur > tr.last then
        table.insert(tr.gains, { t = now, v = cur - tr.last })
    end
    tr.last = cur
    if cur >= max then
        -- full: nothing to regen, start the clock fresh for next time
        tr.gains = {}
        tr.start = now
    end
    -- drop old samples
    local cutoff = now - db.window
    local keep, sum = {}, 0
    for _, g in ipairs(tr.gains) do
        if g.t >= cutoff then
            table.insert(keep, g)
            sum = sum + g.v
        end
    end
    tr.gains = keep
    local n = 0
    for _ in ipairs(keep) do n = n + 1 end

    -- Measure between gains rather than over a fixed window, so the number
    -- does not wobble depending on whether 2 or 3 ticks fit in the window.
    local rate
    if n >= 2 then
        local first, lastT = keep[1].t, keep[n].t
        local interval = (lastT - first) / (n - 1)
        if interval < 1 then interval = 1 end
        rate = (sum - keep[1].v) / (n - 1) / interval
        -- regen stopped (e.g. five-second rule): fade out instead of freezing
        local quiet = now - lastT
        if quiet > interval * 1.5 then rate = rate * interval / quiet end
    elseif n == 1 then
        local quiet = now - keep[1].t
        if quiet < 2 then quiet = 2 end -- regen ticks every 2s
        rate = keep[1].v / quiet
    else
        rate = 0
    end

    -- update the slow baseline (about a 60s memory) while actually regenerating
    if rate > 0 and now - tr.start >= db.window then
        if not tr.base then
            tr.base = rate
        else
            local k = (now - (tr.baseT or now)) / 60
            if k > 1 then k = 1 end
            tr.base = tr.base + (rate - tr.base) * k
        end
    end
    tr.baseT = now
    return rate
end

local function Boosted(tr, rate)
    return db.boost and tr.base and tr.base > 0 and rate > tr.base * 1.35
end

------------------------------------------------------------------------
-- Display
------------------------------------------------------------------------
local function Fmt(rate, max, cur, percentOnly)
    if cur >= max then return "|cff888888full|r" end
    local v = rate * db.per
    local suffix = (db.per == 1) and "/s" or ("/" .. db.per .. "s")
    if db.mode == "percent" or percentOnly then
        local p = 0
        if max > 0 then p = v / max * 100 end
        return string.format("+%.2f%%%s", p, suffix)
    end
    if v >= 100 then
        return string.format("+%d%s", math.floor(v + 0.5), suffix)
    end
    return string.format("+%.1f%s", v, suffix)
end

local function MakeRow(parent, icon, r, g, b)
    local row = CreateFrame("Frame", nil, parent)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetTexture(icon)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.icon:SetPoint("LEFT", row, "LEFT", 0, 0)
    row.text = row:CreateFontString(nil, "OVERLAY")
    row.text:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
    row.text:SetTextColor(r, g, b)
    return row
end

local function Layout()
    if not frame then return end
    local s = db.iconSize
    local rows = {}
    if db.showHP then table.insert(rows, hpRow) else hpRow:Hide() end
    if db.showMP and HasMana() then table.insert(rows, mpRow) else mpRow:Hide() end

    local width = s + 4 + s * 5
    local y = -4
    for _, row in ipairs(rows) do
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", frame, "TOPLEFT", 4, y)
        row:SetWidth(width)
        row:SetHeight(s)
        row.icon:SetWidth(s)
        row.icon:SetHeight(s)
        row.text:SetFont(FONT, math.floor(s * 0.7 + 0.5), "OUTLINE")
        row:Show()
        y = y - s - 2
    end
    frame:SetWidth(width + 8)
    local h = -y + 2
    if h < s + 8 then h = s + 8 end
    frame:SetHeight(h)
    frame:SetScale(db.scale)

    if frame.SetBackdrop then
        if db.showBg then
            frame:SetBackdrop({
                bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
                edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                tile = true, tileSize = 16, edgeSize = 10,
                insets = { left = 2, right = 2, top = 2, bottom = 2 },
            })
            frame:SetBackdropColor(0, 0, 0, 0.6)
            frame:SetBackdropBorderColor(0.6, 0.6, 0.6, db.locked and 0.4 or 1)
        else
            frame:SetBackdrop(nil)
        end
    end
end

local function UpdateRow(row, tr, cur, max, percentOnly, now)
    if cur and max and max > 0 then
        local r = Sample(tr, cur, max, now)
        local txt = Fmt(r, max, cur, percentOnly)
        if cur < max and Boosted(tr, r) then txt = "|cffffd100" .. txt .. "|r" end
        row.text:SetText(txt)
        return true
    end
    return false
end

-- Last readable values, for when combat hides them.
local cache = {}

local function InCombat()
    if InCombatLockdown and InCombatLockdown() then return true end
    local ok, v = pcall(UnitAffectingCombat, "player")
    return ok and v == true
end

local function Suffix()
    return (db.per == 1) and "/s" or ("/" .. db.per .. "s")
end

local function ManaFromStat(now)
    local ok, base, casting = false, nil, nil
    if GetManaRegen then ok, base, casting = pcall(GetManaRegen) end
    local live = ok and Num(base)
    if live then
        cache.base = base
        if Num(casting) then cache.casting = casting end
    end
    local mpMax = UnitPowerMax and UnitPowerMax("player", 0)
    if Num(mpMax) and mpMax > 0 then cache.mpMax = mpMax end

    if not live then
        -- raw mode can still show the live (hidden) number: the client
        -- formats secret values itself, the addon just can't do math on them
        if db.mode == "raw" and ok and base ~= nil and mpRow.text.SetFormattedText and db.per == 1 then
            if pcall(mpRow.text.SetFormattedText, mpRow.text, "+%.1f/s", base) then return true end
        end
        if not cache.base then return false end
        base, casting = cache.base, cache.casting
    end

    local rate = base
    -- five-second rule: after a cast only the casting regen applies
    if lastCast and now - lastCast < 5 and casting then rate = casting end
    local v = rate * db.per
    local txt
    if cache.mpMax and db.mode == "percent" then
        txt = string.format("+%.2f%%%s", v / cache.mpMax * 100, Suffix())
    else
        txt = string.format("+%.1f%s", v, Suffix())
    end
    if live then
        -- baseline for the gold highlight
        local tr = trackers.mp
        if rate > 0 then
            if not tr.base then tr.base = rate
            else
                local k = (now - (tr.baseT or now)) / 60
                if k > 1 then k = 1 end
                tr.base = tr.base + (rate - tr.base) * k
            end
        end
        tr.baseT = now
        if Boosted(tr, rate) then txt = "|cffffd100" .. txt .. "|r" end
    else
        -- last value seen out of combat, greyed with a *
        txt = "|cffaaaaaa" .. txt .. "*|r"
    end
    mpRow.text:SetText(txt)
    return true
end

local function Update()
    local now = GetTime()
    -- keep the mana regen stat fresh while it is readable
    if GetManaRegen then
        local ok, base, casting = pcall(GetManaRegen)
        if ok and Num(base) then
            cache.base = base
            if Num(casting) then cache.casting = casting end
        end
    end
    local mpMax = UnitPowerMax and UnitPowerMax("player", 0)
    if Num(mpMax) and mpMax > 0 then cache.mpMax = mpMax end
    local cur, max, po = ReadHealth()
    if not UpdateRow(hpRow, trackers.hp, cur, max, po, now) then
        if InCombat() then
            -- health does not regenerate in combat anyway
            hpRow.text:SetText("|cff888888combat|r")
        else
            hpRow.text:SetText("|cff888888?|r")
        end
    end
    if HasMana() then
        cur, max, po = ReadMana()
        if not UpdateRow(mpRow, trackers.mp, cur, max, po, now) then
            if not ManaFromStat(now) then
                mpRow.text:SetText("|cff888888?|r")
            end
        end
    end
end

local function SavePosition()
    local point, _, relPoint, x, y = frame:GetPoint()
    db.point, db.relPoint, db.x, db.y = point, relPoint, x, y
end

local function ApplyPosition()
    frame:ClearAllPoints()
    frame:SetPoint(db.point, UIParent, db.relPoint, db.x, db.y)
end

local function SetScaleClamped(v)
    if v < 0.3 then v = 0.3 end
    if v > 4 then v = 4 end
    db.scale = math.floor(v * 100 + 0.5) / 100
    Layout()
end

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99RegenShow|r: " .. msg)
end

local function CreateDisplay()
    local template = nil
    if BackdropTemplateMixin then template = "BackdropTemplate" end
    frame = CreateFrame("Frame", "RegenShowFrame", UIParent, template)
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:EnableMouseWheel(true)
    frame:RegisterForDrag("LeftButton")

    hpRow = MakeRow(frame, HP_ICON, 0.3, 1.0, 0.3)
    mpRow = MakeRow(frame, MP_ICON, 0.4, 0.7, 1.0)

    frame:SetScript("OnDragStart", function(self)
        self = self or this
        if not db.locked then self:StartMoving() end
    end)
    frame:SetScript("OnDragStop", function(self)
        self = self or this
        self:StopMovingOrSizing()
        SavePosition()
    end)
    frame:SetScript("OnMouseUp", function(self, button)
        button = button or arg1
        if button == "RightButton" then
            if db.mode == "raw" then db.mode = "percent" else db.mode = "raw" end
            Update()
        end
    end)
    frame:SetScript("OnMouseWheel", function(self, delta)
        delta = delta or arg1
        if db.locked or not IsShiftKeyDown() then return end
        SetScaleClamped(db.scale + delta * 0.05)
    end)
    frame:SetScript("OnEnter", function(self)
        self = self or this
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("RegenShow")
        GameTooltip:AddLine("Averaged over the last " .. db.window .. "s", 1, 1, 1)
        if not db.locked then
            GameTooltip:AddLine("Left-drag: move", 0.8, 0.8, 0.8)
            GameTooltip:AddLine("Shift+scroll: resize", 0.8, 0.8, 0.8)
        end
        GameTooltip:AddLine("Right-click: raw / percent", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("/regen for options", 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    frame:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local acc = 0
    frame:SetScript("OnUpdate", function(self, elapsed)
        elapsed = elapsed or arg1 or 0
        acc = acc + elapsed
        if acc < POLL then return end
        acc = 0
        Update()
    end)

    ApplyPosition()
    Layout()
end

------------------------------------------------------------------------
-- Slash commands
------------------------------------------------------------------------
local function Help()
    Print("commands:")
    Print("  /regen lock | unlock  - lock / unlock the frame")
    Print("  /regen percent | raw  - show % of max (default) or raw points")
    Print("  /regen per <1|2|5>    - rate per second, per 2s tick or per 5s")
    Print("  /regen scale <0.3-4>  - overall size (or shift+scroll)")
    Print("  /regen icon <8-64>    - icon size")
    Print("  /regen window <2-60>  - seconds to average over")
    Print("  /regen hp | mp        - toggle health / mana row")
    Print("  /regen bg             - toggle background")
    Print("  /regen boost          - toggle gold text when regen is boosted")
    Print("  /regen show | hide    - show / hide the display")
    Print("  /regen reset          - reset position and settings")
    Print("  /regen debug          - print what the game lets the addon read")
end

local function Slash(msg)
    msg = string.lower(msg or "")
    local _, _, cmd, rest = string.find(msg, "^%s*(%S*)%s*(.-)%s*$")
    local num = tonumber(rest)

    if cmd == "lock" then
        db.locked = true; Print("locked")
    elseif cmd == "unlock" then
        db.locked = false; Print("unlocked - drag to move, shift+scroll to resize")
    elseif cmd == "raw" or cmd == "percent" then
        db.mode = cmd; Print("mode: " .. cmd)
    elseif cmd == "per" and num and num >= 1 and num <= 60 then
        db.per = math.floor(num); Print("showing rate per " .. db.per .. "s")
    elseif cmd == "scale" and num then
        SetScaleClamped(num); Print("scale: " .. db.scale)
    elseif cmd == "icon" and num and num >= 8 and num <= 64 then
        db.iconSize = math.floor(num); Print("icon size: " .. db.iconSize)
    elseif cmd == "window" and num and num >= 2 and num <= 60 then
        db.window = num; Print("averaging over " .. num .. "s")
    elseif cmd == "hp" then
        db.showHP = not db.showHP; Print("health row " .. (db.showHP and "on" or "off"))
    elseif cmd == "mp" then
        db.showMP = not db.showMP; Print("mana row " .. (db.showMP and "on" or "off"))
    elseif cmd == "boost" then
        db.boost = not db.boost; Print("gold highlight on high regen " .. (db.boost and "on" or "off"))
    elseif cmd == "bg" then
        db.showBg = not db.showBg
    elseif cmd == "debug" then
        local function desc(ok, v)
            if not ok then return "error: " .. tostring(v) end
            if IsSecret(v) then return "secret" end
            return tostring(v)
        end
        local function show(label, fn, a, b, c, d)
            if not fn then Print(label .. ": missing"); return end
            Print(label .. ": " .. desc(pcall(fn, a, b, c, d)))
        end
        local curve = CurveConstants and CurveConstants.ScaleTo100
        Print("version " .. tostring(GetAddOnMetadata and GetAddOnMetadata(ADDON, "Version")
            or (C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON, "Version"))))
        show("UnitHealth", UnitHealth, "player")
        show("UnitHealthMax", UnitHealthMax, "player")
        show("UnitHealthPercent()", UnitHealthPercent, "player")
        show("UnitHealthPercent(false,curve)", UnitHealthPercent, "player", false, curve)
        show("UnitPower", UnitPower, "player", 0)
        show("UnitPowerMax", UnitPowerMax, "player", 0)
        show("UnitPowerPercent()", UnitPowerPercent, "player", 0)
        show("UnitPowerPercent(false,curve)", UnitPowerPercent, "player", 0, false, curve)
        show("UnitPowerType", UnitPowerType, "player")
        show("GetManaRegen", GetManaRegen)
        show("UnitStat spirit", UnitStat, "player", 5)
        Print("in combat: " .. tostring(InCombat()))
        Print("CurveConstants.ScaleTo100: " .. tostring(curve))
        Print("bar hp: " .. tostring(BarFraction("hp", UnitHealth("player"), UnitHealthMax("player"))))
        Print("bar mp: " .. tostring(BarFraction("mp", UnitPower and UnitPower("player", 0), UnitPowerMax and UnitPowerMax("player", 0))))
        return
    elseif cmd == "show" then
        frame:Show()
    elseif cmd == "hide" then
        frame:Hide(); Print("hidden - /regen show to bring it back")
    elseif cmd == "reset" then
        for k, v in pairs(defaults) do db[k] = v end
        ApplyPosition(); Print("reset")
    else
        Help()
        return
    end
    Layout()
    Update()
end

------------------------------------------------------------------------
-- Startup
------------------------------------------------------------------------
local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:RegisterEvent("PLAYER_ENTERING_WORLD")
loader:RegisterEvent("UNIT_DISPLAYPOWER")
loader:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
if loader.RegisterUnitEvent then
    loader:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
else
    loader:RegisterEvent("SPELLCAST_STOP") -- 1.12 name
end
loader:SetScript("OnEvent", function(self, e, a1)
    e = e or event
    a1 = a1 or arg1
    if e == "ADDON_LOADED" and a1 == ADDON then
        if type(RegenShowDB) ~= "table" then RegenShowDB = {} end
        db = RegenShowDB
        for k, v in pairs(defaults) do
            if db[k] == nil then db[k] = v end
        end
        -- 1.3.0: percent of max became the default; switch existing installs once
        if not db.window6 then
            if db.window == 10 then db.window = 6 end
            db.window6 = true
        end
        if not db.percentDefault then
            db.mode = "percent"
            db.percentDefault = true
        end
        CreateDisplay()
        SLASH_REGENSHOW1 = "/regen"
        SLASH_REGENSHOW2 = "/regenshow"
        SlashCmdList["REGENSHOW"] = Slash
    elseif e == "UNIT_SPELLCAST_SUCCEEDED" or e == "SPELLCAST_STOP" then
        lastCast = GetTime()
    elseif frame then
        if e == "PLAYER_ENTERING_WORLD" then
            trackers.hp = NewTracker()
            trackers.mp = NewTracker()
        end
        Layout()
    end
end)
