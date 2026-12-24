local _, addon = ...

-- The listings guildmates' add-ons announce (LfgProtocol.TYPE_LISTING): one
-- per leader, until it ends or nothing is heard of it for STALE_SECONDS (a
-- leader re-announces it every HEARTBEAT_SECONDS; a partner's listing
-- lasts LfgReach.PARTNER_STALE_SECONDS, as partners hear it less often). It sorts them for the
-- logged-in character into Relevant, alts and Other (see Groups), and keeps
-- this player's Ask to join requests and how they stand. It also keeps the
-- parties guildmates lead without listing them (LfgProtocol.TYPE_PARTY):
-- Playing, with nothing to join (see Parties). A listing with a party ID
-- (its `pi`) is keyed by it, so passing the lead updates one entry; one
-- without (an older add-on's) is keyed by its lister. Pure: messages,
-- characters and times are handed in.
local LfgBoard = {
    STALE_SECONDS = 5 * 60,
    -- How often the board is looked at again with nothing new heard, so
    -- quiet listings drop.
    REFRESH_SECONDS = 30,
    -- An Ask to join nobody answers is expired after this long.
    REQUEST_SECONDS = 2 * 60,
    -- How often one Ask to join follows its party to a new lister.
    MOST_MOVES = 2,
    -- An outgoing Ask to join's states.
    PENDING = "pending",
    ACCEPTED = "accepted",
    DECLINED = "declined",
    EXPIRED = "expired",
}
addon.LfgBoard = LfgBoard

local Board = {}
Board.__index = Board

function LfgBoard.Create()
    -- `gone`: leaders whose listing ended (or turned into a Playing party)
    -- since they last listed, so a login hand-off can't bring it back.
    -- `listings` are keyed by party ID, else lister key; `lister` maps a
    -- lister's key to the key of the entry they list now, and `former` a
    -- lister who passed their party on to its entry's key.
    -- `listedAtOf` keeps when a party ended by its lister was first listed
    -- (until a listing of it comes), so one listed again by the party's new
    -- leader after the old leader's end came first keeps its time.
    return setmetatable({ listings = {}, lister = {}, former = {}, ended = {}, requests = {}, parties = {}, gone = {},
        listedAtOf = {} }, Board)
end

local function bareName(name)
    return string.match(name or "", "^([^%-]+)") or name
end

-- Removes the entry under `key` and its lister's index.
function Board:Remove(key)
    local entry = self.listings[key]
    if entry ~= nil then
        if self.lister[entry.id] == key then
            self.lister[entry.id] = nil
        end
        self.listings[key] = nil
    end
    return entry
end

-- Removes lister `id`'s entry, if any.
local function removeListerEntry(board, id)
    local key = board.lister[id]
    if key ~= nil then
        return board:Remove(key)
    end
    return nil
end

-- Drops the ended records of party `partyId`: a guildmate lists it now.
local function dropEnded(board, partyId)
    local id, record
    for id, record in pairs(board.ended) do
        if record.partyId == partyId then
            board.ended[id] = nil
        end
    end
end

local function isStale(listing, now)
    local seconds = listing.scope == addon.LfgReach.PARTNER and addon.LfgReach.PARTNER_STALE_SECONDS
        or LfgBoard.STALE_SECONDS
    return type(now) == "number" and now - listing.heardAt >= seconds
end

-- Whether `members` names `name` as one in the party now: not a slot held
-- for someone logging over, nor one a held listing shows who has left.
-- A character is its name and realm: "Name" and "Name-OtherRealm" are two
-- players. A listing names its members bare, adding the realm (`realm`)
-- only for one from another realm than its lister's, so a member's realm
-- is that, else the lister's. Realms compare lower-cased, spaces dropped.
local function realmOf(key)
    local realm = string.match(key or "", "%-([^%-]*)$") or ""
    return string.lower((string.gsub(realm, "%s+", "")))
end

local function listsMember(entry, key, name)
    local members = entry.members or {}
    local realm = realmOf(key)
    local index
    for index = 1, #members do
        local member = members[index]
        if member.name == name and not member.holding and not member.left
            and (member.realm == nil and realmOf(entry.id) or realmOf("-" .. member.realm)) == realm
        then
            return true
        end
    end
    return false
end

-- Whether listing `entry` names the character with key `key` (named
-- `name`, realm and all) as in its party now.
function Board:Lists(entry, key, name)
    return entry ~= nil and listsMember(entry, key, bareName(name))
end

-- Whether lister `leader` (named `sender`) may list party `partyId` at
-- `now`: its own entry, a party nobody lists, or one whose live listing
-- (or the listing its leader ended by leaving) names them as a member.
-- Anyone else reusing a party's ID would take its entry, and the Asks to
-- it, from the party.
function Board:MayList(partyId, leader, sender, now)
    local known = self.listings[partyId]
    local name = bareName(sender)
    if known ~= nil and known.id ~= leader and not isStale(known, now) then
        return listsMember(known, leader, name)
    end
    if known == nil then
        local id, record
        for id, record in pairs(self.ended) do
            if record.partyId == partyId and id ~= leader and not isStale(record, now)
                and not listsMember(record, leader, name)
            then
                return false
            end
        end
    end
    return true
end

-- Leader `leader` (their character key, named `sender`) announced listing
-- `message` at `now`. A listing heard again keeps when it was first heard.
-- One for a party ID already on the board is that party's entry, which a
-- new lister takes over: the earliest listing time is kept. Only a member
-- of the party's listing takes it over (MayList).
-- `scope` is the board section it shows in (LfgReach.Classify; the
-- Fellowship when nil) and `guild` the guild it comes from, when known.
-- True when it was taken, false when refused.
function Board:OnListing(message, leader, sender, now, scope, guild)
    local partyId = message.pi
    local key = partyId or leader
    local members = {}
    local index
    for index = 1, #message.mb do
        local member = message.mb[index]
        members[index] = { name = member.n, classToken = member.c, level = member.l, role = member.r,
            holding = member.h == true or nil, left = member.lf == true or nil, realm = member.rm }
    end
    local openRoles = {}
    for index = 1, #(message.r or {}) do
        openRoles[index] = message.r[index]
    end
    -- When it was first heard: by this key, by what this lister listed
    -- before, or by the party's ended record.
    local known = self.listings[key]
    -- A contact's listing never takes a party back from the leader who lists
    -- it now (the contact's copy can arrive after the leader's, over another
    -- route); it counts again once the leader's has gone quiet or ended.
    if partyId ~= nil and message.ct == true and known ~= nil and known.id ~= leader and not known.contact
        and not isStale(known, now)
    then
        return false
    end
    if partyId ~= nil and not self:MayList(partyId, leader, sender, now) then
        return false
    end
    local listedAt = known ~= nil and known.listedAt or nil
    local former = self.lister[leader] ~= nil and self.listings[self.lister[leader]] or nil
    if former ~= nil and (listedAt == nil or former.listedAt < listedAt) then
        listedAt = former.listedAt
    end
    local record
    local id
    if partyId ~= nil then
        local endedAt = self.listedAtOf[partyId]
        if endedAt ~= nil and (listedAt == nil or endedAt < listedAt) then
            listedAt = endedAt
        end
        self.listedAtOf[partyId] = nil
        for id, record in pairs(self.ended) do
            if record.partyId == partyId and (listedAt == nil or record.listedAt < listedAt) then
                listedAt = record.listedAt
            end
        end
    end
    -- A new lister takes the entry over: the old lister is no longer its.
    if known ~= nil and known.id ~= leader then
        if self.lister[known.id] == key then
            self.lister[known.id] = nil
        end
        self.former[known.id] = key
        -- A request to the old lister goes on with the new one, unless the
        -- new one already holds a pending one: an older answered request
        -- from them (another listing of theirs) doesn't block a pending one.
        -- Only a member of the old listing's party (or any, once it went
        -- stale) can take its request on.
        local moving, there = self.requests[known.id], self.requests[leader]
        local newName = bareName(sender)
        local member = isStale(known, now)
        if listsMember(known, leader, newName) then
            member = true
        end
        if moving ~= nil and member and (there == nil
            or there.state ~= LfgBoard.PENDING and moving.state == LfgBoard.PENDING)
        then
            self.requests[leader] = moving
            moving.id = leader
            moving.movedFrom = known.id
        end
        if member then
            self.requests[known.id] = nil
        end
    end
    -- This lister's other entry (an older listing of theirs) is replaced.
    if self.lister[leader] ~= nil and self.lister[leader] ~= key then
        self:Remove(self.lister[leader])
    end
    if partyId ~= nil then
        dropEnded(self, partyId)
    end
    self.ended[leader] = nil
    self.gone[leader] = nil
    -- Listed now: it's Open, no longer Playing.
    self.parties[leader] = nil
    self.lister[leader] = key
    self.former[leader] = nil
    local shared
    if partyId ~= nil then
        shared = message.sh == true
    end
    self.listings[key] = {
        id = leader,
        key = key,
        partyId = partyId,
        leader = bareName(sender) or leader,
        sender = sender,
        kind = message.k,
        purpose = message.p,
        -- A dungeon listing's dungeon, by id, when the lister sent it.
        dungeonId = message.k == "dungeon" and message.di or nil,
        minLevel = message.lo,
        maxLevel = message.hi,
        openRoles = message.k == "dungeon" and openRoles or nil,
        -- A run's range (LfgRun): "all", a highest level, or dungeon ids.
        runRange = message.k == "run" and message.rr or nil,
        -- The dungeon its runner chose, by id, or nil while it's open to any.
        runChosen = message.k == "run" and message.cd or nil,
        size = message.s,
        maxSize = message.x,
        note = message.no,
        members = members,
        acceptsAsk = message.aj == true,
        -- The sender is the contact, not the party's leader.
        contact = message.ct == true,
        -- Shared with partner guilds; nil (unknown) for a v1.4.0 listing,
        -- which never says, so a takeover applies the new lister's setting.
        shared = shared,
        listedAt = listedAt or now,
        -- Which of its lister's listings it is (a nudge's reply names it).
        instance = message.li,
        scope = scope or addon.LfgReach.FELLOWSHIP,
        guild = guild or message.g,
        heardAt = now,
    }
    return true
