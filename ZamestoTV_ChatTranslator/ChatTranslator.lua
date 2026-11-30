TranslationStore = TranslationStore or {}
ConfigOptions    = ConfigOptions or {}

local ADDON_NAME = "ZamestoTV_ChatTranslator"
local ADDON_PATH = "Interface\\AddOns\\" .. ADDON_NAME .. "\\"

---------------------------------------------------------
-- Local caches (session-only)
---------------------------------------------------------
local TranslationCache = {}
local LangCache        = {}
local CACHE_LIMIT      = 3000
local translationCount = 0

local OPTIONS_BUILT        = false
local SETTINGS_CATEGORY_ID = nil

-- Midnight (12.0+): chat payloads can be "secret" values in restricted
-- situations. Such strings must not be inspected or modified.
local issecret = issecretvalue or function() return false end

local function CountEntries(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

local function ClearCaches()
    wipe(TranslationCache)
    wipe(LangCache)
end

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cFF4DB8FFПереводчик чата|r  " .. msg)
end

---------------------------------------------------------
-- SavedVariables initialization
---------------------------------------------------------
local function InitializeSavedVariables()
    if ConfigOptions.globalTranslation  == nil then ConfigOptions.globalTranslation  = true  end
    if ConfigOptions.channelTranslation == nil then ConfigOptions.channelTranslation = true  end
    if ConfigOptions.wordByWord         == nil then ConfigOptions.wordByWord         = true  end
    if ConfigOptions.translateEnglish   == nil then ConfigOptions.translateEnglish   = false end
    if ConfigOptions.showLanguageTag    == nil then ConfigOptions.showLanguageTag    = true  end

    local ps = ConfigOptions.prefixStyle
    if ps ~= "short" and ps ~= "word" and ps ~= "none" then
        -- "short" => DEU, "word" => GERMAN, "none" => no tag (unless translated)
        ConfigOptions.prefixStyle = "short"
    end
end

---------------------------------------------------------
-- Flags / language names
---------------------------------------------------------
local FLAG_FILES = {
    russian    = "russian",
    french     = "french",
    german     = "german",
    portuguese = "portuguese",
    spanish    = "spanish",
    italian    = "italian",
    english    = "british",
}

local LANG_SHORT = {
    english = "ENG", german = "DEU", french = "FRA", spanish = "ESP",
    portuguese = "POR", italian = "ITA", russian = "РУС",
}

-- |Tpath:height:width:offsetX:offsetY|t
local function GetLanguageIcon(language)
    local file = FLAG_FILES[language]
    if not file then return "" end
    return "|T" .. ADDON_PATH .. "Icons\\" .. file .. ":12:24:0:0|t"
end

---------------------------------------------------------
-- UTF-8 helpers
---------------------------------------------------------
-- string.lower() only handles ASCII, so Ä / É / Ñ / Я would stay uppercase.
local function Utf8Lower(s)
    s = s:lower()
    -- Latin-1 supplement (À-Þ -> à-þ, except U+00D7 multiplication sign)
    s = s:gsub("\195([\128-\158])", function(c)
        local b = c:byte()
        if b == 151 then return nil end
        return "\195" .. string.char(b + 32)
    end)
    -- Cyrillic
    s = s:gsub("\208([\128-\175])", function(c)
        local b = c:byte()
        if b == 129 then return "\209\145" end                                   -- Ё -> ё
        if b >= 144 and b <= 159 then return "\208" .. string.char(b + 32) end   -- А-П -> а-п
        if b >= 160 and b <= 175 then return "\209" .. string.char(b - 32) end   -- Р-Я -> р-я
        return nil
    end)
    return s
end

local function NormalizeSpaces(s)
    if type(s) ~= "string" or not s:find("[\194\226\227\239]") then return s end
    local original = s
    s = s:gsub("\194\160", " ")              -- no-break space
    s = s:gsub("\226\128[\128-\138]", " ")   -- en / em / thin / hair / figure spaces
    s = s:gsub("\226\128\175", " ")          -- narrow no-break space
    s = s:gsub("\226\129\159", " ")          -- medium mathematical space
    s = s:gsub("\227\128\128", " ")          -- ideographic space
    s = s:gsub("\226\128[\139-\141]", "")    -- zero-width space / non-joiner / joiner
    s = s:gsub("\226\129\160", "")           -- word joiner
    s = s:gsub("\239\187\191", "")           -- BOM / zero-width no-break space
    s = s:gsub("\226\150[\161\175]", " ")    -- white boxes
    s = s:gsub("\239\191\189", " ")          -- replacement character
    if s ~= original then s = (s:gsub("  +", " ")) end   -- no double spaces left behind
    return s
end

---------------------------------------------------------
-- Message splitting: text vs. protected parts
--   protected = item/spell/quest/achievement links, textures,
--               raid markers ({rt1}), URLs, escaped pipes
-- Only the "text" parts are ever analysed or translated.
---------------------------------------------------------
local function MatchProtected(s, i)
    local c = s:sub(i, i)

    if c == "|" then
        local n = s:sub(i + 1, i + 1)
        local _, e
        if n == "c" then
            -- colour start: |cAARRGGBB  or the named form  |cnIQ4:  (modern clients)
            local _, ce = s:find("^|c%x%x%x%x%x%x%x%x", i)
            if not ce then _, ce = s:find("^|cn[%w_%.%-]+:", i) end
            if ce then
                if s:sub(ce + 1, ce + 2) == "|H" then          -- coloured link: protect it as a whole
                    _, e = s:find("^|H.-|h.-|h|r", ce + 1)
                    if not e then _, e = s:find("^|H.-|h.-|h", ce + 1) end
                end
                e = e or ce                                     -- a bare colour start is protected too
            end
        elseif n == "r" or n == "n" then
            e = i + 1                                           -- |r (colour end) and |n must never be translated
        elseif n == "H" then
            _, e = s:find("^|H.-|h.-|h", i)
        elseif n == "T" then
            _, e = s:find("^|T.-|t", i)
        elseif n == "A" then
            _, e = s:find("^|A.-|a", i)
        elseif n == "K" then
            _, e = s:find("^|K.-|k", i)
        elseif n == "|" then
            e = i + 1
        end
        return e

    elseif c == "{" then
        local _, e = s:find("^{[%a%d]+}", i)
        return e

    elseif c == "h" or c == "H" or c == "w" or c == "W" then
        local prev = (i > 1) and s:sub(i - 1, i - 1) or " "
        if prev:match("%s") then
            local _, e = s:find("^[hH][tT][tT][pP][sS]?://%S+", i)
            if not e then _, e = s:find("^[wW][wW][wW]%.%S+", i) end
            return e
        end
    end

    return nil
end

local function SplitMessage(msg)
    local segs, n = {}, 0
    local len, i, textStart = #msg, 1, 1

    while i <= len do
        local e = MatchProtected(msg, i)
        if e then
            if i > textStart then
                n = n + 1
                segs[n] = { protected = false, text = msg:sub(textStart, i - 1) }
            end
            n = n + 1
            segs[n] = { protected = true, text = msg:sub(i, e) }
            i = e + 1
            textStart = i
        else
            i = i + 1
        end
    end

    if textStart <= len then
        n = n + 1
        segs[n] = { protected = false, text = msg:sub(textStart) }
    end
    return segs
end

-- Plain text of a message, without links & co (used for detection)
local function ExtractPlainText(msg)
    local parts = {}
    for _, seg in ipairs(SplitMessage(msg)) do
        if not seg.protected then
            parts[#parts + 1] = NormalizeSpaces(seg.text)
        end
    end
    return table.concat(parts, " ")
end

---------------------------------------------------------
-- Language detection
---------------------------------------------------------
local WORD_LISTS = {
    german = {
        "aber","alle","allen","auch","auf","aus","bei","bin","bist","bitte","brauche",
        "brauchen","bis","danke","das","dass","dann","dem","den","der","des","die",
        "doch","ein","eine","einen","einer","für","gerne","geht","gibt","gut","gruppe",
        "haben","habe","habt","hallo","hat","heute","hier","ich","ihr","ist","ja",
        "jetzt","kann","kannst","kein","keine","komm","kommt","mal","mehr","mich","mir",
        "mit","moin","nach","nein","nicht","noch","nur","oder","schon","sehr","sich",
        "sie","sind","suche","suchen","und","uns","von","vor","war","warum","was","weil",
        "wenn","wer","wie","wieder","wir","wird","wo","zu","zum","zur","über","tschüss",
        "vielleicht","jemand",
    },
    french = {
        "alors","aussi","avec","avoir","bien","bonjour","bonsoir","salut","besoin",
        "cherche","cherchons","comme","dans","des","donc","elle","est","être","faire",
        "groupe","ici","mais","merci","moi","nous","oui","pas","peut","plus","pour",
        "quoi","qui","sans","sont","suis","sur","toi","tout","très","une","vous","veux",
        "voudrais","je","ils","les","aux","cette","ces","mon","mes","ça","déjà","svp",
        "stp","ouais","demain","bonne","fait",
    },
    spanish = {
        "hola","adios","adiós","ayer","bien","buenas","buenos","busco","buscando","como",
        "cómo","con","cuando","del","donde","dónde","entonces","estoy","estás","estas",
        "gracias","grupo","hacer","hay","gente","los","las","mañana","manana","muy",
        "necesito","necesitamos","nosotros","para","pero","porque","por","favor","puedo",
        "puedes","que","quien","quién","quiero","siempre","sobre","también","tambien",
        "tengo","tiene","todo","una","usted","vamos","vale","yo","ahora","aquí","aqui",
        "alguien","algo","nada","pues","soy","eres","somos","jugar","bueno","mucho",
    },
    portuguese = {
        "agora","aqui","bem","bom","boa","com","como","então","entao","está","esta",
        "fazer","hoje","mas","não","nao","obrigado","obrigada","para","porque","quando",
        "sem","também","tambem","você","voce","vocês","muito","eu","ele","ela","nós",
        "procuro","preciso","precisamos","alguém","alguem","grupo","vamos","tenho","tem",
        "quero","posso","pode","olá","ola","oi","sim","uma","já","ainda","só","pra",
        "pro","valeu","galera","gente","bora","noite","tarde","né","blz","vc","vcs",
        "tb","são","estou","estamos",
    },
    italian = {
        "allora","anche","abbiamo","bene","buongiorno","buonasera","buono","cerco",
        "cerchiamo","che","chi","ciao","come","con","cosa","dai","dove","fare","forza",
        "già","grazie","gruppo","hai","io","il","gli","lei","lui","molto","noi","non",
        "oggi","perché","perche","più","prego","qualcuno","quando","qui","ragazzi","sei",
        "senza","serve","servono","siamo","sono","stasera","tutto","una","vorrei",
        "voglio","posso","puoi","voi","ancora","comunque","quindi","così","domani",
        "ieri","bella","bello","sì",
    },
    english = {
        "the","and","you","for","are","with","have","this","that","what","can","not",
        "but","your","from","they","just","any","who","how","when","where","need",
        "looking","want","got","get","its","was","were","been","please","pls","thanks",
        "thx","hello","anyone","someone","guys","there","here","would","could","should",
        "about","good","sorry","yes","yeah","lol","wait","going","gonna","wanna","dont",
        "cant","ive","my","we","our","them","then","than","some","all","one",
    },
}

-- word -> { lang, lang, ... }
local WORD_MAP = {}
for lang, list in pairs(WORD_LISTS) do
    for _, w in ipairs(list) do
        local entry = WORD_MAP[w]
        if not entry then
            entry = {}
            WORD_MAP[w] = entry
        end
        local dup = false
        for _, l in ipairs(entry) do
            if l == lang then dup = true break end
        end
        if not dup then entry[#entry + 1] = lang end
    end
end

-- accented letters -> evidence per language
local CHAR_HINTS = {
    ["ß"] = { german = 2 },
    ["ä"] = { german = 1 }, ["ö"] = { german = 1 }, ["ü"] = { german = 1 },
    ["ñ"] = { spanish = 2 }, ["¿"] = { spanish = 2 }, ["¡"] = { spanish = 2 },
    ["ã"] = { portuguese = 2 }, ["õ"] = { portuguese = 2 },
    ["œ"] = { french = 2 }, ["î"] = { french = 1 }, ["û"] = { french = 1 },
    ["ë"] = { french = 0.5 }, ["ï"] = { french = 0.5 },
    ["ç"] = { french = 0.5, portuguese = 0.5 },
    ["è"] = { french = 0.5, italian = 0.5 },
    ["ù"] = { french = 0.5, italian = 0.5 },
    ["ê"] = { french = 0.5, portuguese = 0.5 },
    ["ô"] = { french = 0.5, portuguese = 0.5 },
    ["â"] = { french = 0.5, portuguese = 0.5 },
    ["ì"] = { italian = 1 }, ["ò"] = { italian = 1 },
}

local function DetectLanguage(text)
    if not text or text == "" then return nil end

    local cached = LangCache[text]
    if cached ~= nil then
        return cached or nil
    end

    local result = nil
    local plain = Utf8Lower(ExtractPlainText(text))

    -- Latin letters vs. Cyrillic letters
    local latin = select(2, plain:gsub("%a", ""))
    local cyr   = select(2, plain:gsub("[\208\209][\128-\191]", ""))

    if cyr > 0 and cyr >= latin then
        result = "russian"
    elseif latin > 0 or cyr > 0 then
        local scores = {}

        -- 1) accented letters
        local hintTotals = {}
        for ch in plain:gmatch("[\194-\244][\128-\191]*") do
            local hint = CHAR_HINTS[ch]
            if hint then
                for lang, w in pairs(hint) do
                    local cur = hintTotals[lang] or 0
                    if cur < 2 then hintTotals[lang] = cur + w end
                end
            end
        end
        for lang, w in pairs(hintTotals) do
            scores[lang] = (scores[lang] or 0) + math.min(w, 2)
        end

        -- 2) words (3-byte+ symbols such as emoji are turned into spaces first)
        local words = plain:gsub("[\224-\244][\128-\191]*", " ")
        local wordCount = 0
        for w in words:gmatch("[%a\128-\255]+") do
            wordCount = wordCount + 1
            local entry = WORD_MAP[w]
            if entry then
                local share = 1 / #entry
                for _, lang in ipairs(entry) do
                    scores[lang] = (scores[lang] or 0) + share
                end
            end
        end

        -- 3) pick the winner (deterministic, margin required)
        local best, bestScore, second = nil, 0, 0
        for lang, sc in pairs(scores) do
            if sc > bestScore then
                second = bestScore
                best, bestScore = lang, sc
            elseif sc > second then
                second = sc
            end
        end

        local minScore = (wordCount <= 2) and 1 or 1.5
        if best and bestScore >= minScore and (bestScore - second) >= 0.5 then
            result = best
        else
            result = "unknown"
        end
    end

    if CountEntries(LangCache) > CACHE_LIMIT then wipe(LangCache) end
    LangCache[text] = result or false
    return result
