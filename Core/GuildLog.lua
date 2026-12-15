local _, addon = ...

-- The long-term guild log: joins, invites, leaves, kicks, promotions and
-- demotions, kept forever (never pruned) in the saved table it's given.
-- Only officers' add-ons keep one. Events come from the game's guild event
-- log, whose entries carry only a relative age ("3 days ago"), and from
-- live events the add-on sees; the same event read again, or seen both
-- ways, is stored once.
--
-- Each entry: { type, character, name?, actor?, actorName?, fromRank?,
-- toRank?, rankName?, from?, to?, at, tolerance, source }. A "discord" entry
-- says the Discord bridge replaced the player's Discord ID (`character` is
-- its main) `from` one text `to` another, applied by `actor`'s add-on. A
-- "discord-link" entry says the bridge linked `character` to the player of
-- `actor` (its main), as one Battle.net account under Discord ID `to`. `character` and `actor` are
-- character keys (`name` and `actorName` their names as the game gave
-- them, for characters the roster no longer knows),
-- `fromRank` and `toRank` 0-based rank indexes (as the roster numbers
-- them), `rankName` the rank name the game gave for a rank change, `at` an
-- approximate server time, `tolerance` how far off `at` may be in seconds,
-- and `source` GuildLog.SOURCE_LOG or SOURCE_LIVE.
--
-- Pure: the caller passes the saved table and the facts.
local GuildLog = {
    JOIN = "join",
    INVITE = "invite",
    LEAVE = "leave",
    KICK = "kick",
    PROMOTE = "promote",
    DEMOTE = "demote",
    DISCORD = "discord",
    DISCORD_LINK = "discord-link",
    SOURCE_LOG = "log",
    SOURCE_LIVE = "live",
    HOUR = 3600,
    DAY = 86400,
    -- A live event's time is exact; this covers clocks that disagree and
    -- the game log's ages, which count whole hours.
    LIVE_TOLERANCE = 2 * 3600,
}
addon.GuildLog = GuildLog

GuildLog.TYPES = {
    GuildLog.JOIN, GuildLog.INVITE, GuildLog.LEAVE, GuildLog.KICK, GuildLog.PROMOTE, GuildLog.DEMOTE,
    GuildLog.DISCORD, GuildLog.DISCORD_LINK,
}
local KNOWN = {}
local index
for index = 1, #GuildLog.TYPES do
    KNOWN[GuildLog.TYPES[index]] = true
end

-- The game's event log type for each of ours, and who the entry's players
-- are: `actor` is the first player named, else none.
local GAME_TYPES = {
    join = { type = GuildLog.JOIN, character = 1 },
    invite = { type = GuildLog.INVITE, character = 2, actor = 1 },
    quit = { type = GuildLog.LEAVE, character = 1 },
    remove = { type = GuildLog.KICK, character = 2, actor = 1 },
    promote = { type = GuildLog.PROMOTE, character = 2, actor = 1, step = 1 },
    demote = { type = GuildLog.DEMOTE, character = 2, actor = 1, step = -1 },
}

local Log = {}
Log.__index = Log

-- How often each saved log's entries changed this session, keyed by its
-- entries table (see Revision).
local revisions = setmetatable({}, { __mode = "k" })

-- A number that changes whenever this log's entries do, for work done
-- from them.
function Log:Revision()
    return revisions[self.entries] or 0
end

local function isTime(value)
    return type(value) == "number" and value == value
end

local function count(value)
    return type(value) == "number" and value > 0 and math.floor(value) or 0
end

-- The approximate server time of an event `age` ({ years, months, days,
-- hours }, as the game log gives it) before `now`, and how far off it may
-- be: an hour's rounding, plus the length of months and years, which the
-- game doesn't say. Nil for no time.
function GuildLog.AgeToTime(now, age)
    if not isTime(now) or type(age) ~= "table" then
        return nil
    end
    local years, months = count(age.years), count(age.months)
    local seconds = (years * 365 + months * 30 + count(age.days)) * GuildLog.DAY + count(age.hours) * GuildLog.HOUR
    local tolerance = GuildLog.LIVE_TOLERANCE + (years * 12 + months) * 2 * GuildLog.DAY
    return now - seconds, tolerance
