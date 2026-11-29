local _, addon = ...

-- The officer channel probe, for `/agf probe officer`: "logping" asks every
-- officer's add-on that hears it to answer "logpong", so the probe can show
-- who the officer channel reaches. (The officers' guild log itself travels
-- as guild sync officer-only cards; see GuildLog's cards.) Only an
-- officer's add-on answers, and only another officer's ping.
--
-- Never in the way of play: answers are background work on `worker` (the
-- guild sync session), within its frame budget and never while busy.
--
-- Pure: the transport and the roster are passed in.
--   probe(message)     -> whether it could send `message` to the officer
--                         channel alone, with no fallback
--   answer(message)    sends a probe's answer to the guild's officers
--   log()              -> this officer's GuildLog and NameNormalizer, or
--                         nil when this character isn't an officer (or
--                         there's no guild)
--   selfKey()          -> the logged-in character's key, or nil
--   isOfficer(key)     -> boolean
--   worker             { Queue(work) }
local GuildLogSync = {
    PROTOCOL = 1,
    TYPE_PING = "logping",
    TYPE_PONG = "logpong",
    -- How long `/agf probe officer` waits for answers.
    PROBE_SECONDS = 5,
}
addon.GuildLogSync = GuildLogSync

GuildLogSync.TYPES = {
    [GuildLogSync.TYPE_PING] = true,
    [GuildLogSync.TYPE_PONG] = true,
}

local Sync = {}
Sync.__index = Sync

function GuildLogSync.Create(options)
    return setmetatable({
        probe = options.probe,
        answer = options.answer,
        log = options.log,
        selfKey = options.selfKey,
        isOfficer = options.isOfficer,
        worker = options.worker,
        -- Probe id -> the names of the officers whose add-ons answered.
        pings = {},
        pingCount = 0,
    }, Sync)
end

-- Probing ---------------------------------------------------------------------

-- Sends one ping to the officer channel alone. Returns its id, for
-- Answers, and whether it could be sent.
function Sync:Ping()
    self.pingCount = self.pingCount + 1
    local id = tostring(self.selfKey() or "") .. ":" .. self.pingCount
    self.pings[id] = {}
    local sent = self.probe({ v = GuildLogSync.PROTOCOL, t = GuildLogSync.TYPE_PING, id = id })
    return id, sent ~= false
end

-- The names (as the game reports them) of the officers whose add-ons
-- answered ping `id`, in the order they answered.
function Sync:Answers(id)
    return self.pings[id] or {}
end

-- What `/agf probe officer` prints: who answered the ping (`answers`,
-- names as the game reports them) next to who the add-on counts as an
-- officer online (`online`, a list of { key, name }), and who of those
-- didn't answer. `keyOf(name)` gives a character key.
function GuildLogSync.ProbeLines(answers, online, keyOf)
    local answered = {}
    local names = {}
    local answerIndex
    for answerIndex = 1, #answers do
        local key = keyOf(answers[answerIndex])
        if key ~= nil and not answered[key] then
            answered[key] = true
            table.insert(names, answers[answerIndex])
        end
    end
    local officers, missed = {}, {}
    local officerIndex
    for officerIndex = 1, #online do
        table.insert(officers, online[officerIndex].name)
        if not answered[online[officerIndex].key] then
            table.insert(missed, online[officerIndex].name)
        end
    end
    local function list(values)
        return values[1] ~= nil and table.concat(values, ", ") or "nobody"
    end
    return {
        "Officer channel probe:",
        "  Answered: " .. list(names),
        "  Officers online (by the add-on's officer rule): " .. list(officers),
        "  Missed by the officer channel: " .. list(missed),
    }
end

-- Receiving -------------------------------------------------------------------

-- A message from `sender` (a name as the game reports it): worked on in the
-- background, after anything heard before it.
function Sync:Receive(message, sender)
    if type(message) ~= "table" or message.v ~= GuildLogSync.PROTOCOL or not GuildLogSync.TYPES[message.t] then
        return
    end
    self.worker:Queue(function()
        self:Process(message, sender)
    end)
end

-- Works on one received message. Only an officer's add-on works on any, and
-- only on those from another officer.
function Sync:Process(message, sender)
    local log, normalizer = self.log()
    if log == nil then
        return
    end
    local senderKey = normalizer:Key(sender)
    if senderKey == nil or senderKey == self.selfKey() or not self.isOfficer(senderKey) then
        return
    end
    if message.t == GuildLogSync.TYPE_PING then
        if type(message.id) == "string" then
            self.answer({ v = GuildLogSync.PROTOCOL, t = GuildLogSync.TYPE_PONG, re = message.id })
        end
        return
    end
    local answers = self.pings[message.re]
    if answers ~= nil then
        table.insert(answers, sender)
    end
end
