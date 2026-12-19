local _, addon = ...

-- Find guildmates' "Up for <dungeon> · N players" section, for a leader
-- with a dungeon listing: the players who said they're available
-- (LfgAvailability) for that dungeon, plus "anything" players with a
-- character in the listing's range; their alts count only when they're
-- willing to switch. One entry per player, never per character (as
-- LfgNearby), collapsed to the best-fit character, role and level, with
-- every character that counts listed under it. Per character, a role the
-- party has filled is dimmed; a character out of range or with no open
-- role is grayed. Runners on the board (Run listings) show grayed too, for
-- the dungeons their run covers, and never count as players.
-- Pure: the guild's facts are handed in.
local LfgUpFor = {
    LIT = "lit",
    DIMMED = "dimmed",
    GRAYED = "grayed",
    RUNNER_TEXT = "Available for a run-through \226\128\148 no XP for your party.",
}
addon.LfgUpFor = LfgUpFor

-- The runners for Up for and the demand summary, from the board's
-- `listings` (LfgBoard's): each Run listing with a seat left, { key (its
-- lister), player (their Fellowship player, from `partition`, else the
-- key), name, class, level, covers = the dungeon ids it covers, as a set:
-- only the chosen one once its runner chose }. A full run, or one gone
-- from the board, has none.
function LfgUpFor.Runners(listings, catalog, partition)
    local runners = {}
    local index
    for index = 1, #(listings or {}) do
        local listing = listings[index]
        if listing.kind == "run" and type(listing.size) == "number" and type(listing.maxSize) == "number"
            and listing.size < listing.maxSize
        then
            local covers = {}
            if listing.runChosen ~= nil then
                covers[listing.runChosen] = true
            else
                local covered = addon.LfgRun.Covers(listing.runRange, catalog)
                local position
                for position = 1, #covered do
                    covers[covered[position].id] = true
                end
            end
            local character = partition ~= nil and partition:GetCharacter(listing.id) or nil
            -- The lister's own member: a contact may list for the party's
            -- leader, who comes first.
            local members = listing.members or {}
            local runner = members[1] or {}
            local position
            for position = 1, #members do
                if members[position].name == listing.leader then
                    runner = members[position]
                end
            end
            table.insert(runners, { key = listing.id, player = character ~= nil and character.player or listing.id,
                name = listing.leader, class = runner.classToken, level = runner.level, covers = covers })
        end
    end
    return runners
end

-- Availability `entry`'s player as the roster stands now (a link may have
-- moved its character since it posted), else the one it posted as.
function LfgUpFor.PlayerOf(entry, partition)
    local character = partition ~= nil and partition:GetCharacter(entry.key) or nil
    return character ~= nil and character.player or entry.player or entry.key
end

-- "Up for Shadowfang Keep · 3 players".
function LfgUpFor.Title(purpose, count)
    return "Up for " .. tostring(purpose) .. " \194\183 " .. count .. (count == 1 and " player" or " players")
end

local function inRange(listing, level)
    return type(level) == "number" and type(listing.minLevel) == "number" and type(listing.maxLevel) == "number"
        and level >= listing.minLevel and level <= listing.maxLevel
end