end

-- Turns entries read from the game's guild event log into events for
-- RecordBatch. Each raw entry is { type, actor, target, rank, age } as the
-- WoW adapter reads it (`actor` the first player named, `target` the
-- second). `keyOf(name)` gives a character key, and `rankIndexOf(name)` a
-- rank name's 0-based index or nil. Entries of an unknown type, or naming
-- nobody, are left out.
--
-- Each time is placed on the hour: an age counts whole hours, so every
-- read of one event then lands on one of two hours, and keeping the
-- earlier settles it in at most one step.
function GuildLog.FromGameEntries(raw, now, keyOf, rankIndexOf)
    local events = {}
    local rawIndex
    for rawIndex = 1, #(raw or {}) do
        local entry = raw[rawIndex]
        local kind = type(entry) == "table" and GAME_TYPES[entry.type] or nil
        local at, tolerance = GuildLog.AgeToTime(now, entry and entry.age)
        if at ~= nil then
            at = math.floor(at / GuildLog.HOUR) * GuildLog.HOUR
        end
        if kind ~= nil and at ~= nil then
            local names = { entry.actor, entry.target }
            local character = keyOf(names[kind.character])
            if character ~= nil then
                local event = {
                    type = kind.type,
                    character = character,
                    name = names[kind.character],
                    actor = kind.actor and keyOf(names[kind.actor]) or nil,
                    actorName = kind.actor and names[kind.actor] or nil,
                    at = at,
                    tolerance = tolerance,
                    source = GuildLog.SOURCE_LOG,
                }
                if kind.step ~= nil and type(entry.rank) == "string" and entry.rank ~= "" then
                    event.rankName = entry.rank
                    event.toRank = rankIndexOf(entry.rank)
                    -- Promotions and demotions move one rank at a time; a
                    -- promotion lowers the index.
                    if event.toRank ~= nil then
                        event.fromRank = event.toRank + kind.step
                    end
                end
                table.insert(events, event)
            end
        end
    end
    return events
end

-- `saved` is the table to keep the log in ({ entries = { ... } }), created
-- inside it when missing.
function GuildLog.Create(saved)
    if type(saved.entries) ~= "table" then
        saved.entries = {}
    end
    local log = setmetatable({ entries = saved.entries, byCharacter = {} }, Log)
    local entryIndex
    for entryIndex = 1, #log.entries do
        log:index(log.entries[entryIndex])
    end
    return log
end

function Log:index(entry)
    if type(entry) ~= "table" or type(entry.character) ~= "string" then
        return
    end
    local list = self.byCharacter[entry.character]
    if list == nil then
        list = {}
        self.byCharacter[entry.character] = list
    end
    table.insert(list, entry)
end

local function valid(event)
    return type(event) == "table" and KNOWN[event.type] and type(event.character) == "string"
        and event.character ~= "" and isTime(event.at)
end

local function hourOf(at)
    return math.floor(at / GuildLog.HOUR)
end

-- Whether `other`, an entry of a different type (or a change to a
-- different value), separates entries `a` and `b`: it falls between their
-- times, so a leave between two joins makes them two joins. Between two
-- live times any entry does. Once either was read from the game log, whose
-- times are only to the hour, another entry read from it does (a read keeps
-- a leave and a rejoin apart, see RecordBatch), and one seen live does in
-- an hour between theirs: a read lands in the event's hour or the next, so
-- a leave seen live just after a join seen live doesn't make a read of that
-- join a rejoin, while it still separates two joins read hours apart once
-- its own read is compacted away.
local function separates(other, a, b)
    if other.type == a.type and other.to == a.to then
        return false
    end
    if other.at <= math.min(a.at, b.at) or other.at >= math.max(a.at, b.at) then
        return false
    end
    if (a.source == GuildLog.SOURCE_LIVE and b.source == GuildLog.SOURCE_LIVE)
        or other.source ~= GuildLog.SOURCE_LIVE
    then
        return true
    end
    local hour = hourOf(other.at)
    return hour > math.min(hourOf(a.at), hourOf(b.at)) and hour < math.max(hourOf(a.at), hourOf(b.at))
