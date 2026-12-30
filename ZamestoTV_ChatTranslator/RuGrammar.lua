local ADDON_NAME, ns = ...

local G = {}
ZamestoTV_RuGrammar = G

---------------------------------------------------------------------------
-- 1. Morphology access  (lemma -> forms)
---------------------------------------------------------------------------
-- noun forms     : 1-6 singular nom gen dat acc inst prep, 7-12 plural nom gen dat acc inst prep
-- adjective forms: 1-6 masc, 7-12 fem, 13-18 neut, 19-24 plural (same case order),
--                  25-28 short m/f/n/pl, 29 comparative
-- verb forms     : 1 infinitive, 2-7 present/future 1sg 2sg 3sg 1pl 2pl 3pl, 8-11 past m f n pl,
--                  12-13 imperative sg / pl
local NOM, GEN, DAT, ACC, INST, PREP = 1, 2, 3, 4, 5, 6
local CASE_IDX = { nom = NOM, gen = GEN, dat = DAT, acc = ACC, inst = INST, prep = PREP }

local Morph = {}
G.Morph = Morph

local cache  = { N = {}, A = {}, V = {} }
local pcache = { N = {}, A = {}, V = {} }

local function Endings(kind, pid)
    local c = pcache[kind][pid]
    if c then return c end
    local s = ZamestoTV_RuMorph["P" .. kind][pid]
    c = {}
    local n = 0
    for e in (s .. "/"):gmatch("(.-)/") do n = n + 1; c[n] = e end
    pcache[kind][pid] = c
    return c
end

-- Returns a record {lemma, stem, ends, meta, partner} or nil
function Morph.Get(kind, lemma)
    local c = cache[kind][lemma]
    if c ~= nil then return c or nil end
    local M = ZamestoTV_RuMorph
    local s = M and M[kind] and M[kind][lemma]
    if not s then cache[kind][lemma] = false; return nil end
    local stem, pid, meta, partner = s:match("^(.-)|(%d+)|([^|]*)|?(.*)$")
    local rec = { lemma = lemma, stem = stem, ends = Endings(kind, tonumber(pid)), meta = meta, kind = kind }
    if partner and partner ~= "" then rec.partner = partner end
    if kind == "N" then
        rec.gender    = meta:sub(1, 1)
        rec.animate   = meta:find("a", 2, true) ~= nil
        rec.sgOnly    = meta:find("S", 2, true) ~= nil
        rec.plOnly    = meta:find("P", 2, true) ~= nil
    elseif kind == "V" then
        rec.perfective = meta:sub(1, 1) == "p"
    end
    cache[kind][lemma] = rec
    return rec
end

function Morph.Form(rec, idx)
    local e = rec.ends[idx]
    if not e or e == "~" then return nil end
    return rec.stem .. e
end

-- exposed for tests
G._NOM, G._GEN, G._DAT, G._ACC, G._INST, G._PREP = NOM, GEN, DAT, ACC, INST, PREP

---------------------------------------------------------------------------
-- 2. English side: word forms (killed -> kill + past, tanks -> tank + plural ...)
---------------------------------------------------------------------------
local IRR_VERB = {}
for pair in ("ate:eat beaten:beat became:become been:be began:begin begun:begin bent:bend bit:bite bitten:bite blew:blow blown:blow bore:bear borne:bear bought:buy bound:bind broke:break broken:break brought:bring built:build burned:burn came:come caught:catch chose:choose chosen:choose dealt:deal did:do done:do drank:drink drawn:draw drew:draw driven:drive drove:drive drunk:drink dug:dig eaten:eat fallen:fall fed:feed fell:fall felt:feel fled:flee flew:fly flown:fly forgave:forgive forgiven:forgive forgot:forget forgotten:forget fought:fight found:find froze:freeze frozen:freeze gave:give given:give gone:go got:get gotten:get grew:grow grown:grow had:have heard:hear held:hold hid:hide hidden:hide hung:hang kept:keep knew:know known:know laid:lay lain:lie lay:lie leaned:lean learned:learn led:lead left:leave lent:lend lost:lose made:make meant:mean met:meet overcame:overcome paid:pay ran:run rang:ring ridden:ride risen:rise rode:ride rose:rise rung:ring said:say sang:sing sank:sink sat:sit saw:see seen:see sent:send shaken:shake shone:shine shook:shake shot:shoot showed:show shown:show slept:sleep slid:slide sold:sell sought:seek spelled:spell spent:spend spoke:speak spoken:speak stole:steal stolen:steal stood:stand struck:strike stuck:stick stung:sting sung:sing sunk:sink swam:swim swept:sweep swore:swear sworn:swear swum:swim swung:swing taken:take taught:teach thought:think threw:throw thrown:throw told:tell took:take tore:tear torn:tear understood:understand was:be went:go wept:weep withdrawn:withdraw withdrew:withdraw woke:wake woken:wake won:win wore:wear worn:wear wound:wind written:write wrote:write"):gmatch("%S+") do
    local f, b = pair:match("^(.-):(.+)$")
    IRR_VERB[f] = b
end
local IRR_PLURAL = {
    men = "man", women = "woman", children = "child", people = "person", feet = "foot", teeth = "tooth",
    mice = "mouse", geese = "goose", oxen = "ox", knives = "knife", wives = "wife", lives = "life",
    leaves = "leaf", wolves = "wolf", halves = "half", shelves = "shelf", thieves = "thief",
    loaves = "loaf", calves = "calf", selves = "self", scarves = "scarf", lice = "louse", dice = "die",
}

local getStore  = function(w) return nil end     -- exact dictionary lookup (set by G.SetSources)
local getForms  = function(w) return nil end     -- explicit word forms table
function G.SetSources(store, forms)
    getStore = store or getStore
    getForms = forms or getForms
end

-- "killed" -> {{stem="kill", form="past"}, ...}; every candidate is verified against the dictionary later
local function Candidates(w)
    local c, n = {}, #w
    local function add(stem, form)
        if stem and #stem >= 2 and stem ~= w then c[#c + 1] = { stem = stem, form = form } end
    end
    if IRR_VERB[w] then add(IRR_VERB[w], "past") end
    if IRR_PLURAL[w] then add(IRR_PLURAL[w], "s") end
    if n > 4 and w:sub(-3) == "ies" then add(w:sub(1, -4) .. "y", "s") end
    if n > 3 and w:sub(-2) == "es" then add(w:sub(1, -3), "s") end
    if n > 3 and w:sub(-1) == "s" and w:sub(-2) ~= "ss" then add(w:sub(1, -2), "s") end
    if n > 4 and w:sub(-3) == "ied" then add(w:sub(1, -4) .. "y", "past") end
    if n > 3 and w:sub(-2) == "ed" then
        add(w:sub(1, -3), "past"); add(w:sub(1, -2), "past")
        if n > 5 and w:sub(-3, -3) == w:sub(-4, -4) then add(w:sub(1, -4), "past") end
    end
    if n > 4 and w:sub(-3) == "ing" then
        local st = w:sub(1, -4)
        add(st, "ing"); add(st .. "e", "ing")
        if #st > 2 and st:sub(-1) == st:sub(-2, -2) then add(st:sub(1, -2), "ing") end
        if w:sub(-4) == "ying" then add(w:sub(1, -5) .. "ie", "ing") end
    end
    if n > 4 and w:sub(-2) == "er" then
        add(w:sub(1, -3), "comp"); add(w:sub(1, -2), "comp")
        if w:sub(-3, -3) == w:sub(-4, -4) then add(w:sub(1, -4), "comp") end
        if w:sub(-3) == "ier" then add(w:sub(1, -4) .. "y", "comp") end
    end
    if n > 5 and w:sub(-3) == "est" then
        add(w:sub(1, -4), "sup"); add(w:sub(1, -3), "sup")
        if w:sub(-4, -4) == w:sub(-5, -5) then add(w:sub(1, -5), "sup") end
        if w:sub(-4) == "iest" then add(w:sub(1, -5) .. "y", "sup") end
    end
    return c
end

-- stored phrases that end in a finite verb ("ищу", "гильдия набирает") govern the next noun phrase
local OPV_SET = { ["ищу"] = true, ["ищем"] = true, ["ищет"] = true, ["куплю"] = true, ["продам"] = true, ["продаю"] = true,
                  ["покупаю"] = true, ["продаём"] = true, ["покупаем"] = true, ["куплю"] = true }
local OPV_END = { "ает", "яет", "ует", "ют", "ут", "ит", "ят", "ешь", "ишь", "ем", "ете", "ите", "ал", "ил", "ыл", "ла", "ли", "ть", "ти", "ёт" }
local function LooksLikeVerb(ru)
    local w = ru and ru:match("(%S+)$")
    if not w or #w < 6 then return false end
    if OPV_SET[w] then return true end
    for _, e in ipairs(OPV_END) do
        if #w > #e + 2 and w:sub(-#e) == e then return true end
    end
    return false
