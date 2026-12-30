local TheFrame
local function Direction() return ConfigOptions.translatorDir == "enru" and "enru" or "ruen" end

local ADDON_PATH = "Interface\\AddOns\\ZamestoTV_ChatTranslator\\"
local FLAG_RU    = ADDON_PATH .. "Icons\\russian"
local FLAG_EN    = ADDON_PATH .. "Icons\\british"

-------------------------------------------------------------
-- Localisation
-------------------------------------------------------------
local STRINGS = {
  ru = {
    title       = "Переводчик",
    swap        = "Сменить направление",
    enHint      = "Введите текст на английском…",
    ruLabel     = "Русский",
    enLabel     = "English",
    placeholder = "Введите текст на русском…",
    clear       = "Очистить",
    copy        = "Копировать",
    copied      = "Ctrl+C",
    chars       = "симв.",
    unknown     = "Не переведено",
    noDict      = "Словарь перевода не загружен. Проверьте строки RuEnDict_*.lua и RuEnEngine.lua в .toc файле.",
    copyHint    = "Текст выделен - нажмите Ctrl+C",
  },
  en = {
    title       = "Translator",
    swap        = "Swap direction",
    enHint      = "Type English text here…",
    ruLabel     = "Russian",
    enLabel     = "English",
    placeholder = "Type Russian text here…",
    clear       = "Clear",
    copy        = "Copy",
    copied      = "Ctrl+C",
    chars       = "chars",
    unknown     = "Not translated",
    noDict      = "Translation dictionary not loaded. Check the RuEnDict_*.lua and RuEnEngine.lua lines in the .toc file.",
    copyHint    = "Text selected - press Ctrl+C",
  },
}
-- looked up on every access, so the interface language can change at any time
local L = setmetatable({}, { __index = function(_, key)
    return STRINGS[ZamestoTV_Chat.IsRussian() and "ru" or "en"][key]
end })

-------------------------------------------------------------
-- Look & feel (same palette as the copy window)
-------------------------------------------------------------
local C = {
    bg     = { 0.065, 0.068, 0.085, 0.97 },
    bar    = { 0.100, 0.105, 0.130, 1 },
    inset  = { 0.045, 0.047, 0.060, 1 },
    head   = { 0.085, 0.090, 0.115, 1 },
    border = { 1, 1, 1, 0.10 },
    accent = { 0.30, 0.72, 1.00 },
    green  = { 0.29, 0.87, 0.50 },
    btn    = { 0.20, 0.22, 0.28, 1 },
    btnHot = { 0.27, 0.30, 0.38, 1 },
}

-- Scroll frame templates changed over the years (UIPanelScrollFrameTemplate is a
-- legacy template; ScrollFrameTemplate is its replacement). Try both, then fall
-- back to a bare ScrollFrame so the window never fails to build.
local function MakeScrollFrame(name, parent)
    for _, template in ipairs({ "UIPanelScrollFrameTemplate", "ScrollFrameTemplate" }) do
        local ok, frame = pcall(CreateFrame, "ScrollFrame", name, parent, template)
        if ok and frame then return frame end
    end
    local frame = CreateFrame("ScrollFrame", name, parent)
    frame:EnableMouseWheel(true)
    frame:SetScript("OnMouseWheel", function(self, delta)
        local cur = self:GetVerticalScroll()
        local max = self:GetVerticalScrollRange()
        self:SetVerticalScroll(math.max(0, math.min(max, cur - delta * 30)))
    end)
    return frame
end

local function Fill(frame, layer, c, a)
    local t = frame:CreateTexture(nil, layer or "BACKGROUND")
    t:SetColorTexture(c[1], c[2], c[3], a or c[4] or 1)
    return t
end