end

-- Whether `a` and `b`, both read from the game log within the month (so
-- precise to the hour), are two hours or more apart: a read lands in the
-- event's hour or the next, so they're two events whatever lies between.
local function apart(a, b)
    return a.source == GuildLog.SOURCE_LOG and b.source == GuildLog.SOURCE_LOG
        and (a.tolerance or GuildLog.LIVE_TOLERANCE) <= GuildLog.LIVE_TOLERANCE
        and (b.tolerance or GuildLog.LIVE_TOLERANCE) <= GuildLog.LIVE_TOLERANCE
        and math.abs(hourOf(a.at) - hourOf(b.at)) >= 2
end

-- Whether another entry held about the character separates `a` and `b`,
-- or they're apart.
function Log:separated(a, b)
    if apart(a, b) then
        return true
    end
    local list = self.byCharacter[a.character] or {}
    local otherIndex
    for otherIndex = 1, #list do
        if separates(list[otherIndex], a, b) then
            return true
        end
    end
    return false
end

-- The stored entry `event` repeats, or nil: the same type, character, and
-- actor (when both name one), the same change (from and to), at a time
-- within either's tolerance, and not one in `skip`. The closest in time
-- wins.
function Log:match(event, skip)
    local best, bestGap
    local list = self.byCharacter[event.character] or {}
    local entryIndex
    for entryIndex = 1, #list do
        local entry = list[entryIndex]
        if not skip[entry] and entry.type == event.type
            and (entry.actor == nil or event.actor == nil or entry.actor == event.actor)
            and entry.to == event.to and entry.from == event.from
        then
            local gap = math.abs(entry.at - event.at)
            local tolerance = math.max(entry.tolerance or GuildLog.LIVE_TOLERANCE,
                event.tolerance or GuildLog.LIVE_TOLERANCE)
            if gap <= tolerance and (bestGap == nil or gap < bestGap) and not self:separated(entry, event) then
                best, bestGap = entry, gap
            end
        end
    end
    return best
end

-- Adds what `event` knows that `entry` doesn't, and takes its time when
-- it's the more precise one.
-- Of two records of one event, whether `event`'s time is the better one:
-- the more precise, then a live one over one from the game log, then the
-- earlier. Every add-on picks the same, so officers' logs settle on one
-- time for each event.
local function betterTime(event, entry)
    local tolerance = event.tolerance or GuildLog.LIVE_TOLERANCE
    local held = entry.tolerance or GuildLog.LIVE_TOLERANCE
    if tolerance ~= held then
        return tolerance < held
    end
    local live, heldLive = event.source == GuildLog.SOURCE_LIVE, entry.source == GuildLog.SOURCE_LIVE
    if live ~= heldLive then
        return live
    end
    return event.at < entry.at
end

-- Whether `event`, read from the game log by this add-on, only moves the
-- game-log time `entry` already holds: no more precise, so within its
-- tolerance. Such a move isn't taken from a read (see RecordBatch).
local function drift(entry, event)
    return event.source == GuildLog.SOURCE_LOG and entry.source == GuildLog.SOURCE_LOG
        and (event.tolerance or GuildLog.LIVE_TOLERANCE) >= (entry.tolerance or GuildLog.LIVE_TOLERANCE)
end

-- Adds what `event` knows that `entry` doesn't, and takes its time when
-- it's the better one, unless `keepLogTimes` and it's only drift. True
-- when `entry` changed.
local function merge(entry, event, keepLogTimes)
    local changed = false
    local fields = { "name", "actor", "actorName", "fromRank", "toRank", "rankName", "from" }
    local fieldIndex
    for fieldIndex = 1, #fields do
        local field = fields[fieldIndex]
        if entry[field] == nil and event[field] ~= nil then
            entry[field] = event[field]
            changed = true
        end
    end
    if betterTime(event, entry) and not (keepLogTimes and drift(entry, event)) then
        entry.at = event.at
        entry.tolerance = event.tolerance or GuildLog.LIVE_TOLERANCE
        entry.source = event.source or GuildLog.SOURCE_LIVE
        changed = true
    end
    return changed
