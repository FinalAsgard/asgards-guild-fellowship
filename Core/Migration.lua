local _, addon = ...

-- Moving a guild onto guild sync v2, with nothing to do by hand.
--
-- The official roster: the first officer's add-on to catch up with the
-- guild (CardSync) and find no origin card writes one, and converts its
-- roster into official cards, each stamped CONVERTED_TIME (older than any
-- real edit, so every edit made since launch wins over them):
--   * every character in a player with others belongs to that player,
--     whose identity is its main's key;
--   * a player's alias, and its main when declared;
--   * a "skipped" receipt for every request in every guild note as it reads
--     then (NoteInbox), so only notes changed after launch are requests.
-- When two officers publish at nearly the same moment, the earliest origin
-- wins, then the lesser author (CardStore.EARLIEST_WINS). Converted cards
-- count only from the winning origin's author (CardRules), and an add-on
-- that comes to hold a winning origin drops the converted cards of any
-- other author, so rosters are never mixed.
--
-- Every add-on, officer or member, once caught up the first time:
--   * converts its own characters' roles, Discord, location and bio (the
--     ones they set themselves), stamped CONVERTED_TIME;
--   * archives v1's own data (FellowshipStore's ArchiveV1): kept, unused.
--
-- Pure: the guild's partition and cards, and the clock, are passed in.
local Migration = {
    -- The origin's value: the protocol it published.
    ORIGIN_VALUE = "v2",
}
addon.Migration = Migration

local Run = {}
Run.__index = Run

-- `roster` is the guild's RosterCards; `options.isOfficer(key)` the officer
-- rule, `options.now()` the server time, and, optionally,
-- `options.notes()` -> every member's guild note (key -> text) with
-- `options.inbox` its NoteInbox: every request in them as they read when
-- the official roster is published is skipped, never applied.
function Migration.Create(roster, options)
    return setmetatable({
        roster = roster,
        partition = roster.partition,
        store = roster.store,
        isOfficer = options.isOfficer,
        now = options.now,
        notes = options.notes,
        inbox = options.inbox,
    }, Run)
end

-- A converted card, merged unless something newer is held. Returns it when
-- it was taken in.
function Run:convert(kind, subject, value, author, cards)
    local time = addon.CardRules.CONVERTED_TIME
    local card = { k = kind, s = subject, v = value, t = time, a = author, g = time }
    if self.store:Merge(card) then
        table.insert(cards, card)
    end
end

-- The roster's converted cards, by `author`.
function Run:ConvertRoster(author, cards)
    local rules = addon.CardRules
    local partition = self.partition
    local ids = {}
    partition:EachPlayer(function(id)
        table.insert(ids, id)
    end)
    table.sort(ids)
    local index, memberIndex
    for index = 1, #ids do
        local player = partition:GetPlayer(ids[index])
        local identity = player.main
        local keys = partition:CharactersOf(ids[index])
        for memberIndex = 1, #keys do
            if keys[memberIndex] ~= identity then
                self:convert(rules.KIND_BELONGS, keys[memberIndex], identity, author, cards)
            end
        end
        if type(player.alias) == "string" and player.alias ~= "" then
            self:convert(rules.KIND_ALIAS, identity, player.alias, author, cards)
        end
        if partition:IsDeclared(identity) then
            self:convert(rules.KIND_DECLARED, identity, identity, author, cards)
        end
    end
end

-- This add-on's own characters' profile, each as written by itself.
function Run:ConvertOwn(cards)
    local rules = addon.CardRules
    local partition = self.partition
    local own = partition:OwnCharacters()
    local index, kindIndex
    for index = 1, #own do
        local key = own[index]
        local roles = partition:GetRoles(key)
        local _, rolesBy = partition:GetRolesStamp(key)
        if roles ~= nil and rolesBy == key then
            self:convert(rules.KIND_ROLES, key, table.concat(roles, ","), key, cards)
        end
        for kindIndex = 1, #rules.TEXT_KINDS do
            local kind = rules.TEXT_KINDS[kindIndex]
            local text = partition:GetProfileText(key, kind)
            local _, by = partition:GetProfileStamp(key, kind)
            if type(text) == "string" and by == key then
                self:convert(kind, key, text, key, cards)
            end
        end
    end
end

-- After a catch-up finished: an officer's add-on that found no origin
-- publishes it with its converted roster, and every add-on converts its
-- own profile and archives v1's data, once. Returns the cards to send
-- (none when there was nothing to do).
function Run:OnCaughtUp(selfKey)
    local rules = addon.CardRules
    local cards = {}
    local now = self.now()
    if selfKey == nil or now == nil then
        return cards
    end
    if self.store:Get(rules.KIND_ORIGIN, rules.ORIGIN_SUBJECT) == nil and self.isOfficer(selfKey) then
        local origin = { k = rules.KIND_ORIGIN, s = rules.ORIGIN_SUBJECT, v = Migration.ORIGIN_VALUE,
            t = now, a = selfKey, g = now }
        self.store:Merge(origin)
        table.insert(cards, origin)
        self:ConvertRoster(selfKey, cards)
        if self.inbox ~= nil and self.notes ~= nil then
            local skipped = self.inbox:Launch(self.notes(), selfKey, now)
            local index
            for index = 1, #skipped do
                table.insert(cards, skipped[index])
            end
        end
    end
    if self.partition:ArchiveV1(now) then
        self:ConvertOwn(cards)
    end
    if cards[1] ~= nil and self.roster:Active() then
        self.roster:Restore()
    end
    return cards
end

-- After an origin card was taken in: drops every converted roster card by
-- anyone other than its author, and rebuilds. Returns how many were
-- dropped.
function Run:OnOrigin()
    local rules = addon.CardRules
    local origin = self.store:Get(rules.KIND_ORIGIN, rules.ORIGIN_SUBJECT)
    if origin == nil then
        return 0
    end
    local dropped = 0
    local index
    for index = 1, #rules.ROSTER_KINDS do
        local kind = rules.ROSTER_KINDS[index]
        local losing = {}
        self.store:Each(kind, function(card)
            if card.t == rules.CONVERTED_TIME
                and addon.CardStore.FirstAuthor(card) ~= addon.CardStore.FirstAuthor(origin)
            then
                table.insert(losing, card.s)
            end
        end)
        local loserIndex
        for loserIndex = 1, #losing do
            self.store:Remove(kind, losing[loserIndex])
            dropped = dropped + 1
        end
    end
    self.roster:Restore()
    return dropped
end
