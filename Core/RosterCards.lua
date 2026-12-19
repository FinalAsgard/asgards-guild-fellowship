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
-- CardStore (over partition:GetCards()); `selfKey`, when given, the
-- logged-in character, whose own waiting requests show on the stored
-- players (see Requests:Overlay).
function RosterCards.Create(partition, store, selfKey)
    return setmetatable({ partition = partition, store = store, selfKey = selfKey }, Roster)
end

function Roster:overlay()
    if self.selfKey ~= nil then
        addon.Requests.Create(self):Overlay(self.selfKey)
    end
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

-- The card for a profile edit: `kind` (CardRules' roles, discord,
-- discordAlias, location or bio) set to `value` by `author` at `now`, for
-- `key`'s player. The user's own player's goes in the logged-in
-- character's name; an officer's for a guildmate (not roles) goes on that
-- player's main. Roles are each character's own: `key`'s, when it's the
-- logged-in character or another this WoW account has logged in on
-- (partition:OwnCharacters) and both characters' account-mates cards list
-- each other, as guildmates require. Only an officer sets a Discord ID,
-- their own included. Returns the written card, or nil when `author` may
-- not make the edit.
function Roster:ProfileEdit(kind, key, value, author, now, isOfficer)
    if kind == addon.CardRules.KIND_DISCORD and not isOfficer(author) then
        return nil
    end
    if kind == addon.CardRules.KIND_ROLES and key ~= nil and key ~= author then
        if self.partition:GetCharacter(key) == nil or not self.partition:IsOwnCharacter(key)
            or not addon.RequestEngine.SameAccount(self.store, author, key)
        then
            return nil
        end
        return self.store:Write(kind, key, value, author, now)
    end
    local subject = author
    local own = self.partition:GetCharacter(author)
    local character = key and self.partition:GetCharacter(key)
    if key ~= nil and key ~= author and (own == nil or character == nil or own.player ~= character.player) then
        local player = character and self.partition:GetPlayer(character.player)
        if kind == addon.CardRules.KIND_ROLES or player == nil or not isOfficer(author) then
            return nil
        end
        subject = player.main
    end
    return self.store:Write(kind, subject, value, author, now)
end

-- Makes every stored character's profile what its cards say: each card's
-- value and stamp, and nothing where there's no card. Until this add-on
-- converted its own profile (Migration, when it archives v1's data), its
-- own characters' values without a card are kept for that conversion.
function Roster:ApplyProfiles()
    local rules = addon.CardRules
    local partition, store = self.partition, self.store
    local unconverted = {}
    if partition:GetV1Archive() == nil then
        local own = partition:OwnCharacters()
        local ownIndex
        for ownIndex = 1, #own do
            unconverted[own[ownIndex]] = true
        end
    end
    partition:EachCharacter(function(key)
        local card = store:Get(rules.KIND_ROLES, key)
        local roles = card and rules.RolesOf(card.v)
        if roles ~= nil then
            partition:SetRoles(key, roles, card.t, card.a)
        elseif not unconverted[key] then
            partition:ClearRoles(key)
        end
        local index
        for index = 1, #rules.TEXT_KINDS do
            local kind = rules.TEXT_KINDS[index]
            card = store:Get(kind, key)
            if card ~= nil then
                partition:SetProfileText(key, kind, card.v, card.t, card.a)
            elseif not unconverted[key] then
                partition:ClearProfileText(key, kind)
            end
        end
    end)
end

-- Each player's profile text, by identity, as it's stored now.
function Roster:ProfileTexts(projection)
    local texts = {}
    local identity
    for identity in pairs(projection.players) do
        texts[identity] = {}
    end
    local seen = {}
    self.partition:EachCharacter(function(key, character)
        local identity = projection.playerOf[key]
        if identity ~= nil and not seen[identity] then
            seen[identity] = true
            local index
            for index = 1, #addon.CardRules.TEXT_KINDS do
                local kind = addon.CardRules.TEXT_KINDS[index]
                texts[identity][kind] = self.partition:PlayerProfileText(character.player, kind) or ""
            end
        end
    end)
    return texts
end

-- The players the cards make of the stored characters.
function Roster:Project()
    return addon.RosterProjection.Project(self.store, addon.RosterProjection.CharactersOf(self.partition))
end

-- The author of the card behind `change` (see RosterProjection.Changes) to
-- the stored player `playerId`, or nil when no card made it (a stand-in
-- main shown in its place).
function Roster:authorOf(change, playerId)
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
    elseif rules.KINDS[entry.kind] ~= nil then
        -- The newest of its kind across the player's characters.
        local keys = self.partition:CharactersOf(playerId)
        local index
        for index = 1, #keys do
            local held = self.store:Get(entry.kind, keys[index])
            if held ~= nil and (card == nil or addon.CardStore.IsNewer(held, card)) then
                card = held
            end
        end
    end
    return card and card.a
end


-- Rebuilds the stored players from the cards, and logs each change to its
-- player at `at`, as made by its card's author (else `by`, a character
-- key), `via` "local" or "sync", passed on by `relay` (a name, for cards
-- heard from a guildmate). Returns the changes (see
-- RosterProjection.Changes).
function Roster:Rebuild(by, at, via, relay)
    if addon.PerfCounters ~= nil then
        addon.PerfCounters.Bump("rosterRebuilds")
    end
    local before = self:CurrentProjection()
    local textsBefore = self:ProfileTexts(before)
    local after = self:Project()
    local assigned = self.partition:ApplyRoster(after)
    self:ApplyProfiles()
    self:overlay()
    local changes = addon.RosterProjection.Changes(before, after)
    -- A player's Discord, location or bio that changed.
    local textsAfter = self:ProfileTexts(after)
    local identities = {}
    local identity
    for identity in pairs(textsAfter) do
        if textsBefore[identity] ~= nil then
            table.insert(identities, identity)
        end
    end
    table.sort(identities)
    local index, kindIndex
    for index = 1, #identities do
        identity = identities[index]
        for kindIndex = 1, #addon.CardRules.TEXT_KINDS do
            local kind = addon.CardRules.TEXT_KINDS[kindIndex]
            local was, now = textsBefore[identity][kind], textsAfter[identity][kind]
            if was ~= now then
                table.insert(changes, { identity = identity, entry = { kind = kind, from = was, to = now } })
            end
        end
    end
    for index = 1, #changes do
        local entry = changes[index].entry
        local playerId = assigned[changes[index].identity]
        entry.at, entry.by, entry.via, entry.relay = at, self:authorOf(changes[index], playerId) or by, via, relay
        self.partition:LogChange(playerId, entry)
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
    self:ApplyProfiles()
    self:overlay()
end
