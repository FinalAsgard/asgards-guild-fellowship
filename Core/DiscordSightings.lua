local _, addon = ...

-- Crowd-sourced Discord verification. Every guildmate's add-on watches
-- guild chat; a line the Discord bridge posted (DiscordBridge) is a
-- sighting of the player it came from, found by these rules:
--   1. a member ID already anchored to a player (a CardRules "dmember"
--      card) goes to that player, whichever character was last online;
--   2. a new member ID goes to the linked character's player, else to the
--      player whose Discord ID matches the one the bridge sent; else
--      nothing is recorded;
--   4. a bridged Discord ID that differs from the anchored player's
--      replaces it (logged in the Guild Log by the officer's add-on that
--      applies it).
-- A line from the fallback (no member ID) only tags chat: it's no proof.
--
-- A sighting writes, on the player's main:
--   * "dfirst" when the player isn't verified yet in this add-on's data
--     (the earliest card wins, so every add-on settles on the first);
--   * "dseen" when it isn't verified yet, or was last seen more than a day
--     ago, so no add-on writes more than one a day per player;
--   * a bridge request (RequestEngine) when the member isn't anchored yet,
--     or its anchored player's Discord ID differs: an officer's add-on
--     anchors it and locks the Discord ID. The same request is never asked
--     twice, so a line seen again while it waits sends nothing.
-- Verification never expires. No per-reporter history is kept.
--
-- Pure: works on the guild's RosterCards (its cards and stored players).
local DiscordSightings = {
    DAY = 86400,
}
addon.DiscordSightings = DiscordSightings

local Sightings = {}
Sightings.__index = Sightings

-- `roster` is the guild's RosterCards; `options.normalizer` turns a
-- character name from the bridge into a key.
function DiscordSightings.Create(roster, options)
    options = options or {}
    return setmetatable({
        roster = roster,
        store = roster.store,
        partition = roster.partition,
        normalizer = options.normalizer,
    }, Sightings)
end

-- Whether card `a` came before card `b`: the earlier time, then the lesser
-- author (how CardStore settles "dfirst").
local function earlier(a, b)
    if a.t ~= b.t then
        return a.t < b.t
    end
    return addon.CardStore.FirstAuthor(a) < addon.CardStore.FirstAuthor(b)
end

-- The newest (or, with `earliest`, the earliest) card of `kind` about any
-- of player `playerId`'s characters, or nil. A cleared member card ("")
-- doesn't count.
function Sightings:playerCard(kind, playerId, earliest)
    local keys = self.partition:CharactersOf(playerId)
    local found
    local index
    for index = 1, #keys do
        local card = self.store:Get(kind, keys[index])
        if card ~= nil and not (kind == addon.CardRules.KIND_DISCORD_MEMBER and card.v == "") then
            local better
            if earliest then
                better = found == nil or earlier(card, found)
            else
                better = found == nil or addon.CardStore.IsNewer(card, found)
            end
            if better then
                found = card
            end
        end
    end
    return found
end

-- The player member ID `memberId` is anchored to, or nil: the player of the
-- newest member card naming it.
function Sightings:AnchoredPlayer(memberId)
    if type(memberId) ~= "string" or memberId == "" then
        return nil
    end
    local newest
    self.store:Each(addon.CardRules.KIND_DISCORD_MEMBER, function(card)
        if card.v == memberId and (newest == nil or addon.CardStore.IsNewer(card, newest)) then
            newest = card
        end
    end)
    local character = newest and self.partition:GetCharacter(newest.s)
    return character and character.player or nil
end