end


-- Russian dictionary word -> part of speech + morphology record (+ the other reading of a homograph)
local function IsAdjEnding(ru)
    local e = ru:sub(-4)
    return e == "ый" or e == "ий" or e == "ой"
end
local function PosOf(ru)
    if not ru or ru == "" or ru:find(" ", 1, true) then return nil end
    local n, a = Morph.Get("N", ru), Morph.Get("A", ru)
    if n and a then
        if IsAdjEnding(ru) then return "A", a, "N", n end
        return "N", n, "A", a
    end
    if n then return "N", n end
    local v = Morph.Get("V", ru)
    if v then return "V", v end
    if a then return "A", a end
    return nil
end
G.PosOf = PosOf

-- verbs that are usually written as verbs in chat even when the dictionary gives a noun ("kill" = убийство)
local ACTION = {}
for w in ("kill farm loot heal buy sell trade invite kick summon join leave help give take find get use see check wait come go run stop start open close craft repair pull boost queue whisper collect gather mine fish cook enchant reset ban report want love like hate make try ask tell say show send read write call"):gmatch("%S+") do ACTION[w] = true end

local function EnVerb(base)
    local v = ZamestoTV_RuVerbs and ZamestoTV_RuVerbs[base]
    if v then return Morph.Get("V", v) end
    return nil
end

-- participles that behave as adjectives after "to be" ("I am done", "I'm stuck"): not passive verbs
local ADJ_PP = {}
for w in ("done gone lost stuck tired finished bored worried excited used married broken closed open"):gmatch("%S+") do ADJ_PP[w] = true end
G.ADJ_PP = ADJ_PP
local function EnNoun(w)
    local n = ZamestoTV_RuNounsEn and ZamestoTV_RuNounsEn[w]
    if n then return Morph.Get("N", n) end
    return nil
end

-- verb reading of a written word: base form (action verbs), or -s / -ed / -ing of a verb stem
local function VerbReading(w, blockS)
    local r0 = EnVerb(w)
    if r0 then return { pos = "V", rec = r0, form = "base", base = w, weak = not ACTION[w] } end
    for _, c in ipairs(Candidates(w)) do
        if (c.form == "s" and not blockS) or c.form == "past" or c.form == "ing" then
            local r = EnVerb(c.stem)
            if not r then
                local d = getStore(c.stem)
                local p2, r2 = PosOf(d)
                if p2 == "V" then r = r2 end
            end
            if r then return { pos = "V", rec = r, form = (c.form == "s") and "3sg" or c.form, base = c.stem } end
        end
    end
    return nil
end

