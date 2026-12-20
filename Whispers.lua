--[[-------------------------------------------------------------------------
    Glyphic - Whispers.lua (hidden)
    While Old God is active at 100% strength, occasionally plays a random
    in-game Old God whisper (C'Thun / Yogg-Saron). No UI or slash command.
---------------------------------------------------------------------------]]

local ADDON, ns = ...
local Language = ns.Language

-- Built-in WotLK client sounds (no addon assets required).
local WHISPER_SOUNDS = {
    -- C'Thun (Ahn'Qiraj)
    "Sound\\Creature\\CThun\\CThunDeathIsClose.wav",
    "Sound\\Creature\\CThun\\CThunYouAreAlready.wav",
    "Sound\\Creature\\CThun\\CThunYouWillBetray.wav",
    "Sound\\Creature\\CThun\\CThunYouWillDie.wav",
    "Sound\\Creature\\CThun\\CThunYourCourage.wav",
    "Sound\\Creature\\CThun\\CThunYourFriends.wav",
    "Sound\\Creature\\CThun\\YouAreWeak.wav",
    "Sound\\Creature\\CThun\\YourHeartWill.wav",
    -- Yogg-Saron (Howling Fjord ambient whispers)
    "Sound\\Creature\\YoggSaron\\AK_YoggSaron_HowlingFjordWhisper01.wav",
    "Sound\\Creature\\YoggSaron\\AK_YoggSaron_HowlingFjordWhisper02.wav",
    "Sound\\Creature\\YoggSaron\\AK_YoggSaron_HowlingFjordWhisper03.wav",
    "Sound\\Creature\\YoggSaron\\AK_YoggSaron_HowlingFjordWhisper04.wav",
    "Sound\\Creature\\YoggSaron\\AK_YoggSaron_HowlingFjordWhisper05.wav",
    "Sound\\Creature\\YoggSaron\\AK_YoggSaron_HowlingFjordWhisper06.wav",
    "Sound\\Creature\\YoggSaron\\AK_YoggSaron_HowlingFjordWhisper07.wav",
    "Sound\\Creature\\YoggSaron\\AK_YoggSaron_HowlingFjordWhisper08.wav",
}

local BASE_INTERVAL = 180 -- ~3 minutes
local INTERVAL_JITTER = 45 -- roughly 2m15s to 3m45s

local elapsed = 0
local nextInterval = BASE_INTERVAL + math.random(-INTERVAL_JITTER, INTERVAL_JITTER)

-- Named outright rather than read off Language.DEFAULT. This has always meant
-- Shath'yar specifically -- it gates C'Thun and Yogg-Saron whispers -- and only
-- happened to match because "oldgod" was once also the default tongue. When
-- that default moved, borrowing it here would have silently pointed this at
-- whatever a new character speaks.
local OLD_GOD = "oldgod"

-- Fluent means the fluency you speak at, not db.strength: that is the retired
-- manual slider, which nothing updates, so it read 100 for a beginner.
local function isOldGodMode()
    if not GlyphicDB then return false end
    if not (GlyphicDB.inCharacter and GlyphicDB.language == OLD_GOD) then return false end
    local strength = ns.GetSpeakingStrength and ns.GetSpeakingStrength() or GlyphicDB.strength
    return strength == 100
end

-- The module's only surface. It exists so the trigger can be asserted: the
-- whole feature is an unannounced horror sound, so "when does this fire" is
-- worth pinning down, and everything else here is a frame nobody can reach.
ns.Whispers = { IsActive = isOldGodMode }

local function playRandomWhisper()
    if not isOldGodMode() then return end
    if UnitIsDead("player") then return end

    local path = WHISPER_SOUNDS[math.random(1, #WHISPER_SOUNDS)]
    PlaySoundFile(path, "Master")
end

local function scheduleNext()
    nextInterval = BASE_INTERVAL + math.random(-INTERVAL_JITTER, INTERVAL_JITTER)
    elapsed = 0
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, event, name)
    if name == ADDON then
        scheduleNext()
    end
end)

frame:SetScript("OnUpdate", function(self, dt)
    if not isOldGodMode() then
        elapsed = 0
        return
    end

    elapsed = elapsed + dt
    if elapsed >= nextInterval then
        playRandomWhisper()
        scheduleNext()
    end
end)