end

-- Records the events of one reading (a read of the game log, or one live
-- event): each is stored unless it repeats a stored entry, which it then
-- fills in. Events of the same reading never repeat each other, and each
-- stored entry is repeated by at most one of them, so a leave and a rejoin
-- in one read stay two entries. `checkpoint`, when given, is called after
-- each event so a scheduler can spread the work across frames. Returns how
-- many entries were added, and the entries added or changed.
--
-- A read never moves a game-log time already held when it's no more
-- precise: re-reading the log then changes nothing and shares nothing.
-- Officers' logs still settle on one time, the earliest any of them shared
-- (see Merge), as each time held came from the read that added the entry,
-- which was shared, or from another officer's shared entry.
function Log:RecordBatch(events, checkpoint)
    return self:record(events, checkpoint, true)
end

function Log:record(events, checkpoint, keepLogTimes)
    local added = 0
    local changed = {}
    local used = {}
    local eventIndex
    for eventIndex = 1, #(events or {}) do
        local event = events[eventIndex]
        if valid(event) then
            local entry = self:match(event, used)
            if entry ~= nil then
                if merge(entry, event, keepLogTimes) then
                    table.insert(changed, entry)
                end
                used[entry] = true
            else
                entry = {
                    type = event.type,
                    character = event.character,
                    name = event.name,
                    actor = event.actor,
                    actorName = event.actorName,
                    fromRank = event.fromRank,
                    toRank = event.toRank,
                    rankName = event.rankName,
                    from = event.from,
                    to = event.to,
                    at = event.at,
                    tolerance = event.tolerance or GuildLog.LIVE_TOLERANCE,
                    source = event.source or GuildLog.SOURCE_LIVE,
                }
                table.insert(self.entries, entry)
                self:index(entry)
                used[entry] = true
                added = added + 1
                table.insert(changed, entry)
            end
        end
        if checkpoint ~= nil then
            checkpoint()
        end
    end
    if changed[1] ~= nil then
        revisions[self.entries] = (revisions[self.entries] or 0) + 1
    end
    return added, changed
end

-- Records one live event about `character` (named `name` by the game),
-- seen at `at`. True when it was added, and the entries added or changed
-- (as RecordBatch).
function Log:RecordLive(eventType, character, at, name)
    local added, changed = self:RecordBatch({ {
        type = eventType,
        character = character,
        name = name,
        at = at,
        tolerance = GuildLog.LIVE_TOLERANCE,
        source = GuildLog.SOURCE_LIVE,
    } })
    return added == 1, changed
end

local function newestFirst(a, b)
    if a.at ~= b.at then
        return a.at > b.at
    end
    return tostring(a.character) < tostring(b.character)
end

-- Every entry, newest first.
function Log:Entries()
    local list = {}
    local entryIndex
    for entryIndex = 1, #self.entries do
        if valid(self.entries[entryIndex]) then
            table.insert(list, self.entries[entryIndex])
        end
    end
    table.sort(list, newestFirst)
    return list
end

-- The entries about `character`, newest first.
function Log:EntriesFor(character)
    local list = {}
    local entries = self.byCharacter[character] or {}
    local entryIndex
    for entryIndex = 1, #entries do
        if valid(entries[entryIndex]) then
            table.insert(list, entries[entryIndex])
        end
    end
    table.sort(list, newestFirst)
    return list
end

-- Sharing between officers -------------------------------------------------------

-- The longest text an entry from another officer may carry.
GuildLog.MAX_TEXT = 64
-- The highest rank index the game has.
GuildLog.MAX_RANK = 9

local MODULUS = 4294967296
local SEPARATOR = "\31"

-- A string hash (djb2), the same on every add-on.
local function hash(text)
    local value = 5381
    local position
    for position = 1, #text do
        value = (value * 33 + string.byte(text, position)) % MODULUS
    end
    return value
end