-- Player `playerId`'s Discord verification, as this add-on's data has it:
--   { verified, first = { at, by, linked }?, last = { at, by, linked }?,
--     memberId?, locked }
-- `at` is when, `by` the reporter's key and `linked` the linked
-- character's key (nil when unknown). The Discord ID is locked while a
-- member is anchored to the player.
function Sightings:Verification(playerId)
    local rules = addon.CardRules
    local function sighting(card)
        if card == nil then
            return nil
        end
        return { at = card.t, by = addon.CardStore.FirstAuthor(card), linked = card.v ~= "" and card.v or nil }
    end
    local first = sighting(self:playerCard(rules.KIND_DISCORD_FIRST, playerId, true))
    local last = sighting(self:playerCard(rules.KIND_DISCORD_SEEN, playerId))
    local member = self:playerCard(rules.KIND_DISCORD_MEMBER, playerId)
    local memberId = member and member.v ~= "" and member.v or nil
    return {
        verified = first ~= nil,
        first = first,
        last = last or first,
        memberId = memberId,
        locked = memberId ~= nil,
    }
end

-- The hover of a verified player's Discord mark (board D7): "Verified on
-- Discord · since <first verified>", or nil when `verification` (see
-- Verification) isn't verified. `formatDate(at)` writes a date.
function DiscordSightings.MarkHint(verification, formatDate)
    if verification == nil or not verification.verified then
        return nil
    end
    local first = verification.first
    return "Verified on Discord" .. (first and (" · since " .. formatDate(first.at)) or "")
end

-- The player a bridged line (DiscordBridge.Classify) is a sighting of, and
-- the character to anchor its member to when it isn't anchored yet:
-- `playerId, target, anchored`. Nil for a fallback line or one nobody can
-- be found for.
function Sightings:Resolve(bridged)
    if bridged == nil or bridged.memberId == nil then
        return nil
    end
    local anchored = self:AnchoredPlayer(bridged.memberId)
    if anchored ~= nil and self.partition:GetPlayer(anchored) ~= nil then
        return anchored, nil, true
    end
    local key = bridged.linkedName and self.normalizer and self.normalizer:Key(bridged.linkedName)
    local character = key and self.partition:GetCharacter(key)
    if character ~= nil then
        return character.player, key, false
    end
    local service = addon.PlayerService.Create(self.partition, { normalizer = self.normalizer })
    local playerId = service:PlayerWithDiscordId(bridged.discordId)
    local player = playerId and self.partition:GetPlayer(playerId)
    if player == nil then
        return nil
    end
    return playerId, player.main, false
end

-- `reporter` (this add-on's character) saw bridged line `bridged` at
-- `now`: writes the sighting cards and the bridge request it calls for (see
-- the rules above). Returns the written cards.
function Sightings:Observe(bridged, reporter, now)
    local rules, engine = addon.CardRules, addon.RequestEngine
    local written = {}
    local playerId, target, anchored = self:Resolve(bridged)
    local player = playerId and self.partition:GetPlayer(playerId)
    if player == nil or type(reporter) ~= "string" or type(now) ~= "number" then
        return written
    end
    local key = bridged.linkedName and self.normalizer and self.normalizer:Key(bridged.linkedName)
    local linked = key and self.partition:GetCharacter(key) and key or ""
    local verification = self:Verification(playerId)
    if not verification.verified then
        table.insert(written, self.store:Write(rules.KIND_DISCORD_FIRST, player.main, linked, reporter, now))
    end
    if not verification.verified or verification.last == nil or now - verification.last.at >= DiscordSightings.DAY
    then
        table.insert(written, self.store:Write(rules.KIND_DISCORD_SEEN, player.main, linked, reporter, now))
    end
    local discordId = self.partition:PlayerProfileText(playerId, "discord") or ""
    if not anchored or discordId ~= bridged.discordId then
        local subject = engine.SubjectOf(reporter, engine.WHAT_BRIDGE, bridged.memberId)
        local value = engine.ValueOf(target or player.main, bridged.discordId)
        local held = self.store:Get(rules.KIND_REQUEST, subject)
        if held == nil or held.v ~= value then
            table.insert(written, self.store:Write(rules.KIND_REQUEST, subject, value, reporter, now))
        end
    end
    return written
end
