--[[-------------------------------------------------------------------------
    Glyphic - UI.lua
    In-game configuration. Every page lives in Glyphic's own window (TRP's
    shape: pages down the left, one on show); the game's Settings tree gets a
    single launcher page with an "Open Glyphic" button.

    Each page answers one question, which is what decides where a setting goes:

      * Glyphic (home) -- what do I sound like right now? In character,
        Speaking, Native dialect and Accent as rows, then a sentence saying
        what those add up to and a preview that runs the real outgoing path.
      * Languages -- how is each tongue set up? The per-language list: what you
        understand, how fluently, and what color it reads in.
      * Accents, Audible Phrases, Language Trainer, Create Language, Challenges --
        self-contained jobs.
      * Settings -- the things a player sets once: General (minimap, bar),
        Chat Channels (where you speak in character, names and colors),
        Immersion, Advanced (the fluency word in the tag, instances, how
        decoded speech arrives) and Profiles.

    Advanced holds what a new player can leave alone, never what they came
    for: the native dialect was kept on the home page on purpose, and made
    clear there rather than hidden. A setting that answers none of these
    questions, or two, means the grouping needs revisiting rather than an
    append to whichever page is nearest.

    Rows are icon, label, control at the right edge (Compat.OptionRow /
    CheckRow); explanations go behind the info icon, not printed under the
    control. All widgets come from ns.Compat, with no reliance on
    UIDropDownMenu or templates that retail has removed.
---------------------------------------------------------------------------]]

local ADDON, ns = ...
local Language = ns.Language
local Compat = ns.Compat
local Accent = ns.Accent
local L = ns.L

local SAMPLE
ns.AfterLocale(function() SAMPLE = L["The old gods whisper madness into your mind."] end)

local CHANNEL_LABELS = {
    SAY           = L["Say"],
    YELL          = L["Yell"],
    EMOTE         = L["Emote (/e and *actions*)"],
    WHISPER       = L["Whisper"],
    PARTY         = L["Party"],
    RAID          = L["Raid"],
    RAID_WARNING  = L["Raid Warning"],
    INSTANCE_CHAT = L["Instance"],
    GUILD         = L["Guild"],
    OFFICER       = L["Officer"],
    CHANNEL       = L["General & Trade Channels"],
}
ns.Relocalize(CHANNEL_LABELS)

local DECODE_STYLES = {
    { id = "inline",  name = L["In-line (rewrite the chat line, like WoW)"] },
    { id = "emote",   name = L["Emote (separate yellow * line)"] },
    { id = "whisper", name = L["Whisper (separate purple line)"] },
}
for _, row in ipairs(DECODE_STYLES) do ns.Relocalize(row, { "name" }) end

local mainPanel, learnedPanel, accentPanel, customPanel
local chatPanel
local langDropdown, motherDropdown, enableCheck, previewInput, previewOutput
local voiceText, voiceHint
local minimapCheck, fluencyCheck, autoDisableCheck
local immersionCheck, immersionNPCCheck, immersionQuestCheck, immersionChannelCheck
-- Lua 5.1 allows a chunk 200 locals and this file sits on the ceiling, so
-- everything the challenge work needs -- two checkboxes, a note, the panel
-- and its widgets, and the two greying helpers -- shares one table instead of
-- taking a name each.
local CH = {}
-- The same arrangement for the window's pages: the home page's status rows,
-- the second voice readout, and the three settings pages that have no
-- business taking a local each.
local V = { voices = {}, PARCHMENT = { background = "parchment" } }
local namesCheck, nameColorCheck
local widgetCheck, widgetLockCheck
local accentDropdown, accentSlider, accentValueText
local accentTailSlider, accentTailValueText
local accentPreviewInput, accentPreviewOutput, accentEmotesCheck
local accentContent
local customEditDropdown, customNameInput, customApostSlider, customApostText
local customOnsetInput, customNucleiInput, customCodaInput
local customPreviewInput, customPreviewOutput, customStatus, customEditingId
local customShareInput
local castPanel, castContent
local castEnableCheck, castPetCheck, castChanceSlider, castGapSlider, castSpellGapSlider
local castSpellDropdown, castMuteCheck, castNewInput, castNewLabel
local castWeightHeader
local castPreviewText, castStatus, castAddRow, castEmptyNote, castHiddenNote
local castFilterSpellbookCheck
local castHearChecks = {}
local castRows = {}
local castSelectedKey
-- The reword in progress, or nil. Four things, and all four have to live here
-- rather than on the row: rows are pooled and redrawn constantly -- every
-- keystroke in the new-phrase field below redraws the whole list -- so anything
-- kept on the frame is lost the moment the list reflows.
--
--   orig   the text that ADDRESSES the phrase (a library line's shipped
--          wording), which is what its weight and its edit hang off
--   from    what it read as when the editor opened, so an untouched edit can
--          close without writing anything
--   typed   what is in the box now, which is the whole point: the box is
--          reseeded from this on every redraw, so a redraw cannot eat the edit
--   focus   set once when the editor opens. Grabbing focus on every redraw
--          would yank the cursor out of the new-phrase field the moment
--          somebody typed in it with a row still open.
local castEdit
local castSpellEventsRegistered
local channelChecks = {}
local learnedRows = {}
local learnedBars = {}
local learnedOrder = {}
local learnedSwatches = {}
local learnedStars = {}
-- `learnedChild` holds the language rows. It used to be the child of a scroll
-- region of its own; the whole panel scrolls now, so it is a plain frame that
-- grows with the number of rows and pushes the footer down. `learnedContent`
-- is the panel's scrolling content frame -- everything on the panel hangs off
-- it, not off the panel.
local learnedChild, learnedContent, learnedRowH = nil, nil, 38
-- Assigned by BuildLearnedPanel; lets rows be made after the panel exists.
local makeLearnedRow
local learnedRevision
local decodeStyleDropdown
local outputDropdown
local colorTagCheck, colorSpeechCheck, colorRealCheck
local panelsBuilt = false
local minimapButton

local function db()
    if GlyphicDB == nil and OldGodTonguesDB ~= nil then
        GlyphicDB = OldGodTonguesDB
    end
    GlyphicDB = GlyphicDB or {}
    if GlyphicDB.inCharacter == nil then
        GlyphicDB.inCharacter = GlyphicDB.enabled and true or false
    end
    if GlyphicDB.strength == nil then
        GlyphicDB.strength = GlyphicDB.corruption or 100
    end
    if GlyphicDB.language == nil or not Language.IsValid(GlyphicDB.language) then
        GlyphicDB.language = Language.DEFAULT
    end
    if not GlyphicDB.channels then GlyphicDB.channels = {} end
    if not GlyphicDB.learned then GlyphicDB.learned = {} end
    if GlyphicDB.decodeStyle == nil then GlyphicDB.decodeStyle = "inline" end
    if not GlyphicDB.minimap then GlyphicDB.minimap = {} end
    if GlyphicDB.minimap.hide == nil then GlyphicDB.minimap.hide = false end
    if GlyphicDB.minimap.angle == nil then GlyphicDB.minimap.angle = 200 end
    if not GlyphicDB.widget then GlyphicDB.widget = {} end
    -- On by default: it is the only always-visible readout of what you're
    -- speaking and whether you're in character, and it carries the in/out of
    -- character button. Off by default made the addon's main signal opt-in.
    --
    -- The default changed after profiles already existed, and every one of them
    -- has an explicit `false` written by the old default -- indistinguishable
    -- from someone who switched the bar off deliberately. So the new default is
    -- applied once, tracked by its own key, rather than re-asserted every login:
    -- turn the bar off after this and it stays off.
    if GlyphicDB.widget.enabled == nil then GlyphicDB.widget.enabled = true end
    if not GlyphicDB.widget.defaultedOn then
        GlyphicDB.widget.defaultedOn = true
        GlyphicDB.widget.enabled = true
    end
    if GlyphicDB.widget.locked == nil then GlyphicDB.widget.locked = false end
    if GlyphicDB.widget.point == nil then GlyphicDB.widget.point = "CENTER" end
    if GlyphicDB.widget.x == nil then GlyphicDB.widget.x = 0 end
    if GlyphicDB.widget.y == nil then GlyphicDB.widget.y = -140 end
    if GlyphicDB.outputFrame == nil then GlyphicDB.outputFrame = 0 end
    GlyphicDB.tagLanguage = true
    if GlyphicDB.tagFluency == nil then GlyphicDB.tagFluency = true end
    if not GlyphicDB.accent then GlyphicDB.accent = {} end
    if GlyphicDB.accent.strength == nil then GlyphicDB.accent.strength = 100 end
    if GlyphicDB.accent.emotes == nil then GlyphicDB.accent.emotes = false end
    if GlyphicDB.autoDisableInInstances == nil then GlyphicDB.autoDisableInInstances = true end
    -- Mirrors Core's defaults. Both only mean anything while the three
    -- immersion switches above them are on, but a checkbox has to show
    -- something the first time the panel opens, and nil would draw the
    -- tracker as off when it is on.
    if GlyphicDB.immersionTracker == nil then GlyphicDB.immersionTracker = true end
    if GlyphicDB.immersionGossipOptions == nil then
        GlyphicDB.immersionGossipOptions = false
    end
    -- Mirrors Core's migration: a profile that never picked an accent has none,
    -- rather than silently arriving with Dwarven selected.
    if GlyphicDB.accent.id == nil then
        GlyphicDB.accent.id = (Accent and Accent.NONE) or "none"
    elseif not (Accent and Accent.IsValid(GlyphicDB.accent.id)) then
        GlyphicDB.accent.id = (Accent and Accent.DEFAULT) or "dwarf"
    end
    return GlyphicDB
end

-- Fluency % (0-100) of a language from the trainer store. How well you speak a
-- tongue IS your fluency in it -- there is no second number -- so this is what
-- the rows, the summary and the preview all read.
local function fluencyPct(langId)
    if ns.Trainer and ns.Trainer.GetProgress and langId then
        local ok, _, _, frac = pcall(ns.Trainer.GetProgress, langId)
        if ok and type(frac) == "number" then return math.floor(frac * 100 + 0.5) end
    end
    return db().strength or 100
end

-- A word for a fluency number, with a color to match. Up here beside
-- fluencyPct rather than next to the floating bar that first needed it: the
-- landing panel's voice summary reads it too, and it is defined before either.
local function fluencyAdjective(pct)
    if pct >= 100 then return L["Perfect"], 1, 0.85, 0.2 end
    if pct >= 75 then return L["Fluent"], 0.4, 0.85, 0.4 end
    if pct >= 25 then return L["Partial"], 0.95, 0.8, 0.3 end
    return L["Sparse"], 0.95, 0.5, 0.4
end

local function refreshPreview()
    -- Every preview on every page, not only the one being typed in: they
    -- show the same voice, and one left stale on a page you go back to is
    -- the preview disagreeing with itself.
    for i = 1, #V.voices do
        local v = V.voices[i]
        if v.input and v.output then v.output:SetText(V.previewLine(v.input:GetText())) end
    end
    if not (previewInput and previewOutput) then return end
    previewOutput:SetText(V.previewLine(previewInput:GetText()))
end

function V.previewLine(src)
    local d = db()
    if src == nil or src == "" then src = SAMPLE end

    -- Run the real outgoing path rather than translating by hand, so the
    -- preview shows the composed voice -- tongue first, accent over whatever
    -- English the fluency left behind -- and goes plain the moment you drop
    -- out of character. A preview that only modelled half of it was quietly
    -- lying about the half people came here to hear.
    --
    -- `live` false: a preview must not advance the accent's interjection
    -- spacing or seed the decode cache.
    local out
    if ns.EncodeSpeech then
        local ok, res = pcall(ns.EncodeSpeech, src, false)
        if ok then out = res end
    end
    if type(out) ~= "string" then
        local strength = (ns.GetSpeakingStrength and ns.GetSpeakingStrength())
            or fluencyPct(d.language)
        out = Language.TranslateText(src, strength, d.language)
    end
    -- Painted here the same way the chat filter paints a real line, so the
    -- preview answers "did my name survive that?" without having to go and say
    -- it to someone.
    if ns.Names then out = ns.Names.Highlight(out) end
    return out
end

local function speakingName(id)
    if ns.SpeakingName then return ns.SpeakingName(id) end
    return Language.GetLanguageName(id)
end

-- One sentence naming the voice, then where each half of it is changed. Shared
-- so the Languages panel and anything else that wants the summary agree.
local function RefreshVoice()
    local d = db()
    if voiceText then
        local plain = (ns.SpeaksPlain or Language.IsPlain)(d.language)
            and not (ns.GetMotherTongue and ns.GetMotherTongue()
                and fluencyPct(d.language) < 100)
        local accentOn = Accent and d.accent and d.accent.id ~= Accent.NONE
        local accentName = accentOn and Accent.GetAccentName(d.accent.id) or nil
        local native = Language.IsNoTongue(d.language)
            and ns.GetMotherTongue and ns.GetMotherTongue()

        local voice
        if native then
            voice = Language.GetLanguageName(native) .. "  |cff909090" .. L["(native dialect)"] .. "|r"
            if accentOn then
                voice = voice .. string.format(L[", %s accent"], accentName)
            end
        elseif plain and accentOn then
            voice = string.format(L["Plain speech, %s accent"], accentName)
        elseif plain then
            voice = L["Plain speech"]
        else
            local adj = select(1, fluencyAdjective(fluencyPct(d.language)))
            voice = string.format(L["%s  |cff909090(%s, %d%%)|r"],
                Language.GetLanguageName(d.language), adj, fluencyPct(d.language))
            if accentOn then
                voice = voice .. string.format(L[", %s accent"], accentName)
            end
        end
        if not d.inCharacter then
            voice = "|cff808080" .. voice:gsub("|cff909090", "|cff606060") .. "|r"
        end
        voiceText:SetText(voice)
    end

    if voiceHint then
        -- Only the warning lives here now; the instruction that used to share
        -- the line is behind the information icon on the heading. In character
        -- there is nothing to say, so the line collapses and the preview below
        -- moves up into the space.
        voiceHint:SetText(d.inCharacter and ""
            or L["|cffff8080Out of character -- none of this is applied to your chat right now.|r"])
    end
    for i = 1, #V.voices do
        local v = V.voices[i]
        if v.sentence then v.sentence:SetText(V.voiceSentence()) end
    end
    refreshPreview()
end

-- What Speaking, Native dialect and the accent add up to, said in words.
--
-- Three dropdowns that each change what the others do were the commonest
-- confusion the addon had: a native dialect set alongside a language reads
-- as two languages competing, when it is the one filling in for the other,
-- and with None selected it is the whole voice. The explanation used to live
-- behind an icon. It lives under the dropdowns now, and is rebuilt from the
-- settings every time they move, so it cannot describe a voice you do not
-- have.
function V.voiceSentence()
    local d = db()
    if not d.inCharacter then
        return L["|cffff8080Out of character.|r Your chat goes out exactly as you type it: "
            .. "no language and no accent."]
    end
    local function w(s) return "|cffffffff" .. s .. "|r" end
    local accentOn = Accent and d.accent and d.accent.id ~= Accent.NONE
    local accentName = accentOn and Accent.GetAccentName(d.accent.id) or nil
    local native = ns.GetMotherTongue and ns.GetMotherTongue()
    -- An orc's Orcish fills in as English: it is what the Horde hears anyway.
    if native and ns.SpeaksPlain and ns.SpeaksPlain(native) then native = nil end
    local nativeName = native and Language.GetLanguageName(native)
    -- Only a running challenge drains the native dialect; everywhere else it
    -- covers every word handed to it.
    local nativePct = native and ns.GetMotherStrength and ns.GetMotherStrength() or 100
    if native and nativePct < 100 then
        nativeName = string.format(L["%s (%d%% of it, while your challenge lasts)"],
            nativeName, math.floor(nativePct + 0.5))
    end

    local first, englishLeft
    if Language.IsNoTongue(d.language) then
        if native then
            first = string.format(L["Every word comes out in %s, your native dialect, "
                .. "because you aren't speaking another language over it."], w(nativeName))
            englishLeft = false
        else
            first = L["You speak plain English."]
            englishLeft = true
        end
    elseif (ns.SpeaksPlain or Language.IsPlain)(d.language) then
        local pct = fluencyPct(d.language)
        local name = w(Language.GetLanguageName(d.language))
        if native and pct < 100 then
            first = string.format(L["You speak %s, which is plain English, at %d%% fluency. "
                .. "The words you haven't learned yet come out in %s, your native dialect."],
                name, pct, w(nativeName))
        else
            first = string.format(L["You speak %s, which everyone who can hear you reads as plain English."], name)
        end
        englishLeft = true
    else
        local pct = fluencyPct(d.language)
        local name = w(Language.GetLanguageName(d.language))
        if pct >= 100 then
            first = string.format(L["You speak %s fluently, so every word comes out in it."], name)
            englishLeft = false
        elseif native then
            first = string.format(L["You speak %s at %d%% fluency. The words you haven't "
                .. "learned yet come out in %s, your native dialect, instead of English."],
                name, pct, w(nativeName))
            englishLeft = false
        else
            first = string.format(L["You speak %s at %d%% fluency. The words you haven't "
                .. "learned yet stay in English."], name, pct)
            englishLeft = true
        end
    end

    local second
    if accentOn and englishLeft then
        second = string.format(L["Your %s accent shapes the English."], w(accentName))
    elseif accentOn then
        second = string.format(L["Your %s accent only changes English words, and "
            .. "there are none left for it."], w(accentName))
    end
    return second and (first .. " " .. second) or first
end

