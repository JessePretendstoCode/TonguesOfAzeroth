local ADDON, ns = ...
local L = ns.L
local Compat = ns.Compat

--[[---------------------------------------------------------------------------
    "Jessiah is typing...": who nearby is part-way through a line.

    Your client says "typing" while you type in /say, /emote, /yell or your
    group's chat, and "stopped" when the line is sent or cleared. Never the
    text: only which kind of chat, and for the nearby kinds where you stand.
    Other Glyphic users show it in a floating list, over your nameplate, or
    both (Settings > General).

    How it reaches people near you depends on the client. The Classic flavors
    carry addon messages over SAY, so the server does the range for us. Retail
    and Forever do not, so it goes out on a hidden channel per zone, the way
    Musician and Typing Tracker do it, with your position rounded to
    Typing.GRID yards; each listener measures the distance itself and drops
    anyone beyond Typing.RANGE. A zone's channel only carries its own zone,
    so a crowd in Stormwind costs nothing to someone RPing in Feralas.

    Nothing here sends chat. A typing signal is an addon message, which needs
    no keypress, so timers are allowed here as they are not in Walkup.lua.
    Group chat goes to the group only; whispers are never announced.
-----------------------------------------------------------------------------]]

local Typing = {}
ns.Typing = Typing

Typing.PREFIX = "GlyphicTyping"
Typing.CHANNEL_PREFIX = "GlyphicTyping"
Typing.HEARTBEAT = 3        -- seconds between "still typing" while keys keep coming
Typing.EXPIRE = 8           -- a typist not heard from for this long has paused
Typing.RANGE = 40           -- yards: /say's earshot, as Voice.HEAR_YARDS has it
Typing.GRID = 5             -- positions go out rounded to this many yards
Typing.JOIN_DELAY = 8       -- after entering the world, so the game's channels go first
Typing.MAX_LINES = 6

-- Chat type to the one letter that goes on the wire, and back.
local KINDS = {
    SAY = "S", EMOTE = "E", YELL = "Y",
    PARTY = "P", PARTY_LEADER = "P",
    RAID = "R", RAID_LEADER = "R", RAID_WARNING = "R",
    INSTANCE_CHAT = "I", INSTANCE_CHAT_LEADER = "I",
}
local KIND_CHAT = { S = "SAY", E = "EMOTE", Y = "YELL", P = "PARTY", R = "RAID", I = "INSTANCE_CHAT" }
local PUBLIC = { S = true, E = true, Y = true }
Typing.KINDS, Typing.KIND_CHAT = KINDS, KIND_CHAT

Typing.SHOW_OPTIONS = {
    { value = "frame",  text = L["Floating list"] },
    { value = "plates", text = L["Above nameplates"] },
    { value = "both",   text = L["Both"] },
    { value = "off",    text = L["Off"] },
}
Typing.BACKGROUND_OPTIONS = {
    { value = "tooltip", text = L["Tooltip"] },
    { value = "bronze",  text = L["Bronze"] },
    { value = "none",    text = L["None"] },
}
Typing.PLATE_TEXT_OPTIONS = {
    { value = "words", text = L["typing..."] },
    { value = "name",  text = L["Name is typing..."] },
    { value = "dots",  text = L["Dots only"] },
}
Typing.COLOR_OPTIONS = {
    { value = "chat",   text = L["Chat colour"] },
    { value = "class",  text = L["Class colour"] },
    { value = "custom", text = L["One colour"] },
}
for _, list in ipairs({ Typing.SHOW_OPTIONS, Typing.BACKGROUND_OPTIONS, Typing.PLATE_TEXT_OPTIONS, Typing.COLOR_OPTIONS }) do
    for _, row in ipairs(list) do ns.Relocalize(row, { "text" }) end
end

