--[[-------------------------------------------------------------------------
    Glyphic - Accent.lua
    Dialect "accents" for chat: instead of replacing words with a constructed
    language (see Language.lua), this rewrites your ENGLISH into a spoken accent,
    e.g. Dwarven "I cannae do this, aye!" or Troll "Stay away from da voodoo, mon."

    An accent is data-driven:
      * swaps    : whole-word lexical/phonetic swaps, grouped into tiers:
                   swaps = { [10] = { you = "ye" }, ... }. The tier number is
                   authoring order only, lightest markers low and heaviest
                   respellings high; when a word sits in two tiers the lower one
                   wins. It no longer gates anything.
      * patterns : Lua gsub rules { pattern, repl, tier } applied in order to a
                   word (lowercased), e.g. { "ing$", "in'", 20 }.
      * tails    : occasional sentence-end interjections (", aye!", ", mon.").
                   How often they fire is the player's "Interjections" dial,
                   unless the accent overrides it with tailRate/tailMinWords/
                   tailGap -- which only an accent that is nothing but tails
                   should do. See reg("legend") for the one that does.

    Strength (0-100) is the percentage of words that take the accent, each one in
    its full form (see wordAccented). It used to switch whole tiers on at their
    threshold, which made the slider dead between tiers and then change half a
    sentence in one step (Dwarven's 24% -> 25% turned on "tae", "o'", "an'",
    "nae", "whit"... all at once).
---------------------------------------------------------------------------]]

local ADDON, ns = ...
local L = ns.L
ns = ns or {}

local Accent = {}
ns.Accent = Accent

local strbyte, strlen, strsub = string.byte, string.len, string.sub
-- Language.lua's letter-aware case functions, so a French "École" keeps its
-- capital through a swap. Identical to string.lower/upper on ASCII.
local Text = ns.Text or { Lower = string.lower, Upper = string.upper, Len = string.len,
    First = function(s) return strsub(s, 1, 1) end }
local strlower, strupper = Text.Lower, Text.Upper

local function hashString(s)
    local h = 5381
    for i = 1, strlen(s) do
        h = (h * 33 + strbyte(s, i)) % 2147483648
    end
    return h
end

local function isUpper(ch) return strupper(ch) == ch and strlower(ch) ~= ch end

-- Spans that must survive an accent untouched: the "|"-led escape sequences
-- listed in Language.lua's MARKUP_PATTERNS (hyperlinks, textures, atlases,
-- colors, URLs), plus [bracketed] text and (parenthetical) OOC asides. The
-- escape list is shared rather than repeated here, because an accent that
-- protects a different set from the translator is a bug waiting to happen --
-- swap tables only spare a link's innards by luck. We stash them behind a
-- placeholder that the
-- word matcher can't touch, then restore them afterwards. \002 + digits is safe:
-- the WORD pattern below only matches letters, so placeholders pass straight
-- through the swap/pattern pass.
local ACCENT_PLACEHOLDER = "\002"

local function protectSpans(text, protectStars, keep)
    local saved = {}
    local n = 0
    local function stash(seg)
        n = n + 1
        saved[n] = seg
        return ACCENT_PLACEHOLDER .. n .. ACCENT_PLACEHOLDER
    end
    local out = ns.StashMarkup(text, stash)             -- links, textures, colors, URLs
    if keep and ns.StashKeptWords then                  -- the player's own kept words
        out = ns.StashKeptWords(out, stash, keep)
    end
    out = out:gsub("%b[]", stash)                       -- [bracketed] labels
    out = out:gsub("%b()", stash)                       -- (OOC asides)
    -- Inline *emote* actions are treated like emotes: only accented when the
    -- player has opted into emote accents (otherwise stashed = left as plain).
    if protectStars then
        out = out:gsub("%*[^%*]+%*", stash)
    end
    return out, saved, n
end

local function restoreSpans(text, saved, n)
    if n == 0 then return text end
    return (text:gsub(ACCENT_PLACEHOLDER .. "(%d+)" .. ACCENT_PLACEHOLDER, function(i)
        return saved[tonumber(i)] or ""
    end))
end

local function applyCase(original, out)
    if strlen(original) == 0 or strlen(out) == 0 then return out end
    if Text.Len(original) > 1 and strupper(original) == original then
        return strupper(out)
    end
    if isUpper(Text.First(original)) then
        local first = Text.First(out)
        return strupper(first) .. strsub(out, strlen(first) + 1)
    end
    return out
end

-- Strength is the share of words that take the accent: a word is accented when
-- its own hash falls under the strength, so 25% accents about a quarter of the
-- words the accent has rules for, and each step of the slider adds about 1% more.
-- Keyed on the word alone, so "you" is "ye" everywhere in a line or nowhere, and
-- an accented word is always in its full (100%) form -- a partial accent is
-- fewer words changed, never lighter spellings of all of them. The salt keeps
-- this independent of Language.WordTranslates, or the words a tongue leaves in
-- English would be exactly the ones the accent skips.
local function wordAccented(lower, strength)
    if strength >= 100 then return true end
    return (hashString("toa-accent:" .. lower) % 100) < strength
end

