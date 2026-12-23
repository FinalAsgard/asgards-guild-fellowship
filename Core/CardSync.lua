local _, addon = ...

-- Guild sync v2's conversation (protocol 2).
--
-- Live: a card written here goes out to the guild at once, ahead of
-- catch-up traffic, and every add-on that hears it judges it (CardRules)
-- and merges it (CardStore).
--
-- Catching up: a while after login, an add-on works through the tiers in
-- order (CardRules.Tiers, who's who first), one at a time. Nobody needs to
-- be an officer for this, so members who never play at the same time as
-- an officer still get officers' cards through anyone who has them.
--   1. "digest" { tier, p, x }: the announcement, the tier's pile checksums
--      (CardDigest), and `x` naming this exchange, which every reply below
--      carries back so a late part of an earlier one doesn't count. An add-on whose piles match says nothing, so two
--      add-ons that agree exchange one short message per tier.
--   2. "subs" { re, tier, s, x }: a reply with the replier's sub-pile
--      checksums for the piles that differ. Every add-on that could reply
--      waits a random short delay first, and stays silent once it hears
--      someone else's reply to the same announcement. Officers wait less,
--      and only another officer's reply silences them, so whenever an
--      officer is online, data comes from that officer.
--   3. "want" { to, tier, w, x }: the announcer names the sub-piles that
--      differ, and the replier sends its cards in them,
--   4. "cards" { re, tier, c, last, x }: in chunks, each merged as it
--      arrives. The announcer then sends its own cards there that the
--      reply lacked or held older ("cards" with no `re`), and announces
--      the tier again. When nobody replies, the tier agrees with everyone
--      online and the next one starts.
-- A transfer cut short (its sender logged off) is announced again after a
-- while, and whoever replies then sends only what's still missing, since
-- every chunk was kept. Everyone merges every "cards" message they hear,
-- so bystanders catch up too.
--
-- Officers' eyes only (CardRules.OFFICER_TIER: the Guild Log, promotion
-- ticks and snoozes): those cards, and that tier's catch-up, go only to the
-- officer channel (`sendOfficers`), only an officer's add-on works through
-- that tier, and an officer-only card is merged only when it came on the
-- officer channel to an officer's add-on. Members never send, hear or keep
-- one.
--
-- Every message is { v = PROTOCOL, t = type, ... }. A message with another
-- protocol version, or a type this version doesn't know, is ignored, so
-- v1 and v2 add-ons in one guild never touch each other's data.
--
-- Never in the way of play: received messages and catch-up are worked
-- through one at a time in the background, a frame's budget (BUDGET_MS) at
-- a time. While the player is busy (in combat, a boss encounter or a
-- keystone run), nothing is sent or worked on; it all waits, in order,
-- until they aren't.
--
-- Pure: the transport, clock and timers, and the guild's data are passed
-- in.
--   comm          { Broadcast(message, priority) } sending to the guild
--   context()     -> store (CardStore), rules (CardRules) for the current
--                    guild, or nil
--   ready()       -> whether the roster has been scanned, so ranks (and
--                    authors) can be judged
--   selfKey()     -> the logged-in character's key, or nil
--   keyOf(name)   -> the character key of a sender, or nil
--   isOfficer(key) -> boolean
--   now()         -> server time in seconds, or nil
--   onMerged(cards, sender) called after received cards were accepted:
--                    the accepted cards, and who relayed them (a name as
--                    the game reports it)
--   onSynced()    called after another add-on user's cards were compared
--                    with or merged into this add-on's
--   busy()        -> whether the player is busy
--   after(seconds, callback) -> false when there are no timers
--   random(low, high) -> a whole number from low to high
--   preciseMs()   -> a high-resolution clock in milliseconds, or nil
--   onError(problem) called when background work failed (raises by default)
--   waitingRequests() -> how many of this user's requests wait for an
--                    officer's add-on
--   onCaughtUp()  called each time a catch-up went through every tier
--                    (see Migration)
--   prepare()     called as each catch-up starts, before its first digest:
--                    data this add-on holds outside cards becomes cards
--                    then, so the catch-up compares and carries it
--   sendOfficers(message, live) sends to the guild's officers only
--   selfIsOfficer() -> whether the logged-in character is an officer
--   kinds         a set of the card kinds this conversation carries (nil:
--                 all). The Fellowship's channel carries only the
--                 Fellowship-wide ones (see FellowshipNetwork).
--   carriesCard(card) -> whether this conversation carries `card`, of a
--                 kind it carries (nil: every one)
--   onSend(cards, published) called with the cards this add-on sent live
--                 (Send) or published (Publish, `published` true), once
--                 handed over to be sent (they may still be waiting their
--                 turn): a notice of what was sent, not of delivery
local CardSync = {
    PROTOCOL = 2,
    TYPE_CARDS = "cards",
    TYPE_DIGEST = "digest",
    TYPE_SUBS = "subs",
    TYPE_WANT = "want",
    -- Live cards go out ahead of catch-up traffic (Comm's NORMAL, against
    -- its default BULK).
    LIVE_PRIORITY = "NORMAL",
    -- The first announcement goes out START_DELAY to START_DELAY +
    -- START_SPREAD seconds after login.
    START_DELAY = 30,
    START_SPREAD = 30,
    -- Before the roster has been scanned, nobody's rank is known, so the
    -- announcement waits this long and tries again.
    RETRY_SECONDS = 30,
    -- An officer's reply waits REPLY_MIN to OFFICER_REPLY_MAX seconds, a
    -- member's MEMBER_REPLY_MIN to REPLY_MAX.
    REPLY_MIN = 1,
    OFFICER_REPLY_MAX = 2,
    MEMBER_REPLY_MIN = 3,
    REPLY_MAX = 5,
    -- With no reply this long after announcing, the tier agrees.
    ANSWER_SECONDS = 8,
    -- A transfer that went this long without a chunk was cut short: the
    -- tier is announced again.
    TRANSFER_SECONDS = 30,
    -- How many times one tier is announced before moving on, so a
    -- disagreement that can't settle (cards this add-on refuses) never
    -- loops.
    MAX_ROUNDS = 5,
    -- Cards per "cards" message.
    CHUNK = 20,
    -- Milliseconds of background work per frame.
    BUDGET_MS = 4,
    -- Without a precise clock, yield after this many steps instead.
    STEPS_WITHOUT_CLOCK = 50,
    -- While the player is busy, check again this often.
    PAUSE_SECONDS = 2,
}
CardSync.TYPES = {
    [CardSync.TYPE_CARDS] = true,
    [CardSync.TYPE_DIGEST] = true,
    [CardSync.TYPE_SUBS] = true,
    [CardSync.TYPE_WANT] = true,
}
addon.CardSync = CardSync

