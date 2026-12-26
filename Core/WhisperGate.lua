local _, addon = ...

-- The rules every add-on whisper follows, so none can flood a guildmate
-- who logged off with the game's "No player named ... is currently
-- playing." Pure: the time, the facts and the messages are handed in.
--
-- Liveness: a name the game said nobody is playing (MarkOffline "notFound")
-- is not whispered for OFFLINE_HOLD_SECONDS unless newer online evidence
-- (MarkOnline) arrives. A name reported offline by the roster, a presence
-- line or a party unit stays blocked until it's reported online. A name
-- nobody knows about (a linked or partner player) may be sent to.
--
-- Queue: one message per target is handed to the libraries at a time, the
-- next only after the last part of it went out (Done), so one logoff
-- costs one message's parts. "No player named" drops everything waiting.
--
-- Hide window: PartSent notes each part that went out, and Answers says
-- whether a "No player named" line answers one of our whispers: within
-- WHISPER_ANSWER_SECONDS of that target's last part, however long the
-- message waited in the queue. Names match without case, and with or
-- without their realm on either side.
local WhisperGate = {
    OFFLINE_HOLD_SECONDS = 5 * 60,
    WHISPER_ANSWER_SECONDS = 60,
    -- A message whose last part never reports back (a library without
    -- progress callbacks) stops holding up its target's queue after this.
    STUCK_SECONDS = 2 * 60,
    -- "No player named" lines the probe lists, hidden and shown each.
    PROBE_LINES = 5,
}
addon.WhisperGate = WhisperGate

local Gate = {}
Gate.__index = Gate

function WhisperGate.Create()
    return setmetatable({
        offline = {},
        onlineAt = {},
        queues = {},
        flying = {},
        lastPart = {},
        tokens = 0,
        counts = { sent = 0, heldOffline = 0, dropped = 0, purged = 0, hiddenLines = 0, shownLines = 0 },
        hidden = {},
        shown = {},
    }, Gate)
end

local function keyOf(name)
    return type(name) == "string" and string.lower(name) or nil
end

-- Whether two names (as keys) are the same character, with or without a
-- realm on either side.
local function same(first, second)
    if first == second then
        return true
    end
    local firstName, firstRealm = string.match(first, "^([^%-]+)%-(.+)$")
    local secondName, secondRealm = string.match(second, "^([^%-]+)%-(.+)$")
    if firstRealm ~= nil and secondRealm ~= nil then
        return false
    end
    return (firstName or first) == (secondName or second)
end

-- Whether two names, as the game or a roster gives them, are the same
-- character: without case, and with or without a realm on either side.
function WhisperGate.SameName(first, second)
    local firstKey, secondKey = keyOf(first), keyOf(second)
    return firstKey ~= nil and secondKey ~= nil and same(firstKey, secondKey)
end

-- The value in `map` under a key naming the same character as `key`.
local function find(map, key)
    if map[key] ~= nil then
        return map[key], key
    end
    local other, value
    for other, value in pairs(map) do
        if same(other, key) then
            return value, other
        end
    end
    return nil
end

-- Notes that `name` is offline. `why` "notFound" (the game said nobody
-- is playing) holds them for OFFLINE_HOLD_SECONDS; any other reason holds
-- until they're reported online.
function Gate:MarkOffline(name, now, why)
    local key = keyOf(name)
    if key == nil or type(now) ~= "number" then
        return
    end
    local _, existing = find(self.offline, key)
    self.offline[existing or key] = { at = now, why = why }
    local _, seen = find(self.onlineAt, key)
    if seen ~= nil then
        self.onlineAt[seen] = nil
    end
end

-- Notes newer evidence that `name` is online.
function Gate:MarkOnline(name, now)
    local key = keyOf(name)
    if key == nil then
        return
    end
    local _, existing = find(self.offline, key)
    if existing ~= nil then
        self.offline[existing] = nil
    end
    if type(now) == "number" then
        local _, seen = find(self.onlineAt, key)
        self.onlineAt[seen or key] = now
    end
end

-- Whether `name` may be whispered now: true, or false with the reason
-- ("offline"). facts.online is the roster's, presence's or party's live
-- answer for them (true, false, or nil when nobody knows).
function Gate:CanSend(name, now, facts)
    local key = keyOf(name)
    if key == nil then
        return false, "name"
    end
    local record, recordKey = find(self.offline, key)
    local online
    if type(facts) == "table" then
        online = facts.online
    end
    if record ~= nil then
        if record.why == "notFound" then
            if type(now) == "number" and now - record.at >= WhisperGate.OFFLINE_HOLD_SECONDS then
                self.offline[recordKey] = nil
            else
                return false, "offline"
            end
        elseif online == true then
            self.offline[recordKey] = nil
        else
            return false, "offline"
        end
    end
    -- A fresh "has come online" outweighs a roster that hasn't caught up.
    local seenAt = find(self.onlineAt, key)
    if online == false and not (seenAt ~= nil and type(now) == "number"
        and now - seenAt < WhisperGate.OFFLINE_HOLD_SECONDS)
    then
        return false, "offline"
    end
    return true
end

-- Puts `message` (anything the caller wants back) at the end of the
-- target's queue.
function Gate:Enqueue(name, message)
    local key = keyOf(name)
    if key == nil then
        return false
    end
    self.queues[key] = self.queues[key] or {}
    table.insert(self.queues[key], message)
    return true