-- Grammar a word swap can't reach: "I want" -> "I be wantin'". An accent
-- opts in with `habitual = { subjects = {...}, verbs = { verb = "verbin'" } }`;
-- a subject followed directly by one of those verbs gains "be" and the verb's
-- -in' form, when the verb passes the word gate. Walked word by word rather
-- than with a two-word pattern, because gsub consumes its matches: "that I
-- want" would pair "that I" and step straight past "I want".
-- Three in one sentence ("I be tinkin' we be needin'... dey be wantin'") is
-- the phrase-repeating problem that got "I an' I" removed; the word gate is
-- what thins it out below full strength.
local function applyHabitual(text, h, strength)
    local spans = {}
    for s, word, e in text:gmatch("()([%a\195-\197][%a\128-\191\195-\197']*)()") do
        spans[#spans + 1] = { s = s, e = e, word = word }
    end
    local hits = {}
    for i = 1, #spans - 1 do
        local subj, verb = spans[i], spans[i + 1]
        local lverb = strlower(verb.word)
        if h.verbs[lverb] and h.subjects[strlower(subj.word)]
            and wordAccented(lverb, strength)
            and strsub(text, subj.e, verb.s - 1):match("^ +$") then
            hits[#hits + 1] = verb
        end
    end
    -- Spliced from the end so earlier positions stay valid.
    for i = #hits, 1, -1 do
        local verb = hits[i]
        text = strsub(text, 1, verb.s - 1) .. "be "
            .. applyCase(verb.word, h.verbs[strlower(verb.word)]) .. strsub(text, verb.e)
    end
    return text
end

Accent.DEFAULT = "dwarf"

local ACCENTS = {}
local ORDER = {}

-- reg() flattens the tiered `swaps` table into fast lookup maps:
--   def._wordTo[en] = replacement,  def._wordAt[en] = its tier.
-- If the same word appears in several tiers, the lowest tier wins.
local function compile(id, def)
    def.id = id
    def._wordTo = {}
    def._wordAt = {}
    if def.swaps then
        for threshold, map in pairs(def.swaps) do
            for en, repl in pairs(map) do
                if def._wordAt[en] == nil or threshold < def._wordAt[en] then
                    def._wordTo[en] = repl
                    def._wordAt[en] = threshold
                    -- An empty replacement DROPS the word (e.g. Russian/Chinese
                    -- English has no articles). Flagged so Apply() tidies the
                    -- leftover spaces only for accents that actually do this.
                    if repl == "" then def._hasDrops = true end
                end
            end
        end
    end
    def.patterns = def.patterns or {}
    def.tails = def.tails or {}
    return def
end

local function reg(id, def)
    ACCENTS[id] = compile(id, def)
    ORDER[#ORDER + 1] = id
end

-- The same accent for speakers of another language: a dialect of that language
-- standing in for the English one, in the same swaps/patterns/tails shape (see
-- Content/). Only rate overrides carry over from the English; the name, hidden
-- state and place in the list stay the accent's own.
function Accent.AddLocale(code, id, def)
    local base = ACCENTS[id]
    if not base or type(def) ~= "table" then return false end
    compile(id, def)
    for _, k in ipairs({ "tailRate", "tailMinWords", "tailGap" }) do
        if def[k] == nil then def[k] = base[k] end
    end
    base.locales = base.locales or {}
    base.locales[code] = def
    return true
end

-- The accent's rules for the language Glyphic is in, or nil where it has none:
-- English rules on French words would only mangle them, so such an accent
-- leaves the line alone rather than half-applying.
local function forLocale(acc)
    local code = ns.ActiveLocale and ns.ActiveLocale() or "enUS"
    if code == "enUS" then return acc end
    return acc.locales and acc.locales[code] or nil
end

-- Languages that put a space before ! ? ; and :, which tidying up after a
-- dropped word must leave in place.
Accent.SPACED_PUNCTUATION = { frFR = true }

function Accent.HasLocale(id, code)
    local acc = ACCENTS[id or ""]
    if not acc then return false end
    if (code or "enUS") == "enUS" then return true end
    return (acc.locales and acc.locales[code]) and true or false
end

--=========================================================================--
--  Accent definitions
--
--  swaps[tier] = { english = replacement, ... }   (tier is authoring order only)
--    tier ~10  : iconic markers you'd hear even from a mild speaker
--    tier ~25  : common function-word shifts
--    tier ~45  : broad vowel/word respelling
--    tier ~70+ : heavy dialect spelling
--  patterns = { { luaPattern, repl, tier }, ... }   (for words with no swap)
--=========================================================================--

-- Speaking plainly is a voice like any other, so "no accent" is an entry in the
-- list rather than a separate on/off switch beside it. One control answers "how
-- do I sound", instead of a checkbox that silently overrode a dropdown -- which
-- is the shape the old accent.enabled flag had.
--
-- Registered first so it heads the dropdown, and empty so that even if something
-- routes past the early-out in Accent.Apply it is still a no-op.
Accent.NONE = "none"
reg("none", { name = L["None (speak plainly)"], swaps = {}, patterns = {}, tails = {} })

-- Dwarven == broad Scots. Real Scots writing: ye/yer, -in', cannae/dinnae,
-- tae/frae/o', oot/hoose/doon, and the classic -icht for -ight (nicht/licht).
reg("dwarf", {
    name = L["Dwarven"],
    swaps = {
        [10] = {
            i = "ah", ["i'm"] = "ah'm", you = "ye", ["you're"] = "ye're",
            your = "yer", yes = "aye", ["can't"] = "cannae", cannot = "cannae",
            ["don't"] = "dinnae", know = "ken", little = "wee", small = "wee",
            friend = "laddie", good = "braw", man = "lad", boy = "lad",
            woman = "lass", girl = "lass", child = "bairn",
        },
        [25] = {
            my = "ma", to = "tae", of = "o'", ["and"] = "an'", ["not"] = "nae",
            no = "nae", going = "gaun", doing = "daein", ["isn't"] = "isnae",
            ["wasn't"] = "wasnae", ["doesn't"] = "doesnae", ["won't"] = "willnae",
            ["couldn't"] = "couldnae", ["wouldn't"] = "wouldnae",
            ["shouldn't"] = "shouldnae", so = "sae", from = "frae", have = "hae",
            ["do"] = "dae", give = "gie", well = "weel", all = "aw", more = "mair",
            where = "whaur", what = "whit", who = "wha", when = "whan", how = "hoo",
            now = "noo",
        },
        [45] = {
            out = "oot", about = "aboot", down = "doon", town = "toon",
            house = "hoose", mouth = "mooth", our = "oor", round = "roond",
            found = "foond", sound = "soond", ground = "groond",
            without = "withoot", one = "yin", two = "twa", own = "ain",
            old = "auld", cold = "cauld", told = "tauld", gold = "gowd",
            hold = "haud", over = "ower", before = "afore", father = "faither",
            mother = "maither", brother = "brither", water = "watter",
            work = "wark", word = "wird", world = "warld", head = "heid",
            dead = "deid", both = "baith", stone = "stane", home = "hame",
            bone = "bane", most = "maist", ghost = "ghaist", with = "wi'",
        },
        [70] = {
            night = "nicht", light = "licht", right = "richt", might = "micht",
            fight = "ficht", sight = "sicht", bright = "bricht", tight = "ticht",
            enough = "eneuch", through = "throu", daughter = "dochter",
            laugh = "lauch",
        },
    },
    patterns = { { "ing$", "in'", 20 }, { "old$", "auld", 55 }, { "ight", "icht", 72 } },
    -- "lad" (assumes the listener's gender), "ah tell ye" and "ye ken" (often
    -- ill-fitting) were removed after feedback, which left ", aye." alone -- so
    -- every Dwarven flourish was the same word. These two are gender-neutral and
    -- sit as naturally, giving the no-repeat rule something to choose between.
    tails = { ", aye.", ", nae doubt.", ", right enough." },
})

-- Troll == Jamaican Patois. Voiced th->d (the->da), voiceless th->t
-- (think->tink), -er->-a (water->wata), likkle, mon, nuff.
reg("troll", {
    name = L["Troll"],
    swaps = {
        [10] = {
            the = "da", they = "dey", them = "dem", their = "dere",
            there = "dere", this = "dis", that = "dat", these = "dese",
            those = "dose", ["then"] = "den", with = "wit", little = "likkle",
            -- "friend" used to map to "mon" as well. With "man" -> "mon" and the
            -- ", mon." tail, three sources fed one word and it dominated. Patois
            -- has its own word for a friend, so use it and leave "mon" to "man".
            friend = "bredren", friends = "bredren", man = "mon",
            you = "ya", ["you're"] = "ya",
            your = "ya", of = "o'",
        },
        [25] = {
            think = "tink", thing = "ting", things = "tings", three = "tree",
            through = "tru", nothing = "nuttin", something = "sumting",
            another = "anodda", other = "odda", mother = "mudda",
            father = "fadda", brother = "bruddah", together = "togedda",
            over = "ova", ever = "eva", never = "neva", better = "betta",
            going = "gwan", about = "bout",
        },
        [45] = {
            understand = "overstand", small = "likkle", good = "irie",
            happy = "irie", cool = "irie", ["okay"] = "irie", child = "pickney",
            children = "pickney", woman = "empress", talk = "reason",
            speak = "reason", is = "be", are = "be", am = "be",
            ["don't"] = "don'", ["doesn't"] = "don'", ["isn't"] = "ain't",
            ["aren't"] = "ain't", ["can't"] = "cyan'",
        },
        [70] = {
            -- No "I an' I". It is Rastafarian, not anything a WoW troll says,
            -- and read as nonsense in chat -- first for every "I", then even
            -- when kept to "we". The accent is Zandalari-flavoured patois as
            -- the game voices it, not real-world Rasta.
            more = "nuff", many = "nuff", very = "nuff", first = "fus",
            my = "me",
        },
    },
    patterns = { { "ing$", "in'", 25 }, { "er$", "a", 60 } },
    -- The habitual "be": "I want to go" -> "I be wantin' to go". The single
    -- loudest marker of the dialect and the one a word list could never make,
    -- so the accent read thin at 100% without it. A short list of verbs on
    -- purpose: "know", "mean" and "see" are left out because "you know?",
    -- "I mean," and "I see." are set phrases that come out wrong as
    -- "ya be knowin'?".
    habitual = {
        subjects = { i = true, you = true, we = true, they = true },
        verbs = {
            want = "wantin'", need = "needin'", think = "tinkin'",
            like = "likin'", love = "lovin'", hate = "hatin'",
            go = "goin'", come = "comin'", feel = "feelin'", hear = "hearin'",
            try = "tryin'", wonder = "wonderin'", wish = "wishin'",
            hope = "hopin'", believe = "believin'", get = "gettin'",
            say = "sayin'", remember = "rememberin'", look = "lookin'",
        },
    },
    tails = { ", mon.", ", ya know?", ", I tell ya.", ", respect." },
})

-- Orcish == blunt, guttural strongman. Harsh consonants, clipped speech.
reg("orc", {
    name = L["Orcish"],
    swaps = {
        [10] = {
            hello = "lok'tar", hi = "lok'tar", yes = "zug zug", ["okay"] = "dabu",
            ok = "dabu", thanks = "dabu", friend = "brudda", brother = "brudda",
            human = "pinkskin", humans = "pinkskins", the = "da", they = "dey",
        },
        [30] = {
            strength = "strenkth", strong = "mighty", great = "mighty",
            good = "strong", enemy = "prey", kill = "crush", fight = "krush",
            die = "perish", coward = "weakling", weak = "weakling", is = "be",
            are = "be", am = "be",
        },
        [55] = {
            ["for"] = "fer", little = "runt", small = "runt", people = "ones",
            warrior = "grunt", afraid = "weak", run = "flee",
        },
    },
    patterns = { { "ing$", "in'", 35 }, { "th", "d", 60 } },
    tails = { ", zug zug.", " Lok'tar ogar!", ", dabu.", " Blood and thunder!" },
})

-- Draenei == Russian accent (matches their in-game voice). Signature written
-- Russian-English cues: no articles (the/a dropped), th->z/s (this->zis,
-- think->sink), w->v (we->ve), and -ing devoiced to -ink (going->goink).
reg("draenei", {
    name = L["Draenei"],
    swaps = {
        [10] = {
            yes = "da", no = "nyet", friend = "comrade", hello = "privyet",
            hi = "privyet",
        },
        [25] = {
            the = "ze", this = "zis", that = "zat", these = "zese",
            those = "zose", they = "zey", them = "zem", their = "zeir",
            there = "zere", ["then"] = "zen", think = "sink", thing = "sink",
            three = "sree", through = "srough", thanks = "spasibo",
            nothing = "nossink", something = "somesink", with = "vis",
        },
        [45] = {
            a = "", an = "", very = "wery", we = "ve", what = "vhat",
            will = "vill", want = "vant", was = "vas", why = "vhy",
            where = "vhere", when = "vhen", who = "vho", would = "vould",
        },
        [70] = {
            have = "hev", is = "iz", his = "hiz", good = "gud", too = "tú",
        },
    },
    patterns = { { "ing$", "ink", 40 }, { "w", "v", 60 }, { "^h", "kh", 85 } },
    tails = { ", da.", ", comrade.", ", is no problem.", ", of course." },
})

-- Goblin == fast-talking Brooklyn/Jersey. th->d (dese/dose/dem), -er->-a
-- (over->ova), dropped g's, dawg/tawk vowels, ya/da/'em, gonna/cuz.
reg("goblin", {
    name = L["Goblin"],
    swaps = {
        [10] = {
            friend = "pal", buddy = "pal", yes = "yeah", hello = "heya",
            hi = "heya", great = "terrific", money = "dough", gold = "dough",
            the = "da", this = "dis", that = "dat",
        },
        [30] = {
            you = "ya", your = "ya", ["you're"] = "ya", them = "'em",
            these = "dese", those = "dose", they = "dey", their = "dere",
            there = "dere", ["isn't"] = "ain't", ["aren't"] = "ain't",
            with = "wit", what = "whadda",
        },
        [55] = {
            going = "gonna", because = "cuz", about = "'bout", ["okay"] = "awright",
            ok = "awright", of = "a", to = "ta", talk = "tawk", dog = "dawg",
            all = "awl", small = "smawl", off = "awff", boss = "bawss",
            coffee = "cawfee",
        },
        [75] = {
            nothing = "nuttin", something = "sumthin", everything = "everythin",
            anything = "anythin", another = "anudda",
        },
    },
    patterns = { { "ing$", "in'", 40 }, { "th", "d", 45 }, { "er$", "a", 55 } },
    tails = { ", pal.", ", heh.", ", capiche?", ", fuhgeddaboudit." },
})

-- Gilnean == Cockney, which is what the worgen voice cast is doing ("Ain't one
-- bit of rubbish in my selection", "Cheers mate!"). Cockney th-fronting is
-- not the troll's th-stopping, and treating it as one is how this accent
-- used to say "de" and "dat":
--   * voiceless th -> f anywhere: think -> fink, mouth -> mouf, three -> free
--   * voiced th -> v, but only inside a word: mother -> muvver, with -> wiv
--   * a voiced th at the START of a word is left alone. "The", "this",
--     "that", "they" stay as written -- the one place Wells, Tollfree and
--     every survey of London speech agree it does not front.
-- Spelling cannot say which th is voiced, so the function words that start
-- with a voiced one are swapped to themselves below. Swaps are terminal, which
-- keeps the th -> f patterns off them at every strength.
reg("gilnean", {
    name = L["Gilnean"],
    swaps = {
        [10] = {
            the = "the", this = "this", that = "that", these = "these",
            those = "those", they = "they", them = "them", their = "their",
            theirs = "theirs", there = "there", ["then"] = "then",
            than = "than", though = "though", although = "although",
            thus = "thus", thee = "thee", thou = "thou", thy = "thy",
            themselves = "themselves", therefore = "therefore",

            friend = "mate", friends = "mates", hello = "'ello", hi = "'ello",
            hey = "oi", my = "me", yes = "yeah", mom = "mum", mommy = "mum",
            thanks = "cheers", sir = "guv", boss = "guv'nor",
            ["isn't"] = "ain't", ["aren't"] = "ain't",
            ["haven't"] = "ain't", ["hasn't"] = "ain't",
        },
        [25] = {
            think = "fink", thing = "fing", things = "fings", three = "free",
            with = "wiv", without = "wivout", nothing = "nuffink",
            something = "somefink", anything = "anyfink",
            everything = "everyfink", ["thank"] = "fank",
            your = "yer", ["you're"] = "yer", what = "wot", no = "nah",
        },
        [45] = {
            mother = "muvver", brother = "bruvver", father = "farver",
            other = "uvver", another = "anuvver", others = "uvvers",
            together = "togevver", rather = "ravver", bother = "bovver",
            either = "eiver", neither = "neiver", weather = "wevver",
            whether = "wevver", about = "abaht", out = "aht", down = "dahn",
            town = "tahn", round = "rahnd", around = "arahnd", now = "nah",
            ["doesn't"] = "don't", ["can't"] = "cahn't",
        },
        [65] = {
            man = "geezer", money = "dosh", little = "li'l", right = "roight",
            of = "o'", you = "ya", going = "goin'",
        },
    },
    patterns = {
        { "ing$", "in'", 30 },          -- droppin' the g
        { "^h", "'", 35 },              -- h-dropping: 'ere, 'ouse, 'ave
        { "^th", "f", 50 },             -- voiceless th: fief, firsty, fumb
        { "th$", "f", 50 },             -- and at the end: bof, souf, troof
        { "([aeiou])ther", "%1vver", 55 },  -- voiced inside a word: gavver
        { "er$", "a", 60 },             -- betta, propa, neva
        { "([aeiou])tt([aeiouy])", "%1'%2", 80 },  -- glottal stop: be'er, bo'le
        { "([aeiou])t([aeiouy])", "%1'%2", 90 },   -- and broader: wa'er, ci'y
        { "([aeiou])t$", "%1'", 95 },              -- word-final: ge', bu', lo'
    },
    tails = { ", innit.", ", mate.", ", know wot I mean?", ", eh?" },
})

-- Kul Tiran == West Country (Cornwall, Devon, Bristol), which is what the BfA
-- cast and the allied race are doing. It is the accent the stage pirate was
-- built from, so it must not drift into the Pirate entry below: no "arr", no
-- "matey", "the" stays "the". The West Country half is the grammar -- "be" for
-- every person ("I be", "be 'ee comin'?"), "'ee" for you, "us" for we, ent,
-- weren't, summat, proper, gert, dreckly, 'ansum -- plus h-dropping and, at
-- the top, a written rolled R. The sea comes in as Navy and dockside words,
-- not buccaneer ones.
reg("kultiran", {
    name = L["Kul Tiran"],
    swaps = {
        [10] = {
            yes = "aye", hello = "ahoy", hi = "ahoy", hey = "ahoy",
            friend = "shipmate", friends = "shipmates", buddy = "shipmate",
            pal = "shipmate", goodbye = "fair winds", bye = "fair winds",
            everyone = "all hands", everybody = "all hands",
            very = "proper", handsome = "'ansum", beautiful = "'ansum",
        },
        [30] = {
            am = "be", are = "be", ["i'm"] = "I be", ["you're"] = "you be",
            ["we're"] = "we be", ["they're"] = "they be",
            ["isn't"] = "ent", ["aren't"] = "ent", ["ain't"] = "ent",
            ["haven't"] = "ent", ["wasn't"] = "weren't",
            my = "me", myself = "meself", your = "yer", them = "'em",
            ["and"] = "an'", captain = "cap'n", boss = "skipper",
            leader = "skipper", drunk = "three sheets to the wind",
            tidy = "shipshape", neat = "shipshape", lost = "adrift",
        },
        [50] = {
            you = "'ee", of = "o'", ["it's"] = "'tis", something = "summat",
            soon = "dreckly", later = "dreckly", great = "gert", big = "gert",
            huge = "gert big", stupid = "daft", idiot = "landlubber",
            tired = "knackered", kitchen = "galley", floor = "deck",
            bed = "bunk", food = "vittles", bathroom = "head", toilet = "head",
            child = "nipper", kid = "nipper", money = "coin",
            quickly = "smartly",
        },
        [75] = {
            is = "be", we = "us",
        },
    },
    patterns = {
        { "ing$", "in'", 20 },              -- sailin', fishin'
        { "^h", "'", 50 },                  -- 'arbour, 'ave, 'ow
        { "([aeiou])r$", "%1rr", 70 },      -- the rolled R: forr, farr, waterr
    },
    -- "my 'ansum" is Cornwall's address for anyone, so it carries no gender.
    tails = { ", my 'ansum.", ", proper job.", " By the Tides!", ", shipmate.",
              " Fair winds!" },
})

-- Vrykul == Norse/Viking. Scandinavian-English: w->v (we->ve), j for y
-- (yes->ja), th->d (the->de, this->dis), plus mead-hall gravitas.
reg("vrykul", {
    name = L["Vrykul"],
    swaps = {
        [10] = {
            yes = "ja", no = "nej", friend = "warrior", hello = "hail",
            hi = "hail", thanks = "skål", the = "de", this = "dis",
            that = "dat", they = "dey", them = "dem", ["then"] = "den",
        },
        [30] = {
            death = "glorious death", die = "fall in battle", drink = "mead",
            hall = "mead hall", warrior = "einherjar", god = "the All-Father",
            fight = "do battle", strong = "mighty", brave = "valorous",
            with = "vith", we = "ve", what = "vhat", will = "vill",
            want = "vant", why = "vhy", where = "vhere", when = "vhen",
        },
        [55] = {
            coward = "niðing", weak = "soft", afraid = "unworthy", enemy = "foe",
            over = "ova", of = "av", to = "til", is = "iss", your = "yer",
        },
    },
    patterns = { { "w", "v", 45 }, { "th", "d", 55 }, { "j", "y", 90 } },
    tails = { ", ja.", " Skål!", " For the All-Father!", " Odyn watches!" },
})

-- Pirate == high-seas Yarr. me/ye/yer, be for is/are, -in', th'/o'/t'.
reg("pirate", {
    name = L["Pirate"],
    swaps = {
        [10] = {
            my = "me", you = "ye", your = "yer", ["you're"] = "ye be",
            yes = "aye", hello = "ahoy", hi = "ahoy", friend = "matey",
            is = "be", are = "be", am = "be",
        },
        [25] = {
            the = "th'", of = "o'", to = "t'", ["for"] = "fer",
            ["isn't"] = "ain't", ["aren't"] = "ain't", man = "matey",
            money = "booty", gold = "doubloons", treasure = "booty",
            drink = "grog", ["it's"] = "'tis",
        },
        [55] = {
            hey = "arr", stop = "belay", down = "below decks", food = "grub",
            captain = "cap'n", between = "betwixt",
        },
    },
    patterns = { { "ing$", "in'", 25 }, { "^h", "'", 70 } },
    tails = { ", arr.", ", matey.", ", ye scurvy dog!", " Yarr harr!" },
})

-- The Mythic challenge's reward, and the only accent that is all tails and no
-- swaps. Hidden until it is earned (see Accent.Reveal).
--
-- A Mythic run speaks Legendspeech, so nearly every word in the line is behind
-- a sentinel and there is no English left for a swap table to work on. A tail
-- is appended to the finished sentence instead, which is why this is the one
-- accent that still does something to a line containing no English at all --
-- and the joke rests on exactly that. The gibberish is impenetrable and then
-- one perfectly clear "Based." arrives on the end of it, because these are the
-- only words your character picked up and they learned them from the wrong
-- people.
--
-- No swaps and no patterns on purpose. Once the run is over this is an accent
-- somebody may keep on for months, and one that also respelled their English
-- would wear out long before the joke did.
reg("legend", {
    name = L["Living Legend"],
    hidden = true,
    swaps = {},
    patterns = {},
    -- Every other accent respells words on every line, so its tail is a
    -- flourish on top of work already done and the Interjections dial decides
    -- how much of that you want. This accent has no swaps and no patterns: if
    -- the tail does not fire, it did nothing at all. "How much flourish on
    -- top?" has no answer for an accent that is only flourish, so it names its
    -- own rate and the dial is left as its off switch.
    --
    -- The same reasoning relaxes the other two gates below. The length floor
    -- exists so a flourish does not crowd a short English sentence, and a short
    -- line of Legendspeech is impenetrable either way -- there is nothing there
    -- to crowd. The spacing rule exists so tails do not cluster against the
    -- accented text around them, and here they ARE the text; spacing them out
    -- just hides the accent. Repeating the same tail twice running is still
    -- refused, which was the part that actually read badly.
    tailRate = 75,
    tailMinWords = 2,
    tailGap = 0,
    tails = {
        "Based.",
        "Absolute Chad.",
        "I'm pretty cool, right?",
        "No cap.",
        "Big brain moment.",
        "Let him cook.",
        "First try.",
        "Easy clap.",
        "Massive W.",
        "Certified banger.",
        "Still got it.",
        "Nailed it.",
        "You're welcome.",
        "I meant to do that.",
        "Trust me, I'm a legend.",
        "Chat, was that cool?",
        "Sheesh.",
        ", obviously.",
        ", no cap.",
        "*flexes*",
        "*nods sagely*",
    },
})

--=========================================================================--
--  Public API
--=========================================================================--
-- The language engine's word shape minus the hyphen, so "Grüße" is one word
-- that no English rule matches rather than "Gr" plus "ße".
local WORD = "[%a\195-\197][%a\128-\191\195-\197']*"

-- Tail gating. Unlike the language engine, an accent is ordinary English that
-- nothing has to decode, so this may keep session state and does not have to
-- reproduce the same output forever. That is what lets us *space tails out*
-- rather than re-rolling an independent chance on every line -- an independent
-- chance is why they used to land in clusters and feel constant.

-- At full strength, the share of eligible messages that earn a tail. The actual
-- chance scales with accent strength (strength% * this / 100). Driven by the
-- "Interjections" dial in the options -- see Accent.SetTailFrequency below.
-- An accent may override all of this with its own tailRate; see chooseTail.
local TAIL_MAX_RATE = 12
-- Below this many words there is no room for a flourish; it just crowds the line.
local TAIL_MIN_WORDS = 5
-- A line this long carries one comfortably and gets the full rate. Shorter
-- eligible lines get half, so flourishes favor sentences with somewhere to sit.
local TAIL_ROOMY_WORDS = 9
-- Accented messages that must pass before another tail may fire, so two never
-- land back to back however the chance falls.
local TAIL_GAP = 3

-- Messages since the last tail, and the exact tail it was -- so we never repeat
-- one immediately. Only the live send path advances these (see Accent.Apply);
-- the options preview and `/glyphic debug` read them without churning them, or the
-- preview would reshuffle itself on every keystroke.
local sinceTail, lastTail = TAIL_GAP, nil

-- The options "Interjections" dial is 0-100; it scales the full-strength chance
-- above, so 100 restores the old (much heavier) 30% and the default 40 gives 12%.
-- The minimum gap deliberately ISN'T on the dial: spacing is what stops tails
-- clustering, which was the actual complaint rather than a matter of taste.
Accent.TAIL_DIAL_DEFAULT = 40
local TAIL_DIAL_SCALE = 0.30

-- Call whenever the dial changes (and once on load) to set the working rate.
function Accent.SetTailFrequency(dial)
    dial = tonumber(dial) or Accent.TAIL_DIAL_DEFAULT
    if dial < 0 then dial = 0 elseif dial > 100 then dial = 100 end
    TAIL_MAX_RATE = math.floor(dial * TAIL_DIAL_SCALE + 0.5)
end

-- Plain-language label for a dial value, so the slider reads as something more
-- useful than a bare number. The wording tracks the rate you'd actually see in
-- chat, which the gap and length rules hold well below the raw chance: measured
-- over a sample of ordinary chat, the dial spans ~1% at 10 to ~8% at 100, with
-- the default 40 landing near 4%. Nothing here reaches "constant", by design.
function Accent.DescribeTailFrequency(dial)
    dial = tonumber(dial) or Accent.TAIL_DIAL_DEFAULT
    if dial <= 0 then return L["Off"] end
    if dial <= 25 then return L["Rare"] end
    if dial <= 55 then return L["Occasional"] end
    if dial <= 80 then return L["Frequent"] end
    return L["Very frequent"]
end

local function wordCount(s)
    local n = 0
    for _ in s:gmatch("%S+") do n = n + 1 end
    return n
end

local function endsWithTerminator(s)
    local last = strsub(s, -1)
    return last == "." or last == "!" or last == "?"
end

-- Attach a tail so it reads naturally. Tails are authored in two styles,
-- auto-detected from their text:
--   * interjection (starts with ",")  -> woven into the last clause:
--         "we attack at dawn"       -> "we attack at dawn, aye."
--         "the gods whisper mad."   -> "the gods whisper mad, aye."
--   * emote        (contains "*")     -> appended verbatim: "... *groan*".
--   * phrase       (anything else)    -> added as its own capitalized sentence:
--         "the gods whisper mad."   -> "the gods whisper mad. Lok'tar ogar!"
local function appendTail(out, tail)
    out = out:gsub("%s+$", "")
    if out == "" then return (tail:gsub("^[%s,%.]+", "")) end

    if tail:find("%*") then
        local emote = tail:gsub("^[%.%s]+", "")
        return out .. " " .. emote
    end

    local trimmed = tail:gsub("^%s+", "")
    if strsub(trimmed, 1, 1) == "," then
        -- Interjection: reduce to its words (+ trailing punctuation).
        local core = trimmed:gsub("^[%s,]+", "")
        local word = core:gsub("[%s%p]+$", "")
        if word == "" then return out end
        if endsWithTerminator(out) then
            -- The gap is kept: French writes a space before ! and ?.
            local body, gap = out:match("^(.-)(%s*)[%.%!%?]+$")
            return body .. ", " .. word .. gap .. strsub(out, -1)
        end
        local endPunct = core:match("([%.%!%?]+)%s*$") or "."
        return out .. ", " .. word .. endPunct
    end

    -- Standalone phrase.
    local phrase = trimmed:gsub("^%a", strupper)
    if not endsWithTerminator(out) then out = out .. "." end
    return out .. " " .. phrase
end

-- Which of appendTail's three styles a tail is authored in.
local function tailKind(tail)
    if tail:find("%*") then return "emote" end
    local trimmed = tail:gsub("^%s+", "")
    if strsub(trimmed, 1, 1) == "," then return "interjection" end
    return "phrase"
end

-- A tail's significant wording, lowercased: ", ya know?" -> "ya know". Used to
-- avoid bolting "mon" onto a sentence that already says "mon".
local function tailCore(tail)
    local core = tail:gsub("^[%s,%.]+", "")
    core = core:gsub("[%s%p]+$", "")
    return strlower(core)
end

-- Reduce text to a padded stream of lowercase words so a phrase can be matched
-- on whole words only. Substring matching would be wrong in both directions
-- here: "monk" would read as "mon", and "player" contains "aye".
local function wordStream(s)
    local t = strlower(s):gsub("[^%a%s']", " ")
    t = t:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    return " " .. t .. " "
end

local function alreadySays(text, phrase)
    if phrase == "" then return false end
    return wordStream(text):find(wordStream(phrase), 1, true) ~= nil
end

-- Decide whether this message earns a tail, and which one; nil means none.
--
-- Beyond the spacing rule above, the judgement calls are:
--   * short lines are skipped, and mid-length ones are half as likely, so a
--     flourish lands on a sentence with room for it;
--   * a question can't absorb a statement interjection -- "where's the inn,
--     aye?" is not English -- so only a standalone phrase or an emote may
--     follow one;
--   * a tail whose wording the message already uses is dropped, which is what
--     stops "mon" from arriving twice in one breath.
--   * only words the accent could reach count towards the length, so a line
--     that is all (OOC aside) earns nothing, and a line ending in one is left
--     alone rather than given ", mon." after the closing parenthesis.
local function chooseTail(acc, text, out, strength, live, spoken)
    local words = wordCount(spoken)
    if words < (acc.tailMinWords or TAIL_MIN_WORDS) then return nil end
    if out:match("%)%s*$") then return nil end
    if live and sinceTail < (acc.tailGap or TAIL_GAP) then return nil end

    local rate
    if acc.tailRate then
        -- An accent that is nothing but tails sets its own rate (see "legend").
        -- The dial still turns it off, because "Interjections: Off" has to mean
        -- off everywhere or it is not an off switch.
        if TAIL_MAX_RATE <= 0 then return nil end
        rate = acc.tailRate
    else
        rate = TAIL_MAX_RATE
        if words < TAIL_ROOMY_WORDS then rate = math.floor(rate / 2) end
    end
    local chance = math.floor(strength * rate / 100)
    if (hashString("toa-tail:" .. text) % 100) >= chance then return nil end

    local trimmedOut = out:gsub("%s+$", "")
    local isQuestion = strsub(trimmedOut, -1) == "?"

    local eligible = {}
    for i = 1, #acc.tails do
        local tail = acc.tails[i]
        local core = tailCore(tail)
        local fitsSentence = not (isQuestion and tailKind(tail) == "interjection")
        if fitsSentence and tail ~= lastTail and core ~= ""
            and not alreadySays(trimmedOut, core) then
            eligible[#eligible + 1] = tail
        end
    end
    if #eligible == 0 then return nil end
    return eligible[(hashString("toa-pick:" .. text) % #eligible) + 1]
end

-- `emotesOn` mirrors the "apply accent to emotes" option: when false, inline
-- *emote* actions are left as plain speech (like /e emotes); when true they get
-- the accent too.
--
-- `live` marks a real utterance, as opposed to the options preview or a debug
-- sample. Only a real one advances the tail spacing state, so previewing a line
-- never uses up the flourish that the next thing you actually say would get.
--
-- `keep` is the player's list of words the accent leaves alone
-- (db.accent.keepWords), parsed by Language.ParseKeepList.
function Accent.Apply(text, id, strength, emotesOn, live, keep)
    if not text or text == "" then return text end
    -- "No accent" short-circuits before the tail bookkeeping below, so choosing
    -- it never consumes the interjection spacing that a real accent tracks.
    if id == Accent.NONE then return text end
    strength = strength or 100
    if strength <= 0 then return text end
    local acc = forLocale(ACCENTS[id or Accent.DEFAULT] or ACCENTS[Accent.DEFAULT])
    if not acc then return text end

    -- Keep links, [brackets] and (OOC asides) out of the accent entirely; also
    -- keep *emote* actions out unless emote accents are enabled.
    local protected, saved, spanCount = protectSpans(text, not emotesOn, keep)
    if acc.habitual then
        protected = applyHabitual(protected, acc.habitual, strength)
    end

    local out = protected:gsub(WORD, function(word)
        local lower = strlower(word)
        if not wordAccented(lower, strength) then return word end

        -- Lexical/phonetic word swap (terminal: slang words aren't re-spelled).
        local to = acc._wordTo[lower]
        if to then return applyCase(word, to) end

        -- Cumulative phonetic respelling.
        local w = lower
        for i = 1, #acc.patterns do
            local p = acc.patterns[i]
            w = w:gsub(p[1], p[2])
        end
        if w ~= lower then return applyCase(word, w) end
        return word
    end)

    out = restoreSpans(out, saved, spanCount)

    -- If this accent drops words, tidy the double spaces / space-before-comma
    -- it leaves behind (e.g. "go to  meeting ." -> "go to meeting.").
    if acc._hasDrops then
        out = out:gsub("  +", " ")
        local code = ns.ActiveLocale and ns.ActiveLocale()
        out = out:gsub(Accent.SPACED_PUNCTUATION[code] and " +([%.%,])" or " +([%.%,%!%?%;%:])", "%1")
        out = out:gsub("^ +", "")
    end

    -- Tails are occasional flourishes, not a stamp on every message.
    if acc.tails and #acc.tails > 0 then
        local spoken = protected:gsub(ACCENT_PLACEHOLDER .. "%d+" .. ACCENT_PLACEHOLDER, " ")
        local tail = chooseTail(acc, text, out, strength, live, spoken)
        if tail then
            out = appendTail(out, tail)
            if live then sinceTail, lastTail = 0, tail end
        elseif live then
            sinceTail = sinceTail + 1
        end
    end
    return out
end

function Accent.GetAccents()
    local list = {}
    for i = 1, #ORDER do
        local id = ORDER[i]
        -- Appended with #list rather than indexed by i, or skipping a hidden
        -- accent would leave a hole and every list in the UI would stop at it.
        if not ACCENTS[id].hidden then
            list[#list + 1] = { id = id, name = L[ACCENTS[id].name] }
        end
    end
    return list
end

-- Put a hidden accent into the dropdowns for good. Used by the Mythic reward,
-- which hands over the accent its run forced on you so you can now choose it
-- -- or choose None, which is the half of the reward that is the option to
-- stop. An accent stays valid and selectable while hidden, so this only ever
-- affects what the lists show.
function Accent.Reveal(id)
    local acc = ACCENTS[id or ""]
    if not acc then return false end
    acc.hidden = nil
    return true
end

function Accent.IsHidden(id)
    local acc = ACCENTS[id or ""]
    return (acc and acc.hidden) and true or false
end

-- The other direction, for the challenge debug commands: testing that a
-- reward is properly hidden should not cost a reload each time.
function Accent.Hide(id)
    local acc = ACCENTS[id or ""]
    if not acc or acc.hidden then return false end
    acc.hidden = true
    return true
end

function Accent.GetAccentName(id)
    return ACCENTS[id] and L[ACCENTS[id].name] or "?"
end

function Accent.IsValid(id)
    return ACCENTS[id] ~= nil
end

return Accent