local function AddBorder(frame, c)
    local function edge(p1, p2, w, h)
        local t = Fill(frame, "BORDER", c)
        t:SetPoint(p1)
        t:SetPoint(p2)
        if w then t:SetWidth(w) end
        if h then t:SetHeight(h) end
    end
    edge("TOPLEFT", "TOPRIGHT", nil, 1)
    edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, 1)
    edge("TOPLEFT", "BOTTOMLEFT", 1, nil)
    edge("TOPRIGHT", "BOTTOMRIGHT", 1, nil)
end

local function FlatButton(parent, text, width, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width, 24)
    b.bg = Fill(b, "BACKGROUND", C.btn)
    b.bg:SetAllPoints()
    b.label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.label:SetPoint("CENTER")
    b.label:SetText(text)
    b:SetScript("OnEnter", function(self) self.bg:SetColorTexture(unpack(C.btnHot)) end)
    b:SetScript("OnLeave", function(self) self.bg:SetColorTexture(unpack(C.btn)) end)
    b:SetScript("OnMouseDown", function(self) self.label:SetPoint("CENTER", 0, -1) end)
    b:SetScript("OnMouseUp",   function(self) self.label:SetPoint("CENTER", 0, 0) end)
    b:SetScript("OnClick", onClick)
    return b
end

-------------------------------------------------------------
-- One pane: header (flag + name) + scrolling edit box
-------------------------------------------------------------
local paneCounter = 0

local function CreatePane(parent, flagTexture, labelText, readOnly)
    paneCounter = paneCounter + 1
    local pane = CreateFrame("Frame", nil, parent)
    Fill(pane, "BACKGROUND", C.inset):SetAllPoints()
    AddBorder(pane, C.border)

    -- header ------------------------------------------------
    local head = CreateFrame("Frame", nil, pane)
    head:SetPoint("TOPLEFT", 1, -1)
    head:SetPoint("TOPRIGHT", -1, -1)
    head:SetHeight(26)
    Fill(head, "BACKGROUND", C.head):SetAllPoints()

    local flag = head:CreateTexture(nil, "ARTWORK")
    flag:SetSize(28, 14)
    flag:SetPoint("LEFT", 8, 0)
    flag:SetTexture(flagTexture)

    local label = head:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("LEFT", flag, "RIGHT", 8, 0)
    label:SetText(labelText)
    label:SetTextColor(1, 1, 1)
    pane.Flag, pane.Label = flag, label

    pane.Counter = head:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    pane.Counter:SetPoint("RIGHT", -8, 0)

    -- faint flag watermark in the corner of the text area ----------
    local mark = pane:CreateTexture(nil, "BORDER")
    mark:SetSize(112, 56)
    mark:SetPoint("BOTTOMRIGHT", -18, 8)
    mark:SetTexture(flagTexture)
    mark:SetAlpha(0.07)
    pane.Mark = mark

    -- scroll frame -------------------------------------------
    local scrollName = "ZamestoTVTranslatorScroll" .. paneCounter
    local scroll = MakeScrollFrame(scrollName, pane)
    scroll:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 6, -6)
    scroll:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", -22, 6)
    pane.Scroll = scroll

    local sb = scroll.ScrollBar or _G[scrollName .. "ScrollBar"]
    if sb then
        sb:ClearAllPoints()
        sb:SetPoint("TOPRIGHT", pane, "TOPRIGHT", -5, -34)
        sb:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", -5, 6)
        sb:SetWidth(10)

        local up   = sb.ScrollUpButton   or _G[scrollName .. "ScrollBarScrollUpButton"]
        local down = sb.ScrollDownButton or _G[scrollName .. "ScrollBarScrollDownButton"]
        for _, b in ipairs({ up or {}, down or {} }) do
            if b.SetAlpha then b:SetAlpha(0); b:EnableMouse(false) end
        end

        local thumb = sb.GetThumbTexture and sb:GetThumbTexture()
        for _, region in ipairs({ sb:GetRegions() }) do
            if region ~= thumb and region.SetAlpha then region:SetAlpha(0) end
        end
        if thumb then
            thumb:SetColorTexture(0.40, 0.44, 0.52, 0.9)
            thumb:SetSize(6, 40)
        end
    end

    local eb = CreateFrame("EditBox", nil, scroll)
    eb:SetMultiLine(true)
    eb:SetFontObject(ChatFontNormal)
    eb:SetAutoFocus(false)
    eb:SetTextInsets(2, 2, 2, 2)
    eb:SetWidth(300)
    eb:SetMaxLetters(5000)
    eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    scroll:SetScrollChild(eb)
    pane.EditBox = eb

    scroll:SetScript("OnSizeChanged", function(_, w) eb:SetWidth(math.max(50, w)) end)
    scroll:EnableMouse(true)
    scroll:SetScript("OnMouseDown", function() eb:SetFocus() end)

    -- read-only: selecting / copying works, typing and pasting are undone
    if readOnly then
        eb.value = ""
        eb:SetScript("OnTextChanged", function(self, userInput)
            if userInput then self:SetText(self.value or "") end
        end)
        function pane:SetValue(text)
            eb.value = text or ""
            eb:SetText(eb.value)
            eb:ClearFocus()
        end
    end

    return pane
