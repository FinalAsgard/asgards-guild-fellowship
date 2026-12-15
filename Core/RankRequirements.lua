local _, addon = ...

-- Each guild rank's promotion requirements: what a character at that rank
-- must do to move up to the next rank. Every rank starts with none.
--
-- Four kinds of record, each stamped with when (server time) and by whom (a
-- character key) it last changed:
--   item  { t = "item", id, rank, label, kind, n?, position, deleted?, at,
--         by }
--         `rank` is the 0-based rank index (as the roster numbers ranks) the
--         item belongs to, `kind` an item kind (KINDS), `n` an automated
--         kind's number (days, or a level; the add-on and Discord checks
--         have none, and an add-on check made when it took days keeps
--         them, unused), `position` its place in the rank's list. A deleted item stays as a tombstone, so it
--         beats older edits made elsewhere.
--   rank  { t = "rank", rank, name, at, by }: the rank's name when an
--         officer last edited its requirements, so the editor can warn when
--         the game's rank at that index has another name (the guild master
--         inserted or removed a rank).
--   match { t = "match", rank, on, at, by }: whether alts are promoted to
--         match their player's highest character at `rank` (1 or more: no
--         alt is matched to the guild master's rank). A rank with no
--         record is on.
--   snooze { t = "snooze", rank, days, at, by }: how many days Not ready
--         snoozes a character at `rank` (1 or more), SNOOZE_MIN to
--         SNOOZE_MAX. A rank with no record snoozes for SNOOZE_DEFAULT.
--   place { t = "place", rank, alts?, altDays?, mainDays?, at, by }:
--         linked guilds' placement rules at `rank` (see PlacementPolicy):
--         how many alts a player may have in the guild, and how many days
--         an alt or the main may be offline; each missing is no limit.
-- An add-on that doesn't know a record's type refuses that record alone,
-- so a newer type doesn't stop an older add-on taking the rest.
-- The newest record wins per item (and per rank name and setting), with sync's
-- tie-break (time, then author), so every add-on settles on the same list.
-- Only records by officers are accepted, and labels longer than MAX_LABEL
-- are refused.
--
-- Sharing: each record is an officer card (CardRules' "rankreq", tier 4;
-- see CardFor and RecordOf), so guild sync v2 carries it through any
-- add-on user and it outlives the officer who set it. The saved table is
-- this add-on's copy of the cards.
--
-- Linked guilds: each guild has its own requirements, and ranks are never
-- matched across guilds. A record made while guilds are linked names its
-- guild (`guild`, and its card's subject starts "<guild>|"), so it reaches
-- the other guilds' add-ons over the Fellowship's channel and lands in
-- that guild's requirements alone. A record with none belongs to the guild
-- whose guild chat carried it.
--
-- Pure: the caller passes the saved table and the clock.
local RankRequirements = {
    KIND_CHECK = "check",
    KIND_CHECK_NOTE = "check-note",
    -- Automated kinds, checked from the guild's dates and the roster.
    KIND_CHAR_DAYS = "char-guild-days",
    KIND_PLAYER_DAYS = "player-guild-days",
    KIND_RANK_DAYS = "rank-days",
    KIND_LEVEL = "level",
    KIND_ADDON = "addon",
    -- The player has a Discord ID. Named "discord" from when it was "Has a
    -- Discord name set": items made then keep checking the Discord ID.
    KIND_DISCORD = "discord",
    -- The Discord bridge verified the player (DiscordSightings).
    KIND_DISCORD_VERIFIED = "discord-verified",
    -- Linked guilds: the player's highest character in guild `inGuild` is
    -- at rank `n` (an index in that guild's own rank list) or above.
    KIND_GUILD_RANK = "guild-rank",
    -- The Discord check's old default label, shown as the new one.
    OLD_DISCORD_LABEL = "Has a Discord name set",
    MAX_LABEL = 60,
    -- The most items a rank can have.
    MAX_ITEMS = 15,
    MAX_RANK = 9,
    -- How many days Not ready snoozes for (see SnoozeDays).
    SNOOZE_DEFAULT = 7,
    SNOOZE_MIN = 1,
    SNOOZE_MAX = 90,
    -- Placement rules' limits.
    MAX_ALTS = 50,
    MAX_DAYS = 3650,
}
addon.RankRequirements = RankRequirements

-- The item kinds, and their names in the editor.
RankRequirements.KINDS = {
    [RankRequirements.KIND_CHECK] = "Checkbox",
    [RankRequirements.KIND_CHECK_NOTE] = "Checkbox, needs a note",
    [RankRequirements.KIND_CHAR_DAYS] = "Character days in guild",
    [RankRequirements.KIND_PLAYER_DAYS] = "Player days in guild",
    [RankRequirements.KIND_RANK_DAYS] = "Days at rank",
    [RankRequirements.KIND_LEVEL] = "Character level",
    [RankRequirements.KIND_ADDON] = "Has the Guild Fellowship Addon",
    [RankRequirements.KIND_DISCORD] = "Has Discord ID",
    [RankRequirements.KIND_DISCORD_VERIFIED] = "Discord linked to Battle.net",
    [RankRequirements.KIND_GUILD_RANK] = "At least rank",
}

-- The automated kinds, in the order the editor lists them. A rank has at
-- most one item of each (see SetAutomated).
RankRequirements.AUTOMATED_ORDER = {
    RankRequirements.KIND_CHAR_DAYS,
    RankRequirements.KIND_PLAYER_DAYS,
    RankRequirements.KIND_RANK_DAYS,
    RankRequirements.KIND_LEVEL,
    RankRequirements.KIND_ADDON,
    RankRequirements.KIND_DISCORD,
    RankRequirements.KIND_DISCORD_VERIFIED,
    RankRequirements.KIND_GUILD_RANK,
}

-- The automated kinds, each with the range of its `n`, the label an item
-- gets when the officer leaves it blank, and what `n` is called in the
-- editor. A kind without a range (the add-on and Discord checks) has no
-- number.
RankRequirements.AUTOMATED = {
    [RankRequirements.KIND_CHAR_DAYS] = { low = 1, high = 3650, label = "In the guild %d days", number = "Days" },
    [RankRequirements.KIND_PLAYER_DAYS] = { low = 1, high = 3650, label = "Player in the guild %d days",
        number = "Days" },
    [RankRequirements.KIND_RANK_DAYS] = { low = 1, high = 3650, label = "At this rank %d days", number = "Days" },
    [RankRequirements.KIND_LEVEL] = { low = 1, high = 100, label = "Level %d", number = "Level" },
    -- Any of the player's characters ever heard on add-on sync.
    [RankRequirements.KIND_ADDON] = { label = "Has the Guild Fellowship Addon", legacyNumber = true },
    -- The player has a Discord ID on file.
    [RankRequirements.KIND_DISCORD] = { label = "Has Discord ID" },
    -- Linked guilds only: its label names the rank and guild ("Disciple
    -- in Asgard's Guild"), as the officer's add-on knew them.
    [RankRequirements.KIND_GUILD_RANK] = { low = 0, high = 9, label = "Rank %d", number = "Rank", inGuild = true },
    -- The Discord bridge saw the player talk in the guild's Discord with
    -- Battle.net linked.
    [RankRequirements.KIND_DISCORD_VERIFIED] = { label = "Discord linked to Battle.net" },
}


local Requirements = {}
Requirements.__index = Requirements

-- How often each saved table's requirements changed this session, keyed
-- by the table itself (see Revision). A Requirements object is made fresh
-- per call over the same table, so the count can't live on it.
local revisions = setmetatable({}, { __mode = "k" })

-- A number that changes whenever these requirements do, for caches worked
-- out from them.
function Requirements:Revision()
    return revisions[self.saved] or 0
end

local function isText(value)
    return type(value) == "string" and value ~= ""
end

local function isWhole(value, low, high)
    return type(value) == "number" and value == math.floor(value) and value >= low and value <= high
end

local function isStamp(record)
    return isWhole(record.at, 1, math.huge) and isText(record.by)
end

local function isLabel(value)
    return isText(value) and #value <= RankRequirements.MAX_LABEL and string.find(value, "%S") ~= nil
end

-- True when `record` has the shape of an item or rank record.
function RankRequirements.IsRecord(record)
    if type(record) ~= "table" or not isStamp(record) or not isWhole(record.rank, 0, RankRequirements.MAX_RANK) then
        return false
    end
    if record.guild ~= nil and not (isText(record.guild) and #record.guild <= RankRequirements.MAX_LABEL
        and string.find(record.guild, "|", 1, true) == nil)
    then
        return false
    end
    if record.t == "rank" then
        return isText(record.name) and #record.name <= RankRequirements.MAX_LABEL
    end
    if record.t == "match" then
        return record.rank >= 1 and type(record.on) == "boolean"
    end
    if record.t == "place" then
        return (record.alts == nil or isWhole(record.alts, 0, RankRequirements.MAX_ALTS))
            and (record.altDays == nil or isWhole(record.altDays, 1, RankRequirements.MAX_DAYS))
            and (record.mainDays == nil or isWhole(record.mainDays, 1, RankRequirements.MAX_DAYS))
    end
    if record.t == "snooze" then
        return record.rank >= 1 and isWhole(record.days, RankRequirements.SNOOZE_MIN, RankRequirements.SNOOZE_MAX)
    end
    if not (record.t == "item" and isText(record.id) and #record.id <= 80 and isLabel(record.label)
        and RankRequirements.KINDS[record.kind] ~= nil and isWhole(record.position, 0, 10000)
        and (record.deleted == nil or record.deleted == true))
    then
        return false
    end
    local automated = RankRequirements.AUTOMATED[record.kind]
    if automated ~= nil and automated.inGuild then
        if not (isText(record.inGuild) and #record.inGuild <= RankRequirements.MAX_LABEL) then
            return false
        end
    elseif record.inGuild ~= nil then
        return false
    end
    if automated == nil then
        return record.n == nil
    end
    if automated.low == nil then
        -- An add-on check made when it took a number of days keeps it,
        -- unused.
        return record.n == nil or (automated.legacyNumber == true and isWhole(record.n, 0, 10000))
    end
    return isWhole(record.n, automated.low, automated.high)
end

-- Whether `kind` is checked by the add-on rather than ticked.
function RankRequirements.IsAutomated(kind)
    return RankRequirements.AUTOMATED[kind] ~= nil
end

-- Whether automated `kind` takes a number.
function RankRequirements.HasNumber(kind)
    local automated = RankRequirements.AUTOMATED[kind]
    return automated ~= nil and automated.low ~= nil
end

-- The label an automated item of `kind` gets for `n` when left blank.
function RankRequirements.DefaultLabel(kind, n)
    local automated = RankRequirements.AUTOMATED[kind]
    return automated and string.format(automated.label, n) or nil
end

-- Why `n` doesn't suit automated `kind`, or nil when it does.
function RankRequirements.NumberProblem(kind, n)
    local automated = RankRequirements.AUTOMATED[kind]
    if automated ~= nil and automated.low ~= nil and not isWhole(n, automated.low, automated.high) then
        local what = kind == RankRequirements.KIND_LEVEL and "a level"
            or kind == RankRequirements.KIND_GUILD_RANK and "a rank" or "a number of days"
        return what .. " needs to be "
            .. automated.low .. " to " .. automated.high
    end
    return nil
end

local function copy(record)
    local result = {}
    local key, value
    for key, value in pairs(record) do
        result[key] = value
    end
    return result
end

-- `saved` is the table to keep the requirements in, filled in when empty.
-- options.isOfficer(key) -> boolean; options.guild: the guild they're
-- for, named on every record made here (nil while only one guild is
-- linked).
function RankRequirements.Create(saved, options)
    if type(saved.items) ~= "table" then
        saved.items = {}
    end
    if type(saved.ranks) ~= "table" then
        saved.ranks = {}
    end
    if type(saved.matches) ~= "table" then
        saved.matches = {}
    end
    if type(saved.snoozes) ~= "table" then
        saved.snoozes = {}
    end
    if type(saved.places) ~= "table" then
        saved.places = {}
    end
    options = options or {}
    return setmetatable({
        saved = saved,
        isOfficer = options.isOfficer or function()
            return false
        end,
        guild = options.guild,
    }, Requirements)
end

local function rankKey(rank)
    return "r" .. tostring(rank)
end

-- The card kind requirements travel as.
RankRequirements.CARD_KIND = "rankreq"

-- Where each type of record is kept in the saved table.
local STORES = { rank = "ranks", match = "matches", snooze = "snoozes", item = "items", place = "places" }
-- The order a snapshot lists the types in.
local TYPE_ORDER = { rank = 1, match = 2, snooze = 3, item = 4, place = 5 }

-- A record's key within its type's store.
local function storeKey(record)
    if record.t == "item" then
        return record.id
    end
    return rankKey(record.rank)
end

-- A record's card subject: its type and key ("item:<id>", "rank:r3"),
-- after its guild when it names one ("Iron Vanguard|rank:r3").
local function subjectOf(record)
    local subject = record.t .. ":" .. storeKey(record)
    if record.guild ~= nil then
        return record.guild .. "|" .. subject
    end
    return subject
end

-- The card for `record`, stamped with its own time and author.
function RankRequirements.CardFor(record)
    return addon.SettingCards.ToCard(RankRequirements.CARD_KIND, subjectOf(record), record)
end

-- The guild a requirement card names, or nil for one that names none.
function RankRequirements.GuildOfCard(card)
    if type(card) ~= "table" or type(card.s) ~= "string" then
        return nil
    end
    return string.match(card.s, "^([^|]+)|")
end

-- The record `card` carries, or nil when it isn't one.
function RankRequirements.RecordOf(card)
    local record = addon.SettingCards.FromCard(card)
    if record == nil or not RankRequirements.IsRecord(record)
        or card.s ~= subjectOf(record)
    then
        return nil
    end
    return record
end

function Requirements:heldOf(record)
    return self.saved[STORES[record.t]][storeKey(record)]
end

-- Applies a record received from another add-on (or made here): when it
-- has the right shape, its author is an officer, and it's newer than the
-- one held. `fromOfficer` is true when an officer's add-on sent it: then
-- its author need only have been an officer when they made it, so an item
-- by an officer since demoted isn't left out of a catch-up. Returns true
-- when applied.
function Requirements:Apply(record, fromOfficer)
    if not RankRequirements.IsRecord(record) then
        return false
    end
    if fromOfficer ~= true then
        local ok, officer = pcall(self.isOfficer, record.by)
        if not ok or officer ~= true then
            return false
        end
    end
    local held = self:heldOf(record)
    if held ~= nil and RankRequirements.IsRecord(held)
        and not addon.CardStore.IsNewerStamp(record.at, record.by, held.at, held.by)
    then
        return false
    end
    self.saved[STORES[record.t]][storeKey(record)] = copy(record)
    revisions[self.saved] = (revisions[self.saved] or 0) + 1
    return true
end

local function byPosition(a, b)
    if a.position ~= b.position then
        return a.position < b.position
    end
    return a.id < b.id
end

-- `record` as it shows: a Discord check still labelled "Has a Discord name
-- set" reads "Has Discord ID", what it checks now. A copy, so the record
-- (and the card it came from) is left as it is.
local function shown(record)
    if record.kind ~= RankRequirements.KIND_DISCORD or record.label ~= RankRequirements.OLD_DISCORD_LABEL then
        return record
    end
    local renamed = copy(record)
    renamed.label = RankRequirements.DefaultLabel(RankRequirements.KIND_DISCORD)
    return renamed
end

-- The live items of `rank`, in order.
function Requirements:Items(rank)
    local items = {}
    local _, record
    for _, record in pairs(self.saved.items) do
        if RankRequirements.IsRecord(record) and record.rank == rank and not record.deleted then
            table.insert(items, shown(record))
        end
    end
    table.sort(items, byPosition)
    return items
end

-- The live item `id`, or nil.
function Requirements:Item(id)
    local record = self.saved.items[id]
    if RankRequirements.IsRecord(record) and not record.deleted then
        return shown(record)
    end
    return nil
end

-- The ranks that have requirements, lowest index first.
function Requirements:Ranks()
    local seen, ranks = {}, {}
    local _, record
    for _, record in pairs(self.saved.items) do
        if RankRequirements.IsRecord(record) and not record.deleted and not seen[record.rank] then
            seen[record.rank] = true
            table.insert(ranks, record.rank)
        end
    end
    table.sort(ranks)
    return ranks
end

-- The name `rank` had when its requirements were last edited, or nil.
function Requirements:RankName(rank)
    local record = self.saved.ranks[rankKey(rank)]
    if RankRequirements.IsRecord(record) then
        return record.name
    end
    return nil
end

-- Whether alts are promoted to match their player's highest character at
-- `rank`: on unless an officer turned it off. Never for the guild master's
-- rank.
function Requirements:MatchesAlts(rank)
    if not isWhole(rank, 1, RankRequirements.MAX_RANK) then
        return false
    end
    local record = self.saved.matches[rankKey(rank)]
    return not (RankRequirements.IsRecord(record) and record.on == false)
end

-- How many days Not ready snoozes a character at `rank` for: the rank's
-- setting, or SNOOZE_DEFAULT.
function Requirements:SnoozeDays(rank)
    local record = self.saved.snoozes[rankKey(rank)]
    if RankRequirements.IsRecord(record) then
        return record.days
    end
    return RankRequirements.SNOOZE_DEFAULT
end

-- Linked guilds: the placement rules (see PlacementPolicy), rank ->
-- { alts, altDays, mainDays }, each nil for no limit; a rank with none
-- isn't listed.
function Requirements:Placement()
    local rules = {}
    local _, record
    for _, record in pairs(self.saved.places) do
        if RankRequirements.IsRecord(record) and record.t == "place"
            and (record.alts ~= nil or record.altDays ~= nil or record.mainDays ~= nil)
        then
            rules[record.rank] = { alts = record.alts, altDays = record.altDays, mainDays = record.mainDays }
        end
    end
    return rules
end

-- An officer sets `rank`'s placement rule `field` ("alts", "altDays" or
-- "mainDays") to `value`, nil for no limit. Returns the records to share,
-- or nil and why not.
function Requirements:SetPlacement(rank, field, value, author, at)
    if not isWhole(rank, 0, RankRequirements.MAX_RANK) then
        return nil, "that rank can't have placement rules"
    end
    local high = field == "alts" and RankRequirements.MAX_ALTS or RankRequirements.MAX_DAYS
    local low = field == "alts" and 0 or 1
    if field ~= "alts" and field ~= "altDays" and field ~= "mainDays" then
        return nil, "unknown placement rule"
    end
    if value ~= nil and not isWhole(value, low, high) then
        return nil, (field == "alts" and "alts" or "days") .. " need to be " .. low .. " to " .. high
            .. ", or empty for no limit"
    end
    local held = self.saved.places[rankKey(rank)]
    local record = { t = "place", rank = rank }
    if RankRequirements.IsRecord(held) then
        record.alts, record.altDays, record.mainDays = held.alts, held.altDays, held.mainDays
    end
    if record[field] == value then
        return {}
    end
    record[field] = value
    return self:commit({ self:stamped(record, author, at) }, author)
end

-- True when `rank` has requirements and was set up under another name than
-- `gameName`, the game's name for that rank index now.
function Requirements:Mismatch(rank, gameName)
    local stored = self:RankName(rank)
    return stored ~= nil and gameName ~= nil and stored ~= gameName and self:Items(rank)[1] ~= nil
end

-- Editing ------------------------------------------------------------------------

-- A new stamp for `record`'s change by `author` at `at`: always newer than
-- the one it replaces.
function Requirements:stamped(record, author, at)
    local held = self:heldOf(record)
    if held ~= nil and isWhole(held.at, 1, math.huge) and at <= held.at then
        at = held.at + 1
    end
    record.at, record.by = at, author
    return record
end

-- Makes and applies an officer's records. Returns them, or nil and why.
function Requirements:commit(records, author)
    local ok, officer = pcall(self.isOfficer, author)
    if not ok or officer ~= true then
        return nil, "only officers can change promotion requirements"
    end
    local index
    for index = 1, #records do
        records[index].guild = self.guild
        if not RankRequirements.IsRecord(records[index]) then
            return nil, "that can't be saved"
        end
    end
    for index = 1, #records do
        self:Apply(records[index])
    end
    return records
end

-- The rank's name record, when `rankName` is known.
function Requirements:nameRecord(rank, rankName, author, at)
    if not isText(rankName) then
        return nil
    end
    return self:stamped({ t = "rank", rank = rank, name = rankName }, author, at)
end

local function trimmed(text)
    return type(text) == "string" and (string.gsub(text, "^%s*(.-)%s*$", "%1")) or text
end

-- An officer adds an item of `kind` labelled `label` to the end of `rank`'s
-- list, stamping the rank's current name `rankName` too. An automated kind
-- needs its number `n`, and a blank label becomes DefaultLabel. Returns
-- the records to share, or nil and why not.
function Requirements:Add(rank, label, kind, rankName, author, at, n, inGuild)
    if RankRequirements.KINDS[kind] == nil then
        return nil, "unknown kind of item"
    end
    if not RankRequirements.HasNumber(kind) then
        n = nil
    elseif RankRequirements.NumberProblem(kind, n) then
        return nil, RankRequirements.NumberProblem(kind, n)
    end
    label = trimmed(label)
    if (label == nil or label == "") and RankRequirements.IsAutomated(kind) then
        label = RankRequirements.DefaultLabel(kind, n)
    end
    if not isLabel(label) then
        return nil, "a label needs 1 to " .. RankRequirements.MAX_LABEL .. " characters"
    end
    local items = self:Items(rank)
    if #items >= RankRequirements.MAX_ITEMS then
        return nil, "a rank can have at most " .. RankRequirements.MAX_ITEMS .. " items"
    end
    local position = items[#items] and items[#items].position + 1 or 1
    local id = tostring(author) .. ":" .. tostring(at)
    local suffix = 1
    while self.saved.items[id] ~= nil do
        suffix = suffix + 1
        id = tostring(author) .. ":" .. tostring(at) .. ":" .. suffix
    end
    local records = {
        self:stamped({ t = "item", id = id, rank = rank, label = label, kind = kind, n = n, position = position,
            inGuild = inGuild }, author, at),
    }
    table.insert(records, self:nameRecord(rank, rankName, author, at))
    return self:commit(records, author)
end

-- An officer changes item `id`'s `field` to `value` (a new record of the
-- whole item). Returns the records to share, or nil and why not.
function Requirements:change(id, author, at, edit)
    local item = self:Item(id)
    if item == nil then
        return nil, "that item no longer exists"
    end
    local record = copy(item)
    edit(record)
    return self:commit({ self:stamped(record, author, at) }, author)
end

-- An officer renames item `id`. Ticks on it are kept: they name the id.
function Requirements:Rename(id, label, author, at)
    label = trimmed(label)
    if not isLabel(label) then
        return nil, "a label needs 1 to " .. RankRequirements.MAX_LABEL .. " characters"
    end
    return self:change(id, author, at, function(record)
        record.label = label
    end)
end

-- An officer changes automated item `id`'s number to `n`. A label still
-- reading as the old number's default follows the new number.
function Requirements:SetNumber(id, n, author, at)
    local item = self:Item(id)
    if item == nil then
        return nil, "that item no longer exists"
    end
    if not RankRequirements.HasNumber(item.kind) then
        return nil, "only an automated item has a number"
    end
    if RankRequirements.NumberProblem(item.kind, n) then
        return nil, RankRequirements.NumberProblem(item.kind, n)
    end
    if n == item.n then
        return {}
    end
    return self:change(id, author, at, function(record)
        if record.label == RankRequirements.DefaultLabel(record.kind, record.n) then
            record.label = RankRequirements.DefaultLabel(record.kind, n)
        end
        record.n = n
    end)
end

-- An officer sets whether checkbox item `id` needs a note when ticked.
-- Ticks on it are kept.
function Requirements:SetNeedsNote(id, needsNote, author, at)
    local item = self:Item(id)
    if item == nil then
        return nil, "that item no longer exists"
    end
    if RankRequirements.IsAutomated(item.kind) then
        return nil, "only a checkbox can need a note"
    end
    local kind = needsNote and RankRequirements.KIND_CHECK_NOTE or RankRequirements.KIND_CHECK
    if kind == item.kind then
        return {}
    end
    return self:change(id, author, at, function(record)
        record.kind = kind
    end)
end

-- An officer deletes item `id`, leaving a tombstone.
function Requirements:Delete(id, author, at)
    return self:change(id, author, at, function(record)
        record.deleted = true
    end)
end

-- `rank`'s item of automated `kind`, or nil.
function Requirements:ItemOfKind(rank, kind)
    local items = self:Items(rank)
    local index
    for index = 1, #items do
        if items[index].kind == kind then
            return items[index]
        end
    end
    return nil
end

-- An officer turns automated check `kind` on (with its number `n`, when it
-- takes one) or off for `rank`. Turning on a check already on sets its
-- number; turning one off deletes every item of that kind at the rank.
-- The guild rank check also takes its guild `inGuild` and its `label`.
-- Returns the records to share, or nil and why not.
function Requirements:SetAutomated(rank, kind, enabled, n, rankName, author, at, inGuild, label)
    if not RankRequirements.IsAutomated(kind) then
        return nil, "unknown kind of check"
    end
    local ok, officer = pcall(self.isOfficer, author)
    if not ok or officer ~= true then
        return nil, "only officers can change promotion requirements"
    end
    local held = self:ItemOfKind(rank, kind)
    if not enabled then
        local records = {}
        local items = self:Items(rank)
        local index
        for index = 1, #items do
            if items[index].kind == kind then
                local deleted, reason = self:Delete(items[index].id, author, at)
                if deleted == nil then
                    return nil, reason
                end
                table.insert(records, deleted[1])
            end
        end
        return records
    end
    if kind == RankRequirements.KIND_GUILD_RANK then
        if not isText(inGuild) then
            return nil, "pick a guild"
        end
        if RankRequirements.NumberProblem(kind, n) then
            return nil, RankRequirements.NumberProblem(kind, n)
        end
        if held == nil then
            return self:Add(rank, label or "", kind, rankName, author, at, n, inGuild)
        end
        if held.n == n and held.inGuild == inGuild and (label == nil or held.label == label) then
            return {}
        end
        return self:change(held.id, author, at, function(record)
            record.n, record.inGuild, record.label = n, inGuild, label or record.label
        end)
    end
    if held == nil then
        return self:Add(rank, "", kind, rankName, author, at, n)
    end
    if RankRequirements.HasNumber(kind) then
        return self:SetNumber(held.id, n, author, at)
    end
    return {}
end

-- An officer sets whether alts are matched to `rank` (see MatchesAlts).
-- Returns the records to share, or nil and why not.
function Requirements:SetMatchesAlts(rank, on, author, at)
    if not isWhole(rank, 1, RankRequirements.MAX_RANK) then
        return nil, "alts can't be matched to that rank"
    end
    on = on == true
    if self:MatchesAlts(rank) == on then
        return {}
    end
    return self:commit({ self:stamped({ t = "match", rank = rank, on = on }, author, at) }, author)
end

-- An officer sets how many days Not ready snoozes a character at `rank`
-- for (see SnoozeDays): whole days, SNOOZE_MIN to SNOOZE_MAX. Returns the
-- records to share, or nil and why not.
function Requirements:SetSnoozeDays(rank, days, author, at)
    if not isWhole(rank, 1, RankRequirements.MAX_RANK) then
        return nil, "that rank can't be snoozed"
    end
    if not isWhole(days, RankRequirements.SNOOZE_MIN, RankRequirements.SNOOZE_MAX) then
        return nil, "a snooze needs to be " .. RankRequirements.SNOOZE_MIN .. " to " .. RankRequirements.SNOOZE_MAX
            .. " whole days"
    end
    if self:SnoozeDays(rank) == days then
        return {}
    end
    return self:commit({ self:stamped({ t = "snooze", rank = rank, days = days }, author, at) }, author)
end

-- An officer moves item `id` one place up (`step` -1) or down (1) in its
-- rank's list. Every item of the rank gets its new position, so the order
-- is the same everywhere. Returns the records to share, or nil and why not.
function Requirements:Move(id, step, author, at)
    local item = self:Item(id)
    if item == nil then
        return nil, "that item no longer exists"
    end
    local items = self:Items(item.rank)
    local from
    local index
    for index = 1, #items do
        if items[index].id == id then
            from = index
        end
    end
    -- An item moves past the next one of its own group (checkboxes, or
    -- automated checks), as the editor lists the groups apart.
    local automated = RankRequirements.IsAutomated(item.kind)
    local direction = step < 0 and -1 or 1
    local to = from + direction
    while items[to] ~= nil and RankRequirements.IsAutomated(items[to].kind) ~= automated do
        to = to + direction
    end
    if to < 1 or to > #items then
        return nil, "it can't move further"
    end
    items[from], items[to] = items[to], items[from]
    local records = {}
    for index = 1, #items do
        if items[index].position ~= index then
            local record = copy(items[index])
            record.position = index
            table.insert(records, self:stamped(record, author, at))
        end
    end
    return self:commit(records, author)
end

-- Snapshots ----------------------------------------------------------------------

-- Every record held, tombstones included (to put on cards).
function Requirements:Snapshot()
    local records = {}
    local recordType, store, _, record
    for recordType, store in pairs(STORES) do
        for _, record in pairs(self.saved[store]) do
            if RankRequirements.IsRecord(record) and record.t == recordType then
                table.insert(records, copy(record))
            end
        end
    end
    table.sort(records, function(a, b)
        if a.t ~= b.t then
            return TYPE_ORDER[a.t] < TYPE_ORDER[b.t]
        end
        return storeKey(a) < storeKey(b)
    end)
    return records
end
