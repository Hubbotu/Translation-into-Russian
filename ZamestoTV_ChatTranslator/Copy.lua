local upper = string.upper
local TheFrame

local Clear, NoReset, Show = 1, 2, 3

local ADDON_PATH = "Interface\\AddOns\\ZamestoTV_ChatTranslator\\"
local ICON_ANCHOR = { "TOPRIGHT", -4, -4 } -- change here to move the icon

-- Midnight (12.0+): chat payloads may be "secret" values; never touch those.
local issecret = issecretvalue or function() return false end

-------------------------------------------------------------
-- Localisation (ruRU / everything else)
-------------------------------------------------------------
local STRINGS = {
  ru = {
    title     = "Копирование чата",
    lines     = "строк",
    hint      = "Ctrl+C - копировать",
    selectAll = "Выделить всё",
    refresh   = "Обновить",
    clear     = "Очистить",
    plain     = "Без разметки",
    tipTitle  = "Копировать чат",
    tipLeft   = "ЛКМ - открыть окно",
    tipRight  = "ПКМ - добавить в окно",
    hidden    = "скрыто Blizzard",
    trTitle   = "Переводчик RU / EN",
    trTip     = "Перевод с русского на английский и обратно",
  },
  en = {
    title     = "Copy chat",
    lines     = "lines",
    hint      = "Ctrl+C to copy",
    selectAll = "Select all",
    refresh   = "Refresh",
    clear     = "Clear",
    plain     = "Plain text",
    tipTitle  = "Copy chat",
    tipLeft   = "Left click: open window",
    tipRight  = "Right click: add to window",
    hidden    = "hidden by Blizzard",
    trTitle   = "Translator RU / EN",
    trTip     = "Translate Russian to English and back",
  },
}
-- looked up on every access, so the interface language can change at any time
local L = setmetatable({}, { __index = function(_, key)
    return STRINGS[ZamestoTV_Chat.IsRussian() and "ru" or "en"][key]
end })

