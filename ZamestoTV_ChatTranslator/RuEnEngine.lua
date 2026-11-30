local Engine = {}
ZamestoTV_RuEn = Engine

local UNKNOWN_COLOR = "|cffffa860"
local MAX_PHRASE    = 7

-------------------------------------------------------------
-- tiny helpers (everything is byte based, Cyrillic = 2 bytes)
-------------------------------------------------------------
local function Lower(s)
    s = s:lower()
    s = s:gsub("\208([\128-\175])", function(c)
        local b = c:byte()
        if b == 129 then return "\209\145" end                                  -- Ё -> ё
        if b >= 144 and b <= 159 then return "\208" .. string.char(b + 32) end  -- А-П
        if b >= 160 and b <= 175 then return "\209" .. string.char(b - 32) end  -- Р-Я
        return nil
    end)
    return s
end

-- number of characters (not bytes)
local function CLen(s)
    local _, n = s:gsub("[^\128-\191]", "")
    return n
end

local function EndsWith(s, suf)
    return #s >= #suf and s:sub(-#suf) == suf
end

local function Fields(s)
    local t = {}
    for f in (s .. "|"):gmatch("([^|]*)|") do t[#t + 1] = f end
    return t
end

local function IsBlank(s) return s:match("^%s*$") ~= nil end

-------------------------------------------------------------
-- English inflection
-------------------------------------------------------------
local function RegPlural(s)
    if s:match("[sxz]$") or s:match("ch$") or s:match("sh$") then return s .. "es" end
    if s:match("[^aeiou]y$") then return s:sub(1, -2) .. "ies" end
    return s .. "s"
end

local THIRD_IRREGULAR = { have = "has", ["do"] = "does", go = "goes", be = "is", can = "can", could = "could" }

local function ThirdPerson(base)
    local first, rest = base:match("^(%S+)(.*)$")
    if not first then return base end
    return (THIRD_IRREGULAR[first] or RegPlural(first)) .. rest
end

local function PastTense(entry, base)
    local f = Fields(entry)
    if f[2] and f[2] ~= "" then return f[2] end
    if base:match("e$") then return base .. "d" end
    if base:match("[^aeiou]y$") then return base:sub(1, -2) .. "ied" end
    return base .. "ed"
end

-------------------------------------------------------------
-- Morphology tables
-------------------------------------------------------------
local CAND = { "ть", "ать", "ять", "еть", "ить", "уть", "овать", "евать", "ыть", "оть" }
local OVA  = { "овать", "евать" }

-- { ending, tense, person, possible infinitive endings }
local VMAIN = {
    { "ла", "past", "", { "ть" } }, { "ло", "past", "", { "ть" } },
    { "ли", "past", "", { "ть" } }, { "л",  "past", "", { "ть" } },
    { "уешь", "pres", "2s", OVA }, { "ует", "pres", "3s", OVA }, { "уем", "pres", "1p", OVA },
    { "уете", "pres", "2p", OVA }, { "уют", "pres", "3p", OVA }, { "ую", "pres", "1s", OVA },
    { "ешь", "pres", "2s", CAND }, { "ёшь", "pres", "2s", CAND },
    { "ет",  "pres", "3s", CAND }, { "ёт",  "pres", "3s", CAND },
    { "ем",  "pres", "1p", CAND }, { "ём",  "pres", "1p", CAND },
    { "ете", "pres", "2p", CAND }, { "ёте", "pres", "2p", CAND },
    { "ют",  "pres", "3p", CAND }, { "ут",  "pres", "3p", CAND },
    { "ишь", "pres", "2s", CAND }, { "ит",  "pres", "3s", CAND },
    { "им",  "pres", "1p", CAND }, { "ите", "pres", "2p", CAND },
    { "ят",  "pres", "3p", CAND }, { "ат",  "pres", "3p", CAND },
    { "ю",   "pres", "1s", CAND }, { "у",   "pres", "1s", CAND },
}

local VIMP = {
    { "йте", "imp", "", { "ть" } }, { "ьте", "imp", "", { "ить" } },
    { "й",   "imp", "", { "ть" } },
    { "и",   "imp", "", { "ть", "ать", "ять", "еть", "ить" } },
    { "ь",   "imp", "", { "ить" } },
    { "уйте", "imp", "", OVA }, { "уй", "imp", "", OVA },   -- агитируй / адресуйте
}

local AE  = { "а", "", "я", "ь", "й", "о", "е" }
local AE2 = { "я", "ь", "й", "е", "ия", "ие" }

-- { ending, mode (p = plural, a = ambiguous, s = singular), lemma endings }
local NRULES = {
    { "ами", "p", AE }, { "ями", "p", AE2 }, { "ах", "p", AE }, { "ях", "p", AE2 },
    { "ам",  "p", AE }, { "ям",  "p", AE2 },
    { "ов",  "p", { "", "й", "ь" } }, { "ев", "p", { "й", "ь", "" } },
    { "ей",  "p", { "ь", "й", "я", "а" } },
    { "ы",   "a", { "а", "", "ь", "о" } },
    { "и",   "a", { "а", "я", "ь", "й", "", "ие", "ия", "о" } },
    { "ом",  "s", { "", "о" } }, { "ем", "s", { "ь", "й", "е", "ие" } },
    { "ой",  "s", { "а", "я" } }, { "ою", "s", { "а", "я" } },
    { "а",   "s", { "", "о", "ь", "й" } }, { "я", "s", { "й", "ь", "е", "ие" } },
    { "у",   "s", { "а", "", "о", "ь", "й" } }, { "ю", "s", { "я", "ь", "й", "е" } },
    { "е",   "s", { "а", "", "я", "ь", "й", "о", "ие", "ия" } },
    -- v4.3 additions (only reached when nothing above matched)
    { "ий",  "p", { "ия", "ие" } },                      -- аварий, абстракций
    { "ии",  "s", { "ия", "ие" } },                      -- в бедствии, в аварии
    { "ию",  "s", { "ия" } },                            -- аварию
    { "ью",  "s", { "ь" } },                             -- акварелью, радостью
    { "цами", "p", { "ец" } }, { "цам", "p", { "ец" } }, { "цах", "p", { "ец" } },
    { "цев", "p", { "ец" } },  { "цы",  "p", { "ец" } },                   -- американцами
    { "цем", "s", { "ец" } },  { "ца",  "s", { "ец" } },
    { "цу",  "s", { "ец" } },  { "це",  "s", { "ец" } },
    { "ок",  "p", { "ка" } },  { "ек",  "p", { "ка" } },                   -- девушек, ручек
    { "ком", "s", { "ок", "ек" } }, { "ка", "s", { "ок", "ек" } },
    { "ку",  "s", { "ок", "ек" } }, { "ке", "s", { "ок", "ек" } },         -- белка (от белок)
    { "ки",  "a", { "ок", "ек" } },
}

local ASUF = { "ого", "его", "ому", "ему", "ыми", "ими", "ым", "им", "ом", "ем", "ая", "яя",
               "ую", "юю", "ое", "ее", "ые", "ие", "ых", "их", "ой", "ей", "ою", "ею", "ый", "ий" }
local AEND = { "ый", "ий", "ой" }
local ASHORT = { { "а", AEND }, { "о", AEND }, { "ы", AEND }, { "и", { "ий", "ый" } },
                 { "ен", { "ный" } }, { "ён", { "ный" } }, { "ок", { "кий" } }, { "ек", { "кий" } },
                 { "на", { "ный" } } }

-- after these words a noun ending in -ы/-и is usually singular genitive
local GEN_TRIG = {}
for _, w in ipairs({ "нет", "без", "для", "из", "от", "до", "у", "около", "после",
                     "вместо", "кроме", "возле", "с", "со" }) do GEN_TRIG[w] = true end

local PRON  = { I = true, you = true, we = true, he = true, she = true, it = true,
                they = true, who = true, everyone = true }
local INTER = { what = true, how = true, where = true, why = true, when = true,
                who = true, which = true }

local SUBJ  = { I = true, we = true, you = true, he = true, she = true, they = true }

local PERSON_PRONOUN = { ["1s"] = "I", ["2s"] = "you", ["1p"] = "we", ["2p"] = "you" }

-------------------------------------------------------------
-- Word resolution
-------------------------------------------------------------
local D -- dictionary tables (looked up lazily, files load before this one)

local function NounResult(lemma, mode, prev)
    local f = Fields(D.N[lemma])
    local sg, pl = f[1], f[2]
    if pl == "" then pl = nil end
    local plural = false
    if mode == "p" then
        plural = true
    elseif mode == "a" then
        plural = not GEN_TRIG[prev]
    end
    if pl == "-" then plural = false end
    if plural then return { pos = "n", en = pl or RegPlural(sg) } end
    return { pos = "n", en = sg }
end

local function ResolveOne(w, prev)
    local X, F, U, V, N, A = D.X, D.F, D.U, D.V, D.N, D.A

    local v = X[w]
    if v then return { pos = "x", en = v } end

    v = U[w]
    if v then return { pos = "aux", person = Fields(v)[2] } end

    v = F[w]
    if v then
        local f = Fields(v)
        if V[f[1]] then return { pos = "v", lemma = f[1], tense = f[2], person = f[3] or "" } end
    end

    if V[w] then return { pos = "v", lemma = w, tense = "inf", person = "" } end
    if N[w] then return NounResult(w, "s", prev) end
    if A[w] then return { pos = "a", en = A[w] } end

    local n = CLen(w)

    -- nouns
    for _, r in ipairs(NRULES) do
        local suf = r[1]
        if EndsWith(w, suf) and n - CLen(suf) >= 2 then
            local st = w:sub(1, #w - #suf)
            for _, e in ipairs(r[3]) do
                if N[st .. e] then return NounResult(st .. e, r[2], prev) end
            end
        end
    end

    -- verbs (reflexive "-ся / -сь" is stripped first and re-added to the lemma)
    local refl, ww = false, w
    if (EndsWith(w, "ся") or EndsWith(w, "сь")) and n > 4 then
        refl, ww = true, w:sub(1, #w - 4)
    end
    local wl = CLen(ww)
    for _, r in ipairs(VMAIN) do
        local suf = r[1]
        if EndsWith(ww, suf) and wl - CLen(suf) >= 1 then
            local st = ww:sub(1, #ww - #suf)
            for _, e in ipairs(r[4]) do
                local lem = st .. e .. (refl and "ся" or "")
                if V[lem] then return { pos = "v", lemma = lem, tense = r[2], person = r[3] } end
            end
        end
    end

    -- adjectives
    for _, suf in ipairs(ASUF) do
        if EndsWith(w, suf) and n - CLen(suf) >= 2 then
            local st = w:sub(1, #w - #suf)
            for _, e in ipairs(AEND) do
                local a = A[st .. e]
                if a then return { pos = "a", en = a } end
            end
        end
    end

    -- short adjective forms: красива / красиво / красивы / красив (v4.3)
    for _, r in ipairs(ASHORT) do
        local suf = r[1]
        if EndsWith(w, suf) and n - CLen(suf) >= 3 then
            local st = w:sub(1, #w - #suf)
            for _, e in ipairs(r[2]) do
                local a = A[st .. e]
                if a then return { pos = "a", en = a } end
            end
        end
    end

    -- imperatives (last: "-и" / "-й" collide with plurals)
    for _, r in ipairs(VIMP) do
        local suf = r[1]
        if EndsWith(ww, suf) and wl - CLen(suf) >= 2 then
            local st = ww:sub(1, #ww - #suf)
            for _, e in ipairs(r[4]) do
                local lem = st .. e .. (refl and "ся" or "")
                if V[lem] then return { pos = "v", lemma = lem, tense = r[2], person = r[3] } end
            end
        end
    end

    return nil
end

local resolveCache, resolveCount = {}, 0

local function Resolve(w, prev)
    local key = w .. (GEN_TRIG[prev] and "\1" or "")
    local hit = resolveCache[key]
    if hit == nil then
        hit = ResolveOne(w, prev)
        if not hit and w:find("\209\145", 1, true) then
            hit = ResolveOne((w:gsub("\209\145", "\208\181")), prev) -- ё -> е
        end
        if resolveCount > 4000 then resolveCache, resolveCount = {}, 0 end
        resolveCache[key] = hit or false
        resolveCount = resolveCount + 1
    end
    if not hit then return nil end
    local copy = {}
    for k, v in pairs(hit) do copy[k] = v end
    return copy
end

-------------------------------------------------------------
-- Tokenizer: Cyrillic words (with inner hyphens) vs. everything else
-------------------------------------------------------------
local function IsCyr(s, i)
    local b = s:byte(i)
    if b ~= 208 and b ~= 209 then return false end
    local c = s:byte(i + 1)
    return c ~= nil and c >= 128 and c <= 191
end

local function Tokenize(s)
    local toks, i, n = {}, 1, #s
    while i <= n do
        if IsCyr(s, i) then
            local j = i
            while j <= n do
                if IsCyr(s, j) then
                    j = j + 2
                elseif s:byte(j) == 45 and j > i and IsCyr(s, j + 1) then
                    j = j + 1
                else
                    break
                end
            end
            toks[#toks + 1] = { ru = s:sub(i, j - 1) }
            i = j
        else
            local j = i + 1
            while j <= n and not IsCyr(s, j) do j = j + 1 end
            toks[#toks + 1] = { sep = s:sub(i, j - 1) }
            i = j
        end
    end
    return toks
end

-------------------------------------------------------------
-- Grammar + rendering
-------------------------------------------------------------
local function PrevWord(res, k)
    local j = k - 1
    while j >= 1 do
        local r = res[j]
        if r.ru then return j end
        if not IsBlank(r.sep) then return nil end
        j = j - 1
    end
    return nil
end

local function NextWord(res, k)
    local j = k + 1
    while j <= #res do
        local r = res[j]
        if r.ru then return j end
        if not IsBlank(r.sep) then return nil end
        j = j + 1
    end
    return nil
end

local function NeedPronoun(res, person, start)
    local pj = PrevWord(res, start)
    local pen = pj and res[pj].en or ""
    if PERSON_PRONOUN[person] and not PRON[pen] then
        return PERSON_PRONOUN[person], INTER[pen:lower()] == true
    end
    return nil, false
end

local function UpperFirst(s) return s:sub(1, 1):upper() .. s:sub(2) end

local function BaseOf(lemma) return Fields(D.V[lemma])[1] end

local function Grammar(res)
    for k = 1, #res do
        local r = res[k]
        if r.ru and not r.done then
            local pos = r.pos

            -- phrase already contains the subject ("we're gathering"):
            -- drop the pronoun that was translated separately before it
            if pos == "p" then
                local first = r.en:match("^(%a+)")
                if first and SUBJ[first] then
                    local pj = PrevWord(res, k)
                    local p = pj and res[pj]
                    if p and p.pos == "x" and (p.en or ""):lower() == first:lower() then
                        local b1, b2 = p.ru:byte(1, 2)
                        local cap = (b1 == 208 and (b2 == 129 or (b2 >= 144 and b2 <= 175)))
                        p.done, p.en = true, ""
                        if cap then r.en = UpperFirst(r.en) end
                    end
                end
            end

            -- "его / её / их": him/her/them after a verb, his/her/their otherwise
            if pos == "x" and r.en:find(";", 1, true) then
                local a, b = r.en:match("^(.-);(.*)$")
                local pj = PrevWord(res, k)
                r.en = (pj and res[pj].pos == "v") and b or a
            end

            -- "мы все" -> "we all"
            if pos == "x" and Lower(r.ru) == "все" then
                local pj = PrevWord(res, k)
                if pj and PRON[res[pj].en or ""] then r.en = "all" end
            end

            if pos == "neg" then
                local nxt = NextWord(res, k)
                local n = nxt and res[nxt]
                if n and n.pos == "aux" then
                    local nn = NextWord(res, nxt)
                    local pr = NeedPronoun(res, n.person, k)
                    r.en = (pr and (pr .. " ") or "") .. "won't"
                    n.done, n.en = true, ""
                    if nn and res[nn].pos == "v" and res[nn].tense == "inf" then res[nn].noto = true end
                    r.pos = "neg_done"
                elseif n and n.pos == "v" then
                    local lem, base = n.lemma, BaseOf(n.lemma)
                    if lem == "быть" and n.tense == "past" then
                        r.en = (Lower(n.ru) == "были") and "weren't" or "wasn't"
                        n.done, n.en = true, ""
                    else
                        local aux, b
                        if n.tense == "past" then
                            aux, b = "didn't", base
                        elseif n.tense == "pres" and n.person == "3s" then
                            aux, b = "doesn't", base
                        elseif n.tense == "inf" then
                            aux, b = "not", base
                            if lem == "мочь" or lem == "смочь" then aux, b = "can't", "" end
                        else
                            aux, b = "don't", base
                        end
                        local pr
                        if n.tense == "pres" then pr = NeedPronoun(res, n.person, k) end
                        if lem == "мочь" and n.tense == "pres" then aux, b = "can't", "" end
                        r.en = (pr and (pr .. " ") or "") .. aux .. ((b ~= "") and (" " .. b) or "")
                        n.done, n.en = true, ""
                    end
                end

            elseif pos == "aux" then
                local nn = NextWord(res, k)
                local pr = NeedPronoun(res, r.person, k)
                if nn and res[nn].pos == "v" and res[nn].tense == "inf" then
                    r.en = (pr and (pr .. " ") or "") .. "will"
                    res[nn].noto = true
                else
                    r.en = (pr and (pr .. " ") or "") .. "will be"
                end

            elseif pos == "v" then
                local lem, t = r.lemma, r.tense
                local base = BaseOf(lem)
                local pj = PrevWord(res, k)
                local en = base
                if t == "past" then
                    if lem == "быть" then
                        en = (Lower(r.ru) == "были") and "were" or "was"
                    else
                        en = PastTense(D.V[lem], base)
                    end
                elseif t == "pres" then
                    en = (r.person == "3s") and ThirdPerson(base) or base
                    if lem == "быть" and r.person ~= "3s" then
                        en = (r.person == "1s") and "am" or "are"
                    end
                    local pr, inter = NeedPronoun(res, r.person, k)
                    -- "что ты делаешь" -> "what do you do"
                    if pj and PRON[res[pj].en or ""] then
                        local pj2 = PrevWord(res, pj)
                        if pj2 and INTER[(res[pj2].en or ""):lower()] then
                            res[pj].en = ((r.person == "3s") and "does " or "do ") .. res[pj].en
                            en = base
                        end
                    end
                    if pr then
                        if inter then en = "do " .. pr .. " " .. base else en = pr .. " " .. en end
                    end
                elseif t == "inf" then
                    if not r.noto and pj and res[pj].pos == "v" and res[pj].tense ~= "imp"
                       and res[pj].lemma ~= "мочь" and res[pj].lemma ~= "смочь"
                       and res[pj].lemma ~= "уметь" then
                        en = "to " .. base
                    end
                end
                r.en = en
            end
        end
    end
end

local function Render(res, ulist)
    local plain, col, unknown, skip = {}, {}, 0, false
    for k = 1, #res do
        local r = res[k]
        if r.sep then
            if skip and r.sep:match("^%s+$") then
                skip = false
            else
                skip = false
                plain[#plain + 1] = r.sep
                col[#col + 1] = r.sep
            end
        else
            local en = r.en or ""
            if r.done and en == "" then
                -- token merged into a neighbour: remove the blank before it,
                -- or (if there is none) the blank after it
                local last = plain[#plain]
                if last and last:match("^%s+$") then
                    plain[#plain] = nil
                    col[#col] = nil
                else
                    skip = true
                end
            else
                if r.known then
                    local src = r.ru:gsub("%-", "")
                    local letters = select(2, src:gsub("[\208\209][\128-\191]", ""))
                    local ups = select(2, src:gsub("\208[\129\144-\175]", ""))
                    if en ~= "" then
                        if letters >= 2 and ups == letters then
                            if r.pos ~= "p" or #en < 6 then en = en:upper() end
                        elseif ups >= 1 and src:byte(1) == 208 then
                            local b2 = src:byte(2)
                            if b2 == 129 or (b2 >= 144 and b2 <= 175) then en = UpperFirst(en) end
                        end
                    end
                    plain[#plain + 1] = en
                    col[#col + 1] = en
                else
                    unknown = unknown + 1
                    if ulist then ulist[#ulist + 1] = r.ru end
                    plain[#plain + 1] = r.ru
                    col[#col + 1] = UNKNOWN_COLOR .. r.ru .. "|r"
                end
            end
        end
    end
    return table.concat(plain), table.concat(col), unknown
end

-------------------------------------------------------------
-- One text part (no links inside)
-------------------------------------------------------------
local function TranslateSegment(text, ulist)
    local toks = Tokenize(text)
    local res, i, nt = {}, 1, #toks

    while i <= nt do
        local t = toks[i]
        if t.sep then
            res[#res + 1] = t
            i = i + 1
        else
            -- collect up to MAX_PHRASE words separated by blanks only
            local idxs, j = { i }, i
            while #idxs < MAX_PHRASE do
                local sp, nx = toks[j + 1], toks[j + 2]
                if sp and nx and sp.sep and sp.sep:match("^%s+$") and nx.ru then
                    j = j + 2
                    idxs[#idxs + 1] = j
                else
                    break
                end
            end

            local matched = false
            local lows = {}
            for q = 1, #idxs do lows[q] = Lower(toks[idxs[q]].ru) end
            for n = #idxs, 1, -1 do
                local key = table.concat(lows, " ", 1, n)
                local en = D.P[key]
                if not en and key:find("\209\145", 1, true) then
                    en = D.P[(key:gsub("\209\145", "\208\181"))]
                end
                if en then
                    res[#res + 1] = { ru = t.ru, en = en, pos = "p", known = true }
                    i = idxs[n] + 1
                    matched = true
                    break
                end
            end

            if not matched then
                local w = lows[1]
                local prevw = ""
                for q = #res, 1, -1 do
                    local pr = res[q]
                    if pr.ru then prevw = Lower(pr.ru) break end
                    if not IsBlank(pr.sep) then break end
                end

                if w == "не" then
                    res[#res + 1] = { ru = t.ru, pos = "neg", en = "not", known = true }
                else
                    local r = Resolve(w, prevw)
                    if r then
                        r.ru, r.known = t.ru, true
                    else
                        r = { ru = t.ru, en = t.ru, pos = "?", known = false }
                    end
                    res[#res + 1] = r
                end
                i = i + 1
            end
        end
    end

    Grammar(res)
    return Render(res, ulist)
end

-------------------------------------------------------------
-- Protected parts: links, textures, raid markers, URLs
-------------------------------------------------------------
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

local function ProtectedEnd(s, i)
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

-------------------------------------------------------------
-- Public API
-------------------------------------------------------------
function Engine.IsReady()
    D = ZamestoTV_RuEnData
    return D ~= nil and D.P ~= nil and D.X ~= nil
end

function Engine.Translate(text)
    if type(text) ~= "string" or text == "" then return "", "", 0 end
    if not Engine.IsReady() then return nil end
    text = NormalizeSpaces(text)

    local plainOut, colOut, unknown, ulist = {}, {}, 0, {}
    local len, i, textStart = #text, 1, 1

    local function flush(untilPos)
        if untilPos >= textStart then
            local seg = text:sub(textStart, untilPos)
            local p, c, u = TranslateSegment(seg, ulist)
            plainOut[#plainOut + 1] = p
            colOut[#colOut + 1] = c
            unknown = unknown + u
        end
    end

    while i <= len do
        local b = text:byte(i)
        local e
        if b == 124 or b == 123 or b == 104 or b == 72 or b == 119 or b == 87 then
            e = ProtectedEnd(text, i)
        end
        if e then
            flush(i - 1)
            local prot = text:sub(i, e)
            plainOut[#plainOut + 1] = prot
            colOut[#colOut + 1] = prot
            i = e + 1
            textStart = i
        else
            i = i + 1
        end
    end
    flush(len)

    local plain = table.concat(plainOut)
    local col   = table.concat(colOut)
    plain = plain:gsub(" +", " "):gsub("%f[%a]i%f[%A]", "I")
    col   = col:gsub(" +", " "):gsub("%f[%a]i%f[%A]", "I")
    return plain, col, unknown, ulist
end