local Sync = {}
Sync.__index = Sync

local function never()
    return false
end

-- Counts sync work for `/agf perf`.
local function bump(name)
    if addon.PerfCounters ~= nil then
        addon.PerfCounters.Bump(name)
    end
end

-- Whether `cards` hold a membership date card.
local function holdsDate(cards)
    local index
    for index = 1, #cards do
        if type(cards[index]) == "table" and cards[index].k == addon.CardRules.KIND_DATE then
            return true
        end
    end
    return false
end

function CardSync.Create(options)
    return setmetatable({
        comm = options.comm,
        context = options.context,
        ready = options.ready or function()
            return true
        end,
        selfKey = options.selfKey or function()
            return nil
        end,
        keyOf = options.keyOf or function(name)
            return name
        end,
        isOfficer = options.isOfficer or never,
        now = options.now or function()
            return nil
        end,
        onMerged = options.onMerged or function() end,
        onSynced = options.onSynced or function() end,
        busy = options.busy or never,
        after = options.after or never,
        random = options.random or function(low)
            return low
        end,
        preciseMs = options.preciseMs or function()
            return nil
        end,
        onError = options.onError or function(problem)
            error(problem, 0)
        end,
        waitingRequests = options.waitingRequests or function()
            return 0
        end,
        onCaughtUp = options.onCaughtUp or function() end,
        prepare = options.prepare or function() end,
        sendOfficers = options.sendOfficers or function()
            return false
        end,
        selfIsOfficer = options.selfIsOfficer or function()
            return false
        end,
        kinds = options.kinds,
        carriesCard = options.carriesCard,
        onSend = options.onSend or function() end,
        -- Announcer key .. "#" .. tier -> a reply this add-on is waiting to send.
        replies = {},
        -- This add-on's own catch-up: { tier (an index into the tiers),
        -- round, phase, from, wanted, heard, token }.
        catchUp = nil,
        -- Background work waiting its turn, oldest first.
        queue = {},
    }, Sync)
