local _, addon = ...

-- The Fellowship database inside the account-wide SavedVariables, schema v1.
-- Core/Persistence owns the root (schema version, the `guilds` container,
-- and refusing corrupt or newer roots). This module owns what lives in it:
-- one partition per guild (name plus realm), each holding durable character
-- and player records. The foundation already writes a v1 root with an empty
-- `guilds` container, so it migrates by creating partitions on first use.
--
-- Only lasting facts are persisted. Live roster state (online, zone,
-- last-online, note text) is read from the game when it's needed and never
-- written here.
local FellowshipStore = {
    SOURCE_MANUAL = "manual",
    SOURCE_NOTE = "note",
    SOURCE_ROSTER = "roster",
    -- Applied from an officer's edit received over guild sync.
    SOURCE_SYNC = "sync",
    -- How many greetings a player must already have before this user's
    -- greet prompt for them closes (GreetTally).
    GREET_CAP_DEFAULT = 2,
    GREET_CAP_MIN = 1,
    GREET_CAP_MAX = 10,
    -- The longest recruitment ad: one chat message.
    RECRUIT_AD_MAX = 255,
    -- How many players the user can pin as Friends.
    FRIEND_SLOTS = 5,
    -- Who Guild Greet prompts for (Store:GreetFor).
    GREET_FOR = { everyone = "everyone", grouped = "grouped", friends = "friends" },
    -- The card kinds (CardRules) each linked guild keeps for itself: its
    -- guild ad, Welcome mail and Slow mode settings, who it welcomed, its
    -- Guild Log and its promotion ticks (see Partition:GetCards).
    GUILD_CARD_KINDS = { setting = true, welcomed = true, logentry = true, tick = true },
}
-- Player profile text fields (schema 4), each with its longest value: the
-- Discord ID, Discord alias, location and bio. A character's own: stored
-- on the character that wrote it, as `<field>`, `<field>At` and `<field>By`.
FellowshipStore.PROFILE_FIELDS = { discord = 32, discordAlias = 32, location = 40, bio = 500 }
addon.FellowshipStore = FellowshipStore

local Store = {}
Store.__index = Store

local Partition = {}
Partition.__index = Partition

local function isWholeNumber(value)
    return type(value) == "number" and value >= 0 and value == math.floor(value)
end

local function isText(value)
    return type(value) == "string" and value ~= ""
end

local ROLES = { tank = true, healer = true, dps = true }

-- Whether `roles` is a list of distinct roles ("tank", "healer", "dps");
-- an empty list means none.
function FellowshipStore.IsRoleList(roles)
    if type(roles) ~= "table" or #roles > 3 then
        return false
    end
    local seen = {}
    local index
    for index = 1, #roles do
        if not ROLES[roles[index]] or seen[roles[index]] then
            return false
        end
        seen[roles[index]] = true
    end
    local count = 0
    local _
    for _ in pairs(roles) do
        count = count + 1
    end
    return count == #roles
end

-- Returns nil when a character record can be used, or why it can't.
local function characterProblem(character)
    if type(character) ~= "table" then
        return "character record is not a table"
    end
    if not isWholeNumber(character.player) then
        return "character has no valid player id"
    end
    if character.name ~= nil and not isText(character.name) then
        return "character name is invalid"
    end
    if character.class ~= nil and not isText(character.class) then
        return "character class is invalid"
    end
    if character.level ~= nil and not isWholeNumber(character.level) then
        return "character level is invalid"
    end
    if character.rank ~= nil and not isWholeNumber(character.rank) then
        return "character rank is invalid"
    end
    if character.source ~= nil and not isText(character.source) then
        return "character source is invalid"
    end
    if character.note ~= nil and not isText(character.note) then
        return "character note fingerprint is invalid"
    end
    if character.departed ~= nil and type(character.departed) ~= "number" then
        return "character departure date is invalid"
    end
    -- Linked guilds: the guild the character was last seen in.
    if character.guild ~= nil and not isText(character.guild) then
        return "character guild is invalid"
    end
    -- Guild sync (schema 2): when this character's main link was last set,
    -- and by whom (a character key).
    if character.mainAt ~= nil and not isWholeNumber(character.mainAt) then
        return "character main link time is invalid"
    end
    if character.mainBy ~= nil and not isText(character.mainBy) then
        return "character main link author is invalid"
    end
    -- Player profile (schema 3): the roles this character is willing to
    -- play, and when and by whom (always the character itself) they were set.
    if character.roles ~= nil and not FellowshipStore.IsRoleList(character.roles) then
        return "character role preferences are invalid"
    end
    if character.rolesAt ~= nil and not isWholeNumber(character.rolesAt) then
        return "character role preferences time is invalid"
    end
    if character.rolesBy ~= nil and not isText(character.rolesBy) then
        return "character role preferences author is invalid"
    end
    -- Declared main (schema 4): the player deliberately says this character
    -- is its main, and when and by whom that was set (officer data).
    if character.declared ~= nil and type(character.declared) ~= "boolean" then
        return "character declared main is invalid"
    end
    if character.declaredAt ~= nil and not isWholeNumber(character.declaredAt) then
        return "character declared main time is invalid"
    end
    if character.declaredBy ~= nil and not isText(character.declaredBy) then
        return "character declared main author is invalid"
    end
    if character.declaredSource ~= nil and not isText(character.declaredSource) then
        return "character declared main source is invalid"
    end
    -- Player profile text (schema 4): Discord ID and alias, location and
    -- bio, each with when and by whom it was set. An empty value was cleared.
    local field, longest
    for field, longest in pairs(FellowshipStore.PROFILE_FIELDS) do
        local value = character[field]
        if value ~= nil and (type(value) ~= "string" or #value > longest) then
            return "character " .. field .. " is invalid"
        end
        if character[field .. "At"] ~= nil and not isWholeNumber(character[field .. "At"]) then
            return "character " .. field .. " time is invalid"
        end
        if character[field .. "By"] ~= nil and not isText(character[field .. "By"]) then
            return "character " .. field .. " author is invalid"
        end
    end
    -- An out-of-date note an officer chose to leave alone: the note's
    -- fingerprint and the suggested note at the time (see NoteAudit).
    if character.noteIgnored ~= nil then
        local ignored = character.noteIgnored
        if type(ignored) ~= "table" or not isText(ignored.note) or type(ignored.suggested) ~= "string" then
            return "character ignored note is invalid"
        end
    end
    if character.rejected ~= nil then
        if type(character.rejected) ~= "table" then
            return "character rejected fingerprints are invalid"
        end
        local kind, fingerprint
        for kind, fingerprint in pairs(character.rejected) do
            if not isText(kind) or not isText(fingerprint) then
                return "character rejected fingerprints are invalid"
            end
        end
    end
    return nil
end

local function playerProblem(player)
    if type(player) ~= "table" then
        return "player record is not a table"
    end
    if not isText(player.main) then
        return "player has no main character"
    end
    if player.alias ~= nil and not isText(player.alias) then
        return "player alias is invalid"
    end
    if player.aliasSource ~= nil and not isText(player.aliasSource) then
        return "player alias source is invalid"
    end
    -- Guild sync (schema 2): when this player's alias was last set or
    -- cleared, and by whom (a character key).
    if player.aliasAt ~= nil and not isWholeNumber(player.aliasAt) then
        return "player alias time is invalid"
    end
    if player.aliasBy ~= nil and not isText(player.aliasBy) then
        return "player alias author is invalid"
    end
    -- The character the alias stamp was set through (see GetAliasStamp).
    if player.aliasFor ~= nil and not isText(player.aliasFor) then
        return "player alias anchor is invalid"
    end
    -- Guild sync v2: the player's identity, the same on every add-on (see
    -- CardRules).
    if player.identity ~= nil and not isText(player.identity) then
        return "player identity is invalid"
    end
    -- An earlier version's "Don't sync" flag, kept as it was and unused.
    if player.noSync ~= nil and player.noSync ~= true then
        return "player don't sync flag is invalid"
    end
    -- What changed about this player, and who changed it (see LogChange).
    if player.changes ~= nil and type(player.changes) ~= "table" then
        return "player change log is invalid"
    end
    if player.history ~= nil then
        if type(player.history) ~= "table" then
            return "player history is invalid"
        end
        local index
        for index = 1, #player.history do
            local entry = player.history[index]
            if type(entry) ~= "table" or not isText(entry.name) or not isText(entry.role) then
                return "player history is invalid"
            end
        end
    end
    return nil
end

-- Moves a record that can't be read aside, intact, so nothing is lost and
-- the rest of the partition stays usable.
local function quarantine(partition, collection, key, record, reason)
    table.insert(partition.quarantine, {
        collection = collection,
        key = key,
        reason = reason,
        record = record,
    })
end

-- Repairs one partition in place. Returns false when the partition itself is
-- unusable (it is then left untouched).
local function validatePartition(data)
    -- Check every container before touching anything, so a rejected
    -- partition is left exactly as it was.
    if type(data) ~= "table" then
        return false
    end
    local containers = {
        "characters", "players", "quarantine", "suggestions", "ledger", "forgeries", "unapplied",
        "recruitLedger", "recruitConfig", "recruitStats", "groupHistory", "ownCharacters", "dismissedOwn", "withdrawals",
        "welcomeConfig", "welcomeLedger", "guildLog", "membershipDates",
        "rankRequirements", "promotionChecks", "slowModeConfig", "cards", "archive",
        "requestOutcomes", "adoptionAsked", "perGuild", "merged",
    }
    local index
    for index = 1, #containers do
        local value = data[containers[index]]
        if value ~= nil and type(value) ~= "table" then
            return false
        end
    end
    if (data.nextPlayerId ~= nil and not isWholeNumber(data.nextPlayerId))
        or (data.lastFullScan ~= nil and type(data.lastFullScan) ~= "number")
    then
        return false
    end
    -- Markers an earlier build recorded as `unapplied` couldn't be applied;
    -- guild notes now win, so they are no longer conflicts. Their notes are
    -- read again by the next scan.
    if type(data.unapplied) == "table" and type(data.characters) == "table" then
        local entryIndex
        for entryIndex = 1, #data.unapplied do
            local entry = data.unapplied[entryIndex]
            if type(entry) == "table" and isText(entry.character)
                and type(data.characters[entry.character]) == "table"
            then
                data.characters[entry.character].note = nil
            end
        end
    end
    data.unapplied = nil
    -- An officer's ledger and forgery log, and Guild Recruit's ad times,
    -- are only created when needed.
    local optional = {
        unapplied = true, ledger = true, forgeries = true, recruitLedger = true, recruitConfig = true,
        recruitStats = true, groupHistory = true, ownCharacters = true, dismissedOwn = true, withdrawals = true,
        welcomeConfig = true, welcomeLedger = true, guildLog = true, membershipDates = true,
        rankRequirements = true, promotionChecks = true, slowModeConfig = true, cards = true,
        archive = true, requestOutcomes = true, adoptionAsked = true, perGuild = true, merged = true,
    }
    for index = 1, #containers do
        if not optional[containers[index]] and data[containers[index]] == nil then
            data[containers[index]] = {}
        end
    end
    -- Once, for conflicts an earlier build queued: guild notes now win, so
    -- the notes behind them are read again by the next scan.
    if data.notesWin == nil then
        if type(data.conflicts) == "table" then
            local entryIndex
            for entryIndex = 1, #data.conflicts do
                local entry = data.conflicts[entryIndex]
                if type(entry) == "table" and entry.from == nil and isText(entry.character)
                    and type(data.characters[entry.character]) == "table"
                then
                    data.characters[entry.character].note = nil
                end
            end
        end
        data.notesWin = true
    end
    -- Note conflicts are retired: nothing queues or reads them any more, so
    -- the saved list, from any earlier build, is deleted.
    data.conflicts = nil

    local highestId = 0
    local key, record
    for key, record in pairs(data.players) do
        local problem = "player id is not a whole number"
        if isWholeNumber(key) and key > 0 then
            problem = playerProblem(record)
        end
        if problem ~= nil then
            data.players[key] = nil
            quarantine(data, "players", key, record, problem)
        elseif key > highestId then
            highestId = key
        end
    end
    for key, record in pairs(data.characters) do
        local problem = "character key is invalid"
        if isText(key) then
            problem = characterProblem(record)
        end
        if problem == nil and data.players[record.player] == nil then
            problem = "character's player is missing"
        end
        if problem ~= nil then
            data.characters[key] = nil
            quarantine(data, "characters", key, record, problem)
        end
    end
    if data.nextPlayerId == nil or data.nextPlayerId <= highestId then
        data.nextPlayerId = highestId + 1
    end
    return true
end

-- `database` is the live SavedVariables root from Persistence:GetDatabase().
function FellowshipStore.Create(database)
    return setmetatable({ database = database, partitions = {} }, Store)
end

-- The partition key for a guild identity: "<guild name>-<realm>", with the
-- realm's spaces removed so it matches roster realm suffixes.
function FellowshipStore.PartitionKey(guild)
    if type(guild) ~= "table" or not isText(guild.name) or not isText(guild.realm) then
        return nil
    end
    return guild.name .. "-" .. string.gsub(guild.realm, "%s+", "")
end

-- Linked guilds share one Fellowship partition. `database.sharedWith`
-- maps the partition key of a guild that has no partition of its own to
-- the key of the partition it shares: the Fellowship's.
--
-- The key of the partition `key` shares, or nil.
function Store:sharedKey(key)
    local shared = type(self.database.sharedWith) == "table" and self.database.sharedWith[key] or nil
    if type(shared) == "string" and shared ~= key and type(self.database.guilds[shared]) == "table" then
        return shared
    end
    return nil