end

-- Leader `leader`'s listing ended (`partyId`: the party it was, when the
-- end names it). When it ended because they `left` the party (or logged
-- off), it's kept for Ended, so a guildmate still in the party can take it
-- over. The player's request to it goes with it, so a new listing of
-- theirs can be asked again. An end from someone who isn't the party's
-- lister now (they passed the lead on) is ignored. True when it counted.
function Board:OnEnd(leader, left, partyId)
    local key = self.lister[leader]
    local entry = key ~= nil and self.listings[key] or nil
    if partyId ~= nil then
        local party = self.listings[partyId]
        if party ~= nil and party.id ~= leader then
            return false
        end
        if entry ~= nil and entry.partyId ~= nil and entry.partyId ~= partyId then
            return false
        end
    end
    -- No entry of theirs, and the party they passed on goes on: not theirs to end.
    if entry == nil and self.former[leader] ~= nil and self.listings[self.former[leader]] ~= nil then
        return false
    end
    if entry ~= nil then
        self:Remove(key)
        if left then
            self.ended[leader] = entry
        end
        if entry.partyId ~= nil then
            self.listedAtOf[entry.partyId] = entry.listedAt
        end
    end
    self.requests[leader] = nil
    self.parties[leader] = nil
    self.gone[leader] = true
    return true