end

---------------------------------------------------------
-- Translation loading
---------------------------------------------------------
local function InitializeTranslations()
    if not RussianTranslationChat or type(RussianTranslationChat) ~= "table" then
        Print("|cFFFF5555Ошибка загрузки переводов|r")
        return
    end

    wipe(TranslationStore)

    local count = 0
    for src, dst in pairs(RussianTranslationChat) do
        if type(src) == "string" and type(dst) == "string" then
            -- Keys are lowercase already: only run the (slow) UTF-8 lowering on
            -- keys that contain capitals or non-ASCII letters. ~40 000 entries
            -- would otherwise cost a noticeable hitch at login.
            if src:find("[%u\128-\255]") then src = Utf8Lower(src) end
            TranslationStore[src] = NormalizeSpaces(dst)
            count = count + 1
        end
    end

    translationCount = count
    Print("Загружено переводов: |cFF4ADE80" .. count .. "|r")
end

---------------------------------------------------------
-- Translation of a single text part
--  * keeps leading / trailing punctuation and spacing
--  * keeps original case & characters of untranslated words
--  * phrase matching (up to MAX_PHRASE words), then word-by-word
---------------------------------------------------------
-- "+" belongs to a word so that "m+10", "+15", "10+" stay in one piece
local WORD_PATTERN = "[%w'+\128-\255]+"
local MAX_PHRASE   = 7

