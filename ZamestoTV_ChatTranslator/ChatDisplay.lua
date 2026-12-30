-- Incoming chat: the original line stays, the translation goes with it.
-- Short messages: translation on a second line. Long ones: a clickable [translation] link.
local API = ZamestoTV_Chat
local T = API.T
local Display = {}
ZamestoTV_Display = Display

local LINK_PREFIX = "addon:ZamestoTV_ChatTranslator:"
local COLORS = { chat = "", green = "|cff4ade80", grey = "|cff9aa0a6" }
local KEEP = 200                      -- clickable long messages remembered

local links, idByKey, nextId = {}, {}, 0
local sent, sentOrder = {}, {}        -- own translated messages -> what was typed

-- direction "ruen" or "enru"; returns nil when nothing could be translated
function Display.Translate(text, dir)
    if dir == "enru" then return API.TranslateEnRu(text) end
    local engine = ZamestoTV_RuEn
    if not engine then return nil end
    local ok, plain = pcall(engine.Translate, text)
    if not ok or not plain or plain == "" or plain == text then return nil end
    if not API.EscapesPreserved(text, plain) then return nil end
    return plain
end

function Display.RememberSent(final, typed)
    if not sent[final] then sentOrder[#sentOrder + 1] = final end
    sent[final] = typed
    if #sentOrder > 50 then sent[table.remove(sentOrder, 1)] = nil end
end

-- visible characters (not bytes, links count as their label)
local function VisibleLength(s)
    s = s:gsub("|H.-|h(.-)|h", "%1"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[%w_%.%-]+:", ""):gsub("|r", "")
    local _, n = s:gsub("[^\128-\191]", "")
    return n
end

local function Paint(text)
    local color = COLORS[ConfigOptions.translationColor] or COLORS.green
    if color == "" then return text end
    -- a link's own |r would reset the colour, so set it again after each one
    text = text:gsub("|([|r])", function(c) if c == "r" then return "|r" .. color end return "||" end)
    return color .. text .. "|r"
end

local function Register(key, message, dir)
    local id = idByKey[key]
    if id and links[id] and links[id].text == message then return id end
    nextId = nextId + 1
    links[nextId] = { text = message, dir = dir, key = key }
    idByKey[key] = nextId
    local old = links[nextId - KEEP]
    if old then
        if idByKey[old.key] == nextId - KEEP then idByKey[old.key] = nil end
        links[nextId - KEEP] = nil
    end
    return nextId
end

function Display.Compose(message, lang, prefix, guid, lineID)
    local shown = prefix .. message
    local translation, dir, own

    if UnitGUID and guid == UnitGUID("player") and sent[message] then
        translation, own = sent[message], true
        dir = translation:find("[\208\209]") and "ruen" or "enru"   -- the direction it was sent
    else
        if lang == "russian" and ConfigOptions.incomingRuEn then
            dir = "ruen"
        elseif (lang == "english" or lang == "unknown") and ConfigOptions.translateEnglish then
            dir = "enru"
        else
            return shown
        end
        translation = Display.Translate(message, dir)
    end
    if not translation then return shown end

    local limit = tonumber(ConfigOptions.longLimit) or 120
    if not own and ConfigOptions.longMode == "link" and VisibleLength(message) > limit then
        local id = Register(lineID or message, message, dir)
        return shown .. " |cff4db8ff|H" .. LINK_PREFIX .. id .. "|h["
            .. T("перевод", "translation") .. "]|h|r"
    end

    local marker = API.Marker((dir == "ruen") ~= (own == true) and "english" or "russian")
    return shown .. "|n » " .. (marker ~= "" and marker .. " " or "") .. Paint(translation)
end

if EventRegistry then
    EventRegistry:RegisterCallback("SetItemRef", function(_, link)
        if type(link) ~= "string" or link:sub(1, #LINK_PREFIX) ~= LINK_PREFIX then return end
        local entry = links[tonumber(link:sub(#LINK_PREFIX + 1))]
        if entry then
            ZamestoTV_OpenTranslator(entry.text, entry.dir)
        else
            API.Print(T("Это сообщение уже забыто, откройте окно копирования.",
                        "That message is no longer stored; use the copy window."))
        end
    end, Display)
end