-- Whether availability `entry` (as LfgAvailability's Heard holds it) names
-- the dungeon `purpose` (by name, from `catalog`).
local function names(entry, purpose, catalog)
    local index
    for index = 1, #(entry.dungeons or {}) do
        local dungeon = catalog ~= nil and catalog:Get(entry.dungeons[index]) or nil
        if dungeon ~= nil and dungeon.name == purpose then
            return true
        end
    end
    return false
end

-- Character `key`'s name as shown: the live roster's, the saved one's, or
-- `fallback`, without its realm. `inputs` as LfgUpFor.Section's.
local function nameIn(inputs, key, fallback)
    local live = (inputs.members or {})[key]
    local character = inputs.partition ~= nil and inputs.partition:GetCharacter(key) or nil
    local name = (live and live.name) or (character and character.name) or fallback or key
    name = string.match(name, "^([^%-]+)") or name
    return inputs.display ~= nil and inputs.display(name) or name
end

-- The characters of availability `entry` (as LfgAvailability's Heard holds
-- it) that count: the one that posted first, then, when the player is
-- willing to switch, their alts in the Fellowship (or, for a player the
-- partition doesn't hold, `inputs.altsOf`'s). Each { key, name, whisper,
-- class, level, online, roles = the roles it plays }. `inputs` as
-- LfgUpFor.Section's (partition, members, rolesOf, classRoles, display,
-- altsOf).
function LfgUpFor.Characters(inputs, entry)
    local partition = inputs.partition
    local members = inputs.members or {}
    local function characterOf(key, posted)
        local character = partition ~= nil and partition:GetCharacter(key) or nil
        local live = members[key]
        local level, class, roles
        if character ~= nil then
            level = (live and live.level) or character.level
            class = character.class
            roles = inputs.rolesOf and inputs.rolesOf(key) or nil
        end
        if posted then
            level = entry.level or level
            class = class or entry.classToken
        end
        if roles == nil then
            roles = inputs.classRoles and inputs.classRoles(class) or {}
        end
        return {
            key = key,
            name = nameIn(inputs, key, posted and entry.name or nil),
            whisper = (character and character.name) or (posted and entry.sender) or key,
            class = class,
            level = level,
            online = posted or (live ~= nil and live.online == true),
            roles = roles,
        }
    end
    local characters = { characterOf(entry.key, true) }
    local player = LfgUpFor.PlayerOf(entry, partition)
    local position
    if entry.alts and partition ~= nil and partition:GetCharacter(entry.key) ~= nil then
        local keys = partition:CharactersOf(player)
        for position = 1, #keys do
            if keys[position] ~= entry.key and partition:IsInGuild(keys[position]) then
                table.insert(characters, characterOf(keys[position], false))
            end
        end
    elseif entry.alts and inputs.altsOf ~= nil then
        local alts = inputs.altsOf(entry) or {}
        for position = 1, #alts do
            local alt = alts[position]
            table.insert(characters, { key = alt.key, name = alt.name, whisper = alt.whisper or alt.name,
                class = alt.class, level = alt.level, online = alt.online == true, roles = alt.roles or {} })
        end
    end
    return characters
end