end

-------------------------------------------------------------
-- Translation
-------------------------------------------------------------
local function CountChars(text)
    -- characters, not bytes
    local _, n = (text or ""):gsub("[^\128-\191]", "")
    return n
end

local function DoTranslate(f)
    local src = f.In.EditBox:GetText() or ""
    f.In.Placeholder:SetShown(src == "")
    f.In.Counter:SetText(CountChars(src) .. " " .. L.chars)

    if src == "" then
        f.Out:SetValue("")
        f.Out.Counter:SetText("")
        f.Unknown:SetText("")
        return
    end

    src = ZamestoTV_Chat.CleanSpaces(src)
    local engine = ZamestoTV_RuEn
    local plain, _, unknownCount, unknownWords
    if Direction() == "enru" then
        -- line by line, so line breaks survive the grammar pass
        plain = src:gsub("[^\n]+", function(line) return ZamestoTV_Chat.TranslateEnRu(line) or line end)
    elseif engine and engine.Translate then
        plain, _, unknownCount, unknownWords = engine.Translate(src)
    end

    if not plain then
        f.Out:SetValue(L.noDict)
        f.Out.Counter:SetText("")
        f.Unknown:SetText("")
        return
    end

    f.Out:SetValue(plain)
    f.Out.Counter:SetText(CountChars(plain) .. " " .. L.chars)

    if unknownCount and unknownCount > 0 then
        local seen, list = {}, {}
        for _, w in ipairs(unknownWords or {}) do
            local key = w:lower()
            if not seen[key] then
                seen[key] = true
                list[#list + 1] = w
                if #list >= 8 then break end
            end
        end
        local more = (unknownCount > #list) and " …" or ""
        f.Unknown:SetText("|cFFFFA860" .. L.unknown .. " (" .. unknownCount .. "):|r " ..
                          "|cFFB8BCC4" .. table.concat(list, ", ") .. more .. "|r")
    else
        f.Unknown:SetText("")
    end
end

local function Schedule(f)
    f.dirty = true
    f.delay = 0.15
end

local function ApplyDirection(f)
    local enru = Direction() == "enru"
    local function set(pane, english)
        local flag = english and FLAG_EN or FLAG_RU
        pane.Flag:SetTexture(flag)
        pane.Mark:SetTexture(flag)
        pane.Label:SetText(english and L.enLabel or L.ruLabel)
    end
    set(f.In, enru)
    set(f.Out, not enru)
    f.In.Placeholder:SetText(enru and L.enHint or L.placeholder)
    f.Title:SetText(L.title .. (enru and " EN - RU" or " RU - EN"))
end

-------------------------------------------------------------
-- Window
-------------------------------------------------------------
local function CreateWindow()
    local f = CreateFrame("Frame", "ZamestoTVTranslatorFrame", UIParent)
    f:SetSize(780, 380)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:SetClampedToScreen(true)
    if f.SetResizable then f:SetResizable(true) end
    if f.SetResizeBounds then
        f:SetResizeBounds(520, 260)
    elseif f.SetMinResize then
        f:SetMinResize(520, 260)
    end
    f:Hide()

    Fill(f, "BACKGROUND", C.bg):SetAllPoints()
    AddBorder(f, C.border)

    -- title bar ---------------------------------------------
    local bar = CreateFrame("Frame", nil, f)
    bar:SetPoint("TOPLEFT", 1, -1)
    bar:SetPoint("TOPRIGHT", -1, -1)
    bar:SetHeight(32)
    bar:EnableMouse(true)
    bar:RegisterForDrag("LeftButton")
    bar:SetScript("OnDragStart", function() f:StartMoving() end)
    bar:SetScript("OnDragStop",  function() f:StopMovingOrSizing() end)
    Fill(bar, "BACKGROUND", C.bar):SetAllPoints()

    local accent = Fill(bar, "ARTWORK", C.accent)
    accent:SetPoint("BOTTOMLEFT")
    accent:SetPoint("BOTTOMRIGHT")
    accent:SetHeight(2)

    local fl1 = bar:CreateTexture(nil, "ARTWORK")
    fl1:SetSize(24, 12)
    fl1:SetPoint("LEFT", 10, 0)
    fl1:SetTexture(FLAG_RU)    -- title bar keeps both flags

    local title = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("LEFT", fl1, "RIGHT", 8, 0)
    title:SetText(L.title)
    f.Title = title
    title:SetTextColor(1, 1, 1)

    local fl2 = bar:CreateTexture(nil, "ARTWORK")
    fl2:SetSize(24, 12)
    fl2:SetPoint("LEFT", title, "RIGHT", 8, 0)
    fl2:SetTexture(FLAG_EN)

    local close = CreateFrame("Button", nil, bar)
    close:SetSize(32, 31)
    close:SetPoint("TOPRIGHT", 0, 0)
    close.bg = Fill(close, "BACKGROUND", { 0.85, 0.20, 0.20, 0 })
    close.bg:SetAllPoints()
    close.x = close:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    close.x:SetPoint("CENTER", 0, 1)
    close.x:SetText("×")
    close.x:SetTextColor(0.8, 0.82, 0.86)
    close:SetScript("OnEnter", function(self) self.bg:SetColorTexture(0.85, 0.20, 0.20, 0.9); self.x:SetTextColor(1, 1, 1) end)
    close:SetScript("OnLeave", function(self) self.bg:SetColorTexture(0.85, 0.20, 0.20, 0);   self.x:SetTextColor(0.8, 0.82, 0.86) end)
    close:SetScript("OnClick", function() f:Hide() end)

    -- panes --------------------------------------------------
    local left = CreatePane(f, FLAG_RU, L.ruLabel, false)
    left:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -42)
    left:SetPoint("BOTTOMRIGHT", f, "BOTTOM", -5, 46)
    f.In = left

    local right = CreatePane(f, FLAG_EN, L.enLabel, true)
    right:SetPoint("TOPLEFT", f, "TOP", 5, -42)
    right:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -10, 46)
    f.Out = right

    -- placeholder for the empty input
    left.Placeholder = left:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    left.Placeholder:SetPoint("TOPLEFT", left.Scroll, "TOPLEFT", 4, -4)
    left.Placeholder:SetText(L.placeholder)

    left.EditBox:SetScript("OnTextChanged", function() Schedule(f) end)

    -- footer: left ------------------------------------------
    local clearBtn = FlatButton(f, L.clear, 110, function()
        left.EditBox:SetText("")
        left.EditBox:SetFocus()
        DoTranslate(f)
    end)
    clearBtn:SetPoint("BOTTOMLEFT", 10, 11)

    local swapBtn = FlatButton(bar, L.swap, 160, function()
        ConfigOptions.translatorDir = Direction() == "ruen" and "enru" or "ruen"
        local previous = right.EditBox:GetText()
        ApplyDirection(f)
        left.EditBox:SetText(previous)
        DoTranslate(f)
    end)
    swapBtn:SetPoint("RIGHT", close, "LEFT", -8, 0)

    -- footer: right -----------------------------------------
    local copyBtn
    copyBtn = FlatButton(f, L.copy, 130, function()
        local eb = right.EditBox
        if (eb:GetText() or "") == "" then return end
        eb:SetFocus()
        eb:HighlightText()
        copyBtn.label:SetText(L.copied)
        copyBtn.label:SetTextColor(C.green[1], C.green[2], C.green[3])
        C_Timer.After(2.5, function()
            copyBtn.label:SetText(L.copy)
            copyBtn.label:SetTextColor(1, 1, 1)
        end)
    end)
    copyBtn:SetPoint("BOTTOMRIGHT", -30, 11)
    f.CopyButton = copyBtn

    copyBtn:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(L.copyHint, 1, 1, 1)
        GameTooltip:Show()
    end)
    copyBtn:HookScript("OnLeave", function() GameTooltip:Hide() end)

    -- unknown words (between the two buttons) ----------------
    f.Unknown = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.Unknown:SetPoint("LEFT", clearBtn, "RIGHT", 14, 0)
    f.Unknown:SetPoint("RIGHT", copyBtn, "LEFT", -14, 0)
    f.Unknown:SetJustifyH("LEFT")
    f.Unknown:SetWordWrap(false)

    -- resize grip -------------------------------------------
    local grip = CreateFrame("Button", nil, f)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -2, 2)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    grip:SetScript("OnMouseDown", function() f:StartSizing("BOTTOMRIGHT") end)
    grip:SetScript("OnMouseUp",   function() f:StopMovingOrSizing() end)

    -- debounce: translate shortly after the last keystroke
    f.dirty, f.delay = false, 0
    f:SetScript("OnUpdate", function(self, elapsed)
        if self.dirty then
            self.delay = self.delay - elapsed
            if self.delay <= 0 then
                self.dirty = false
                DoTranslate(self)
            end
        end
    end)

    f:SetScript("OnShow", function(self)
        DoTranslate(self)
        C_Timer.After(0.05, function()
            if self:IsShown() then self.In.EditBox:SetFocus() end
        end)
    end)

    ZamestoTV_Chat.OnLanguageChanged(function()
        clearBtn.label:SetText(L.clear)
        swapBtn.label:SetText(L.swap)
        copyBtn.label:SetText(L.copy)
        ApplyDirection(f)
        DoTranslate(f)
    end)

    ApplyDirection(f)
    tinsert(UISpecialFrames, "ZamestoTVTranslatorFrame")
    return f
end

-------------------------------------------------------------
-- Public entry points
-------------------------------------------------------------
function ZamestoTV_ToggleTranslator()
    if not TheFrame then TheFrame = CreateWindow() end
    if TheFrame:IsShown() then
        TheFrame:Hide()
    else
        TheFrame:Show()
    end
end

function ZamestoTV_OpenTranslator(text, dir)
    if not TheFrame then TheFrame = CreateWindow() end
    if type(text) == "string" and text ~= "" then
        ConfigOptions.translatorDir = dir or (text:find("[\208\209]") and "ruen" or "enru")
        ApplyDirection(TheFrame)
        TheFrame.In.EditBox:SetText(text)
    end
    TheFrame:Show()
    DoTranslate(TheFrame)
end

SLASH_ZAMESTOTVTRANS1 = "/ztrans"
SLASH_ZAMESTOTVTRANS2 = "/rutr"
SlashCmdList["ZAMESTOTVTRANS"] = function(msg)
    msg = (msg or ""):match("^%s*(.-)%s*$")
    if msg ~= "" then
        ZamestoTV_OpenTranslator(msg)
    else
        ZamestoTV_ToggleTranslator()
    end
end
