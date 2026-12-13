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
        if type(from[name]) == "table" then
            into[name] = type(into[name]) == "table" and into[name] or {}
            for key, character in pairs(from[name]) do
                if into[name][key] == nil then
                    into[name][key] = copy(character)
                end
            end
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
    local own = guildData(into, fromOwner)
    for index = 1, #FellowshipMerge.PER_GUILD do
        local name = FellowshipMerge.PER_GUILD[index]
        if own[name] == nil and from[name] ~= nil then
            own[name] = copy(from[name])
        end
    end
    local guild, data
    for guild, data in pairs(type(from.perGuild) == "table" and from.perGuild or {}) do
        if guild ~= intoOwner and type(data) == "table" then
            local theirs = guildData(into, guild)
            local name, value
            for name, value in pairs(data) do
                if theirs[name] == nil then
                    theirs[name] = copy(value)
                end
            end
        end
    end

    into.merged = type(into.merged) == "table" and into.merged or {}
    into.merged[fromKey] = { at = options.now, guild = fromOwner, characters = summary.characters,
        players = summary.players, reissued = summary.reissued }
    return summary
end
