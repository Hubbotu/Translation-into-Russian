-- Outgoing chat: translate what you typed when you press Enter, with a live preview above the edit box.
-- Blizzard's edit boxes are only read (by polling), never script-hooked.
local API = ZamestoTV_Chat
local T = API.T
local LIMIT = 255                     -- bytes in one chat message
local issecret = issecretvalue or function() return false end

local function Label(mode)
    if mode == "ruen" then return "RU > EN" end
    if mode == "enru" then return "EN > RU" end
    return T("Перевод: выкл", "Translate: off")
end
local NEXT  = { off = "ruen", ruen = "enru", enru = "off" }

local function Mode()
    if ConfigOptions.enabled == false then return "off" end
    return ConfigOptions.outgoing or "off"
end

-- returns: translated text (or nil = send as typed), reason, coloured preview
local function Prepare(text)
    local mode = Mode()
    if mode == "off" or text == "" or text:sub(1, 1) == "/" then return nil end
    local cyrillic = text:find("[\208\209]") ~= nil
    if (mode == "ruen") ~= cyrillic then return nil end       -- not the source language
    if mode == "enru" and not text:find("%a") then return nil end

    text = API.CleanSpaces(text)
    local result = ZamestoTV_Display.Translate(text, mode)
    if not result then return nil, T("нет в словаре - уйдёт как есть", "not in dictionary, sent as typed") end
    if #result > LIMIT then
        return nil, T("перевод длиннее 255 байт - уйдёт как есть, сократите текст",
                      "translation exceeds 255 bytes, sent as typed; shorten it")
    end
    local preview = result
    if mode == "ruen" then preview = select(2, ZamestoTV_RuEn.Translate(text)) or result end
    return result, nil, preview
end

local function OnPreSend(_, editBox)
    if API.IsLockdown() then return end     -- touching the text now would get the message blocked
    local text = editBox:GetText()
    if issecret(text) or type(text) ~= "string" then return end
    local result, reason = Prepare(text)
    if not result then
        if reason then API.Print(reason) end
        return
    end
    if ConfigOptions.appendOriginal then
        local both = result .. " (" .. text .. ")"
        if #both <= LIMIT then result = both end
    end
    ZamestoTV_Display.RememberSent(result, text)
    editBox:SetText(result)
end

if EventRegistry then
    EventRegistry:RegisterCallback("ChatFrame.OnEditBoxPreSendText", function(owner, editBox)
        local ok, err = pcall(OnPreSend, owner, editBox)
        if not ok then geterrorhandler()(err) end
    end, {})
end

-- indicator + preview ------------------------------------------------
local bar = CreateFrame("Button", "ZamestoTVSendBar", UIParent)
bar:SetSize(96, 18)
bar:SetFrameStrata("DIALOG")
bar.bg = bar:CreateTexture(nil, "BACKGROUND")
bar.bg:SetAllPoints()
bar.bg:SetColorTexture(0.05, 0.055, 0.07, 0.85)
bar.label = bar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
bar.label:SetPoint("CENTER")
bar.preview = bar:CreateFontString(nil, "OVERLAY", "ChatFontNormal")
bar.preview:SetPoint("BOTTOMLEFT", bar, "TOPLEFT", 2, 2)
bar.preview:SetWidth(420)
bar.preview:SetJustifyH("LEFT")
bar:Hide()

local last
API.OnLanguageChanged(function() last = nil end)   -- redraw the preview text
bar:SetScript("OnClick", function()
    ConfigOptions.outgoing = NEXT[ConfigOptions.outgoing or "off"]
    last = nil
end)

local ticker, wait = CreateFrame("Frame"), 0
ticker:SetScript("OnUpdate", function(_, elapsed)
    wait = wait + elapsed
    if wait < 0.15 then return end
    wait = 0

    local get = (ChatFrameUtil and ChatFrameUtil.GetActiveWindow) or ChatEdit_GetActiveWindow
    local box = get and get()
    if not box or not ConfigOptions.showIndicator or ConfigOptions.enabled == false or API.IsLockdown() then
        bar:Hide(); last = nil
        return
    end
    bar:ClearAllPoints()
    bar:SetPoint("BOTTOMRIGHT", box, "TOPRIGHT", -4, 0)
    bar.preview:ClearAllPoints()
    bar.preview:SetPoint("BOTTOMRIGHT", bar, "TOPRIGHT", 0, 2)
    bar.label:SetText(Label(Mode()))
    bar:Show()

    local text = box:GetText()
    if issecret(text) then text = "" end
    local key = Mode() .. text
    if key == last then return end
    last = key
    local result, reason, preview = Prepare(text)
    bar.preview:SetText(result and preview or (reason and "|cffffa860" .. reason .. "|r") or "")
end)

SLASH_ZCHAT_SEND1 = "/zsend"
SlashCmdList["ZCHAT_SEND"] = function()
    ConfigOptions.outgoing = NEXT[ConfigOptions.outgoing or "off"]
    API.Print(Label(ConfigOptions.outgoing))
end