-- Every display setting, with its default and the range or choices it takes.
local SETTINGS = {
    groupShare  = { default = true },
    background  = { default = "tooltip", options = Typing.BACKGROUND_OPTIONS },
    bgAlpha     = { default = 90, min = 0, max = 100 },
    fontSize    = { default = 11, min = 8, max = 20 },
    locked      = { default = false },
    plateText   = { default = "words", options = Typing.PLATE_TEXT_OPTIONS },
    plateSize   = { default = 11, min = 8, max = 20 },
    plateOffset = { default = 4, min = 0, max = 40 },
    nameColor   = { default = "chat", options = Typing.COLOR_OPTIONS },
}
Typing.SETTINGS = SETTINGS
Typing.DEFAULT_COLOR = { r = 1, g = 0.82, b = 0 }

local function now() return (GetTime and GetTime()) or 0 end

local function secret(v)
    return type(issecretvalue) == "function" and issecretvalue(v)
end

local function db()
    GlyphicDB = GlyphicDB or {}
    local t = GlyphicDB.typing
    if type(t) ~= "table" then t = {}; GlyphicDB.typing = t end
    if t.share == nil then t.share = true end
    if t.show == nil then t.show = "frame" end
    if t.locked == nil then
        -- The list followed the language bar's lock before it had its own.
        local w = GlyphicDB.widget
        t.locked = type(w) == "table" and w.locked and true or false
    end
    for key, s in pairs(SETTINGS) do
        if t[key] == nil then t[key] = s.default end
    end
    if type(t.color) ~= "table" then
        local c = Typing.DEFAULT_COLOR
        t.color = { r = c.r, g = c.g, b = c.b }
    end
    return t
end

function Typing.Get(key) return db()[key] end

local refresh, applyStyle

-- Stores one display setting, refusing a value outside its range or choices.
function Typing.Set(key, value)
    local s = SETTINGS[key]
    if not s then return false end
    if s.options then
        local found = false
        for _, o in ipairs(s.options) do if o.value == value then found = true end end
        if not found then return false end
    elseif s.min then
        value = tonumber(value)
        if not value then return false end
        value = math.max(s.min, math.min(s.max, math.floor(value + 0.5)))
    else
        value = value and true or false
    end
    db()[key] = value
    if key == "groupShare" and not value then Typing.Stop() end
    if applyStyle then applyStyle() end
    if refresh then refresh() end
    return true
end

function Typing.GetColor()
    local c = db().color
    return c.r, c.g, c.b
end

function Typing.SetColor(r, g, b)
    local c = db().color
    c.r, c.g, c.b = tonumber(r) or c.r, tonumber(g) or c.g, tonumber(b) or c.b
    if refresh then refresh() end
end

function Typing.Sharing() return db().share and true or false end
function Typing.Showing() return db().show ~= "off" end
function Typing.GetShow() return db().show end

local function showsFrame() local s = db().show; return s == "frame" or s == "both" end
local function showsPlates() local s = db().show; return s == "plates" or s == "both" end

-- Retail and Forever pass nearby signals over a channel; the Classic flavors
-- over SAY. Asked of both, because Forever is neither Mainline nor Classic by
-- project id, and is Mainline in everything that decides this.
function Typing.UsesChannel()
    return Compat.IsMainline() or Compat.IsForever()
end

--=========================================================================--
--  Where we are
--=========================================================================--
-- World coordinates, which are nil inside instances. Rounded before they
-- leave: a listener needs to know you are within forty yards, not where
-- you are standing to the inch.
local function position()
    if type(UnitPosition) ~= "function" then return nil end
    local ok, y, x, _, inst = pcall(UnitPosition, "player")
    if not ok or secret(y) or secret(x) or secret(inst) then return nil end
    if type(x) ~= "number" or type(y) ~= "number" or type(inst) ~= "number" then return nil end
    return x, y, inst
end

local function grid(v) return math.floor(v / Typing.GRID + 0.5) * Typing.GRID end

