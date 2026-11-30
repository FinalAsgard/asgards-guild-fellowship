local _, addon = ...

-- Turns the roster's cards (CardRules' tier 1) into players. The roster is
-- built from cards alone, so any two add-ons holding the same cards show
-- the same players:
--   * a character's player is its belongs card's identity; with no card it
--     is its own player, whose identity is its own key;
--   * a player's main is its main card's character, while that character
--     is one of the player's and in the guild;
--   * its alias is its alias card's, and it's declared while its declared
--     card names the main.
--
-- When the main card names nobody usable (no card, a character that moved
-- to another player, or one out of the guild), a stand-in is shown instead:
-- the identity's own character while it's in the guild, else the
-- highest-level one in the guild (ties by key). The stand-in is for
-- display only and never written into a card.
--
-- Pure: the cards and what this add-on knows of each character are passed
-- in. Only characters this add-on knows are shown; cards about the others
-- are kept, unused, until it meets them.
local RosterProjection = {}
addon.RosterProjection = RosterProjection

-- The identity of `key`'s player, by the cards in `store`.
function RosterProjection.IdentityOf(store, key)
    local identity = store:Value(addon.CardRules.KIND_BELONGS, key)
    if identity == nil or identity == "" then
        return key
    end
    return identity
end

local function better(characters, first, second)
    local a, b = characters[first], characters[second]
    if (a.level or 0) ~= (b.level or 0) then
        return (a.level or 0) > (b.level or 0)
    end
    return first < second
end

local function chooseMain(player, characters)
    local members = {}
    local index
    for index = 1, #player.characters do
        members[player.characters[index]] = true
    end
    local function usable(key)
        return key ~= nil and members[key] and characters[key].inGuild == true
    end
    if usable(player.mainCard) then
        return player.mainCard
    end
    if usable(player.identity) then
        return player.identity
    end
    local best
    for index = 1, #player.characters do
        local key = player.characters[index]
        if characters[key].inGuild == true and (best == nil or better(characters, key, best)) then
            best = key
        end
    end
    if best ~= nil then
        return best
    end
    -- Nobody is in the guild: the main card's, else the identity's own,
    -- else the first.
    if player.mainCard ~= nil and members[player.mainCard] then
        return player.mainCard
    end
    if members[player.identity] then
        return player.identity
    end
    return player.characters[1]
end

-- The players `store`'s cards make of `characters` (key -> { inGuild,
-- level }):
--   { players = { [identity] = { identity, characters = { key, ... } (main
--       first, then by key), main, mainCard?, alias?, declared } },
--     playerOf = { [key] = identity } }
function RosterProjection.Project(store, characters)
    local rules = addon.CardRules
    local players, playerOf = {}, {}
    local key
    for key in pairs(characters) do
        local identity = RosterProjection.IdentityOf(store, key)
        playerOf[key] = identity
        local player = players[identity]
        if player == nil then
            player = { identity = identity, characters = {} }
            players[identity] = player
        end
        table.insert(player.characters, key)
    end
    local identity, player
    for identity, player in pairs(players) do
        table.sort(player.characters)
        local mainCard = store:Value(rules.KIND_MAIN, identity)
        player.mainCard = mainCard ~= "" and mainCard or nil
        player.main = chooseMain(player, characters)
        local alias = store:Value(rules.KIND_ALIAS, identity)
        player.alias = alias ~= "" and alias or nil
        player.declared = store:Value(rules.KIND_DECLARED, identity) == player.main
        local main = player.main
        table.sort(player.characters, function(first, second)
            if (first == main) ~= (second == main) then
                return first == main
            end
            return first < second
        end)
    end
    return { players = players, playerOf = playerOf }
end

-- What changed between two projections, for the players' Logs: a list of
-- { identity, entry }, where entry is a FellowshipStore LogChange entry
-- without its time and author. "joined" and "left" for a character that
-- moved, "main" and "alias" for a player whose value changed.
function RosterProjection.Changes(before, after)
    local changes = {}
    local keys = {}
    local key
    for key in pairs(after.playerOf) do
        table.insert(keys, key)
    end
    table.sort(keys)
    local index
    for index = 1, #keys do
        key = keys[index]
        local was, now = before.playerOf[key], after.playerOf[key]
        if was ~= nil and was ~= now then
            local from = before.players[was]
            table.insert(changes, { identity = now, entry = {
                kind = "joined", character = key, from = from and from.main,
            } })
            if after.players[was] ~= nil then
                table.insert(changes, { identity = was, entry = {
                    kind = "left", character = key, to = after.players[now].main,
                } })
            end
        end
    end
    local identities = {}
    local identity
    for identity in pairs(after.players) do
        if before.players[identity] ~= nil then
            table.insert(identities, identity)
        end
    end
    table.sort(identities)
    for index = 1, #identities do
        identity = identities[index]
        local was, now = before.players[identity], after.players[identity]
        if was.main ~= now.main then
            table.insert(changes, { identity = identity, entry = { kind = "main", from = was.main, to = now.main } })
        end
        if (was.alias or "") ~= (now.alias or "") then
            table.insert(changes, { identity = identity, entry = {
                kind = "alias", from = was.alias or "", to = now.alias or "",
            } })
        end
    end
    return changes
end

-- What this add-on knows of each character in `partition` (a
-- FellowshipStore partition), for Project.
function RosterProjection.CharactersOf(partition)
    local characters = {}
    partition:EachCharacter(function(key, character)
        characters[key] = { inGuild = character.departed == nil, level = character.level }
    end)
    return characters
end
