-- Minimap button: left click = menu, right click = settings, drag = move.
local API = ZamestoTV_Chat
local T = API.T
local Button = {}
ZamestoTV_Minimap = Button
local btn

local function Place()
    local a = math.rad(ConfigOptions.minimapAngle or 210)
    local r = Minimap:GetWidth() / 2 + 6
    btn:ClearAllPoints()
    btn:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
end

local function Follow()
    local mx, my = Minimap:GetCenter()
    local x, y = GetCursorPosition()
    local s = Minimap:GetEffectiveScale()
    ConfigOptions.minimapAngle = math.deg(math.atan2(y / s - my, x / s - mx))
    Place()
end

local function Entries()
    return {
    { T("Настройки", "Settings"),                    function() API.OpenSettings() end },
    { T("Копирование чата", "Copy chat"),            function() SlashCmdList["COPYCHAT"]("") end },
    { T("Переводчик RU / EN", "Translator RU / EN"), function() ZamestoTV_ToggleTranslator() end },
}
end

local function OpenMenu()
    if not (MenuUtil and MenuUtil.CreateContextMenu) then return API.OpenSettings() end
    MenuUtil.CreateContextMenu(btn, function(_, root)
        root:CreateTitle(T("Переводчик чата", "Chat Translator"))
        for _, e in ipairs(Entries()) do root:CreateButton(e[1], e[2]) end
    end)
end

local function Create()
    btn = CreateFrame("Button", "ZamestoTVMinimapButton", Minimap)
    btn:SetSize(31, 31)
    btn:SetFrameStrata("MEDIUM")
    btn:SetFrameLevel(8)
    local function tex(layer, file, size, x, y)
        local t = btn:CreateTexture(nil, layer)
        t:SetTexture(file)
        t:SetSize(size, size)
        t:SetPoint("TOPLEFT", x, y)
    end
    tex("BACKGROUND", "Interface\\Minimap\\UI-Minimap-Background", 20, 7, -5)
    tex("ARTWORK", "Interface\\AddOns\\ZamestoTV_ChatTranslator\\Icons\\goblin", 18, 7, -6)
    tex("OVERLAY", "Interface\\Minimap\\MiniMap-TrackingBorder", 53, 0, 0)
    btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    btn:RegisterForDrag("LeftButton")
    btn:SetScript("OnDragStart", function(self) self:SetScript("OnUpdate", Follow) end)
    btn:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    btn:SetScript("OnClick", function(_, which)
        if which == "RightButton" then API.OpenSettings() else OpenMenu() end
    end)
    btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText(T("Переводчик чата", "Chat Translator"), 1, 1, 1)
        GameTooltip:AddLine(T("ЛКМ - меню, ПКМ - настройки", "Left: menu, right: settings"), 0.7, 0.75, 0.8)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    Place()
end

function Button.Refresh()
    if not Minimap then return end
    local show = ConfigOptions.showMinimap ~= false
    if show and not btn then Create() end
    if btn then btn:SetShown(show) end
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", Button.Refresh)
