--[[-------------------------------------------------------------------------
    Glyphic - Compat.lua
    Cross-client compatibility shim. Loaded FIRST (before every other file).

    One addon, many clients: this file smooths over the API differences across
    the modern engine -- Retail "Midnight", Forever, and the Classic flavors
    (Cata / Mists / Vanilla).

    Everything here is *feature-detected*, never version-hardcoded, so it keeps
    working on future patches. The rest of the addon only ever talks to
    ns.Compat, never to the raw client APIs that move around.

    What it abstracts:
      * addon metadata            (GetAddOnMetadata vs C_AddOns.GetAddOnMetadata)
      * addon messaging           (SendAddonMessage vs C_ChatInfo.*)
      * group checks              (GetNumRaidMembers vs IsInRaid, etc.)
      * options panel register/open (Settings.*, plus our standalone window)
      * widgets                   (portable checkbox / slider / dropdown that
                                    avoid the removed UIDropDownMenu + template
                                    churn on retail)
---------------------------------------------------------------------------]]

local ADDON, ns = ...

local Compat = {}
ns.Compat = Compat

--=========================================================================--
--  Interface strings (French, Italian, German, Spanish)
--=========================================================================--
-- Code writes L["English text"]. The English is both key and fallback, so a
-- string nobody has translated yet reads as English rather than as a blank.
-- Each Locales/<code>.lua registers a builder, and only the chosen language is
-- ever built. Here rather than in a file of its own because every module, and
-- every test harness, loads Compat first.
--
-- The player picks the language on the home page (GlyphicDB.locale, "auto"
-- meaning the client's), and saved variables only exist once every file has
-- run. So no table is applied until ADDON_LOADED, and an L[...] evaluated
-- while a file loads always returns its English key. A value built that way
-- (an accent's name, a dropdown's choices) is looked up again where it is
-- shown: L[acc.name]. tools/l10n_scope.lua lists every such lookup.
--
-- Everything on the wire stays English -- the [Language] tag, its fluency
-- word, the addon-message tags -- because other players' clients parse those.
-- Format strings keep their specifiers in order: Lua 5.1 has no positional
-- "%1$s". tools/test_locale.lua checks both.
local L = setmetatable({}, { __index = function(_, key) return key end })
ns.L = L
ns.LocaleBuilders = {}

-- The languages Glyphic speaks, each named in itself for the dropdown.
ns.LOCALES = {
    { code = "enUS", name = "English" },
    { code = "frFR", name = "Français" },
    { code = "deDE", name = "Deutsch" },
    { code = "esES", name = "Español" },
    { code = "itIT", name = "Italiano" },
}
-- esMX reads esES: Latin American Spanish differs in vocabulary, not in
-- anything a settings page says. enGB is English.
local LOCALE_SHARES = { esMX = "esES", enGB = "enUS" }

local function knownLocale(code)
    for _, l in ipairs(ns.LOCALES) do
        if l.code == code then return true end
    end
    return false
end

-- The client's language, as one of ns.LOCALES; English for any other.
function ns.ClientLocale()
    local client = GetLocale and GetLocale() or "enUS"
    client = LOCALE_SHARES[client] or client
    return knownLocale(client) and client or "enUS"
end

-- The language the player chose, or the client's when they left it on Auto.
function ns.ChosenLocale()
    local pick = GlyphicDB and GlyphicDB.locale
    if type(pick) == "string" and pick ~= "auto" and knownLocale(pick) then return pick end
    return ns.ClientLocale()
end

-- The language in force since ADDON_LOADED: the interface, and the content
-- (walkups, Audible Phrases, accents) wherever that language has its own.
ns.activeLocale = "enUS"
function ns.ActiveLocale() return ns.activeLocale end

-- For text the game reads from globals (key binding labels): run now, in
-- English, and again whenever a language is applied.
local afterLocale = {}
function ns.AfterLocale(fn)
    afterLocale[#afterLocale + 1] = fn
    fn()
end

function ns.ApplyLocale(code)
    for key in pairs(L) do rawset(L, key, nil) end
    ns.activeLocale = knownLocale(code) and code or "enUS"
    local build = ns.LocaleBuilders[ns.activeLocale]
    if build then
        for key, text in pairs(build()) do
            if type(text) == "string" and text ~= "" then rawset(L, key, text) end
        end
    end
    for _, fn in ipairs(afterLocale) do fn() end
end

function ns.RegisterLocale(code, build)
    ns.LocaleBuilders[code] = build
end

-- A table of strings written with L[...] at file scope holds English keys.
-- Relocalize puts each named field (or, with no list, every string value)
-- into the chosen language once it is applied, remembering the English so a
-- second application starts from the key again.
local englishOf = setmetatable({}, { __mode = "k" })
function ns.Relocalize(t, fields)
    ns.AfterLocale(function()
        local saved = englishOf[t] or {}
        englishOf[t] = saved
        if fields then
            for _, f in ipairs(fields) do
                local key = saved[f] or t[f]
                if type(key) == "string" then saved[f] = key; t[f] = L[key] end
            end
        else
            for f, v in pairs(t) do
                local key = saved[f] or v
                if type(key) == "string" then saved[f] = key; t[f] = L[key] end
            end
        end
    end)
end

-- Created before any other module's frame, so this ADDON_LOADED handler runs
-- first and every panel built after it is built in the chosen language.
if CreateFrame then
    local localeFrame = CreateFrame("Frame")
    localeFrame:RegisterEvent("ADDON_LOADED")
    localeFrame:SetScript("OnEvent", function(_, _, name)
        if name ~= ADDON then return end
        ns.ApplyLocale(ns.ChosenLocale())
    end)
end

--=========================================================================--
--  A stopwatch, for waits that only happen in the game.
--=========================================================================--
-- Opening the line browser takes a reported fifteen seconds in play and four
-- milliseconds under the test harness, frames and all. That gap is the whole
-- problem: whatever costs the seconds is something the client does for real
-- and a stub does for free, so reading the code cannot find it and timing it
-- outside the game cannot either. This records what the client's own clock
-- says, and `/glyphic timings` reads it back.
--
-- Left in rather than torn out once the cause is found: a catalogue that is
-- about to grow from ninety-three speakers to several thousand will get slow
-- again, and the next time it does, the measurement should already be there.
local marks, markOrder = {}, {}

function Compat.Mark(label, ms)
    local m = marks[label]
    if not m then
        m = { n = 0, total = 0, worst = 0 }
        marks[label] = m
        markOrder[#markOrder + 1] = label
    end
    m.n = m.n + 1
    m.total = m.total + ms
    if ms > m.worst then m.worst = ms end
end

-- debugprofilestop is the client's millisecond clock. Outside the game there
-- is no such thing, so the call is passed straight through rather than timed
-- against a substitute that would measure the wrong machine.
function Compat.Timed(label, fn, ...)
    if type(debugprofilestop) ~= "function" then return fn(...) end
    local t0 = debugprofilestop()
    local a, b, c = fn(...)
    Compat.Mark(label, debugprofilestop() - t0)
    return a, b, c
end

-- Worst, not mean: a fifteen-second wait that happens once is invisible in an
-- average taken over a dozen fast reopens, and the once is the complaint.
function Compat.Timings()
    local out = {}
    for _, label in ipairs(markOrder) do
        local m = marks[label]
        out[#out + 1] = { label = label, count = m.n, total = m.total, worst = m.worst }
    end
    return out
end

--=========================================================================--
--  Client tier detection (feature-detected).
--=========================================================================--
-- The Settings API exists on Retail, Forever and all current Classic flavors.
-- Still probed rather than assumed, so a client that lacks it degrades to the
-- standalone window instead of erroring.
Compat.hasSettingsAPI = (type(Settings) == "table" and type(Settings.RegisterCanvasLayoutCategory) == "function")

-- Interface build number, e.g. 120100 (Midnight) or 16001 (Forever).
do
    local _, _, _, iface = GetBuildInfo()
    Compat.interface = tonumber(iface) or 0
end

--=========================================================================--
--  Addon metadata.
--=========================================================================--
local rawGetMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
function Compat.GetAddOnMetadata(name, field)
    if rawGetMeta then return rawGetMeta(name, field) end
    return nil
end

--=========================================================================--
--  Spell info.
--=========================================================================--
-- GetSpellInfo moved into C_Spell in 11.0 (returning a table instead of a
-- tuple) and the bare global is gone on Midnight, while the Classic flavors
-- still only have the global. Returns name, icon -- or nil for an unknown id.
local rawSpellInfo = C_Spell and C_Spell.GetSpellInfo
function Compat.GetSpellInfo(spellID)
    if not spellID then return nil end
    if rawSpellInfo then
        local ok, info = pcall(rawSpellInfo, spellID)
        if ok and type(info) == "table" and info.name then
            return info.name, info.iconID
        end
        return nil
    end
    if type(GetSpellInfo) == "function" then
        local ok, name, _, icon = pcall(GetSpellInfo, spellID)
        if ok and name then return name, icon end
    end
    return nil
end

--=========================================================================--
--  Spellbook enumeration (castable spell names for the player + pet).
--=========================================================================--
-- Modern clients (11.0+) expose C_SpellBook.*; Classic flavors still use the
-- GetNumSpellTabs / GetSpellBookItem* globals. Feature-detected, never gated on
-- interface number (Forever reports 16001 but needs the modern path).

local modernNumSkillLines = C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines
local modernSkillLineInfo = C_SpellBook and C_SpellBook.GetSpellBookSkillLineInfo
local modernItemInfo = C_SpellBook and C_SpellBook.GetSpellBookItemInfo
local modernHasPetSpells = C_SpellBook and C_SpellBook.HasPetSpells

local classicNumTabs = type(GetNumSpellTabs) == "function" and GetNumSpellTabs
local classicTabInfo = type(GetSpellTabInfo) == "function" and GetSpellTabInfo
local classicItemInfo = type(GetSpellBookItemInfo) == "function" and GetSpellBookItemInfo
local classicItemName = type(GetSpellBookItemName) == "function" and GetSpellBookItemName
local classicHasPetSpells = type(HasPetSpells) == "function" and HasPetSpells

local hasModernSpellbook = (
    type(modernNumSkillLines) == "function"
    and type(modernSkillLineInfo) == "function"
    and type(modernItemInfo) == "function"
)
local hasClassicSpellbook = (
    type(classicNumTabs) == "function"
    and type(classicTabInfo) == "function"
    and type(classicItemInfo) == "function"
    and type(classicItemName) == "function"
)

function Compat.HasSpellbookAPI()
    return hasModernSpellbook or hasClassicSpellbook
end

local function trimSpellName(name)
    if type(name) ~= "string" then return nil end
    name = name:match("^%s*(.-)%s*$")
    if not name or name == "" then return nil end
    return name
end

local function collectModernSpellNames(seen, out)
    local bankPlayer, bankPet
    local typeFuture, typeFlyout
    if type(Enum) == "table" then
        if type(Enum.SpellBookSpellBank) == "table" then
            bankPlayer = Enum.SpellBookSpellBank.Player
            bankPet = Enum.SpellBookSpellBank.Pet
        end
        if type(Enum.SpellBookItemType) == "table" then
            typeFuture = Enum.SpellBookItemType.FutureSpell
            typeFlyout = Enum.SpellBookItemType.Flyout
        end
    end
    if bankPlayer == nil then return false end

    local okNum, numLines = pcall(modernNumSkillLines)
    if not okNum or type(numLines) ~= "number" or numLines < 1 then return false end

    local counted = 0
    for i = 1, numLines do
        local okLine, info = pcall(modernSkillLineInfo, i)
        if okLine and type(info) == "table" then
            local offset = info.itemIndexOffset
            local count = info.numSpellBookItems
            if type(offset) == "number" and type(count) == "number" and count > 0 then
                for j = offset + 1, offset + count do
                    local okItem, item = pcall(modernItemInfo, j, bankPlayer)
                    if okItem and type(item) == "table" and type(item.name) == "string" then
                        if item.isPassive then
                            -- passive; never fires a cast event
                        elseif item.isOffSpec then
                            -- off-spec placeholder
                        elseif typeFuture and item.itemType == typeFuture then
                            -- unlearned future rank
                        elseif typeFlyout and item.itemType == typeFlyout then
                            -- flyout names are truncated ("Call " for Call Pet) -- useless
                        else
                            local name = trimSpellName(item.name)
                            if name and not seen[name] then
                                seen[name] = true
                                out[#out + 1] = name
                                counted = counted + 1
                            end
                        end
                    end
                end
            end
        end
    end

    if bankPet and type(modernHasPetSpells) == "function" then
        local okPet, numPet = pcall(modernHasPetSpells)
        if okPet and type(numPet) == "number" and numPet > 0 then
            for j = 1, numPet do
                local okItem, item = pcall(modernItemInfo, j, bankPet)
                if okItem and type(item) == "table" and type(item.name) == "string" then
                    if item.isPassive then
                    elseif typeFuture and item.itemType == typeFuture then
                    elseif typeFlyout and item.itemType == typeFlyout then
                    else
                        local name = trimSpellName(item.name)
                        if name and not seen[name] then
                            seen[name] = true
                            out[#out + 1] = name
                            counted = counted + 1
                        end
                    end
                end
            end
        end
    end

    return true, counted
end

local function collectClassicSpellNames(seen, out)
    local okTabs, numTabs = pcall(classicNumTabs)
    if not okTabs or type(numTabs) ~= "number" or numTabs < 1 then return false end

    local counted = 0
    for i = 1, numTabs do
        local okTab, _, _, offset, numSlots = pcall(classicTabInfo, i)
        if okTab and type(offset) == "number" and type(numSlots) == "number" and numSlots > 0 then
            for j = offset + 1, offset + numSlots do
                local okInfo, spellType = pcall(classicItemInfo, j, "spell")
                if okInfo and spellType ~= "FUTURESPELL" and spellType ~= "FLYOUT" then
                    local okName, name = pcall(classicItemName, j, "spell")
                    if okName then
                        name = trimSpellName(name)
                        if name and not seen[name] then
                            seen[name] = true
                            out[#out + 1] = name
                            counted = counted + 1
                        end
                    end
                end
            end
        end
    end

    if type(classicHasPetSpells) == "function" then
        local okPet, numPet = pcall(classicHasPetSpells)
        if okPet and type(numPet) == "number" and numPet > 0 then
            for j = 1, numPet do
                local okInfo, spellType = pcall(classicItemInfo, j, "pet")
                if okInfo and spellType ~= "FUTURESPELL" and spellType ~= "FLYOUT" then
                    local okName, name = pcall(classicItemName, j, "pet")
                    if okName then
                        name = trimSpellName(name)
                        if name and not seen[name] then
                            seen[name] = true
                            out[#out + 1] = name
                            counted = counted + 1
                        end
                    end
                end
            end
        end
    end

    return true, counted
end

function Compat.GetSpellbookNames()
    if not Compat.HasSpellbookAPI() then return nil end

    local seen = {}
    local names = {}

    if hasModernSpellbook then
        local ok = collectModernSpellNames(seen, names)
        if not ok then return nil end
        if #names > 0 then
            table.sort(names)
            return names
        end
        -- Modern scan succeeded but found nothing; without a classic fallback the
        -- caller cannot tell "no spells" from "API mismatch", so return nil.
        if not hasClassicSpellbook then return nil end
    end

    if hasClassicSpellbook then
        local ok = collectClassicSpellNames(seen, names)
        if not ok then return nil end
        table.sort(names)
        return names
    end

    return nil
end

--=========================================================================--
--  Addon messaging (whisper/party/raid decode payloads).
--=========================================================================--
local rawSendAddon = (C_ChatInfo and C_ChatInfo.SendAddonMessage) or SendAddonMessage
local rawRegPrefix = (C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix) or RegisterAddonMessagePrefix

Compat.canSendAddonMessage = (type(rawSendAddon) == "function")

function Compat.SendAddonMessage(prefix, message, channel, target)
    if type(rawSendAddon) ~= "function" then return end
    -- WHISPER takes a name, CHANNEL a channel number.
    if target ~= nil and (channel == "WHISPER" or channel == "CHANNEL") then
        rawSendAddon(prefix, message, channel, target)
    else
        rawSendAddon(prefix, message, channel)
    end
end

function Compat.RegisterAddonMessagePrefix(prefix)
    if type(rawRegPrefix) == "function" then
        pcall(rawRegPrefix, prefix)
    end
end

-- Whether an addon message can be sent to whoever happens to be standing
-- nearby. SAY and YELL carry addon traffic on the Classic flavors only: they
-- were granted there in 1.13.3 in the same change that took CHANNEL away, and
-- never came to Retail, where nothing an addon sends reaches a player it is
-- not grouped or guilded with.
--
-- Asked by project rather than by interface number. Every flavor's build
-- number climbs, so there is no threshold that keeps telling them apart.
-- Unknown counts as "cannot", which costs a feature rather than spraying a
-- chat type the server may object to.
Compat.hasProximityAddonMessages =
    (type(WOW_PROJECT_ID) == "number" and type(WOW_PROJECT_MAINLINE) == "number"
        and WOW_PROJECT_ID ~= WOW_PROJECT_MAINLINE) or false

-- Retail, as against Classic, Classic Era and Forever. Asked by project for
-- the same reason as above, and not simply the inverse of it: an unknown
-- project has to answer "no" to both, because each is read in the direction
-- where no is the careful answer.
--
-- A function rather than a flag latched at load, because what reads it is a
-- rule about who may start a challenge -- it has to be answerable both ways
-- in a test, and a latched flag would only ever exercise whichever client
-- the harness happened to boot as.
function Compat.IsMainline()
    return type(WOW_PROJECT_ID) == "number"
        and type(WOW_PROJECT_MAINLINE) == "number"
        and WOW_PROJECT_ID == WOW_PROJECT_MAINLINE
end

-- WoW: Forever, by game type. Not a stand-in for "modern client" -- that is
-- what issecretvalue is for -- but for the one rule Forever has and Retail
-- does not: since 1.60.1 an addon's emote outside instances needs a key press,
-- so nothing a cast triggers can post one. Asked of the project rather than
-- learned at runtime because the options panel has to know before any spell
-- has been cast.
-- Both names, because Blizzard said "Camelot" would be renamed before launch.
function Compat.IsForever()
    if type(WOW_PROJECT_ID) ~= "number" then return false end
    for _, project in ipairs({ WOW_PROJECT_CAMELOT, WOW_PROJECT_FOREVER }) do
        if type(project) == "number" and WOW_PROJECT_ID == project then return true end
    end
    return false
end

--=========================================================================--
--  Chat messaging lockdown (Midnight).
--=========================================================================--
-- Midnight refuses chat sent from addon code during raid encounters, Mythic+
-- and rated PvP -- the point being that a keypress may talk but a script may
-- not. Anything we generate ourselves (cast phrases, /glyphic say) has to ask first
-- and fall back to a local-only print, or the send is simply swallowed.
-- Absent on the older Classic flavors, where no such lockdown exists.
local rawChatLockdown = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown

function Compat.InChatLockdown()
    if type(rawChatLockdown) ~= "function" then return false end
    local ok, restricted = pcall(rawChatLockdown)
    return ok and restricted == true
end

--=========================================================================--
--  Group state.
--=========================================================================--
function Compat.InRaid()
    if type(IsInRaid) == "function" then return IsInRaid() end
    if type(GetNumRaidMembers) == "function" then return GetNumRaidMembers() > 0 end
    return false
end

function Compat.InParty()
    -- "In a (non-raid) party" — used to decide where to mirror decode payloads.
    if type(IsInGroup) == "function" then
        return IsInGroup() and not Compat.InRaid()
    end
    if type(GetNumPartyMembers) == "function" then return GetNumPartyMembers() > 0 end
    return false
end

-- Where an addon message reaches your group, or nil when you have none. A
-- group made by the dungeon or raid finder is not your party as far as the
-- server is concerned: PARTY and RAID go nowhere from inside one, and only
-- INSTANCE_CHAT arrives.
function Compat.GroupChannel()
    if type(IsInGroup) == "function" and LE_PARTY_CATEGORY_INSTANCE
        and IsInGroup(LE_PARTY_CATEGORY_INSTANCE)
        and not IsInGroup(LE_PARTY_CATEGORY_HOME) then
        return "INSTANCE_CHAT"
    end
    if Compat.InRaid() then return "RAID" end
    if Compat.InParty() then return "PARTY" end
    return nil
end

--=========================================================================--
--  Solid-color textures.
--=========================================================================--
function Compat.SolidTexture(tex, r, g, b, a)
    if tex.SetColorTexture then
        tex:SetColorTexture(r, g, b, a or 1)
    else
        tex:SetTexture(r, g, b, a or 1)
    end
end

--=========================================================================--
--  Section dividers.
--=========================================================================--
-- A rule that starts strong under the title's edge and fades out across the
-- panel, which reads as "a new part starts here" where a flat hairline reads
-- as an underline -- and the 12% one these panels used to carry was invisible
-- on most monitors. Drawn rather than borrowed: a texture path the client
-- doesn't carry renders as a green bar instead of failing, and the Classic
-- flavours don't all ship the same Interface\Common art. Defined below, so
-- looked up at call time.
function Compat.Divider(parent)
    local line = parent:CreateTexture(nil, "ARTWORK")
    line:SetHeight(1)
    Compat.GradientTexture(line, "HORIZONTAL", 0.85, 0.75, 0.45, 0.7, 0)
    return line
end

-- A section title with a divider across the panel above it. Returns the
-- label, so callers anchor to it exactly as they would to a plain one; the
-- divider sits in the gap above, which therefore wants to be 20px or more.
-- White and large, the way TRP titles its sections: the rows under it carry
-- gold nowhere but their controls, so the heading is what the eye lands on.
function Compat.SectionHeader(parent, text, rightInset)
    local label = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlightLarge")
    label:SetText(text)
    label:SetTextColor(1, 1, 1)
    local rule = Compat.Divider(parent)
    rule:SetPoint("BOTTOMLEFT", label, "TOPLEFT", 0, 6)
    rule:SetPoint("RIGHT", parent, "RIGHT", -(rightInset or 24), 0)
    label.rule = rule
    -- A texture can't hang off a FontString, so the divider is the parent's
    -- and has to be told when its section comes and goes.
    local show, hide = label.Show, label.Hide
    label.Show = function(self) show(self); rule:Show() end
    label.Hide = function(self) hide(self); rule:Hide() end
    label.SetShown = function(self, shown)
        if shown then self:Show() else self:Hide() end
    end
    return label
end

-- A one-colour texture that fades along its length. The shape of this call
-- changed in 10.0: it used to be eight loose numbers, and became two colour
-- objects. Both spellings are still out there across the flavours we ship to,
-- so neither is assumed.
--
-- The texture has to carry a colour before a gradient will show on it -- a
-- gradient modulates what is already there, and a blank texture modulates to
-- nothing. White is the neutral base, with the real colour supplied by the
-- gradient's own stops.
function Compat.GradientTexture(tex, orientation, r, g, b, a1, a2)
    Compat.SolidTexture(tex, 1, 1, 1, 1)
    if tex.SetGradient and type(CreateColor) == "function" then
        tex:SetGradient(orientation, CreateColor(r, g, b, a1), CreateColor(r, g, b, a2))
        return true
    end
    if tex.SetGradientAlpha then
        tex:SetGradientAlpha(orientation, r, g, b, a1, r, g, b, a2)
        return true
    end
    -- Neither spelling: a flat panel at the stronger end, which is the old
    -- hard rectangle. Worse looking, never invisible.
    Compat.SolidTexture(tex, r, g, b, (a1 > a2) and a1 or a2)
    return false
end

--=========================================================================--
--  The game's own frame chrome, drawn by the game's own code.
--=========================================================================--
-- There were two home-made versions of this before and both were wrong in the
-- same way. `AddBorder` draws a one-pixel line, which reads as a placeholder
-- laid over WoW rather than as part of it. `GameBorder` took the right texture
-- and cut it into eight slices by hand -- correct art, arithmetic of our own --
-- and the arithmetic is what put the top and bottom edges on a different line
-- from the sides. A nine-slice has a dozen numbers in it and every one is a
-- chance to be a pixel out.
--
-- So this hands the whole job to `SetBackdrop`, which is the API that draws
-- these frames for Blizzard's own tooltips and dialogs. No slices, no texture
-- coordinates, no insets of our invention: a table naming the files and the
-- client places them.
--
-- The reason it was avoided -- that `SetBackdrop` needs `BackdropTemplate` on
-- retail and is native on Classic -- is real and is handled where it belongs,
-- in `Compat.CreateBackdropFrame`, rather than by writing a second nine-slice.
-- `GameBorder` survives below as the fallback for a client that has neither,
-- which is no client we currently ship to.
local BACKDROPS = {
    -- What every floating readout in WoW sits on. Thin gold line, dark fill.
    tooltip = {
        bgFile   = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 16,
        insets = { left = 5, right = 5, top = 5, bottom = 5 },
    },
    -- What "are you sure?" looks like in this game. Heavier, and deliberately
    -- so: the dialogs it is used for are the ones that wipe a character's
    -- languages or end a sixty-level run.
    dialog = {
        bgFile   = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    },
    -- The same dialog border in its gold casting, at half size: a thin bronze
    -- line with small cornerpieces, to match the bronze frame Forever puts
    -- round its windows. The art is bronze already; nothing here tints it.
    bronze = {
        bgFile   = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
        tile = true, tileSize = 16, edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    },
    -- The achievement window's frame, as Blizzard's own BACKDROP_ACHIEVEMENTS_0_64
    -- declares it on Retail, Classic and Classic Era alike. No fill: the wood
    -- goes round whatever the frame lays underneath it.
    wood = {
        edgeFile = "Interface\\AchievementFrame\\UI-Achievement-WoodBorder",
        edgeSize = 64, tileEdge = true,
        insets = { left = 0, right = 0, top = 0, bottom = 0 },
    },
}
Compat.BACKDROPS = BACKDROPS

-- The wood in one 64px segment of that border's strip runs from column 5 to
-- column 23; the rest is transparent. Column 6 is a grey bevel, a rim on the
-- frame's outer edge but a silver stripe down a divider, so the divider's cut
-- starts at column 7.
local WOOD_FILE = BACKDROPS.wood.edgeFile
local WOOD_L, WOOD_R, WOOD_W = 7 / 512, 24 / 512, 17

-- A frame that can wear one of the above.
--
-- `BackdropTemplate` has to be asked for at creation: the mixin's SetBackdrop
-- drives a nine-slice that the template's XML declares, so mixing it into a
-- frame afterwards gives you the method without the thing it draws on. An
-- unknown template name throws, hence the pcall -- and a client that has
-- SetBackdrop natively needs no template at all.
--
-- The probes are unnamed and the named frame is made exactly once. Making it
-- plain first and again with the template left two frames under one global
-- name, and the hidden one was what other addons found by that name:
-- ForeverImmersion faded the invisible copy of the language bar.
function Compat.CreateBackdropFrame(frameType, name, parent)
    frameType = frameType or "Frame"
    local plain = CreateFrame(frameType, nil, parent)
    plain:Hide()
    if type(plain.SetBackdrop) == "function" then
        return CreateFrame(frameType, name, parent), true
    end
    local ok, probe = pcall(CreateFrame, frameType, nil, parent, "BackdropTemplate")
    if ok and probe and type(probe.SetBackdrop) == "function" then
        probe:Hide()
        local okReal, real = pcall(CreateFrame, frameType, name, parent, "BackdropTemplate")
        if okReal and real then return real, true end
    end
    return CreateFrame(frameType, name, parent), false
end

-- Dress `frame` in one of the named backdrops. Returns the same
-- `{ SetColor }` handle the two older borders did, so a caller that recolours
-- its edge to signal state keeps working -- though most should not: tinting
-- Blizzard's border art a saturated colour is what made the language bar look
-- like a green rectangle rather than like a tooltip.
function Compat.Backdrop(frame, kind, bgR, bgG, bgB, bgA)
    local info = BACKDROPS[kind or "tooltip"] or BACKDROPS.tooltip
    if type(frame.SetBackdrop) == "function" then
        frame:SetBackdrop(info)
        if bgR then frame:SetBackdropColor(bgR, bgG, bgB, bgA or 1) end
        return {
            SetColor = function(_, r, g, b, a)
                if frame.SetBackdropBorderColor then
                    frame:SetBackdropBorderColor(r, g, b, a or 1)
                end
            end,
        }
    end

    -- No SetBackdrop on this client. Same art, placed by hand.
    local bg = frame:CreateTexture(nil, "BACKGROUND")
    local inset = info.insets.left
    bg:SetPoint("TOPLEFT", inset, -inset)
    bg:SetPoint("BOTTOMRIGHT", -inset, inset)
    bg:SetTexture(info.bgFile)
    bg:SetVertexColor(bgR or 1, bgG or 1, bgB or 1, bgA or 1)
    return Compat.GameBorder(frame, info.edgeSize)
end

-- 1px edge border drawn on a frame's own BORDER layer (never covers content).
-- Still here for the places that want a hairline rather than a frame -- the
-- toast's styles define their own border colour, and an input box is a line.
-- Anything that is meant to look like part of WoW wants Compat.Backdrop.
function Compat.AddBorder(frame, r, g, b, a)
    local function edge()
        local t = frame:CreateTexture(nil, "BORDER")
        Compat.SolidTexture(t, r, g, b, a)
        return t
    end
    local top = edge();    top:SetPoint("TOPLEFT");       top:SetPoint("TOPRIGHT");       top:SetHeight(1)
    local bottom = edge(); bottom:SetPoint("BOTTOMLEFT"); bottom:SetPoint("BOTTOMRIGHT"); bottom:SetHeight(1)
    local left = edge();   left:SetPoint("TOPLEFT");      left:SetPoint("BOTTOMLEFT");    left:SetWidth(1)
    local right = edge();  right:SetPoint("TOPRIGHT");    right:SetPoint("BOTTOMRIGHT");   right:SetWidth(1)

    -- Handed back so a border can be recolored later to signal state (the
    -- floating bar goes green/red for in/out of character). Callers that just
    -- want a static frame can ignore the return, as most do.
    local edges = { top, bottom, left, right }
    return {
        edges = edges,
        SetColor = function(self, nr, ng, nb, na)
            for i = 1, #self.edges do
                Compat.SolidTexture(self.edges[i], nr, ng, nb, na)
            end
        end,
    }
end

--=========================================================================--
--  Options panel: create / register / open.
--  Settings.RegisterCanvasLayoutCategory / RegisterAddOnCategory /
--  RegisterCanvasLayoutSubcategory + Settings.OpenToCategory.
--=========================================================================--
ns._optionCategories = ns._optionCategories or {}

function Compat.CreateOptionsPanel(globalName)
    -- The Settings canvas reparents the frame anyway, so UIParent is fine.
    local f = CreateFrame("Frame", globalName, UIParent)
    f:Hide()
    return f
end

-- The game's own minimal scroll bar, worn by our plain vertical Slider: the
-- 8px track, the bronze three-part thumb and the chevron steppers, by atlas
-- name from Blizzard's MinimalScrollBar.xml. Not the template itself -- that
-- is a ScrollBox control, and the Slider underneath is what works on every
-- client. Where the atlases are missing the bar keeps its plain look.
--
-- The slider is the track only, so the caller anchors it
-- `Compat.ScrollBarGap()` in from each end of the room it has; the steppers
-- sit in that gap. Its width is `Compat.ScrollBarWidth()`. `step` is how far
-- one click on a stepper moves the value. Returns true when it skinned.
local SB = {
    ARROW_GAP = 19, MIN_THUMB = 23,
    TRACK = { "minimal-scrollbar-track-top", "!minimal-scrollbar-track-middle",
              "minimal-scrollbar-track-bottom" },
    THUMB = "minimal-scrollbar-small-thumb-",
    ARROW = "minimal-scrollbar-arrow-",
}
function SB.atlasInfo(name)
    local info = (C_Texture and C_Texture.GetAtlasInfo) or _G.GetAtlasInfo
    if not info then return nil end
    local ok, res = pcall(info, name)
    return ok and type(res) == "table" and res or nil
end
function Compat.HasMinimalScrollBar()
    return SB.atlasInfo("minimal-scrollbar-track-top") ~= nil
        and SB.atlasInfo(SB.THUMB .. "middle") ~= nil
        and SB.atlasInfo(SB.ARROW .. "top") ~= nil
end

function Compat.ScrollBarGap()
    return Compat.HasMinimalScrollBar() and SB.ARROW_GAP or 0
end
function Compat.ScrollBarWidth(plain)
    return Compat.HasMinimalScrollBar() and 8 or plain
end

function Compat.SkinScrollBar(bar, step)
    if not Compat.HasMinimalScrollBar() then return false end
    bar:SetWidth(8)
    if SB.atlasInfo(SB.TRACK[2]) == nil then
        SB.TRACK[2] = "minimal-scrollbar-track-middle"
    end

    local tb = bar:CreateTexture(nil, "BACKGROUND")
    tb:SetAtlas(SB.TRACK[1], true)
    tb:SetPoint("TOP")
    local te = bar:CreateTexture(nil, "BACKGROUND")
    te:SetAtlas(SB.TRACK[3], true)
    te:SetPoint("BOTTOM")
    local tm = bar:CreateTexture(nil, "BACKGROUND")
    tm:SetAtlas(SB.TRACK[2], false)
    tm:SetPoint("TOPLEFT", tb, "BOTTOMLEFT")
    tm:SetPoint("BOTTOMRIGHT", te, "TOPRIGHT")
    -- The plain look's own track, if the caller drew one, would show round it.
    for _, r in ipairs({ bar:GetRegions() }) do
        if r ~= tb and r ~= te and r ~= tm and r.SetAlpha then r:SetAlpha(0) end
    end

    -- The Slider keeps the value; the thumb is our own button. A Slider's
    -- built-in thumb goes on measuring the size it had when it was set, so
    -- one that grows with the page drew out of step with the value and took
    -- clicks on its lower half for clicks on the track. The Slider stops
    -- taking the mouse at all, and its thumb is an invisible sliver.
    bar:EnableMouse(false)
    local ghost = bar:CreateTexture(nil, "ARTWORK")
    ghost:SetSize(8, 1)
    ghost:SetAlpha(0)
    bar:SetThumbTexture(ghost)

    local capTop = SB.atlasInfo(SB.THUMB .. "top") or {}
    local capBot = SB.atlasInfo(SB.THUMB .. "bottom") or {}
    bar._capH = (capTop.height or 4) + (capBot.height or 4)
    local thumb = CreateFrame("Button", nil, bar)
    thumb:SetWidth(8)
    thumb:SetHeight(SB.MIN_THUMB)
    thumb:SetPoint("TOP", bar, "TOP", 0, 0)
    local top = thumb:CreateTexture(nil, "ARTWORK")
    top:SetAtlas(SB.THUMB .. "top", true)
    top:SetPoint("TOP")
    local bot = thumb:CreateTexture(nil, "ARTWORK")
    bot:SetAtlas(SB.THUMB .. "bottom", true)
    bot:SetPoint("BOTTOM")
    local mid = thumb:CreateTexture(nil, "ARTWORK")
    mid:SetAtlas(SB.THUMB .. "middle")
    mid:SetPoint("TOPLEFT", top, "BOTTOMLEFT")
    mid:SetPoint("BOTTOMRIGHT", bot, "TOPRIGHT")
    bar.thumb = thumb
    bar._thumbParts = { top = top, middle = mid, bottom = bot }

    local function place()
        local lo, hi = bar:GetMinMaxValues()
        local travel = math.max(0, (bar:GetHeight() or 0) - (thumb:GetHeight() or 0))
        local frac = (hi > lo) and ((bar:GetValue() - lo) / (hi - lo)) or 0
        thumb:ClearAllPoints()
        thumb:SetPoint("TOP", bar, "TOP", 0, -travel * math.max(0, math.min(1, frac)))
    end
    bar._placeThumb = place
    -- Wrapped rather than hooked: both callers set OnValueChanged after this,
    -- and SetScript throws away any hook laid on the script before it.
    bar:HookScript("OnSizeChanged", place)
    local setRange, setValue = bar.SetMinMaxValues, bar.SetValue
    function bar:SetMinMaxValues(lo, hi)
        setRange(self, lo, hi)
        place()
    end
    function bar:SetValue(v)
        setValue(self, v)
        place()
    end

    local state, dragging
    local function thumbState(s)
        state = s
        local sfx = s and ("-" .. s) or ""
        top:SetAtlas(SB.THUMB .. "top" .. sfx, true)
        bot:SetAtlas(SB.THUMB .. "bottom" .. sfx, true)
        mid:SetAtlas(SB.THUMB .. "middle" .. sfx)
    end
    local function cursorY(self)
        local _, y = GetCursorPosition()
        return (y or 0) / ((self.GetEffectiveScale and self:GetEffectiveScale()) or 1)
    end
    thumb:SetScript("OnEnter", function() if not dragging then thumbState("over") end end)
    thumb:SetScript("OnLeave", function() if not dragging then thumbState(nil) end end)
    -- Dragging down the screen is down the page: the cursor's y falls as it
    -- moves down, so the distance travelled is start minus now.
    thumb:SetScript("OnMouseDown", function(self, button)
        if button and button ~= "LeftButton" then return end
        dragging = { y = cursorY(self), v = bar:GetValue() }
        thumbState("down")
        self:SetScript("OnUpdate", function(me)
            local lo, hi = bar:GetMinMaxValues()
            local travel = (bar:GetHeight() or 0) - (me:GetHeight() or 0)
            if travel <= 0 or hi <= lo then return end
            local v = dragging.v + (dragging.y - cursorY(me)) / travel * (hi - lo)
            bar:SetValue(math.max(lo, math.min(hi, v)))
        end)
    end)
    thumb:SetScript("OnMouseUp", function(self)
        dragging = nil
        self:SetScript("OnUpdate", nil)
        thumbState(self:IsMouseOver() and "over" or nil)
    end)

    -- A click on the track pages toward it, as the game's own bar does.
    local track = CreateFrame("Button", nil, bar)
    track:SetAllPoints()
    track:SetFrameLevel(math.max(0, thumb:GetFrameLevel() - 1))
    track:SetScript("OnClick", function(self)
        local lo, hi = bar:GetMinMaxValues()
        if hi <= lo then return end
        local y = cursorY(self)
        local thumbMid = ((thumb:GetTop() or 0) + (thumb:GetBottom() or 0)) / 2
        local dir = (y < thumbMid) and 1 or -1
        local page = math.max(step or 32, bar._page or 0)
        bar:SetValue(math.max(lo, math.min(hi, bar:GetValue() + dir * page)))
    end)
    bar.track = track

    -- The thumb is as long as the share of the content in view, the way the
    -- game's own is; never shorter than Blizzard's usable minimum.
    function bar:SetThumbFraction(frac)
        frac = math.max(0, math.min(1, frac or 1))
        local h = math.max(SB.MIN_THUMB, (self:GetHeight() or 0) * frac)
        thumb:SetHeight(h)
        local lo, hi = self:GetMinMaxValues()
        -- One page is what is in view, in the value's own units.
        self._page = (frac > 0 and frac < 1) and (hi - lo) * frac / (1 - frac) or 0
        place()
    end

    local function stepper(dir)
        local b = CreateFrame("Button", nil, bar)
        b:SetSize(17, 11)
        if dir == "top" then
            b:SetPoint("BOTTOM", bar, "TOP", 0, SB.ARROW_GAP - 11)
        else
            b:SetPoint("TOP", bar, "BOTTOM", 0, -(SB.ARROW_GAP - 11))
        end
        local t = b:CreateTexture(nil, "BACKGROUND")
        t:SetAllPoints()
        t:SetAtlas(SB.ARROW .. dir)
        local function state(s) t:SetAtlas(SB.ARROW .. dir .. (s and ("-" .. s) or "")) end
        b:SetScript("OnEnter", function() state("over") end)
        b:SetScript("OnLeave", function() state(nil) end)
        b:SetScript("OnMouseDown", function() state("down") end)
        b:SetScript("OnMouseUp", function(self) state(self:IsMouseOver() and "over" or nil) end)
        b:SetScript("OnClick", function()
            local lo, hi = bar:GetMinMaxValues()
            local v = bar:GetValue() + (dir == "top" and -1 or 1) * (step or 32)
            bar:SetValue(math.max(lo, math.min(hi, v)))
        end)
        b.tex = t
        return b
    end
    bar.back, bar.forward = stepper("top"), stepper("bottom")
    bar._minimal = true
    return true
end

-- Wrap a panel's contents in a vertical scroll region so a tall layout never
-- spills outside the options window. Returns a `content` frame to parent/anchor
-- everything to (instead of the panel itself). The content frame gets a
-- :SetContentHeight(px) method; call it once the layout's total height is known.
-- A slim scrollbar appears only when the content is taller than the viewport.
function Compat.CreateScrollContent(panel, contentHeight)
    local BARW = 16

    local scroll = CreateFrame("ScrollFrame", nil, panel)
    scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, 0)
    scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -(BARW + 6), 0)
    scroll:EnableMouseWheel(true)

    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(560, contentHeight or 600)
    scroll:SetScrollChild(content)

    -- Vertical scrollbar: a plain slider with a solid thumb (no template needed,
    -- so it is immune to retail's template churn).
    local bar = CreateFrame("Slider", nil, panel)
    bar:SetOrientation("VERTICAL")
    local barW, gap = Compat.ScrollBarWidth(BARW), Compat.ScrollBarGap()
    -- Centred where the plain bar's middle was, whatever its width.
    local right = -4 - (BARW - barW) / 2
    bar:SetWidth(barW)
    bar:SetPoint("TOPRIGHT", panel, "TOPRIGHT", right, -4 - gap)
    bar:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", right, 4 + gap)
    bar:SetMinMaxValues(0, 1)
    bar:SetValueStep(1)
    if bar.SetObeyStepOnDrag then bar:SetObeyStepOnDrag(true) end
    bar:SetValue(0)
    local track = bar:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints()
    Compat.SolidTexture(track, 1, 1, 1, 0.06)
    local thumb = bar:CreateTexture(nil, "ARTWORK")
    thumb:SetSize(BARW, 48)
    Compat.SolidTexture(thumb, 0.55, 0.5, 0.72, 0.9)
    bar:SetThumbTexture(thumb)
    Compat.SkinScrollBar(bar, 32)

    local syncing = false
    local function updateRange()
        local vh = scroll:GetHeight() or 0
        local ch = content:GetHeight() or 0
        local range = ch - vh
        if range < 1 then range = 0 end
        bar:SetMinMaxValues(0, range)
        bar:SetShown(range > 0)
        if rawget(bar, "SetThumbFraction") and ch > 0 then bar:SetThumbFraction(vh / ch) end
        local v = scroll:GetVerticalScroll()
        if v > range then
            syncing = true
            scroll:SetVerticalScroll(range)
            bar:SetValue(range)
            syncing = false
        end
    end

    bar:SetScript("OnValueChanged", function(self, value)
        if syncing then return end
        syncing = true
        scroll:SetVerticalScroll(value)
        syncing = false
    end)
    scroll:SetScript("OnSizeChanged", function(self, w)
        if w and w > 0 then content:SetWidth(w) end
        updateRange()
    end)
    scroll:SetScript("OnScrollRangeChanged", function() updateRange() end)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local _, maxv = bar:GetMinMaxValues()
        local v = self:GetVerticalScroll() - delta * 32
        if v < 0 then v = 0 elseif v > maxv then v = maxv end
        syncing = true
        self:SetVerticalScroll(v)
        bar:SetValue(v)
        syncing = false
    end)

    panel._scroll, panel._content, panel._scrollbar = scroll, content, bar
    function content:SetContentHeight(h)
        self:SetHeight(h)
        updateRange()
    end
    return content
end

function Compat.RegisterOptionsPanel(frame, name, parentName)
    frame.name = name
    if parentName then frame.parent = parentName end

    if Compat.hasSettingsAPI then
        local category
        local parentCategory = parentName and ns._optionCategories[parentName]
        if parentCategory and Settings.RegisterCanvasLayoutSubcategory then
            category = Settings.RegisterCanvasLayoutSubcategory(parentCategory, frame, name)
        else
            category = Settings.RegisterCanvasLayoutCategory(frame, name)
            if category and Settings.RegisterAddOnCategory then
                Settings.RegisterAddOnCategory(category)
            end
        end
        ns._optionCategories[name] = category
        frame._settingsCategory = category
    end
end

-- A single, shared, draggable window that hosts ONE options panel at a time
-- (main panel, learned, trainer, ...). The Language Trainer always uses this, and
-- it also backs any panel we can't hand to the Settings tree. Navigation model:
--   * A panel with no frame._backAction is the "home" and shows a close (X).
--   * A panel that defines frame._backAction (a function) shows a Back button
--     that runs it (returning to the home panel) instead of closing.
-- The hosted panel is returned to its original parent when swapped out or closed.
local sharedWindow

local function detachCurrent(win)
    local cur = win._current
    if not cur then return end
    cur:SetParent(cur._originalParent or UIParent)
    cur:ClearAllPoints()
    cur:Hide()
    win._current = nil
end

local function ensureStandaloneWindow()
    if sharedWindow then return sharedWindow end

    local win = Compat.CreateBackdropFrame("Frame", "TonguesOfAzerothWindow", UIParent)
    win:SetFrameStrata("DIALOG")
    win:SetToplevel(true)
    win:SetSize(600, 600)
    win:SetPoint("CENTER")
    win:EnableMouse(true)
    win:SetMovable(true)
    if win.SetClampedToScreen then win:SetClampedToScreen(true) end

    -- A window the size of a panel, so it takes the dialog frame rather than
    -- the tooltip one -- the tooltip border is sixteen pixels of art and looks
    -- like a thread stretched around something this big.
    Compat.Backdrop(win, "dialog")

    local titlebar = CreateFrame("Frame", nil, win)
    titlebar:SetPoint("TOPLEFT", 0, 0)
    titlebar:SetPoint("TOPRIGHT", -100, 0)   -- room for the back + close buttons
    titlebar:SetHeight(26)
    titlebar:EnableMouse(true)
    titlebar:RegisterForDrag("LeftButton")
    titlebar:SetScript("OnDragStart", function() win:StartMoving() end)
    titlebar:SetScript("OnDragStop", function() win:StopMovingOrSizing() end)
    local tbg = titlebar:CreateTexture(nil, "ARTWORK")
    tbg:SetAllPoints()
    Compat.SolidTexture(tbg, 0.12, 0.10, 0.16, 1)
    local ttext = titlebar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    ttext:SetPoint("LEFT", 10, 0)
    win.titleText = ttext

    -- Close (X) button - shown on the home/main panel.
    local close = CreateFrame("Button", nil, win)
    close:SetSize(28, 26)
    close:SetPoint("TOPRIGHT", -2, -1)
    close:SetFrameLevel(win:GetFrameLevel() + 5)   -- above the drag title bar
    close:RegisterForClicks("LeftButtonUp")
    local cx = close:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    cx:SetPoint("CENTER", 0, 0)
    cx:SetText("X")
    cx:SetTextColor(1, 0.82, 0)
    local chl = close:CreateTexture(nil, "HIGHLIGHT")
    chl:SetAllPoints()
    Compat.SolidTexture(chl, 1, 1, 1, 0.22)
    close:SetScript("OnEnter", function() cx:SetTextColor(1, 1, 1) end)
    close:SetScript("OnLeave", function() cx:SetTextColor(1, 0.82, 0) end)
    close:SetScript("OnClick", function() win:Hide() end)
    win.closeBtn = close

    -- Back button - shown on sub-panels (in addition to the close X); runs the
    -- current panel's _backAction. Sits just left of the close button.
    local back = CreateFrame("Button", nil, win)
    back:SetPoint("TOPRIGHT", close, "TOPLEFT", -4, -1)
    back:SetFrameLevel(win:GetFrameLevel() + 5)
    back:RegisterForClicks("LeftButtonUp")
    Compat.PanelButton(back, L["< Back"], 64, 22)
    back:SetScript("OnClick", function()
        local cur = win._current
        local action = cur and cur._backAction
        if action then action() end
        -- If the action didn't swap the hosted panel (e.g. modern clients open
        -- the native Settings panel instead of reusing this window), close this
        -- window so it doesn't linger behind the settings UI.
        if win._current == cur then win:Hide() end
    end)
    win.backBtn = back

    -- Escape closes the window, like other WoW dialogs.
    local wname = win:GetName()
    if wname then tinsert(UISpecialFrames, wname) end

    win:SetScript("OnHide", function() detachCurrent(win) end)

    sharedWindow = win
    return win
end

function Compat.ShowStandalone(frame)
    if not frame then return end
    local win = ensureStandaloneWindow()

    if win._current and win._current ~= frame then
        detachCurrent(win)
    end

    frame._originalParent = frame._originalParent or frame:GetParent()
    frame:SetParent(win)
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", 10, -30)
    frame:SetPoint("BOTTOMRIGHT", -10, 10)
    frame:Show()
    win._current = frame

    win.titleText:SetText(frame.name or L["Options"])
    -- The close (X) is always available so any panel can be dismissed. Sub-panels
    -- (those with a _backAction) additionally get a Back button beside it.
    win.closeBtn:Show()
    if frame._backAction then win.backBtn:Show() else win.backBtn:Hide() end

    win:Show()
    if win.Raise then win:Raise() end
    if type(frame.refresh) == "function" then frame.refresh() end
end

--=========================================================================--
--  The addon's own window: a page list down the left, one page on the right.
--=========================================================================--
-- Total RP 3's shape, which is what players asked for by name. Blizzard's
-- settings tree is a list of every addon's pages in one sidebar; nesting our
-- own sub-pages a level deeper is the most it allows, and a page about chat
-- channels sat three clicks from the tongue it was configuring. This window is
-- Glyphic's alone, so it can group the pages by what they are for -- the
-- things you play with on top, the settings you set once under "Settings".
--
-- Pages are the same frames the settings tree used to host. They are
-- reparented into the window when opened, exactly as ShowStandalone does, so
-- nothing inside a panel knows which of the two it is living in.
--
-- Entries are kept in the order they are added, which is the order they are
-- listed. A group (`Compat.AddPageGroup`) has no frame of its own: clicking it
-- opens its first child, and its children are listed under it, indented,
-- while any one of them is the page on show.
local NAV = {
    W = 940, H = 660,     -- the window
    COL = 212,            -- the page list, inset to inset
    EDGE = 28,            -- clear of the wood frame, which is 23px deep
    WOOD_GLOW = 0.6,      -- how much brighter than the art the wood is drawn
    SPLIT = 26,           -- list to page, with the wood divider in it
    BTN_H = 32, SUB_H = 28, GAP = 2,
    entries = {}, byName = {}, byFrame = {},
    -- The inscription at a parchment page's foot: five of the old glyph
    -- pane's twenty runes, the middle one largest and brightest.
    RUNE_SIZES = { 40, 48, 56, 48, 40 },
    RUNE_ALPHA = { 0.16, 0.22, 0.3, 0.22, 0.16 },
    RUNE_COUNT = 20,
}
Compat.NAV = NAV

-- Each parchment page its own five runes. Stepping by 7 through 20 (coprime)
-- visits every rune, and a page's start moves by 11, so no two of the first
-- several pages share a sequence or even a middle rune.
function NAV.RunesFor(seed)
    if not seed then return nil end
    local out = {}
    for k = 0, #NAV.RUNE_SIZES - 1 do
        out[k + 1] = ((seed - 1) * 11 + k * 7) % NAV.RUNE_COUNT + 1
    end
    return out
end

local function navEntry(name, frame, parentName, opts)
    local e = NAV.byName[name]
    if not e then
        e = { name = name, children = {} }
        NAV.byName[name] = e
        local parent = parentName and NAV.byName[parentName]
        if parent then
            e.parent = parent
            parent.children[#parent.children + 1] = e
        else
            NAV.entries[#NAV.entries + 1] = e
        end
    end
    if frame then
        e.frame = frame
        NAV.byFrame[frame] = e
        frame._navEntry = e
    end
    if opts and opts.ruleAbove then e.ruleAbove = true end
    if opts and opts.background then e.background = opts.background end
    if opts and opts.shade then e.shade = opts.shade end
    if e.background == "parchment" and not e.runeSeed then
        NAV.parchments = (NAV.parchments or 0) + 1
        e.runeSeed = NAV.parchments
    end
    if NAV.win then NAV.Reflow() end
    return e
end

-- A page in the list. `parentName` names a group (or another page) to file it
-- under; nil puts it at the top level.
function Compat.AddPage(frame, name, parentName, opts)
    frame.name = name
    return navEntry(name, frame, parentName, opts)
end

-- A heading with pages under it and no page of its own.
function Compat.AddPageGroup(name, opts)
    return navEntry(name, nil, nil, opts)
end

-- Every page in list order, for anything that has to walk them (the tests,
-- and the refresh that redraws whichever page is up).
function Compat.Pages()
    local out = {}
    local function walk(list)
        for i = 1, #list do
            out[#out + 1] = list[i]
            walk(list[i].children)
        end
    end
    walk(NAV.entries)
    return out
end

local function firstPage(e)
    if e.frame then return e end
    for i = 1, #e.children do
        local hit = firstPage(e.children[i])
        if hit then return hit end
    end
end

-- The achievement window's category plate: a dark body inside a warm
-- gold-brown rim. In the 256x32 file the plate itself is opaque from column
-- 5 to 161 and row 5 to 22; around that is drop shadow and nothing. The
-- texture is cropped to exactly the plate, so the button's own rectangle is
-- the plate's edge and nothing drawn inside the button can spill past the
-- rim. Stretched to the button the way Blizzard stretches it, never cut into
-- caps and a middle.
local PLATE = "Interface\\AchievementFrame\\UI-Achievement-Category-Background"
-- Exactly the copper rim (x 8-160, y 5-22). The art has a dark drop shadow
-- baked in round it, which on parchment reads as a black box.
local PLATE_TC = { 8 / 256, 161 / 256, 5 / 32, 23 / 32 }
Compat.NAV_PLATE = PLATE

local function plateTexture(b, layer, sub)
    local t = b:CreateTexture(nil, layer, nil, sub)
    t:SetAllPoints()
    t:SetTexture(PLATE)
    t:SetTexCoord(PLATE_TC[1], PLATE_TC[2], PLATE_TC[3], PLATE_TC[4])
    return t
end

-- A copper sheen inside the rim: brightest along the middle, gone at the top
-- and bottom edges, which is what makes a flat plate read as a raised button
-- -- and, since it reaches nothing at either edge, it can't show past the
-- rounded corners. Two halves, each fading out from the middle line.
-- Copper and bronze because that is Forever's palette; this is our own
-- colour on our own texture, never a tint on the plate's art.
local function sheen(b, layer, sub, r, g, bl, mid, edge)
    local inset = 3
    local top = b:CreateTexture(nil, layer, nil, sub)
    top:SetPoint("TOPLEFT", inset, -2)
    top:SetPoint("BOTTOMRIGHT", b, "RIGHT", -inset, 0)
    Compat.GradientTexture(top, "VERTICAL", r, g, bl, mid, edge)
    local bottom = b:CreateTexture(nil, layer, nil, sub)
    bottom:SetPoint("TOPLEFT", b, "LEFT", inset, 0)
    bottom:SetPoint("BOTTOMRIGHT", -inset, 2)
    Compat.GradientTexture(bottom, "VERTICAL", r, g, bl, edge, mid)
    return {
        top = top, bottom = bottom,
        SetShown = function(_, on) top:SetShown(on); bottom:SetShown(on) end,
    }
end

-- The radiant glyph ring from the old glyph pane, faint, for empty space.
-- Drawn on black, so added over a dark ground only the runes and light
-- remain. Its rays run out to the corners of the square they are cut from,
-- so it is masked to a circle where the client can: otherwise the light
-- stops in two straight edges either side of the ring.
function Compat.GlyphSigil(parent, size, alpha, sublevel)
    local t = parent:CreateTexture(nil, "BACKGROUND", nil, sublevel or 1)
    t:SetSize(size, size)
    t:SetTexture("Interface\\Spellbook\\UI-GlyphFrame")
    t:SetTexCoord(0, 436/1024, 0, 436/1024)
    t:SetBlendMode("ADD")
    t:SetAlpha(alpha)
    if t.SetMask then t:SetMask("Interface\\CharacterFrame\\TempPortraitAlphaMask") end
    return t
end

-- `centered` letters it in the middle, for a plate used as a tab.
local function navButton(parent, sub, centered)
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(sub and NAV.SUB_H or NAV.BTN_H)

    -- Neutral: the plate as Blizzard draws it, with a faint copper sheen.
    b.plate = plateTexture(b, "BACKGROUND", 1)
    sheen(b, "BACKGROUND", 2, 0.72, 0.45, 0.24, 0.16, 0)

    -- Selected: lit from inside in bronze, so the page you are on reads as a
    -- polished plate rather than a dark one, plus a soft glow on the rim.
    local sel = sheen(b, "BACKGROUND", 3, 0.80, 0.52, 0.26, 0.62, 0.08)
    sel:SetShown(false)
    b.sel = sel

    -- The rim lit gold. The plate drawn again on additive blend: its body is
    -- near black and adds almost nothing, its rim is the bright part and
    -- doubles, so the copy reads as the border glowing. Softly while a page
    -- is selected, fully under the cursor, where the sheen brightens too.
    local selGlow = plateTexture(b, "ARTWORK", 1)
    selGlow:SetBlendMode("ADD")
    selGlow:SetAlpha(0.45)
    selGlow:Hide()
    b.selGlow = selGlow
    local hover = plateTexture(b, "HIGHLIGHT", 1)
    hover:SetBlendMode("ADD")
    hover:SetAlpha(0.9)
    b.hover = hover
    sheen(b, "HIGHLIGHT", 2, 0.85, 0.58, 0.30, 0.22, 0)

    local text = b:CreateFontString(nil, "OVERLAY",
        sub and "GameFontHighlight" or "GameFontNormal")
    if centered then
        text:SetPoint("CENTER", b, "CENTER", 0, 0)
    elseif sub then
        -- Right-aligned, the way TRP files a page under its heading: the
        -- indent says "belongs to the one above" and the ragged left edge
        -- keeps the two levels from reading as one list.
        text:SetPoint("RIGHT", b, "RIGHT", -12, 0)
        text:SetJustifyH("RIGHT")
    else
        text:SetPoint("LEFT", b, "LEFT", 12, 0)
        text:SetJustifyH("LEFT")
    end
    b.text = text

    -- Pressed: the lettering sinks a pixel, the way the game's own buttons do.
    local function textAt(dx, dy)
        text:ClearAllPoints()
        if centered then
            text:SetPoint("CENTER", b, "CENTER", dx, dy)
        elseif sub then
            text:SetPoint("RIGHT", b, "RIGHT", -12 + dx, dy)
        else
            text:SetPoint("LEFT", b, "LEFT", 12 + dx, dy)
        end
    end
    b:SetScript("OnMouseDown", function() textAt(1, -1) end)
    b:SetScript("OnMouseUp", function() textAt(0, 0) end)

    function b:SetSelected(on)
        sel:SetShown(on)
        selGlow:SetShown(on)
        if sub then
            local v = on and 1 or 0.85
            text:SetTextColor(v, v, v, 1)
        else
            -- Gold at rest, as the game letters a list; white once lit.
            text:SetTextColor(1, on and 1 or 0.82, on and 1 or 0, 1)
        end
    end
    return b
end
Compat.PlateButton = navButton

local function contains(e, target)
    if e == target then return true end
    for i = 1, #e.children do
        if contains(e.children[i], target) then return true end
    end
    return false
end

-- Lays the list out from the top, opening the group the current page is in.
-- Rebuilt on every page change rather than kept: there are a dozen buttons,
-- and a list that is only ever drawn whole cannot get out of step with itself.
function NAV.Reflow()
    local win = NAV.win
    if not win then return end
    local col = win.navCol
    local current = win._entry
    local y = -8
    local function place(e, depth)
        -- A place held for a page that has not arrived (the trainer before
        -- login, or one that failed to build) is not drawn at all: a button
        -- that opens nothing reads as broken.
        if not firstPage(e) then
            if e.button then e.button:Hide() end
            if e.rule then e.rule:Hide() end
            return
        end
        if not e.button then
            e.button = navButton(col, depth > 0)
            e.button.text:SetText(e.name)
            e.button:SetScript("OnClick", function()
                local page = firstPage(e)
                if page then Compat.OpenPage(page.frame) end
            end)
        end
        if e.ruleAbove then
            if not e.rule then
                e.rule = Compat.Divider(col)
            end
            e.rule:ClearAllPoints()
            e.rule:SetPoint("TOPLEFT", col, "TOPLEFT", 8, y - 6)
            e.rule:SetPoint("RIGHT", col, "RIGHT", -8, 0)
            e.rule:Show()
            y = y - 14
        end
        local b = e.button
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", col, "TOPLEFT", depth > 0 and 22 or 4, y)
        b:SetPoint("RIGHT", col, "RIGHT", -4, 0)
        b:Show()
        -- A group stays lit while any page under it is open, so the list
        -- says which section you are in as well as which page.
        local open = current and contains(e, current)
        b:SetSelected(open and true or false)
        y = y - b:GetHeight() - NAV.GAP
        for i = 1, #e.children do
            local c = e.children[i]
            if open then
                place(c, depth + 1)
            else
                if c.button then c.button:Hide() end
                if c.rule then c.rule:Hide() end
            end
        end
    end
    for i = 1, #NAV.entries do place(NAV.entries[i], 0) end
end

function Compat.HasTemplate(name)
    local X = C_XMLUtil
    if not (X and X.GetTemplateInfo) then return false end
    local ok, info = pcall(X.GetTemplateInfo, name)
    return ok and info ~= nil
end

local function ensureNavWindow()
    if NAV.win then return NAV.win end

    -- The game's own window where the client has it: PortraitFrameTemplate is
    -- what the character sheet is built from, so the window wears whatever
    -- that client's frames wear -- bronze on Forever -- with the portrait,
    -- title bar and close button in Blizzard's places. The achievement wood
    -- below is the fallback for a client without the template.
    local win
    if Compat.HasTemplate("PortraitFrameTemplate") then
        local ok, f = pcall(CreateFrame, "Frame", "GlyphicWindow", UIParent, "PortraitFrameTemplate")
        if ok and f then win = f end
    end
    local framed = win ~= nil
    if not win then win = Compat.CreateBackdropFrame("Frame", "GlyphicWindow", UIParent) end
    win.framed = framed
    win:SetFrameStrata("HIGH")
    win:SetToplevel(true)
    win:SetSize(NAV.W, NAV.H)
    win:SetPoint("CENTER")
    win:EnableMouse(true)
    win:SetMovable(true)
    if win.SetClampedToScreen then win:SetClampedToScreen(true) end
    win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart", function(self) self:StartMoving() end)
    win:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
    win:Hide()

    -- E: the side and bottom margin inside the frame. TOP: where the page
    -- starts, under the title bar. SPLIT: the gap between list and page.
    local E, TOP, SPLIT = NAV.EDGE, NAV.EDGE, NAV.SPLIT
    if framed then
        -- The user's blend: Forever's bronze on the outside, the achievement
        -- wood just inside it, under the title bar. The wood's frame starts
        -- where the template's own background does (2 in, 21 down).
        if win.SetTitle then win:SetTitle("Glyphic")
        elseif win.TitleContainer then win.TitleContainer.TitleText:SetText("Glyphic") end
        local portrait = win.PortraitContainer and win.PortraitContainer.portrait
        if portrait then portrait:SetTexture("Interface\\AddOns\\Glyphic\\Media\\Glyphic-Mark-On") end
        win.titleText = win.TitleContainer and win.TitleContainer.TitleText
        local holder = Compat.CreateBackdropFrame("Frame", nil, win)
        holder:SetPoint("TOPLEFT", 2, -21)
        holder:SetPoint("BOTTOMRIGHT", -2, 2)
        NAV.BuildWood(win, holder)
        E, TOP = 2 + NAV.EDGE, 21 + NAV.EDGE
    else
        NAV.BuildWood(win, win)
    end
    NAV.margins = { E = E, TOP = TOP, SPLIT = SPLIT }

    local col = framed and Compat.CreateBackdropFrame("Frame", nil, win) or CreateFrame("Frame", nil, win)
    col:SetPoint("TOPLEFT", E, -70)
    col:SetPoint("BOTTOMLEFT", E, E)
    col:SetWidth(NAV.COL)
    if framed then
        -- Outlined in bronze like the page beside it, the way the character
        -- sheet outlines each of its panes.
        Compat.Backdrop(col, "bronze", 0.02, 0.02, 0.02, 0.6)
    end
    local colBg = col:CreateTexture(nil, "BACKGROUND", nil, 2)
    colBg:SetAllPoints()
    Compat.SolidTexture(colBg, 0, 0, 0, 0.35)
    win.navCol = col

    NAV.BuildBody(win, col, E, TOP, SPLIT, framed)
    NAV.win = win
    return win
end

-- The achievement window's wood round `holder`: the whole window on a client
-- without PortraitFrameTemplate, a frame just inside the bronze on one with
-- it. Without the carved steel corners the achievement window lays over its
-- own: the user asked for the steel and stone gone.
function NAV.BuildWood(win, holder)
    -- Placed by the client from the backdrop table. The dark marble goes
    -- underneath it rather than in the backdrop, so it can tile at its own
    -- size and sit inside the frame's inner edge.
    Compat.Backdrop(holder, "wood")

    -- The achievement wood is dark art, and a vertex colour tops out at the
    -- art itself, so it is brightened by drawing it twice: a second copy on
    -- additive blend lifts the wood's own colours without adding one. For the
    -- frame that copy is a second backdrop, so the client places it too; a
    -- client that keeps its backdrop pieces out of GetRegions just gets the
    -- plain wood.
    local function glow(t)
        if t and t.SetBlendMode then
            t:SetBlendMode("ADD")
            t:SetAlpha(NAV.WOOD_GLOW)
        end
    end
    local woodGlow = Compat.CreateBackdropFrame("Frame", nil, holder)
    woodGlow:SetAllPoints(holder)
    woodGlow:SetFrameLevel(holder:GetFrameLevel())
    Compat.Backdrop(woodGlow, "wood")
    for _, r in ipairs({ woodGlow:GetRegions() }) do glow(r) end
    win.woodGlow = woodGlow

    -- On the window, under everything, over the template's own rock.
    local fill = win:CreateTexture(nil, "BACKGROUND", nil, 1)
    fill:SetPoint("TOPLEFT", holder, "TOPLEFT", 16, -16)
    fill:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", -16, 16)
    -- Black first, so a client missing the marble shows a dark window, never
    -- a see-through one.
    Compat.SolidTexture(fill, 0.04, 0.035, 0.03, 0.97)
    local marble = win:CreateTexture(nil, "BACKGROUND", nil, 2)
    marble:SetPoint("TOPLEFT", holder, "TOPLEFT", 16, -16)
    marble:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", -16, 16)
    marble:SetTexture("Interface\\FrameGeneral\\UI-Background-Marble", "REPEAT", "REPEAT")
    if marble.SetHorizTile then marble:SetHorizTile(true); marble:SetVertTile(true) end
    win.woodGlowFn = glow
end

-- Everything inside the frame, whichever frame it is.
function NAV.BuildBody(win, col, E, TOP, SPLIT, framed)
    -- A glyph circle in the empty foot of the list, where TRP keeps its die:
    -- the radiant ring from the old glyph pane, which is drawn on black, so
    -- added over the column its black disappears and only the runes and
    -- light remain, faintly. The list draws over it when it runs long.
    local sigil = Compat.GlyphSigil(col, 200, 0.22, 3)
    sigil:SetPoint("CENTER", col, "BOTTOM", 0, 150)
    win.sigil = sigil

    -- A length of the same wood between the list and the page, as TRP runs
    -- one down its sidebar. Cut from the frame's own left edge and tiled
    -- down: the strip is 64px tall, so the coordinates run past 1 and the
    -- wrap mode repeats it. It runs between the wood's top and bottom edges,
    -- which sit 8px outside the margins.
    for pass = 1, 2 do
        local split = win:CreateTexture(nil, "BORDER", nil, pass)
        split:SetWidth(WOOD_W)
        split:SetPoint("TOP", win, "TOP", 0, -(TOP - 8))
        split:SetPoint("BOTTOM", win, "BOTTOM", 0, E - 8)
        split:SetPoint("LEFT", col, "RIGHT", math.floor((SPLIT - WOOD_W) / 2), 0)
        split:SetTexture(WOOD_FILE, "CLAMP", "REPEAT")
        split:SetTexCoord(WOOD_L, WOOD_R, 0, (NAV.H - 40) / 64)
        if pass == 1 then win.split = split else win.woodGlowFn(split) end
    end

    -- What the page on show is for, behind one icon at the foot of the list,
    -- where TRP keeps its own. A page says so by carrying `pageInfo` (text,
    -- or a function for one that changes); the icon is hidden on a page that
    -- carries none rather than offering a hover with nothing behind it.
    local pageInfo = Compat.InfoButton(win, function()
        local e = win._entry
        local body = e and e.frame and rawget(e.frame, "pageInfo")
        if type(body) == "function" then body = body() end
        if not body or body == "" then return nil end
        return "|cffffd200" .. e.name .. "|r\n\n" .. body
    end, 30)
    pageInfo:SetPoint("BOTTOM", col, "BOTTOM", 0, 12)
    pageInfo:Hide()
    win.pageInfo = pageInfo

    -- The addon's name over the list, where TRP keeps its own. Inside
    -- Forever's frame the portrait and title bar already say it.
    if not framed then
        local mark = win:CreateTexture(nil, "ARTWORK")
        mark:SetSize(32, 32)
        mark:SetPoint("TOPLEFT", E, -E)
        mark:SetTexture("Interface\\AddOns\\Glyphic\\Media\\Glyphic-Mark-On")
        local title = win:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
        title:SetPoint("LEFT", mark, "RIGHT", 8, 0)
        title:SetText("Glyphic")
        win.titleText = title
    end

    -- Where the page goes: a recessed panel to the right of the list.
    local host = Compat.CreateBackdropFrame("Frame", "GlyphicWindowPage", win)
    host:SetPoint("TOPLEFT", win, "TOPLEFT", E + NAV.COL + SPLIT, -TOP)
    host:SetPoint("BOTTOMRIGHT", -E, E)
    Compat.Backdrop(host, "bronze", 0.05, 0.045, 0.04, 0.82)
    win.host = host

    -- Behind a page that asks for it (`AddPage(..., { background =
    -- "parchment" })`): the achievement window's parchment, darkened with a
    -- grey -- never a hue -- until gold and white lettering read on it.
    -- Stretched rather than tiled, because it is a painting with a vignette
    -- round its edge, not a pattern. A page whose text sits in boxes of its
    -- own can ask for less darkening with `shade` (the grey, 0-1).
    local parchment = host:CreateTexture(nil, "BACKGROUND", nil, 3)
    parchment:SetPoint("TOPLEFT", 4, -4)
    parchment:SetPoint("BOTTOMRIGHT", -4, 4)
    parchment:SetTexture("Interface\\AchievementFrame\\UI-Achievement-Parchment-Horizontal")
    parchment:SetVertexColor(0.36, 0.36, 0.36, 1)
    parchment:Hide()
    host.parchment = parchment

    -- A faint inscription along the foot of a parchment page, so a short page
    -- isn't a bare sheet. Added light, like the circle under the list.
    host.runes = {}
    for i = 1, #NAV.RUNE_SIZES do
        local r = host:CreateTexture(nil, "BACKGROUND", nil, 4)
        local size = NAV.RUNE_SIZES[i]
        r:SetSize(size, size)
        r:SetPoint("CENTER", host, "BOTTOM", (i - 3) * 66, 44)
        r:SetBlendMode("ADD")
        r:SetVertexColor(1, 0.85, 0.55)
        r:SetAlpha(NAV.RUNE_ALPHA[i])
        r:Hide()
        host.runes[i] = r
    end

    local close = framed and rawget(win, "CloseButton")
    if not close then
        local okClose, made = pcall(CreateFrame, "Button", nil, win, "UIPanelCloseButton")
        close = (okClose and made) or CreateFrame("Button", nil, win)
        close:SetPoint("TOPRIGHT", -8, -8)
    end
    close:SetScript("OnClick", function() win:Hide() end)
    win.closeBtn = close

    tinsert(UISpecialFrames, "GlyphicWindow")

    -- Hooked, not set: the template may carry an OnHide of its own.
    win:HookScript("OnHide", function(self)
        -- Hidden rather than detached: the page stays parented here, and
        -- hiding it is what makes its OnShow refresh run next time.
        local e = self._entry
        if e and e.frame then e.frame:Hide() end
    end)
end

-- Shows the window at `frame`'s page. Returns false for a frame that is not a
-- page, so a caller can fall back.
function Compat.OpenPage(frame)
    local e = frame and NAV.byFrame[frame]
    if not e then return false end
    local win = ensureNavWindow()
    local prev = win._entry
    if prev and prev ~= e and prev.frame then prev.frame:Hide() end

    frame:SetParent(win.host)
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", win.host, "TOPLEFT", 6, -6)
    frame:SetPoint("BOTTOMRIGHT", win.host, "BOTTOMRIGHT", -6, 6)
    win._entry = e
    win.host.parchment:SetShown(e.background == "parchment")
    local shade = e.shade or 0.36
    win.host.parchment:SetVertexColor(shade, shade, shade, 1)
    local runes = NAV.RunesFor(e.runeSeed)
    for i, r in ipairs(win.host.runes) do
        if runes then r:SetTexture("Interface\\Spellbook\\UI-Glyph-Rune-" .. runes[i]) end
        r:SetShown(runes ~= nil)
    end
    win.pageInfo:SetShown(rawget(frame, "pageInfo") ~= nil)
    NAV.Reflow()
    win:Show()
    if win.Raise then win:Raise() end
    -- After the window, so OnShow runs once the page is actually on screen
    -- and measuring itself against something.
    frame:Hide()
    frame:Show()
    if type(frame.refresh) == "function" then frame.refresh() end
    return true
end

function Compat.IsPageOpen(frame)
    local win = NAV.win
    return win and win:IsShown() and win._entry and win._entry.frame == frame or false
end

function Compat.CloseWindow()
    if NAV.win then NAV.win:Hide() end
end

-- The one entry Glyphic keeps in Blizzard's settings tree. Everything lives
-- in the window now, and a second copy of every page in the tree would be two
-- places to learn and two places to keep in step; but the AddOns list is
-- where a player looks first, so it has to lead somewhere.
function Compat.RegisterLauncher(name, blurb, open)
    local f = Compat.CreateOptionsPanel(nil)
    local title = f:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(name)
    local text = f:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    text:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -10)
    text:SetPoint("RIGHT", f, "RIGHT", -24, 0)
    text:SetJustifyH("LEFT")
    text:SetText(blurb)
    local btn = CreateFrame("Button", nil, f)
    Compat.PanelButton(btn, string.format(L["Open %s"], name), 180, 26)
    btn:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 0, -14)
    btn:SetScript("OnClick", function()
        -- Out of the way first: the game's settings panel takes the screen
        -- and would sit beside the window rather than under it.
        if SettingsPanel and SettingsPanel:IsShown() and HideUIPanel
            and not (InCombatLockdown and InCombatLockdown()) then
            HideUIPanel(SettingsPanel)
        end
        open()
    end)
    f.openButton = btn
    Compat.RegisterOptionsPanel(f, name)
    return f
end

--=========================================================================--
--  Settings rows: an information icon, a label, and the control at the end.
--=========================================================================--
-- TRP's layout, and the reason it reads calmly: every row is the same shape,
-- so the eye runs down one column of labels and one column of controls, and
-- the explanation is one hover away instead of printed under every switch.
-- The icon sits in front of the label so a row with nothing to explain still
-- lines up with its neighbours -- the space is kept whether or not it is used.
local ROW_H = 28
local ROW_LABEL_X = 24

function Compat.OptionRow(parent, label, info)
    local row = CreateFrame("Frame", nil, parent)
    row:SetHeight(ROW_H)
    if info then
        row.info = Compat.InfoButton(row, info)
        row.info:SetPoint("LEFT", row, "LEFT", 2, 0)
    end
    local fs = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    fs:SetPoint("LEFT", row, "LEFT", ROW_LABEL_X, 0)
    fs:SetJustifyH("LEFT")
    fs:SetText(label or "")
    row.label = fs

    -- Pins `ctrl` to the end of the row and stops the label short of it, so
    -- a long label wraps rather than running underneath the control.
    function row:Attach(ctrl, width)
        ctrl:ClearAllPoints()
        ctrl:SetPoint("RIGHT", self, "RIGHT", -4, 0)
        fs:SetPoint("RIGHT", self, "RIGHT", -((width or ctrl:GetWidth() or 0) + 16), 0)
        self.control = ctrl
        return ctrl
    end
    return row
end

-- A checkbox row. Returns the CheckButton, as Compat.CreateCheckbox does, so
-- everything that reads `GetChecked` and `labelText` keeps working; anchor
-- `cb.row`, not the box. Clicking anywhere on the row toggles it, which is
-- what makes a label at the far end of a wide row still feel attached.
function Compat.CheckRow(parent, label, info)
    local row = Compat.OptionRow(parent, label, info)
    local cb = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
    cb:SetSize(26, 26)
    row:Attach(cb, 26)
    cb.row = row
    cb.labelText = row.label
    row:EnableMouse(true)
    row:SetScript("OnMouseUp", function(_, button)
        if button == "LeftButton" and cb:IsEnabled() and cb.Click then cb:Click() end
    end)
    return cb
end

-- Anchors a row under `anchor` and across the page. `indent` nests it under
-- the row above, for a switch that only means something while that one is on.
function Compat.PlaceRow(row, anchor, page, indent, gap)
    row:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", indent or 0, -(gap or 2))
    row:SetPoint("RIGHT", page, "RIGHT", -24, 0)
    return row
end

function Compat.OpenOptionsPanel(frame)
    if not frame then return end
    if Compat.OpenPage(frame) then return end
    if Compat.hasSettingsAPI and frame._settingsCategory then
        Settings.OpenToCategory(frame._settingsCategory:GetID())
        return
    end
    -- No Settings category to open to (an unregistered panel, or a client without
    -- the Settings API): fall back to our own guaranteed standalone window.
    Compat.ShowStandalone(frame)
end

--=========================================================================--
--  Widgets. Built from base frame types + universally-available textures so
--  they render identically on every client (no template churn, no removed
--  UIDropDownMenu).
--=========================================================================--

-- Checkbox with a label to its right. Returns the CheckButton; read/write via
-- native :GetChecked() / :SetChecked(). The label FontString is at .labelText.
function Compat.CreateCheckbox(parent, label)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    local fs = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    fs:SetPoint("LEFT", cb, "RIGHT", 2, 1)
    fs:SetText(label or "")
    cb.labelText = fs
    return cb
end

-- Horizontal slider with a title, min/max captions, and a live value caption.
-- Returns the Slider; the value caption FontString is at .valueText.
function Compat.CreateSlider(parent, minV, maxV, step, titleText, lowText, highText)
    local s = CreateFrame("Slider", nil, parent)
    s:SetOrientation("HORIZONTAL")
    s:SetMinMaxValues(minV, maxV)
    s:SetValueStep(step)
    if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
    s:SetHeight(16)

    local track = s:CreateTexture(nil, "BACKGROUND")
    track:SetPoint("LEFT", 0, 0)
    track:SetPoint("RIGHT", 0, 0)
    track:SetHeight(6)
    Compat.SolidTexture(track, 1, 1, 1, 0.18)

    s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
    local thumb = s:GetThumbTexture()
    if thumb then thumb:SetSize(20, 20) end

    if titleText then
        local title = s:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        title:SetPoint("BOTTOM", s, "TOP", 0, 3)
        title:SetText(titleText)
        s.titleText = title
    end
    if lowText then
        local low = s:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        low:SetPoint("TOPLEFT", s, "BOTTOMLEFT", 0, -2)
        low:SetText(lowText)
    end
    if highText then
        local high = s:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        high:SetPoint("TOPRIGHT", s, "BOTTOMRIGHT", 0, -2)
        high:SetText(highText)
    end

    local val = s:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    val:SetPoint("TOP", s, "BOTTOM", 0, -2)
    s.valueText = val

    -- NOTE for callers: the frame itself is only 16px tall, but the title sits
    -- above it and the low/value/high labels hang ~16px BELOW it, outside the
    -- frame's bounds. Anything anchored to the slider's BOTTOM needs roughly
    -- -30 or more of clearance or it will render on top of those labels.
    return s
end

--=========================================================================--
--  Favorite star art
--  Blizzard's own favorite star -- the one on Auction House searches and
--  profession recipes -- is a texture atlas, and atlases both require an API
--  that older clients lack and have been renamed between expansions. So probe
--  for whichever the running client actually has rather than hardcoding a name,
--  the same way everything else in this file is feature-detected. The last
--  resort is the cooldown starburst, which has shipped since Vanilla.
--=========================================================================--
local STAR_ATLAS_ON = {
    "auctionhouse-icon-favorite",   -- AH search favorites (8.3+)
    "professions-icon-favorites",   -- profession recipe list (10.0+)
    "collections-icon-favorites",
    "PetJournal-FavoritesIcon",
    "friendslist-favorite",
}
local STAR_ATLAS_OFF = {
    "auctionhouse-icon-favorite-empty",
    "professions-icon-favorites-off",
}
local STAR_FALLBACK = "Interface\\Cooldown\\star4"

local starOn, starOff, starResolved

local function firstAtlas(list)
    local info = (C_Texture and C_Texture.GetAtlasInfo) or _G.GetAtlasInfo
    if not info then return nil end
    for i = 1, #list do
        local ok, res = pcall(info, list[i])
        if ok and res then return list[i] end
    end
    return nil
end

local function resolveStars()
    if starResolved then return end
    starResolved = true
    starOn = firstAtlas(STAR_ATLAS_ON)
    starOff = firstAtlas(STAR_ATLAS_OFF)
end

-- Paint `tex` as a favorite star, filled or empty. With no hollow atlas to hand
-- we dim and desaturate the filled one, which reads the same at 16px.
function Compat.SetStar(tex, filled)
    resolveStars()
    local canAtlas = tex.SetAtlas ~= nil
    local function desaturate(on)
        if tex.SetDesaturated then tex:SetDesaturated(on) end
    end

    if filled then
        if canAtlas and starOn then
            tex:SetAtlas(starOn)
            tex:SetVertexColor(1, 1, 1) -- Blizzard's star is already gold
        else
            tex:SetTexture(STAR_FALLBACK)
            tex:SetVertexColor(1, 0.82, 0)
        end
        desaturate(false)
        tex:SetAlpha(1)
    elseif canAtlas and starOff then
        tex:SetAtlas(starOff)
        tex:SetVertexColor(1, 1, 1)
        desaturate(false)
        tex:SetAlpha(0.9)
    elseif canAtlas and starOn then
        tex:SetAtlas(starOn)
        tex:SetVertexColor(1, 1, 1)
        desaturate(true)
        tex:SetAlpha(0.35)
    else
        tex:SetTexture(STAR_FALLBACK)
        tex:SetVertexColor(0.65, 0.65, 0.65)
        desaturate(false)
        tex:SetAlpha(0.4)
    end
end

-- Portable dropdown. API:
--   dd:SetItems({ {text=, value=}, ... })   (an item with header=true is an
--                                            inert section label)
--   dd:SetSelected(value, text)
--   dd:GetValue()
--   dd:Reopen()                             (redraw an open menu in place)
--   dd.onSelect  = function(value) ... end  (called on left-click)
--   dd.onAltClick = function(value) ... end (right-click; leaves the menu open
--                                            and the selection alone)
--   dd.onToggle  = function(value) ... end  (clicking a row's star; set this and
--                                            give items a boolean `toggle` to
--                                            draw one)
-- One click-catcher shared by every dropdown menu.
--
-- A menu you can only dismiss by clicking the dropdown again is a menu you get
-- stuck in -- every other instinct (click the panel, click another control,
-- click the world) leaves it hanging over the UI. The menus are parented to
-- UIParent so they survive being opened inside a ScrollFrame, which also means
-- nothing is positioned to notice the click that ought to close them.
--
-- Full-screen, one strata below the menus themselves: a click inside the menu
-- still reaches the menu, and a click anywhere else lands here. That click is
-- consumed rather than passed through, which is how Blizzard's own dropdowns
-- behave -- the first click outside dismisses, and only then does the UI take
-- clicks again.
local dropdownCatcher, openDropdownMenu

local function hideDropdownCatcher()
    openDropdownMenu = nil
    if dropdownCatcher then dropdownCatcher:Hide() end
end

local function showDropdownCatcher(menu)
    if not dropdownCatcher then
        dropdownCatcher = CreateFrame("Button", nil, UIParent)
        dropdownCatcher:SetAllPoints(UIParent)
        dropdownCatcher:SetFrameStrata("FULLSCREEN")
        dropdownCatcher:EnableMouse(true)
        dropdownCatcher:RegisterForClicks("AnyUp")
        dropdownCatcher:SetScript("OnClick", function()
            if openDropdownMenu then openDropdownMenu:Hide() end
            hideDropdownCatcher()
        end)
        dropdownCatcher:Hide()
    end
    -- Opening a second menu closes the first, so only one is ever live.
    if openDropdownMenu and openDropdownMenu ~= menu then openDropdownMenu:Hide() end
    openDropdownMenu = menu
    dropdownCatcher:Show()
end

-- Fitting a menu to its entries means measuring text, and measuring text is a
-- layout the client performs there and then. That is cheap across a dozen
-- entries and ruinous across thousands, so the number of measurements is held
-- fixed instead of growing with the list: only the longest entries can be the
-- widest one, and length is free to read.
--
-- A handful are kept rather than just one because length and width disagree at
-- the margin -- "WWW" is wider than "iiiiii" and shorter -- and a dozen covers
-- that with room to spare. The cost of guessing low is a menu a few pixels
-- narrower than ideal, not a wrong answer.
local FIT_CANDIDATES = 12
local fitIdx, fitLen = {}, {}

local function longestEntries(items, total)
    local n = 0
    for i = 1, total do
        local len = #(items[i].text or "")
        if n < FIT_CANDIDATES or len > fitLen[n] then
            local pos = (n < FIT_CANDIDATES) and (n + 1) or FIT_CANDIDATES
            while pos > 1 and fitLen[pos - 1] < len do
                fitLen[pos], fitIdx[pos] = fitLen[pos - 1], fitIdx[pos - 1]
                pos = pos - 1
            end
            fitLen[pos], fitIdx[pos] = len, i
            if n < FIT_CANDIDATES then n = n + 1 end
        end
    end
    return n
end

-- The game's own tooltip border, built by hand out of its eight slices.
--
-- SetBackdrop would do this in one call and is not used, for the reason given
-- on AddBorder above: it needs BackdropTemplate on retail, exists natively on
-- Classic, and the shape of the thing has already changed once. The texture
-- has not.
--
-- An edge file is one strip cut into eight equal pieces, in this order: left,
-- right, top, bottom, then the four corners clockwise from top-left. The top
-- and bottom pieces are stored rotated a quarter turn anticlockwise, which is
-- why those two are placed with the eight-argument SetTexCoord -- it maps the
-- four screen corners onto four texture points and so can turn them back.
-- Each slice is pulled in by a 128th to stop the neighbouring piece bleeding
-- into it, which is the same inset Blizzard's own nine-slice uses.
local EDGE = "Interface\\Tooltips\\UI-Tooltip-Border"
local function edgeSpan(i)
    return i / 8 + 1 / 128, (i + 1) / 8 - 1 / 128
end

-- Returns the same { SetColor } handle AddBorder does, so a caller that
-- recolours its border to signal state keeps working unchanged.
function Compat.GameBorder(frame, size)
    size = size or 12
    local function piece(layer)
        return frame:CreateTexture(nil, layer or "OVERLAY")
    end
    local parts = {}
    local function add(t) parts[#parts + 1] = t; t:SetTexture(EDGE); return t end

    local corners = {
        { 4, "TOPLEFT" }, { 5, "TOPRIGHT" }, { 6, "BOTTOMLEFT" }, { 7, "BOTTOMRIGHT" },
    }
    local at = {}
    for _, c in ipairs(corners) do
        local t = add(piece())
        t:SetSize(size, size)
        t:SetPoint(c[2])
        local l, r = edgeSpan(c[1])
        t:SetTexCoord(l, r, 0, 1)
        at[c[2]] = t
    end

    local left = add(piece())
    left:SetWidth(size)
    left:SetPoint("TOP", at.TOPLEFT, "BOTTOM")
    left:SetPoint("BOTTOM", at.BOTTOMLEFT, "TOP")
    left:SetTexCoord(select(1, edgeSpan(0)), select(2, edgeSpan(0)), 0, 1)

    local right = add(piece())
    right:SetWidth(size)
    right:SetPoint("TOP", at.TOPRIGHT, "BOTTOM")
    right:SetPoint("BOTTOM", at.BOTTOMRIGHT, "TOP")
    right:SetTexCoord(select(1, edgeSpan(1)), select(2, edgeSpan(1)), 0, 1)

    local top = add(piece())
    top:SetHeight(size)
    top:SetPoint("LEFT", at.TOPLEFT, "RIGHT")
    top:SetPoint("RIGHT", at.TOPRIGHT, "LEFT")
    do
        local l, r = edgeSpan(2)
        top:SetTexCoord(l, 1, r, 1, l, 0, r, 0)
    end

    local bottom = add(piece())
    bottom:SetHeight(size)
    bottom:SetPoint("LEFT", at.BOTTOMLEFT, "RIGHT")
    bottom:SetPoint("RIGHT", at.BOTTOMRIGHT, "LEFT")
    do
        local l, r = edgeSpan(3)
        bottom:SetTexCoord(l, 1, r, 1, l, 0, r, 0)
    end

    return {
        edges = parts,
        SetColor = function(self, r, g, b, a)
            for i = 1, #self.edges do
                self.edges[i]:SetVertexColor(r, g, b, a or 1)
            end
        end,
    }
end

--=========================================================================--
--  Buttons that look like the game's buttons.
--=========================================================================--
-- The addon's own buttons were a flat purple rectangle with a 1px edge, which
-- read as a placeholder sitting on top of WoW rather than as part of it, and
-- gave no visual answer to "is this thing clickable".
--
-- Drawn from the client's own art rather than through UIPanelButtonTemplate.
-- The template has been rebuilt more than once across the flavours we ship
-- to -- it is a nine-slice on retail and three loose textures on Classic Era,
-- with different child names -- and inheriting it would make the button look
-- right on one client and raise an error on another. The *textures* have been
-- in the same place since vanilla and are the part that actually carries the
-- look, so those are what we use.
--
-- Three pieces rather than one stretched sheet: the caps carry the rivets and
-- the bevel, and stretching an 80px plate out to 170 smears both.
local BUTTON_ART = {
    normal   = "Interface\\Buttons\\UI-Panel-Button-Up",
    pushed   = "Interface\\Buttons\\UI-Panel-Button-Down",
    disabled = "Interface\\Buttons\\UI-Panel-Button-Disabled",
}
-- The sheet is 128x32 and the plate occupies its top-left 80x22, so the right
-- edge of every slice is a fraction of 128 and the bottom is 22/32.
local BUTTON_CAP, BUTTON_V = 12, 0.6875
local BUTTON_SLICES = {
    { point = "LEFT",  l = 0,       r = 0.09375 },
    { point = "RIGHT", l = 0.53125, r = 0.625   },
    { point = nil,     l = 0.09375, r = 0.53125 },   -- middle, stretched
}

-- Dress an existing Button so it looks like one of the game's. Returns the
-- button for chaining.
-- A button sized for its English label overflows in French or German, so it
-- widens to fit whatever its label says, and never narrows below the width it
-- was given. Widths set later count as the new minimum. A button stretched
-- between two anchors ignores SetWidth, which is the right answer for it too.
function Compat.FitToText(btn, fs, width)
    if not (fs and fs.SetText and fs.GetStringWidth) then return end
    local rawSetWidth, rawSetSize = btn.SetWidth, btn.SetSize
    local minWidth = width or (btn.GetWidth and btn:GetWidth()) or 0
    local function fit()
        local need = (fs:GetStringWidth() or 0) + 2 * BUTTON_CAP + 8
        if rawSetWidth then rawSetWidth(btn, math.max(minWidth, need)) end
    end
    local rawSetText = fs.SetText
    function fs:SetText(...)
        rawSetText(self, ...)
        fit()
    end
    if rawSetWidth then
        function btn:SetWidth(w) minWidth = w or minWidth; fit() end
    end
    if rawSetSize then
        function btn:SetSize(w, h) minWidth = w or minWidth; rawSetSize(self, w, h); fit() end
    end
end

-- The same for a button built from UIPanelButtonTemplate, whose label is set
-- through the button rather than its font string.
function Compat.FitTemplateButton(btn, width)
    local fs = btn.GetFontString and btn:GetFontString()
    if not fs then return end
    Compat.FitToText(btn, fs, width)
    local rawSetText = btn.SetText
    function btn:SetText(...)
        rawSetText(self, ...)
        fs:SetText(fs:GetText())
    end
end

function Compat.PanelButton(btn, label, width, height, font)
    btn:SetSize(width or 110, height or 22)

    local function plate(path, layer)
        local set = {}
        for i = 1, #BUTTON_SLICES do
            local s = BUTTON_SLICES[i]
            local t = btn:CreateTexture(nil, layer)
            t:SetTexture(path)
            if t.SetTexCoord then t:SetTexCoord(s.l, s.r, 0, BUTTON_V) end
            if s.point then
                t:SetPoint("TOP" .. s.point)
                t:SetPoint("BOTTOM" .. s.point)
                t:SetWidth(BUTTON_CAP)
            else
                t:SetPoint("TOPLEFT", BUTTON_CAP, 0)
                t:SetPoint("BOTTOMRIGHT", -BUTTON_CAP, 0)
            end
            set[#set + 1] = t
        end
        return set
    end

    local function show(set, on)
        for i = 1, #set do
            if on then set[i]:Show() else set[i]:Hide() end
        end
    end

    btn._plates = {
        normal   = plate(BUTTON_ART.normal,   "BACKGROUND"),
        pushed   = plate(BUTTON_ART.pushed,   "BACKGROUND"),
        disabled = plate(BUTTON_ART.disabled, "BACKGROUND"),
    }

    local hl = plate("Interface\\Buttons\\UI-Panel-Button-Highlight", "HIGHLIGHT")
    for i = 1, #hl do
        if hl[i].SetBlendMode then hl[i]:SetBlendMode("ADD") end
    end

    local text = btn:CreateFontString(nil, "OVERLAY", font or "GameFontNormal")
    text:SetPoint("CENTER", 0, 0)
    btn.text = text
    Compat.FitToText(btn, text, width or 110)
    text:SetText(label or "")

    -- State kept in upvalues rather than on the frame. Fields hung off a
    -- frame are reachable by anything that can see it, and "is this button
    -- held down" is nobody's business but this function's.
    local pressed, tint = false, nil

    -- The text sits a pixel low when the plate is pressed, the way the game's
    -- does. It is a small thing and it is most of what makes a click feel like
    -- it landed.
    local function dress()
        local enabled = (btn.IsEnabled == nil) or btn:IsEnabled()
        local down = pressed and enabled
        show(btn._plates.normal,   enabled and not down)
        show(btn._plates.pushed,   down)
        show(btn._plates.disabled, not enabled)
        text:ClearAllPoints()
        text:SetPoint("CENTER", down and 1 or 0, down and -1 or 0)
        if not enabled then
            text:SetTextColor(0.5, 0.5, 0.5)
        elseif tint then
            text:SetTextColor(tint[1], tint[2], tint[3])
        else
            text:SetTextColor(1, 0.82, 0)
        end
    end
    btn.Dress = dress

    -- Remembered rather than applied once, because pressing the button
    -- re-dresses it and a colour written straight onto the font string would
    -- be gold again the moment somebody clicked. Used by the floating bar,
    -- where the IC/OOC button's text carries the state.
    function btn:SetTextColor(r, g, b)
        tint = r and { r, g, b } or nil
        dress()
    end

    -- Wrapped rather than hung off OnEnable/OnDisable, because those only fire
    -- in game: the test harness calls Disable() on a plain table and would
    -- never see the art fail to change.
    local rawEnable, rawDisable = btn.Enable, btn.Disable
    if rawEnable then
        function btn:Enable() rawEnable(self); dress() end
    end
    if rawDisable then
        function btn:Disable() rawDisable(self); dress() end
    end

    btn:SetScript("OnMouseDown", function() pressed = true;  dress() end)
    btn:SetScript("OnMouseUp",   function() pressed = false; dress() end)
    btn:SetScript("OnHide",      function() pressed = false; dress() end)

    function btn:SetText(t) text:SetText(t) end
    function btn:GetText() return text:GetText() end

    dress()
    return btn
end

-- The small square sibling of PanelButton: the game's item-slot socket, which
-- is what WoW uses everywhere a single icon is also a button.
--
-- The action bars draw this ring at 1.83x the button, because roughly a third
-- of the file is transparent padding either side of the metal. Copying that
-- ratio onto a twenty-four pixel list button makes a forty-four pixel frame
-- around it, which reaches ten pixels past the button on every side and lands
-- squarely on top of its neighbours -- three controls in a row came out as a
-- pile of overlapping squares.
--
-- So the padding is cropped off instead and the frame drawn at the button's
-- own size. The metal reaches about 48 of the 66 the bars use, which is where
-- the crop and the three-quarter icon both come from: same art, same
-- proportions, nothing drawn outside the button that owns it.
local SLOT_CROP = (1 - 48 / 66) / 2
local SLOT_ICON = 36 / 48

-- `tint` recolours the ring, which is how the accept and discard pair keep
-- saying green and red without a hand-drawn border doing it.
function Compat.IconButton(btn, iconPath, size, tint)
    size = size or 24
    btn:SetSize(size, size)
    local inner = math.floor(size * SLOT_ICON + 0.5)

    local slot = btn:CreateTexture(nil, "BACKGROUND")
    slot:SetPoint("CENTER")
    slot:SetSize(inner, inner)
    slot:SetTexture("Interface\\Buttons\\UI-Slot-Background")

    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("CENTER")
    icon:SetSize(inner, inner)
    icon:SetTexture(iconPath)
    btn.icon = icon

    local ring = btn:CreateTexture(nil, "OVERLAY")
    ring:SetAllPoints()
    ring:SetTexture("Interface\\Buttons\\UI-Quickslot2")
    ring:SetTexCoord(SLOT_CROP, 1 - SLOT_CROP, SLOT_CROP, 1 - SLOT_CROP)
    if tint then ring:SetVertexColor(tint[1], tint[2], tint[3]) end
    btn.ring = ring

    -- Over the icon only. The depress art is the darkened socket floor, so
    -- painting it across the ring as well would dim the frame rather than the
    -- thing that moved.
    local pushed = btn:CreateTexture(nil, "OVERLAY")
    pushed:SetPoint("CENTER")
    pushed:SetSize(inner, inner)
    pushed:SetTexture("Interface\\Buttons\\UI-Quickslot-Depress")
    pushed:Hide()
    btn:SetScript("OnMouseDown", function() pushed:Show() end)
    btn:SetScript("OnMouseUp", function() pushed:Hide() end)
    btn:SetScript("OnHide", function() pushed:Hide() end)

    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetPoint("CENTER")
    hl:SetSize(inner, inner)
    hl:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
    if hl.SetBlendMode then hl:SetBlendMode("ADD") end

    return btn
end

-- The game's information icon, with the explanation behind it instead of
-- printed underneath the thing it explains.
--
-- A paragraph of grey small print under every switch is honest and unusable:
-- six of them stacked is a wall you have to read past to reach the next
-- checkbox, and almost none of it is wanted more than once. Blizzard puts
-- the same kind of text behind this icon all over its own options, so the
-- gesture is already learned.
--
-- The text can be a function, for the handful that depend on what the
-- addon is currently doing and would otherwise go stale behind the icon.
--
-- The explanation opens in the game's own help callout -- the glowing gold
-- box with an arrow its tutorials use, and TRP's -- built from Blizzard's
-- GlowBoxTemplate / GlowBoxArrowTemplate. Not HelpTip:Show itself: that
-- hands out frames from a pool Blizzard's own tutorials draw from, and
-- addon code touching those is how shared UI gets tainted. A client
-- without the templates gets the plain tooltip instead.
local function hasTemplate(name)
    local X = C_XMLUtil
    return X and X.GetTemplateInfo and pcall(X.GetTemplateInfo, name)
        and X.GetTemplateInfo(name) ~= nil or false
end
Compat.hasHelpCallout = hasTemplate("GlowBoxTemplate")
    and hasTemplate("GlowBoxArrowTemplate")

-- HelpTip's numbers: 15px either side of the text, 31 over and under it,
-- and an arrow 61px square centred 5px outside the edge it points from.
-- `owner` is the icon it is open for; `pinned` once that icon was clicked.
local CALLOUT = { W = 320, PAD = 15, VPAD = 31, MIN_H = 72, GAP = 20 }

function CALLOUT.close()
    CALLOUT.owner, CALLOUT.pinned = nil, nil
    if Compat._callout then Compat._callout:Hide() end
end

local function rotate(tex, degrees)
    if SetClampedTextureRotation then
        SetClampedTextureRotation(tex, degrees)
    elseif tex.SetRotation then
        tex:SetRotation(math.rad(degrees))
    end
end

local function callout()
    if Compat._callout then return Compat._callout end
    local f = CreateFrame("Frame", "GlyphicInfoCallout", UIParent, "GlowBoxTemplate")
    f:SetFrameStrata("TOOLTIP")
    f:SetWidth(CALLOUT.W)
    f:EnableMouse(true)
    f:Hide()
    local text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightLeft")
    text:SetWidth(CALLOUT.W - 2 * CALLOUT.PAD)
    text:SetJustifyH("LEFT")
    text:SetPoint("LEFT", CALLOUT.PAD, 0)
    f.text = text
    local arrow = CreateFrame("Frame", nil, f, "GlowBoxArrowTemplate")
    arrow:SetSize(61, 61)
    arrow.Arrow:ClearAllPoints()
    arrow.Arrow:SetPoint("CENTER")
    f.arrow = arrow
    -- A pinned callout goes the way a tooltip would once it is clicked.
    f:SetScript("OnMouseUp", CALLOUT.close)
    Compat._callout = f
    return f
end

-- Opens beside `owner`, on the right unless that would run off the screen.
function Compat.ShowCallout(owner, body)
    local f = callout()
    f.text:SetText(body)
    f:SetHeight(math.max(CALLOUT.MIN_H, CALLOUT.VPAD + (f.text:GetHeight() or 0)))
    local right = (owner:GetRight() or 0) + CALLOUT.GAP + CALLOUT.W
        < (UIParent:GetRight() or math.huge)
    local a = f.arrow
    f:ClearAllPoints()
    a:ClearAllPoints()
    a.Glow:ClearAllPoints()
    if right then
        f:SetPoint("LEFT", owner, "RIGHT", CALLOUT.GAP, 0)
        a:SetPoint("CENTER", f, "LEFT", -5, 0)
        rotate(a.Arrow, 90)
        rotate(a.Glow, 90)
        a.Glow:SetPoint("CENTER", a.Arrow, "CENTER", -4, 0)
    else
        f:SetPoint("RIGHT", owner, "LEFT", -CALLOUT.GAP, 0)
        a:SetPoint("CENTER", f, "RIGHT", 5, 0)
        rotate(a.Arrow, 270)
        rotate(a.Glow, 270)
        a.Glow:SetPoint("CENTER", a.Arrow, "CENTER", 4, 0)
    end
    if CALLOUT.owner ~= owner then CALLOUT.pinned = nil end
    CALLOUT.owner = owner
    f:Show()
    return f
end

function Compat.InfoButton(parent, text, size)
    size = size or 16
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(size, size)

    -- The help coin Blizzard's own panels use, 64px and cropped to the coin,
    -- so it stays sharp at the 30px the page icon is drawn at. The friends
    -- list's 16px "i" is the fallback, for a client too old for the callout.
    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints()
    local file, l, r = "Interface\\FriendsFrame\\InformationIcon", 0, 1
    if Compat.hasHelpCallout then
        file, l, r = "Interface\\Common\\help-i", 13/64, 49/64
    end
    icon:SetTexture(file)
    icon:SetTexCoord(l, r, l, r)
    b.icon = icon

    -- The coin again, added over itself: lit in its own round shape rather
    -- than a square drawn over the corners.
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetTexture(file)
    hl:SetTexCoord(l, r, l, r)
    hl:SetBlendMode("ADD")
    hl:SetAlpha(0.4)
    b.highlight = hl

    b.infoText = text
    function b:SetInfoText(t) self.infoText = t end
    function b:GetInfo()
        local body = self.infoText
        if type(body) == "function" then body = body() end
        if body == "" then body = nil end
        return body
    end

    -- Hover to read, click to keep it open while the cursor goes elsewhere
    -- (to the control it explains, say); click again, or click the box, to
    -- put it away.
    b._toaTooltip = true
    b:SetScript("OnEnter", function(self)
        local body = self:GetInfo()
        if not body then return end
        if Compat.hasHelpCallout then
            Compat.ShowCallout(self, body)
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        -- Wrapped, because these are paragraphs rather than labels and an
        -- unwrapped one runs off the side of the screen.
        GameTooltip:SetText(body, 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function(self)
        if not Compat.hasHelpCallout then
            GameTooltip:Hide()
        elseif CALLOUT.owner == self and not CALLOUT.pinned then
            CALLOUT.close()
        end
    end)
    b:SetScript("OnClick", function(self)
        if not Compat.hasHelpCallout then return end
        if CALLOUT.owner == self and CALLOUT.pinned then
            CALLOUT.close()
            return
        end
        local body = self:GetInfo()
        if not body then return end
        Compat.ShowCallout(self, body)
        CALLOUT.pinned = true
    end)
    b:SetScript("OnHide", function(self)
        if CALLOUT.owner == self then CALLOUT.close() end
    end)
    return b
end

-- Takes a paragraph off the page and hands back what it said. The FontString
-- stays where it was, a pixel tall and hidden, because everything below it
-- is anchored to it: removing it would mean re-anchoring every page, and a
-- collapsed line closes the gap on its own. A later SetText on it lands
-- wherever `sink` sends it instead of back on the page.
function Compat.Collapse(fs, sink)
    local text = fs:GetText()
    fs:SetText("")
    fs:SetHeight(1)
    fs:Hide()
    fs._tucked = true
    fs.SetText = function(_, t) if sink then sink(t) end end
    fs.Show = function() end
    return text
end

-- An explanation printed under a control, moved into an information icon
-- beside it: `owner` is what it explains (a label, a header, a checkbox's
-- labelText, a slider's titleText). With `caption`, a short line is left
-- in its place and the icon sits at the end of it, for a paragraph whose
-- position on the page matters but whose wording does not.
--
-- The icon belongs to whatever owns `owner` -- a checkbox, a slider -- so it
-- goes when that does; a label that is shown and hidden on its own carries
-- the icon with it.
function Compat.Tuck(parent, fs, owner, caption)
    owner = caption and fs or owner
    local host = owner.CreateFontString and owner
        or (owner.GetParent and owner:GetParent()) or parent
    local info = Compat.InfoButton(host, nil)
    if not owner.CreateFontString then
        local show, hide = owner.Show, owner.Hide
        owner.Show = function(self) show(self); info:Show() end
        owner.Hide = function(self) hide(self); info:Hide() end
        owner.SetShown = function(self, on)
            if on then self:Show() else self:Hide() end
        end
    end
    if caption then
        info:SetInfoText(fs:GetText())
        if fs.SetWordWrap then fs:SetWordWrap(false) end
        fs:SetText(caption)
        fs.SetText = function(_, t) info:SetInfoText(t) end
        info:SetPoint("LEFT", fs, "LEFT", (fs:GetStringWidth() or 0) + 6, 0)
    else
        info:SetInfoText(Compat.Collapse(fs, function(t) info:SetInfoText(t) end))
        info:SetPoint("LEFT", owner, "RIGHT", 6, 0)
    end
    return info
end

function Compat.CreateDropdown(parent, width)
    local dd = CreateFrame("Button", nil, parent)
    dd:SetSize(width or 200, 26)

    local bg = dd:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    Compat.SolidTexture(bg, 0, 0, 0, 0.55)

    -- 1px edge border drawn on the frame's own BORDER layer (never covers content).
    local function addBorder(frame, r, g, b, a)
        local function edge()
            local t = frame:CreateTexture(nil, "BORDER")
            Compat.SolidTexture(t, r, g, b, a)
            return t
        end
        local top = edge();    top:SetPoint("TOPLEFT");       top:SetPoint("TOPRIGHT");       top:SetHeight(1)
        local bottom = edge(); bottom:SetPoint("BOTTOMLEFT"); bottom:SetPoint("BOTTOMRIGHT"); bottom:SetHeight(1)
        local left = edge();   left:SetPoint("TOPLEFT");      left:SetPoint("BOTTOMLEFT");    left:SetWidth(1)
        local right = edge();  right:SetPoint("TOPRIGHT");    right:SetPoint("BOTTOMRIGHT");   right:SetWidth(1)
    end
    addBorder(dd, 0.5, 0.5, 0.5, 0.7)

    local label = dd:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("LEFT", 8, 0)
    label:SetPoint("RIGHT", -20, 0)
    label:SetJustifyH("LEFT")
    -- A dropdown is one line tall. Left to wrap, a long selection lays a second
    -- line over whatever sits beneath the button.
    if label.SetWordWrap then label:SetWordWrap(false) end
    dd.label = label

    local arrow = dd:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    arrow:SetPoint("RIGHT", -6, -1)
    arrow:SetText("v")

    local hl = dd:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    Compat.SolidTexture(hl, 1, 1, 1, 0.12)

    dd.items = {}
    dd.selectedValue = nil

    local menu
    local function closeMenu()
        if menu then menu:Hide() end
        if openDropdownMenu == menu then hideDropdownCatcher() end
    end

    -- `keepOffset` reopens at a given scroll position instead of jumping to the
    -- selection, so a right-click that rewrites the list (see dd:Reopen) doesn't
    -- yank the menu out from under the cursor.
    local function openMenu(keepOffset)
        -- Timed in steps rather than as a whole. The total only says the menu
        -- was slow, which is the complaint, not the answer; the steps are very
        -- different kinds of work -- building frames the once, measuring text,
        -- drawing rows -- and which one holds the seconds decides what to fix.
        -- A list of a dozen entries being as slow as one of thousands already
        -- rules the per-entry work out, so the fixed costs need their own
        -- numbers before anything else is changed on a hunch.
        local lastStep = (type(debugprofilestop) == "function") and debugprofilestop() or nil
        local function step(label)
            if not lastStep then return end
            local now = debugprofilestop()
            Compat.Mark("dropdown: " .. label, now - lastStep)
            lastStep = now
        end

        if not menu then
            -- Parented to UIParent (not dd) so the popup is never clipped when the
            -- dropdown lives inside a ScrollFrame; still anchored to dd below.
            menu = CreateFrame("Frame", nil, UIParent)
            -- Published so the popup can be inspected once it exists. It is
            -- built lazily and otherwise unreachable, which makes everything
            -- about how a row is drawn impossible to check.
            dd.menu = menu
            menu:SetFrameStrata("FULLSCREEN_DIALOG")
            menu:SetToplevel(true)
            menu:EnableMouse(true)
            local mbg = menu:CreateTexture(nil, "BACKGROUND")
            mbg:SetAllPoints()
            Compat.SolidTexture(mbg, 0, 0, 0, 0.94)
            addBorder(menu, 0.5, 0.5, 0.5, 0.8)
            menu.buttons = {}
        end
        step("build the menu frame")

        local items = dd.items
        local rowH = 20
        local maxVisible = 14
        local total = #items
        local visible = math.max(1, math.min(total, maxVisible))
        local maxOffset = math.max(0, total - visible)
        -- The menu may be wider than the button it drops from. A dropdown is
        -- sized to fit a row of controls; its entries are sized by whatever the
        -- longest one says, and squeezing those into the button's width is what
        -- makes a list unreadable. Callers set dd.menuWidth when they know the
        -- list is wider than the space the button gets.
        local w = math.max(dd:GetWidth(), tonumber(dd.menuWidth) or 0)
        -- Or measure the entries and fit them. A caller that knows its list is
        -- wide can say how wide; a caller whose entries are written at build
        -- time -- "Blood Elf Demon Hunter - masculine voice (115)" -- cannot,
        -- and guessing a number means either a truncated list or a menu padded
        -- out for a label that is not there. The scratch string is kept on the
        -- menu and reused, and only a bounded sample of entries is measured, so
        -- this costs the same whether the list holds ten names or ten thousand.
        if dd.menuFitItems then
            -- Underscored, per the rule for anything that has to read back as
            -- nil before it is set: a plain field name comes back from the
            -- test harness as a truthy no-op and this skips the creation.
            local probe = menu.__probe
            if not probe then
                probe = menu:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
                if probe and probe.Hide then probe:Hide() end
                menu.__probe = probe
            end
            -- Measured once per list, not once per open: reopening the same
            -- menu asks the same question of the same strings, and the answer
            -- cannot have moved. SetItems drops this when the list changes.
            local widest = dd._fitWidth
            if not widest then
                widest = 0
                if probe and probe.GetStringWidth then
                    local n = longestEntries(items, total)
                    for c = 1, n do
                        probe:SetText(items[fitIdx[c]].text or "")
                        local sw = probe:GetStringWidth() or 0
                        if sw > widest then widest = sw end
                    end
                end
                -- Remembered only once it has measured something. A font
                -- string reports nothing until its frame has been drawn, and
                -- the menu is not shown until the end of this function, so the
                -- first open can measure a row of zeroes. Caching that would
                -- pin the menu to the button's width for the rest of the
                -- session; leaving it uncached costs one more pass and lets
                -- the next open get the real answer.
                if widest > 0 then dd._fitWidth = widest end
            end
            -- 8px of padding each side, plus room for the favourite star.
            -- Capped at the screen, since a menu wider than the window is a
            -- worse answer to a long name than cutting it off.
            local screen = UIParent and UIParent.GetWidth and UIParent:GetWidth()
            local cap = (screen and screen > 160) and (screen - 80) or 600
            if widest > 0 then w = math.max(w, math.min(widest + 40, cap)) end
        end
        step("fit the width to the entries")
        menu:SetWidth(w)
        menu:SetHeight(visible * rowH + 8)
        menu:ClearAllPoints()
        menu:SetPoint("TOPLEFT", dd, "BOTTOMLEFT", 0, -2)

        -- Open scrolled so the current selection is visible.
        local offset = keepOffset or 0
        if not keepOffset then
            for i = 1, total do
                if items[i].value == dd.selectedValue then
                    offset = i - math.floor(visible / 2) - 1
                    break
                end
            end
        end
        if offset < 0 then offset = 0 end
        if offset > maxOffset then offset = maxOffset end
        menu.offset = offset
        menu.total = total -- so Reopen can tell how much the list grew

        local function render()
            for i = 1, #menu.buttons do menu.buttons[i]:Hide() end
            for slot = 1, visible do
                local item = items[menu.offset + slot]
                if item then
                    local b = menu.buttons[slot]
                    if not b then
                        b = CreateFrame("Button", nil, menu)
                        b:SetHeight(rowH)
                        b:EnableMouseWheel(true)
                        b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
                        local t = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
                        t:SetPoint("LEFT", 8, 0)
                        t:SetPoint("RIGHT", -8, 0)
                        t:SetJustifyH("LEFT")
                        -- Rows are a fixed height and butt up against each
                        -- other, so an entry allowed to wrap does not push the
                        -- next one down -- it draws straight over it, and the
                        -- whole list turns to overlapping mush.
                        if t.SetWordWrap then t:SetWordWrap(false) end
                        b.text = t
                        local h = b:CreateTexture(nil, "HIGHLIGHT")
                        h:SetAllPoints()
                        Compat.SolidTexture(h, 1, 1, 1, 0.20)
                        b.highlight = h

                        -- Per-row favorite star. Its own button so it swallows
                        -- the click instead of selecting the row underneath.
                        local sb = CreateFrame("Button", nil, b)
                        sb:SetSize(16, 16)
                        sb:SetPoint("LEFT", 4, 0)
                        sb:SetFrameLevel(b:GetFrameLevel() + 2)
                        sb:EnableMouseWheel(true)
                        sb:SetScript("OnMouseWheel", function(_, d) menu:Scroll(d) end)
                        sb.tex = sb:CreateTexture(nil, "ARTWORK")
                        sb.tex:SetAllPoints()
                        -- Its own highlight: hovering the star takes the mouse
                        -- off the row, so the row's highlight drops out.
                        local shl = sb:CreateTexture(nil, "HIGHLIGHT")
                        shl:SetAllPoints()
                        Compat.SolidTexture(shl, 1, 1, 1, 0.25)
                        b.star = sb

                        b:SetScript("OnMouseWheel", function(_, d) menu:Scroll(d) end)
                        menu.buttons[slot] = b
                    end
                    b:ClearAllPoints()
                    b:SetPoint("TOPLEFT", 4, -4 - (slot - 1) * rowH)
                    b:SetPoint("RIGHT", menu, "RIGHT", -4, 0)
                    b.text:SetText(item.text)

                    -- A row carries a star only when the list has a toggle
                    -- action and the item opts in with a boolean `toggle`.
                    local starred = dd.onToggle and item.toggle ~= nil and not item.header
                    b.text:ClearAllPoints()
                    b.text:SetPoint("LEFT", starred and 24 or 8, 0)
                    b.text:SetPoint("RIGHT", -8, 0)
                    if starred then
                        Compat.SetStar(b.star.tex, item.toggle)
                        b.star:SetScript("OnClick", function()
                            dd.onToggle(item.value)
                            dd:Reopen()
                        end)
                        b.star:Show()
                    else
                        b.star:Hide()
                    end
                    -- A header labels a section (e.g. "Favorites"). It is inert:
                    -- no selection, and no hover highlight to imply otherwise.
                    if item.header then
                        b.text:SetTextColor(0.7, 0.7, 0.7)
                        b.highlight:SetAlpha(0)
                        b:SetScript("OnClick", nil)
                    else
                        b.text:SetTextColor(1, 1, 1)
                        b.highlight:SetAlpha(1)
                        b:SetScript("OnClick", function(_, button)
                            -- Right-click is a secondary action on the row
                            -- (favoriting, in the language list) and deliberately
                            -- does not change the selection or close the menu.
                            if button == "RightButton" then
                                if dd.onAltClick then
                                    dd.onAltClick(item.value)
                                    dd:Reopen()
                                end
                                return
                            end
                            -- `label` lets a row say more than the button has
                            -- room for: the entry can spell out a count or a
                            -- status while the collapsed button just names the
                            -- choice.
                            dd:SetSelected(item.value, item.label or item.text)
                            closeMenu()
                            if dd.onSelect then dd.onSelect(item.value) end
                        end)
                    end
                    b:Show()
                end
            end
        end

        function menu:Scroll(delta)
            if total <= visible then return end
            self.offset = self.offset - delta   -- wheel up = earlier items
            if self.offset < 0 then self.offset = 0 end
            if self.offset > maxOffset then self.offset = maxOffset end
            render()
        end

        menu:EnableMouseWheel(true)
        menu:SetScript("OnMouseWheel", function(_, d) menu:Scroll(d) end)

        render()
        step("draw the rows")
        menu:Show()
        showDropdownCatcher(menu)
        step("show it and catch the next click")
    end

    dd:SetScript("OnClick", function()
        if menu and menu:IsShown() then
            closeMenu()
        else
            Compat.Timed("dropdown: open menu (" .. #(dd.items or {}) .. " entries)",
                openMenu)
        end
    end)
    dd:HookScript("OnHide", closeMenu)

    function dd:SetItems(items)
        self.items = items or {}
        -- The fitted width belongs to the entries that were measured for it.
        self._fitWidth = nil
    end
    function dd:SetSelected(value, text)
        self._selectedValue = value
        self.label:SetText(text or value or "")
    end
    function dd:GetValue()
        return self._selectedValue
    end
    dd.Close = closeMenu

    -- Redraw an open menu from freshly-set items, holding the scroll position.
    -- Used after onAltClick so the row you right-clicked stays where it was.
    function dd:Reopen()
        if not (menu and menu:IsShown()) then return end
        local keep = menu.offset
        -- The rows an alt-click adds go in at the top (a Favorites section, in
        -- the language list), which would slide everything below it down under
        -- the cursor. Absorb that shift so the row you clicked stays put --
        -- except at the very top, where staying at the top is what you want.
        if keep > 0 then keep = keep + (#self.items - (menu.total or #self.items)) end
        closeMenu()
        openMenu(keep)
    end

    return dd
end

--=========================================================================--
--  Status/progress bar. Portable (no StatusBar template quirks): a filled
--  texture over a dark track, with a centred caption. API:
--    bar:SetProgress(fraction 0..1)
--    bar:SetBarColor(r, g, b)
--    bar:SetText(str)
--=========================================================================--
function Compat.CreateStatusBar(parent, width, height)
    local bar = CreateFrame("Frame", nil, parent)
    bar:SetSize(width or 200, height or 16)

    local bg = bar:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    Compat.SolidTexture(bg, 0, 0, 0, 0.55)
    Compat.AddBorder(bar, 0.4, 0.4, 0.45, 0.9)

    local fill = bar:CreateTexture(nil, "ARTWORK")
    fill:SetPoint("TOPLEFT", 1, -1)
    fill:SetPoint("BOTTOMLEFT", 1, 1)
    Compat.SolidTexture(fill, 0.4, 0.8, 0.4, 1)
    bar.fill = fill

    local text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetPoint("CENTER", 0, 0)
    -- White + outline + shadow so the label stays readable on any fill color
    -- (e.g. a full gold "Master" bar), instead of low-contrast tan-on-gold.
    text:SetTextColor(1, 1, 1, 1)
    local tf, tsz = text:GetFont()
    if tf then text:SetFont(tf, tsz, "OUTLINE") end
    if text.SetShadowColor then
        text:SetShadowColor(0, 0, 0, 1)
        text:SetShadowOffset(1, -1)
    end
    bar.text = text

    bar._frac = 0
    function bar:SetProgress(frac)
        frac = math.max(0, math.min(1, frac or 0))
        self._frac = frac
        local w = self:GetWidth() - 2
        if w < 1 then w = 1 end
        self.fill:SetWidth(math.max(1, w * frac))
        if frac <= 0 then self.fill:Hide() else self.fill:Show() end
    end
    function bar:SetBarColor(r, g, b)
        Compat.SolidTexture(self.fill, r, g, b, 1)
    end
    function bar:SetText(t)
        self.text:SetText(t or "")
    end

    bar:SetProgress(0)
    return bar
end

--=========================================================================--
--  Minimap button. Dependency-free (no LibDBIcon), draggable around the ring.
--  opts = {
--    icon         = "Interface\\Icons\\...",
--    onClick      = function(mouseButton) end,
--    onTooltip    = function(GameTooltip) end,
--    onAngleChanged = function(angleDeg) end,   -- called while dragging
--  }
--  Returns the button; call btn:UpdatePosition(angleDeg) to place it.
--=========================================================================--
function Compat.CreateMinimapButton(globalName, opts)
    opts = opts or {}
    if not Minimap then return nil end

    local btn = CreateFrame("Button", globalName, Minimap)
    btn:SetFrameStrata("MEDIUM")
    btn:SetFrameLevel(8)
    btn:SetSize(31, 31)
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    btn:RegisterForDrag("LeftButton")
    btn:SetMovable(true)

    -- Standard round minimap-button look: a small round-cropped icon under the
    -- Blizzard tracking-border ring (same as LibDBIcon and other addons).
    local icon = btn:CreateTexture(nil, "BACKGROUND")
    icon:SetSize(20, 20)
    icon:SetPoint("TOPLEFT", 7, -5)
    icon:SetTexture(opts.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
    icon:SetTexCoord(unpack(opts.iconTexCoord or { 0.06, 0.94, 0.06, 0.94 }))
    btn.icon = icon

    local border = btn:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT", 0, 0)
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(icon)
    Compat.SolidTexture(hl, 1, 1, 1, 0.20)

    -- Match LibDBIcon's placement math (what every other addon button uses), so
    -- ours lines up with them and rides just OUTSIDE the ring regardless of the
    -- minimap's size/shape. A round minimap uses an ellipse on the edge; a square
    -- one projects onto the square edge. The old code clamped to r/sqrt(2), which
    -- pulled the button *inside* the map -- the reported "still inside" bug.
    function btn:UpdatePosition(angleDeg)
        local a = math.rad(angleDeg or 200)
        local cos, sin = math.cos(a), math.sin(a)
        local w = (Minimap:GetWidth() / 2) + 6
        local h = (Minimap:GetHeight() / 2) + 6
        local shape = (type(GetMinimapShape) == "function" and GetMinimapShape()) or "ROUND"
        local x, y
        if shape == "ROUND" then
            x, y = cos * w, sin * h
        else
            local diag = math.sqrt(2) * w - 10
            x = math.max(-w, math.min(cos * diag, w))
            y = math.max(-h, math.min(sin * diag, h))
        end
        self:ClearAllPoints()
        self:SetPoint("CENTER", Minimap, "CENTER", x, y)
    end

    btn:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local scale = Minimap:GetEffectiveScale()
            local px, py = GetCursorPosition()
            px, py = px / scale, py / scale
            local angle = math.deg(math.atan2(py - my, px - mx))
            self:UpdatePosition(angle)
            if opts.onAngleChanged then opts.onAngleChanged(angle) end
        end)
    end)
    btn:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
    end)

    btn:SetScript("OnClick", function(_, mouseButton)
        if opts.onClick then opts.onClick(mouseButton) end
    end)

    if opts.onScroll then
        btn:EnableMouseWheel(true)
        btn:SetScript("OnMouseWheel", function(_, delta)
            opts.onScroll(delta)
        end)
    end

    btn:SetScript("OnEnter", function(self)
        if opts.onTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            opts.onTooltip(GameTooltip)
            GameTooltip:Show()
        end
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    return btn
end

--=========================================================================--
--  Confirmation dialog. We deliberately do NOT use Blizzard's global
--  StaticPopupDialogs table. Adding our keys to it *taints that table*, and on
--  Retail 12.0+ (Midnight) any later read of StaticPopupDialogs -- which happens
--  when the Game menu / Esc handler and the player status bar run -- inherits
--  that taint and then faults on the player frame's "secret" health value:
--  "attempt to compare a secret number value (execution tainted by
--  'TonguesOfAzeroth')". Owning our own frame keeps us out of that secure path.
--  (Inserting into UISpecialFrames, by contrast, is taint-safe -- verified via
--  the client's taint.log -- so we still use it for Esc-to-close.)
--
--  Compat.ShowConfirm{ text=, acceptText=, cancelText=, onAccept=, onCancel= }
--=========================================================================--
local confirmFrame

local function resolveConfirm(f, accepted)
    if f._resolved then return end
    f._resolved = true
    local onAccept, onCancel = f._onAccept, f._onCancel
    f._onAccept, f._onCancel = nil, nil
    f:Hide()
    if accepted then
        if onAccept then onAccept() end
    elseif onCancel then
        onCancel()
    end
end

-- Everything the dialog's height is made of. Spelled out because the height is
-- computed rather than chosen, and a number that is computed from five others
-- should be able to say which five.
local CONFIRM = {
    width  = 440,
    pad    = 22,    -- clear of the dialog border's own 12px of art
    gap    = 18,    -- between the last line of text and the buttons
    button = 26,
    min    = 130,   -- a one-line question should not look like a mistake
}

local function buildConfirm()
    -- Created through CreateBackdropFrame so it can wear the game's dialog
    -- frame. This is still our own frame rather than a StaticPopup, for the
    -- taint reason above -- what changed is that it now looks like the thing it
    -- is, instead of a dark rectangle inside a purple line.
    local f = Compat.CreateBackdropFrame("Frame", "TonguesOfAzerothConfirm", UIParent)
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetSize(CONFIRM.width, CONFIRM.min)
    f:SetPoint("CENTER", 0, 120)
    f:EnableMouse(true)
    f:SetToplevel(true)
    f:Hide()
    Compat.Backdrop(f, "dialog")

    local text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetPoint("TOPLEFT", CONFIRM.pad, -CONFIRM.pad)
    text:SetPoint("TOPRIGHT", -CONFIRM.pad, -CONFIRM.pad)
    text:SetJustifyH("LEFT")
    text:SetJustifyV("TOP")
    if text.SetWordWrap then text:SetWordWrap(true) end
    f.text = text

    local function makeButton()
        local b = CreateFrame("Button", nil, f)
        Compat.PanelButton(b, "", 130, 26)
        b.label = b.text
        return b
    end

    local accept = makeButton()
    accept:SetPoint("BOTTOMRIGHT", f, "BOTTOM", -6, CONFIRM.pad)
    accept:SetScript("OnClick", function() resolveConfirm(f, true) end)
    f.accept = accept

    local cancel = makeButton()
    cancel:SetPoint("BOTTOMLEFT", f, "BOTTOM", 6, CONFIRM.pad)
    cancel:SetScript("OnClick", function() resolveConfirm(f, false) end)
    f.cancel = cancel

    -- Esc (via UISpecialFrames) hides us -> treat as cancel. If a button already
    -- resolved the dialog, _resolved is set and this is a harmless no-op.
    if type(UISpecialFrames) == "table" then tinsert(UISpecialFrames, "TonguesOfAzerothConfirm") end
    f:SetScript("OnHide", function(self) resolveConfirm(self, false) end)
    -- Measured again on the way up. GetStringHeight is a layout the client
    -- performs on demand and it can answer for the previous string on a frame
    -- that has not been drawn yet, so the size set before Show is a guess and
    -- this is the correction.
    f:SetScript("OnShow", function(self) Compat._SizeConfirm(self) end)

    return f
end

-- Height from the text rather than a number chosen once.
--
-- It was 170 pixels whatever it was asked to say, and the buttons sat at a
-- fixed distance off the bottom -- so the Mythic warning, which is four
-- paragraphs because it is four separate things a player is agreeing to, ran
-- straight through them. A dialog cannot know how tall it is until it knows
-- what it is for.
function Compat._SizeConfirm(f)
    if not f or not f.text then return end
    local textH = f.text:GetStringHeight() or 0
    local h = CONFIRM.pad + textH + CONFIRM.gap + CONFIRM.button + CONFIRM.pad
    if h < CONFIRM.min then h = CONFIRM.min end
    f:SetHeight(math.ceil(h))
end

function Compat.ShowConfirm(opts)
    opts = opts or {}
    confirmFrame = confirmFrame or buildConfirm()
    local f = confirmFrame
    if f:IsShown() then resolveConfirm(f, false) end
    f._resolved = false
    f._onAccept = opts.onAccept
    f._onCancel = opts.onCancel
    f.text:SetText(opts.text or "")
    f.accept.label:SetText(opts.acceptText or L["Yes"])
    f.cancel.label:SetText(opts.cancelText or L["No"])
    Compat._SizeConfirm(f)
    f:Show()
    f:Raise()
    return f
end

--=========================================================================--
--  Line browser.
--
--  A searchable list, for picking one item out of thousands. The cast panel's
--  dropdowns are fine for the player's own race barks -- a hundred lines, in
--  five labelled groups -- but the game's NPC and boss dialogue runs to
--  thousands, and no dropdown is a reasonable way through that.
--
--    Compat.ShowLineBrowser{
--        title    = "Game voice lines",
--        groups   = function() return { {id=,label=}, ... } end,   -- optional
--        groupAll = "All speakers",
--        filter   = function(groupId, kind, query)
--                       return { {id=,text=,who=}, ... }, truncated
--                   end,
--        onPlay   = function(entry) end,
--        onPick   = function(entry) end,
--    }
--
--  Navigated by narrowing and then by typing. The category and speaker pickers
--  are the way in, and the search box is a sieve on top of them.
--
--  There were A-Z strips here as well, one for speakers and one for lines, on
--  the reasoning that a search box asks you to guess a word out of a corpus
--  you have never read. The categories answer that better: they say what is in
--  there in words, where an initial only says how many things start with S.
--  Two rows of 27 buttons bought nothing the pickers did not already give and
--  cost most of the window's height, so they are gone.
--
--  Clicking the speaker's name on a row narrows to that speaker, which is the
--  move the strips were really standing in for: you search for half a name,
--  see them in the results, and go from there to everything they say.
--
--  Rows are a fixed pool scrolled by moving an offset through the results,
--  rather than a ScrollFrame with a child sized to the result count. Both work;
--  this one cannot get the child height wrong, and a wrong child height is the
--  failure that draws an empty list rather than an error.
--=========================================================================--
local browserFrame

-- Keep the bar's range and position honest about the list behind it. Called
-- on every refresh because the range depends on the result count, which
-- changes with every narrowing.
local function browserScrollbar(f)
    local max = math.max(0, #(f.results or {}) - #f.rows)
    f.scroll:SetMinMaxValues(0, max)
    -- Guarded: setting a value fires OnValueChanged, which refreshes, which
    -- comes back here. The flag makes that re-entry a no-op instead of a loop.
    f._settingScroll = true
    f.scroll:SetValue(math.min(f.offset or 0, max))
    f._settingScroll = false
    -- A bar with nowhere to go is shown greyed rather than hidden, so the list
    -- does not change width as you narrow it.
    local parts = rawget(f.scroll, "_thumbParts") or { f.scroll:GetThumbTexture() }
    for _, t in pairs(parts) do t:SetAlpha(max > 0 and 1 or 0.25) end
    if rawget(f.scroll, "SetThumbFraction") then
        local n = #(f.results or {})
        f.scroll:SetThumbFraction(n > 0 and (#f.rows / n) or 1)
    end
end

local function browserRefresh(f, keepOffset)
    if not keepOffset then f.offset = 0 end
    local rows = f.rows
    local results = f.results or {}
    local shown = #rows

    f.offset = math.max(0, math.min(f.offset or 0, math.max(0, #results - shown)))
    browserScrollbar(f)

    for i, row in ipairs(rows) do
        local entry = results[i + f.offset]
        if entry then
            row._entry = entry
            row.text:SetText(entry.text)
            -- Who said it, when anybody did: the barks are the player's own
            -- voice and have no speaker to name.
            local who = entry.who or ""
            row.who:SetText(f._displayName and f._displayName(who) or who)
            row.who:SetTextColor(0.5, 0.5, 0.5)

            -- The click target is fitted to the drawn name every refresh,
            -- because the name changes with the row. GetStringWidth answers 0
            -- for a string that has not been drawn yet; a 0-wide button would
            -- be a dead target, so the button stays hidden until there is a
            -- width to give it and picks one up on the next pass.
            local w = row.who:GetStringWidth() or 0
            if who ~= "" and w > 0 then
                row.whoBtn._who = who
                row.whoBtn:SetWidth(math.min(150, w + 2))
                row.whoBtn:Show()
            else
                row.whoBtn._who = nil
                row.whoBtn:Hide()
            end
            row:Show()
        else
            row._entry = nil
            row.whoBtn._who = nil
            row.whoBtn:Hide()
            row:Hide()
        end
    end

    local n = #results
    if n == 0 then
        f.status:SetText(L["Nothing here."])
    else
        f.status:SetText(n == 1 and L["1 line"] or string.format(L["%d lines"], n))
    end
end

local function browserApply(f)
    f.query = f.input:GetText() or ""
    if f._filter then
        f.results, f.truncated = f._filter(f.group or "", f.kind or "", f.query)
    else
        f.results, f.truncated = {}, false
    end
    browserRefresh(f, false)
end

-- Repaint the strip for the group in play: which letters are reachable, and
-- which one is selected.
-- Fills the category dropdown: the shelf a speaker sits on, picked before the
-- speaker itself. Two controls rather than one nested list, because these are
-- two decisions and running them together means scrolling past every heading
-- in the catalogue to reach the one you wanted.
local function browserCategories(f)
    local all = f._categoryAll or L["All speakers"]
    local items = { { value = "", text = all } }
    for _, c in ipairs((f._categories and f._categories()) or {}) do
        items[#items + 1] = { value = c.id, text = c.label }
    end
    f.catDrop:SetItems(items)

    local label, found = all, (f.category == "")
    for _, it in ipairs(items) do
        if it.value == f.category then found = true label = it.text end
    end
    if not found then f.category = "" end
    f.catDrop:SetSelected(f.category, label)
end

-- Fills the speaker dropdown from the chosen category, narrowed further by
-- whatever is typed in the search box.
--
-- One search box rather than two: the catalogue runs to thousands of speakers,
-- and at that size "find" is the same question whether the word you remember
-- is a name or something that name said. The line filter already matches on
-- the speaker as well as on the text, so typing "sylvanas" narrows this
-- dropdown to her and shows her lines in the same move.
local function browserSpeakers(f)
    local all = f._groupAll or L["Everything"]
    local query = (f.input and f.input:GetText()) or ""
    local list = (f._groups and f._groups(f.category or "", query)) or {}

    local items = { { value = "", text = all } }
    for _, g in ipairs(list) do
        items[#items + 1] = { value = g.id, text = g.label }
    end
    f.groupDrop:SetItems(items)

    -- A speaker narrowed out of the list has stopped being a choice, so the
    -- selection falls back to everybody on this shelf rather than naming
    -- somebody the dropdown can no longer show.
    local label, found = all, (f.group == "")
    for _, it in ipairs(items) do
        if it.value == f.group then found = true label = it.text end
    end
    if not found then f.group = "" end
    f.groupDrop:SetSelected(f.group, label)
end

-- Jumps the browser to one speaker. Reached by clicking their name on a row,
-- which is the move that makes a half-remembered name enough: type "artha",
-- see Arthas in the results, click him and read the rest of what he says.
--
-- The search box is cleared on the way through. It did its job getting you
-- here, and leaving it set would answer "all of Arthas's lines" with only the
-- ones that also contain "artha" -- which is a handful of them, and looks like
-- the jump went wrong. The category is widened for the same reason: the
-- speaker has to be on the shelf that is showing or the dropdown cannot name
-- them.
local function browserGoToSpeaker(f, who)
    if not who or who == "" then return end
    f.category = ""
    if f.input then f.input:SetText("") end
    browserCategories(f)
    browserSpeakers(f)
    f.group = who
    browserSpeakers(f)
    f.renarrow(f)
end

local function buildBrowser()
    local ROWS, ROW_H = 14, 26
    local f = Compat.CreateBackdropFrame("Frame", "TonguesOfAzerothLineBrowser", UIParent)
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetSize(700, 210 + ROWS * ROW_H)
    f:SetPoint("CENTER", 0, 40)
    f:EnableMouse(true)
    f:SetToplevel(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:Hide()
    Compat.Backdrop(f, "dialog")

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 18, -16)
    f.title = title

    local hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
    hint:SetPoint("RIGHT", f, "RIGHT", -18, 0)
    hint:SetJustifyH("LEFT")
    hint:SetText(L["Narrow by category, then by speaker, or just type to search. Click a line to hear it, or a speaker's name to show everything they say."])

    -- Narrowing is dropped rather than kept when it stops being reachable: a
    -- letter that no longer has lines, or a kind of line this speaker does not
    -- have, would otherwise show an empty list and leave you to work out why.
    local function renarrow(f)
        -- Two shapes are accepted. A caller with a flat list of headings gives
        -- { name, count } and lets the label be built here; one with levels to
        -- show -- families and the groups indented under them -- gives
        -- { id, label } already formatted, because the indentation is its
        -- business and not this frame's.
        local kinds = (f._kinds and f._kinds(f.group)) or {}
        local function kindValue(k) return k.id or k.name end
        local function kindLabel(k)
            return k.label or string.format("%s (%d)", k.name, k.count or 0)
        end

        local found = (f.kind == "")
        for _, k in ipairs(kinds) do if kindValue(k) == f.kind then found = true end end
        if not found then f.kind = "" end

        local items = { { value = "", text = f._kindAll or L["Everything"] } }
        for _, k in ipairs(kinds) do
            items[#items + 1] = { value = kindValue(k), text = kindLabel(k) }
        end
        f.kindDrop:SetItems(items)
        local label = f._kindAll or L["Everything"]
        for _, it in ipairs(items) do if it.value == f.kind then label = it.text end end
        f.kindDrop:SetSelected(f.kind, label)

        browserApply(f)
    end
    f.renarrow = renarrow

    -- Every control gets a word above it saying what it narrows. They were
    -- bare before, which left three dropdowns reading "All speakers", "Every
    -- kind" and nothing -- labels for their own current value, not for the
    -- question they answer, so the only way to learn what one did was to
    -- change it and watch what moved.
    local function fieldLabel(text, anchor, relative, dx, dy)
        local fs = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        fs:SetPoint("TOPLEFT", anchor, relative or "BOTTOMLEFT", dx or 0, dy or -10)
        fs:SetText(text)
        return fs
    end

    -- Row one: which shelf, then who is on it.
    local catLabel = fieldLabel(L["Category"], hint)
    local catDrop = Compat.CreateDropdown(f, 300)
    catDrop.menuFitItems = true
    catDrop:SetPoint("TOPLEFT", catLabel, "BOTTOMLEFT", 0, -4)
    catDrop:SetHeight(22)
    catDrop.onSelect = function(value)
        f.category = value or ""
        -- browserSpeakers drops the chosen speaker if the new shelf does not
        -- hold them, and keeps them if it does. Clearing it here as well would
        -- throw away a selection that is still perfectly valid -- switching
        -- from "Your voice" to "Player races" should not lose your place.
        browserSpeakers(f)
        renarrow(f)
    end
    f.catDrop = catDrop

    local groupLabel = fieldLabel(L["Speaker"], catLabel, "TOPLEFT", 312, 0)
    local groupDrop = Compat.CreateDropdown(f, 330)
    -- Speaker names run long -- "Blood Elf Demon Hunter - masculine voice" --
    -- and a name cut off mid-word is not a choice anybody can make.
    groupDrop.menuFitItems = true
    groupDrop:SetPoint("TOPLEFT", groupLabel, "BOTTOMLEFT", 0, -4)
    groupDrop:SetHeight(22)
    groupDrop.onSelect = function(value)
        f.group = value or ""
        renarrow(f)
    end
    f.groupDrop = groupDrop

    -- Row two: what kind of line, and the search box.
    --
    -- The kind picker is what makes a speaker with 279 lines usable -- battle
    -- cries, threats and pain are different things to go looking for -- and it
    -- reads as doing nothing only while it is unlabelled and showing "Every
    -- kind".
    local kindLabel = fieldLabel(L["Kind of line"], catDrop)
    local kindDrop = Compat.CreateDropdown(f, 300)
    kindDrop.menuFitItems = true
    kindDrop:SetPoint("TOPLEFT", kindLabel, "BOTTOMLEFT", 0, -4)
    kindDrop:SetHeight(22)
    kindDrop.onSelect = function(value)
        f.kind = value or ""
        browserApply(f)
    end
    f.kindDrop = kindDrop

    local searchLabel = fieldLabel(L["Search names and lines"], kindLabel, "TOPLEFT", 312, 0)
    local input = CreateFrame("EditBox", "TonguesOfAzerothLineBrowserSearch", f,
        "InputBoxTemplate")
    input:SetPoint("TOPLEFT", searchLabel, "BOTTOMLEFT", 6, -4)
    input:SetSize(240, 22)
    input:SetAutoFocus(false)
    input:SetScript("OnTextChanged", function()
        browserSpeakers(f)
        browserApply(f)
    end)
    input:SetScript("OnEscapePressed", function(self) self:ClearFocus(); f:Hide() end)
    input:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    f.input = input

    local status = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    status:SetPoint("LEFT", input, "RIGHT", 12, 0)
    f.status = status

    f.rows = {}
    for i = 1, ROWS do
        local row = CreateFrame("Button", nil, f)
        row:SetHeight(ROW_H)
        if i == 1 then
            row:SetPoint("TOPLEFT", kindDrop, "BOTTOMLEFT", 0, -12)
        else
            row:SetPoint("TOPLEFT", f.rows[i - 1], "BOTTOMLEFT", 0, 0)
        end
        -- Clear of the scrollbar, which lives in the right margin.
        row:SetPoint("RIGHT", f, "RIGHT", -38, 0)

        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        Compat.SolidTexture(hl, 1, 1, 1, 0.10)

        -- The speaker's name, and a button sitting exactly on top of it.
        --
        -- Sized to the text rather than to the 150-wide column on purpose. The
        -- row underneath plays the line, so anything the name button covers is
        -- a click that does something other than what the row says it does --
        -- and a short name in a wide column would leave a band of blank space
        -- that silently jumps you to another character. The width is set from
        -- the string on every refresh, in browserRefresh.
        local who = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        who:SetPoint("LEFT", 4, 0)
        who:SetWidth(150)
        who:SetJustifyH("LEFT")
        row.who = who

        local whoBtn = CreateFrame("Button", nil, row)
        whoBtn:SetPoint("LEFT", who, "LEFT", 0, 0)
        whoBtn:SetHeight(ROW_H - 4)
        whoBtn:Hide()
        local whoHl = whoBtn:CreateTexture(nil, "HIGHLIGHT")
        whoHl:SetAllPoints()
        Compat.SolidTexture(whoHl, 1, 0.82, 0, 0.22)
        whoBtn:SetScript("OnEnter", function(self)
            -- Said out loud rather than left to be discovered. The name is the
            -- only thing on the row that does not play the line, so it has to
            -- announce itself before it is clicked, not after.
            row.who:SetTextColor(1, 0.82, 0)
            if GameTooltip and self._who then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(self._who)
                GameTooltip:AddLine(L["Click to show everything they say."], 1, 0.82, 0)
                GameTooltip:Show()
            end
        end)
        whoBtn:SetScript("OnLeave", function()
            row.who:SetTextColor(0.5, 0.5, 0.5)
            if GameTooltip then GameTooltip:Hide() end
        end)
        whoBtn:SetScript("OnClick", function(self)
            if self._who and self._who ~= "" then browserGoToSpeaker(f, self._who) end
        end)
        row.whoBtn = whoBtn

        local text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        text:SetPoint("LEFT", who, "RIGHT", 8, 0)
        text:SetPoint("RIGHT", row, "RIGHT", -4, 0)
        text:SetJustifyH("LEFT")
        row.text = text

        -- Click hears it, double-click takes it. Hearing one is the common
        -- action by a wide margin -- the transcript tells you the words, so
        -- the only open question is the delivery.
        row:SetScript("OnClick", function(self)
            if not self._entry then return end
            f._selected = self._entry
            if f._onPlay then f._onPlay(self._entry) end
            for _, r in ipairs(f.rows) do
                r.text:SetTextColor(r == self and 0.53 or 1, r == self and 0.8 or 1, 1)
            end
        end)
        row:SetScript("OnDoubleClick", function(self)
            if self._entry and f._onPick then f._onPick(self._entry); f:Hide() end
        end)
        f.rows[i] = row
    end

    -- A real bar rather than paging. Built from the base Slider type for the
    -- usual reason: the scroll templates have been reworked more than once and
    -- a missing one is a frame that does not appear at all.
    local scroll = CreateFrame("Slider", nil, f)
    scroll:SetOrientation("VERTICAL")
    local barW, gap = Compat.ScrollBarWidth(16), Compat.ScrollBarGap()
    scroll:SetWidth(barW)
    scroll:SetPoint("TOPRIGHT", f.rows[1], "TOPRIGHT", 22 - (16 - barW) / 2, -2 - gap)
    scroll:SetPoint("BOTTOMRIGHT", f.rows[ROWS], "BOTTOMRIGHT", 22 - (16 - barW) / 2, 2 + gap)
    scroll:SetValueStep(1)
    if scroll.SetObeyStepOnDrag then scroll:SetObeyStepOnDrag(true) end
    scroll:SetMinMaxValues(0, 0)
    scroll:SetValue(0)

    local track = scroll:CreateTexture(nil, "BACKGROUND")
    track:SetPoint("TOP", 0, 0)
    track:SetPoint("BOTTOM", 0, 0)
    track:SetWidth(6)
    Compat.SolidTexture(track, 1, 1, 1, 0.18)

    scroll:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Vertical")
    local thumb = scroll:GetThumbTexture()
    if thumb then thumb:SetSize(16, 24) end
    Compat.SkinScrollBar(scroll, 3)

    scroll:SetScript("OnValueChanged", function(self, value)
        if f._settingScroll then return end
        f.offset = math.floor(value + 0.5)
        browserRefresh(f, true)
    end)
    f.scroll = scroll

    -- The wheel moves the bar, so there is one source of truth for position
    -- rather than two that can disagree.
    f:EnableMouseWheel(true)
    f:SetScript("OnMouseWheel", function(self, delta)
        local _, max = self.scroll:GetMinMaxValues()
        if (max or 0) <= 0 then return end
        self.scroll:SetValue(math.max(0, math.min(max,
            (self.offset or 0) - delta * 3)))
    end)

    local function makeButton(w)
        local b = CreateFrame("Button", nil, f)
        Compat.PanelButton(b, "", w or 120, 26)
        b.label = b.text
        return b
    end

    local use = makeButton()
    use:SetPoint("BOTTOMRIGHT", f, "BOTTOM", -6, 14)
    use.label:SetText(L["Use this line"])
    use:SetScript("OnClick", function()
        if f._selected and f._onPick then f._onPick(f._selected) end
        f:Hide()
    end)

    local cancel = makeButton()
    cancel:SetPoint("BOTTOMLEFT", f, "BOTTOM", 6, 14)
    cancel.label:SetText(L["Cancel"])
    cancel:SetScript("OnClick", function() f:Hide() end)

    if type(UISpecialFrames) == "table" then
        tinsert(UISpecialFrames, "TonguesOfAzerothLineBrowser")
    end
    return f
end

function Compat.ShowLineBrowser(opts)
    opts = opts or {}
    if not browserFrame then
        browserFrame = Compat.Timed("browser: build the window once", buildBrowser)
    end
    local f = browserFrame
    f.title:SetText(opts.title or L["Voice lines"])
    f._filter = opts.filter
    f._kinds = opts.kinds
    f._kindAll = opts.kindAll or L["Every kind"]
    f._onPlay = opts.onPlay
    f._onPick = opts.onPick
    f._selected = nil
    f.group = opts.group or ""
    f.kind = opts.kind or ""
    for _, r in ipairs(f.rows) do r.text:SetTextColor(1, 1, 1) end

    f._groups = opts.groups
    f._groupAll = opts.groupAll or L["Everything"]
    f._categories = opts.categories
    f._categoryAll = opts.categoryAll or L["All speakers"]
    f._displayName = opts.displayName
    f.category = opts.category or ""
    Compat.Timed("browser: list the categories", browserCategories, f)
    Compat.Timed("browser: list the speakers", browserSpeakers, f)

    -- Seeds the box without firing a filter per character; renarrow applies
    -- once at the end, after the kind list and letter strip are built.
    f.input:SetText(opts.query or "")
    Compat.Timed("browser: narrow and fill the list", f.renarrow, f)
    f:Show()
    f:Raise()
    return f
end

--=========================================================================--
--  Color picker.
--
--  Blizzard reworked this in 10.2.5: the old contract was to assign callbacks
--  onto ColorPickerFrame as fields (.func, .cancelFunc, .opacityFunc) and show
--  the frame, and the new one passes them in a table to
--  SetupColorPickerAndShow. Feature-detected on that method rather than an
--  interface number, per the usual rule -- Forever reports 16001 while carrying
--  the modern frame.
--
--  Returns true if a picker was opened. A false return is not a failure the
--  caller should swallow: every caller must have a hex-entry path anyway, both
--  for clients where the frame is missing and for anyone who wants to type an
--  exact value.
--
--    Compat.ShowColorPicker{ r=, g=, b=, onChange=function(r,g,b) end,
--                            onCancel=function(r,g,b) end }
--
--  onChange fires live as the player drags, so callers should apply rather than
--  only commit; onCancel receives the original color to restore.
--=========================================================================--
function Compat.ShowColorPicker(opts)
    opts = opts or {}
    local picker = _G.ColorPickerFrame
    if not picker then return false end

    local r = tonumber(opts.r) or 1
    local g = tonumber(opts.g) or 1
    local b = tonumber(opts.b) or 1

    local function changed()
        if not opts.onChange then return end
        local nr, ng, nb = picker:GetColorRGB()
        opts.onChange(nr, ng, nb)
    end
    local function cancelled()
        if opts.onCancel then opts.onCancel(r, g, b) end
    end

    -- Wrapped because this is Blizzard UI: a frame that another addon has
    -- already replaced or half-initialised should cost us a fallback to the hex
    -- box, not a Lua error in the middle of the options panel.
    local ok = pcall(function()
        if picker.SetupColorPickerAndShow then
            picker:SetupColorPickerAndShow({
                r = r, g = g, b = b,
                hasOpacity = false,
                swatchFunc = changed,
                cancelFunc = cancelled,
            })
        else
            picker.func = changed
            picker.cancelFunc = cancelled
            picker.opacityFunc = nil
            picker.hasOpacity = false
            picker.previousValues = { r = r, g = g, b = b }
            -- Hide first: re-showing an already-open picker leaves the old
            -- callbacks installed on some builds.
            picker:Hide()
            picker:SetColorRGB(r, g, b)
            picker:Show()
        end
    end)
    return ok
end