-- inputs:
--   heard      the availabilities heard (LfgAvailability Heard:List), each
--              { key, player, name, sender, anything, dungeons, alts, note,
--              level, classToken, postedAt }
--   partition  the Fellowship store partition
--   members    live roster facts by key ({ online, level, name })
--   rolesOf    function(key) -> the roles that character plays, or nil
--   classRoles function(classToken) -> the roles a class can fill, for a
--              character the partition doesn't hold (a partner's)
--   listing    the leader's listing ({ kind, purpose = the dungeon's
--              name, minLevel, maxLevel, openRoles })
--   catalog    the DungeonCatalog, to read availabilities' dungeon ids
--   selfKey    the logged-in character's key
--   partyKeys  the keys of the characters in the player's party
--   display    optional function(name) -> the name as shown
--   altsOf     optional function(entry) -> the alts, each { key, name,
--              whisper?, class, level, roles, online? }, of a willing
--              player the partition doesn't hold (a stand-in's)
--   runners    optional LfgUpFor.Runners: those whose run covers the
--              listed dungeon come last, grayed, with runner = true and
--              hint = RUNNER_TEXT, and aren't counted
-- Returns nil for anything but a dungeon listing, else { title, count,
-- entries }, each entry { player, label (alias or main), key (the
-- character that posted), note, anything, best = the best-fit character,
-- role (its first lit role, or nil), level, grayed (no character fits),
-- characters }. Each character { key, name, whisper (the full name to
-- invite), class, level, online, inRange, roles = { { role, state = LIT
-- or DIMMED } }, state = LIT or GRAYED }:
-- the posting one first, then those that fit, then by name. Entries with a
-- character that fits come first, then those who named the dungeon, then
-- oldest post, then by label.
function LfgUpFor.Section(inputs)
    local listing = inputs.listing
    if type(listing) ~= "table" or listing.kind ~= "dungeon" then
        return nil
    end
    local partition = inputs.partition
    local function nameOf(key)
        return nameIn(inputs, key)
    end
    -- The players left out: the player's own, and the party's.
    local excluded = {}
    local function exclude(key)
        local character = key ~= nil and partition ~= nil and partition:GetCharacter(key) or nil
        excluded[character ~= nil and character.player or key or false] = true
    end
    exclude(inputs.selfKey)
    local index
    for index = 1, #(inputs.partyKeys or {}) do
        exclude(inputs.partyKeys[index])
    end
    local open = {}
    for index = 1, #(listing.openRoles or {}) do
        open[listing.openRoles[index]] = true
    end
    -- A character's line: its roles lit or dimmed, and it grayed when it's
    -- out of range or plays no open role.
    local function lineOf(line, roles)
        line.inRange = inRange(listing, line.level)
        line.roles = {}
        local lit = false
        local position
        for position = 1, #(roles or {}) do
            local state = open[roles[position]] and LfgUpFor.LIT or LfgUpFor.DIMMED
            lit = lit or state == LfgUpFor.LIT
            table.insert(line.roles, { role = roles[position], state = state })
        end
        line.state = (line.inRange and lit) and LfgUpFor.LIT or LfgUpFor.GRAYED
        return line
    end
    local entries = {}
    local seen = {}
    local heard = inputs.heard or {}
    for index = 1, #heard do
        local entry = heard[index]
        local player = LfgUpFor.PlayerOf(entry, partition)
        if not excluded[player] and not seen[player] then
            local characters = LfgUpFor.Characters(inputs, entry)
            local position
            for position = 1, #characters do
                characters[position] = lineOf(characters[position], characters[position].roles)
            end
            local posting = characters[1]
            table.sort(characters, function(a, b)
                if (a == posting) ~= (b == posting) then
                    return a == posting
                end
                if a.state ~= b.state then
                    return a.state == LfgUpFor.LIT
                end
                if a.name ~= b.name then
                    return a.name < b.name
                end
                return a.key < b.key
            end)
            local named = names(entry, listing.purpose, inputs.catalog)
            local anyInRange = false
            local best
            local position
            for position = 1, #characters do
                anyInRange = anyInRange or characters[position].inRange
                if best == nil and characters[position].state == LfgUpFor.LIT then
                    best = characters[position]
                end
            end
            if named or (entry.anything and anyInRange) then
                seen[player] = true
                local role
                local choice = best or posting
                for position = 1, #choice.roles do
                    if role == nil and choice.roles[position].state == LfgUpFor.LIT then
                        role = choice.roles[position].role
                    end
                end
                local profile = partition ~= nil and partition:GetPlayer(player) or nil
                table.insert(entries, {
                    player = player,
                    label = profile ~= nil and (profile.alias or nameOf(profile.main)) or posting.name,
                    key = entry.key,
                    note = entry.note,
                    anything = entry.anything == true,
                    named = named,
                    postedAt = entry.postedAt or 0,
                    best = choice,
                    role = role,
                    level = choice.level,
                    grayed = best == nil,
                    characters = characters,
                })
            end
        end
    end
    local count = #entries
    -- Runners whose run covers the listed dungeon: grayed, last, and not
    -- counted.
    local function covers(runner)
        local id
        for id in pairs(runner.covers) do
            local dungeon = inputs.catalog ~= nil and inputs.catalog:Get(id) or nil
            if dungeon ~= nil and dungeon.name == listing.purpose then
                return true
            end
        end
        return false
    end
    local runners = inputs.runners or {}
    for index = 1, #runners do
        local runner = runners[index]
        -- By the partition's player, as the player and their party are left out.
        local character = partition ~= nil and partition:GetCharacter(runner.key) or nil
        local player = character ~= nil and character.player or runner.player
        if covers(runner) and not excluded[player] and not seen[player] then
            seen[player] = true
            local best = { key = runner.key, name = runner.name, class = runner.class, level = runner.level,
                roles = {}, state = LfgUpFor.GRAYED }
            table.insert(entries, { player = player, label = runner.name, key = runner.key,
                note = nil, anything = false, named = false, postedAt = 0, best = best, role = nil,
                level = runner.level, grayed = true, runner = true, hint = LfgUpFor.RUNNER_TEXT, characters = {} })
        end
    end
    table.sort(entries, function(a, b)
        if (a.runner == true) ~= (b.runner == true) then
            return not a.runner
        end
        if a.grayed ~= b.grayed then
            return not a.grayed
        end
        if a.named ~= b.named then
            return a.named
        end
        if a.postedAt ~= b.postedAt then
            return a.postedAt < b.postedAt
        end
        if a.label ~= b.label then
            return a.label < b.label
        end
        return tostring(a.player) < tostring(b.player)
    end)
    return { title = LfgUpFor.Title(listing.purpose, count), count = count, entries = entries }
end

-- The players `section` (LfgUpFor.Section's, or nil) shows, as a set, for
-- leaving them out of Find guildmates' other rows.
function LfgUpFor.Players(section)
    local players = {}
    local index
    for index = 1, #(section and section.entries or {}) do
        players[section.entries[index].player] = true
    end
    return players
end
