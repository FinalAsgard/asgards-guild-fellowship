local _, addon = ...

-- Crowd-sourced Discord verification. Every guildmate's add-on watches
-- guild chat; a line the Discord bridge posted (DiscordBridge) is a
-- sighting of the player it came from, found by these rules:
--   1. a member ID already anchored to a player (a CardRules "dmember"
--      card) goes to that player, whichever character was last online;
--   2. a new member ID goes to the linked character's player, else to the
--      player whose Discord ID matches the one the bridge sent; else
--      nothing is recorded;
--   3. an anchored member seen on a character of another player: that
--      character is linked to the member's player when it's alone in its
--      own, else officers get a merge offer (see Offers);
--   4. a bridged Discord ID that differs from the anchored player's
--      replaces it (logged in the Guild Log by the officer's add-on that
--      applies it);
--   5. a bridged Discord ID another player holds: officers get a merge
--      offer;
--   6. the bridge never changes a main, and never splits anyone.
-- A split marker ("Different people") blocks rules 3 and 5 for its member
-- and character. Rules 3 to 6 are applied by officers' add-ons (see
-- RequestEngine's bridge requests).
-- A line from the fallback (no member ID) only tags chat: it's no proof.
--
-- A sighting writes, on the player's main:
--   * "dfirst" when the player isn't verified yet in this add-on's data
--     (the earliest card wins, so every add-on settles on the first);
--   * "dseen" when it isn't verified yet, or was last seen more than a day
--     ago, so no add-on writes more than one a day per player;
--   * a bridge request (RequestEngine) when the member isn't anchored yet,
--     its anchored player's Discord ID differs, or the linked character
--     belongs to another player: an officer's add-on anchors it and locks
--     the Discord ID, or links the character, or offers a merge. The same request is never asked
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

-- Whether `card`, a sighting about a character, was reset by a split (a
-- "dreset" card on that character at or after its time).
function Sightings:reset(card)
    local reset = self.store:Get(addon.CardRules.KIND_DISCORD_RESET, card.s)
    return reset ~= nil and reset.v == "1" and reset.t >= card.t
end

-- The newest (or, with `earliest`, the earliest) card of `kind` about any
-- of player `playerId`'s characters, or nil. A cleared member card ("")
-- doesn't count, nor a sighting a split reset.
function Sightings:playerCard(kind, playerId, earliest)
    local rules = addon.CardRules
    local keys = self.partition:CharactersOf(playerId)
    local found
    local index
    for index = 1, #keys do
        local card = self.store:Get(kind, keys[index])
        if card ~= nil and not (kind == rules.KIND_DISCORD_MEMBER and card.v == "")
            and not ((kind == rules.KIND_DISCORD_FIRST or kind == rules.KIND_DISCORD_SEEN) and self:reset(card))
        then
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

-- Each member ID's newest member card: member ID -> card, from one walk
-- of the member cards.
function Sightings:newestMembers()
    local newest = {}
    self.store:Each(addon.CardRules.KIND_DISCORD_MEMBER, function(card)
        local held = newest[card.v]
        if held == nil or addon.CardStore.IsNewer(card, held) then
            newest[card.v] = card
        end
    end)
    return newest
end

-- The player of member ID `memberId`'s newest card in `newest` (see
-- newestMembers), or nil.
function Sightings:anchoredIn(newest, memberId)
    if type(memberId) ~= "string" or memberId == "" then
        return nil
    end
    local card = newest[memberId]
    local character = card and self.partition:GetCharacter(card.s)
    return character and character.player or nil
end

