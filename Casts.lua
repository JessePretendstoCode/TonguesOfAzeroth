--[[-------------------------------------------------------------------------
    Glyphic - Casts.lua
    Speaks a line of your own when one of your spells goes off, in whatever
    tongue you're currently speaking:  Corvin roars "Nuk'luk!"

    Four things shape this file, and all four are worth reading before changing
    it:

      * Phrases are keyed by spell NAME, never by spell id. Classic gives every
        rank of a spell its own id -- Immolate alone has nine -- so an id-keyed
        library would need a separate table per flavor and would still miss
        whichever rank the player actually has. Names are stable across ranks
        and across flavors. The cost is that the shipped library only matches an
        English client; phrases you write yourself are captured from your own
        client, so those work on any locale.

      * Delivery is EMOTE, and only EMOTE. SAY, YELL and numbered channels have
        required a hardware event since 8.2.5: they must come from a keypress,
        which a cast handler is not, so the client refuses them on every flavor
        we ship for -- this is not a Midnight rule. Emote carried no such
        requirement, and that is the whole reason automatic RP is possible.
        WoW: Forever 1.60.1 extended the rule to EMOTE outside instances, and
        drops the line without an error. There is no probe for it, so a sent
        line is watched for its own CHAT_MSG_EMOTE and shown to you alone when
        it never comes back -- see "Watching a line come back".

      * Midnight (and Forever) additionally refuse *all* addon chat during raid
        encounters, Mythic+ and rated PvP -- see Compat.InChatLockdown. Nothing
        gets around that, so there the line is printed for your eyes only.

      * The client renders an emote as "Name " + your text, with that space
        baked into CHAT_EMOTE_GET. So no template can produce "Corvin's
        Felhunter snarls" -- it would come out "Corvin 's Felhunter snarls".
        Pet lines are phrased around the space instead ("watches Felhunter
        lunge for the throat").
---------------------------------------------------------------------------]]

local ADDON, ns = ...
local L = ns.L
local Compat = ns.Compat

local Casts = {}
ns.Casts = Casts

-- Weights run 0..20, shown as 0..100% in steps of five. The scale is only ever
-- read against itself -- a weight says "more often than that one" and nothing
-- else -- so the number of steps is purely how fine a hand the panel gives you,
-- and twenty-point jumps turned out to be too coarse to tune a list with.
--
-- 0 is meaningful: it retires a line you don't like without deleting it, which
-- matters for library phrases you can't delete.
--
-- Saved weights from the old 0..5 scale are multiplied up on load; see the
-- weightScaleV2 step in Core's migration.
local DEFAULT_WEIGHT = 12
Casts.MAX_WEIGHT = 20
-- Published alongside the maximum so callers can say "the default" instead of
-- repeating the number, which is how a rescale leaves a trail of stale 3s.
Casts.DEFAULT_WEIGHT = DEFAULT_WEIGHT

local function castDB()
    return GlyphicDB and GlyphicDB.casts
end

--=========================================================================--
--  Spell keys
--=========================================================================--
-- The lookup key for a spell: its name, folded to lower case. Ranks ("Immolate
-- (Rank 4)") never reach us -- UNIT_SPELLCAST_SUCCEEDED hands over an id and
-- the name we resolve from it carries no rank suffix -- but trailing rank text
-- is stripped anyway so a key typed by hand or captured on an old client still
-- matches. A library spell is keyed in English on every client, so a French
-- "Trait de l'ombre" finds Shadow Bolt's lines and shares its edits.
function Casts.Key(name)
    if type(name) ~= "string" then return nil end
    name = name:gsub("%s*%b()%s*$", "")
    name = name:gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then return nil end
    local key = name:lower()
    local lib = ns.CastLibrary
    return lib and lib.Canonical and lib.Canonical(key) or key
end

-- Phrases saved under a spell's localized name before library spells were
-- keyed in English move to the English key, unless it already holds some.
local KEYED = { "spells", "weights", "hidden", "edits", "muted" }
function Casts.AdoptLocalKeys(map)
    local c = castDB()
    if not c then return end
    for _, field in ipairs(KEYED) do
        local t = c[field]
        if type(t) == "table" then
            for localKey, key in pairs(map) do
                if t[localKey] ~= nil and t[key] == nil then
                    t[key], t[localKey] = t[localKey], nil
                end
            end
        end
    end
end

-- Display name for a key. Prefers the exact spell name we last saw from the
-- client, so the UI shows "Chaos Bolt" rather than "chaos bolt".
local seenNames = {}
function Casts.DisplayName(key)
    if not key then return "" end
    if seenNames[key] then return seenNames[key] end
    local lib = ns.CastLibrary and ns.CastLibrary.DisplayName
    if lib then
        local name = lib(key)
        if name then return name end
    end
    -- An emote is shown the way it is typed.
    if Casts.IsEmoteKey(key) then return key end
    -- Last resort: title-case the key so it at least reads like a spell.
    return (key:gsub("(%a)([%w']*)", function(a, b) return a:upper() .. b end))
end

function Casts.NoteSpellName(name)
    local key = Casts.Key(name)
    if key then seenNames[key] = name end
    return key
end

--=========================================================================--
--  Emote keys
--=========================================================================--
-- Emotes share everything above with spells -- weights, rewording, removal,
-- pinned voices -- by living in the same tables under a key of their own: the
-- slash command, "/hello". No spell name starts with a slash, so the two can
-- never collide, and the key reads as itself in the panel.
--
-- The key comes from the emote's TOKEN ("HELLO"), which is what the game
-- passes when an emote is performed, so /hi, /hello and the emote menu all land
-- on one list. A slash typed in the panel is mapped back through the client's
-- own emote commands, which also makes localized commands work.
function Casts.IsEmoteKey(key)
    return type(key) == "string" and key:sub(1, 1) == "/"
end

function Casts.EmoteKeyForToken(token)
    if type(token) ~= "string" or token == "" then return nil end
    return "/" .. token:lower()
end

-- English spellings the fallback understands when the client's tables are not
-- there to ask -- the offline tests, and any flavor that renames the globals.
local EMOTE_ALIASES = {
    hi = "hello", ty = "thank", thanks = "thank", thankyou = "thank",
    goodbye = "bye", farewell = "bye", lol = "laugh", sorry = "apologize",
    congrats = "congratulate", greetings = "greet", followme = "follow",
}

local slashToToken
local function emoteCommands()
    if slashToToken then return slashToToken end
    slashToToken = {}
    -- Blizzard's numbering has gaps, so this runs to a fixed ceiling instead of
    -- stopping at the first missing index.
    for i = 1, 1000 do
        local token = _G["EMOTE" .. i .. "_TOKEN"]
        if type(token) == "string" then
            for j = 1, 9 do
                local cmd = _G["EMOTE" .. i .. "_CMD" .. j]
                if type(cmd) == "string" then slashToToken[cmd:lower()] = token end
            end
        end
    end
    return slashToToken
end

-- "/hi" -> "/hello". Nil for anything that doesn't start with a slash.
function Casts.EmoteKey(text)
    if type(text) ~= "string" then return nil end
    local slash = text:match("^%s*(/%S+)")
    if not slash then return nil end
    slash = slash:lower()
    local token = emoteCommands()[slash]
    if token then return Casts.EmoteKeyForToken(token) end
    local word = slash:sub(2)
    return "/" .. (EMOTE_ALIASES[word] or word)
end

--=========================================================================--
--  Phrase storage
--=========================================================================--
-- A phrase's identity is its text. That keeps the three places a phrase can
-- come from -- your own list, an opted-in library pack, and a weight override
-- -- addressable by the same value, with no ids to keep in sync when a pack
-- gains or loses lines between versions.

local function userList(key, create)
    local c = castDB()
    if not (c and key) then return nil end
    if not c.spells[key] and create then c.spells[key] = {} end
    return c.spells[key]
end

-- The weight you set by hand, or nil if you never touched this line. Kept
-- separate from GetWeight so the panel can tell "left at the default" from
-- "deliberately set to the same number as the default", which is the difference
-- between a line the player has an opinion about and one they have not seen.
function Casts.GetExplicitWeight(key, text)
    local c = castDB()
    local byKey = c and c.weights and c.weights[key]
    local w = byKey and byKey[text]
    if type(w) == "number" then return w end
    return nil
end

function Casts.GetWeight(key, text)
    return Casts.GetExplicitWeight(key, text) or DEFAULT_WEIGHT
end

function Casts.SetWeight(key, text, weight)
    local c = castDB()
    if not (c and key and text) then return end
    weight = math.max(0, math.min(Casts.MAX_WEIGHT, math.floor(tonumber(weight) or DEFAULT_WEIGHT)))
    if type(c.weights) ~= "table" then c.weights = {} end
    -- Stored even when it equals the default: see GetExplicitWeight for why the
    -- difference between "set to 3" and "never set" has to survive a reload.
    c.weights[key] = c.weights[key] or {}
    c.weights[key][text] = weight
end

function Casts.ClearWeight(key, text)
    local c = castDB()
    if not (c and key and text) then return end
    if c.weights and c.weights[key] then c.weights[key][text] = nil end
end

function Casts.IsUserPhrase(key, text)
    local list = userList(key)
    if not list then return false end
    for _, t in ipairs(list) do
        if t == text then return true end
    end
    return false
end

function Casts.AddPhrase(key, text)
    if not key or type(text) ~= "string" then return false, L["no phrase"] end
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then return false, L["no phrase"] end
    if Casts.IsUserPhrase(key, text) then return false, L["already there"] end
    local list = userList(key, true)
    if not list then return false, L["not loaded"] end
    list[#list + 1] = text
    return true
end

--=========================================================================--
--  Removing a phrase
--=========================================================================--
-- Anything in the list can be taken out of it, including a pack's lines. Those
-- used to only be retirable to weight 0, on the reasoning that the pack owned
-- them -- but the list is the list, and a line sitting there at "off" is still
-- a line you have to read past every time you come back to the spell.
--
-- What "out" means differs by where the line came from, and has to. One you
-- wrote is deleted: the text is the only copy and nothing else will produce it
-- again. A pack's line is noted as unwanted instead, because the pack will
-- happily offer it again on the next load and because, unlike yours, it cannot
-- be typed back from memory if the removal was a misclick. Hence Restore.

local function hiddenMap(key, create)
    local c = castDB()
    if not (c and key) then return nil end
    if type(c.hidden) ~= "table" then
        if not create then return nil end
        c.hidden = {}
    end
    if not c.hidden[key] and create then c.hidden[key] = {} end
    return c.hidden[key]
end

function Casts.IsPhraseHidden(key, text)
    local m = hiddenMap(key)
    return (m and m[text]) == true
end

-- How many of this spell's pack lines have been removed, so the panel can offer
-- them back without claiming there is something to restore when there isn't.
function Casts.HiddenCount(key)
    local m = hiddenMap(key)
    if not m then return 0 end
    local n = 0
    for _, v in pairs(m) do
        if v then n = n + 1 end
    end
    return n
end

-- Everything removed for this spell comes back at once. One at a time would
-- need the removed lines listed somewhere to be chosen from, and a panel that
-- shows you what you threw away is a worse panel than one that doesn't.
function Casts.RestoreHidden(key)
    local c = castDB()
    if not (c and key and c.hidden) then return 0 end
    local n = Casts.HiddenCount(key)
    c.hidden[key] = nil
    if not next(c.hidden) then c.hidden = {} end
    return n
end

-- Returns ok, kind -- where kind is "deleted" for one of yours and "hidden"
-- for a pack's, which is the difference the panel reports back.
function Casts.RemovePhrase(key, text)
    if not key or type(text) ~= "string" then return false end

    local list = userList(key)
    if list then
        for i, t in ipairs(list) do
            if t == text then
                table.remove(list, i)
                if #list == 0 then castDB().spells[key] = nil end
                -- Gone for good, so the settings hung off it go too. Left
                -- behind they would silently reattach to a phrase typed with
                -- the same words months later, which is how a brand new line
                -- arrives already at 0% with somebody else's voice pinned.
                Casts.ClearWeight(key, t)
                Casts.SetPhraseSpoken(key, t, nil)
                return true, "deleted"
            end
        end
    end

    -- A pack line, if it really is one. Checked rather than assumed: otherwise
    -- removing a phrase that isn't there writes a note refusing a line nobody
    -- offers, and those would pile up in the saved file forever -- one per
    -- typo, each of them silently suppressing that text if some pack ever did
    -- come to ship it.
    local lib = ns.CastLibrary
    local known = false
    if lib and lib.GetPhrases then
        for _, entry in ipairs(lib.GetPhrases(key)) do
            if entry.text == text then known = true break end
        end
    end
    if not known then return false end

    -- Its weight, rewording and pinned voice all stay: they are addressed by
    -- this same text, and Restore is meant to give back the line you had rather
    -- than a fresh one.
    local m = hiddenMap(key, true)
    if not m then return false end
    if m[text] then return false end
    m[text] = true
    return true, "hidden"
end

--=========================================================================--
--  Rewording a phrase
--=========================================================================--
-- A library line keeps the text the pack shipped as its identity even after you
-- reword it, and the new wording is stored against that. Keying the edit on what
-- you typed instead would orphan it the moment you edited it again, and would
-- lose the weight you had set on the same line -- both are addressed by the
-- original text, so both have to stay addressed by the same value.

local function editMap(key, create)
    local c = castDB()
    if not (c and key) then return nil end
    if type(c.edits) ~= "table" then
        if not create then return nil end
        c.edits = {}
    end
    if not c.edits[key] and create then c.edits[key] = {} end
    return c.edits[key]
end

function Casts.GetEditedText(key, origText)
    local m = editMap(key)
    local t = m and m[origText]
    if type(t) == "string" and t ~= "" then return t end
    return nil
end

function Casts.IsEdited(key, origText)
    return Casts.GetEditedText(key, origText) ~= nil
end

-- Put a library line back to the wording its pack ships.
function Casts.ClearPhraseText(key, origText)
    local m = editMap(key)
    if not (m and m[origText]) then return false end
    m[origText] = nil
    if not next(m) then castDB().edits[key] = nil end
    return true
end

-- Reword any phrase, yours or a pack's. One you wrote is renamed where it sits,
-- so the list doesn't reshuffle under you mid-edit, and its weight moves with it.
-- Returns ok, err.
function Casts.SetPhraseText(key, origText, newText)
    if not key or type(origText) ~= "string" then return false, L["no phrase"] end
    if type(newText) ~= "string" then return false, L["no phrase"] end
    newText = newText:gsub("^%s+", ""):gsub("%s+$", "")
    if newText == "" then return false, L["no phrase"] end

    local isUser = Casts.IsUserPhrase(key, origText)

    -- Typing a pack line back to exactly what it shipped as is a revert, not an
    -- edit: leaving it stored would keep offering a Revert button that does
    -- nothing visible.
    if newText == origText then
        if not isUser then Casts.ClearPhraseText(key, origText) end
        return true
    end

    if isUser then
        if Casts.IsUserPhrase(key, newText) then return false, L["already there"] end
        local list = userList(key)
        for i, t in ipairs(list) do
            if t == origText then
                list[i] = newText
                local w = Casts.GetExplicitWeight(key, origText)
                if w then
                    Casts.ClearWeight(key, origText)
                    Casts.SetWeight(key, newText, w)
                end
                return true
            end
        end
        return false, L["not found"]
    end

    if Casts.IsUserPhrase(key, newText) then return false, L["already there"] end
    local m = editMap(key, true)
    if not m then return false, L["not loaded"] end
    m[origText] = newText
    return true
end

--=========================================================================--
--  Choosing what a line sounds like
--=========================================================================--
-- Nothing can be rendered in game: the client indexes addon sound at login and
-- a player has no speech synthesiser to hand, so there is no way to make a
-- recording of whatever somebody happened to type. What there is instead is
-- the client's own audio -- tens of thousands of lines already on disk, read by
-- the people who were paid to read them -- addressed by FileDataID.
--
-- So a phrase does not speak its own words. It points at a recording, and the
-- two are allowed to disagree: pinning Sylvanas' "Let them burn!" to carry
-- `roars "Burn it all!"` is a fair trade for a line that would otherwise be
-- silent, and insisting the two match would mean nothing could ever be spoken.
--
-- Keyed by `orig`, like weights and edits, so the choice survives a reword.
local function phraseMap(field, key, create)
    local c = castDB()
    if not (c and key) then return nil end
    if type(c[field]) ~= "table" then
        if not create then return nil end
        c[field] = {}
    end
    if not c[field][key] and create then c[field][key] = {} end
    return c[field][key]
end

local function readSetting(field, key, origText)
    local m = phraseMap(field, key)
    local v = m and m[origText]
    if type(v) == "string" and v ~= "" then return v end
    return nil
end

-- Shared by both setters: nil clears, anything else is checked before it is
-- stored. A value that refers to something absent would sit in the saved file
-- looking chosen and quietly do nothing, which is worse than a refusal.
local function writeSetting(field, key, origText, value, valid, complaint)
    if not key or type(origText) ~= "string" then return false, L["no phrase"] end
    if value == nil or value == "" then
        local m = phraseMap(field, key)
        if m then
            m[origText] = nil
            if not next(m) then castDB()[field][key] = nil end
        end
        return true
    end
    if not valid(value) then return false, complaint end
    local m = phraseMap(field, key, true)
    if not m then return false, L["not loaded"] end
    m[origText] = value
    return true
end

-- A pinned line names a recording the client already carries, as
-- "game:<fileDataId>". Checked against the generated index rather than by
-- trying to play it: this asks whether the line is a real thing to pin, not
-- whether this particular install can sound it today.
local function hasClip(spoken)
    if type(spoken) ~= "string" or spoken == "" then return false end
    local id = spoken:match("^game:(%d+)$")
    if not id then return false end
    local gv = ns.GameVoices
    return (gv and gv.ById and gv.ById[tonumber(id)]) and true or false
end

Casts.HasClip = hasClip

-- The recording pinned to this phrase, or nil for a phrase that says its piece
-- in silence -- which is every phrase until somebody pins one.
function Casts.GetPhraseSpoken(key, origText)
    return readSetting("spoken", key, origText)
end

-- Pass nil to go back to silence. Returns ok, err.
function Casts.SetPhraseSpoken(key, origText, spoken)
    return writeSetting("spoken", key, origText, spoken,
        hasClip, "that is not a line the game ships")
end

-- Whether this key's phrases are recordings only, with no text. True for every
-- spell on WoW: Forever, where an addon cannot post an emote from a cast (see
-- the file header); an emote phrase still has the player's key press behind it
-- and stays a written line there.
function Casts.IsVoiceOnly(key)
    if not Compat.IsForever() then return false end
    return not (key and Casts.IsEmoteKey and Casts.IsEmoteKey(key))
end

function Casts.IsMuted(key)
    local c = castDB()
    return (c and key and c.muted[key]) and true or false
end

function Casts.SetMuted(key, muted)
    local c = castDB()
    if not (c and key) then return end
    c.muted[key] = muted and true or nil
end

--=========================================================================--
--  Library packs
--=========================================================================--
-- On unless something says otherwise, which is the opposite of how this read
-- before. Packs stopped being a thing players curate -- they are where a line
-- was written, which PHRASES.md is grouped by and which each row names as its
-- source -- so there is nothing left to opt into and no panel to opt in from.
--
-- Absence meaning "on" is what lets that happen without a migration: an
-- existing save holds ticks for the one or two packs its owner opted into and
-- nothing at all for the rest, and nothing at all is now the answer we want.
--
-- All of them on does not bury a priest in warlock spells. The spell list is
-- already crossed with the player's spellbook, so a pack can only contribute
-- spells its owner can actually cast. Choosing packs by class was applying
-- that same filter a second time and worse -- by what you are rather than by
-- what you know -- which is how a druid's travel-form lines ended up behind a
-- tickbox labelled with somebody else's class.
function Casts.IsPackEnabled(packId)
    local c = castDB()
    if not c then return false end
    return c.packs[packId] ~= false
end

-- Stores the refusal rather than erasing the tick, because erasing it now reads
-- as consent.
function Casts.SetPackEnabled(packId, enabled)
    local c = castDB()
    if not c then return end
    c.packs[packId] = enabled and true or false
end

--=========================================================================--
--  Assembling a spell's phrases
--=========================================================================--
-- Every phrase available for a spell, your own first and then each opted-in
-- pack, de-duplicated by text so a line you happened to write yourself doesn't
-- also arrive from a pack and get double the share of the roll.
--
-- Every line starts on the same footing. The library used to be filtered by a
-- character sheet, which meant most of what was written never reached any one
-- player; now a spell carries two or three lines that all suit anyone, and the
-- only thing that moves a line up or down is the weight the player sets.

function Casts.GetPhrases(key)
    local out, seen = {}, {}
    if not key then return out end

    local list = userList(key)
    if list then
        for _, text in ipairs(list) do
            if not seen[text] then
                seen[text] = true
                out[#out + 1] = {
                    text = text, orig = text, weight = Casts.GetWeight(key, text),
                    step = Casts.GetWeight(key, text), user = true,
                    spoken = Casts.GetPhraseSpoken(key, text),
                }
            end
        end
    end

    local function addLibraryLine(entry, base)
        if seen[entry.text] then return end
        seen[entry.text] = true
        -- Removed. Marked seen first so a second pack shipping the same words
        -- can't quietly put it back.
        if Casts.IsPhraseHidden(key, entry.text) then return end
        -- `orig` is what everything else addresses this line by: its weight, its
        -- edit, and the pack it came from. `text` is only what gets spoken.
        local shown = Casts.GetEditedText(key, entry.text) or entry.text
        if shown ~= entry.text then
            if seen[shown] then return end
            seen[shown] = true
        end
        local override = Casts.GetExplicitWeight(key, entry.text)
        out[#out + 1] = {
            text = shown, orig = entry.text, edited = (shown ~= entry.text),
            weight = override or base, step = override or base,
            pack = entry.pack,
            spoken = Casts.GetPhraseSpoken(key, entry.text),
        }
    end

    local lib = ns.CastLibrary
    if lib and lib.GetPhrases then
        for _, entry in ipairs(lib.GetPhrases(key)) do
            addLibraryLine(entry, DEFAULT_WEIGHT)
        end
    end

    return out
end

-- Keys with at least one phrase behind them, sorted by display name, for the
-- spell list in the options panel.
function Casts.GetKeys()
    local set = {}
    local c = castDB()
    if c then
        for key in pairs(c.spells) do set[key] = true end
        -- A spell whose every line has been removed still belongs in the list.
        -- Dropping it would take Restore off the screen along with it, leaving
        -- the pack's lines gone with no way back short of editing the saved
        -- file -- and the spell would vanish from the list the moment you
        -- removed the last line, which reads as the panel breaking.
        if type(c.hidden) == "table" then
            for key, m in pairs(c.hidden) do
                if type(m) == "table" and next(m) then set[key] = true end
            end
        end
    end
    local lib = ns.CastLibrary
    if lib and lib.EachEnabledKey then
        for key in lib.EachEnabledKey() do set[key] = true end
    end

    local keys = {}
    for key in pairs(set) do keys[#keys + 1] = key end
    table.sort(keys, function(a, b)
        return Casts.DisplayName(a):lower() < Casts.DisplayName(b):lower()
    end)
    return keys
end

--=========================================================================--
--  Rendering
--=========================================================================--
-- A phrase is the body of an emote -- what follows your name -- with two extra
-- conventions:
--
--   * Anything in double quotes is spoken aloud, so it goes through the
--     language and accent exactly as chat would. Everything outside the quotes
--     is narration and is left in plain English, because that is the part
--     onlookers are meant to understand.
--   * %s, %p, %f and %t stand in for the spell, your pet's name, its family
--     and your target.
--
-- So  roars "Nuk'luk!" and hurls fire at %t  becomes
--     Corvin roars "Zaq'roth!" and hurls fire at Hogger
local TOKENS = { s = "spell", p = "pet", f = "family", t = "target" }

Casts.TOKEN_HELP = {
    { token = "%s", desc = L["the spell's name"] },
    { token = "%p", desc = L["your pet's name"] },
    { token = "%f", desc = L["your pet's family (Felhunter, Wolf, ...)"] },
    { token = "%t", desc = L["your target's name"] },
    { token = "\"...\"", desc = L["spoken aloud -- translated into your language"] },
}
for _, row in ipairs(Casts.TOKEN_HELP) do ns.Relocalize(row, { "desc" }) end

-- Fill in the %-tokens. Returns nil when the phrase needs something this cast
-- can't supply (a pet line with no pet out, %t with nothing targeted), so the
-- caller can fall back to a different phrase rather than emote "lunges at ".
local function substitute(template, ctx)
    local missing = false
    local out = template:gsub("%%(%a)", function(letter)
        local field = TOKENS[letter:lower()]
        if not field then return "%" .. letter end
        local value = ctx[field]
        if type(value) ~= "string" or value == "" then
            missing = true
            return ""
        end
        return value
    end)
    if missing then return nil end
    return out
end

-- Render a phrase into a finished emote body. `live` is false for previews, so
-- the accent's spacing state isn't advanced by looking at the options panel.
-- Returns line, langId, spoken -- where `spoken` lists { original, encoded }
-- pairs for the decode broadcast, and is empty when nothing was translated.
-- Ordinary chat wears the tongue as a leading "[Broken Demonic] " tag, but an
-- emote cannot: the client renders it as "Name " + body, so a leading tag lands
-- between the name and the verb and the sentence falls apart --
--
--     Corvin [Broken Demonic (Eredun)] snarls "Aman!" and the fire takes hold.
--
-- So a cast phrase names its tongue in prose, immediately after the speech it
-- applies to, which is where a reader expects it:
--
--     Corvin snarls "Aman!" in Broken Demonic and the fire takes hold.
--
-- Named once, after the FIRST encoded span: every span in a line is the same
-- tongue, so repeating it would only pad a message that already shares its 255
-- characters with a translation. Receivers find it by name rather than by
-- position -- see inlineLangIdFromProse in Core.lua.
function Casts.Render(template, ctx, live)
    local body = substitute(template, ctx or {})
    if not body then return nil end

    local spoken, langId = {}, nil
    local spokenMeta = nil
    local named = false
    -- The line goes out as an emote, so it answers to the Emote channel like
    -- any emote you type: with that unticked it is still said, in plain
    -- English -- no tongue and no accent, which share the one channel list.
    if ns.IsChannelEnabled and not ns.IsChannelEnabled("EMOTE") then
        return ns.FitMessage(body), nil, spoken
    end
    body = body:gsub('"([^"]*)"', function(speech)
        if speech:gsub("%s", "") == "" then return '"' .. speech .. '"' end
        local out, lid, wasEncoded, meta = ns.EncodeSpeech(speech, live)
        langId = lid or langId
        spokenMeta = meta or spokenMeta
        if not wasEncoded then
            -- An accent is plain English and needs no decoding, so it gets no
            -- attribution either.
            return '"' .. out .. '"'
        end
        spoken[#spoken + 1] = { original = speech, encoded = out }
        if named or not lid then return '"' .. out .. '"' end
        named = true
        return '"' .. out .. '" in ' .. (ns.SpokenLanguageName
            and ns.SpokenLanguageName(meta, lid) or ns.LanguageName(lid))
    end)

    if named then
        -- "roars \"Lok'tar!\" in Orcish" has lost the closing punctuation that
        -- used to sit on the quote, so give the sentence its full stop back.
        if not body:find("[%.%?!,;:]%s*$") then body = body .. "." end
    end
    return ns.FitMessage(body), langId, spoken
end

--=========================================================================--
--  Choosing and speaking
--=========================================================================--
local lastSpoken = 0
local lastByKey = {}

local function weightedPick(phrases)
    local total = 0
    for _, p in ipairs(phrases) do
        if p.weight > 0 then total = total + p.weight end
    end
    if total <= 0 then return nil end
    local roll = math.random() * total
    for _, p in ipairs(phrases) do
        if p.weight > 0 then
            roll = roll - p.weight
            if roll <= 0 then return p end
        end
    end
    return nil
end

local function petContext()
    local ctx = {}
    if UnitExists and UnitExists("pet") then
        local name = UnitName("pet")
        if type(name) == "string" and not ns.IsSecret(name) then ctx.pet = name end
        if type(UnitCreatureFamily) == "function" then
            local family = UnitCreatureFamily("pet")
            if type(family) == "string" and not ns.IsSecret(family) then ctx.family = family end
        end
    end
    return ctx
end

local function buildContext(spellName)
    local ctx = petContext()
    ctx.spell = spellName
    -- A hostile unit's name is a secret value on instanced maps, and reading one
    -- is a hard error rather than a nil, so this has to be asked about before
    -- it's used. Phrases with %t simply don't fire there; see substitute().
    if UnitExists and UnitExists("target") then
        local name = UnitName("target")
        if type(name) == "string" and not ns.IsSecret(name) then ctx.target = name end
    end
    return ctx
end

-- Print a line only you can see, formatted the way the emote would have looked.
-- Used when the client refuses addon chat outright (Midnight's lockdown in
-- raids, M+ and rated PvP) and when you've asked Glyphic to stand down in
-- instances: the RP beat still lands for you, it just doesn't reach anyone else.
local function showLocally(body, choice)
    local me = UnitName("player")
    if type(me) ~= "string" then me = "" end
    local format = CHAT_EMOTE_GET or "%s "
    local ok, line = pcall(string.format, format, me)
    if not ok then line = me .. " " end
    ns.PrintToChat(line .. body, "emote")
    -- Voice normally rides on CHAT_MSG_EMOTE, which never arrives for a line
    -- the client refused to send. This is the only path that has to cue it by
    -- hand, and the RP beat is worth keeping even when nobody else can hear it.
    if ns.Voice then ns.Voice.SpeakLocal(body, choice) end
end

local function inInstance()
    if type(IsInInstance) ~= "function" then return false end
    local ok, inside = pcall(IsInInstance)
    return ok and inside == true
end

--=========================================================================--
--  Watching a line come back
--=========================================================================--
-- Forever 1.60.1 refuses an addon's EMOTE outside instances unless a key press
-- is behind it, and a spell's line is sent from UNIT_SPELLCAST_SUCCEEDED, which
-- never has one. The client drops it silently and there is nothing to ask
-- beforehand, so the only evidence is the line coming back: the server echoes
-- every emote you post as CHAT_MSG_EMOTE. A spell line that has not returned
-- in ECHO_TIMEOUT plays its voice line and nothing else: no chat route reaches
-- the people around you from a cast, and an emote printed to your own window
-- is one nobody else saw, so the sound is all that is left of it.
--
-- Two misses in a row from a send with no key press behind it, outside an
-- instance, and the client is taken at its word for the rest of the session:
-- spell lines play their sound at once rather than each waiting out the
-- timeout, and are not sent at all.
-- Two rather than one so a single lag spike on a client that does allow it
-- doesn't silence every cast until /reload. Any of your own emotes counts as
-- the echo -- matching the exact string would mean anything that rewrote it
-- on the way made a delivered line look lost, and printed it a second time.
local ECHO_TIMEOUT = 1.5
local MISSES_TO_LEARN = 2
local echoesSeen = 0
local missesInARow = 0
local needsKeypress = false

local function isMyEmote(sender, guid)
    if type(guid) == "string" and not ns.IsSecret(guid) and guid ~= "" then
        local mine = UnitGUID and UnitGUID("player")
        if type(mine) == "string" and not ns.IsSecret(mine) and mine ~= "" then
            return guid == mine
        end
    end
    return ns.IsSelfName ~= nil and ns.IsSelfName(sender) or false
end

local echoFrame = CreateFrame("Frame")
echoFrame:RegisterEvent("CHAT_MSG_EMOTE")
echoFrame:SetScript("OnEvent", function(_, event, _, sender, _, _, _, _, _, _, _, _, _, guid)
    if event ~= "CHAT_MSG_EMOTE" then return end
    if ns.IsSecret(sender) then return end
    if isMyEmote(sender, guid) then echoesSeen = echoesSeen + 1 end
end)

local function speakOnly(body, choice)
    if ns.Voice then ns.Voice.SpeakLocal(body, choice) end
end

local function wantsKeypress(fromKeypress)
    return not fromKeypress and not inInstance()
end

local function watchEcho(body, choice, fromKeypress)
    if not (C_Timer and type(C_Timer.After) == "function") then return end
    local before = echoesSeen
    C_Timer.After(ECHO_TIMEOUT, function()
        if echoesSeen > before then
            if not fromKeypress then missesInARow = 0 end
            return
        end
        if wantsKeypress(fromKeypress) then
            missesInARow = missesInARow + 1
            if missesInARow >= MISSES_TO_LEARN then needsKeypress = true end
            speakOnly(body, choice)
            return
        end
        -- Lost for some other reason, which nothing here can name -- an emote
        -- phrase had its key press, and inside an instance the rule does not
        -- apply. The line is still worth having, so it is shown to you.
        showLocally(body, choice)
    end)
end

-- Why a line would be kept to yourself rather than sent, or nil when it goes
-- out normally. Also drives /glyphic cast status, so it returns a reason rather
-- than a bare boolean. `fromKeypress` is true for an emote phrase, which is
-- sent from inside the emote you typed and so still has the key press behind it.
function Casts.BlockedReason(fromKeypress)
    if Compat.IsForever() and not fromKeypress then
        return L["on WoW: Forever spell phrases are voice lines only, since no addon can"
            .. " post an emote from a cast there (emote phrases still go out)"]
    end
    if Compat.InChatLockdown() then
        return L["Blizzard blocks addon chat during raid encounters, Mythic+ and rated PvP"]
    end
    if ns.IsInstanceSuppressed() then
        return L["Glyphic is standing down in this instance (\"Disable inside instances\")"]
    end
    if needsKeypress and wantsKeypress(fromKeypress) then
        return L["this client only lets an addon post an emote from a key press outside"
            .. " instances, so spell lines play their voice line without the text"
            .. " (emote lines still go out)"]
    end
    return nil
end

local function deliver(body, choice, fromKeypress)
    if Compat.InChatLockdown() or ns.IsInstanceSuppressed() then
        showLocally(body, choice)
        return false
    end
    if needsKeypress and wantsKeypress(fromKeypress) then
        speakOnly(body, choice)
        return false
    end
    ns.RawSend(body, "EMOTE")
    watchEcho(body, choice, fromKeypress)
    return true
end

-- Roll for, render and speak a phrase for one cast. Returns the line if
-- something was said.
function Casts.Speak(spellName, opts)
    opts = opts or {}
    local c = castDB()
    if not c then return nil end
    local key = Casts.NoteSpellName(spellName)
    if not key then return nil end

    local phrases = Casts.GetPhrases(key)
    if #phrases == 0 then return nil end

    if Casts.IsVoiceOnly(key) then
        -- Nothing is written, so only a line with a recording has anything to
        -- do, and the %tokens that decide whether a text line fits this cast
        -- are beside the point.
        local voiced = {}
        for _, p in ipairs(phrases) do
            if p.weight > 0 and p.spoken then voiced[#voiced + 1] = p end
        end
        local chosen = weightedPick(voiced)
        if not chosen then return nil end
        local now = GetTime and GetTime() or 0
        lastSpoken = now
        lastByKey[key] = now
        if ns.Voice and ns.Voice.PlayChoice then
            ns.Voice.PlayChoice({ line = chosen.spoken })
        end
        return chosen.spoken
    end

    local ctx = buildContext(spellName)
    -- Drop phrases this cast can't fill in before rolling, so a pet line in the
    -- list doesn't eat the roll while your pet is dismissed.
    local usable = {}
    for _, p in ipairs(phrases) do
        if p.weight > 0 and substitute(p.text, ctx) then usable[#usable + 1] = p end
    end
    if #usable == 0 then return nil end

    local chosen = weightedPick(usable)
    if not chosen then return nil end

    local body, langId, spoken = Casts.Render(chosen.text, ctx, true)
    if not body then return nil end

    -- The recording this phrase was pinned to, handed over before the line is
    -- sent. Playback rides on the emote coming back round, and by then which
    -- phrase produced it is no longer knowable: an emote body is just a string.
    local line = Casts.GetPhraseSpoken(key, chosen.orig or chosen.text)
    local choice = line and { line = line } or nil
    if ns.Voice and ns.Voice.NoteChoice then
        ns.Voice.NoteChoice(body, choice)
    end
    -- Hush the game's own recording of the emote, which would otherwise play
    -- on top of the pinned one. It plays when the server echoes the emote,
    -- so muting here, inside the hook, is in time.
    if choice and opts.emoteToken and ns.Voice and ns.Voice.MuteEmote then
        ns.Voice.MuteEmote(opts.emoteToken, choice.line)
    end

    local now = GetTime and GetTime() or 0
    lastSpoken = now
    lastByKey[key] = now

    if deliver(body, choice, opts.fromKeypress) and langId and spoken then
        -- Let grouped Glyphic users in on what the spoken part means, the same way
        -- translated chat does. Nothing to send when only an accent touched it.
        for _, pair in ipairs(spoken) do
            ns.BroadcastSpeech(pair.original, pair.encoded, langId, "EMOTE")
        end
    end
    return body
end

-- The gate in front of Casts.Speak: enabled, not muted, past both throttles,
-- and then the dice. Ordered so a failed roll doesn't start a cooldown -- only
-- a line that actually gets spoken does.
local function shouldSpeak(key)
    local c = castDB()
    if not (c and c.enabled) then return false end
    -- Out of character means the addon says nothing in your name, and a cast
    -- phrase is the addon saying something in your name. Somebody who stepped
    -- out to answer their raid leader did not ask to go on roaring "FOR THE
    -- HORDE" at every Shadow Bolt while they did it.
    if ns.IsInCharacter and not ns.IsInCharacter() then return false end
    if not key or Casts.IsMuted(key) then return false end

    local d = ns.CAST_DEFAULTS
    local now = GetTime and GetTime() or 0
    if lastSpoken > 0 and (now - lastSpoken) < (c.gap or d.gap) then return false end
    local seen = lastByKey[key]
    if seen and (now - seen) < (c.spellGap or d.spellGap) then return false end

    local chance = tonumber(c.chance) or d.chance
    if chance <= 0 then return false end
    if chance < 100 and math.random(100) > chance then return false end
    return true
end

--=========================================================================--
--  Cast events
--=========================================================================--
-- Your own casts and your pet's are explicitly exempt from Midnight's secret
-- values -- Blizzard relaxed UNIT_SPELLCAST for player-controlled units -- so
-- the spell id here is a plain number we can look up. Every other unit's may be
-- secret, which is why the handler refuses anything that isn't player or pet
-- before it touches the id.
local function onCast(unit, spellID)
    if unit ~= "player" and unit ~= "pet" then return end
    if ns.IsSecret(spellID) then return end
    if type(spellID) ~= "number" then return end

    local c = castDB()
    if not (c and c.enabled) then return end
    if unit == "pet" and not c.pets then return end

    local name = Compat.GetSpellInfo(spellID)
    if not name then return end
    local key = Casts.NoteSpellName(name)
    if not shouldSpeak(key) then return end
    Casts.Speak(name)
end

local frame = CreateFrame("Frame")
-- RegisterUnitEvent keeps every other unit's casts out of our handler entirely,
-- which on Midnight means we never even receive a secret spell id. Absent on
-- the oldest clients, where we filter on the unit argument instead.
if frame.RegisterUnitEvent then
    frame:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "pet")
else
    frame:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
end
frame:SetScript("OnEvent", function(_, event, unit, _, spellID)
    if event ~= "UNIT_SPELLCAST_SUCCEEDED" then return end
    onCast(unit, spellID)
end)

--=========================================================================--
--  Emotes
--=========================================================================--
-- /hello, /bow and the rest go through DoEmote, or C_ChatInfo.PerformEmote on
-- clients that moved it, with the emote's token as the first argument. A
-- secure post-hook sees the call without being in its path, so it cannot taint
-- the emote, and both are hooked because one may forward to the other -- the
-- same token twice within one frame is the second hook seeing the same emote.
--
-- The line is sent from inside the hook, never deferred. The hook runs within
-- the key press or click that performed the emote, and Forever 1.60.1 posts an
-- addon's EMOTE outside instances only from inside one -- a line sent from a
-- timer, even a fraction of a second later, is silently dropped there. The
-- game's own "Corvin waves." still lands first: DoEmote has already sent it by
-- the time a post-hook runs, and the server answers in order.
--
-- Its own gate rather than shouldSpeak's: emotes are deliberate and rare, so
-- they roll at their own (much higher) chance and wait on pauses of their
-- own -- the same two a spell has, any line and the same one again -- instead
-- of on a cast cooldown measured in minutes.
local lastEmoteAt = 0
local lastEmoteByKey = {}
local lastEmoteKey
local hookToken, hookAt

function Casts.LastEmote() return lastEmoteKey end

local function shouldSpeakEmote(key)
    local c = castDB()
    if not (c and c.emotes) then return false end
    if ns.IsInCharacter and not ns.IsInCharacter() then return false end
    if not key or Casts.IsMuted(key) then return false end
    -- Before the dice, so an emote with nothing to say neither rolls nor
    -- starts the pause that would silence the next one that does.
    if #Casts.GetPhrases(key) == 0 then return false end

    local now = GetTime and GetTime() or 0
    local d = ns.CAST_DEFAULTS
    local gap = tonumber(c.emoteGap) or d.emoteGap
    local sameGap = tonumber(c.emoteSameGap) or d.emoteSameGap
    if lastEmoteAt > 0 and (now - lastEmoteAt) < gap then return false end
    local last = lastEmoteByKey[key]
    if last and (now - last) < sameGap then return false end

    local chance = tonumber(c.emoteChance) or ns.CAST_DEFAULTS.emoteChance
    if chance <= 0 then return false end
    if chance < 100 and math.random(100) > chance then return false end
    return true
end

local function onEmote(token)
    if ns.IsSecret(token) then return end
    if type(token) ~= "string" or token == "" then return end
    local now = GetTime and GetTime() or 0
    if token == hookToken and now == hookAt then return end
    hookToken, hookAt = token, now

    local key = Casts.EmoteKeyForToken(token)
    lastEmoteKey = key
    if not shouldSpeakEmote(key) then return end
    lastEmoteAt = now
    lastEmoteByKey[key] = now

    Casts.Speak(key, { fromKeypress = true, emoteToken = token })
end

if type(hooksecurefunc) == "function" then
    if type(DoEmote) == "function" then hooksecurefunc("DoEmote", onEmote) end
    if type(C_ChatInfo) == "table" and type(C_ChatInfo.PerformEmote) == "function" then
        hooksecurefunc(C_ChatInfo, "PerformEmote", onEmote)
    end
end

--=========================================================================--
--  Preview (options panel)
--=========================================================================--
-- Shows what a phrase would look like, using your real pet and target when
-- they're there and stand-ins when they aren't, so a phrase can be written and
-- checked while standing in a city with nothing selected.
function Casts.Preview(template, spellName)
    local ctx = buildContext(spellName or "Immolate")
    ctx.spell = ctx.spell or "Immolate"
    ctx.pet = ctx.pet or "Felhunter"
    ctx.family = ctx.family or "Felhunter"
    ctx.target = ctx.target or "Hogger"

    local body = Casts.Render(template, ctx, false)
    if not body then return nil end
    local me = UnitName("player")
    if type(me) ~= "string" then me = "You" end
    local ok, line = pcall(string.format, CHAT_EMOTE_GET or "%s ", me)
    if not ok then line = me .. " " end
    return line .. body
end

--=========================================================================--
--  Resolving the spell under the mouse (keybinding)
--=========================================================================--
-- The binding in Bindings.xml opens a spell's phrase list straight from the
-- action bar or spellbook. Action buttons are found by asking for their action
-- slot (GetPagedID accounts for bar paging; ActionButton_CalculateAction is the
-- older equivalent) and spellbook buttons by the spell id they carry. Addon
-- bars that copy Blizzard's button layout fall out of this for free; ones that
-- don't simply won't resolve, and the binding then just opens the panel.
local function spellFromButton(btn)
    if type(btn) ~= "table" then return nil end

    -- Action slot -> whatever is in it. Macros are followed to the spell they
    -- cast, which is how a /cast macro on your bar still resolves.
    local slot
    if type(btn.GetPagedID) == "function" then
        local ok, id = pcall(btn.GetPagedID, btn)
        if ok then slot = id end
    end
    if not slot and type(btn.action) == "number" then
        slot = btn.action
    end
    if not slot and type(ActionButton_CalculateAction) == "function" then
        local ok, id = pcall(ActionButton_CalculateAction, btn)
        if ok then slot = id end
    end
    if type(slot) == "number" and slot > 0 and type(GetActionInfo) == "function" then
        local ok, actionType, id = pcall(GetActionInfo, slot)
        if ok and actionType == "spell" and type(id) == "number" and id > 0 then
            return id
        end
        if ok and actionType == "macro" and type(GetMacroSpell) == "function" then
            local ok2, spellID = pcall(GetMacroSpell, id)
            if ok2 and type(spellID) == "number" and spellID > 0 then return spellID end
        end
    end

    -- Spellbook and flyout buttons hang the id off the button itself; the
    -- attribute is the secure-template spelling of the same thing.
    for _, field in ipairs({ "spellID", "spellId" }) do
        if type(btn[field]) == "number" and btn[field] > 0 then return btn[field] end
    end
    if type(btn.GetAttribute) == "function" then
        local ok, value = pcall(btn.GetAttribute, btn, "spell")
        if ok then
            local id = tonumber(value)
            if id and id > 0 then return id end
            -- Some templates carry a name rather than an id.
            if type(value) == "string" and value ~= "" then return nil, value end
        end
    end
    return nil
end

-- The spell name under the cursor, or nil. Walks the mouse focus stack and then
-- up each region's parents, because the thing actually under the pointer is
-- usually a texture or the cooldown frame rather than the button.
function Casts.SpellUnderMouse()
    local foci
    if type(GetMouseFoci) == "function" then
        foci = GetMouseFoci()
    elseif type(GetMouseFocus) == "function" then
        foci = { GetMouseFocus() }
    end
    if type(foci) ~= "table" then return nil end

    for _, region in ipairs(foci) do
        local node, depth = region, 0
        while node and depth < 6 do
            local id, name = spellFromButton(node)
            if id then
                local spellName = Compat.GetSpellInfo(id)
                if spellName then return spellName, id end
            elseif name then
                return name, nil
            end
            node = type(node.GetParent) == "function" and node:GetParent() or nil
            depth = depth + 1
        end
    end
    return nil
end

-- Bound in Bindings.xml. Opens the phrase list for whatever is under the
-- cursor, or the panel itself if that's nothing recognizable.
function Casts.OpenUnderMouse()
    local name = Casts.SpellUnderMouse()
    if name then
        Casts.NoteSpellName(name)
        if ns.OpenCastConfig then ns.OpenCastConfig(Casts.Key(name)) end
        return name
    end
    if ns.OpenCastConfig then ns.OpenCastConfig() end
    return nil
end

-- The Key Bindings window reads these three globals: two for the labels it
-- shows, one for the binding body in Bindings.xml to call. New globals of our
-- own, not replacements for Blizzard's, so none of this can taint anything.
_G.BINDING_HEADER_TONGUESOFAZEROTH = "Glyphic"
ns.AfterLocale(function()
    _G.BINDING_NAME_TONGUESOFAZEROTH_CASTPHRASES = L["Audible phrases for the spell under the cursor"]
end)

function _G.TonguesOfAzeroth_OpenCastPhrases()
    Casts.OpenUnderMouse()
end
