-- Settings page: a custom canvas, so that controls can share a row and every
-- text can be changed on the fly when the interface language is switched.
local API = ZamestoTV_Chat
local T = API.T

local VERSION, UPDATED = "5.3", "30.12.2026"
local WIDTH, LEFT, ROW = 620, 12, 24
local COLUMN = { LEFT, 215, 420 }

local refreshers = {}       -- functions that redraw texts and states
local panel, content
local y = 0                 -- layout cursor while building
local reverseCount

local function Refresh()
    if not content then return end
    for _, fn in ipairs(refreshers) do fn() end
end

-- a text is a { russian, english } pair, a plain string or a function
local function Text(v)
    if type(v) == "function" then return v() end
    if type(v) == "table" then return T(v[1], v[2]) end
    return v
end

local function Tooltip(frame, title, body)
    frame:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(Text(title), 1, 1, 1)
        GameTooltip:AddLine(Text(body), nil, nil, nil, true)
        GameTooltip:Show()
    end)
    frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- a line of text with a tooltip
local function Line(x, top, font, text, tip, title)
    local f = CreateFrame("Frame", nil, content)
    f:SetPoint("TOPLEFT", x, -top)
    f:SetSize(100, 18)
    f:EnableMouse(true)
    local fs = f:CreateFontString(nil, "OVERLAY", font)
    fs:SetPoint("LEFT")
    Tooltip(f, title or text, tip)
    refreshers[#refreshers + 1] = function()
        fs:SetText(Text(text))
        f:SetWidth(math.max(1, fs:GetStringWidth()))
    end
    return f
end

local function Header(text, tip)
    y = y + 4
    Line(LEFT, y, "GameFontNormalLarge", text, tip)
    local rule = content:CreateTexture(nil, "ARTWORK")
    rule:SetColorTexture(1, 1, 1, 0.15)
    rule:SetPoint("TOPLEFT", LEFT, -(y + 19))
    rule:SetSize(WIDTH - 2 * LEFT, 1)
    y = y + 23
end

-- opt = { x, y, text, tip, title, get, set, enabled, radio }
local function Check(opt)
    local box = CreateFrame("CheckButton", nil, content, opt.radio and "UIRadioButtonTemplate" or "UICheckButtonTemplate")
    local size = opt.radio and 16 or 22
    box:SetSize(size, size)
    box:SetPoint("TOPLEFT", opt.x, -(opt.y + (ROW - size) / 2))
    box:SetMotionScriptsWhileDisabled(true)
    local label = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", box, "RIGHT", 3, 0)
    Tooltip(box, opt.title or opt.text, opt.tip)
    box:SetScript("OnClick", function(self)
        opt.set(opt.radio and true or (self:GetChecked() and true or false))
        Refresh()
    end)
    refreshers[#refreshers + 1] = function()
        label:SetText(Text(opt.text))
        box:SetHitRectInsets(0, -(label:GetStringWidth() + 4), 0, 0)   -- the label is clickable too
        box:SetChecked(opt.get() and true or false)
        local on = not opt.enabled or opt.enabled()
        box:SetEnabled(on and true or false)
        label:SetAlpha(on and 1 or 0.45)
    end
    return box, label
end

-- a checkbox bound to ConfigOptions[key]
local function Option(col, key, text, tip, extra)
    local opt = {
        x = COLUMN[col], y = y, text = text, tip = tip,
        get = function() return ConfigOptions[key] ~= false end,
        set = function(v) ConfigOptions[key] = v end,
    }
    for k, v in pairs(extra or {}) do opt[k] = v end
    return Check(opt)
end

-- one row: caption followed by radio buttons; choices = { { value, text, tip }, ... }
local function Choice(caption, tip, choices, get, set, enabled)
    local top = y
    Line(LEFT + 3, top + 3, "GameFontNormalSmall", caption, tip)
    local parts = {}
    for _, c in ipairs(choices) do
        local box, label = Check({
            x = 0, y = top, radio = true, text = c[2], tip = c[3] or tip, title = caption, enabled = enabled,
            get = function() return get() == c[1] end,
            set = function() set(c[1]) end,
        })
        parts[#parts + 1] = { box, label }
    end
    -- place the buttons one after another, according to the current text widths
    refreshers[#refreshers + 1] = function()
        local x = 215
        for _, p in ipairs(parts) do
            p[1]:ClearAllPoints()
            p[1]:SetPoint("TOPLEFT", x, -(top + 4))
            x = x + 16 + 3 + p[2]:GetStringWidth() + 18
        end
    end
    y = y + ROW
end

local function Button(x, width, text, tip, click)
    local b = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
    b:SetSize(width, 22)
    b:SetPoint("TOPLEFT", x, -(y + 1))
    b:SetMotionScriptsWhileDisabled(true)
    Tooltip(b, text, tip)
    b:SetScript("OnClick", function(self) click(self); Refresh() end)
    refreshers[#refreshers + 1] = function() b:SetText(Text(text)) end
    return b
end

-------------------------------------------------------------
-- Data for the info lines
-------------------------------------------------------------
local function ReverseCount()
    if not reverseCount then
        local n = 0
        for _, entries in pairs(ZamestoTV_RuEnData or {}) do
            for _ in pairs(entries) do n = n + 1 end
        end
        reverseCount = n
    end
    return reverseCount
end

-- 123456 -> "123 456" / "123,456"
local function Grouped(n)
    local s, sep = tostring(n), API.IsRussian() and " " or ","
    local k
    repeat s, k = s:gsub("^(%d+)(%d%d%d)", "%1" .. sep .. "%2") until k == 0
    return s
end

local function ResetDefaults()
    local ru = GetLocale() == "ruRU"
    for key, value in pairs({
        enabled = true, translateEnglish = ru, incomingRuEn = not ru, globalTranslation = true,
        channelTranslation = true, wordByWord = true, russianGrammar = true, showLanguageTag = true,
        showFlags = true, showTags = true, prefixStyle = "short", longMode = "link", longLimit = 120,
        translationColor = "green", outgoing = "off", showIndicator = true, appendOriginal = false,
        showMinimap = true, copyPlain = true,
    }) do
        ConfigOptions[key] = value
    end
    wipe(ConfigOptions.chats)
    API.ClearCaches()
    ZamestoTV_Minimap.Refresh()
    ZamestoTV_RefreshCopyWindow()
end

-------------------------------------------------------------
-- The page
-------------------------------------------------------------
local function Fill()
    y = 8
    Line(LEFT, y, "GameFontNormalLarge",
        function() return T("Переводчик чата", "Chat Translator") .. " " .. VERSION end,
        { "Версия дополнения.", "Add-on version." })
    Line(440, y + 1, "GameFontHighlightSmall",
        function() return T("Изменения: ", "Last updated: ") .. UPDATED end,
        { "Дата последних изменений (ДД.ММ.ГГГГ).", "Date of the latest changes (DD.MM.YYYY)." })
    y = y + 22
    Line(LEFT, y, "GameFontHighlightSmall",
        function() return T("База EN > RU: ", "EN > RU database: ") .. "|cFF4ADE80" .. Grouped(API.TranslationCount()) .. "|r" end,
        { "Число загруженных записей для перевода с английского на русский, включая формы слов.",
          "Number of loaded English to Russian entries, including word forms." })
    Line(COLUMN[2] + 30, y, "GameFontHighlightSmall",
        function() return T("База RU > EN: ", "RU > EN database: ") .. "|cFF4ADE80" .. Grouped(ReverseCount()) .. "|r" end,
        { "Число записей для обратного перевода с русского на английский: слова, формы и фразы.",
          "Number of Russian to English entries: words, word forms and phrases." })
    y = y + 18

    ---------------------------------------------------------
    Header({ "Общие настройки", "General settings" },
        { "Основные параметры и перевод входящих сообщений.", "Main options and translation of incoming messages." })

    Choice({ "Язык интерфейса", "Interface language" },
        { "Меняется сразу, без перезагрузки. Название в списке слева обновится после /reload.",
          "Applies at once, no reload needed. The name in the list on the left updates after /reload." },
        {
            { "auto", { "Как в игре", "Game language" }, { "Язык клиента игры.", "Follow the game client." } },
            { "en", "English", { "Всегда английский.", "Always English." } },
            { "ru", "Русский", { "Всегда русский.", "Always Russian." } },
        },
        function() return ConfigOptions.uiLang or "auto" end,
        function(v) API.SetLanguage(v) end)

    local function enabled() return ConfigOptions.enabled ~= false end
    Option(1, "enabled", { "Переводчик включён", "Translator enabled" },
        { "Главный переключатель.", "Master switch." })
    Option(2, "showMinimap", { "Кнопка у миникарты", "Minimap button" },
        { "Настройки, копирование чата и переводчик.", "Settings, chat copy and translator." },
        { set = function(v) ConfigOptions.showMinimap = v; ZamestoTV_Minimap.Refresh() end })
    y = y + ROW
    Button(COLUMN[1], 180, { "Очистить кеш", "Clear cache" },
        { "Забыть уже переведённые сообщения (/zchatcache).", "Forget already translated messages (/zchatcache)." },
        function()
            API.ClearCaches()
            API.Print(T("Кеш очищен", "Cache cleared"))
        end)
    Button(COLUMN[2], 180, { "Обновить словарь", "Reload dictionary" },
        { "Заново загрузить словарь EN > RU без перезагрузки интерфейса.",
          "Load the EN > RU dictionary again, without reloading the interface." },
        function() API.Reload() end)
    local armed = false
    Button(COLUMN[3], 180, function() return armed and T("Точно сбросить?", "Click to confirm") or T("Сбросить настройки", "Reset settings") end,
        { "Вернуть настройки по умолчанию (кроме языка интерфейса). Нажмите дважды.",
          "Restore default settings (except the interface language). Click twice." },
        function()
            if armed then ResetDefaults() end
            armed = not armed
        end)
    refreshers[#refreshers + 1] = function()
        if not panel:IsShown() then armed = false end
    end
    y = y + ROW + 2
    Option(1, "translateEnglish", { "Входящие: EN > RU", "Incoming: EN > RU" },
        { "Переводить входящие английские сообщения на русский. Оригинал остаётся.",
          "Translate incoming English messages into Russian. The original stays." })
    Option(2, "wordByWord", { "По словам и фразам", "Words and phrases" },
        { "Если целая фраза не найдена, переводятся отдельные слова.",
          "If the whole sentence is unknown, translate words and short phrases." },
        { set = function(v) ConfigOptions.wordByWord = v; API.ClearCaches() end })
    Option(3, "russianGrammar", { "Русская грамматика", "Russian grammar" },
        { "Падежи, согласование, числа и спряжение.", "Cases, agreement, numbers and conjugation." },
        { set = function(v) ConfigOptions.russianGrammar = v; API.ClearCaches() end })
    y = y + ROW

    Line(LEFT + 3, y, "GameFontNormalSmall", { "Где переводить:", "Where to translate:" },
        { "Чаты, в которых переводятся входящие сообщения (в обе стороны).",
          "Chats in which incoming messages are translated (both directions)." })
    y = y + 16
    Option(1, "globalTranslation", { "Личные чаты", "Private chats" },
        { "Общий переключатель для шести чатов ниже.", "Switch for the six chats below." })
    Option(2, "channelTranslation", { "Публичные каналы", "Public channels" },
        { "Торговля, общий, поиск группы.", "Trade, General, Looking for Group." })
    y = y + ROW
    local private = function() return ConfigOptions.globalTranslation ~= false end
    for i, chat in ipairs({
        { "say", { "Сказать и крик", "Say and yell" }, { "Сообщения «Сказать» и «Крик».", "Say and yell messages." } },
        { "party", { "Группа", "Party" }, { "Чат группы и её лидера.", "Party and party leader chat." } },
        { "raid", { "Рейд", "Raid" }, { "Чат рейда и объявления рейду.", "Raid chat and raid warnings." } },
        { "instance", { "Подземелье", "Instance" }, { "Чат подземелья или поля боя.", "Instance chat (dungeons, battlegrounds)." } },
        { "guild", { "Гильдия", "Guild" }, { "Чат гильдии и офицеров.", "Guild and officer chat." } },
        { "whisper", { "Шёпот", "Whisper" }, { "Личные сообщения вам.", "Whispers sent to you." } },
    }) do
        local key, col = chat[1], (i - 1) % 3 + 1
        Check({
            x = COLUMN[col] + 16, y = y, text = chat[2], tip = chat[3], enabled = private,
            get = function() return ConfigOptions.chats[key] ~= false end,
            set = function(v) ConfigOptions.chats[key] = v end,
        })
        if col == 3 then y = y + ROW end
    end

    ---------------------------------------------------------
    Header({ "Оформление перевода", "Translation appearance" },
        { "Пометки языка и вид перевода в чате.", "Language markers and how translations look in chat." })

    local languages = {
        "Показывает язык сообщения. ENG - английский, DEU - немецкий, FRA - французский, ESP - испанский, POR - португальский, ITA - итальянский, РУС - русский.",
        "Shows the language of a message. ENG = English, DEU = German, FRA = French, ESP = Spanish, POR = Portuguese, ITA = Italian, RUS = Russian." }
    local function markers() return ConfigOptions.showLanguageTag ~= false end
    -- at least one of flags / tags stays on
    local function Pair(key, other)
        return function(v)
            ConfigOptions[key] = v
            if not v and ConfigOptions[other] == false then ConfigOptions[other] = true end
        end
    end
    Option(1, "showLanguageTag", { "Показывать язык", "Language markers" }, languages)
    Option(2, "showFlags", { "Флаги стран", "Country flags" },
        { "Флаг обозначает язык сообщения, а не страну игрока.",
          "A flag stands for the message's language, not the player's country." },
        { set = Pair("showFlags", "showTags"), enabled = markers })
    Option(3, "showTags", { "Текстовые теги", "Text tags" },
        { "Короткий код языка рядом с сообщением.", "A language code next to the message." },
        { set = Pair("showTags", "showFlags"), enabled = markers })
    y = y + ROW

    local function Setting(key) return function() return ConfigOptions[key] end, function(v) ConfigOptions[key] = v end end

    Choice({ "Стиль тега", "Tag style" }, languages,
        { { "short", "ENG", { "Короткий код: ENG.", "Short code: ENG." } },
          { "word", "ENGLISH", { "Название языка целиком: ENGLISH.", "Full language name: ENGLISH." } } },
        function() return ConfigOptions.prefixStyle end,
        function(v) ConfigOptions.prefixStyle = v end, markers)

    local get, set = Setting("translationColor")
    Choice({ "Цвет перевода", "Translation colour" }, { "Цвет переведённого текста в чате.", "Colour of translated text in chat." },
        { { "chat", { "Как чат", "Same as chat" } }, { "green", { "Зелёный", "Green" } }, { "grey", { "Серый", "Grey" } } },
        get, set)
    get, set = Setting("longMode")
    Choice({ "Длинные сообщения", "Long messages" }, { "Как показывать перевод длинного сообщения.", "How to show the translation of a long message." },
        { { "link", { "Ссылка на перевод", "Link to translation" }, { "Кликабельная ссылка открывает окно перевода.", "A clickable link opens the translator window." } },
          { "full", { "Целиком", "In full" }, { "Весь перевод прямо в чате.", "The whole translation in chat." } } },
        get, set)
    get, set = Setting("longLimit")
    Choice({ "Длинное: от (знаков)", "Long means over (chars)" },
        { "Сообщения длиннее этого числа знаков считаются длинными.", "Messages with more characters than this count as long." },
        { { 80, "80" }, { 120, "120" }, { 180, "180" } }, get, set,
        function() return ConfigOptions.longMode == "link" end)

    -- preview
    local preview = CreateFrame("Frame", nil, content)
    preview:SetPoint("TOPLEFT", LEFT, -(y + 4))
    preview:SetSize(WIDTH - 2 * LEFT, 42)
    preview:EnableMouse(true)
    local bg = preview:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0, 0, 0, 0.35)
    local line1 = preview:CreateFontString(nil, "OVERLAY", "ChatFontNormal")
    line1:SetPoint("TOPLEFT", 8, -5)
    local line2 = preview:CreateFontString(nil, "OVERLAY", "ChatFontNormal")
    line2:SetPoint("TOPLEFT", 8, -23)
    Tooltip(preview, { "Пример", "Preview" },
        { "Так будут выглядеть пометки языка и перевод.", "How language markers and a translation will look." })
    refreshers[#refreshers + 1] = function()
        local from, to = API.Marker("english"), API.Marker("russian")
        local color = ({ chat = "", grey = "|cff9aa0a6" })[ConfigOptions.translationColor] or "|cff4ade80"
        line1:SetText((from ~= "" and from .. " " or "") .. "hi all, need a tank")
        line2:SetText(" » " .. (to ~= "" and to .. " " or "") .. color .. "привет всем, нужен танк"
            .. (color ~= "" and "|r" or ""))
    end
    y = y + 48

    ---------------------------------------------------------
    Header({ "Обратный перевод", "Reverse translation" },
        { "Перевод с русского на английский и перевод ваших сообщений.",
          "Russian to English translation and translation of your own messages." })
    Option(1, "incomingRuEn", { "Входящие: RU > EN", "Incoming: RU > EN" },
        { "Переводить входящие русские сообщения на английский.", "Translate incoming Russian messages into English." },
        { get = function() return ConfigOptions.incomingRuEn == true end })
    y = y + ROW
    get, set = Setting("outgoing")
    Choice({ "Переводить мои сообщения", "Translate my messages" },
        { "Перевод перед отправкой, по нажатию Enter.", "Translates when you press Enter, before sending." },
        { { "off", { "Выкл", "Off" }, { "Отправлять как есть.", "Send as typed." } },
          { "ruen", "RU > EN", { "Пишете по-русски, отправляется по-английски.", "Type in Russian, send in English." } },
          { "enru", "EN > RU", { "Пишете по-английски, отправляется по-русски.", "Type in English, send in Russian." } } },
        get, set, enabled)
    Option(1, "showIndicator", { "Индикатор и предпросмотр", "Indicator and preview" },
        { "Режим перевода и результат над строкой ввода.", "Shows the mode and the result above the chat input box." })
    Option(2, "appendOriginal", { "Оригинал в скобках", "Append my original" },
        { "Добавлять ваш текст в скобках, если всё помещается в 255 байт.",
          "Add your own text in brackets when both fit in 255 bytes." },
        { get = function() return ConfigOptions.appendOriginal == true end })
    Button(COLUMN[3], 180, { "Окно переводчика", "Translator window" },
        { "Открыть или закрыть переводчик RU / EN (/ztrans).", "Open or close the RU / EN translator (/ztrans)." },
        function() ZamestoTV_ToggleTranslator() end)
    y = y + ROW

    ---------------------------------------------------------
    Header({ "Копирование", "Copying" }, { "Окно копирования чата.", "The chat copy window." })
    Option(1, "copyPlain", { "Без разметки", "Plain text" },
        { "Копировать без цветов, значков и служебных кодов ссылок.", "Copy without colours, icons and link codes." },
        { set = function(v) ConfigOptions.copyPlain = v; ZamestoTV_RefreshCopyWindow() end })
    Button(COLUMN[3], 180, { "Открыть окно копии", "Open copy window" },
        { "Открыть текст текущего чата для копирования (/copy).", "Open the current chat's text for copying (/copy)." },
        function() SlashCmdList["COPYCHAT"]("") end)
    y = y + ROW + 6

    content:SetSize(WIDTH, y)
end

local function Build()
    panel = CreateFrame("Frame")
    panel:Hide()
    local scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 0, -4)
    scroll:SetPoint("BOTTOMRIGHT", -26, 4)
    content = CreateFrame("Frame", nil, scroll)
    content:SetSize(WIDTH, 1)
    scroll:SetScrollChild(content)

    Fill()
    panel:SetScript("OnShow", Refresh)
    panel:SetScript("OnHide", Refresh)
    Refresh()

    local category = Settings.RegisterCanvasLayoutCategory(panel, T("Переводчик чата", "Chat Translator"))
    Settings.RegisterAddOnCategory(category)
    API.categoryID = category:GetID()
end

API.OnLanguageChanged(Refresh)

local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", Build)   -- registered after ChatTranslator.lua has set the defaults