-- The player member ID `memberId` is anchored to, or nil: the player of the
-- newest member card naming it.
function Sightings:AnchoredPlayer(memberId)
    if type(memberId) ~= "string" or memberId == "" then
        return nil
    end
    -- One ID: a walk without building the whole table (see newestMembers).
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
    -- Seen again after a split reset its first sighting (which, the earliest
    -- winning, can't be written anew): verified since that sighting.
    return {
        verified = first ~= nil or last ~= nil,
        first = first or last,
        last = last or first,
        memberId = memberId,
        locked = memberId ~= nil,
    }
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
-- the rules above). A line naming no linked character is no sighting: it
-- verifies nobody and anchors nobody, but a member already anchored still
-- gets its Discord ID brought up to date. Returns the written cards.
function Sightings:Observe(bridged, reporter, now)
    local rules, engine = addon.CardRules, addon.RequestEngine
    local written = {}
    if bridged == nil then
        return written
    end
    -- "Discord linked to Battle.net": a line naming no linked character
    -- (no Battle.net link) is no sighting.
    local linkless = bridged.linkedName == nil and bridged.linkedGuid == nil
    local playerId, target, anchored = self:Resolve(bridged)
    local player = playerId and self.partition:GetPlayer(playerId)
    if player == nil or type(reporter) ~= "string" or type(now) ~= "number" or (linkless and not anchored) then
        return written
    end
    local key = bridged.linkedName and self.normalizer and self.normalizer:Key(bridged.linkedName)
    local linked = key and self.partition:GetCharacter(key) and key or ""
    -- A linkless line only brings the anchored member's Discord ID up to
    -- date, below.
    if not linkless then
        local verification = self:Verification(playerId)
        if not verification.verified then
            table.insert(written, self.store:Write(rules.KIND_DISCORD_FIRST, player.main, linked, reporter, now))
        end
        if not verification.verified or verification.last == nil
            or now - verification.last.at >= DiscordSightings.DAY
        then
            table.insert(written, self.store:Write(rules.KIND_DISCORD_SEEN, player.main, linked, reporter, now))
        end
    end
    local discordId = self.partition:PlayerProfileText(playerId, "discord") or ""
    local elsewhere = anchored and linked ~= "" and self.partition:GetCharacter(linked).player ~= playerId
    if not anchored or discordId ~= bridged.discordId or elsewhere then
        if elsewhere then
            target = linked
        end
        local subject = engine.SubjectOf(reporter, engine.WHAT_BRIDGE, bridged.memberId)
        local value = engine.ValueOf(target or player.main, bridged.discordId)
        local held = self.store:Get(rules.KIND_REQUEST, subject)
        -- Asked again when answered while the ID still differs: an officer's
        -- newer ID may have outdated it.
        if held == nil or held.v ~= value
            or (discordId ~= bridged.discordId and not engine.IsWaiting(self.store, held))
        then
            table.insert(written, self.store:Write(rules.KIND_REQUEST, subject, value, reporter, now))
        end
    end
    return written
end