end

-- Whether `message` is a protocol 2 message this version handles.
function CardSync.IsMessage(message)
    return type(message) == "table" and message.v == CardSync.PROTOCOL and CardSync.TYPES[message.t] == true
end

-- Whether this conversation carries cards of `kind`.
function Sync:Carries(kind)
    return self.kinds == nil or self.kinds[kind] == true
end

-- Whether this conversation carries `card`.
function Sync:CarriesCard(card)
    return type(card) == "table" and self:Carries(card.k)
        and (self.carriesCard == nil or self.carriesCard(card) == true)
end

-- `cards` without those this conversation doesn't carry.
function Sync:carried(cards)
    if self.kinds == nil and self.carriesCard == nil then
        return cards
    end
    local kept = {}
    local index
    for index = 1, #cards do
        if self:CarriesCard(cards[index]) then
            table.insert(kept, cards[index])
        end
    end
    return kept
end

-- The tiers this conversation catches up on, in order: those holding a
-- kind it carries.
function Sync:Tiers()
    local all = addon.CardRules.Tiers()
    if self.kinds == nil then
        return all
    end
    local tiers = {}
    local index
    for index = 1, #all do
        if self:TierKinds(all[index])[1] ~= nil then
            table.insert(tiers, all[index])
        end
    end
    return tiers
end

-- The kinds of tier `tier` this conversation carries.
function Sync:TierKinds(tier)
    local kinds = {}
    local all = addon.CardRules.KindsOf(tier)
    local index
    for index = 1, #all do
        if self:Carries(all[index]) then
            table.insert(kinds, all[index])
        end
    end
    return kinds
end

-- Background work ---------------------------------------------------------------

-- Runs `work` in the background, after the work queued before it.
function Sync:Queue(work)
    table.insert(self.queue, work)
    if not self.working then
        self.working = true
        self:Step()
    end
end

-- Whether work is queued or running (a send waiting while the player is
-- busy among it).
function Sync:Pending()
    return self.working == true or self.queue[1] ~= nil
end

-- Inside background work: yields once this frame's budget is spent, and
-- answers true when it did (once resumed). Does nothing outside it.
function Sync:Checkpoint()
    if self.job == nil or coroutine.running() ~= self.job then
        return
    end
    local now = self.preciseMs()
    if now ~= nil then
        if now - self.stepStarted >= CardSync.BUDGET_MS then
            coroutine.yield()
            return true
        end
        return false
    end
    self.stepCount = self.stepCount + 1
    if self.stepCount >= CardSync.STEPS_WITHOUT_CLOCK then
        coroutine.yield()
        return true
    end
    return false
end

-- One frame of background work: waits while the player is busy, otherwise
-- works through the queue until this frame's budget is spent.
function Sync:Step()
    local function again(seconds)
        return self.after(seconds, function()
            self:Step()
        end)
    end
    -- With no timers there's no waiting, so the work runs now.
    if self.busy() and again(CardSync.PAUSE_SECONDS) then
        return
    end
    self.stepStarted = self.preciseMs() or 0
    self.stepCount = 0
    while true do
        if self.job == nil then
            local work = table.remove(self.queue, 1)
            if work == nil then
                self.working = false
                return
            end
            self.job = coroutine.create(work)
        end
        local job = self.job
        local ok, problem = coroutine.resume(job)
        if coroutine.status(job) ~= "dead" then
            if again(0) then
                return
            end
            self.stepStarted = self.preciseMs() or 0
            self.stepCount = 0
        else
            self.job = nil
            if not ok then
                self.working = false
                self.onError(problem)
                if self.working or self.queue[1] == nil then
                    return
                end
                self.working = true
            end
        end
    end