local function langItems()
    -- List the languages you can speak. Sub-languages are grouped and indented
    -- under the primary whose word set they share. The dropdown scrolls, so the
    -- full list stays usable.
    local all = Language.GetLanguages()
    local subsOf, primaries = {}, {}
    for i = 1, #all do
        local l = all[i]
        if l.sub and l.parent then
            subsOf[l.parent] = subsOf[l.parent] or {}
            table.insert(subsOf[l.parent], l)
        elseif not l.sub then
            primaries[#primaries + 1] = l
        end
    end

    -- Favorites are only *grouped* here now, not set here -- the stars live on
    -- the language rows on the same panel. So this list has no `toggle` fields
    -- and no onToggle; see Compat.CreateDropdown.
    local function isFav(id)
        return (ns.IsFavorite and ns.IsFavorite(id)) and true or false
    end

    -- The main list, built first so we know whether it ends up with anything in
    -- it. A favorited language is left out of here entirely: it has moved up to
    -- the Favorites section, and listing it twice just invited the question of
    -- why the same tongue appears in two places.
    local rest = {}
    local emittedParent = {}
    for i = 1, #primaries do
        local p = primaries[i]
        local parentShown = not isFav(p.id)
        if parentShown then
            rest[#rest + 1] = { text = p.name, value = p.id }
        end
        -- Claimed either way, so the orphan pass below doesn't re-emit the subs
        -- of a primary we deliberately moved into Favorites.
        emittedParent[p.id] = true
        local subs = subsOf[p.id]
        if subs then
            for j = 1, #subs do
                local s = subs[j]
                if not isFav(s.id) then
                    -- Only indent when the parent row is actually above it.
                    rest[#rest + 1] = { text = (parentShown and "    " or "") .. s.name,
                                        value = s.id }
                end
            end
        end
    end

    -- Orphaned sub-languages: their parent primary is hidden (e.g. a Troll's
    -- Zandali is hidden by the race filter, but the tribal dialects Amani,
    -- Gurubashi and Drakkari should still be speakable). Emit them at the top
    -- level, in LANGUAGE_ORDER, so they don't vanish along with their parent.
    for i = 1, #all do
        local l = all[i]
        if l.sub and l.parent and not emittedParent[l.parent] and not isFav(l.id) then
            rest[#rest + 1] = { text = l.name, value = l.id }
        end
    end

    -- Your curated shortlist on top, in the order you built it, so the handful
    -- you actually speak aren't seventy rows down.
    local items = {}

    -- "None" first, above even the favorites. It is the other half of the
    -- accent's None: together they let you dial your voice down to plain
    -- English without leaving character, so somebody who only wants an accent
    -- has a setting that says so rather than having to park on a tongue they
    -- are 0% fluent in and hope.
    --
    -- Pinned rather than favoritable. A star here would be the only one in a
    -- list the stars were deliberately moved out of, and it would be earning
    -- its keep only to lift None to a position it already holds: being the
    -- first row is exactly what a player favorites something to get.
    items[#items + 1] = { text = speakingName("none"), value = "none" }
    local favs = (ns.GetFavorites and ns.GetFavorites()) or {}
    local favRows = {}
    for i = 1, #favs do
        local id = favs[i]
        -- None is pinned above, so it must not come round again under the
        -- header. Right-clicking any row still favorites it, which has always
        -- meant None could be favorited and listed twice.
        if id ~= "none" then
            favRows[#favRows + 1] = { text = Language.GetLanguageName(id), value = id }
        end
    end
    if #favRows > 0 then
        items[#items + 1] = { text = L["Favorites"], header = true }
        for i = 1, #favRows do items[#items + 1] = favRows[i] end
        -- Skipped when you've favorited everything, so the header can't be left
        -- sitting over an empty list.
        if #rest > 0 then items[#items + 1] = { text = L["All languages"], header = true } end
    end
    for i = 1, #rest do items[#items + 1] = rest[i] end
    return items
end

-- The tongue list for "Native dialect". Deliberately NOT langItems(): that one
-- hides the languages your race already speaks in-game, which is exactly where
-- most characters' native dialect lives. A night elf whose Darnassian was
-- filtered out of the speak list still grew up speaking Darnassian.
local function motherItems()
    local all = Language.GetLanguages()
    -- Just "None". What it means is spelled out in the hint directly below the
    -- dropdown, and saying it twice made the control itself hard to read.
    local items = { { text = L["None"], value = "" } }

    local favs = (ns.GetFavorites and ns.GetFavorites()) or {}
    local shown = {}
    local favRows = {}
    for i = 1, #favs do
        local id = favs[i]
        -- A mother tongue has to be a tongue. "None" is the addon's way of
        -- speaking plain English, so falling back to it means falling back to
        -- nothing, and listing it here would offer a choice that does nothing.
        if id ~= "none" and not Language.IsPlain(id) then
            favRows[#favRows + 1] = { text = Language.GetLanguageName(id), value = id }
            shown[id] = true
        end
    end
    if #favRows > 0 then
        items[#items + 1] = { text = L["Favorites"], header = true }
        for i = 1, #favRows do items[#items + 1] = favRows[i] end
        items[#items + 1] = { text = L["All languages"], header = true }
    end
    for i = 1, #all do
        local l = all[i]
        if not shown[l.id] and not Language.IsPlain(l.id) then
            items[#items + 1] = { text = (l.sub and "    " or "") .. l.name, value = l.id }
        end
    end
    return items
end

local function decodeStyleLabel(styleId)
    if styleId == "inline" then return L["In-line (rewrite the chat line, like WoW)"] end
    if styleId == "whisper" then return L["Whisper (separate purple line)"] end
    return L["Emote (separate yellow * line)"]
end

local function outputWindowLabel(idx)
    if not idx or idx == 0 then return L["Default (current window)"] end
    local name = GetChatWindowInfo and GetChatWindowInfo(idx)
    if name and name ~= "" then return idx .. ": " .. name end
    return string.format(L["Chat window %d"], idx)
end

-- Every named chat window, plus a "default" entry. Rebuilt on panel show so a
-- window the player renamed/created since login appears without a reload.
local function outputItems()
    local items = { { text = outputWindowLabel(0), value = 0 } }
    local n = NUM_CHAT_WINDOWS or 10
    for i = 1, n do
        local name = GetChatWindowInfo and GetChatWindowInfo(i)
        if name and name ~= "" then
            items[#items + 1] = { text = i .. ": " .. name, value = i }
        end
    end
    return items
end

-- The "Lock the floating bar" checkbox only exists when the floating bar is on
-- (default off). When it's hidden, re-anchor the checkboxes below it straight
-- under "Show floating language bar" so we don't leave a dead ~28px gap -- that
-- reclaimed space keeps the whole panel inside the options safe zone.
-- A section title with a divider above it, marking off a group of related
-- controls.
--
-- These panels are long vertical stacks, and an unbroken stack reads as one
-- undifferentiated list: every setting looks equally important and equally
-- related to the one above it. That is how the main panel came to hold seven
-- unrelated checkboxes in a row with nothing to say where one concern ended and
-- the next began.
--
-- A rule beside the label was not enough: at 12% it vanished, and a page of
-- headers that only differ from field labels by a faint line reads as one
-- long flow. The divider now runs across the panel above each section, and
-- every panel uses it -- see Compat.SectionHeader.
local function sectionHeader(parent, text, rightInset)
    return Compat.SectionHeader(parent, text, rightInset)
end

--=========================================================================--
--  Locked controls
--=========================================================================--
-- A challenge takes a handful of settings out of the player's hands for the
-- length of a run. This is how that looks: greyed and unclickable, the same
-- way the name-colour checkbox goes when the setting it depends on is off.
--
-- This is the showing, not the stopping. Everything that writes fluency is
-- refused in Core whether or not a panel is open, and the audit catches a key
-- that moves anyway. What greying buys is that nobody clicks a thing twice
-- wondering why it did nothing.
function CH.setLocked(widget, locked)
    if not widget then return end
    -- rawget, because a dropdown has no label of this name and a frame's
    -- metatable will happily answer for one.
    local label = rawget(widget, "labelText")
    if locked then
        if widget.Disable then widget:Disable() end
        if label then label:SetTextColor(0.5, 0.5, 0.5) end
    else
        if widget.Enable then widget:Enable() end
        if label then label:SetTextColor(1, 1, 1) end
    end
end

function CH.lockedBy(key)
    return (ns.Challenge and ns.Challenge.IsLocked(key)) and true or false
end

-- One line, shown on the main panel and at the top of the Challenges panel,
-- so the two cannot disagree about whether you are in the middle of a run.
function CH.statusText()
    local C = ns.Challenge
    if not C then return "" end
    local record = C.Record()
    if not record then
        local last = C.LastRecord()
        if last and last.completed then
            -- Finishing and giving up both end a run and leave a record, and
            -- a line that described them identically would be the only place
            -- in the addon that could not tell them apart.
            return string.format(L["|cff00ff00Completed|r |cffffd200%s|r on %s at level %s."],
                last.name, tostring(last.difficulty), tostring(last.level or "?"))
        end
        if last then
            return string.format(L["|cff808080Last run: %s on %s, reached level %s.|r"],
                last.name, tostring(last.difficulty), tostring(last.level or "?"))
        end
        return L["|cff808080No challenge running.|r"]
    end
    local line = string.format(record.quests == 1
            and L["|cffffd200%s|r on |cffffff00%s|r -- level %s, %d quest."]
            or L["|cffffd200%s|r on |cffffff00%s|r -- level %s, %d quests."],
        record.name, tostring(record.difficulty), tostring(record.level or "?"), record.quests)
    if record.debug then
        line = line .. "  |cffff8080" .. L["Debug run."] .. "|r"
    end
    if record.broken then
        line = line .. "  |cffff4040" .. (C.BrokenText() or L["Voided."]) .. "|r"
    end
    return line
end

-- The same fact in the width of a nav button. Returns nil when there is
-- nothing going on, because the column has room for a note about a live run
-- and no room for a label announcing the absence of one.
function CH.shortStatus()
    local C = ns.Challenge
    if not C then return nil end
    local record = C.Record()
    if not record then return nil end
    if record.broken then
        return string.format(L["|cffff4040Voided|r |cff808080at %s|r"], tostring(record.difficulty))
    end
    return string.format(L["|cffffd200%s|r |cff808080-- level %s|r"],
        tostring(record.difficulty), tostring(record.level or "?"))
end

-- Sizes a page's scroll child to the bottom of its last element, so it
-- scrolls exactly as far as there is something to see. Falls back to the
-- generous height set at creation while geometry is not ready yet.
function V.sizePage(panel)
    local content = panel and panel._content
    if not (content and content.SetContentHeight and panel._lastChild) then return end
    local top, bot = content:GetTop(), panel._lastChild:GetBottom()
    if top and bot and top > bot then content:SetContentHeight(top - bot + 20) end
end

-- The lock row only means anything while the bar is shown, so it comes and
-- goes. It is the last row on its page, so hiding it shortens the page
-- rather than leaving a hole in the middle of it.
local function layoutMainWidgetLock()
    if not (V.generalPanel and widgetCheck) then return end
    local d = db()
    local barOn = d.widget and d.widget.enabled and true or false
    if widgetLockCheck then widgetLockCheck.row:SetShown(barOn) end
    V.generalPanel._lastChild = (barOn and widgetLockCheck.row) or widgetCheck.row
    -- The update switch follows whichever of those is showing, with the lock
    -- row's indent taken back out.
    local upd = V.updateCheck
    if upd and V.generalContent then
        upd.row:ClearAllPoints()
        if barOn and widgetLockCheck then
            upd.row:SetPoint("TOPLEFT", widgetLockCheck.row, "BOTTOMLEFT", -20, -2)
            upd.row:SetPoint("RIGHT", V.generalContent, "RIGHT", -24, 0)
        else
            Compat.PlaceRow(upd.row, widgetCheck.row, V.generalContent)
        end
        V.generalPanel._lastChild = upd.row
    end
    if V.walkupEraRow then V.generalPanel._lastChild = V.walkupEraRow end
end

function V.RefreshGeneral()
    if not V.generalPanel then return end
    local d = db()
    if minimapCheck then minimapCheck:SetChecked(not d.minimap.hide) end
    if widgetCheck then widgetCheck:SetChecked(d.widget.enabled and true or false) end
    if widgetLockCheck then
        widgetLockCheck:SetChecked(d.widget.locked and true or false)
    end
    if V.updateCheck then V.updateCheck:SetChecked(d.updateNotice ~= false) end
    if V.walkupCheck then
        V.walkupCheck:SetChecked(ns.Walkup and ns.Walkup.IsShown() or false)
    end
    if V.walkupEraDropdown and ns.Walkup then
        local W = ns.Walkup
        local v = W.GetEraSetting()
        local text = W.ERAS[v] or string.format(L["This client: %s"], W.ERAS[W.ClientEra()])
        V.walkupEraDropdown:SetSelected(v, text)
    end
    layoutMainWidgetLock()
    V.sizePage(V.generalPanel)
end
ns.RefreshGeneralPanel = V.RefreshGeneral

local function RefreshMain()
    if not mainPanel then return end
    local d = db()
    enableCheck:SetChecked(d.inCharacter)
    -- Refused in Core either way; this is so nobody clicks it twice.
    CH.setLocked(enableCheck, CH.lockedBy("inCharacter"))

    if langDropdown then
        langDropdown:SetSelected(d.language, speakingName(d.language))
    end
    if motherDropdown then
        local m = d.motherTongue
        motherDropdown:SetSelected(m or "",
            m and Language.GetLanguageName(m) or L["None"])
        -- The fallback tongue decides what an unknown word turns into, so it
        -- is a difficulty setting wearing a preference's clothes. The
        -- dropdown is a Button underneath, so disabling it stops the menu
        -- opening rather than only dimming it.
        local motherLocked = CH.lockedBy("motherTongue")
        CH.setLocked(motherDropdown, motherLocked)
        motherDropdown:SetAlpha(motherLocked and 0.4 or 1)
    end
    if V.accentDropdown and Accent then
        local items = V.accentItems and V.accentItems() or {}
        if V.accentCount ~= #items then
            V.accentCount = #items
            V.accentDropdown:SetItems(items)
        end
        V.accentDropdown:SetSelected(d.accent.id, Accent.GetAccentName(d.accent.id))
        CH.setLocked(V.accentDropdown, CH.lockedBy("accent.id"))
    end

    -- A run in progress is said on the Status heading's own line, and only
    -- while there is one: a permanent "no challenge running" is a label for
    -- the absence of a thing.
    local short = CH.shortStatus and CH.shortStatus()
    if V.challengeText then
        V.challengeText:SetText(short or "")
        V.challengeText:SetShown(short ~= nil)
    end

    RefreshVoice()
    V.sizePage(mainPanel)
end

local function RefreshChat()
    if not chatPanel then return end
    local d = db()
    for ch, check in pairs(channelChecks) do
        check:SetChecked(d.channels[ch] and true or false)
        -- Locked per channel, not as a block: a tier pins each one, and
        -- Mythic deliberately pins EMOTE *off*, so asking about the group
        -- would grey a box whose state the run did not choose.
        CH.setLocked(check, CH.lockedBy("channels." .. ch))
    end
    if namesCheck then namesCheck:SetChecked(d.protectNames ~= false) end
    if nameColorCheck then
        nameColorCheck:SetChecked(d.colorNames ~= false)
        -- Greyed rather than reset when protection is off: turning it back on
        -- should restore the color setting the player last chose, not whatever
        -- it collapsed to while the box above was unticked.
        if d.protectNames ~= false then
            nameColorCheck:Enable()
            nameColorCheck.labelText:SetTextColor(1, 1, 1)
        else
            nameColorCheck:Disable()
            nameColorCheck.labelText:SetTextColor(0.5, 0.5, 0.5)
        end
    end
    if colorTagCheck then colorTagCheck:SetChecked(colorTagCheck._get() and true or false) end
    if colorSpeechCheck then colorSpeechCheck:SetChecked(colorSpeechCheck._get() and true or false) end
    if colorRealCheck then colorRealCheck:SetChecked(colorRealCheck._get() and true or false) end
    V.sizePage(chatPanel)
end

function V.RefreshAdvanced()
    if not V.advancedPanel then return end
    local d = db()
    if V.sendTagCheck then V.sendTagCheck:SetChecked(d.sendTags ~= false) end
    if fluencyCheck then
        fluencyCheck:SetChecked(d.tagFluency ~= false)
        if fluencyCheck.SetEnabled then fluencyCheck:SetEnabled(d.sendTags ~= false) end
    end
    if autoDisableCheck then autoDisableCheck:SetChecked(d.autoDisableInInstances ~= false) end
    if V.gameTongueCheck then V.gameTongueCheck:SetChecked(d.yieldToGameTongues ~= false) end
    if V.hideTagDropdown then
        local mode = V.HIDE_TAG_LABELS[d.hideTags] and d.hideTags or "off"
        V.hideTagDropdown:SetSelected(mode, V.HIDE_TAG_LABELS[mode])
    end
    if decodeStyleDropdown then
        decodeStyleDropdown:SetSelected(d.decodeStyle, decodeStyleLabel(d.decodeStyle))
    end
    if outputDropdown then
        -- Rebuilt every time: the list is the player's actual chat windows, and
        -- those can be renamed, added or closed while the panel is shut.
        outputDropdown:SetItems(outputItems())
        outputDropdown:SetSelected(d.outputFrame or 0, outputWindowLabel(d.outputFrame or 0))
    end
    V.sizePage(V.advancedPanel)
end

function V.RefreshImmersion()
    if not V.immersionPanel then return end
    local d = db()
    if immersionCheck then immersionCheck:SetChecked(d.fullImmersion and true or false) end
    if immersionNPCCheck then immersionNPCCheck:SetChecked(d.immersionNPCs and true or false) end
    if immersionQuestCheck then immersionQuestCheck:SetChecked(d.immersionQuests and true or false) end
    if immersionChannelCheck then immersionChannelCheck:SetChecked(d.immersionChannels and true or false) end
    if CH.trackerCheck then
        CH.trackerCheck:SetChecked(d.immersionTracker and true or false)
    end
    if CH.optionsCheck then
        CH.optionsCheck:SetChecked(d.immersionGossipOptions and true or false)
    end

    -- The six switches a challenge publishes. Nothing here is enforcement --
    -- the audit is -- but a run whose settings you can still click is a run
    -- that looks optional.
    CH.setLocked(immersionCheck,      CH.lockedBy("fullImmersion"))
    CH.setLocked(immersionNPCCheck,   CH.lockedBy("immersionNPCs"))
    CH.setLocked(immersionQuestCheck, CH.lockedBy("immersionQuests"))
    CH.setLocked(immersionChannelCheck, CH.lockedBy("immersionChannels"))
    CH.setLocked(CH.trackerCheck,     CH.lockedBy("immersionTracker"))
    CH.setLocked(CH.optionsCheck,     CH.lockedBy("immersionGossipOptions"))
    if CH.lockNote then
        local reason = ns.Challenge and ns.Challenge.LockReason()
        CH.lockNote:SetText(reason or "")
        CH.lockNote:SetShown(reason ~= nil)
    end
    V.sizePage(V.immersionPanel)
end

-- Make sure there is a row for every primary language, and that learnedOrder
-- lists them all. Cheap on the common path: the registry hands out a revision
-- number, and this does nothing until it moves.
--
-- It moves when a language is created (or deleted) on the Create Language
-- panel. Rows are built once, so without this a tongue you had just made would
-- appear in the Speaking dropdown but nowhere in Your languages -- no fluency
-- bar to drag, no color swatch, no star -- which is not a language you can
-- actually use.
local function syncLearnedRows()
    if not makeLearnedRow then return end
    local rev = Language.GetRevision and Language.GetRevision() or 0
    if rev == learnedRevision then return end
    learnedRevision = rev

    wipe(learnedOrder)
    local langs = Language.GetPrimaryLanguages()
    for i = 1, #langs do
        local entry = langs[i]
        if not learnedRows[entry.id] then makeLearnedRow(entry) end
        learnedOrder[#learnedOrder + 1] = entry.id
    end
end

-- The order the rows are drawn in: what you're speaking, then your favorites,
-- then everything else in the usual order.
--
-- The preview sits directly above this list, and the pairing only works if you
-- can see both at once -- the whole point is dragging a language's fluency and
-- watching the line rewrite itself. With the list in fixed order that meant
-- hunting your tongue out of seventy rows every time, which made the preview
-- effectively unreachable for the one language it was previewing.
--
-- Rows exist for primaries only, so a sub-dialect pins its parent: they share a
-- word set, and therefore a fluency and a row.
local function learnedDisplayOrder()
    local order, seen = {}, {}
    local function push(id)
        if not id then return end
        id = Language.GetWordsetId(id)
        if learnedRows[id] and not seen[id] then
            seen[id] = true
            order[#order + 1] = id
        end
    end
    push(db().language)
    local favs = (ns.GetFavorites and ns.GetFavorites()) or {}
    for i = 1, #favs do push(favs[i]) end
    for i = 1, #learnedOrder do push(learnedOrder[i]) end
    return order
end

-- Tell the panel's scroll region how long the page is. Measured from the last
-- widget rather than from a constant because the language list in the middle
-- of it changes height: hiding your racial tongues, or inventing one, moves
-- everything below by a row.
local function sizeLearnedContent()
    if not (learnedContent and learnedContent.SetContentHeight) then return end
    local last = learnedPanel and learnedPanel._lastChild
    if not last then return end
    local top, bot = learnedContent:GetTop(), last:GetBottom()
    if top and bot and top > bot then
        learnedContent:SetContentHeight(top - bot + 20)
    end
end

-- Re-flow the rows so there are no gaps, and resize the page to match.
local function reflowLearnedRows()
    syncLearnedRows()
    if not (learnedChild and #learnedOrder > 0) then return end
    local order = learnedDisplayOrder()
    local visible, placed = 0, {}
    for i = 1, #order do
        local id = order[i]
        local rowRef = learnedRows[id]
        local rowF = rowRef and rowRef.row
        if rowF then
            placed[id] = true
            rowF:ClearAllPoints()
            rowF:SetPoint("TOPLEFT", learnedChild, "TOPLEFT", 0, -(visible * learnedRowH))
            rowF:Show()
            visible = visible + 1
        end
    end
    -- A deleted custom language keeps its row (frames can't be destroyed), so
    -- anything the order no longer mentions has to be put away explicitly or it
    -- stays on screen where it was last drawn.
    for id, rowRef in pairs(learnedRows) do
        if not placed[id] and rowRef.row then rowRef.row:Hide() end
    end
    learnedChild:SetHeight(visible * learnedRowH + 6)
    -- The footer hangs off the bottom of this frame, so the page is a different
    -- length every time a row appears or disappears.
    sizeLearnedContent()
end

-- A row's label: the tongue, plus the dialects that have no row of their own.
--
-- One function because it is written in two places. makeLearnedRow draws the
-- label once and RefreshLearned redraws it on every refresh, so when only the
-- first knew about the dialects the suffix lasted exactly until the first
-- refresh and then disappeared -- which looked like the feature not working at
-- all rather than being overwritten.
local function learnedRowLabel(langId)
    local name = Language.GetLanguageName(langId)
    local dialects = Language.DialectsOf and Language.DialectsOf(langId)
    if dialects and #dialects > 0 then
        return name .. "  |cff808080" .. string.format(L["with %s"], table.concat(dialects, ", ")) .. "|r"
    end
    return name
end

local function RefreshLearned()
    if not learnedPanel then return end
    local d = db()
    reflowLearnedRows()
    for langId, rowRef in pairs(learnedRows) do
      -- A deleted custom language leaves its row behind, hidden. Nothing below
      -- expects an id the registry has never heard of, so skip it outright.
      if Language.IsValid(langId) then
        local base = learnedRowLabel(langId)
        local frac = 0
        if ns.Trainer and ns.Trainer.GetProgress then
            _, _, frac = ns.Trainer.GetProgress(langId)
        end

        local bar = rowRef.bar
        -- Gate on fluency %, not solved-word count, so passively-learned or
        -- slider-/button-set fluency shows a bar too.
        if frac and frac > 0 then
            local rank, color = ns.Trainer.GetRank(frac)
            local hex = color and string.format("%02x%02x%02x",
                math.floor(color[1] * 255), math.floor(color[2] * 255), math.floor(color[3] * 255)) or "9fd8ff"
            rowRef.name:SetText(string.format(L["%s  |cff%s(%s %d%%)|r"],
                base, hex, rank, math.floor(frac * 100 + 0.5)))
            if bar then
                bar.fill:SetWidth(math.max(1, bar.barW * frac))
                if color then Compat.SolidTexture(bar.fill, color[1], color[2], color[3], 1) end
                bar.fill:Show()
            end
        else
            rowRef.name:SetText(base)
            if bar then bar.fill:Hide() end
        end

        -- The handle tracks the value whether or not the fill is drawn, so a
        -- language at 0% still shows something to grab. Hidden outright
        -- during a challenge: the drag is already refused in Core, and a
        -- handle that moves and springs back reads as a bug rather than a
        -- rule.
        local fluencyLocked = CH.lockedBy("fluency")
        if bar and bar.thumbEdge then
            bar.thumbEdge:ClearAllPoints()
            bar.thumbEdge:SetPoint("CENTER", bar, "LEFT", bar.barW * (frac or 0), 0)
            bar.thumbEdge:SetShown(not fluencyLocked)
            if bar.thumb then bar.thumb:SetShown(not fluencyLocked) end
        end
        if rowRef.resetBtn then rowRef.resetBtn:SetAlpha(fluencyLocked and 0.35 or 1) end

        -- Light up the "make fluent" check when you already fully know it.
        local isFluent = (d.learned[langId] or (frac and frac >= 1)) and true or false
        if rowRef.fluentBtn and rowRef.fluentBtn.icon then
            if isFluent then
                rowRef.fluentBtn.icon:SetVertexColor(1, 1, 1, 1)
            else
                rowRef.fluentBtn.icon:SetVertexColor(0.55, 0.55, 0.55, 0.9)
            end
            rowRef.fluentBtn:SetAlpha(CH.lockedBy("learned") and 0.35 or 1)
        end

        local star = learnedStars[langId]
        if star then Compat.SetStar(star.tex, ns.IsFavorite and ns.IsFavorite(langId)) end

        local swatch = learnedSwatches[langId]
        if swatch and ns.Colors then
            local r, g, b = ns.Colors.Get(langId)
            if r then Compat.SolidTexture(swatch.fill, r, g, b, 1) end
            -- Dimmed only when neither axis is on, so the row shows the setting
            -- rather than advertising a color that isn't reaching chat.
            swatch:SetAlpha(ns.Colors.AnyEnabled() and 1 or 0.35)
        end
      end
    end
    RefreshVoice()
    -- Again at the end, not only inside the reflow: the preview line above the
    -- list wraps to a second row for a long sentence, which moves the footer
    -- without touching a single language row.
    sizeLearnedContent()
end

-- The minimap button is driven through LibDBIcon (bundled) so it behaves exactly
-- like every other addon's button: correct placement AND collectable /
-- auto-hideable by minimap-button managers (SexyMap, etc.).
local ldbIcon
local ldbObject
local LDB_NAME = "TonguesOfAzeroth"
-- Two icons, not one icon tinted. The button used to be a scroll, desaturated
-- and washed green or red, which answers "am I in character" only if you
-- already know the code.
--
-- These deliberately do NOT match `## IconTexture:`, which still shows the
-- bubble. The two are different jobs: the addon list and CurseForge render at
-- a size where the bubble's rim, tail and line of glyphs all read, while
-- LibDBIcon draws 18x18 on retail and then trims 5% off each edge in
-- updateCoord. Inside the ~16px left, those glyphs were under 2px each and the
-- bubble's own gold rim sat directly beneath Blizzard's gold ring, so the
-- button was a dark smudge. The minimap gets one bold rune instead.
--
-- State rides on two axes on purpose. Green for in character and red for out
-- of it is the obvious half; the disc also goes cold and dark when muted, so
-- the state survives for anyone who cannot separate red from green.
local ICON = "Interface\\AddOns\\Glyphic\\Media\\Glyphic-Mark-On"
local ICON_MUTED = "Interface\\AddOns\\Glyphic\\Media\\Glyphic-Mark-Off"

-- On or off at a glance, in one place so the minimap button and the floating
-- bar cannot disagree about which colours mean what.
--
-- This reads the off switch, not `inCharacter`, and the difference is the
-- whole of a bug worth remembering. The two were the same answer while the
-- bar's button was an in-character toggle. Once the bar and the icon became
-- two faces of one off switch, reading `inCharacter` meant the bar could sit
-- on OOC while the switch said on -- so pressing the icon moved the switch and
-- nothing the player was looking at changed, and the icon read as dead.
--
-- Your voice is still reported separately, in the tooltip and on the bar's own
-- menu, because it is still a separate setting: the panel can take you out of
-- character without switching the addon off, and saying otherwise would be the
-- same lie in the other direction.
local ON_TINT  = { 0.45, 1.00, 0.45 }
local OFF_TINT = { 1.00, 0.42, 0.42 }

local function stateTint()
    local on = not (ns.IsMuted and ns.IsMuted())
    local c = on and ON_TINT or OFF_TINT
    return c[1], c[2], c[3], on
end

-- Swap the minimap icon by state. Hovering to read a tooltip is a poor way to
-- answer a question you ask constantly, so the button answers it on sight.
--
-- The artwork carries the state now, so the old desaturate-and-tint has to be
-- undone rather than merely stopped: a button that was greyed out before the
-- upgrade stays greyed out until something sets it back.
local function ApplyMinimapState()
    local muted = (ns.IsMuted and ns.IsMuted()) and true or false
    -- LibDBIcon rebuilds the button's texture from the data object, so the
    -- object is where the choice has to live or the next refresh undoes it.
    if ldbObject then ldbObject.icon = muted and ICON_MUTED or ICON end

    local btn = minimapButton
        or (ldbIcon and ldbIcon.GetMinimapButton and ldbIcon:GetMinimapButton(LDB_NAME))
    local icon = btn and btn.icon
    if not icon then return end
    if icon.SetDesaturated then pcall(icon.SetDesaturated, icon, false) end
    icon:SetVertexColor(1, 1, 1)
    icon:SetTexture(muted and ICON_MUTED or ICON)
end

local function ApplyMinimapShown()
    local hide = db().minimap.hide and true or false
    if ldbIcon then
        if hide then ldbIcon:Hide(LDB_NAME) else ldbIcon:Show(LDB_NAME) end
    elseif minimapButton then
        if hide then minimapButton:Hide() else minimapButton:Show() end
    end
    ApplyMinimapState()
end
ns.ApplyMinimapShown = ApplyMinimapShown

-- Tooltips are built once, in OnEnter. Anything that changes state while one is
-- already open -- flipping in or out of character with the bar's own button,
-- scrolling the minimap icon to cycle languages -- leaves stale text sitting
-- under the cursor until you move off the frame and back on. That is the exact
-- moment the tooltip is worth reading, so re-running the owner's OnEnter
-- rebuilds it in place.
--
-- Only for frames that opt in with `_toaTooltip` (including the minimap button,
-- which we tag when LibDBIcon hands it over): re-entering an arbitrary frame
-- that happens to own the tooltip is not ours to do.
--
-- GameTooltip is not the only tooltip our frames end up in. LibDBIcon builds a
-- private LibDBIconTooltip and shows the minimap button's text there, so asking
-- GameTooltip who owns it skipped the minimap entirely -- the one frame whose
-- tooltip is most likely to be open while the state it reports changes, since
-- scrolling the icon cycles languages without the cursor ever leaving it.
local function toolTipFrames()
    -- Resolved per call: LibDBIcon's tooltip does not exist until the library
    -- loads, which is after this file is parsed.
    return GameTooltip, _G.LibDBIconTooltip
end

local function refreshOpenTooltip()
    for i = 1, 2 do
        local tt = select(i, toolTipFrames())
        local owner = tt and tt.GetOwner and tt:GetOwner()
        if owner and owner._toaTooltip
            and not (tt.IsShown and not tt:IsShown())
            and not (owner.IsMouseOver and not owner:IsMouseOver()) then
            local onEnter = owner.GetScript and owner:GetScript("OnEnter")
            if onEnter then pcall(onEnter, owner) end
        end
    end
end

-- Every entry point into the in-character switch routes through Core so the
-- panel, the bar and the minimap can never disagree about it. Silent: these are
-- the frames that turn green or red as you click them, so a chat line saying
-- what you just watched happen is only noise.
local function toggleInCharacter()
    if ns.ToggleInCharacter then
        ns.ToggleInCharacter(true)
    else
        -- The fallback has to know about the lock too. Core's version refuses
        -- and says why; this one is only reached when Core is absent, and a
        -- fallback that quietly wrote the setting anyway would make a tier
        -- that forces you in character depend on which file loaded.
        if CH.lockedBy and CH.lockedBy("inCharacter") then return end
        local d = db(); d.inCharacter = not d.inCharacter
        if ns.OnSettingsChanged then ns.OnSettingsChanged() end
    end
end

-- The off switch, and there is one of it. Everything off, and everything back
-- the way it was on the next click -- which is the half that makes it usable:
-- the answer to "I need to read this quest for thirty seconds" cannot be a
-- trip through the options panel and a second one to undo it.
--
-- Reached from the minimap icon's right-click and from the bar's own button,
-- and that is the point. They were two switches of different sizes for a
-- while: the bar flipped `inCharacter` and the icon flipped everything, so
-- flipping the bar to OOC left the icon looking dead -- press it and the
-- thing you were watching did not move, because the one key it had in common
-- was already off. Two controls that look like one switch have to be one
-- switch, or the smaller one reads as having broken the bigger one.
local function toggleMute()
    if ns.ToggleMute then
        ns.ToggleMute(true)
    elseif ns.ToggleInCharacter then
        -- Core absent. The narrower switch is a better fallback than none:
        -- `inCharacter` is in the muted set, so the bar still moves and still
        -- means something, it just reaches less far.
        ns.ToggleInCharacter(true)
    end
    if ns.OnSettingsChanged then ns.OnSettingsChanged() end
end

local function tooltipLines(tt)
    tt:AddLine(L["Glyphic"])
    local muted = ns.IsMuted and ns.IsMuted()
    if muted then
        -- First line and in red, because every readout under it is reporting a
        -- setting that is not in force. A tooltip that says "Language: Orcish"
        -- over a switched-off addon is lying about the next thing you type.
        tt:AddLine(L["|cffff0000Switched off|r -- nothing below is in force."], 1, 0.3, 0.3)
    end
    tt:AddLine(string.format(L["Language: |cffffffff%s|r"], speakingName(db().language)), 0.8, 0.8, 0.8)
    tt:AddLine(string.format(L["In character: %s"],
        db().inCharacter and L["|cff00ff00YES|r"] or L["|cffff0000NO|r"]), 0.8, 0.8, 0.8)
    if not db().inCharacter and not muted then
        -- Said here because this is where it gets switched off, and a button
        -- that silences four features ought to admit to all four of them.
        tt:AddLine(L["Out of character: no tongue, no accent, no audible phrases."], 0.8, 0.5, 0.5)
    end
    tt:AddLine(" ")
    tt:AddLine(L["|cffffffffLeft-click|r  Open settings"], 1, 1, 1)
    local refusal = ns.MuteRefusal and ns.MuteRefusal()
    if refusal then
        -- Greyed rather than hidden. A control that silently does nothing
        -- reads as broken; one that says why reads as a rule.
        tt:AddLine(L["|cff808080Right-click|r  "] .. refusal, 0.5, 0.5, 0.5, true)
    elseif muted then
        tt:AddLine(L["|cffffffffRight-click|r  Switch it back on, as you left it"], 1, 1, 1)
    else
        tt:AddLine(L["|cffffffffRight-click|r  Switch the whole addon off for a minute"], 1, 1, 1)
    end
    local favCount = (ns.GetFavorites and #ns.GetFavorites()) or 0
    tt:AddLine((db().favOnly and favCount > 0) and L["|cffffffffScroll|r  Cycle your favorites"]
        or L["|cffffffffScroll|r  Cycle learned languages"], 1, 1, 1)
end

local function setupLDBButton()
    if ldbIcon then return true end
    if not _G.LibStub then return false end
    local okI, iconLib = pcall(_G.LibStub, "LibDBIcon-1.0", true)
    local okD, ldb = pcall(_G.LibStub, "LibDataBroker-1.1", true)
    if not (okI and iconLib and okD and ldb) then return false end

    local obj = ldb.GetDataObjectByName and ldb:GetDataObjectByName(LDB_NAME)
    if not obj then
        local okObj, made = pcall(function()
            return ldb:NewDataObject(LDB_NAME, {
                type = "launcher",
                icon = ICON,
                OnClick = function(_, mouseButton)
                    if mouseButton == "RightButton" then
                        toggleMute()
                    elseif ns.OpenConfig then
                        ns.OpenConfig()
                    end
                end,
                OnTooltipShow = tooltipLines,
            })
        end)
        if not okObj then return false end
        obj = made
    end
    ldbObject = obj

    -- db.minimap doubles as LibDBIcon's saved table (it uses .hide + .minimapPos).
    local okReg = pcall(function() iconLib:Register(LDB_NAME, obj, db().minimap) end)
    if not okReg then return false end
    ldbIcon = iconLib

    -- LibDBIcon doesn't wire the mouse wheel, so add scroll-to-cycle ourselves.
    local btn = iconLib.GetMinimapButton and iconLib:GetMinimapButton(LDB_NAME)
    if btn then
        -- LibDBIcon owns this button's OnEnter, which calls the OnTooltipShow
        -- above. Tagging it lets refreshOpenTooltip re-run that when the state
        -- it reports changes -- scrolling the icon to cycle languages being the
        -- obvious case, since the cursor never leaves the button.
        btn._toaTooltip = true
        btn:EnableMouseWheel(true)
        btn:SetScript("OnMouseWheel", function(_, delta)
            if ns.CycleLanguage then ns.CycleLanguage(delta > 0 and 1 or -1) end
        end)
    end
    return true
end

local function SetupMinimapButton()
    local d = db()
    if setupLDBButton() then
        ApplyMinimapShown()
        return
    end

    -- Safety net for when the bundled libs are unavailable (a stripped install, or
    -- LibStub losing a fight with another addon's copy): a dependency-free button
    -- carrying the same two icons, which ship inside the addon and so are there
    -- whatever happened to LibStub.
    if minimapButton then ApplyMinimapShown(); return end
    minimapButton = Compat.CreateMinimapButton("TonguesOfAzerothMinimapButton", {
        icon = ICON,
        onClick = function(mouseButton)
            if mouseButton == "RightButton" then
                toggleMute()
            else
                ns.OpenConfig()
            end
        end,
        onScroll = function(delta)
            if ns.CycleLanguage then ns.CycleLanguage(delta > 0 and 1 or -1) end
        end,
        onTooltip = function(tt)
            tooltipLines(tt)
            tt:AddLine(L["|cffffffffDrag|r  Move around minimap"], 1, 1, 1)
        end,
        onAngleChanged = function(angle)
            d.minimap.angle = angle
        end,
    })
    if minimapButton then
        minimapButton:UpdatePosition(d.minimap.angle)
        ApplyMinimapShown()
    end
end
ns.SetupMinimapButton = SetupMinimapButton

--=========================================================================--
--  Floating language widget. A small draggable HUD in the spirit of the old
--  Tongues button: shows your active language at a glance and makes switching
--  quick. Off by default. It's entirely our own frame on UIParent with no
--  Blizzard globals and is NOT added to UISpecialFrames/UIPanelWindows, so it
--  never touches the (protected) panel manager -- i.e. completely taint-free.
--=========================================================================--
local langWidget

-- Floating-widget metrics, shared between the frame that is built once and the
-- refresh that resizes it to the current language name.
--
-- Everything here grew when the bar took the game's tooltip border. That
-- border is sixteen pixels of art on every side where the old one was a
-- single line, so the numbers that used to leave a comfortable margin were
-- putting the words underneath it. A bar you cannot read is worse than a
-- plain one, so the bar is bigger rather than the border thinner.
-- One table rather than one local apiece: this chunk sits on Lua 5.1's limit
-- of two hundred locals, and a handful of new measurements is not worth
-- spending the last of them on.
--
-- INSET is where the border's drawn line actually falls, which is well inside
-- the sixteen -- the rest of the strip is the fade. Blizzard's own tooltips
-- inset their text by five for the same reason.
--
-- The bottom row, right to left: the star's margin (10), the star itself, the
-- gap before the IC button (6), and the fluency word's own left inset, plus
-- breathing room so the two halves of the row never touch.
local WG = { EDGE = 16, INSET = 12, MIN_W = 170, H = 62, PAD = 14, STAR = 16 }
WG.IC_X = 10 + WG.STAR + 6
WG.RESERVE = WG.INSET + WG.IC_X + 12

local function RefreshLanguageWidget()
    if not langWidget then return end
    local d = db()
    if not d.widget.enabled then langWidget:Hide(); return end
    langWidget:Show()
    langWidget.name:SetText(speakingName(d.language))
    -- Plain speech has no fluency to grade; a word there would be made up.
    local adj, ar, ag, ab = fluencyAdjective(fluencyPct(d.language))
    -- Common with a native dialect behind it is graded like any tongue.
    if Language.IsNoTongue(d.language) or ((ns.SpeaksPlain or Language.IsPlain)(d.language)
        and not (ns.GetMotherTongue and ns.GetMotherTongue())) then adj = "" end
    langWidget.sub:SetText(adj)
    langWidget.sub:SetTextColor(ar, ag, ab)
    local tr, tg, tb, on = stateTint()
    if langWidget.icBtn then
        -- ON/OFF rather than IC/OOC, because the button is the off switch now
        -- and not an in-character toggle. Labelling the whole addon's switch
        -- with the name of one of the settings it turns off is how it came to
        -- look like it disagreed with the minimap icon. Your voice on its own
        -- is a row on the right-click menu, one click further in, which is the
        -- right depth for the narrower of two controls.
        langWidget.icBtn:SetText(on and "ON" or "OFF")
        langWidget.icBtn:SetTextColor(tr, tg, tb)
        -- Room for the plate's two 12px end caps either side of the word.
        langWidget.icBtn:SetWidth(
            math.max(46, math.ceil(langWidget.dot:GetStringWidth()) + 28))
    end
    -- The border used to be tinted here. It is not any more: the frame wears
    -- the game's tooltip art and a saturated tint over that is what made the
    -- bar read as a green rectangle. The state is on the button above.
    if langWidget.fav then
        -- Filled only when the toggle is on AND there's a list to walk, so the
        -- star never claims a filter is active when it can't be.
        local n = (ns.GetFavorites and #ns.GetFavorites()) or 0
        Compat.SetStar(langWidget.fav.tex, d.favOnly and n > 0)
    end

    -- Grow the box to whatever it is holding. A fixed width can't work here:
    -- "Eldre'Thalassian (Skyborne)" already overflows it, and a custom language
    -- can be named anything at all. Measured after every SetText above, since
    -- GetStringWidth reports the width of the current string.
    local needed = langWidget.name:GetStringWidth() + WG.PAD * 2
    -- The bottom row is fluency on the left, auto/off on the right, and the
    -- favorites star outside that -- it can be the wider of the two rows.
    local bottom = langWidget.sub:GetStringWidth() + langWidget.dot:GetStringWidth()
        + WG.RESERVE + 28   -- the IC button's end caps
    if bottom > needed then needed = bottom end
    if needed < WG.MIN_W then needed = WG.MIN_W end
    langWidget:SetWidth(math.ceil(needed))
end
ns.RefreshLanguageWidget = RefreshLanguageWidget

local function saveWidgetPosition()
    local point, _, relPoint, x, y = langWidget:GetPoint()
    local d = db()
    d.widget.point = point or "CENTER"
    d.widget.relPoint = relPoint or point or "CENTER"
    d.widget.x = x or 0
    d.widget.y = y or 0
end

-- Right-click language menu for the floating widget. A self-contained popup (own
-- frame + full-screen click-catcher to close on outside click); no Blizzard
-- globals / UIDropDownMenu, so it renders everywhere and stays taint-free.
local widgetMenu
local openWidgetMenu

local function closeWidgetMenu()
    if widgetMenu then widgetMenu:Hide() end
end

openWidgetMenu = function()
    if not langWidget then return end
    if not widgetMenu then
        local m = Compat.CreateBackdropFrame("Frame", "TonguesOfAzerothLangMenu", UIParent)
        m:SetFrameStrata("FULLSCREEN_DIALOG")
        m:SetFrameLevel(60)
        m:SetClampedToScreen(true)
        m:EnableMouse(true)
        m:EnableMouseWheel(true)
        Compat.Backdrop(m, "tooltip", 0.04, 0.04, 0.06, 0.98)
        m.langRows = {}   -- scrollable language list
        m.footRows = {}   -- pinned footer (auto-translate + settings)
        m.offset = 0
        -- Full-screen catcher behind the menu: any click outside a row closes it.
        local closer = CreateFrame("Button", nil, UIParent)
        closer:SetFrameStrata("FULLSCREEN_DIALOG")
        closer:SetFrameLevel(55)
        closer:SetAllPoints(UIParent)
        closer:RegisterForClicks("AnyUp")
        closer:SetScript("OnClick", function() m:Hide() end)
        closer:Hide()
        m.closer = closer
        m:SetScript("OnHide", function() closer:Hide() end)
        m:SetScript("OnMouseWheel", function(self, delta) if self.Scroll then self:Scroll(delta) end end)
        widgetMenu = m
    end

    local m = widgetMenu
    local d = db()
    -- Wider than it was by the width of the radio column, so a long language
    -- name is not pushed into the right edge by the circle in front of it.
    -- The padding also grew: the border is the game's now and its line sits
    -- a few pixels in from the frame edge rather than on it.
    local W, RH, PAD, DIV, MAXV = 222, 22, 11, 8, 10
    local INSET = WG.INSET - 2

    -- `radio` rows carry the game's own radio button art, which is how every
    -- pick-one list in WoW says "pick one". Without it the menu was a column
    -- of words with one of them green, and nothing on screen said the list
    -- was a choice rather than a set of commands.
    --
    -- UI-RadioButton rather than UI-DropDownRadioChecks: both draw the same
    -- circle, but the first has shipped since vanilla and the second belongs
    -- to the dropdown template, which is exactly the kind of thing that moves
    -- between flavours.
    local RADIO = "Interface\\Buttons\\UI-RadioButton"
    local function makeRow(pool, i, radio)
        local r = pool[i]
        if not r then
            r = CreateFrame("Button", nil, m)
            r:SetHeight(RH)
            r:EnableMouseWheel(true)
            local t = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            t:SetPoint("LEFT", radio and 28 or 10, 0)
            t:SetPoint("RIGHT", -10, 0); t:SetJustifyH("LEFT")
            r.text = t
            if radio then
                local dotTex = r:CreateTexture(nil, "ARTWORK")
                dotTex:SetSize(16, 16)
                dotTex:SetPoint("LEFT", 8, 0)
                dotTex:SetTexture(RADIO)
                r.radio = dotTex
            end
            local h = r:CreateTexture(nil, "HIGHLIGHT"); h:SetAllPoints()
            Compat.SolidTexture(h, 1, 1, 1, 0.18)
            r:SetScript("OnMouseWheel", function(_, delta) if m.Scroll then m:Scroll(delta) end end)
            pool[i] = r
        end
        return r
    end

    -- The sheet is four 16px frames side by side: empty ring, filled ring,
    -- highlight, disabled.
    local function setRadio(tex, on)
        if not (tex and tex.SetTexCoord) then return end
        if on then tex:SetTexCoord(0.25, 0.5, 0, 1) else tex:SetTexCoord(0, 0.25, 0, 1) end
    end

    local items = langItems()   -- full grouped list (every language), same as main dropdown
    local total = #items
    local visible = math.max(1, math.min(total, MAXV))
    local maxOffset = math.max(0, total - visible)

    -- Open scrolled so the active language is already in view.
    m.offset = 0
    for i = 1, total do
        if items[i].value == d.language then
            m.offset = i - math.floor(visible / 2) - 1
            break
        end
    end
    if m.offset < 0 then m.offset = 0 end
    if m.offset > maxOffset then m.offset = maxOffset end

    -- A title over the list, the way the game titles its own menus. Without
    -- one the menu opened on a bare column of language names with two
    -- unrelated commands under it, and nothing said what the column was.
    if not m.title then
        local t = m:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        t:SetPoint("TOPLEFT", m, "TOPLEFT", INSET + 8, -PAD - 3)
        t:SetTextColor(1, 0.82, 0.2)
        t:SetText(L["Select Language"])
        m.title = t
    end
    local listTop = PAD + RH

    local function renderLangs()
        for i = 1, #m.langRows do m.langRows[i]:Hide() end
        for slot = 1, visible do
            local item = items[m.offset + slot]
            if item then
                local r = makeRow(m.langRows, slot, true)
                r:ClearAllPoints()
                r:SetPoint("TOPLEFT", m, "TOPLEFT", INSET, -listTop - (slot - 1) * RH)
                r:SetPoint("RIGHT", m, "RIGHT", -INSET, 0)
                local isCur = (item.value == d.language)
                r.text:SetText(item.text)
                setRadio(r.radio, isCur)
                if isCur then r.text:SetTextColor(1, 0.82, 0.2) else r.text:SetTextColor(0.9, 0.9, 0.9) end
                r:SetScript("OnClick", function()
                    db().language = item.value
                    if ns.OnSettingsChanged then ns.OnSettingsChanged() end
                    closeWidgetMenu()
                end)
                r:Show()
            end
        end
    end

    function m:Scroll(delta)
        if total <= visible then return end
        self.offset = self.offset - delta   -- wheel up = earlier entries
        if self.offset < 0 then self.offset = 0 end
        if self.offset > maxOffset then self.offset = maxOffset end
        renderLangs()
    end

    renderLangs()

    -- Footer pinned below the (scrollable) language list.
    local footTop = listTop + visible * RH + DIV
    for i = 1, #m.footRows do m.footRows[i]:Hide() end

    if not m.divider then
        local dv = m:CreateTexture(nil, "ARTWORK")
        Compat.SolidTexture(dv, 0.4, 0.38, 0.55, 0.8)
        dv:SetHeight(1)
        m.divider = dv
    end
    local divY = -(listTop + visible * RH + DIV / 2)
    m.divider:ClearAllPoints()
    m.divider:SetPoint("TOPLEFT", m, "TOPLEFT", INSET + 2, divY)
    m.divider:SetPoint("TOPRIGHT", m, "TOPRIGHT", -(INSET + 2), divY)

    local rAuto = makeRow(m.footRows, 1)
    rAuto:ClearAllPoints()
    rAuto:SetPoint("TOPLEFT", m, "TOPLEFT", INSET, -footTop)
    rAuto:SetPoint("RIGHT", m, "RIGHT", -INSET, 0)
    rAuto.text:SetText(d.inCharacter and L["Speaking: |cff66dd66IN CHARACTER|r"] or L["Speaking: |cffdd6666OUT OF CHARACTER|r"])
    rAuto:SetScript("OnClick", function()
        toggleInCharacter()
        openWidgetMenu()
    end)
    rAuto:Show()

    local rSet = makeRow(m.footRows, 2)
    rSet:ClearAllPoints()
    rSet:SetPoint("TOPLEFT", m, "TOPLEFT", INSET, -(footTop + RH))
    rSet:SetPoint("RIGHT", m, "RIGHT", -INSET, 0)
    rSet.text:SetText(L["Open settings..."])
    rSet:SetScript("OnClick", function()
        closeWidgetMenu()
        if ns.OpenConfig then ns.OpenConfig() end
    end)
    rSet:Show()

    m:SetSize(W, footTop + 2 * RH + PAD)
    m:ClearAllPoints()
    m:SetPoint("BOTTOM", langWidget, "TOP", 0, 4)
    m.closer:Show()
    m:Show()
end

local function SetupLanguageWidget()
    local d = db()
    if not langWidget then
        local f = Compat.CreateBackdropFrame("Frame", "TonguesOfAzerothLangWidget", UIParent)
        -- Starting width only; RefreshLanguageWidget sizes it to its contents.
        f:SetSize(WG.MIN_W, WG.H)
        f:SetFrameStrata("MEDIUM")
        f:SetClampedToScreen(true)
        f:SetMovable(true)
        f:EnableMouse(true)
        f:EnableMouseWheel(true)
        f:RegisterForDrag("LeftButton")

        -- The game's own tooltip frame, placed by the game's own code. Fill,
        -- border and the insets between them all come out of one table, which
        -- is how the top and bottom edges ended up on the same line as the
        -- sides: nothing here measures anything.
        --
        -- The border is deliberately left its own colour. It used to be tinted
        -- green or red to carry the in/out-of-character state, on the grounds
        -- that the bar is read peripherally and a word cannot be -- and the
        -- result was a bright green rectangle, because vertex-colouring gold
        -- tooltip art with a saturated hue throws away the art and keeps the
        -- outline. The state lives on the IC button now, which is a real
        -- button with the word on it, and the frame is allowed to look like a
        -- frame.
        Compat.Backdrop(f, "tooltip", 0.06, 0.06, 0.09, 0.95)

        local name = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        name:SetPoint("TOP", 0, -10)
        name:SetTextColor(1, 0.82, 0.2)
        f.name = name

        -- Sat on the frame's bottom edge before, which put it level with the
        -- IC button's bottom rather than with the word written on it. Lifted
        -- onto the button's own centre line, so the row reads as one line.
        local sub = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        sub:SetPoint("BOTTOMLEFT", WG.INSET, 15)
        f.sub = sub

        -- IC/OOC is the switch you hit mid-conversation, so it gets a real
        -- button on the bar instead of only a shift-click nobody discovers.
        -- Its own button (like the star) so the click doesn't fall through to
        -- the frame's cycle-on-click, and it forwards the wheel so scrolling
        -- over it still cycles languages.
        -- Wearing the game's button plate, because "I can't tell what is a
        -- button and what is not" was a fair complaint about two words of
        -- coloured text with a hover tint on them.
        local icBtn = CreateFrame("Button", nil, f)
        -- The small font, because the bar is a HUD element read out of the
        -- corner of an eye and the plate is only 20 pixels tall.
        Compat.PanelButton(icBtn, "", 46, 20, "GameFontNormalSmall")
        icBtn:SetPoint("BOTTOMRIGHT", -WG.IC_X, 10)
        icBtn:SetFrameLevel(f:GetFrameLevel() + 2)
        icBtn:EnableMouseWheel(true)
        icBtn:SetScript("OnMouseWheel", function(_, delta)
            if ns.CycleLanguage then ns.CycleLanguage(delta > 0 and 1 or -1) end
        end)

        -- The plate's own font string, so the state colour lands on the text
        -- the button is actually showing rather than on a second one sitting
        -- over the top of it.
        f.dot = icBtn.text
        f.icBtn = icBtn

        -- Its tooltip reports the very thing the button changes, and the cursor
        -- is still on it afterwards, so it has to rebuild in place.
        icBtn._toaTooltip = true
        icBtn:SetScript("OnClick", function() toggleMute() end)
        icBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            local on = not (ns.IsMuted and ns.IsMuted())
            GameTooltip:SetText(on and L["Glyphic is on"] or L["Glyphic is off"], 1, 1, 1)
            if on then
                GameTooltip:AddLine(L["Click to switch it off for a minute. Everything "
                    .. "comes back the way you left it."], 0.8, 0.8, 0.8, true)
                -- Said here because this button no longer changes it, and a
                -- player who used to flip their voice from this plate needs
                -- telling where it went.
                if not db().inCharacter then
                    GameTooltip:AddLine(L["Your voice is out of character -- chat goes "
                        .. "out as typed. Right-click the bar to change that on "
                        .. "its own."], 0.8, 0.5, 0.5, true)
                end
            else
                GameTooltip:AddLine(L["Nothing is in force: no tongue, no accent, no "
                    .. "hidden quest text, no learning. Click to put it all back."],
                    0.8, 0.5, 0.5, true)
            end
            local refusal = ns.MuteRefusal and ns.MuteRefusal()
            if refusal then
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine("|cff808080" .. refusal .. "|r", 0.5, 0.5, 0.5, true)
                GameTooltip:Show()
                return
            end
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(L["|cffffffffClick|r  Switch"], 1, 1, 1)
            local key = GetBindingKey and GetBindingKey("TONGUESOFAZEROTH_TOGGLE_IC")
            if key then GameTooltip:AddLine(string.format(L["|cffffffffKeybind|r  %s  (your voice only)"], key), 1, 1, 1) end
            GameTooltip:Show()
        end)
        icBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

        -- "Scroll only my favorites" toggle. Its own button so clicking the
        -- star doesn't fall through to the frame's cycle-on-click, and it
        -- forwards the wheel so scrolling over it still cycles.
        local fav = CreateFrame("Button", nil, f)
        fav:SetSize(WG.STAR, WG.STAR)
        -- Centred on the IC button's line rather than tucked into the corner,
        -- which with the bigger border put it half underneath the frame.
        fav:SetPoint("BOTTOMRIGHT", -10, 12)
        fav:SetFrameLevel(f:GetFrameLevel() + 2)
        fav:EnableMouseWheel(true)
        fav:SetScript("OnMouseWheel", function(_, delta)
            if ns.CycleLanguage then ns.CycleLanguage(delta > 0 and 1 or -1) end
        end)
        fav.tex = fav:CreateTexture(nil, "ARTWORK")
        fav.tex:SetAllPoints()
        local favHl = fav:CreateTexture(nil, "HIGHLIGHT")
        favHl:SetAllPoints()
        Compat.SolidTexture(favHl, 1, 1, 1, 0.25)
        fav._toaTooltip = true
        fav:SetScript("OnClick", function()
            local d2 = db()
            d2.favOnly = not d2.favOnly
            if ns.OnSettingsChanged then ns.OnSettingsChanged() end
        end)
        fav:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(L["Scroll only my favorites"], 1, 1, 1)
            local n = (ns.GetFavorites and #ns.GetFavorites()) or 0
            if n == 0 then
                GameTooltip:AddLine(
                    L["No favorites yet. Star a language on its row under Glyphic -> Languages."],
                    0.8, 0.8, 0.8, true)
            elseif db().favOnly then
                GameTooltip:AddLine(string.format(n == 1 and L["On: scrolling walks your %d favorite."]
                    or L["On: scrolling walks your %d favorites."], n), 0.4, 0.9, 0.4, true)
            else
                GameTooltip:AddLine(L["Off: scrolling walks everything you've learned."],
                    0.8, 0.8, 0.8, true)
            end
            GameTooltip:Show()
        end)
        fav:SetScript("OnLeave", function() GameTooltip:Hide() end)
        f.fav = fav

        f:SetScript("OnDragStart", function(self)
            if db().widget.locked then return end
            self:StartMoving()
        end)
        f:SetScript("OnDragStop", function(self)
            self:StopMovingOrSizing()
            saveWidgetPosition()
        end)
        f:SetScript("OnMouseWheel", function(_, delta)
            if ns.CycleLanguage then ns.CycleLanguage(delta > 0 and 1 or -1) end
        end)
        f:SetScript("OnMouseUp", function(_, button)
            if button == "LeftButton" then
                if IsShiftKeyDown and IsShiftKeyDown() then
                    toggleInCharacter()
                elseif ns.CycleLanguage then
                    ns.CycleLanguage(1)
                end
            elseif button == "RightButton" then
                if widgetMenu and widgetMenu:IsShown() then closeWidgetMenu() else openWidgetMenu() end
            end
        end)
        f._toaTooltip = true
        f:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(L["Glyphic"], 1, 1, 1)
            GameTooltip:AddLine(string.format(L["Language: |cffffffff%s|r"], speakingName(db().language)), 0.8, 0.8, 0.8)
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(L["|cffffffffLeft-click|r  Next language"], 1, 1, 1)
            GameTooltip:AddLine(L["|cffffffffScroll|r  Cycle languages"], 1, 1, 1)
            GameTooltip:AddLine(L["|cffffffffStar|r  Scroll only favorites"], 1, 1, 1)
            GameTooltip:AddLine(L["|cffffffffON/OFF|r  Switch the whole addon off for a minute"], 1, 1, 1)
            GameTooltip:AddLine(L["|cffffffffShift-click|r  Your voice, in or out of character"], 1, 1, 1)
            GameTooltip:AddLine(L["|cffffffffRight-click|r  Language menu"], 1, 1, 1)
            GameTooltip:AddLine(L["|cffffffffDrag|r  Move (unlock in options)"], 0.7, 0.7, 0.7)
            GameTooltip:Show()
        end)
        f:SetScript("OnLeave", function() GameTooltip:Hide() end)

        langWidget = f
    end
    langWidget:ClearAllPoints()
    langWidget:SetPoint(d.widget.point or "CENTER", UIParent,
        d.widget.relPoint or d.widget.point or "CENTER", d.widget.x or 0, d.widget.y or -140)
    RefreshLanguageWidget()
end
ns.SetupLanguageWidget = SetupLanguageWidget

-- ForeverImmersion fades the frames other addons list in ForeverUI.elements,
-- read again whenever the revision changes, so load order does not matter.
-- Picking the bar by hand did not stick for players; announced, it gets a row
-- of its own. A frame not built yet (the walkup button while it is off) is
-- skipped until it exists.
do
    ForeverUI = type(ForeverUI) == "table" and ForeverUI or {}
    ForeverUI.elements = type(ForeverUI.elements) == "table" and ForeverUI.elements or {}
    table.insert(ForeverUI.elements, {
        key = "glyphic", label = L["Glyphic"],
        frames = { "TonguesOfAzerothLangWidget", "GlyphicWalkupButton", "GlyphicTypingFrame" },
        visible = { idle = true, resting = true },
    })
    ForeverUI.revision = (tonumber(ForeverUI.revision) or 0) + 1
end

-- Puts the game's information icon beside a label or a checkbox, with the
-- explanation behind it. `after` is the thing it sits to the right of; a
-- checkbox is given by name rather than by its label, since the label is
-- the part the icon actually has to clear.
local function infoFor(parent, after, text)
    local anchor = (type(after) == "table" and rawget(after, "labelText")) or after
    local b = Compat.InfoButton(parent, text)
    b:SetPoint("LEFT", anchor, "RIGHT", 6, 0)
    return b
end

-- A freeform "words to leave alone" box on the Reserved Words page: a header
-- with its explanation behind the icon, then one line of comma-separated
-- words. `get`/`set` read and write the saved string, as it is typed.
-- `dx` shifts the header left to line up when `anchor` is the box above.
-- Returns the edit box, whose `refresh` reloads it from the saved string.
function V.KeepWordsBox(content, anchor, dx, title, info, get, set)
    local header = sectionHeader(content, title)
    header:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", dx or 0, -24)
    infoFor(content, header, info)

    local box = CreateFrame("EditBox", nil, content, "InputBoxTemplate")
    box:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 6, -10)
    box:SetPoint("RIGHT", content, "RIGHT", -36, 0)
    box:SetHeight(20)
    box:SetAutoFocus(false)
    box:SetScript("OnTextChanged", function(self, userInput)
        if not userInput then return end
        set(self:GetText() or "")
    end)
    box:SetScript("OnEnterPressed", box.ClearFocus)
    box:SetScript("OnEscapePressed", box.ClearFocus)
    function box.refresh()
        if box.HasFocus and box:HasFocus() then return end
        box:SetText(get() or "")
    end
    box.refresh()
    return box
end

local function BuildMainPanel()
    mainPanel = Compat.CreateOptionsPanel("TonguesOfAzerothOptions")
    mainPanel.name = L["IC Speech"]

    -- Everything lives inside a scroll region so the panel never spills outside
    -- the options window, no matter how tall the layout gets. Anchor children to
    -- `content` (the scroll child), not to mainPanel.
    local content = Compat.CreateScrollContent(mainPanel, 640)

    local title = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    -- Spelled out on the page; the nav list keeps the short name.
    title:SetText(L["In Character Speech"])

    local subtitle = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    subtitle:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    subtitle:SetJustifyH("LEFT")
    subtitle:SetText(L["Whether you are in character, the tongue you speak, the "
        .. "native dialect that fills in the words you haven't learned yet, and "
        .. "your accent. The sentence under them says what the four add up to, "
        .. "and the preview runs a line through all of it."])
    mainPanel.pageInfo = Compat.Collapse(subtitle)

    -- The character's voice: the handful of answers somebody changes in the
    -- middle of playing, together, with the sentence that says what they add
    -- up to. It was the landing page until the home page took that place;
    -- the in-character switch and the sentence are repeated there.
    --
    -- Speaking, native dialect and accent sit together because they are one
    -- voice. Apart -- the tongue on one page and the accent on another -- they
    -- read as three unrelated settings, which is what made the interaction
    -- between them so hard to follow.
    local statusHeader = sectionHeader(content, L["Status"])
    statusHeader:SetPoint("TOPLEFT", subtitle, "BOTTOMLEFT", 0, -26)

    V.challengeText = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    V.challengeText:SetPoint("BOTTOMRIGHT", statusHeader.rule, "TOPRIGHT", 0, -18)
    V.challengeText:SetJustifyH("RIGHT")
    V.challengeText:Hide()

    -- One switch over everything the addon says in your name: the tongue, the
    -- accent, and the cast phrases with the voice clips that ride on them. It
    -- is still not an "is the addon on" switch -- with it off you read other
    -- players, get the colors and go on training exactly as before. It mutes
    -- what you send. It's the thing you hit to answer your raid leader in
    -- plain English and hit again after.
    enableCheck = Compat.CheckRow(content, L["Speak in character"],
        L["Off mutes everything this addon says for you: your chat goes out exactly "
        .. "as typed, with no accent, and audible phrases stay quiet. You still read, "
        .. "color and decode everyone else either way. Applies to the channels "
        .. "picked under |cffffd200Settings > Chat Channels|r."])
    Compat.PlaceRow(enableCheck.row, statusHeader, content, 0, 8)
    enableCheck:SetScript("OnClick", function(self)
        -- Through Core rather than straight at the saved variable, which is
        -- what every other door into this switch already does. This one wrote
        -- the key directly, so a tier that locked the switch locked the bar
        -- button, the minimap and the keybind and left the checkbox working.
        if ns.SetInCharacter then
            ns.SetInCharacter(self:GetChecked(), true)
        else
            db().inCharacter = self:GetChecked() and true or false
        end
        if ns.OnSettingsChanged then ns.OnSettingsChanged() else RefreshMain() end
    end)

    -- Native dialect, then Speaking, then Accent: who your character is, what
    -- they are talking in right now, and how their English sounds. The user's
    -- order, over an earlier one that put Speaking first because it is applied
    -- first. The voice sentence below still says how the two combine.
    local DROP_W = 240
    local nativeRow = Compat.OptionRow(content, L["Native dialect"],
        L["The tongue your character grew up speaking. Words your fluency in the "
        .. "language you're speaking does not cover come out in this one instead of "
        .. "English, so a half-learned language sounds like someone falling back on "
        .. "their own. Choosing one makes you fluent in it. Speaking None hands it "
        .. "the whole line, so to talk in plain English with only your accent, speak "
        .. "Common at full fluency. Your accent only shapes "
        .. "English, so it has little left to do once this is set. The sentence under "
        .. "|cffffd200Your voice|r always says what the two add up to."])
    Compat.PlaceRow(nativeRow, enableCheck.row, content)
    motherDropdown = Compat.CreateDropdown(content, DROP_W)
    nativeRow:Attach(motherDropdown, DROP_W)
    motherDropdown:SetItems(motherItems())
    motherDropdown.onSelect = function(value)
        local id = (value ~= "" and value) or nil
        if ns.SetMotherTongue then
            ns.SetMotherTongue(id)
        else
            db().motherTongue = id
            RefreshMain()
        end
    end

    local speakRow = Compat.OptionRow(content, L["Speaking"],
        L["The language your character is talking in right now. Change it as "
        .. "often as you like -- it follows whoever you are standing next to. "
        .. "How much of it comes through is your fluency, set on |cffffd200Languages|r. "
        .. "|cffffffffRight-click|r a language to make it a favorite."])
    Compat.PlaceRow(speakRow, nativeRow, content)
    langDropdown = Compat.CreateDropdown(content, DROP_W)
    speakRow:Attach(langDropdown, DROP_W)
    langDropdown:SetItems(langItems())
    langDropdown.onSelect = function(value)
        db().language = value
        -- Through the shared refresh: the floating bar and the Languages
        -- page both report this.
        if ns.OnSettingsChanged then ns.OnSettingsChanged() else RefreshMain() end
    end
    -- Right-click favorites, without a star drawn on every row, because it is
    -- the only way to favorite a *sub-dialect* -- the rows on Languages are
    -- primaries, so Eldre'Thalassian (Skyborne) has no star of its own.
    langDropdown.onAltClick = function(value)
        if ns.ToggleFavorite then ns.ToggleFavorite(value) end
        if ns.OnSettingsChanged then ns.OnSettingsChanged() else RefreshMain() end
    end

    local accentRow = Compat.OptionRow(content, L["Accent"],
        L["How your English sounds: the words your languages leave in English are "
        .. "spoken in this accent. Its strength and its flourishes are on "
        .. "|cffffd200Accents|r."])
    Compat.PlaceRow(accentRow, speakRow, content)
    V.accentDropdown = Compat.CreateDropdown(content, DROP_W)
    accentRow:Attach(V.accentDropdown, DROP_W)
    V.accentDropdown.onSelect = function(value)
        if CH.lockedBy("accent.id") then
            local current = db().accent.id
            V.accentDropdown:SetSelected(current, Accent.GetAccentName(current))
            return
        end
        db().accent.id = value
        if ns.OnSettingsChanged then ns.OnSettingsChanged() else RefreshMain() end
    end

    -- The sentence is the answer to "why does my chat look like that", which
    -- used to take hovering three icons and reading three paragraphs.
    local voiceHeader = sectionHeader(content, L["Your voice"])
    voiceHeader:SetPoint("TOPLEFT", accentRow, "BOTTOMLEFT", 0, -26)
    V.homeVoice = V.voicePreview(content, voiceHeader)
    mainPanel._lastChild = V.homeVoice.output

    mainPanel.refresh = RefreshMain
    mainPanel:SetScript("OnShow", RefreshMain)
end

-- A readout and a live preview under `anchor`: the sentence describing the
-- voice, a box to type in, and the line as it would leave. Returned and
-- remembered, so RefreshVoice keeps every copy current.
function V.voicePreview(content, anchor)
    local v = {}
    local sentence = content:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    sentence:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
    sentence:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    sentence:SetJustifyH("LEFT")
    if sentence.SetWordWrap then sentence:SetWordWrap(true) end
    sentence:SetSpacing(3)
    v.sentence = sentence

    local label = content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    label:SetPoint("TOPLEFT", sentence, "BOTTOMLEFT", 0, -14)
    label:SetText(L["Preview"])

    local input = CreateFrame("EditBox", nil, content, "InputBoxTemplate")
    input:SetPoint("LEFT", label, "RIGHT", 12, 0)
    input:SetPoint("RIGHT", content, "RIGHT", -28, 0)
    input:SetHeight(20)
    input:SetAutoFocus(false)
    input:SetText(SAMPLE)
    input:SetScript("OnTextChanged", refreshPreview)
    input:SetScript("OnEnterPressed", input.ClearFocus)
    input:SetScript("OnEscapePressed", input.ClearFocus)
    v.input = input

    local output = content:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    output:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -8)
    output:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    output:SetJustifyH("LEFT")
    output:SetHeight(32)
    output:SetSpacing(2)
    v.output = output

    V.voices[#V.voices + 1] = v
    return v
end

--=========================================================================--
--  Home
--  The front page, on TRP's pattern: the addon's name over a status box,
--  then tabs for what changed lately and what this is. Not a settings page:
--  the one switch on it is the one players hit mid-conversation, and the
--  rest of the voice is a click away on IC Speech.
--=========================================================================--
V.HOME_TABS = { L["What's new"], L["About Glyphic"] }
ns.Relocalize(V.HOME_TABS)

-- Each tab is a stack of lines down the sheet, built once: a font, the
-- text, and the gap above it. TRP's changelog shape -- a version in large
-- gold, its groups (Added, Changed, Fixed) in smaller gold, and under each
-- a bulleted list in plain white, one entry to a bullet.
V.HOME_BULLET = "|TInterface\\QuestFrame\\UI-Quest-BulletPoint:14:14:0:-1|t "
V.HOME_HUGE = "title"

function V.homeTabText(which)
    local lines = {}
    local function add(font, text, gap)
        lines[#lines + 1] = { font = font, text = text, gap = gap }
    end
    if which == 1 then
        -- The headings are generated in English; the entries stay as written.
        local groupNames = { Added = L["Added"], Changed = L["Changed"],
            Improved = L["Improved"], Fixed = L["Fixed"], Removed = L["Removed"] }
        for i, s in ipairs(ns.WhatsNew or {}) do
            local version = tostring(s.title or ""):match("^Changelog: (.+)$")
            add(V.HOME_HUGE, version and string.format(L["Changelog: %s"], version) or s.title,
                i == 1 and 10 or 26)
            for _, g in ipairs(s.groups or {}) do
                add("GameFontNormalLarge", groupNames[g.name] or g.name, 14)
                local items = {}
                for _, e in ipairs(g.entries) do
                    items[#items + 1] = (e.sub and "      " or "") .. V.HOME_BULLET .. e.text
                end
                add("GameFontHighlight", table.concat(items, "\n"), 8)
            end
        end
        return lines
    end
    local author = Compat.GetAddOnMetadata(ADDON, "Author")
    add(V.HOME_HUGE, L["About Glyphic"], 10)
    add("GameFontHighlight", L["Speak the languages of Azeroth in chat, and read "
        .. "them back from other Glyphic players."], 12)
    add("GameFontNormalLarge", L["Commands"], 18)
    add("GameFontHighlight", V.HOME_BULLET .. L["|cffffd200/glyphic|r opens this window."] .. "\n"
        .. V.HOME_BULLET .. L["|cffffd200/glyphic help|r lists the rest."], 8)
    add("GameFontNormalLarge", L["Credits"], 18)
    if not author or author == "" then author = "JesseMods" end
    add("GameFontHighlight", string.format(L["Made by |cffffd200%s|r"], author) .. "\n"
        .. L["Currently playing WoW: Forever on RP as |cffffd200Jessiah Oathbreaker|r"] .. "\n"
        .. L["Feel free to whisper me in game with any questions or feedback!"], 8)
    add("GameFontNormalLarge", L["Contributors"], 18)
    add("GameFontHighlight", table.concat({ "Bockses", "Tirasa", "Rhysi",
        "RizTheHuntress", "xxglitch404xx", "Andrey_IMN", "Ralof_le_roux", "OruSkyes" },
        "  |cff8a7a5a\194\183|r  "), 8)
    add("GameFontDisableSmall", L["Formerly Tongues of Azeroth."], 16)
    return lines
end

function V.BuildHome()
    local panel = Compat.CreateOptionsPanel("GlyphicHomeOptions")
    panel.name = L["Glyphic"]
    V.homePanel = panel
    panel.pageInfo = L["Speak the languages of Azeroth in chat, Tongues-style.\n\n"
        .. "|cffffd200Speak in character|r is the switch you'll reach for most: off, "
        .. "your chat goes out exactly as typed. The sentence under it says what "
        .. "your chat sounds like right now; the language, native dialect and "
        .. "accent behind it are on |cffffd200IC Speech|r.\n\n"
        .. "Hover |TInterface\\Common\\help-i:14|t beside a setting for what it does."]

    -- The name, over the glyph circle the list's foot carries.
    -- Small enough to sit wholly between the page's top edge and the Status
    -- box (the banner is 148px tall); any larger and the frame cuts it.
    local sigil = Compat.GlyphSigil(panel, 132, 0.3, 1)
    sigil:SetPoint("CENTER", panel, "TOP", 0, -76)
    V.homeSigil = sigil

    -- Gold lettering on gold parchment needs a dark ground to stand on. The
    -- game's NameShadow is solid along its top and soft everywhere else, so
    -- two of them back to back make a band that fades out on every side.
    -- Under the circle, which is added light and stays bright over it.
    V.homeShade = {}
    for i, flip in ipairs({ true, false }) do
        local s = panel:CreateTexture(nil, "BACKGROUND", nil, 0)
        s:SetTexture("Interface\\Common\\NameShadow")
        -- Tall enough that the solid middle covers the mark and the version
        -- line, not just the tagline; the faded tips are what reach further.
        s:SetSize(440, 78)
        if flip then
            s:SetTexCoord(0, 1, 1, 0)
            s:SetPoint("BOTTOM", panel, "TOP", 0, -78)
        else
            s:SetPoint("TOP", panel, "TOP", 0, -78)
        end
        s:SetAlpha(0.7)
        V.homeShade[i] = s
    end

    local title = panel:CreateFontString(nil, "ARTWORK",
        _G.Fancy32Font and "Fancy32Font" or "GameFontNormalHuge")
    title:SetPoint("TOP", panel, "TOP", 20, -38)
    title:SetText(L["Glyphic"])
    title:SetTextColor(1, 0.82, 0)
    title:SetShadowColor(0, 0, 0, 1)
    title:SetShadowOffset(2, -2)
    V.homeTitle = title
    local mark = panel:CreateTexture(nil, "ARTWORK")
    mark:SetSize(48, 48)
    mark:SetPoint("RIGHT", title, "LEFT", -10, 0)
    mark:SetTexture("Interface\\AddOns\\Glyphic\\Media\\Glyphic-Mark-On")
    local tagline = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    tagline:SetPoint("TOP", title, "BOTTOM", -20, -10)
    tagline:SetText(L["The languages of Azeroth, spoken in chat"])
    tagline:SetShadowColor(0, 0, 0, 1)
    tagline:SetShadowOffset(1, -1)
    V.homeVersion = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    V.homeVersion:SetTextColor(0.85, 0.8, 0.7)
    V.homeVersion:SetPoint("TOP", tagline, "BOTTOM", 0, -4)

    --  Status --------------------------------------------------------------
    local box = Compat.CreateBackdropFrame("Frame", nil, panel)
    Compat.Backdrop(box, "bronze", 0.05, 0.04, 0.03, 0.85)
    box:SetPoint("TOPLEFT", panel, "TOPLEFT", 16, -148)
    box:SetPoint("RIGHT", panel, "RIGHT", -16, 0)
    box:SetHeight(126)
    V.homeStatus = box

    -- A heading and a rule, not a plate: the plate is the window's button art,
    -- and a label wearing it gets clicked.
    local heading = box:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    heading:SetPoint("TOPLEFT", box, "TOPLEFT", 14, -12)
    heading:SetText(L["Status"])
    V.homeStatusHeading = heading
    local rule = Compat.Divider(box)
    rule:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -5)
    rule:SetPoint("RIGHT", box, "RIGHT", -14, 0)

    -- Each language is named in itself, so a player who can't read the one
    -- the interface is in can still find their own.
    V.homeLocale = Compat.CreateDropdown(box, 140)
    V.homeLocale:SetPoint("TOPRIGHT", box, "TOPRIGHT", -14, -9)
    V.homeLocale:SetHeight(22)
    local localeLabel = box:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    localeLabel:SetPoint("RIGHT", V.homeLocale, "LEFT", -8, 0)
    localeLabel:SetText(L["Addon language"])
    V.homeLocaleLabel = localeLabel
    V.homeLocaleNote = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    V.homeLocaleNote:SetPoint("BOTTOMRIGHT", box, "TOPRIGHT", -14, 4)
    V.homeLocaleNote:SetJustifyH("RIGHT")
    V.homeLocaleNote:SetText(L["Translations are a work in progress."])
    V.homeReload = CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
    V.homeReload:SetSize(120, 22)
    Compat.FitTemplateButton(V.homeReload)
    V.homeReload:SetPoint("RIGHT", localeLabel, "LEFT", -10, 0)
    V.homeReload:SetText(L["Reload to apply"])
    V.homeReload:SetScript("OnClick", function() if ReloadUI then ReloadUI() end end)
    V.homeLocale.onSelect = function(value)
        db().locale = value
        V.RefreshHome()
    end

    V.homeEnable = Compat.CheckRow(box, L["Speak in character"],
        L["Off mutes everything this addon says for you: your chat goes out exactly "
        .. "as typed, with no accent, and audible phrases stay quiet. You still read, "
        .. "color and decode everyone else either way."])
    V.homeEnable.row:SetPoint("TOPLEFT", box, "TOPLEFT", 12, -42)
    V.homeEnable.row:SetPoint("RIGHT", box, "RIGHT", -12, 0)
    V.homeEnable:SetScript("OnClick", function(self)
        if ns.SetInCharacter then
            ns.SetInCharacter(self:GetChecked(), true)
        else
            db().inCharacter = self:GetChecked() and true or false
        end
        if ns.OnSettingsChanged then ns.OnSettingsChanged() else V.RefreshHome() end
    end)

    V.homeSentence = box:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    V.homeSentence:SetPoint("TOPLEFT", V.homeEnable.row, "BOTTOMLEFT", 30, -6)
    V.homeSentence:SetPoint("RIGHT", box, "RIGHT", -160, 0)
    V.homeSentence:SetJustifyH("LEFT")
    V.homeSentence:SetJustifyV("TOP")
    if V.homeSentence.SetWordWrap then V.homeSentence:SetWordWrap(true) end
    V.homeSentence:SetSpacing(2)

    local voiceBtn = CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
    voiceBtn:SetSize(130, 22)
    Compat.FitTemplateButton(voiceBtn)
    voiceBtn:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -12, 12)
    voiceBtn:SetText(L["IC Speech"])
    voiceBtn:SetScript("OnClick", function() ns.OpenVoiceConfig() end)
    V.homeVoiceButton = voiceBtn

    --  Tabs ----------------------------------------------------------------
    local sheet = Compat.CreateBackdropFrame("Frame", nil, panel)
    Compat.Backdrop(sheet, "bronze", 0.05, 0.04, 0.03, 0.85)
    sheet:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, -48)
    sheet:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -16, 16)
    local inner = CreateFrame("Frame", nil, sheet)
    inner:SetPoint("TOPLEFT", 8, -8)
    inner:SetPoint("BOTTOMRIGHT", -6, 8)
    local content = Compat.CreateScrollContent(inner, 400)
    V.homeSheet = sheet

    V.homeTabs, V.homeTabBlocks = {}, {}
    for i, label in ipairs(V.HOME_TABS) do
        local t = Compat.PlateButton(panel, false, true)
        t:SetSize(170, 28)
        if i == 1 then
            t:SetPoint("BOTTOMLEFT", sheet, "TOPLEFT", 12, 2)
        else
            t:SetPoint("LEFT", V.homeTabs[i - 1], "RIGHT", 6, 0)
        end
        t.text:SetText(label)
        t:SetScript("OnClick", function() V.ShowHomeTab(i) end)
        V.homeTabs[i] = t

        local fss, prev = {}, nil
        for _, line in ipairs(V.homeTabText(i)) do
            -- A title is the large gold font made bigger, rather than a
            -- template of its own that a client may not define.
            local title = line.font == V.HOME_HUGE
            local fs = content:CreateFontString(nil, "ARTWORK",
                title and "GameFontNormalLarge" or line.font)
            if title and fs.GetFont then
                local face, _, flags = fs:GetFont()
                if face then fs:SetFont(face, 20, flags) end
            end
            if prev then
                fs:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -line.gap)
            else
                fs:SetPoint("TOPLEFT", content, "TOPLEFT", 10, -line.gap)
            end
            fs:SetWidth(530)
            fs:SetJustifyH("LEFT")
            if fs.SetWordWrap then fs:SetWordWrap(true) end
            fs:SetSpacing(3)
            fs:SetText(line.text)
            fs._gap = line.gap
            fss[#fss + 1] = fs
            prev = fs
        end
        V.homeTabBlocks[i] = fss
    end
    V.homeContent = content
    V.homeTab = 1

    panel.refresh = V.RefreshHome
    panel:SetScript("OnShow", V.RefreshHome)
    return panel
end

function V.ShowHomeTab(which)
    V.homeTab = which
    local height = 20
    for i, fss in ipairs(V.homeTabBlocks) do
        for _, fs in ipairs(fss) do
            fs:SetShown(i == which)
            if i == which then height = height + (fs:GetStringHeight() or 0) + (fs._gap or 0) end
        end
        V.homeTabs[i]:SetSelected(i == which)
    end
    if V.homeContent.SetContentHeight then V.homeContent:SetContentHeight(height) end
end

function V.LocaleItems()
    local client = ns.ClientLocale()
    local clientName = client
    for _, loc in ipairs(ns.LOCALES) do
        if loc.code == client then clientName = loc.name end
    end
    local items = { { text = string.format(L["Auto (%s)"], clientName), value = "auto" } }
    for _, loc in ipairs(ns.LOCALES) do items[#items + 1] = { text = loc.name, value = loc.code } end
    return items
end

function V.RefreshHome()
    if not V.homePanel then return end
    local d = db()
    V.homeEnable:SetChecked(d.inCharacter)
    CH.setLocked(V.homeEnable, CH.lockedBy("inCharacter"))
    V.homeSentence:SetText(V.voiceSentence())
    V.homeLocale:SetItems(V.LocaleItems())
    local choice = d.locale or "auto"
    for _, item in ipairs(V.LocaleItems()) do
        if item.value == choice then V.homeLocale:SetSelected(item.value, item.text) end
    end
    V.homeReload:SetShown(ns.ChosenLocale() ~= ns.ActiveLocale())
    local version = Compat.GetAddOnMetadata(ADDON, "Version")
    V.homeVersion:SetText(version and string.format(L["Version %s"], version) or "")
    V.ShowHomeTab(V.homeTab or 1)
end

--=========================================================================--
--  Settings > General
--  The addon's own furniture: set once and forgotten.
--=========================================================================--
function V.BuildGeneral()
    local panel = Compat.CreateOptionsPanel("GlyphicGeneralOptions")
    panel.name = L["General"]
    V.generalPanel = panel
    local content = Compat.CreateScrollContent(panel, 400)

    local title = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(L["General"])

    local header = sectionHeader(content, L["Interface"])
    header:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -26)

    minimapCheck = Compat.CheckRow(content, L["Show minimap button"],
        L["Left-click it to open this window, right-click to switch the whole "
        .. "addon off for a minute (and back on as you left it), and scroll over "
        .. "it to cycle languages."])
    Compat.PlaceRow(minimapCheck.row, header, content, 0, 8)
    minimapCheck:SetScript("OnClick", function(self)
        db().minimap.hide = not self:GetChecked()
        ApplyMinimapShown()
    end)

    widgetCheck = Compat.CheckRow(content, L["Show floating language bar"],
        L["A small bar showing the language you are speaking, with a button that "
        .. "switches the addon off and back on. Click the language to change it."])
    Compat.PlaceRow(widgetCheck.row, minimapCheck.row, content)
    widgetCheck:SetScript("OnClick", function(self)
        db().widget.enabled = self:GetChecked() and true or false
        if not db().widget.enabled then closeWidgetMenu() end
        SetupLanguageWidget()
        V.RefreshGeneral()
    end)

    widgetLockCheck = Compat.CheckRow(content, L["Lock the floating bar in place"])
    Compat.PlaceRow(widgetLockCheck.row, widgetCheck.row, content, 20)
    widgetLockCheck:SetScript("OnClick", function(self)
        db().widget.locked = self:GetChecked() and true or false
    end)

    V.updateCheck = Compat.CheckRow(content, L["Tell me when a new version is out"],
        L["Glyphic hears which version other Glyphic users in your guild and group "
        .. "run. When one is newer than yours, you get a popup once per session."])
    V.generalContent = content
    V.updateCheck:SetScript("OnClick", function(self)
        db().updateNotice = self:GetChecked() and true or false
    end)

    V.walkupCheck = Compat.CheckRow(content, L["Show walkup button"],
        L["A button that has your character think out loud in /say, shaped by "
        .. "their race and class, as a hook for anyone nearby. One click opens "
        .. "with a lead-in like \"You know...\", the next says the thought. "
        .. "It also has a keybind and /glyphic walkup."])
    Compat.PlaceRow(V.walkupCheck.row, V.updateCheck.row, content)
    V.walkupCheck:SetScript("OnClick", function(self)
        if ns.Walkup then ns.Walkup.SetShown(self:GetChecked()) end
    end)

    V.walkupEraRow = Compat.OptionRow(content, L["Walkup lines from"],
        L["Leaves out walkup lines about events from later expansions, so a dwarf "
        .. "in a Classic-era world isn't mourning a dam that hasn't burst yet. "
        .. "|cffffd200Match this client|r uses Classic on Classic Era and WoW: "
        .. "Forever, each Classic flavor's own expansion, and everything on Retail."])
    Compat.PlaceRow(V.walkupEraRow, V.walkupCheck.row, content)
    V.walkupEraDropdown = Compat.CreateDropdown(content, 240)
    V.walkupEraRow:Attach(V.walkupEraDropdown, 240)
    if ns.Walkup then
        local items = { { text = L["Match this client"], value = "auto" } }
        for i, name in ipairs(ns.Walkup.ERAS) do items[#items + 1] = { text = name, value = i } end
        V.walkupEraDropdown:SetItems(items)
    end
    V.walkupEraDropdown.onSelect = function(value)
        if ns.Walkup then ns.Walkup.SetEra(value) end
        V.RefreshGeneral()
    end

    panel._lastChild = V.walkupEraRow
    layoutMainWidgetLock()

    panel.refresh = V.RefreshGeneral
    panel:SetScript("OnShow", V.RefreshGeneral)
    return panel
end

--=========================================================================--
--  Chat Channels panel
--  Everything about the chat pipeline itself, split by the two directions it
--  runs in: what leaves your keyboard, and what arrives in your window. These
--  settings were previously spread across the main panel (channels, tag
--  fluency, the instance pause) and the language list (decode style, output
--  window), where neither group had anything to do with its neighbours.
--=========================================================================--
local function BuildChatPanel()
    chatPanel = Compat.CreateOptionsPanel("TonguesOfAzerothChatOptions")
    chatPanel.name = L["Chat Channels"]
    chatPanel.parent = mainPanel.name

    local content = Compat.CreateScrollContent(chatPanel, 700)

    local title = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(L["Chat Channels"])

    local subtitle = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    subtitle:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    subtitle:SetJustifyH("LEFT")
    subtitle:SetText(L["Where you speak in character, and how names and languages are colored in your chat window."])
    chatPanel.pageInfo = Compat.Collapse(subtitle)

    --------------------------------------------------------------------
    -- When you speak
    --------------------------------------------------------------------
    local speakHeader = sectionHeader(content, L["When you speak"])
    speakHeader:SetPoint("TOPLEFT", subtitle, "BOTTOMLEFT", 0, -26)
    infoFor(content, speakHeader, L["The channels you're in character on. Your tongue "
        .. "and your accent both follow this list; anywhere unchecked, you speak plainly."])

    -- An empty line under the heading for the grid to hang from, so the grid
    -- keeps one anchor whatever sits above it.
    local channelHint = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    channelHint:SetPoint("TOPLEFT", speakHeader, "BOTTOMLEFT", 0, -2)
    channelHint:SetText(" ")

    local channelList = ns.CHANNEL_TYPES or {}
    local ROW_H = 24
    local COL2_X = 210
    local half = math.ceil(#channelList / 2)

    for i = 1, #channelList do
        local ch = channelList[i]
        local check = Compat.CreateCheckbox(content, CHANNEL_LABELS[ch] or ch)
        local row, col
        if i <= half then
            row = i - 1
            col = 0
        else
            row = i - half - 1
            col = COL2_X
        end
        check:SetPoint("TOPLEFT", channelHint, "BOTTOMLEFT", col, -6 - row * ROW_H)
        check:SetScript("OnClick", function(self)
            if CH.lockedBy("channels." .. ch) then
                -- Put back what the run says, rather than leaving the box
                -- showing a state the saved variables do not have.
                self:SetChecked(db().channels[ch] and true or false)
                return
            end
            db().channels[ch] = self:GetChecked() and true or false
        end)
        channelChecks[ch] = check
    end

    -- Anchor for whatever follows the two-column channel grid.
    local channelBottom = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    channelBottom:SetPoint("TOPLEFT", channelHint, "BOTTOMLEFT", 0, -10 - half * ROW_H)
    channelBottom:SetText(" ")

    namesCheck = Compat.CheckRow(content, L["Leave player names readable"], function()
        return L["Names pass through untranslated, the way a real language treats a "
            .. "proper noun, so someone can tell they're being addressed even "
            .. "when they can't read the rest.\n\n"
            .. "|cff999999Recognises people who have spoken near you, your group, guild and "
            .. "friends, and whoever you target. A name only counts when you "
            .. "capitalise it, so ordinary words keep translating.|r"]
            .. (ns.Names and ("\n\n|cff999999" .. string.format(L["%d name(s) remembered right now."],
                ns.Names.Count()) .. "|r") or "")
    end)
    Compat.PlaceRow(namesCheck.row, channelBottom, content, 0, 4)
    namesCheck:SetScript("OnClick", function(self)
        db().protectNames = self:GetChecked() and true or false
        RefreshChat()
        refreshPreview()
    end)

    -- Indented because it only means anything while the box above is ticked.
    nameColorCheck = Compat.CheckRow(content, L["Color those names in your chat window"], function()
        return string.format(L["A name that came through untranslated and a word your fluency "
            .. "happened to leave in English look identical. Coloring the "
            .. "names says which is which.\n\n"
            .. "Class color when the class is known -- from your group, guild, "
            .. "friends or whoever you've targeted -- and |cff%sgold|r "
            .. "otherwise.\n\n|cff999999Only your own chat window is painted. Nothing "
            .. "is added to the message other people receive.|r"],
            ns.Colors and ns.Colors.NameHex() or "ffd100")
    end)
    Compat.PlaceRow(nameColorCheck.row, namesCheck.row, content, 20)
    nameColorCheck:SetScript("OnClick", function(self)
        db().colorNames = self:GetChecked() and true or false
        refreshPreview()
    end)

    -- Chat colors. They were next to the language list, on the grounds that the
    -- per-language swatches live on its rows -- but a swatch picks *which*
    -- color a tongue gets, and these three decide whether any color reaches the
    -- chat window at all. That is a question about the window, so it is asked
    -- here. Labels are kept short so the three sit on one line; the detail
    -- lives in the tooltips.
    local function colorCheck(label, tip, get, set)
        local cb = Compat.CheckRow(content, label, tip)
        cb:SetScript("OnClick", function(self)
            if ns.Colors then set(self:GetChecked() and true or false) end
            if ns.OnSettingsChanged then ns.OnSettingsChanged() end
        end)
        cb._get = get
        return cb
    end

    colorTagCheck = colorCheck(L["Color tags"],
        L["Paint the [Language] tag in that tongue's color, so you can tell Demonic from Old God at a glance -- including on lines you can't read yet.\n\nOn its own this colors the tag and nothing else: the words underneath stay the channel's own color, the same as every other language in the window. \"Tint all speech\" is what extends it to the sentence."],
        function() return ns.Colors and ns.Colors.TagsEnabled() end,
        function(v) ns.Colors.SetTagsEnabled(v) end)
    local colorHeader = sectionHeader(content, L["Colors"])
    colorHeader:SetPoint("TOPLEFT", nameColorCheck.row, "BOTTOMLEFT", -20, -26)
    infoFor(content, colorHeader, L["Which color each tongue gets is set on its own "
        .. "row, under |cffffd200Languages|r. These decide whether any color reaches "
        .. "your chat window at all."])
    Compat.PlaceRow(colorTagCheck.row, colorHeader, content, 0, 8)

    -- "Tint all speech" rather than "Tint speech". The old label read as "tint
    -- the speech part of the line", which is exactly what it does not do: with
    -- it on, a tagged line is painted end to end, tag and sentence together.
    -- That got reported as a bug twice by somebody who had ticked it while
    -- testing and then read it as a colour fault rather than as the setting
    -- doing its job. "All" is the word that was missing.
    colorSpeechCheck = colorCheck(L["Tint all speech"],
        L["Color the spoken words as well as the tag, so a line in a tongue arrives painted end to end.\n\nOff by default -- the tag alone marks the language without repainting whole conversations, and leaving the words in the channel's own color is what makes Glyphic's languages look like the game's.\n\nIndependent of \"Color tags\": either can be on without the other."],
        function() return ns.Colors and ns.Colors.SpeechEnabled() end,
        function(v) ns.Colors.SetSpeechEnabled(v) end)
    Compat.PlaceRow(colorSpeechCheck.row, colorTagCheck.row, content)

    colorRealCheck = colorCheck(L["Tint in-game languages"],
        L["Also color WoW's own languages from players who don't run the addon. Off by default: nearly all chat is Common or your faction's tongue, so this tints most of the window rather than picking anything out of it."],
        function() return ns.Colors and ns.Colors.RealLanguagesEnabled() end,
        function(v) ns.Colors.SetRealLanguagesEnabled(v) end)
    Compat.PlaceRow(colorRealCheck.row, colorSpeechCheck.row, content)

    chatPanel._lastChild = colorRealCheck.row
    chatPanel.refresh = RefreshChat
    chatPanel:SetScript("OnShow", RefreshChat)
end

--=========================================================================--
--  Settings > Advanced
--  Settings that change how the machinery behaves rather than how you sound,
--  each with a default that is right for nearly everyone. Nothing that
--  shapes your voice goes here: a player has to be able to find everything
--  they would want to change without opening this page.
--=========================================================================--
--  Settings: Reserved Words
--=========================================================================--
-- The player's own lists of words to leave alone, one for the tongue and one
-- for the accent. Applied before a line is sent, so everyone reads them as
-- typed. See ns.StashKeptWords.
function V.BuildReserved()
    local panel = Compat.CreateOptionsPanel("GlyphicReservedOptions")
    panel.name = L["Reserved Words"]
    local content = Compat.CreateScrollContent(panel, 300)

    local title = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(L["Reserved Words"])
    panel.pageInfo = L["Words you always say your own way. Separate them with commas; "
        .. "capitals don't matter, and a phrase counts as one entry. Your lines go out "
        .. "with these words as typed, so everyone reads them that way."]

    local lang = V.KeepWordsBox(content, title, 0, L["Language"],
        L["Words and names your tongue never translates, e.g. "
        .. "|cffffd200Thrall, Light's Hope, Stormwind|r. They stay English, and "
        .. "still take your accent unless they are listed below too."],
        function() return db().keepWords end,
        function(text) db().keepWords = text end)

    local accent = V.KeepWordsBox(content, lang, -6, L["Accent"],
        L["Words your accent never respells, e.g. |cffffd200you, the, Thrall|r."],
        function() return db().accent.keepWords end,
        function(text) db().accent.keepWords = text end)

    panel._lastChild = accent
    local function refresh()
        lang.refresh()
        accent.refresh()
    end
    panel.refresh = refresh
    panel:SetScript("OnShow", refresh)
    return panel
end

--=========================================================================--
--  Typing Indicator panel
--=========================================================================--
-- A slider in a settings row: the value on the left, the bar at the right edge.
function V.SliderRow(content, label, info, key, suffix)
    local T = ns.Typing
    local s = T.SETTINGS[key]
    local row = Compat.OptionRow(content, label, info)
    local holder = CreateFrame("Frame", nil, row)
    holder:SetSize(230, 20)
    row:Attach(holder, 230)
    local slider = Compat.CreateSlider(holder, s.min, s.max, 1)
    slider:SetPoint("RIGHT", holder, "RIGHT", -6, 0)
    slider:SetWidth(170)
    slider.valueText:ClearAllPoints()
    slider.valueText:SetPoint("RIGHT", slider, "LEFT", -10, 0)
    slider:SetScript("OnValueChanged", function(self, value)
        value = math.floor(value + 0.5)
        self.valueText:SetText(value .. (suffix or ""))
        if not row.refreshing and T.Get(key) ~= value then T.Set(key, value) end
    end)
    function row.refresh()
        row.refreshing = true
        slider:SetValue(T.Get(key))
        slider.valueText:SetText(T.Get(key) .. (suffix or ""))
        row.refreshing = false
    end
    row.slider = slider
    return row
end

function V.ChoiceRow(content, label, info, key, onSelect)
    local T = ns.Typing
    local options = key == "show" and T.SHOW_OPTIONS or T.SETTINGS[key].options
    local row = Compat.OptionRow(content, label, info)
    local dd = Compat.CreateDropdown(content, 200)
    row:Attach(dd, 200)
    dd:SetItems(options)
    dd.onSelect = function(value)
        if key == "show" then T.SetShow(value) else T.Set(key, value) end
        if onSelect then onSelect() end
    end
    function row.refresh()
        local v = key == "show" and T.GetShow() or T.Get(key)
        for _, o in ipairs(options) do
            if o.value == v then dd:SetSelected(o.value, o.text) end
        end
    end
    row.dropdown = dd
    return row
end

function V.BuildTyping()
    local T = ns.Typing
    local panel = Compat.CreateOptionsPanel("GlyphicTypingOptions")
    panel.name = L["Typing Indicator"]
    V.typingPanel = panel
    local content = Compat.CreateScrollContent(panel, 700)
    local rows = {}

    local title = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(L["Typing Indicator"])
    panel.pageInfo = L["Shows when another Glyphic user nearby is in the middle of writing, "
        .. "so you know to wait for them. Only the fact that someone is typing is sent, "
        .. "never the words."]
    if not T then return panel end

    local function refresh()
        if V.typingShareCheck then
            V.typingShareCheck:SetChecked(T.Sharing())
            V.typingGroupCheck:SetChecked(T.Get("groupShare") and true or false)
            V.typingLockCheck:SetChecked(T.Get("locked") and true or false)
            if V.typingGroupCheck.SetEnabled then V.typingGroupCheck:SetEnabled(T.Sharing()) end
        end
        for _, row in ipairs(rows) do row.refresh() end
        if V.typingSwatch then
            local r, g, b = T.GetColor()
            Compat.SolidTexture(V.typingSwatch.icon, r, g, b, 1)
            local custom = T.Get("nameColor") == "custom"
            V.typingSwatch:SetEnabled(custom)
            V.typingSwatch:SetAlpha(custom and 1 or 0.4)
        end
        V.sizePage(panel)
    end
    ns.RefreshTypingPanel = refresh
    local function add(row) rows[#rows + 1] = row; return row end

    --  Sharing ---------------------------------------------------------------
    local shareHeader = sectionHeader(content, L["Sharing"])
    shareHeader:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -26)
    V.typingShareCheck = Compat.CheckRow(content, L["Let others see when you're typing"],
        L["While you type in /say, /emote or /yell, other Glyphic users within about "
        .. "40 yards see that you are. Never for whispers, guild chat or slash commands."])
    Compat.PlaceRow(V.typingShareCheck.row, shareHeader, content, 0, 8)
    V.typingShareCheck:SetScript("OnClick", function(self)
        T.SetSharing(self:GetChecked())
        refresh()
    end)
    V.typingGroupCheck = Compat.CheckRow(content, L["Also in party and raid chat"],
        L["Your group sees you typing in party, raid or instance chat, wherever they are."])
    Compat.PlaceRow(V.typingGroupCheck.row, V.typingShareCheck.row, content, 20)
    V.typingGroupCheck:SetScript("OnClick", function(self)
        T.Set("groupShare", self:GetChecked())
    end)

    --  Showing ---------------------------------------------------------------
    local showHeader = sectionHeader(content, L["Showing"])
    showHeader:SetPoint("TOPLEFT", V.typingGroupCheck.row, "BOTTOMLEFT", -20, -20)
    local showRow = add(V.ChoiceRow(content, L["Show who's typing"],
        L["|cffffd200Above nameplates|r needs friendly nameplates switched on in the "
        .. "game's own settings."], "show"))
    Compat.PlaceRow(showRow, showHeader, content, 0, 8)
    local colorRow = add(V.ChoiceRow(content, L["Name colour"],
        L["|cffffd200Chat colour|r matches the channel they're typing in. "
        .. "|cffffd200Class colour|r needs Glyphic to have seen their class, so "
        .. "strangers fall back to the chat colour."], "nameColor", refresh))
    Compat.PlaceRow(colorRow, showRow, content)

    local swatchRow = Compat.OptionRow(content, L["Your colour"],
        L["Used when Name colour is set to |cffffd200One colour|r."])
    Compat.PlaceRow(swatchRow, colorRow, content)
    local swatch = CreateFrame("Button", nil, swatchRow)
    Compat.IconButton(swatch, nil, 24)
    swatchRow:Attach(swatch, 24)
    V.typingSwatch = swatch
    swatch:SetScript("OnClick", function()
        local r, g, b = T.GetColor()
        local opened = Compat.ShowColorPicker({
            r = r, g = g, b = b,
            onChange = function(nr, ng, nb) T.SetColor(nr, ng, nb); refresh() end,
            onCancel = function(or_, og, ob) T.SetColor(or_, og, ob); refresh() end,
        })
        if not opened and ns.Print then ns.Print(L["No colour picker on this client."]) end
    end)

    --  Floating list -----------------------------------------------------------
    local listHeader = sectionHeader(content, L["Floating list"])
    listHeader:SetPoint("TOPLEFT", swatchRow, "BOTTOMLEFT", 0, -20)
    local bgRow = add(V.ChoiceRow(content, L["Background"], nil, "background"))
    Compat.PlaceRow(bgRow, listHeader, content, 0, 8)
    local alphaRow = add(V.SliderRow(content, L["Background opacity"], nil, "bgAlpha", "%"))
    Compat.PlaceRow(alphaRow, bgRow, content)
    local sizeRow = add(V.SliderRow(content, L["Text size"], nil, "fontSize"))
    Compat.PlaceRow(sizeRow, alphaRow, content)
    V.typingLockCheck = Compat.CheckRow(content, L["Lock the list in place"])
    Compat.PlaceRow(V.typingLockCheck.row, sizeRow, content)
    V.typingLockCheck:SetScript("OnClick", function(self)
        T.Set("locked", self:GetChecked())
    end)

    local posRow = Compat.OptionRow(content, L["Position"],
        L["|cffffd200Preview|r shows the list with two made-up typists for ten "
        .. "seconds, so you can see your settings and drag it where you want it."])
    Compat.PlaceRow(posRow, V.typingLockCheck.row, content)
    local buttons = CreateFrame("Frame", nil, posRow)
    buttons:SetSize(206, 22)
    posRow:Attach(buttons, 206)
    local resetBtn = CreateFrame("Button", nil, buttons, "UIPanelButtonTemplate")
    resetBtn:SetSize(100, 22)
    Compat.FitTemplateButton(resetBtn)
    resetBtn:SetPoint("RIGHT", buttons, "RIGHT", 0, 0)
    resetBtn:SetText(L["Reset"])
    resetBtn:SetScript("OnClick", function() T.ResetPosition(); T.Preview() end)
    local previewBtn = CreateFrame("Button", nil, buttons, "UIPanelButtonTemplate")
    previewBtn:SetSize(100, 22)
    Compat.FitTemplateButton(previewBtn)
    previewBtn:SetPoint("RIGHT", resetBtn, "LEFT", -6, 0)
    previewBtn:SetText(L["Preview"])
    previewBtn:SetScript("OnClick", function() T.Preview() end)
    V.typingPreviewButton, V.typingResetButton = previewBtn, resetBtn

    --  Nameplates ------------------------------------------------------------
    local plateHeader = sectionHeader(content, L["Nameplates"])
    plateHeader:SetPoint("TOPLEFT", posRow, "BOTTOMLEFT", 0, -20)
    local plateTextRow = add(V.ChoiceRow(content, L["Label"], nil, "plateText"))
    Compat.PlaceRow(plateTextRow, plateHeader, content, 0, 8)
    local plateSizeRow = add(V.SliderRow(content, L["Text size"], nil, "plateSize"))
    Compat.PlaceRow(plateSizeRow, plateTextRow, content)
    local offsetRow = add(V.SliderRow(content, L["Height above the nameplate"], nil, "plateOffset"))
    Compat.PlaceRow(offsetRow, plateSizeRow, content)

    panel._lastChild = offsetRow
    panel.refresh = refresh
    panel:SetScript("OnShow", refresh)
    return panel
end

--=========================================================================--
function V.BuildAdvanced()
    local panel = Compat.CreateOptionsPanel("GlyphicAdvancedOptions")
    panel.name = L["Advanced"]
    V.advancedPanel = panel
    local content = Compat.CreateScrollContent(panel, 500)

    local title = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(L["Advanced"])

    local speakHeader = sectionHeader(content, L["When you speak"])
    speakHeader:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -26)

    V.sendTagCheck = Compat.CheckRow(content, L["Send the [Language] tag"],
        L["Starts each line that has foreign words in it with the tongues it uses, "
        .. "such as [Thalassian]. Untick it to send the words alone. Other Glyphic "
        .. "players fluent in the tongue still read the line, but lose its colour, and "
        .. "those who know only some of it can't decode any of it."])
    Compat.PlaceRow(V.sendTagCheck.row, speakHeader, content, 0, 8)
    V.sendTagCheck:SetScript("OnClick", function(self)
        db().sendTags = self:GetChecked() and true or false
        if fluencyCheck and fluencyCheck.SetEnabled then fluencyCheck:SetEnabled(db().sendTags) end
        refreshPreview()
    end)

    fluencyCheck = Compat.CheckRow(content, L["Show your fluency in the [Language] tag"],
        L["Adds how well you speak the tongue to the tag everyone sees: "
        .. "[Partial Orcish] instead of [Orcish]."])
    Compat.PlaceRow(fluencyCheck.row, V.sendTagCheck.row, content)
    fluencyCheck:SetScript("OnClick", function(self)
        db().tagFluency = self:GetChecked() and true or false
        refreshPreview()
    end)

    -- The instance restriction is a Blizzard limitation, not an addon bug, and
    -- it is said behind the switch it explains rather than printed under it.
    autoDisableCheck = Compat.CheckRow(content, L["Pause translation during instances"],
        L["|cffffd200Heads-up:|r During boss fights Blizzard blocks addons from reading "
        .. "chat, so Glyphic can't translate or decode inside instances either way. "
        .. "This is a game restriction, not a bug. Accents are unaffected and keep "
        .. "working there."])
    Compat.PlaceRow(autoDisableCheck.row, fluencyCheck.row, content)
    autoDisableCheck:SetScript("OnClick", function(self)
        db().autoDisableInInstances = self:GetChecked() and true or false
        -- Apply immediately if we're already inside an instance.
        if ns.RefreshInstanceState then ns.RefreshInstanceState() end
    end)

    V.gameTongueCheck = Compat.CheckRow(content, L["Leave the game's own languages alone"],
        L["When you pick a language other than Common or Orcish in the game's chat "
        .. "language menu, such as Dwarvish, your line goes out exactly as you typed "
        .. "it, with no Glyphic language or accent. The game garbles it itself for "
        .. "anyone who doesn't speak it."])
    Compat.PlaceRow(V.gameTongueCheck.row, autoDisableCheck.row, content)
    V.gameTongueCheck:SetScript("OnClick", function(self)
        db().yieldToGameTongues = self:GetChecked() and true or false
    end)

    local listenHeader = sectionHeader(content, L["When you listen"])
    listenHeader:SetPoint("TOPLEFT", V.gameTongueCheck.row, "BOTTOMLEFT", 0, -26)

    local DROP_W = 240
    local styleRow = Compat.OptionRow(content, L["Decode display style"],
        L["How a tongue you understand is shown to you once it's decoded. Which "
        .. "languages you understand is set under |cffffd200Languages|r."])
    Compat.PlaceRow(styleRow, listenHeader, content, 0, 8)
    decodeStyleDropdown = Compat.CreateDropdown(content, DROP_W)
    styleRow:Attach(decodeStyleDropdown, DROP_W)
    local styleItems = {}
    for i = 1, #DECODE_STYLES do
        styleItems[i] = { text = DECODE_STYLES[i].name, value = DECODE_STYLES[i].id }
    end
    decodeStyleDropdown:SetItems(styleItems)
    decodeStyleDropdown.onSelect = function(value)
        db().decodeStyle = value
    end

    local outputRow = Compat.OptionRow(content, L["Show translations in"],
        L["Which chat window a decoded line is printed to."])
    Compat.PlaceRow(outputRow, styleRow, content)
    outputDropdown = Compat.CreateDropdown(content, DROP_W)
    outputRow:Attach(outputDropdown, DROP_W)
    outputDropdown:SetItems(outputItems())
    outputDropdown.onSelect = function(value)
        db().outputFrame = value
        outputDropdown:SetSelected(value, outputWindowLabel(value))
    end

    local hideRow = Compat.OptionRow(content, L["Hide [Language] tags"],
        L["Shows Glyphic speech without its [Language] tag in your own chat windows, "
        .. "on your own lines only or on everyone's. Only you see the difference: "
        .. "your lines still go out tagged unless you untick |cffffd200Send the "
        .. "[Language] tag|r above. With the tag gone its colour goes too; "
        .. "|cffffd200Tint all speech|r on Chat Channels colours the words instead."])
    Compat.PlaceRow(hideRow, outputRow, content)
    V.hideTagDropdown = Compat.CreateDropdown(content, DROP_W)
    hideRow:Attach(V.hideTagDropdown, DROP_W)
    V.HIDE_TAG_LABELS = { off = L["Never"], mine = L["On my own lines"], all = L["On everyone's lines"] }
    V.hideTagDropdown:SetItems({
        { text = V.HIDE_TAG_LABELS.off,  value = "off" },
        { text = V.HIDE_TAG_LABELS.mine, value = "mine" },
        { text = V.HIDE_TAG_LABELS.all,  value = "all" },
    })
    V.hideTagDropdown.onSelect = function(value)
        db().hideTags = value
        V.hideTagDropdown:SetSelected(value, V.HIDE_TAG_LABELS[value])
    end

    panel._lastChild = hideRow
    panel.refresh = V.RefreshAdvanced
    panel:SetScript("OnShow", V.RefreshAdvanced)
    return panel
end

-- Small square icon button with a tooltip: the check and circle-slash pair used
-- on the language rows, and on a phrase row while it is being reworded. Shared
-- so that accepting a change looks the same everywhere it can be accepted.
-- 26 rather than 24 by default: the socket spends a quarter of its width on
-- the frame now, so the icon inside a 24px button came out at 18 and the
-- check and the cross stopped being tellable apart at a glance.
--
-- No tint. The socket used to be coloured to match whatever the button did,
-- which put a red metal frame beside a green one beside the plain one on
-- the colour swatch, and read as three different kinds of control rather
-- than three of the same kind holding different things. The game does not
-- colour its slots either. What the button does is in the icon.
local function iconButton(parent, tex, tip, size)
    local btn = CreateFrame("Button", nil, parent)
    Compat.IconButton(btn, tex, size or 26)
    if tip then
        btn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(tip, 1, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    return btn
end

-- A matched pair, from one of the game's own sets, which is the whole
-- reason for choosing these two. The yes used to be this check and the no
-- used to be the group-loot pass button: a bold red disc that fills its
-- file edge to edge, against a check that sits in a third of padding. Drawn
-- at the same size they came out looking like two different controls, with
-- the red one swallowing the socket it was supposed to be sitting in. Both
-- halves of a ready check have the same silhouette and the same margins, so
-- they match by construction rather than by a pair of fudge factors.
local ICON_ACCEPT = "Interface\\RAIDFRAME\\ReadyCheck-Ready"
local ICON_DISCARD = "Interface\\RAIDFRAME\\ReadyCheck-NotReady"

local function BuildLearnedPanel()
    learnedPanel = Compat.CreateOptionsPanel("TonguesOfAzerothLearnedOptions")
    -- "Learned Languages", then "Languages & Fluency" while it also carried
    -- the speaking controls. Those are on the landing page now, and the page
    -- list down the left wants short names, so it is the list of languages
    -- and is called that.
    learnedPanel.name = L["Languages"]

    -- This panel outgrew the window. It now carries two dropdowns, five
    -- checkboxes, a live preview and a row for every language you know, and on
    -- a character with a few tongues the bottom of the list was simply off the
    -- bottom of the options frame with no way to reach it.
    --
    -- So the whole thing scrolls, the same way the other four panels already
    -- do, and the list in the middle stopped being a scroll region of its own.
    -- Nesting them would fight over the mouse wheel -- it goes to whichever
    -- frame is under the cursor, so passing over the list would silently stop
    -- moving the page -- and two scrollbars for one panel is its own answer.
    local content = Compat.CreateScrollContent(learnedPanel, 900)
    learnedContent = content

    local title = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(L["Languages"])

    local subtitle = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    subtitle:SetPoint("RIGHT", content, "RIGHT", -32, 0)
    subtitle:SetJustifyH("LEFT")
    subtitle:SetText(L["How fluently you speak each tongue, and the color it reads in. |cffffd200Drag the handle|r on a bar to set fluency; |cffffd200star|r a language to keep it near the top. The tongue you're speaking is always the first row. Which one that is, and your native dialect, are on |cffffd200IC Speech|r."])
    learnedPanel.pageInfo = Compat.Collapse(subtitle)

    -- The readout and the preview stay here as well as on the landing page:
    -- dragging a fluency bar and watching the line change is how a fluency
    -- gets set, and that only works with both on screen at once.
    --
    -- The summary shares the header's line rather than taking another, so the
    -- block costs the language list as little height as possible.
    local voiceLabel = sectionHeader(content, L["Your voice"], 32)
    voiceLabel:SetPoint("TOPLEFT", subtitle, "BOTTOMLEFT", 0, -26)

    voiceText = content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    voiceText:SetPoint("LEFT", voiceLabel, "RIGHT", 10, 0)
    voiceText:SetJustifyH("LEFT")

    infoFor(content, voiceText, L["Drag a handle below to change "
        .. "how much of a tongue comes through. Your accent is under "
        .. "|cffffd200Accents|r."])

    -- What is left on this line is the warning, not the instruction: being
    -- out of character means none of the dials below are reaching your chat,
    -- which is the one thing here you need told without asking. The rest
    -- went behind the icon above.
    voiceHint = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    voiceHint:SetPoint("TOPLEFT", voiceLabel, "BOTTOMLEFT", 0, -6)
    voiceHint:SetPoint("RIGHT", content, "RIGHT", -32, 0)
    voiceHint:SetJustifyH("LEFT")

    local previewLabel = content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    previewLabel:SetPoint("TOPLEFT", voiceHint, "BOTTOMLEFT", 0, -10)
    previewLabel:SetText(L["Preview"])

    previewInput = CreateFrame("EditBox", "TonguesOfAzerothPreviewInput", content, "InputBoxTemplate")
    previewInput:SetPoint("LEFT", previewLabel, "RIGHT", 12, 0)
    previewInput:SetPoint("RIGHT", content, "RIGHT", -36, 0)
    previewInput:SetHeight(20)
    previewInput:SetAutoFocus(false)
    previewInput:SetText(SAMPLE)
    previewInput:SetScript("OnTextChanged", refreshPreview)
    previewInput:SetScript("OnEnterPressed", previewInput.ClearFocus)
    previewInput:SetScript("OnEscapePressed", previewInput.ClearFocus)

    previewOutput = content:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    previewOutput:SetPoint("TOPLEFT", previewLabel, "BOTTOMLEFT", 0, -8)
    previewOutput:SetPoint("RIGHT", content, "RIGHT", -32, 0)
    previewOutput:SetJustifyH("LEFT")
    previewOutput:SetHeight(32)
    previewOutput:SetSpacing(2)

    local langLabel = sectionHeader(content, L["Your languages"], 32)
    langLabel:SetPoint("TOPLEFT", previewOutput, "BOTTOMLEFT", 0, -24)

    local langInfo = infoFor(content, langLabel, L["Fluency is how fully you speak "
        .. "a tongue -- build it by hearing it, in the Language Trainer, or with "
        .. "the buttons above. Decoding only works on text produced by Glyphic."])

    -- Bulk "Learn all" / "Reset all" buttons on the list header row, both gated
    -- behind a confirmation.
    -- The two coloured edges are gone with the plate they were drawn on. The
    -- warning these needed was never the border anyway -- both have carried a
    -- confirmation dialog since they were written, and that is the part that
    -- actually stops a misclick.
    local function textButton(parent, w, label)
        local b = CreateFrame("Button", nil, parent)
        Compat.PanelButton(b, label, w, 22, "GameFontNormalSmall")
        b.label = b.text
        return b
    end

    local learnAllBtn = textButton(content, 84, L["Learn all"])
    learnAllBtn:SetPoint("LEFT", langInfo, "RIGHT", 14, 0)
    learnAllBtn:SetScript("OnClick", function()
        Compat.ShowConfirm({
            text = L["Become fully fluent in ALL languages?\n\nThis instantly sets every language to 100% -- you'll speak and understand all of them perfectly."],
            onAccept = function() if ns.MakeAllFluent then ns.MakeAllFluent() end end,
        })
    end)

    local resetAllBtn = textButton(content, 84, L["Reset all"])
    resetAllBtn:SetPoint("LEFT", learnAllBtn, "RIGHT", 8, 0)
    resetAllBtn:SetScript("OnClick", function()
        Compat.ShowConfirm({
            text = L["Reset ALL languages to 0%?\n\nThis wipes your fluency and every word you've unlocked across all tongues. This cannot be undone."],
            onAccept = function() if ns.ResetAllFluency then ns.ResetAllFluency() end end,
        })
    end)

    -- Single-column list: each row is a language with its fluency bar and two
    -- icon buttons -- a check (make fully fluent) and a cross (reset to 0%),
    -- both behind a confirmation.
    local ROW_H = 38
    learnedRowH = ROW_H

    -- Thirty rather than twenty-six. The socket spends a quarter of its
    -- width on the frame, so at twenty-six the metal came out as a dark
    -- outline rather than as a slot with something in it, and the icon
    -- inside was small enough that the check and the cross took a moment to
    -- tell apart. The row is thirty-eight tall, so the height was never the
    -- constraint -- the fluency bar beside them is, and it gives up the
    -- twelve pixels.
    local ROW_ICON = 30
    -- Three sockets, the two gaps between them and the margin off the right
    -- edge. Worked out rather than written down, because the last time
    -- these were two separate numbers they disagreed.
    local ROW_TAIL = ROW_ICON * 3 + 8 * 2 + 6
    -- The list used to be 560 wide inside a narrower scroll frame, which
    -- clipped the right-hand end of every row. Nothing clips it now, so it is
    -- the width actually available: the panel's content, less the indent it
    -- starts at and the margin the footer keeps.
    local CHILD_W = 516

    -- A plain frame, not a scroll region. The height is reflowLearnedRows's,
    -- and it has to be non-zero from the start or nothing parented to it draws
    -- at all; the footer below follows it down as it grows.
    local child = CreateFrame("Frame", "TonguesOfAzerothLearnedList", content)
    child:SetHeight(ROW_H)
    child:SetPoint("TOPLEFT", langLabel, "BOTTOMLEFT", 0, -6)
    child:SetPoint("RIGHT", content, "RIGHT", -28, 0)
    learnedChild = child

    -- The list is the last thing on the page now, so it is what the page is
    -- measured against. The footer that used to do that job said the same
    -- thing twice over for anyone who had read this far, and it is on the
    -- heading's icon instead.
    learnedPanel._lastChild = child

    -- One row per primary language; sub-languages share their parent's word set
    -- (and fluency), so the parent covers them. Rows for tongues your race
    -- natively speaks are hidden and re-flowed in RefreshLearned.
    --
    -- Kept as a function rather than a loop so a language registered *after*
    -- this panel was built can still get one. Creating a tongue on the Create
    -- Language panel has to produce a full citizen here -- fluency bar, color
    -- swatch, star -- not just a new line in the Speaking dropdown.
    makeLearnedRow = function(entry)
        local rowF = CreateFrame("Frame", nil, child)
        rowF:SetSize(CHILD_W, ROW_H)
        -- Placeholder anchor; reflowLearnedRows sets the real position and this
        -- row's place in the order every refresh.
        rowF:SetPoint("TOPLEFT", child, "TOPLEFT", 0, 0)

        -- Favorite star, at the head of the row where it marks the row rather
        -- than acting on it. It used to live on the Speaking dropdown's rows,
        -- which put the one control for curating a shortlist inside the long
        -- list the shortlist exists to shorten: you had to go hunting through
        -- seventy entries to mark the handful that would have saved you the
        -- hunt. Here it sits beside the fluency and the color, with the rest of
        -- what you set per language.
        local star = CreateFrame("Button", nil, rowF)
        star:SetSize(18, 18)
        star:SetPoint("TOPLEFT", rowF, "TOPLEFT", 2, -2)
        star.tex = star:CreateTexture(nil, "ARTWORK")
        star.tex:SetAllPoints()
        local starHL = star:CreateTexture(nil, "HIGHLIGHT"); starHL:SetAllPoints()
        Compat.SolidTexture(starHL, 1, 1, 1, 0.25)
        star:SetScript("OnClick", function()
            if ns.ToggleFavorite then ns.ToggleFavorite(entry.id) end
            if ns.OnSettingsChanged then ns.OnSettingsChanged() else RefreshLearned() end
        end)
        star._toaTooltip = true
        star:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(entry.name, 1, 1, 1)
            local on = ns.IsFavorite and ns.IsFavorite(entry.id)
            GameTooltip:AddLine(on and L["A favorite. Sorted to the top of this list and of the Speaking dropdown, and included when you cycle languages."]
                or L["Favorite it to sort it to the top of this list and of the Speaking dropdown, and to cycle to it with the next/previous language keybinds."],
                0.8, 0.8, 0.8, true)
            GameTooltip:Show()
        end)
        star:SetScript("OnLeave", function() GameTooltip:Hide() end)
        learnedStars[entry.id] = star

        local name = rowF:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        name:SetPoint("TOPLEFT", star, "TOPRIGHT", 6, -1)
        -- A tongue with dialects names them here, greyed, because this row is
        -- the only control they have. They share their parent's fluency, colour
        -- and understood box by design, so there is nothing to put in a row of
        -- their own -- but until the row said so, the dialects looked like
        -- languages you could speak and could never learn to read.
        local dialects = Language.DialectsOf and Language.DialectsOf(entry.id)
        name:SetText(learnedRowLabel(entry.id))

        -- Reset (cross) + Make Fluent (check) icons, vertically centered.
        local resetBtn = iconButton(rowF, ICON_DISCARD,
            string.format(L["Reset %s to 0%% (wipes fluency)"], entry.name), ROW_ICON)
        resetBtn:SetPoint("RIGHT", rowF, "RIGHT", -6, 0)
        resetBtn:SetScript("OnClick", function()
            Compat.ShowConfirm({
                text = string.format(L["Reset \"%s\" to 0%%?\n\nThis wipes your fluency and any words you've unlocked for it."], entry.name),
                onAccept = function() if ns.ResetLanguageFluency then ns.ResetLanguageFluency(entry.id) end end,
            })
        end)

        -- Color swatch. Left-click opens the picker, right-click restores the
        -- shipped color. Only primary languages get a row here, which lines up
        -- with the palette itself: a sub-dialect inherits its parent's color, so
        -- recoloring Zandali recolors Amani with it. Setting a sub apart is
        -- still possible, just from the slash command.
        -- Built on the same socket as its two neighbours, with the colour
        -- painted onto the icon rather than onto a bare square. Three
        -- controls in a row that are all buttons should look like three
        -- buttons; before this the swatch was a flat rectangle beside two
        -- boxed icons and read as a readout you could not press.
        local swatch = CreateFrame("Button", nil, rowF)
        Compat.IconButton(swatch, nil, ROW_ICON)
        Compat.SolidTexture(swatch.icon, 1, 1, 1, 1)
        swatch.fill = swatch.icon
        swatch:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        swatch:SetScript("OnClick", function(_, button)
            if not ns.Colors then return end
            -- A tongue whose colour is a ramp has nothing to pick. Checked on
            -- the click rather than when the row is built, because Legendspeech
            -- arrives in this list partway through a session -- the Mythic
            -- reward reveals it -- and a row is built once.
            if ns.Colors.IsFixed and ns.Colors.IsFixed(entry.id) then return end
            if button == "RightButton" then
                ns.Colors.Reset(entry.id)
                if ns.OnSettingsChanged then ns.OnSettingsChanged() end
                return
            end
            local r, g, b = ns.Colors.Get(entry.id)
            local opened = Compat.ShowColorPicker({
                r = r, g = g, b = b,
                -- Applied live as the player drags, so chat and the swatch
                -- preview the color before they commit to it.
                onChange = function(nr, ng, nb)
                    ns.Colors.Set(entry.id, nr, ng, nb)
                    if ns.OnSettingsChanged then ns.OnSettingsChanged() end
                end,
                onCancel = function(or_, og, ob)
                    ns.Colors.Set(entry.id, or_, og, ob)
                    if ns.OnSettingsChanged then ns.OnSettingsChanged() end
                end,
            })
            if not opened and ns.Print then
                ns.Print(string.format(L["No color picker on this client -- use "
                    .. "|cffffff00/glyphic color %s <hex>|r instead."], entry.id))
            end
            if ns.OnSettingsChanged then ns.OnSettingsChanged() end
        end)
        swatch._toaTooltip = true
        swatch:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(entry.name, 1, 1, 1)
            if ns.Colors then
                local hex = ns.Colors.Hex(entry.id)
                GameTooltip:AddLine("|cff" .. hex .. hex .. "|r"
                    .. (ns.Colors.IsCustom(entry.id) and L["  (custom)"] or L["  (default)"]), 1, 1, 1)
            end
            if ns.Colors and ns.Colors.IsFixed and ns.Colors.IsFixed(entry.id) then
                GameTooltip:AddLine(L["This one's colour is part of it. Earned, so it"
                    .. " reads the same on everyone's screen."], 0.7, 0.7, 0.7, true)
            else
                GameTooltip:AddLine(L["|cffffffffClick|r  Pick a color"], 1, 1, 1)
                GameTooltip:AddLine(L["|cffffffffRight-click|r  Back to the default"], 1, 1, 1)
            end
            GameTooltip:Show()
        end)
        swatch:SetScript("OnLeave", function() GameTooltip:Hide() end)
        learnedSwatches[entry.id] = swatch

        local fluentBtn = iconButton(rowF, ICON_ACCEPT,
            string.format(L["Make %s fully fluent (100%%)"], entry.name), ROW_ICON)
        fluentBtn:SetPoint("RIGHT", resetBtn, "LEFT", -8, 0)
        swatch:SetPoint("RIGHT", fluentBtn, "LEFT", -8, 0)
        fluentBtn:SetScript("OnClick", function()
            local also = ""
            if dialects and #dialects > 0 then
                also = "\n\n" .. string.format(L["This covers %s, which share its words."],
                    table.concat(dialects, ", "))
            end
            Compat.ShowConfirm({
                text = string.format(L["Become fully fluent in \"%s\"?\n\nThis instantly sets your fluency to 100%% (you'll speak and understand it perfectly).%s"], entry.name, also),
                onAccept = function() if ns.MakeLanguageFluent then ns.MakeLanguageFluent(entry.id) end end,
            })
        end)

        -- Fluency bar beneath the label (left of the buttons). Draggable: this
        -- is the one place fluency is edited now. The front panel used to carry
        -- a fluency slider, which read like a live "how much comes through"
        -- dial but silently overwrote character progress -- so the number lives
        -- here, on the row it belongs to, where dragging it obviously means
        -- "change how well I know THIS language".
        -- Room for the button cluster on the right, plus the star the name
        -- is now indented past on the left.
        local barW = CHILD_W - ROW_TAIL - 38
        local bar = CreateFrame("Frame", nil, rowF)
        bar:SetSize(barW, 8)
        bar:SetPoint("TOPLEFT", name, "BOTTOMLEFT", 0, -3)
        bar:EnableMouse(true)
        -- 8px is too thin to grab; extend the hit area above and below without
        -- growing the drawn bar.
        bar:SetHitRectInsets(0, 0, -5, -5)
        local track = bar:CreateTexture(nil, "BACKGROUND")
        track:SetAllPoints()
        Compat.SolidTexture(track, 1, 1, 1, 0.10)
        local fill = bar:CreateTexture(nil, "ARTWORK")
        fill:SetPoint("TOPLEFT", 0, 0)
        fill:SetPoint("BOTTOMLEFT", 0, 0)
        fill:SetWidth(1)
        Compat.SolidTexture(fill, 0.4, 0.8, 0.4, 1)
        fill:Hide()
        bar.fill = fill
        bar.barW = barW
        learnedBars[entry.id] = bar

        local hover = bar:CreateTexture(nil, "HIGHLIGHT")
        hover:SetAllPoints()
        Compat.SolidTexture(hover, 1, 1, 1, 0.15)

        -- A track with a lit section reads as a progress meter: it reports, it
        -- doesn't invite. The cap is what makes it legible as a slider without
        -- having to hover it for the tooltip -- and it is drawn at every value
        -- including 0%, where the fill is hidden and there would otherwise be
        -- nothing on screen to take hold of.
        --
        -- Taller than the 8px track on purpose, so it reads as sitting on the
        -- bar rather than being part of it -- but only by 3px a side. The bar
        -- clears the name above it by 3px, so a cap much taller than this
        -- crowds the text it belongs to. Well within the hit area
        -- SetHitRectInsets already added, so the cap stays grabbable
        -- everywhere it is visible. Created after the fill: within one draw
        -- layer, later textures sit on top.
        local thumbEdge = bar:CreateTexture(nil, "OVERLAY")
        thumbEdge:SetSize(9, 14)
        thumbEdge:SetPoint("CENTER", bar, "LEFT", 0, 0)
        Compat.SolidTexture(thumbEdge, 0.04, 0.04, 0.06, 1)
        local thumb = bar:CreateTexture(nil, "OVERLAY")
        thumb:SetSize(7, 12)
        thumb:SetPoint("CENTER", thumbEdge, "CENTER")
        Compat.SolidTexture(thumb, 0.80, 0.80, 0.86, 1)
        bar.thumb, bar.thumbEdge = thumb, thumbEdge

        local function litThumb(self, lit)
            if not self.thumb then return end
            if lit then
                Compat.SolidTexture(self.thumb, 1, 1, 1, 1)
            else
                Compat.SolidTexture(self.thumb, 0.80, 0.80, 0.86, 1)
            end
        end

        local function fluencyFromCursor(self)
            local left, scale = self:GetLeft(), self:GetEffectiveScale()
            if not left or not scale or scale == 0 then return end
            local x = (GetCursorPosition() / scale) - left
            local frac = x / (self.barW > 0 and self.barW or 1)
            if frac < 0 then frac = 0 elseif frac > 1 then frac = 1 end
            if ns.SetLanguageFluency then ns.SetLanguageFluency(entry.id, frac) end
            -- The lightweight refresh: this runs once per frame for the length
            -- of a drag, and the full one rebuilds the language dropdown's item
            -- list every time it is called.
            if ns.RefreshFluencyIfShown then
                ns.RefreshFluencyIfShown()
            elseif ns.OnSettingsChanged then
                ns.OnSettingsChanged()
            end
            if GameTooltip:IsOwned(self) then bar:GetScript("OnEnter")(self) end
        end

        bar:SetScript("OnMouseDown", function(self)
            self.dragging = true
            litThumb(self, true)
            fluencyFromCursor(self)
            -- OnUpdate only runs while a drag is in progress; leaving it
            -- attached would tick once per frame per language row.
            self:SetScript("OnUpdate", function(s)
                if s.dragging then fluencyFromCursor(s) else s:SetScript("OnUpdate", nil) end
            end)
        end)
        local function endDrag(self)
            self.dragging = false
            self:SetScript("OnUpdate", nil)
            litThumb(self, self:IsMouseOver())
        end
        bar:SetScript("OnMouseUp", endDrag)
        -- The cursor routinely leaves an 8px bar mid-drag; without this the row
        -- would keep tracking the mouse across the whole panel.
        bar:SetScript("OnHide", endDrag)
        bar:SetScript("OnEnter", function(self)
            litThumb(self, true)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(entry.name, 1, 1, 1)
            GameTooltip:AddLine(string.format(L["Fluency: |cffffd200%d%%|r"], fluencyPct(entry.id)), 1, 1, 1)
            GameTooltip:AddLine(L["How much of this tongue you speak and understand."], 0.8, 0.8, 0.8, true)
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(L["|cffffffffDrag the handle|r  Set fluency"], 1, 1, 1)
            GameTooltip:Show()
        end)
        bar:SetScript("OnLeave", function(self)
            if not self.dragging then litThumb(self, false) end
            GameTooltip:Hide()
        end)

        learnedRows[entry.id] = {
            name = name, bar = bar, fluentBtn = fluentBtn,
            resetBtn = resetBtn, row = rowF,
        }
    end

    -- syncLearnedRows owns learnedOrder, so it does the first pass too.
    syncLearnedRows()

    learnedPanel.refresh = RefreshLearned
    learnedPanel:SetScript("OnShow", RefreshLearned)
end

--=========================================================================--
--  Settings > Immersion
--  Taking understanding away: the game's own languages, NPCs and quests.
--  Its own page because it is a different decision from everything on
--  Languages -- that page sets how well you speak, and this one decides
--  whether the game stops translating for you at all.
--=========================================================================--
function V.BuildImmersion()
    local panel = Compat.CreateOptionsPanel("GlyphicImmersionOptions")
    panel.name = L["Immersion"]
    V.immersionPanel = panel
    local content = Compat.CreateScrollContent(panel, 560)

    local title = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(L["Immersion"])

    local subtitle = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    subtitle:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    subtitle:SetJustifyH("LEFT")
    subtitle:SetText(L["Stop understanding the game's own languages unless Glyphic "
        .. "says you studied them. Everything here is off until you ask for it."])
    panel.pageInfo = Compat.Collapse(subtitle)

    local header = sectionHeader(content, L["Full immersion"])
    header:SetPoint("TOPLEFT", subtitle, "BOTTOMLEFT", 0, -26)

    -- Says what you will see rather than what the switch does internally.
    -- The first version led with "removes your ability to immediately
    -- understand default game languages", which over-promised in one
    -- direction and said nothing about the carve-out a player meets first:
    -- your own speech. Anyone who ticks this and tests it by typing in /say
    -- reads their own words back in plain English and concludes the switch is
    -- broken, which is exactly what happened. Naming that here costs a
    -- sentence and saves the conclusion.
    immersionCheck = Compat.CheckRow(content,
        L["Remove in-game learned languages -- only use Glyphic for languages"],
        L["Other players' speech in the game's own "
        .. "tongues stops arriving pre-translated: you read Common and your "
        .. "racial tongues only as well as your fluency on |cffffd200Languages|r says you do. "
        .. "Your own messages always come back to you as you typed them, so "
        .. "test this on somebody else. General, Trade and custom channels "
        .. "carry no language of their own, so they need the switch below. "
        .. "What you say still reaches players without Glyphic exactly as it "
        .. "does now. Applies to the channels picked under "
        .. "|cffffd200Chat Channels|r."])
    Compat.PlaceRow(immersionCheck.row, header, content, 0, 8)
    immersionCheck:SetScript("OnClick", function(self)
        db().fullImmersion = self:GetChecked() and true or false
        if ns.QuestText then ns.QuestText.Refresh() end
    end)

    -- The hole in everything above: /say and /yell carry a language, so the
    -- client translated them and this addon can take that back. General and
    -- Trade carry none at all, so there is nothing to take and the result is a
    -- world where the stranger next to you is unintelligible and the same
    -- stranger one channel over is not.
    --
    -- Closing it means lending those lines a tongue they never had, which is
    -- why it is asked for by name and off by default. Trade is how a player
    -- finds a group, a summon or a portal, and somebody who ticked the switch
    -- above to make questing strange did not ask to be unable to do that.
    immersionChannelCheck = Compat.CheckRow(content,
        L["Also apply to General, Trade and custom channels"],
        L["The game attaches no language to "
        .. "these channels, so everyone reads everyone there whatever their "
        .. "race. Tick this and they are read as your own faction's tongue "
        .. "instead -- the same one the people around you are speaking. "
        .. "Emotes are left alone either way, since an emote is narration "
        .. "rather than speech. Off by default, because Trade chat is how you "
        .. "find a group. The |cffffd200Mythic|r challenge turns it on and "
        .. "holds it there."])
    Compat.PlaceRow(immersionChannelCheck.row, immersionCheck.row, content, 20)
    immersionChannelCheck:SetScript("OnClick", function(self)
        db().immersionChannels = self:GetChecked() and true or false
    end)

    local npcHeader = sectionHeader(content, L["NPCs and quests"])
    npcHeader:SetPoint("TOPLEFT", immersionChannelCheck.row, "BOTTOMLEFT", -20, -26)

    immersionNPCCheck = Compat.CheckRow(content, L["Include all NPC text and speech"],
        L["Anything an NPC says out loud -- boss "
        .. "callouts, emotes, yells and greetings -- in whatever tongue its race "
        .. "would use, instead of arriving already translated for you."])
    Compat.PlaceRow(immersionNPCCheck.row, npcHeader, content, 0, 8)
    immersionNPCCheck:SetScript("OnClick", function(self)
        db().immersionNPCs = self:GetChecked() and true or false
        if ns.QuestText then ns.QuestText.Refresh() end
    end)

    -- Nested under the NPC switch, and indented to say so, because quest text
    -- is the one thing here the game never hid. A boss callout in Orcish is a
    -- line the client would have garbled anyway; a quest window has no tongue
    -- attached at all, so garbling one is Glyphic's own invention. Off even
    -- when everything above it is on, until it's asked for by name.
    immersionQuestCheck = Compat.CheckRow(content,
        L["Also garble quest text and dialogue windows"],
        L["Quest offers and gossip windows -- the "
        .. "story an NPC tells you. You can still accept a quest you can't read; "
        .. "the buttons are yours, not theirs. Quests you already had fall back "
        .. "to your own faction's tongue, since nothing can tell Glyphic who gave "
        .. "you one after the fact -- hand one in and the real tongue is "
        .. "recorded. Needs |cffffd200Include all NPC text and speech|r above."])
    Compat.PlaceRow(immersionQuestCheck.row, immersionNPCCheck.row, content, 20)
    immersionQuestCheck:SetScript("OnClick", function(self)
        db().immersionQuests = self:GetChecked() and true or false
        if ns.QuestText then ns.QuestText.Refresh() end
    end)

    -- The last two, nested under the quest switch and separate from it,
    -- because they are not prose. Everything above is a story you can be shut
    -- out of and lose nothing but the story; these two are what you operate
    -- the game with, and hiding them stops being flavour and starts being a
    -- difficulty setting. Something that changes how hard the game is to play
    -- should be something you went and asked for.
    CH.trackerCheck = Compat.CheckRow(content,
        L["Include your quest log and the objective tracker"],
        L["The whole page: the titles down the side, "
        .. "the checklist under each one, and the tracker on your screen. This is "
        .. "the switch that says the written word is foreign too, so a quest off a "
        .. "notice board stops being readable with it. Zone headers stay in plain "
        .. "words -- those are the client sorting your log, not anything somebody "
        .. "wrote. Turn it off and the story is still hidden but the log is yours."])
    Compat.PlaceRow(CH.trackerCheck.row, immersionQuestCheck.row, content, 20)
    CH.trackerCheck:SetScript("OnClick", function(self)
        db().immersionTracker = self:GetChecked() and true or false
        if ns.QuestText then ns.QuestText.Refresh() end
    end)

    CH.optionsCheck = Compat.CheckRow(content,
        L["Include the replies you click to answer an NPC"],
        L["Off, and deliberately: it hides "
        .. "|cffffd200I wish to train|r along with everything else, so you are "
        .. "navigating menus by shape. Bracing if you want it, and a trap if "
        .. "it arrives without being asked for."])
    Compat.PlaceRow(CH.optionsCheck.row, CH.trackerCheck.row, content)
    CH.optionsCheck:SetScript("OnClick", function(self)
        db().immersionGossipOptions = self:GetChecked() and true or false
        if ns.QuestText then ns.QuestText.Refresh() end
    end)

    CH.lockNote = content:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    CH.lockNote:SetPoint("TOPLEFT", CH.optionsCheck.row, "BOTTOMLEFT", 0, -6)
    CH.lockNote:SetPoint("RIGHT", content, "RIGHT", -28, 0)
    CH.lockNote:SetJustifyH("LEFT")
    CH.lockNote:SetTextColor(1, 0.82, 0.2)
    CH.lockNote:Hide()

    panel._lastChild = CH.lockNote
    panel.refresh = V.RefreshImmersion
    panel:SetScript("OnShow", V.RefreshImmersion)
    return panel
end

local ACCENT_SAMPLE = "I'm going to the tavern tonight. What do you think about a good drink with the lads?"

local function refreshAccentPreview()
    if not (accentPreviewInput and accentPreviewOutput and Accent) then return end
    local d = db()
    local src = accentPreviewInput:GetText()
    if src == "" then src = ACCENT_SAMPLE end
    accentPreviewOutput:SetText(Accent.Apply(src, d.accent.id, d.accent.strength, d.accent.emotes,
        false, d.accent.keepWords))
end

local function accentItems()
    local items = {}
    if not Accent then return items end
    local list = Accent.GetAccents()
    for i = 1, #list do
        items[i] = { text = list[i].name, value = list[i].id }
    end
    return items
end
-- The landing page is built before this point in the file, so it reaches the
-- list through here.
V.accentItems = accentItems

-- How many accents were in the list when it was last built. The dropdown is
-- built once, and the Living Legend accent is hidden until a Mythic run is
-- finished -- so without this the reward is unlocked, granted, announced in
-- chat, and absent from the only list that can select it until the next
-- reload. Compared as a count rather than tracked with a revision because
-- accents are only ever revealed, never added or removed.
local accentItemCount = nil

local function RefreshAccent()
    if not accentPanel then return end
    local d = db()
    if accentDropdown then
        local items = accentItems()
        if accentItemCount ~= #items then
            accentItemCount = #items
            accentDropdown:SetItems(items)
        end
        accentDropdown:SetSelected(d.accent.id, Accent.GetAccentName(d.accent.id))
        -- Locked for the length of a run that forced it, which is also what
        -- makes finishing the run the thing that hands over the choice.
        CH.setLocked(accentDropdown, CH.lockedBy("accent.id"))
    end
    if accentSlider then accentSlider:SetValue(d.accent.strength) end
    if accentValueText then accentValueText:SetText(d.accent.strength .. "%") end
    local tails = d.accent.tails or Accent.TAIL_DIAL_DEFAULT
    if accentTailSlider then accentTailSlider:SetValue(tails) end
    if accentTailValueText then accentTailValueText:SetText(Accent.DescribeTailFrequency(tails)) end
    if accentEmotesCheck then accentEmotesCheck:SetChecked(d.accent.emotes) end
    refreshAccentPreview()

    -- Size the scroll child to the last element so the panel fits its window.
    if accentContent and accentContent.SetContentHeight and accentPanel._lastChild then
        local top = accentContent:GetTop()
        local bot = accentPanel._lastChild:GetBottom()
        if top and bot and top > bot then
            accentContent:SetContentHeight(top - bot + 20)
        end
    end
end

local function BuildAccentPanel()
    accentPanel = Compat.CreateOptionsPanel("TonguesOfAzerothAccentOptions")
    accentPanel.name = L["Accents"]
    accentPanel.parent = mainPanel.name

    -- Scrollable so the channel grid + preview always fit the options window.
    local content = Compat.CreateScrollContent(accentPanel, 700)
    accentContent = content

    local title = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(L["Accents"])

    local subtitle = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    subtitle:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    subtitle:SetJustifyH("LEFT")
    subtitle:SetText(L["Flavor your English with a spoken dialect, e.g. Dwarven \"I cannae do this, aye!\" or Troll \"da voodoo, mon.\""])
    accentPanel.pageInfo = Compat.Collapse(subtitle)

    -- No enable checkbox here any more: "None" in the list below is the off
    -- switch, and whether your voice applies at all is the one in-character
    -- switch on the front panel.
    local hint = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    hint:SetPoint("TOPLEFT", subtitle, "BOTTOMLEFT", 0, -12)
    hint:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    hint:SetJustifyH("LEFT")
    if hint.SetWordWrap then hint:SetWordWrap(true) end
    hint:SetText(L["Your accent layers onto whatever your fluency leaves in English, so the two stack instead of competing -- speak Orcish at 50% and the English half still sounds like you. Text in (parentheses) is always left as plain speech. Needs |cffffd200Speak in character|r on, and applies to the channels picked under |cffffd200Chat Channels|r."])

    local accentLabel = sectionHeader(content, L["Accent"])
    accentLabel:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", 0, -24)
    Compat.Tuck(content, hint, accentLabel)

    accentDropdown = Compat.CreateDropdown(content, 260)
    accentDropdown:SetPoint("TOPLEFT", accentLabel, "BOTTOMLEFT", 0, -8)
    accentDropdown:SetItems(accentItems())
    accentDropdown.onSelect = function(value)
        if CH.lockedBy("accent.id") then
            local current = db().accent.id
            accentDropdown:SetSelected(current, Accent.GetAccentName(current))
            return
        end
        db().accent.id = value
        accentDropdown:SetSelected(value, Accent.GetAccentName(value))
        -- Goes through the shared refresh so the copy of this dropdown on the
        -- front panel, and the preview there, follow it.
        if ns.OnSettingsChanged then ns.OnSettingsChanged() end
        refreshAccentPreview()
    end

    accentSlider = Compat.CreateSlider(content, 0, 100, 1, L["Strength"], L["0 - Subtle"], L["100 - Thick"])
    accentSlider:SetPoint("TOPLEFT", accentDropdown, "BOTTOMLEFT", 0, -34)
    accentSlider:SetWidth(320)
    accentValueText = accentSlider.valueText
    accentSlider:SetScript("OnValueChanged", function(self, value)
        value = math.floor(value + 0.5)
        db().accent.strength = value
        accentValueText:SetText(value .. "%")
        refreshAccentPreview()
    end)

    accentTailSlider = Compat.CreateSlider(content, 0, 100, 1, L["Interjections"], L["0 - Off"], L["100 - Often"])
    accentTailSlider:SetPoint("TOPLEFT", accentSlider, "BOTTOMLEFT", 0, -34)
    accentTailSlider:SetWidth(320)
    accentTailValueText = accentTailSlider.valueText
    accentTailSlider:SetScript("OnValueChanged", function(self, value)
        value = math.floor(value + 0.5)
        db().accent.tails = value
        Accent.SetTailFrequency(value)
        accentTailValueText:SetText(Accent.DescribeTailFrequency(value))
        refreshAccentPreview()
    end)

    local tailHint = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    -- -34, the same gap used between the two sliders above: a slider's
    -- Off/value/Often labels hang below its frame rather than inside it, so a
    -- smaller offset lands this text on top of them.
    tailHint:SetPoint("TOPLEFT", accentTailSlider, "BOTTOMLEFT", 0, -34)
    tailHint:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    tailHint:SetJustifyH("LEFT")
    -- "Most accents", not "they", because one accent sets its own rate and
    -- waives the spacing and length rules -- it is nothing but flourishes, so
    -- the dial has nothing else to govern there. Saying so without naming it
    -- keeps the sentence true for someone who has earned it and gives nothing
    -- away to someone who has not.
    tailHint:SetText(L["How often a line ends with a flourish like \", aye.\" Most accents "
        .. "also space them out, skip them on short lines and keep them off questions, "
        .. "so they turn up less often in chat than in this preview."])
    Compat.Tuck(content, tailHint, accentTailSlider.titleText)

    accentEmotesCheck = Compat.CreateCheckbox(content, L["Also apply accent to emotes (/e and inline *actions*)"])
    local whereHeader = sectionHeader(content, L["Where it applies"])
    whereHeader:SetPoint("TOPLEFT", tailHint, "BOTTOMLEFT", 0, -26)
    accentEmotesCheck:SetPoint("TOPLEFT", whereHeader, "BOTTOMLEFT", 0, -8)
    accentEmotesCheck:SetScript("OnClick", function(self)
        db().accent.emotes = self:GetChecked() and true or false
        refreshAccentPreview()
    end)

    -- The accent used to carry its own copy of the channel grid, so "where does
    -- my voice apply" had two answers that could quietly disagree. One list
    -- under Chat Channels governs both halves now; this just points at it.
    local channelHint = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    channelHint:SetPoint("TOPLEFT", accentEmotesCheck, "BOTTOMLEFT", 0, -14)
    channelHint:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    channelHint:SetJustifyH("LEFT")
    if channelHint.SetWordWrap then channelHint:SetWordWrap(true) end
    channelHint:SetText(L["Your accent follows the same channels as your tongue -- pick them under |cffffd200Chat Channels|r."])
    Compat.Tuck(content, channelHint, whereHeader)

    local previewLabel = sectionHeader(content, L["Preview (type to test)"])
    previewLabel:SetPoint("TOPLEFT", channelHint, "BOTTOMLEFT", 0, -24)

    accentPreviewInput = CreateFrame("EditBox", "TonguesOfAzerothAccentPreviewInput", content, "InputBoxTemplate")
    accentPreviewInput:SetPoint("TOPLEFT", previewLabel, "BOTTOMLEFT", 6, -10)
    accentPreviewInput:SetSize(320, 20)
    accentPreviewInput:SetAutoFocus(false)
    accentPreviewInput:SetText(ACCENT_SAMPLE)
    accentPreviewInput:SetScript("OnTextChanged", refreshAccentPreview)
    accentPreviewInput:SetScript("OnEnterPressed", accentPreviewInput.ClearFocus)
    accentPreviewInput:SetScript("OnEscapePressed", accentPreviewInput.ClearFocus)

    accentPreviewOutput = content:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    accentPreviewOutput:SetPoint("TOPLEFT", accentPreviewInput, "BOTTOMLEFT", -6, -12)
    accentPreviewOutput:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    accentPreviewOutput:SetJustifyH("LEFT")
    accentPreviewOutput:SetHeight(36)
    accentPreviewOutput:SetSpacing(2)
    accentPanel._lastChild = accentPreviewOutput

    accentPanel.refresh = RefreshAccent
    accentPanel:SetScript("OnShow", RefreshAccent)
end

--=========================================================================--
--  Custom Language builder
--=========================================================================--
local CUSTOM_SAMPLE
ns.AfterLocale(function() CUSTOM_SAMPLE = L["Hello friend, well met on the road"] end)
local CUSTOM_DEFAULTS = {
    onsets = "k, th, v, sh, r, n, m, g, dr, gr",
    nuclei = "a, e, i, o, u, ae, ei",
    codas  = ", n, r, th, k, l",
    apostrophe = 10,
}

-- Split a comma-separated sound list; empty tokens (from ",,") are kept so a
-- player can allow "no sound" in a position, mirroring the built-in generators.
local function splitPool(text)
    local out = {}
    if type(text) ~= "string" or text:gsub("%s", "") == "" then return out end
    for token in (text .. ","):gmatch("(.-),") do
        out[#out + 1] = token:gsub("^%s+", ""):gsub("%s+$", "")
    end
    return out
end

local function joinPool(list)
    if type(list) ~= "table" then return "" end
    return table.concat(list, ", ")
end

local function customFieldsToDef()
    return {
        id = customEditingId, -- nil for a new language (id is derived from name)
        name = customNameInput and customNameInput:GetText() or "",
        onsets = splitPool(customOnsetInput and customOnsetInput:GetText()),
        nuclei = splitPool(customNucleiInput and customNucleiInput:GetText()),
        codas  = splitPool(customCodaInput and customCodaInput:GetText()),
        apostrophe = (customApostSlider and customApostSlider:GetValue() or 10) / 100,
    }
end

local function refreshCustomPreview()
    if not customPreviewOutput then return end
    local src = customPreviewInput and customPreviewInput:GetText() or ""
    if src == "" then src = CUSTOM_SAMPLE end
    customPreviewOutput:SetText(Language.PreviewTranslate(src, customFieldsToDef()))
end

local function customStatusMsg(text, isError)
    if not customStatus then return end
    customStatus:SetText((isError and "|cffff5555" or "|cff55ff55") .. text .. "|r")
end

local function customEditItems()
    local items = { { text = L["+ New language"], value = "" } }
    local list = ns.GetCustomLanguages and ns.GetCustomLanguages() or {}
    for i = 1, #list do
        items[#items + 1] = { text = list[i].name, value = list[i].id }
    end
    return items
end

local function loadCustomIntoFields(id)
    local def
    if id and id ~= "" then
        local saved = GlyphicDB and GlyphicDB.customLanguages
        def = saved and saved[id]
    end
    customEditingId = (def and id) or nil
    if def then
        customNameInput:SetText(def.name or id)
        customOnsetInput:SetText(joinPool(def.onsets))
        customNucleiInput:SetText(joinPool(def.nuclei))
        customCodaInput:SetText(joinPool(def.codas))
        local pct = math.floor((tonumber(def.apostrophe) or 0) * 100 + 0.5)
        customApostSlider:SetValue(pct)
        customApostText:SetText(pct .. "%")
    else
        customNameInput:SetText("")
        customOnsetInput:SetText(CUSTOM_DEFAULTS.onsets)
        customNucleiInput:SetText(CUSTOM_DEFAULTS.nuclei)
        customCodaInput:SetText(CUSTOM_DEFAULTS.codas)
        customApostSlider:SetValue(CUSTOM_DEFAULTS.apostrophe)
        customApostText:SetText(CUSTOM_DEFAULTS.apostrophe .. "%")
    end
    refreshCustomPreview()
end

function ns.ShowExportCode(id)
    if not customShareInput then return end
    local code = ns.ExportCustomLanguage and ns.ExportCustomLanguage(id)
    if code then
        customShareInput:SetText(code)
        customShareInput:SetFocus()
        customShareInput:HighlightText()
    end
end

local function RefreshCustom()
    if not customPanel then return end
    if customEditDropdown then
        customEditDropdown:SetItems(customEditItems())
        local label = customEditingId and Language.GetLanguageName(customEditingId) or L["+ New language"]
        customEditDropdown:SetSelected(customEditingId or "", label)
    end
    refreshCustomPreview()
end

-- At file scope rather than inside one panel's builder: the Profiles panel
-- needs the same buttons, and two copies of this would drift until the two
-- panels stopped looking like the same addon.
local function styleButton(btn, label, w)
    Compat.PanelButton(btn, label, w or 110, 24)
end

local function BuildCustomPanel()
    customPanel = Compat.CreateOptionsPanel("TonguesOfAzerothCustomOptions")
    customPanel.name = L["Create Language"]
    customPanel.parent = mainPanel.name

    local title = customPanel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(L["Create a Language"])

    local subtitle = customPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    subtitle:SetPoint("RIGHT", customPanel, "RIGHT", -32, 0)
    subtitle:SetJustifyH("LEFT")
    if subtitle.SetWordWrap then subtitle:SetWordWrap(true) end
    subtitle:SetText(L["Build a tongue from sounds. Words keep their length so it reads like a real language. Separate sounds with commas; use two commas (, ,) to allow \"no sound\"."])
    customPanel.pageInfo = Compat.Collapse(subtitle)

    local editLabel = customPanel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    editLabel:SetPoint("TOPLEFT", subtitle, "BOTTOMLEFT", 0, -14)
    editLabel:SetText(L["Edit"])
    customEditDropdown = Compat.CreateDropdown(customPanel, 220)
    customEditDropdown:SetPoint("TOPLEFT", editLabel, "BOTTOMLEFT", 0, -6)
    customEditDropdown:SetItems(customEditItems())
    customEditDropdown.onSelect = function(value)
        loadCustomIntoFields(value)
        RefreshCustom()
    end

    local nameLabel = customPanel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    nameLabel:SetPoint("TOPLEFT", editLabel, "TOPLEFT", 250, 0)
    nameLabel:SetText(L["Name"])
    customNameInput = CreateFrame("EditBox", "TonguesOfAzerothCustomName", customPanel, "InputBoxTemplate")
    customNameInput:SetPoint("TOPLEFT", nameLabel, "BOTTOMLEFT", 6, -6)
    customNameInput:SetSize(220, 20)
    customNameInput:SetAutoFocus(false)
    customNameInput:SetScript("OnTextChanged", refreshCustomPreview)
    customNameInput:SetScript("OnEnterPressed", customNameInput.ClearFocus)
    customNameInput:SetScript("OnEscapePressed", customNameInput.ClearFocus)

    local function poolBox(name, labelText, anchorTo, gapY)
        local lbl = customPanel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        lbl:SetPoint("TOPLEFT", anchorTo, "BOTTOMLEFT", 0, gapY)
        lbl:SetText(labelText)
        local box = CreateFrame("EditBox", name, customPanel, "InputBoxTemplate")
        box:SetPoint("TOPLEFT", lbl, "BOTTOMLEFT", 6, -6)
        box:SetSize(470, 20)
        box:SetAutoFocus(false)
        box:SetScript("OnTextChanged", refreshCustomPreview)
        box:SetScript("OnEnterPressed", box.ClearFocus)
        box:SetScript("OnEscapePressed", box.ClearFocus)
        return box, lbl
    end

    local onsetLabel
    customOnsetInput, onsetLabel = poolBox("TonguesOfAzerothCustomOnsets", L["Starting sounds (onsets)"], customEditDropdown, -20)
    Compat.InfoButton(customPanel, L["Separate sounds with commas. Use two commas "
        .. "in a row (|cffffd200, ,|r) to allow \"no sound\" -- a word that may "
        .. "start, or end, on a vowel. The vowel list can't be left empty."])
        :SetPoint("LEFT", onsetLabel, "RIGHT", 6, 0)
    customNucleiInput = poolBox("TonguesOfAzerothCustomNuclei", L["Vowel sounds (required)"], customOnsetInput, -12)
    customCodaInput   = poolBox("TonguesOfAzerothCustomCodas", L["Ending sounds (codas)"], customNucleiInput, -12)

    customApostSlider = Compat.CreateSlider(customPanel, 0, 30, 1, L["Apostrophes"], L["0 - None"], L["30 - Lots"])
    customApostSlider:SetPoint("TOPLEFT", customCodaInput, "BOTTOMLEFT", -6, -28)
    customApostSlider:SetWidth(320)
    customApostText = customApostSlider.valueText
    customApostSlider:SetScript("OnValueChanged", function(self, value)
        value = math.floor(value + 0.5)
        customApostText:SetText(value .. "%")
        refreshCustomPreview()
    end)

    local previewLabel = sectionHeader(customPanel, L["Preview (type to test)"], 32)
    previewLabel:SetPoint("TOPLEFT", customApostSlider, "BOTTOMLEFT", 6, -28)
    customPreviewInput = CreateFrame("EditBox", "TonguesOfAzerothCustomPreviewInput", customPanel, "InputBoxTemplate")
    customPreviewInput:SetPoint("TOPLEFT", previewLabel, "BOTTOMLEFT", 6, -8)
    customPreviewInput:SetSize(470, 20)
    customPreviewInput:SetAutoFocus(false)
    customPreviewInput:SetText(CUSTOM_SAMPLE)
    customPreviewInput:SetScript("OnTextChanged", refreshCustomPreview)
    customPreviewInput:SetScript("OnEnterPressed", customPreviewInput.ClearFocus)
    customPreviewInput:SetScript("OnEscapePressed", customPreviewInput.ClearFocus)

    customPreviewOutput = customPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    customPreviewOutput:SetPoint("TOPLEFT", customPreviewInput, "BOTTOMLEFT", -6, -12)
    customPreviewOutput:SetPoint("RIGHT", customPanel, "RIGHT", -32, 0)
    customPreviewOutput:SetJustifyH("LEFT")
    customPreviewOutput:SetHeight(36)
    customPreviewOutput:SetSpacing(2)

    local saveBtn = CreateFrame("Button", nil, customPanel)
    saveBtn:SetPoint("TOPLEFT", customPreviewOutput, "BOTTOMLEFT", 6, -14)
    styleButton(saveBtn, L["Save"], 110)
    saveBtn:SetScript("OnClick", function()
        local def = customFieldsToDef()
        if not def.name or def.name:gsub("%s", "") == "" then
            customStatusMsg(L["Give your language a name first."], true)
            return
        end
        local ok, idOrErr = ns.SaveCustomLanguage(def)
        if ok then
            customEditingId = idOrErr
            if langDropdown then langDropdown:SetItems(langItems()) end
            if motherDropdown then motherDropdown:SetItems(motherItems()) end
            RefreshCustom()
            customStatusMsg(string.format(L["Saved \"%s\" -- it's in your language list now."], def.name), false)
        else
            customStatusMsg(string.format(L["Could not save: %s"], tostring(idOrErr)), true)
        end
    end)

    local deleteBtn = CreateFrame("Button", nil, customPanel)
    deleteBtn:SetPoint("LEFT", saveBtn, "RIGHT", 8, 0)
    styleButton(deleteBtn, L["Delete"], 110)
    deleteBtn:SetScript("OnClick", function()
        if not customEditingId then
            customStatusMsg(L["Pick a saved language to delete first."], true)
            return
        end
        local nm = Language.GetLanguageName(customEditingId)
        if ns.DeleteCustomLanguage(customEditingId) then
            customEditingId = nil
            if langDropdown then langDropdown:SetItems(langItems()) end
            if motherDropdown then motherDropdown:SetItems(motherItems()) end
            loadCustomIntoFields(nil)
            RefreshCustom()
            customStatusMsg(string.format(L["Deleted \"%s\"."], nm), false)
        end
    end)

    customStatus = customPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    customStatus:SetPoint("LEFT", deleteBtn, "RIGHT", 12, 0)
    customStatus:SetText("")

    -- Share section: copy/paste code + direct in-game send.
    local shareLabel = sectionHeader(customPanel, L["Share"], 32)
    shareLabel:SetPoint("TOPLEFT", saveBtn, "BOTTOMLEFT", -6, -24)

    local shareHint = customPanel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    shareHint:SetPoint("TOPLEFT", shareLabel, "BOTTOMLEFT", 0, -4)
    shareHint:SetPoint("RIGHT", customPanel, "RIGHT", -32, 0)
    shareHint:SetJustifyH("LEFT")
    if shareHint.SetWordWrap then shareHint:SetWordWrap(true) end
    shareHint:SetText(L["Copy the code to send via Discord, or paste one in and Import. \"Share to target\" sends it in-game to your target/group."])
    Compat.Tuck(customPanel, shareHint, shareLabel)

    customShareInput = CreateFrame("EditBox", "TonguesOfAzerothCustomShare", customPanel, "InputBoxTemplate")
    customShareInput:SetPoint("TOPLEFT", shareHint, "BOTTOMLEFT", 6, -8)
    customShareInput:SetSize(470, 20)
    customShareInput:SetAutoFocus(false)
    customShareInput:SetScript("OnEnterPressed", customShareInput.ClearFocus)
    customShareInput:SetScript("OnEscapePressed", customShareInput.ClearFocus)
    -- Select-all on focus so the player can just Ctrl+C.
    customShareInput:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)

    local getCodeBtn = CreateFrame("Button", nil, customPanel)
    getCodeBtn:SetPoint("TOPLEFT", customShareInput, "BOTTOMLEFT", -6, -12)
    styleButton(getCodeBtn, L["Copy code"], 110)
    getCodeBtn:SetScript("OnClick", function()
        if not customEditingId then
            customStatusMsg(L["Save your language first, then Copy code."], true)
            return
        end
        local code = ns.ExportCustomLanguage and ns.ExportCustomLanguage(customEditingId)
        if code then
            customShareInput:SetText(code)
            customShareInput:SetFocus()
            customShareInput:HighlightText()
            customStatusMsg(L["Code ready -- press Ctrl+C to copy."], false)
        else
            customStatusMsg(L["Could not build a share code."], true)
        end
    end)

    local importBtn = CreateFrame("Button", nil, customPanel)
    importBtn:SetPoint("LEFT", getCodeBtn, "RIGHT", 8, 0)
    styleButton(importBtn, L["Import"], 110)
    importBtn:SetScript("OnClick", function()
        local code = customShareInput:GetText() or ""
        if code:gsub("%s", "") == "" then
            customStatusMsg(L["Paste a share code into the box first."], true)
            return
        end
        local ok, idOrErr = ns.ImportCustomLanguage(code)
        if ok then
            customEditingId = idOrErr
            loadCustomIntoFields(idOrErr)
            if langDropdown then langDropdown:SetItems(langItems()) end
            if motherDropdown then motherDropdown:SetItems(motherItems()) end
            RefreshCustom()
            customShareInput:SetText("")
            customStatusMsg(string.format(L["Imported \"%s\"."], Language.GetLanguageName(idOrErr)), false)
        else
            customStatusMsg(string.format(L["Import failed: %s"], tostring(idOrErr)), true)
        end
    end)

    local shareTargetBtn = CreateFrame("Button", nil, customPanel)
    shareTargetBtn:SetPoint("LEFT", importBtn, "RIGHT", 8, 0)
    styleButton(shareTargetBtn, L["Share to target"], 130)
    shareTargetBtn:SetScript("OnClick", function()
        if not customEditingId then
            customStatusMsg(L["Save your language first, then share it."], true)
            return
        end
        local target = (UnitExists and UnitExists("target") and UnitIsPlayer and UnitIsPlayer("target") and UnitName("target")) or nil
        local ok, msg = ns.ShareCustomLanguage(customEditingId, target)
        customStatusMsg(msg, not ok)
    end)

    loadCustomIntoFields(nil)
    customPanel.refresh = RefreshCustom
    customPanel:SetScript("OnShow", RefreshCustom)
end

--=========================================================================--
--  Cast Phrases
--=========================================================================--
-- One spell at a time: pick it from the list (or press the keybind while
-- hovering it on your bars), then edit the lines it can speak. Phrases from an
-- opted-in library pack sit in the same list as your own, because from the
-- player's side there's no difference worth showing -- they differ only in what
-- Remove does: one of yours is deleted, a pack's is set aside and can be put
-- back, because the pack will go on offering it and you cannot retype it.

local Casts = ns.Casts

local function castDB()
    local d = db()
    return d and d.casts
end

local function castStatusMsg(msg, isError)
    if not castStatus then return end
    castStatus:SetText(msg or "")
    if isError then
        castStatus:SetTextColor(1, 0.4, 0.4)
    else
        castStatus:SetTextColor(0.6, 1, 0.6)
    end
end

-- Close the open reword, if there is one. `save` is the default answer for
-- everything except an explicit discard, because clicking away from a line you
-- have just retyped is universally read as "keep that" -- losing it is the only
-- outcome nobody ever wants. A save that fails validation deliberately does NOT
-- close: the editor stays open with the text still in it and the reason on
-- screen, so a rejected line is something you fix rather than something you
-- watch disappear. Returns whether the editor is now closed.
local function castFinishEdit(save)
    if not castEdit then return true end
    if not save or castEdit.typed == nil or castEdit.typed == castEdit.from then
        castEdit = nil
        return true
    end
    local ok, err = Casts.SetPhraseText(castSelectedKey, castEdit.orig, castEdit.typed)
    if ok then
        castEdit = nil
        castStatusMsg(L["Saved."], false)
        return true
    end
    castStatusMsg(string.format(L["Not saved: %s. Fix it, or discard it with Escape."], tostring(err)), true)
    return false
end

-- Leaving the spell, or the panel, behind. The same rule -- keep what was typed
-- -- except that there is nowhere to hold a line the validator refuses, since
-- the editor is about to leave with the spell the line belonged to. The only two
-- refusals are an empty box and a line you already have, neither of which is
-- worth refusing to change spell over.
local function castLeaveEdit()
    if not castFinishEdit(true) then castEdit = nil end
end

local function bindDropdownDesc(dd, items)
    dd:HookScript("OnEnter", function()
        local val = dd:GetValue()
        for _, it in ipairs(items) do
            if it.value == val and it.desc then
                GameTooltip:SetOwner(dd, "ANCHOR_RIGHT")
                GameTooltip:AddLine(it.desc, 1, 1, 1, true)
                GameTooltip:Show()
                return
            end
        end
    end)
    dd:HookScript("OnLeave", function() GameTooltip:Hide() end)
end

local function castSpellbookSet()
    local names = Compat.GetSpellbookNames()
    if not names then return nil, {} end
    local set = {}
    for _, name in ipairs(names) do
        local key = Casts.Key(name)
        if key then set[key] = name end
    end
    return names, set
end

local function castSpellItems()
    local items = {}
    if not Casts then return items end

    local c = castDB()
    local _, spellbookSet = castSpellbookSet()
    local canFilter = spellbookSet and next(spellbookSet) ~= nil
        and c and c.filterSpellbook ~= false

    local configuredSet = {}
    local configured = {}
    local emotes, emoteSet = {}, {}
    for _, key in ipairs(Casts.GetKeys()) do
        if Casts.IsEmoteKey(key) then
            emotes[#emotes + 1] = key
            emoteSet[key] = true
        else
            local keep = true
            if canFilter and not c.spells[key] and not spellbookSet[key] then
                keep = false
            end
            if keep then
                configured[#configured + 1] = key
                configuredSet[key] = true
            end
        end
    end
    -- The emote you just did, even with nothing written for it yet: doing it
    -- and then opening this panel is the natural way to give one a line.
    local recent = Casts.LastEmote and Casts.LastEmote()
    if recent and not emoteSet[recent] then emotes[#emotes + 1] = recent end

    if #configured > 0 then
        items[#items + 1] = { text = L["Configured"], header = true }
        for _, key in ipairs(configured) do
            local label = Casts.DisplayName(key)
            if Casts.IsMuted(key) then
                label = label .. " |cff808080" .. L["(muted)"] .. "|r"
            end
            items[#items + 1] = { text = label, value = key }
        end
    end

    local spellbook = select(1, castSpellbookSet())
    if spellbook then
        local yours = {}
        for _, name in ipairs(spellbook) do
            local key = Casts.Key(name)
            if key and not configuredSet[key] then
                yours[#yours + 1] = { name = name, key = key }
            end
        end
        if #yours > 0 then
            items[#items + 1] = { text = L["Your spells"], header = true }
            for _, entry in ipairs(yours) do
                items[#items + 1] = { text = entry.name, value = entry.key }
            end
        end
    end

    -- Emotes are a list of their own, for the Emotes section's dropdown.
    -- Returned from here rather than a function beside this one because the
    -- file is at Lua's ceiling of 200 locals in one chunk.
    local emoteItems = {}
    for _, key in ipairs(emotes) do
        local label = Casts.DisplayName(key)
        if Casts.IsMuted(key) then
            label = label .. " |cff808080" .. L["(muted)"] .. "|r"
        end
        emoteItems[#emoteItems + 1] = { text = label, value = key }
    end

    if #items == 0 then
        items[1] = { text = L["|cff808080No spells yet|r"], value = nil, header = true }
    end
    if #emoteItems == 0 then
        emoteItems[1] = { text = L["|cff808080No emotes yet|r"], value = nil, header = true }
    end
    return items, emoteItems
end

local function noteSpellKey(key)
    if not key then return end
    local _, spellbookSet = castSpellbookSet()
    if spellbookSet and spellbookSet[key] then
        Casts.NoteSpellName(spellbookSet[key])
    else
        Casts.NoteSpellName(Casts.DisplayName(key))
    end
end

-- What a row says about where its line came from. Yours say nothing -- you know
-- where they came from -- so the label is only there to name the pack a shipped
-- line arrived with.
local function phraseSourceLabel(phrase)
    if phrase.user or not phrase.pack then return "" end
    local packs = (ns.CastLibrary and ns.CastLibrary.GetPacks()) or {}
    for _, p in ipairs(packs) do
        if p.id == phrase.pack then return p.name end
    end
    return ""
end

-- Rows are created once and reused, so switching between a spell with two
-- phrases and one with twelve doesn't leak frames.
-- Every row is two strips: the phrase, and the voice it speaks in. The voice
-- picker is permanent rather than something editing reveals, because the whole
-- reason it exists is that a line can read one way and sound another -- a state
-- you have to be able to see across the whole list at a glance, not one row at
-- a time. Hiding it also broke it outright: Compat's dropdown closes its menu
-- on OnHide, and clicking the picker took focus off the edit box, which closed
-- the edit, which hid the picker, which shut the menu the click had just opened.
--
-- Editing adds a third strip, the preview of what the line will read as. Rows
-- anchor to the row above, so a row that grows pushes the rest down.
local ROW_LINE_H = 22
local ROW_VOICE_H = 30
local ROW_REST_H = ROW_LINE_H + ROW_VOICE_H
local ROW_EDIT_H = ROW_REST_H + 18

-- Three columns, shared by both strips of the row, because a row read down the
-- list is read as columns whether or not it was built as any.
--
--   [ - 50% + ] [ the words ....................... ] [ what to do about it ]
--   [   Says   ] [ who says it, and what ........... ] [ Browse  Play  x    ]
--
-- The phrase and the line it is pinned to start at the same x, so the eye goes
-- down the words rather than stepping around the controls between them; the
-- controls all end at the same right edge for the same reason.
local ROW_TEXT_X = 84      -- clear of the - 50% + block
-- Remove, plus the slot beside it holding either Revert or the name of the pack
-- the line came from. Those two still share a slot -- a line can't be both
-- reworded-from-a-pack and nameless -- but Remove is on every row, so it needs
-- a place of its own rather than one it takes turns in.
local ROW_GUTTER = 148

local function castRow(index, parent)
    if castRows[index] then return castRows[index] end

    -- A Button rather than a Frame so the whole row is the edit affordance.
    -- An "Edit" button would have to come out of the phrase column, which is the
    -- one part of the row that is already too narrow for the longer library
    -- lines; the child buttons swallow their own clicks, so nothing is lost.
    local row = CreateFrame("Frame", nil, parent)
    row:SetHeight(ROW_REST_H)

    local function tinyButton(label, width)
        local btn = CreateFrame("Button", nil, row)
        -- Above the strip rather than merely in front of it. The phrase strip
        -- below is itself a Button -- clicking it opens the editor -- and
        -- these sit on top of it. Two siblings at the same frame level have no
        -- defined winner for a click, so without this the nudge buttons hand
        -- their clicks to the editor underneath: the row opens for editing and
        -- the weight never moves, which is every control on this strip broken
        -- at once. The bar's in-character and favorite buttons are raised over
        -- their frame for the same reason.
        btn:SetFrameLevel(row:GetFrameLevel() + 2)
        Compat.PanelButton(btn, label, width or 18, 18, "GameFontNormalSmall")
        btn.label = btn.text
        return btn
    end

    -- The phrase itself and its controls live on a strip pinned to the top of
    -- the row, rather than on the row directly. Everything up here is centred
    -- vertically on what it is anchored to, so anchoring to a row that grows
    -- would slide the whole line downwards as the editor opened beneath it.
    --
    -- A Button, so the strip is the edit affordance rather than the whole row:
    -- the voice picker below it has its own meaning, and clicking beside it
    -- ought not to open an editor nobody asked for.
    row.line1 = CreateFrame("Button", nil, row)
    row.line1:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
    row.line1:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
    row.line1:SetHeight(ROW_LINE_H)

    -- A pair of nudge buttons rather than a slider: at 22px tall there's no
    -- room for a slider's labels, and the whole range is six steps.
    row.down = tinyButton("-")
    row.down:SetPoint("LEFT", row.line1, "LEFT", 0, 0)
    row.up = tinyButton("+")
    row.up:SetPoint("LEFT", row.down, "RIGHT", 38, 0)

    -- The 0-5 weight underneath, shown as a percentage of the most a line can
    -- be favoured. The raw number means nothing on its own and "3" invites the
    -- question "of what"; the percentage answers it without pretending the
    -- lines are dividing a hundred between them.
    row.weight = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.weight:SetPoint("LEFT", row.down, "RIGHT", 0, 0)
    row.weight:SetWidth(38)
    row.weight:SetJustifyH("CENTER")

    -- The pack a line came from used to be named twice on the same row: once
    -- prettily on the left of the phrase and once as its raw id on the right.
    -- It is said on the right now, and only there -- the left-hand copy was
    -- holding eighty-eight pixels open on every row, blank on all the ones you
    -- wrote yourself, and pushing the words it labelled out of their own column.
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.text:SetPoint("LEFT", row.line1, "LEFT", ROW_TEXT_X, 0)
    row.text:SetJustifyH("LEFT")
    if row.text.SetWordWrap then row.text:SetWordWrap(false) end

    row.line1:EnableMouse(true)

    -- On every row, whoever wrote the line. Anything that can be added to this
    -- list can be taken back out of it; what that means differs by where the
    -- line came from, and Casts.RemovePhrase decides which.
    row.remove = tinyButton(L["Remove"], 64)
    row.remove:SetPoint("RIGHT", row.line1, "RIGHT", 0, 0)

    row.action = tinyButton(L["Revert"], 56)
    row.action:SetPoint("RIGHT", row.remove, "LEFT", -6, 0)
    -- A fixed gutter rather than an anchor to whichever of the two is showing,
    -- so the words end in the same place on every row.
    row.text:SetPoint("RIGHT", row.line1, "RIGHT", -ROW_GUTTER, 0)

    -- Faint wash on hover, so the phrase reads as something you can click. It
    -- belongs to the strip rather than the row: a HIGHLIGHT texture only lights
    -- up for the frame that owns it, and washing the voice picker below would
    -- imply it was part of the same click.
    local rowHL = row.line1:CreateTexture(nil, "HIGHLIGHT")
    rowHL:SetAllPoints()
    Compat.SolidTexture(rowHL, 1, 1, 1, 0.07)

    -- Names the pack a library line came from, where the Revert button would be.
    row.source = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    row.source:SetPoint("RIGHT", row.remove, "LEFT", -6, 0)
    row.source:SetWidth(ROW_GUTTER - 78)
    row.source:SetJustifyH("RIGHT")
    if row.source.SetWordWrap then row.source:SetWordWrap(false) end

    -- Editing happens where the line already is, so you can read it against its
    -- neighbours while rewording it. Built from a bare EditBox rather than
    -- InputBoxTemplate: the template's art carries padding sized for a full-width
    -- field and doesn't sit inside a 22px row.
    -- Keep / discard, the same check and circle-slash the language rows use, and
    -- shown only while this row is open. They are here because Enter used to be
    -- the only way to keep a change and nothing on screen said so: the box looked
    -- like every other field that saves itself, so clicking away from it read as
    -- committing rather than as abandoning. Now clicking away does commit, and
    -- these two say out loud which of the two things a click will do.
    row.discard = iconButton(row, ICON_DISCARD, L["Discard this rewording (Escape)"], 18)
    -- Anchored to the Revert slot even though Revert itself only appears on
    -- reworded rows. A hidden frame still has a position, so this resolves the
    -- same way on every row -- which is the point: these two land in one place
    -- regardless of what else the row happens to be showing.
    row.discard:SetPoint("RIGHT", row.action, "LEFT", -6, 0)
    row.discard:Hide()

    row.keep = iconButton(row, ICON_ACCEPT, L["Keep this rewording (Enter)"], 18)
    row.keep:SetPoint("RIGHT", row.discard, "LEFT", -4, 0)
    row.keep:Hide()

    row.input = CreateFrame("EditBox", nil, row)
    row.input:SetPoint("LEFT", row.text, "LEFT", -4, 0)
    row.input:SetPoint("RIGHT", row.keep, "LEFT", -6, 0)
    row.input:SetHeight(18)
    row.input:SetAutoFocus(false)
    row.input:SetFontObject("GameFontHighlightSmall")
    row.input:SetTextInsets(4, 4, 0, 0)
    local ibg = row.input:CreateTexture(nil, "BACKGROUND")
    ibg:SetAllPoints()
    Compat.SolidTexture(ibg, 0.06, 0.05, 0.10, 1)
    Compat.AddBorder(row.input, 0.6, 0.55, 0.85, 0.9)
    row.input:Hide()

    -- The rest of what sits on the strip, raised over it for the same reason
    -- the nudge buttons are: a sibling at the same level has no claim on a
    -- click. The box needs it to put the cursor where you pointed instead of
    -- handing the click to the strip, and keep/discard need it to be clickable
    -- at all -- which is the whole reason they exist, Enter having been the
    -- only way to commit before them.
    for _, f in ipairs({ row.input, row.keep, row.discard }) do
        f:SetFrameLevel(row:GetFrameLevel() + 2)
    end

    -- The voice strip, always on show. Which lines have a recording pinned to
    -- them and which go out silent is the question this panel exists to answer,
    -- and answering it one row at a time behind a click is not answering it.
    -- Indented under the phrase it belongs to, because the pinned line is often
    -- a sentence and will not fit beside a phrase.
    row.voiceLabel = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    row.voiceLabel:SetPoint("TOPLEFT", row, "TOPLEFT", 26, -ROW_LINE_H - 5)
    row.voiceLabel:SetText(L["Says"])

    -- The three controls sit at the right, not between the label and the line
    -- they act on. Two hundred pixels of button in front of the quote pushed it
    -- so far across that it wrapped, and what fell onto the wrapped line was the
    -- name of whoever says it -- the one word on the row worth reading.
    --
    -- Laid out right to left so they end flush with Revert on the strip above,
    -- while still reading Browse, Play, x.
    --
    -- Unpinning is hidden while nothing is pinned, because a button that clears
    -- an empty thing is a button that only ever raises the question of what it
    -- would have done. It keeps its slot either way, so the two beside it do
    -- not shuffle sideways as rows are pinned and cleared.
    row.voiceClear = tinyButton("x", 18)
    row.voiceClear:ClearAllPoints()
    -- Flush with Revert on the strip above, not four pixels short of it.
    row.voiceClear:SetPoint("RIGHT", row.line1, "RIGHT", 0, 0)
    row.voiceClear:SetPoint("TOP", row.voiceLabel, "TOP", 0, 4)
    row.voiceClear:Hide()

    row.voicePlay = tinyButton(L["Play"], 40)
    row.voicePlay:ClearAllPoints()
    row.voicePlay:SetPoint("RIGHT", row.voiceClear, "LEFT", -6, 0)

    -- A window rather than a dropdown. The catalogue runs to thousands of lines
    -- across dozens of characters, which is not something you pour into a menu:
    -- it wants a speaker to pick, a kind of line to narrow to, and a list to
    -- scroll. See Compat.ShowLineBrowser.
    row.voiceBrowse = tinyButton(L["Browse voice lines"], 118)
    row.voiceBrowse:ClearAllPoints()
    row.voiceBrowse:SetPoint("RIGHT", row.voicePlay, "LEFT", -6, 0)

    -- What it is pinned to, starting at the same x as the phrase above it, so
    -- the two things a row says read as one column rather than two indents.
    row.spokenText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.spokenText:SetPoint("LEFT", row, "LEFT", ROW_TEXT_X, 0)
    row.spokenText:SetPoint("TOP", row.voiceLabel, "TOP", 0, 0)
    row.spokenText:SetPoint("RIGHT", row.voiceBrowse, "LEFT", -10, 0)
    row.spokenText:SetJustifyH("LEFT")
    -- Never wrap: the row is a fixed height, so a second line draws over the
    -- preview rather than making room for itself.
    if row.spokenText.SetWordWrap then row.spokenText:SetWordWrap(false) end

    -- What the line will actually read as in chat, tokens filled in. This one
    -- really is an editing aid -- it answers "did I write that right", which is
    -- only a question while you are writing it.
    row.preview = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    row.preview:SetPoint("TOPLEFT", row, "TOPLEFT", 26, -ROW_REST_H)
    row.preview:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    row.preview:SetJustifyH("LEFT")
    row.preview:Hide()

    -- A hairline under each row. Every row is two strips that belong together
    -- and sit directly above two more that don't, and nothing said which pairs
    -- were which -- so eight lines of text read as eight rows rather than four.
    -- Faint enough to be a grouping rather than a grid.
    row.rule = row:CreateTexture(nil, "BACKGROUND")
    row.rule:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 2, 0)
    row.rule:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -2, 0)
    row.rule:SetHeight(1)
    Compat.SolidTexture(row.rule, 1, 1, 1, 0.07)

    -- Two shapes for one row. A phrase is two strips, its words and the line
    -- pinned under them; a voice-only spell on WoW: Forever has no words, so
    -- the recording moves up into the first strip and the second goes away.
    -- Re-anchored on every refresh rather than built twice, because the same
    -- row shows a spell's voice line one moment and an emote's phrase the next.
    function row:SetVoiceLayout(on)
        self.text:ClearAllPoints()
        self.text:SetPoint("LEFT", self.line1, "LEFT", ROW_TEXT_X, 0)
        self.voicePlay:ClearAllPoints()
        if on then
            self.voicePlay:SetPoint("RIGHT", self.remove, "LEFT", -6, 0)
            self.text:SetPoint("RIGHT", self.voiceBrowse, "LEFT", -10, 0)
        else
            self.voicePlay:SetPoint("RIGHT", self.voiceClear, "LEFT", -6, 0)
            self.text:SetPoint("RIGHT", self.line1, "RIGHT", -ROW_GUTTER, 0)
        end
        self.voiceLabel:SetShown(not on)
        self.spokenText:SetShown(not on)
        if on then
            self.voiceClear:Hide()
            self.action:Hide()
            self.source:Hide()
            self.input:Hide()
            self.keep:Hide()
            self.discard:Hide()
            self.preview:Hide()
            self.text:Show()
            self:SetHeight(ROW_LINE_H + 4)
        end
    end

    castRows[index] = row
    return row
end

-- The game's own voice lines, in a window: a speaker to pick, a kind of line
-- to narrow to, and a list to scroll. Shared by every row's Browse button and
-- by "Add a voice line", which differ only in what a pick does. On ns rather
-- than a local because this file's main chunk is at Lua's 200-local ceiling.
function ns.OpenCastVoiceBrowser(onPick)
    local gv = ns.GameVoices
    if not (gv and gv.Search) then
        castStatusMsg(L["No game voice lines are indexed."], true)
        return
    end
    Compat.ShowLineBrowser{
        title = L["Voice lines from the game"],
        groupAll = L["All speakers"],
        -- Opens on your own character's voice rather than on all
        -- ninety-three speakers. Most of the time the line you want is
        -- one your character already says, and starting from the whole
        -- catalogue makes you scroll past ninety-two strangers to
        -- reach it. "All speakers" is still one click away.
        group = (gv.MyVoices and gv.MyVoices()[1]) or nil,
        -- Two controls rather than one nested list: pick the kind of
        -- speaker, then the speaker. The categories come from the same
        -- place the names do -- see tools/naming.ps1 -- so a speaker is
        -- filed by what it actually is rather than by a second guess
        -- made here.
        categoryAll = L["All speakers"],
        category = (gv.MyVoices and #gv.MyVoices() > 0) and gv.MINE or "",
        categories = function() return gv.Categories() end,
        displayName = gv.DisplayName,
        groups = function(category, query)
            local mine = {}
            for _, who in ipairs(gv.MyVoices and gv.MyVoices() or {}) do
                mine[who] = true
            end
            -- Your own race keeps its star wherever it turns up. It is
            -- the entry most people are looking for, and a star in
            -- front survives being read at a glance in a way a note on
            -- the end does not.
            local out = {}
            for _, e in ipairs(gv.SpeakerList(category, query)) do
                out[#out + 1] = { id = e.who, label =
                    mine[e.who] and ("|cffffd200*|r " .. e.label) or e.label }
            end
            return out
        end,
        kindAll = L["Every kind"],
        -- Families, with their groups indented underneath. Thirty-one
        -- headings in a flat list is more than anyone reads down.
        kinds = function(who) return gv.BrowseList(who) end,
        filter = function(who, kind, q)
            return gv.Filter{ who = who, group = kind, query = q,
                limit = 2000 }
        end,
        onPlay = function(entry)
            if ns.Voice and ns.Voice.PlayGame then
                ns.Voice.PlayGame(entry.id, "audition")
            end
        end,
        onPick = onPick,
    }
end

local function RefreshCasts()
    if not (castPanel and Casts) then return end
    local c = castDB()
    if not c then return end

    if castEnableCheck then castEnableCheck:SetChecked(c.enabled) end
    if castPetCheck then castPetCheck:SetChecked(c.pets) end

    -- Nearby is disabled rather than hidden where the game cannot carry it, so
    -- the list reads the same on every flavor and the note underneath has
    -- something to explain.
    for key, check in pairs(castHearChecks) do
        check:SetChecked(c.hear and c.hear[key])
        if key == "NEARBY" and not Compat.hasProximityAddonMessages then
            check:Disable()
        else
            check:Enable()
        end
    end

    local hasSpellbook = Compat.HasSpellbookAPI() and Compat.GetSpellbookNames() ~= nil
    if castFilterSpellbookCheck then
        if hasSpellbook then
            castFilterSpellbookCheck:Enable()
            castFilterSpellbookCheck:SetChecked(c.filterSpellbook ~= false)
        else
            c.filterSpellbook = false
            castFilterSpellbookCheck:SetChecked(false)
            castFilterSpellbookCheck:Disable()
        end
    end
    -- The captions are set here rather than left to OnValueChanged, which
    -- doesn't fire when the value is already what we're setting -- a slider
    -- sitting at its saved value would otherwise show no caption at all.
    local function setSlider(slider, value, caption)
        if not slider then return end
        slider:SetValue(value)
        if slider.valueText then slider.valueText:SetText(caption) end
    end
    local function seconds(value)
        return value == 0 and L["No pause"] or string.format(L["%d seconds"], value)
    end
    local cd = ns.CAST_DEFAULTS
    setSlider(castChanceSlider, c.chance or cd.chance, (c.chance or cd.chance) .. "%")
    setSlider(castGapSlider, c.gap or cd.gap, seconds(c.gap or cd.gap))
    setSlider(castSpellGapSlider, c.spellGap or cd.spellGap, seconds(c.spellGap or cd.spellGap))
    if castPanel.emoteCheck then castPanel.emoteCheck:SetChecked(c.emotes) end
    if castPanel.emoteHush then castPanel.emoteHush:SetChecked(c.muteEmoteVoice ~= false) end
    setSlider(castPanel.emoteChance, c.emoteChance or cd.emoteChance,
        (c.emoteChance or cd.emoteChance) .. "%")
    setSlider(castPanel.emoteGap, c.emoteGap or cd.emoteGap, seconds(c.emoteGap or cd.emoteGap))
    setSlider(castPanel.emoteSameGap, c.emoteSameGap or cd.emoteSameGap,
        seconds(c.emoteSameGap or cd.emoteSameGap))

    -- A selection is never taken away: a spell picked by name, or by the
    -- keybind, has no phrases yet by definition, and dropping it would undo the
    -- click that got you here. Only an empty selection falls back to the list.
    --
    -- The fallback is the first thing the dropdown is about to offer, not the
    -- first key in the library. Those were the same list back when only your
    -- own class's pack was loaded; with every pack on, the library now starts
    -- at the alphabetically first spell in the game, so a priest opened this
    -- panel already looking at Aimed Shot -- a spell they cannot cast and which
    -- the dropdown below was correctly refusing to list.
    local items, emoteItems = castSpellItems()
    if not castSelectedKey then
        for _, item in ipairs(items) do
            if item.value and not item.header then
                castSelectedKey = item.value
                break
            end
        end
    end

    -- One phrase editor, shared: it opens under whichever section owns the
    -- selection, and the other section's picker shows a prompt instead of a
    -- choice, so there is never a spell and an emote both looking selected.
    local emoteActive = castSelectedKey and Casts.IsEmoteKey(castSelectedKey) or false
    local emoteDrop, emoteMute = castPanel.emoteDropdown, castPanel.emoteMute
    if castSpellDropdown then
        castSpellDropdown:SetItems(items)
        if castSelectedKey and not emoteActive then
            castSpellDropdown:SetSelected(castSelectedKey, Casts.DisplayName(castSelectedKey))
        else
            castSpellDropdown:SetSelected(nil, L["Pick a spell"])
        end
    end
    if emoteDrop then
        emoteDrop:SetItems(emoteItems)
        if emoteActive then
            emoteDrop:SetSelected(castSelectedKey, Casts.DisplayName(castSelectedKey))
        else
            emoteDrop:SetSelected(nil, L["Pick an emote"])
        end
    end
    local muted = castSelectedKey and Casts.IsMuted(castSelectedKey) or false
    if castMuteCheck then
        castMuteCheck:SetChecked(muted)
        castMuteCheck:SetShown(not emoteActive)
    end
    if emoteMute then
        emoteMute:SetChecked(muted)
        emoteMute:SetShown(emoteActive)
    end
    if castNewLabel then
        castNewLabel:SetText(castSelectedKey
            and string.format(L["New phrase for %s"], Casts.DisplayName(castSelectedKey))
            or L["New phrase"])
    end

    local editorTop = (emoteActive and emoteMute) or castMuteCheck
    -- Each section ends with its frequency sliders, under the editor when the
    -- editor is open there and under the picker when it isn't. The headers
    -- below hang off the last slider, so they follow.
    -- Unhooked now and placed at the very end, once the editor has settled.
    -- Until then the editor still hangs off the section it is leaving, which
    -- hangs off these sliders, so anchoring one under the editor here loops
    -- back to itself; the client refuses that and the page falls apart.
    local emoteChance = castPanel.emoteChance
    if castChanceSlider then castChanceSlider:ClearAllPoints() end
    if emoteChance then emoteChance:ClearAllPoints() end

    -- Lay the phrase rows out under the selector. `indent` tracks how far the
    -- list has stepped in from it, so the add row can step back out.
    local phrases = castSelectedKey and Casts.GetPhrases(castSelectedKey) or {}
    local anchor = editorTop
    local indent = 0

    -- The legend only makes sense above a list, so it comes and goes with one.
    if castWeightHeader then
        if #phrases > 0 then
            castWeightHeader:ClearAllPoints()
            castWeightHeader:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 4, -10)
            castWeightHeader:SetPoint("RIGHT", castContent, "RIGHT", -24, 0)
            castWeightHeader:Show()
            anchor = castWeightHeader
            indent = indent + 4
        else
            castWeightHeader:Hide()
        end
    end
    -- Only the tooltip needs this. The share a line ends up with is worth
    -- knowing and is the wrong thing to steer by, so it is said on hover rather
    -- than printed on the row: it moves when any other line moves, and a number
    -- that changes because you edited something else cannot be aimed.
    local castWeightTotal = 0
    for _, p in ipairs(phrases) do castWeightTotal = castWeightTotal + (p.step or 0) end

    local voiceOnly = castSelectedKey and Casts.IsVoiceOnly(castSelectedKey) or false
    for i, phrase in ipairs(phrases) do
        local row = castRow(i, castContent)
        row:SetVoiceLayout(false)
        row:ClearAllPoints()
        -- Eight rather than two between rows: the hairline under each one needs
        -- air on both sides to read as a divider instead of an underline.
        row:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", i == 1 and 4 or 0, i == 1 and -10 or -8)
        if i == 1 then indent = indent + 4 end
        row:SetPoint("RIGHT", castContent, "RIGHT", -24, 0)

        local step = phrase.step or 0
        -- This line's own setting, not its slice of the list. Showing the slice
        -- read as a budget: the numbers were forced to total 100, so nudging one
        -- line moved every other line's number without anybody having touched
        -- them, and no nudge was worth the same as the last one.
        --
        -- A weight says how heavily this line is favoured against the others and
        -- nothing else. Two lines at 100% are a coin toss; 100% against 50% is
        -- two times out of three. Retired lines read "off" rather than 0%: the
        -- same arithmetic, but one of them says it was a decision.
        row.weight:SetText(step == 0 and "off"
            or string.format("%d%%", math.floor(step / Casts.MAX_WEIGHT * 100 + 0.5)))
        local grey = step == 0
        if grey then
            row.weight:SetTextColor(0.5, 0.5, 0.5)
            row.text:SetTextColor(0.5, 0.5, 0.5)
            row.source:SetTextColor(0.4, 0.4, 0.4)
        else
            row.weight:SetTextColor(1, 0.82, 0)
            row.text:SetTextColor(1, 1, 1)
            row.source:SetTextColor(0.55, 0.55, 0.55)
        end
        -- No marker for a borrowed voice here any more: the picker below the
        -- phrase names it outright, which is the whole point of it being on
        -- show, and saying it twice on one row only crowds the column.
        row.text:SetText(phrase.text)

        row.line1:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            -- The row is wider than the column it can draw in, so the tooltip is
            -- also where you read a line that's too long to fit.
            GameTooltip:AddLine(phrase.text, 1, 1, 1, true)
            if phrase.spoken then
                local heard = (ns.Voice and ns.Voice.GameText
                    and ns.Voice.GameText(phrase.spoken)) or phrase.spoken
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine(L["Pinned"], 0.53, 0.8, 1)
                GameTooltip:AddLine(string.format(L["Plays \"%s\" out loud, whatever the words above read as."],
                    heard), 0.8, 0.8, 0.8, true)
            end
            if phrase.edited then
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine(L["Reworded by you"], 1, 0.82, 0)
                GameTooltip:AddLine(string.format(L["Ships as: %s"], tostring(phrase.orig)), 0.8, 0.8, 0.8, true)
                GameTooltip:AddLine(L["Revert puts it back."], 0.6, 0.6, 0.6, true)
            end
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(L["Click to reword this line. It keeps what you type; Escape puts it back."], 0.6, 0.6, 0.6, true)
            GameTooltip:Show()
        end)
        row.line1:SetScript("OnLeave", function() GameTooltip:Hide() end)

        -- Weights and edits are both addressed by the phrase's identity, which
        -- for a library line is the wording the pack ships, not what it reads as
        -- now. Using the displayed text here would strand the weight on a reword.
        local key, text = castSelectedKey, phrase.orig or phrase.text
        row.down:SetScript("OnClick", function()
            Casts.SetWeight(key, text, step - 1)
            RefreshCasts()
        end)
        row.up:SetScript("OnClick", function()
            Casts.SetWeight(key, text, step + 1)
            RefreshCasts()
        end)

        -- The row shows what this line is set to; the tooltip is where the
        -- consequence goes. Both are worth having and only one of them is worth
        -- putting a +/- against.
        local function weightTip(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(L["How much this line is favoured"], 1, 1, 1)
            GameTooltip:AddLine(L["A weight, not a budget. The lines do not have "
                .. "to add up to anything, and changing one leaves the rest "
                .. "where you set them."], 0.8, 0.8, 0.8, true)
            if step == 0 then
                GameTooltip:AddLine(L["At off this line is retired and never picked."],
                    1, 0.82, 0, true)
            elseif castWeightTotal > 0 then
                GameTooltip:AddLine(string.format(
                    L["As the list stands, it comes up about %d%% of the time."],
                    math.floor(step / castWeightTotal * 100 + 0.5)), 0.6, 0.6, 0.6, true)
            end
            GameTooltip:Show()
        end
        local function hideTip() GameTooltip:Hide() end
        row.down:SetScript("OnEnter", weightTip)
        row.down:SetScript("OnLeave", hideTip)
        row.up:SetScript("OnEnter", weightTip)
        row.up:SetScript("OnLeave", hideTip)

        -- What the line will read as in chat once its %tokens are filled in,
        -- plus what it will sound like when the two differ. Refreshed straight
        -- from the edit box as it is typed in, rather than on the next full
        -- redraw, so the preview keeps up with the typing it is previewing.
        local function updatePreview()
            local template = (castEdit and castEdit.orig == text and castEdit.typed) or phrase.text
            local rendered = Casts.Preview(template, key)
            if not rendered then
                row.preview:SetText(L["|cffcc6666That won't fill in -- check the %tokens.|r"])
                return
            end
            local note = ""
            -- Quotes decide what your tongue rewrites, not whether a pinned
            -- recording plays -- so this is only worth mentioning on a line
            -- with no pin, where the quotes are all the line has.
            if not phrase.spoken and not template:find('"') then
                note = "   |cff909090" .. L["nothing in quotes, so nothing is said aloud"] .. "|r"
            end
            row.preview:SetText("|cffb0b0b0" .. rendered .. "|r" .. note)
        end

        -- What this phrase is pinned to, on every row whether or not it is
        -- being edited. Which lines have a recording and which go out silent is
        -- the question this panel exists to answer, and it has to be answerable
        -- down the list at a glance.
        local Voice = ns.Voice
        local pinned = phrase.spoken
        local said = pinned and Voice and Voice.GameText and Voice.GameText(pinned)
        if pinned then
            local who = Voice and Voice.GameId and ns.GameVoices
                and ns.GameVoices.SpeakerById[Voice.GameId(pinned)]
            -- Who first, then what. The quote can be long and the row cannot
            -- grow, so whichever comes last is the part that gets cut off --
            -- and the speaker is both the shorter of the two and the reason
            -- the line was picked. The whole quote is in the tooltip anyway.
            row.spokenText:SetText((who and ("|cff707070" .. who .. "|r  ") or "")
                .. "|cff88ccff\"" .. (said or pinned) .. "\"|r")
            row.voiceClear:Show()
        else
            row.spokenText:SetText(L["|cff808080nothing pinned -- this line goes out silent|r"])
            row.voiceClear:Hide()
        end

        row.voiceClear:SetScript("OnClick", function()
            Casts.SetPhraseSpoken(key, text, nil)
            castStatusMsg(L["Unpinned. That line goes out silent again."], false)
            RefreshCasts()
        end)

        row.voicePlay:SetScript("OnClick", function()
            if not pinned then
                castStatusMsg(L["Nothing is pinned to that line yet -- press Browse voice lines."], true)
            elseif not (Voice and Voice.Audition) then
                castStatusMsg(L["The voice module isn't loaded."], true)
            elseif Voice.Audition(pinned) then
                castStatusMsg(string.format(L["Played \"%s\"."], tostring(said or pinned)), false)
            else
                -- The catalogue is built from one build of the game and the
                -- player may be running another. Worth saying which of the two
                -- went wrong, because only one of them is fixable from here.
                castStatusMsg(L["Your client doesn't seem to carry that recording."], true)
            end
        end)

        row.voiceBrowse:SetScript("OnClick", function()
            ns.OpenCastVoiceBrowser(function(entry)
                local ok, err = Casts.SetPhraseSpoken(key, text,
                    ns.Voice and ns.Voice.GameRef(entry.id) or nil)
                if ok then
                    castStatusMsg(string.format(L["Now says \"%s\" out loud."], entry.text), false)
                else
                    castStatusMsg(string.format(L["Not set: %s."], tostring(err)), true)
                end
                RefreshCasts()
            end)
        end)

        local editing = (castEdit ~= nil and castEdit.orig == text)
        if editing then
            row:SetHeight(ROW_EDIT_H)
            row.text:Hide()
            row.input:Show()
            row.keep:Show()
            row.discard:Show()
            row.preview:Show()

            -- The box is a view of castEdit.typed, never of the saved phrase.
            -- Seeding it from the phrase was the bug: the list redraws on every
            -- keystroke in the new-phrase field below, and each redraw put the
            -- saved wording back, so anything typed here vanished the moment
            -- anything else on the panel moved.
            if castEdit.focus then
                row.input:SetText(castEdit.typed or phrase.text)
                row.input:SetFocus()
                -- Cursor at the start, nothing selected. These lines are long
                -- enough to run past the right edge of the box, so landing at
                -- the end means landing on a view scrolled away from the words
                -- you clicked. Selecting the lot was worse again: the first
                -- key you pressed replaced the phrase you meant to adjust.
                row.input:HighlightText(0, 0)
                row.input:SetCursorPosition(0)
                castEdit.focus = nil
            elseif not row.input:HasFocus() and row.input:GetText() ~= castEdit.typed then
                -- Redrawn while the cursor is somewhere else. Put the pending
                -- text back, but do not take focus: somebody typing in the
                -- new-phrase field would have the cursor pulled out from under
                -- them on their first keypress.
                row.input:SetText(castEdit.typed or phrase.text)
            end
            updatePreview()
        else
            row:SetHeight(ROW_REST_H)
            row.input:Hide()
            row.keep:Hide()
            row.discard:Hide()
            row.preview:Hide()
            row.text:Show()
        end

        row.input:SetScript("OnTextChanged", function(self)
            if castEdit and castEdit.orig == text then
                castEdit.typed = self:GetText()
                updatePreview()
            end
        end)
        local function keep(self)
            if castEdit then castEdit.typed = row.input:GetText() end
            castFinishEdit(true)
            if castEdit then castEdit.focus = true else row.input:ClearFocus() end
            RefreshCasts()
        end
        local function discard()
            castFinishEdit(false)
            row.input:ClearFocus()
            castStatusMsg(L["Left as it was."], false)
            RefreshCasts()
        end
        row.input:SetScript("OnEnterPressed", keep)
        row.input:SetScript("OnEscapePressed", discard)
        -- Clicking away from the box -- at a different row, at the panel behind
        -- it, at anything -- keeps what is in it. That is the assumption people
        -- arrive with, and the reason this handler exists.
        row.input:SetScript("OnEditFocusLost", function()
            if castEdit and castEdit.orig == text then
                castEdit.typed = row.input:GetText()
                castFinishEdit(true)
                RefreshCasts()
            end
        end)
        row.keep:SetScript("OnClick", keep)
        row.discard:SetScript("OnClick", discard)

        row.line1:SetScript("OnClick", function()
            -- Clicking the row being edited would close the edit under the
            -- cursor mid-typing, which is never what the click meant.
            if editing then return end
            -- Opening this one puts away whichever was open, keeping it.
            if not castFinishEdit(true) then return end
            castEdit = { orig = text, from = phrase.text, typed = phrase.text, focus = true }
            RefreshCasts()
        end)

        row.remove:Show()
        row.remove:SetScript("OnClick", function()
            -- Behind a confirmation because of where it sits: Remove is at the
            -- right edge of the phrase strip and Play is at the right edge of
            -- the strip directly beneath, so the two are a row apart and only
            -- one of them is destructive. Auditioning a line is the thing you
            -- do most while tuning a spell, which is exactly when the misclick
            -- is likeliest.
            --
            -- The dialog says which line, since the button carries no hint of
            -- which row it belongs to once it has your attention, and says what
            -- removing it costs -- those differ, and one of them is permanent.
            local quoted = phrase.text or text
            if voiceOnly then quoted = said or L["(no voice line yet)"] end
            local consequence = phrase.user
                and L["You wrote this one, so it goes for good."]
                or L["It can be brought back with Restore under the list."]
            Compat.ShowConfirm({
                text = string.format(
                    L["Remove this phrase?\n\n\"%s\"\n\n%s"], quoted, consequence),
                acceptText = L["Remove"],
                cancelText = L["Cancel"],
                onAccept = function()
                    local ok, kind = Casts.RemovePhrase(key, text)
                    if castEdit and castEdit.orig == text then castEdit = nil end
                    if not ok then
                        castStatusMsg(L["Couldn't remove that one."], true)
                    elseif kind == "hidden" then
                        castStatusMsg(L["Removed. Restore brings the pack's lines back."], false)
                    else
                        castStatusMsg(L["Deleted that phrase."], false)
                    end
                    RefreshCasts()
                end,
            })
        end)

        if phrase.edited then
            -- A reworded library line still belongs to its pack, so the column
            -- that names the pack offers the way back instead.
            row.action:Show()
            row.source:Hide()
            row.action:SetScript("OnClick", function()
                Casts.ClearPhraseText(key, text)
                if castEdit and castEdit.orig == text then castEdit = nil end
                castStatusMsg(L["Back to the wording the pack ships."], false)
                RefreshCasts()
            end)
        else
            row.action:Hide()
            row.source:Show()
            -- The pack's name, not its id: "Priest", not "priest". The id was
            -- only ever here because the pretty version was over on the left.
            -- Blank for a line you wrote: there is no pack to name.
            row.source:SetText(phrase.user and "" or phraseSourceLabel(phrase))
        end

        if voiceOnly then
            row:SetVoiceLayout(true)
            if pinned then
                local who = Voice and Voice.GameId and ns.GameVoices
                    and ns.GameVoices.SpeakerById[Voice.GameId(pinned)]
                local quote = "\"" .. (said or pinned) .. "\""
                row.text:SetText(step == 0 and ((who and (who .. "  ") or "") .. quote)
                    or ((who and ("|cff909090" .. who .. "|r  ") or "")
                        .. "|cff88ccff" .. quote .. "|r"))
            else
                row.text:SetText(L["|cff808080No voice line yet -- press Browse voice lines.|r"])
            end
            -- Nothing to reword: the words were never going to be seen.
            row.line1:SetScript("OnClick", nil)
            row.line1:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                if pinned then
                    GameTooltip:AddLine("\"" .. (said or pinned) .. "\"", 0.53, 0.8, 1, true)
                else
                    GameTooltip:AddLine(L["No voice line yet"], 1, 1, 1)
                end
                GameTooltip:AddLine(L["On WoW: Forever a spell plays its voice line and "
                    .. "posts nothing in chat: no addon can send an emote from a cast there."],
                    0.8, 0.8, 0.8, true)
                GameTooltip:Show()
            end)
        end

        row:Show()
        anchor = row
    end
    for i = #phrases + 1, #castRows do
        castRows[i]:Hide()
    end

    if castEmptyNote then
        if #phrases == 0 then
            castEmptyNote:SetText(voiceOnly
                and L["No voice lines for this spell yet. Add one below."]
                or (emoteActive and L["No phrases for this emote yet. Write one below."]
                    or L["No phrases for this spell yet. Write one below."]))
            castEmptyNote:ClearAllPoints()
            castEmptyNote:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 4, -10)
            castEmptyNote:SetPoint("RIGHT", castContent, "RIGHT", -24, 0)
            castEmptyNote:Show()
            anchor = castEmptyNote
            indent = indent + 4
        else
            castEmptyNote:Hide()
        end
    end

    -- Only on a spell that has had something taken out of it, so the panel
    -- isn't permanently advertising an undo for a thing nobody did.
    if castHiddenNote then
        local gone = castSelectedKey and Casts.HiddenCount(castSelectedKey) or 0
        if gone > 0 then
            local msg
            if emoteActive then
                msg = gone == 1 and L["One of this emote's pack lines has been removed."]
                    or string.format(L["%d of this emote's pack lines have been removed."], gone)
            else
                msg = gone == 1 and L["One of this spell's pack lines has been removed."]
                    or string.format(L["%d of this spell's pack lines have been removed."], gone)
            end
            castHiddenNote.text:SetText(msg)
            castHiddenNote:ClearAllPoints()
            castHiddenNote:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 4, -10)
            castHiddenNote:SetPoint("RIGHT", castContent, "RIGHT", -24, 0)
            castHiddenNote:Show()
            anchor = castHiddenNote
            indent = indent + 4
        else
            castHiddenNote:Hide()
        end
    end

    if castAddRow then
        castAddRow:ClearAllPoints()
        castAddRow:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", -indent, -14)
        castAddRow:SetPoint("RIGHT", castContent, "RIGHT", -24, 0)
    end

    -- A voice-only spell has nothing to type and nothing to preview, so the
    -- text half of the add row gives way to a button, and the status line
    -- moves up to sit under it.
    if castNewInput then castNewInput:SetShown(not voiceOnly) end
    for _, f in ipairs({ castPanel.addBtn, castPanel.tokenHint,
            castPanel.previewLabel, castPreviewText }) do
        f:SetShown(not voiceOnly)
    end
    if castPanel.addVoiceBtn then castPanel.addVoiceBtn:SetShown(voiceOnly) end
    if voiceOnly and castNewLabel and castSelectedKey then
        castNewLabel:SetText(string.format(L["New voice line for %s"], Casts.DisplayName(castSelectedKey)))
    end
    if castStatus then
        castStatus:ClearAllPoints()
        if voiceOnly then
            castStatus:SetPoint("TOPLEFT", castAddRow, "BOTTOMLEFT", 0, -2)
        else
            castStatus:SetPoint("TOPLEFT", castPreviewText, "BOTTOMLEFT", 0, -6)
        end
        castStatus:SetPoint("RIGHT", castContent, "RIGHT", -24, 0)
    end

    -- Each section ends with its frequency sliders, under the editor when the
    -- editor is open there and under the picker when it isn't. castStatus sits
    -- 6px in from the section's left edge.
    if castChanceSlider and emoteChance and castSpellDropdown and emoteDrop and castStatus then
        if emoteActive then
            castChanceSlider:SetPoint("TOPLEFT", castSpellDropdown, "BOTTOMLEFT", 4, -34)
            emoteChance:SetPoint("TOPLEFT", castStatus, "BOTTOMLEFT", -2, -34)
        else
            castChanceSlider:SetPoint("TOPLEFT", castStatus, "BOTTOMLEFT", -2, -34)
            emoteChance:SetPoint("TOPLEFT", emoteDrop, "BOTTOMLEFT", 4, -34)
        end
    end

    -- Preview whatever is being typed, so a phrase can be checked before it's
    -- saved; falls back to rolling one of the existing lines.
    if castPreviewText then
        local typed = castNewInput and castNewInput:GetText() or ""
        local spellName = castSelectedKey and Casts.DisplayName(castSelectedKey) or nil
        local line
        if typed:gsub("%s", "") ~= "" then
            line = Casts.Preview(typed, spellName)
        elseif phrases[1] then
            line = Casts.Preview(phrases[1].text, spellName)
        end
        castPreviewText:SetText(line or L["|cff808080Add a phrase to see how it will read.|r"])
    end

    if castContent and castContent.SetContentHeight and castPanel._lastChild then
        local top = castContent:GetTop()
        local bot = castPanel._lastChild:GetBottom()
        if top and bot and top > bot then
            castContent:SetContentHeight(top - bot + 24)
        end
    end
end

--=========================================================================--
--  Profiles -- move a configuration between characters and installs
--=========================================================================--
-- Saved variables are welded to one account, realm and character on one client
-- install. That is invisible right up until the ground moves: a beta realm
-- closes, a character is rerolled under a new name, or you want the setup you
-- spent an evening building to exist on an alt. Copying files out of WTF helps
-- with none of those, because the destination path does not exist yet or is
-- spelled differently. A string you can paste anywhere does.
local profilePanel, profileOutput, profileInput, profileStatus

local function profileStatusMsg(text, isError)
    if not profileStatus then return end
    profileStatus:SetText((isError and "|cffff5555" or "|cff55ff55") .. text .. "|r")
end

-- Shared by the panel's Import button and by /glyphic profile import, so the
-- warning and the wording cannot drift apart between the two routes.
function ns.ConfirmProfileImport(parsed)
    local from = parsed.char or L["another character"]
    local when = (parsed.when and parsed.when ~= "") and string.format(L[" on %s"], parsed.when) or ""
    local hasColors = type(parsed.colors) == "table"

    local body = string.format(L["Replace this character's Glyphic settings with the profile "
        .. "from |cffffff00%s|r%s?"], from, when) .. "\n\n"
        .. L["|cffff8080Everything currently set on this character is overwritten|r -- language, "
        .. "fluency, accents, channels, audible phrases and any languages you invented."]
    if hasColors then
        body = body .. "\n\n" .. L["The account-wide colour palette is included, so this affects every character."]
    end
    body = body .. "\n\n" .. L["This cannot be undone."]

    Compat.ShowConfirm({
        text = body,
        acceptText = L["Replace"],
        cancelText = L["Cancel"],
        onAccept = function()
            local applied, err = ns.Profile.Apply(parsed)
            if not applied then
                profileStatusMsg(string.format(L["Import failed: %s"], tostring(err)), true)
                ns.Print(string.format(L["|cffff0000Import failed:|r %s"], tostring(err)))
                return
            end
            -- A reload rather than a refresh. Settings are read by a dozen
            -- modules that cache derived state (colour tables, the language
            -- list, cast lookups), and chasing every one of them to invalidate
            -- correctly is a far bigger surface for a bug than simply starting
            -- again from the saved variables we just wrote.
            ns.Print(string.format(L["Profile imported from |cffffff00%s|r. Reloading the interface..."], from))
            if ReloadUI then ReloadUI() end
        end,
    })
end

function ns.ShowProfileCode()
    if not profileOutput then return end
    local code, info = ns.Profile.Export()
    if not code then
        profileStatusMsg(string.format(L["Could not build a code: %s"], tostring(info)), true)
        return
    end
    profileOutput:SetText(code)
    profileOutput:SetFocus()
    profileOutput:HighlightText()
    if info and info.skipped and info.skipped > 0 then
        -- Should be impossible. Said out loud anyway, because the alternative
        -- is a player restoring a backup and quietly finding something absent.
        profileStatusMsg(string.format(L["%d setting(s) could not be saved into the code."], info.skipped), true)
    else
        profileStatusMsg(L["Code ready -- it is selected, so press Ctrl+C now."], false)
    end
end

--=========================================================================--
--  Challenges -- a published arrangement, and how far you got with it
--=========================================================================--
-- Everything else in the options is a preference. This is the opposite: a
-- fixed configuration you agree to, so that two people who say they did the
-- same thing actually did. The panel's whole job is to make the bargain
-- legible before it is struck -- what gets hidden, what gets wiped, what
-- stops being yours to change -- and then to keep score.

-- Shared by the panel's Abandon button and /glyphic challenge abandon, so the
-- warning cannot drift between the two routes.
function ns.ConfirmChallengeAbandon()
    local C = ns.Challenge
    local record = C and C.Record()
    if not record then return end
    Compat.ShowConfirm({
        text = string.format(L["Stop |cffffd200%s|r at level %s?"], record.name,
                tostring(record.level or "?")) .. "\n\n"
            .. L["|cffff8080This is permanent. The run ends here and cannot be "
            .. "resumed, restarted or undone|r -- not on this character, "
            .. "which has already spent the levels a run begins at.\n\n"
            .. "Your settings go back to what they were before it started, "
            .. "and you |cff80ff80keep every word you learned|r. You did "
            .. "learn them."],
        acceptText = L["Stop the run"],
        cancelText = L["Keep going"],
        onAccept = function()
            C.Abandon()
            ns.Print(L["Challenge stopped. Your settings are back as they were."])
            if ns.OnSettingsChanged then ns.OnSettingsChanged() end
        end,
    })
end

local function RefreshChallenge()
    if not CH.panel then return end
    local C = ns.Challenge
    if not C then return end
    -- Audited on the way in, which is also what keeps the level current:
    -- there is no event for "you dinged" worth registering for one number,
    -- and anyone reading their record has just opened the panel.
    C.Audit()
    local record = C.Record()

    CH.panelStatus:SetText(CH.statusText())

    -- The picker doubles as the record of which tier you took, so it is never
    -- hidden during a run -- only frozen. A panel that swapped its contents
    -- at the start would hide the one thing you most want to reread at level
    -- 30.
    local shown = record and C.Current() and C.Current().difficulty or CH.picked
    local tierDef = C.Difficulty(C.DEFAULT, shown)
    if CH.tierDrop then
        CH.tierDrop:SetSelected(shown, tierDef and tierDef.label or shown)
        CH.setLocked(CH.tierDrop, record ~= nil)
        -- The dropdown has no label of its own, so the frozen state has to be
        -- said on the thing that does show text.
        CH.tierDrop.label:SetTextColor(record and 0.6 or 1, record and 0.6 or 1,
            record and 0.6 or 1)
    end
    if CH.tierBlurb then
        CH.tierBlurb:SetText((tierDef and tierDef.blurb) or "")
        -- Sized to what it says rather than to a number. The three
        -- descriptions are two, four and six lines, so a fixed height is
        -- either too tall for Easy or too short for Hard, and too short
        -- means the requirements below are printed over the end of it.
        if CH.tierBlurb.GetStringHeight and not CH.tierBlurb._tucked then
            local h = CH.tierBlurb:GetStringHeight() or 0
            CH.tierBlurb:SetHeight(math.max(32, math.ceil(h) + 2))
        end
    end

    -- Requirements, each with its own tick or cross, so somebody refused
    -- entry can see which line refused them.
    for i, line in ipairs(CH.reqs) do
        local req = C.Requirements(C.DEFAULT)[i]
        if not req then
            line:SetText("")
        elseif req.note then
            line:SetText("|cff808080-  " .. req.text .. "|r")
        elseif req.met then
            line:SetText("|cff55ff55OK|r  " .. req.text)
        else
            line:SetText("|cffff5555X|r  " .. req.text
                .. (req.detail and (" |cff808080(" .. req.detail .. ")|r") or ""))
        end
    end

    CH.startBtn:SetShown(record == nil)
    CH.abandonBtn:SetShown(record ~= nil)
    CH.reqHeader:SetShown(record == nil)
    for _, line in ipairs(CH.reqs) do line:SetShown(record == nil) end

    -- Greyed rather than live-and-complaining. A button you can press that
    -- answers with an error is a button that lied about being pressable, and
    -- the crossed-out line above it has already given the reason.
    if C.CanStart(C.DEFAULT) then
        CH.startBtn:Enable()
    else
        CH.startBtn:Disable()
    end

    -- The score. Blank space while there is nothing to say rather than a row
    -- of zeroes, which reads as a broken panel.
    if record then
        local lines = {
            string.format(L["Started %s at level %s"],
                (record.startedAt ~= "" and record.startedAt) or L["recently"],
                tostring(record.startLevel or "?")),
            string.format(record.quests == 1
                    and L["Now level |cffffff00%s|r after |cffffff00%d|r quest"]
                    or L["Now level |cffffff00%s|r after |cffffff00%d|r quests"],
                tostring(record.level or "?"), record.quests),
        }
        -- Mythic's own progress bar, in words rather than a bar. Both numbers,
        -- because they answer different questions and the first moves long
        -- before the second does anything visible: squaring means a quarter of
        -- the way to fluent leaves 94% of a sentence foreign, and a panel
        -- reporting only "6% understood" after thirty quests reads as a
        -- feature that is not working rather than one that is working slowly.
        local progress, english = C.Intelligibility()
        if progress then
            lines[#lines + 1] = string.format(L["Local tongues |cffffff00%d%%|r -- |cffffff00%d%%|r "
                .. "of what you say now leaves as plain English"],
                math.floor(progress * 100 + 0.5), math.floor(english * 100 + 0.5))
        end
        if #record.tongues == 0 then
            lines[#lines + 1] = L["|cff808080No tongue has taught you anything yet.|r"]
        else
            local parts = {}
            for i = 1, #record.tongues do
                parts[#parts + 1] = record.tongues[i].name .. " |cffffff00"
                    .. record.tongues[i].percent .. "%|r"
            end
            lines[#lines + 1] = table.concat(parts, "   ")
        end
        if record.broken then
            lines[#lines + 1] = "|cffff4040" .. (C.BrokenText() or "") .. "|r"
        end
        CH.recordHeader:Show()
        CH.recordText:SetText(table.concat(lines, "\n"))
    else
        CH.recordHeader:Hide()
        CH.recordText:SetText("")
    end

    -- Size the scroll child to the last element so the panel fits its
    -- window. Last, because everything above here can change how tall the
    -- page is -- the tier description most of all.
    if CH.content and CH.content.SetContentHeight and CH.panel._lastChild then
        local top = CH.content:GetTop()
        local bot = CH.panel._lastChild:GetBottom()
        if top and bot and top > bot then
            CH.content:SetContentHeight(top - bot + 20)
        end
    end
end

local function BuildChallengePanel()
    CH.panel = Compat.CreateOptionsPanel("TonguesOfAzerothChallengeOptions")
    CH.panel.name = L["Challenges"]
    CH.panel.parent = mainPanel.name
    local panel = CH.panel
    local C = ns.Challenge
    local def = C and C.Definition(C.DEFAULT)
    CH.picked = (C and C.DEFAULT_DIFFICULTY) or "medium"

    -- Scrolling, like every other panel. It was a flat page while the three
    -- tier descriptions were two lines each; Hard's is six now, and a fixed
    -- page answers a description that grew by pushing the Start button off
    -- the bottom of the window with nothing on screen to say why.
    local content = Compat.CreateScrollContent(panel, 700)
    CH.content = content

    local title = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", content, "TOPLEFT", 16, -16)
    title:SetText(L["Challenges"])

    local subtitle = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    subtitle:SetPoint("RIGHT", content, "RIGHT", -32, 0)
    subtitle:SetJustifyH("LEFT")
    if subtitle.SetWordWrap then subtitle:SetWordWrap(true) end
    subtitle:SetText(L["A fixed arrangement of settings, agreed to rather than "
        .. "tuned. While one is running the switches it uses stop being yours "
        .. "to change, so that two people who say they did this did the same "
        .. "thing. Nothing here is needed to use immersion normally -- the "
        .. "ordinary switches are on |cffffd200Settings > Immersion|r and work "
        .. "on their own."])
    panel.pageInfo = Compat.Collapse(subtitle)

    CH.panelStatus = content:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    CH.panelStatus:SetPoint("TOPLEFT", subtitle, "BOTTOMLEFT", 0, -14)
    CH.panelStatus:SetPoint("RIGHT", content, "RIGHT", -32, 0)
    CH.panelStatus:SetJustifyH("LEFT")

    local nameLabel = sectionHeader(content, (def and def.name) or L["Stranger"], 32)
    nameLabel:SetPoint("TOPLEFT", CH.panelStatus, "BOTTOMLEFT", 0, -24)

    local blurb = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    blurb:SetPoint("TOPLEFT", nameLabel, "BOTTOMLEFT", 0, -6)
    blurb:SetPoint("RIGHT", content, "RIGHT", -32, 0)
    blurb:SetJustifyH("LEFT")
    if blurb.SetWordWrap then blurb:SetWordWrap(true) end
    blurb:SetText((def and def.blurb) or "")
    Compat.Tuck(content, blurb, nameLabel)

    -- One dropdown and one description, rather than a checkbox and a
    -- paragraph per tier. Three stacked blurbs is three paragraphs of small
    -- grey text to read before the single decision they inform, and the two
    -- you did not pick stay on screen afterwards saying nothing.
    local tierLabel = sectionHeader(content, L["Difficulty"], 32)
    tierLabel:SetPoint("TOPLEFT", blurb, "BOTTOMLEFT", 0, -24)

    CH.tierDrop = Compat.CreateDropdown(content, 200)
    CH.tierDrop:SetPoint("TOPLEFT", tierLabel, "BOTTOMLEFT", 0, -8)
    do
        local items = {}
        for _, id in ipairs((def and def.order) or {}) do
            items[#items + 1] = { value = id, text = def.difficulties[id].label }
        end
        CH.tierDrop:SetItems(items)
        CH.tierDrop.onSelect = function(value)
            CH.picked = value
            RefreshChallenge()
        end
    end

    CH.tierBlurb = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    CH.tierBlurb:SetPoint("TOPLEFT", CH.tierDrop, "BOTTOMLEFT", 2, -8)
    CH.tierBlurb:SetPoint("RIGHT", content, "RIGHT", -32, 0)
    CH.tierBlurb:SetJustifyH("LEFT")
    CH.tierBlurb:SetJustifyV("TOP")
    CH.tierBlurb:SetHeight(32)
    if CH.tierBlurb.SetWordWrap then CH.tierBlurb:SetWordWrap(true) end
    Compat.Tuck(content, CH.tierBlurb, CH.tierDrop)

    CH.reqHeader = sectionHeader(content, L["Before you can start"], 32)
    CH.reqHeader:SetPoint("TOPLEFT", CH.tierBlurb, "BOTTOMLEFT", -2, -22)

    CH.reqs = {}
    local reqAnchor = CH.reqHeader
    for i = 1, #((C and C.Requirements(C.DEFAULT)) or {}) do
        local line = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        line:SetPoint("TOPLEFT", reqAnchor, "BOTTOMLEFT", (i == 1) and 6 or 0, -6)
        line:SetPoint("RIGHT", content, "RIGHT", -32, 0)
        line:SetJustifyH("LEFT")
        CH.reqs[i] = line
        reqAnchor = line
    end

    CH.startBtn = CreateFrame("Button", nil, content)
    styleButton(CH.startBtn, L["Start"], 130)
    CH.startBtn:SetPoint("TOPLEFT", reqAnchor, "BOTTOMLEFT", -6, -16)
    CH.startBtn:SetScript("OnClick", function()
        local ok, why = C.CanStart(C.DEFAULT)
        if not ok then
            ns.Print(string.format(L["|cffff0000Cannot start:|r %s"], tostring(why)))
            return
        end
        local tierDef = C.Difficulty(C.DEFAULT, CH.picked)
        -- Spelled out only for the tier that does it. The voice lock is the
        -- thing a player is most likely to regret agreeing to without having
        -- read it -- it is sixty levels of never sending a readable sentence
        -- -- so it gets its own paragraph rather than a clause.
        local extra = ""
        if tierDef.settings and tierDef.settings.inCharacter then
            extra = "\n\n" .. L["|cffff8080You speak in character on every channel for "
                .. "the whole run and cannot switch it off|r, in a tongue "
                .. "nobody else knows. Learning the languages you were born "
                .. "speaking is what makes you readable again."]
        end
        Compat.ShowConfirm({
            text = string.format(L["Start |cffffd200%s|r on |cffffff00%s|r?"], def.name, tierDef.label)
                .. "\n\n"
                .. L["|cffff8080Every language this character has learned is "
                .. "wiped|r, back to nothing.\n\n"
                .. "Full immersion, NPC speech and quest text are switched on "
                .. "and locked until you reach max level or abandon the run."]
                .. extra,
            acceptText = L["Start"],
            cancelText = L["Cancel"],
            onAccept = function()
                local started, err = C.Start(C.DEFAULT, CH.picked)
                if not started then
                    ns.Print(string.format(L["|cffff0000Cannot start:|r %s"], tostring(err)))
                    return
                end
                ns.Print(string.format(L["|cffffd200%s|r begins. Good luck."], def.name))
                if ns.OnSettingsChanged then ns.OnSettingsChanged() end
            end,
        })
    end)

    -- "Stop the run" rather than "Abandon": abandoning is what you do to a
    -- quest, and this is the only control on the panel that ends something
    -- permanently. The word should say that before the dialog has to.
    CH.abandonBtn = CreateFrame("Button", nil, content)
    styleButton(CH.abandonBtn, L["Stop the run"], 130)
    CH.abandonBtn:SetPoint("TOPLEFT", CH.startBtn, "TOPLEFT")
    CH.abandonBtn:SetScript("OnClick", function()
        ns.ConfirmChallengeAbandon()
    end)

    CH.recordHeader = sectionHeader(content, L["Your run"], 32)
    CH.recordHeader:SetPoint("TOPLEFT", CH.startBtn, "BOTTOMLEFT", 6, -24)

    CH.recordText = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    CH.recordText:SetPoint("TOPLEFT", CH.recordHeader, "BOTTOMLEFT", 0, -8)
    CH.recordText:SetPoint("RIGHT", content, "RIGHT", -32, 0)
    CH.recordText:SetJustifyH("LEFT")
    CH.recordText:SetJustifyV("TOP")
    panel._content = content
    panel._lastChild = CH.recordText

    panel.refresh = RefreshChallenge
    panel:SetScript("OnShow", RefreshChallenge)
end

local function BuildProfilePanel()
    profilePanel = Compat.CreateOptionsPanel("TonguesOfAzerothProfileOptions")
    profilePanel.name = L["Profiles"]
    profilePanel.parent = mainPanel.name

    local title = profilePanel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(L["Profiles"])

    local subtitle = profilePanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    subtitle:SetPoint("RIGHT", profilePanel, "RIGHT", -32, 0)
    subtitle:SetJustifyH("LEFT")
    if subtitle.SetWordWrap then subtitle:SetWordWrap(true) end
    subtitle:SetText(L["Copy this character's whole setup into a code you can paste onto another character, another realm, or another install. Useful before a beta ends, or to set up an alt in one step."])
    profilePanel.pageInfo = Compat.Collapse(subtitle)

    -- Export
    local outLabel = sectionHeader(profilePanel, L["Save a copy"], 32)
    outLabel:SetPoint("TOPLEFT", subtitle, "BOTTOMLEFT", 0, -24)

    local outHint = profilePanel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    outHint:SetPoint("TOPLEFT", outLabel, "BOTTOMLEFT", 0, -4)
    outHint:SetPoint("RIGHT", profilePanel, "RIGHT", -32, 0)
    outHint:SetJustifyH("LEFT")
    if outHint.SetWordWrap then outHint:SetWordWrap(true) end
    outHint:SetText(L["Includes your language, fluency, accents, channels, audible phrases, invented languages and the shared colour palette. Keep the code somewhere outside the game."])
    Compat.Tuck(profilePanel, outHint, outLabel)

    profileOutput = CreateFrame("EditBox", "TonguesOfAzerothProfileOut", profilePanel, "InputBoxTemplate")
    profileOutput:SetPoint("TOPLEFT", outHint, "BOTTOMLEFT", 6, -8)
    profileOutput:SetSize(470, 20)
    profileOutput:SetAutoFocus(false)
    -- A profile code is thousands of characters where a language share code is
    -- dozens. The default cap would silently truncate it, and a truncated code
    -- is exactly what the checksum exists to reject -- so the player would be
    -- handed a backup that refuses to restore.
    profileOutput:SetMaxLetters(0)
    profileOutput:SetScript("OnEnterPressed", profileOutput.ClearFocus)
    profileOutput:SetScript("OnEscapePressed", profileOutput.ClearFocus)
    profileOutput:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)

    local makeBtn = CreateFrame("Button", nil, profilePanel)
    makeBtn:SetPoint("TOPLEFT", profileOutput, "BOTTOMLEFT", -6, -12)
    styleButton(makeBtn, L["Create code"], 120)
    makeBtn:SetScript("OnClick", ns.ShowProfileCode)

    -- Import
    local inLabel = sectionHeader(profilePanel, L["Restore a copy"], 32)
    inLabel:SetPoint("TOPLEFT", makeBtn, "BOTTOMLEFT", 6, -26)

    local inHint = profilePanel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    inHint:SetPoint("TOPLEFT", inLabel, "BOTTOMLEFT", 0, -4)
    inHint:SetPoint("RIGHT", profilePanel, "RIGHT", -32, 0)
    inHint:SetJustifyH("LEFT")
    if inHint.SetWordWrap then inHint:SetWordWrap(true) end
    inHint:SetText(L["Paste a code and press Import. This replaces everything on this character, so you will be asked to confirm first."])
    Compat.Tuck(profilePanel, inHint, inLabel)

    profileInput = CreateFrame("EditBox", "TonguesOfAzerothProfileIn", profilePanel, "InputBoxTemplate")
    profileInput:SetPoint("TOPLEFT", inHint, "BOTTOMLEFT", 6, -8)
    profileInput:SetSize(470, 20)
    profileInput:SetAutoFocus(false)
    profileInput:SetMaxLetters(0)
    profileInput:SetScript("OnEscapePressed", profileInput.ClearFocus)

    local importBtn = CreateFrame("Button", nil, profilePanel)
    importBtn:SetPoint("TOPLEFT", profileInput, "BOTTOMLEFT", -6, -12)
    styleButton(importBtn, L["Import"], 120)
    importBtn:SetScript("OnClick", function()
        local code = profileInput:GetText() or ""
        if code:gsub("%s", "") == "" then
            profileStatusMsg(L["Paste a profile code into the box first."], true)
            return
        end
        -- Parsed before the confirmation, never after: the player is told who
        -- the profile belongs to and when it was made, so they can answer the
        -- question rather than guess at it.
        local parsed, err = ns.Profile.Parse(code)
        if not parsed then
            profileStatusMsg(tostring(err), true)
            return
        end
        ns.ConfirmProfileImport(parsed)
    end)

    profileStatus = profilePanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    profileStatus:SetPoint("TOPLEFT", importBtn, "BOTTOMLEFT", 6, -16)
    profileStatus:SetPoint("RIGHT", profilePanel, "RIGHT", -32, 0)
    profileStatus:SetJustifyH("LEFT")
    if profileStatus.SetWordWrap then profileStatus:SetWordWrap(true) end
    profileStatus:SetText("")
end

local function BuildCastPanel()
    castPanel = Compat.CreateOptionsPanel("TonguesOfAzerothCastOptions")
    castPanel.name = L["Audible Phrases"]
    castPanel.parent = mainPanel.name

    local content = Compat.CreateScrollContent(castPanel, 900)
    castContent = content

    local title = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(L["Audible Phrases"])

    local subtitle = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    subtitle:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    subtitle:SetJustifyH("LEFT")
    if subtitle.SetWordWrap then subtitle:SetWordWrap(true) end
    subtitle:SetText(L["Speak a line of your own when a spell lands or you emote -- Corvin roars \"Nuk'luk!\" -- in whatever tongue you're currently speaking. Words in \"quotes\" are spoken aloud and get translated; the rest is narration and stays in English. A phrase goes out as an emote, so it is only translated while |cffffd200Emote|r is ticked under |cffffd200Chat Channels|r."])
    castPanel.pageInfo = Compat.Collapse(subtitle)

    local limits = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    limits:SetPoint("TOPLEFT", subtitle, "BOTTOMLEFT", 0, -10)
    limits:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    limits:SetJustifyH("LEFT")
    if limits.SetWordWrap then limits:SetWordWrap(true) end
    if Compat.IsForever() then
        limits:SetText(L["|cffffd200Heads-up:|r on WoW: Forever a spell's phrase is a voice line and nothing else. Forever only lets an addon post an emote when you press a key, which a spell going off is not -- so a spell plays the line you pick, and nothing appears in chat. Other Glyphic players hear it only while they are grouped with you and can see you. Emote phrases still go out as text, because they ride on the emote you typed."])
    else
        limits:SetText(L["|cffffd200Heads-up:|r lines go out as emotes. /say and /yell need a real keypress, so no addon can send them from a cast -- and during raid encounters, Mythic+ and rated PvP Blizzard blocks addon chat entirely, where the line is shown to you alone instead."])
    end

    --  Spells --------------------------------------------------------------
    -- Three sections -- Spells, Emotes, Hearing other players -- each under a
    -- divider. The phrase editor is shared and opens beneath whichever of the
    -- first two owns the selection; RefreshCasts moves the sections around it.
    local spellsHeader = sectionHeader(content, L["Spells"])
    spellsHeader:SetPoint("TOPLEFT", limits, "BOTTOMLEFT", 0, -24)
    Compat.Tuck(content, limits, spellsHeader)

    castEnableCheck = Compat.CreateCheckbox(content, L["Speak a phrase when I cast something"])
    castEnableCheck:SetPoint("TOPLEFT", spellsHeader, "BOTTOMLEFT", 0, -8)
    castEnableCheck:SetScript("OnClick", function(self)
        castDB().enabled = self:GetChecked() and true or false
        RefreshCasts()
    end)

    castPetCheck = Compat.CreateCheckbox(content, L["Also speak for my pet's abilities"])
    castPetCheck:SetPoint("TOPLEFT", castEnableCheck, "BOTTOMLEFT", 0, -6)
    castPetCheck:SetScript("OnClick", function(self)
        castDB().pets = self:GetChecked() and true or false
    end)

    -- How often and how quietly come after the spells themselves: you set up
    -- what a spell says before you tune how often it says it. RefreshCasts
    -- hangs these under the phrase editor, or under the picker when the
    -- editor is open on an emote instead.
    castChanceSlider = Compat.CreateSlider(content, 0, 100, 5, L["How often"], L["0 - Never"], L["100 - Every cast"])
    castChanceSlider:SetWidth(320)
    castChanceSlider:SetScript("OnValueChanged", function(self, value)
        value = math.floor(value / 5 + 0.5) * 5
        castDB().chance = value
        self.valueText:SetText(value .. "%")
    end)

    castGapSlider = Compat.CreateSlider(content, 0, 120, 5, L["Quiet time after a line"], "0s", L["2 min"])
    castGapSlider:SetPoint("TOPLEFT", castChanceSlider, "BOTTOMLEFT", 0, -40)
    castGapSlider:SetWidth(320)
    castGapSlider:SetScript("OnValueChanged", function(self, value)
        value = math.floor(value / 5 + 0.5) * 5
        castDB().gap = value
        self.valueText:SetText(value == 0 and L["No pause"] or string.format(L["%d seconds"], value))
    end)

    castSpellGapSlider = Compat.CreateSlider(content, 0, 300, 15, L["...and for the same spell"], "0s", L["5 min"])
    castSpellGapSlider:SetPoint("TOPLEFT", castGapSlider, "BOTTOMLEFT", 0, -40)
    castSpellGapSlider:SetWidth(320)
    castSpellGapSlider:SetScript("OnValueChanged", function(self, value)
        value = math.floor(value / 15 + 0.5) * 15
        castDB().spellGap = value
        self.valueText:SetText(value == 0 and L["No pause"] or string.format(L["%d seconds"], value))
    end)

    local throttleHint = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    throttleHint:SetPoint("TOPLEFT", castSpellGapSlider, "BOTTOMLEFT", -4, -34)
    throttleHint:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    throttleHint:SetJustifyH("LEFT")
    if throttleHint.SetWordWrap then throttleHint:SetWordWrap(true) end
    throttleHint:SetText(L["The two pauses are what keep a spammable spell from turning your emotes into a wall of text. A cast that rolls a phrase while either pause is running simply stays quiet."])
    Compat.Tuck(content, throttleHint, castGapSlider.titleText)

    --  The spell being edited --------------------------------------------
    castFilterSpellbookCheck = Compat.CreateCheckbox(content, L["Only show spells I can cast"])
    castFilterSpellbookCheck:SetPoint("TOPLEFT", castPetCheck, "BOTTOMLEFT", 0, -10)
    castChanceSlider:SetPoint("TOPLEFT", castStatus or castMuteCheck or castFilterSpellbookCheck,
        "BOTTOMLEFT", 4, -34)
    castFilterSpellbookCheck:SetScript("OnClick", function(self)
        castDB().filterSpellbook = self:GetChecked() and true or false
        RefreshCasts()
    end)

    castSpellDropdown = Compat.CreateDropdown(content, 240)
    castSpellDropdown:SetPoint("TOPLEFT", castFilterSpellbookCheck, "BOTTOMLEFT", 0, -6)
    castSpellDropdown.onSelect = function(value)
        if value then noteSpellKey(value) end
        castLeaveEdit()
        castSelectedKey = value
        castStatusMsg("", false)
        RefreshCasts()
    end

    -- Adding a spell the library doesn't cover. The keybind is the fast way in
    -- (hover it on your bars and press it); this is the way that works when
    -- you'd rather type, or the spell isn't on a bar at all.
    local addSpellInput = CreateFrame("EditBox", "TonguesOfAzerothCastSpell", content, "InputBoxTemplate")
    -- Right edge follows the content rather than a fixed width, so the box takes
    -- whatever room is left beside the dropdown instead of running past the edge
    -- on a narrower canvas.
    addSpellInput:SetPoint("LEFT", castSpellDropdown, "RIGHT", 16, 0)
    addSpellInput:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    addSpellInput:SetHeight(20)
    addSpellInput:SetAutoFocus(false)
    addSpellInput:SetScript("OnEscapePressed", addSpellInput.ClearFocus)

    local function pickTypedSpell()
        local typed = addSpellInput:GetText() or ""
        local key = Casts.EmoteKey(typed)
        if not key then
            key = Casts.Key(typed)
            if not key then
                castStatusMsg(L["Type a spell's name first."], true)
                return
            end
            Casts.NoteSpellName((typed:gsub("^%s+", ""):gsub("%s+$", "")))
        end
        castLeaveEdit()
        castSelectedKey = key
        addSpellInput:SetText("")
        addSpellInput:ClearFocus()
        castStatusMsg(string.format(L["Editing %s -- add a phrase below."], Casts.DisplayName(key)), false)
        RefreshCasts()
    end
    addSpellInput:SetScript("OnEnterPressed", pickTypedSpell)

    local addSpellHint = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    addSpellHint:SetPoint("TOPLEFT", addSpellInput, "BOTTOMLEFT", 0, -3)
    addSpellHint:SetPoint("TOPRIGHT", addSpellInput, "BOTTOMRIGHT", 0, -3)
    addSpellHint:SetJustifyH("LEFT")
    addSpellHint:SetText(L["or type a spell name and press Enter"])

    castMuteCheck = Compat.CreateCheckbox(content, L["Never speak for this spell"])
    castMuteCheck:SetPoint("TOPLEFT", castSpellDropdown, "BOTTOMLEFT", 0, -10)
    castMuteCheck:SetScript("OnClick", function(self)
        if not castSelectedKey then return end
        Casts.SetMuted(castSelectedKey, self:GetChecked() and true or false)
        RefreshCasts()
    end)

    -- A legend for the number at the head of every phrase row. Without it the
    -- column is a bare figure between two nudge buttons, and the one thing a
    -- reader cannot work out from looking is what it is a figure of.
    castWeightHeader = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    castWeightHeader:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    castWeightHeader:SetJustifyH("LEFT")
    if castWeightHeader.SetWordWrap then castWeightHeader:SetWordWrap(true) end
    castWeightHeader:SetText(L["The |cffffd200%|r on each line is how much it is favoured, not a share of a hundred -- two lines at 100% are a coin toss. Nudge it with |cffffd200-|r and |cffffd200+|r; take a line down to |cffffd200off|r to keep it in the list but never say it. |cffffd200Remove|r takes it out of the list altogether."])
    Compat.Tuck(content, castWeightHeader, nil, L["What the % means"])

    castEmptyNote = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    castEmptyNote:SetJustifyH("LEFT")
    if castEmptyNote.SetWordWrap then castEmptyNote:SetWordWrap(true) end
    castEmptyNote:SetText(L["No phrases for this spell yet. Write one below."])
    castEmptyNote:Hide()

    -- Shown under the list once something has been removed from this spell.
    -- A pack line cannot be typed back from memory the way one of your own can,
    -- so removing one has to be undoable or it is a trap.
    castHiddenNote = CreateFrame("Frame", nil, content)
    castHiddenNote:SetHeight(22)
    castHiddenNote.text = castHiddenNote:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    castHiddenNote.text:SetPoint("LEFT", castHiddenNote, "LEFT", 0, 0)
    castHiddenNote.text:SetJustifyH("LEFT")

    castHiddenNote.restore = CreateFrame("Button", nil, castHiddenNote)
    Compat.PanelButton(castHiddenNote.restore, L["Restore"], 76, 18, "GameFontNormalSmall")
    castHiddenNote.restore:SetPoint("LEFT", castHiddenNote.text, "RIGHT", 10, 0)
    castHiddenNote.restore:SetScript("OnClick", function()
        local n = Casts.RestoreHidden(castSelectedKey)
        castStatusMsg(n == 1 and L["Put that line back."]
            or string.format(L["Put %d lines back."], n), false)
        RefreshCasts()
    end)
    castHiddenNote:Hide()

    --  Adding a phrase ---------------------------------------------------
    castAddRow = CreateFrame("Frame", nil, content)
    castAddRow:SetHeight(46)

    castNewLabel = castAddRow:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    castNewLabel:SetPoint("TOPLEFT", castAddRow, "TOPLEFT", 0, 0)
    castNewLabel:SetText(L["New phrase"])

    -- The Add button hangs off the input's right, so the input has to leave room
    -- for it instead of claiming a fixed width. At 440 the pair wanted 526 inside
    -- a row only as wide as the options canvas allows, which pushed the button
    -- clean off the panel and clipped the input with it.
    local ADD_BTN_W = 70

    castNewInput = CreateFrame("EditBox", "TonguesOfAzerothCastPhrase", castAddRow, "InputBoxTemplate")
    castNewInput:SetPoint("TOPLEFT", castNewLabel, "BOTTOMLEFT", 6, -6)
    castNewInput:SetPoint("RIGHT", castAddRow, "RIGHT", -(ADD_BTN_W + 10), 0)
    castNewInput:SetHeight(20)
    castNewInput:SetAutoFocus(false)
    castNewInput:SetScript("OnTextChanged", function() RefreshCasts() end)
    castNewInput:SetScript("OnEscapePressed", castNewInput.ClearFocus)

    local function addTypedPhrase()
        if not castSelectedKey then
            castStatusMsg(L["Pick a spell or an emote first."], true)
            return
        end
        local text = castNewInput:GetText() or ""
        local ok, err = Casts.AddPhrase(castSelectedKey, text)
        if ok then
            castNewInput:SetText("")
            castStatusMsg(L["Added."], false)
        else
            castStatusMsg(string.format(L["Not added: %s."], tostring(err)), true)
        end
        RefreshCasts()
    end
    castNewInput:SetScript("OnEnterPressed", addTypedPhrase)

    local addBtn = CreateFrame("Button", nil, castAddRow)
    Compat.PanelButton(addBtn, L["Add"], ADD_BTN_W, 22)
    addBtn:SetPoint("LEFT", castNewInput, "RIGHT", 10, 0)
    addBtn:SetScript("OnClick", addTypedPhrase)
    castPanel.addBtn = addBtn

    -- The add row for a voice-only spell on WoW: Forever, where there is no
    -- text to type. A pick becomes a phrase like any other -- the list, the
    -- weights and Remove all work on phrases -- worded as the line it plays,
    -- so it reads sensibly if the same profile is opened on a client that
    -- does send the text.
    local addVoiceBtn = CreateFrame("Button", nil, castAddRow)
    Compat.PanelButton(addVoiceBtn, L["Add a voice line"], 140, 22)
    addVoiceBtn:SetPoint("TOPLEFT", castNewLabel, "BOTTOMLEFT", 0, -6)
    addVoiceBtn:SetScript("OnClick", function()
        local key = castSelectedKey
        if not key then
            castStatusMsg(L["Pick a spell first."], true)
            return
        end
        ns.OpenCastVoiceBrowser(function(entry)
            local said = tostring(entry.text or ""):gsub('"', "")
            local text = ns.FitMessage('says "' .. said .. '"', 200)
            Casts.AddPhrase(key, text)
            local ok, err = Casts.SetPhraseSpoken(key, text,
                ns.Voice and ns.Voice.GameRef(entry.id) or nil)
            if ok then
                castStatusMsg(string.format(L["Added \"%s\"."], said), false)
            else
                castStatusMsg(string.format(L["Not added: %s."], tostring(err)), true)
            end
            RefreshCasts()
        end)
    end)
    addVoiceBtn:Hide()
    castPanel.addVoiceBtn = addVoiceBtn

    local tokenHint = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    tokenHint:SetPoint("TOPLEFT", castAddRow, "BOTTOMLEFT", 6, -2)
    tokenHint:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    tokenHint:SetJustifyH("LEFT")
    if tokenHint.SetWordWrap then tokenHint:SetWordWrap(true) end
    do
        local parts = {}
        for _, entry in ipairs(Casts and Casts.TOKEN_HELP or {}) do
            parts[#parts + 1] = entry.token .. " = " .. entry.desc
        end
        tokenHint:SetText(string.format(L["A phrase continues the sentence \"%s ...\", so start with a verb."],
            UnitName("player") or L["You"]) .. "\n\n" .. table.concat(parts, "\n"))
    end
    Compat.Tuck(content, tokenHint, nil, L["Writing a phrase"])

    castPanel.tokenHint = tokenHint

    local previewLabel = content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    previewLabel:SetPoint("TOPLEFT", tokenHint, "BOTTOMLEFT", -6, -14)
    previewLabel:SetText(L["Preview"])
    castPanel.previewLabel = previewLabel

    castPreviewText = content:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    castPreviewText:SetPoint("TOPLEFT", previewLabel, "BOTTOMLEFT", 6, -8)
    castPreviewText:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    castPreviewText:SetJustifyH("LEFT")
    castPreviewText:SetHeight(32)
    castPreviewText:SetSpacing(2)

    castStatus = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    -- Re-anchored by RefreshCasts: a voice-only spell has no preview to sit under.
    castStatus:SetPoint("TOPLEFT", castPreviewText, "BOTTOMLEFT", 0, -6)
    castStatus:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    castStatus:SetJustifyH("LEFT")
    castStatus:SetText("")

    --  Hearing other people ------------------------------------------------
    -- Last on the panel, below the phrase list. Everything above is about the
    -- line you are writing; this is about lines you are not, and putting it in
    -- between meant scrolling past a question about other people to reach the
    -- spell you came here to edit.
    --  Emotes -------------------------------------------------------------
    -- Same engine and same phrase tables as spells, keyed by the slash
    -- command, so the only settings of their own are the switch and the
    -- chance. Emotes are deliberate, which is why they get a far higher chance
    -- than a cast and no pause sliders: nobody types /wave forty times a fight.
    --
    -- Everything here is kept on castPanel rather than in file locals: UI.lua's
    -- main chunk is at Lua's 200-local ceiling. Positioned by RefreshCasts.
    local emoteHeader = sectionHeader(content, L["Emotes"])
    emoteHeader:SetPoint("TOPLEFT", castSpellGapSlider, "BOTTOMLEFT", -4, -56)
    castPanel.emoteHeader = emoteHeader

    local emoteCheck = Compat.CreateCheckbox(content, L["Speak a phrase when I emote (/hello, /bow, ...)"])
    emoteCheck:SetPoint("TOPLEFT", emoteHeader, "BOTTOMLEFT", 0, -8)
    emoteCheck:SetScript("OnClick", function(self)
        castDB().emotes = self:GetChecked() and true or false
    end)
    castPanel.emoteCheck = emoteCheck

    -- Placed by RefreshCasts, under the emote picker or the editor, the same
    -- way as the spell sliders above.
    local emoteChance = Compat.CreateSlider(content, 0, 100, 5, L["How often for emotes"], L["0 - Never"], L["100 - Every emote"])
    emoteChance:SetWidth(320)
    emoteChance:SetScript("OnValueChanged", function(self, value)
        value = math.floor(value / 5 + 0.5) * 5
        castDB().emoteChance = value
        self.valueText:SetText(value .. "%")
    end)
    castPanel.emoteChance = emoteChance

    local emoteGap = Compat.CreateSlider(content, 0, 120, 5, L["Quiet time after an emote line"], "0s", L["2 min"])
    emoteGap:SetPoint("TOPLEFT", emoteChance, "BOTTOMLEFT", 0, -40)
    emoteGap:SetWidth(320)
    emoteGap:SetScript("OnValueChanged", function(self, value)
        value = math.floor(value / 5 + 0.5) * 5
        castDB().emoteGap = value
        self.valueText:SetText(value == 0 and L["No pause"] or string.format(L["%d seconds"], value))
    end)
    castPanel.emoteGap = emoteGap

    local emoteSameGap = Compat.CreateSlider(content, 0, 300, 15, L["...and for the same emote"], "0s", L["5 min"])
    emoteSameGap:SetPoint("TOPLEFT", emoteGap, "BOTTOMLEFT", 0, -40)
    emoteSameGap:SetWidth(320)
    emoteSameGap:SetScript("OnValueChanged", function(self, value)
        value = math.floor(value / 15 + 0.5) * 15
        castDB().emoteSameGap = value
        self.valueText:SetText(value == 0 and L["No pause"] or string.format(L["%d seconds"], value))
    end)
    castPanel.emoteSameGap = emoteSameGap

    local emoteHint = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    emoteHint:SetPoint("TOPLEFT", emoteSameGap, "BOTTOMLEFT", -4, -34)
    emoteHint:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    emoteHint:SetJustifyH("LEFT")
    if emoteHint.SetWordWrap then emoteHint:SetWordWrap(true) end
    emoteHint:SetText(L["Separate from the spell pauses, so a cast line never silences an emote. Pick an emote to see or change what it says -- or type one that isn't listed."])
    Compat.Tuck(content, emoteHint, emoteHeader)

    local emoteDrop = Compat.CreateDropdown(content, 240)
    emoteDrop:SetPoint("TOPLEFT", emoteCheck, "BOTTOMLEFT", 0, -10)
    emoteChance:SetPoint("TOPLEFT", emoteDrop, "BOTTOMLEFT", 4, -34)
    emoteDrop.onSelect = function(value)
        castLeaveEdit()
        castSelectedKey = value
        castStatusMsg("", false)
        RefreshCasts()
    end
    castPanel.emoteDropdown = emoteDrop

    local emoteInput = CreateFrame("EditBox", "TonguesOfAzerothCastEmote", content, "InputBoxTemplate")
    emoteInput:SetPoint("LEFT", emoteDrop, "RIGHT", 16, 0)
    emoteInput:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    emoteInput:SetHeight(20)
    emoteInput:SetAutoFocus(false)
    emoteInput:SetScript("OnEscapePressed", emoteInput.ClearFocus)
    emoteInput:SetScript("OnEnterPressed", function(self)
        local typed = (self:GetText() or ""):gsub("^%s+", "")
        if typed ~= "" and typed:sub(1, 1) ~= "/" then typed = "/" .. typed end
        local key = Casts.EmoteKey(typed)
        if not key then
            castStatusMsg(L["Type an emote, like /dance."], true)
            return
        end
        castLeaveEdit()
        castSelectedKey = key
        self:SetText("")
        self:ClearFocus()
        castStatusMsg(string.format(L["Editing %s -- add a phrase below."], Casts.DisplayName(key)), false)
        RefreshCasts()
    end)

    local emoteInputHint = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    emoteInputHint:SetPoint("TOPLEFT", emoteInput, "BOTTOMLEFT", 0, -3)
    emoteInputHint:SetPoint("TOPRIGHT", emoteInput, "BOTTOMRIGHT", 0, -3)
    emoteInputHint:SetJustifyH("LEFT")
    emoteInputHint:SetText(L["or type an emote and press Enter"])

    local emoteMute = Compat.CreateCheckbox(content, L["Never speak for this emote"])
    emoteMute:SetPoint("TOPLEFT", emoteDrop, "BOTTOMLEFT", 0, -10)
    emoteMute:SetScript("OnClick", function(self)
        if not castSelectedKey then return end
        Casts.SetMuted(castSelectedKey, self:GetChecked() and true or false)
        RefreshCasts()
    end)
    emoteMute:Hide()
    castPanel.emoteMute = emoteMute

    -- The game plays your character's own recording of an emote (/hello's
    -- "Hail!") under any line pinned to it. See Voice.MuteEmote.
    local emoteHush = Compat.CreateCheckbox(content, L["Hush my character's own emote voice under a pinned line"])
    emoteHush:SetPoint("TOPLEFT", emoteSameGap, "BOTTOMLEFT", -4, -30)
    emoteHush:SetScript("OnClick", function(self)
        castDB().muteEmoteVoice = self:GetChecked() and true or false
    end)
    castPanel.emoteHush = emoteHush

    local hearLabel = sectionHeader(content, L["Hearing other players"])
    hearLabel:SetPoint("TOPLEFT", emoteHush, "BOTTOMLEFT", 0, -26)
    castPanel.hearHeader = hearLabel

    local hearIntro = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    hearIntro:SetPoint("TOPLEFT", hearLabel, "BOTTOMLEFT", 0, -6)
    hearIntro:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    hearIntro:SetJustifyH("LEFT")
    if hearIntro.SetWordWrap then hearIntro:SetWordWrap(true) end
    hearIntro:SetText(L["A pinned line is a number, not a sound file, so Glyphic can tell other people running it which of their own recordings to play -- and they can tell you. You only ever hear it if their emote reached you, which keeps it to people you are standing with."])
    Compat.Tuck(content, hearIntro, hearLabel)

    local HEAR_ROWS = {
        { key = "PARTY",  label = L["Play lines from my party"] },
        { key = "RAID",   label = L["Play lines from my raid"] },
        { key = "GUILD",  label = L["Play lines from my guild"] },
        { key = "NEARBY", label = L["Play lines from anyone standing nearby"] },
    }

    local hearAnchor, hearGap = hearIntro, -10
    for _, row in ipairs(HEAR_ROWS) do
        local check = Compat.CreateCheckbox(content, row.label)
        check:SetPoint("TOPLEFT", hearAnchor, "BOTTOMLEFT", 0, hearGap)
        check:SetScript("OnClick", function(self)
            castDB().hear[row.key] = self:GetChecked() and true or false
        end)
        castHearChecks[row.key] = check
        hearAnchor, hearGap = check, -6
    end

    -- Why the last box is greyed out on Retail. A disabled tick with no
    -- explanation reads as a broken addon, and this one is disabled for a
    -- reason nobody could guess, so the icon sits on the box itself.
    local hearNearbyNote = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    hearNearbyNote:SetPoint("TOPLEFT", castHearChecks.NEARBY, "BOTTOMLEFT", 26, -2)
    hearNearbyNote:SetPoint("RIGHT", content, "RIGHT", -24, 0)
    hearNearbyNote:SetJustifyH("LEFT")
    if hearNearbyNote.SetWordWrap then hearNearbyNote:SetWordWrap(true) end
    if Compat.hasProximityAddonMessages then
        hearNearbyNote:SetText(L["Anyone in /say range, grouped with you or not. Off to begin with, because a sound from a stranger is a surprise."])
    else
        hearNearbyNote:SetText(L["Not available on this version of the game: it only lets addons talk to players you are grouped or guilded with, so a stranger's line cannot reach you at all."])
    end
    Compat.Tuck(content, hearNearbyNote, castHearChecks.NEARBY.labelText)

    castPanel._lastChild = hearNearbyNote
    castPanel.refresh = RefreshCasts
    castPanel:SetScript("OnShow", RefreshCasts)

    if not castSpellEventsRegistered and Compat.HasSpellbookAPI() then
        local spellFrame = CreateFrame("Frame")
        spellFrame:RegisterEvent("SPELLS_CHANGED")
        if C_SpellBook and type(C_SpellBook.GetNumSpellBookSkillLines) == "function" then
            pcall(spellFrame.RegisterEvent, spellFrame, "LEARNED_SPELL_IN_TAB")
        end
        spellFrame:SetScript("OnEvent", function()
            if castPanel and castPanel:IsVisible() then RefreshCasts() end
        end)
        castSpellEventsRegistered = true
    end
end

local function BuildPanels()
    if panelsBuilt then return end

    -- The page list, top to bottom. The things you play with first; then
    -- Challenges under a rule, as the one entry that changes what the addon
    -- is doing rather than tuning it; then Settings, the pages set once and
    -- left alone, folded under one heading so the list stays short.
    --
    -- The trainer and Challenges are only built at PLAYER_LOGIN (see below),
    -- so their places are held here by name and filled in when they arrive.
    -- The list is drawn in the order entries were made, not the order pages
    -- turned up, and an entry with no page yet is simply not drawn.
    --
    -- The pages you play with sit on parchment; the Settings pages stay on
    -- the plain dark ground, so the two halves of the list look different
    -- once you are in them as well as in the list.
    -- Lighter than the other pages: everything to read on it is in a dark box.
    Compat.AddPage(V.BuildHome(), L["Glyphic"], nil, { background = "parchment", shade = 0.85 })

    BuildMainPanel()
    Compat.AddPage(mainPanel, mainPanel.name, nil, V.PARCHMENT)

    BuildLearnedPanel()
    Compat.AddPage(learnedPanel, learnedPanel.name, nil, V.PARCHMENT)

    BuildAccentPanel()
    Compat.AddPage(accentPanel, accentPanel.name, nil, V.PARCHMENT)

    BuildCastPanel()
    Compat.AddPage(castPanel, castPanel.name, nil, V.PARCHMENT)

    Compat.AddPageGroup(L["Language Trainer"])

    BuildCustomPanel()
    Compat.AddPage(customPanel, customPanel.name, nil, V.PARCHMENT)

    if ns.Challenge then BuildChallengePanel() end
    Compat.AddPageGroup(L["Challenges"], { ruleAbove = true })

    Compat.AddPageGroup(L["Settings"], { ruleAbove = true })
    Compat.AddPage(V.BuildGeneral(), L["General"], L["Settings"])
    BuildChatPanel()
    Compat.AddPage(chatPanel, chatPanel.name, L["Settings"])
    Compat.AddPage(V.BuildImmersion(), L["Immersion"], L["Settings"])
    Compat.AddPage(V.BuildTyping(), L["Typing Indicator"], L["Settings"])
    Compat.AddPage(V.BuildReserved(), L["Reserved Words"], L["Settings"])
    Compat.AddPage(V.BuildAdvanced(), L["Advanced"], L["Settings"])
    -- Last on purpose: it is the page you reach for once, before a beta ends
    -- or when setting up an alt, not one you live in.
    BuildProfilePanel()
    Compat.AddPage(profilePanel, profilePanel.name, L["Settings"])

    Compat.RegisterLauncher(L["Glyphic"],
        L["Glyphic's settings have their own window, with every page listed down the "
        .. "left. You can also open it with |cffffff00/glyphic|r or by clicking the "
        .. "minimap button."],
        function() ns.OpenConfig() end)

    panelsBuilt = true
end

-- The trainer is built in Game.lua and registered here with the rest, but at
-- PLAYER_LOGIN rather than ADDON_LOADED like its siblings.
--
-- Building it asks which tongues your race already speaks so it can leave them
-- out of the practice list, and GetNumLanguages() has nothing to say until the
-- player actually exists. The trainer builds exactly once, so asking too early
-- would bake the wrong list in permanently -- and any error thrown that early
-- would take the registration down with it, which is how it went missing from
-- the settings tree entirely.
local trainerRegistered = false
local function RegisterTrainerPanel()
    if trainerRegistered or not ns.BuildTrainerPanel then return end
    BuildPanels()
    local trainer = ns.BuildTrainerPanel()
    -- nil means BuildTrainerPanel already reported why in chat.
    if not trainer then return end
    Compat.AddPage(trainer, trainer.name, nil, V.PARCHMENT)
    trainerRegistered = true
end
ns.EnsureTrainerPanel = RegisterTrainerPanel

-- Registered after the trainer so it comes last in the settings tree, under
-- everything else rather than in among the panels of dials.
--
-- It keeps its own flag rather than riding on the trainer's, because the
-- trainer can fail to build -- it asks the client questions that have no
-- answer until the player exists -- and Challenges disappearing from the
-- tree because something unrelated went wrong is a puzzle with no clue in it.
local challengeRegistered = false
local function RegisterChallengePanel()
    if challengeRegistered or not CH.panel then return end
    BuildPanels()
    -- Into the place BuildPanels held for it, under its rule.
    Compat.AddPage(CH.panel, CH.panel.name, nil, V.PARCHMENT)
    challengeRegistered = true
end
ns.EnsureChallengePanel = RegisterChallengePanel

local initFrame = CreateFrame("Frame")
initFrame:RegisterEvent("ADDON_LOADED")
initFrame:RegisterEvent("PLAYER_LOGIN")
initFrame:SetScript("OnEvent", function(self, event, name)
    if event == "ADDON_LOADED" and name ~= ADDON then return end
    if event == "PLAYER_LOGIN" or (event == "ADDON_LOADED" and name == ADDON) then
        BuildPanels()
    end
    if event == "PLAYER_LOGIN" then
        SetupMinimapButton()
        SetupLanguageWidget()
        RegisterTrainerPanel()
        RegisterChallengePanel()
    end
end)

ns.OnSettingsChanged = function()
    -- First, so every panel below redraws against a run that already knows
    -- it was broken. Audited here rather than only on login because this
    -- fires on every write a panel makes, which is exactly the moment a
    -- locked setting would have moved.
    if ns.Challenge and ns.Challenge.Audit then ns.Challenge.Audit() end
    if V.homePanel and V.homePanel:IsVisible() then V.RefreshHome() end
    if mainPanel and mainPanel:IsVisible() then RefreshMain() end
    if learnedPanel and learnedPanel:IsVisible() then RefreshLearned() end
    if chatPanel and chatPanel:IsVisible() then RefreshChat() end
    if V.generalPanel and V.generalPanel:IsVisible() then V.RefreshGeneral() end
    if V.immersionPanel and V.immersionPanel:IsVisible() then V.RefreshImmersion() end
    if V.advancedPanel and V.advancedPanel:IsVisible() then V.RefreshAdvanced() end
    if accentPanel and accentPanel:IsVisible() then RefreshAccent() end
    if customPanel and customPanel:IsVisible() then RefreshCustom() end
    if castPanel and castPanel:IsVisible() then RefreshCasts() end
    if CH.panel and CH.panel:IsVisible() then RefreshChallenge() end
    -- Keep the main language dropdown in sync when custom languages change.
    if langDropdown then langDropdown:SetItems(langItems()) end
    if motherDropdown then motherDropdown:SetItems(motherItems()) end
    RefreshLanguageWidget()
    ApplyMinimapState()
    -- Last, so a tooltip open over the minimap button or the floating bar is
    -- rebuilt from the state everything above just finished updating.
    refreshOpenTooltip()
end

-- Called by the trainer after a solve so fluency bars update live if the
-- Languages panel happens to be open at the same time.
ns.RefreshLearnedIfShown = function()
    if learnedPanel and learnedPanel:IsVisible() then RefreshLearned() end
end

-- Lightweight refresh for frequent fluency changes (passive learning, slider
-- drags, Make Fluent / Reset). Only touches visible panels and, crucially, does
-- NOT rebuild the language dropdown list (unlike OnSettingsChanged).
ns.RefreshFluencyIfShown = function()
    if V.homePanel and V.homePanel:IsVisible() then V.RefreshHome() end
    if mainPanel and mainPanel:IsVisible() then RefreshMain() end
    if learnedPanel and learnedPanel:IsVisible() then RefreshLearned() end
    RefreshLanguageWidget()
end

function ns.OpenConfig()
    BuildPanels()
    Compat.OpenOptionsPanel(V.homePanel)
end

function ns.OpenVoiceConfig()
    BuildPanels()
    Compat.OpenOptionsPanel(mainPanel)
end

function ns.OpenLearnedConfig()
    BuildPanels()
    Compat.OpenOptionsPanel(learnedPanel)
end

function ns.OpenChatConfig()
    BuildPanels()
    Compat.OpenOptionsPanel(chatPanel)
end

function ns.OpenAccentConfig()
    BuildPanels()
    Compat.OpenOptionsPanel(accentPanel)
end

function ns.OpenCustomConfig()
    BuildPanels()
    Compat.OpenOptionsPanel(customPanel)
end

function ns.OpenProfileConfig()
    BuildPanels()
    Compat.OpenOptionsPanel(profilePanel)
end

function ns.OpenChallengeConfig()
    BuildPanels()
    -- Registration is deferred to login so the panel lands at the foot of the
    -- settings tree, which means opening it from the nav button can get here
    -- first. On retail an unregistered panel has no category to open to.
    if ns.EnsureChallengePanel then ns.EnsureChallengePanel() end
    if not CH.panel then return end
    Compat.OpenOptionsPanel(CH.panel)
    RefreshChallenge()
end

-- `key` comes from the keybinding (the spell that was under the cursor), so the
-- panel opens already showing that spell's phrases.
function ns.OpenCastConfig(key)
    BuildPanels()
    castLeaveEdit()
    if key then castSelectedKey = key end
    Compat.OpenOptionsPanel(castPanel)
    RefreshCasts()
end