end

-- Leader `leader` (named `sender`) announced their unlisted party
-- (`message`, an LfgProtocol.TYPE_PARTY) at `now`. It replaces a listing of
-- theirs: they stopped looking. `scope` and `guild` as for OnListing.
function Board:OnParty(message, leader, sender, now, scope, guild)
    local members = {}
    local index
    for index = 1, #message.mb do
        local member = message.mb[index]
        members[index] = { name = member.n, classToken = member.c, level = member.l }
    end
    removeListerEntry(self, leader)
    self.requests[leader] = nil
    self.gone[leader] = true
    self.parties[leader] = {
        id = leader,
        leader = bareName(sender) or leader,
        sender = sender,
        size = message.s,
        members = members,
        place = message.w,
        scope = scope or addon.LfgReach.FELLOWSHIP,
        guild = guild or message.g,
        heardAt = now,
    }
end

-- Drops every partner listing from `guild` (the player hid it).
function Board:DropPartnerGuild(guild)
    local id, listing
    for id, listing in pairs(self.listings) do
        if listing.scope == addon.LfgReach.PARTNER and listing.guild == guild then
            self:Remove(id)
            self.requests[listing.id] = nil
        end
    end
end

-- Drops every partner listing whose guild isn't in `guilds` (a set of
-- names, or nil for none): partners no longer connected, or the Join
-- switch turned off. True when any went.
function Board:KeepPartners(guilds)
    local dropped = false
    local id, listing
    for id, listing in pairs(self.listings) do
        if listing.scope == addon.LfgReach.PARTNER and not (guilds ~= nil and guilds[listing.guild] == true) then
            self:Remove(id)
            self.requests[listing.id] = nil
            dropped = true
        end
    end
    return dropped