-- Reading of a content word: what is it and in which form was it written?
-- Returns the most likely reading; .alt is a verb reading that context may prefer.
local function Reading(w, dst)
    local pos, rec, apos, arec = PosOf(dst)
    local primary
    if pos == "V" then
        primary = { pos = "V", rec = rec, form = "base", base = w, altNoun = EnNoun(w) }
    elseif (pos == "N" or pos == "A") and dst == (getStore(w) or "") then
        primary = { pos = pos, rec = rec, num = "sg", base = w }
        if apos == "N" then primary.altN = arec end
    end
    if not primary then
        for _, c in ipairs(Candidates(w)) do
            local d = getStore(c.stem)
            if d then
                local p2, r2 = PosOf(d)
                if c.form == "s" and p2 == "N" then primary = { pos = "N", rec = r2, num = "pl", base = c.stem }; break
                elseif (c.form == "comp" or c.form == "sup") and p2 == "A" then
                    primary = { pos = "A", rec = r2, degree = c.form, base = c.stem }; break
                end
            end
        end
    end
    -- a curated word that is not a lemma ("thanks" = спасибо) must not be re-read as "thank" + -s
    local ex = getStore(w)
    local exactOp = ex ~= nil and dst == ex and not PosOf(ex)
    local blockS = exactOp and not (w:sub(-3) == "ing" or w:sub(-2) == "ed")
    local vr
    local verbish = exactOp and (LooksLikeVerb(ex) or (#ex >= 6 and (ex:sub(-2) == "у" or ex:sub(-2) == "ю")))
    if exactOp and (w:sub(-3) == "ing" or w:sub(-2) == "ed") and not verbish then vr = nil   -- "ranged" = рдд
    else vr = VerbReading(w, blockS) end
    if not primary then
        if vr then
            -- a dictionary word that exists (please = пожалуйста) is kept; a weak verb reading is only an alternative
            if vr.weak and dst then return { pos = "X", alt = vr } end
            return vr
        end
        if pos then
            primary = { pos = pos, rec = rec, num = "sg", base = w }
            if apos == "N" then primary.altN = arec end
            return primary
        end
        return nil
    end
    if vr and primary.pos ~= "V" then primary.alt = vr end
    return primary
end

---------------------------------------------------------------------------
-- 3. Closed-class words
---------------------------------------------------------------------------
-- Russian personal pronouns: nominative genitive dative accusative instrumental prepositional
local PRON = {
    ["я"]   = { "я", "меня", "мне", "меня", "мной", "мне" },
    ["ты"]  = { "ты", "тебя", "тебе", "тебя", "тобой", "тебе" },
    ["он"]  = { "он", "его", "ему", "его", "им", "нём" },
    ["она"] = { "она", "её", "ей", "её", "ей", "ней" },
    ["оно"] = { "это", "его", "ему", "его", "им", "нём" },
    ["мы"]  = { "мы", "нас", "нам", "нас", "нами", "нас" },
    ["вы"]  = { "вы", "вас", "вам", "вас", "вами", "вас" },
    ["они"] = { "они", "их", "им", "их", "ими", "них" },
}
local PRON_AFTER_PREP = { ["его"] = "него", ["ему"] = "нему", ["её"] = "неё", ["ей"] = "ней", ["им"] = "ним",
                          ["их"] = "них", ["ими"] = "ними", ["нём"] = "нём" }
-- English subject pronouns: person, number, gender, Russian lemma key
local SUBJ = {
    i = { p = 1, n = "s", g = "m", k = "я" }, you = { p = 2, n = "s", g = "m", k = "ты" },
    he = { p = 3, n = "s", g = "m", k = "он" }, she = { p = 3, n = "s", g = "f", k = "она" },
    it = { p = 3, n = "s", g = "n", k = "оно" }, we = { p = 1, n = "p", g = "m", k = "мы" },
    they = { p = 3, n = "p", g = "m", k = "они" },
}
local OBJ = { me = "я", him = "он", her = "она", us = "мы", them = "они", you = "ты", it = "оно" }
local OBJ_SUBJ = { me = SUBJ.i, him = SUBJ.he, her = SUBJ.she, us = SUBJ.we, them = SUBJ.they, you = SUBJ.you, it = SUBJ.it }
local POSS = { my = "мой", your = "твой", our = "наш", his = "его", her = "её", its = "его", their = "их" }
local DEM = { this = "этот", that = "тот", these = "эти", those = "те" }
local DET = { the = true, a = true, an = true }
local QUANT = {
    many = { ru = "много", num = "pl" }, much = { ru = "много", num = "sg" }, few = { ru = "мало", num = "pl" },
    several = { ru = "несколько", num = "pl" }, some = { ru = "несколько", num = "pl" }, plenty = { ru = "много", num = "pl" },
    lots = { ru = "много", num = "pl" }, lot = { ru = "много", num = "pl" }, more = { ru = "больше", num = "pl" },
}
local NUMW = { zero = 0, one = 1, two = 2, three = 3, four = 4, five = 5, six = 6, seven = 7, eight = 8, nine = 9, ten = 10,
    eleven = 11, twelve = 12, thirteen = 13, fourteen = 14, fifteen = 15, sixteen = 16, seventeen = 17, eighteen = 18,
    nineteen = 19, twenty = 20, thirty = 30, forty = 40, fifty = 50, sixty = 60, seventy = 70, eighty = 80, ninety = 90,
    hundred = 100, thousand = 1000 }
local NUMRU = { [0] = "ноль", "один", "два", "три", "четыре", "пять", "шесть", "семь", "восемь", "девять", "десять",
    "одиннадцать", "двенадцать", "тринадцать", "четырнадцать", "пятнадцать", "шестнадцать", "семнадцать",
    "восемнадцать", "девятнадцать", "двадцать", [30] = "тридцать", [40] = "сорок", [50] = "пятьдесят",
    [60] = "шестьдесят", [70] = "семьдесят", [80] = "восемьдесят", [90] = "девяносто", [100] = "сто", [1000] = "тысяча" }

-- prepositions: Russian word, governed case; "anim" / "inan" give a different choice by animacy of the noun
local PREPS = {
    ["for"] = { ru = "для", case = GEN }, ["in"] = { ru = "в", case = PREP }, ["on"] = { ru = "на", case = PREP },
    ["at"] = { ru = "в", case = PREP },
    ["to"] = { ru = "к", case = DAT, inan = { ru = "в", case = ACC } },
    ["with"] = { ru = "с", case = INST }, ["without"] = { ru = "без", case = GEN },
    ["from"] = { ru = "из", case = GEN, anim = { ru = "от", case = GEN } },
    ["of"] = { ru = "", case = GEN }, ["about"] = { ru = "о", case = PREP }, ["after"] = { ru = "после", case = GEN },
    ["before"] = { ru = "перед", case = INST }, ["during"] = { ru = "во время", case = GEN },
    ["near"] = { ru = "около", case = GEN }, ["under"] = { ru = "под", case = INST },
    ["between"] = { ru = "между", case = INST }, ["against"] = { ru = "против", case = GEN },
    ["behind"] = { ru = "за", case = INST }, ["through"] = { ru = "через", case = ACC },
    ["into"] = { ru = "в", case = ACC }, ["onto"] = { ru = "на", case = ACC }, ["until"] = { ru = "до", case = GEN },
    ["till"] = { ru = "до", case = GEN }, ["except"] = { ru = "кроме", case = GEN },
    ["inside"] = { ru = "внутри", case = GEN }, ["outside"] = { ru = "вне", case = GEN }, ["via"] = { ru = "через", case = ACC },
}
-- auxiliaries: kind of auxiliary and its tense
local AUX = {
    am = { a = "be", t = "pres" }, is = { a = "be", t = "pres" }, are = { a = "be", t = "pres" },
    was = { a = "be", t = "past" }, were = { a = "be", t = "past" }, be = { a = "be", t = "inf" },
    been = { a = "be", t = "past" }, being = { a = "be", t = "pres" },
    ["do"] = { a = "do", t = "pres" }, does = { a = "do", t = "pres" }, did = { a = "do", t = "past" },
    have = { a = "have", t = "pres" }, has = { a = "have", t = "pres" }, had = { a = "have", t = "past" },
    ["will"] = { a = "will" }, shall = { a = "will" }, would = { a = "would" },
    can = { a = "can", t = "pres" }, could = { a = "can", t = "past" }, may = { a = "can", t = "pres" },
    might = { a = "can", t = "past" }, must = { a = "must" }, should = { a = "should" },
}
local CONTR = {
    ["i'm"] = { "i", "am" }, im = { "i", "am" }, ["you're"] = { "you", "are" }, youre = { "you", "are" },
    ["he's"] = { "he", "is" }, ["she's"] = { "she", "is" }, ["it's"] = { "it", "is" }, ["we're"] = { "we", "are" },
    ["they're"] = { "they", "are" },
    ["i'll"] = { "i", "will" }, ["you'll"] = { "you", "will" }, ["he'll"] = { "he", "will" }, ["she'll"] = { "she", "will" },
    ["we'll"] = { "we", "will" }, ["they'll"] = { "they", "will" }, ["it'll"] = { "it", "will" },
    ["i've"] = { "i", "have" }, ["you've"] = { "you", "have" }, ["we've"] = { "we", "have" }, ["they've"] = { "they", "have" },
    ["i'd"] = { "i", "would" }, ["you'd"] = { "you", "would" }, ["he'd"] = { "he", "would" }, ["we'd"] = { "we", "would" },
    ["they'd"] = { "they", "would" },
    ["don't"] = { "do", "not" }, dont = { "do", "not" }, ["doesn't"] = { "does", "not" }, doesnt = { "does", "not" },
    ["didn't"] = { "did", "not" }, didnt = { "did", "not" }, ["can't"] = { "can", "not" }, cant = { "can", "not" },
    cannot = { "can", "not" }, ["won't"] = { "will", "not" }, wont = { "will", "not" },
    ["isn't"] = { "is", "not" }, isnt = { "is", "not" }, ["aren't"] = { "are", "not" }, arent = { "are", "not" },
    ["wasn't"] = { "was", "not" }, wasnt = { "was", "not" }, ["weren't"] = { "were", "not" }, werent = { "were", "not" },
    ["haven't"] = { "have", "not" }, havent = { "have", "not" }, ["hasn't"] = { "has", "not" }, hasnt = { "has", "not" },
    ["shouldn't"] = { "should", "not" }, ["couldn't"] = { "can", "not" }, ["wouldn't"] = { "would", "not" },
    ["mustn't"] = { "must", "not" }, gonna = { "will" }, wanna = { "want", "to" }, gotta = { "have", "to" },
}
local CONJ = { ["and"] = { ru = "и", coord = true }, ["or"] = { ru = "или", coord = true }, ["but"] = { ru = "но" } }

-- verbs that take the dative / instrumental / genitive instead of the accusative
local VGOV = {}
for _, v in ipairs({ "помочь", "помогать", "мешать", "звонить", "верить", "советовать", "отвечать", "подходить",
    "доверять", "нравиться", "улыбаться", "завидовать", "угрожать", "обещать", "разрешать", "запрещать", "позволять",
    "позволить", "давать", "дать", "говорить", "сказать", "показывать", "показать", "отправлять", "отправить",
    "писать", "написать", "рассказывать", "рассказать", "предлагать", "предложить", "платить", "заплатить" }) do VGOV[v] = DAT end
for _, v in ipairs({ "пользоваться", "владеть", "управлять", "заниматься", "интересоваться", "обладать", "руководить",
    "торговать", "жертвовать", "рисковать" }) do VGOV[v] = INST end
for _, v in ipairs({ "бояться", "достигать", "достичь", "касаться", "избегать", "избежать", "желать", "требовать",
    "добиваться", "лишаться", "ждать" }) do VGOV[v] = GEN end
local DITRANS = { give = true, tell = true, show = true, send = true, offer = true, teach = true, buy = false }
-- nouns that name players / roles: "tank healer" is a list, not "healer of the tank"
local ROLE = {}
for _, v in ipairs({ "танк", "хил", "хилер", "дд", "дамагер", "лекарь", "целитель", "игрок", "маг", "жрец", "воин",
    "разбойник", "охотник", "паладин", "друид", "шаман", "монах", "колдун", "пет", "рога", "лок" }) do ROLE[v] = true end

---------------------------------------------------------------------------
-- 4. Russian word forms
---------------------------------------------------------------------------
local function NounForm(rec, num, case)
    if rec.plOnly then num = "pl" elseif rec.sgOnly then num = "sg" end
    local off = (num == "pl") and 6 or 0
    return Morph.Form(rec, off + case) or Morph.Form(rec, off + NOM) or rec.lemma
end
local function AdjForm(rec, gender, num, case, animate)
    local base = 0
    if num == "pl" then base = 18 elseif gender == "f" then base = 6 elseif gender == "n" then base = 12 end
    local c = case
    if case == ACC and animate and (num == "pl" or gender == "m") then c = GEN end
    return Morph.Form(rec, base + c) or Morph.Form(rec, base + NOM) or rec.lemma
end
local function ImpfRec(rec)
    if rec.perfective and rec.partner then
        local p = Morph.Get("V", rec.partner)
        if p and not p.perfective then return p end
    end
    return rec
end
local NOPERF = {}
for _, v in ipairs({ "идти", "ехать", "бежать", "лететь", "плыть", "ждать", "хотеть", "любить", "знать", "нравиться",
    "жить", "стоять", "сидеть", "лежать", "работать", "быть", "иметь", "мочь", "ходить", "ездить", "носить" }) do NOPERF[v] = true end
local function PerfRec(rec)
    if rec.perfective then return rec end
    if rec.partner and not NOPERF[rec.lemma] then
        local p = Morph.Get("V", rec.partner)
        if p and p.perfective then return p end
    end
    return rec
end
local function VPres(rec, p, n) return Morph.Form(rec, 1 + p + (n == "p" and 3 or 0)) end
local function VPast(rec, g, n)
    if n == "p" then return Morph.Form(rec, 11) end
    return Morph.Form(rec, g == "f" and 9 or (g == "n" and 10 or 8))
end
local BE_FUT   = { "буду", "будешь", "будет", "будем", "будете", "будут" }
local MOC_PRES = { "могу", "можешь", "может", "можем", "можете", "могут" }
local BE_PAST  = { m = "был", f = "была", n = "было", p = "были" }
local MOC_PAST = { m = "мог", f = "могла", n = "могло", p = "могли" }
local DOLZH    = { m = "должен", f = "должна", n = "должно", p = "должны" }
local NEEDED   = { m = "нужен", f = "нужна", n = "нужно", p = "нужны" }
local function P6(t, p, n) return t[p + ((n == "p") and 3 or 0)] end
local function PG(t, g, n) if n == "p" then return t.p end return t[g or "m"] or t.m end
local function PronForm(k, case, afterPrep)
    local f = PRON[k][case]
    if afterPrep then f = PRON_AFTER_PREP[f] or f end
    return f
end

---------------------------------------------------------------------------
-- 5. Items: classification of the words of one text part
---------------------------------------------------------------------------
local ADV = {}
for w in ("just really already also always never still ever often usually probably finally actually now soon yet even only almost again"):gmatch("%S+") do ADV[w] = true end

local function Classify(w, dst, sep, nextW)
    local it = { sep = sep, en = w, dst = dst }
    if w:match("^%d+$") then it.kind = "num"; it.val = tonumber(w); it.raw = w; return it end
    if NUMW[w] then it.kind = "numw"; it.val = NUMW[w]; return it end
    if SUBJ[w] and w ~= "you" and w ~= "it" then it.kind = "pron"; it.subjOnly = true; return it end
    if OBJ[w] and w ~= "you" and w ~= "it" and w ~= "her" then it.kind = "pron"; it.objOnly = true; return it end
    if w == "you" or w == "it" then it.kind = "pron"; it.amb = true; return it end
    if w == "her" then it.kind = "her"; return it end
    if POSS[w] then it.kind = "poss"; return it end
    if DEM[w] then it.kind = "dem"; return it end
    if DET[w] then it.kind = "det"; return it end
    if QUANT[w] then it.kind = "quant"; it.q = QUANT[w]; return it end
    if w == "not" then it.kind = "neg"; return it end
    if ADV[w] then
        it.kind = "adv"; it.ru = dst or (w == "never" and "никогда") or w
        if w == "never" then it.negAdv = true; it.ru = "никогда" end
        return it
    end
    if w == "going" then
        local rec = Morph.Get("V", "идти")
        if rec then it.kind = "V"; it.reading = { pos = "V", rec = rec, form = "ing", base = "go" }; return it end
    end
    if w == "by" then it.kind = "prep"; it.p = { ru = "", case = INST, by = true }; return it end
    if AUX[w] then it.kind = "aux"; it.aux = AUX[w]; return it end
    if CONJ[w] then it.kind = "conj"; it.cj = CONJ[w]; return it end
    if PREPS[w] then it.kind = "prep"; it.p = PREPS[w]; return it end
    if w == "to" then it.kind = "to"; return it end
    if w == "need" or w == "needs" then it.kind = "V"; it.reading = { pos = "V", special = "need", base = "need" }; return it end
    if w == "have" or w == "has" or w == "had" then it.kind = "aux"; it.aux = AUX[w]; return it end
    if dst then
        local r = Reading(w, dst)
        if r and r.pos == "X" then it.kind = "op"; it.ru = dst; it.alt = r.alt; return it end
        if r then it.kind = r.pos; it.reading = r; it.alt = r.alt; return it end
        it.kind = "op"; it.ru = dst; return it
    end
    local r = Reading(w, nil)
    if r then it.kind = r.pos; it.reading = r; return it end
    it.kind = "unk"
    return it
end

local function IsNPStart(k)
    return k == "det" or k == "poss" or k == "dem" or k == "num" or k == "quant" or k == "A" or k == "N" or k == "pron"
end

-- words whose dictionary form is an adverb or a short form, but which are adjectives before a noun
local ATTR = { good = "хороший", bad = "плохой", great = "отличный", free = "бесплатный", dead = "мёртвый", alive = "живой",
               ready = "готовый", busy = "занятый", better = "лучший", worse = "худший", own = "свой", sure = "уверенный",
               nice = "хороший", cool = "классный", awesome = "потрясающий", amazing = "удивительный", perfect = "идеальный",
               strong = "сильный", weak = "слабый", hard = "трудный", easy = "лёгкий", slow = "медленный", fast = "быстрый" }

-- second pass: decisions that depend on the neighbours
local NPK = { N = true, A = true, det = true, poss = true, dem = true, num = true, numw = true, quant = true, pron = true, her = true }
local function Resolve(items)
    local function clauseStartAt(i)
        local pv = items[i - 1]
        if not pv then return true end
        if pv.sep and pv.sep:find("[%.%!%?;:]") then return true end
        local k = pv.kind
        return k == "op" or k == "unk" or k == "conj"
    end
    for i, it in ipairs(items) do
        local nx, pv = items[i + 1], items[i - 1]
        local nk = nx and nx.kind
        local k = it.kind
        local nextVerb = nk == "aux" or nk == "V" or nk == "neg" or (nx and nx.alt ~= nil and nx.alt.form ~= "base")
        if k == "her" then
            if nk == "N" or nk == "A" or nk == "num" or nk == "numw" then it.kind = "poss" else it.kind = "pron"; it.objOnly = true end
        elseif k == "pron" and it.amb then
            if nextVerb or (nx and nx.alt and nx.alt.form == "base" and (not pv or pv.kind ~= "prep")) then
                if not (pv and (pv.kind == "prep" or (pv.kind == "V" and not pv.reading.special))) then it.subjOnly = true else it.objOnly = true end
            else it.objOnly = true end
        elseif k == "dem" and it.en == "that" then
            if not (nk == "N" or nk == "A" or nk == "num") then
                if it.dst then it.kind = "op"; it.ru = it.dst else it.kind = "unk" end
            end
        elseif k == "quant" and (it.en == "some" or it.en == "more") and not (nk == "N" or nk == "A" or nk == "num" or (nk == "op" and not nx.phrase)) then
            if it.dst then it.kind = "op"; it.ru = it.dst else it.kind = "unk" end
        elseif k == "to" then
            local isInf = nk == "V" or (nx and nx.alt ~= nil) or (nk == "aux" and (nx.aux.a == "be" or nx.aux.a == "have"))
            if not isInf then it.kind = "prep"; it.p = PREPS.to end
        elseif k == "numw" then
            if nk == "N" or nk == "A" or nk == "quant" or (nk == "op" and not nx.phrase) then it.kind = "num"; it.word = true
            else it.kind = "op"; it.ru = NUMRU[it.val] or it.en end
        end
    end
    -- attributive use of adjectives that the dictionary gives as adverbs
    for i, it in ipairs(items) do
        local nx = items[i + 1]
        local pv0 = items[i - 1]
        local predicate = pv0 and pv0.kind == "aux" and pv0.aux.a == "be"
        if (it.kind == "op" or it.kind == "unk") and not it.phrase and ATTR[it.en]
           and (predicate or (nx and (nx.kind == "N" or nx.kind == "A" or (nx.kind == "op" and not nx.phrase)))) then
            local rec = Morph.Get("A", ATTR[it.en])
            if rec then it.kind = "A"; it.reading = { pos = "A", rec = rec, num = "sg", base = it.en } end
        end
    end
    -- noun / verb and adjective / noun decisions
    for i, it in ipairs(items) do
        local nx, pv = items[i + 1], items[i - 1]
        local nk, pk = nx and nx.kind, pv and pv.kind
        if it.kind == "V" and it.reading.form == "past" and G.ADJ_PP[it.en] and pk == "aux" and pv.aux.a == "be" and it.dst then
            it.kind = "op"; it.ru = it.dst                       -- "I am done", "I'm stuck"
        elseif it.kind == "V" and it.reading.altNoun and (pk == "det" or pk == "poss" or pk == "dem" or pk == "num" or pk == "quant" or pk == "A") then
            it.kind = "N"; it.reading = { pos = "N", rec = it.reading.altNoun, num = "sg", base = it.en }   -- "some help", "the kill"
        elseif it.alt and it.alt.pos == "V" and it.kind ~= "V" then
            local verb = false
            if pk == "aux" then verb = not (pv.aux.a == "be" and it.alt.form == "base")
            elseif pk == "neg" or pk == "to" or pk == "adv" then verb = true
            elseif pk == "pron" and (pv.subjOnly or pv.amb) then verb = true
            elseif pk == "N" and it.alt.form ~= "base" then verb = true
            elseif it.alt.form == "base" and not it.alt.weak and clauseStartAt(i) and nk and NPK[nk] then verb = true
            elseif it.alt.form ~= "base" and clauseStartAt(i) and it.alt.form == "ing" and nk and NPK[nk] then verb = true end
            if verb then it.kind = "V"; it.reading = it.alt end
        elseif it.kind == "A" and it.reading.altN then
            local after = pk == "det" or pk == "poss" or pk == "prep" or pk == "num" or pk == "dem"
            if after and not (nk == "N" or nk == "A") then
                it.kind = "N"; it.reading = { pos = "N", rec = it.reading.altN, num = "sg", base = it.reading.base }
            end
        end
    end
end

---------------------------------------------------------------------------
-- 6. Groups: noun phrases, verb groups, prepositions
---------------------------------------------------------------------------
local ParseNP
ParseNP = function(U, i)
    local np = { adjs = {}, nouns = {}, units = {} }
    local j, n = i, #U
    local function take(u) np.units[#np.units + 1] = u end
    while j <= n do
        local u = U[j]; local k = u.kind
        if k == "det" then take(u)
        elseif k == "poss" and not np.poss then np.poss = u; take(u)
        elseif k == "dem" and not np.dem then np.dem = u; take(u)
        elseif k == "num" and not np.num then np.num = u; take(u)
        elseif k == "quant" and not np.quant then np.quant = u; take(u)
        elseif k == "A" and not (np.adjs[1] and np.adjs[#np.adjs].degree == "sup" and false) then np.adjs[#np.adjs + 1] = u; take(u)
        else break end
        j = j + 1
    end
    if j <= n and U[j].kind == "pron" and not np.num and #np.adjs == 0 and not np.poss then
        np.pron = U[j]; take(U[j]); j = j + 1
    else
        while j <= n and U[j].kind == "N" do np.nouns[#np.nouns + 1] = U[j]; take(U[j]); j = j + 1 end
    end
    -- "member of the guild": the second noun phrase is genitive
    if j + 1 <= n and U[j].kind == "prep" and U[j].en == "of" and (np.nouns[1] or np.pron) and IsNPStart(U[j + 1].kind) then
        local np2, j2 = ParseNP(U, j + 1)
        if np2.nouns[1] or np2.pron then
            np.of = np2; np.ofUnit = U[j]; j = j2
        end
    end
    np.last = j - 1
    return np, j
end

local function ParseVG(U, i)
    local vg = { t = "vg", auxes = {} }
    local j, n = i, #U
    while j <= n do
        local k = U[j].kind
        if k == "aux" then vg.auxes[#vg.auxes + 1] = U[j]
        elseif k == "neg" then vg.neg = true
        elseif k == "to" then vg.to = true
        elseif k == "adv" then
            vg.advs = vg.advs or {}
            vg.advs[#vg.advs + 1] = U[j]
            if U[j].negAdv then vg.neg = true end
        else break end
        j = j + 1
    end
    -- question word order: "do you need ...", "can you kill ...", "do you have ..."
    if #vg.auxes > 0 and j <= n and U[j].kind == "pron" then
        local nx = U[j + 1]
        if nx and (nx.kind == "V" or nx.kind == "neg" or nx.kind == "aux") then
            vg.invSubj = U[j]; j = j + 1
            while j <= n do
                local k = U[j].kind
                if k == "aux" then vg.auxes[#vg.auxes + 1] = U[j]
                elseif k == "neg" then vg.neg = true
                elseif k == "to" then vg.to = true
                else break end
                j = j + 1
            end
        end
    end
    if j <= n and U[j].kind == "V" then vg.main = U[j]; j = j + 1 end
    -- "have" without a verb: "I have a sword" (possession) ; "have to" = obligation
    local lastAux = vg.auxes[#vg.auxes]
    if not vg.main and lastAux and lastAux.aux.a == "have" and not vg.to then vg.haveMain = true end
    if not vg.main and lastAux and lastAux.aux.a == "have" and vg.to then vg.obligation = true end
    vg.units = {}
    for k = i, j - 1 do vg.units[#vg.units + 1] = U[k] end
    return vg, j
end

local function IsPassive(g)
    if g.t ~= "vg" or not g.main then return false end
    local m = g.main.reading
    if not (m and m.form == "past" and m.rec) then return false end
    local hasBe = false
    for _, u in ipairs(g.auxes) do
        if u.aux.a == "be" then hasBe = true elseif u.aux.a == "have" then return false end
    end
    return hasBe
end

local function HeadInfo(np)
    if np.pron then
        local s = SUBJ[np.pron.en] or OBJ_SUBJ[np.pron.en]
        return { pron = s.k, gender = s.g, num = (s.n == "p") and "pl" or "sg", p = s.p, animate = true }
    end
    local head = np.nouns[#np.nouns]
    if not head then return nil end
    local r = head.reading
    local num = r.num or "sg"
    if np.num and np.num.val and np.num.val ~= 1 then num = "pl" end
    if r.rec.plOnly then num = "pl" end
    return { rec = r.rec, num = num, gender = (r.rec.plOnly and "m" or r.rec.gender) or "m", animate = r.rec.animate, p = 3 }
end

local function SubjFeatures(np)
    local h = HeadInfo(np)
    if not h then return nil end
    if h.pron then
        local s = SUBJ[np.pron.en] or OBJ_SUBJ[np.pron.en]
        return { p = s.p, n = s.n, g = s.g, k = s.k }
    end
    return { p = 3, n = (h.num == "pl") and "p" or "s", g = h.gender }
end

-- 1 танк, 2 танка, 5 танков
local function NumRule(val, case)
    local n10, n100 = val % 10, val % 100
    if n10 == 1 and n100 ~= 11 then return "sg", case, "agree" end
    local nomacc = (case == NOM or case == ACC)
    if n10 >= 2 and n10 <= 4 and not (n100 >= 12 and n100 <= 14) then
        if nomacc then return "sg", GEN, "paucal" end
        return "pl", case, "agree"
    end
    if nomacc then return "pl", GEN, "genpl" end
    return "pl", case, "agree"
end

local function AgreeAdj(recA, gender, num, case, animate, degree)
    local w = AdjForm(recA, gender, num, case, animate)
    if degree == "sup" then
        local sam = Morph.Get("A", "самый")
        return (sam and AdjForm(sam, gender, num, case, animate) or "самый") .. " " .. w
    end
    return w
end
local function AdjReading(u, gender, num, case, animate)
    local r = u.reading
    if r.degree == "comp" then
        return Morph.Form(r.rec, 29) or AdjForm(r.rec, gender, num, case, animate)
    end
    return AgreeAdj(r.rec, gender, num, case, animate, r.degree)
end

-- renders a noun phrase in a case; returns the list of words
local function RenderNP(np, case, opt)
    opt = opt or {}
    local words = {}
    local function push(s) if s and s ~= "" then words[#words + 1] = s end end
    local info = HeadInfo(np)
    if np.pron then
        local f = PronForm(info.pron, case, opt.afterPrep)
        if opt.afterPrep == nil and case == NOM and np.pron.en == "it" then f = "это" end
        push(f)
        return words, info
    end
    local gender, animate = "m", false
    local nounNum, nounCase, mode = "sg", case, "agree"
    local quantRu
    if info then
        gender, animate = info.gender, info.animate
        nounNum = info.num
        if np.num and np.num.val then
            nounNum, nounCase, mode = NumRule(np.num.val, case)
        elseif np.quant then
            nounNum = np.quant.q.num
            if case == NOM or case == ACC then nounCase = GEN; mode = "genpl" end
        end
    else
        -- no noun: adjectives (predicate) or a bare number
        gender = opt.gender or "m"; nounNum = opt.num or "sg"
    end
    local adjNum, adjCase = nounNum, nounCase
    if mode == "paucal" then adjNum = "pl"; adjCase = (gender == "f") and NOM or GEN
    elseif mode == "genpl" then adjNum = "pl"; adjCase = GEN end
    if np.quant then quantRu = np.quant.q.ru end
    if quantRu == "больше" and np.num then quantRu = "ещё" end        -- "2 more dps" = "ещё 2 дд"
    if quantRu then push(quantRu) end
    if np.num then
        if np.num.raw and np.num.raw:match("^%d+$") then push(np.num.raw)
        else
            local v = np.num.val
            local wd = NUMRU[v] or tostring(v)
            if v == 1 then wd = (gender == "f") and "одна" or ((gender == "n") and "одно" or "один")
            elseif v == 2 and gender == "f" then wd = "две" end
            push(wd)
        end
    end
    if np.dem then
        local d = DEM[np.dem.en]
        local rec = Morph.Get("A", d)
        if rec then push(AdjForm(rec, gender, adjNum, adjCase, animate)) else push(d) end
    end
    if np.poss then
        local p = POSS[np.poss.en]
        if np.reflPoss then p = "свой" end
        if p == "его" or p == "её" or p == "их" then push(p)
        else
            local rec = Morph.Get("A", p)
            push(rec and AdjForm(rec, gender, adjNum, adjCase, animate) or p)
        end
    end
    for _, a in ipairs(np.adjs) do push(AdjReading(a, gender, adjNum, adjCase, animate)) end
    local nouns = np.nouns
    if #nouns > 0 then
        local head = nouns[#nouns]
        local mods = {}
        for i = 1, #nouns - 1 do mods[#mods + 1] = nouns[i] end
        local reverse = #mods > 0 and not ROLE[head.reading.rec.lemma]
        for _, m in ipairs(mods) do if ROLE[m.reading.rec.lemma] then reverse = false end end
        if reverse then
            push(NounForm(head.reading.rec, nounNum, nounCase))
            for i = #mods, 1, -1 do push(NounForm(mods[i].reading.rec, mods[i].reading.num or "sg", GEN)) end
        else
            for _, m in ipairs(mods) do push(NounForm(m.reading.rec, m.reading.num or "sg", case)) end
            push(NounForm(head.reading.rec, nounNum, nounCase))
        end
    end
    if np.of then
        local w2 = RenderNP(np.of, GEN, {})
        for _, x in ipairs(w2) do push(x) end
    end
    return words, info
end

---------------------------------------------------------------------------
-- 7. Verb groups
---------------------------------------------------------------------------
local function RenderVG(vg, ctx)
    local w = {}
    local function push(s) if s and s ~= "" then w[#w + 1] = s end end
    local subj = ctx.subj
    local main = vg.main and vg.main.reading
    local tense, a_be, a_will, a_would, a_modal, a_have, a_do = "pres", false, false, false, nil, false, false
    for _, u in ipairs(vg.auxes) do
        local x = u.aux
        if x.a == "be" then a_be = true; if x.t == "past" then tense = "past" end
        elseif x.a == "do" then a_do = true; if x.t == "past" then tense = "past" end
        elseif x.a == "have" then a_have = true; if x.t == "past" then tense = "past" end
        elseif x.a == "will" then a_will = true
        elseif x.a == "would" then a_would = true
        else a_modal = x.a; if x.t == "past" and x.a == "can" then tense = "past" end end
    end
    local p, n, g = 3, "s", "m"
    if subj then p, n, g = subj.p, subj.n, subj.g end
    local noSubj = (subj == nil)
    local pastN = noSubj and "p" or n          -- past tense without a known subject: impersonal plural
    local neg = vg.neg
    if vg.advs then for _, a in ipairs(vg.advs) do push(a.ru) end end
    if vg.invSubj then
        local s = SUBJ[vg.invSubj.en] or OBJ_SUBJ[vg.invSubj.en]
        if vg.haveMain then push("у"); push(PronForm(s.k, GEN, true))
        elseif main and main.special == "need" then push(PronForm(s.k, DAT, false))
        else
            push(PronForm(s.k, NOM, false))
            if vg.invSubj.en == "it" then w[#w] = "это" end
        end
    end

    -- possession: "I have a sword" -> "у меня есть меч" (the owner is put in the genitive by the caller)
    if vg.haveMain then
        if neg then push(tense == "past" and "не было" or "нет")
        elseif tense == "past" then push(PG(BE_PAST, ctx.objGender, ctx.objNum == "pl" and "p" or "s"))
        elseif a_will then push("будет")
        else push("есть") end
        return w
    end
    if vg.obligation then                      -- have to / has to
        if neg then push("не") end
        push(PG(DOLZH, g, noSubj and "p" or n))
        return w
    end
    if not main then                           -- copula "is / was / will be", or a lone modal ("I would", "they can't")
        if neg then push("не") end
        if a_modal == "can" then
            if tense == "past" then push(PG(MOC_PAST, g, pastN)) else push(P6(MOC_PRES, p, n)) end
        elseif a_modal == "must" or a_modal == "should" then
            push(PG(DOLZH, g, noSubj and "p" or n)); if a_modal == "should" then push("бы") end
        elseif a_would then push("бы")
        elseif tense == "past" and not a_will then push(PG(BE_PAST, g, pastN))
        elseif a_will then push(P6(BE_FUT, p, n)) end
        return w
    end
    -- "need": "I need a healer" -> "мне нужен хил" (owner is put in the dative by the caller)
    if main.special == "need" then
        if neg then push("не") end
        if ctx.nextIsInfinitive then push("нужно")
        else push(PG(NEEDED, ctx.objGender, ctx.objNum == "pl" and "p" or "s")) end
        return w
    end
    local rec = main.rec
    if not rec then return w end
    local P, I = PerfRec(rec), ImpfRec(rec)
    local function negate() if neg then push("не") end end
    local function infinitive() push(Morph.Form((neg or vg.futInf) and I or P, 1) or Morph.Form(rec, 1)) end

    if vg.goingTo then
        negate()
        local sob = vg.goingOp and Morph.Get("V", "собираться")
        if sob then push(VPres(sob, p, n)) else push(P6(BE_FUT, p, n)) end
        return w
    end
    if a_be and main.form == "past" and not a_have then        -- passive: "was killed" -> "убили" / "убил" (agent)
        negate()
        if a_will then push(VPres(P, p, n) or Morph.Form(P, 1))
        elseif tense == "past" then push(VPast(P, g, pastN))
        else push(VPres(I, p, n) or Morph.Form(rec, 1)) end
        return w
    end
    if a_modal == "can" then
        negate()
        if tense == "past" then push(PG(MOC_PAST, g, pastN)) else push(P6(MOC_PRES, p, n)) end
        infinitive(); return w
    elseif a_modal == "must" or a_modal == "should" then
        if neg and a_modal == "must" then push("нельзя")
        else negate(); push(PG(DOLZH, g, noSubj and "p" or n)); if a_modal == "should" then push("бы") end end
        infinitive(); return w
    elseif a_will then
        negate()
        if not neg and not I.perfective and P.perfective then push(VPres(P, p, n) or Morph.Form(P, 1))
        elseif not neg and rec.perfective then push(VPres(rec, p, n) or Morph.Form(rec, 1))
        else push(P6(BE_FUT, p, n)); push(Morph.Form(I, 1)) end
        return w
    elseif a_would then
        negate(); push(VPast(P, g, pastN) or Morph.Form(rec, 1)); push("бы"); return w
    elseif a_be and main.form == "ing" then
        negate()
        if tense == "past" then push(VPast(I, g, pastN)) else push(VPres(I, p, n) or Morph.Form(I, 1)) end
        return w
    elseif a_have then
        negate(); push(VPast(P, g, pastN) or Morph.Form(rec, 1)); return w
    elseif a_do then
        negate()
        if tense == "past" then push(VPast(P, g, pastN))
        else push(VPres(I, p, n) or Morph.Form(rec, 1)) end
        return w
    end
    -- no auxiliary
    negate()
    local f = main.form
    if vg.to then infinitive()
    elseif f == "past" then push(VPast(P, g, pastN) or Morph.Form(rec, 1))
    elseif f == "3sg" then push(VPres(I, 3, "s") or Morph.Form(rec, 1))
    elseif f == "ing" then push(Morph.Form(I, 1) or Morph.Form(rec, 1))
    elseif subj then push(VPres(I, p, n) or Morph.Form(rec, 1))
    elseif ctx.imperative then push(Morph.Form(neg and I or P, 12) or Morph.Form(rec, 12) or Morph.Form(rec, 1))
    else infinitive() end
    return w
end

---------------------------------------------------------------------------
-- 8. Putting a whole text part together
---------------------------------------------------------------------------
-- UTF-8 helpers for Cyrillic (all Russian letters are two bytes)
local function Chars(s, n)
    local out, i = {}, 1
    while #out < n and i <= #s do
        local b = s:byte(i)
        local len = (b >= 240 and 4) or (b >= 224 and 3) or (b >= 192 and 2) or 1
        out[#out + 1] = s:sub(i, i + len - 1)
        i = i + len
    end
    return out
end
local function LowerCyr(ch)
    local b1, b2 = ch:byte(1, 2)
    if b1 == 208 and b2 >= 144 and b2 <= 159 then return string.char(208, b2 + 32) end
    if b1 == 208 and b2 >= 160 and b2 <= 175 then return string.char(209, b2 - 32) end
    if b1 == 208 and b2 == 129 then return "ё" end
    return ch
end
local VOWEL = { ["а"] = true, ["е"] = true, ["ё"] = true, ["и"] = true, ["о"] = true, ["у"] = true, ["ы"] = true,
                ["э"] = true, ["ю"] = true, ["я"] = true, ["ь"] = true, ["ъ"] = true }
local function IsCyr(ch) local b = ch:byte(1); return b == 208 or b == 209 end
local function IsCons(ch) return IsCyr(ch) and not VOWEL[ch] end
local SO_START = { ["с"] = true, ["з"] = true, ["ш"] = true, ["ж"] = true, ["щ"] = true, ["в"] = true, ["м"] = true, ["р"] = true, ["ф"] = true }
local MN_FORM = { ["под"] = "подо", ["над"] = "надо", ["от"] = "ото", ["из"] = "изо", ["перед"] = "передо", ["с"] = "со", ["к"] = "ко", ["о"] = "обо" }

local function Euphony(out)
    for idx, it in ipairs(out) do
        if it.prep and out[idx + 1] then
            local c = Chars(out[idx + 1].text, 2)
            local c1, c2 = LowerCyr(c[1] or ""), LowerCyr(c[2] or "")
            local t = it.text
            local pair = c1 .. c2
            if pair == "мн" and MN_FORM[t] then t = MN_FORM[t]
            elseif t == "в" then
                if (c1 == "в" or c1 == "ф") and IsCons(c2) then t = "во" end
            elseif t == "с" then
                if (SO_START[c1] and IsCons(c2)) or (c1 == "л" and c2 == "ь") then t = "со" end
            elseif t == "к" then
                if pair == "вс" or pair == "вт" then t = "ко" end
            elseif t == "о" then
                if pair == "вс" then t = "обо"
                elseif c1 == "а" or c1 == "о" or c1 == "у" or c1 == "э" or c1 == "и" or c1 == "ы" then t = "об" end
            end
            it.text = t
        end
    end
end

local CLAUSE_END = "[%.%!%?;:]"
local OP_SUBJ = { ["я"] = { p = 1, n = "s", g = "m", k = "я" }, ["ты"] = { p = 2, n = "s", g = "m", k = "ты" },
                 ["он"] = { p = 3, n = "s", g = "m", k = "он" }, ["она"] = { p = 3, n = "s", g = "f", k = "она" },
                 ["мы"] = { p = 1, n = "p", g = "m", k = "мы" }, ["они"] = { p = 3, n = "p", g = "m", k = "они" },
                 ["вы"] = { p = 2, n = "p", g = "m", k = "вы" } }
local CURRENCY = { ["голд"] = true, ["золото"] = true, ["серебро"] = true, ["медь"] = true, ["монета"] = true, ["деньги"] = true, ["голда"] = true }
local SEARCH = { ["ищу"] = { ["я"] = "ищу" }, ["ищем"] = { ["я"] = "ищу" } }
local SEARCH_FORM = { ["я"] = "ищу", ["ты"] = "ищешь", ["он"] = "ищет", ["она"] = "ищет", ["оно"] = "ищет", ["мы"] = "ищем", ["вы"] = "ищете", ["они"] = "ищут" }
local NEED_WORDS = { ["нужен"] = true, ["нужна"] = true, ["нужно"] = true, ["нужны"] = true }

local function NPLastSep(np)
    if np.of then return NPLastSep(np.of) end
    local u = np.units[#np.units]
    return u and u.sep or " "
end

local CLAUSE_END = "[%.%!%?;:]"

function G.Run(units, opts)
    opts = opts or {}
    -- 1. classify
    local items, nu = {}, #units
    local ui = 1
    while ui <= nu do
        local u = units[ui]
        if u.phrase then
            items[#items + 1] = { kind = "op", ru = u.dst, sep = u.sep, phrase = true }
        else
            local w = u.en
            local nxt = units[ui + 1]
            if (w == "lot" or w == "lots") and nxt and nxt.en == "of" then
                items[#items + 1] = { kind = "quant", q = QUANT.lot, sep = nxt.sep, en = "lot" }
                ui = ui + 1
            else
                local ex = CONTR[w]
                local list = ex or { w }
                for k, ew in ipairs(list) do
                    local sep = (k < #list) and " " or u.sep
                    local dst = (k == 1 and not ex) and u.dst or (getStore(ew) or getForms(ew))
                    local it = Classify(ew, dst, sep)
                    it.raw = u.raw
                    items[#items + 1] = it
                end
            end
        end
        ui = ui + 1
    end
    Resolve(items)

    -- 2. groups
    local U, groups, i, n = items, {}, 1, #items
    local useful = false
    local advBuf = nil
    local function addGroup(g)
        if advBuf then g.pre = advBuf; advBuf = nil end
        groups[#groups + 1] = g
    end
    while i <= n do
        local k = U[i].kind
        if k == "adv" then
            advBuf = advBuf or {}
            advBuf[#advBuf + 1] = U[i]; i = i + 1
        elseif k == "prep" then addGroup({ t = "prep", u = U[i] }); i = i + 1; useful = true
        elseif k == "conj" then addGroup({ t = "conj", u = U[i] }); i = i + 1
        elseif IsNPStart(k) then
            local np, j = ParseNP(U, i)
            addGroup({ t = "np", np = np })
            if np.nouns[1] or np.adjs[1] or np.pron or np.num or #np.units > 0 then useful = true end
            i = j
        elseif k == "aux" or k == "neg" or k == "to" or k == "V" then
            local vg, j = ParseVG(U, i)
            addGroup(vg)
            useful = true
            i = j
        else addGroup({ t = "other", u = U[i] }); i = i + 1 end
    end
    if advBuf then
        for _, a in ipairs(advBuf) do groups[#groups + 1] = { t = "other", u = { kind = "op", ru = a.ru, sep = a.sep, en = a.en } } end
    end
    if not useful then return nil end

    -- 3. cases, subjects, objects
    local ng = #groups
    local prevSep = ""
    local seenContent, opBefore, priceCtx = false, false, false
    local PRE_IMP = { please = true, pls = true, plz = true, hey = true, hi = true, ok = true, okay = true, guys = true, everyone = true }
    local PRICEV = { buy = true, sell = true, trade = true, pay = true, want = true, wts = true, wtb = true, selling = true, buying = true, get = true }
    for gi, g in ipairs(groups) do
        g.clauseStart = (gi == 1) or prevSep:find(CLAUSE_END) ~= nil
        if g.clauseStart then seenContent = false; opBefore = false; priceCtx = false end
        g.seenBefore = seenContent
        g.opBefore = opBefore
        g.priceCtx = priceCtx
        if (g.t == "other" or g.t == "conj") and not (g.u.en and PRE_IMP[g.u.en]) then opBefore = true end
        if g.t == "other" and g.u.en and PRICEV[g.u.en] then priceCtx = true end
        if g.t == "vg" and g.main and g.main.reading and PRICEV[g.main.reading.base or ""] then priceCtx = true end
        local lastSep
        if g.t == "np" then lastSep = NPLastSep(g.np)
        elseif g.t == "vg" then lastSep = g.units[#g.units].sep
        else lastSep = g.u.sep end
        g.lastSep = lastSep
        prevSep = lastSep
        if g.t == "np" or g.t == "vg" or g.t == "prep" then seenContent = true end
    end
    -- passive voice with an agent: "she was killed by the boss" -> "босс убил её"
    do
        local k = 2
        while k <= #groups - 2 do
            local g = groups[k]
            if IsPassive(g) then
                local S, by, A = groups[k - 1], groups[k + 1], groups[k + 2]
                if S.t == "np" and by.t == "prep" and by.u.en == "by" and A.t == "np" then
                    local endSep = A.lastSep
                    A.lastSep = " "; g.lastSep = " "; S.lastSep = endSep
                    g.passiveSwap = true
                    groups[k - 1], groups[k], groups[k + 1] = A, g, S
                    table.remove(groups, k + 2)
                end
            end
            k = k + 1
        end
        ng = #groups
    end
    for gi, g in ipairs(groups) do
        local nx = groups[gi + 1]
        if g.t == "other" and g.u.kind == "op" and gi > 1 and groups[gi - 1].t == "np" and groups[gi - 1].np.pron
           and groups[gi - 1].np.case == nil and NEED_WORDS[(g.u.ru or ""):match("^(%S+)") or ""] then
            groups[gi - 1].np.case = DAT                             -- "I" + "нужен хилер" -> "мне нужен хилер"
        end
        if g.t == "other" and g.u.kind == "op" then
            local fw = (g.u.ru or ""):match("^(%S+)")
            if fw == "ищу" or fw == "ищем" then                       -- "we are looking for a tank": ищем
                for back = 1, 3 do
                    local pg = groups[gi - back]
                    if not pg then break end
                    if pg.t == "np" and pg.np.pron then
                        local s = SUBJ[pg.np.pron.en] or OBJ_SUBJ[pg.np.pron.en]
                        local nf = SEARCH_FORM[s.k]
                        if nf then g.u.ru = nf .. g.u.ru:sub(#fw + 1) end
                        break
                    elseif pg.t ~= "vg" then break end
                end
            end
        end
        if g.t == "other" and g.u.kind == "op" and nx and nx.t == "np" and nx.np.case == nil and LooksLikeVerb(g.u.ru) then
            nx.np.case = ACC
        elseif g.t == "prep" then
            local p = g.u.p
            local target = nx and nx.t == "np" and nx.np or nil
            if target and (target.nouns[1] or target.pron or target.adjs[1]) then
                local info = HeadInfo(target)
                local use = p
                if g.u.en == "for" then
                    local cur = info and info.rec and CURRENCY[info.rec.lemma]
                    if (cur and (target.num or target.quant)) or g.priceCtx then use = { ru = "за", case = ACC } end
                end
                if info then
                    if p.inan and not info.animate then use = p.inan
                    elseif p.anim and info.animate then use = p.anim end
                end
                g.ru = use.ru; g.case = use.case
                target.case = use.case; target.afterPrep = true
            else
                g.ru = p.ru
            end
        elseif g.t == "vg" then
            local prev = groups[gi - 1]
            local main = g.main and g.main.reading
            local subjNP
            if g.invSubj then
                local s = SUBJ[g.invSubj.en] or OBJ_SUBJ[g.invSubj.en]
                g.subj = { p = s.p, n = s.n, g = s.g, k = s.k }
            elseif prev and prev.t == "other" and prev.u.kind == "op" and OP_SUBJ[(prev.u.ru or ""):match("^(%S+)") or ""]
                   and not prev.lastSep:find(CLAUSE_END) then
                g.subj = OP_SUBJ[prev.u.ru:match("^(%S+)")]
            elseif prev and prev.t == "np" and prev.np.case == nil and not prev.lastSep:find(CLAUSE_END)
                   and not prev.lastSep:find(",") then
                g.subj = SubjFeatures(prev.np)
                subjNP = prev
                prev.np.case = NOM
            end
            if IsPassive(g) and not g.passiveSwap then          -- "the boss was killed" -> "босса убили"
                if subjNP then subjNP.np.case = ACC end
                g.subj = { p = 3, n = "p", g = "m" }
            end
            local nxNP = (nx and nx.t == "np") and nx.np or nil
            -- possession / need: owner in genitive / dative, the thing in nominative
            if g.haveMain then
                if subjNP then subjNP.np.case = GEN; subjNP.np.afterPrep = true; subjNP.np.prefixPrep = "у" end
                if nxNP then
                    nxNP.case = g.neg and GEN or NOM
                    local h = HeadInfo(nxNP)
                    if h then g.objGender = h.gender; g.objNum = h.num end
                end
            elseif main and main.special == "need" then
                if subjNP then subjNP.np.case = DAT end
                local nvg = nx and nx.t == "vg" and nx.to
                g.nextIsInfinitive = nvg and true or false
                if nxNP then
                    nxNP.case = NOM
                    local h = HeadInfo(nxNP)
                    if h then g.objGender = h.gender; g.objNum = h.num end
                    if nxNP.quant or (nxNP.num and nxNP.num.val ~= 1) then g.objGender = "n"; g.objNum = "sg" end
                end
            elseif not main then                     -- copula: predicate is nominative
                if nxNP then nxNP.case = NOM; nxNP.predSubj = g.subj end
            elseif nxNP and nxNP.case == nil then
                local rec = main.rec
                local lem = rec and rec.lemma
                local gov = lem and VGOV[lem] or ACC
                local dit = DITRANS[main.base or ""]
                if dit and nxNP.pron and groups[gi + 2] and groups[gi + 2].t == "np" then
                    nxNP.case = DAT
                    groups[gi + 2].np.case = ACC
                else
                    nxNP.case = gov
                end
            end
            if main and main.form == "ing" and main.base == "go" and nx and nx.t == "vg" and nx.to then g.goingTo = true; nx.futInf = true end
            if main and main.form == "ing" and main.base == "go" and nx and nx.t == "other" and nx.u.kind == "op" then
                local r = nx.u.ru or ""
                local e = r:sub(-4)
                if e == "ть" or e == "ти" or e == "чь" then g.goingTo = true; g.goingOp = true end   -- "going to" + stored infinitive
            end
            if g.subj and g.subj.p == 3 and nxNP and nxNP.poss and (nxNP.poss.en == "his" or nxNP.poss.en == "her"
               or nxNP.poss.en == "its" or nxNP.poss.en == "their") and nxNP.case ~= NOM then nxNP.reflPoss = true end
            g.imperative = (g.subj == nil) and (not g.to) and (#g.auxes == 0) and (not g.seenBefore) and (not g.opBefore)
                           and main and main.form == "base" and not main.special
            -- the same verb group closes the subject of a following "to + verb"
        end
    end
    -- coordination: "tank and healer", "tank, healer": the same case
    for gi, g in ipairs(groups) do
        if g.t == "np" and g.np.case then
            local c1, c2 = groups[gi + 1], groups[gi + 2]
            local c3 = groups[gi + 3]
            local c2IsSubject = c2 and c2.t == "np" and ((c2.np.pron and c2.np.pron.subjOnly) or (c3 and c3.t == "vg"))
            if c1 and c1.t == "conj" and c1.u.cj.coord and c2 and c2.t == "np" and c2.np.case == nil and not c2IsSubject then
                c2.np.case = g.np.case; c2.np.afterPrep = g.np.afterPrep
            elseif c1 and c1.t == "np" and c1.np.case == nil and g.lastSep:match("^%s*,%s*$") and g.np.afterPrep then
                c1.np.case = g.np.case; c1.np.afterPrep = true
            end
        end
    end

    if G.Debug then
        for gi, g in ipairs(groups) do
            local d = g.t
            if g.np then d = d .. " case=" .. tostring(g.np.case) .. " pron=" .. tostring(g.np.pron and g.np.pron.en) .. " nouns=" .. #g.np.nouns end
            if g.t == "vg" then d = d .. " main=" .. tostring(g.main and g.main.en) .. " subj=" .. tostring(g.subj and g.subj.k) .. " need=" .. tostring(g.main and g.main.reading.special) end
            print("  [" .. gi .. "] " .. d)
        end
    end
    -- 4. render
    local out = {}
    local function emit(text, sep, isPrep)
        out[#out + 1] = { text = text, sep = sep, prep = isPrep }
    end
    local function emitWords(words, sep, firstPrep)
        if #words == 0 then
            if sep:find("[^%s]") and #out > 0 then out[#out].sep = out[#out].sep:gsub("^%s+$", "") .. sep:gsub("^%s+", "") end
            return
        end
        for k, wd in ipairs(words) do emit(wd, (k < #words) and " " or sep, false) end
    end
    for gi, g in ipairs(groups) do
        if g.pre then for _, a in ipairs(g.pre) do emit(a.ru, " ", false) end end
        if g.t == "prep" then
            if g.ru and g.ru ~= "" then emit(g.ru, g.u.sep, true) end
        elseif g.t == "conj" then
            emit(g.u.dst or g.u.cj.ru, g.u.sep, false)
        elseif g.t == "np" then
            local np = g.np
            local words, info
            local case = np.case or NOM
            if np.prefixPrep then emit(np.prefixPrep, " ", true) end
            local ps = np.predSubj
            local opt = { afterPrep = np.afterPrep or nil }
            if ps then opt.gender = ps.g; opt.num = (ps.n == "p") and "pl" or "sg" end
            words, info = RenderNP(np, case, opt)
            -- predicate adjective after "it / this": это хорошо
            if ps and ps.k == "оно" and not np.nouns[1] and np.adjs[1] and np.adjs[#np.adjs].reading.degree == nil then
                local short = Morph.Form(np.adjs[#np.adjs].reading.rec, 27)
                if short then words[#words] = short end
            end
            emitWords(words, g.lastSep)
        elseif g.t == "vg" then
            local ctx = { subj = g.subj, objGender = g.objGender, objNum = g.objNum,
                          nextIsInfinitive = g.nextIsInfinitive, imperative = g.imperative }
            local words = RenderVG(g, ctx)
            emitWords(words, g.lastSep)
        else
            local it = g.u
            emit(it.ru or it.dst or it.raw or it.en or "", it.sep, false)
        end
    end
    Euphony(out)
    local parts = {}
    for _, o in ipairs(out) do parts[#parts + 1] = o.text .. o.sep end
    return (table.concat(parts):gsub("%s+$", ""))
end

-- stored phrases made only of function words ("i have", "do you have", "go to"-like glue) are
-- better built by the grammar than taken from the dictionary as a fixed chunk
function G.SkipPhrase(key)
    local n = 0
    for w in key:gmatch("%S+") do
        n = n + 1
        if not (SUBJ[w] or OBJ[w] or AUX[w] or CONTR[w] or DET[w] or POSS[w] or PREPS[w] or w == "to" or w == "not"
                or w == "need" or w == "needs" or w == "have" or w == "has" or w == "had" or w == "going" or w == "gonna") then return false end
    end
    return n >= 2
end

function G.IsReady()
    return ZamestoTV_RuMorph ~= nil and next(ZamestoTV_RuMorph.N or {}) ~= nil
end

return G
