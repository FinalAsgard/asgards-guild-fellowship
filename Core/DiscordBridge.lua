local _, addon = ...

-- Lines the game's Discord integration posts into guild chat. Each one is
-- a CHAT_MSG_GUILD event whose 18th argument, `discordInfo`, has
-- `fromDiscord` set, with the character last online on the person's linked
-- Battle.net account (`lastOnlineGUID`, `lastOnlineName`). The sender (the
-- event's second argument) is their Discord username: the Discord ID.
--
-- In game (#462) the client hides the rest from add-ons: the message text
-- and `globalName` come as "?", and `userID` as a small number counted per
-- session (1, 2, ...), not a lasting ID.
-- So `globalName` is only used when the sender isn't usable, a text
-- `userID` is the member ID, and otherwise the member ID is made from the
-- Discord ID (MEMBER_PREFIX), so two people are never one member.
--
-- Fallback, only when a line has no `discordInfo` (missing, or an empty
-- table): a guild line whose sender isn't on the guild roster counts as
-- bridged, the way Prat shows it, with the sender's name as the Discord ID
-- and no member ID or linked character.
--
-- On Retail, chat values can be secret inside instances and lockdown: a
-- secret or missing value means "not bridged", never an error.
--
-- Pure: the event's arguments and the checks are passed in.
local DiscordBridge = {
    -- The argument of CHAT_MSG_GUILD that carries `discordInfo`.
    DISCORD_INFO_ARGUMENT = 18,
    -- How many guild lines `/agf probe discord` prints.
    PROBE_LINES = 5,
    -- discordInfo's fields, in the order the probe prints them first.
    INFO_FIELDS = { "fromDiscord", "globalName", "userID", "lastOnlineGUID", "lastOnlineName" },
    -- A member ID made from the Discord ID, when the line has no usable
    -- `userID`.
    MEMBER_PREFIX = "name:",
}
addon.DiscordBridge = DiscordBridge

-- `value` when it's usable text: nil when it's missing, secret, empty, or
-- the "?" the client puts in place of hidden text.
local function usable(value, isSecret)
    if value == nil or isSecret(value) or type(value) ~= "string" or string.find(value, "^%?*$") ~= nil then
        return nil
    end
    return value
end

-- A text value of `info`'s (see usable).
local function textOf(info, field, isSecret)
    return usable(info[field], isSecret)
end

local function classify(message, sender, info, options)
    local isSecret = options.isSecret or function()
        return false
    end
    if message == nil or sender == nil or isSecret(message) or isSecret(sender) then
        return nil
    end
    if type(message) ~= "string" or type(sender) ~= "string" then
        return nil
    end
    local time = options.now and options.now() or nil
    if info ~= nil and isSecret(info) then
        return nil
    end
    if type(info) == "table" and next(info) ~= nil then
        local from = info.fromDiscord
        if from == nil or isSecret(from) or from ~= true then
            return nil
        end
        local discordId = usable(sender, isSecret) or textOf(info, "globalName", isSecret)
        if discordId == nil then
            return nil
        end
        return {
            discordId = discordId,
            memberId = textOf(info, "userID", isSecret) or DiscordBridge.MEMBER_PREFIX .. string.lower(discordId),
            linkedGuid = textOf(info, "lastOnlineGUID", isSecret),
            linkedName = textOf(info, "lastOnlineName", isSecret),
            text = message,
            time = time,
        }
    end
    -- No discordInfo: a sender off the guild roster.
    if sender == "" or options.onRoster == nil or options.onRoster(sender) ~= false then
        return nil
    end
    return { discordId = sender, text = message, time = time, fallback = true }
end

-- The bridged line a guild chat line is, or nil when it isn't one (or
-- can't be told):
--   { discordId, memberId?, linkedGuid?, linkedName?, text, time?, fallback? }
-- `message` and `sender` are the event's first two arguments and `info` its
-- `discordInfo`. options:
--   isSecret(value) -> true when the client hides `value` from add-ons
--   onRoster(name)  -> false when `name` isn't on the guild roster (nil or
--                      true keeps a line without discordInfo unbridged)
--   now()           -> the server time, or nil
function DiscordBridge.Classify(message, sender, info, options)
    local ok, bridged = pcall(classify, message, sender, info, options or {})
    return ok and bridged or nil
end

-- A value as the probe prints it.
local function shown(value, isSecret)
    local ok, secret = pcall(isSecret, value)
    if not ok or secret then
        return "<secret>"
    end
    if type(value) == "string" then
        return '"' .. value .. '"'
    end
    return tostring(value)
end

-- What `/agf probe discord` prints for one guild line: every event
-- argument (`arguments`, packed with `n`), numbered, with `discordInfo`
-- expanded field by field (its known fields first, then any others, by
-- name). `isSecret(value)` -> true for a value the client hides.
function DiscordBridge.ProbeLines(arguments, isSecret)
    isSecret = isSecret or function()
        return false
    end
    local lines = {}
    local count = math.max(arguments.n or #arguments, DiscordBridge.DISCORD_INFO_ARGUMENT)
    local index
    for index = 1, count do
        local value = arguments[index]
        local ok, secret = pcall(isSecret, value)
        if index == DiscordBridge.DISCORD_INFO_ARGUMENT and ok and not secret and type(value) == "table" then
            table.insert(lines, index .. " discordInfo:")
            local seen = {}
            local fieldIndex
            for fieldIndex = 1, #DiscordBridge.INFO_FIELDS do
                local field = DiscordBridge.INFO_FIELDS[fieldIndex]
                seen[field] = true
                table.insert(lines, "    " .. field .. " = " .. shown(value[field], isSecret))
            end
            local others = {}
            local field
            for field in pairs(value) do
                if not seen[field] then
                    table.insert(others, tostring(field))
                end
            end
            table.sort(others)
            for fieldIndex = 1, #others do
                table.insert(lines, "    " .. others[fieldIndex] .. " = " .. shown(value[others[fieldIndex]], isSecret))
            end
        else
            table.insert(lines, index .. (index == DiscordBridge.DISCORD_INFO_ARGUMENT and " discordInfo" or "")
                .. ": " .. shown(value, isSecret))
        end
    end
    return lines
end

local Probe = {}
Probe.__index = Probe

-- The probe's countdown: Start arms it for the next PROBE_LINES guild
-- lines, and Take answers each line's lines to print while it's armed.
function DiscordBridge.CreateProbe()
    return setmetatable({ left = 0 }, Probe)
end

function Probe:Start()
    self.left = DiscordBridge.PROBE_LINES
end

function Probe:IsArmed()
    return self.left > 0
end

-- The lines to print for this guild line (see ProbeLines), headed "Guild
-- line 2 of 5:", or nil once the probe isn't armed.
function Probe:Take(arguments, isSecret)
    if self.left <= 0 then
        return nil
    end
    local number = DiscordBridge.PROBE_LINES - self.left + 1
    self.left = self.left - 1
    local lines = { "Guild line " .. number .. " of " .. DiscordBridge.PROBE_LINES .. ":" }
    local body = DiscordBridge.ProbeLines(arguments, isSecret)
    local index
    for index = 1, #body do
        table.insert(lines, "  " .. body[index])
    end
    return lines
end