-- The zone you are in, climbing out of buildings, caves and dungeon floors so
-- that stepping into an inn does not move you to another channel.
function Typing.ZoneKey()
    if not (C_Map and C_Map.GetBestMapForUnit) then return nil end
    local ok, id = pcall(C_Map.GetBestMapForUnit, "player")
    if not ok or secret(id) or type(id) ~= "number" then return nil end
    local zoneType = Enum and Enum.UIMapType and Enum.UIMapType.Zone
    for _ = 1, 6 do
        local info = C_Map.GetMapInfo and C_Map.GetMapInfo(id)
        if not (zoneType and info and info.mapType and info.mapType > zoneType) then break end
        if not info.parentMapID or info.parentMapID == 0 then break end
        id = info.parentMapID
    end
    return id
end

--=========================================================================--
--  The channel (Retail and Forever)
--=========================================================================--
local channelName

function Typing.ChannelName() return channelName end

local function wantsChannel()
    return Typing.UsesChannel() and (Typing.Sharing() or Typing.Showing())
end

function Typing.SyncChannel()
    local zone = wantsChannel() and Typing.ZoneKey()
    local want = zone and (Typing.CHANNEL_PREFIX .. zone) or nil
    if want == channelName then return end
    if channelName and type(LeaveChannelByName) == "function" then
        pcall(LeaveChannelByName, channelName)
    end
    channelName = nil
    local join = JoinTemporaryChannel or JoinChannelByName
    if want and type(join) == "function" and pcall(join, want) then channelName = want end
end

local function channelIndex()
    if not channelName or type(GetChannelName) ~= "function" then return nil end
    local ok, id = pcall(GetChannelName, channelName)
    if ok and not secret(id) and type(id) == "number" and id > 0 then return id end
    return nil
end

