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
    mode = "raw",       -- "raw" or "percent"
    per = 1,            -- show rate per N seconds (1 = per sec, 2 = per tick, 5 = per 5)
    window = 10,        -- seconds of history to average over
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

------------------------------------------------------------------------
-- Rate tracking
------------------------------------------------------------------------
local function NewTracker()
    return { last = nil, gains = {}, start = GetTime() }
end

local trackers = { hp = NewTracker(), mp = NewTracker() }

-- WoW Forever can hand addons "secret" values that error on math/compare.
local function IsSecret(v)
    return issecretvalue and issecretvalue(v)
end

local function PlayerMana()
    if UnitPower then return UnitPower("player", 0), UnitPowerMax("player", 0) end
    return UnitMana("player"), UnitManaMax("player")
end

local function HasMana()
    local t = UnitPowerType("player")
    if t == 0 then return true end
    -- druid in a form: modern client can still read mana
    if UnitPower then
        local _, max = PlayerMana()
        if IsSecret(max) then return false end
        return max and max > 0
    end
    return false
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
    local span = now - tr.start
    if span > db.window then span = db.window end
    if span < 2 then span = 2 end -- regen ticks every 2s
    return sum / span
end

------------------------------------------------------------------------
-- Display
------------------------------------------------------------------------
local function Fmt(rate, max, cur)
    if cur >= max then return "|cff888888full|r" end
    local v = rate * db.per
    local suffix = (db.per == 1) and "/s" or ("/" .. db.per .. "s")
    if db.mode == "percent" then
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

local function Update()
    local now = GetTime()
    local hp, hpMax = UnitHealth("player"), UnitHealthMax("player")
    if IsSecret(hp) or IsSecret(hpMax) then
        hpRow.text:SetText("|cff888888?|r")
    elseif hpMax and hpMax > 0 then
        local r = Sample(trackers.hp, hp, hpMax, now)
        hpRow.text:SetText(Fmt(r, hpMax, hp))
    end
    if HasMana() then
        local mp, mpMax = PlayerMana()
        if IsSecret(mp) or IsSecret(mpMax) then
            mpRow.text:SetText("|cff888888?|r")
        elseif mpMax and mpMax > 0 then
            local r = Sample(trackers.mp, mp, mpMax, now)
            mpRow.text:SetText(Fmt(r, mpMax, mp))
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
    Print("  /regen raw | percent  - show raw points or % of max")
    Print("  /regen per <1|2|5>    - rate per second, per 2s tick or per 5s")
    Print("  /regen scale <0.3-4>  - overall size (or shift+scroll)")
    Print("  /regen icon <8-64>    - icon size")
    Print("  /regen window <2-60>  - seconds to average over")
    Print("  /regen hp | mp        - toggle health / mana row")
    Print("  /regen bg             - toggle background")
    Print("  /regen show | hide    - show / hide the display")
    Print("  /regen reset          - reset position and settings")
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
    elseif cmd == "bg" then
        db.showBg = not db.showBg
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
loader:SetScript("OnEvent", function(self, e, a1)
    e = e or event
    a1 = a1 or arg1
    if e == "ADDON_LOADED" and a1 == ADDON then
        if type(RegenShowDB) ~= "table" then RegenShowDB = {} end
        db = RegenShowDB
        for k, v in pairs(defaults) do
            if db[k] == nil then db[k] = v end
        end
        CreateDisplay()
        SLASH_REGENSHOW1 = "/regen"
        SLASH_REGENSHOW2 = "/regenshow"
        SlashCmdList["REGENSHOW"] = Slash
    elseif frame then
        if e == "PLAYER_ENTERING_WORLD" then
            trackers.hp = NewTracker()
            trackers.mp = NewTracker()
        end
        Layout()
    end
end)