-------------------------------------------------------------
-- Options (stored in the addon's existing ConfigOptions SavedVariable)
-------------------------------------------------------------
local function PlainEnabled()
    ConfigOptions = ConfigOptions or {}
    return ConfigOptions.copyPlain ~= false -- default: on
end

local function SetPlain(v)
    ConfigOptions = ConfigOptions or {}
    ConfigOptions.copyPlain = v and true or false
end

-------------------------------------------------------------
-- Colours / small helpers
-------------------------------------------------------------
local C = {
    bg     = { 0.065, 0.068, 0.085, 0.97 },
    bar    = { 0.100, 0.105, 0.130, 1 },
    inset  = { 0.045, 0.047, 0.060, 1 },
    border = { 1, 1, 1, 0.10 },
    accent = { 0.30, 0.72, 1.00 },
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
-- Collecting chat text
-------------------------------------------------------------
local function StripFormatting(s)
    s = s:gsub("|H.-|h(.-)|h", "%1")          -- links -> their visible text
    s = s:gsub("|c%x%x%x%x%x%x%x%x", "")      -- colour start
    s = s:gsub("|cn[%w_%.%-]+:", "")          -- named colour start (modern clients)
    s = s:gsub("|r", "")                      -- colour end
    s = s:gsub("|T.-|t", "")                  -- inline textures
    s = s:gsub("|A.-|a", "")                  -- atlas icons
    s = s:gsub("|K.-|k", "")                  -- protected names
    s = ZamestoTV_Chat.CleanSpaces(s)
    s = s:gsub("|n", "\n")                   -- translation on its own line
    s = s:gsub("||", "|")
    return s
end

local hiddenLines = 0   -- chat lines that were secret values (Midnight 12.x)

local function CollectText(chatFrame)
    chatFrame = chatFrame or SELECTED_CHAT_FRAME or ChatFrame1
    local plain = PlainEnabled()
    local lines = {}
    hiddenLines = 0

    local function add(msg)
        if issecret(msg) then hiddenLines = hiddenLines + 1 return end
        if type(msg) ~= "string" then return end
        if plain then msg = StripFormatting(msg) end
        lines[#lines + 1] = msg
    end

    local n = chatFrame.GetNumMessages and chatFrame:GetNumMessages() or 0
    if n > 0 and chatFrame.GetMessageInfo then
        -- full chat history of that window, oldest first
        for i = 1, n do
            local ok, msg = pcall(chatFrame.GetMessageInfo, chatFrame, i)
            if ok then add(msg) end
        end
    elseif chatFrame.visibleLines then
        -- fallback: visible lines only
        for i = #chatFrame.visibleLines, 1, -1 do
            local line = chatFrame.visibleLines[i]
            if line and line.messageInfo then add(line.messageInfo.message) end
        end
    end

    return table.concat(lines, "\n"), chatFrame
end

-------------------------------------------------------------
-- Main copy window
-------------------------------------------------------------
local function UpdateLineCount(f)
    local text = f.EditBox:GetText() or ""
    local n = (text == "") and 0 or (select(2, text:gsub("\n", "")) + 1)
    local label = n .. " " .. L.lines
    if hiddenLines > 0 then
        label = label .. " |cFFFFA860(" .. L.hidden .. ": " .. hiddenLines .. ")|r"
    end
    f.Count:SetText(label)
end

local function ScrollToBottom(f)
    C_Timer.After(0.05, function()
        if f:IsShown() then
            f.Scroll:SetVerticalScroll(f.Scroll:GetVerticalScrollRange())
        end
    end)
end

local function RefreshFromSource(f)
    local text = CollectText(f.source)
    f.EditBox:SetText(text)
    f.EditBox:ClearFocus()
    UpdateLineCount(f)
    ScrollToBottom(f)
end

local function CreateWindow()
    local f = CreateFrame("Frame", "CopyChatFrame", UIParent)
    f:SetSize(660, 440)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:SetClampedToScreen(true)
    if f.SetResizable then f:SetResizable(true) end
    if f.SetResizeBounds then
        f:SetResizeBounds(420, 260)
    elseif f.SetMinResize then
        f:SetMinResize(420, 260)
    end
    f:Hide()

    Fill(f, "BACKGROUND", C.bg):SetAllPoints()
    AddBorder(f, C.border)

    -- Title bar ------------------------------------------------
    local bar = CreateFrame("Frame", nil, f)
    bar:SetPoint("TOPLEFT", 1, -1)
    bar:SetPoint("TOPRIGHT", -1, -1)
    bar:SetHeight(32)
    bar:EnableMouse(true)
    bar:RegisterForDrag("LeftButton")
    bar:SetScript("OnDragStart", function() f:StartMoving() end)
    bar:SetScript("OnDragStop", function() f:StopMovingOrSizing() end)
    Fill(bar, "BACKGROUND", C.bar):SetAllPoints()

    local accent = Fill(bar, "ARTWORK", C.accent)
    accent:SetPoint("BOTTOMLEFT")
    accent:SetPoint("BOTTOMRIGHT")
    accent:SetHeight(2)

    local title = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("LEFT", 12, 0)
    title:SetText(L.title)
    title:SetTextColor(1, 1, 1)

    f.Count = bar:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.Count:SetPoint("LEFT", title, "RIGHT", 10, -1)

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

    local hint = bar:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("RIGHT", close, "LEFT", -10, -1)
    hint:SetText(L.hint)

    -- Text area -------------------------------------------------
    local inset = CreateFrame("Frame", nil, f)
    inset:SetPoint("TOPLEFT", 10, -42)
    inset:SetPoint("BOTTOMRIGHT", -10, 46)
    Fill(inset, "BACKGROUND", C.inset):SetAllPoints()

    local scroll = MakeScrollFrame("CopyChatScroll", f)
    scroll:SetPoint("TOPLEFT", inset, "TOPLEFT", 6, -6)
    scroll:SetPoint("BOTTOMRIGHT", inset, "BOTTOMRIGHT", -20, 6)
    f.Scroll = scroll

    -- slim, flat scroll bar (all template parts are optional => nil-safe)
    local sb = scroll.ScrollBar or _G["CopyChatScrollScrollBar"]
    if sb then
        sb:ClearAllPoints()
        sb:SetPoint("TOPRIGHT", inset, "TOPRIGHT", -4, -6)
        sb:SetPoint("BOTTOMRIGHT", inset, "BOTTOMRIGHT", -4, 6)
        sb:SetWidth(10)

        local up   = sb.ScrollUpButton   or _G["CopyChatScrollScrollBarScrollUpButton"]
        local down = sb.ScrollDownButton or _G["CopyChatScrollScrollBarScrollDownButton"]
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
    eb:SetWidth(600)
    eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    eb:SetScript("OnTextChanged", function() UpdateLineCount(f) end)
    scroll:SetScrollChild(eb)
    f.EditBox = eb

    scroll:SetScript("OnSizeChanged", function(_, w) eb:SetWidth(math.max(50, w)) end)
    scroll:EnableMouse(true)
    scroll:SetScript("OnMouseDown", function() eb:SetFocus() end)

    -- Footer -----------------------------------------------------
    local b1 = FlatButton(f, L.selectAll, 120, function()
        eb:SetFocus()
        eb:HighlightText()
    end)
    b1:SetPoint("BOTTOMLEFT", 10, 11)

    local b2 = FlatButton(f, L.refresh, 100, function() RefreshFromSource(f) end)
    b2:SetPoint("LEFT", b1, "RIGHT", 8, 0)

    local b3 = FlatButton(f, L.clear, 90, function()
        eb:SetText("")
        eb:ClearFocus()
    end)
    b3:SetPoint("LEFT", b2, "RIGHT", 8, 0)

    -- "plain text" check box
    local cb = CreateFrame("Button", nil, f)
    cb:SetSize(150, 24)
    cb:SetPoint("BOTTOMRIGHT", -26, 11)

    local box = CreateFrame("Frame", nil, cb)
    box:SetSize(16, 16)
    box:SetPoint("RIGHT", 0, 0)
    Fill(box, "BACKGROUND", C.btn):SetAllPoints()
    AddBorder(box, C.border)
    local check = Fill(box, "ARTWORK", C.accent)
    check:SetPoint("TOPLEFT", 3, -3)
    check:SetPoint("BOTTOMRIGHT", -3, 3)

    local cbLabel = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    cbLabel:SetPoint("RIGHT", box, "LEFT", -8, 0)
    cbLabel:SetText(L.plain)

    local function RefreshCheck() check:SetShown(PlainEnabled()) end
    RefreshCheck()
    cb:SetScript("OnClick", function()
        SetPlain(not PlainEnabled())
        RefreshCheck()
        RefreshFromSource(f)
    end)
    f:SetScript("OnShow", RefreshCheck)

    -- Resize grip ----------------------------------------------
    local grip = CreateFrame("Button", nil, f)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -2, 2)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    grip:SetScript("OnMouseDown", function() f:StartSizing("BOTTOMRIGHT") end)
    grip:SetScript("OnMouseUp", function() f:StopMovingOrSizing() end)

    f.RefreshCheck = RefreshCheck
    ZamestoTV_Chat.OnLanguageChanged(function()
        title:SetText(L.title)
        hint:SetText(L.hint)
        b1.label:SetText(L.selectAll)
        b2.label:SetText(L.refresh)
        b3.label:SetText(L.clear)
        cbLabel:SetText(L.plain)
        UpdateLineCount(f)
    end)

    -- ESC closes the window
    tinsert(UISpecialFrames, "CopyChatFrame")

    return f
end

local function DisplayText(text, mode, source)
    if not TheFrame then
        TheFrame = CreateWindow()
    end
    local f = TheFrame
    if source then f.source = source end

    if not f:IsShown() then f:Show() end
    if mode == Show then return end

    local eb = f.EditBox
    if mode == NoReset then
        local cur = eb:GetText() or ""
        eb:SetText(cur ~= "" and (cur .. "\n" .. text) or text)
        eb:ClearFocus()
    elseif mode == Clear then
        eb:SetText("")
        eb:ClearFocus()
    else
        eb:SetText(text)
        -- ready for Ctrl+C right away
        eb:SetFocus()
        eb:HighlightText()
    end

    UpdateLineCount(f)
    ScrollToBottom(f)
end

-- used by the settings page when "plain text" is changed there
function ZamestoTV_RefreshCopyWindow()
    if TheFrame and TheFrame:IsShown() then
        TheFrame.RefreshCheck()
        RefreshFromSource(TheFrame)
    end
end

-------------------------------------------------------------
-- Slash command
-------------------------------------------------------------
SLASH_COPYCHAT1 = "/copy"
SlashCmdList["COPYCHAT"] = function(msg, chatFrame)
    local cmd = upper((msg or ""):match("^%s*(.-)%s*$"))
    local mode

    if cmd == "SHOW" then
        DisplayText("", Show)
        return
    elseif cmd == "ADD" then
        mode = NoReset
    elseif cmd == "CLEAR" then
        mode = Clear
    end

    -- the 2nd argument is only passed by the copy icon (which chat window)
    local src = (type(chatFrame) == "table" and chatFrame.GetNumMessages) and chatFrame or nil
    local text, source = CollectText(src)
    DisplayText(text, mode, source)
end

-------------------------------------------------------------
-- Copy icon (one per chat window, fades in on hover)
-------------------------------------------------------------
local function CreateCopyIcon(i)
    local frame = _G["ChatFrame" .. i]
    if not frame or frame.copyIconAdded then return end

    local btn = CreateFrame("Button", "CopyChatMiniButton" .. i, frame)
    btn:SetSize(20, 20)
    btn:SetPoint(ICON_ANCHOR[1], frame, ICON_ANCHOR[1], ICON_ANCHOR[2], ICON_ANCHOR[3])
    btn:SetFrameLevel(frame:GetFrameLevel() + 20)
    btn:SetAlpha(0)
    btn:EnableMouse(false)
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    local bg = Fill(btn, "BACKGROUND", { 0.05, 0.055, 0.07, 0.75 })
    bg:SetAllPoints()

    local tex = btn:CreateTexture(nil, "ARTWORK")
    tex:SetPoint("TOPLEFT", 2, -2)
    tex:SetPoint("BOTTOMRIGHT", -2, 2)
    tex:SetTexture(ADDON_PATH .. "Icons\\copy")
    tex:SetVertexColor(0.85, 0.88, 0.95)
    btn.texture = tex

    btn:SetScript("OnClick", function(_, button)
        SlashCmdList["COPYCHAT"](button == "RightButton" and "add" or "", frame)
    end)

    btn:SetScript("OnEnter", function(self)
        tex:SetVertexColor(C.accent[1], C.accent[2], C.accent[3])
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText(L.tipTitle, 1, 1, 1)
        GameTooltip:AddLine(L.tipLeft, 0.7, 0.75, 0.8)
        GameTooltip:AddLine(L.tipRight, 0.7, 0.75, 0.8)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function()
        tex:SetVertexColor(0.85, 0.88, 0.95)
        GameTooltip:Hide()
    end)

    -- smooth fade; IsMouseOver() is geometric, so there is no flicker
    -- when the cursor moves from the chat window onto the icon
    btn:SetScript("OnUpdate", function(self, elapsed)
        local sibling = frame.ztvTranslateBtn
        local target = (frame:IsMouseOver() or self:IsMouseOver()
            or (sibling and sibling:IsMouseOver())) and 1 or 0
        local a = self:GetAlpha()
        if a ~= target then
            if target > a then
                a = math.min(target, a + elapsed * 6)
            else
                a = math.max(target, a - elapsed * 6)
            end
            self:SetAlpha(a)
            self:EnableMouse(a > 0.2)
        end
    end)

    -------------------------------------------------------------
    -- "T" button (translator window) directly below the copy icon
    -------------------------------------------------------------
    local below = ICON_ANCHOR[1]:find("BOTTOM") and 1 or -1
    local tb = CreateFrame("Button", "CopyChatTranslateButton" .. i, frame)
    tb:SetSize(20, 20)
    tb:SetPoint(ICON_ANCHOR[1], frame, ICON_ANCHOR[1], ICON_ANCHOR[2], ICON_ANCHOR[3] + below * 24)
    tb:SetFrameLevel(frame:GetFrameLevel() + 20)
    tb:SetAlpha(0)
    tb:EnableMouse(false)
    tb:RegisterForClicks("LeftButtonUp")

    local tbg = Fill(tb, "BACKGROUND", { 0.05, 0.055, 0.07, 0.75 })
    tbg:SetAllPoints()

    local letter = tb:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    letter:SetPoint("CENTER", 0, 0)
    letter:SetText("T")
    letter:SetTextColor(0.85, 0.88, 0.95)
    tb.letter = letter

    tb:SetScript("OnClick", function()
        if ZamestoTV_ToggleTranslator then
            ZamestoTV_ToggleTranslator()
        end
    end)

    tb:SetScript("OnEnter", function(self)
        letter:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText(L.trTitle, 1, 1, 1)
        GameTooltip:AddLine(L.trTip, 0.7, 0.75, 0.8, true)
        GameTooltip:Show()
    end)
    tb:SetScript("OnLeave", function()
        letter:SetTextColor(0.85, 0.88, 0.95)
        GameTooltip:Hide()
    end)

    -- same smooth fade as the copy icon (also stays visible while the
    -- cursor travels between the two buttons)
    tb:SetScript("OnUpdate", function(self, elapsed)
        local target = (frame:IsMouseOver() or self:IsMouseOver() or btn:IsMouseOver()) and 1 or 0
        local a = self:GetAlpha()
        if a ~= target then
            if target > a then
                a = math.min(target, a + elapsed * 6)
            else
                a = math.max(target, a - elapsed * 6)
            end
            self:SetAlpha(a)
            self:EnableMouse(a > 0.2)
        end
    end)

    frame.ztvTranslateBtn = tb
    frame.copyIconAdded = true
end

local function SetupAllFrames()
    for i = 1, (NUM_CHAT_WINDOWS or 10) do
        CreateCopyIcon(i)
    end
end

-------------------------------------------------------------
-- Make sure every chat window gets an icon (also new / temporary ones)
-------------------------------------------------------------
local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_ENTERING_WORLD")
loader:RegisterEvent("UPDATE_CHAT_WINDOWS")
loader:SetScript("OnEvent", SetupAllFrames)

for _, name in ipairs({ "FCF_OpenNewWindow", "FCF_OpenTemporaryWindow" }) do
    if _G[name] then
        hooksecurefunc(name, function()
            C_Timer.After(0.1, SetupAllFrames)
        end)
    end
end