-- The channel is plumbing, so its join and leave notices are not shown.
local function isOurChannel(name)
    if secret(name) or type(name) ~= "string" then return false end
    name = name:gsub("^%d+%.%s*", "")
    return name:sub(1, #Typing.CHANNEL_PREFIX) == Typing.CHANNEL_PREFIX
end
Typing.IsOurChannel = isOurChannel

local function noticeFilter(_, _, _, _, _, channelString, _, _, _, _, baseName)
    return isOurChannel(baseName) or isOurChannel(channelString)
end
if ChatFrame_AddMessageEventFilter then
    ChatFrame_AddMessageEventFilter("CHAT_MSG_CHANNEL_NOTICE", noticeFilter)
    ChatFrame_AddMessageEventFilter("CHAT_MSG_CHANNEL_NOTICE_USER", noticeFilter)
end

--=========================================================================--
--  Sending
--=========================================================================--
local mine = { kind = nil, lastSent = 0, dist = nil, target = nil }
Typing._mine = mine

local function transmit(msg, dist, target)
    if not Compat.canSendAddonMessage then return false end
    if Compat.InChatLockdown() then return false end
    return (pcall(Compat.SendAddonMessage, Typing.PREFIX, msg, dist, target))
end

-- Where a signal for this kind of chat goes, and what rides with it.
local function route(kind)
    if not PUBLIC[kind] then
        local dist = Compat.GroupChannel()
        return dist, nil, ""
    end
    if not Typing.UsesChannel() then return "SAY", nil, "" end
    local index = channelIndex()
    if not index then return nil end
    local x, y, inst = position()
    -- With no position there is no way for a stranger to know you are close.
    if not x then return nil end
    return "CHANNEL", index, (";%d;%d;%d"):format(grid(x), grid(y), inst)
end

function Typing.Stop()
    if not mine.kind then return end
    transmit("X", mine.dist, mine.target)
    mine.kind, mine.dist, mine.target, mine.lastSent = nil, nil, nil, 0
end

-- Called with the typing box's text and chat type whenever either changes.
-- `userInput` marks a keystroke: text set by code (Glyphic's own translation
-- on send, another addon) is not someone typing.
function Typing.OnInput(text, chatType, userInput)
    if secret(text) or secret(chatType) then return end
    local kind = KINDS[chatType]
    local typing = Typing.Sharing() and kind ~= nil and type(text) == "string"
        and text:find("%S") ~= nil and not text:find("^%s*/")
        and (PUBLIC[kind] or db().groupShare)
    if not typing then return Typing.Stop() end
    if not userInput then return end
    local t = now()
    if mine.kind == kind and t - mine.lastSent < Typing.HEARTBEAT then return end
    if mine.kind and mine.kind ~= kind then Typing.Stop() end
    local dist, target, payload = route(kind)
    if not dist then return end
    if transmit("T" .. kind .. payload, dist, target) then
        mine.kind, mine.lastSent, mine.dist, mine.target = kind, t, dist, target
    end
end

local hooked = {}
local function chatTypeOf(box)
    local t = box.GetAttribute and box:GetAttribute("chatType") or box.chatType
    if secret(t) then return nil end
    return t
end

local function hookBox(box)
    if type(box) ~= "table" or hooked[box] or not box.HookScript then return end
    hooked[box] = true
    local function check(self, userInput)
        local ok, text = pcall(self.GetText, self)
        if ok then Typing.OnInput(text, chatTypeOf(self), userInput) end
    end
    box:HookScript("OnTextChanged", check)
    -- Tab and /p switch the chat type without changing the text.
    box:HookScript("OnAttributeChanged", function(self, name)
        if name == "chattype" or name == "chatType" then check(self, true) end
    end)
    box:HookScript("OnHide", function() Typing.Stop() end)
end

function Typing.HookEditBoxes()
    for i = 1, (tonumber(NUM_CHAT_WINDOWS) or 10) do
        hookBox(_G["ChatFrame" .. i .. "EditBox"])
    end
end

--=========================================================================--
--  Receiving
--=========================================================================--
local typists = {}      -- [sender] = { kind =, seen = }
Typing._typists = typists

local function baseName(name) return (name:gsub("%-.*$", "")) end
local function firstName(name) return name:match("^(%S+)") end

local function isSelf(sender)
    local ok, me = pcall(UnitName, "player")
    if not ok or secret(me) or type(me) ~= "string" then return false end
    return sender == me or baseName(sender) == me or baseName(sender) == firstName(me)
end

local function isIgnored(sender)
    local fn = (C_FriendList and C_FriendList.IsIgnored) or IsIgnored
    if type(fn) ~= "function" then return false end
    local ok, yes = pcall(fn, sender)
    if ok and not secret(yes) and yes then return true end
    ok, yes = pcall(fn, baseName(sender))
    return ok and not secret(yes) and yes and true or false
end

local function inGroup(sender)
    for _, fn in ipairs({ UnitInParty, UnitInRaid }) do
        if type(fn) == "function" then
            local ok, yes = pcall(fn, baseName(sender))
            if ok and not secret(yes) and yes then return true end
        end
    end
    return false
end

local function near(x, y, inst)
    if not (x and y and inst) then return false end
    local mx, my, minst = position()
    if not mx or minst ~= inst then return false end
    local reach = Typing.RANGE + Typing.GRID
    return (mx - x) ^ 2 + (my - y) ^ 2 <= reach * reach
end

function Typing.OnMessage(message, sender, dist)
    if secret(message) or secret(sender) or secret(dist) then return end
    if type(message) ~= "string" or type(sender) ~= "string" or sender == "" then return end
    if isSelf(sender) then return end
    if message == "X" then
        if typists[sender] then typists[sender] = nil; refresh() end
        return
    end
    local kind, rest = message:match("^T(%u)(.*)$")
    if not (kind and KIND_CHAT[kind]) then return end
    if not Typing.Showing() or isIgnored(sender) then return end
    if PUBLIC[kind] then
        if dist == "CHANNEL" then
            local x, y, inst = rest:match("^;(%-?%d+);(%-?%d+);(%-?%d+)$")
            if not near(tonumber(x), tonumber(y), tonumber(inst)) then return end
        elseif dist ~= "SAY" and dist ~= "YELL" then
            return
        end
    elseif dist ~= "PARTY" and dist ~= "RAID" and dist ~= "INSTANCE_CHAT" then
        return
    end
    typists[sender] = { kind = kind, seen = now() }
    refresh()
end

-- Forget anyone not heard from in Typing.EXPIRE seconds.
function Typing.Prune()
    local t, gone = now(), false
    for sender, e in pairs(typists) do
        if t - e.seen > Typing.EXPIRE then typists[sender] = nil; gone = true end
    end
    return gone
end

function Typing.Typists()
    local list = {}
    for sender, e in pairs(typists) do list[#list + 1] = { sender = sender, kind = e.kind } end
    table.sort(list, function(a, b) return a.sender < b.sender end)
    return list
end

--=========================================================================--
--  Showing it
--=========================================================================--
-- A roleplay name where Total RP 3 has one, otherwise the character's.
function Typing.DisplayName(sender)
    local T = _G.AddOn_TotalRP3
    if type(T) == "table" and type(T.Player) == "table"
        and type(T.Player.CreateFromCharacterID) == "function" then
        local ok, name = pcall(function()
            return T.Player.CreateFromCharacterID(sender):GetRoleplayingName()
        end)
        if ok and type(name) == "string" and name ~= "" and not secret(name) then return name end
    end
    return baseName(sender)
end

local function kindColor(kind)
    local info = ChatTypeInfo and ChatTypeInfo[KIND_CHAT[kind]]
    if info and info.r then return info.r, info.g, info.b end
    return 1, 1, 1
end

local function hex(r, g, b)
    return ("%02x%02x%02x"):format(math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5),
        math.floor(b * 255 + 0.5))
end

-- A class is known for groupmates (UnitClass takes their name) and for anyone
-- Names.lua has seen speak; for anyone else the chat colour stands in.
local function classHex(sender)
    local C = ns.Colors
    if not (C and C.ClassHex) then return nil end
    local base = baseName(sender)
    local class = ns.Names and ns.Names.ClassOf and ns.Names.ClassOf(base)
    if not class and UnitClass then
        local ok, _, file = pcall(UnitClass, base)
        if ok and not secret(file) then class = file end
    end
    return C.ClassHex(class)
end

function Typing.NameHex(entry)
    local mode = db().nameColor
    if mode == "custom" then return hex(Typing.GetColor()) end
    if mode == "class" then
        local h = classHex(entry.sender)
        if h then return h end
    end
    return hex(kindColor(entry.kind))
end

local function setSize(fs, size)
    if not (fs.GetFont and fs.SetFont) then return end
    local path, _, flags = fs:GetFont()
    if path then fs:SetFont(path, size, flags) end
end

local dots = 3
local function dotText() return ("."):rep(dots) end

local frame, preview

local function savePosition(f)
    local point, _, relPoint, x, y = f:GetPoint()
    local t = db()
    t.point, t.relPoint, t.x, t.y = point or "CENTER", relPoint or point or "CENTER", x or 0, y or 0
end

local function buildFrame()
    if frame then return frame end
    local f = Compat.CreateBackdropFrame("Frame", "GlyphicTypingFrame", UIParent)
    f:SetSize(200, 30)
    f:SetFrameStrata("MEDIUM")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self)
        if db().locked then return end
        self:StartMoving()
    end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        savePosition(self)
    end)
    f.lines = {}
    for i = 1, Typing.MAX_LINES do
        local fs = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        fs:SetJustifyH("LEFT")
        f.lines[i] = fs
    end
    local t = db()
    f:SetPoint(t.point or "BOTTOMLEFT", UIParent, t.relPoint or t.point or "BOTTOMLEFT",
        t.x or 30, t.y or 260)
    f:Hide()
    frame = f
    Typing._frame = f
    applyStyle()
    return f
