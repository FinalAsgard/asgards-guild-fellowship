local _, addon = ...

-- Folds a guild's own saved partition into a Fellowship's, when a guild
-- that already has add-on data links to it (see FellowshipStore:Partition).
--
-- Which of two partitions is the Fellowship's (Winner): the one whose
-- official roster was published first (the earliest origin card), so the
-- Fellowship-wide settings are the guild's that linked first. The other
-- guild joins:
--   * its cards merge in as any card does (CardStore: the newer wins; for
--     the origin, the earlier), its guild-only kinds (FellowshipStore's
--     GUILD_CARD_KINDS) under its own guild;
--   * its characters merge in, unique by key: a character the Fellowship
--     already holds keeps the Fellowship's record. The others keep their
--     player, under a new player ID when theirs is taken, or join the
--     Fellowship's player of a character they share a player with;
--   * its per-guild containers (PER_GUILD) are kept under its guild;
--   * its other settings (Friends and the like) give way to the
--     Fellowship's.
-- Nothing is deleted: the joiner's saved partition is left exactly as it
-- was, as its archive, and the Fellowship notes when it was merged, so
-- merging again changes nothing.
--
-- Pure: works on saved tables.
local FellowshipMerge = {
    -- Each guild's own containers (see FellowshipStore's guildData).
    PER_GUILD = {
        "recruitLedger", "recruitConfig", "recruitStats", "recruitPosters", "welcomeConfig", "welcomeLedger",
        "guildLog", "rankRequirements", "promotionChecks", "placementRules", "slowModeConfig",
    },
    -- Containers by character key, merged in where the Fellowship has
    -- nothing for that key.
    BY_CHARACTER = { "membershipDates", "ownCharacters", "dismissedOwn", "adoptionAsked" },
}
addon.FellowshipMerge = FellowshipMerge

-- The records by character key in container `name` of partition `data`
-- (membershipDates keeps them under `characters`), created when `create`;
-- nil when there are none.
local function byCharacter(data, name, create)
    local container = data[name]
    if type(container) ~= "table" then
        if not create then
            return nil
        end
        container = {}
        data[name] = container
    end
    if name ~= "membershipDates" then
        return container
    end
    if type(container.characters) ~= "table" then
        if not create then
            return nil
        end
        container.characters = {}
    end
    return container.characters
end

-- The membership dates' record kinds (MembershipDates.Replaces).
local DATE_KINDS = { joined = true, rankSince = true, addonSeen = true, lastPromotion = true }

local function copy(value)
    if type(value) ~= "table" then
        return value
    end
    local result = {}
    local key, inner
    for key, inner in pairs(value) do
        result[key] = copy(inner)
    end
    return result
end

-- When `data`'s official roster was published, or nil.
local function originTime(data)
    local cards = type(data) == "table" and type(data.cards) == "table" and data.cards.origin or nil
    local origin = type(cards) == "table" and cards.guild or nil
    return type(origin) == "table" and type(origin.t) == "number" and origin.t or nil
end

-- Of partitions `a` and `b` (saved tables, under keys `aKey` and `bKey`),
-- the key of the one that stays the Fellowship's, then the other's: the
-- earlier origin; one with an origin over one without; else the lesser
-- key.
function FellowshipMerge.Winner(aKey, a, bKey, b)
    local aAt, bAt = originTime(a), originTime(b)
    local aWins
    if aAt ~= nil and bAt ~= nil and aAt ~= bAt then
        aWins = aAt < bAt
    elseif (aAt ~= nil) ~= (bAt ~= nil) then
        aWins = aAt ~= nil
    else
        aWins = aKey < bKey
    end
    if aWins then
        return aKey, bKey
    end
    return bKey, aKey
end

-- Whether `from`'s data (under key `fromKey`) was merged into `into`.
function FellowshipMerge.IsMerged(into, fromKey)
    return type(into.merged) == "table" and into.merged[fromKey] ~= nil
end

local function guildData(into, guild)
    into.perGuild = type(into.perGuild) == "table" and into.perGuild or {}
    if type(into.perGuild[guild]) ~= "table" then
        into.perGuild[guild] = {}
    end
    return into.perGuild[guild]