end

-- True when leader `id`'s listing ended since they last listed.
function Board:Gone(id)
    return id ~= nil and self.gone[id] == true
end

-- The listing leader `id` had when they left their party, or nil.
function Board:Ended(id)
    return id ~= nil and self.ended[id] or nil
end


-- Party `partyId`'s listing, unless it's gone stale by `now`.
function Board:Party(partyId, now)
    local listing = partyId ~= nil and self.listings[partyId] or nil
    if listing == nil or isStale(listing, now) then
        return nil
    end
    return listing
end

-- Whether the board holds party `partyId`'s listing (fresh at `now`).
function Board:HasParty(partyId, now)
    return self:Party(partyId, now) ~= nil
end

-- Lister `id`'s listing, unless it's gone stale by `now`.
function Board:Get(id, now)
    local key = id ~= nil and self.lister[id] or nil
    local listing = key ~= nil and self.listings[key] or nil
    if listing == nil or isStale(listing, now) then
        return nil
    end
    return listing
end

-- The listings at `now`, newest first; stale ones are dropped.
function Board:Listings(now)
    local list = {}
    local id, listing
    for id, listing in pairs(self.listings) do
        if isStale(listing, now) then
            self:Remove(id)
        else
            table.insert(list, listing)
        end
    end
    table.sort(list, function(a, b)
        if a.listedAt ~= b.listedAt then
            return a.listedAt > b.listedAt
        end
        return a.id < b.id
    end)
    return list
end

-- The Playing parties at `now` (stale ones are dropped), by leader:
-- { id, leader, sender, size, members, place, scope, guild?, heardAt }.
function Board:Parties(now)
    local list = {}
    local id, party
    for id, party in pairs(self.parties) do
        if isStale(party, now) then
            self.parties[id] = nil
        else
            table.insert(list, party)
        end
    end
    table.sort(list, function(a, b)
        if string.lower(a.leader) ~= string.lower(b.leader) then
            return string.lower(a.leader) < string.lower(b.leader)
        end
        return a.id < b.id
    end)
    return list
end

-- The listings at `now` sorted for the logged-in character (`current`, {
-- level, roles }) and its `alts` (a list of { name, level, roles }), each
-- by LfgRelevance and newest first:
--   relevant  those `current` could join
--   alts      of the rest, those an alt could join, each { listing, alt }
--             with the first alt that fits
--   other     the rest: full, or nothing of the player's fits
--   playing   the Playing parties (see Parties)
function Board:Groups(now, current, alts)
    local groups = { relevant = {}, alts = {}, other = {}, playing = self:Parties(now) }
    local listings = self:Listings(now)
    local index
    for index = 1, #listings do
        local listing = listings[index]
        if addon.LfgRelevance.Fits(listing, current) then
            table.insert(groups.relevant, listing)
        else
            local fitting
            local altIndex
            for altIndex = 1, #(alts or {}) do
                if fitting == nil and addon.LfgRelevance.Fits(listing, alts[altIndex]) then
                    fitting = alts[altIndex]
                end
            end
            if fitting ~= nil then
                table.insert(groups.alts, { listing = listing, alt = fitting })
            else
                table.insert(groups.other, listing)
            end
        end
    end
    return groups