end

-- Runs `callback` after `seconds`; returns false when there are no timers
-- (it then never runs).
function Sync:Later(seconds, callback)
    return self.after(seconds, callback)
end

function Sync:checkpointer()
    return function()
        return self:Checkpoint()
    end
end

-- Sending -----------------------------------------------------------------------

-- Whether `message` belongs on the officer channel: the officers' tier's,
-- or carrying officer-only cards.
local function forOfficers(message)
    if message.tier ~= nil and addon.CardRules.IsOfficerTier(message.tier) then
        return true
    end
    local index
    for index = 1, #(message.c or {}) do
        if addon.CardRules.IsOfficerOnly(message.c[index].k) then
            return true
        end
    end
    return false
end

-- Sends `message` where it belongs, at `priority` (live when given).
function Sync:deliver(message, priority)
    if forOfficers(message) then
        self.sendOfficers(message, priority ~= nil)
    else
        self.comm:Broadcast(message, priority)
    end
end

-- Sends catch-up `message` (Comm's default BULK priority), now or once the
-- player isn't busy.
function Sync:Broadcast(message)
    message.v = CardSync.PROTOCOL
    if self.busy() then
        self:Queue(function()
            self:deliver(message)
        end)
        return
    end
    self:deliver(message)
end

-- `cards` split into those for everyone and the officer-only ones.
local function split(cards)
    local everyone, officers = {}, {}
    local index
    for index = 1, #cards do
        table.insert(addon.CardRules.IsOfficerOnly(cards[index].k) and officers or everyone, cards[index])
    end
    return everyone, officers
end

-- Sends `cards` (a list, as Write returned them) live, ahead of catch-up
-- traffic, now or once the player isn't busy: officer-only ones to the
-- officers alone.
function Sync:Send(cards)
    if type(cards) ~= "table" then
        return
    end
    cards = self:carried(cards)
    if cards[1] == nil then
        return
    end
    local everyone, officers = split(cards)
    local lists = { everyone, officers }
    local index
    for index = 1, #lists do
        if lists[index][1] ~= nil then
            local message = { v = CardSync.PROTOCOL, t = CardSync.TYPE_CARDS, c = lists[index] }
            if holdsDate(lists[index]) then
                bump("dateMessagesSent")
            end
            if self.busy() then
                self:Queue(function()
                    self:deliver(message, CardSync.LIVE_PRIORITY)
                end)
            else
                self:deliver(message, CardSync.LIVE_PRIORITY)
            end
        end
    end
    self.onSend(cards, false)
end

-- Sends `cards`, written together, as one batch: live in one message, or
-- in chunks (see Publish) when there are more than CHUNK.
function Sync:Share(cards)
    if type(cards) ~= "table" or cards[1] == nil then
        return
    end
    if #cards <= CardSync.CHUNK then
        self:Send(cards)
        return
    end
    if holdsDate(cards) then
        bump("dateMessagesSent")
    end
    self:Publish(cards)
end

-- `cards` in the order they're merged: an origin first, so the converted
-- cards with it are judged by it; Guild Log entries last, oldest event
-- first, so whatever happened between two of a character's events is held
-- before the later one is judged a copy of the earlier (see
-- GuildLog.Compacted). The rest keep their order.
function CardSync.InMergeOrder(cards)
    local origins, rest, entries = {}, {}, {}
    local index
    for index = 1, #cards do
        local card = cards[index]
        local entry = addon.GuildLog ~= nil and addon.CardStore.IsCard(card) and card.k == addon.GuildLog.CARD_KIND
            and addon.GuildLog.EntryOf(card) or nil
        if type(card) == "table" and card.k == addon.CardRules.KIND_ORIGIN then
            table.insert(origins, card)
        elseif entry ~= nil then
            table.insert(entries, { card = card, at = entry.at })
        else
            -- Malformed ones too: merging refuses each on its own.
            table.insert(rest, card)
        end
    end
    table.sort(entries, function(a, b)
        if a.at ~= b.at then
            return a.at < b.at
        end
        return a.card.s < b.card.s
    end)
    for index = 1, #rest do
        table.insert(origins, rest[index])
    end
    for index = 1, #entries do
        table.insert(origins, entries[index].card)
    end
    return origins
end

-- Sends `cards` in chunks of CHUNK, each a "cards" message with `fields`;
-- the last says so. With no cards, one empty last chunk still goes out.
-- They go in the order they're merged (InMergeOrder), so a card judged
-- by another one comes after it, whichever chunk that one's in.
function Sync:SendChunks(cards, fields)
    cards = CardSync.InMergeOrder(cards)
    local index = 1
    repeat
        local chunk = {}
        local last
        for last = index, math.min(#cards, index + CardSync.CHUNK - 1) do
            table.insert(chunk, cards[last])
        end
        index = index + CardSync.CHUNK
        local message = { t = CardSync.TYPE_CARDS, c = chunk, last = index > #cards or nil }
        local key, value
        for key, value in pairs(fields or {}) do
            message[key] = value
        end
        self:Broadcast(message)
    until index > #cards
end

-- Sends many cards of this add-on's own (a published roster) to the
-- guild in chunks, at catch-up's priority.
function Sync:Publish(cards)
    cards = type(cards) == "table" and self:carried(cards) or {}
    if cards[1] ~= nil then
        local everyone, officers = split(cards)
        if everyone[1] ~= nil then
            self:SendChunks(everyone)
        end
        if officers[1] ~= nil then
            self:SendChunks(officers)
        end
        self.onSend(cards, true)
    end
end

-- The digest of tier `tier`'s cards this add-on holds and this
-- conversation carries: from the store's remembered hashes, unless the
-- conversation picks cards one by one (the Fellowship's channel).
function Sync:TierDigest(store, tier)
    if self.carriesCard == nil then
        return addon.CardDigest.OfStore(store, self:TierKinds(tier), self:checkpointer())
    end
    return addon.CardDigest.Of(self:TierCards(store, tier), self:checkpointer())
end

-- The cards of tier `tier` this add-on holds and this conversation
-- carries.
function Sync:TierCards(store, tier)
    local cards = store:List(self:TierKinds(tier))
    if self.carriesCard == nil then
        return cards
    end
    return self:carried(cards)
end

function Sync:isTier(tier)
    if type(tier) ~= "number" then
        return false
    end
    local tiers = self:Tiers()
    local index
    for index = 1, #tiers do
        if tiers[index] == tier then
            return true
        end
    end
    return false
end

-- Catching up: the announcer ------------------------------------------------------

-- Called once saved data is ready (at login): schedules the first
-- announcement.
function Sync:Start()
    if self.started then
        return
    end
    self.started = true
    local session = self.session
    local delay = CardSync.START_DELAY + self.random(0, CardSync.START_SPREAD)
    if not self:Later(delay, function()
        if self.session == session then
            self:Announce(1)
        end
    end) then
        self:Announce(1)
    end
end

-- A new session (the Fellowship's channel joined again): catches up
-- afresh, as Start does once; an announcement the last session had
-- waiting is dropped.
function Sync:Restart()
    self.session = (self.session or 0) + 1
    self.started = false
    self.catchUp = nil
    self:Start()
end

-- Announces tier `index` (of CardRules.Tiers) in the background, once the
-- roster has been scanned.
function Sync:Announce(index, round)
    self:Queue(function()
        self:SendDigest(index, round or 1)
    end)
end

function Sync:SendDigest(index, round)
    local tiers = self:Tiers()
    local tier = tiers[index]
    -- The officers' tier is for officers' add-ons alone.
    while tier ~= nil and addon.CardRules.IsOfficerTier(tier) and not self.selfIsOfficer() do
        index = index + 1
        tier = tiers[index]
    end
    if tier == nil then
        self.catchUp = nil
        -- At least once this session: officers' add-ons handle requests
        -- only after that, judging them against current data.
        self.caughtUp = true
        self.onCaughtUp()
        return
    end
    local store = self.context()
    if store == nil or not self.ready() or self.selfKey() == nil then
        -- With no timers there's no waiting for the scan; the next login
        -- tries again.
        self:Later(CardSync.RETRY_SECONDS, function()
            self:Announce(index, round)
        end)
        return
    end
    if index == 1 and round == 1 then
        self.prepare()
    end
    local digest = self:TierDigest(store, tier)
    local token = {}
    -- Each announcement is its own exchange, so a late part of an earlier
    -- one never counts toward this one.
    self.exchanges = (self.exchanges or 0) + 1
    local exchange = self.exchanges
    self.catchUp = { tier = index, round = round, phase = "announced", token = token, x = exchange }
    self:Broadcast({ t = CardSync.TYPE_DIGEST, tier = tier, p = digest.piles, x = exchange })
    self:Later(CardSync.ANSWER_SECONDS, function()
        -- Checked in turn, after any reply heard before it: one queued
        -- while work was paused still counts.
        self:Queue(function()
            local state = self.catchUp
            if state ~= nil and state.token == token and state.phase == "announced" then
                -- Nobody disagreed.
                self:SendDigest(index + 1, 1)
            end
        end)
    end)
end

-- After tier `index`'s exchange (or one cut short): the same tier again,
-- unless it has had its rounds.
function Sync:Again(state)
    if state.round >= CardSync.MAX_ROUNDS then
        self:Announce(state.tier + 1)
    else
        self:Announce(state.tier, state.round + 1)
    end
end

-- Waits for the transfer to keep going: when no chunk arrived for
-- TRANSFER_SECONDS, it was cut short.
function Sync:WatchTransfer(state)
    local chunks = state.chunks
    self:Later(CardSync.TRANSFER_SECONDS, function()
        if self.catchUp == state and state.chunks == chunks then
            self.catchUp = nil
            self:Again(state)
        elseif self.catchUp == state then
            self:WatchTransfer(state)
        end
    end)
end

-- A reply to this add-on's announcement: names the sub-piles that differ.
function Sync:OnSubs(message, senderKey, store)
    local state = self.catchUp
    local tier = state and self:Tiers()[state.tier]
    if state == nil or state.phase ~= "announced" or message.tier ~= tier or message.x ~= state.x then
        return
    end
    local digest = self:TierDigest(store, tier)
    local wanted = addon.CardDigest.DifferingSubs(digest, message.s)
    if wanted == nil then
        return
    end
    if wanted[1] == nil then
        self.catchUp = nil
        self:Announce(state.tier + 1)
        return
    end
    state.phase, state.from, state.wanted, state.heard, state.chunks = "wanting", senderKey, wanted, {}, 0
    self:Broadcast({ t = CardSync.TYPE_WANT, to = senderKey, tier = tier, w = wanted, x = state.x })
    self:WatchTransfer(state)
end

-- A chunk of the reply this add-on asked for.
function Sync:OnReplyChunk(message, senderKey, store)
    local state = self.catchUp
    if state == nil or state.phase ~= "wanting" or state.from ~= senderKey or message.x ~= state.x
        or message.tier ~= self:Tiers()[state.tier]
    then
        -- A late part of another exchange: its cards were merged anyway.
        return
    end
    state.chunks = state.chunks + 1
    local index
    for index = 1, #message.c do
        local card = message.c[index]
        if addon.CardStore.IsCard(card) then
            state.heard[card.k .. "\31" .. card.s] = card
        end
    end
    if not message.last then
        return
    end
    self.catchUp = nil
    -- What the reply lacked or held older.
    local tier = self:Tiers()[state.tier]
    local mine = addon.CardDigest.CardsIn(self:TierCards(store, tier), state.wanted, self:checkpointer())
    local missing = {}
    for index = 1, #mine do
        local held = state.heard[mine[index].k .. "\31" .. mine[index].s]
        if held == nil or addon.CardStore.IsNewer(mine[index], held) then
            table.insert(missing, mine[index])
        end
    end
    if missing[1] ~= nil then
        self:SendChunks(missing)
    end
    self:Again(state)
end

-- Catching up: the replier --------------------------------------------------------

-- Someone announced tier `message.tier`: unless its piles match, schedules a
-- reply with this add-on's sub-pile checksums where they differ.
function Sync:OnDigest(message, announcer, store)
    local digests = addon.CardDigest
    local slot = announcer .. "#" .. tostring(message.tier)
    if not self:isTier(message.tier) or not digests.IsPiles(message.p) or self.replies[slot] ~= nil then
        return
    end
    local digest = self:TierDigest(store, message.tier)
    local piles = digests.DifferingPiles(digest.piles, message.p)
    if piles[1] == nil then
        return
    end
    local reply = {}
    self.replies[slot] = reply
    local selfKey = self.selfKey()
    local delay
    if selfKey ~= nil and self.isOfficer(selfKey) then
        delay = self.random(CardSync.REPLY_MIN, CardSync.OFFICER_REPLY_MAX)
    else
        delay = self.random(CardSync.MEMBER_REPLY_MIN, CardSync.REPLY_MAX)
    end
    local function send()
        -- Messages heard meanwhile are worked through first, so a reply
        -- heard before this one's turn still silences it.
        self:Queue(function()
            if self.replies[slot] ~= reply then
                return
            end
            self.replies[slot] = nil
            local current = self.context()
            if current == nil then
                return
            end
            local now = self:TierDigest(current, message.tier)
            local differing = digests.DifferingPiles(now.piles, message.p)
            if differing[1] ~= nil then
                self:Broadcast({ t = CardSync.TYPE_SUBS, re = announcer, tier = message.tier,
                    s = digests.SubsOf(now, differing), x = message.x })
            end
        end)
    end
    if not self:Later(delay, send) then
        send()
    end
end

-- The announcer named the sub-piles it wants from this add-on: sends its
-- cards in them.
function Sync:OnWant(message, announcer, store)
    if not self:isTier(message.tier) or not addon.CardDigest.IsSubList(message.w) then
        return
    end
    local cards = addon.CardDigest.CardsIn(self:TierCards(store, message.tier), message.w, self:checkpointer())
    self:SendChunks(cards, { re = announcer, tier = message.tier, x = message.x })
end

-- Hearing ------------------------------------------------------------------------

-- A message heard from `sender` (a name as the game reports it), on the
-- officer channel when `officerChannel`: worked on in the background,
-- after anything heard before it.
function Sync:Receive(message, sender, officerChannel)
    if not CardSync.IsMessage(message) then
        return
    end
    -- The officers' tier only ever comes on the officer channel, and only
    -- an officer's add-on works on it.
    if message.tier ~= nil and addon.CardRules.IsOfficerTier(message.tier)
        and (not officerChannel or not self.selfIsOfficer())
    then
        return
    end
    self:Queue(function()
        self:Process(message, sender, officerChannel)
    end)
end

-- Merges each of `cards`, heard from `sender`, that the rules accept;
-- officer-only ones only when they came on the officer channel
-- (`officerChannel`) to an officer's add-on. Returns the accepted cards (an
-- empty list when nothing was).
function Sync:Merge(cards, sender, officerChannel)
    local accepted = {}
    local store, rules = self.context()
    if store == nil or type(cards) ~= "table" then
        return accepted
    end
    local ordered = CardSync.InMergeOrder(cards)
    local index
    local officers = officerChannel == true and self.selfIsOfficer()
    -- A Guild Log card judged a copy is judged again once the rest are in,
    -- alongside the other copies: what separates it from a card already
    -- held may come later in the batch, or be one of them.
    local copies = {}
    for index = 1, #ordered do
        local card = ordered[index]
        if self:CarriesCard(card) and (officers or not addon.CardRules.IsOfficerOnly(card.k)) then
            local ok, why = rules:Judge(card)
            if ok and store:Merge(card) then
                table.insert(accepted, card)
            elseif not ok and why == addon.CardRules.REFUSED_COMPACTED then
                table.insert(copies, card)
            end
        end
        self:Checkpoint()
    end
    for index = 1, #copies do
        if rules:Judge(copies[index], copies) and store:Merge(copies[index]) then
            table.insert(accepted, copies[index])
        end
    end
    if accepted[1] ~= nil then
        bump("cardBatches")
        self.onMerged(accepted, sender)
    end
    return accepted
end

-- Works on one heard message.
function Sync:Process(message, sender, officerChannel)
    local store = self.context()
    if store == nil then
        return
    end
    local senderKey = self.keyOf(sender)
    local selfKey = self.selfKey()
    -- The game echoes guild messages back to their sender.
    if senderKey == nil or senderKey == selfKey then
        return
    end
    if message.t == CardSync.TYPE_CARDS then
        if type(message.c) ~= "table" then
            return
        end
        if holdsDate(message.c) then
            bump("dateMessagesHeard")
        end
        self:Merge(message.c, sender, officerChannel)
        self.onSynced()
        if message.re ~= nil and message.re == selfKey then
            self:OnReplyChunk(message, senderKey, store)
        end
    elseif message.t == CardSync.TYPE_DIGEST then
        self.onSynced()
        self:OnDigest(message, senderKey, store)
    elseif message.t == CardSync.TYPE_SUBS then
        -- Someone answered that announcement, so this add-on doesn't; an
        -- officer still does unless another officer answered.
        if type(message.re) == "string" then
            if selfKey == nil or not self.isOfficer(selfKey) or self.isOfficer(senderKey) then
                self.replies[message.re .. "#" .. tostring(message.tier)] = nil
            end
            if message.re == selfKey then
                self:OnSubs(message, senderKey, store)
            end
        end
    elseif message.t == CardSync.TYPE_WANT then
        if message.to == selfKey then
            self:OnWant(message, senderKey, store)
        end
    end
end

-- Status ----------------------------------------------------------------------------

-- Where v2 sync stands, or nil without a guild:
--   catchingUp  the tier being caught up on, or nil
--   official    whether the guild has an official roster (an origin card)
--   waiting     how many of this user's requests wait for an officer
function Sync:Status()
    local store = self.context()
    if store == nil then
        return nil
    end
    local state = self.catchUp
    return {
        catchingUp = state and self:Tiers()[state.tier] or nil,
        official = store:Holds({ addon.CardRules.KIND_ORIGIN }),
        waiting = self.waitingRequests(),
    }
end

-- What `/agf probe sync` prints: card counts and pile checksums per tier,
-- the origin card, and waiting requests and receipts. Changes nothing.
-- `formatTime(timestamp)` -> text.
function Sync:ProbeLines(formatTime)
    local store = self.context()
    if store == nil then
        return { "Not in a guild." }
    end
    local lines = {}
    local tiers = self:Tiers()
    local index
    for index = 1, #tiers do
        local cards = self:TierCards(store, tiers[index])
        local digest = addon.CardDigest.Of(cards)
        table.insert(lines, "Tier " .. tiers[index] .. ": " .. #cards .. " card" .. (#cards == 1 and "" or "s")
            .. " (" .. table.concat(addon.CardRules.KindsOf(tiers[index]), ", ") .. ")")
        table.insert(lines, "  Digest: " .. table.concat(digest.piles, " "))
    end
    local origins = store:List({ addon.CardRules.KIND_ORIGIN })
    if origins[1] == nil then
        table.insert(lines, "Origin: none, the guild has no official roster yet")
    else
        local origin = origins[1]
        table.insert(lines, "Origin: published by " .. tostring(origin.a) .. " (" .. tostring(origin.v) .. "), "
            .. formatTime(origin.t))
    end
    local state = self.catchUp
    if state ~= nil then
        table.insert(lines, "Catching up: tier " .. tostring(tiers[state.tier]) .. ", round " .. state.round)
    end
    table.insert(lines, "Waiting requests: " .. self.waitingRequests())
    table.insert(lines, "Receipts: " .. #store:List({ addon.CardRules.KIND_RECEIPT }))
    return lines
end
