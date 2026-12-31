--[[-------------------------------------------------------------------------
    Glyphic - Core.lua
    Wires the language engine into chat: auto-translate toggle, slash commands,
    per-channel filters, and learned-language decoding on incoming messages.

    Notes:
      * On the Classic flavors SendChatMessage is not a protected function, so
        wrapping it (as Tongues and similar RP addons do) is safe for
        say/yell/party/etc. Midnight and Forever need the pre-send event instead
        -- see usesPreSendPipeline below.
      * WoW chat has a 255 character limit; translations are longer than the
        source, so output is trimmed to fit.
---------------------------------------------------------------------------]]

local ADDON, ns = ...
local Language = ns.Language
local Compat = ns.Compat
local L = ns.L
local Colors = ns.Colors

local MAX_MESSAGE = 255

-- Retail 12.0 (Midnight) "secret values": chat text/sender from other players
-- (e.g. inside instances) can arrive as opaque values that tainted addon code
-- is forbidden to read, compare, gsub or even boolean-test -- doing so throws a
-- hard Lua error. issecretvalue() is the sanctioned way to detect them (nil on
-- older clients, where nothing is ever secret). We can't decode what we can't
-- read, so callers bail cleanly when a value is secret.
local _issecretvalue = issecretvalue
local function isSecret(v)
    return _issecretvalue ~= nil and _issecretvalue(v) == true
end
ns.IsSecret = isSecret

-- Set true while we're inside an instance and the "auto-disable in instances"
-- option is on. When set, Glyphic leaves chat completely alone (no translate/accent
-- outgoing, no decode incoming) and flips back off automatically on leaving.
local instanceSuppressed = false
function ns.IsInstanceSuppressed() return instanceSuppressed end

local CHAT_TYPE_ALIASES = {
    PARTY_LEADER = "PARTY",
    RAID_LEADER  = "RAID",
}

local function normalizeChatType(chatType)
    if not chatType then return "SAY" end
    chatType = string.upper(chatType)
    return CHAT_TYPE_ALIASES[chatType] or chatType
end

local function fit(text, maxLen)
    maxLen = maxLen or MAX_MESSAGE
    if not text then return "" end
    if #text > maxLen then
        return string.sub(text, 1, maxLen)
    end
    return text
end

local function translateOutgoing(msg, langId, strength)
    local ok, translated = pcall(Language.TranslateText, msg, strength, langId)
    if not ok or not translated or translated == "" then
        return fit(msg)
    end
    return fit(translated)
end

-- The order the Chat Channels tab draws its checkboxes in. EMOTE was missing from this
-- list while sitting in DEFAULT_CHANNELS below, which meant emotes were
-- translated and nothing anywhere could turn that off.
local CHANNEL_TYPES = {
    "SAY", "YELL", "EMOTE", "WHISPER", "PARTY", "RAID", "RAID_WARNING",
    "INSTANCE_CHAT", "GUILD", "OFFICER", "CHANNEL",
}

local DEFAULT_CHANNELS = {
    SAY            = true,
    YELL           = true,
    -- Off, unlike every other channel. An emote is narration, not speech --
    -- "/e straightens her cloak" is the story describing you in the third
    -- person -- so putting it through a tongue has the narrator speaking
    -- Darnassian about you. Accents reached this conclusion already
    -- (db.accent.emotes defaults false); the tongue never did.
    EMOTE          = false,
    PARTY          = true,
    RAID           = true,
    RAID_WARNING   = true,
    INSTANCE_CHAT  = true,
    GUILD          = true,
    OFFICER        = true,
    WHISPER        = true,
    CHANNEL        = true,
}

local CHAT_EVENTS = {
    CHAT_MSG_SAY             = "SAY",
    CHAT_MSG_YELL            = "YELL",
    -- Emotes are translated on the way out (a typed /e goes through the same
    -- transform as a /say), so they have to be decoded on the way in too --
    -- and cast phrases put spoken words inside an emote by design.
    CHAT_MSG_EMOTE           = "EMOTE",
    CHAT_MSG_WHISPER         = "WHISPER",
    -- The echo of a whisper you sent. Its sender argument is the person you
    -- whispered, so it is yours by event, never by name (see lineIsMine).
    CHAT_MSG_WHISPER_INFORM  = "WHISPER",
    CHAT_MSG_PARTY           = "PARTY",
    CHAT_MSG_PARTY_LEADER    = "PARTY",
    CHAT_MSG_RAID            = "RAID",
    CHAT_MSG_RAID_LEADER     = "RAID",
    CHAT_MSG_RAID_WARNING    = "RAID_WARNING",
    CHAT_MSG_GUILD           = "GUILD",
    CHAT_MSG_OFFICER         = "OFFICER",
    CHAT_MSG_CHANNEL         = "CHANNEL",
}

-- Chat types whose sender is someone you are talking to, and so a name you may
-- well type back at them. Deliberately excludes CHANNEL: Trade and General would
-- pour hundreds of strangers onto the protected list, and every name on it is a
-- word you can no longer say in character.
local CONVERSATIONAL = {
    SAY = true, YELL = true, EMOTE = true, WHISPER = true,
    PARTY = true, RAID = true, RAID_WARNING = true,
    GUILD = true, OFFICER = true,
}

local PREFIX = "|cff8000ff[Glyphic]|r "
local ADDON_PREFIX = "ToA2"
local MAX_ADDON_PAYLOAD = 240
-- Marker that distinguishes an in-game "here's a custom language" broadcast from
-- the ordinary decode-sync payloads that share the same addon prefix.
local LANG_SHARE_TAG = "TOAL1:"
-- ...and the recording pinned to a cast phrase, as "TOAV1:<fileDataId>". The
-- number addresses a file the receiving client already has, so this carries no
-- audio and nothing is redistributed. See Voice.lua.
local VOICE_TAG = "TOAV1:"
-- ...and a recording with no emote to follow it, as "TOAW1:<fileDataId>": a
-- voice-only spell on WoW: Forever. A separate tag rather than a flag on
-- TOAV1, because a client that predates it must drop it -- an old receiver
-- would hold a TOAV1 pin for an emote that is never coming.
local VOICE_ALONE_TAG = "TOAW1:"
-- ...and "TOAU1:<version>", which addon version the sender runs. Update.lua
-- owns it. An older client finds no tag it knows and hands it to the decode
-- importer, which wants three \001 separators and drops it.
ns.ADDON_PREFIX = ADDON_PREFIX

local function addonDistribution(chatType, channel)
    chatType = normalizeChatType(chatType)
    if chatType == "WHISPER" and channel and channel ~= "" then
        return "WHISPER", channel
    end
    if chatType == "PARTY" or chatType == "RAID" or chatType == "GUILD" or chatType == "OFFICER" then
        return chatType
    end
    return nil
end

local function sendDecodePayload(original, encoded, langId, strength, chatType, channel)
    if not Compat.canSendAddonMessage or original == encoded then return end
    local payload = langId .. "\001" .. tostring(strength or 100) .. "\001" .. original .. "\001" .. encoded
    if #payload > MAX_ADDON_PAYLOAD then return end

    local function send(dist, target)
        if dist == "WHISPER" and target then
            Compat.SendAddonMessage(ADDON_PREFIX, payload, dist, target)
        elseif dist then
            Compat.SendAddonMessage(ADDON_PREFIX, payload, dist)
        end
    end

    local dist, target = addonDistribution(chatType, channel)
    send(dist, target)

    -- Say/Yell/Emote have no addon channel; mirror payload to party/raid so
    -- grouped friends can decode. Emote is here for the cast phrases in
    -- Casts.lua, whose spoken parts ride inside an emote.
    local sayType = normalizeChatType(chatType)
    if sayType == "SAY" or sayType == "YELL" or sayType == "EMOTE" then
        if Compat.InRaid() then
            send("RAID")
        elseif Compat.InParty() then
            send("PARTY")
        end
    end
end

-- Tell anyone who might be reading this emote which recording goes with it.
--
-- Sent on every channel that applies rather than on the single best one: a
-- guildmate standing beside you need not be in your group, and the audience is
-- whoever is actually there. That means a guildmate in your raid gets it twice,
-- which only the receiver can sort out -- from here there is no way to know who
-- hears which channel. Voice.lua drops the repeat.
--
-- Say carries addon traffic on the Classic flavors alone. It is the only way to
-- reach a stranger standing next to you, and on Retail there is no way at all.
--
-- `alone` marks a recording with no emote behind it, which the listener plays
-- on arrival rather than holding for an emote; see Voice.OnAlone.
function ns.BroadcastVoicePin(id, alone)
    if not Compat.canSendAddonMessage then return end
    if type(id) ~= "number" then return end
    if Compat.InChatLockdown() then return end
    local payload = (alone and VOICE_ALONE_TAG or VOICE_TAG) .. tostring(id)
    if #payload > MAX_ADDON_PAYLOAD then return end

    local group = Compat.GroupChannel()
    if group then Compat.SendAddonMessage(ADDON_PREFIX, payload, group) end
    if type(IsInGuild) == "function" and IsInGuild() then
        Compat.SendAddonMessage(ADDON_PREFIX, payload, "GUILD")
    end
    if Compat.hasProximityAddonMessages then
        Compat.SendAddonMessage(ADDON_PREFIX, payload, "SAY")
    end
end

-- Resolve the chat window that decoded translations should print to. Players
-- can send the (often noisy) decode output to a dedicated tab -- e.g. "Chat 3"
-- -- via the "Show translations in" setting; 0 keeps it in the default window.
local function getDecodeFrame()
    local idx = GlyphicDB and GlyphicDB.outputFrame
    if idx and idx >= 1 then
        local f = _G["ChatFrame" .. idx]
        if f and f.AddMessage then
            return f
        end
    end
    return DEFAULT_CHAT_FRAME
end

-- Addon output. Command feedback goes to the default window; decoded
-- translations can be routed to a chosen window by passing `frame`.
local function addToChat(msg, style, frame)
    local r, g, b = 1, 1, 0.5
    if style == "whisper" then
        if ChatTypeInfo and ChatTypeInfo.WHISPER then
            local info = ChatTypeInfo.WHISPER
            r, g, b = info.r, info.g, info.b
        else
            r, g, b = 1, 0.5, 1
        end
    elseif ChatTypeInfo and ChatTypeInfo.EMOTE then
        local info = ChatTypeInfo.EMOTE
        r, g, b = info.r, info.g, info.b
    end

    frame = frame or DEFAULT_CHAT_FRAME
    if frame and frame.AddMessage then
        frame:AddMessage(msg, r, g, b)
    end
end

local function Print(msg)
    addToChat(PREFIX .. msg, "system")
end

-- Cast phrase pacing, in one place because four files need to agree on it: the
-- migration that seeds a new character, the sliders that display it, the slash
-- command that reports it, and the roll itself. Every one of those used to
-- carry its own `or 35`, so changing the default meant changing seven literals
-- and a disagreement between any two of them was invisible.
--
-- Deliberately rare. A cast phrase is text in other people's chat, and the
-- failure mode of a spammable spell is a wall of it -- so the pauses start at
-- the top of both sliders and the roll starts low. Somebody who wants their
-- character talking constantly can find the sliders; somebody who ticks a pack
-- to see what it does should not have to.
local CAST_DEFAULTS = {
    chance   = 5,     -- percent of casts that even roll a line
    gap      = 120,   -- quiet period after any line, seconds (slider maximum)
    spellGap = 300,   -- ...and before the same spell speaks again (slider maximum)
    -- Emotes are deliberate, so they roll far more often than a cast does --
    -- you typed /wave once, not forty times a fight.
    emoteChance = 30,
    -- And the pauses are short for the same reason: the spell ones exist to
    -- stop a spammable spell, which nobody does with /wave.
    emoteGap     = 20,   -- quiet period after an emote line, seconds
    emoteSameGap = 60,   -- ...and before the same emote speaks again
}
ns.CAST_DEFAULTS = CAST_DEFAULTS

-- Latches true once migration is fully done. migrateDB() is called on the hot
-- path (every incoming AND outgoing chat message), so after the one-time work is
-- complete we skip the whole body instead of re-checking ~40 fields per message.
-- We only latch once the *deferred* fluency migration has run (it needs the
-- Trainer module, which loads after this file), so nothing is missed.
local dbFullyMigrated = false

local function migrateDB()
    if dbFullyMigrated then return end
    if GlyphicDB == nil and OldGodTonguesDB ~= nil then
        GlyphicDB = OldGodTonguesDB
    end
    GlyphicDB = GlyphicDB or {}
    local db = GlyphicDB

    if db.strength == nil and db.corruption ~= nil then
        db.strength = db.corruption
    end
    if db.strength == nil then
        db.strength = 100
    end

    -- One switch for "am I speaking in character right now", covering the tongue
    -- AND the accent. It replaces two separate enables that each governed half
    -- your voice, which is what made the two read as unrelated addons.
    --
    -- Note this is NOT "is the addon on": with it off you still decode other
    -- players, still get the per-language colors, still run the Trainer. It is
    -- the switch you hit to answer your raid leader in plain English and then
    -- hit again, many times a session -- which is exactly why disabling the
    -- addon in Blizzard's list is not a substitute for it.
    if db.inCharacter == nil then
        -- Either old switch being on means this character had a voice, so the
        -- one switch inherits both. "Accents on, translation off" was a working
        -- and popular setup -- plain English in your own accent -- and reading
        -- only db.enabled here would silently strip the accent on upgrade.
        db.inCharacter = (db.enabled or (db.accent and db.accent.enabled)) and true or false
        -- That setup now has an honest spelling: in character, speaking no
        -- particular tongue. Without this the upgrade would hand them a
        -- language they had deliberately switched off and put them in Orcish
        -- mid-sentence.
        if db.enabled == false and db.accent and db.accent.enabled then
            db.language = "none"
        end
    end
    db.enabled = nil

    -- A short-lived "how much comes through" cap used to live here, separate
    -- from fluency. Two numbers for one question turned out to be worse than
    -- the problem it solved: nobody could say which one they were reading. How
    -- well you speak a tongue is just your fluency in it, set on its own row
    -- under Languages & Fluency. Cleared rather than left behind so it can't quietly
    -- throttle anyone who ran a build that had it.
    db.speakLevel = nil
    -- The redundant generic "troll" language was merged into "zandali"; carry
    -- over anyone who was speaking/learning it so nothing silently resets.
    if db.language == "troll" then db.language = "zandali" end
    if db.learned and db.learned["troll"] then
        db.learned["zandali"] = true
        db.learned["troll"] = nil
    end
    -- Aliases that were only a second name for a tongue already in the list
    -- ("Eredun (Demonic)" beside "Demonic (Eredun)") are hidden now. They still
    -- resolve, but leaving someone parked on one would show a language absent
    -- from every list, so anything saved moves to the name that is shown.
    if db.language and Language.CanonicalId then
        db.language = Language.CanonicalId(db.language)
    end
    if db.learned and Language.CanonicalId then
        -- Collected before anything is written: adding a key to a table while
        -- pairs() is walking it is undefined in Lua.
        local moved
        for id in pairs(db.learned) do
            local canon = Language.CanonicalId(id)
            if canon ~= id then
                moved = moved or {}
                moved[id] = canon
            end
        end
        if moved then
            for id, canon in pairs(moved) do
                db.learned[canon] = true
                db.learned[id] = nil
            end
        end
    end
    if db.language == nil or not Language.IsValid(db.language) then
        db.language = Language.DEFAULT
    end

    -- Hand-curated shortlist of languages. An ordered array rather than a set,
    -- so it stays in the order you built it.
    if type(db.favorites) ~= "table" then db.favorites = {} end
    if Language.CanonicalId then
        local seen = {}
        for i = #db.favorites, 1, -1 do
            local canon = Language.CanonicalId(db.favorites[i])
            -- Canonicalising can collide two entries onto one; drop the dupe
            -- rather than leaving the same tongue starred twice.
            if seen[canon] then
                table.remove(db.favorites, i)
            else
                seen[canon] = true
                db.favorites[i] = canon
            end
        end
    end
    -- Whether cycling walks only the favorites. Toggled by the star on the
    -- floating bar, and inert until the list has something in it.
    if db.favOnly == nil then db.favOnly = true end

    -- The tongue your character grew up speaking, which words the one they are
    -- attempting does not cover fall back on. Off by default and left off on
    -- upgrade: it changes what every existing character sounds like, and a
    -- setting that rewrites your speech is one you should have to ask for.
    if db.motherTongue ~= nil then
        local canon = Language.CanonicalId and Language.CanonicalId(db.motherTongue)
            or db.motherTongue
        -- A custom language can be deleted while it is still named here, which
        -- would otherwise leave every line falling back to a tongue that no
        -- longer exists.
        if canon and Language.IsValid(canon) then
            db.motherTongue = canon
        else
            db.motherTongue = nil
        end
    end

    if not db.channels then
        db.channels = {}
    end
    for ch, default in pairs(DEFAULT_CHANNELS) do
        if db.channels[ch] == nil then
            db.channels[ch] = default
        end
    end

    if not db.learned then
        db.learned = {}
    end
    -- User-created languages: { [id] = { id, name, apostrophe, onsets, nuclei, codas } }
    if not db.customLanguages then
        db.customLanguages = {}
    end
    if db.decodeStyle == nil then
        db.decodeStyle = "inline"
    end
    -- One-time: move existing users onto the new in-line display (the chat line
    -- itself is rewritten, like retail). They can pick a legacy style again
    -- under Chat Channels -> When you listen if they prefer the old separate line.
    if not db.decodeStyleV2 then
        db.decodeStyle = "inline"
        db.decodeStyleV2 = true
    end
    -- Which chat window the addon's decoded translations are printed to.
    -- 0 = the default chat frame; 1..NUM_CHAT_WINDOWS = that ChatFrame index.
    if db.outputFrame == nil then
        db.outputFrame = 0
    end
    -- The "[Language] " tag is always on (non-configurable): it's the signal
    -- receivers rely on to decode without false-positiving on plain chat. Force it
    -- true so a saved-var that previously had it off still behaves consistently.
    db.tagLanguage = true
    -- Hiding the tag is a display choice for your own chat window only; lines
    -- still go out tagged (see hideTags in inlineChatFilter). "off", "mine"
    -- (your own lines) or "all"; 0.6.7.3 saved it as a boolean.
    if db.hideTags == true then
        db.hideTags = "all"
    elseif db.hideTags ~= "mine" and db.hideTags ~= "all" then
        db.hideTags = "off"
    end
    -- Include a fluency adjective in that tag (Sparse/Partial/Fluent/Perfect)
    -- based on your Language Trainer progress for the spoken language. This
    -- prefix stays optional (see the "Show fluency in tag" checkbox).
    if db.tagFluency == nil then
        db.tagFluency = true
    end
    -- Unreleased builds of 0.6.6 switched the word off once, under this key.
    -- The word was the problem, not the prefix, so those profiles get it back.
    if db.tagFluencyDefaultedOff then
        db.tagFluencyDefaultedOff = nil
        db.tagFluency = true
    end
    -- Hiding the tongues your race already speaks is gone. It was off by
    -- default from 0.5.5 because it read as the addon being broken -- a night
    -- elf opened the list, found no Darnassian, and concluded it was missing
    -- rather than deliberately omitted -- and full immersion has since taken
    -- over the question it was really asking. Clearing the keys rather than
    -- ignoring them keeps a dead switch out of exported profiles.
    db.hideNativeLanguages = nil
    db.nativeHideDefaultFlipped = nil

    -- Full immersion: stop understanding the game's own languages unless
    -- Glyphic says you studied them. Off, and staying off -- it makes most of
    -- the chat window unreadable on purpose, which is wonderful if you asked
    -- for it and alarming if you did not. No one-time flip for this one; a
    -- default that rewrites your chat is a default nobody should arrive at by
    -- upgrading.
    if db.fullImmersion == nil then db.fullImmersion = false end
    -- Quest givers and raid bosses, separately. Boss callouts are mechanics as
    -- much as flavour, so losing them is a different decision from losing
    -- player chatter and gets its own switch.
    if db.immersionNPCs == nil then db.immersionNPCs = false end
    -- Quest and gossip windows, separately again. Everything else immersion
    -- touches is text the client would have garbled on its own; quest text
    -- carries no language at all, so hiding it is this addon's own idea and
    -- has to be asked for rather than arriving with the rest.
    if db.immersionQuests == nil then db.immersionQuests = false end
    -- The objective tracker, under the quest switch. On, because it is named
    -- on the quest checkbox's own label -- anyone who ticked that asked for
    -- this -- and turning it off here would quietly make an existing setting
    -- do less than it did yesterday.
    if db.immersionTracker == nil then db.immersionTracker = true end
    -- The clickable gossip list, under the same switch, and off. This one was
    -- never named anywhere: the quest checkbox says "gossip windows", which
    -- reads as what the NPC tells you, not as the menu you answer with. The
    -- result was that a character with immersion on could not find "I wish to
    -- train", which is not a hard game, it is a broken one. Garbling it is a
    -- fine thing to want and a terrible thing to be handed.
    if db.immersionGossipOptions == nil then db.immersionGossipOptions = false end
    -- General, Trade and custom channels, which the game attaches no language
    -- to at all -- so unlike everything else under full immersion, there is
    -- nothing here the client took away and this lends the line a tongue it
    -- never had. Off, and off for a stronger reason than the rest: those
    -- channels are how a player asks for a group, a summon or directions, and
    -- a stranger who cannot read Trade cannot play. Mythic locks it on because
    -- a Mythic run is the one place being unable to ask is the point.
    if db.immersionChannels == nil then db.immersionChannels = false end
    -- Automatically switch Glyphic off while inside an instance (and back on when you
    -- leave). Blizzard's "secret" chat protection blocks addons from reading chat
    -- during boss fights, so translations can't be decoded there. On by default;
    -- toggle with /glyphic autodisable or the options checkbox.
    if db.autoDisableInInstances == nil then
        -- Carry over the old warn-only flag if the player had turned it off.
        if db.warnInstances == false then
            db.autoDisableInInstances = false
        else
            db.autoDisableInInstances = true
        end
    end
    if not db.minimap then
        db.minimap = {}
    end
    if db.minimap.hide == nil then
        db.minimap.hide = false
    end
    if db.minimap.angle == nil then
        db.minimap.angle = 200
    end

    -- Passive learning: overhearing a tongue slowly builds fluency in it. On by
    -- default -- players who prefer trainer-only learning can turn it off.
    if db.passiveLearning == nil then
        db.passiveLearning = true
    end

    -- Learning from quests. On by default alongside passive learning, and for
    -- the same reason: both are fluency arriving from ordinary play, and a
    -- player who wants to earn it only at the trainer turns both off together.
    if db.questLearning == nil then
        db.questLearning = true
    end

    -- One-time: "strength" used to be a single global slider; now speaking
    -- strength IS your per-language fluency. Seed the language you were actively
    -- speaking from that old strength (only if you have no fluency in it yet) so
    -- you don't suddenly speak plain English in it. Deferred until the trainer
    -- module is loaded so the fluency store exists.
    -- A plain tongue is never seeded. Fluency in "speak plainly" is not a thing
    -- you can have, and a fresh install arrives here with language = "none" and
    -- the default strength of 100 -- so without this guard, installing the addon
    -- would hand a brand-new character 100% fluency in something.
    if not db.fluencyMigrated and ns.Trainer and ns.Trainer.SetFluency and ns.Trainer.GetProgress then
        db.fluencyMigrated = true
        local s = db.strength
        if type(s) == "number" and s > 0 and db.language
            and not Language.IsPlain(db.language) then
            local _, _, cur = ns.Trainer.GetProgress(db.language)
            if (tonumber(cur) or 0) <= 0 then
                ns.Trainer.SetFluency(db.language, s / 100)
            end
        end
    end

    -- One-time (0.6.7.2): choosing a native dialect now makes you fluent in
    -- it, so a dialect chosen before that is brought up to match.
    if not db.nativeFluent and ns.Trainer and ns.Trainer.SetFluency
        and not (ns.Challenge and ns.Challenge.IsLocked("fluency")) then
        db.nativeFluent = true
        local m = db.motherTongue
        if m and Language.IsValid(m) and not Language.IsPlain(m) then
            ns.Trainer.SetFluency(m, 1)
            db.learned = db.learned or {}
            db.learned[m] = true
        end
    end

    if not db.accent then db.accent = {} end
    if db.accent.strength == nil then db.accent.strength = 100 end
    -- Emotes describe an action ("/e waves"), so accenting them reads oddly.
    -- Off by default; players can opt in on the Accents tab.
    if db.accent.emotes == nil then db.accent.emotes = false end
    -- "No accent" is an entry in the accent list now, not a checkbox beside it,
    -- so the old accent.enabled flag folds into the selection itself.
    local NONE = (ns.Accent and ns.Accent.NONE) or "none"
    if db.accent.enabled == false then
        -- Switched off: land on "none", but remember what they had picked so
        -- "/glyphic accent on" hands their own accent back rather than Dwarven.
        if db.accent.id and db.accent.id ~= NONE then db.accent.lastId = db.accent.id end
        db.accent.id = NONE
    elseif db.accent.enabled == nil and db.accent.id == nil then
        -- Fresh profile. Accents stay off until asked for, exactly as they
        -- always did -- that used to be enabled=false with a default id sitting
        -- unused behind it, and is now simply a selection of "none".
        db.accent.id = NONE
    end
    db.accent.enabled = nil
    if not (ns.Accent and ns.Accent.IsValid(db.accent.id)) then
        db.accent.id = (ns.Accent and ns.Accent.DEFAULT) or "dwarf"
    end
    -- How often sentence-end interjections (", aye.", ", mon.") fire. 0 turns
    -- them off entirely; see Accent.SetTailFrequency for the scale.
    if db.accent.tails == nil then
        db.accent.tails = (ns.Accent and ns.Accent.TAIL_DIAL_DEFAULT) or 40
    end
    if ns.Accent and ns.Accent.SetTailFrequency then
        ns.Accent.SetTailFrequency(db.accent.tails)
    end
    -- Accents used to carry their own channel list beside the language one, so
    -- "where does my voice apply" had two answers that could disagree. There is
    -- one list now: the channels you are in character in, governing the tongue
    -- and the accent alike.
    --
    -- The language list wins the merge rather than the union of the two. Union
    -- would switch translation ON in a channel somebody had deliberately
    -- silenced, leaving them unintelligible where they had chosen to be clear;
    -- losing an accent somewhere is cosmetic and one click to restore.
    db.accent.channels = nil

    -- Leave player names readable inside translated speech. On by default: real
    -- languages don't translate proper nouns either, and a listener who catches
    -- their own name in a line of Demonic knows it was aimed at them. See
    -- Names.lua for where the list of names comes from and what stops it
    -- swallowing ordinary words.
    if db.protectNames == nil then db.protectNames = true end

    -- The player's own lists of words to leave alone: freeform, comma
    -- separated, one for the tongue (Languages page) and one for the accent
    -- (Accents page). See ns.StashKeptWords.
    if type(db.keepWords) ~= "string" then db.keepWords = "" end
    if type(db.accent.keepWords) ~= "string" then db.accent.keepWords = "" end

    -- And paint them, so it is visible which words survived on purpose rather
    -- than because the fluency roll left them in English.
    if db.colorNames == nil then db.colorNames = true end

    -- Cast phrases: emote a line when one of your spells lands. Off until asked
    -- for -- it puts text in other people's chat, so it should never be a
    -- surprise. See Casts.lua for why phrases are keyed by spell *name*.
    if not db.casts then db.casts = {} end
    local casts = db.casts
    if casts.enabled == nil then casts.enabled = false end
    if casts.chance == nil then casts.chance = CAST_DEFAULTS.chance end
    if casts.gap == nil then casts.gap = CAST_DEFAULTS.gap end
    if casts.spellGap == nil then casts.spellGap = CAST_DEFAULTS.spellGap end
    if casts.pets == nil then casts.pets = true end
    -- Emote phrases: a line after /hello, /bow and the rest. Their own switch
    -- rather than riding on `enabled`, because a player can want either one
    -- without the other; off until asked for, for the same reason as casts.
    if casts.emotes == nil then casts.emotes = false end
    if casts.emoteChance == nil then casts.emoteChance = CAST_DEFAULTS.emoteChance end
    if casts.emoteGap == nil then casts.emoteGap = CAST_DEFAULTS.emoteGap end
    if casts.emoteSameGap == nil then casts.emoteSameGap = CAST_DEFAULTS.emoteSameGap end

    -- Whose pinned recordings you are willing to hear. Pinning a line of your
    -- own is the whole of the consent to hear yourself; it says nothing about
    -- a stranger, so this is a separate answer and it is given per source.
    --
    -- On for the people you chose to be among and off for everyone else. That
    -- is the split that decides whether an unfamiliar sound is a bit of
    -- somebody's roleplay or a noise your game started making. Nearby does
    -- nothing at all on Retail, which carries no addon traffic to a player you
    -- are not grouped or guilded with.
    if type(casts.hear) ~= "table" then casts.hear = {} end
    if casts.hear.PARTY == nil then casts.hear.PARTY = true end
    if casts.hear.RAID == nil then casts.hear.RAID = true end
    if casts.hear.GUILD == nil then casts.hear.GUILD = true end
    if casts.hear.NEARBY == nil then casts.hear.NEARBY = false end

    -- Which library packs are switched off: { [packId] = false }. Absence means
    -- on, so this is normally empty and there is no longer any panel that fills
    -- it -- see Casts.IsPackEnabled.
    if type(casts.packs) ~= "table" then casts.packs = {} end
    -- Your own phrases: { [spellKey] = { { text = "...", weight = 3 }, ... } }.
    if type(casts.spells) ~= "table" then casts.spells = {} end
    -- Spells silenced even though an enabled pack covers them.
    if type(casts.muted) ~= "table" then casts.muted = {} end
    -- Pack lines removed from a spell: { [spellKey] = { [text] = true } }. Only
    -- pack lines are here -- one you wrote yourself is deleted outright, since
    -- nothing would offer it again. See Casts.RemovePhrase.
    if type(casts.hidden) ~= "table" then casts.hidden = {} end
    -- The character sheet is gone: a Bearing and Wording used to weight the
    -- library, but the weighting dropped every non-matching group entirely, so
    -- a character only ever reached one or two lines of the five-odd written per
    -- spell. The library now ships two or three lines that suit anyone, which is
    -- the same reach without the panel. Dropped rather than left in place so it
    -- does not sit in the saved file looking meaningful.
    casts.tone = nil
    if casts.filterSpellbook == nil then casts.filterSpellbook = true end

    -- Three settings that used to have panels and no longer do.
    --
    -- `voice` was a second yes for speaking a phrase aloud. A phrase is silent
    -- until a recording is pinned to it, so pinning was already the answer, and
    -- a switch that defaulted off existed mainly to stop the pinning working.
    -- `packsSeeded` guarded a one-time tick of the obvious packs, which is moot
    -- now that every pack is on unless refused. `showOtherPacks` revealed the
    -- other classes' tickboxes, and there are no tickboxes.
    --
    -- Cleared rather than left behind: a value nothing reads and nothing can
    -- set is just a thing in the saved file that looks like it means something.
    casts.voice = nil
    casts.voiceOthers = nil
    casts.packsSeeded = nil
    casts.showOtherPacks = nil

    -- Two settings from the synthesised-voice era, both now meaningless.
    -- `casts.voices` named a race and gender to render a line in; there is
    -- nothing left to render. `casts.spoken` could hold either a recording id
    -- or the literal words of a library phrase, and the words addressed a clip
    -- that no longer exists -- so anything that is not an id is dropped. Left
    -- in place it would sit in the panel looking chosen and play silence.
    casts.voices = nil
    if type(casts.spoken) == "table" then
        for _, byText in pairs(casts.spoken) do
            if type(byText) == "table" then
                for text, pinned in pairs(byText) do
                    if type(pinned) ~= "string" or not pinned:match("^game:%d+$") then
                        byText[text] = nil
                    end
                end
            end
        end
    end

    -- Weights used to run 0..5, which put the nudge buttons on twenty-point
    -- jumps and left no way to say "a bit less than that one". They run 0..20
    -- now, so a saved 3 means a fifth of what it used to unless it is carried
    -- across.
    --
    -- Multiplied in the save rather than scaled on every read: a weight is
    -- compared against the other weights in its own list, so a half-converted
    -- list is a wrong list, and doing it once at a known moment is the only way
    -- to be sure there isn't one. The old and new maxima are written out rather
    -- than read from Casts.MAX_WEIGHT, because this step converts 5 to 20 and
    -- must keep doing exactly that if the scale ever moves again.
    if not casts.weightScaleV2 then
        casts.weightScaleV2 = true
        if type(casts.weights) == "table" then
            for _, byText in pairs(casts.weights) do
                if type(byText) == "table" then
                    for text, w in pairs(byText) do
                        if type(w) == "number" then
                            byText[text] = math.max(0, math.min(20, math.floor(w * 4 + 0.5)))
                        end
                    end
                end
            end
        end
    end

    -- The creed packs are gone. What a character believes is exactly the sort
    -- of thing that wants writing rather than ticking, and eight tickboxes were
    -- never going to cover anybody properly -- so the lines they carried are
    -- now yours to write, and the audio for them stayed behind in the manifest.
    -- Their tickboxes no longer exist, so clear them rather than leave settings
    -- nobody can see or reach. Matched on the id prefix, because the point is
    -- to not carry a list of dead packs around forever.
    for id in pairs(casts.packs) do
        if type(id) == "string" and id:sub(1, 6) == "creed_" then
            casts.packs[id] = nil
        end
    end

    -- One-time: enable all channel toggles (older saves may have some off).
    if not db.channelDefaultsVersion or db.channelDefaultsVersion < 2 then
        for ch, enabled in pairs(DEFAULT_CHANNELS) do
            db.channels[ch] = enabled
        end
        db.channelDefaultsVersion = 2
    end

    -- One-time: stop translating emotes for everybody who already has a save.
    -- Flipping the default above only reaches new profiles, because the loop
    -- that fills in defaults skips anything already set -- and EMOTE has been
    -- sitting in every save as true since the first release.
    --
    -- Safe to overwrite rather than respect, which is normally the wrong thing
    -- to do to a saved setting: there was no checkbox for this until now, so a
    -- stored true is a default nobody chose, not a preference being thrown
    -- away. Anyone who wants it back has a control to do it with.
    if db.channelDefaultsVersion < 3 then
        db.channels.EMOTE = false
        db.channelDefaultsVersion = 3
    end

    -- Only stop re-running once the Trainer-dependent fluency migration is done;
    -- until then we keep re-entering so it can finish when Trainer is available.
    if db.fluencyMigrated then dbFullyMigrated = true end