end

-- How many listings `current` could join at `now`.
function Board:RelevantCount(now, current)
    return #self:Groups(now, current, nil).relevant
end

-- Outgoing Ask to join requests ----------------------------------------------------

-- The player asked to join leader `id`'s listing as `role` (or none) at
-- `now`, naming `dungeon` (an open run's dungeon id) when given. Asking
-- again starts a new request.
function Board:Ask(id, role, now, dungeon)
    self.requests[id] = { id = id, role = role, state = LfgBoard.PENDING, askedAt = now, dungeon = dungeon }
end

local ANSWERED = {
    invited = LfgBoard.ACCEPTED,
    declined = LfgBoard.DECLINED,
    roleFilled = LfgBoard.DECLINED,
    expired = LfgBoard.EXPIRED,
}

-- Leader `id` answered (an LfgProtocol answer). Only a pending request
-- changes; true when it did.
function Board:OnAnswer(id, answer)
    local request = id ~= nil and self.requests[id] or nil
    if request == nil or request.state ~= LfgBoard.PENDING or ANSWERED[answer] == nil then
        return false
    end
    request.state = ANSWERED[answer]
    request.roleFilled = answer == "roleFilled" or nil
    return true
end

-- Leader `id` answered that the party moved to lister `newId`: the pending
-- request goes on with them, and is returned so it can be asked again. One
-- already moved to `newId` (the board saw the new lister first) is returned
-- too, as the new lister never got the ask. Nil when there's no pending
-- request, or it has already been moved MOST_MOVES times.
function Board:OnMoved(id, newId)
    if id == nil or newId == nil or id == newId then
        return nil
    end
    local request = self.requests[id]
    if request == nil or request.state ~= LfgBoard.PENDING then
        -- Only a request the board moved to `newId` from this answerer.
        request = self.requests[newId]
        if request ~= nil and request.movedFrom ~= id then
            request = nil
        end
    end
    if request == nil or request.state ~= LfgBoard.PENDING or request.reasked == newId
        or (request.moves or 0) >= LfgBoard.MOST_MOVES
    then
        return nil
    end
    request.id = newId
    request.moves = (request.moves or 0) + 1
    request.reasked = newId
    -- The board's card for the party may still be the old lister's (their
    -- listing not heard yet): its button stays pending too.
    self.requests[newId] = request
    return request
end

-- The entry now listing the party `listing` is (`listing` as an earlier
-- Listings gave it), unless it's gone stale by `now`: nil when it ended.
function Board:Current(listing, now)
    local entry = listing.partyId ~= nil and self.listings[listing.partyId] or self:Get(listing.id, now)
    if entry == nil or isStale(entry, now) then
        return nil
    end
    return entry
end

-- The player's request to join leader `id`'s listing, or nil. One nobody
-- answered in REQUEST_SECONDS has expired by `now`.
function Board:Request(id, now)
    local request = id ~= nil and self.requests[id] or nil
    if request ~= nil and request.state == LfgBoard.PENDING and type(now) == "number"
        and type(request.askedAt) == "number" and now - request.askedAt >= LfgBoard.REQUEST_SECONDS
    then
        request.state = LfgBoard.EXPIRED
    end
    return request
end

-- What an Ask to join button reads for `request` (or none), and whether
-- it can be clicked: asking again is allowed once a request expired.
function LfgBoard.AskButton(request)
    if request == nil then
        return "Ask to join", true
    elseif request.state == LfgBoard.PENDING then
        return "Asked \194\183 pending", false
    elseif request.state == LfgBoard.ACCEPTED then
        return "Invited", false
    elseif request.state == LfgBoard.DECLINED then
        return request.roleFilled and "Declined \194\183 role filled" or "Declined", false
    end
    return "Expired \194\183 ask again", true
end