function GuildLog.HashOf(entry)
    local parts = {
        tostring(entry.type), tostring(entry.character), tostring(entry.actor or ""),
        tostring(entry.toRank or ""), tostring(math.floor(entry.at)),
    }
    -- Only entries that have one, so every other entry keeps its hash.
    if entry.to ~= nil then
        table.insert(parts, tostring(entry.to))
    end
    return hash(table.concat(parts, SEPARATOR))
end

local function isWhole(value, low, high)
    return type(value) == "number" and value == math.floor(value) and value >= low and value <= high
end

local function text(value)
    if type(value) == "string" and value ~= "" and #value <= GuildLog.MAX_TEXT then
        return value
    end
    return nil
end

local function rank(value)
    if isWhole(value, 0, GuildLog.MAX_RANK) then
        return value
    end
    return nil
end

-- An entry from another officer, cleaned: only known fields of the right
-- kind, or nil when it isn't an entry at all.
function GuildLog.Clean(entry)
    if type(entry) ~= "table" or not KNOWN[entry.type] or text(entry.character) == nil
        or not isWhole(entry.at, 0, math.huge)
    then
        return nil
    end
    local tolerance = entry.tolerance
    if not isWhole(tolerance, 0, 100 * 365 * GuildLog.DAY) then
        tolerance = GuildLog.LIVE_TOLERANCE
    end
    return {
        type = entry.type,
        character = entry.character,
        name = text(entry.name),
        actor = text(entry.actor),
        actorName = text(entry.actorName),
        fromRank = rank(entry.fromRank),
        toRank = rank(entry.toRank),
        rankName = text(entry.rankName),
        from = text(entry.from),
        to = text(entry.to),
        at = entry.at,
        tolerance = tolerance,
        source = entry.source == GuildLog.SOURCE_LOG and GuildLog.SOURCE_LOG or GuildLog.SOURCE_LIVE,
    }
end