local function LookupWord(w)
    local dst = TranslationStore[w]
    if dst then return dst end

    -- "tank+healer": translate the parts around the "+" one by one
    if w:find("+", 1, true) then
        local res, i, hit = {}, 1, false
        while i <= #w do
            local j = w:find("+", i, true) or (#w + 1)
            local piece = w:sub(i, j - 1)
            if piece ~= "" then
                local d = TranslationStore[piece]
                if d then hit = true; res[#res + 1] = d else res[#res + 1] = piece end
            end
            if j <= #w then res[#res + 1] = "+" end
            i = j + 1
        end
        if hit then return table.concat(res) end
        return nil
    end

    local stem = w:match("^(.-)'s$")
    if stem and #stem >= 3 and TranslationStore[stem] then
        return TranslationStore[stem]
    end

    if #w > 4 and w:sub(-1) == "s" and w:sub(-2) ~= "ss" then
        stem = w:match("^(.-)ies$")
        if stem and #stem >= 2 and TranslationStore[stem .. "y"] then
            return TranslationStore[stem .. "y"]
        end
        stem = w:match("^(.-)es$")
        if stem and #stem >= 3 and TranslationStore[stem] then
            return TranslationStore[stem]
        end
        stem = w:sub(1, -2)
        if #stem >= 3 and TranslationStore[stem] then
            return TranslationStore[stem]
        end
    end
    return nil
end

local function TranslateTextPart(part)
    local lead, body, trail = part:match("^([%s%p]*)(.-)([%s%p]*)$")
    if not body or body == "" or tonumber(body) then return nil end

    -- 1) whole text part matches a stored phrase
    local whole = TranslationStore[Utf8Lower(body)]
    if whole then
        return lead .. whole .. trail
    end

    if not ConfigOptions.wordByWord then return nil end

    -- 2) tokenize
    local list, pos, pre = {}, 1, ""
    while true do
        local s, e = body:find(WORD_PATTERN, pos)
        if not s then break end
        if #list == 0 and s > 1 then pre = body:sub(1, s - 1) end
        local nextS = body:find(WORD_PATTERN, e + 1)
        local word = body:sub(s, e)
        list[#list + 1] = {
            w   = word,
            l   = Utf8Lower(word),
            sep = body:sub(e + 1, (nextS or (#body + 1)) - 1),
        }
        pos = e + 1
    end
    if #list == 0 then return nil end

    -- 3) greedy longest phrase first
    local out, found, i, count = {}, false, 1, #list
    while i <= count do
        local matched = false
        for n = math.min(MAX_PHRASE, count - i + 1), 1, -1 do
            local ok = true
            local keys = {}
            for k = i, i + n - 1 do
                keys[#keys + 1] = list[k].l
                if k < i + n - 1 and not list[k].sep:match("^%s+$") then
                    ok = false
                    break
                end
            end
            if ok and not (n == 1 and tonumber(keys[1])) then
                local dst
                if n == 1 then
                    dst = LookupWord(keys[1])
                else
                    dst = TranslationStore[table.concat(keys, " ")]
                end
                if dst then
                    out[#out + 1] = dst .. list[i + n - 1].sep
                    i = i + n
                    matched, found = true, true
                    break
                end
            end
        end
        if not matched then
            out[#out + 1] = list[i].w .. list[i].sep
            i = i + 1
        end
    end

    if not found then return nil end
    return lead .. pre .. table.concat(out) .. trail
end

local ESCAPES = { "|c", "|r", "|H", "|h", "|T", "|t", "|A", "|a", "|K", "|k", "|n" }
local function EscapesPreserved(a, b)
    for _, e in ipairs(ESCAPES) do
        local _, ca = a:gsub(e, "")
        local _, cb = b:gsub(e, "")
        if ca ~= cb then return false end
    end
    return true
end

-- Translates a full chat message. Links & co. are passed through untouched.
local function TranslateMessage(msg)
    local cached = TranslationCache[msg]
    if cached ~= nil then
        return cached or nil
    end

    local out, changed = {}, false
    for _, seg in ipairs(SplitMessage(msg)) do
        if seg.protected then
            out[#out + 1] = seg.text
        else
            local t = TranslateTextPart(NormalizeSpaces(seg.text))
            if t then
                out[#out + 1] = t
                changed = true
            else
                out[#out + 1] = seg.text
            end
        end
    end

    local result = changed and table.concat(out) or nil
    -- safety net: every escape sequence of the original must still be there, otherwise colours
    -- would bleed or links would stop working - in that case the message is left untouched
    if result and not EscapesPreserved(msg, result) then result = nil end
    if CountEntries(TranslationCache) > CACHE_LIMIT then wipe(TranslationCache) end
    TranslationCache[msg] = result or false
    return result
end

---------------------------------------------------------
-- Prefix builder
---------------------------------------------------------
local function BuildPrefix(lang, hasTranslation)
    if hasTranslation then
        return GetLanguageIcon("russian") .. " |cFF4ADE80перевод|r  "
    end

    if not ConfigOptions.showLanguageTag or ConfigOptions.prefixStyle == "none" then
        return ""
    end

    local icon = GetLanguageIcon(lang)
    if icon == "" then return "" end

    if ConfigOptions.prefixStyle == "word" then
        return icon .. " |cFF9AA0A6" .. lang:upper() .. "|r  "
    end
    return icon .. " |cFF9AA0A6" .. (LANG_SHORT[lang] or "") .. "|r  "
end

---------------------------------------------------------
-- Chat filter
---------------------------------------------------------
local function ShouldTranslateEvent(event)
    if event == "CHAT_MSG_CHANNEL" then
        return ConfigOptions.channelTranslation
    end
    return ConfigOptions.globalTranslation
end

local function ChatFilter(self, event, message, sender, ...)
    if issecret(message) then return false end
    if type(message) ~= "string" or message == "" then return false end
    if not ShouldTranslateEvent(event) then return false end

    -- Detection works on the plain text only: links never influence the result
    local lang = DetectLanguage(message)
    if not lang then
        return false -- nothing but links / symbols
    end

    if lang == "english" or lang == "unknown" then
        local translation = ConfigOptions.translateEnglish and TranslateMessage(message) or nil
        if translation then
            return false, BuildPrefix(lang, true) .. translation, sender, ...
        end
        if lang == "english" then
            local prefix = BuildPrefix(lang, false)
            if prefix ~= "" then
                return false, prefix .. message, sender, ...
            end
        end
        return false
    end

    local prefix = BuildPrefix(lang, false)
    if prefix == "" then return false end
    return false, prefix .. message, sender, ...
end

local function SafeChatFilter(...)
    local function finish(ok, ...)
        if not ok then return false end
        return ...
    end
    return finish(pcall(ChatFilter, ...))
end

---------------------------------------------------------
-- Register / unregister chat filters
---------------------------------------------------------
local FILTER_EVENTS = {
    "CHAT_MSG_CHANNEL",
    "CHAT_MSG_SAY",
    "CHAT_MSG_YELL",
    "CHAT_MSG_PARTY",
    "CHAT_MSG_PARTY_LEADER",
    "CHAT_MSG_RAID",
    "CHAT_MSG_RAID_LEADER",
    "CHAT_MSG_WHISPER",
    "CHAT_MSG_INSTANCE_CHAT",
    "CHAT_MSG_INSTANCE_CHAT_LEADER",
    "CHAT_MSG_RAID_WARNING",
}

-- WoW Forever / Mainline 12.x: the helpers live in ChatFrameUtil; the old
-- globals are kept as a fallback for clients that still ship them.
local function AddFilter(ev)
    if ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter then
        ChatFrameUtil.AddMessageEventFilter(ev, SafeChatFilter)
    elseif ChatFrame_AddMessageEventFilter then
        ChatFrame_AddMessageEventFilter(ev, SafeChatFilter)
    end
end

local function RemoveFilter(ev)
    if ChatFrameUtil and ChatFrameUtil.RemoveMessageEventFilter then
        ChatFrameUtil.RemoveMessageEventFilter(ev, SafeChatFilter)
    elseif ChatFrame_RemoveMessageEventFilter then
        ChatFrame_RemoveMessageEventFilter(ev, SafeChatFilter)
    end
end

local function RegisterFilters()
    for _, ev in ipairs(FILTER_EVENTS) do AddFilter(ev) end
end

local function UnregisterFilters()
    for _, ev in ipairs(FILTER_EVENTS) do RemoveFilter(ev) end
end

---------------------------------------------------------
-- Slash commands
---------------------------------------------------------
SLASH_ZCHAT_GLOBAL1 = "/achat"
SlashCmdList["ZCHAT_GLOBAL"] = function()
    ConfigOptions.globalTranslation = not ConfigOptions.globalTranslation
    Print("Личные чаты " .. (ConfigOptions.globalTranslation and "|cFF4ADE80включены|r" or "|cFFFF5555выключены|r"))
end

SLASH_ZCHAT_PUBLIC1 = "/gchat"
SlashCmdList["ZCHAT_PUBLIC"] = function()
    ConfigOptions.channelTranslation = not ConfigOptions.channelTranslation
    Print("Публичные каналы " .. (ConfigOptions.channelTranslation and "|cFF4ADE80включены|r" or "|cFFFF5555выключены|r"))
end

SLASH_ZCHAT_OPTIONS1 = "/zchat"
SlashCmdList["ZCHAT_OPTIONS"] = function()
    if Settings and Settings.OpenToCategory and SETTINGS_CATEGORY_ID then
        Settings.OpenToCategory(SETTINGS_CATEGORY_ID)
    elseif InterfaceOptionsFrame_OpenToCategory then
        InterfaceOptionsFrame_OpenToCategory("ZamestoTV Chat Translator")
        InterfaceOptionsFrame_OpenToCategory("ZamestoTV Chat Translator")
    end
end

SLASH_ZCHAT_CLEARCACHE1 = "/zchatcache"
SlashCmdList["ZCHAT_CLEARCACHE"] = function()
    ClearCaches()
    Print("Кеш очищен")
end

---------------------------------------------------------
-- Settings UI  (flat / modern look, textures only => works on every client)
---------------------------------------------------------
local C = {
    card    = { 0.115, 0.120, 0.150, 0.92 },
    inset   = { 0.060, 0.062, 0.080, 0.95 },
    line    = { 1, 1, 1, 0.07 },
    accent  = { 0.30, 0.72, 1.00 },
    off     = { 0.27, 0.28, 0.33 },
    btn     = { 0.20, 0.22, 0.28, 1 },
    btnHot  = { 0.27, 0.30, 0.38, 1 },
    muted   = { 0.60, 0.63, 0.68 },
}

local function Fill(frame, layer, c, a)
    local t = frame:CreateTexture(nil, layer or "BACKGROUND")
    t:SetColorTexture(c[1], c[2], c[3], a or c[4] or 1)
    return t
end

local function CreateSwitch(parent, get)
    local sw = CreateFrame("Frame", nil, parent)
    sw:SetSize(40, 20)

    sw.track = Fill(sw, "BACKGROUND", C.off)
    sw.track:SetAllPoints()

    sw.knob = sw:CreateTexture(nil, "ARTWORK")
    sw.knob:SetColorTexture(1, 1, 1, 1)
    sw.knob:SetSize(14, 14)

    sw.pos, sw.target = 0, 0

    function sw:Apply()
        local p = self.pos
        self.knob:ClearAllPoints()
        self.knob:SetPoint("LEFT", self, "LEFT", 3 + p * 20, 0)
        self.track:SetColorTexture(
            C.off[1] + (C.accent[1] - C.off[1]) * p,
            C.off[2] + (C.accent[2] - C.off[2]) * p,
            C.off[3] + (C.accent[3] - C.off[3]) * p, 1)
    end

    function sw:Refresh(instant)
        self.target = get() and 1 or 0
        if instant then
            self.pos = self.target
            self:Apply()
        end
    end

    sw:SetScript("OnUpdate", function(self, elapsed)
        if self.pos == self.target then return end
        local step = elapsed * 9
        if self.pos < self.target then
            self.pos = math.min(self.target, self.pos + step)
        else
            self.pos = math.max(self.target, self.pos - step)
        end
        self:Apply()
    end)

    sw:Refresh(true)
    return sw
end

local function CreateFlatButton(parent, text, width, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width, 26)
    b.bg = Fill(b, "BACKGROUND", C.btn)
    b.bg:SetAllPoints()
    b.label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    b.label:SetPoint("CENTER")
    b.label:SetText(text)
    b:SetScript("OnEnter", function(self) self.bg:SetColorTexture(unpack(C.btnHot)) end)
    b:SetScript("OnLeave", function(self) self.bg:SetColorTexture(unpack(C.btn)) end)
    b:SetScript("OnMouseDown", function(self) self.label:SetPoint("CENTER", 0, -1) end)
    b:SetScript("OnMouseUp",   function(self) self.label:SetPoint("CENTER", 0, 0) end)
    b:SetScript("OnClick", onClick)
    return b
end

local ROW_H = 44

-- A card (section) with an accent bar and a title
local function CreateCard(parent, prev, title)
    local card = CreateFrame("Frame", nil, parent)
    if prev then
        card:SetPoint("TOPLEFT",  prev, "BOTTOMLEFT",  0, -12)
        card:SetPoint("TOPRIGHT", prev, "BOTTOMRIGHT", 0, -12)
    end

    card.bg = Fill(card, "BACKGROUND", C.card)
    card.bg:SetAllPoints()

    local bar = Fill(card, "BORDER", C.accent, 1)
    bar:SetPoint("TOPLEFT")
    bar:SetPoint("BOTTOMLEFT")
    bar:SetWidth(3)

    local t = card:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    t:SetPoint("TOPLEFT", 16, -12)
    t:SetText(title)
    t:SetTextColor(C.accent[1], C.accent[2], C.accent[3])

    card.y = 38
    card.refreshers = {}
    card:SetHeight(card.y + 8)
    return card
end

local function GrowCard(card, h)
    card.y = card.y + h
    card:SetHeight(card.y + 8)
end

local function AddDivider(card)
    local d = Fill(card, "BORDER", C.line)
    d:SetPoint("TOPLEFT", 16, -(card.y))
    d:SetPoint("TOPRIGHT", -16, -(card.y))
    d:SetHeight(1)
end

local function AddLabels(row, label, desc, rightAnchor)
    local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    fs:SetPoint("TOPLEFT", 16, -6)
    fs:SetPoint("RIGHT", rightAnchor, "LEFT", -16, 0)
    fs:SetJustifyH("LEFT")
    fs:SetText(label)

    if desc then
        local d = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        d:SetPoint("TOPLEFT", fs, "BOTTOMLEFT", 0, -2)
        d:SetPoint("RIGHT", rightAnchor, "LEFT", -16, 0)
        d:SetJustifyH("LEFT")
        d:SetWordWrap(true)
        d:SetText(desc)
    end
end

local function AddToggle(card, label, desc, get, set)
    if card.y > 38 then AddDivider(card) end

    local row = CreateFrame("Button", nil, card)
    row:SetPoint("TOPLEFT", 0, -card.y)
    row:SetPoint("TOPRIGHT", 0, -card.y)
    row:SetHeight(ROW_H)
    Fill(row, "HIGHLIGHT", { 1, 1, 1 }, 0.04):SetAllPoints()

    local sw = CreateSwitch(row, get)
    sw:SetPoint("RIGHT", -16, 0)
    AddLabels(row, label, desc, sw)

    row:SetScript("OnClick", function()
        set(not get())
        sw:Refresh()
    end)

    card.refreshers[#card.refreshers + 1] = function() sw:Refresh(true) end
    GrowCard(card, ROW_H)
end

-- Segmented selector: options = { {value, text}, ... }
local function AddSegmented(card, label, desc, options, get, set)
    if card.y > 38 then AddDivider(card) end

    local row = CreateFrame("Frame", nil, card)
    row:SetPoint("TOPLEFT", 0, -card.y)
    row:SetPoint("TOPRIGHT", 0, -card.y)
    row:SetHeight(ROW_H)

    local segW = 86
    local holder = CreateFrame("Frame", nil, row)
    holder:SetSize(segW * #options, 24)
    holder:SetPoint("RIGHT", -16, 0)
    Fill(holder, "BACKGROUND", C.inset):SetAllPoints()

    AddLabels(row, label, desc, holder)

    local buttons = {}
    local function Refresh()
        local cur = get()
        for _, b in ipairs(buttons) do
            local active = (b.value == cur)
            if active then
                b.bg:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
                b.label:SetTextColor(0.05, 0.07, 0.10)
            else
                b.bg:SetColorTexture(0, 0, 0, 0)
                b.label:SetTextColor(0.85, 0.87, 0.90)
            end
        end
    end

    for i, opt in ipairs(options) do
        local b = CreateFrame("Button", nil, holder)
        b:SetSize(segW - 2, 20)
        b:SetPoint("LEFT", 1 + (i - 1) * segW, 0)
        b.value = opt[1]
        b.bg = Fill(b, "ARTWORK", { 0, 0, 0, 0 })
        b.bg:SetAllPoints()
        b.label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        b.label:SetPoint("CENTER")
        b.label:SetText(opt[2])
        b:SetScript("OnClick", function(self)
            set(self.value)
            Refresh()
        end)
        buttons[#buttons + 1] = b
    end

    Refresh()
    card.refreshers[#card.refreshers + 1] = Refresh
    GrowCard(card, ROW_H)
    return Refresh
end

local function BuildOptionsPanel()
    if OPTIONS_BUILT then return end
    OPTIONS_BUILT = true

    local panel = CreateFrame("Frame")
    panel.name = "ZamestoTV Chat Translator"

    -- Scrollable canvas (so the panel fits any window size)
    local scroll = CreateFrame("ScrollFrame", nil, panel)
    scroll:SetPoint("TOPLEFT", 0, 0)
    scroll:SetPoint("BOTTOMRIGHT", 0, 0)

    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(600, 700)
    scroll:SetScrollChild(content)

    scroll:SetScript("OnSizeChanged", function(_, w) content:SetWidth(math.max(300, w)) end)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local range = self:GetVerticalScrollRange()
        local new = math.max(0, math.min(range, self:GetVerticalScroll() - delta * 40))
        self:SetVerticalScroll(new)
    end)

    -- Header ------------------------------------------------
    local header = CreateFrame("Frame", nil, content)
    header:SetPoint("TOPLEFT", 16, -16)
    header:SetPoint("TOPRIGHT", -16, -16)
    header:SetHeight(52)

    local title = header:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 0, 0)
    title:SetText("ZamestoTV Chat Translator")
    title:SetTextColor(1, 1, 1)

    local getMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local okV, version = pcall(getMeta, ADDON_NAME, "Version")
    if okV and version then
        local v = header:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        v:SetPoint("LEFT", title, "RIGHT", 8, -1)
        v:SetText("v" .. version)
    end

    local sub = header:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
    sub:SetText("/achat  ·  /gchat  ·  /zchat  ·  /zchatcache")

    local line = Fill(header, "ARTWORK", C.accent, 0.8)
    line:SetPoint("BOTTOMLEFT", 0, 0)
    line:SetPoint("BOTTOMRIGHT", 0, 0)
    line:SetHeight(2)

    -- Card 1: what to translate ------------------------------
    local c1 = CreateCard(content, header, "Что переводить")
    c1:ClearAllPoints()
    c1:SetPoint("TOPLEFT",  header, "BOTTOMLEFT",  0, -14)
    c1:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, -14)

    AddToggle(c1,
        "Личные чаты",
        "Say, группа, рейд, шёпот, instance и т. п.",
        function() return ConfigOptions.globalTranslation end,
        function(v) ConfigOptions.globalTranslation = v end)

    AddToggle(c1,
        "Публичные каналы",
        "Торговля, общий, поиск группы (CHAT_MSG_CHANNEL).",
        function() return ConfigOptions.channelTranslation end,
        function(v) ConfigOptions.channelTranslation = v end)

    AddToggle(c1,
        "Перевод по словам и фразам",
        "Если целая фраза не найдена, переводятся отдельные слова и короткие фразы.",
        function() return ConfigOptions.wordByWord end,
        function(v) ConfigOptions.wordByWord = v; ClearCaches() end)

    AddToggle(c1,
        "Переводить английский",
        "Словарь английский → русский. Ссылки на предметы и заклинания не затрагиваются.",
        function() return ConfigOptions.translateEnglish end,
        function(v) ConfigOptions.translateEnglish = v; ClearCaches() end)

    -- Card 2: look -------------------------------------------
    local c2 = CreateCard(content, c1, "Отображение")

    local previewRefresh
    AddToggle(c2,
        "Показывать язык сообщения",
        "Флаг и код языка перед сообщением.",
        function() return ConfigOptions.showLanguageTag end,
        function(v) ConfigOptions.showLanguageTag = v; if previewRefresh then previewRefresh() end end)

    AddSegmented(c2,
        "Стиль тега",
        "Как подписывать язык.",
        { { "short", "DEU" }, { "word", "GERMAN" }, { "none", "Скрыть" } },
        function() return ConfigOptions.prefixStyle end,
        function(v) ConfigOptions.prefixStyle = v; if previewRefresh then previewRefresh() end end)

    -- live preview
    do
        local box = CreateFrame("Frame", nil, c2)
        box:SetPoint("TOPLEFT", 16, -(c2.y + 4))
        box:SetPoint("TOPRIGHT", -16, -(c2.y + 4))
        box:SetHeight(58)
        Fill(box, "BACKGROUND", C.inset):SetAllPoints()

        local cap = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        cap:SetPoint("TOPLEFT", 8, -6)
        cap:SetText("Предпросмотр")

        local l1 = box:CreateFontString(nil, "OVERLAY", "ChatFontNormal")
        l1:SetPoint("TOPLEFT", cap, "BOTTOMLEFT", 0, -4)
        l1:SetJustifyH("LEFT")
        local l2 = box:CreateFontString(nil, "OVERLAY", "ChatFontNormal")
        l2:SetPoint("TOPLEFT", l1, "BOTTOMLEFT", 0, -2)
        l2:SetJustifyH("LEFT")

        previewRefresh = function()
            l1:SetText(BuildPrefix("german", false) .. "Hallo zusammen, suche Gruppe für Dungeon")
            l2:SetText(BuildPrefix("english", true) .. "привет всем, ищу танка")
        end
        previewRefresh()

        c2.refreshers[#c2.refreshers + 1] = previewRefresh
        GrowCard(c2, 66)
    end

    -- Card 3: maintenance ------------------------------------
    local c3 = CreateCard(content, c2, "Служебное")

    local stats = c3:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    stats:SetPoint("TOPRIGHT", -16, -14)
    local function RefreshStats()
        stats:SetText(string.format("Переводов: %d   ·   в кеше: %d",
            translationCount, CountEntries(TranslationCache) + CountEntries(LangCache)))
    end
    RefreshStats()
    c3.refreshers[#c3.refreshers + 1] = RefreshStats

    local b1 = CreateFlatButton(c3, "Очистить кеш", 150, function()
        ClearCaches()
        RefreshStats()
        Print("Кеш очищен")
    end)
    b1:SetPoint("TOPLEFT", 16, -c3.y)

    local b2 = CreateFlatButton(c3, "Перезагрузить переводы", 190, function()
        InitializeTranslations()
        ClearCaches()
        RefreshStats()
    end)
    b2:SetPoint("LEFT", b1, "RIGHT", 10, 0)
    GrowCard(c3, 34)

    -- refresh every card whenever the panel is shown
    panel:SetScript("OnShow", function()
        for _, card in ipairs({ c1, c2, c3 }) do
            for _, fn in ipairs(card.refreshers) do fn() end
        end
    end)

    content:SetHeight(16 + 52 + 14 + c1:GetHeight() + 12 + c2:GetHeight() + 12 + c3:GetHeight() + 24)

    if Settings and Settings.RegisterCanvasLayoutCategory then
        local category = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
        Settings.RegisterAddOnCategory(category)
        if category then
            if category.GetID then
                SETTINGS_CATEGORY_ID = category:GetID()
            elseif category.ID then
                SETTINGS_CATEGORY_ID = category.ID
            end
        end
    else
        InterfaceOptions_AddCategory(panel)
    end
end

---------------------------------------------------------
-- Init
---------------------------------------------------------
local init = CreateFrame("Frame")
init:RegisterEvent("PLAYER_LOGIN")
init:SetScript("OnEvent", function()
    InitializeSavedVariables()
    InitializeTranslations()
    ClearCaches()
    UnregisterFilters()
    RegisterFilters()
    BuildOptionsPanel()
end)