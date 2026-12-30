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
local FormsStore = {}          -- English word forms -> Russian form (RussianTranslationForms)


-- Midnight (12.0+): chat payloads can be "secret" values in restricted
-- situations. Such strings must not be inspected or modified.
local issecret = issecretvalue or function() return false end

-- Interface language: "ru", "en" or "auto" (follow the game client). Read at call
-- time, so a change in the settings applies without a reload.
local function IsRussian()
    local lang = ConfigOptions and ConfigOptions.uiLang
    if lang == "ru" then return true end
    if lang == "en" then return false end
    return GetLocale() == "ruRU"
end

local function T(ru, en) return IsRussian() and ru or en end

local languageListeners = {}
local function OnLanguageChanged(fn) languageListeners[#languageListeners + 1] = fn end

local function SetLanguage(lang)
    ConfigOptions.uiLang = lang
    for _, fn in ipairs(languageListeners) do
        local ok, err = pcall(fn)
        if not ok then geterrorhandler()(err) end
    end
end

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
    DEFAULT_CHAT_FRAME:AddMessage("|cFF4DB8FF" .. T("Переводчик чата", "Chat Translator") .. "|r " .. msg)
end

---------------------------------------------------------
-- SavedVariables initialization
---------------------------------------------------------
local function InitializeSavedVariables()
    if ConfigOptions.globalTranslation  == nil then ConfigOptions.globalTranslation  = true  end
    if ConfigOptions.channelTranslation == nil then ConfigOptions.channelTranslation = true  end
    if ConfigOptions.wordByWord         == nil then ConfigOptions.wordByWord         = true  end
    if ConfigOptions.translateEnglish   == nil then ConfigOptions.translateEnglish   = (GetLocale() == "ruRU") end
    if ConfigOptions.russianGrammar     == nil then ConfigOptions.russianGrammar     = true  end
    if ConfigOptions.showLanguageTag    == nil then ConfigOptions.showLanguageTag    = true  end

    local ps = ConfigOptions.prefixStyle
    if ps ~= "short" and ps ~= "word" and ps ~= "none" then
        -- "short" => DEU, "word" => GERMAN, "none" => no tag (unless translated)
        ConfigOptions.prefixStyle = "short"
    end

    local ru = GetLocale() == "ruRU"
    local defaults = {
        enabled = true, incomingRuEn = not ru, outgoing = "off", showIndicator = true,
        appendOriginal = false, showFlags = true, showTags = true, longMode = "link", longLimit = 120, translationColor = "green",
        showMinimap = true,
    }
    for k, v in pairs(defaults) do
        if ConfigOptions[k] == nil then ConfigOptions[k] = v end
    end
    if ConfigOptions.prefixStyle == "none" then          -- old "hide" choice
        ConfigOptions.prefixStyle, ConfigOptions.showLanguageTag = "short", false
    end
    ConfigOptions.chats = ConfigOptions.chats or {}
    if ConfigOptions.uiLang == nil then ConfigOptions.uiLang = "auto" end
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
    portuguese = "POR", italian = "ITA",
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

-- Unusual space-like characters (no-break, thin, zero-width, ideographic spaces, "▯" boxes, ...) are
-- turned into ordinary spaces / removed, so words are split correctly and no empty boxes are shown.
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
--  * words are scored per language; words shared between languages
--    ("como", "con", "una", ...) split their point between them
--  * accented letters add extra evidence
--  * ties / weak evidence => "unknown" (no wrong flag is shown)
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
        Print("|cFFFF5555" .. T("Ошибка загрузки переводов", "Failed to load translations") .. "|r")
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

    FormsStore = (type(RussianTranslationForms) == "table") and RussianTranslationForms or {}
    for _ in pairs(FormsStore) do count = count + 1 end

    -- the grammar module reads the same dictionaries
    if ZamestoTV_RuGrammar and ZamestoTV_RuGrammar.SetSources then
        ZamestoTV_RuGrammar.SetSources(function(w) return TranslationStore[w] end,
                                       function(w) return FormsStore[w] end)
    end

    translationCount = count
    Print(T("Загружено переводов: ", "Translations loaded: ") .. "|cFF4ADE80" .. count .. "|r")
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

-- Single-word lookup with a conservative fallback for English plurals and
-- possessives ("guys's", "parties", "boxes", "players"): the stem must be
-- at least 3 letters long and present in the dictionary.
local function LookupWord(w)
    local dst = TranslationStore[w] or FormsStore[w]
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

-- keeps a capital first letter: "Kill the boss" -> "Убей босса"
local function UpperFirstCyr(res, body)
    if not body:find("^%u") then return res end
    local b1, b2 = res:byte(1, 2)
    if b1 == 208 and b2 and b2 >= 176 and b2 <= 191 then return string.char(208, b2 - 32) .. res:sub(3) end
    if b1 == 209 and b2 and b2 >= 128 and b2 <= 143 then return string.char(208, b2 + 32) .. res:sub(3) end
    if b1 == 209 and b2 == 145 then return "Ё" .. res:sub(3) end
    return res
end

local function TranslateTextPart(part)
    local lead, body, trail = part:match("^([%s%p]*)(.-)([%s%p]*)$")
    if not body or body == "" or tonumber(body) then return nil end

    local grammarOn = ConfigOptions.russianGrammar ~= false and ZamestoTV_RuGrammar ~= nil
                      and ZamestoTV_RuGrammar.IsReady()

    -- 1) whole text part matches a stored phrase
    local lowered = Utf8Lower(body)
    local whole = TranslationStore[lowered]
    if whole and grammarOn and ZamestoTV_RuGrammar.SkipPhrase(lowered) then whole = nil end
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
            l   = (Utf8Lower(word):gsub("\226\128\153", "'")),     -- typographic apostrophe
            sep = body:sub(e + 1, (nextS or (#body + 1)) - 1),
        }
        pos = e + 1
    end
    if #list == 0 then return nil end

    -- 3) greedy longest phrase first
    local out, units, found, i, count = {}, {}, false, 1, #list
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
                    local pk = table.concat(keys, " ")
                    dst = TranslationStore[pk]
                    if dst and grammarOn and ZamestoTV_RuGrammar.SkipPhrase(pk) then dst = nil end
                end
                if dst then
                    local last = list[i + n - 1]
                    out[#out + 1] = dst .. last.sep
                    if n == 1 then
                        units[#units + 1] = { en = keys[1], raw = list[i].w, dst = dst, sep = last.sep }
                    else
                        units[#units + 1] = { phrase = true, dst = dst, sep = last.sep }
                    end
                    i = i + n
                    matched, found = true, true
                    break
                end
            end
        end
        if not matched then
            out[#out + 1] = list[i].w .. list[i].sep
            units[#units + 1] = { en = list[i].l, raw = list[i].w, sep = list[i].sep }
            i = i + 1
        end
    end

    if not found then return nil end

    -- 4) Russian grammar: cases, agreement, conjugation (falls back to the plain word-by-word text)
    local result
    if grammarOn then
        local ok, res = pcall(ZamestoTV_RuGrammar.Run, units)
        if ok and type(res) == "string" and res ~= "" then
            result = UpperFirstCyr(res, body)
        end
    end
    return lead .. pre .. (result or table.concat(out)) .. trail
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
-- Language marker: flag and/or text tag
---------------------------------------------------------
local function Marker(lang)
    local icon = GetLanguageIcon(lang)
    if not ConfigOptions.showLanguageTag or icon == "" then return "" end
    local parts = {}
    if ConfigOptions.showFlags ~= false then parts[#parts + 1] = icon end
    if ConfigOptions.showTags ~= false then
        local tag = ConfigOptions.prefixStyle == "word" and lang:upper()
            or LANG_SHORT[lang] or T("РУС", "RUS")
        parts[#parts + 1] = "|cFF9AA0A6" .. tag .. "|r"
    end
    return table.concat(parts, " ")
end

local function BuildPrefix(lang)
    local marker = Marker(lang)
    return marker == "" and "" or marker .. " "
end

---------------------------------------------------------
-- Chat filter
---------------------------------------------------------
local CHAT_GROUP = {
    CHAT_MSG_SAY = "say", CHAT_MSG_YELL = "say",
    CHAT_MSG_PARTY = "party", CHAT_MSG_PARTY_LEADER = "party",
    CHAT_MSG_RAID = "raid", CHAT_MSG_RAID_LEADER = "raid", CHAT_MSG_RAID_WARNING = "raid",
    CHAT_MSG_INSTANCE_CHAT = "instance", CHAT_MSG_INSTANCE_CHAT_LEADER = "instance",
    CHAT_MSG_GUILD = "guild", CHAT_MSG_OFFICER = "guild",
    CHAT_MSG_WHISPER = "whisper",
}

local function ShouldTranslateEvent(event)
    if ConfigOptions.enabled == false then return false end
    if event == "CHAT_MSG_CHANNEL" then
        return ConfigOptions.channelTranslation
    end
    if ConfigOptions.chats and ConfigOptions.chats[CHAT_GROUP[event]] == false then return false end
    return ConfigOptions.globalTranslation
end

-- Mandatory: only messages written by players. Server notices such as "<zone> is under attack!"
-- arrive through the same channel event, but carry no player GUID. Unknown = not a player.
local function IsFromPlayer(sender, guid)
    if issecret(sender) or issecret(guid) then return false end
    if type(sender) ~= "string" or sender == "" then return false end
    return type(guid) == "string" and guid:sub(1, 7) == "Player-"
end

local function ChatFilter(self, event, message, sender, ...)
    -- Midnight (12.x): in restricted content chat text is a "secret value"; any
    -- string operation on it raises an error, so it is left to Blizzard.
    if issecret(message) then return false end
    if type(message) ~= "string" or message == "" then return false end
    if not ShouldTranslateEvent(event) then return false end

    local lineID, guid = select(9, ...)     -- payload arguments 11 and 12
    if not IsFromPlayer(sender, guid) then return false end

    -- Detection works on the plain text only: links never influence the result
    local lang = DetectLanguage(message)
    if not lang then
        return false -- nothing but links / symbols
    end

    local clean = NormalizeSpaces(message)
    local out = ZamestoTV_Display.Compose(clean, lang, BuildPrefix(lang), guid, lineID)
    if out == message then return false end
    return false, out, sender, ...
end

-- A chat filter that errors can break the whole chat window, so the real filter
-- runs under pcall: on any unexpected error the message is simply shown as is.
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
    "CHAT_MSG_GUILD",
    "CHAT_MSG_OFFICER",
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
    Print(T("Личные чаты: ", "Private chats: ") .. (ConfigOptions.globalTranslation and "|cFF4ADE80ON|r" or "|cFFFF5555OFF|r"))
end

SLASH_ZCHAT_PUBLIC1 = "/gchat"
SlashCmdList["ZCHAT_PUBLIC"] = function()
    ConfigOptions.channelTranslation = not ConfigOptions.channelTranslation
    Print(T("Публичные каналы: ", "Public channels: ") .. (ConfigOptions.channelTranslation and "|cFF4ADE80ON|r" or "|cFFFF5555OFF|r"))
end

local function IsLockdown()
    return C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() or false
end

local function OpenSettings()
    if InCombatLockdown and InCombatLockdown() then
        Print(T("Настройки нельзя открыть в бою.", "Settings cannot be opened in combat."))
    elseif Settings and Settings.OpenToCategory and ZamestoTV_Chat.categoryID then
        Settings.OpenToCategory(ZamestoTV_Chat.categoryID)
    end
end

SLASH_ZCHAT_OPTIONS1 = "/zchat"
SlashCmdList["ZCHAT_OPTIONS"] = OpenSettings

-- shared with ChatDisplay.lua, Outgoing.lua, Minimap.lua and Translator.lua
ZamestoTV_Chat = {
    T = T, IsRussian = IsRussian, SetLanguage = SetLanguage, OnLanguageChanged = OnLanguageChanged,
    TranslationCount = function() return translationCount end, Print = Print, OpenSettings = OpenSettings, IsLockdown = IsLockdown,
    TranslateEnRu = TranslateMessage, EscapesPreserved = EscapesPreserved, CleanSpaces = NormalizeSpaces, ClearCaches = ClearCaches,
}

SLASH_ZCHAT_CLEARCACHE1 = "/zchatcache"
SlashCmdList["ZCHAT_CLEARCACHE"] = function()
    ClearCaches()
    Print(T("Кеш очищен", "Cache cleared"))
end

ZamestoTV_Chat.Marker = Marker
ZamestoTV_Chat.Reload = function() InitializeTranslations(); ClearCaches() end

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
end)