end

-- Merges the cards in `from` (data[kind][subject]) into the cards of
-- `target` (the same shape), newest winning as CardStore says.
local function mergeCards(target, from, kinds)
    local store = addon.CardStore.Create(target)
    local kind, subjects
    for kind, subjects in pairs(from) do
        if type(subjects) == "table" and (kinds == nil or kinds(kind)) then
            local subject, held
            for subject, held in pairs(subjects) do
                if type(held) == "table" then
                    store:Merge({ k = kind, s = subject, v = held.v, t = held.t, a = held.a, g = held.g, d = held.d })
                end
            end
        end
    end
end

-- Folds partition `from` (saved under `fromKey`, the own partition of
-- guild `fromOwner`) into partition `into` (the own partition of guild
-- `intoOwner`), at `now`. Returns a summary { characters, players,
-- reissued } of what was added, or nil when it was merged already.
function FellowshipMerge.Merge(into, from, options)
    local fromKey, fromOwner, intoOwner = options.fromKey, options.fromOwner, options.intoOwner
    if FellowshipMerge.IsMerged(into, fromKey) then
        return nil
    end
    local summary = { characters = 0, players = 0, reissued = 0 }
    into.characters = into.characters or {}
    into.players = into.players or {}
    local guildKinds = addon.FellowshipStore.GUILD_CARD_KINDS

    -- The guild a joiner's character is in, as the Fellowship records it
    -- (nothing for the Fellowship's own guild).
    local function guildOf(character)
        local guild = character.guild or fromOwner
        return guild ~= intoOwner and guild or nil
    end

    -- Player IDs: a joiner's player sharing a character with one of the
    -- Fellowship's is that player; the others keep their ID while it's
    -- free, else get a new one.
    local highest = 0
    local id
    for id in pairs(into.players) do
        highest = math.max(highest, id)
    end
    local nextId = math.max(into.nextPlayerId or 1, highest + 1)
    local mapped = {}
    local key, character
    for key, character in pairs(from.characters or {}) do
        local held = into.characters[key]
        if held ~= nil and mapped[character.player] == nil then
            mapped[character.player] = held.player
        end
    end
    local ids = {}
    for id in pairs(from.players or {}) do
        table.insert(ids, id)
    end
    table.sort(ids)
    local index
    for index = 1, #ids do
        id = ids[index]
        if mapped[id] == nil then
            if into.players[id] == nil then
                mapped[id] = id
            else
                mapped[id] = nextId
                summary.reissued = summary.reissued + 1
            end
            nextId = math.max(nextId, mapped[id] + 1)
            local player = copy(from.players[id])
            into.players[mapped[id]] = player
            summary.players = summary.players + 1
        end
    end
    into.nextPlayerId = nextId

    -- Characters, unique by key.
    for key, character in pairs(from.characters or {}) do
        if into.characters[key] == nil and mapped[character.player] ~= nil then
            local record = copy(character)
            record.player = mapped[character.player]
            record.guild = guildOf(character)
            into.characters[key] = record
            summary.characters = summary.characters + 1
        end
    end
    -- A player whose main stayed with the Fellowship's record gets a main
    -- among its own characters.
    for index = 1, #ids do
        local player = into.players[mapped[ids[index]]]
        local main = player and player.main and into.characters[player.main]
        if player ~= nil and (main == nil or main.player ~= mapped[ids[index]]) then
            local first
            for key, character in pairs(into.characters) do
                if character.player == mapped[ids[index]] and (first == nil or key < first) then
                    first = key
                end
            end
            player.main = first
        end
    end

    for index = 1, #FellowshipMerge.BY_CHARACTER do
        local name = FellowshipMerge.BY_CHARACTER[index]
        local theirs = byCharacter(from, name, false)
        if theirs ~= nil then
            local held = byCharacter(into, name, true)
            for key, character in pairs(theirs) do
                if held[key] == nil then
                    held[key] = copy(character)
                end
            end
        end
    end
    -- When tracking started: the earliest mark (MembershipDates.Settle).
    local tracking = type(from.membershipDates) == "table" and from.membershipDates.tracking or nil
    if type(tracking) == "table" and type(tracking.time) == "number" then
        byCharacter(into, "membershipDates", true)
        local mark = into.membershipDates.tracking
        if type(mark) ~= "table" or type(mark.time) ~= "number" or tracking.time < mark.time then
            into.membershipDates.tracking = copy(tracking)
        end
    end

    -- Cards: the Fellowship's kinds into the Fellowship's; the joiner's
    -- guild-only kinds under its guild.
    if type(from.cards) == "table" then
        into.cards = into.cards or {}
        mergeCards(into.cards, from.cards, function(kind)
            return not guildKinds[kind]
        end)
        local own = guildData(into, fromOwner)
        own.cards = type(own.cards) == "table" and own.cards or {}
        mergeCards(own.cards, from.cards, function(kind)
            return guildKinds[kind]
        end)
    end

    -- Per-guild containers: the joiner's own under its guild, and those
    -- of guilds it shared with likewise, where the Fellowship has none.
    -- A guild returning after it split off brings its own, newer ones.
    local own = guildData(into, fromOwner)
    local returning = type(into.splitOff) == "table" and into.splitOff[fromOwner] == true
    for index = 1, #FellowshipMerge.PER_GUILD do
        local name = FellowshipMerge.PER_GUILD[index]
        if (own[name] == nil or returning) and from[name] ~= nil then
            own[name] = copy(from[name])
        end
    end
    if returning then
        into.splitOff[fromOwner] = nil
    end
    local guild, data
    local fromSplit = type(from.splitOff) == "table" and from.splitOff or {}
    for guild, data in pairs(type(from.perGuild) == "table" and from.perGuild or {}) do
        if guild ~= intoOwner and type(data) == "table" then
            -- A guild's split mark goes with the copy it describes: one kept
            -- from before that guild last split off (see Split and
            -- Store:split).
            local held = type(into.perGuild) == "table" and into.perGuild[guild] or nil
            local none = type(held) ~= "table" or next(held) == nil
            local stale = not none and type(into.splitOff) == "table" and into.splitOff[guild] == true
                and not fromSplit[guild]
            local theirs = guildData(into, guild)
            local name, value
            for name, value in pairs(data) do
                if theirs[name] == nil or stale then
                    theirs[name] = copy(value)
                end
            end
            if stale then
                into.splitOff[guild] = nil
            elseif none and fromSplit[guild] then
                into.splitOff = type(into.splitOff) == "table" and into.splitOff or {}
                into.splitOff[guild] = true
            end
        end
    end

    into.merged = type(into.merged) == "table" and into.merged or {}
    into.merged[fromKey] = { at = options.now, guild = fromOwner, characters = summary.characters,
        players = summary.players, reissued = summary.reissued }
    return summary
end

-- The other way: guild `guild` left the Fellowship whose partition `from`
-- it shared, and goes back to its own, `into` (its archive from when it
-- linked, or a new one). It takes what it built while linked:
--   * its per-guild containers and guild-only cards, newer than the
--     archive's;
--   * the parties with any of its characters since the archive's last;
--   * the Friends pinned on its characters, into free slots;
--   * its characters' entries in BY_CHARACTER, where it has none.
-- Its roster and Fellowship cards come again from its guildmates. Nothing
-- is deleted from `from`; its note that `fromKey` (the guild's partition
-- key) was merged goes, so linking again folds the guild in again.
-- `slots` is how many Friends a partition holds.
function FellowshipMerge.Split(from, into, options)
    local guild, slots = options.guild, options.slots
    local characters = type(from.characters) == "table" and from.characters or {}
    local function ours(key)
        local character = characters[key]
        return type(character) == "table" and character.guild == guild
    end
    local own = type(from.perGuild) == "table" and type(from.perGuild[guild]) == "table" and from.perGuild[guild]
        or {}
    local index
    for index = 1, #FellowshipMerge.PER_GUILD do
        local name = FellowshipMerge.PER_GUILD[index]
        if own[name] ~= nil then
            into[name] = copy(own[name])
        end
    end
    if type(own.cards) == "table" then
        into.cards = type(into.cards) == "table" and into.cards or {}
        mergeCards(into.cards, own.cards)
    end

    -- Parties: one the archive already holds (by its time) takes the
    -- shared copy's members and dungeon too, as either may have gained
    -- some since; the others are added, in time order (a shared party may
    -- have gained one of its characters long after it began).
    into.groupHistory = type(into.groupHistory) == "table" and into.groupHistory or {}
    local held = {}
    local added = false
    for index = 1, #into.groupHistory do
        local at = type(into.groupHistory[index]) == "table" and into.groupHistory[index].at or nil
        if type(at) == "number" then
            held[at] = index
        end
    end
    local parties = type(from.groupHistory) == "table" and from.groupHistory or {}
    for index = 1, #parties do
        local party = parties[index]
        if type(party) == "table" and type(party.at) == "number" and type(party.characters) == "table" then
            local mine = false
            local position
            for position = 1, #party.characters do
                mine = mine or ours(party.characters[position])
            end
            local kept = held[party.at] ~= nil and into.groupHistory[held[party.at]] or nil
            if mine and kept ~= nil then
                local members = {}
                local each
                for each = 1, #(type(kept.characters) == "table" and kept.characters or {}) do
                    members[kept.characters[each]] = true
                end
                for each = 1, #party.characters do
                    if not members[party.characters[each]] then
                        members[party.characters[each]] = true
                        kept.characters = type(kept.characters) == "table" and kept.characters or {}
                        table.insert(kept.characters, party.characters[each])
                    end
                end
                table.sort(kept.characters)
                if kept.dungeon == nil then
                    kept.dungeon = party.dungeon
                end
            elseif mine then
                table.insert(into.groupHistory, copy(party))
                added = true
            end
        end
    end
    if added then
        table.sort(into.groupHistory, function(a, b)
            local first = type(a) == "table" and type(a.at) == "number" and a.at or 0
            local second = type(b) == "table" and type(b.at) == "number" and b.at or 0
            return first < second
        end)
    end

    into.friends = type(into.friends) == "table" and into.friends or {}
    local pinned = {}
    for index = 1, #into.friends do
        pinned[into.friends[index]] = true
    end
    local friends = type(from.friends) == "table" and from.friends or {}
    for index = 1, #friends do
        local key = friends[index]
        if ours(key) and not pinned[key] and (slots == nil or #into.friends < slots) then
            table.insert(into.friends, key)
            pinned[key] = true
        end
    end

    local dates = addon.MembershipDates
    for index = 1, #FellowshipMerge.BY_CHARACTER do
        local name = FellowshipMerge.BY_CHARACTER[index]
        local shared = byCharacter(from, name, false)
        if shared ~= nil then
            local kept = byCharacter(into, name, true)
            local key, value
            for key, value in pairs(shared) do
                if ours(key) and kept[key] == nil then
                    kept[key] = copy(value)
                elseif ours(key) and name == "membershipDates" and dates ~= nil and type(value) == "table"
                    and type(kept[key]) == "table"
                then
                    -- Each date the newer by the dates' own rules; the last
                    -- time heard, the later; other notes where it has none.
                    local kind, record
                    for kind, record in pairs(value) do
                        local mine = kept[key][kind]
                        if DATE_KINDS[kind] then
                            if type(record) == "table" and (mine == nil or type(mine) == "table")
                                and dates.Replaces(kind, mine, record)
                            then
                                kept[key][kind] = copy(record)
                            end
                        elseif kind == "heard" then
                            if type(record) == "number" and (type(mine) ~= "number" or record > mine) then
                                kept[key][kind] = record
                            end
                        elseif mine == nil then
                            kept[key][kind] = copy(record)
                        end
                    end
                end
            end
        end
    end

    if type(from.merged) == "table" then
        from.merged[options.fromKey] = nil
    end
    -- Its containers kept here are now older than its own: linking again
    -- takes its own (Merge).
    from.splitOff = type(from.splitOff) == "table" and from.splitOff or {}
    from.splitOff[guild] = true
end