end

function ns.IsChannelEnabled(chatType)
    migrateDB()
    chatType = normalizeChatType(chatType)
    if not GlyphicDB or not GlyphicDB.channels then return false end
    return GlyphicDB.channels[chatType] and true or false
end

-- Kept as a name other code and older saved macros may still reach for. There
-- is one channel list now, so the accent answers the same question the tongue
-- does: am I in character on this channel?
function ns.IsAccentChannelEnabled(chatType)
    return ns.IsChannelEnabled(chatType)
end

-- Speaking strength for the language you're speaking IS your fluency in it: a
-- 40%-fluent speaker renders ~40% of their words in the tongue (sounds broken),
-- a Perfect speaker speaks it fully. This ties how you *sound* to how well you
-- actually know the language. Falls back to the legacy manual strength only if
-- the trainer/fluency module isn't loaded yet.
local function fluencyPercent(langId)
    if not (ns.Trainer and ns.Trainer.GetProgress and langId) then return nil end
    local ok, _, _, frac = pcall(ns.Trainer.GetProgress, langId)
    if not ok or type(frac) ~= "number" then return nil end
    return math.floor(frac * 100 + 0.5)
end

local function getStrength()
    local db = GlyphicDB
    if not db then return 100 end
    local pct = fluencyPercent(db.language)
    if pct == nil then pct = db.strength or 100 end
    return pct
end

-- The strength your chat actually goes out at. Public so the config preview
-- asks for the real number rather than recomputing the rule beside it -- the
-- two drifting apart is exactly how the preview once came to disagree with the
-- control sitting above it.
function ns.GetSpeakingStrength()
    migrateDB()
    return getStrength()
end

-- The tongue your character grew up speaking, which words the language they are
-- attempting does not cover fall back on. nil when they have none, which is the
-- old behaviour: the remainder stays English.
--
-- "Mother tongue" rather than "native language" on purpose. "Native" is taken
-- below, where it means something else entirely -- a tongue the player's
-- *race* speaks through WoW's own system -- and one word meaning both would be
-- read wrongly by whoever touches this next.
--
-- Returned rather than read inline because four separate paths translate -- chat,
-- /glyphic say, cast phrases and the options preview -- and a mother tongue that
-- applied to three of them would read as the setting working intermittently.
local function motherTongue()
    local db = GlyphicDB
    if not db then return nil end
    local id = db.motherTongue
    if not id or id == "" then return nil end
    if id == db.language then return nil end
    if not Language.IsValid(id) then return nil end
    return id
end

function ns.GetMotherTongue()
    migrateDB()
    return motherTongue()
end

-- How well the character still speaks their own language, 0-100.
--
-- A hundred for everybody, which is what a mother tongue means, and the
-- challenge is asked rather than consulted directly so the rule for draining
-- it lives beside the tier that drains it. Four paths translate -- chat,
-- /glyphic say, cast phrases and the preview -- and this is read by all four
-- for the same reason motherTongue() is: a drain that applied to three of them
-- would read as the number moving at random.
local function motherStrength()
    local C = ns.Challenge
    if C and C.MotherStrength then
        local ok, value = pcall(C.MotherStrength)
        if ok and type(value) == "number" then return value end
    end
    return 100
end

ns.GetMotherStrength = motherStrength

-- The name to show for the tongue being spoken. "None (speak plainly)" is only
-- true with no native dialect: with one set, None hands every word to it, so
-- that label told a Dwarven speaker she would sound like English while the
-- whole line came out Dwarven. Common is the plain choice in that case.
function ns.SpeakingName(langId)
    if Language.IsNoTongue(langId) then
        local m = motherTongue()
        if m then return string.format(L["None (speak %s)"], Language.GetLanguageName(m)) end
    end
    return Language.GetLanguageName(langId)
end

--=========================================================================--
--  Native languages (which tongues the client itself understands)
--
--  WoW reports the languages a character actually speaks via
--  GetLanguageByIndex(), whose second return is a locale-independent numeric
--  languageID (from Languages.db2). Full immersion needs this: it can only take
--  understanding away from a line the client already handed over in plain text,
--  so "does the client know this tongue?" decides whether there is anything to
--  take. Nothing is hidden from any list on the strength of it.
--=========================================================================--
-- Blizzard languageID -> Glyphic language id. Matching on the number (not the
-- localized name) means this works identically on every client locale.
local NATIVE_LANG_IDS = {
    [1]   = "orcish",     [2]   = "darnassian", [3]   = "taurahe",
    [6]   = "dwarven",    [7]   = "common",     [8]   = "demonic",
    [9]   = "titan",      [10]  = "thalassian", [11]  = "draconic",
    [12]  = "kalimag",    [13]  = "gnomish",    [14]  = "zandali",
    [33]  = "gutterspeak",[35]  = "draenei",    [39]  = "gilnean",
    [40]  = "goblin",     [42]  = "pandaren",   [43]  = "pandaren",
    [44]  = "pandaren",   [168] = "sprite",     [179] = "nerglish",
    [180] = "moonkin",    [181] = "thalassian", [182] = "thalassian",
    [303] = "furbolg",
}
-- Shared so the quest-text diagnostic can name a tongue the player would
-- recognise instead of reciting Blizzard's number at them.
ns.NATIVE_LANG_IDS = NATIVE_LANG_IDS

-- The Blizzard language this character's chat goes out in by default.
local function factionTongue()
    if type(GetDefaultLanguage) == "function" then
        local ok, _, id = pcall(GetDefaultLanguage)
        if ok and type(id) == "number" and id ~= 0 then return id end
    end
    -- Older clients answer GetDefaultLanguage with the name alone. The
    -- client's own language list is the next best thing: its first entry is
    -- the tongue the character speaks by default.
    if type(GetLanguageByIndex) == "function"
        and type(GetNumLanguages) == "function" and (GetNumLanguages() or 0) > 0 then
        local _, id = GetLanguageByIndex(1)
        if type(id) == "number" and id ~= 0 then return id end
    end
    return nil
end

-- The same, in Glyphic's vocabulary: the tongue Glyphic's own lines travel in,
-- which everyone who can hear them already knows -- Common for the Alliance,
-- Orcish for the Horde. nil when the client cannot say, which TranslateMarked
-- takes as Common, as it always was.
local function carrierTongue()
    local id = factionTongue()
    return id and NATIVE_LANG_IDS[id] or nil
end
ns.CarrierTongue = carrierTongue

-- Is a line going out in one of the game's own languages other than the
-- character's default -- Dwarvish picked in the chat language menu, say?
-- `language` is what the chat box or SendChatMessage carries: Blizzard's
-- language id, or its name on older clients. Unknown reads as the default.
function ns.InGameTongue(language)
    if language == nil or (issecretvalue and issecretvalue(language)) then return false end
    if type(GetDefaultLanguage) ~= "function" then return false end
    local ok, name, id = pcall(GetDefaultLanguage)
    if not ok then return false end
    if type(language) == "string" then
        if language == "" then return false end
        language = tonumber(language) or language
    end
    if type(language) == "number" then
        return language ~= 0 and type(id) == "number" and language ~= id
    end
    return type(language) == "string" and type(name) == "string"
        and language:lower() ~= name:lower()
end

-- Does speaking this tongue come out as plain English for this character?
-- None always, and the carrier or a dialect of it; see TranslateMarked.
function ns.SpeaksPlain(langId)
    if Language.IsNoTongue(langId) then return true end
    return Language.GetWordsetId(langId) == Language.GetWordsetId(carrierTongue() or "common")
end
-- { [blizzardLanguageID] = true } for the tongues this character speaks in
-- game, or nil if we couldn't determine any. Keyed by Blizzard's own number
-- rather than ours on purpose: the client knows tongues Glyphic has no name
-- for, and the mapping above is deliberately incomplete, so asking the
-- question in Glyphic's vocabulary would answer it wrongly.
local nativeBlizzSet = nil

local function computeNativeLanguages()
    nativeBlizzSet = nil
    if type(GetNumLanguages) ~= "function" or type(GetLanguageByIndex) ~= "function" then
        return
    end
    local n = GetNumLanguages()
    if not n or n < 1 then return end
    local blizz = {}
    for i = 1, n do
        local _, id = GetLanguageByIndex(i)
        if type(id) == "number" then blizz[id] = true end
    end
    if next(blizz) then nativeBlizzSet = blizz end
end

-- Does the client itself understand this language? Only then did it hand us
-- the speaker's actual words, and only then is there anything to take away.
--
-- Computes on demand when the set is missing rather than trusting the login
-- pass to have run. The set is built from the client's own language list,
-- which is populated some time during login, and a chat line can arrive
-- before that -- in which case a nil set reads as "understands nothing" and
-- full immersion quietly does nothing at all for the rest of the session.
-- That failure is invisible: the chat window simply looks like the setting is
-- off. Two API calls on a line we were about to rewrite anyway is cheaper
-- than a feature that silently declines to work.
function ns.ClientKnowsLanguage(blizzId)
    if not nativeBlizzSet then computeNativeLanguages() end
    return (nativeBlizzSet and nativeBlizzSet[blizzId]) == true
end

-- Refresh the client's language set. Called at login and on world entry, in
-- case a faction change or an allied-race unlock has added one.
-- A character speaks and reads the tongues they were born with: a human's
-- Common, an orc's Orcish, a night elf's Common and Darnassian. Filled in once
-- per character, and only where fluency was never set, so a night elf who is
-- learning Common keeps her 80%. Never during a challenge, whose wipe to zero
-- is the point; fluency earned in a run is kept when it ends, as everywhere.
local function seedOwnTongues()
    local db = GlyphicDB
    if not db or db.ownTonguesSeeded then return end
    if not (ns.Trainer and ns.Trainer.SetFluency) then return end
    if ns.Challenge and ns.Challenge.Current and ns.Challenge.Current() then return end
    local natives = ns.NativeLanguageIds()
    -- Asked again next time: the client fills its language list in during login.
    if #natives == 0 then return end
    db.ownTonguesSeeded = true
    local points = db.trainer and db.trainer.points or {}
    for i = 1, #natives do
        local id = natives[i].id
        if Language.IsValid(id) and points[Language.GetWordsetId(id)] == nil then
            ns.Trainer.SetFluency(id, 1)
            db.learned = db.learned or {}
            db.learned[id] = true
        end
    end
end

ns.RefreshNativeLanguages = function()
    computeNativeLanguages()
    seedOwnTongues()
    if ns.OnSettingsChanged then ns.OnSettingsChanged() end
end

