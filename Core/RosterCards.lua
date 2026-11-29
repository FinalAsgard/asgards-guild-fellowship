local _, addon = ...

-- The roster on cards, for one guild: an officer's roster edits become
-- cards (CardStore, CardRules' tier 1), and the stored players (a
-- FellowshipStore partition, now a cache) are rebuilt from the cards
-- (RosterProjection), with each change logged to its player.
--
-- Each edit is one card:
--   Link as alt of… / Merge into player…  belongs: the character joins the player
--   Split off as own player               belongs: the character gets a new identity
--   Make this the main                    main: the player's main
--   Set alias…                            alias: the player's alias
--   Declare as my main                    declared: the main the player declared
-- None of them writes a value it didn't choose: the main shown while a
-- player's main is out of the guild is never written.
--
-- Pure: the guild's partition and cards, and the clock, are passed in.
local RosterCards = {
    OPERATION_LINK = "SetMainPlayer",
    OPERATION_MAIN = "MakeMain",
    OPERATION_SPLIT = "Detach",
    OPERATION_ALIAS = "SetAlias",
    OPERATION_DECLARED = "SetDeclared",
}
addon.RosterCards = RosterCards

local Roster = {}
Roster.__index = Roster

-- `partition` is the guild's FellowshipStore partition; `store` its
-- CardStore (over partition:GetCards()).
function RosterCards.Create(partition, store)
    return setmetatable({ partition = partition, store = store }, Roster)
end

-- The identity of the stored player `playerId`: its own, else (before any
-- card names it) its main's.
function Roster:IdentityOfPlayer(playerId)
    local player = self.partition:GetPlayer(playerId)
    if player == nil then
        return nil
    end
    return player.identity or addon.RosterProjection.IdentityOf(self.store, player.main)
end

-- The cards for an officer's roster edit, `operation` (a RosterController
-- operation) on character `key`, written by `author` at `now`, once the
-- edit was made to the stored players. Returns the written cards (empty
-- when the edit isn't one of the roster's).
function Roster:Edit(operation, key, argument, author, now)
    local rules = addon.CardRules
    local identity = addon.RosterProjection.IdentityOf(self.store, key)
    local card
    if operation == RosterCards.OPERATION_LINK then
        local target = self:IdentityOfPlayer(argument)
        if target ~= nil and target ~= identity then
            card = self.store:Write(rules.KIND_BELONGS, key, target, author, now)
        end
    elseif operation == RosterCards.OPERATION_SPLIT then
        -- Never an identity used before, whose old alias or main would come
        -- back with it; two add-ons splitting the same character in the same
        -- second still settle on one.
        card = self.store:Write(rules.KIND_BELONGS, key, key .. "#" .. now, author, now)
    elseif operation == RosterCards.OPERATION_MAIN then
        card = self.store:Write(rules.KIND_MAIN, identity, key, author, now)
    elseif operation == RosterCards.OPERATION_ALIAS then
        local player = self.partition:GetCharacter(key)
        player = player and self.partition:GetPlayer(player.player)
        card = self.store:Write(rules.KIND_ALIAS, identity, player and player.alias or "", author, now)
    elseif operation == RosterCards.OPERATION_DECLARED then
        card = self.store:Write(rules.KIND_DECLARED, identity, argument == true and key or "", author, now)
    end
    return { card }
end

-- The players the cards make of the stored characters.
function Roster:Project()
    return addon.RosterProjection.Project(self.store, addon.RosterProjection.CharactersOf(self.partition))
end

-- The author of the card behind `change` (see RosterProjection.Changes),
-- or nil when no card made it (a stand-in main shown in its place).
function Roster:authorOf(change)
    local rules = addon.CardRules
    local entry = change.entry
    local card
    if entry.kind == "joined" or entry.kind == "left" then
        card = self.store:Get(rules.KIND_BELONGS, entry.character)
    elseif entry.kind == "main" then
        card = self.store:Get(rules.KIND_MAIN, change.identity)
        if card ~= nil and card.v ~= entry.to then
            card = nil
        end
    elseif entry.kind == "alias" then
        card = self.store:Get(rules.KIND_ALIAS, change.identity)
    end
    return card and card.a
end

-- Rebuilds the stored players from the cards, and logs each change to its
-- player at `at`, as made by its card's author (else `by`, a character
-- key), `via` "local" or "sync", passed on by `relay` (a name, for cards
-- heard from a guildmate). Returns the changes (see
-- RosterProjection.Changes).
function Roster:Rebuild(by, at, via, relay)
    local before = self:CurrentProjection()
    local after = self:Project()
    local assigned = self.partition:ApplyRoster(after)
    local changes = addon.RosterProjection.Changes(before, after)
    local index
    for index = 1, #changes do
        local entry = changes[index].entry
        entry.at, entry.by, entry.via, entry.relay = at, self:authorOf(changes[index]) or by, via, relay
        self.partition:LogChange(assigned[changes[index].identity], entry)
    end
    return changes
end

-- The stored players as they are now, in a projection's shape.
function Roster:CurrentProjection()
    local players, playerOf = {}, {}
    self.partition:EachCharacter(function(key, character)
        local player = self.partition:GetPlayer(character.player)
        -- Not yet rebuilt from cards: its main stands for it, as before the
        -- cards just merged.
        local identity = player and (player.identity or player.main) or key
        playerOf[key] = identity
        if players[identity] == nil and player ~= nil then
            players[identity] = { identity = identity, main = player.main, alias = player.alias }
        end
    end)
    return { players = players, playerOf = playerOf }
end

-- Whether the guild's players are built from cards yet: once its official
-- roster was published (an origin card, see Migration). Until then the
-- stored players stay as they are, and cards are only collected.
function Roster:Active()
    return self.store:Holds({ addon.CardRules.KIND_ORIGIN })
end

-- Puts the stored players back to what the cards say, logging nothing:
-- after something other than a card (a roster scan reading guild notes,
-- or v1 sync) changed them.
function Roster:Restore()
    self.partition:ApplyRoster(self:Project())
end
