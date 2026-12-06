--[[-------------------------------------------------------------------------
    Glyphic - Language.lua
    A constructed-language engine that mirrors WoW's own in-game language parser.

    HOW BLIZZARD DOES IT (and how we replicate it):
      * Text is split into words.
      * Each word is replaced with a word of the SAME LETTER-LENGTH drawn from a
        fixed per-language word list (bucketed by letter count, capped at 18).
        If no bucket exists for that length, the next shorter bucket is used.
      * The replacement is chosen deterministically from the word's hash, so the
        same word always maps to the same output and sentences stay consistent.
      * The replacement copies the original word's capitalisation.

    Because replacements match the source word's length, output length tracks
    input length -- no more 20-letter monstrosities.

    The per-language WORD LISTS below are the authentic in-game parser word lists
    documented on Wowpedia / Warcraft Wiki (the game's real "dictionary"; the
    parser is cosmetic and not a true translator). Buckets are indexed by letter
    count: WORDS[n] is the list of words used for n-letter source words.

    OLD GOD (Shath'yar) has no in-game parser list, so it uses a length-capped
    syllable generator instead (see GENERATORS).
---------------------------------------------------------------------------]]

local ADDON, ns = ...
local L = ns.L
ns = ns or {}

local Language = {}
ns.Language = Language

local floor = math.floor
local strbyte, strlen, strsub, strchar, strfind = string.byte, string.len, string.sub, string.char, string.find
local gsub = string.gsub

--=========================================================================--
--  Text: the letters French, Italian, German and Spanish players type
--=========================================================================--
-- Chat is UTF-8 and the client's string.lower/upper only know A-Z, so "É" never
-- became "é" and %a split "Grüße" at the ü. Covered: Latin-1 (U+00C0-U+00FF,
-- lead byte \195) and Latin Extended-A (\196, \197) for œ and Ÿ. Every helper
-- returns exactly what the plain string function did for ASCII, because English
-- output is a wire format: one changed byte and older clients stop decoding it.
local asciiLower, asciiUpper = string.lower, string.upper

local function strlower(s)
    s = asciiLower(s)
    if not strfind(s, "[\195\197]") then return s end
    s = gsub(s, "\195([\128-\158])", function(c)
        local b = strbyte(c)
        if b ~= 151 then return "\195" .. strchar(b + 32) end -- 151 is the multiplication sign
    end)
    return (gsub(gsub(s, "\197\146", "\197\147"), "\197\184", "\195\191"))
end

local function strupper(s)
    s = asciiUpper(s)
    if not strfind(s, "[\195\197]") then return s end
    s = gsub(s, "\195([\160-\190])", function(c)
        local b = strbyte(c)
        if b ~= 183 then return "\195" .. strchar(b - 32) end -- 183 is the division sign
    end)
    return (gsub(gsub(s, "\197\147", "\197\146"), "\195\191", "\197\184"))
end

-- Letters, not bytes: "été" is three letters and five bytes, and the parser picks
-- its replacement by length.
local function charLen(s)
    local _, continuation = gsub(s, "[\128-\191]", "")
    return strlen(s) - continuation
end

local function firstChar(s)
    local b = strbyte(s, 1)
    if b and b >= 192 then return strsub(s, 1, 2) end
    return strsub(s, 1, 1)
end

-- A word starts on a letter or a Latin lead byte and continues through letters,
-- continuation bytes, apostrophes and hyphens. Lead bytes outside \195-\197 end
-- it, which is what keeps « » ¿ ¡ (\194) and ’ … (\226) out of the word.
local WORD_PATTERN = "[%a\195-\197][%a\128-\191\195-\197'-]*"

ns.Text = {
    Lower = strlower,
    Upper = strupper,
    Len = charLen,
    First = firstChar,
    WORD = WORD_PATTERN,
    LETTER = "[%a\195-\197]",
}

-- What a character speaks until they choose otherwise. "None" is a real
-- selection meaning "speak plainly", not an absence of one.
--
-- This used to be "oldgod", left over from when the addon was called Old God
-- Tongues, and it put every new install into fluent Shath'yar: the settings
-- default landed here, and the fluency migration then seeded it to 100% from
-- the default strength. Installing an addon should not put words in anybody's
-- mouth, least of all those ones.
Language.DEFAULT = "none"

-- What the ENGINE resolves an unknown or missing id to. Deliberately NOT the
-- same constant: this one is reached by passing a bad id rather than by
-- choosing anything, so it has to be a tongue that actually generates text --
-- falling back to a plain one would silently emit untranslated English and
-- look like the translator had broken.
Language.FALLBACK = "oldgod"

local MAX_WORD_LEN = 18 -- Blizzard caps parser lookups at 18 letters.

--=========================================================================--
--  Language registry
--=========================================================================--
local LANGUAGES = {}
local LANGUAGE_ORDER = {}
-- Memoised result of GetLanguages(); rebuilt lazily and cleared whenever the
-- registry changes (including runtime custom/imported languages).
local languageListCache = nil

-- The same, for GetAllLanguages(), which keeps the hidden ones.
local allListCache = nil

-- Bumped alongside the cache so callers that build something *else* from the
-- registry can tell it moved. The config UI builds a row per language once, and
-- a language created after that would otherwise never get one -- it would show
-- up in the dropdown with no fluency bar, no color swatch and no star.
local revision = 0

-- Every mutation of LANGUAGES / LANGUAGE_ORDER goes through this. Registering a
-- custom language used to edit both directly and leave the memoised list alone,
-- so a tongue you had just created did not exist as far as GetLanguages() was
-- concerned -- which is most of what reads the registry.
local function invalidate()
    languageListCache = nil
    allListCache = nil
    revision = revision + 1
end

function Language.GetRevision() return revision end

local function register(id, def)
    def.id = id
    LANGUAGES[id] = def
    LANGUAGE_ORDER[#LANGUAGE_ORDER + 1] = id
    invalidate()
end

-- Move an already-registered language to the head of the display order, which
-- every list derives from: the dropdown, /glyphic list, cycling and the Learned tab.
-- Registration order is otherwise thematic grouping, and with seventy-odd
-- tongues in the pool a newly added one would be buried at the bottom of the
-- dropdown. This surfaces it without moving its definition away from the
-- section it belongs to. Ids only, so saved settings are unaffected.
local function pinFirst(id)
    for i = 1, #LANGUAGE_ORDER do
        if LANGUAGE_ORDER[i] == id then
            table.remove(LANGUAGE_ORDER, i)
            table.insert(LANGUAGE_ORDER, 1, id)
            invalidate()
            return
        end
    end
end

--=========================================================================--
--  OLD GOD (Shath'yar) - eldritch; generated, length-capped.
--=========================================================================--
register("oldgod", {
    name = "Old God (Shath'yar)",
    generator = {
        apostrophe = 0.3,
        onsets = { "", "y", "z", "zz", "sh", "th", "gh", "ph", "kth", "qw", "vr", "sh", "og", "n", "m", "h", "s", "v", "gn", "gr", "kr", "bh", "ny", "gl", "fh" },
        nuclei = { "a", "aa", "o", "oo", "u", "uu", "i", "ii", "ee", "ya", "ua", "yo", "iy", "ai", "ou", "ah" },
        codas  = { "", "th", "gth", "r", "l", "n", "g", "kh", "sh", "z", "x", "gn", "ph", "hn" },
    },
})

--=========================================================================--
--  ORCISH  (authentic in-game parser word list)
--=========================================================================--
register("orcish", {
    name = "Orcish",
    words = {
        { "A", "N", "G", "O", "L" },
        { "Ha", "Ko", "No", "Mu", "Ag", "Ka", "Gi", "Il" },
        { "Lok", "Tar", "Kaz", "Ruk", "Kek", "Mog", "Zug", "Gul", "Nuk", "Aaz", "Kil", "Ogg" },
        { "Rega", "Nogu", "Tago", "Uruk", "Kagg", "Zaga", "Grom", "Ogar", "Gesh", "Thok", "Dogg", "Maka", "Maza" },
        { "Regas", "Nogah", "Kazum", "Magan", "No'bu", "Golar", "Throm", "Zugas", "Re'ka", "No'ku", "Ro'th" },
        { "Thrakk", "Revash", "Nakazz", "Moguna", "No'gor", "Goth'a", "Raznos", "Ogerin", "Gezzno", "Thukad", "Makogg", "Aaz'no" },
        { "Lok'Tar", "Gul'rok", "Kazreth", "Tov'osh", "Zil'Nok", "Rath'is", "Kil'azi" },
        { "Throm'ka", "Osh'Kava", "Gul'nath", "Kog'zela", "Ragath'a", "Zuggossh", "Moth'aga" },
        { "Tov'nokaz", "Osh'kazil", "No'throma", "Gesh'nuka", "Lok'mogul", "Lok'bolar", "Ruk'ka'ha" },
        { "Regasnogah", "Kazum'nobu", "Throm'bola", "Gesh'zugas", "Maza'rotha", "Ogerin'naz" },
        { "Thrakk'reva", "Kaz'goth'no", "No'gor'goth", "Kil'azi'aga", "Zug-zug'ama", "Maza'thrakk" },
        { "Lokando'nash", "Ul'gammathar", "Golgonnashar", "Dalggo'mazah" },
        { "Khaz'rogg'ahn", "Moth'kazoroth" },
    },
})

--=========================================================================--
--  DARNASSIAN  (authentic in-game parser word list)
--=========================================================================--
register("darnassian", {
    name = "Darnassian",
    words = {
        { "A", "D", "E", "I", "N", "O" },
        { "Al", "An", "Da", "Do", "Lo", "Ni", "No", "Ri", "Su" },
        { "Ala", "Ano", "Anu", "Ash", "Dor", "Dur", "Fal", "Nei", "Nor", "Osa", "Tal", "Tur" },
        { "Alah", "Aman", "Anar", "Andu", "Dath", "Dieb", "Diel", "Fulo", "Mush", "Rini", "Shar", "Thus" },
        { "Adore", "Balah", "Bandu", "Eburi", "Fandu", "Ishnu", "Shano", "Shari", "Talah", "Terro", "Thera", "Turus" },
        { "Asto're", "Belore", "Do'rah", "Dorini", "Ethala", "Falla", "Ishura", "Man'ar", "Neph'o", "Shando", "T'as'e", "U'phol" },
        { "Al'shar", "Alah'ni", "Aman'ni", "Anoduna", "Dor'Ano", "Mush'al", "Shan're" },
        { "D'ana'no", "Dal'dieb", "Dorithur", "Eraburis", "Il'amare", "Mandalas", "Thoribas" },
        { "Banthalos", "Dath'anar", "Dune'adah", "Fala'andu", "Neph'anis", "Shari'fal", "Thori'dal" },
        { "Ash'therod", "Dorados'no", "Isera'duna", "Shar'adore", "Thero'shan" },
        { "Fandu'talah", "Shari'adune" },
        { "Dor'ana'badu", "T'ase'mushal" },
        { "U'phol'belore" },
        { "Anu'dorannador", "Turus'il'amare" },
        { "Asto're'dunadah", "Shindu'falla'na" },
    },
})

--=========================================================================--
--  THALASSIAN  (authentic in-game parser word list)
--=========================================================================--
register("thalassian", {
    name = "Thalassian",
    words = {
        { "A", "N", "I", "O", "E", "D" },
        { "Da", "Lo", "An", "Ni", "Al", "Do", "Ri", "Su", "No" },
        { "Ano", "Dur", "Tal", "Nei", "Ash", "Dor", "Anu", "Fal", "Tur", "Ala", "Nor", "Osa" },
        { "Alah", "Andu", "Dath", "Mush", "Shar", "Thus", "Fulo", "Aman", "Diel", "Dieb", "Rini", "Anar" },
        { "Talah", "Adore", "Ishnu", "Bandu", "Balah", "Fandu", "Thera", "Turus", "Shari", "Shano", "Terro", "Eburi" },
        { "Dorini", "Shando", "Ethala", "Fallah", "Belore", "Do'rah", "Neph'o", "Man'ar", "Ishura", "U'phol", "T'as'e" },
        { "Asto're", "Anoduna", "Alah'ni", "Dor'Ano", "Al'shar", "Mush'al", "Aman'ni", "Shan're" },
        { "Mandalas", "Eraburis", "Dorithur", "Dal'dieb", "Thoribas", "D'ana'no", "Il'amare" },
        { "Neph'anis", "Dune'adah", "Banthalos", "Fala'andu", "Dath'anar", "Shari'fal", "Thori'dal" },
        { "Thero'shan", "Isera'duna", "Ash'therod", "Dorados'no", "Shar'adore" },
        { "Fandu'talah", "Shari'adune" },
        { "Dor'ana'badu", "T'ase'mushal" },
        { "U'phol'belore" },
        { "Turus'il'amare", "Anu'dorannador" },
        { "Asto're'dunadah" },
        { "Shindu'fallah'na" },
    },
})

--=========================================================================--
--  DWARVEN / DWARVISH  (authentic in-game parser word list)
--=========================================================================--
register("dwarven", {
    name = "Dwarven",
    words = {
        { "A" },
        { "Am", "Ga", "Go", "Ke", "Lo", "Ok", "Ta", "Um", "We", "Zu" },
        { "Ahz", "Dum", "Dun", "Eft", "Gar", "Gor", "Hor", "Kha", "Mok", "Mos", "Red", "Ruk" },
        { "Gear", "Gosh", "Grum", "Guma", "Helm", "Hine", "Hoga", "Hrim", "Khaz", "Kost", "Loch", "Modr", "Rand", "Rune", "Thon" },
        { "Algaz", "Angor", "Dagum", "Frean", "Gimil", "Goten", "Havar", "Havas", "Mitta", "Modan", "Modor", "Scyld", "Skalf", "Thros", "Weard" },
        { "Bergum", "Drugan", "Farode", "Haldir", "Haldji", "Modgud", "Modoss", "Mogoth", "Robush", "Rugosh", "Skolde", "Syddan" },
        { "Dun-fel", "Ganrokh", "Geardum", "Godkend", "Haldren", "Havagun", "Kaelsag", "Kost-um", "Mok-kha", "Ok-Hoga", "Thorneb", "Zu-Modr" },
        { "Azregahn", "Gefrunon", "Golganar", "Khaz-dum", "Khazrega", "Misfaran", "Mogodune", "Moth-tur", "Thulmane" },
        { "Ahz-Dagum", "Angor-dum", "Arad-Khaz", "Gor-skalf", "Grum-mana", "Khaz-rand", "Kost-Guma", "Mund-helm" },
        { "Angor-Magi", "Gar-Mogoth", "Hoga-Modan", "Midd-Havas", "Nagga-roth", "Thros-gare" },
        { "Azgol-haman", "Dun-haldren", "Ge'ar-anvil", "Guma-syddan" },
        { "Robush-mogan", "Thros-am-Kha" },
        { "Gimil-thumane", "Gol'gethrunon", "Haldji-drugan" },
        { "Gosh-algaz-dun", "Scyld-modor-ok" },
    },
})

--=========================================================================--
--  GNOMISH  (authentic in-game parser word list)
--=========================================================================--
register("gnomish", {
    name = "Gnomish",
    words = {
        { "A", "C", "D", "E", "F", "G", "I", "O", "T" },
        { "Am", "Ga", "Ke", "Lo", "Ok", "So", "Ti", "Um", "Va", "We" },
        { "Bur", "Dun", "Fez", "Giz", "Gal", "Gar", "Her", "Mik", "Mor", "Mos", "Nid", "Rod", "Zah" },
        { "Buma", "Cost", "Dani", "Gear", "Gosh", "Grum", "Helm", "Hine", "Huge", "Lock", "Kahs", "Rand", "Riff", "Rune" },
        { "Algos", "Angor", "Dagem", "Frend", "Goten", "Haven", "Havis", "Mitta", "Modan", "Modor", "Nagin", "Tiras", "Thros", "Weird" },
        { "Danieb", "Drugan", "Dumssi", "Gizber", "Haldir", "Helmok", "Mergud", "Protos", "Revosh", "Rugosh", "Shermt", "Waldor" },
        { "Bergrim", "Costirm", "Ferdosr", "Ganrokh", "Geardum", "Godling", "Haidren", "Havagun", "Noxtyec", "Scrutin", "Sturome", "Thorneb" },
        { "Aldanoth", "Azregorn", "Bolthelm", "Botlikin", "Dimligar", "Gefrunon", "Godunmug", "Grumgizr", "Kahsgear", "Kahzregi", "Landivar", "Methrine", "Mikthros", "Misfaran", "Nandiger", "Thulmane" },
        { "Angordame", "Elodergim", "Elodmodor", "Naggirath", "Nockhavis" },
        { "Ahzodaugum", "Alegaskron", "Algosgoten", "Danavandar", "Dyrstagist", "Falhadrink", "Frendgalva", "Mosgodunan", "Mundgizber", "Naginbumat", "Sihnvulden", "Throsigear", "Vustrangin" },
        { "Ferdosmodan", "Gizbarlodun", "Haldjinagin", "Helmokheram", "Kahzhaldren", "Lockrevoshi", "Robuswaldir", "Skalfgizgar", "Thrunon'gol", "Thumanerand" },
    },
})

--=========================================================================--
--  TAUR-AHE  (authentic in-game parser word list)
--=========================================================================--
register("taurahe", {
    name = "Taur-ahe (Tauren)",
    words = {
        { "A", "E", "I", "N", "O" },
        { "Ba", "Ki", "Lo", "Ne", "Ni", "No", "Po", "Ta", "Te", "Tu", "Wa" },
        { "Aki", "Alo", "Awa", "Chi", "Ich", "Ish", "Kee", "Owa", "Paw", "Rah", "Uku", "Zhi" },
        { "A'ke", "Awak", "Balo", "Eche", "Isha", "Hale", "Halo", "Mani", "Nahe", "Shne", "Shte", "Tawa", "Towa" },
        { "A'hok", "A'iah", "Abalo", "Ahmen", "Anohe", "Ishte", "Kashu", "Nechi", "Nokee", "Pawni", "Poalo", "Porah", "Shush", "Ti'ha", "Tanka", "Yakee" },
        { "Aloaki", "Hetawa", "Ichnee", "Lakota", "Lomani", "Neahok", "Nitawa", "Owachi", "Pawene", "Sho'wa", "Taisha", "Washte" },
        { "Ishnelo", "Owakeri", "Pikialo", "Sechalo", "Shtealo", "Shteawa", "Tihikea", "Kichalo" },
        { "Akiticha", "Awaihilo", "Ishnialo", "O'ba'chi", "Orahpajo", "Ovaktalo", "Owatanka", "Porahalo", "Shtumani", "Tatahalo", "Towateke" },
        { "Echeyakee", "Haloyakee", "Ishne'alo", "Tawaporah" },
        { "Awaka'nahe", "Ichnee'awa", "Ishamuhale", "Shteowachi" },
        { "Aloaki'shne", "Awakeekielo", "Lakota'mani", "Shtumanialo" },
        { "Awakeekielo", "Aloaki'shne" },
        { "Ishne'awahalo", "Neashushahmen" },
        { "Awakeeahmenalo" },
        { "Ishne'alo'porah" },
    },
})

--=========================================================================--
--  ZANDALI (Troll)  (authentic in-game parser word list)
--=========================================================================--
register("zandali", {
    name = "Zandali (Troll)",
    words = {
        { "A", "E", "H", "J", "M", "N", "O", "S", "U" },
        { "Di", "Fi", "Fu", "Im", "Ir", "Is", "Ju", "So", "Wi", "Yu" },
        { "Deh", "Dim", "Fus", "Han", "Mek", "Noh", "Sca", "Tor", "Weh", "Wha" },
        { "Cyaa", "Duti", "Iman", "Iyaz", "Riva", "Skam", "Ting", "Worl", "Yudo" },
        { "Ackee", "Atuad", "Caang", "Difus", "Nehjo", "Siame", "T'ief", "Wassa" },
        { "Bwoyar", "Deh'yo", "Fidong", "Honnah", "Icense", "Italaf", "Quashi", "Saakes", "Smadda", "Stoosh", "Wi'mek", "Yuutee" },
        { "Chakari", "Craaweh", "Flimeff", "Godehsi", "Lok'dim", "Reespek", "Rivasuf", "Tanponi", "Uptfeel", "Yahsoda", "Ziondeh" },
        { "Ginnalka", "Machette", "Nyamanpo", "Oondasta", "Wehnehjo", "Whutless", "Yeyewata", "Zutopong" },
        { "Fus'obeah", "Or'manley" },
    },
})

--=========================================================================--
--  DRAENEI  (authentic in-game parser word list)
--=========================================================================--
register("draenei", {
    name = "Draenei",
    words = {
        { "A", "E", "G", "I", "O", "U", "X", "Y" },
        { "Az", "Il", "Me", "No", "Re", "Te", "Ul", "Ur", "Xi", "Za", "Ze" },
        { "Asj", "Daz", "Gul", "Kar", "Laz", "Lek", "Lok", "Maz", "Ril", "Ruk", "Shi", "Tor", "Zar" },
        { "Alar", "Aman", "Amir", "Ante", "Ashj", "Kiel", "Maev", "Maez", "Orah", "Parn", "Raka", "Rikk", "Veni", "Zenn", "Zila" },
        { "Adare", "Belan", "Buras", "Enkil", "Golad", "Gular", "Kamil", "Melar", "Modas", "Nagas", "Rakir", "Refir", "Revos", "Soran", "Tiros", "Zekul" },
        { "Arakal", "Archim", "Azgala", "Karkun", "Kazile", "Mannor", "Mishun", "Rakkan", "Rakkas", "Rethul", "Revola", "Thorje", "Tichar" },
        { "Amanare", "Belaros", "Danashj", "Faralos", "Faramos", "Gulamir", "Karaman", "Kieldaz", "Rethule", "Tiriosh", "Toralar", "Zennshi" },
        { "Amanalar", "Ashjraka", "Azgalada", "Azrathud", "Belankar", "Enkilzar", "Kirasath", "Maladath", "Mordanas", "Romathis", "Rukadare", "Sorankar", "Theramas" },
        { "Arakalada", "Kanrethad", "Melamagas", "Melarorah", "Nagasraka", "Naztheros", "Soranaman", "Teamanare", "Zilthuras" },
        { "Amanemodas", "Ashjrethul", "Benthadoom", "Burasadare", "Enkilgular", "Kamilgolad", "Matheredor", "Pathrebosh", "Ticharamir", "Zennrakkan" },
        { "Archimtiros", "Ashjrakamas", "Mannorgulan", "Mishunadare", "Zekulrakkas" },
        { "Zennshinagas" },
    },
})

--=========================================================================--
--  GUTTERSPEAK (Forsaken; shares the Common word list)
--=========================================================================--
register("gutterspeak", {
    name = "Gutterspeak (Forsaken)",
    words = {
        { "A", "E", "I", "O", "U", "Y" },
        { "An", "Ko", "Lo", "Lu", "Me", "Ne", "Re", "Ru", "Se", "Ti", "Va", "Ve" },
        { "Ash", "Bor", "Bur", "Far", "Gol", "Hir", "Lon", "Mos", "Nud", "Ras", "Ver", "Vil", "Wos" },
        { "Ador", "Agol", "Dana", "Goth", "Lars", "Noth", "Nuff", "Odes", "Ruff", "Thor", "Uden", "Veld", "Vohl", "Vrum" },
        { "Algos", "Barad", "Borne", "Eynes", "Ergin", "Garde", "Gloin", "Majis", "Melka", "Nagan", "Novas", "Regen", "Tiras", "Wirsh" },
        { "Aesire", "Aziris", "Daegil", "Danieb", "Ealdor", "Engoth", "Goibon", "Mandos", "Nevren", "Rogesh", "Rothas", "Ruftos", "Skilde", "Valesh", "Vandar", "Waldir" },
        { "Andovis", "Ewiddan", "Faergas", "Forthis", "Kaelsig", "Koshvel", "Lithtos", "Nandige", "Nostyec", "Novaedi", "Sturume", "Vassild" },
        { "Aldonoth", "Cynegold", "Endirvis", "Hamerung", "Landowar", "Lordaere", "Methrine", "Ruftvess", "Thorniss" },
        { "Aetwinter", "Danagarde", "Eloderung", "Firalaine", "Gloinador", "Gothalgos", "Regenthor", "Udenmajis", "Vandarwos", "Veldbarad" },
        { "Aelgestron", "Cynewalden", "Danavandar", "Dyrstigost", "Falhedring", "Vastrungen" },
        { "Agolandovis", "Bornevalesh", "Farlandowar", "Forthasador", "Thorlithtos", "Vassildador", "Wershaesire" },
        { "Adorstaerume", "Golveldbarad", "Mandosdaegil", "Nevrenrothas", "Waldirskilde" },
    },
})

--=========================================================================--
--  DEMONIC (Eredun)  (authentic in-game parser word list)
--=========================================================================--
register("demonic", {
    name = "Demonic (Eredun)",
    words = {
        { "A", "E", "I", "G", "O", "U", "X", "Y" },
        { "Az", "Il", "Me", "No", "Re", "Te", "Ul", "Ur", "Xi", "Za", "Ze" },
        { "Asj", "Daz", "Gul", "Kar", "Laz", "Lek", "Lok", "Maz", "Ril", "Ruk", "Shi", "Tor", "Zar" },
        { "Alar", "Aman", "Amir", "Ante", "Ashj", "Kiel", "Maev", "Maez", "Orah", "Parn", "Raka", "Rikk", "Veni", "Zenn", "Zila" },
        { "Adare", "Belan", "Buras", "Enkil", "Golad", "Gular", "Kamil", "Melar", "Modas", "Nagas", "Rakir", "Refir", "Revos", "Soran", "Tiros", "Zekul" },
        { "Arakal", "Archim", "Azgala", "Karkun", "Kazile", "Mannor", "Mishun", "Rakkan", "Rakkas", "Rethul", "Revola", "Thorje", "Tichar" },
        { "Amanare", "Belaros", "Danashj", "Faramos", "Gulamir", "Karaman", "Kieldaz", "Rethule", "Tiriosh", "Toralar", "Zennshi" },
        { "Amanalar", "Ashjraka", "Azgalada", "Azrathud", "Belankar", "Enkilzar", "Kirasath", "Maladath", "Mordanas", "Romathis", "Rukadare", "Sorankar", "Theramas" },
        { "Arakalada", "Kanrethad", "Melarorah", "Nagasraka", "Naztheros", "Soranaman", "Teamanare", "Zilthuras" },
        { "Amanemodas", "Ashjrethul", "Benthadoom", "Burasadare", "Enkilgular", "Kamilgolad", "Matheredor", "Melarnagas", "Pathrebosh", "Ticharamir", "Zennrakkan" },
        { "Archimtiros", "Ashjrakamas", "Mannorgulan", "Mishunadare", "Zekulrakkas" },
        { "Zennshinagas" },
    },
})

--=========================================================================--
--  GENERATED LANGUAGES
--  Most of WoW's creature/beast tongues (and a few misc ones) never had an
--  official in-game parser word list, so -- like the original Tongues addon --
--  we synthesise them with per-language syllable pools. Each has its own
--  distinct sound. Output stays length-matched to the source word.
--
--  Sub-languages are ALIASES that share their parent's word set (so e.g. Amani
--  reads identically to Zandali), exactly as the original addon described.
--=========================================================================--

-- Register a generated language from syllable pools.
local function G(id, name, apostrophe, onsets, nuclei, codas)
    register(id, {
        name = name,
        generator = { apostrophe = apostrophe, onsets = onsets, nuclei = nuclei, codas = codas },
    })
end

-- Register a sub-language that reuses its parent's word set / generator.
--
-- `hidden` marks an alias that is a second name for its parent rather than a
-- dialect of it -- "Eredun (Demonic)" beside "Demonic (Eredun)" reads as two
-- languages in the dropdown when it is one. Hidden aliases are left out of
-- every list but stay resolvable, so an old saved setting, a macro or a share
-- code naming one still works instead of falling back to the default tongue.
local function alias(id, name, parentId, hidden)
    local p = LANGUAGES[parentId]
    if not p then return end
    register(id, {
        name = name,
        words = p.words,
        generator = p.generator,
        dict = p.dict,
        sub = true,
        hidden = hidden or nil,
        parent = parentId,
        wordset = p.wordset or parentId, -- generators seed from this so output matches parent
    })
end

--  A dialect is an alias that does not sound like its parent.
--
--  Plain alias() gives a language its parent's words, its parent's generator
--  and its parent's seed, which means byte-identical output: Amani and Zandali
--  produced the same sentence down to the last letter, and the dropdown was
--  offering four troll entries that did exactly the same thing.
--
--  The fix is not a separate word set. That was right for the beast tongues
--  above, where a raptor and a serpent are not one animal, and it is wrong
--  here: the tribes genuinely speak Zandali and Shalassian genuinely is
--  Thalassian. Splitting the vocabulary would also split fluency, which is
--  stored per word set precisely so that learning Zandali teaches you Amani --
--  the same reason nobody studies Brazilian and European Portuguese twice.
--
--  So the words stay shared and the sound moves: an ordered list of
--  pattern/replacement pairs run over each translated word. Shifts are applied
--  in order, so an earlier rule can feed a later one; read each list top to
--  bottom. They stay deterministic, so two people speaking Drakkari still
--  produce identical text and can still decode each other.
--
--  They do not need to be reversible. Decoding sends the original line in a
--  hidden addon payload rather than running the translation backwards, and the
--  word-wise reverse maps are grown from finished output, so they learn the
--  shifted spellings on their own.
local function dialect(id, name, parentId, shift)
    alias(id, name, parentId)
    local l = LANGUAGES[id]
    if l then l.shift = shift end
end

local function applyShift(word, shift)
    for i = 1, #shift, 2 do
        word = gsub(word, shift[i], shift[i + 1])
    end
    return word
end

-- "None" is the absence of a tongue, offered beside the real ones so that
-- "speak English, but in my own accent" is something you can pick rather than
-- something you have to fake by parking on a language you're 0% fluent in.
--
-- Registered as hidden: it is not a tongue you learn, train, color or hear
-- anyone else speak, so it has no business in the Languages list, the color
-- palette or the cycle order. The speak-language dropdown offers it explicitly.
-- No parent, so CanonicalId leaves it alone rather than migrating it away the
-- way it does a hidden alias.
register("none", { name = "None (speak plainly)", plain = true, hidden = true })

-- Languages that pass English straight through. Common is one by design -- it
-- is the shared tongue, already intelligible -- and "none" is one by definition.
function Language.IsPlain(langId)
    local l = LANGUAGES[langId]
    if not l then return false end
    return l.plain == true or l.id == "common" or l.parent == "common"
end

-- The narrower question, and the two are not interchangeable: is this the
-- absence of a tongue, rather than a tongue that happens to read as English?
--
-- Both answer IsPlain, and a native dialect must never treat them as one.
-- Common is a language you speak at a fluency like any other; it just comes
-- out as English. So a night elf learning Common at 80% says four words in
-- five in English and reaches for Darnassian for the fifth, and only at 100%
-- does she sound like plain English. (0.6.7.1 and earlier dropped the native
-- dialect whenever Common was spoken, which made Common's fluency inert and
-- Common indistinguishable from None.) "None" is a player who has selected no
-- tongue at all, so every word falls through and the native dialect takes the
-- whole line. It is also the default selection, so on Mythic it is the usual
-- case rather than an edge of one.
--
-- `plain == true` is set on exactly one entry and is already the discriminator;
-- Common reaches IsPlain through the id test instead.
function Language.IsNoTongue(langId)
    local l = LANGUAGES[langId]
    return (l and l.plain == true) and true or false
end

G("common", "Common", 0.03,
    { "", "b", "d", "f", "g", "h", "k", "l", "m", "n", "p", "r", "s", "t", "v", "w", "br", "st", "th", "gr", "tr", "cl", "dr" },
    { "a", "e", "i", "o", "u", "ae", "ou", "ea", "ai" },
    { "", "n", "r", "l", "s", "t", "d", "m", "k", "th", "st", "nd" })

G("wolf", "Wolf", 0.05,
    { "gr", "hr", "rr", "gn", "gruf", "aw", "w", "ar", "rou", "grr" },
    { "oo", "ow", "au", "aa", "uu", "o" },
    { "rr", "r", "f", "wl", "gh", "ff" })

G("bear", "Bear", 0.03,
    { "gr", "br", "rr", "gro", "mrr", "ur", "rah", "bru", "gnar" },
    { "oo", "aa", "uu", "ow", "o", "ar" },
    { "r", "rr", "f", "gh", "mph" })

G("ursine", "Ursine", 0.03,
    { "gro", "bru", "rrr", "mor", "gnar", "ur", "brm" },
    { "oo", "aa", "uu", "o", "au" },
    { "r", "rr", "mph", "gh", "f" })

G("bat", "Bat", 0.05,
    { "ee", "sk", "ch", "ts", "zk", "kee", "ss", "ki", "tsk" },
    { "ee", "ii", "i", "ea", "ai" },
    { "k", "t", "ss", "ch", "tt", "kt" })

G("boar", "Boar", 0.02,
    { "gr", "sn", "hr", "gh", "ghr", "snr", "gru", "rn" },
    { "o", "u", "oo", "uu", "au" },
    { "f", "nk", "rt", "gh", "rn", "h" })

G("serpent", "Serpent", 0.06,
    { "ss", "sh", "ssa", "hss", "sse", "ssi", "sc", "zss", "s" },
    { "a", "i", "ii", "ai", "ee", "aa" },
    { "ss", "sh", "s", "x", "zz" })

G("cat", "Cat", 0.04,
    { "mr", "mrr", "rr", "pur", "mew", "ny", "mn", "mrow" },
    { "ow", "ee", "ao", "eo", "au", "ia" },
    { "w", "r", "rr", "ss", "p" })

G("seal", "Seal", 0.03,
    { "or", "ar", "rr", "aw", "org", "brr", "ork" },
    { "oo", "au", "ar", "o", "ow" },
    { "k", "rk", "f", "gh", "rr" })

G("bird", "Bird", 0.05,
    { "tw", "ch", "tr", "pi", "ki", "tik", "chi", "tsi" },
    { "ee", "i", "ir", "ia" },
    { "t", "p", "k", "tt", "rp" })

G("ravenspeech", "Ravenspeech", 0.05,
    { "kr", "kaa", "cr", "kra", "gra", "kaw", "nvr", "kor" },
    { "aa", "o", "aw", "or", "oo" },
    { "k", "rk", "r", "w", "kh" })

G("moonkin", "Moonkin", 0.03,
    { "h", "ho", "oo", "w", "wo", "moo", "kh", "how" },
    { "oo", "o", "ooo", "au" },
    { "t", "n", "k", "m", "h" })

G("trentish", "Trentish", 0.04,
    { "br", "gr", "thr", "wr", "gn", "rn", "bur", "thal", "dru" },
    { "aa", "oo", "ee", "o", "u", "ea" },
    { "th", "r", "l", "n", "sh", "mn", "rr" })

G("darkiron", "Dark Iron", 0.06,
    { "gr", "kh", "dr", "zg", "mor", "bal", "gor", "thak", "dun" },
    { "a", "o", "u", "aa", "e" },
    { "r", "k", "z", "gg", "th", "rn", "az" })

G("kalimag", "Kalimag (Elemental)", 0.05,
    { "koo", "rag", "fla", "aq", "tor", "gron", "zap", "kro", "sh" },
    { "aa", "oo", "ee", "u", "o", "ah" },
    { "sh", "k", "r", "th", "zz", "gg", "n" })

G("titan", "Titan", 0.04,
    { "ka", "az", "ur", "tho", "dun", "kel", "bran", "nor", "ari" },
    { "a", "o", "u", "aa", "ia" },
    { "n", "r", "th", "m", "s", "l", "x" })

G("draconic", "Draconic", 0.04,
    { "dra", "vor", "kal", "thar", "sor", "axi", "mal", "nex", "vex" },
    { "aa", "o", "e", "i", "aar", "ia" },
    { "th", "x", "r", "s", "k", "ss", "n" })

G("nerubian", "Nerubian", 0.05,
    { "ak", "kr", "zik", "ss", "xi", "tk", "kx", "zz", "chk" },
    { "a", "i", "ii", "ee", "ik" },
    { "k", "x", "t", "ss", "kk", "tk" })

G("nerglish", "Nerglish (Murloc)", 0.02,
    { "mrgl", "mgl", "gll", "blbl", "mrr", "gl", "bl", "mm", "grl", "mur" },
    { "a", "ah", "gl", "aa", "uh", "gg" },
    { "gl", "glgl", "bl", "rgl", "k", "mrgl" })

G("nazja", "Nazja (Naga)", 0.05,
    { "ss", "sha", "naz", "zss", "ssi", "hss", "vsh", "sse" },
    { "a", "ii", "aa", "ee", "ai" },
    { "ss", "sh", "zz", "s", "x" })

G("undead", "Undead", 0.02,
    { "gr", "mm", "uh", "hn", "brr", "mor", "gh", "nn" },
    { "uh", "aa", "oo", "o", "au", "ur" },
    { "gh", "rr", "n", "m", "h" })

G("pandaren", "Pandaren", 0.02,
    { "ch", "zh", "ji", "xi", "hu", "li", "mao", "shu", "wan" },
    { "a", "o", "u", "i", "ao", "ia" },
    { "n", "ng", "o", "i", "h" })

G("gilnean", "Gilnean (Codespeak)", 0.12,
    { "", "bl", "cr", "g", "str", "th", "wot", "gov", "oi", "bri" },
    { "a", "o", "e", "i", "ou", "ar", "ee" },
    { "n", "er", "t", "ck", "ff" })

G("stag", "Stag", 0.02,
    { "br", "gr", "hn", "sn", "hr", "rn", "gruf" },
    { "aa", "oo", "eh", "o", "u" },
    { "f", "gh", "rt", "h", "n" })

G("orca", "Orca", 0.03,
    { "ee", "cl", "kw", "wh", "eek", "cli", "brr" },
    { "ee", "ii", "oo", "ea", "aw" },
    { "k", "kt", "w", "ss" })

G("vrykul", "Vrykul", 0.03,
    { "thor", "bjor", "hrol", "gunn", "skald", "fjor", "vald", "ragn", "har", "ulf" },
    { "a", "o", "u", "au", "ja" },
    { "n", "r", "d", "th", "lf", "gr", "sk" })

G("goblin", "Goblin", 0.04,
    { "zik", "gob", "kli", "fizz", "grz", "nix", "zap", "bru", "gaz" },
    { "i", "a", "o", "ee", "u" },
    { "z", "k", "t", "zt", "gg", "nk" })

G("ogre", "Ogre (Ogri'zhan)", 0.03,
    { "gro", "mog", "rok", "dug", "brr", "gor", "thud", "mag", "uln" },
    { "o", "u", "a", "aa", "oo" },
    { "k", "g", "gg", "r", "sh", "th" })

G("furbolg", "Furbolg", 0.03,
    { "gr", "ur", "mor", "bru", "gnar", "rah", "hru", "tor" },
    { "oo", "aa", "uu", "o", "au" },
    { "r", "rr", "gh", "mph", "f", "k" })

G("sprite", "Sprite (Faerie)", 0.06,
    { "ti", "li", "fae", "syl", "pi", "gli", "shi", "wi", "ny", "lu" },
    { "ee", "i", "ia", "ai", "y" },
    { "l", "n", "ll", "sh", "p", "t" })

G("tuskarr", "Tuskarr", 0.03,
    { "tuk", "nuk", "or", "ka", "amn", "tor", "gah", "brr", "uk", "na" },
    { "a", "u", "oo", "aa", "o" },
    { "k", "rr", "n", "t", "tuk", "gh" })

G("ethereal", "Ethereal", 0.05,
    { "ka", "xi", "zae", "vor", "aeth", "nu", "sha", "kel", "vex", "zi" },
    { "ae", "ee", "ii", "oo", "ia", "aa" },
    { "th", "x", "s", "n", "sh", "l", "r" })

G("sylvan", "Sylvan", 0.05,
    { "syl", "ael", "thal", "nae", "lor", "fen", "dru", "wyn", "cae", "ith" },
    { "a", "e", "i", "ae", "ia", "ee" },
    { "n", "l", "r", "th", "s", "ll", "dr" })

--  The tongue of the Skyborne (shen'dorei), the new race in WoW: Forever.
--  Generated rather than taken from an in-game parser list, because Blizzard
--  never wrote one: the race's listed languages are Darnassian plus Common or
--  Orcish by faction. Their ancestors fled Eldre'Thalas after the War of the
--  Ancients and spent ten thousand years sealed in Skywall, which is ample time
--  to drift from kaldorei speech -- Thalassian split from the same root over the
--  same span -- so the pools keep an elven shape (liquid consonants, the "quel"
--  and "shen" roots, apostrophes on the longer words) over airier vowels and the
--  sibilants of their wind-spirit patrons. "aer" is reachable both as an onset
--  and as bare ae + r, so it recurs often enough to mark the language as theirs.
G("skyborne", "Eldre'Thalassian (Skyborne)", 0.2,
    { "", "aer", "zeph", "shen", "quel", "vyr", "sae", "thel", "shal",
      "myr", "eld", "sil", "vel", "nel", "dor", "lyr", "ith",
      "s", "sh", "th", "l", "n", "v", "r" },
    { "a", "e", "i", "o", "u", "ae", "ia", "ei", "ee", "ua" },
    { "", "l", "n", "r", "s", "th", "ll", "ss", "sh", "rn", "st", "nd", "lth", "ryn" })

-- Newest race in the game, and the reason most people will open the dropdown
-- right now, so it leads the list rather than sitting seventy entries down.
pinFirst("skyborne")

--=========================================================================--
--  LEGENDSPEECH -- the Mythic challenge's tongue, and its reward.
--=========================================================================--
-- The one language nobody on Azeroth speaks, which is the entire point of it.
-- A Mythic run sets it as your native dialect, so every word the tongue you
-- are attempting does not cover comes out in this instead of in English, and
-- a stranger reading your chat gets nothing. It drains as you learn the local
-- tongues (see ns.FactionProgress), which is how a run ends with you
-- intelligible.
--
-- Hidden rather than absent, and the difference matters. A hidden language is
-- fully resolvable -- Language.IsValid says yes, motherTongue() accepts it,
-- the engine translates into it -- it simply never appears in a list. So a run
-- can speak it for sixty levels without it ever being something a player who
-- has not earned it could select, and finishing the run is one call to
-- Language.Reveal rather than a registration that has to happen at the right
-- moment on the right character.
--
-- Generated rather than given a word list because there is no word list to
-- give it: Blizzard never wrote one for a place that does not exist. The pools
-- are built to sound old and declamatory rather than alien -- long vowels,
-- liquid and dental consonants, heavy "-oth" and "-aur" codas -- so it reads
-- as a tongue with a history instead of as Shath'yar's eldritch consonant
-- clusters. Apostrophes are sparing for the same reason.
G("legendspeech", "Legendspeech", 0.1,
    { "", "dh", "rh", "th", "v", "m", "n", "k", "t", "br", "dr", "gr",
      "hal", "mor", "ost", "val", "wyr", "aen", "eor", "hru", "sel", "tor" },
    { "a", "e", "i", "o", "u", "ae", "ea", "oa", "au", "ei", "ou" },
    { "", "r", "n", "l", "th", "dh", "rn", "st", "ld", "mir", "oth", "aur" })
LANGUAGES["legendspeech"].hidden = true
invalidate()

-- Hand a hidden language over for good. The Mythic reward calls this at login
-- for anyone who has earned it, so the tongue they spent a run escaping
-- becomes one they can choose on any character.
--
-- Goes through invalidate() like every other mutation of the registry: the
-- visible list is memoised, and a tongue revealed without bumping the revision
-- exists as far as the engine is concerned and nowhere as far as the UI is.
function Language.Reveal(id)
    local l = LANGUAGES[id or ""]
    if not l or not l.hidden then return false end
    l.hidden = nil
    invalidate()
    return true
end

function Language.IsHidden(id)
    local l = LANGUAGES[id or ""]
    return (l and l.hidden) and true or false
end

-- Put a revealed language back out of sight. Exists for the challenge's debug
-- commands, which need to test the locked state and the unlocked one in one
-- sitting: without this, checking that Legendspeech is properly hidden costs a
-- reload every time.
--
-- Refuses a language with a parent, which is the one case where hiding has a
-- second meaning -- CanonicalId migrates a hidden alias onto its parent, so
-- hiding one here would quietly rewrite saved settings that name it.
function Language.Hide(id)
    local l = LANGUAGES[id or ""]
    if not l or l.hidden or l.parent then return false end
    l.hidden = true
    invalidate()
    return true
end

--  Sub-languages, sharing their parent's word set and bending its sound. Note
--  there is no generic "Troll" alias: Zandali *is* the trolls' racial tongue,
--  so a separate "Troll (Zandali)" entry was just a redundant duplicate of
--  "Zandali (Troll)".
--
--  The tribes split by terrain, so the shifts follow the terrain. Zandali is
--  the baseline, being the imperial standard the others drifted from.

--  Forest trolls, and the harshest of the three: long vowels collapse and the
--  soft trailing breath hardens to a stop, so the words come out clipped.
dialect("amani",     "Amani (Troll)",         "zandali", {
    "aa", "a",   "ee", "e",   "oo", "o",
    "h$", "k",
    "w", "v",
})

--  Jungle trolls. Aspirated and drawn out rather than clipped -- the doubled
--  sibilant goes first so it becomes one breathy cluster instead of being hit
--  twice by the single-letter rules below it.
dialect("gurubashi", "Gurubashi (Troll)",     "zandali", {
    "ss", "ssh",
    "k", "kh",
    "d", "dh",
})

--  Ice trolls, and the heaviest. Hard k for c, a guttural ending on the breath,
--  and an r dragged onto any word that would otherwise end on an open vowel.
dialect("drakkari",  "Drakkari (Troll)",      "zandali", {
    "c", "k",
    "h$", "gh",
    "([aeiou])$", "%1r",
})

-- Hidden: the parent is already "Gutterspeak (Forsaken)", so listing this too
-- puts the same tongue in the dropdown twice under both of its names.
alias("forsaken",  "Forsaken",              "gutterspeak", true)

--  Low Common is the one dialect that cannot work this way. Common passes
--  English straight through, by design -- it is the tongue everybody shares --
--  so there is no translated word here to bend. What separates it is register
--  rather than region, so it gets a short list of whole-word substitutions
--  instead, applied in the plain path further down. Light on purpose: it has
--  to stay readable by someone who does not run the addon.
alias("lowcommon", "Low Common",            "common")
LANGUAGES["lowcommon"].slur = {
    ["and"] = "an'",  ["of"]   = "o'",   ["you"]  = "ya",
    ["your"] = "yer", ["them"] = "'em",  ["to"]   = "ta",
    ["my"]  = "me",   ["for"]  = "fer",  ["just"] = "jus'",
    ["give"] = "gi'", ["have"] = "'ave", ["about"] = "'bout",
}

--  Thalassian's two branches drifted by very different amounts, and the shifts
--  say so. Sindassi softens: plosives go to fricatives and the final vowel
--  lengthens. Shalassian is the Nightborne, sealed under the Nightwell for ten
--  thousand years, so it is the heaviest drift in the file -- doubled nasals
--  and liquids, and vowels that have broken into diphthongs.
--  The two branches take the same "an" in opposite directions, which is most of
--  what makes them tell apart in a sentence: Sindassi brightens it to "en"
--  where Shalassian doubles it. Without that rule Sindassi moved three words in
--  a line of thirteen and read as a typo rather than a dialect.
dialect("sindassi",  "Sindassi (Thalassian)", "thalassian", {
    "an", "en",
    "ie", "ia",
    "b", "v",
    "i$", "ie",
})
dialect("shalassian", "Shalassian (Nightborne)", "thalassian", {
    "an", "ann",
    "l$", "ll",
    "u", "ue",
})

-- Hidden: "Eredun (Demonic)" is "Demonic (Eredun)" with the words swapped.
alias("eredun",    "Eredun (Demonic)",      "demonic", true)
-- Hidden: the parent is already "Kalimag (Elemental)".
alias("elemental", "Elemental",             "kalimag", true)

--  Qiraji keeps Nerubian's words, and is the only creature tongue that does.
--  The aqir empire split into the nerubians in the north and the qiraji in the
--  south, so these are two branches of one language in the same way the troll
--  tribes above are -- a relationship between peoples who speak, not a label
--  stuck on an animal. The southern branch went dry and sibilant with it.
dialect("qiraji",    "Qiraji",                "nerubian", {
    "kx", "qx",
    "tk", "tq",
    "zz", "ss",
})

--=========================================================================--
--  BEAST TONGUES
--=========================================================================--
--  These were aliases once, each borrowing the word set of whichever beast
--  seemed closest: raptors and devilsaurs spoke Serpent, hyenas spoke Wolf,
--  turtles spoke Trentish. It does not survive contact with hearing it. A
--  raptor rendered out of Serpent's pools hisses -- "ssaii sshi ssess" -- when
--  the animal screeches, and nothing about a devilsaur is sibilant.
--
--  A dialect is something a people speaks. An animal just makes its own noise,
--  so each of these gets pools built around the sound the creature actually
--  makes: screech, bellow, cackle, drone, buzz, chitter.
--
--  The ids are unchanged, so a saved setting, macro or share code naming one
--  keeps working and simply starts sounding right.

--  Screech. Clipped and high, nothing held: "kree", "skrii-ak", "tkaak".
G("raptor", "Raptor", 0.04,
    { "kree", "skree", "ka", "rak", "chk", "krii", "tka", "ree", "aak", "kyi" },
    { "ee", "ii", "aa", "a", "ai" },
    { "k", "kk", "tch", "rr", "ak", "eek" })

--  Bellow. Long open vowels and a chestful of r, so the words come out big.
G("devilsaur", "Devilsaur", 0.03,
    { "gro", "raa", "grr", "vor", "dro", "khar", "gaa", "thro", "rau", "mor" },
    { "aa", "oo", "au", "o", "uu", "oa" },
    { "r", "rr", "rm", "gh", "rn", "mm" })

--  Low and snapping: a throat-noise that stops on a hard consonant.
G("crocolisk", "Crocolisk", 0.03,
    { "gor", "kru", "gul", "nak", "hrr", "gar", "ko", "brak", "grn" },
    { "o", "u", "a", "oo", "au" },
    { "k", "rk", "gh", "mp", "rr", "nk" })

--  Two heads, one of them full of lightning: a roar with a crackle on the end.
G("chimaera", "Chimaera", 0.05,
    { "khaa", "zra", "vor", "shri", "kra", "thu", "zhi", "gra", "vhe" },
    { "aa", "ee", "ii", "ou", "ae", "au" },
    { "r", "sh", "zz", "kh", "rr", "ss" })

--  Half here and half somewhere else. Thin vowels and consonants that fade
--  rather than land, with the highest apostrophe rate of the set to break the
--  words up the way the creature breaks up.
G("nether", "Nether (Warpstalker)", 0.08,
    { "vor", "zhe", "wa", "phi", "xal", "vee", "thi", "zz", "qua", "shi" },
    { "ee", "ia", "ae", "ue", "oi", "aa" },
    { "ph", "x", "sh", "th", "l", "rp", "ss" })

--  Laughter, not a howl. Short repeated syllables built on h and k.
G("hyena", "Hyena", 0.04,
    { "heh", "hah", "yi", "kak", "hya", "ha", "yip", "kek", "cha", "hee" },
    { "e", "a", "i", "ee", "ah" },
    { "h", "k", "kk", "hh", "p", "ch" })

--  Wolf's register dropped through the floor and set on fire.
G("corehound", "Core Hound", 0.04,
    { "mol", "gror", "rukh", "bra", "dro", "khar", "gro", "mag", "vul" },
    { "o", "aa", "u", "oo", "au" },
    { "rr", "gh", "rk", "m", "th", "rn" })

--  A drone rather than a chirp. Humming consonants and round vowels; the one
--  beast here with no hard stop anywhere in its pools.
G("sporebat", "Sporebat", 0.04,
    { "mmo", "shpo", "zoo", "vum", "spo", "mo", "hum", "nuu", "fwu" },
    { "oo", "uu", "o", "u", "um" },
    { "m", "mm", "ng", "f", "sh", "rr" })

--  Slow and deep and in no hurry about it.
G("turtle", "Turtle", 0.03,
    { "hrm", "oom", "shoo", "tor", "mor", "gro", "hoo", "tuk", "bur" },
    { "oo", "o", "u", "aa", "ou" },
    { "m", "mm", "rr", "k", "sh", "n" })

--  Almost entirely buzz. "zz" sits in the vowel slot as well as the edges,
--  which is what keeps a word from resolving into something speakable.
G("wasp", "Wasp", 0.03,
    { "bzz", "vzz", "zm", "bz", "vee", "zzi", "dzz", "zu", "nzz" },
    { "ii", "ee", "i", "uu", "zz" },
    { "zz", "z", "mm", "t", "ng" })

--  Skittering. Tiny syllables, every one ending on a click.
G("spider", "Spider", 0.04,
    { "tik", "chi", "skit", "tk", "ssi", "chk", "ti", "sk", "tsi" },
    { "i", "ii", "ee", "a" },
    { "k", "tk", "t", "ss", "ch", "kt" })

--  Chitin on chitin: a dry rasp, harder and slower than the spider's.
G("scorpid", "Scorpid", 0.04,
    { "kla", "rask", "chk", "tsk", "kra", "skar", "tch", "kas" },
    { "a", "aa", "i", "ee" },
    { "k", "sk", "rk", "ch", "tt" })

--  Screech and clatter together, which is the noise they arrive making.
G("ravager", "Ravager", 0.04,
    { "ree", "skra", "kra", "tcha", "rik", "shre", "kli", "akr" },
    { "ee", "ii", "a", "ai" },
    { "k", "sh", "tch", "rr", "kk" })

--  A swarm heard at once: hiss underneath, clicks on top.
G("silithid", "Silithid", 0.04,
    { "ssi", "zik", "khi", "tss", "ssa", "xi", "kss", "thi" },
    { "i", "ii", "a", "ee" },
    { "ss", "k", "x", "t", "sh" })

--=========================================================================--
--  Deterministic hashing + PRNG (Lua 5.1 / WoW safe; all math < 2^53).
--=========================================================================--
local function hashString(s)
    local h = 5381
    for i = 1, strlen(s) do
        h = (h * 33 + strbyte(s, i)) % 2147483648
    end
    return h
end

local function makeRNG(seed)
    local state = seed % 2147483647
    if state <= 0 then state = state + 2147483646 end
    return function()
        state = (state * 16807) % 2147483647
        return state / 2147483647
    end
end

local function pick(rng, pool)
    return pool[1 + floor(rng() * #pool)]
end

--=========================================================================--
--  Old God generator (length-targeted so output ~ source length).
--=========================================================================--
local generateCache = {}

-- Per-language memo of decoded words: DECODE_WORD_CACHE[langId][wordLower] =
-- sourceLower | false. Chat repeats vocabulary constantly and resolving one word
-- means re-encoding hundreds of candidates, so this turns the common case into a
-- single hash hit. Invalidated for a language whenever its reverse map or its
-- custom definition changes.
local DECODE_WORD_CACHE = {}

local function generateWord(lower, lang)
    -- Seed from the shared wordset id so sub-languages generate identically to
    -- their parent (and share the cache).
    local key = (lang.wordset or lang.id) .. ":" .. lower
    local cached = generateCache[key]
    if cached then return cached end

    local gen = lang.generator
    local rng = makeRNG(hashString(key) + 1)

    local target = charLen(lower)
    if target < 2 then target = 2 end
    if target > MAX_WORD_LEN then target = MAX_WORD_LEN end

    local word = ""
    while strlen(word) < target do
        local syl = pick(rng, gen.onsets) .. pick(rng, gen.nuclei) .. pick(rng, gen.codas)
        if syl == "" then syl = pick(rng, gen.nuclei) end
        if word ~= "" and rng() < gen.apostrophe then
            word = word .. "'" .. syl
        else
            word = word .. syl
        end
    end

    generateCache[key] = word
    return word
end

--=========================================================================--
--  Capitalisation helpers so translated text mirrors the original casing.
--=========================================================================--
local function isUpper(ch) return strlower(ch) ~= ch end

local function applyCase(original, translated)
    if strlen(original) == 0 or strlen(translated) == 0 then
        return translated
    end
    if charLen(original) > 1 and strupper(original) == original then
        return strupper(translated)
    end
    if isUpper(firstChar(original)) then
        local first = firstChar(translated)
        return strupper(first) .. strsub(translated, #first + 1)
    end
    return translated
end

--=========================================================================--
--  Word lookup via same-length bucket (Blizzard parser behaviour).
--=========================================================================--
local function bucketWord(lower, lang)
    local words = lang.words
    local len = charLen(lower)
    if len > MAX_WORD_LEN then len = MAX_WORD_LEN end
    while len >= 1 and not words[len] do
        len = len - 1
    end
    local bucket = words[len]
    if not bucket or #bucket == 0 then
        return lower -- no bucket found: leave unchanged
    end
    local idx = (hashString(lower) % #bucket) + 1
    return strlower(bucket[idx])
end

--=========================================================================--
--  Public API
--=========================================================================--
local function resolveLang(langId)
    return LANGUAGES[langId or Language.FALLBACK] or LANGUAGES[Language.FALLBACK]
end

-- Every language worth showing. Hidden aliases (a second name for a tongue
-- already in the list) are excluded here rather than filtered by each caller,
-- so the dropdown, /glyphic list, cycling, the Learned tab and the color list all
-- agree on what exists.
function Language.GetLanguages()
    if languageListCache then return languageListCache end
    local out = {}
    for i = 1, #LANGUAGE_ORDER do
        local id = LANGUAGE_ORDER[i]
        local l = LANGUAGES[id]
        if not l.hidden then
            out[#out + 1] = { id = id, name = l.name, sub = l.sub or false, parent = l.parent }
        end
    end
    languageListCache = out
    return out
end

-- The same list with the hidden ones left in, for callers that are reading
-- rather than offering. "Hidden" means "not something to pick from a list"; it
-- does not mean the tongue is not real -- Legendspeech is spoken for the whole
-- of a Mythic run while hidden, and a hidden alias is a name players still
-- type. So anything resolving a name that arrived from outside -- a chat tag, a
-- slash command, another player's addon message -- wants this one.
--
-- Getting that wrong is what made a Legendspeech tag come through uncoloured:
-- the chat filter built its name lookup from the visible list, found nothing,
-- and reported the line as being in no language at all -- which also took the
-- speech colour and the name highlighting down with it.
function Language.GetAllLanguages()
    if allListCache then return allListCache end
    local out = {}
    for i = 1, #LANGUAGE_ORDER do
        local id = LANGUAGE_ORDER[i]
        local l = LANGUAGES[id]
        out[#out + 1] = { id = id, name = l.name, sub = l.sub or false,
                          parent = l.parent, hidden = l.hidden or false }
    end
    allListCache = out
    return out
end

-- Primary (non-sub) languages, for compact UI lists.
function Language.GetPrimaryLanguages()
    local out = {}
    for i = 1, #LANGUAGE_ORDER do
        local id = LANGUAGE_ORDER[i]
        local l = LANGUAGES[id]
        if not l.sub and not l.hidden then
            out[#out + 1] = { id = id, name = l.name }
        end
    end
    return out
end

-- A hidden alias still resolves, but nothing should leave a player parked on
-- one: it would show as a language absent from every list. Callers migrate a
-- saved id through this to the tongue it is a second name for.
function Language.CanonicalId(langId)
    local l = LANGUAGES[langId]
    if l and l.hidden and l.parent then return l.parent end
    return langId
end

-- Names stay English, since they are what the [Language] tag carries. "none"
-- is never tagged, so it alone follows the addon's language.
function Language.GetLanguageName(langId)
    if langId == "none" and L then return L["None (speak plainly)"] end
    local lang = LANGUAGES[langId]
    return lang and lang.name or "?"
end

function Language.IsValid(langId)
    return LANGUAGES[langId] ~= nil
end

-- Canonical word-set id: a sub-language resolves to its parent (they share a
-- word set), a primary resolves to itself. Used so trainer fluency is shared
-- between a language and its dialects.
-- The tongue a dialect is a dialect of, or nil for one that stands alone.
-- Callers asking "may this fall back to something" want this rather than the
-- word set id, which answers a different question and happens to agree.
function Language.ParentOf(langId)
    local l = LANGUAGES[langId]
    return l and l.parent or nil
end

-- Every dialect that hangs off a tongue, as display names. Used by the
-- Languages list to say out loud what a row covers: the dialects have no row
-- of their own, on purpose -- they share their parent's fluency, colour and
-- understood box -- and without being named there is nothing to tell you that
-- ticking Zandali is what makes Amani readable.
function Language.DialectsOf(langId)
    local out = {}
    for i = 1, #LANGUAGE_ORDER do
        local l = LANGUAGES[LANGUAGE_ORDER[i]]
        if l and l.sub and not l.hidden and l.parent == langId then
            -- "Amani (Troll)" under "Zandali (Troll)" repeats the word the row
            -- already says, so the parenthetical is dropped here.
            out[#out + 1] = (gsub(l.name, "%s*%b()", ""))
        end
    end
    return out
end

function Language.GetWordsetId(langId)
    local l = LANGUAGES[langId]
    if not l then return langId end
    return l.wordset or langId
end

--=========================================================================--
--  Custom (user-created) languages
--  Generator-based (syllable pools), registered at runtime from either the
--  in-game builder (persisted in SavedVariables) or the public API. They flow
--  through the same registry as built-ins, so dropdowns, cycling, the trainer,
--  fluency tags and in-line decode all work with them automatically.
--=========================================================================--
local function cleanPool(list, fallback)
    local out = {}
    if type(list) == "table" then
        for i = 1, #list do
            if type(list[i]) == "string" and list[i] ~= "" then
                out[#out + 1] = list[i]
            elseif list[i] == "" then
                out[#out + 1] = "" -- an explicit empty syllable is allowed
            end
        end
    end
    if #out == 0 and fallback then
        for i = 1, #fallback do out[i] = fallback[i] end
    end
    return out
end

-- A safe id derived from a display name: lowercase alphanumerics only.
function Language.MakeCustomId(name)
    return (type(name) == "string" and strlower(name):gsub("[^%a%d]", "")) or ""
end

function Language.IsCustom(langId)
    local l = LANGUAGES[langId]
    return (l and l.custom) and true or false
end

-- Register (or replace) a custom generated language. Returns ok, idOrErr.
function Language.RegisterCustom(def)
    if type(def) ~= "table" then return false, L["definition must be a table"] end
    local id = Language.MakeCustomId(def.id or def.name)
    if id == "" then return false, L["invalid id/name"] end
    if LANGUAGES[id] and not LANGUAGES[id].custom then
        return false, string.format(L["'%s' is a built-in language"], id)
    end

    local name = type(def.name) == "string" and def.name:gsub("^%s+", ""):gsub("%s+$", "") or ""
    if name == "" then name = id end

    local nuclei = cleanPool(def.nuclei)
    if #nuclei == 0 then return false, L["needs at least one vowel sound"] end
    local onsets = cleanPool(def.onsets, { "" })
    local codas  = cleanPool(def.codas, { "" })

    local apostrophe = tonumber(def.apostrophe) or 0
    if apostrophe < 0 then apostrophe = 0 elseif apostrophe > 1 then apostrophe = 1 end

    local existed = LANGUAGES[id] ~= nil
    LANGUAGES[id] = {
        id = id, name = name, custom = true,
        generator = { apostrophe = apostrophe, onsets = onsets, nuclei = nuclei, codas = codas },
    }
    if not existed then
        LANGUAGE_ORDER[#LANGUAGE_ORDER + 1] = id
    end
    for k in pairs(generateCache) do
        if strsub(k, 1, #id + 1) == id .. ":" then generateCache[k] = nil end
    end
    DECODE_WORD_CACHE[id] = nil
    invalidate()
    return true, id
end

function Language.UnregisterCustom(langId)
    local l = LANGUAGES[langId]
    if not l or not l.custom then return false end
    LANGUAGES[langId] = nil
    for i = #LANGUAGE_ORDER, 1, -1 do
        if LANGUAGE_ORDER[i] == langId then table.remove(LANGUAGE_ORDER, i) end
    end
    for k in pairs(generateCache) do
        if strsub(k, 1, #langId + 1) == langId .. ":" then generateCache[k] = nil end
    end
    DECODE_WORD_CACHE[langId] = nil
    invalidate()
    return true
end

--=========================================================================--
--  Share codes (export/import a custom language as a copy-safe string)
--=========================================================================--
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function base64enc(data)
    return ((data:gsub(".", function(x)
        local r, b = "", x:byte()
        for i = 8, 1, -1 do r = r .. (b % 2 ^ i - b % 2 ^ (i - 1) > 0 and "1" or "0") end
        return r
    end) .. "0000"):gsub("%d%d%d?%d?%d?%d?", function(x)
        if #x < 6 then return "" end
        local c = 0
        for i = 1, 6 do c = c + (x:sub(i, i) == "1" and 2 ^ (6 - i) or 0) end
        return B64:sub(c + 1, c + 1)
    end) .. ({ "", "==", "=" })[#data % 3 + 1])
end
local function base64dec(data)
    data = data:gsub("[^" .. "A-Za-z0-9+/" .. "=]", "")
    return (data:gsub(".", function(x)
        if x == "=" then return "" end
        local r, f = "", (B64:find(x, 1, true) - 1)
        for i = 6, 1, -1 do r = r .. (f % 2 ^ i - f % 2 ^ (i - 1) > 0 and "1" or "0") end
        return r
    end):gsub("%d%d%d?%d?%d?%d?%d?%d?", function(x)
        if #x ~= 8 then return "" end
        local c = 0
        for i = 1, 8 do c = c + (x:sub(i, i) == "1" and 2 ^ (8 - i) or 0) end
        return string.char(c)
    end))
end

-- Shared with Profile.lua, which encodes whole configurations rather than a
-- single language. Exposed rather than copied: two base64 implementations
-- that drift apart produce codes one of them cannot read, and that failure
-- would land on the player as "your backup is corrupt".
Language.Base64Encode = base64enc
Language.Base64Decode = base64dec

local SHARE_PREFIX = "ToA1-"
local SHARE_SEP = "\029"

-- Build a copy-safe share code from a custom-language def. The internal id is
-- embedded so an import reproduces the language EXACTLY (identical output for
-- everyone), regardless of how they'd have spelled the name.
function Language.ExportShareString(def)
    if type(def) ~= "table" then return nil end
    local id = Language.MakeCustomId(def.id or def.name)
    if id == "" then return nil end
    local apos = floor((tonumber(def.apostrophe) or 0) * 100 + 0.5)
    local function csv(list) return type(list) == "table" and table.concat(list, ",") or "" end
    local payload = table.concat(
        { "2", id, def.name or id, tostring(apos), csv(def.onsets), csv(def.nuclei), csv(def.codas) },
        SHARE_SEP)
    return SHARE_PREFIX .. base64enc(payload)
end

-- Parse a share code back into a def (does NOT register). Returns def or nil,err.
function Language.ImportShareString(code)
    if type(code) ~= "string" then return nil, L["empty code"] end
    code = code:gsub("%s", "")
    if code == "" then return nil, L["empty code"] end
    if strsub(code, 1, #SHARE_PREFIX) == SHARE_PREFIX then
        code = strsub(code, #SHARE_PREFIX + 1)
    end
    local ok, payload = pcall(base64dec, code)
    if not ok or type(payload) ~= "string" or payload == "" then
        return nil, L["that doesn't look like a share code"]
    end

    local parts = {}
    for field in (payload .. SHARE_SEP):gmatch("(.-)" .. SHARE_SEP) do
        parts[#parts + 1] = field
    end
    if parts[1] ~= "2" then return nil, L["unsupported share-code version"] end

    local function split(csvs)
        local out = {}
        if csvs and csvs ~= "" then
            for token in (csvs .. ","):gmatch("(.-),") do out[#out + 1] = token end
        end
        return out
    end

    local def = {
        id = parts[2],
        name = parts[3],
        apostrophe = (tonumber(parts[4]) or 0) / 100,
        onsets = split(parts[5]),
        nuclei = split(parts[6]),
        codas = split(parts[7]),
    }
    if not def.id or def.id == "" then return nil, L["share code is missing an id"] end
    if #def.nuclei == 0 then return nil, L["share code has no vowel sounds"] end
    return def
end

-- Word token pattern (WORD_PATTERN, under Text above): letters plus in-word
-- apostrophes/hyphens (Dun-fel, Ok-Hoga, l'homme).
-- `salt` makes a second, independent gate over the same words, and the native
-- dialect needs one or it gets nothing.
--
-- Both gates ask "is this word's hash under my strength", and a word only
-- reaches the native dialect by failing the attempted tongue first -- so with
-- one hash the native dialect sees exactly the band between the two strengths
-- and is empty whenever its strength is the lower of the two. Salting it means
-- the two gates pick different words, which is what makes "70% of whatever
-- Orcish missed" mean that rather than "whatever falls between 40 and 70".
--
-- Omitted, it concatenates the empty string and hashes exactly what it always
-- did, so every existing caller keeps its answers.
function Language.WordTranslates(word, strength, salt)
    if strength >= 100 then return true end
    if strength <= 0 then return false end
    return (hashString(strlower(word) .. (salt or "")) % 100) < strength
end

-- The salt above, named once. Shared with nothing else: change it and every
-- Mythic speaker's sentence re-shuffles which words are foreign, which is
-- harmless but makes a diff look like a bug.
local MOTHER_SALT = "\1mother"

-- Backward-compatible alias.
Language.WordCorrupts = Language.WordTranslates

-- Translate a single alphabetic word (no surrounding punctuation).
function Language.TranslateWord(word, langId)
    local lang = resolveLang(langId)
    local lower = strlower(word)
    local result
    if lang.dict and lang.dict[lower] then
        result = lang.dict[lower]
    elseif lang.words then
        result = bucketWord(lower, lang)
    else
        result = generateWord(lower, lang)
    end
    -- After the lookup and before the casing. A dialect bends the finished word
    -- whichever way it was produced, so a dictionary hit, a bucket hit and a
    -- generated word all come out in the same accent; and doing it under
    -- applyCase means "DEH" still shifts and still shouts.
    if lang.shift then result = applyShift(result, lang.shift) end
    return applyCase(word, result)
end

-- Translate a full string. Only alphabetic runs are converted; punctuation,
-- numbers, spacing and links are left untouched.
--   strength (0-100): fraction turned to the chosen tongue (default 100).
--   langId: which language to use (an unknown id falls back to Language.FALLBACK).
local ENCODE_CACHE = {} -- ENCODE_CACHE[langId][encodedText] = { english, strength }
local SEGMENT_PLACEHOLDER = "\002"

-- Spans that must reach the chat server byte-identical. Chat is not plain text:
-- "|"-led escape sequences carry hyperlinks, textures, atlases and colors, and
-- WORD_PATTERN ("[%a][%a'-]*") matches the bare letters that terminate them --
-- so an unprotected sequence comes back as malformed markup (|h substituted to
-- |a, |c to |m) rather than merely translated.
--
-- Order matters. Whole links are stashed before the color codes and terminators
-- they contain, and the escaped pipe goes first so "||c" is never read as the
-- start of a color. The color patterns take exactly eight hex digits rather
-- than "%x+": greedy matching swallows following text that happens to be
-- hex-ish, so "|cffFF0000Dead men|r" would lose the word "Dead".
local MARKUP_PATTERNS = {
    "||",                               -- escaped literal pipe
    "|c%x%x%x%x%x%x%x%x|H.-|h.-|h|r",   -- colored hyperlink (item, spell, quest, achievement)
    "|H.-|h.-|h",                       -- hyperlink with no color wrapper (player, achievement)
    "|T.-|t",                           -- texture
    "|A.-|a",                           -- atlas
    "|K.-|k",                           -- obfuscated Battle.net name
    "|c%x%x%x%x%x%x%x%x",               -- color start, AARRGGBB
    "|c[nN]%a[%w_]*:",                  -- color start by name (retail: |cnRED_FONT_COLOR:)
    "|r",                               -- color end
    "|n",                               -- newline
    "https?://%S+",                     -- URLs; not RP text, and garbling one helps nobody
    "www%.[%w-]+%.%S+",
}

-- Shared with Accent.lua, which has to protect exactly the same spans. Keeping
-- one list means the two transforms cannot drift apart on what is untouchable.
function ns.StashMarkup(text, stash)
    for i = 1, #MARKUP_PATTERNS do
        text = text:gsub(MARKUP_PATTERNS[i], stash)
    end
    return text
end

-- Words the player has asked to keep as they are, typed as one freeform list:
-- "Thrall, Light's Hope, Stormwind". Commas, semicolons or new lines separate
-- entries, case is ignored and an entry may be a phrase. Parsed lists are
-- memoised by the raw string; the memo is emptied rather than grown, because
-- the box re-parses on every keystroke.
local KEEP_MEMO, KEEP_MEMO_N = {}, 0

function Language.ParseKeepList(raw)
    if type(raw) ~= "string" or raw == "" then return nil end
    local hit = KEEP_MEMO[raw]
    if hit ~= nil then return hit or nil end
    local list, seen = {}, {}
    for entry in raw:gmatch("[^,;\r\n]+") do
        entry = gsub(strlower(entry), "%s+", " "):match("^ ?(.-) ?$")
        if entry:find(ns.Text.LETTER) and not seen[entry] then
            seen[entry] = true
            list[#list + 1] = entry
        end
    end
    -- Longest first, so "Light's Hope" is stashed whole before "Light" can
    -- take the front of it.
    table.sort(list, function(a, b) return #a > #b end)
    if KEEP_MEMO_N >= 8 then KEEP_MEMO, KEEP_MEMO_N = {}, 0 end
    KEEP_MEMO[raw] = #list > 0 and list or false
    KEEP_MEMO_N = KEEP_MEMO_N + 1
    return KEEP_MEMO[raw] or nil
end

-- Stash every whole-word occurrence of a kept entry, through the same callback
-- the markup protection uses. A trailing possessive goes with the word:
-- "Thrall's" left as "Thrall" plus a translated "s" reads as a typo.
-- Shared with Accent.lua, which keeps a list of its own.
function ns.StashKeptWords(text, stash, keep)
    local list = type(keep) == "table" and keep or Language.ParseKeepList(keep)
    if not list or type(text) ~= "string" or text == "" then return text end
    local LETTER = "[%w\128-\255]"
    for i = 1, #list do
        local entry = list[i]
        local lower, from = strlower(text), 1
        while true do
            local s, e = lower:find(entry, from, true)
            if not s then break end
            if (s > 1 and strsub(lower, s - 1, s - 1):find(LETTER))
                or strsub(lower, e + 1, e + 1):find(LETTER) then
                from = s + 1
            else
                local tail = strsub(text, e + 1):match("^'%a*")
                if tail then e = e + #tail end
                local token = stash(strsub(text, s, e))
                text = strsub(text, 1, s - 1) .. token .. strsub(text, e + 1)
                lower, from = strlower(text), s + #token
            end
        end
    end
    return text
end

-- `keep` is the player's own list (see ns.StashKeptWords). Only the outgoing
-- path passes one: it is a choice about how you speak, not about how other
-- people's lines read to you.
local function protectSegments(text, keep)
    local saved = {}
    local n = 0
    local function stash(segment)
        n = n + 1
        saved[n] = segment
        return SEGMENT_PLACEHOLDER .. n .. SEGMENT_PLACEHOLDER
    end

    -- Escape sequences first: a link stashed whole takes its [bracketed] label
    -- with it, so the %b[] pass below only ever sees genuine prose brackets.
    local out = ns.StashMarkup(text, stash)
    -- Player names are proper nouns and don't translate between real languages
    -- either. This runs after the markup pass so a name inside a player link is
    -- already stashed whole and can't be matched a second time. See Names.lua.
    if ns.Names then
        out = ns.Names.Stash(out, stash)
    end
    if keep then out = ns.StashKeptWords(out, stash, keep) end
    -- Any remaining [bracketed] text (should not be translated).
    out = out:gsub("%b[]", stash)
    -- (Parenthetical) OOC asides are left in plain speech, not translated.
    out = out:gsub("%b()", stash)
    return out, saved
end

local function restoreSegments(text, saved)
    return text:gsub(SEGMENT_PLACEHOLDER .. "(%d+)" .. SEGMENT_PLACEHOLDER, function(i)
        return saved[tonumber(i)] or ""
    end)
end

-- Low Common's whole-word substitution, run over plain English.
--
-- Separate from the shift lists because there is no translated word to bend: a
-- tongue parented to Common passes its text through untouched, so the only
-- thing left to change is the handful of words that mark the register. Markup
-- is stashed first for the usual reason -- an item link whose name contains
-- "of" is not an invitation to rewrite the link.
local function applySlur(text, lang, keep)
    if not lang or not lang.slur then return text end
    local protected, saved = protectSegments(text, keep)
    local slurred = gsub(protected, WORD_PATTERN, function(word)
        local hit = lang.slur[strlower(word)]
        if not hit then return word end
        return applyCase(word, hit)
    end)
    return restoreSegments(slurred, saved)
end

local function rememberEncodedMessage(langId, english, encoded, strength)
    if not langId or not encoded or not english or encoded == english then return end
    local bucket = ENCODE_CACHE[langId]
    if not bucket then
        bucket = {}
        ENCODE_CACHE[langId] = bucket
    end
    if bucket[encoded] then return end
    bucket[encoded] = { english = english, strength = strength or 100 }
end

function Language.RememberEncodedMessage(langId, english, encoded, strength)
    rememberEncodedMessage(langId, english, encoded, strength)
end

-- Translate using an ad-hoc syllable generator WITHOUT registering it, for the
-- custom-language builder's live preview. `def` = { onsets, nuclei, codas,
-- apostrophe }. Uncached so it reflects edits immediately.
function Language.PreviewTranslate(text, def)
    if not text or text == "" or type(def) ~= "table" then return text end
    local nuclei = def.nuclei
    if type(nuclei) ~= "table" or #nuclei == 0 then return text end
    local onsets = (type(def.onsets) == "table" and #def.onsets > 0) and def.onsets or { "" }
    local codas  = (type(def.codas) == "table" and #def.codas > 0) and def.codas or { "" }
    local apo = tonumber(def.apostrophe) or 0

    local function genWord(lower)
        local rng = makeRNG(hashString("preview:" .. lower) + 1)
        local target = charLen(lower)
        if target < 2 then target = 2 elseif target > MAX_WORD_LEN then target = MAX_WORD_LEN end
        local word = ""
        while strlen(word) < target do
            local syl = pick(rng, onsets) .. pick(rng, nuclei) .. pick(rng, codas)
            if syl == "" then syl = pick(rng, nuclei) end
            if word ~= "" and rng() < apo then
                word = word .. "'" .. syl
            else
                word = word .. syl
            end
        end
        return word
    end

    local protected, saved = protectSegments(text)
    local out = protected:gsub(WORD_PATTERN, function(word)
        return applyCase(word, genWord(strlower(word)))
    end)
    return restoreSegments(out, saved)
end

function Language.TranslateText(text, strength, langId, remember)
    if not text or text == "" then return text end
    strength = strength or 100
    local lang = resolveLang(langId)
    -- The plain check comes before the strength check, which looks backwards
    -- until you try it at zero fluency: Low Common is a register rather than a
    -- skill, so it has to read the same whether or not the speaker has any
    -- fluency to spend. Checking strength first made it slur in a line carrying
    -- an accent and not in one without.
    -- Common is the shared, universally-understood tongue: speaking it should
    -- read as plain text to everyone, not a garbled substitution. So Common
    -- (and any dialect built on it, e.g. Low Common) passes straight through,
    -- give or take the handful of words Low Common slurs -- which leave the
    -- line readable by anyone, addon or not, and so do not break the promise.
    if Language.IsPlain(lang.id) then
        return applySlur(text, lang)
    end
    if strength <= 0 then return text end
    local protected, saved = protectSegments(text)
    local translated = protected:gsub(WORD_PATTERN, function(word)
        if Language.WordTranslates(word, strength) then
            return Language.TranslateWord(word, lang.id)
        end
        return word
    end)
    local result = restoreSegments(translated, saved)
    if remember ~= false then
        rememberEncodedMessage(lang.id, text, result, strength)
    end
    return result
end

-- Translate, but leave every translated word behind a sentinel instead of
-- inline, so a later pass can transform the English that survived without
-- touching the foreign words. Returns markedText, marks (nil when nothing
-- translated); pass both to Language.RestoreMarked when the later pass is done.
--
-- This is what lets an accent and a language share one line. Partial fluency
-- already leaves some of a sentence in English -- that is the whole point of it
-- -- and English spoken by a dwarf should sound dwarven, so at 40% Orcish you
-- get Orcish words with a Dwarven accent on the rest.
--
-- Running the accent over the finished translation instead is not an option:
-- the accent respells words phonetically, and the foreign words have to reach
-- the receiver byte-identical, because decoding is a lookup on the exact
-- encoded string. An accent that touched them would make the line undecodable
-- for everyone.
--
-- The sentinel is deliberately NOT SEGMENT_PLACEHOLDER ("\002"): Accent.lua
-- protects its own spans with that same character and restores them mid-flight,
-- so it would consume ours on the way past.
local FOREIGN_PLACEHOLDER = "\003"

-- `motherId` is the tongue your character actually grew up speaking. Words the
-- language you are *attempting* does not cover fall through to it instead of
-- staying in English, which is what a person short of a word actually does --
-- they reach for their own language, and the room either follows them there or
-- does not. Without one the remainder stays English exactly as before.
--
-- The mother tongue is spoken perfectly unless the caller says otherwise: it is not a
-- language you are learning, so ordinarily it takes no fluency and `motherStrength`
-- is left nil.
--
-- The Mythic challenge is the exception, and the reason the argument exists. There the
-- native dialect is a tongue nobody on the continent speaks, and the run is won by
-- becoming intelligible -- so its strength falls as the local tongues are learned, and
-- the words it stops covering come out as plain English. Passing a number here is
-- saying "I speak my own language this well *any more*", which is a sentence only a
-- challenge has any use for.
--
-- `carrierId` is the tongue the game itself sends the line in -- Common for the
-- Alliance, Orcish for the Horde -- and nil means Common. The carrier, and any
-- dialect of it, reads as English: everyone who can hear the line knows it,
-- and anyone who does not gets the game's own garbling. Any other tongue,
-- Common included for a Horde speaker, is translated.
--
-- `keep` is the player's list of words to leave in English (db.keepWords).
-- A kept word is neither attempted nor handed to the mother tongue.
function Language.TranslateMarked(text, strength, langId, motherId, motherStrength, carrierId, keep)
    if not text or text == "" then return text, nil end
    strength = strength or 100
    motherStrength = tonumber(motherStrength) or 100
    local lang = resolveLang(langId)
    local carrier = Language.GetWordsetId(carrierId or "common")
    local function carried(l) return Language.GetWordsetId(l.id) == carrier end

    -- A mother tongue only makes sense as somewhere *else* to fall back to.
    -- Naming the language you are already speaking, or a plain one (whose whole
    -- character is that it reads as ordinary speech), leaves nothing to fall to.
    --
    -- A drained one is the same case. At zero it covers no word, so treating it
    -- as absent here is what lets every passthrough below stay one test.
    local mother
    if motherId and motherId ~= lang.id and Language.IsValid(motherId)
        and motherStrength > 0 then
        local n = resolveLang(motherId)
        if n and n.id ~= lang.id and not Language.IsNoTongue(n.id) and not carried(n) then
            mother = n
        end
    end

    -- Attempting Common keeps the mother tongue: the words Common's fluency
    -- covers stay English, and the rest fall through like any other tongue's.
    -- See Language.IsNoTongue.
    local attemptPlain = Language.IsNoTongue(lang.id) or carried(lang)
    -- Selecting no tongue is not a fluency of any amount, so the attempted
    -- gate must never fire and every word has to reach the mother. Said as a
    -- strength rather than as a branch so the marking loop stays one path.
    if Language.IsNoTongue(lang.id) then strength = 0 end

    -- Same passthroughs as TranslateText: nothing to mark, so the caller's
    -- accent gets the whole line as plain English -- slurred first if this is
    -- Low Common, so it reads the same with an accent on as without.
    --
    -- Zero fluency is no longer one of them when a mother tongue is set. Not
    -- knowing a word of Orcish is the strongest case for speaking your own
    -- language, not the case for lapsing into flawless Common.
    --
    -- Nor is selecting no tongue at all. "None" with a native dialect set used
    -- to take this early return and go out as English, which read as the
    -- native dialect doing nothing whatsoever -- and since "none" is what a
    -- fresh character has selected, that was the first thing a Mythic run did.
    if not mother and (attemptPlain or strength <= 0) then
        return attemptPlain and applySlur(text, lang, keep) or text, nil
    end

    local protected, saved = protectSegments(text, keep)
    -- `meta` is what makes a two-tongue line decodable. Each mark records the
    -- word it replaced and the tongue it was rendered in, so a listener can
    -- later be shown the words in the languages they know and no others. With
    -- only the foreign word kept, a mixed line can be decoded whole or not at
    -- all, and both of those are wrong.
    local marks, meta, n = {}, { lang = {}, source = {}, used = {}, order = {} }, 0
    local function mark(word, into)
        local out = Language.TranslateWord(word, into.id)
        -- A handful of words survive their own translation -- Orcish "no" comes
        -- back "no" -- and counting those as translated puts a [Broken Orcish]
        -- tag over untouched English. They are not translated; they are words
        -- the tongue happens to share. Let them fall through to the mother
        -- tongue, or to English, like any other word it does not cover.
        if out == word then return nil end
        n = n + 1
        marks[n] = out
        meta.lang[n] = into.id
        meta.source[n] = word
        if not meta.used[into.id] then meta.order[#meta.order + 1] = into.id end
        meta.used[into.id] = (meta.used[into.id] or 0) + 1
        return FOREIGN_PLACEHOLDER .. n .. FOREIGN_PLACEHOLDER
    end
    local marked = protected:gsub(WORD_PATTERN, function(word)
        if Language.WordTranslates(word, strength) then
            -- A word Common covers is said in Common, which is English --
            -- in Low Common's register, if that is the tongue.
            if attemptPlain then
                local hit = lang.slur and lang.slur[strlower(word)]
                return hit and applyCase(word, hit) or word
            end
            local hit = mark(word, lang)
            if hit then return hit end
        end
        if mother and Language.WordTranslates(word, motherStrength, MOTHER_SALT) then
            local hit = mark(word, mother)
            if hit then return hit end
        end
        return word
    end)
    if n == 0 then return restoreSegments(marked, saved), nil end

    -- Markup and bracket spans go back now. Only the foreign words stay behind
    -- sentinels, because only they must survive the accent untouched -- the
    -- accent protects links and asides perfectly well by itself.
    return restoreSegments(marked, saved), marks, meta
end

function Language.RestoreMarked(text, marks)
    if not marks or not text then return text end
    return (text:gsub(FOREIGN_PLACEHOLDER .. "(%d+)" .. FOREIGN_PLACEHOLDER, function(i)
        return marks[tonumber(i)] or ""
    end))
end

-- The same line as RestoreMarked produces, except that words rendered in
-- `langId` are given back in the English they came from. This is what one
-- listener is entitled to see: their own tongues in plain words, everything
-- else still foreign.
--
-- Built from the marked text rather than assembled from scratch so that it is
-- the wire line with substitutions, character for character -- the accent has
-- already run over it by this point, and a reveal rebuilt independently would
-- disagree with what was actually said.
function Language.RevealMarked(text, marks, meta, langId)
    if not marks or not text then return text end
    if not meta then return Language.RestoreMarked(text, marks) end
    return (text:gsub(FOREIGN_PLACEHOLDER .. "(%d+)" .. FOREIGN_PLACEHOLDER, function(i)
        local k = tonumber(i)
        if meta.lang[k] == langId then return meta.source[k] or marks[k] or "" end
        return marks[k] or ""
    end))
end

--=========================================================================--
--  Reverse lookup for "Learned" decoding (English <- translated output).
--=========================================================================--
local REVERSE = {} -- REVERSE[langId][outputLower] = sourceLower | { sources }

-- Common RP / chat vocabulary used to seed the reverse maps at load time.
local COMMON_WORDS = {
    "a", "about", "after", "again", "against", "all", "also", "always", "am", "an", "and",
    "any", "are", "as", "at", "back", "be", "because", "been", "before", "being", "best",
    "better", "between", "both", "but", "by", "call", "can", "cannot", "come", "could",
    "day", "did", "do", "does", "doing", "done", "down", "each", "even", "every", "evil",
    "eyes", "face", "far", "few", "find", "first", "for", "friend", "from", "give", "go",
    "god", "gods", "good", "great", "had", "has", "have", "he", "help", "her", "here",
    "him", "his", "how", "i", "if", "in", "into", "is", "it", "its", "just", "keep", "kill",
    "know", "last", "left", "let", "life", "like", "little", "long", "look", "lord", "love",
    "made", "make", "man", "many", "may", "me", "mind", "more", "most", "much", "must",
    "my", "never", "new", "no", "not", "now", "of", "off", "old", "on", "once", "one",
    "only", "or", "other", "our", "out", "over", "own", "people", "power", "put", "right",
    "said", "say", "see", "shall", "she", "should", "so", "some", "still", "such", "take",
    "tell", "than", "that", "the", "their", "them", "then", "there", "these", "they",
    "thing", "think", "this", "those", "though", "through", "time", "to", "too", "true",
    "under", "until", "up", "us", "very", "want", "was", "we", "well", "were", "what",
    "when", "where", "which", "while", "who", "why", "will", "with", "without", "word",
    "world", "would", "yes", "yet", "you", "your",
    "hello", "hi", "hey", "thanks", "thank", "please", "sorry", "welcome", "bye", "goodbye",
    "attack", "defend", "run", "wait", "stop", "listen", "speak", "hear", "watch", "follow",
    "leader", "ready", "pull", "heal", "buff", "loot", "need", "want", "trade", "group",
    "party", "raid", "guild", "king", "queen", "prince", "princess", "war", "peace", "death",
    "blood", "fire", "ice", "shadow", "light", "dark", "darkness", "magic", "spell", "sword",
    "shield", "honor", "glory", "vengeance", "mercy", "hope", "fear", "pain", "soul", "heart",
    "whisper", "whispers", "madness", "dream", "dreams", "night", "day", "sun", "moon", "star",
    "stars", "sky", "earth", "stone", "forest", "mountain", "river", "sea", "north", "south",
    "east", "west", "home", "land", "city", "town", "village", "castle", "tower", "throne",
    "brother", "sister", "mother", "father", "son", "daughter", "child", "children", "family",
    "enemy", "enemies", "ally", "allies", "hero", "villain", "monster", "beast", "dragon",
    "demon", "angel", "priest", "warrior", "mage", "hunter", "rogue", "paladin", "shaman",
    "druid", "warlock", "deathknight", "northrend", "azeroth", "stormwind", "orgrimmar",
    "ironforge", "darnassus", "undercity", "thunderbluff", "silvermoon", "exodar", "lorderon",
    "arathor", "alliance", "horde", "lok", "tar", "regards", "greetings", "farewell",
    -- casual chat
    "shut", "yeah", "yep", "yup", "nope", "nah", "ok", "okay", "lol", "omg", "wtf", "um", "uh",
    "hmm", "hm", "bro", "dude", "guys", "stuff", "gonna", "wanna", "gotta", "kinda", "idk",
    "dunno", "maybe", "sure", "random", "rand", "forgot", "forgotten", "remember", "try", "tried",
    "again", "working", "work", "works", "broke", "broken", "fix", "test", "testing", "enable",
    "disable", "auto", "translate", "speak", "speaking", "understand", "learn", "learned",
    "mean", "meant", "guess", "suppose", "really", "actually", "probably", "definitely",
    "something", "anything", "nothing", "everything", "someone", "everyone", "gosh", "dumb",
    "stupid", "crap", "damn", "hell", "ass", "lmao", "rofl", "brb", "afk", "sec", "min",
    "mins", "minute", "minutes", "second", "seconds", "today", "tomorrow", "yesterday",
    "guy", "girl", "man", "woman", "boy", "boys", "miss", "mister", "sir", "maam", "please",
    "help", "helped", "show", "showed", "look", "looked", "looking", "saw", "seen", "heard",
    "hear", "hearing", "talk", "talking", "talked", "ask", "asked", "reply", "replied",
    "answer", "answered", "send", "sent", "get", "got", "getting", "give", "gave", "take",
    "took", "put", "keep", "kept", "leave", "left", "stay", "stayed", "move", "moved",
    "start", "started", "stop", "stopped", "open", "opened", "close", "closed", "use",
    "used", "using", "buy", "bought", "sell", "sold", "pay", "paid", "lose", "lost",
    "win", "won", "fight", "fought", "hit", "hurt", "die", "died", "dead", "alive",
    "live", "lived", "real", "fake", "true", "false", "wrong", "right", "bad", "nice",
    "cool", "awesome", "great", "fine", "well", "sick", "weird", "strange", "funny",
    "happy", "sad", "angry", "mad", "scared", "afraid", "worry", "worried", "care",
    "cared", "love", "loved", "hate", "hated", "like", "liked", "dislike", "want",
    "wanted", "need", "needed", "wish", "wished", "hope", "hoped", "believe", "believed",
    "agree", "agreed", "disagree", "plan", "planned", "idea", "ideas", "problem",
    "problems", "question", "questions", "reason", "reasons", "story", "stories",
    "name", "named", "call", "called", "spell", "spells", "cast", "casting", "level",
    "levels", "class", "classes", "race", "races", "item", "items", "gear", "gold",
    "silver", "copper", "money", "cost", "costs", "price", "prices", "free", "new",
    "old", "young", "big", "small", "large", "little", "long", "short", "high", "low",
    "fast", "slow", "hard", "easy", "simple", "clear", "done", "ready", "wait", "waiting",
    "let", "lets", "allow", "allowed", "forbid", "forbidden", "must", "cant", "cannot",
    "wont", "will", "would", "could", "should", "shall", "may", "might",
}

-- Shared out so the quest toast can name a word you have actually learned.
-- One list, because two lists of English words would drift and the toast
-- would start promising words the decoder cannot read back.
ns.CommonWords = COMMON_WORDS

local function addReverseEntry(langId, outputLower, sourceLower)
    local map = REVERSE[langId]
    if not map then
        map = {}
        REVERSE[langId] = map
    end
    -- `changed` gates the decode-memo flush below. This runs for every word we
    -- encode while speaking, so flushing unconditionally would keep throwing away
    -- a cache we just built; only a genuinely new mapping can alter a decode.
    local changed = false
    local existing = map[outputLower]
    if not existing then
        map[outputLower] = sourceLower
        changed = true
    elseif type(existing) == "string" then
        if existing ~= sourceLower then
            map[outputLower] = { existing, sourceLower }
            changed = true
        end
    else
        local found = false
        for i = 1, #existing do
            if existing[i] == sourceLower then found = true break end
        end
        if not found then
            existing[#existing + 1] = sourceLower
            changed = true
        end
    end
    if changed then
        DECODE_WORD_CACHE[langId] = nil
    end
end

local seedReverse

local function rememberTranslation(langId, sourceWord, outputWord)
    seedReverse(langId)
    local outputLower = strlower(outputWord)
    local sourceLower = strlower(sourceWord)
    addReverseEntry(langId, outputLower, sourceLower)
    local entry = REVERSE[langId] and REVERSE[langId][outputLower]
    if type(entry) == "table" then
        for i = 1, #entry do
            if entry[i] == sourceLower then
                table.remove(entry, i)
                table.insert(entry, 1, sourceLower)
                break
            end
        end
    end
end

-- Frequency rank of each common word, built once. This used to linear-scan
-- COMMON_WORDS on every call -- and it is called from inside sort comparators,
-- which made candidate ranking quadratic and was a major source of chat lag.
local COMMON_WORD_RANK = {}
for i = 1, #COMMON_WORDS do
    if COMMON_WORD_RANK[COMMON_WORDS[i]] == nil then
        COMMON_WORD_RANK[COMMON_WORDS[i]] = i
    end
end

local function wordFrequencyScore(lower)
    return COMMON_WORD_RANK[lower] or (5000 + #lower)
end

local origTranslateWord = Language.TranslateWord

-- A language's reverse map is seeded with the common words the first time
-- anything reads or grows it, so tongues nobody speaks or hears cost nothing.
-- The seed must land before the map's first runtime entry, or collision order
-- differs from a map seeded at load. Only tongues present at load are seeded:
-- custom languages arrive later from saved variables. "None" never encodes
-- anything, so there is nothing to reverse; Common does, when a Horde
-- character speaks it (see TranslateMarked's plainId).
local SEED_PENDING = {}
for i = 1, #LANGUAGE_ORDER do
    local langId = LANGUAGE_ORDER[i]
    if not Language.IsNoTongue(langId) then SEED_PENDING[langId] = true end
end

seedReverse = function(langId)
    if not SEED_PENDING[langId] then return end
    SEED_PENDING[langId] = nil
    for j = 1, #COMMON_WORDS do
        local word = COMMON_WORDS[j]
        rememberTranslation(langId, word, origTranslateWord(word, langId))
    end
    local map = REVERSE[langId]
    if not map then return end
    for _, entry in pairs(map) do
        if type(entry) == "table" then
            table.sort(entry, function(a, b)
                return wordFrequencyScore(a) < wordFrequencyScore(b)
            end)
        end
    end
end

local function getMappedCandidates(outputWord, langId)
    seedReverse(langId)
    local lower = strlower(outputWord)
    local list = {}
    local seen = {}

    local function add(src)
        local srcLower = strlower(src)
        if seen[srcLower] then return end
        if strlower(origTranslateWord(srcLower, langId)) ~= lower then return end
        seen[srcLower] = true
        list[#list + 1] = srcLower
    end

    local map = REVERSE[langId]
    if map then
        local entry = map[lower]
        if type(entry) == "string" then
            add(entry)
        elseif entry then
            for k = 1, #entry do
                add(entry[k])
            end
        end
    end

    for j = 1, #COMMON_WORDS do
        add(COMMON_WORDS[j])
    end

    -- Words the reverse map actually maps to `lower` outrank generic candidates,
    -- earlier entries most of all. Resolve that bonus ONCE up front: it used to be
    -- recomputed (with a linear scan of the entry list) on every comparison.
    local mapEntry = REVERSE[langId] and REVERSE[langId][lower]
    local bonus
    if type(mapEntry) == "table" then
        bonus = {}
        for i = 1, #mapEntry do
            if bonus[mapEntry[i]] == nil then bonus[mapEntry[i]] = i * 10000 end
        end
    end

    local function priority(src)
        local score = wordFrequencyScore(src)
        if bonus then
            local b = bonus[src]
            if b then return score - b end
        elseif mapEntry == src then
            return score - 10000
        end
        return score
    end

    table.sort(list, function(a, b) return priority(a) < priority(b) end)

    return list
end

local function findSourceWord(outputWord, langId)
    local mapped = getMappedCandidates(outputWord, langId)
    return mapped[1]
end

function Language.DecodeWord(word, langId)
    local key = strlower(word)
    local cache = DECODE_WORD_CACHE[langId]
    if not cache then
        cache = {}
        DECODE_WORD_CACHE[langId] = cache
    end

    local memo = cache[key]
    if memo ~= nil then
        if memo == false then return word end
        return applyCase(word, memo)
    end

    local source = findSourceWord(word, langId)
    if not source or strlower(origTranslateWord(source, langId)) ~= key then
        cache[key] = false
        return word
    end
    cache[key] = source
    return applyCase(word, source)
end

-- True for languages produced by a syllable generator (Old God and all the
-- creature/misc tongues) rather than a fixed same-length word list.
function Language.IsGenerated(langId)
    local l = LANGUAGES[langId]
    return l ~= nil and l.generator ~= nil and l.words == nil
end

-- Approximate word-by-word decode via the reverse maps. Unlike TryDecode this
-- does NOT need a cached full-message mapping (so a friend's speech reads even
-- when the addon-sync packet never arrives). It is lossy: only vocabulary the
-- addon has indexed (common words + words seen/spoken) can be recovered.
-- Returns decoded text and the number of words recognised (0 -> nil).
function Language.DecodeWordwise(text, langId)
    if not text or text == "" then return nil, 0 end
    local matched = 0
    local decoded = text:gsub(WORD_PATTERN, function(word)
        local src = Language.DecodeWord(word, langId)
        if src and strlower(src) ~= strlower(word) then
            matched = matched + 1
            return src
        end
        return word
    end)
    if matched == 0 then return nil, 0 end
    return decoded, matched
end

-- Partial decode: only reverse words whose English source is in `allowed`
-- (a { [englishLower] = true } set, e.g. the words you've unlocked in the
-- trainer). Works for any language because we match each allowed word against
-- its own encoding, so no sync or reverse-map coverage is required.
function Language.DecodePartial(text, langId, allowed)
    if not text or text == "" or not allowed then return nil, 0 end
    local map = {}
    for w in pairs(allowed) do
        local enc = strlower(origTranslateWord(w, langId))
        if enc ~= w then map[enc] = w end
    end
    local matched = 0
    local decoded = text:gsub(WORD_PATTERN, function(word)
        local src = map[strlower(word)]
        if src then
            matched = matched + 1
            return applyCase(word, src)
        end
        return word
    end)
    if matched == 0 then return nil, 0 end
    return decoded, matched
end

function Language.DecodeText(text, langId)
    if not text or text == "" then return text end
    local decoded = Language.TryDecode(text, langId)
    return decoded or text
end

-- Returns decoded text and inferred speaker strength (0-100), or nil if not decodable.
-- Decoding uses cached encode mappings (local speech + addon sync from other Glyphic users).
-- The Blizzard parser has hash collisions, so word-guessing decode is not reliable.
function Language.TryDecode(text, langId, hintStrength)
    if not text or text == "" then return nil end

    local cached = ENCODE_CACHE[langId] and ENCODE_CACHE[langId][text]
    if cached then
        if not hintStrength or cached.strength == hintStrength then
            return cached.english, cached.strength
        end
    end

    return nil
end

function Language.ImportDecodePayload(payload, sender)
    if not payload or payload == "" then return end
    local sep = "\001"
    local langId, strengthStr, english, encoded = payload:match(
        "^(.-)" .. sep .. "(%d+)" .. sep .. "(.-)" .. sep .. "(.*)$")
    if not langId or not Language.IsValid(langId) or not english or not encoded then return end
    local strength = tonumber(strengthStr) or 100
    local bucket = ENCODE_CACHE[langId]
    if not bucket then
        bucket = {}
        ENCODE_CACHE[langId] = bucket
    end
    bucket[encoded] = { english = english, strength = strength }
end

-- Grow reverse maps from outgoing speech at runtime.
function Language.TranslateWord(word, langId)
    local result = origTranslateWord(word, langId)
    if result and result ~= word then
        rememberTranslation(langId or Language.FALLBACK, word, result)
    end
    return result
end

return Language