-- Merges `entries` received from another officer: each is cleaned (those
-- that aren't entries are dropped) and recorded as one reading, so it
-- fills in the entry it repeats rather than adding a second, and moves its
-- time to the better one (betterTime) even when both came from the game
-- log. `checkpoint`, as for RecordBatch. Returns how many were added, and
-- the entries added or changed.
function Log:Merge(entries, checkpoint)
    local events = {}
    local entryIndex
    for entryIndex = 1, #(type(entries) == "table" and entries or {}) do
        local event = GuildLog.Clean(entries[entryIndex])
        if event ~= nil then
            table.insert(events, event)
        end
    end
    return self:record(events, checkpoint, false)
end

-- Entries as guild sync v2 officer-only cards (CardRules' "logentry"):
-- each about "e<hash>" (HashOf), holding the entry, signed by the officer
-- whose add-on shared it. The same event recorded by two officers' add-ons
-- at slightly different times makes two cards; Merge settles them into one
-- entry, so every officer's log comes out the same.
GuildLog.CARD_KIND = "logentry"

-- The subject of `entry`'s card, without making the card.
function GuildLog.SubjectFor(entry)
    return "e" .. GuildLog.HashOf(entry)
end

-- The card for `entry`, signed by `author` at `now`.
function GuildLog.CardFor(entry, author, now)
    -- The entry's own time is packed as `when`: a card's stamp is its own.
    local packed = {}
    local field, value
    for field, value in pairs(entry) do
        packed[field] = value
    end
    packed.when, packed.at = entry.at, nil
    return { k = GuildLog.CARD_KIND, s = "e" .. GuildLog.HashOf(entry), v = addon.SettingCards.Pack(packed),
        t = now, a = author, g = now }
end

-- The entry `card` holds, or nil when it isn't one.
function GuildLog.EntryOf(card)
    local entry = addon.SettingCards.Unpack(card.v)
    if entry ~= nil then
        entry.at, entry.when = entry.when, nil
    end
    entry = entry and GuildLog.Clean(entry)
    if entry == nil or card.s ~= "e" .. GuildLog.HashOf(entry) then
        return nil
    end
    return entry
end

-- Compaction ------------------------------------------------------------------------

-- Add-ons before v1.3.1 shared an event again each time a read of the game
-- log moved its time, so one event can be held as several cards. A copy is
-- dropped when another card held about the same event holds everything it
-- does, at a time no worse (Covers): compaction, never pruning. Every
-- officer's add-on runs the same rule on the cards it holds (Compact), and
-- refuses a copy it would drop when it's sent again (Compacted).

-- The facts besides the time a copy must not hold more of.
local FACTS = { "name", "actor", "actorName", "fromRank", "toRank", "rankName", "from", "to" }

-- The character a log entry card is about: compaction's group.
local function characterOf(subject, held)
    local entry = held ~= nil and GuildLog.EntryOf({ s = subject, v = held.v }) or nil
    return entry and entry.character
end

-- Log:separated, among `entries`.
local function separatedIn(entries, a, b)
    if apart(a, b) then
        return true
    end
    local index
    for index = 1, #entries do
        if separates(entries[index], a, b) then
            return true
        end
    end
    return false
end

-- Whether entry `kept` holds everything entry `copy` does about one event:
-- the same type, character and change, every fact `copy` has the same,
-- within either's tolerance, at a time no worse (betterTime), and not two
-- entries with another event between them (`entries`: every entry held
-- about the character). A store still catching up may not hold what
-- separates two events yet, so catch-up sends and merges it first
-- (CardSync.InMergeOrder).
function GuildLog.Covers(kept, copy, entries)
    if kept.type ~= copy.type or kept.character ~= copy.character or kept.to ~= copy.to
        or kept.from ~= copy.from
    then
        return false
    end
    local index
    for index = 1, #FACTS do
        local fact = FACTS[index]
        if copy[fact] ~= nil and kept[fact] ~= copy[fact] then
            return false
        end
    end
    local tolerance = math.max(kept.tolerance or GuildLog.LIVE_TOLERANCE, copy.tolerance or GuildLog.LIVE_TOLERANCE)
    if math.abs(kept.at - copy.at) > tolerance or betterTime(copy, kept) then
        return false
    end
    return not separatedIn(entries or {}, kept, copy)
end

-- The log entry cards `store` holds about `character`: { card, entry }.
local function heldAbout(store, character)
    local held = {}
    store:Group(GuildLog.CARD_KIND, characterOf, character, function(card)
        local entry = GuildLog.EntryOf(card)
        if entry ~= nil then
            table.insert(held, { card = card, entry = entry })
        end
    end)
    return held
end

local function entriesOf(held)
    local entries = {}
    local index
    for index = 1, #held do
        entries[index] = held[index].entry
    end
    return entries
end

-- The better time first, then the lesser subject: the same order on every
-- add-on.
local function bestFirst(a, b)
    if betterTime(a.entry, b.entry) then
        return true
    end
    if betterTime(b.entry, a.entry) then
        return false
    end
    return a.card.s < b.card.s
end

-- Drops from card store `store` every log entry card about `character`
-- that a card it keeps Covers, best first. Returns how many it dropped.
function GuildLog.Compact(store, character)
    local held = heldAbout(store, character)
    table.sort(held, bestFirst)
    local entries = entriesOf(held)
    local kept = {}
    local dropped = 0
    local index, keptIndex
    for index = 1, #held do
        local covered = false
        for keptIndex = 1, #kept do
            if GuildLog.Covers(kept[keptIndex].entry, held[index].entry, entries) then
                covered = true
                break
            end
        end
        if covered then
            store:Remove(GuildLog.CARD_KIND, held[index].card.s)
            dropped = dropped + 1
        else
            table.insert(kept, held[index])
        end
    end
    if dropped > 0 and addon.PerfCounters ~= nil then
        addon.PerfCounters.Bump("logCompacted", dropped)
    end
    return dropped
end

-- Compacts every character's log entry cards in `store`. `checkpoint`,
-- when given, is called after each character. Returns how many it dropped.
function GuildLog.CompactAll(store, checkpoint)
    local characters = store:GroupKeys(GuildLog.CARD_KIND, characterOf)
    local dropped = 0
    local index
    for index = 1, #characters do
        dropped = dropped + GuildLog.Compact(store, characters[index])
        if checkpoint ~= nil then
            checkpoint()
        end
    end
    return dropped
end

-- The saved card tables CompactOnce compacted this session.
local compactedOnce = setmetatable({}, { __mode = "k" })

-- CompactAll, the first time this session for `store`'s saved cards.
-- Returns how many it dropped.
function GuildLog.CompactOnce(store, checkpoint)
    if compactedOnce[store.data] then
        return 0
    end
    compactedOnce[store.data] = true
    return GuildLog.CompactAll(store, checkpoint)
end

-- Whether log entry card `card` is a copy Compact drops: another card held
-- in `store` about its event Covers it. Cards in `alongside`, when given,
-- arrived with it: what they hold can separate it from a held card, but
-- they don't cover it.
function GuildLog.Compacted(store, card, alongside)
    local entry = GuildLog.EntryOf(card)
    if entry == nil then
        return false
    end
    local held = heldAbout(store, entry.character)
    local entries = entriesOf(held)
    local index
    for index = 1, #(alongside or {}) do
        local other = alongside[index] ~= card and GuildLog.EntryOf(alongside[index]) or nil
        if other ~= nil and other.character == entry.character then
            table.insert(entries, other)
        end
    end
    for index = 1, #held do
        if held[index].card.s ~= card.s and GuildLog.Covers(held[index].entry, entry, entries) then
            return true
        end
    end
    return false
end

-- What happened, in words: "Joined", "Invited", "Left", "Kicked",
-- "Promoted to Officer", "Demoted to Member". `rankName(index)` names a
-- rank by its index (nil when unknown); the name the game gave is used
-- when it can't.
function GuildLog.Describe(entry, rankName)
    local words = {
        join = "Joined",
        invite = "Invited",
        leave = "Left",
        kick = "Kicked",
        promote = "Promoted",
        demote = "Demoted",
        discord = "Discord ID changed",
        ["discord-link"] = "Linked by the Discord bridge",
    }
    local text = words[entry.type] or tostring(entry.type)
    if entry.type == GuildLog.PROMOTE or entry.type == GuildLog.DEMOTE then
        local name = entry.toRank ~= nil and rankName and rankName(entry.toRank) or nil
        name = name or entry.rankName
        if name ~= nil then
            text = text .. " to " .. name
        end
    end
    return text
end

local function ageText(age)
    age = type(age) == "table" and age or {}
    return count(age.years) .. "y " .. count(age.months) .. "m " .. count(age.days) .. "d " ..
        count(age.hours) .. "h"
end

-- What `/agf probe log` prints: whether each event log call exists
-- (`calls`, a list of { name, present }), then, when the log could be read
-- (`raw`, as the WoW adapter reads it), how many entries it holds, the
-- oldest one's age, and the first `shown` entries as the game gave them.
function GuildLog.ProbeLines(calls, raw, shown)
    local lines = {}
    local callIndex
    for callIndex = 1, #calls do
        table.insert(lines, calls[callIndex].name .. ": " .. (calls[callIndex].present and "yes" or "missing"))
    end
    if raw == nil then
        table.insert(lines, "The guild event log can't be read here; joins and leaves are recorded as they happen.")
        return lines
    end
    table.insert(lines, "Entries: " .. #raw)
    local oldest, oldestAt
    local rawIndex
    for rawIndex = 1, #raw do
        local at = GuildLog.AgeToTime(0, raw[rawIndex].age)
        if at ~= nil and (oldestAt == nil or at < oldestAt) then
            oldest, oldestAt = raw[rawIndex], at
        end
    end
    if oldest ~= nil then
        table.insert(lines, "Oldest entry: " .. ageText(oldest.age) .. " ago")
    end
    for rawIndex = 1, math.min(shown or 5, #raw) do
        local entry = raw[rawIndex]
        table.insert(lines, rawIndex .. ": type=" .. tostring(entry.type) .. " actor=" .. tostring(entry.actor) ..
            " target=" .. tostring(entry.target) .. " rank=" .. tostring(entry.rank) .. " age=" .. ageText(entry.age))
    end
    return lines
end