end

-- The keys of the saved partitions the guilds `guild` is linked with use
-- (FellowshipLinks, by the fellowship cards saved on this realm), each
-- once, leaving out `key` and `except`: the Fellowship's partitions not
-- yet folded into one.
function Store:fellowshipRootsFor(guild, key, except)
    local links = addon.FellowshipLinks
    if links == nil then
        return {}
    end
    local cards = {}
    self:EachRealmCard(guild, links.KIND, function(card)
        table.insert(cards, card)
    end)
    if cards[1] == nil then
        return {}
    end
    local view = links.Resolve(guild.name, cards)
    local suffix = string.sub(key, #guild.name + 1)
    local roots, seen = {}, { [key] = true }
    if except ~= nil then
        seen[except] = true
    end
    local index
    for index = 1, #view.guilds do
        local other = view.guilds[index]
        local otherKey = other.name .. suffix
        if other.status == links.STATUS_LINKED and type(self.database.guilds[otherKey]) == "table" then
            local root = self:sharedKey(otherKey) or otherKey
            -- A linked guild still sharing the partition of a guild that
            -- left the Fellowship (it hasn't logged in since) splits off
            -- first, taking what it built there; left out when it can't.
            if not view.linked[string.sub(root, 1, #root - #suffix)] then
                root = (root == otherKey or self:split(other, otherKey, root)) and otherKey or nil
            end
            if root ~= nil and not seen[root] then
                seen[root] = true
                table.insert(roots, root)
            end
        end
    end
    table.sort(roots)
    return roots
end

-- The names of the guilds `guild` is linked with now, itself included,
-- as a set (FellowshipLinks, by the fellowship cards saved on this realm),
-- or nil when there are no such cards to tell.
function Store:linkedNames(guild)
    local links = addon.FellowshipLinks
    if links == nil or type(self.database) ~= "table" or type(self.database.guilds) ~= "table" then
        return nil
    end
    local cards = {}
    self:EachRealmCard(guild, links.KIND, function(card)
        table.insert(cards, card)
    end)
    if cards[1] == nil then
        return nil
    end
    return links.Resolve(guild.name, cards).linked
end

-- Guild `guild` (partition key `key`) no longer links with the guild whose
-- partition (`shared`) it shares: it goes back to its own, its archive or
-- a new one, taking what it built while linked (FellowshipMerge.Split).
-- False, sharing on, when its archive can't be read.
function Store:split(guild, key, shared)
    local guilds = self.database.guilds
    local own = guilds[key]
    -- Nothing changes unless both can be read and the copy can run.
    if addon.FellowshipMerge == nil or not validatePartition(guilds[shared])
        or (own ~= nil and not validatePartition(own))
    then
        return false
    end
    if own == nil then
        own = {}
        guilds[key] = own
    end
    addon.FellowshipMerge.Split(guilds[shared], own, { guild = guild.name, fromKey = key,
        slots = FellowshipStore.FRIEND_SLOTS })
    self.database.sharedWith[key] = nil
    -- Every other partition holding the guild's containers, or that folded
    -- its partition in before, holds older copies of what it now has:
    -- folding it in again takes its own (FellowshipMerge). Only on its
    -- realm: a same-named guild elsewhere is another guild.
    local suffix = string.sub(key, #guild.name + 1)
    local other, data
    for other, data in pairs(guilds) do
        if other ~= shared and other ~= key and type(data) == "table"
            and type(other) == "string" and string.sub(other, -#suffix) == suffix
        then
            local held = type(data.perGuild) == "table" and data.perGuild[guild.name] or nil
            local folded = type(data.merged) == "table" and data.merged[key] ~= nil
            if folded or (type(held) == "table" and next(held) ~= nil) then
                if folded then
                    data.merged[key] = nil
                end
                data.splitOff = type(data.splitOff) == "table" and data.splitOff or {}
                data.splitOff[guild.name] = true
            end
        end
    end
    return true
end

-- Makes partition key `key` share partition `dataKey`, and any guild
-- that shared `key`'s share `dataKey` too.
function Store:share(key, dataKey)
    if type(self.database.sharedWith) ~= "table" then
        self.database.sharedWith = {}
    end
    local other, target
    for other, target in pairs(self.database.sharedWith) do
        if target == key then
            self.database.sharedWith[other] = dataKey
        end
    end
    self.database.sharedWith[key] = dataKey
end

-- Guild `guild` (partition key `key`) is linked with guilds whose saved
-- partitions are `roots`, and uses partition `own` (its own, or the one it
-- shares; nil when it has none): the one whose roster was published first
-- (FellowshipMerge.Winner) holds them all, the others folding into it
-- (FellowshipMerge), and their saved partitions are kept, unchanged, as
-- their archives. One that can't be read is left out. Returns the key of
-- the partition `guild` now uses.
function Store:fold(guild, key, own, roots)
    local merge = addon.FellowshipMerge
    local guilds = self.database.guilds
    local candidates = {}
    if own ~= nil then
        table.insert(candidates, own)
    end
    local index
    for index = 1, #roots do
        if validatePartition(guilds[roots[index]]) then
            table.insert(candidates, roots[index])
        end
    end
    if candidates[1] == nil or (own ~= nil and (candidates[2] == nil or merge == nil)) then
        return own
    end
    if merge == nil then
        self:share(key, candidates[1])
        return candidates[1]
    end
    local suffix = string.sub(key, #guild.name + 1)
    local function owner(partitionKey)
        return string.sub(partitionKey, 1, #partitionKey - #suffix)
    end
    local winner = candidates[1]
    for index = 2, #candidates do
        winner = merge.Winner(winner, guilds[winner], candidates[index], guilds[candidates[index]])
    end
    for index = 1, #candidates do
        local loser = candidates[index]
        if loser ~= winner then
            merge.Merge(guilds[winner], guilds[loser], { fromKey = loser, fromOwner = owner(loser),
                intoOwner = owner(winner) })
            self:share(loser, winner)
        end
    end
    if winner ~= key then
        self:share(key, winner)
    end
    return winner
end

-- The guild's partition, created on first use. Returns nil and a reason
-- when the database or that partition can't be used; corrupt data is then
-- left exactly as it was.
--
-- A guild linked into a Fellowship whose partition is saved here shares
-- that partition (one with saved data of its own is first folded in, see
-- Store:fold): its players and cards are the
-- Fellowship's, while its per-guild containers (Guild Recruit's, Guild
-- Mail's welcome settings and ledger, the Guild Log, rank requirements,
-- promotion checks, placement rules) and those containers' cards are its
-- own, kept by guild inside it. Friends and the rest of the player data
-- are the Fellowship's (greetings are the account's). A guild's own partition keeps those containers
-- where they always were, so a single guild sees no change.
function Store:Partition(guild)
    local key = FellowshipStore.PartitionKey(guild)
    if key == nil then
        return nil, "guild identity is unavailable"
    end
    if self.partitions[key] ~= nil then
        return self.partitions[key]
    end
    if type(self.database) ~= "table" or type(self.database.guilds) ~= "table" then
        return nil, "saved data is unavailable"
    end

    local shared = self:sharedKey(key)
    local linked = self:linkedNames(guild)
    if shared ~= nil and linked ~= nil
        and not linked[string.sub(shared, 1, #shared - (#key - #guild.name))]
        and self:split(guild, key, shared)
    then
        shared = nil
    end
    local own = shared or (self.database.guilds[key] ~= nil and key or nil)
    local dataKey = own
    if own == nil or validatePartition(self.database.guilds[own]) then
        local roots = self:fellowshipRootsFor(guild, key, shared)
        if roots[1] ~= nil then
            dataKey = self:fold(guild, key, own, roots)
        end
    end
    dataKey = dataKey or key
    local data = self.database.guilds[dataKey]
    if data == nil then
        data = {}
        self.database.guilds[dataKey] = data
    end
    if not validatePartition(data) then
        return nil, "saved data for " .. guild.name .. " is unreadable; it was left unchanged"
    end

    -- `guild`: the guild it's used for; `owner`: the guild whose own
    -- partition it is.
    local owner = string.sub(dataKey, 1, #dataKey - (#key - #guild.name))
    -- `linked`: the guilds linked now (nil when that can't be told), so
    -- Friends of guilds no longer linked stay out of sight.
    local partition = setmetatable({ data = data, key = dataKey, guild = guild.name, owner = owner,
        guest = dataKey ~= key, linked = linked }, Partition)
    partition:RepairAliasStamps()
    self.partitions[key] = partition
    return partition
end

-- Every card of kind `kind` held in any saved guild on `guild`'s realm
-- (this one included), as cards: fn(card, guildName) for each, with the
-- name of the guild whose partition holds it. Reads only; creates
-- nothing, and skips what isn't a card.
function Store:EachRealmCard(guild, kind, fn)
    local key = FellowshipStore.PartitionKey(guild)
    if key == nil or type(self.database) ~= "table" or type(self.database.guilds) ~= "table" then
        return
    end
    local suffix = string.sub(key, #guild.name + 1)
    local partitionKey, data
    for partitionKey, data in pairs(self.database.guilds) do
        local cards = type(data) == "table" and type(data.cards) == "table" and data.cards[kind] or nil
        if type(partitionKey) == "string" and string.sub(partitionKey, -#suffix) == suffix and type(cards) == "table"
        then
            local subject, held
            for subject, held in pairs(cards) do
                if type(held) == "table" then
                    local card = { k = kind, s = subject, v = held.v, t = held.t, a = held.a, g = held.g, d = held.d }
                    if addon.CardStore.IsCard(card) then
                        fn(card, string.sub(partitionKey, 1, #partitionKey - #suffix))
                    end
                end
            end
        end
    end
end

-- A stamp of the cards of `kind` held on guild `guild`'s realm (as
-- EachRealmCard walks them), without copying any: per partition, how many
-- and their times added up. It changes when a card is added, dropped or
-- replaced by a newer one there, whoever wrote it.
function Store:RealmCardStamp(guild, kind)
    local key = FellowshipStore.PartitionKey(guild)
    if key == nil or type(self.database) ~= "table" or type(self.database.guilds) ~= "table" then
        return ""
    end
    local suffix = string.sub(key, #guild.name + 1)
    local count, total, partitions = 0, 0, 0
    local partitionKey, data
    for partitionKey, data in pairs(self.database.guilds) do
        local cards = type(data) == "table" and type(data.cards) == "table" and data.cards[kind] or nil
        if type(partitionKey) == "string" and string.sub(partitionKey, -#suffix) == suffix and type(cards) == "table"
        then
            partitions = partitions + 1
            local held
            for _, held in pairs(cards) do
                if type(held) == "table" and type(held.t) == "number" then
                    count = count + 1
                    total = total + held.t
                end
            end
        end
    end
    return partitions .. ":" .. count .. ":" .. total
end

-- Where the player panel was last left on screen ({ point, relativePoint,
-- x, y }), shared by every character, or nil when it was never moved or an
-- unusable value is stored.
function Store:GetPlayerPanelPosition()
    local position = type(self.database) == "table" and self.database.playerPanel or nil
    if type(position) ~= "table" or type(position.point) ~= "string" or type(position.relativePoint) ~= "string"
        or type(position.x) ~= "number" or type(position.y) ~= "number"
    then
        return nil
    end
    return position
end

-- Saves where the player panel was left. An unusable existing value is
-- left alone.
function Store:SetPlayerPanelPosition(position)
    if type(self.database) ~= "table" or type(position) ~= "table" then
        return false
    end
    if self.database.playerPanel ~= nil and type(self.database.playerPanel) ~= "table" then
        return false
    end
    self.database.playerPanel = {
        point = position.point, relativePoint = position.relativePoint, x = position.x, y = position.y,
    }
    return true
end

-- A usable saved screen position: { point, relativePoint, x, y }.
local function isPosition(position)
    return type(position) == "table" and type(position.point) == "string"
        and type(position.relativePoint) == "string" and type(position.x) == "number"
        and type(position.y) == "number"
end

-- The character `key`'s own layout table (the new window's and the LFG
-- button's places, whether that button is hidden), or nil when it's absent
-- or unusable. With `create`, an absent one is made.
function Store:characterLayout(key, create)
    if type(self.database) ~= "table" or not isText(key) then
        return nil
    end
    if self.database.characterLayout == nil and create then
        self.database.characterLayout = {}
    end
    local layouts = self.database.characterLayout
    if type(layouts) ~= "table" then
        return nil
    end
    if layouts[key] == nil and create then
        layouts[key] = {}
    end
    if type(layouts[key]) ~= "table" then
        return nil
    end
    return layouts[key]
end

function Store:layoutPosition(key, field)
    local layout = self:characterLayout(key)
    local position = layout and layout[field] or nil
    if not isPosition(position) then
        return nil
    end
    return { point = position.point, relativePoint = position.relativePoint, x = position.x, y = position.y }
end

function Store:setLayoutPosition(key, field, position)
    if not isPosition(position) then
        return false
    end
    local layout = self:characterLayout(key, true)
    if layout == nil then
        return false
    end
    layout[field] = { point = position.point, relativePoint = position.relativePoint, x = position.x, y = position.y }
    return true
end

-- Where the add-on's new window was last left on the character `key`'s
-- screen ({ point, relativePoint, x, y }), or nil when it was never moved
-- there or an unusable value is stored. Each character keeps its own.
function Store:WindowPosition(key)
    return self:layoutPosition(key, "window")
end

-- Saves where the new window was left on the character `key`. An
-- unusable existing value is left alone.
function Store:SetWindowPosition(key, position)
    return self:setLayoutPosition(key, "window", position)
end

-- Where the LFG button was last left on the character `key`'s screen, as
-- WindowPosition.
function Store:LfgButtonPosition(key)
    return self:layoutPosition(key, "lfgButton")
end

function Store:SetLfgButtonPosition(key, position)
    return self:setLayoutPosition(key, "lfgButton", position)
end

-- Whether the LFG button shows on the character `key`: yes unless it was
-- hidden there. Hidden means "not participating right now", and it stays
-- hidden across reloads and logins until it's brought back.
function Store:LfgButtonShown(key)
    local layout = self:characterLayout(key)
    return layout == nil or layout.lfgButtonHidden ~= true
end

-- Shows or hides the LFG button on the character `key`. An unusable
-- existing layout is left alone.
function Store:SetLfgButtonShown(key, shown)
    if type(shown) ~= "boolean" then
        return false
    end
    local layout = self:characterLayout(key, true)
    if layout == nil then
        return false
    end
    layout.lfgButtonHidden = (not shown) or nil
    return true
end

-- The minimap button's saved state (LibDBIcon's angle and hidden flag),
-- created on first use. Nil when an unusable value is stored there; it is
-- then left alone.
function Store:GetMinimapState()
    if type(self.database) ~= "table" then
        return nil
    end
    if self.database.minimap == nil then
        self.database.minimap = {}
    end
    if type(self.database.minimap) ~= "table" then
        return nil
    end
    return self.database.minimap
end

-- Whether chat tags are on, shared by every guild. On unless turned off;
-- an unusable stored value counts as on.
function Store:ChatTagsEnabled()
    return type(self.database) ~= "table" or self.database.chatTags ~= false
end

-- Turns chat tags on or off. An unusable existing value is left alone.
function Store:SetChatTagsEnabled(enabled)
    if type(self.database) ~= "table" or type(enabled) ~= "boolean" then
        return false
    end
    if self.database.chatTags ~= nil and type(self.database.chatTags) ~= "boolean" then
        return false
    end
    self.database.chatTags = enabled
    return true
end

-- Whether guild officers count as Friends (the Friends page's Officers
-- section, Friends greetings); off unless turned on. Account-wide.
function Store:FriendsCountOfficers()
    return type(self.database) == "table" and self.database.friendsOfficers == true
end

-- Turns counting officers as Friends on or off. An unusable existing value
-- is left alone.
function Store:SetFriendsCountOfficers(enabled)
    if type(self.database) ~= "table" or type(enabled) ~= "boolean" then
        return false
    end
    if self.database.friendsOfficers ~= nil and type(self.database.friendsOfficers) ~= "boolean" then
        return false
    end
    self.database.friendsOfficers = enabled
    return true
end

-- Whether a new Ask to join request plays the ready-check sound; on
-- unless turned off. Account-wide.
function Store:LfgAskSound()
    return type(self.database) ~= "table" or self.database.lfgAskSound ~= false
end

-- Turns the Ask to join sound on or off. An unusable existing value is left
-- alone.
function Store:SetLfgAskSound(enabled)
    if type(self.database) ~= "table" or type(enabled) ~= "boolean" then
        return false
    end
    if self.database.lfgAskSound ~= nil and type(self.database.lfgAskSound) ~= "boolean" then
        return false
    end
    self.database.lfgAskSound = enabled
    return true
end

-- Whether a new Guild LFG Board group that fits opens the LFG drawer (a
-- nudge); on unless turned off. Account-wide.
function Store:LfgNudgeOpen()
    return type(self.database) ~= "table" or self.database.lfgNudgeOpen ~= false
end

-- Turns nudges on or off. An unusable existing value is left alone.
function Store:SetLfgNudgeOpen(enabled)
    if type(self.database) ~= "table" or type(enabled) ~= "boolean" then
        return false
    end
    if self.database.lfgNudgeOpen ~= nil and type(self.database.lfgNudgeOpen) ~= "boolean" then
        return false
    end
    self.database.lfgNudgeOpen = enabled
    return true
end

-- Whether a nudge plays a sound; on unless turned off. Account-wide.
function Store:LfgNudgeSound()
    return type(self.database) ~= "table" or self.database.lfgNudgeSound ~= false
end

-- Turns the nudge sound on or off. An unusable existing value is left
-- alone.
function Store:SetLfgNudgeSound(enabled)
    if type(self.database) ~= "table" or type(enabled) ~= "boolean" then
        return false
    end
    if self.database.lfgNudgeSound ~= nil and type(self.database.lfgNudgeSound) ~= "boolean" then
        return false
    end
    self.database.lfgNudgeSound = enabled
    return true
end

-- The partner guilds whose LFG groups the player hid, by name, each with
-- when it was hidden: { [guild] = time }, a copy. Account-wide, and never
-- synced: it's the player's own choice.
function Store:HiddenGuilds()
    local hidden = {}
    local saved = type(self.database) == "table" and self.database.lfgHiddenGuilds or nil
    if type(saved) == "table" then
        local name, at
        for name, at in pairs(saved) do
            if type(name) == "string" and type(at) == "number" then
                hidden[name] = at
            end
        end
    end
    return hidden
end

-- Hides partner guild `guild`'s groups (at `now`), or, `hidden` false,
-- shows them again. True when saved.
function Store:SetGuildHidden(guild, hidden, now)
    if type(self.database) ~= "table" or type(guild) ~= "string" or guild == "" then
        return false
    end
    if type(self.database.lfgHiddenGuilds) ~= "table" then
        if not hidden then
            return true
        end
        self.database.lfgHiddenGuilds = {}
    end
    self.database.lfgHiddenGuilds[guild] = hidden and (type(now) == "number" and now or 0) or nil
    return true
end

-- Whether a new listing starts shared with partner guilds (Share new
-- groups with partners); on unless turned off. Account-wide.
function Store:LfgSharePartners()
    return type(self.database) ~= "table" or self.database.lfgSharePartners ~= false
end

-- Turns sharing new listings with partners on or off. An unusable existing
-- value is left alone.
function Store:SetLfgSharePartners(enabled)
    if type(self.database) ~= "table" or type(enabled) ~= "boolean" then
        return false
    end
    if self.database.lfgSharePartners ~= nil and type(self.database.lfgSharePartners) ~= "boolean" then
        return false
    end
    self.database.lfgSharePartners = enabled
    return true
end

-- Whether a chat line announces each new Guild LFG Board group the
-- character could join; off unless turned on. Account-wide.
function Store:LfgChatLine()
    return type(self.database) == "table" and self.database.lfgChatLine == true
end

-- Turns that chat line on or off. An unusable existing value is left alone.
function Store:SetLfgChatLine(enabled)
    if type(self.database) ~= "table" or type(enabled) ~= "boolean" then
        return false
    end
    if self.database.lfgChatLine ~= nil and type(self.database.lfgChatLine) ~= "boolean" then
        return false
    end
    self.database.lfgChatLine = enabled
    return true
end

-- Whether a party the player forms or comes to lead is listed on the
-- Guild LFG Board straight away (Auto-list my parties); off unless turned
-- on, and an unusable saved value reads as off. Account-wide.
function Store:LfgAutoList()
    return type(self.database) == "table" and self.database.lfgAutoList == true
end

-- Turns Auto-list on or off. An unusable existing value is left alone.
function Store:SetLfgAutoList(enabled)
    if type(self.database) ~= "table" or type(enabled) ~= "boolean" then
        return false
    end
    if self.database.lfgAutoList ~= nil and type(self.database.lfgAutoList) ~= "boolean" then
        return false
    end
    self.database.lfgAutoList = enabled
    return true
end

-- Whether the player's unlisted parties show on guildmates' Guild LFG
-- Boards as Playing (Show my party on the guild's board); on unless turned
-- off, and an unusable saved value reads as on. Account-wide.
function Store:LfgShareParty()
    return not (type(self.database) == "table" and self.database.lfgShareParty == false)
end

-- Turns Show my party on the guild's board on or off. An unusable existing
-- value is left alone.
function Store:SetLfgShareParty(enabled)
    if type(self.database) ~= "table" or type(enabled) ~= "boolean" then
        return false
    end
    if self.database.lfgShareParty ~= nil and type(self.database.lfgShareParty) ~= "boolean" then
        return false
    end
    self.database.lfgShareParty = enabled
    return true
end

-- The kinds of chat tag whose color can be chosen (see ChatAnnotator).
local CHAT_TAG_KINDS = { alias = true, main = true }

-- Whether `color` is a color as saved: six hex digits, "rrggbb".
function FellowshipStore.IsColor(color)
    return type(color) == "string" and string.find(color, "^%x%x%x%x%x%x$") ~= nil
end

-- The color chosen for a kind of chat tag ("alias" or "main"), shared by
-- every guild, as "rrggbb" in lower case; nil when none was chosen or the
-- saved value is unusable.
function Store:ChatTagColor(kind)
    local colors = type(self.database) == "table" and self.database.chatTagColors or nil
    if type(colors) ~= "table" or not FellowshipStore.IsColor(colors[kind]) then
        return nil
    end
    return string.lower(colors[kind])
end

-- Saves the color for a kind of chat tag. False for an unknown kind or
-- anything that isn't a color; an unusable existing value is left alone.
function Store:SetChatTagColor(kind, color)
    if type(self.database) ~= "table" or not CHAT_TAG_KINDS[kind] or not FellowshipStore.IsColor(color) then
        return false
    end
    local colors = self.database.chatTagColors
    if colors == nil then
        colors = {}
        self.database.chatTagColors = colors
    elseif type(colors) ~= "table" then
        return false
    end
    colors[kind] = string.lower(color)
    return true
end

-- Guild Greet's saved state, shared by every character on the account and
-- created on first use: the on/off switch, the greetings, and the last
-- greeting used in each category (GreetingLibrary owns their shape). Nil
-- when an unusable value is stored there; it is then left alone.
function Store:GetGreetState()
    if type(self.database) ~= "table" then
        return nil
    end
    if self.database.greet == nil then
        self.database.greet = {}
    end
    if type(self.database.greet) ~= "table" then
        return nil
    end
    return self.database.greet
end

-- Whether Guild Greet is on. On unless turned off; unusable saved data
-- counts as on, as with chat tags.
function Store:GreetEnabled()
    local state = type(self.database) == "table" and self.database.greet or nil
    return type(state) ~= "table" or state.enabled ~= false
end

-- Turns Guild Greet on or off. An unusable existing value is left alone.
function Store:SetGreetEnabled(enabled)
    if type(enabled) ~= "boolean" then
        return false
    end
    local state = self:GetGreetState()
    if state == nil or (state.enabled ~= nil and type(state.enabled) ~= "boolean") then
        return false
    end
    state.enabled = enabled
    return true
end

-- Whether Guild Greet prompts inside a dungeon, raid, battleground or arena.
-- Off unless turned on; unusable saved data counts as off.
function Store:GreetInInstances()
    local state = type(self.database) == "table" and self.database.greet or nil
    return type(state) == "table" and state.inInstances == true
end

-- Turns Guild Greet's prompts inside instances on or off. An unusable
-- existing value is left alone.
function Store:SetGreetInInstances(enabled)
    if type(enabled) ~= "boolean" then
        return false
    end
    local state = self:GetGreetState()
    if state == nil or (state.inInstances ~= nil and type(state.inInstances) ~= "boolean") then
        return false
    end
    state.inInstances = enabled
    return true
end

-- Whether greetings snooze while the user is in a party or raid group. Off
-- unless turned on; unusable saved data counts as off.
function Store:GreetSnoozeInParty()
    local state = type(self.database) == "table" and self.database.greet or nil
    return type(state) == "table" and state.snoozeInParty == true
end

-- Turns snoozing in a party on or off. An unusable existing value is left
-- alone.
function Store:SetGreetSnoozeInParty(enabled)
    if type(enabled) ~= "boolean" then
        return false
    end
    local state = self:GetGreetState()
    if state == nil or (state.snoozeInParty ~= nil and type(state.snoozeInParty) ~= "boolean") then
        return false
    end
    state.snoozeInParty = enabled
    return true
end

-- Whether starred group friends are still prompted for while greetings are
-- snoozed. Off unless turned on; unusable saved data counts as off.
function Store:GreetFriendsWhileSnoozed()
    local state = type(self.database) == "table" and self.database.greet or nil
    return type(state) == "table" and state.friendsWhileSnoozed == true
end

-- Turns greeting friends while snoozed on or off. An unusable existing value
-- is left alone.
function Store:SetGreetFriendsWhileSnoozed(enabled)
    if type(enabled) ~= "boolean" then
        return false
    end
    local state = self:GetGreetState()
    if state == nil or (state.friendsWhileSnoozed ~= nil and type(state.friendsWhileSnoozed) ~= "boolean") then
        return false
    end
    state.friendsWhileSnoozed = enabled
    return true
end

-- When the Greetings card's Snooze ends (server time in seconds), or nil
-- when it was never pressed or the saved value is unusable. It's kept after
-- it passes, and simply no longer snoozes.
function Store:GreetSnoozedUntil()
    local state = type(self.database) == "table" and self.database.greet or nil
    local snoozedUntil = type(state) == "table" and state.snoozedUntil or nil
    if type(snoozedUntil) ~= "number" or snoozedUntil ~= snoozedUntil then
        return nil
    end
    return snoozedUntil
end

-- Snoozes greetings until `snoozedUntil` (server time in seconds), or wakes
-- them with nil. An unusable existing value is replaced.
function Store:SetGreetSnoozedUntil(snoozedUntil)
    if snoozedUntil ~= nil and (type(snoozedUntil) ~= "number" or snoozedUntil ~= snoozedUntil) then
        return false
    end
    local state = self:GetGreetState()
    if state == nil then
        return false
    end
    state.snoozedUntil = snoozedUntil
    return true
end

-- Whether greet prompts mark the user's group friends (GroupFriends) and
-- give them Guild Greet's perks. On unless turned off; unusable saved data
-- counts as on.
function Store:GreetHighlightFriends()
    local state = type(self.database) == "table" and self.database.greet or nil
    return type(state) ~= "table" or state.highlightFriends ~= false
end

-- Turns group friend highlighting on or off. An unusable existing value is
-- left alone.
function Store:SetGreetHighlightFriends(enabled)
    if type(enabled) ~= "boolean" then
        return false
    end
    local state = self:GetGreetState()
    if state == nil or (state.highlightFriends ~= nil and type(state.highlightFriends) ~= "boolean") then
        return false
    end
    state.highlightFriends = enabled
    return true
end

-- Who Guild Greet prompts for (GREET_FOR): everyone, players the user has
-- grouped with (any GroupFriends tier, Friends included), or only their
-- Friends and Top 5. Everyone unless set. Saved data from before the choice
-- had a check box, `onlyGrouped`, read as grouped when it was on; anything
-- unusable reads as everyone.
function Store:GreetFor()
    local state = type(self.database) == "table" and self.database.greet or nil
    if type(state) ~= "table" then
        return FellowshipStore.GREET_FOR.everyone
    end
    if FellowshipStore.GREET_FOR[state.greetFor] ~= nil then
        return state.greetFor
    end
    if state.greetFor == nil and state.onlyGrouped == true then
        return FellowshipStore.GREET_FOR.grouped
    end
    return FellowshipStore.GREET_FOR.everyone
end

-- Sets who Guild Greet prompts for (a GREET_FOR value). An unusable
-- existing value is left alone.
function Store:SetGreetFor(choice)
    if FellowshipStore.GREET_FOR[choice] == nil then
        return false
    end
    local state = self:GetGreetState()
    if state == nil or (state.greetFor ~= nil and FellowshipStore.GREET_FOR[state.greetFor] == nil) then
        return false
    end
    state.greetFor = choice
    return true
end

-- The old check box, over GreetFor: whether prompts are only for players
-- the user has grouped with.
function Store:GreetOnlyGrouped()
    return self:GreetFor() == FellowshipStore.GREET_FOR.grouped
end

function Store:SetGreetOnlyGrouped(enabled)
    if type(enabled) ~= "boolean" then
        return false
    end
    return self:SetGreetFor(enabled and FellowshipStore.GREET_FOR.grouped or FellowshipStore.GREET_FOR.everyone)
end

local function isGreetCap(value)
    return type(value) == "number" and value == math.floor(value)
        and value >= FellowshipStore.GREET_CAP_MIN and value <= FellowshipStore.GREET_CAP_MAX
end

-- The greeting cap, shared by every character. The default when none is
-- saved or the saved one is unusable.
function Store:GreetCap()
    local state = type(self.database) == "table" and self.database.greet or nil
    local cap = type(state) == "table" and state.cap or nil
    if not isGreetCap(cap) then
        return FellowshipStore.GREET_CAP_DEFAULT
    end
    return cap
end

-- Sets the greeting cap (a whole number from 1 to 10). An unusable existing
-- value is left alone.
function Store:SetGreetCap(cap)
    if not isGreetCap(cap) then
        return false
    end
    local state = self:GetGreetState()
    if state == nil or (state.cap ~= nil and not isGreetCap(state.cap)) then
        return false
    end
    state.cap = cap
    return true
end

-- How much the user has greeted lately (GreetWeight's { weight, at }),
-- shared by every character on the account, or nil when none or unusable.
function Store:GreetWeight()
    local state = type(self.database) == "table" and self.database.greet or nil
    local saved = type(state) == "table" and state.weight or nil
    if not addon.GreetWeight.IsRecord(saved) then
        return nil
    end
    return saved
end

-- Saves the greet weight record. An unusable existing value is left alone.
function Store:SetGreetWeight(record)
    if not addon.GreetWeight.IsRecord(record) then
        return false
    end
    local state = self:GetGreetState()
    if state == nil or (state.weight ~= nil and not addon.GreetWeight.IsRecord(state.weight)) then
        return false
    end
    state.weight = { weight = record.weight, at = record.at }
    return true
end

-- When the user last pressed Greet on a prompt that starts Slow mode's
-- cooldown (server time), shared by every character on the account, or nil
-- when never or unusable.
function Store:GreetSlowPressedAt()
    local state = type(self.database) == "table" and self.database.greet or nil
    local saved = type(state) == "table" and state.slowPressedAt or nil
    if type(saved) ~= "number" then
        return nil
    end
    return saved
end

-- Saves when Greet was pressed for Slow mode. An unusable existing value is
-- left alone.
function Store:SetGreetSlowPressedAt(at)
    if type(at) ~= "number" then
        return false
    end
    local state = self:GetGreetState()
    if state == nil or (state.slowPressedAt ~= nil and type(state.slowPressedAt) ~= "number") then
        return false
    end
    state.slowPressedAt = at
    return true
end

-- Whether Guild Greet prompts for `category` (a GreetPolicy category). On
-- unless turned off; an unusable saved value counts as on.
function Store:GreetCategoryEnabled(category)
    local state = type(self.database) == "table" and self.database.greet or nil
    local categories = type(state) == "table" and state.categories or nil
    return type(categories) ~= "table" or categories[category] ~= false
end

-- Turns one category's prompts on or off. An unusable existing value is
-- left alone.
function Store:SetGreetCategoryEnabled(category, enabled)
    if not isText(category) or type(enabled) ~= "boolean" then
        return false
    end
    local state = self:GetGreetState()
    if state == nil then
        return false
    end
    if state.categories == nil then
        state.categories = {}
    end
    local categories = state.categories
    if type(categories) ~= "table" or (categories[category] ~= nil and type(categories[category]) ~= "boolean") then
        return false
    end
    categories[category] = enabled
    return true
end

-- Guild Greet's whole-number settings: the saved field, default and range.
FellowshipStore.GREET_NUMBERS = {
    -- Minutes someone must be gone before coming back is a welcome back.
    welcomeBackMinutes = { default = 60, min = 1, max = 120 },
    -- How many welcomes a player who just joined the guild must have had
    -- before the user's prompt for them closes (the greeting cap covers
    -- every other prompt).
    welcomeCap = { default = 3, min = 1, max = 10 },
}

local function isInRange(value, range)
    return type(value) == "number" and value == math.floor(value) and value >= range.min and value <= range.max
end

-- A Guild Greet number setting (a GREET_NUMBERS name). The default when none
-- is saved or the saved one is unusable.
function Store:GreetNumber(name)
    local range = FellowshipStore.GREET_NUMBERS[name]
    if range == nil then
        return nil
    end
    local state = type(self.database) == "table" and self.database.greet or nil
    local value = type(state) == "table" and state[name] or nil
    if not isInRange(value, range) then
        return range.default
    end
    return value
end

-- Sets a Guild Greet number setting to a whole number within its range. An
-- unusable existing value is left alone.
function Store:SetGreetNumber(name, value)
    local range = FellowshipStore.GREET_NUMBERS[name]
    if range == nil or not isInRange(value, range) then
        return false
    end
    local state = self:GetGreetState()
    if state == nil or (state[name] ~= nil and not isInRange(state[name], range)) then
        return false
    end
    state[name] = value
    return true
end

-- Whether Guild Greet is on for the character `key`. Each character is on
-- unless turned off; the set of characters it's off on is account-wide, and
-- an unusable one counts as empty.
function Store:GreetOnCharacter(key)
    local state = type(self.database) == "table" and self.database.greet or nil
    local off = type(state) == "table" and state.offCharacters or nil
    return type(off) ~= "table" or off[key] ~= true
end

-- Turns Guild Greet on or off for the character `key`. An unusable existing
-- set is left alone.
function Store:SetGreetOnCharacter(key, enabled)
    if not isText(key) or type(enabled) ~= "boolean" then
        return false
    end
    local state = self:GetGreetState()
    if state == nil then
        return false
    end
    if state.offCharacters == nil then
        state.offCharacters = {}
    end
    if type(state.offCharacters) ~= "table" then
        return false
    end
    state.offCharacters[key] = (not enabled) or nil
    return true
end

-- The points a saved greet prompt position may be measured from.
local ANCHOR_POINTS = {
    TOPLEFT = true, TOP = true, TOPRIGHT = true, LEFT = true, CENTER = true,
    RIGHT = true, BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true,
}

-- A usable screen offset: a real number, not NaN or far off any screen.
local function isOffset(value)
    return type(value) == "number" and value == value and math.abs(value) < 100000
end

local function isAnchor(anchor)
    return type(anchor) == "table" and ANCHOR_POINTS[anchor.point] == true
        and isOffset(anchor.x) and isOffset(anchor.y)
end

-- Where greet prompts stack from ({ point, x, y }, measured from that point
-- of the screen), shared by every character. Nil when none is saved or the
-- saved one is unusable, so the prompts use their default place.
function Store:GreetAnchor()
    local state = type(self.database) == "table" and self.database.greet or nil
    local anchor = type(state) == "table" and state.anchor or nil
    if not isAnchor(anchor) then
        return nil
    end
    return { point = anchor.point, x = anchor.x, y = anchor.y }
end

-- Saves where greet prompts stack from. Unlike other settings, an unusable
-- saved position is replaced: the user just placed the prompts, and leaving
-- it would keep them at the default forever.
function Store:SetGreetAnchor(anchor)
    if not isAnchor(anchor) then
        return false
    end
    local state = self:GetGreetState()
    if state == nil then
        return false
    end
    state.anchor = { point = anchor.point, x = anchor.x, y = anchor.y }
    return true
end

-- Guild Recruit's saved state, shared by every character on the account and
-- created on first use: the user's own ad, and the characters that turned
-- advertise prompts on. Nil when an unusable value is stored there; it is
-- then left alone.
function Store:GetRecruitState()
    if type(self.database) ~= "table" then
        return nil
    end
    if self.database.recruit == nil then
        self.database.recruit = {}
    end
    if type(self.database.recruit) ~= "table" then
        return nil
    end
    return self.database.recruit
end

-- Where the Guild Recruit window sits ({ point, x, y }, measured from that
-- point of the screen), shared by every character. Nil when none is saved
-- or the saved one is unusable, so the window uses its default place.
function Store:RecruitAnchor()
    local state = type(self.database) == "table" and self.database.recruit or nil
    local anchor = type(state) == "table" and state.anchor or nil
    if not isAnchor(anchor) then
        return nil
    end
    return { point = anchor.point, x = anchor.x, y = anchor.y }
end

-- Saves where the Guild Recruit window sits. As with greet prompts, an
-- unusable saved position is replaced: the user just placed the window.
function Store:SetRecruitAnchor(anchor)
    if not isAnchor(anchor) then
        return false
    end
    local state = self:GetRecruitState()
    if state == nil then
        return false
    end
    state.anchor = { point = anchor.point, x = anchor.x, y = anchor.y }
    return true
end

-- Guildmates on the map, on every character: "share" (send the player's
-- location to the guild) and "show" (draw guildmates on the maps and
-- minimap). Both on unless turned off; an unusable stored value counts as
-- on.
local GUILD_MAP_SETTINGS = { share = true, show = true }

function Store:GuildMapEnabled(setting)
    local state = type(self.database) == "table" and self.database.guildMap or nil
    return type(state) ~= "table" or state[setting] ~= false
end

-- Turns a guild map setting on or off. Refuses an unknown setting, and
-- when an unusable value is stored for the guild map.
function Store:SetGuildMapEnabled(setting, enabled)
    if type(self.database) ~= "table" or not GUILD_MAP_SETTINGS[setting] or type(enabled) ~= "boolean" then
        return false
    end
    if self.database.guildMap == nil then
        self.database.guildMap = {}
    end
    if type(self.database.guildMap) ~= "table" then
        return false
    end
    -- Only "off" is stored; on is the default.
    if enabled then
        self.database.guildMap[setting] = nil
    else
        self.database.guildMap[setting] = false
    end
    return true
end

-- Whether Do Not Disturb is on, on every character. Saved under the old
-- Group Finder's key, so earlier choices are kept.
function Store:GroupFinderDnd()
    local state = type(self.database) == "table" and self.database.groupFinder or nil
    return type(state) == "table" and state.dnd == true
end

-- Turns Do Not Disturb on or off. Refuses when an unusable value is stored
-- under that key.
function Store:SetGroupFinderDnd(enabled)
    if type(self.database) ~= "table" then
        return false
    end
    if self.database.groupFinder == nil then
        self.database.groupFinder = {}
    end
    if type(self.database.groupFinder) ~= "table" then
        return false
    end
    self.database.groupFinder.dnd = enabled == true or nil
    return true
end

-- The user's own ad, exactly as written. Empty when none is saved or the
-- saved one is unusable.
function Store:RecruitAd()
    local state = type(self.database) == "table" and self.database.recruit or nil
    local ad = type(state) == "table" and state.ad or nil
    if type(ad) ~= "string" or string.len(ad) > FellowshipStore.RECRUIT_AD_MAX then
        return ""
    end
    return ad
end

-- Saves the user's own ad. Refuses text longer than one chat message.
function Store:SetRecruitAd(text)
    if type(text) ~= "string" or string.len(text) > FellowshipStore.RECRUIT_AD_MAX then
        return false
    end
    local state = self:GetRecruitState()
    if state == nil then
        return false
    end
    state.ad = text
    return true
end

-- Guild Mail's saved draft, shared by every character on the account:
--   { subject, body, ranks, mode, skipDiscord, activeOnly, unticked }
-- `ranks` is the list of ticked rank indexes, `mode` the Send to choice's
-- id, `unticked` the character keys left out of the recipient list. Each field is nil when missing or unusable. Nil when nothing usable
-- is saved.
function Store:GuildMailDraft()
    local saved = type(self.database) == "table" and self.database.guildMail or nil
    if type(saved) ~= "table" then
        return nil
    end
    local ranks = {}
    if type(saved.ranks) == "table" then
        local index
        for index = 1, #saved.ranks do
            local rank = saved.ranks[index]
            if type(rank) == "number" and rank == math.floor(rank) then
                table.insert(ranks, rank)
            end
        end
    end
    local function text(value)
        return type(value) == "string" and value or nil
    end
    local function flag(value)
        if type(value) == "boolean" then
            return value
        end
        return nil
    end
    local unticked = {}
    if type(saved.unticked) == "table" then
        local index
        for index = 1, #saved.unticked do
            if type(saved.unticked[index]) == "string" and saved.unticked[index] ~= "" then
                table.insert(unticked, saved.unticked[index])
            end
        end
    end
    return {
        subject = text(saved.subject),
        body = text(saved.body),
        ranks = ranks,
        mode = text(saved.mode),
        skipDiscord = flag(saved.skipDiscord),
        activeOnly = flag(saved.activeOnly),
        unticked = unticked,
    }
end

-- Saves Guild Mail's draft (as GuildMailDraft returns it). An unusable
-- existing value is left alone.
function Store:SetGuildMailDraft(draft)
    if type(self.database) ~= "table" or type(draft) ~= "table" then
        return false
    end
    if self.database.guildMail ~= nil and type(self.database.guildMail) ~= "table" then
        return false
    end
    local ranks = {}
    local index
    for index = 1, #(draft.ranks or {}) do
        if type(draft.ranks[index]) == "number" then
            table.insert(ranks, draft.ranks[index])
        end
    end
    local unticked = {}
    for index = 1, #(type(draft.unticked) == "table" and draft.unticked or {}) do
        if type(draft.unticked[index]) == "string" then
            table.insert(unticked, draft.unticked[index])
        end
    end
    self.database.guildMail = {
        subject = type(draft.subject) == "string" and draft.subject or "",
        body = type(draft.body) == "string" and draft.body or "",
        ranks = ranks,
        mode = type(draft.mode) == "string" and draft.mode or nil,
        skipDiscord = draft.skipDiscord == true,
        activeOnly = draft.activeOnly == true,
        unticked = unticked,
    }
    return true
end

-- Guild Mail's outbox: the list of sends, oldest first, shared by every
-- character on the account, created on first use. Guild Mail keeps each
-- entry up to date in place (see GuildMail). Nil when an unusable value is
-- stored there; it is then left alone.
function Store:GuildMailOutbox()
    if type(self.database) ~= "table" then
        return nil
    end
    if self.database.guildMailOutbox == nil then
        self.database.guildMailOutbox = {}
    end
    if type(self.database.guildMailOutbox) ~= "table" then
        return nil
    end
    return self.database.guildMailOutbox
end

-- The user's own ad record (see RecruitStats), shared by every character
-- on the account and created on first use. Nil when an unusable value is
-- stored there; it is then left alone.
function Store:RecruitOwnStats()
    local state = self:GetRecruitState()
    if state == nil then
        return nil
    end
    if state.stats == nil then
        state.stats = { n = 0, t = {} }
    end
    if type(state.stats) ~= "table" then
        return nil
    end
    return state.stats
end

-- The user's own timers: how long a zone's General ("general") or Trade
-- ("trade") must go without an ad before the user is asked to post there.
-- The guild's gap is a floor under them (see GuildRecruit).
FellowshipStore.RECRUIT_MY_GAPS = {
    general = { field = "myGeneralGapMinutes", default = 60 },
    trade = { field = "myTradeGapMinutes", default = 60 },
}
FellowshipStore.RECRUIT_MY_GAP_MIN = 5
FellowshipStore.RECRUIT_MY_GAP_MAX = 4 * 60

local function isMyGap(value)
    return type(value) == "number" and value == math.floor(value)
        and value >= FellowshipStore.RECRUIT_MY_GAP_MIN and value <= FellowshipStore.RECRUIT_MY_GAP_MAX
end

-- The user's own timer for `channel` ("general" or "trade"), in minutes,
-- shared by every character on the account. The default when none is saved
-- or the saved one is unusable.
function Store:RecruitMyGap(channel)
    local gap = FellowshipStore.RECRUIT_MY_GAPS[channel]
    if gap == nil then
        return nil
    end
    local state = type(self.database) == "table" and self.database.recruit or nil
    local value = type(state) == "table" and state[gap.field] or nil
    if not isMyGap(value) then
        return gap.default
    end
    return value
end

-- Sets the user's own timer for `channel`, in whole minutes from 5 to 240.
function Store:SetRecruitMyGap(channel, minutes)
    local gap = FellowshipStore.RECRUIT_MY_GAPS[channel]
    if gap == nil or not isMyGap(minutes) then
        return false
    end
    local state = self:GetRecruitState()
    if state == nil then
        return false
    end
    state[gap.field] = minutes
    return true
end

-- Whether the user posts the officers' guild ad too. On unless turned off;
-- an unusable saved value counts as on.
function Store:RecruitUseOfficerAd()
    local state = type(self.database) == "table" and self.database.recruit or nil
    return type(state) ~= "table" or state.useOfficerAd ~= false
end

-- Turns posting the officers' guild ad on or off, for every character on
-- the account.
function Store:SetRecruitUseOfficerAd(enabled)
    if type(enabled) ~= "boolean" then
        return false
    end
    local state = self:GetRecruitState()
    if state == nil then
        return false
    end
    state.useOfficerAd = enabled
    return true
end

-- Whether the user posts their own ad. On unless turned off; an unusable
-- saved value counts as on.
function Store:RecruitUseOwnAd()
    local state = type(self.database) == "table" and self.database.recruit or nil
    return type(state) ~= "table" or state.useOwnAd ~= false
end

-- Turns posting the user's own ad on or off, for every character on the
-- account.
function Store:SetRecruitUseOwnAd(enabled)
    if type(enabled) ~= "boolean" then
        return false
    end
    local state = self:GetRecruitState()
    if state == nil then
        return false
    end
    state.useOwnAd = enabled
    return true
end

-- The zones the user turned off with Off here, shared by every character on
-- the account: zone key -> { name, at } (when it was turned off). Unusable
-- entries are left out.
function Store:RecruitOffZones()
    local state = type(self.database) == "table" and self.database.recruit or nil
    local saved = type(state) == "table" and state.offZones or nil
    local zones = {}
    if type(saved) ~= "table" then
        return zones
    end
    local key, entry
    for key, entry in pairs(saved) do
        if isText(key) and type(entry) == "table" and isText(entry.n) and isWholeNumber(entry.a) then
            zones[key] = { name = entry.n, at = entry.a }
        end
    end
    return zones
end

-- Turns prompts in the zone `key` (named `name`) off from `at`, until
-- turned back on.
function Store:SetRecruitOffZone(key, name, at)
    if not isText(key) or not isText(name) or not isWholeNumber(at) then
        return false
    end
    local state = self:GetRecruitState()
    if state == nil then
        return false
    end
    if type(state.offZones) ~= "table" then
        state.offZones = {}
    end
    state.offZones[key] = { n = name, a = at }
    return true
end

-- Turns prompts in the zone `key` back on.
function Store:ClearRecruitOffZone(key)
    local state = type(self.database) == "table" and self.database.recruit or nil
    if type(state) ~= "table" or type(state.offZones) ~= "table" then
        return false
    end
    state.offZones[key] = nil
    return true
end

-- The character `key`'s answer to "Help with guild recruitment?": true
-- (Yes), false (No), or nil while undecided. An unusable saved set, or an
-- unusable answer in it, counts as undecided.
function Store:RecruitOptIn(key)
    local state = type(self.database) == "table" and self.database.recruit or nil
    local optIn = type(state) == "table" and state.optIn or nil
    if type(optIn) ~= "table" then
        return nil
    end
    local answer = optIn[key]
    if type(answer) ~= "boolean" then
        return nil
    end
    return answer
end

-- True only when the character `key` answered Yes; only that allows
-- advertise prompts.
function Store:RecruitOptedIn(key)
    return self:RecruitOptIn(key) == true
end

-- Saves the character `key`'s answer: true or false, or nil to make it
-- undecided again. Each character's answer is its own. An unusable
-- existing set is left alone.
function Store:SetRecruitOptIn(key, answer)
    if not isText(key) or (answer ~= nil and type(answer) ~= "boolean") then
        return false
    end
    local state = self:GetRecruitState()
    if state == nil then
        return false
    end
    if state.optIn == nil then
        if answer == nil then
            return true
        end
        state.optIn = {}
    end
    if type(state.optIn) ~= "table" then
        return false
    end
    state.optIn[key] = answer
    return true
end

function Partition:GetCharacter(key)
    return self.data.characters[key]
end

function Partition:GetPlayer(id)
    return self.data.players[id]
end

-- Calls `callback(key, character)` for every stored character.
function Partition:EachCharacter(callback)
    local key, character
    for key, character in pairs(self.data.characters) do
        callback(key, character)
    end
end

-- Records a character seen in the roster. A character with no known
-- relationships becomes the main of its own single-character player. Only
-- lasting facts (name, class, level, rank, and the guild it's in) are
-- stored; everything else in `facts` is ignored.
function Partition:RecordCharacter(key, facts)
    if not isText(key) or type(facts) ~= "table" then
        return nil
    end

    local character = self.data.characters[key]
    if character == nil then
        local id = self.data.nextPlayerId
        self.data.nextPlayerId = id + 1
        self.data.players[id] = { main = key }
        character = { player = id, source = FellowshipStore.SOURCE_ROSTER }
        self.data.characters[key] = character
        self.members = nil
        self:ScanInputsChanged()
    end

    -- The name exactly as the roster spells it (capitalization, realm
    -- suffix), so it can still be shown once the character isn't in the
    -- live roster.
    if isText(facts.name) then
        character.name = facts.name
    end
    if isText(facts.classToken) then
        character.class = facts.classToken
    end
    if isWholeNumber(facts.level) then
        character.level = facts.level
    end
    if isWholeNumber(facts.rankIndex) then
        character.rank = facts.rankIndex
    end
    -- Where it was seen: the guild the facts name, else the one this
    -- partition is used for. Kept only when that isn't the partition's own
    -- guild, so a single guild's characters carry nothing new.
    local guild = isText(facts.guild) and facts.guild or self.guild
    if isText(guild) then
        character.guild = guild ~= self.owner and guild or nil
    end
    return character
end

-- The guild character `key` was last seen in, or nil for an unknown
-- character.
function Partition:GuildOf(key)
    local character = self.data.characters[key]
    if character == nil then
        return nil
    end
    return character.guild or self.owner
end

-- Stores the fingerprint of a character's current public note (never the
-- note text itself).
function Partition:SetNoteFingerprint(key, fingerprint)
    local character = self.data.characters[key]
    if character == nil or not isText(fingerprint) then
        return false
    end
    character.note = fingerprint
    return true
end

-- Marks a character's note as unread, so the next scan, even a quick one,
-- reads it again against the current data.
function Partition:ForgetNoteFingerprint(key)
    local character = self.data.characters[key]
    if character ~= nil then
        character.note = nil
        self:ScanInputsChanged()
    end
end

-- A roster scan's plan depends on the roster and on which characters are
-- stored, departed, and have their notes read. ScanEpoch changes whenever
-- one of those stored things does (in memory only), so a scan can tell
-- that a roster it already reconciled still is.
function Partition:ScanInputsChanged()
    self.scanEpoch = (self.scanEpoch or 0) + 1
end

function Partition:ScanEpoch()
    return self.scanEpoch or 0
end

-- Leaves an out-of-date note alone while the note (its fingerprint) and the
-- suggested note both stay as they are now.
function Partition:IgnoreNote(key, fingerprint, suggested)
    local character = self.data.characters[key]
    if character == nil or not isText(fingerprint) or type(suggested) ~= "string" then
        return false
    end
    character.noteIgnored = { note = fingerprint, suggested = suggested }
    return true
end

-- The note fingerprint and suggested note an officer ignored for `key`, or
-- nil.
function Partition:GetIgnoredNote(key)
    local character = self.data.characters[key]
    local ignored = character and character.noteIgnored
    if ignored == nil then
        return nil
    end
    return ignored.note, ignored.suggested
end

-- After `key` has moved out of `oldPlayer`: removes the old player if it is
-- now empty, or hands its main role to the highest-level character left
-- (ties by name). Acting-main rules (in-guild first) are applied on top by
-- ReconcileEngine.EnsureActingMains.
function Partition:LeftPlayer(oldPlayer, key)
    local remaining = self:CharactersOf(oldPlayer)
    if remaining[1] == nil then
        local alias = self.data.players[oldPlayer].alias
        self.data.players[oldPlayer] = nil
        self:AliasesChanged(alias, nil)
    elseif self.data.players[oldPlayer].main == key then
        local best = remaining[1]
        local index
        for index = 2, #remaining do
            local candidate = self.data.characters[remaining[index]]
            if (candidate.level or 0) > (self.data.characters[best].level or 0) then
                best = remaining[index]
            end
        end
        self.data.players[oldPlayer].main = best
    end
end

-- Moves `altKey` into the player of `mainKey`. The alt's old player is
-- removed when the alt was its only character.
function Partition:JoinPlayerOf(altKey, mainKey, source)
    local alt = self.data.characters[altKey]
    local main = self.data.characters[mainKey]
    if alt == nil or main == nil or altKey == mainKey then
        return false
    end
    local oldPlayer = alt.player
    if oldPlayer == main.player then
        return true
    end

    alt.player = main.player
    alt.source = source
    self.members = nil
    self:LeftPlayer(oldPlayer, altKey)
    return true
end

-- Moves a character into a new player of its own, as its main. Returns the
-- new player id.
function Partition:MoveToNewPlayer(key, source)
    local character = self.data.characters[key]
    if character == nil then
        return nil
    end
    local oldPlayer = character.player
    local id = self.data.nextPlayerId
    self.data.nextPlayerId = id + 1
    self.data.players[id] = { main = key }
    character.player = id
    character.source = source
    self.members = nil
    self:LeftPlayer(oldPlayer, key)
    return id
end

-- Marks (or clears) a character whose note names a main that matches
-- nobody, or several players: a change to the guild's aliases, or a new
-- member, may settle it.
function Partition:SetAwaitsAlias(key, awaits)
    local character = self.data.characters[key]
    if character ~= nil then
        character.awaitsAlias = awaits or nil
    end
end

-- After the partition's set of aliases changed from `old` to `new` (either
-- may be nil): notes waiting on an alias (see SetAwaitsAlias) are marked
-- unread, so the next scan reads them against the new aliases.
function Partition:AliasesChanged(old, new)
    if isText(old) and isText(new) and string.lower(old) == string.lower(new) then
        return
    end
    if not isText(old) and not isText(new) then
        return
    end
    local key, character
    for key, character in pairs(self.data.characters) do
        if character.awaitsAlias then
            self:ForgetNoteFingerprint(key)
        end
    end
end

function Partition:ClearAlias(playerId, source)
    local player = self.data.players[playerId]
    if player == nil then
        return false
    end
    local old = player.alias
    player.alias = nil
    player.aliasSource = source
    self:AliasesChanged(old, nil)
    return true
end

function Partition:SetAlias(playerId, alias, source)
    local player = self.data.players[playerId]
    if player == nil or not isText(alias) then
        return false
    end
    local old = player.alias
    player.alias = alias
    player.aliasSource = source
    self:AliasesChanged(old, alias)
    return true
end

-- Ids of the players whose alias is `alias`, ignoring case, in id order.
function Partition:PlayersWithAlias(alias)
    local ids = {}
    if not isText(alias) then
        return ids
    end
    local folded = string.lower(alias)
    local id, player
    for id, player in pairs(self.data.players) do
        if isText(player.alias) and string.lower(player.alias) == folded then
            table.insert(ids, id)
        end
    end
    table.sort(ids)
    return ids
end

-- Keys of every character of a player, main first, then alphabetical. The
-- reverse index is rebuilt in memory when needed and never persisted.
function Partition:CharactersOf(playerId)
    if self.members == nil then
        self.members = {}
        local key, character
        for key, character in pairs(self.data.characters) do
            self.members[character.player] = self.members[character.player] or {}
            table.insert(self.members[character.player], key)
        end
    end
    local keys = {}
    local main = self.data.players[playerId] and self.data.players[playerId].main
    local index
    local list = self.members[playerId] or {}
    for index = 1, #list do
        table.insert(keys, list[index])
    end
    table.sort(keys, function(first, second)
        if (first == main) ~= (second == main) then
            return first == main
        end
        return first < second
    end)
    return keys
end

-- Calls `callback(id, player)` for every stored player.
function Partition:EachPlayer(callback)
    local id, player
    for id, player in pairs(self.data.players) do
        callback(id, player)
    end
end

local function isHistoryEntry(entry)
    if type(entry) ~= "table" or not isWholeNumber(entry.at) or type(entry.characters) ~= "table"
        or (entry.dungeon ~= nil and not isText(entry.dungeon)) or (entry.name ~= nil and not isText(entry.name))
    then
        return false
    end
    local index
    for index = 1, #entry.characters do
        if not isText(entry.characters[index]) then
            return false
        end
    end
    return true
end

-- Own characters on this install (schema 4): every character this game
-- install has logged in on in this guild, with when it last did, and the
-- ones the player dismissed as suggestions. Local only, never synced.

-- Records that character `key` logged in at `at`.
function Partition:RecordOwnCharacter(key, at)
    if not isText(key) or not isWholeNumber(at) then
        return false
    end
    self.data.ownCharacters = self.data.ownCharacters or {}
    self.data.ownCharacters[key] = at
    return true
end

-- The keys of the characters this install has logged in on, sorted.
-- Unreadable entries are skipped.
function Partition:OwnCharacters()
    local keys = {}
    local key, at
    for key, at in pairs(self.data.ownCharacters or {}) do
        if isText(key) and isWholeNumber(at) then
            table.insert(keys, key)
        end
    end
    table.sort(keys)
    return keys
end

-- Whether this install has logged in on character `key`.
function Partition:IsOwnCharacter(key)
    local at = isText(key) and (self.data.ownCharacters or {})[key] or nil
    return isWholeNumber(at)
end

-- Stops offering character `key` as one of the player's own, for good.
function Partition:DismissOwnCharacter(key)
    if not isText(key) then
        return false
    end
    self.data.dismissedOwn = self.data.dismissedOwn or {}
    self.data.dismissedOwn[key] = true
    return true
end

function Partition:IsOwnCharacterDismissed(key)
    return self.data.dismissedOwn ~= nil and self.data.dismissedOwn[key] == true
end

-- The parties this player was in with guildmates (GroupHistory), oldest
-- first: local only, never synced. Unreadable entries are skipped.
function Partition:GetGroupHistory()
    local stored = self.data.groupHistory or {}
    local entries = {}
    local index
    for index = 1, #stored do
        if isHistoryEntry(stored[index]) then
            table.insert(entries, stored[index])
        end
    end
    return entries
end

-- Adds a group history entry. History is never pruned or capped.
function Partition:AddGroupHistory(entry)
    if not isHistoryEntry(entry) then
        return false
    end
    if self.data.groupHistory == nil then
        self.data.groupHistory = {}
    end
    table.insert(self.data.groupHistory, entry)
    return true
end

-- The longest name the player can give a party.
FellowshipStore.PARTY_NAME_MAX = 60

-- The player names group history entry `entry` (one GetGroupHistory gave)
-- `name`, shown in place of its dungeon or "Party". Blank clears the name.
-- Its time and characters never change. Returns true when it was renamed.
function Partition:RenameGroupHistory(entry, name)
    if type(name) ~= "string" or string.len(name) > FellowshipStore.PARTY_NAME_MAX then
        return false
    end
    local stored = self.data.groupHistory or {}
    local index
    for index = 1, #stored do
        if stored[index] == entry then
            name = string.match(name, "^%s*(.-)%s*$")
            entry.name = name ~= "" and name or nil
            return true
        end
    end
    return false
end

-- The player deletes group history entry `entry` (one GetGroupHistory
-- gave). Returns true when it was there to delete.
function Partition:RemoveGroupHistory(entry)
    local stored = self.data.groupHistory or {}
    local index
    for index = 1, #stored do
        if stored[index] == entry then
            table.remove(stored, index)
            return true
        end
    end
    return false
end

-- Cheap marks of the group history's state, without reading it all: how
-- many entries are stored, the last readable one, and how many characters
-- it holds. Entries are added or deleted (changing the count), and only
-- the last readable one (the one GetGroupHistory ends with) gains
-- characters, so any change to who was grouped with changes one of these
-- (a rename changes none of it). Only an unreadable tail is stepped
-- over to find it.
function Partition:GroupHistoryMark()
    local stored = self.data.groupHistory
    if type(stored) ~= "table" then
        return 0, nil, 0
    end
    local index = #stored
    while index > 0 and not isHistoryEntry(stored[index]) do
        index = index - 1
    end
    local last = stored[index]
    return #stored, last, last and #last.characters or 0
end

-- The Friend slots ----------------------------------------------------------

-- The player a pinned character key belongs to: its player's id, or the key
-- itself when the character is no longer stored.
function Partition:friendOwner(key)
    local character = self.data.characters[key]
    if type(character) == "table" and character.player ~= nil then
        return character.player
    end
    return key
end

-- Whether pinned Friend `key` is out of sight: last seen in a guild that
-- was linked and no longer is. It's kept, and shows again if they link
-- again.
function Partition:friendAway(key)
    local character = self.data.characters[key]
    local guild = type(character) == "table" and character.guild or nil
    return self.linked ~= nil and guild ~= nil and not self.linked[guild]
end

-- The character keys pinned in the Friend slots, in the order they were
-- pinned: local only, never synced or pruned. Each is read as its player
-- (two keys of one player are one Friend). Unusable saved data reads as
-- none, and Friends from guilds no longer linked are left out (friendAway).
function Partition:GetFriends()
    local stored = self.data.friends
    local keys = {}
    if type(stored) ~= "table" then
        return keys
    end
    -- At most FRIEND_SLOTS players: Friends from a guild that links again
    -- may pass that, and the rest wait for a free slot.
    local players, count = {}, 0
    local index
    for index = 1, #stored do
        local key = stored[index]
        if isText(key) and not self:friendAway(key) then
            local owner = self:friendOwner(key)
            if players[owner] or count < FellowshipStore.FRIEND_SLOTS then
                if not players[owner] then
                    players[owner] = true
                    count = count + 1
                end
                table.insert(keys, key)
            end
        end
    end
    return keys
end

-- The players pinned as Friends: a set of owners (see friendOwner), and
-- how many.
function Partition:friendPlayers()
    local keys = self:GetFriends()
    local players, count = {}, 0
    local index
    for index = 1, #keys do
        local owner = self:friendOwner(keys[index])
        if not players[owner] then
            players[owner] = true
            count = count + 1
        end
    end
    return players, count
end

-- Pins character `key`'s player as a Friend. False and why when all the
-- slots are taken or the player is already pinned. Slots are counted by
-- the keys pinned, so however players are joined or split later, there are
-- never more Friends than slots. Before counting, a second key of a player
-- already pinned (left by a merge) is dropped: it's the same Friend, so no
-- one is lost, and its slot is free again.
function Partition:AddFriend(key)
    if not isText(key) then
        return false, "that character is not known"
    end
    local players = self:friendPlayers()
    if players[self:friendOwner(key)] then
        return false, "they're already a friend"
    end
    local kept, seen = {}, {}
    local pinnedKeys = self:GetFriends()
    local index
    for index = 1, #pinnedKeys do
        local pinned = pinnedKeys[index]
        local owner = self:friendOwner(pinned)
        if not seen[owner] then
            seen[owner] = true
            table.insert(kept, pinned)
        end
    end
    if #kept >= FellowshipStore.FRIEND_SLOTS then
        return false, "all " .. FellowshipStore.FRIEND_SLOTS .. " friend slots are taken"
    end
    table.insert(kept, key)
    -- Friends out of sight keep their place.
    local stored = type(self.data.friends) == "table" and self.data.friends or {}
    local all = {}
    for index = 1, #stored do
        if isText(stored[index]) and self:friendAway(stored[index]) then
            table.insert(all, stored[index])
        end
    end
    for index = 1, #kept do
        table.insert(all, kept[index])
    end
    self.data.friends = all
    return true
end

-- Unpins player `playerId` (an owner, as friendOwner gives): every slot
-- holding one of their characters. False when they weren't pinned.
function Partition:RemoveFriend(playerId)
    local stored = self.data.friends
    if type(stored) ~= "table" then
        return false
    end
    local removed = false
    local index
    for index = #stored, 1, -1 do
        if isText(stored[index]) and self:friendOwner(stored[index]) == playerId then
            table.remove(stored, index)
            removed = true
        end
    end
    return removed
end

-- Puts character `key`'s player in player `playerId`'s slot. False and why
-- when `playerId` isn't pinned or `key`'s player already is.
function Partition:ReplaceFriend(playerId, key)
    if not isText(key) then
        return false, "that character is not known"
    end
    local owner = self:friendOwner(key)
    if owner == playerId then
        return true
    end
    local players = self:friendPlayers()
    if not players[playerId] then
        return false, "they're not a friend"
    end
    if players[owner] then
        return false, "they're already a friend"
    end
    local stored = self.data.friends
    local slot
    local index
    for index = #stored, 1, -1 do
        if isText(stored[index]) and self:friendOwner(stored[index]) == playerId then
            table.remove(stored, index)
            slot = index
        end
    end
    table.insert(stored, slot, key)
    return true
end

-- Where guild `guild`'s own containers are kept (default: the guild the
-- partition is used for): the partition itself for the guild whose own
-- partition it is, else its table in `perGuild` (created on first use).
function Partition:guildData(guild)
    guild = guild or self.guild
    if guild == self.owner then
        return self.data
    end
    if type(self.data.perGuild) ~= "table" then
        self.data.perGuild = {}
    end
    local own = self.data.perGuild[guild]
    if type(own) ~= "table" then
        own = {}
        self.data.perGuild[guild] = own
    end
    return own
end

-- Whether character `key` is in any linked guild (IsInGuild, which a
-- ForGuild view narrows to one guild).
function Partition:IsInFellowship(key)
    return self:IsInGuild(key)
end

-- The partition as one linked guild sees it, for rank management, which
-- works on one guild's ranks at a time: the same partition, except
-- IsInGuild counts only characters in guild `name`. Read only.
function Partition:ForGuild(name)
    local partition = self
    local view = {}
    function view.IsInGuild(_, key)
        return partition:IsInGuild(key) and partition:GuildOf(key) == name
    end
    -- ... while IsInFellowship still counts every linked guild's.
    function view.IsInFellowship(_, key)
        return partition:IsInGuild(key)
    end
    return setmetatable(view, {
        __index = function(_, field)
            local value = partition[field]
            if type(value) ~= "function" then
                return value
            end
            return function(_, ...)
                return value(partition, ...)
            end
        end,
    })
end

-- Placement rules (see PlacementPolicy), this guild's own, created on
-- first use.
function Partition:GetPlacementRules()
    local own = self:guildData()
    if type(own.placementRules) ~= "table" then
        own.placementRules = {}
    end
    return own.placementRules
end

-- Guild Recruit's ad counts heard from other add-on users, by character
-- (see RecruitStats), created on first use.
function Partition:GetRecruitStats()
    if self:guildData().recruitStats == nil then
        self:guildData().recruitStats = {}
    end
    return self:guildData().recruitStats
end

-- Guild Recruit's officer settings (see RecruitConfig), created on first
-- use.
function Partition:GetRecruitConfig()
    if self:guildData().recruitConfig == nil then
        self:guildData().recruitConfig = {}
    end
    return self:guildData().recruitConfig
end

-- Guild Mail's welcome mail settings (see GuildWelcome), kept as officer
-- settings like Guild Recruit's, this guild's own, created on first use.
function Partition:GetWelcomeConfig()
    if self:guildData().welcomeConfig == nil then
        self:guildData().welcomeConfig = {}
    end
    return self:guildData().welcomeConfig
end

-- Guild Greet's Slow mode officer setting (see SlowModeConfig), kept as an
-- officer setting like Guild Recruit's, this guild's own, created on first
-- use.
function Partition:GetSlowModeConfig()
    if self:guildData().slowModeConfig == nil then
        self:guildData().slowModeConfig = {}
    end
    return self:guildData().slowModeConfig
end

-- This guild's Slow mode officer setting if one was ever saved, else nil,
-- without creating it (it's read on every prompt redraw).
function Partition:PeekSlowModeConfig()
    if self.guild == self.owner then
        return self.data.slowModeConfig
    end
    local own = type(self.data.perGuild) == "table" and self.data.perGuild[self.guild] or nil
    return type(own) == "table" and own.slowModeConfig or nil
end

-- Guild Mail's welcome ledger (see GuildWelcome): { seen = { [key] = when
-- first seen }, welcomed = { [key] = { main, at, by } }, gone = { [key] =
-- true for a noted newcomer who left } }, this guild's own, created on
-- first use, with any list made when missing or unusable.
function Partition:GetWelcomeLedger()
    local own = self:guildData()
    if type(own.welcomeLedger) ~= "table" then
        own.welcomeLedger = {}
    end
    local ledger = own.welcomeLedger
    if type(ledger.seen) ~= "table" then
        ledger.seen = {}
    end
    if type(ledger.welcomed) ~= "table" then
        ledger.welcomed = {}
    end
    if type(ledger.gone) ~= "table" then
        ledger.gone = {}
    end
    return ledger
end

-- The officers' long-term guild log (see GuildLog), created on first use,
-- so only an officer's add-on ever stores one.
function Partition:GetGuildLog()
    if self:guildData().guildLog == nil then
        self:guildData().guildLog = {}
    end
    return self:guildData().guildLog
end

-- The guild's promotion requirements (see RankRequirements), created on
-- first use: linked guild `guild`'s when given.
function Partition:GetRankRequirements(guild)
    local own = self:guildData(guild)
    if own.rankRequirements == nil then
        own.rankRequirements = {}
    end
    return own.rankRequirements
end

-- Officers' ticks on promotion checklists (see PromotionChecks), created
-- on first use: linked guild `guild`'s when given.
function Partition:GetPromotionChecks(guild)
    local own = self:guildData(guild)
    if own.promotionChecks == nil then
        own.promotionChecks = {}
    end
    return own.promotionChecks
end

-- Guild sync v2's cards (see CardStore), created on first use. A linked
-- guild sharing the partition keeps its own cards of the GUILD_CARD_KINDS
-- by guild inside it, as it does its containers; every other kind is the
-- Fellowship's.
function Partition:GetCards()
    if self.data.cards == nil then
        self.data.cards = {}
    end
    if self.guild == self.owner then
        return self.data.cards
    end
    local own = self:guildData()
    if type(own.cards) ~= "table" then
        own.cards = {}
    end
    local shared, guildCards = self.data.cards, own.cards
    return setmetatable({}, {
        __index = function(_, kind)
            if FellowshipStore.GUILD_CARD_KINDS[kind] then
                return guildCards[kind]
            end
            return shared[kind]
        end,
        __newindex = function(_, kind, value)
            if FellowshipStore.GUILD_CARD_KINDS[kind] then
                guildCards[kind] = value
            else
                shared[kind] = value
            end
        end,
    })
end

-- Whether the guild is on guild sync v2's cards: it holds the origin of
-- an official roster (see Migration). Creates nothing.
function Partition:IsOnCards()
    return type(self.data.cards) == "table" and type(self.data.cards.origin) == "table"
        and next(self.data.cards.origin) ~= nil
end

-- Makes the stored players match `projection` (RosterProjection.Project),
-- the roster as the cards say it is: every character on its player, and
-- each player's identity, main, alias and declared main. A player keeps its
-- local id (and with it its history, Log and friends) while it keeps its
-- identity, or else most of its characters; a player left with no
-- characters is removed.
function Partition:ApplyRoster(projection)
    local players = self.data.players
    local characters = self.data.characters
    local assigned, claimed = {}, {}
    local id, player
    for id, player in pairs(players) do
        local identity = player.identity
        if identity ~= nil and projection.players[identity] ~= nil and assigned[identity] == nil then
            assigned[identity], claimed[id] = id, true
        end
    end
    local identities = {}
    local identity
    for identity in pairs(projection.players) do
        if assigned[identity] == nil then
            table.insert(identities, identity)
        end
    end
    table.sort(identities)
    local index, memberIndex
    for index = 1, #identities do
        identity = identities[index]
        local counts = {}
        local keys = projection.players[identity].characters
        for memberIndex = 1, #keys do
            local character = characters[keys[memberIndex]]
            if character ~= nil and not claimed[character.player] then
                counts[character.player] = (counts[character.player] or 0) + 1
            end
        end
        local best
        local count
        for id, count in pairs(counts) do
            if best == nil or count > counts[best] or (count == counts[best] and id < best) then
                best = id
            end
        end
        if best == nil or players[best] == nil then
            best = self.data.nextPlayerId
            self.data.nextPlayerId = best + 1
            players[best] = {}
        end
        assigned[identity], claimed[best] = best, true
    end
    local key
    for key, identity in pairs(projection.playerOf) do
        local character = characters[key]
        if character ~= nil then
            character.player = assigned[identity]
        end
    end
    for identity, id in pairs(assigned) do
        local projected = projection.players[identity]
        player = players[id]
        local oldAlias = player.alias
        player.identity = identity
        player.main = projected.main
        player.alias = projected.alias
        self:AliasesChanged(oldAlias, projected.alias)
        for memberIndex = 1, #projected.characters do
            key = projected.characters[memberIndex]
            if characters[key] ~= nil then
                characters[key].declared = (projected.declared and key == projected.main) or nil
            end
        end
    end
    for id in pairs(players) do
        if not claimed[id] then
            players[id] = nil
        end
    end
    self.members = nil
    return assigned
end

-- Which of this user's request receipts they were told about, by
-- request subject (see Requests:Outcomes), created on first use. Local
-- only, never synced.
function Partition:RequestOutcomes()
    if self.data.requestOutcomes == nil then
        self.data.requestOutcomes = {}
    end
    return self.data.requestOutcomes
end

-- Whether `key` was already asked to adopt the guild's orphaned officer
-- cards (see AdoptPrompt): asked once per character. Local only.
function Partition:AdoptionAsked(key)
    return type(self.data.adoptionAsked) == "table" and self.data.adoptionAsked[key] == true
end

function Partition:MarkAdoptionAsked(key)
    self.data.adoptionAsked = self.data.adoptionAsked or {}
    self.data.adoptionAsked[key] = true
end

-- Moves guild sync v1's own data (the officer's ledger and forgery log,
-- and pending suggestions and withdrawals) into the
-- archive, kept as it was and never read again, so guild sync v2 starts
-- clean. Once per guild: returns false when it already was.
function Partition:ArchiveV1(now)
    if self.data.archive ~= nil and self.data.archive.v1 ~= nil then
        return false
    end
    self.data.archive = self.data.archive or {}
    self.data.archive.v1 = {
        at = now,
        ledger = self.data.ledger,
        forgeries = self.data.forgeries,
        suggestions = self.data.suggestions,
        withdrawals = self.data.withdrawals,
    }
    self.data.ledger, self.data.forgeries, self.data.withdrawals = nil, nil, nil
    self.data.suggestions = {}
    return true
end

-- What ArchiveV1 kept, or nil.
function Partition:GetV1Archive()
    return self.data.archive and self.data.archive.v1
end

-- The guild's membership dates (see MembershipDates), created on first use.
function Partition:GetMembershipDates()
    if self.data.membershipDates == nil then
        self.data.membershipDates = {}
    end
    return self.data.membershipDates
end

-- Guild Recruit's last ad time in each channel (see RecruitLedger), created
-- on first use.
function Partition:GetRecruitLedger()
    if self:guildData().recruitLedger == nil then
        self:guildData().recruitLedger = {}
    end
    return self:guildData().recruitLedger
end

-- Who posted the ad behind each ledger time, by channel key, as { a = the
-- ad's time, k = the poster's character key, n = their name as the game
-- gave it }, created on first use. Nil when an unusable value is stored
-- there; it is then left alone.
function Partition:GetRecruitPosters()
    if self:guildData().recruitPosters == nil then
        self:guildData().recruitPosters = {}
    end
    if type(self:guildData().recruitPosters) ~= "table" then
        return nil
    end
    return self:guildData().recruitPosters
end

-- Guild sync ---------------------------------------------------------------

-- When `key`'s main link was last set, and by whom. A link nobody stamped
-- (seeded from notes or the roster) is the oldest possible: at 0, no author.
function Partition:GetMainStamp(key)
    local character = self.data.characters[key]
    if character == nil then
        return nil
    end
    return character.mainAt or 0, character.mainBy
end

function Partition:SetMainStamp(key, at, by)
    local character = self.data.characters[key]
    if character == nil or not isWholeNumber(at) or not isText(by) then
        return false
    end
    character.mainAt = at
    character.mainBy = by
    return true
end

-- Declared main: whether `key` is declared its player's main (a player
-- saying "this is really my main", even with no alts). Only a player's main
-- counts as declared.
function Partition:IsDeclared(key)
    local character = self.data.characters[key]
    return character ~= nil and character.declared == true
end

-- Sets whether `key` is declared a main, and where that came from (a
-- FellowshipStore source: by hand, from a note, or through sync), leaving
-- its stamp alone.
function Partition:SetDeclared(key, declared, source)
    local character = self.data.characters[key]
    if character == nil or type(declared) ~= "boolean" or (source ~= nil and not isText(source)) then
        return false
    end
    character.declared = declared or nil
    character.declaredSource = source
    return true
end

-- Whether a note may still decide `key`'s declaration: nobody declared it,
-- or took that back, by hand or through sync.
function Partition:DeclaredUntouched(key)
    local character = self.data.characters[key]
    if character == nil then
        return false
    end
    local source = character.declaredSource
    return (character.declaredAt or 0) == 0
        and source ~= FellowshipStore.SOURCE_MANUAL and source ~= FellowshipStore.SOURCE_SYNC
end

-- When `key`'s declared main was last set or cleared, and by whom; like main
-- links, never set is at 0 with no author.
function Partition:GetDeclaredStamp(key)
    local character = self.data.characters[key]
    if character == nil then
        return nil
    end
    return character.declaredAt or 0, character.declaredBy
end

function Partition:SetDeclaredStamp(key, at, by)
    local character = self.data.characters[key]
    if character == nil or not isWholeNumber(at) or not isText(by) then
        return false
    end
    character.declaredAt = at
    character.declaredBy = by
    return true
end

function Partition:ClearDeclaredStamp(key)
    local character = self.data.characters[key]
    if character ~= nil then
        character.declaredAt = nil
        character.declaredBy = nil
    end
end

-- When the alias of `key`'s player was last set or cleared, and by whom;
-- like main links, an unstamped alias is at 0 with no author.
--
-- A stamp belongs to the player it was set for, which facts name by a
-- character: `aliasFor`, the character it was set through. Characters move
-- between players (by notes, by hand, through sync), so a player record can
-- end up holding someone else's characters, and its alias stamp with them.
-- The stamp only counts while `aliasFor` is still one of the player's
-- characters; otherwise the alias is the oldest possible, so it isn't
-- passed on as an officer's and any officer's alias for this player wins
-- over it. A stamp from before anchors (no `aliasFor`) counts.
function Partition:GetAliasStamp(key)
    local character = self.data.characters[key]
    local player = character and self.data.players[character.player]
    if player == nil then
        return nil
    end
    if not self:AliasAnchored(character.player) then
        return 0, nil
    end
    return player.aliasAt or 0, player.aliasBy
end

-- Whether the alias stamp of player `playerId` still belongs to it (see
-- GetAliasStamp). False for an unknown player.
function Partition:AliasAnchored(playerId)
    local player = self.data.players[playerId]
    if player == nil then
        return false
    end
    if player.aliasAt == nil or player.aliasFor == nil then
        return true
    end
    local anchor = self.data.characters[player.aliasFor]
    return anchor ~= nil and anchor.player == playerId
end

-- Stamps the alias of `key`'s player, set through `key`.
function Partition:SetAliasStamp(key, at, by)
    local character = self.data.characters[key]
    local player = character and self.data.players[character.player]
    if player == nil or not isWholeNumber(at) or not isText(by) then
        return false
    end
    player.aliasAt = at
    player.aliasBy = by
    player.aliasFor = key
    return true
end

-- Repairs alias stamps that left their player, and returns how many were
-- made the oldest possible. Stamps from before anchors are anchored to
-- their player's main. One officer edit names one player, so two players
-- holding the same alias under the same stamp means one of them carries a
-- copy: when this officer's ledger shows which character the edit was
-- for, that player keeps it; every other copy is made the oldest possible
-- (the alias itself is kept), so it isn't passed on and the guild's
-- officer data for those players wins over it again.
function Partition:RepairAliasStamps()
    local ledger = type(self.data.ledger) == "table" and type(self.data.ledger.facts) == "table"
        and self.data.ledger.facts or {}
    local groups, order = {}, {}
    local id, player
    for id, player in pairs(self.data.players) do
        if player.aliasAt ~= nil then
            if player.aliasFor == nil then
                player.aliasFor = player.main
            end
            if isText(player.alias) and self:AliasAnchored(id) then
                local group = player.aliasAt .. "\31" .. tostring(player.aliasBy) .. "\31" .. string.lower(player.alias)
                if groups[group] == nil then
                    groups[group] = {}
                    table.insert(order, group)
                end
                table.insert(groups[group], id)
            end
        end
    end
    local voided = 0
    local index, member, keyIndex
    for index = 1, #order do
        local ids = groups[order[index]]
        if ids[2] ~= nil then
            for member = 1, #ids do
                player = self.data.players[ids[member]]
                local keys = self:CharactersOf(ids[member])
                local genuine
                for keyIndex = 1, #keys do
                    local held = ledger["alias|" .. keys[keyIndex]]
                    if type(held) == "table" and held.at == player.aliasAt and type(held.alias) == "string"
                        and string.lower(held.alias) == string.lower(player.alias)
                    then
                        genuine = keys[keyIndex]
                    end
                end
                if genuine ~= nil then
                    player.aliasFor = genuine
                else
                    player.aliasAt = nil
                    player.aliasBy = nil
                    player.aliasFor = nil
                    voided = voided + 1
                end
            end
        end
    end
    return voided
end

-- The roles `key` is willing to play, as a new list, or nil when never set
-- (the class's roles then apply).
function Partition:GetRoles(key)
    local character = self.data.characters[key]
    if character == nil or character.roles == nil then
        return nil
    end
    local copy = {}
    local index
    for index = 1, #character.roles do
        copy[index] = character.roles[index]
    end
    return copy
end

-- When `key`'s role preferences were last set, and by whom; never set is
-- the oldest possible, at 0 with no author. Nil for an unknown character.
function Partition:GetRolesStamp(key)
    local character = self.data.characters[key]
    if character == nil then
        return nil
    end
    return character.rolesAt or 0, character.rolesBy
end

-- Sets `key`'s role preferences, stamped `at` by `by`.
function Partition:SetRoles(key, roles, at, by)
    local character = self.data.characters[key]
    if character == nil or not FellowshipStore.IsRoleList(roles) or not isWholeNumber(at) or not isText(by) then
        return false
    end
    local copy = {}
    local index
    for index = 1, #roles do
        copy[index] = roles[index]
    end
    character.roles = copy
    character.rolesAt = at
    character.rolesBy = by
    return true
end

-- Forgets `key`'s role preferences and their stamp, so its class's roles
-- apply again. False for an unknown character.
function Partition:ClearRoles(key)
    local character = self.data.characters[key]
    if character == nil then
        return false
    end
    character.roles = nil
    character.rolesAt = nil
    character.rolesBy = nil
    return true
end

-- Whether `text` can be a value of profile field `field`: text no longer
-- than the field allows ("" clears it).
function FellowshipStore.IsProfileText(field, text)
    local longest = FellowshipStore.PROFILE_FIELDS[field]
    return longest ~= nil and type(text) == "string" and #text <= longest
end

-- `key`'s own value of profile field `field` ("discord", "discordAlias",
-- "location" or "bio"): text, "" when it was cleared, or nil when never set.
function Partition:GetProfileText(key, field)
    local character = self.data.characters[key]
    if character == nil or FellowshipStore.PROFILE_FIELDS[field] == nil then
        return nil
    end
    return character[field]
end

-- When `key` last set profile field `field`, and by whom; never set is the
-- oldest possible, at 0 with no author. Nil for an unknown character.
function Partition:GetProfileStamp(key, field)
    local character = self.data.characters[key]
    if character == nil or FellowshipStore.PROFILE_FIELDS[field] == nil then
        return nil
    end
    return character[field .. "At"] or 0, character[field .. "By"]
end

-- Sets `key`'s profile field `field` to `text` ("" clears it), stamped `at`
-- by `by`.
function Partition:SetProfileText(key, field, text, at, by)
    local character = self.data.characters[key]
    if character == nil or not FellowshipStore.IsProfileText(field, text) or not isWholeNumber(at)
        or not isText(by)
    then
        return false
    end
    character[field] = text
    character[field .. "At"] = at
    character[field .. "By"] = by
    return true
end

-- Forgets `key`'s profile field `field` and its stamp, as if it never set
-- it. False for an unknown character or field.
function Partition:ClearProfileText(key, field)
    local character = self.data.characters[key]
    if character == nil or FellowshipStore.PROFILE_FIELDS[field] == nil then
        return false
    end
    character[field] = nil
    character[field .. "At"] = nil
    character[field .. "By"] = nil
    return true
end

-- The player's value of profile field `field`: the newest any of its
-- characters set, or nil when none set one or the newest cleared it. Also
-- returns that value's stamp (at, by), or 0 when none was ever set.
function Partition:PlayerProfileText(playerId, field)
    local keys = self:CharactersOf(playerId)
    local value, newestAt, newestBy = nil, 0, nil
    local index
    for index = 1, #keys do
        local at, by = self:GetProfileStamp(keys[index], field)
        if at ~= nil and at > 0 and (newestBy == nil or at > newestAt or (at == newestAt and by > newestBy)) then
            value, newestAt, newestBy = self:GetProfileText(keys[index], field), at, by
        end
    end
    if value == "" then
        value = nil
    end
    return value, newestAt, newestBy
end

-- Forgets when and by whom `key`'s main link was set, making it the oldest
-- possible again.
function Partition:ClearMainStamp(key)
    local character = self.data.characters[key]
    if character ~= nil then
        character.mainAt = nil
        character.mainBy = nil
    end
end

-- The same for the alias of `key`'s player.
function Partition:ClearAliasStamp(key)
    local character = self.data.characters[key]
    local player = character and self.data.players[character.player]
    if player ~= nil then
        player.aliasAt = nil
        player.aliasBy = nil
        player.aliasFor = nil
    end
end

-- Departure and history -------------------------------------------------

-- Marks a character as having left the guild at `timestamp`.
function Partition:MarkDeparted(key, timestamp)
    local character = self.data.characters[key]
    if character == nil or type(timestamp) ~= "number" then
        return false
    end
    character.departed = timestamp
    self:ScanInputsChanged()
    return true
end

-- Clears a character's departed flag when it is seen in the roster again.
-- It keeps its stored player, so it rejoins that player automatically.
function Partition:MarkRejoined(key)
    local character = self.data.characters[key]
    if character == nil or character.departed == nil then
        return false
    end
    character.departed = nil
    self:ScanInputsChanged()
    return true
end

function Partition:IsInGuild(key)
    local character = self.data.characters[key]
    if character == nil or character.departed ~= nil then
        return false
    end
    return self.linked == nil or self.linked[character.guild or self.owner] == true
end

-- The guilds whose characters count as in the guild: a set of names
-- (FellowshipLinks' linked set, ours included), or nil for every guild.
-- In memory only: a character in a guild that's no longer linked keeps
-- everything it had, and is "Not in a linked guild" until a linked guild
-- sees it again, or the link comes back.
function Partition:SetLinkedGuilds(guilds)
    if self.linked ~= nil and guilds ~= nil then
        local same = true
        local name
        for name in pairs(guilds) do
            same = same and self.linked[name] == true
        end
        for name in pairs(self.linked) do
            same = same and guilds[name] == true
        end
        if same then
            return false
        end
    elseif self.linked == guilds then
        return false
    end
    self.linked = guilds
    self:ScanInputsChanged()
    return true
end

-- Adds an entry to a player's history of former and out-of-guild
-- characters: { name, role ("main" or "alt"), character?, since?, until?,
-- reason }. History is kept when characters are purged.
function Partition:AddHistory(playerId, entry)
    local player = self.data.players[playerId]
    if player == nil or type(entry) ~= "table" or not isText(entry.name) or not isText(entry.role) then
        return false
    end
    player.history = player.history or {}
    table.insert(player.history, entry)
    return true
end

function Partition:GetHistory(playerId)
    local player = self.data.players[playerId]
    return player and player.history or {}
end

-- Logs a change to a player, kept for good (never trimmed):
--   { at, kind, character?, from?, to?, by?, via }
-- `kind` is "alias", "discord", "location" or "bio" (the player's value
-- went from `from` to `to`, "" for none), "main" (its main went from
-- `from` to `to`), "joined" (`character` came from the player whose main
-- was `from`) or "left" (`character` went to the player whose main is
-- `to`). `by` is who made the edit (a character key) and `via` where it
-- came from: "local" (this user), "sync" (a guildmate's add-on) or
-- "resync" (an earlier version's copy from an officer's add-on), and, for a
-- card heard over guild sync, `relay`: who passed it on (a name).
function Partition:LogChange(playerId, entry)
    local player = self.data.players[playerId]
    if player == nil or type(entry) ~= "table" or not isText(entry.kind) then
        return false
    end
    player.changes = player.changes or {}
    table.insert(player.changes, entry)
    return true
end

-- The player's change log (see LogChange), oldest first.
function Partition:GetChanges(playerId)
    local player = self.data.players[playerId]
    return player and player.changes or {}
end

-- Makes `key` its player's main. Returns false when it isn't a member.
function Partition:SetMain(playerId, key)
    local player = self.data.players[playerId]
    local character = self.data.characters[key]
    if player == nil or character == nil or character.player ~= playerId then
        return false
    end
    player.main = key
    return true
end

-- Removes a departed character for good. Its player keeps a history entry
-- for it; a player left with no characters is removed.
function Partition:Purge(key, timestamp)
    local character = self.data.characters[key]
    if character == nil or character.departed == nil then
        return false
    end
    local playerId = character.player
    local player = self.data.players[playerId]
    if player ~= nil then
        local recorded = false
        local index
        -- A departed main is already recorded; earlier moves ("detached",
        -- "moved to …") don't count, since the character came back.
        for index = 1, #(player.history or {}) do
            local entry = player.history[index]
            if entry.character == key and (entry.reason == "departed" or entry.reason == "purged") then
                recorded = true
            end
        end
        if not recorded then
            self:AddHistory(playerId, {
                character = key,
                name = character.name or key,
                role = player.main == key and "main" or "alt",
                ["until"] = character.departed,
                reason = "purged",
            })
        end
    end

    self.data.characters[key] = nil
    self.members = nil
    self:ScanInputsChanged()
    if player ~= nil then
        local remaining = self:CharactersOf(playerId)
        if remaining[1] == nil then
            self.data.players[playerId] = nil
        else
            if player.main == key then
                player.main = remaining[1]
            end
            -- The player keeps its alias stamp when the character it was
            -- set through is gone for good.
            if player.aliasFor == key then
                player.aliasFor = player.main
            end
        end
    end
    return true
end

-- What the latest scan found, for the window's status line:
-- { at, mode, newCharacters, linked, aliased, departed, rejoined, promoted }.
function Partition:SetLastScanSummary(summary)
    if type(summary) ~= "table" then
        return false
    end
    self.data.lastScanSummary = summary
    return true
end

function Partition:GetLastScanSummary()
    local summary = self.data.lastScanSummary
    if type(summary) ~= "table" then
        return nil
    end
    return summary
end

function Partition:HasBeenScanned()
    return self.data.lastFullScan ~= nil
end

function Partition:MarkScanned(timestamp)
    if type(timestamp) ~= "number" then
        return false
    end
    self.data.lastFullScan = timestamp
    return true
end

function Partition:GetLastScan()
    return self.data.lastFullScan
end

-- When this client last compared or exchanged guild sync data with another
-- add-on user, or nil.
function Partition:GetLastSync()
    local at = self.data.lastSync
    if type(at) ~= "number" then
        return nil
    end
    return at
end

function Partition:MarkSynced(timestamp)
    if type(timestamp) ~= "number" then
        return false
    end
    self.data.lastSync = timestamp
    return true
end