end

-- The next message for `name` and its token, or nil while the last one is
-- still going out (or nothing waits). The caller then sends it and reports
-- each part (PartSent) and its end (Done, with the token).
function Gate:Next(name, now)
    local key = keyOf(name)
    local queue = key ~= nil and self.queues[key] or nil
    if queue == nil or queue[1] == nil then
        return nil
    end
    local flying = self.flying[key]
    if flying ~= nil then
        if type(now) == "number" and now - flying.at >= WhisperGate.STUCK_SECONDS then
            self.flying[key] = nil
        else
            return nil
        end
    end
    self.tokens = self.tokens + 1
    self.flying[key] = { at = type(now) == "number" and now or 0, token = self.tokens }
    return table.remove(queue, 1), self.tokens
end

-- The last part of the message Next handed out with `token` went out (or
-- it couldn't be sent): the next one may go. A token that no longer owns
-- the target (a late finish of a message given up on as stuck) releases
-- nothing. True when it released the target.
function Gate:Done(name, token)
    local key = keyOf(name)
    local flying = key ~= nil and self.flying[key] or nil
    if flying == nil or flying.token ~= token then
        return false
    end
    self.flying[key] = nil
    return true
end

-- Empties the queue of `name` (as the game printed it, with or without
-- the realm). Returns how many messages were dropped.
function Gate:Drop(name)
    local key = keyOf(name)
    if key == nil then
        return 0
    end
    local dropped = 0
    local other, queue
    for other, queue in pairs(self.queues) do
        if same(other, key) then
            dropped = dropped + #queue
            self.queues[other] = {}
        end
    end
    -- What was going out is stopped by the same error.
    for other in pairs(self.flying) do
        if same(other, key) then
            self.flying[other] = nil
        end
    end
    self.counts.dropped = self.counts.dropped + dropped
    return dropped
end

-- A part of a whisper to `name` went out. `feature` names what whispered.
function Gate:PartSent(name, now, feature)
    local key = keyOf(name)
    if key == nil or type(now) ~= "number" then
        return
    end
    self.lastPart[key] = { at = now, feature = feature }
end

-- The last part sent to someone named `errorName`: { at, feature }, or nil.
local function lastPartTo(self, errorName)
    local key = keyOf(errorName)
    return key ~= nil and find(self.lastPart, key) or nil
end

-- Whether a "No player named `errorName`" line answers one of our
-- whispers.
function Gate:Answers(errorName, now)
    local last = lastPartTo(self, errorName)
    return last ~= nil and type(now) == "number" and now - last.at <= WhisperGate.WHISPER_ANSWER_SECONDS
end

-- Whether any whisper went out in the last WHISPER_ANSWER_SECONDS.
function Gate:AnyRecently(now)
    if type(now) ~= "number" then
        return false
    end
    local _, last
    for _, last in pairs(self.lastPart) do
        if now - last.at <= WhisperGate.WHISPER_ANSWER_SECONDS then
            return true
        end
    end
    return false
end

-- Counts a message sent or held back as offline.
function Gate:CountSent()
    self.counts.sent = self.counts.sent + 1
end

function Gate:CountHeldBack()
    self.counts.heldOffline = self.counts.heldOffline + 1
end

-- Counts `parts` pending parts purged from the library's queue.
function Gate:CountPurged(parts)
    self.counts.purged = self.counts.purged + (parts or 0)
end

-- The game said nobody named `errorName` is playing: records the line
-- (for the probe), marks them offline for the hold and drops what waits
-- for them. Returns whether the line answers one of our whispers (so
-- it's hidden).
function Gate:NotFound(errorName, now)
    if keyOf(errorName) == nil then
        return false
    end
    local last = lastPartTo(self, errorName)
    local ours = self:Answers(errorName, now)
    local entry = {
        name = errorName,
        hadRealm = string.find(errorName, "-", 1, true) ~= nil,
        since = ours and type(now) == "number" and now - last.at or nil,
        feature = ours and last.feature or nil,
    }
    local list = ours and self.hidden or self.shown
    table.insert(list, entry)
    if #list > WhisperGate.PROBE_LINES then
        table.remove(list, 1)
    end
    local total = ours and "hiddenLines" or "shownLines"
    self.counts[total] = self.counts[total] + 1
    self:MarkOffline(errorName, now, "notFound")
    self:Drop(errorName)
    return ours
end

-- The lines `/agf probe whispers` prints.
function Gate:ProbeLines()
    local counts = self.counts
    local lines = {
        "Since login: " .. counts.sent .. " sent, " .. counts.heldOffline .. " held back as offline, "
            .. counts.dropped .. " dropped after an error, " .. counts.purged
            .. " parts purged from the library queue.",
        "\"No player named\" lines: " .. counts.hiddenLines .. " hidden, " .. counts.shownLines
            .. " shown.",
    }
    local function describe(label, list)
        local index
        for index = 1, #list do
            local entry = list[index]
            table.insert(lines, label .. " " .. entry.name .. ": " .. (entry.hadRealm and "with" or "without")
                .. " a realm, " .. (entry.since ~= nil and (entry.since .. " s after our last part") or "not ours")
                .. (entry.feature ~= nil and (", whispered by " .. tostring(entry.feature)) or "") .. ".")
        end
    end
    describe("Hidden", self.hidden)
    describe("Shown", self.shown)
    return lines
end