-- The tongues this character speaks in game, in Glyphic's vocabulary rather
-- than Blizzard's numbers: { { id = "orcish", blizzId = 1 }, ... }.
--
-- Deliberately derived from the client's own list and not from the player's
-- faction, because that is the question worth asking. "The languages of the
-- Horde" is seven tongues most orcs will never hear; "the languages this
-- character was born speaking" is one or two, it is what the quest givers
-- around them use, and it is already the set full immersion garbles.
--
-- Deduplicated by our id and keyed to the lowest Blizzard number that maps to
-- it, because three of theirs collapse into our "pandaren" and a vocabulary
-- read off whichever one pairs() happened to yield first would differ between
-- sessions.
function ns.NativeLanguageIds()
    if not nativeBlizzSet then computeNativeLanguages() end
    if not nativeBlizzSet then return {} end
    local lowest = {}
    for blizzId in pairs(nativeBlizzSet) do
        local id = NATIVE_LANG_IDS[blizzId]
        if id and (lowest[id] == nil or blizzId < lowest[id]) then
            lowest[id] = blizzId
        end
    end
    local out = {}
    for id, blizzId in pairs(lowest) do
        out[#out + 1] = { id = id, blizzId = blizzId }
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

-- How much of their own language's worth of local speech this character has
-- actually learned, 0-1. The Mythic challenge drains the native dialect by
-- this, so it is the number that decides when a stranger can read them.
--
-- Weighted by words, not averaged over tongues, and that is the whole of why
-- it is written out rather than being one line. Gilnean's vocabulary is a
-- single word and Pandaren's is two, so under a flat average per tongue three
-- Gilnean hand-ins would take that tongue to 100% and hand a Gilnean worth a
-- seventh of the total -- more than a hundred Orcish quests buy. Counting
-- words known against words available makes a one-word tongue worth one word,
-- which is what it is.
--
-- Nil, not zero, when the client has not said which tongues it speaks yet.
-- Zero would read as "has learned nothing" and drain nothing, which is the
-- same answer by luck and the wrong one the moment the curve is not linear.
function ns.FactionProgress()
    local natives = ns.NativeLanguageIds()
    if #natives == 0 then return nil end
    local QL, trainer = ns.QuestLearn, ns.Trainer
    if not (QL and QL.Vocabulary and trainer and trainer.GetProgress) then return nil end

    local known, total = 0, 0
    for i = 1, #natives do
        local ok, vocab = pcall(QL.Vocabulary, natives[i].blizzId)
        vocab = (ok and tonumber(vocab)) or 0
        if vocab > 0 then
            local gotProgress, _, _, frac = pcall(trainer.GetProgress, natives[i].id)
            frac = (gotProgress and tonumber(frac)) or 0
            if frac < 0 then frac = 0 elseif frac > 1 then frac = 1 end
            known = known + frac * vocab
            total = total + vocab
        end
    end
    if total <= 0 then return nil end
    return known / total
end

--=========================================================================--
--  SendChatMessage wrapper for auto-translate mode.
--=========================================================================--
local orig_SendChatMessage
local ourSendHook
local suppress = false
local hookInstalled = false
local sendHookCount = 0
-- Set by the Retail 12.0+ pre-send callback when it has already rewritten the
-- outgoing text, so the SendChatMessage wrapper (if it also runs on that client)
-- doesn't translate a second time.
local preSendActive = false
local preSendRegistered = false

-- Prepend a "[Language] " flavor tag so listeners (even without the addon) can
-- see which tongue you're speaking, e.g. "[Orcish] <gibberish>". The tag is
-- purely cosmetic: it is NOT part of the decode mapping (see sendDecodePayload
-- below, which is called with the untagged text), and receivers strip it before
-- decoding, so learned-language decoding is unaffected.
-- Roleplay flavor: how well you actually speak the tongue, from your Language
-- Trainer (Wordle) fluency for that language. <25% Sparse, <75% Partial,
-- <100% Fluent, 100% Perfect. Returns nil if the trainer module/data is absent.
-- The lowest was "Broken" until 0.6.6; people who don't run Glyphic read
-- "[Broken Orcish]" as the addon being broken.
--@l10n-off@ the tag is a wire format: receivers parse these words.
local function fluencyAdjective(langId)
    if not (ns.Trainer and ns.Trainer.GetProgress) then return nil end
    local ok, _, _, frac = pcall(ns.Trainer.GetProgress, langId)
    if not ok or type(frac) ~= "number" then return nil end
    if frac >= 1 then return "Perfect"
    elseif frac >= 0.75 then return "Fluent"
    elseif frac >= 0.25 then return "Partial"
    else return "Sparse" end
end
--@l10n-on@

-- The tongue's name as the player would say it, fluency adjective and all:
-- "Broken Demonic (Eredun)". Split out from languageTag because cast phrases
-- name their language in prose rather than wearing a bracket (see Casts.Render).
local function languageName(langId)
    local name = Language.GetLanguageName(langId)
    local db = GlyphicDB
    if db and db.tagFluency ~= false then
        local adj = fluencyAdjective(langId)
        if adj then name = adj .. " " .. name end
    end
    return name
end

local function languageTag(langId)
    return "[" .. languageName(langId) .. "] "
end

-- The tag for a line that may be carrying two tongues at once.
--
-- It names the tongues actually in the line, and only those. A mother tongue
-- means a line can contain no word at all of the language being attempted --
-- at zero fluency every word is the mother tongue -- and tagging that
-- "[Orcish]" labelled a sentence with the one language it did not contain.
--
-- The fluency adjective stays on the tongue being attempted, because that is
-- the one it describes. Naming whichever tongue carried the most words instead
-- was the other candidate and is worse in two ways that only show on a table
-- of outcomes: "Broken Orcish" becomes unreachable, since a tongue you are
-- under 25% in is never the majority of the line, so the word that says you
-- are struggling disappears exactly when you are; and your mother tongue gets
-- labelled by *its* trainer progress, which is usually nothing, so speaking
-- the language you grew up with reads as "Broken Darnassian".
--
-- The tongue being attempted leads, when it is in the line at all. Not
-- first-appearance order, which would hand the lead to whichever tongue
-- happened to catch the first word: the headline tongue is what a receiver
-- colours the line by, and a tag that reordered itself from sentence to
-- sentence would make the same speaker change colour mid-conversation.
local function tongueOrder(meta, attemptedId)
    local out = {}
    if meta.used[attemptedId] then out[#out + 1] = attemptedId end
    for i = 1, #meta.order do
        if meta.order[i] ~= attemptedId then out[#out + 1] = meta.order[i] end
    end
    return out
end

local function composedTag(meta, attemptedId)
    if not meta or not meta.order or #meta.order == 0 then
        return languageTag(attemptedId)
    end
    local order = tongueOrder(meta, attemptedId)
    local parts = {}
    for i = 1, #order do
        local id = order[i]
        -- Only the attempted tongue wears the adjective. A mother tongue is
        -- spoken perfectly by definition, so grading it says nothing.
        parts[#parts + 1] = (id == attemptedId) and languageName(id)
            or Language.GetLanguageName(id)
    end
    return "[" .. table.concat(parts, ", ") .. "] "
end

-- The tag a line goes out with: none when the speaker has turned it off.
function ns.OutgoingTag(meta, attemptedId)
    if GlyphicDB and GlyphicDB.sendTags == false then return "" end
    return composedTag(meta, attemptedId)
end

-- Tell everyone what the line means, one tongue at a time.
--
-- A single payload cannot express a mixed line: it says "this encoded string
-- means that English string", so whoever can read it reads all of it, tongues
-- they do not know included. Instead each language in the line gets its own
-- payload whose English half reveals only that language's words, leaving the
-- rest foreign. A listener then reads the tongues they know and no more, which
-- is the whole point of a language barrier.
--
-- The same thing is remembered locally, which is also how you come to read
-- your own speech: you understand every tongue you just spoke, so you match on
-- all of them and they merge back into the sentence you typed.
local function publishDecode(body, marks, meta, attemptedId, strength, sendType, channel)
    if not meta or not meta.order or #meta.order == 0 then return end
    for i = 1, #meta.order do
        local id = meta.order[i]
        local revealed = Language.RevealMarked(body, marks, meta, id)
        local encoded = Language.RestoreMarked(body, marks)
        if revealed ~= encoded then
            Language.RememberEncodedMessage(id, revealed, encoded, strength)
            sendDecodePayload(revealed, encoded, id, strength, sendType, channel)
        end
    end
end

-- Is an accent selected, and does it apply on this channel? Gated by the same
-- in-character switch and the same channel list as the tongue, because they are
-- two halves of one voice. Emotes (/e and inline *actions*) narrate an action
-- rather than speak, so they also need the Accents page's own opt-in -- on top
-- of the channel list, never instead of it: unticking Emote has to stop both.
local function accentAppliesTo(channelKey)
    local db = GlyphicDB
    if not (ns.Accent and db and db.inCharacter and db.accent) then return false end
    if db.accent.id == ns.Accent.NONE then return false end
    if channelKey == "EMOTE" and not db.accent.emotes then return false end
    return ns.IsChannelEnabled(channelKey) and true or false
end

-- `live` marks a real utterance; only those advance the accent's tail spacing,
-- so previewing never uses up the flourish your next real line would get.
local function applyAccent(text, live)
    local a = GlyphicDB.accent
    local ok, res = pcall(ns.Accent.Apply, text, a.id, a.strength or 100, a.emotes,
        live and true or false, a.keepWords)
    if ok and type(res) == "string" then return res end
    return text
end

-- Shared outgoing transform. Given a raw message and its chat type, return
-- (outgoingText, changed). Also fires the decode payload for grouped Glyphic users
-- when a translation actually changed the text.
--
-- Language and accent COMPOSE rather than compete. Partial fluency leaves part
-- of the line in English by design, and English spoken by a dwarf should sound
-- dwarven -- so at 40% Orcish you get Orcish words with a Dwarven accent on the
-- rest. The foreign words sit behind sentinels while the accent runs, because
-- they must reach the receiver byte-identical for decoding to find them.
--
-- These two used to race, and the language branch always won: an accent was
-- only ever heard on lines translation had left alone (Common, 0% fluency, a
-- channel with translation off). That was invisible from the UI -- there was a
-- /glyphic debug line whose entire job was explaining why a configured accent
-- appeared to do nothing -- and it is why the two read as separate addons.
-- An out-of-character channel, by name: WoW: Forever's official OOC channel on
-- its RP realms, and any channel a community calls OOC. Glyphic is an
-- in-character voice, so it never touches one -- no tongue, no accent, no
-- decoding or colour on what arrives. Matched by name rather than by number,
-- because the slot a channel lands in differs from player to player.
-- Accepts "OOC", "OOC - Stormwind" (a zone suffix), "6. OOC" (as the channel
-- string arrives) or "Out of Character".
function ns.IsOOCChannelName(name)
    if isSecret(name) or type(name) ~= "string" then return false end
    local base = name:gsub("^%d+%.%s*", ""):gsub("%s+%-%s+.*$", "")
    base = " " .. base:lower() .. " "
    return base:find("[^%w]ooc[^%w]") ~= nil
        or base:find("out of character", 1, true) ~= nil
end

-- The same question about an outgoing line, whose channel is the number or
-- name the edit box was aimed at; GetChannelName turns a number into a name.
function ns.IsOOCChannel(channel)
    if channel == nil or isSecret(channel) then return false end
    local name = channel
    if type(GetChannelName) == "function" then
        local ok, _, resolved = pcall(GetChannelName, channel)
        if ok and type(resolved) == "string" and not isSecret(resolved) then
            name = resolved
        end
    end
    return ns.IsOOCChannelName(name)
end

local function transformOutgoing(msg, sendType, channel, language)
    if type(msg) ~= "string" or msg == "" then return msg, false end

    local db = GlyphicDB
    if not db then return msg, false end
    local channelKey = normalizeChatType(sendType)
    if channelKey == "CHANNEL" and ns.IsOOCChannel(channel) then return msg, false end
    -- A line in one of the game's own tongues is the game's to garble; it goes
    -- out as typed, accent and all (db.yieldToGameTongues, Advanced).
    if db.yieldToGameTongues ~= false and ns.InGameTongue(language) then return msg, false end
    local accentOn = accentAppliesTo(channelKey)

    -- Translation is paused inside instances: encoded text is only readable if
    -- the receiver's addon can read chat, which Blizzard blocks there. Accents
    -- are exempt -- they're plain English that needs no decoding -- so the
    -- accent-only branch below still runs.
    -- A native tongue keeps the line worth translating at zero fluency: not
    -- knowing a word of the language you are attempting is exactly when your
    -- own one does all the talking.
    local translating = not instanceSuppressed and db.inCharacter
        and (getStrength() > 0 or motherTongue() ~= nil)
        and ns.IsChannelEnabled(channelKey)

    local plainOut = msg
    if translating then
        local langId, strength = db.language, getStrength()
        local marked, marks, meta = Language.TranslateMarked(msg, strength, langId,
            motherTongue(), motherStrength(), carrierTongue(), db.keepWords)
        if marks then
            local body = marked
            if accentOn then body = applyAccent(body, true) end

            -- Cached and synced against the text that actually goes out, accent
            -- and all: decoding is a lookup on the exact string the receiver
            -- sees, so remembering the pre-accent version would leave every
            -- composed line undecodable. One payload per tongue in the line.
            publishDecode(body, marks, meta, langId, strength, sendType, channel)

            body = fit(Language.RestoreMarked(body, marks))

            -- The tag is how receivers tell which tongues the line is in, for
            -- colour and for decoding it word by word. A speaker may leave it
            -- off (db.sendTags); a listener fluent in the tongue still reads
            -- the line whole through the payload published above.
            return fit(ns.OutgoingTag(meta, langId) .. body), true
        end
        -- Nothing translated: Common and Low Common read as plain speech, and a
        -- line can have no mapped words at low fluency. Fall through so the
        -- accent still gets the whole line -- Low Common's slur included,
        -- which is the one change an unmarked line can carry.
        plainOut = marked or msg
    end

    if accentOn then
        local out = applyAccent(plainOut, true)
        return out, out ~= msg
    end
    return plainOut, plainOut ~= msg
end

-- The SendChatMessage wrapper. Taint-safe: SendChatMessage is never in the path
-- of protected commands (/target, /cast, /use...), so wrapping it never blocks
-- those. This is the intercept point on the Classic flavors and for our own
-- programmatic sends. On Midnight and Forever typed chat bypasses this path
-- entirely (see onEditBoxPreSend below); `preSendActive` guards the rare case
-- where both fire so we never translate/tag twice.
local function sendHookBody(msg, chatType, language, channel)
    migrateDB()
    sendHookCount = sendHookCount + 1
    local sendType = chatType or "SAY"
    if suppress or preSendActive then
        preSendActive = false
        return orig_SendChatMessage(msg, sendType, language, channel)
    end
    local outMsg = transformOutgoing(msg, sendType, channel, language)
    return orig_SendChatMessage(outMsg, sendType, language, channel)
end

-- Midnight folded SendChatMessage into the secure chat pipeline: OVERWRITING the
-- global now spreads taint into unrelated protected UI, so simply opening the
-- Character frame or Game Menu throws "attempt to compare a secret number value
-- (execution tainted by 'TonguesOfAzeroth')". Blizzard's sanctioned replacement is
-- the OnEditBoxPreSendText event (see onEditBoxPreSend), which we already register.
-- On those clients we must NEVER clobber the global.
--
-- Probed via issecretvalue rather than an interface number, because the secure chat
-- pipeline and "secrets" shipped as one change: WoW: Forever carries both yet reports
-- a 1.60.x interface (16001), so any ">= 120000" test would take the legacy path and
-- taint the UI. issecretvalue is absent on the Classic flavors, which do still need
-- the global hook.
local function usesPreSendPipeline()
    return _issecretvalue ~= nil
end

-- Installs our SendChatMessage wrapper exactly once. We deliberately do NOT
-- re-assert later: if another addon chain-wraps us afterwards, we still run as
-- part of that chain, and re-capturing their wrapper as our "original" would
-- create mutual recursion (them -> us -> them -> ...). Installing once is both
-- loop-safe and keeps our translation in the send path.
local function installSendHook()
    if type(SendChatMessage) ~= "function" then return end
    -- Always keep a plain reference to the real SendChatMessage for our own
    -- programmatic sends (/glyphic say|yell, speak()). Reading a global is taint-free;
    -- only *writing* it is the problem.
    if not orig_SendChatMessage then orig_SendChatMessage = SendChatMessage end
    ourSendHook = sendHookBody
    -- Retail 12.0+: rely solely on the taint-safe pre-send event; never overwrite.
    if usesPreSendPipeline() then return end
    if hookInstalled then return end
    SendChatMessage = ourSendHook
    hookInstalled = true
end

-- Retail 12.0+ (Midnight) rebuilt the chat send path: typed messages no longer
-- go through the global SendChatMessage, so our wrapper above never sees them.
-- Blizzard added the "ChatFrame.OnEditBoxPreSendText" event *for addons* to make
-- final edits to outgoing text. It fires AFTER slash-command parsing (so
-- protected commands like /target never reach it -> no taint) and BEFORE the
-- text is read for sending, so editBox:SetText() changes the outgoing message.
--
-- Caveat: SetText() during combat lockdown taints the follow-up (protected) send
-- on 12.0+, which Blizzard blocks. We skip translating in combat so the message
-- still goes out (untranslated) rather than erroring -- the same limitation that
-- affects every chat-modifying addon on Midnight.
-- Registered with ns as the callback owner, so this fires as
-- onEditBoxPreSend(owner, editBox). The message text is NOT passed as an
-- argument; it must be read back from the edit box via GetText().
local function onEditBoxPreSend(_, editBox)
    preSendActive = false
    if not GlyphicDB then return end
    if not editBox or not editBox.GetText or not editBox.SetText then return end
    if InCombatLockdown and InCombatLockdown() then return end
    migrateDB()

    local text = editBox:GetText()
    if type(text) ~= "string" or text == "" then return end

    local chatType = "SAY"
    if editBox.GetAttribute then
        chatType = editBox:GetAttribute("chatType") or editBox.chatType or "SAY"
    end
    local channel
    if chatType == "WHISPER" or chatType == "BN_WHISPER" then
        channel = editBox.GetAttribute and editBox:GetAttribute("tellTarget")
    elseif chatType == "CHANNEL" then
        channel = editBox.GetAttribute and editBox:GetAttribute("channelTarget")
    end

    local out, changed = transformOutgoing(text, chatType, channel, ns.EditBoxLanguage(editBox))
    if changed and out ~= text then
        editBox:SetText(out)
        preSendActive = true
    end
end

-- The language the chat box will send in: languageID on modern clients,
-- the name on older ones.
function ns.EditBoxLanguage(editBox)
    if type(editBox) ~= "table" then return nil end
    return editBox.languageID or editBox.language
end

local function registerPreSendHook()
    if preSendRegistered then return end
    if type(EventRegistry) == "table" and EventRegistry.RegisterCallback then
        local ok = pcall(EventRegistry.RegisterCallback, EventRegistry,
            "ChatFrame.OnEditBoxPreSendText", onEditBoxPreSend, ns)
        if ok then preSendRegistered = true end
    end
end

-- Yapper (a popular chat addon) replaces Blizzard's edit box with its own overlay
-- and routes outgoing text through its own pipeline (Router / C_ChatInfo.*), so it
-- never touches the global SendChatMessage OR the ChatFrame.OnEditBoxPreSendText
-- event -- our two normal intercept points both miss it. Yapper exposes a public
-- API (_G.YapperAPI) with a "PRE_SEND" filter designed exactly for this: the
-- callback receives { text, chatType, language, target } and returns the (possibly
-- modified) payload, or false to cancel. This is taint-free (no Blizzard globals)
-- and Yapper-sanctioned, so it survives their internal refactors.
local yapperFilterHandle
local function registerYapperFilter()
    if yapperFilterHandle then return end
    local api = _G.YapperAPI
    if type(api) ~= "table" or type(api.RegisterFilter) ~= "function" then return end
    local ok, handle = pcall(api.RegisterFilter, api, "PRE_SEND", function(payload)
        if type(payload) ~= "table" or type(payload.text) ~= "string" then return end
        if not GlyphicDB then return end
        migrateDB()
        local out, changed = transformOutgoing(payload.text, payload.chatType, payload.target, payload.language)
        if changed and out ~= payload.text then
            payload.text = out
            return payload
        end
        -- nil = "unchanged", Yapper keeps the original payload.
    end)
    if ok and handle then yapperFilterHandle = handle end
end

-- /glyphic say|yell (and the bare "/glyphic <text>" fallback). An explicit "say this in
-- my tongue" command, so unlike transformOutgoing it ignores the auto-translate
-- switch and the channel list -- you asked for it by name. The accent still
-- composes onto whatever English fluency left behind, same as ordinary chat.
local function speak(msg, chatType, channel)
    migrateDB()
    installSendHook()
    suppress = true
    local sendType = chatType or "SAY"
    local langId = GlyphicDB and GlyphicDB.language
    local strength = getStrength()

    local out = msg
    local marked, marks, meta = Language.TranslateMarked(msg, strength, langId,
        motherTongue(), motherStrength(), carrierTongue(), GlyphicDB and GlyphicDB.keepWords)
    if marks then
        local body = marked
        if accentAppliesTo(normalizeChatType(sendType)) then body = applyAccent(body, true) end
        publishDecode(body, marks, meta, langId, strength, sendType, channel)
        body = fit(Language.RestoreMarked(body, marks))
        out = fit(ns.OutgoingTag(meta, langId) .. body)
    else
        out = marked or msg
        if accentAppliesTo(normalizeChatType(sendType)) then out = applyAccent(out, true) end
    end

    if orig_SendChatMessage then
        orig_SendChatMessage(out, sendType, nil, channel)
    end
    suppress = false
end

--=========================================================================--
--  Speech pipeline for other modules.
--=========================================================================--
-- Casts.lua composes an emote out of narration plus quoted speech ('roars
-- "Burn!"'), so it needs the translate/accent steps applied to a *fragment* of
-- a line rather than to a whole outgoing message the way transformOutgoing
-- does. The steps are exposed separately and the caller assembles the result.

-- Run one span of spoken words through the current language and accent, the
-- same way chat does: the two compose, with the tongue taking the words fluency
-- covers and the accent taking the English that remains. Returns (out, langId,
-- encoded); `encoded` is true only when the tongue rewrote something, and so
-- only then does the line need a [Language] tag and a decode payload.
--
-- `live` false marks a preview, which must not advance the accent's
-- interjection spacing -- otherwise looking at the options panel would change
-- how your next real line reads.
function ns.EncodeSpeech(text, live)
    migrateDB()
    if type(text) ~= "string" or text == "" then return text, nil, false end
    local db = GlyphicDB
    local langId, strength = db.language, getStrength()
    -- Spoken words riding inside an emote are still speech, so they take the
    -- accent's own strength; the emote toggle governs narration, not this.
    local accentOn = ns.Accent and db.inCharacter and db.accent
        and db.accent.id ~= ns.Accent.NONE

    -- A native dialect that has drained to nothing is not a reason to translate.
    -- It counts here only while it still covers a word, or a Mythic run that had
    -- reached full local fluency would keep taking this branch to be told there
    -- was nothing in it. Paused in an instance, as typed chat is; the accent
    -- below still runs, since nobody needs to decode it.
    if db.inCharacter and not instanceSuppressed and (strength > 0
        or (motherTongue() ~= nil and motherStrength() > 0)) then
        local marked, marks, meta = Language.TranslateMarked(text, strength, langId,
            motherTongue(), motherStrength(), carrierTongue(), db.keepWords)
        if marks then
            local out = marked
            if accentOn then
                local a = db.accent
                local ok, res = pcall(ns.Accent.Apply, out, a.id, a.strength or 100, false,
                    live and true or false, a.keepWords)
                if ok and type(res) == "string" then out = res end
            end
            -- The caller (Casts.lua) broadcasts the mapping, so it has to be the
            -- composed string that will actually be spoken. Previews are skipped:
            -- nothing said in an options panel should end up in the decode cache.
            if live and meta then
                local encoded = Language.RestoreMarked(out, marks)
                for i = 1, #meta.order do
                    local id = meta.order[i]
                    local revealed = Language.RevealMarked(out, marks, meta, id)
                    if revealed ~= encoded then
                        Language.RememberEncodedMessage(id, revealed, encoded, strength)
                    end
                end
            end
            out = Language.RestoreMarked(out, marks)
            return out, langId, true, meta
        end
        text = marked or text
    end

    if accentOn then
        local a = db.accent
        local ok, res = pcall(ns.Accent.Apply, text, a.id, a.strength or 100, false,
            live and true or false, a.keepWords)
        if ok and type(res) == "string" then return res, langId, false end
    end
    return text, langId, false
end

-- Tell grouped Glyphic users what a garbled span means, so their decode can read
-- it. Same payload chat translation sends.
function ns.BroadcastSpeech(original, encoded, langId, chatType, channel)
    sendDecodePayload(original, encoded, langId, getStrength(), chatType, channel)
end

function ns.LanguageTag(langId) return languageTag(langId) end
function ns.LanguageName(langId) return languageName(langId) end

-- The tongues a line was actually spoken in, written as prose rather than as a
-- bracket: "Broken Demonic and Darnassian". Cast phrases name their language
-- in the sentence itself, so they need the same honesty the tag has -- saying
-- a cry was "in Broken Orcish" when the mother tongue carried it is the same
-- lie in a different font.
function ns.SpokenLanguageName(meta, attemptedId)
    if not meta or not meta.order or #meta.order == 0 then
        return languageName(attemptedId)
    end
    local order = tongueOrder(meta, attemptedId)
    local parts = {}
    for i = 1, #order do
        local id = order[i]
        parts[#parts + 1] = (id == attemptedId) and languageName(id)
            or Language.GetLanguageName(id)
    end
    if #parts == 1 then return parts[1] end
    return table.concat(parts, ", ", 1, #parts - 1) .. " and " .. parts[#parts]
end
function ns.FitMessage(text, maxLen) return fit(text, maxLen) end
function ns.MaxMessageLength() return MAX_MESSAGE end
function ns.PrintToChat(msg, style) addToChat(msg, style, getDecodeFrame()) end
-- Addon feedback with the "[Glyphic]" prefix, for the modules that need to say
-- something in their own voice (PrintToChat is the unprefixed decode channel).
function ns.Print(msg) Print(msg) end

-- Send a line we generated ourselves, already through the pipeline above.
-- Prefers the C_ChatInfo call: the global was deprecated in 11.2.0, and on the
-- Classic flavors -- the ones where we really do wrap that global -- the
-- namespaced call keeps our own outgoing transform out of the path, so text
-- that has already been translated cannot be translated a second time.
function ns.RawSend(msg, chatType, channel)
    if type(msg) ~= "string" or msg == "" then return end
    local modern = C_ChatInfo and C_ChatInfo.SendChatMessage
    if modern then
        pcall(modern, msg, chatType or "SAY", nil, channel)
        return
    end
    installSendHook()
    if not orig_SendChatMessage then return end
    -- Belt and braces: if anything still routes back through our hook, this
    -- makes it a pass-through rather than a second translation.
    suppress = true
    pcall(orig_SendChatMessage, msg, chatType or "SAY", nil, channel)
    suppress = false
end

-- A line we wrote, said as though it had been typed into /say: tongue, accent,
-- tag and decode payload all apply, and the channel list still decides whether
-- any of them do. Only call this from a click or a keypress; SAY refuses
-- anything else.
function ns.SayInCharacter(msg)
    migrateDB()
    if type(msg) ~= "string" or msg == "" then return nil end
    local out = transformOutgoing(msg, "SAY")
    ns.RawSend(out, "SAY")
    return out
end

--=========================================================================--
--  Learned-language decode on incoming chat.
--=========================================================================--
-- Decode an incoming line. `taggedLangId` (optional) is the language resolved from
-- a recognized "[Language]" tag on the line; `force` (optional) is set by the
-- /glyphic decode command to try every language regardless.
--
-- IMPORTANT: speculative word-by-word decoding CAN false-positive on ordinary
-- English -- a plain word may coincidentally be a generated language's encoding of
-- some other word -- which would rewrite and tag the chat of players who don't even
-- run the addon. So the only thing we ever do to an untagged, uncached line is an
-- exact cache lookup (whose keys are the exact garbled strings Glyphic produces, which
-- plain English cannot hit). Word-by-word/partial decoding runs only when we have
-- proof the line is encoded: a matching tag, or an explicit /glyphic decode.
-- One rule for "does this character understand that tongue".
--
-- There were two, and they disagreed. The decoder below fell back to a
-- dialect's parent -- learning Zandali is learning Amani, since they share a
-- word set -- while /glyphic learned tested the id on its own. So chat quietly
-- decoded Amani for you while the list of what you understood said you did
-- not, which reads as the dialects being unlearnable rather than as two
-- functions having drifted apart.
-- There are two ways to come to know a tongue and only one of them used to
-- count. The tick in the Languages list sets `learned`; dragging that row's
-- fluency bar to 100% sets the trainer's fluency and nothing else. So a
-- character who was, by the addon's own reckoning, perfectly fluent -- the
-- tag on their speech said "Perfect" -- still could not read a word of it,
-- because the decoder only ever asked about the tick.
--
-- Fluency is stored per word set, which is what makes this fix reach the
-- dialects: Zandali's bar at 100% is Amani's bar at 100%, so learning the
-- parent really does mean reading the tribe.
function ns.UnderstandsLanguage(langId)
    if not langId then return false end
    migrateDB()
    local learned = GlyphicDB and GlyphicDB.learned
    if learned then
        if learned[langId] then return true end
        local parent = Language.ParentOf and Language.ParentOf(langId)
        if parent and learned[parent] then return true end
    end
    return (fluencyPercent(langId) or 0) >= 100
end

-- Every name the client might put on a line of yours.
--
-- There is no one call that answers "what name will my own speech come back
-- under", and the two ways it can differ compound. On a connected realm your
-- own line returns as "Jessae-MoonGuard" while UnitName answers the bare
-- "Jessae". WoW: Forever then added surnames, so the same character is
-- "Charlie" to one call and "Charlie Lightcairn" to another, and a player with
-- a surname matched nothing at all: every line they spoke was filed as a
-- stranger's.
--
-- So ask every call that has an opinion and keep all the answers, each with
-- its realm suffix stripped as well. A character name cannot contain a hyphen,
-- which is what makes that safe.
--
-- Deliberately a set of whole names and not a prefix test. Surnames exist so
-- that first names need not be unique, so accepting anything beginning
-- "Charlie " would hand one player's lines to another.
function ns.SelfNames()
    local out = {}
    local function add(name)
        if isSecret(name) or type(name) ~= "string" or name == "" then return end
        out[name] = true
        local bare = string.match(name, "^([^%-]+)")
        if bare and bare ~= "" then out[bare] = true end
    end
    add(UnitName and UnitName("player"))
    if GetUnitName then
        add(GetUnitName("player", false))
        add(GetUnitName("player", true))
    end
    return out
end

-- Is this line one of ours?
function ns.IsSelfName(sender)
    if isSecret(sender) or type(sender) ~= "string" or sender == "" then return false end
    local names = ns.SelfNames()
    if names[sender] then return true end
    local bare = string.match(sender, "^([^%-]+)")
    return (bare ~= nil and names[bare] == true)
end

local function isSelf(sender)
    return ns.IsSelfName(sender)
end

local function lineIsMine(event, sender)
    return event == "CHAT_MSG_WHISPER_INFORM" or isSelf(sender)
end

-- Combine two partial reveals of the same line.
--
-- Each reveal is the spoken line with one tongue's words put back into
-- English and every other word left foreign, so the three strings differ only
-- at the words one of them translated. Walking them word by word and taking
-- whichever differs from the original therefore reconstructs exactly the
-- words the listener is entitled to read.
--
-- Word by word rather than by concatenating, because the reveals share their
-- punctuation, spacing, links and colour codes with the original -- those are
-- the parts that must not be rebuilt. If the three ever disagree on word
-- count, something upstream has restructured the line and merging would
-- interleave nonsense, so the merge is abandoned and the richer reveal wins.
local function mergeReveals(a, b, original)
    if not a then return b end
    if not b then return a end
    if a == b then return a end

    local function split(s)
        local out, last = {}, 1
        for first, word, after in s:gmatch("()(" .. ns.Text.WORD .. ")()") do
            out[#out + 1] = { gap = s:sub(last, first - 1), word = word }
            last = after
        end
        return out, s:sub(last)
    end

    local wa, tailA = split(a)
    local wb = split(b)
    local wo = split(original)
    if #wa ~= #wb or #wa ~= #wo then
        -- Can't line them up. Prefer whichever revealed more.
        local ca, cb = 0, 0
        for i = 1, math.min(#wa, #wo) do if wa[i].word ~= wo[i].word then ca = ca + 1 end end
        for i = 1, math.min(#wb, #wo) do if wb[i].word ~= wo[i].word then cb = cb + 1 end end
        return (cb > ca) and b or a
    end

    local parts = {}
    for i = 1, #wa do
        local word = wa[i].word
        -- `a` left this word as the speaker said it, so if `b` changed it,
        -- that is the tongue this listener knows.
        if word == wo[i].word and wb[i].word ~= wo[i].word then word = wb[i].word end
        parts[#parts + 1] = wa[i].gap .. word
    end
    return table.concat(parts) .. tailA
end

-- `yourOwnWords` lifts the comprehension gate entirely -- see isChecked.
local function tryDecodeMessage(message, taggedLangId, force, yourOwnWords)
    migrateDB()
    local learned = GlyphicDB.learned or {}
    local trainerWords = (GlyphicDB.trainer and GlyphicDB.trainer.words) or {}

    -- Checked in the Learned panel = you fully understand the language (its own
    -- or its parent's box, since sub-languages share a word set).
    local function isChecked(entry)
        -- You cannot fail to understand yourself. Fluency is how well you speak
        -- a tongue, and it was never meant to decide whether you remember what
        -- you just said: someone with a word of French knows perfectly well
        -- that the "Bonjour" they chose means hello. Asking the comprehension
        -- question about your own sentence handed it back to you as gibberish
        -- at anything under full fluency.
        --
        -- Nothing is hidden by this. How the line actually left your mouth --
        -- half in Amani at 50%, which is the whole point of the slider -- is
        -- already on screen in the chat bubble over your head, which is what
        -- everyone else is reading.
        if yourOwnWords then return true end
        return ns.UnderstandsLanguage(entry.id)
    end

    -- Words you've unlocked for a language in the trainer (shared per word set),
    -- as a { [englishLower] = true } set, or nil if none.
    local function unlockedSet(entry)
        local w = trainerWords[Language.GetWordsetId(entry.id)]
        if not w then return nil end
        local set, any = {}, false
        for word in pairs(w) do set[string.lower(word)] = true; any = true end
        return any and set or nil
    end

    local langs = Language.GetLanguages()

    -- 1) Exact cached mapping for fully-understood languages. This is the only
    --    path allowed to run on untagged text: its keys are the exact garbled
    --    strings Glyphic produces, so ordinary English never matches.
    --
    --    Every match is merged rather than the best one being picked. A line
    --    can be spoken in two tongues now -- the one being attempted and the
    --    speaker's mother tongue -- and each arrives as its own mapping that
    --    reveals only its own words. Taking just the highest-scoring one would
    --    hand somebody who speaks both languages half a sentence, and the half
    --    would change with the wording.
    --
    --    This is also how you read your own speech: you understand every
    --    tongue you just used, so all of them match and merge back into what
    --    you typed.
    local bestDecoded, bestScore, bestLangId, bestLangName
    local merged, matches = nil, 0
    for i = 1, #langs do
        if isChecked(langs[i]) then
            local decoded, score = Language.TryDecode(message, langs[i].id)
            if decoded then
                matches = matches + 1
                merged = merged and mergeReveals(merged, decoded, message) or decoded
                if not bestScore or score > bestScore then
                    bestScore = score
                    bestLangId, bestLangName = langs[i].id, langs[i].name
                end
            end
        end
    end
    bestDecoded = merged
    if bestDecoded then
        return bestDecoded, bestScore, bestLangId, bestLangName
    end

    -- No exact match. Everything below is a guess, so it needs proof (see above).
    if not (force or taggedLangId) then
        return nil
    end

    -- Approximate word-by-word decode for a fully-understood generated language.
    local function tryWordwise(entry)
        if isChecked(entry) and Language.IsGenerated(entry.id) then
            local decoded, count = Language.DecodeWordwise(message, entry.id)
            if decoded and (not bestScore or count > bestScore) then
                bestDecoded, bestScore = decoded, count
                bestLangId, bestLangName = entry.id, entry.name
            end
        end
    end

    -- Reveal only the specific words you've unlocked for it in the trainer.
    local function tryPartial(entry)
        if not isChecked(entry) then
            local allowed = unlockedSet(entry)
            if allowed then
                local decoded, count = Language.DecodePartial(message, entry.id, allowed)
                if decoded and (not bestScore or count > bestScore) then
                    bestDecoded, bestScore = decoded, count
                    bestLangId, bestLangName = entry.id, entry.name
                end
            end
        end
    end

    if force then
        for i = 1, #langs do tryWordwise(langs[i]) end
        if not bestDecoded then
            for i = 1, #langs do tryPartial(langs[i]) end
        end
    else -- taggedLangId: the tag tells us the tongue, so only try that one.
        for i = 1, #langs do
            if langs[i].id == taggedLangId then
                tryWordwise(langs[i])
                if not bestDecoded then tryPartial(langs[i]) end
                break
            end
        end
    end

    return bestDecoded, bestScore, bestLangId, bestLangName
end

local function showDecode(sender, original, decoded, langId, langName)
    local style = GlyphicDB.decodeStyle or "emote"
    local msg
    if style == "whisper" then
        msg = "|cffC79CFF[Glyphic: " .. langName .. "]|r "
            .. string.format(L["%s spoke:"], sender) .. " |cffcccccc\"" .. original .. "\"|r "
            .. "-> |cffffffff\"" .. decoded .. "\"|r"
    else
        msg = "|cffFFFF00* " .. sender .. " (" .. langName .. "):|r "
            .. "|cffcccccc\"" .. original .. "\"|r "
            .. "|cff888888->|r |cffffffff\"" .. decoded .. "\"|r"
    end
    addToChat(msg, style, getDecodeFrame())
end

-- Passive learning: overhearing a tongue (identified by its "[Language]" tag)
-- slowly builds your fluency in it. ~0.25%/word -> roughly 100 words to climb a
-- quarter-tier, ~400 words to reach Perfect. Only OTHER players' tagged speech
-- counts, and only up to full fluency.
local PASSIVE_PER_WORD = 0.0025
-- "broken" stays: anyone on a build before 0.6.6 still sends it.
local FLUENCY_ADJECTIVES = {
    broken = true, sparse = true, partial = true, fluent = true, perfect = true,
}
-- Built from GetAllLanguages rather than GetLanguages, which is the difference
-- between the two the hard way. A hidden tongue is one you cannot pick off a
-- list, not one nobody speaks: Legendspeech is hidden for the whole of a Mythic
-- run, and every line of it arrived here, failed to resolve, and was reported
-- as being in no language at all -- so the tag came through white, and the
-- speech colour and the name highlighting went with it.
--
-- Keyed to the registry's revision rather than built once. A lookup table built
-- on the first chat line of the session and never rebuilt misses a custom
-- language created afterwards, and misses Legendspeech being handed over at the
-- end of a run, until a reload -- and "it works after /reload" is the hardest
-- kind of bug to be told about.
local passiveNameToId
local passiveNameRev
local function passiveLangIdFromTag(tag)
    local rev = Language.GetRevision and Language.GetRevision() or 0
    if not passiveNameToId or passiveNameRev ~= rev then
        passiveNameToId = {}
        passiveNameRev = rev
        local langs = Language.GetAllLanguages and Language.GetAllLanguages()
            or Language.GetLanguages()
        for i = 1, #langs do
            passiveNameToId[string.lower(langs[i].name)] = langs[i].id
        end
    end
    tag = string.lower(tag):gsub("^%s+", ""):gsub("%s+$", "")

    -- A line carrying a mother tongue names both: "Broken Orcish, Darnassian".
    -- The first entry is the one being attempted, and it is the one worth
    -- colouring by, so the comma just ends the name early. Tags without a
    -- comma are unaffected, which is every tag written before this existed and
    -- every tag from a player who has no mother tongue set.
    local head = tag:match("^([^,]+),") 
    if head then tag = head:gsub("%s+$", "") end

    local first, rest = tag:match("^(%S+)%s+(.+)$")
    if first and FLUENCY_ADJECTIVES[first] then tag = rest end
    return passiveNameToId[tag]
end

-- Colors.lua paints each tongue in a multi-tongue tag separately and needs the
-- same name-to-tongue reading this does, fluency adjective and all. One
-- implementation, because two would drift and the symptom would be a tag
-- painted in the wrong language rather than anything that looks like a bug.
function ns.LangIdFromTagName(name) return passiveLangIdFromTag(name) end

-- Every tongue a tag names, in the order it names them. Used where more than
-- the headline language matters -- a listener who reads only the second one
-- still needs the line recognised as speech rather than as ordinary chat.
local function passiveLangIdsFromTag(tag)
    local ids = {}
    for part in (tostring(tag) .. ","):gmatch("([^,]*),") do
        if part:gsub("%s", "") ~= "" then
            local id = passiveLangIdFromTag(part)
            if id then ids[#ids + 1] = id end
        end
    end
    return ids
end

-- WoW's own language system, for the optional tinting of genuine in-game speech
-- from players who don't run the addon. Its names are not ours: the client says
-- "Darnassian" where we say "Darnassian (Night Elf)", and spells the dwarven
-- tongue "Dwarvish". So this is an explicit map rather than a fuzzy match, and
-- every result is checked against the registry before use -- a name we guessed
-- wrong then simply doesn't tint instead of coloring the wrong language.
local REAL_LANGUAGE_IDS = {
    ["common"]      = "common",
    ["orcish"]      = "orcish",
    ["darnassian"]  = "darnassian",
    ["taurahe"]     = "taurahe",
    ["dwarvish"]    = "dwarven",
    ["dwarven"]     = "dwarven",
    ["gnomish"]     = "gnomish",
    ["thalassian"]  = "thalassian",
    ["gutterspeak"] = "gutterspeak",
    ["draenei"]     = "draenei",
    ["zandali"]     = "zandali",
    ["troll"]       = "zandali",
    ["demonic"]     = "demonic",
    ["eredun"]      = "demonic",
    ["goblin"]      = "goblin",
    ["pandaren"]    = "pandaren",
    ["draconic"]    = "draconic",
    ["kalimag"]     = "kalimag",
    ["titan"]       = "titan",
    ["vrykul"]      = "vrykul",
    ["shath'yar"]   = "oldgod",
    ["nerglish"]    = "nerglish",
}

local function realLanguageId(languageName)
    if type(languageName) ~= "string" or languageName == "" then return nil end
    local id = REAL_LANGUAGE_IDS[string.lower(languageName)]
        or passiveLangIdFromTag(languageName)
    if not id or not Language.IsValid(id) then return nil end
    return id
end

--=========================================================================--
--  Full immersion
--=========================================================================--
-- The game decides what you understand by what your character was born as.
-- Full immersion hands that decision to Glyphic instead, so understanding
-- Orcish means having studied Orcish rather than having rolled Horde.
--
-- It can only ever subtract. Speech in a tongue the client does not know
-- arrives already garbled and the original never reaches this machine, so
-- those lines are passed through untouched no matter how fluent Glyphic
-- thinks you are -- there is nothing there to reveal. Which also means the
-- only lines this touches are ones you could otherwise read, and that is the
-- whole feature: your own faction's chatter stops being automatic.
function ns.FullImmersionOn()
    local db = GlyphicDB
    return (db and db.fullImmersion) and true or false
end

--=========================================================================--
--  Marking the words you can read
--=========================================================================--
-- A challenge run spends its first hours looking like a wall of nonsense with
-- no way to tell whether any of it is working. The words you *can* read are in
-- there -- a word comes through clear once its hash falls under your fluency --
-- but they are the same colour as everything else, so the one piece of
-- feedback the run has to offer is invisible. Tinting them turns the paragraph
-- into the progress bar, in the place you are already looking.
--
-- The tongue's own colour rather than a signal green, because the palette
-- already means something: a word you can read in Orcish comes up in the
-- colour Orcish wears on every tag in the window. One fewer thing to learn,
-- and it stays right when somebody recolours their palette.
--
-- Faded out as fluency climbs, to nothing by the time half the paragraph is
-- legible. The highlight is a comparison -- these words, not those -- and a
-- comparison stops saying anything once most of the line is on one side of it.
-- Early on almost nothing is lit and every word is worth having; later it
-- would be a page of coloured text, which is a page of plain text with extra
-- steps.
local LEARNED_FADE_AT = 50

-- Faded towards mid-grey, which wants explaining because the obvious target is
-- the colour of the text underneath and that is not available.
--
-- These strings are collected from the client's data functions, not from the
-- frames that draw them -- deliberately, so the feature works for somebody
-- running Immersion or Storyline instead of Blizzard's quest window. The cost
-- is that the same call answers for two surfaces with opposite ink:
-- GetQuestLogLeaderBoard feeds both the journal, which is near-black on
-- parchment, and the objective tracker, which is near-white on nothing. There
-- is no argument on it that says which.
--
-- Mid-grey is the one target that fades against both, and for a reason rather
-- than by luck: both surfaces print at high contrast, from opposite ends, so
-- the midpoint is the lowest-contrast colour either of them has. Fading to
-- white would have made a legible word *harder* to read than a garbled one on
-- parchment, at exactly the fluency where the highlight is meant to be
-- bowing out.
local LEARNED_INK = "808080"

-- Only on a run, which is the answer to "when is this worth the noise". Off a
-- run, immersion is a setting somebody chose and they are reading at whatever
-- fluency they have; on one it is a handicap with an end state, and how close
-- that end is is the thing they cannot otherwise see.
function ns.LearnedTint(glyphId, fluency)
    if not glyphId then return nil end
    local C = ns.Challenge
    if not (C and C.Current and C.Current()) then return nil end
    if not (Colors and Colors.Blend) then return nil end

    fluency = tonumber(fluency) or 0
    -- A short circuit, not a rule: at zero no word is legible, so the garbler
    -- would light nothing whatever colour it was handed. This saves working
    -- one out on every line of the first hour of a run, which is where most of
    -- the lines are. Nothing observable changes if it goes, and no test covers
    -- it -- which is why this says so rather than leaving somebody to find out
    -- by deleting it and seeing the suite stay green.
    if fluency <= 0 then return nil end
    if fluency >= LEARNED_FADE_AT then return nil end

    local hex = Colors.Hex(glyphId)
    if type(hex) ~= "string" then return nil end
    return Colors.Blend(hex, LEARNED_INK, fluency / LEARNED_FADE_AT)
end

ns.LEARNED_FADE_AT = LEARNED_FADE_AT

-- The same answer addressed by Blizzard's numeric language, which is what the
-- callers have. Exposed because the quest text caches its garbled lines and
-- has to put the tint in the cache key: the tint moves with fluency, and a key
-- that ignored it would hand back the colour from an hour ago -- so on a run,
-- the one number the player is watching would stop moving until something else
-- happened to clear the cache.
function ns.LearnedTintFor(blizzId, flat)
    if flat then return nil end
    local glyphId = NATIVE_LANG_IDS[blizzId]
    if not glyphId then return nil end
    return ns.LearnedTint(glyphId, fluencyPercent(glyphId))
end

-- Garble `text` as Blizzard's language `blizzId`, at whatever fluency Glyphic
-- says you have in it. Returns the rewritten text and the Glyphic tongue it is
-- in, or nil when nothing changed.
--
-- `flat` forbids adding any markup of our own, for callers whose text is going
-- inside something that owns its colour: a quest link's label is one span
-- between "|h[" and "]|h", and a colour opened and closed inside it ends the
-- link's own colour early, so the back half of the title comes out the wrong
-- shade. The words are still garbled, which is the part that was asked for.
--
-- Shared with the quest and gossip text, which asks the same question in a
-- different place. One implementation means an orc quest giver and an orc in
-- /say are illegible to the same degree and in the same words -- two copies of
-- this would agree right up until one of them was tuned.
--
-- `keepAsides` is chat's: see Immersion.Garble.
function ns.ImmersionGarbleText(text, blizzId, flat, keepAsides)
    local glyphId = NATIVE_LANG_IDS[blizzId]
    -- No Glyphic equivalent means no way to have studied it, which is a
    -- fluency of zero rather than a reason to skip the line.
    local fluency = (glyphId and fluencyPercent(glyphId)) or 0
    -- A fast path rather than a rule. A fluent speaker's line survives the
    -- garbler unchanged and is caught by the `out == text` test at the bottom,
    -- so this only saves the work -- but it saves it on every line of your own
    -- faction's chatter, which is most of what you read.
    if fluency >= 100 then return nil end

    local out = ns.Immersion
        and ns.Immersion.Garble(text, blizzId,
            ns.Immersion.SkillFromFluency(fluency),
            ns.LearnedTintFor(blizzId, flat), keepAsides)
    -- Blizzard ships one word for Gilnean and two for Pandaren, which cannot
    -- garble a sentence so much as stutter it. Glyphic has real tongues for
    -- both, so those fall back to our own generator rather than to nothing.
    if not out and glyphId then
        out = Language.TranslateText(text, 100 - fluency, glyphId)
    end
    if not out or out == text then return nil end
    return out, glyphId
end

-- Returns the rewritten line and the tongue to paint it as, or nil to leave
-- The tongue a line should be read as, which is not always the one the client
-- attached to it.
--
-- General, Trade and custom channels arrive with no language at all: the game
-- does not model those channels as being spoken in anything, so everyone reads
-- everyone whatever their race. That is a hole in the fiction rather than a
-- feature of it, and Mythic asks for it closed.
--
-- It closes with your own faction's tongue, for two reasons. Those channels
-- only ever carry your own faction, so there is no guessing about who is on the
-- other end; and the faction tongue is what the game already has everyone
-- speaking in /say, so a line of Trade chat reads as the same language as the
-- person standing next to you rather than as a fifth thing.
--
-- Emotes are excluded, and that exclusion is not a detail. An emote is
-- narration, not speech: running "Thrall waves." through a tongue has the
-- narrator speaking a foreign language about somebody in the third person.
-- They are also the one chat type that genuinely has no language and should
-- not be given one. The tongue itself is factionTongue(), further up.

local function effectiveLangId(chatType, blizzId)
    if type(blizzId) == "number" and blizzId ~= 0 then return blizzId end
    if chatType == "EMOTE" then return blizzId end
    if not (GlyphicDB and GlyphicDB.immersionChannels) then return blizzId end
    return factionTongue() or blizzId
end
ns.EffectiveLangId = effectiveLangId

-- the line alone. `blizzId` is Blizzard's numeric language for the message.
local function immersionRewrite(msg, tag, sender, blizzId, fromNPC)
    if not ns.FullImmersionOn() then return nil end
    -- A tagged line is Glyphic speech riding inside Common; the tag is the
    -- real language and the decoder below owns it. Garbling it here would
    -- hit the carrier rather than the content.
    if tag then return nil end
    if type(blizzId) ~= "number" or blizzId == 0 then return nil end
    if isSelf(sender) then return nil end
    if fromNPC and not (GlyphicDB and GlyphicDB.immersionNPCs) then return nil end
    if not ns.ClientKnowsLanguage(blizzId) then return nil end

    return ns.ImmersionGarbleText(msg, blizzId, false, true)
end
-- Still here, and still called, even though the revision check above now
-- catches the cases it was added for. It costs a line and it is the explicit
-- version of a thing that is otherwise implicit.
ns.InvalidatePassiveNames = function() passiveNameToId = nil end

-- Cast phrases name their tongue in prose after the speech -- `snarls "Aman!"
-- in Broken Demonic` -- instead of wearing a leading [tag], because a bracket
-- between your name and your verb wrecks the sentence (see Casts.Render).
-- Receivers still have to find it, or anyone part-way through learning the
-- tongue would lose the proof that unlocks speculative decoding.
--
-- Anchored on the closing quote rather than on a bare "in": the marker always
-- directly follows the speech it describes, so `" in ` is an exact and cheap
-- needle, and narration like "steps in front of %t" can't trip it. The name
-- itself is then matched against the known languages rather than pulled out
-- with a pattern, because a name may contain spaces, apostrophes and
-- parentheses -- "Broken Demonic (Eredun)" -- which no pattern separates from
-- the narration that follows it. Longest candidate wins, so the full
-- "Demonic (Eredun)" beats a bare "Demonic".
local function inlineLangIdFromProse(message)
    local pos = 1
    while true do
        local _, e = message:find('" in ', pos, true)
        if not e then return nil end
        local words = {}
        for word in message:sub(e + 1):gmatch("%S+") do
            words[#words + 1] = word
            if #words >= 5 then break end
        end
        for n = #words, 1, -1 do
            local candidate = table.concat(words, " ", 1, n):gsub("[%.,;:!%?]+$", "")
            local langId = passiveLangIdFromTag(candidate)
            if langId then return langId end
        end
        pos = e + 1
    end
end

local function notePassiveExposure(message)
    local db = GlyphicDB
    if not (db and db.passiveLearning) then return end
    if not (ns.Trainer and ns.Trainer.AddFluency and ns.Trainer.GetProgress) then return end

    local tag = message:match("^%[([^%]]+)%]")
    local langId = tag and passiveLangIdFromTag(tag) or nil
    -- A cast phrase carries its language in prose instead of a tag, and only
    -- the quoted span is in that tongue -- the rest is English narration. So
    -- credit the spoken words alone, or overhearing one emote would teach as
    -- much as a whole sentence of actual speech.
    local body
    if langId then
        body = message:gsub("^%[[^%]]+%]%s*", "")
    else
        langId = inlineLangIdFromProse(message)
        if not langId then return end
        local spoken = {}
        for speech in message:gmatch('"([^"]*)"') do spoken[#spoken + 1] = speech end
        body = table.concat(spoken, " ")
    end

    local _, _, frac = ns.Trainer.GetProgress(langId)
    if type(frac) == "number" and frac >= 1 then return end
    local words = 0
    for _ in body:gmatch("%S+") do words = words + 1 end
    if words <= 0 then return end
    ns.Trainer.AddFluency(langId, words * PASSIVE_PER_WORD)
    if ns.RefreshFluencyIfShown then ns.RefreshFluencyIfShown() end
end

local function onIncomingChat(event, message, sender)
    -- Secret (protected) chat text can't be read or decoded -- bail before we
    -- touch it. Must be the very first thing we do with `message`/`sender`.
    if isSecret(message) or isSecret(sender) then return end
    if instanceSuppressed then return end
    if not message or message == "" then return end
    migrateDB()
    local mine = lineIsMine(event, sender)

    local chatType = CHAT_EVENTS[event]
    if not chatType or not ns.IsChannelEnabled(chatType) then return end

    -- Overhearing a tongue slowly teaches it (before any decode/display logic).
    -- Your own voice teaches you nothing, or talking to yourself in a tongue you
    -- barely have would be the quickest way there is to learn it.
    if not mine then notePassiveExposure(message) end

    -- In-line mode rewrites the chat line itself via inlineChatFilter, so we must
    -- not also print a separate decode line here.
    if (GlyphicDB.decodeStyle or "inline") == "inline" then return end

    -- Strip a leading "[Language] " flavor tag (ours or another Glyphic user's) so
    -- decoding sees the raw encoded text that matches the cached mapping.
    -- A tag naming a language we know is proof the line is encoded, which unlocks
    -- speculative decoding for that language (see tryDecodeMessage).
    local tag = message:match("^%[([^%]]+)%]%s+")
    local stripped = message:gsub("^%[[^%]]+%]%s+", "")
    local taggedLangId = (tag and passiveLangIdFromTag(tag))
        or inlineLangIdFromProse(message)

    local bestDecoded, bestScore, bestLangId, bestLangName =
        tryDecodeMessage(stripped, taggedLangId, false, mine)
    if bestDecoded then
        showDecode(sender, stripped, bestDecoded, bestLangId, bestLangName)
    end
end

-- Someone sent us a custom language in-game. Confirm before adding it. Uses our
-- own dialog (Compat.ShowConfirm) rather than StaticPopupDialogs -- see the note
-- in Compat.lua: touching that global taints protected UI on Retail 12.0+.
local function handleLangShare(code, sender)
    local def = Language.ImportShareString(code)
    if not def then return end
    local who = (sender and sender:gsub("%-.*", "")) or L["Someone"]
    Compat.ShowConfirm({
        text = string.format(L["%s shared the language \"%s\" with you.\nAdd it to Glyphic?"],
            who, def.name or def.id or "?"),
        acceptText = L["Accept"],
        cancelText = L["Decline"],
        onAccept = function()
            local ok, idOrErr = ns.SaveCustomLanguage(def)
            if ok then
                Print(string.format(L["Imported language |cffffff00%s|r. Find it in your language list."],
                    def.name or idOrErr))
            else
                Print(string.format(L["Import failed: %s"], tostring(idOrErr)))
            end
        end,
    })
end

local chatFrame = CreateFrame("Frame")
for event in pairs(CHAT_EVENTS) do
    chatFrame:RegisterEvent(event)
end
chatFrame:RegisterEvent("CHAT_MSG_ADDON")
chatFrame:SetScript("OnEvent", function(self, event, ...)
    if event == "CHAT_MSG_ADDON" then
        -- The channel is kept rather than skipped: it is what says whether a
        -- voice pin came from your party, your guild or a stranger in earshot,
        -- and those are answered separately.
        local prefix, message, channel, sender = ...
        if isSecret(prefix) or isSecret(message) then return end
        if prefix == ADDON_PREFIX then
            if type(message) == "string" and message:sub(1, #LANG_SHARE_TAG) == LANG_SHARE_TAG then
                handleLangShare(message:sub(#LANG_SHARE_TAG + 1), sender)
            elseif type(message) == "string" and message:sub(1, #VOICE_TAG) == VOICE_TAG then
                if ns.Voice and ns.Voice.OnBroadcast then
                    ns.Voice.OnBroadcast(tonumber(message:sub(#VOICE_TAG + 1)), sender, channel)
                end
            elseif type(message) == "string" and message:sub(1, #VOICE_ALONE_TAG) == VOICE_ALONE_TAG then
                if ns.Voice and ns.Voice.OnAlone then
                    ns.Voice.OnAlone(tonumber(message:sub(#VOICE_ALONE_TAG + 1)), sender, channel)
                end
            elseif ns.Update and type(message) == "string"
                and message:sub(1, #ns.Update.TAG) == ns.Update.TAG then
                ns.Update.OnVersion(message:sub(#ns.Update.TAG + 1), sender, channel)
            elseif Language.ImportDecodePayload then
                Language.ImportDecodePayload(message)
            end
        end
        return
    end
    if CHAT_EVENTS[event] then
        local message, sender = ...
        onIncomingChat(event, message, sender)
    end
end)

-- In-line decode (retail-style). Registered as a chat message filter so it edits
-- the message the client is about to display: when you understand the tongue,
-- the actual chat line becomes the decoded text (with a small language marker)
-- instead of a separate posted line. Messages you don't understand are left as
-- their gibberish, preserving immersion for everyone. Partial (word-by-word)
-- understanding shows here too -- exactly the "learning" experience.
-- `languageName` is the client's own language for the line ("Orcish"); it is
-- pulled out of the varargs by name because the optional real-language tinting
-- reads it, and because every rewritten return has to put it back in place.
-- The last few incoming lines, with the two facts that decide whether full
-- immersion could have done anything to them: the numeric language the client
-- attached, and whether the client understands that language.
--
-- Written down as the lines arrive because neither fact can be recovered
-- afterwards, and because every way the feature can fail looks identical from
-- the chat window -- it looks like the setting is off. A line with no language
-- (every General and Trade message), a language the client never translated
-- for you (already gibberish, nothing to take), a channel you did not tick, a
-- client whose language list came back without numbers: four different
-- answers, one symptom. Guessing between them from a player's description is
-- how an afternoon gets spent.
local LANG_LOG_MAX = 8
local langLog = {}
local langLogAt = 0

-- Slots are reused rather than allocated, because this runs on every line of
-- chat including Trade.
local function noteIncoming(chatType, sender, languageName, blizzId, effectiveId)
    langLogAt = langLogAt % LANG_LOG_MAX + 1
    local e = langLog[langLogAt]
    if not e then e = {}; langLog[langLogAt] = e end
    e.chatType  = chatType
    e.sender    = sender and sender:gsub("%-.*", "") or "?"
    e.langName  = languageName
    e.blizzId   = blizzId
    -- Only interesting when it differs: a channel line lent the faction tongue.
    e.lentId    = (effectiveId ~= blizzId) and effectiveId or nil
    e.known     = (type(effectiveId) == "number" and effectiveId ~= 0)
        and ns.ClientKnowsLanguage(effectiveId) or false
    e.enabled   = ns.IsChannelEnabled(chatType) and true or false
    e.rewritten = false
    e.seq       = (langLog.seq or 0) + 1
    langLog.seq = e.seq
    return e
end

-- Oldest first, so reading the diagnostic top to bottom reads the chat window
-- top to bottom.
function ns.RecentIncoming()
    local out = {}
    for i = 1, LANG_LOG_MAX do
        local e = langLog[(langLogAt + i - 1) % LANG_LOG_MAX + 1]
        if e and e.seq then out[#out + 1] = e end
    end
    table.sort(out, function(a, b) return a.seq < b.seq end)
    return out
end

local function inlineChatFilter(_, event, msg, sender, languageName, ...)
    -- Never touch a secret message: we can't read/rewrite it, so let the client
    -- display it untouched (return false = don't filter).
    if isSecret(msg) or isSecret(sender) then return false end
    if instanceSuppressed then return false end
    if not msg or msg == "" then return false end
    migrateDB()

    local chatType = CHAT_EVENTS[event]
    if not chatType then return false end
    local mine = lineIsMine(event, sender)
    -- The channel's base name is the ninth argument, the sixth of the varargs
    -- left here; the fourth argument ("6. OOC") is the fallback.
    if chatType == "CHANNEL" then
        local baseName = select("#", ...) >= 6 and select(6, ...) or nil
        if ns.IsOOCChannelName(baseName) or ns.IsOOCChannelName((select(1, ...))) then
            return false
        end
    end

    -- The numeric language is the tenth chat argument, which is the seventh
    -- left in the varargs -- read positionally because that is the only way it
    -- is offered. Read here rather than at the immersion call below so the
    -- diagnostic above sees lines that never reach it: "the channel is not
    -- ticked" is one of the answers it has to be able to give.
    local blizzLangId = select("#", ...) >= 7 and select(7, ...) or nil
    -- Channel chat has no tongue of its own; this is where it is lent one, and
    -- only when asked. Done here rather than inside the rewrite so the
    -- diagnostic records the substitution -- a line logged as "id=0" that came
    -- out garbled anyway is the kind of thing that reads as a bug.
    local effectiveLang = effectiveLangId(chatType, blizzLangId)
    local logEntry = noteIncoming(chatType, sender, languageName, blizzLangId,
        effectiveLang)

    -- Harvest the speaker before the channel check, not after: this is the best
    -- proximity list the client can give us (the server already filtered SAY and
    -- friends by range), and it would be silly to miss the people standing next
    -- to you purely because you don't translate in the channel they used.
    if ns.Names and CONVERSATIONAL[chatType] then
        -- CHAT_MSG_* carries the sender's GUID as its twelfth argument, which
        -- is the ninth of the varargs left here. That GUID is the only thing a
        -- chat line says about the speaker beyond their name, so it is also the
        -- only way most names ever get a class color. Read positionally because
        -- that is the only way it is offered; Names screens it for the
        -- "Player-" prefix, so a layout that ever shifts costs a color and
        -- nothing more.
        local guid = select("#", ...) >= 9 and select(9, ...) or nil
        ns.Names.NoteSpeaker(sender, guid)
    end

    if not ns.IsChannelEnabled(chatType) then return false end

    -- Which tongue is this line in? A leading "[Language] " tag, or a cast
    -- phrase naming it in prose. This is resolved up front, ahead of any decode
    -- attempt, because the color depends only on the tongue and not on whether
    -- we can read it -- seeing at a glance that a line is Demonic while still
    -- understanding none of it is the entire point of the palette.
    local tag = msg:match("^%[([^%]]+)%]%s+")
    local stripped = msg:gsub("^%[[^%]]+%]%s+", "")
    local proseLangId = (not tag) and inlineLangIdFromProse(msg) or nil
    local langId = (tag and passiveLangIdFromTag(tag)) or proseLangId

    -- Failing that, WoW's own language system, for players who don't run the
    -- addon at all. Opt-in: nearly all chat is Common or your faction tongue,
    -- so tinting it by default would repaint the window rather than pick
    -- anything out of it.
    local isReal = false
    if not langId and Colors and Colors.RealLanguagesEnabled() then
        langId = realLanguageId(languageName)
        isReal = langId ~= nil
    end

    -- Full immersion, before anything tries to read the line: a tongue you
    -- have not studied should be no more legible to the decoder than it is to
    -- you. `blizzLangId` was read at the top of the filter, where the
    -- diagnostic could see it too.
    --
    -- Marked `isReal` so the rest of the filter treats it as genuine in-game
    -- speech, which it is: that skips the decoder, which has nothing to offer
    -- a line nobody encoded.
    local garbled, garbledId
    if not mine then
        garbled, garbledId = immersionRewrite(msg, tag, sender, effectiveLang, false)
    end
    if logEntry then logEntry.rewritten = garbled ~= nil end
    if garbled then
        msg = garbled
        stripped = garbled
        isReal = true
        -- Colored only if you asked for WoW's own languages to be colored.
        -- The whole point of garbling with Blizzard's word tables is that the
        -- result is indistinguishable from speech the client garbled itself,
        -- so it answers to the same opt-in instead of bringing its own -- and
        -- `isReal` forces speech color on below, which would otherwise paint
        -- every line of Common in the window with both color settings off.
        --
        -- langId is cleared rather than left alone when the option is off: it
        -- is the "this line is in a tongue" test for the name highlighter too,
        -- and a name inside garbled text is garbled with everything else.
        if Colors and Colors.RealLanguagesEnabled() then
            langId = garbledId or langId
        else
            langId = nil
        end
    end

    -- `decoded` lines are already readable end to end, so a name highlight has
    -- nothing left to tell you there and would just be noise. It only runs on
    -- speech you can't read, which no longer includes your own: that is now
    -- always handed back to you in the words you typed.
    --
    -- Names are painted before the language tint rather than after, so the
    -- tint wraps them: Colors.Wrap re-opens itself after every "|r" it finds
    -- inside a span, which is exactly what a nested name color leaves behind.
    -- A quest link's label is the quest's title, and it reaches the window
    -- without passing through any of the functions QuestText wraps -- so a
    -- journal full of garbled titles still has the English one sitting in chat
    -- next to it, on a link whose tooltip spells out the objectives too.
    --
    -- Done here on the finished display string rather than on `msg` at the top
    -- of the filter, and that placement is the whole of the care this needs.
    -- The decode cache is keyed on the exact text that was encoded; rewriting
    -- a label before the lookup would miss every cached line that happens to
    -- contain a link. Afterwards there is nothing left to match against.
    local function relabel(text)
        if not (ns.QuestText and ns.QuestText.GarbleQuestLinks) then return text end
        local ok, out = pcall(ns.QuestText.GarbleQuestLinks, text)
        return (ok and type(out) == "string") and out or text
    end

    local function paint(text, decoded)
        text = relabel(text)
        -- Only lines that are actually in a tongue get names painted. A plain
        -- Common sentence had nothing translated out of it, so a highlight
        -- there would be the addon coloring chat it had no hand in -- `langId`
        -- is exactly the "this line is in a language" test.
        if langId and not decoded and ns.Names then text = ns.Names.Highlight(text) end
        if not (Colors and langId) then return text end
        -- Genuine in-game speech carries no "[Language]" tag, so the words are
        -- the only thing there is to tint. Turning that option on is therefore
        -- opting into speech color for those lines specifically, whatever the
        -- general speech setting says.
        if isReal then return Colors.Apply(text, langId, { speech = true }) end
        return Colors.Apply(text, langId)
    end

    -- "Hide [Language] tags" is a display choice, made here and nowhere else:
    -- the wire line keeps its tag, which decoding depends on. A bare body has
    -- no tag to colour, so only the speech tint is left to mark the tongue.
    local hideMode = GlyphicDB.hideTags
    local hideTags = hideMode == "all" or hideMode == true
        or (hideMode == "mine" and mine)
    local function bare(text, decoded)
        text = relabel(text)
        if langId and not decoded and ns.Names then text = ns.Names.Highlight(text) end
        if Colors and langId and Colors.SpeechEnabled() then
            return Colors.Wrap(text, Colors.Hex(langId))
        end
        return text
    end

    -- Genuine in-game speech was never ours to decode; it still gets painted
    -- below. Your own speech, on the other hand, is always decoded -- at any
    -- fluency, including none -- because it is the one line on screen whose
    -- meaning you cannot possibly be in doubt about. The bubble over your head
    -- is where you see how it actually came out.
    local inlineMode = (GlyphicDB.decodeStyle or "inline") == "inline"
    if inlineMode and not isReal then
        local decoded, _, decodedId, plainName = tryDecodeMessage(stripped, langId, false, mine)
        -- Named the same way the speech itself is tagged, fluency word and all.
        -- The decoder answers with the bare name, so a line you understood lost
        -- the "Perfect" that the same line wore on its way out -- which reads
        -- as the tag breaking at exactly the moment you learned the tongue.
        --
        -- Through ns.LanguageName rather than the local of the same job: this
        -- function's fifth parameter is called languageName -- it is the
        -- client's own language string for the line -- and inside this scope it
        -- shadows the module function completely. Calling it threw on every
        -- decoded line that reached a chat frame.
        --
        -- When the line arrived wearing a tag, that tag is the answer and
        -- nothing here should second-guess it. It is the speaker's own account
        -- of what they said, graded by *their* fluency, and it may well name
        -- two tongues where the decoder only reports the one it scored best.
        -- Recomputing it put the listener's fluency adjective on someone
        -- else's sentence: read a line perfectly and it still came back
        -- "[Broken Darnassian]", because that is how badly *you* speak it.
        local langName = plainName
        if tag then
            langName = tag
        elseif decodedId then
            langName = ns.LanguageName(decodedId)
        end
        if decoded and decoded ~= stripped then
            -- When the line already says which tongue it was in, prefixing
            -- "[Demonic]" would both repeat that and drop a bracket between the
            -- emoter's name and their verb -- the very thing the prose form
            -- exists to avoid.
            if proseLangId then
                return false, paint(decoded, true), sender, languageName, ...
            end
            if hideTags then return false, bare(decoded, true), sender, languageName, ... end
            -- The marker is itself a "[Language] " tag, so it goes through the
            -- same painter as any other tagged line and picks up that tongue's
            -- color. The hardcoded purple remains the answer when the palette
            -- is switched off.
            -- These two build their own tag and colour instead of going through
            -- paint, so each needs the link pass of its own. Applying it to
            -- `decoded` above instead would run it twice on the prose path,
            -- and garbling garbled text reads identically while meaning
            -- something else entirely.
            if Colors and Colors.AnyEnabled() and langId then
                local line = "[" .. (langName or "?") .. "] " .. relabel(decoded)
                return false, Colors.Apply(line, langId), sender, languageName, ...
            end
            local marker = "|cff9a7cff[" .. (langName or "?") .. "]|r "
            return false, marker .. relabel(decoded), sender, languageName, ...
        end
    end

    -- `garbled` as well as the paint comparison: returning nothing means "show
    -- the line as it arrived", so a message this filter rewrote but did not
    -- also recolor would be quietly thrown away and the original printed.
    -- Immersion is the first thing to rewrite a line without coloring it, and
    -- the fault was invisible while it always did both.
    if hideTags and tag and not garbled then
        return false, bare(stripped, false), sender, languageName, ...
    end
    local painted = paint(msg)
    if painted ~= msg or garbled then
        return false, painted, sender, languageName, ...
    end
    return false
end

-- NPCs get their own filter rather than a branch in the one above, and a much
-- smaller one. Everything the main filter does -- channel options, name
-- harvesting, decoding, passive learning -- is about other players, and
-- routing quest givers and raid bosses through all of it to reach a single
-- setting would put that whole pipeline behind a toggle nobody tested it with.
-- This does the one thing the toggle promises and nothing else.
local function npcImmersionFilter(_, _, msg, sender, languageName, ...)
    if isSecret(msg) or isSecret(sender) then return false end
    if not msg or msg == "" then return false end
    migrateDB()
    -- The NPC toggle itself is checked inside immersionRewrite, not here. One
    -- place decides whether a line is garbled, so a test that drives the
    -- decision drives all of it.

    local blizzLangId = select("#", ...) >= 7 and select(7, ...) or nil
    local garbled, garbledId = immersionRewrite(msg, nil, sender, blizzLangId, true)
    if not garbled then return false end
    -- Same opt-in as the player filter above: a garbled line is indistinguishable
    -- from one the client garbled, so coloring it is the "Tint in-game languages"
    -- question and not a decision this feature gets to make on its own.
    if Colors and garbledId and Colors.RealLanguagesEnabled() then
        return false, Colors.Apply(garbled, garbledId, { speech = true }), sender,
            languageName, ...
    end
    return false, garbled, sender, languageName, ...
end

local NPC_CHAT_EVENTS = {
    "CHAT_MSG_MONSTER_SAY", "CHAT_MSG_MONSTER_YELL",
    "CHAT_MSG_MONSTER_WHISPER", "CHAT_MSG_MONSTER_PARTY",
}

if ChatFrame_AddMessageEventFilter then
    for event in pairs(CHAT_EVENTS) do
        ChatFrame_AddMessageEventFilter(event, inlineChatFilter)
    end
    for i = 1, #NPC_CHAT_EVENTS do
        ChatFrame_AddMessageEventFilter(NPC_CHAT_EVENTS[i], npcImmersionFilter)
    end
end

--=========================================================================--
--  Slash commands
--=========================================================================--
-- The in-character switch, shared by /glyphic on|off, the minimap button, the
-- floating bar and the keybinding.
--
-- Only the typed commands report, and then they report both halves of your
-- voice, since one switch now governs the tongue and the accent together. The
-- button, the bar and the keybind pass silent: they already say it better than
-- a chat line does, by going green or red the instant you use them, and they
-- are the ones you flip often enough for a line each to read as spam.
function ns.SetInCharacter(state, silent)
    migrateDB()

    -- A tier that forces you in character locks this, and the refusal speaks
    -- even when the caller asked for silence. `silent` is there to stop the
    -- button, the bar and the keybind from narrating a switch you can watch
    -- change colour -- but a keybind that refuses and says nothing is a broken
    -- keybind, and this is the one control a player will press hardest when
    -- they want out.
    if ns.Challenge and ns.Challenge.IsLocked("inCharacter") then
        Print(ns.Challenge.LockReason() .. " " .. L["You speak in character for the whole run."])
        return
    end

    GlyphicDB.inCharacter = state and true or false
    if ns.OnSettingsChanged then ns.OnSettingsChanged() end

    if silent then return end
    if not state then
        Print(L["Speaking |cffff0000out of character|r -- chat goes out as typed, "
            .. "no accent, and audible phrases are quiet."])
        return
    end
    local a = GlyphicDB.accent
    local accentName = (a and ns.Accent and a.id ~= ns.Accent.NONE)
        and ns.Accent.GetAccentName(a.id) or nil
    if accentName then
        Print(string.format(L["Speaking |cff00ff00in character|r: |cffffff00%s|r with a |cffffff00%s|r accent."],
            ns.SpeakingName(GlyphicDB.language), accentName))
    else
        Print(string.format(L["Speaking |cff00ff00in character|r: |cffffff00%s|r."],
            ns.SpeakingName(GlyphicDB.language)))
    end
end

function ns.ToggleInCharacter(silent)
    migrateDB()
    ns.SetInCharacter(not GlyphicDB.inCharacter, silent)
end

--=========================================================================--
--  The whole addon, off and back on again
--=========================================================================--
-- Everything the addon does to a session, in one switch, reversible.
--
-- `inCharacter` already answers "is it speaking for me", and for a while the
-- minimap button's right-click toggled that and called itself mute. It is only
-- half of what the addon does: with immersion on, the other half is that you
-- cannot read quest text, the tracker, or anything an NPC says. Somebody who
-- needs to follow a dungeon's mechanics or help a guildmate through a quest
-- needs all of it off for two minutes, and a trip to the options panel every
-- time is the kind of friction that gets an addon uninstalled.
--
-- Reversible is the whole point, so what was on is written down rather than
-- assumed. Turning immersion back on by hand would be wrong for a player who
-- never had it: this hands back exactly the session that was interrupted.
-- Presence of the snapshot IS the muted state -- a separate boolean plus a
-- table is two places to disagree about one fact.
local MUTE_KEYS = {
    "inCharacter",
    "fullImmersion",
    "immersionNPCs",
    "immersionQuests",
    "immersionTracker",
    "immersionGossipOptions",
    "immersionChannels",
    "questLearning",
    "passiveLearning",
}
ns.MUTE_KEYS = MUTE_KEYS

function ns.IsMuted()
    return (GlyphicDB and type(GlyphicDB.muted) == "table") and true or false
end

-- Which of the keys above the switch may actually touch right now.
--
-- Off a run that is all of them. On one it is whatever the run has not pinned,
-- and the distinction is load-bearing twice over. Writing a locked setting
-- would trip the audit and void the run -- a switch that can end sixty levels
-- by accident is not a convenience -- and refusing the whole switch instead,
-- which is what this did at first, takes an Easy runner's in-character toggle
-- away for the length of the run to protect locks that have nothing to do
-- with it. Easy pins the written word and leaves your voice alone, so on Easy
-- this switch is your voice, and that is exactly right.
local function muteable()
    local C = ns.Challenge
    local locked = (C and C.IsLocked) and C.IsLocked or nil
    local out = {}
    for i = 1, #MUTE_KEYS do
        local key = MUTE_KEYS[i]
        if not (locked and locked(key)) then out[#out + 1] = key end
    end
    return out
end
ns._Muteable = muteable

-- Why the switch is refused, or nil when it is not. Only when there is nothing
-- left for it to do: Mythic pins every one of these, so on Mythic the switch
-- says so rather than appearing to work and changing nothing.
function ns.MuteRefusal()
    local C = ns.Challenge
    if not (C and C.Current and C.Current()) then return nil end
    if #muteable() > 0 then return nil end
    local reason = (C.LockReason and C.LockReason()) or L["A challenge is running."]
    return reason .. " " .. L["Stop the run first, or finish it."]
end

function ns.SetMuted(state, silent)
    migrateDB()
    state = state and true or false
    if state == ns.IsMuted() then return true end

    local refusal = ns.MuteRefusal()
    if refusal then
        if not silent then Print(L["|cffff0000Can't mute:|r "] .. refusal) end
        return false, refusal
    end

    if state then
        local keys = muteable()
        local snapshot = {}
        for i = 1, #keys do
            local key = keys[i]
            -- Written down as a boolean rather than copied, so a key that was
            -- nil comes back nil-shaped as false rather than as "absent",
            -- which migrateDB would then fill in with the shipped default.
            snapshot[key] = GlyphicDB[key] and true or false
            GlyphicDB[key] = false
        end
        GlyphicDB.muted = snapshot
        if ns.QuestText and ns.QuestText.Refresh then ns.QuestText.Refresh() end
        if ns.OnSettingsChanged then ns.OnSettingsChanged() end
        if not silent then
            Print(L["Glyphic is |cffff0000off|r. Right-click the minimap icon "
                .. "again to put everything back the way it was."])
        end
        return true
    end

    -- Restored from the snapshot's own keys, not from MUTE_KEYS. Those are the
    -- keys that were actually switched off; walking the full list would write
    -- `false` over a setting the run has locked at true and void it on the way
    -- back on, which is the same accident this is meant to avoid.
    local snapshot = GlyphicDB.muted
    GlyphicDB.muted = nil
    if type(snapshot) == "table" then
        for key, was in pairs(snapshot) do
            GlyphicDB[key] = was and true or false
        end
    end
    if ns.QuestText and ns.QuestText.Refresh then ns.QuestText.Refresh() end
    if ns.OnSettingsChanged then ns.OnSettingsChanged() end
    if not silent then
        Print(L["Glyphic is |cff00ff00back on|r, exactly as you left it."])
    end
    return true
end

function ns.ToggleMute(silent)
    return ns.SetMuted(not ns.IsMuted(), silent)
end

-- One answer to "is the addon speaking for me right now", for every feature
-- that speaks. The switch reads as a mute: hit it to answer your raid leader
-- in plain English, and everything the addon would otherwise have said in your
-- name stops at once -- the tongue, the accent, the cast phrases, the voice
-- clips that ride on them.
--
-- Only what you send. You still read, decode and colour everybody else's
-- chat with it off, because the person who stepped out to answer a question
-- has not asked to stop seeing the roleplay going on around them.
--
-- A function rather than four files reading the flag, because four readings
-- are four chances for one of them to be missed when a feature is added --
-- which is exactly how cast phrases came to keep shouting through it.
function ns.IsInCharacter()
    local db = GlyphicDB
    return (db and db.inCharacter) and true or false
end

-- Globals for Bindings.xml: Blizzard runs binding bodies as bare chunks with no
-- access to the addon namespace, so the keybinds need a name on _G.
function TonguesOfAzeroth_ToggleInCharacter()
    ns.ToggleInCharacter(true)
end

function TonguesOfAzeroth_CycleLanguage(dir)
    if ns.CycleLanguage then ns.CycleLanguage(dir) end
end

function Glyphic_Walkup()
    if ns.Walkup then ns.Walkup.Speak() end
end

BINDING_HEADER_TONGUESOFAZEROTH = "Glyphic"
ns.AfterLocale(function()
    BINDING_NAME_TONGUESOFAZEROTH_TOGGLE_IC = L["Speak in character (toggle)"]
    BINDING_NAME_TONGUESOFAZEROTH_NEXT_LANG = L["Next language"]
    BINDING_NAME_TONGUESOFAZEROTH_PREV_LANG = L["Previous language"]
    BINDING_NAME_GLYPHIC_WALKUP = L["Start or continue a walkup"]
end)

local setEnabled = ns.SetInCharacter

local function listLanguages()
    Print(L["available languages (use |cffffff00/glyphic lang <id>|r):"])
    local langs = Language.GetLanguages()
    local active = GlyphicDB and GlyphicDB.language

    -- Group each primary with the sub-languages that share its word set.
    local subsOf = {}
    for i = 1, #langs do
        local l = langs[i]
        if l.sub and l.parent then
            subsOf[l.parent] = subsOf[l.parent] or {}
            table.insert(subsOf[l.parent], l.id)
        end
    end

    for i = 1, #langs do
        local l = langs[i]
        if not l.sub then
            local marker = (l.id == active) and L[" |cff00ff00(active)|r"] or ""
            Print("  |cffffff00" .. l.id .. "|r - " .. l.name .. marker)
            local subs = subsOf[l.id]
            if subs then
                Print("      " .. string.format(L["subs: |cffaaaaaa%s|r"], table.concat(subs, ", ")))
            end
        end
    end
end

local function setLanguage(id, silent)
    id = string.lower(id or "")
    if Language.IsValid(id) then
        GlyphicDB.language = id
        if not silent then
            Print(string.format(L["Language set to |cffffff00%s|r."], Language.GetLanguageName(id)))
        end
        if ns.OnSettingsChanged then ns.OnSettingsChanged() end
    elseif not silent then
        Print(string.format(L["Unknown language '|cffff0000%s|r'. Use |cffffff00/glyphic list|r."], id))
    end
end

--=========================================================================--
--  Favorites
--  A shortlist you curate yourself. It floats to the top of the language
--  dropdown and, once you've put anything in it, becomes what cycling walks
--  through. Seventy-odd tongues ship with the addon and most characters use a
--  handful, so this is the difference between the dropdown being a menu and
--  being a haystack.
--=========================================================================--

-- Favorites in the order you added them, minus any that no longer exist (a
-- custom language can be deleted while it is still in the list).
function ns.GetFavorites()
    migrateDB()
    local favs, out = GlyphicDB.favorites, {}
    for i = 1, #favs do
        if Language.IsValid(favs[i]) then out[#out + 1] = favs[i] end
    end
    return out
end

function ns.IsFavorite(id)
    migrateDB()
    local favs = GlyphicDB.favorites
    for i = 1, #favs do
        if favs[i] == id then return true end
    end
    return false
end

-- Returns the new state (true = now a favorite), or nil if `id` isn't a language.
function ns.ToggleFavorite(id)
    migrateDB()
    if not Language.IsValid(id) then return nil end
    local favs = GlyphicDB.favorites
    for i = 1, #favs do
        if favs[i] == id then
            table.remove(favs, i)
            if ns.OnSettingsChanged then ns.OnSettingsChanged() end
            return false
        end
    end
    favs[#favs + 1] = id
    if ns.OnSettingsChanged then ns.OnSettingsChanged() end
    return true
end

function ns.ClearFavorites()
    migrateDB()
    local n = #GlyphicDB.favorites
    wipe(GlyphicDB.favorites)
    if ns.OnSettingsChanged then ns.OnSettingsChanged() end
    return n
end

-- The languages you can quickly cycle between, as an ordered list of ids, with
-- whatever you're speaking now guaranteed present. That's your favorites if you
-- have any; otherwise anything you've marked Learned or made trainer progress
-- in, in registration order.
function ns.GetKnownLanguages()
    migrateDB()
    local db = GlyphicDB
    local seen, list = {}, {}
    local function add(id)
        if id and not seen[id] and Language.IsValid(id) then
            seen[id] = true
            list[#list + 1] = id
        end
    end

    -- With the favorites-only toggle on (the star on the floating bar), a
    -- curated list takes cycling over completely, so favorites are not filtered
    -- by what you've learned the way the fallback below is.
    local favs = ns.GetFavorites()
    if db.favOnly and #favs > 0 then
        for i = 1, #favs do
            add(favs[i])
        end
        add(db.language)
        return list
    end

    local langs = Language.GetLanguages()
    for i = 1, #langs do
        local id = langs[i].id
        local isLearned = db.learned and db.learned[id]
        local frac = 0
        if ns.Trainer and ns.Trainer.GetProgress then
            local ok, _, _, f = pcall(ns.Trainer.GetProgress, id)
            if ok and type(f) == "number" then frac = f end
        end
        if isLearned or frac > 0 then add(id) end
    end
    add(db.language) -- always include what you're currently speaking
    return list
end

--=========================================================================--
--  Custom languages
--=========================================================================--
-- Register every saved custom language into the engine. Called on load.
local function loadCustomLanguages()
    migrateDB()
    local defs = GlyphicDB.customLanguages or {}
    for id, def in pairs(defs) do
        if type(def) == "table" then
            def.id = def.id or id
            Language.RegisterCustom(def)
        end
    end
end

-- Ordered list of the player's custom languages, for the builder UI.
function ns.GetCustomLanguages()
    migrateDB()
    local out = {}
    for _, def in pairs(GlyphicDB.customLanguages or {}) do
        out[#out + 1] = { id = def.id, name = def.name or def.id }
    end
    table.sort(out, function(a, b) return (a.name or "") < (b.name or "") end)
    return out
end

-- Validate + register + persist a custom language. Returns ok, idOrError.
function ns.SaveCustomLanguage(def)
    migrateDB()
    local ok, idOrErr = Language.RegisterCustom(def)
    if not ok then return false, idOrErr end
    local id = idOrErr
    GlyphicDB.customLanguages[id] = {
        id = id,
        name = def.name,
        apostrophe = def.apostrophe,
        onsets = def.onsets,
        nuclei = def.nuclei,
        codas = def.codas,
    }
    if ns.InvalidatePassiveNames then ns.InvalidatePassiveNames() end
    if ns.OnSettingsChanged then ns.OnSettingsChanged() end
    return true, id
end

-- Remove a custom language. Falls back to the default tongue if it was active.
function ns.DeleteCustomLanguage(id)
    migrateDB()
    if not id or not Language.IsCustom(id) then return false end
    Language.UnregisterCustom(id)
    GlyphicDB.customLanguages[id] = nil
    if GlyphicDB.language == id then
        GlyphicDB.language = Language.DEFAULT
    end
    if ns.InvalidatePassiveNames then ns.InvalidatePassiveNames() end
    if ns.OnSettingsChanged then ns.OnSettingsChanged() end
    return true
end

-- Public API for power users / external files (transient; not persisted):
--   TonguesOfAzeroth_RegisterLanguage{ name = "Sylvan", nuclei = {...}, ... }
function TonguesOfAzeroth_RegisterLanguage(def)
    local ok, idOrErr = Language.RegisterCustom(def)
    if ok and ns.OnSettingsChanged then ns.OnSettingsChanged() end
    return ok, idOrErr
end

--=========================================================================--
--  Earned unlocks
--=========================================================================--
-- Things a challenge handed over by being finished, rather than settings. Kept
-- in the account table and not the character one, which is the only reason this
-- is a separate store at all: a run belongs to one character and is recorded on
-- it, but what the run *earned* would be a strange thing to take away from the
-- player for logging into somebody else.
--
-- Revealing rather than registering. Legendspeech and the Living Legend accent
-- are in the registries from load on every client, hidden; an unlock takes the
-- flag off. So nothing here can fail to find what it is unlocking, there is no
-- order to get wrong between this and the files that define them, and a profile
-- or a macro naming either one has always resolved.
local function accountDB()
    if type(_G.GlyphicAccountDB) ~= "table" then _G.GlyphicAccountDB = {} end
    local acct = _G.GlyphicAccountDB
    if type(acct.unlocked) ~= "table" then acct.unlocked = {} end
    if type(acct.unlocked.languages) ~= "table" then acct.unlocked.languages = {} end
    if type(acct.unlocked.accents) ~= "table" then acct.unlocked.accents = {} end
    return acct
end

-- Reads without creating. The account table is built lazily by whichever
-- feature writes to it first, and a question asked on every fluency reset is
-- not a reason to bring it into existence.
function ns.IsUnlocked(kind, id)
    if not id then return false end
    local acct = _G.GlyphicAccountDB
    local set = acct and acct.unlocked and acct.unlocked[kind or ""]
    return (type(set) == "table" and set[id]) and true or false
end

function ns.GrantUnlock(kind, id)
    if not id or not kind then return false end
    local acct = accountDB()
    if type(acct.unlocked[kind]) ~= "table" then return false end
    acct.unlocked[kind][id] = true
    ns.ApplyUnlocks()
    return true
end

-- Takes an unlock back and re-hides what it revealed. For the challenge's
-- debug commands only -- nothing in normal play ever removes a reward, and
-- there is deliberately no UI for this.
function ns.RevokeUnlock(kind, id)
    if not id or not kind then return false end
    local acct = _G.GlyphicAccountDB
    local set = acct and acct.unlocked and acct.unlocked[kind]
    if type(set) ~= "table" then return false end
    set[id] = nil
    if kind == "languages" and Language.Hide then Language.Hide(id) end
    if kind == "accents" and ns.Accent and ns.Accent.Hide then ns.Accent.Hide(id) end
    return true
end

-- Called at login and after a grant. Idempotent, because the second half of
-- "unlocked for good" is that it survives being applied again.
function ns.ApplyUnlocks()
    local acct = _G.GlyphicAccountDB
    local unlocked = acct and acct.unlocked
    if type(unlocked) ~= "table" then return end
    if type(unlocked.languages) == "table" and Language.Reveal then
        for id in pairs(unlocked.languages) do Language.Reveal(id) end
    end
    if type(unlocked.accents) == "table" and ns.Accent and ns.Accent.Reveal then
        for id in pairs(unlocked.accents) do ns.Accent.Reveal(id) end
    end
end

--=========================================================================--
--  Fluency control (shared by the Fluency slider, Make Fluent, Reset)
--  Fluency == speaking strength, so these change how you SOUND in a tongue.
--=========================================================================--
-- A challenge is a published arrangement of settings, and fluency is the one
-- number the whole run is measuring, so for the length of one it stops being
-- yours to set by hand. Checked here rather than at each button because the
-- slider, the two bulk buttons and the slash command are four doors into the
-- same room, and a lock on three of them is a lock on none.
--
-- Note this reads false during Challenge.Start, which wipes fluency before it
-- writes the run down. That ordering is deliberate and is what lets a
-- challenge begin from zero without having to make an exception for itself.
local function fluencyLocked()
    return (ns.Challenge and ns.Challenge.IsLocked("fluency")) and true or false
end

-- Set fluency to a 0-1 fraction (used by the per-language slider). Fluency only;
-- comprehension (the "learned" flag) is managed separately.
function ns.SetLanguageFluency(langId, frac)
    if not (langId and ns.Trainer and ns.Trainer.SetFluency) then return 0 end
    if fluencyLocked() then return 0 end
    migrateDB()
    local applied = ns.Trainer.SetFluency(langId, frac)
    if ns.RefreshFluencyIfShown then ns.RefreshFluencyIfShown() end
    return applied
end

-- Instantly become fully fluent: fluency 100% AND flag it fully understood, so
-- you both speak and read it. (The "Make Fluent" button, after confirmation.)
function ns.MakeLanguageFluent(langId)
    if not langId then return end
    if fluencyLocked() then return end
    migrateDB()
    if ns.Trainer and ns.Trainer.SetFluency then ns.Trainer.SetFluency(langId, 1) end
    GlyphicDB.learned = GlyphicDB.learned or {}
    GlyphicDB.learned[langId] = true
    if ns.RefreshFluencyIfShown then ns.RefreshFluencyIfShown() end
end

-- Set (or with nil, clear) the native dialect. The tongue you grew up speaking
-- is one you speak and read perfectly, so choosing it also makes you fluent in
-- it; leaving it at whatever the trainer had said meant an elf speaking her own
-- Darnassian came out half English. Skipped while a challenge holds fluency.
function ns.SetMotherTongue(langId)
    migrateDB()
    GlyphicDB.motherTongue = langId
    if langId then ns.MakeLanguageFluent(langId) end
    if ns.OnSettingsChanged then ns.OnSettingsChanged() end
end

-- Reset a language to 0%: wipe fluency, unlocked trainer words and the learned
-- flag, so it's as if you never knew it. (The "Reset" button, after confirm.)
function ns.ResetLanguageFluency(langId)
    if not langId then return end
    if fluencyLocked() then return end
    migrateDB()
    if ns.Trainer and ns.Trainer.ResetFluency then ns.Trainer.ResetFluency(langId) end
    if GlyphicDB.learned then GlyphicDB.learned[langId] = nil end
    if ns.RefreshFluencyIfShown then ns.RefreshFluencyIfShown() end
end

-- Bulk versions for the Learned panel's "Learn all" / "Reset all" buttons. We loop
-- the primary languages (sub-languages share a parent's fluency) and refresh once.
function ns.MakeAllFluent()
    if fluencyLocked() then return end
    migrateDB()
    local langs = (Language.GetPrimaryLanguages and Language.GetPrimaryLanguages()) or {}
    GlyphicDB.learned = GlyphicDB.learned or {}
    for i = 1, #langs do
        local id = langs[i].id
        if ns.Trainer and ns.Trainer.SetFluency then ns.Trainer.SetFluency(id, 1) end
        GlyphicDB.learned[id] = true
    end
    if ns.RefreshFluencyIfShown then ns.RefreshFluencyIfShown() end
end

function ns.ResetAllFluency()
    if fluencyLocked() then return end
    migrateDB()
    local langs = (Language.GetPrimaryLanguages and Language.GetPrimaryLanguages()) or {}
    for i = 1, #langs do
        local id = langs[i].id
        -- An earned tongue is not a learned one and this must not touch it.
        -- Legendspeech cannot be re-learned -- no quest teaches it and the
        -- trainer has no words for it -- so wiping it here would destroy a
        -- reward permanently, and the button that did it says "reset all
        -- fluency", which nobody reads as "give back the thing you won".
        -- It was invisible before the reward existed, too: the list is the
        -- visible primaries, so a hidden tongue was never in it.
        if not ns.IsUnlocked("languages", id) then
            if ns.Trainer and ns.Trainer.ResetFluency then ns.Trainer.ResetFluency(id) end
            if GlyphicDB.learned then GlyphicDB.learned[id] = nil end
        end
    end
    if ns.RefreshFluencyIfShown then ns.RefreshFluencyIfShown() end
end

-- Build a copy-safe share code for a saved custom language.
function ns.ExportCustomLanguage(id)
    migrateDB()
    local def = GlyphicDB.customLanguages and GlyphicDB.customLanguages[id]
    if not def then return nil end
    return Language.ExportShareString(def)
end

-- Import a share code: validate, register and persist it. Returns ok, idOrError.
function ns.ImportCustomLanguage(code)
    local def, err = Language.ImportShareString(code)
    if not def then return false, err or L["invalid code"] end
    return ns.SaveCustomLanguage(def)
end

-- Send a custom language to another addon user over the hidden addon channel.
-- target nil => broadcast to your raid/party. Returns ok, message.
function ns.ShareCustomLanguage(id, target)
    migrateDB()
    if not Language.IsCustom(id) then return false, L["Only your own custom languages can be shared."] end
    local code = ns.ExportCustomLanguage(id)
    if not code then return false, L["Could not build a share code."] end
    if not Compat.canSendAddonMessage then return false, L["Addon messaging isn't available on this client."] end

    local msg = LANG_SHARE_TAG .. code
    if #msg > MAX_ADDON_PAYLOAD then
        return false, L["This language is too big to send in-game -- share the copy/paste code instead."]
    end

    if target and target ~= "" then
        Compat.SendAddonMessage(ADDON_PREFIX, msg, "WHISPER", target)
        return true, string.format(L["Sent %s to %s."], Language.GetLanguageName(id), target)
    elseif Compat.InRaid() then
        Compat.SendAddonMessage(ADDON_PREFIX, msg, "RAID")
        return true, string.format(L["Shared %s with your raid."], Language.GetLanguageName(id))
    elseif Compat.InParty() then
        Compat.SendAddonMessage(ADDON_PREFIX, msg, "PARTY")
        return true, string.format(L["Shared %s with your party."], Language.GetLanguageName(id))
    end
    return false, L["Target a player or join a group to share in-game (or use the copy/paste code)."]
end

-- Cycle the spoken language among your known languages. dir = 1 (next) or -1.
-- Cycling is silent: it fires on the minimap scroll wheel, the floating widget,
-- and /glyphic next|prev, so printing every switch floods chat. The active language
-- is already reflected on the widget / minimap tooltip.
function ns.CycleLanguage(dir)
    local list = ns.GetKnownLanguages()
    if #list <= 1 then return end
    dir = dir or 1
    local cur = GlyphicDB.language
    local idx = 1
    for i = 1, #list do
        if list[i] == cur then idx = i break end
    end
    idx = idx + dir
    if idx > #list then idx = 1 elseif idx < 1 then idx = #list end
    setLanguage(list[idx], true)
end

local function listLearned()
    migrateDB()
    Print(L["learned languages:"])
    local langs = Language.GetLanguages()
    local any = false
    for i = 1, #langs do
        if ns.UnderstandsLanguage(langs[i].id) then
            any = true
            -- A dialect you can read because you learned its parent is said to
            -- be exactly that, rather than appearing beside it as though it
            -- were ticked separately -- which would make the list look wrong
            -- to anyone who went looking for the box they never ticked.
            local via = ""
            if not GlyphicDB.learned[langs[i].id] then
                local parent = Language.ParentOf and Language.ParentOf(langs[i].id)
                if parent and GlyphicDB.learned[parent] then
                    via = " |cff808080" .. string.format(L["(through %s)"], Language.GetLanguageName(parent)) .. "|r"
                else
                    via = " |cff808080" .. L["(fluent)"] .. "|r"
                end
            end
            Print("  |cff00ff00" .. langs[i].name .. "|r" .. via)
        end
    end
    if not any then
        Print(L["  |cffff0000(none)|r - check languages under /glyphic -> Languages"])
    end
end

local function listFavorites()
    local favs = ns.GetFavorites()
    if #favs == 0 then
        Print(L["no favorites yet. |cffffff00/glyphic fav|r stars the language you're speaking,"])
        Print(L["or right-click any row in the language dropdown."])
        return
    end
    Print(L["favorites (what |cffffff00/glyphic next|r cycles through):"])
    for i = 1, #favs do
        Print("  |cffffd100*|r " .. Language.GetLanguageName(favs[i]) .. " |cff808080(" .. favs[i] .. ")|r")
    end
end

-- /glyphic fav            -> toggle the language you're currently speaking
-- /glyphic fav <id>       -> toggle that language
-- /glyphic fav list       -> show the list
-- /glyphic fav off|clear  -> empty the list
local function favoriteCommand(rest)
    migrateDB()
    rest = string.lower(rest or ""):gsub("^%s+", ""):gsub("%s+$", "")

    if rest == "list" then
        listFavorites()
        return
    end
    if rest == "off" or rest == "clear" or rest == "none" then
        local n = ns.ClearFavorites()
        Print(string.format(n == 1
            and L["cleared %d favorite. |cffffff00/glyphic next|r is back to cycling your learned languages."]
            or L["cleared %d favorites. |cffffff00/glyphic next|r is back to cycling your learned languages."], n))
        return
    end

    local id = (rest ~= "" and rest) or GlyphicDB.language
    local state = ns.ToggleFavorite(id)
    if state == nil then
        Print(string.format(L["Unknown language '|cffff0000%s|r'. Use |cffffff00/glyphic list|r."], id))
    elseif state then
        Print("|cffffd100*|r " .. string.format(L["%s added to favorites."], Language.GetLanguageName(id)))
    else
        Print(string.format(L["%s removed from favorites."], Language.GetLanguageName(id)))
    end
end

-- /glyphic cast ...  The panel is where this feature is really driven from (and the
-- keybinding is the quickest route into it), so these cover the things worth
-- having without one: the on/off switch, a look at what a spell will say, and
-- an answer to "why did nothing happen just now".
local function castCommand(rest)
    local Casts = ns.Casts
    if not Casts then
        Print(L["audible phrases are unavailable (Casts.lua did not load)."])
        return
    end
    migrateDB()
    local c = GlyphicDB.casts
    local sub, arg = (rest or ""):match("^(%S*)%s*(.-)$")
    sub = string.lower(sub or "")

    if sub == "on" or sub == "off" then
        c.enabled = (sub == "on")
        Print(c.enabled and L["spell phrases: |cff00ff00on|r"] or L["spell phrases: |cffff0000off|r"])
    elseif sub == "" or sub == "config" or sub == "ui" then
        if ns.OpenCastConfig then ns.OpenCastConfig() end
    elseif sub == "pets" then
        c.pets = not c.pets
        Print(c.pets and L["pet phrases: |cff00ff00on|r"] or L["pet phrases: |cffff0000off|r"])
    elseif sub == "emotes" then
        local a = string.lower(arg or "")
        if a == "on" then c.emotes = true
        elseif a == "off" then c.emotes = false
        elseif tonumber(a) then
            c.emoteChance = math.max(0, math.min(100, math.floor(tonumber(a) + 0.5)))
        else c.emotes = not c.emotes end
        Print(string.format(c.emotes and L["emote phrases: |cff00ff00on|r, chance |cffffff00%d%%|r"]
            or L["emote phrases: |cffff0000off|r, chance |cffffff00%d%%|r"],
            c.emoteChance or CAST_DEFAULTS.emoteChance))
    elseif sub == "chance" then
        local n = tonumber(arg)
        if n then
            c.chance = math.max(0, math.min(100, math.floor(n + 0.5)))
            Print(string.format(L["spell phrase chance: |cffffff00%d%%|r"], c.chance))
        else
            Print(string.format(L["spell phrase chance is |cffffff00%d%%|r (usage: /glyphic cast chance 0-100)"],
                c.chance or CAST_DEFAULTS.chance))
        end
    elseif sub == "list" then
        local keys = Casts.GetKeys()
        if #keys == 0 then
            Print(L["no spells have phrases yet -- pick a spell in Audible Phrases and write one."])
            return
        end
        Print(L["spells with phrases:"])
        for _, key in ipairs(keys) do
            local n = #Casts.GetPhrases(key)
            Print(string.format(n == 1 and L["  |cffffff00%s|r - %d phrase%s"]
                    or L["  |cffffff00%s|r - %d phrases%s"],
                Casts.DisplayName(key), n,
                Casts.IsMuted(key) and L[" |cff808080(muted)|r"] or ""))
        end
    elseif sub == "test" then
        -- Shows what a spell would say, without sending anything. Defaults to
        -- the spell under the cursor, so hovering a bar and typing this works.
        local name = arg
        if name == "" then
            name = Casts.SpellUnderMouse()
            if not name then
                Print(L["usage: /glyphic cast test <spell name>  (or hover it on your bars first)"])
                return
            end
        end
        local key = Casts.EmoteKey(name) or Casts.Key(name)
        local phrases = key and Casts.GetPhrases(key) or {}
        if #phrases == 0 then
            Print(string.format(L["no phrases for |cffffff00%s|r."], tostring(name)))
            return
        end
        Print(string.format(L["|cffffff00%s|r would say one of:"], Casts.DisplayName(key)))
        for _, phrase in ipairs(phrases) do
            local line = Casts.Preview(phrase.text, Casts.DisplayName(key))
            Print(string.format("  [%d] %s", phrase.weight, line or phrase.text))
        end
    elseif sub == "status" then
        --@l10n-off@ diagnostics stay English: players paste them into bug reports.
        Print("spell phrases: " .. (c.enabled and "|cff00ff00on|r" or "|cffff0000off|r")
            .. ", pets " .. (c.pets and "on" or "off")
            .. ", chance " .. (c.chance or CAST_DEFAULTS.chance) .. "%"
            .. ", pauses " .. (c.gap or CAST_DEFAULTS.gap) .. "s / "
            .. (c.spellGap or CAST_DEFAULTS.spellGap) .. "s")
        Print("emote phrases: " .. (c.emotes and "|cff00ff00on|r" or "|cffff0000off|r")
            .. ", chance " .. (c.emoteChance or CAST_DEFAULTS.emoteChance) .. "%"
            .. (Casts.LastEmote() and (", last emote seen " .. Casts.LastEmote()) or ", no emote seen yet"))
        local blocked = Casts.BlockedReason()
        if blocked then
            Print("right now lines stay with you: " .. blocked .. ".")
        else
            Print("right now lines would go out as emotes.")
        end
        Print(string.format("%d spell(s) have phrases.", #Casts.GetKeys()))
        --@l10n-on@
    else
        Print(L["usage: /glyphic cast [on|off|pets|chance <0-100>|emotes [on|off|0-100]|list|test [spell]|status]"])
    end
end

-- /glyphic voice. There is nothing to install and nothing to assemble any more, and
-- no switch either: a phrase is silent until a recording is pinned to it, so
-- pinning is the only yes there has ever needed to be. What is left is a count
-- of what the catalogue holds against what this client could actually sound.
-- Those two numbers differ -- the catalogue is built from one build of the game
-- and a player on another may be missing files -- and that gap is the only
-- failure worth reporting.
--@l10n-off@ diagnostics stay English: players paste them into bug reports.
local function voiceCommand(rest)
    local Voice = ns.Voice
    if not Voice then
        Print("voice is unavailable (Voice.lua did not load).")
        return
    end
    migrateDB()
    local sub, arg = (rest or ""):match("^(%S*)%s*(.-)$")
    sub = string.lower(sub or "")

    if sub == "test" then
        local id = tonumber(arg)
        if not id then
            Print("usage: /glyphic voice test <fileDataId>")
            Print("ids come from the Browse button on the Audible Phrases page.")
            return
        end
        Print(Voice.PlayGame(id, "audition") and ("played |cffffff00" .. id .. "|r.")
            or ("|cffff0000" .. id .. "|r would not play -- this client may not carry that file."))
    else
        local d = Voice.Describe()
        Print("phrase voice lines: " .. (d.enabled and "|cff00ff00on|r" or "|cffff0000off|r"))
        Print(string.format("%d line(s) from the game are catalogued.", d.catalogue))
        -- Counted apart rather than summed. A single "played" number cannot
        -- answer the only question anybody asks it, because the play button
        -- lands in it too.
        local s = d.stats
        Print(string.format("this session: |cffffff00%d|r from your own casts, %d from the play"
            .. " button, %d from other players.", s.played, s.auditioned, s.fromOthers))

        -- The ways to end up silent, in the order the chain breaks, each named
        -- separately. Printed only when it has something to say, so a working
        -- setup stops here.
        if s.emotes == 0 then
            Print("|cffff8000no emote has reached the addon at all this session.|r")
        end
        if s.secret > 0 then
            Print(string.format("|cffff0000%d emote(s) arrived in a form this client will not let"
                .. " addons read.|r", s.secret))
        end
        if s.nameless > 0 then
            Print(string.format("|cffff0000%d emote(s) arrived without a sender to match.|r",
                s.nameless))
        end
        if s.emotes > 0 and s.mine == 0 then
            Print(string.format("|cffff8000%d emote(s) arrived and none were recognised as"
                .. " yours.|r", s.emotes))
            if d.lastStranger then
                Print("  the last one came from |cffffff00"
                    .. tostring(d.lastStranger.sender) .. "|r.")
            end
            -- Every name the client answers to, so a sender that matches none
            -- of them can be seen rather than deduced.
            local names = {}
            for name in pairs(ns.SelfNames()) do names[#names + 1] = name end
            table.sort(names)
            Print("  this client knows you as |cffffff00"
                .. (table.concat(names, "|r, |cffffff00")) .. "|r.")
        end
        if s.heard > 0 and s.played == 0 then
            Print(string.format("|cffff8000%d of your own emote(s) arrived and none of them"
                .. " made a sound.|r", s.heard))
        end
        if s.unpinned > 0 then
            Print(string.format("%d of your emote(s) came from a phrase with nothing pinned to it.",
                s.unpinned))
        end
        if s.unmapped > 0 then
            Print(string.format("|cffff0000%d pin(s) did not name a recording at all.|r", s.unmapped))
        end
        if s.missing > 0 then
            Print(string.format("|cffff0000%d pinned line(s) named a recording this client does not"
                .. " carry.|r", s.missing))
        end
        if s.rewritten > 0 then
            Print(string.format("|cffff0000%d emote(s) came back worded differently than they went"
                .. " out,|r", s.rewritten))
            Print("|cffff0000so the pin could not be matched to them. Another chat addon is most|r")
            Print("|cffff0000likely rewriting the line. The last pair:|r")
            Print("  sent:    |cffffff00" .. tostring(d.lastRewrite and d.lastRewrite.sent) .. "|r")
            Print("  arrived: |cffffff00" .. tostring(d.lastRewrite and d.lastRewrite.arrived) .. "|r")
        end
        if s.aloneUnplaced > 0 then
            Print(string.format("|cffff8000%d spell line(s) came over your group from someone the"
                .. " group list does not name.|r", s.aloneUnplaced))
            local u = d.lastUnplaced
            if u then
                Print("  the last came from |cffffff00" .. tostring(u.sender)
                    .. "|r; the group answers to |cffffff00"
                    .. (#u.group > 0 and table.concat(u.group, "|r, |cffffff00") or "nobody") .. "|r.")
            end
        end
        if s.aloneFar > 0 then
            Print(string.format("%d spell line(s) came from a groupmate too far away to see.",
                s.aloneFar))
        end
        if #d.hearing == 0 then
            Print("you are not listening for |cffffff00anyone else's|r pinned lines.")
        else
            Print("you hear pinned lines from |cffffff00" .. table.concat(d.hearing, ", ")
                .. "|r -- and only when their emote reaches you.")
        end
        if not d.canHearNearby then
            Print("|cff808080this version of the game only lets addons reach players you are"
                .. " grouped or guilded with, so a stranger's line cannot arrive at all.|r")
        end
        Print("a phrase stays silent until you pin a line to it -- open the Spoken")
        Print("Phrases page and use |cffffff00Browse voice lines|r on the line you want.")
        Print("usage: /glyphic voice [test <fileDataId>]")
    end
end
--@l10n-on@

local function parseLangStrengthText(input, defaultLang, defaultStrength)
    input = input or ""
    if input == "" then return defaultLang, defaultStrength, "" end

    local first, rest = input:match("^(%S+)%s+(.+)$")
    if first and Language.IsValid(string.lower(first)) then
        local langId = string.lower(first)
        local strength, text = rest:match("^(%d+)%s+(.+)$")
        if strength then
            return langId, math.max(0, math.min(100, tonumber(strength))), text
        end
        return langId, defaultStrength, rest
    end

    local strength, text = input:match("^(%d+)%s+(.+)$")
    if strength then
        return defaultLang, math.max(0, math.min(100, tonumber(strength))), text
    end

    return defaultLang, defaultStrength, input
end

--@l10n-off@ test commands: their output is read back in bug reports.
local function showDecodeResult(original, decoded, langId, langName, inferredStrength)
    local reencoded = Language.TranslateText(decoded, inferredStrength or 100, langId, false)
    local ok = reencoded == original
    Print("decode (" .. langName .. ", strength |cffffff00" .. (inferredStrength or 0) .. "%|r, |cff00ff00cached|r):")
    Print("  translated: |cffcccccc\"" .. original .. "\"|r")
    Print("  decoded:    |cffffffff\"" .. decoded .. "\"|r")
    Print("  re-encode:  " .. (ok and "|cff00ff00OK|r" or "|cffff0000MISMATCH|r"))
    showDecode("Test", original, decoded, langId, langName)
end
--@l10n-on@

--=========================================================================--
--  /glyphic challenge
--=========================================================================--
-- Reads the run back rather than offering to start one from here. Starting
-- wipes every language on the character, and that is not a thing a mistyped
-- line should be able to do -- the panel asks first, and this points at it.
local function challengeCommand(rest)
    local C = ns.Challenge
    if not C then
        Print(L["challenges are not loaded."])
        return
    end
    local arg = string.lower(rest or "")
    local run = C.Current()

    if arg == "abandon" or arg == "quit" or arg == "stop" then
        if not run then
            Print(L["no challenge is running on this character."])
            return
        end
        if ns.ConfirmChallengeAbandon then
            ns.ConfirmChallengeAbandon()
        else
            C.Abandon()
            Print(L["challenge abandoned. Your settings are back as they were, "
                .. "and you keep every word you learned."])
        end
        return
    end

    -- Undocumented debug verbs. See the debug section at the foot of
    -- Challenge.lua for why they exist; the short version is that observing
    -- this feature honestly costs a fresh character and sixty levels per data
    -- point. Matched before the usage check so they never reach it.
    local verb, param = arg:match("^(%S+)%s*(.*)$")
    --@l10n-off@ undocumented debug verbs.
    if verb == "debug" then
        local sub, value = (param or ""):match("^(%S*)%s*(.*)$")

        if sub == "" or sub == "status" then
            local lines = C.DebugReport()
            for i = 1, #lines do Print(lines[i]) end

        elseif sub == "start" then
            local tier = (value ~= "" and value) or "mythic"
            if not C.Difficulty(C.DEFAULT, tier) then
                Print("no such tier: " .. tier .. ". Try easy, medium, hard or mythic.")
                return
            end
            local ok, why = C.DebugStart(tier)
            if ok then
                Print("|cffff8080debug|r: started " .. tier
                    .. ", requirements bypassed. The run is marked as a debug run.")
            else
                Print("|cffff0000could not start:|r " .. tostring(why))
            end

        elseif sub == "progress" then
            local n = tonumber(value)
            if not n then
                Print("Usage: /glyphic challenge debug progress <0-100>")
                return
            end
            local got, why = C.DebugSetProgress(math.max(0, math.min(100, n)) / 100)
            if got then
                Print("|cffff8080debug|r: faction progress now |cffffff00"
                    .. math.floor(got * 100 + 0.5) .. "%|r, native dialect at |cffffff00"
                    .. math.floor((C.MotherStrength() or 100) + 0.5) .. "%|r.")
            else
                Print("|cffff0000could not set progress:|r " .. tostring(why))
            end

        elseif sub == "finish" then
            local ok = C.DebugFinish()
            if not ok then
                Print("|cffff0000could not finish:|r no run, or it is voided. "
                    .. "A voided run does not pay out -- abandon and start again.")
            end

        elseif sub == "relock" then
            local given = C.DebugRelock()
            Print("|cffff8080debug|r: took back "
                .. ((#given > 0) and table.concat(given, ", ") or "nothing")
                .. ". Both are hidden again.")

        else
            Print("|cffff8080debug|r verbs: |cffffff00status|r, "
                .. "|cffffff00start <tier>|r, |cffffff00progress <0-100>|r, "
                .. "|cffffff00finish|r, |cffffff00relock|r.")
        end
        return
    end
    --@l10n-on@

    if arg ~= "" and arg ~= "status" then
        Print(L["Usage: |cffffff00/glyphic challenge|r or "
            .. "|cffffff00/glyphic challenge abandon|r."])
        return
    end

    if not run then
        Print(L["no challenge is running. Open |cffffd200Challenges|r on the "
            .. "options panel to start one."])
        if ns.OpenChallengeConfig then ns.OpenChallengeConfig() end
        return
    end

    local record = C.Record()
    Print(string.format(L["|cffffd200%s|r on |cffffff00%s|r, started %s at level %s."],
        record.name, tostring(record.difficulty),
        record.startedAt ~= "" and record.startedAt or L["a while ago"],
        tostring(record.startLevel or "?")))
    Print("  " .. string.format(record.quests == 1
            and L["level |cffffff00%s|r, |cffffff00%d|r quest finished."]
            or L["level |cffffff00%s|r, |cffffff00%d|r quests finished."],
        tostring(record.level or "?"), record.quests))
    if #record.tongues == 0 then
        Print(L["  |cff808080no tongue has taught you anything yet.|r"])
    else
        for i = 1, #record.tongues do
            local t = record.tongues[i]
            Print("  " .. t.name .. " |cffffff00" .. t.percent .. "%|r")
        end
    end
    if record.broken then
        Print("  |cffff4040" .. C.BrokenText() .. "|r")
    end
end

--@l10n-off@ test commands: their output is read back in bug reports.
local function testDecode(input)
    migrateDB()
    local langId, text = input:match("^(%S+)%s+(.+)$")
    if langId and Language.IsValid(string.lower(langId)) and text then
        langId = string.lower(langId)
        local decoded, inferredStrength = Language.TryDecode(text, langId)
        if decoded then
            showDecodeResult(text, decoded, langId, Language.GetLanguageName(langId), inferredStrength)
        else
            Print("could not decode as |cffffff00" .. Language.GetLanguageName(langId) .. "|r.")
            Print("No cached mapping for that line. Run |cffffff00/glyphic roundtrip " .. langId .. " <english>|r first,")
            Print("or hear it from another Glyphic user in party/raid/guild/whisper.")
        end
        return
    end

    text = input
    if text == "" then
        Print("usage: /glyphic decode [lang] <translated text>")
        Print("  example: /glyphic decode dwarven red hor gor loch")
        return
    end

    local decoded, inferredStrength, bestLangId, bestLangName = tryDecodeMessage(text, nil, true)
    if decoded then
        showDecodeResult(text, decoded, bestLangId, bestLangName, inferredStrength)
    else
        Print("could not decode. Specify a language: |cffffff00/glyphic decode dwarven <text>|r")
        Print("Decode needs a cached mapping from |cffffff00/glyphic roundtrip|r or another Glyphic user.")
        Print("Or check a learned language is enabled: |cffffff00/glyphic learned|r")
    end
end

local function testEncode(input)
    migrateDB()
    local langId, strength, text = parseLangStrengthText(input, GlyphicDB.language, getStrength())
    if text == "" then
        Print("usage: /glyphic encode [lang] [strength] <english text>")
        Print("  example: /glyphic encode dwarven 100 help us all friend")
        return
    end

    local encoded = Language.TranslateText(text, strength, langId)
    Print("encode (|cffffff00" .. Language.GetLanguageName(langId) .. "|r, strength |cffffff00" .. strength .. "%|r):")
    Print("  english:    |cffffffff\"" .. text .. "\"|r")
    Print("  translated: |cffcccccc\"" .. encoded .. "\"|r")
    Print("Try |cffffff00/glyphic decode " .. langId .. " " .. encoded .. "|r")
end

local function testRoundtrip(input)
    migrateDB()
    local langId, strength, text = parseLangStrengthText(input, GlyphicDB.language, getStrength())
    if text == "" then
        Print("usage: /glyphic roundtrip [lang] [strength] <english text>")
        Print("  example: /glyphic roundtrip dwarven 100 help us all friend")
        return
    end

    local encoded = Language.TranslateText(text, strength, langId)
    local decoded, inferredStrength = Language.TryDecode(encoded, langId, strength)
    local langName = Language.GetLanguageName(langId)

    Print("roundtrip (|cffffff00" .. langName .. "|r, strength |cffffff00" .. strength .. "%|r):")
    Print("  1. english:    |cffffffff\"" .. text .. "\"|r")
    Print("  2. translated: |cffcccccc\"" .. encoded .. "\"|r")

    if not decoded then
        Print("  3. |cffff0000decode failed|r")
        Print("Copy step 2 and run: |cffffff00/glyphic decode " .. langId .. " " .. encoded .. "|r")
        return
    end

    local reencoded = Language.TranslateText(decoded, inferredStrength or strength, langId)
    local encodeOk = reencoded == encoded
    local textOk = string.lower(decoded) == string.lower(text)

    Print("  3. decoded:    |cffffffff\"" .. decoded .. "\"|r (inferred strength |cffffff00" .. (inferredStrength or 0) .. "%|r)")
    Print("  4. re-encode:  " .. (encodeOk and "|cff00ff00OK|r" or "|cffff0000MISMATCH|r")
        .. "  english match: " .. (textOk and "|cff00ff00YES|r" or "|cffff0000NO|r"))
    if not textOk then
        Print("  |cffff0000unexpected: roundtrip should always match with cache|r")
    end
end

--@l10n-off@ diagnostics stay English: players paste them into bug reports.
local function debugReport()
    migrateDB()
    local db = GlyphicDB
    local a = db.accent or {}
    local getMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local ver = (getMeta and getMeta(ADDON, "Version")) or "?"

    Print("|cff8000ff--- diagnostics ---|r")
    Print(("version |cffffff00%s|r  modules: Language=%s Accent=%s Compat=%s")
        :format(ver, tostring(ns.Language ~= nil), tostring(ns.Accent ~= nil), tostring(ns.Compat ~= nil)))
    if usesPreSendPipeline() then
        -- On Midnight and Forever we intentionally do NOT overwrite the global (doing
        -- so taints protected UI); typed chat is handled by the pre-send event below.
        Print("send path=|cff00ff00pre-send event|r (global SendChatMessage left untouched -- taint-safe)")
    else
        Print(("hook installed=|cffffff00%s|r  global is ours=%s")
            :format(tostring(hookInstalled),
                (SendChatMessage == ourSendHook) and "|cff00ff00YES|r" or "|cffff0000NO (clobbered!)|r"))
    end
    Print(("SendChatMessage seen=|cffffff00%d|r time(s) this session")
        :format(sendHookCount))
    Print(("pre-send hook=%s  in combat=%s")
        :format(preSendRegistered and "|cff00ff00REGISTERED|r" or "|cffff8800n/a (older client)|r",
            (InCombatLockdown and InCombatLockdown()) and "|cffff0000YES (chat edits paused)|r" or "|cff00ff00no|r"))
    do
        local hasYapper = type(_G.YapperAPI) == "table"
        Print(("Yapper=%s  our filter=%s")
            :format(hasYapper and "|cff00ff00detected|r" or "|cff888888not present|r",
                yapperFilterHandle and "|cff00ff00REGISTERED|r" or (hasYapper and "|cffff0000NO|r" or "|cff888888n/a|r")))
    end
    Print(("in character=%s  fluency=|cffffff00%d%%|r  lang=|cffffff00%s|r")
        :format(db.inCharacter and "|cff00ff00YES|r" or "|cffff0000NO|r",
            getStrength(), tostring(db.language)))
    Print(("accent=|cffffff00%s|r  strength=|cffffff00%d%%|r")
        :format(tostring(a.id), a.strength or 0))
    Print("SAY channel enabled=" .. (ns.IsChannelEnabled("SAY") and "|cff00ff00YES|r" or "|cffff0000NO|r"))

    -- The incoming half. Everything above this is about what leaves your
    -- keyboard, which is the half that was easy to diagnose because you can
    -- read the result yourself. Full immersion is the other direction and it
    -- depends on two things the client decides and neither of which is
    -- visible: whether it hands over a numeric language at all, and whether
    -- it understands that language well enough to have translated the line
    -- first. When the answer to either is no, the feature does nothing and
    -- the chat window looks exactly as it does when the setting is off.
    Print("|cff8000ff--- incoming (full immersion) ---|r")
    Print("full immersion=" .. (db.fullImmersion and "|cff00ff00ON|r" or "|cffff0000OFF|r"))
    do
        local n = (type(GetNumLanguages) == "function") and GetNumLanguages() or nil
        Print(("client language list: GetNumLanguages()=|cffffff00%s|r")
            :format(tostring(n)))
        local numbered = 0
        for i = 1, (tonumber(n) or 0) do
            local lname, lid = GetLanguageByIndex(i)
            if type(lid) == "number" then numbered = numbered + 1 end
            Print(("  [%d] %s  id=%s%s"):format(i, tostring(lname),
                (type(lid) == "number") and ("|cff00ff00" .. lid .. "|r")
                    or ("|cffff0000" .. tostring(lid) .. " (not a number)|r"),
                (type(lid) == "number") and "" or " -- cannot be matched"))
        end
        -- The failure the code comments warn about, stated out loud: a list
        -- with no numbers in it leaves the set empty, the set reads as
        -- "understands nothing", and nothing is ever re-garbled.
        if numbered == 0 then
            Print("|cffff0000the client gave no language numbers -- full immersion "
                .. "cannot work, and this is why|r")
        end
    end
    do
        local lines = ns.RecentIncoming and ns.RecentIncoming() or {}
        Print(("last %d incoming line(s):"):format(#lines))
        if #lines == 0 then
            Print("  |cff888888nothing yet -- stand near someone and have them /say something|r")
        end
        for i = 1, #lines do
            local e = lines[i]
            Print(("  %-8s %-12s lang=%q id=%s%s known=%s channel=%s -> %s")
                :format(e.chatType, e.sender, tostring(e.langName),
                    tostring(e.blizzId),
                    e.lentId and ("|cffffff00 (read as " .. e.lentId .. ")|r") or "",
                    e.known and "|cff00ff00yes|r" or "|cffff0000no|r",
                    e.enabled and "|cff00ff00on|r" or "|cffff0000OFF|r",
                    e.rewritten and "|cff00ff00GARBLED|r" or "|cffff8800left alone|r"))
        end
    end

    -- Live engine test (bypasses the send hook so we can tell whether the
    -- problem is the hook not firing vs. the translation/accent engine itself).
    local sample = "hello my friend we attack at dawn"
    Print("sample:    |cffffffff\"" .. sample .. "\"|r")
    local enc = Language.TranslateText(sample, getStrength(), db.language, false)
    Print("translate: |cffcccccc\"" .. enc .. "\"|r "
        .. ((enc ~= sample) and "|cff00ff00(changed)|r" or "|cffff0000(unchanged)|r"))
    if ns.Accent then
        local ok, acc = pcall(ns.Accent.Apply, sample, a.id, a.strength or 100, a.emotes)
        if ok then
            Print("accent:    |cffcccccc\"" .. tostring(acc) .. "\"|r "
                .. ((acc ~= sample) and "|cff00ff00(changed)|r" or "|cffff0000(unchanged)|r"))
        else
            Print("accent:    |cffff0000error: " .. tostring(acc) .. "|r")
        end
    end
    -- What a SAY line would actually come out as. The two transforms compose
    -- now, so this shows the composed result rather than which one won -- the
    -- old "path=language|accent" line existed only to explain why a configured
    -- accent silently did nothing, which can no longer happen.
    do
        local translating = db.inCharacter
            and (getStrength() > 0 or motherTongue() ~= nil)
            and ns.IsChannelEnabled("SAY")
        local accenting = accentAppliesTo("SAY")
        local composed = sample
        if translating then
            local marked, marks = Language.TranslateMarked(sample, getStrength(), db.language,
                motherTongue(), motherStrength(), carrierTongue(), db.keepWords)
            if marks then
                local body = marked
                -- `false` = not a real utterance, so debugging never consumes
                -- the interjection your next real line would have got.
                if accenting then body = applyAccent(body, false) end
                composed = Language.RestoreMarked(body, marks)
            else
                composed = marked or sample
                if accenting then composed = applyAccent(composed, false) end
            end
        elseif accenting then
            composed = applyAccent(sample, false)
        end
        Print("SAY out:   |cffcccccc\"" .. composed .. "\"|r")
        Print("SAY using=" .. ((translating and "|cff00ff00language|r" or "|cff808080language:off|r"))
            .. " + " .. ((accenting and "|cff00ff00accent|r" or "|cff808080accent:off|r"))
            .. ((composed == sample) and "  |cffff0000(sent exactly as typed)|r" or ""))
    end
    Print("On Midnight and Forever, typed chat uses the pre-send hook (not")
    Print("SendChatMessage, so seen=0 is normal). Chat edits pause in combat by design.")
end
--@l10n-on@

local function usage()
    Print(L["commands (also |cffffff00/tongues|r):"])
    Print(L["  |cffffff00/glyphic|r  - open the config panel"])
    Print(L["  |cffffff00/glyphic on|off|r  - speak in character / out of character"])
    Print(L["  |cffffff00/glyphic ic|r  - toggle in character (same as the keybind and the bar)"])
    Print(L["  |cffffff00/glyphic lang <id>|r  - set language (see /glyphic list)"])
    Print(L["  |cffffff00/glyphic accent <id|off>|r  - set your accent (see /glyphic accent list)"])
    Print(L["  |cffffff00/glyphic next|r / |cffffff00prev|r  - cycle your favorites (or learned languages)"])
    Print(L["  |cffffff00/glyphic fav [id]|r  - favorite/unfavorite a language (no id = the current one)"])
    Print(L["  |cffffff00/glyphic fav list|off|r  - show or clear your favorites"])
    Print(L["  |cffffff00/glyphic favonly [on|off]|r  - cycle only favorites (the star on the bar)"])
    Print(L["  |cffffff00/glyphic list|r  - list available languages"])
    Print(L["  |cffffff00/glyphic learned|r  - list languages you understand"])
    Print(L["  |cffffff00/glyphic custom|r  - create your own language"])
    Print(L["  |cffffff00/glyphic import <code>|r  - add a shared language from a code"])
    Print(L["  |cffffff00/glyphic export [name]|r  - get a shareable code for a custom language"])
    Print(L["  |cffffff00/glyphic share [player]|r  - send your custom language to a target/group"])
    Print(L["  |cffffff00/glyphic decode [lang] <text>|r  - decode translated text back to english"])
    Print(L["  |cffffff00/glyphic encode [lang] [strength] <text>|r  - preview translation output"])
    Print(L["  |cffffff00/glyphic roundtrip [lang] [strength] <text>|r  - encode then decode (self-test)"])
    Print(L["  |cffffff00/glyphic fluency <0-100>|r  - set your fluency (= how you speak it) in the current language"])
    Print(L["  |cffffff00/glyphic color [lang] [hex]|r  - per-language chat colors (|cffffff00/glyphic color|r for options)"])
    Print(L["  |cffffff00/glyphic names [on|off|color|clear]|r  - leave player names readable in your speech"])
    Print(L["  |cffffff00/glyphic minimap|r  - show/hide the minimap button"])
    Print(L["  |cffffff00/glyphic output <1-N|default>|r  - send translations to a chat window"])
    Print(L["  |cffffff00/glyphic native <language>|r  - the tongue you fall back on (|cffffff00none|r to switch off)"])
    Print(L["  |cffffff00/glyphic tag [on|off]|r  - show fluency in the [Language] tag (e.g. [Partial Orcish])"])
    Print(L["  |cffffff00/glyphic game|r  - play the Decipher language trainer"])
    Print(L["  |cffffff00/glyphic accent [on|off|<id>|list]|r  - speak in a dialect accent"])
    Print(L["  |cffffff00/glyphic accentstrength <0-100>|r  - set accent thickness"])
    Print(L["  |cffffff00/glyphic accenttails <0-100>|r  - how often lines end with a flourish (0 = never)"])
    Print(L["  |cffffff00/glyphic phrases|r  - lines spoken when you cast or emote (page; /glyphic cast also works)"])
    Print(L["  |cffffff00/glyphic cast on|off|r  - toggle spell phrases"])
    Print(L["  |cffffff00/glyphic cast test [spell]|r  - show what a spell would say (sends nothing)"])
    Print(L["  |cffffff00/glyphic cast status|r  - settings, plus whether chat is blocked right now"])
    Print(L["  |cffffff00/glyphic walkup [show|hide|reset]|r  - think out loud in /say a line at a time, show/hide its button, or drop an unfinished one"])
    Print(L["  |cffffff00/glyphic typing [on|off|test]|r  - show nearby players when you're typing, or preview who's-typing to move it"])
    Print(L["  |cffffff00/glyphic say <text>|r  - say a translated line once"])
    Print(L["  |cffffff00/glyphic yell <text>|r  - yell a translated line once"])
    Print(L["  |cffffff00/glyphic p <text>|r  - preview a translation (only you see it)"])
    Print(L["  |cffffff00/glyphic autodisable on|off|r  - pause translation in instances (accents keep working)"])
    Print(L["  |cffffff00/glyphic debug|r  - diagnostics (hook status + live test)"])
end

local function handleSlash(input)
    if not GlyphicDB then migrateDB() end
    input = input or ""
    local cmd, rest = input:match("^(%S*)%s*(.-)$")
    cmd = string.lower(cmd or "")

    if cmd == "" or cmd == "config" or cmd == "ui" or cmd == "options" then
        if ns.OpenConfig then ns.OpenConfig() end
    elseif cmd == "on" then
        setEnabled(true)
    elseif cmd == "off" then
        setEnabled(false)
    elseif cmd == "toggle" or cmd == "ic" or cmd == "ooc" then
        ns.ToggleInCharacter()
    elseif cmd == "update" then
        if ns.Update then ns.Update.Preview() end
    elseif cmd == "lang" or cmd == "language" then
        setLanguage(rest)
    elseif cmd == "native" or cmd == "dialect" or cmd == "mother" or cmd == "fallback" then
        migrateDB()
        local arg = string.lower(rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if arg == "" then
            local m = motherTongue()
            Print(m and string.format(L["Native dialect is |cffffff00%s|r. Words your fluency "
                    .. "doesn't cover come out in it, and speaking None is speaking it. Speak "
                    .. "Common at full fluency for plain English."], Language.GetLanguageName(m))
                or L["No native dialect. Words your fluency doesn't cover stay in English."])
            Print(L["  |cffffff00/glyphic native <language>|r or |cffffff00/glyphic native none|r"])
        elseif arg == "none" or arg == "off" or arg == "clear" then
            ns.SetMotherTongue(nil)
            Print(L["Native dialect cleared. The rest of your speech stays in English."])
        elseif not Language.IsValid(arg) then
            Print(string.format(L["Unknown language '|cffff0000%s|r'. Use |cffffff00/glyphic list|r."], arg))
        elseif Language.IsPlain(arg) then
            -- Falling back to plain speech is what having no mother tongue
            -- already does, so accepting this would leave the setting reading
            -- as if it were on while changing nothing.
            Print(string.format(L["|cffffff00%s|r reads as ordinary speech, so there is nothing "
                .. "to fall back to. Use |cffffff00/glyphic native none|r for that."],
                Language.GetLanguageName(arg)))
        else
            ns.SetMotherTongue(arg)
            Print(string.format(L["Native dialect set to |cffffff00%s|r, which you speak fluently. "
                .. "Words your fluency in another language doesn't cover will come out in it, "
                .. "and speaking None is speaking it. Speak Common at full fluency for plain English."],
                Language.GetLanguageName(arg)))
        end
    elseif cmd == "next" or cmd == "cycle" then
        ns.CycleLanguage(1)
    elseif cmd == "prev" or cmd == "previous" then
        ns.CycleLanguage(-1)
    elseif cmd == "fav" or cmd == "favorite" or cmd == "favourite" then
        favoriteCommand(rest)
    elseif cmd == "cast" or cmd == "casts" or cmd == "phrases" then
        castCommand(rest)
    elseif cmd == "voice" or cmd == "voices" then
        voiceCommand(rest)
    elseif cmd == "walkup" then
        if ns.Walkup then ns.Walkup.Command(rest) end
    elseif cmd == "typing" then
        if ns.Typing then ns.Typing.Command(rest) end
    elseif cmd == "favonly" then
        migrateDB()
        local db = GlyphicDB
        local arg = string.lower(rest or "")
        if arg == "on" then db.favOnly = true
        elseif arg == "off" then db.favOnly = false
        else db.favOnly = not db.favOnly end
        if db.favOnly then
            local n = #ns.GetFavorites()
            Print(L["cycling walks |cffffd100favorites only|r"] ..
                (n == 0 and L[" |cff808080(none set yet, so it still walks learned languages)|r"] or
                 " (" .. n .. ")") .. ".")
        else
            Print(L["cycling walks |cffffff00every language you've learned|r."])
        end
        if ns.OnSettingsChanged then ns.OnSettingsChanged() end
    elseif cmd == "quest" or cmd == "quests" then
        -- "Nothing in my journal is garbled" has four unrelated causes and
        -- they look identical from the chair. This says which one it is.
        if not ns.QuestText then
            Print(L["quest text is not loaded."])
        elseif string.lower(rest or "") == "reset" and ns.Challenge
            and ns.Challenge.IsLocked("learned") then
            -- Forgetting which tongue every quest was offered in would put
            -- the whole journal back into the player's own faction's tongue,
            -- which is a different run from the one being recorded.
            Print(ns.Challenge.LockReason())
        elseif string.lower(rest or "") == "reset" then
            local n = ns.QuestText.ForgetAll()
            Print(string.format(n == 1
                and L["forgot the tongue of |cffffff00%d|r quest. They read in your own faction's "
                    .. "tongue until you next stand in front of their givers."]
                or L["forgot the tongue of |cffffff00%d|r quests. They read in your own faction's "
                    .. "tongue until you next stand in front of their givers."], n))
        else
            Print(L["quest text, right now:"])
            for _, line in ipairs((ns.QuestText.Report())) do
                Print("  " .. line)
            end
        end
    elseif cmd == "toast" then
        -- Six looks is a choice you make by looking, not by reading a list of
        -- adjectives, so every branch here ends with one on the screen.
        --@l10n-off@ undocumented preview command.
        if not ns.Toast then
            Print(L["the toast is not loaded."])
        else
            local want = string.lower(rest or "")
            if want == "next" then
                ns.Toast.Preview(ns.Toast.NextStyle())
                Print("toast style: |cffffff00" .. ns.Toast.CurrentStyle() .. "|r")
            elseif want ~= "" and ns.Toast.SetStyle(want) then
                ns.Toast.Preview()
                Print("toast style: |cffffff00" .. want .. "|r")
            else
                if want ~= "" then
                    Print("|cffff6060" .. want .. "|r is not a style. Pick one of these:")
                else
                    Print("toast style: |cffffff00" .. ns.Toast.CurrentStyle()
                        .. "|r. The others are:")
                end
                for _, id in ipairs(ns.Toast.StyleNames()) do
                    Print("  |cffffff00" .. id .. "|r  " .. (ns.Toast.StyleLabel(id) or ""))
                end
                Print(L["  |cffffd200/glyphic toast next|r steps through them."])
                ns.Toast.Preview()
            end
        end
        --@l10n-on@
    elseif cmd == "timings" or cmd == "timing" then
        -- Undocumented on purpose: this is for answering "why did that take so
        -- long" with a number instead of a guess, not a setting anybody tunes.
        --@l10n-off@
        local rows = ns.Compat.Timings()
        if #rows == 0 then
            Print("nothing timed yet. Open the thing that felt slow, then run this again.")
        else
            Print("slowest run of each step, in milliseconds:")
            for _, r in ipairs(rows) do
                Print(string.format("  |cffffd100%7.0f|r  %s |cff808080(%d run%s)|r",
                    r.worst, r.label, r.count, r.count == 1 and "" or "s"))
            end
        end
        --@l10n-on@
    elseif cmd == "list" or cmd == "langs" then
        listLanguages()
    elseif cmd == "learned" then
        listLearned()
    elseif cmd == "custom" or cmd == "create" then
        if ns.OpenCustomConfig then ns.OpenCustomConfig() end
    elseif cmd == "import" then
        if rest == "" then
            Print(L["Usage: |cffffff00/glyphic import <share code>|r (or paste it in the Create Language panel)."])
        else
            local ok, idOrErr = ns.ImportCustomLanguage(rest)
            if ok then
                Print(string.format(L["Imported language |cffffff00%s|r."], Language.GetLanguageName(idOrErr)))
                if ns.OpenCustomConfig then ns.OpenCustomConfig() end
            else
                Print(string.format(L["Import failed: %s"], tostring(idOrErr)))
            end
        end
    elseif cmd == "export" then
        local id = (rest ~= "" and Language.MakeCustomId(rest)) or GlyphicDB.language
        if id and Language.IsCustom(id) then
            if ns.OpenCustomConfig then ns.OpenCustomConfig() end
            if ns.ShowExportCode then ns.ShowExportCode(id) end
            Print(string.format(L["Share code for |cffffff00%s|r is in the Create Language panel -- select it and copy."],
                Language.GetLanguageName(id)))
        else
            Print(L["Set a custom language first, or use |cffffff00/glyphic export <name>|r."])
        end
    elseif cmd == "share" then
        local id = GlyphicDB.language
        if not (id and Language.IsCustom(id)) then
            Print(L["Select one of your custom languages first (it's the language you're currently speaking)."])
        else
            local target = (rest ~= "" and rest) or (UnitName and UnitExists and UnitExists("target") and UnitIsPlayer and UnitIsPlayer("target") and UnitName("target")) or nil
            local ok, msg = ns.ShareCustomLanguage(id, target)
            Print(ok and ("|cff00ff00" .. msg .. "|r") or ("|cffff0000" .. msg .. "|r"))
        end
    elseif cmd == "profile" or cmd == "backup" then
        -- Deliberately NOT folded into the existing /glyphic export, which has
        -- meant "share one invented language" for several releases and is in
        -- people's notes that way. Two different things that both produce a
        -- long string are exactly the pair you do not want sharing a verb.
        local Profile = ns.Profile
        local arg, tail = rest:match("^(%S*)%s*(.*)$")
        arg = string.lower(arg or "")

        if arg == "" then
            if ns.OpenProfileConfig then ns.OpenProfileConfig() end
        elseif arg == "export" or arg == "save" then
            if ns.OpenProfileConfig then ns.OpenProfileConfig() end
            if ns.ShowProfileCode then ns.ShowProfileCode() end
            Print(L["Your profile code is in the Profiles panel -- it is already selected, so press Ctrl+C."])
        elseif arg == "import" or arg == "load" or arg == "restore" then
            if tail == "" then
                if ns.OpenProfileConfig then ns.OpenProfileConfig() end
                Print(L["Paste the code into the Profiles panel, or use |cffffff00/glyphic profile import <code>|r."])
            else
                local parsed, err = Profile.Parse(tail)
                if not parsed then
                    Print(string.format(L["|cffff0000That code was refused:|r %s"], tostring(err)))
                else
                    -- Confirmed even from the command line. This overwrites
                    -- every setting on the character, and a mistyped command
                    -- should not be able to do that silently.
                    ns.ConfirmProfileImport(parsed)
                end
            end
        else
            Print(L["Usage: |cffffff00/glyphic profile export|r or |cffffff00/glyphic profile import <code>|r."])
        end
    elseif cmd == "challenge" or cmd == "challenges" then
        challengeCommand(rest)
    elseif cmd == "decode" or cmd == "testdecode" then
        testDecode(rest)
    elseif cmd == "encode" or cmd == "enc" then
        testEncode(rest)
    elseif cmd == "roundtrip" or cmd == "rt" then
        testRoundtrip(rest)
    elseif cmd == "strength" or cmd == "corruption" or cmd == "corrupt" or cmd == "fluency" then
        -- Speaking strength IS your fluency in the current language now, so this
        -- sets/reads the active language's fluency.
        local langId = GlyphicDB.language
        local n = tonumber(rest)
        if n and ns.Challenge and ns.Challenge.IsLocked("fluency") then
            -- SetLanguageFluency would refuse this anyway. Said out loud here
            -- because a slash command that quietly does nothing is the worst
            -- of the three possible behaviours.
            Print(ns.Challenge.LockReason())
        elseif n then
            n = math.max(0, math.min(100, math.floor(n + 0.5)))
            ns.SetLanguageFluency(langId, n / 100)
            Print(string.format(L["Fluency in |cffffff00%s|r set to |cffffff00%d%%|r."],
                Language.GetLanguageName(langId), n))
        else
            Print(string.format(L["Your fluency in |cffffff00%s|r is |cffffff00%d%%|r. Use |cffffff00/glyphic fluency <0-100>|r."],
                Language.GetLanguageName(langId), getStrength()))
        end
    elseif cmd == "accent" then
        migrateDB()
        local a = GlyphicDB.accent
        local arg = string.lower(rest or "")
        if arg == "" then
            if ns.OpenAccentConfig then ns.OpenAccentConfig() end
        elseif arg == "on" then
            -- "on" with nothing selected has to pick something, or it would
            -- claim to enable an accent and leave you on "none". Prefer the one
            -- they last used over the generic default.
            if a.id == ns.Accent.NONE then
                a.id = (a.lastId and ns.Accent.IsValid(a.lastId) and a.lastId) or ns.Accent.DEFAULT
            end
            Print(string.format(L["Accent set to |cffffff00%s|r."], ns.Accent.GetAccentName(a.id)))
        elseif arg == "off" or arg == "none" then
            if a.id ~= ns.Accent.NONE then a.lastId = a.id end
            a.id = ns.Accent.NONE
            Print(L["Speaking |cffffff00plainly|r (no accent)."])
        elseif arg == "list" then
            if ns.Accent then
                Print(L["Accents:"])
                local list = ns.Accent.GetAccents()
                for i = 1, #list do
                    Print("  |cffffff00" .. list[i].id .. "|r - " .. list[i].name)
                end
            end
        elseif ns.Accent and ns.Accent.IsValid(arg) then
            a.id = arg
            Print(string.format(L["Accent set to |cffffff00%s|r."], ns.Accent.GetAccentName(arg)))
        else
            Print(L["Unknown accent. Use /glyphic accent list."])
        end
        if ns.OnSettingsChanged then ns.OnSettingsChanged() end
    elseif cmd == "accentstrength" then
        migrateDB()
        local n = tonumber(rest)
        if n then
            GlyphicDB.accent.strength = math.max(0, math.min(100, math.floor(n + 0.5)))
            Print(string.format(L["Accent strength set to |cffffff00%d%%|r."], GlyphicDB.accent.strength))
        else
            Print(string.format(L["Accent strength is |cffffff00%d%%|r. Use /glyphic accentstrength <0-100>."], GlyphicDB.accent.strength or 100))
        end
        if ns.OnSettingsChanged then ns.OnSettingsChanged() end
    elseif cmd == "accenttails" then
        migrateDB()
        local a = GlyphicDB.accent
        local n = tonumber(rest)
        if n then
            a.tails = math.max(0, math.min(100, math.floor(n + 0.5)))
            if ns.Accent then ns.Accent.SetTailFrequency(a.tails) end
            Print(L["Accent interjections set to |cffffff00%d|r (%s)."]
                :format(a.tails, ns.Accent and ns.Accent.DescribeTailFrequency(a.tails) or "?"))
        else
            local cur = a.tails or (ns.Accent and ns.Accent.TAIL_DIAL_DEFAULT) or 40
            Print(L["Accent interjections are |cffffff00%d|r (%s). Use /glyphic accenttails <0-100>; 0 turns them off."]
                :format(cur, ns.Accent and ns.Accent.DescribeTailFrequency(cur) or "?"))
        end
        if ns.OnSettingsChanged then ns.OnSettingsChanged() end
    elseif cmd == "tag" or cmd == "langtag" or cmd == "fluencytag" then
        -- The [Language] tag itself is always on (not configurable); this only
        -- toggles the optional fluency adjective prefix, e.g. [Broken Orcish].
        migrateDB()
        local arg = string.lower(rest or "")
        if arg == "on" then
            GlyphicDB.tagFluency = true
        elseif arg == "off" then
            GlyphicDB.tagFluency = false
        else
            GlyphicDB.tagFluency = not GlyphicDB.tagFluency
        end
        Print(GlyphicDB.tagFluency
            and L["Messages always start with [Language]. Fluency prefix |cff00ff00ON|r (e.g. [Partial Orcish])."]
            or L["Messages always start with [Language]. Fluency prefix |cffff0000OFF|r."])
        if ns.OnSettingsChanged then ns.OnSettingsChanged() end
    elseif cmd == "names" then
        migrateDB()
        if not ns.Names then
            Print(L["Name protection is unavailable on this install."])
            return
        end
        local arg = string.lower(rest or "")
        if arg == "on" or arg == "off" then
            ns.Names.SetEnabled(arg == "on")
            Print(arg == "on" and L["Player names in your speech: |cff00ff00left readable|r."]
                or L["Player names in your speech: |cffff0000translated with everything else|r."])
            if ns.OnSettingsChanged then ns.OnSettingsChanged() end
            return
        end
        if arg == "clear" then
            ns.Names.Clear()
            ns.Names.RefreshRoster()
            Print(L["Forgot every remembered name and rebuilt from your group."])
            return
        end
        if arg == "color" or arg == "colour" then
            ns.Names.SetHighlightEnabled(not ns.Names.HighlightEnabled())
            Print(ns.Names.HighlightEnabled()
                and L["Protected names are |cff00ff00colored|r in your chat window."]
                or L["Protected names are |cffff0000left in the line's own color|r."])
            if ns.OnSettingsChanged then ns.OnSettingsChanged() end
            return
        end
        local list = ns.Names.List()
        Print(string.format(ns.Names.IsEnabled()
            and L["Name protection is |cff00ff00on|r, %d name(s) remembered."]
            or L["Name protection is |cffff0000off|r, %d name(s) remembered."], #list))
        if #list > 0 then
            -- Long enough lists are unreadable in chat and this is a debug aid,
            -- so show a window of it rather than paging the whole roster out.
            -- Painted the way chat would paint them, which makes this the
            -- quickest way to see which names picked up a class.
            local shown = {}
            for i = 1, math.min(#list, 25) do
                shown[i] = Colors and Colors.Wrap(list[i], ns.Names.ColorFor(list[i])) or list[i]
            end
            Print(table.concat(shown, ", ")
                .. (#list > 25 and string.format(L[", and %d more"], #list - 25) or ""))
        end
        Print(L["Use |cffffff00/glyphic names on|off|r, |cffffff00/glyphic names color|r, or |cffffff00/glyphic names clear|r to reset the list."])
    elseif cmd == "color" or cmd == "colour" or cmd == "colors" or cmd == "colours" then
        migrateDB()
        if not Colors then
            Print(L["Colors are unavailable on this install."])
            return
        end
        -- "<id> <hex>" and "<id> reset" both start with a language, so the
        -- bare words are checked first and anything else is read as a language.
        local first, second = string.match(rest or "", "^(%S*)%s*(.*)$")
        local arg = string.lower(first or "")
        if arg == "" then
            local function state(v) return v and L["|cff00ff00on|r"] or L["|cffff0000off|r"] end
            Print(string.format(L["Tag color %s, speech tint %s, in-game languages %s."],
                state(Colors.TagsEnabled()), state(Colors.SpeechEnabled()),
                state(Colors.RealLanguagesEnabled())))
            Print(L["  |cffffff00/glyphic color <lang> <hex>|r  - e.g. /glyphic color demonic ff9e5e"])
            Print(L["  |cffffff00/glyphic color <lang> reset|r  - back to the shipped color"])
            Print(L["  |cffffff00/glyphic color list|r  - show every language's color"])
            Print(L["  |cffffff00/glyphic color tags on|off|r  - color the [Language] tag"])
            Print(L["  |cffffff00/glyphic color speech on|off|r  - tint the spoken words (independent of tags)"])
            Print(L["  |cffffff00/glyphic color ingame on|off|r, |cffffff00/glyphic color off|r (all), |cffffff00resetall|r"])
        elseif arg == "tags" then
            local v = string.lower(second or "")
            Colors.SetTagsEnabled(v == "on" or (v ~= "off" and not Colors.TagsEnabled()))
            Print(Colors.TagsEnabled() and L["Tag color |cff00ff00on|r."]
                or L["Tag color |cffff0000off|r -- tags keep the channel's own color."])
        elseif arg == "on" or arg == "off" then
            -- The bare form is the convenience switch over both axes; "off"
            -- means "stop coloring anything", and "on" restores the shipped
            -- look rather than turning on a tint nobody asked for.
            local on = (arg == "on")
            Colors.SetTagsEnabled(on)
            if not on then Colors.SetSpeechEnabled(false) end
            Print(on and L["Language colors |cff00ff00on|r (tags; add |cffffff00/glyphic color speech on|r for the words)."]
                or L["Language colors |cffff0000off|r."])
        elseif arg == "speech" then
            local v = string.lower(second or "")
            Colors.SetSpeechEnabled(v == "on" or (v ~= "off" and not Colors.SpeechEnabled()))
            Print(Colors.SpeechEnabled()
                and L["Speech tint |cff00ff00on|r -- the whole line takes the language color."]
                or L["Speech tint |cffff0000off|r -- only the [Language] tag is colored."])
        elseif arg == "ingame" or arg == "real" then
            local v = string.lower(second or "")
            Colors.SetRealLanguagesEnabled(v == "on" or (v ~= "off" and not Colors.RealLanguagesEnabled()))
            Print(Colors.RealLanguagesEnabled()
                and L["In-game language tint |cff00ff00on|r -- real Orcish, Darnassian and friends are tinted too."]
                or L["In-game language tint |cffff0000off|r."])
        elseif arg == "resetall" then
            Colors.ResetAll()
            Print(L["All language colors reset to their shipped values."])
        elseif arg == "list" then
            Print(L["language colors (|cffffff00/glyphic color <lang> <hex>|r to change):"])
            local langs = Language.GetLanguages()
            for i = 1, #langs do
                local id = langs[i].id
                local hex = Colors.Hex(id)
                Print(string.format(L["  |cff%s%s|r  |cffffff00%s|r%s"], hex, langs[i].name, hex,
                    Colors.IsCustom(id) and L[" |cff888888(custom)|r"] or ""))
            end
        elseif Language.IsValid(arg) then
            local value = string.lower(second or "")
            if value == "" then
                local hex = Colors.Hex(arg)
                Print(string.format(L["|cff%s%s|r is |cffffff00%s|r%s"], hex,
                    Language.GetLanguageName(arg), hex,
                    Colors.IsCustom(arg) and L[" |cff888888(custom)|r"] or L[" |cff888888(default)|r"]))
            -- Before the two mutating branches rather than after them, so the
            -- refusal explains itself. Colors.Set returns false for a fixed
            -- tongue exactly as it does for "mauve", and the fall-through below
            -- would answer a six-digit hex with "that isn't a color".
            elseif Colors.IsFixed and Colors.IsFixed(arg) then
                Print(string.format(L["|cff%s%s|r paints itself -- its colour is part of"
                    .. " the tongue, not a setting."], Colors.Hex(arg),
                    Language.GetLanguageName(arg)))
            elseif value == "reset" or value == "default" then
                Colors.Reset(arg)
                Print(string.format(L["|cff%s%s|r reset to |cffffff00%s|r."],
                    Colors.Hex(arg), Language.GetLanguageName(arg), Colors.Hex(arg)))
            elseif Colors.Set(arg, value) then
                Print(string.format(L["|cff%s%s|r is now |cffffff00%s|r."],
                    Colors.Hex(arg), Language.GetLanguageName(arg), Colors.Hex(arg)))
            else
                Print(L["That isn't a color. Use six hex digits, e.g. |cffffff00ff9e5e|r."])
            end
        else
            Print(string.format(L["Unknown language '%s'. Use |cffffff00/glyphic color list|r."], arg))
        end
        if ns.OnSettingsChanged then ns.OnSettingsChanged() end
    elseif cmd == "game" or cmd == "learn" or cmd == "trainer" or cmd == "wordle" then
        if ns.OpenTrainer then ns.OpenTrainer() end
    elseif cmd == "minimap" or cmd == "mm" then
        migrateDB()
        GlyphicDB.minimap = GlyphicDB.minimap or {}
        GlyphicDB.minimap.hide = not GlyphicDB.minimap.hide
        Print(GlyphicDB.minimap.hide and L["Minimap button |cffff0000hidden|r."] or L["Minimap button |cff00ff00shown|r."])
        if ns.ApplyMinimapShown then ns.ApplyMinimapShown() end
    elseif cmd == "output" or cmd == "window" or cmd == "out" then
        migrateDB()
        local maxWin = NUM_CHAT_WINDOWS or 10
        local arg = string.lower(rest or "")
        if arg == "" then
            local cur = GlyphicDB.outputFrame or 0
            if cur >= 1 then
                local name = GetChatWindowInfo and GetChatWindowInfo(cur)
                Print(string.format(L["Translations show in |cffffff00%s|r."], (name and name ~= "" and name) or string.format(L["Chat window %d"], cur)))
            else
                Print(L["Translations show in the |cffffff00default|r chat window."])
            end
            Print(string.format(L["Use |cffffff00/glyphic output <1-%d>|r or |cffffff00/glyphic output default|r."], maxWin))
        elseif arg == "default" or arg == "0" or arg == "main" then
            GlyphicDB.outputFrame = 0
            Print(L["Translations will show in the |cffffff00default|r chat window."])
        else
            local n = tonumber(arg)
            if n and n >= 1 and n <= maxWin then
                GlyphicDB.outputFrame = n
                local name = GetChatWindowInfo and GetChatWindowInfo(n)
                Print(string.format(L["Translations will show in |cffffff00%s|r."], (name and name ~= "" and name) or string.format(L["Chat window %d"], n)))
            else
                Print(string.format(L["Usage: |cffffff00/glyphic output <1-%d>|r or |cffffff00/glyphic output default|r."], maxWin))
            end
        end
        if ns.OnSettingsChanged then ns.OnSettingsChanged() end
    elseif cmd == "say" and rest ~= "" then
        speak(rest, "SAY")
    elseif cmd == "yell" and rest ~= "" then
        speak(rest, "YELL")
    elseif (cmd == "p" or cmd == "preview") and rest ~= "" then
        Print("|cffccccff" .. Language.TranslateText(rest, getStrength(), GlyphicDB.language) .. "|r")
    elseif cmd == "autodisable" or cmd == "instances" or cmd == "instancewarning" or cmd == "instwarn" then
        local arg = string.lower(rest)
        if arg == "on" then
            GlyphicDB.autoDisableInInstances = true
        elseif arg == "off" then
            GlyphicDB.autoDisableInInstances = false
        else
            GlyphicDB.autoDisableInInstances = not (GlyphicDB.autoDisableInInstances ~= false)
        end
        Print(GlyphicDB.autoDisableInInstances ~= false and L["Auto-disable in instances |cff00ff00ON|r."]
            or L["Auto-disable in instances |cffff0000OFF|r."])
        if ns.RefreshInstanceState then ns.RefreshInstanceState() end
    elseif cmd == "debug" or cmd == "diag" then
        installSendHook()
        registerPreSendHook()
        registerYapperFilter()
        debugReport()
    elseif cmd == "help" then
        usage()
    else
        speak(input, "SAY")
    end
end

-- /glyphic is the command; the rest are aliases. `/ogt` was retired in 0.3.1
-- -- it was short for Old God Tongues, the addon's name three renames ago,
-- and it no longer tells anyone what this addon is.
--
-- `/toa` is NOT going the same way. It is in people's macros and in every
-- post written about this addon under its old name, and an alias costs one
-- line; retiring it would break working setups to tidy up a list only the
-- author reads. The global keeps its name for the same reason the folder
-- does: SlashCmdList is keyed on it, and nobody sees it.
SLASH_TONGUESOFAZEROTH1 = "/glyphic"
SLASH_TONGUESOFAZEROTH2 = "/gly"
SLASH_TONGUESOFAZEROTH3 = "/toa"
SLASH_TONGUESOFAZEROTH4 = "/tongues"
SLASH_TONGUESOFAZEROTH5 = "/oldgod"
SlashCmdList["TONGUESOFAZEROTH"] = handleSlash

-- Export channel list for the UI, and for a challenge that locks every channel
-- -- which builds its lock table from this rather than keeping a second copy,
-- so a channel added above is covered by a tier written before it existed.
ns.CHANNEL_TYPES = CHANNEL_TYPES
ns.DEFAULT_CHANNELS = DEFAULT_CHANNELS

--=========================================================================--
--  Init
--=========================================================================--
-- Inside instances (dungeons/raids/BGs/arenas) Blizzard delivers other players'
-- chat as protected "secret" values during boss fights, so Glyphic can't translate
-- or decode there. When "auto-disable in instances" is on we simply switch Glyphic
-- off on entry and back on when leaving -- clearly a game restriction, not a bug.
local function suppressionWanted()
    local inInstance = IsInInstance and IsInInstance() and true or false
    return inInstance
        and (GlyphicDB and GlyphicDB.autoDisableInInstances ~= false)
        and true or false
end

-- Turn suppression on/off, announcing the change. `left` distinguishes "you left
-- the instance" from "you toggled the option off while still inside".
local function applyInstanceSuppression(want, left)
    if want and not instanceSuppressed then
        instanceSuppressed = true
        Print(L["|cffffd200translation paused inside this instance. Blizzard blocks addons from reading chat during boss fights, so encoded speech can't be decoded here. Accents keep working -- they're plain speech. Translation resumes automatically once you leave.|r"])
        local line = L["Glyphic: translation paused in this instance (Blizzard chat restriction). Accents still work. Resumes when you leave."]
        if RaidNotice_AddMessage and RaidWarningFrame then
            RaidNotice_AddMessage(RaidWarningFrame, line, { r = 1, g = 0.82, b = 0.2 })
        elseif UIErrorsFrame and UIErrorsFrame.AddMessage then
            UIErrorsFrame:AddMessage(line, 1, 0.82, 0.2, 1, 6)
        end
        if ns.OnSettingsChanged then ns.OnSettingsChanged() end
    elseif (not want) and instanceSuppressed then
        instanceSuppressed = false
        Print(left and L["|cff33ff33translation resumed|r now that you've left the instance."]
            or L["|cff33ff33translation resumed.|r"])
        if ns.OnSettingsChanged then ns.OnSettingsChanged() end
    end
end

-- Called on world-entry (loading screens) and when the option is toggled. Uses
-- desired state (not just transitions) so flipping the option mid-instance works.
local function checkInstanceRestriction(fromToggle)
    applyInstanceSuppression(suppressionWanted(), not fromToggle)
end
ns.RefreshInstanceState = function() checkInstanceRestriction(true) end

local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:SetScript("OnEvent", function(self, event, name)
    if event == "ADDON_LOADED" and name == ADDON then
        migrateDB()
        loadCustomLanguages()
        -- Before anything reads a language or accent list. A reward that
        -- appeared one panel-build later would be missing from whichever
        -- dropdown happened to be built first.
        ns.ApplyUnlocks()
        installSendHook()
        registerPreSendHook()
        Compat.RegisterAddonMessagePrefix(ADDON_PREFIX)
        -- No login message on purpose: keep the addon silent and out of chat
        -- until the player actually uses it.
    elseif event == "PLAYER_LOGIN" then
        installSendHook()
        registerPreSendHook()
        -- Yapper (and other addons) finish loading by now, so _G.YapperAPI exists.
        registerYapperFilter()
        -- Known languages are available now: compute which tongues to hide.
        ns.RefreshNativeLanguages()
    elseif event == "PLAYER_ENTERING_WORLD" then
        -- Re-check in case a faction choice / allied-race unlock changed them.
        ns.RefreshNativeLanguages()
        checkInstanceRestriction()
    end
end)