-- The merge offers waiting for an officer, newest first: each "doffer"
-- card whose member is anchored, whose character's player isn't the
-- member's (still, after any merge), with no split marker for the pair,
-- and, for an "id" offer, whose player still has that Discord ID:
--   { subject, kind ("char" or "id"), memberId, key (the character), from
--     (its player), into (the member's player), discordId, reporter, at }
function Sightings:Offers()
    local rules, engine = addon.CardRules, addon.RequestEngine
    local offers = {}
    -- Built once for every offer: a walk of the member cards per offer
    -- grows with offers x members.
    local newest
    self.store:Each(rules.KIND_DISCORD_OFFER, function(card)
        local kind, reporter, discordId = engine.ParseOffer(card.v)
        local memberId, key = string.match(card.s, "^([^|]+)|(.+)$")
        if kind == nil or memberId == nil or self.store:Value(rules.KIND_DISCORD_SPLIT, card.s) == "1" then
            return
        end
        newest = newest or self:newestMembers()
        local into = self:anchoredIn(newest, memberId)
        local character = self.partition:GetCharacter(key)
        local from = character and character.player
        if into == nil or from == nil or from == into or self.partition:GetPlayer(from) == nil then
            return
        end
        if kind == "id" then
            local held = self.partition:PlayerProfileText(from, "discord") or ""
            if string.lower(string.match(held, "^%s*(.-)%s*$")) ~= string.lower(discordId) then
                return
            end
        end
        table.insert(offers, { subject = card.s, kind = kind, memberId = memberId, key = key, from = from,
            into = into, discordId = discordId, reporter = reporter, at = card.t })
    end)
    table.sort(offers, function(a, b)
        if a.at ~= b.at then
            return a.at > b.at
        end
        return a.subject < b.subject
    end)
    return offers
end

-- An offer (see Offers) as the Roster's Review tab shows it (board D3):
-- { head, body, seen, action }. `name(key)` names a character, and
-- `formatTime(at)` writes when it was seen.
function Sightings:OfferText(offer, name, formatTime)
    local partition = self.partition
    local function label(playerId)
        local player = partition:GetPlayer(playerId)
        return player and (player.alias or name(player.main)) or "?"
    end
    local function characters(playerId)
        local names = {}
        local keys = partition:CharactersOf(playerId)
        local index
        for index = 1, #keys do
            table.insert(names, name(keys[index]))
        end
        return table.concat(names, ", ")
    end
    local from, into = label(offer.from), label(offer.into)
    local view = {
        seen = "Seen by " .. name(offer.reporter) .. " · " .. formatTime(offer.at),
        action = "Merge " .. from .. " into " .. into,
    }
    if offer.kind == "char" then
        view.head = offer.discordId .. " talked from Discord on " .. name(offer.key)
        view.body = name(offer.key) .. " belongs to " .. from .. " (" .. characters(offer.from) .. "), but this "
            .. "Discord member is " .. into .. ". Same Battle.net account, so probably the same person."
    else
        view.head = offer.discordId .. " is the Discord ID of two players"
        view.body = "The bridge says " .. offer.discordId .. " is " .. into .. " (" .. characters(offer.into)
            .. "), and an officer typed " .. offer.discordId .. " on " .. from .. " too."
    end
    return view
end

-- The split marker card for an offer's member and character ("Different
-- people"): `officer` writes it at `now`, so the bridge never links or
-- offers that pair again. Returns the card.
function Sightings:Separate(offer, officer, now)
    return self.store:Write(addon.CardRules.KIND_DISCORD_SPLIT, offer.subject, "1", officer, now)
end

-- What splitting `key` off its player (Detach) means for the Discord
-- bridge, asked before the split: { key, memberId, discordId, playerSide }
-- where `playerSide` lists the player's other characters, its main first;
-- or nil when the player has no member anchored (or nothing to split).
function Sightings:SplitChoice(key)
    local character = self.partition:GetCharacter(key)
    local playerId = character and character.player
    local verification = playerId and self:Verification(playerId)
    if verification == nil or verification.memberId == nil then
        return nil
    end
    local playerSide = {}
    local keys = self.partition:CharactersOf(playerId)
    local index
    for index = 1, #keys do
        if keys[index] ~= key then
            table.insert(playerSide, keys[index])
        end
    end
    if playerSide[1] == nil then
        return nil
    end
    return {
        key = key,
        memberId = verification.memberId,
        discordId = self.partition:PlayerProfileText(playerId, "discord") or verification.memberId,
        playerSide = playerSide,
    }
end

-- After officer `officer` split `choice.key` off its player (Detach) at
-- `now`, `choice` being SplitChoice's from before the split: the cards
-- that settle it (board D4). A split marker for the member and the
-- character, so the bridge never links them again; and the side `keep`
-- names ("player": the player's other characters; "character": the one
-- split off, now its own player) keeps the member anchor, the locked
-- Discord ID and the verification. The other side's are cleared (its
-- sightings reset), and the keeper gets them on its main, the sightings
-- with their own times and reporters. Every split writes the losers' resets
-- anew, and clears any reset on the keeper's main. Returns the written cards.
function Sightings:Split(choice, keep, officer, now)
    local key, memberId = choice.key, choice.memberId
    local rules, engine = addon.CardRules, addon.RequestEngine
    local store = self.store
    local written = {}
    local function write(kind, subject, value)
        if store:Value(kind, subject) ~= value then
            table.insert(written, store:Write(kind, subject, value, officer, now))
        end
    end
    write(rules.KIND_DISCORD_SPLIT, engine.PairSubject(memberId, key), "1")
    local playerSide = choice.playerSide
    local index
    local keeperMain, losers = key, playerSide
    if keep == "player" then
        keeperMain, losers = playerSide[1], { key }
    end
    if keeperMain == nil then
        return written
    end
    -- Either character of the pair seen with the member stays split off.
    for index = 1, #losers do
        write(rules.KIND_DISCORD_SPLIT, engine.PairSubject(memberId, losers[index]), "1")
    end
    -- An earlier split's reset would hide the sightings it gets back.
    if store:Value(rules.KIND_DISCORD_RESET, keeperMain) == "1" then
        write(rules.KIND_DISCORD_RESET, keeperMain, "")
    end
    -- The locked Discord ID, as the whole player had it.
    local discordId
    local newest
    local all = { key }
    for index = 1, #playerSide do
        table.insert(all, playerSide[index])
    end
    for index = 1, #all do
        local card = store:Get(rules.KIND_DISCORD, all[index])
        if card ~= nil and (newest == nil or addon.CardStore.IsNewer(card, newest)) then
            newest = card
        end
    end
    discordId = newest and newest.v or ""
    for index = 1, #losers do
        local loser = losers[index]
        local memberCard = store:Get(rules.KIND_DISCORD_MEMBER, loser)
        if memberCard ~= nil and memberCard.v ~= "" then
            write(rules.KIND_DISCORD_MEMBER, loser, "")
        end
        local idCard = store:Get(rules.KIND_DISCORD, loser)
        if idCard ~= nil and idCard.v ~= "" then
            write(rules.KIND_DISCORD, loser, "")
        end
        -- Its sightings go to the keeper, as they were, and stop counting here.
        local _, kind
        for _, kind in ipairs({ rules.KIND_DISCORD_FIRST, rules.KIND_DISCORD_SEEN }) do
            local card = store:Get(kind, loser)
            if card ~= nil and not self:reset(card) then
                local copy = { k = kind, s = keeperMain, v = card.v, t = card.t, a = officer, g = now,
                    d = addon.CardStore.FirstAuthor(card) }
                if store:Merge(copy) then
                    table.insert(written, copy)
                end
            end
        end
        -- Always, and stamped now: sightings still on their way, or seen
        -- since an earlier split, stop counting too.
        table.insert(written, store:Write(rules.KIND_DISCORD_RESET, loser, "1", officer, now))
    end
    write(rules.KIND_DISCORD_MEMBER, keeperMain, memberId)
    if discordId ~= "" then
        write(rules.KIND_DISCORD, keeperMain, discordId)
    end
    return written
end