end

local function pitch() return db().fontSize + 4 end

applyStyle = function()
    local f = frame
    if not f then return end
    local t = db()
    if t.background == "none" then
        if f.SetBackdrop then f:SetBackdrop(nil) end
    else
        local a = t.bgAlpha / 100
        Compat.Backdrop(f, t.background, 0.05, 0.05, 0.07, a)
        if f.SetBackdropBorderColor then f:SetBackdropBorderColor(1, 1, 1, a) end
    end
    for i, fs in ipairs(f.lines) do
        setSize(fs, t.fontSize)
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", 10, -8 - (i - 1) * pitch())
    end
end

function Typing.ResetPosition()
    local t = db()
    t.point, t.relPoint, t.x, t.y = nil, nil, nil, nil
    local f = buildFrame()
    f:ClearAllPoints()
    f:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 30, 260)
end

local function lineFor(entry)
    return string.format(L["%s is typing"], "|cff" .. Typing.NameHex(entry) .. Typing.DisplayName(entry.sender) .. "|r") .. dotText()
end

local function drawFrame(list)
    local f = buildFrame()
    if preview then list = { { sender = "Jessiah", kind = "S" }, { sender = "Corvin", kind = "E" } } end
    if not (showsFrame() or preview) or #list == 0 then f:Hide(); return end
    local n = math.min(#list, Typing.MAX_LINES)
    local width = 120
    for i = 1, Typing.MAX_LINES do
        local fs = f.lines[i]
        if i <= n then
            fs:SetText(lineFor(list[i]))
            fs:Show()
            local w = fs.GetStringWidth and fs:GetStringWidth() or 0
            if type(w) == "number" and w + 24 > width then width = w + 24 end
        else
            fs:SetText("")
            fs:Hide()
        end
    end
    f:SetSize(math.ceil(width), 16 + n * pitch())
    f:Show()
end

-- One label per nameplate frame, made on first use and reused after.
local labels = {}
Typing._labels = labels

local function plateUnitName(unit)
    local ok, name, realm = pcall(UnitName, unit)
    if not ok or secret(name) or secret(realm) or type(name) ~= "string" then return nil end
    return name, realm
end

-- Does this nameplate belong to this sender? The wire name is "Name-Realm"
-- on Retail and a first name on Forever, whose UnitName carries a surname.
function Typing.PlateMatches(sender, name, realm)
    if not name then return false end
    local full = (type(realm) == "string" and realm ~= "") and (name .. "-" .. realm) or name
    local base = baseName(sender)
    return sender == full or sender == name or base == name or base == firstName(name)
end

local function plateLabel(plate)
    local l = labels[plate]
    if l then return l end
    l = CreateFrame("Frame", nil, UIParent)
    l:SetSize(160, 16)
    l.text = l:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    l.text:SetPoint("BOTTOM", 0, 0)
    labels[plate] = l
    return l
end

function Typing.PlateText(entry)
    local t = db()
    local open = "|cff" .. Typing.NameHex(entry)
    if t.plateText == "dots" then return open .. dotText() .. "|r" end
    if t.plateText == "name" then
        return open .. string.format(L["%s is typing"], Typing.DisplayName(entry.sender)) .. dotText() .. "|r"
    end
    return open .. L["typing"] .. dotText() .. "|r"
end

local function drawPlates(list)
    for _, l in pairs(labels) do l:Hide() end
    if not showsPlates() or #list == 0 then return end
    if not (C_NamePlate and C_NamePlate.GetNamePlates) then return end
    local ok, plates = pcall(C_NamePlate.GetNamePlates)
    if not ok or type(plates) ~= "table" then return end
    for _, plate in ipairs(plates) do
        local unit = type(plate) == "table" and plate.namePlateUnitToken
        local name, realm = unit and plateUnitName(unit)
        if name then
            for _, entry in ipairs(list) do
                if Typing.PlateMatches(entry.sender, name, realm) then
                    local l = plateLabel(plate)
                    l:ClearAllPoints()
                    -- A forbidden plate refuses the anchor; it then simply has no label.
                    if pcall(l.SetPoint, l, "BOTTOM", plate, "TOP", 0, db().plateOffset) then
                        setSize(l.text, db().plateSize)
                        l.text:SetText(Typing.PlateText(entry))
                        l:Show()
                    end
                    break
                end
            end
        end
    end
end

refresh = function()
    local list = Typing.Typists()
    drawFrame(list)
    drawPlates(list)
    Typing.SetTicking(#list > 0 or preview ~= nil)
end
Typing.Refresh = function() refresh() end

-- While anyone is typing, a driver frame animates the dots and expires the
-- quiet. It has no OnUpdate at all the rest of the time.
local driver = CreateFrame("Frame")
local elapsed = 0
function Typing.Tick(dt)
    elapsed = elapsed + (dt or 0)
    if elapsed < 0.4 then return end
    elapsed = 0
    dots = dots % 3 + 1
    if preview and now() > preview then preview = nil end
    Typing.Prune()
    refresh()
end

function Typing.SetTicking(on)
    if on then
        if not driver:GetScript("OnUpdate") then
            driver:SetScript("OnUpdate", function(_, dt) Typing.Tick(dt) end)
        end
    else
        driver:SetScript("OnUpdate", nil)
    end
end

-- `/glyphic typing test`: two made-up typists for ten seconds, so the list
-- can be seen and dragged into place without a second player.
function Typing.Preview()
    preview = now() + 10
    refresh()
end

--=========================================================================--
--  Settings and commands
--=========================================================================--
function Typing.SetSharing(on)
    db().share = on and true or false
    if not on then Typing.Stop() end
    Typing.SyncChannel()
end

function Typing.SetShow(value)
    for _, o in ipairs(Typing.SHOW_OPTIONS) do
        if o.value == value then
            db().show = value
            if value == "off" then for k in pairs(typists) do typists[k] = nil end end
            Typing.SyncChannel()
            refresh()
            return true
        end
    end
    return false
end

function Typing.Command(rest)
    local arg = string.lower(rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if arg == "test" then
        Typing.Preview()
    elseif arg == "on" then
        Typing.SetSharing(true)
        ns.Print(L["others nearby can see when you're typing."])
    elseif arg == "off" then
        Typing.SetSharing(false)
        ns.Print(L["you no longer show as typing."])
    else
        ns.Print(L["|cffffff00/glyphic typing on|off|r - let others see when you're typing; "
            .. "|cffffff00/glyphic typing test|r - show the list to move it."])
    end
    if ns.RefreshTypingPanel then ns.RefreshTypingPanel() end
end

--=========================================================================--
--  Events
--=========================================================================--
local events = CreateFrame("Frame")
Typing._events = events
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("ZONE_CHANGED_NEW_AREA")
events:RegisterEvent("CHAT_MSG_ADDON")
events:RegisterEvent("NAME_PLATE_UNIT_ADDED")
events:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
events:SetScript("OnEvent", function(_, event, ...)
    if event == "CHAT_MSG_ADDON" then
        local prefix, message, dist, sender = ...
        if secret(prefix) or prefix ~= Typing.PREFIX then return end
        Typing.OnMessage(message, sender, dist)
    elseif event == "PLAYER_LOGIN" then
        Compat.RegisterAddonMessagePrefix(Typing.PREFIX)
        Typing.HookEditBoxes()
        buildFrame()
    elseif event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
        local delay = event == "PLAYER_ENTERING_WORLD" and Typing.JOIN_DELAY or 1
        if C_Timer and C_Timer.After then
            C_Timer.After(delay, Typing.SyncChannel)
        else
            Typing.SyncChannel()
        end
    elseif next(typists) then
        refresh()
    end
end)
