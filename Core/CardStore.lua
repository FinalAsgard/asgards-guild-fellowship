local _, addon = ...

-- Guild sync v2's shared data: a set of cards. Each card says one thing
-- about one subject, and carries when its value was set, who signed it and
-- when it was signed:
--
--   { k = kind, s = subject, v = value, t = value time, a = author, g = signing time,
--     d = adopted from? }
--
-- That's also how a card travels. It's held as data[kind][subject] =
-- { v, t, a, g, d }. An adopted card (see CardRules' Adopt) was re-signed
-- by `a` for its first author `d`, keeping its value and value time. A value only ever changes through Write, which stamps a
-- new card later than the one it replaces, or through Merge, which keeps
-- the newer of two cards. So any two add-ons holding the same cards hold
-- the same data, however the cards reached them.
--
-- Holding a card never depends on knowing what it's about: a card about a
-- character this add-on hasn't seen is kept like any other.
--
-- Pure: the saved table is passed in, and who may write a card is
-- CardRules' business, judged before Merge.
local CardStore = {
    REFUSED_OLDER = "an equal or newer card is already held",
    REFUSED_MALFORMED = "the card is malformed",
}
-- Kinds where the earliest card wins instead (then the lesser author):
-- the guild's origin, so the first officer to publish an official roster
-- keeps it (see Migration), and the first time a player was seen talking
-- from Discord (see DiscordSightings).
CardStore.EARLIEST_WINS = { origin = true, dfirst = true }
addon.CardStore = CardStore

local Store = {}
Store.__index = Store

local function isText(value)
    return type(value) == "string" and value ~= ""
end

local function isTimestamp(value)
    return type(value) == "number" and value > 0 and value == math.floor(value)
end

-- Whether `card` has a card's shape: text kind, subject and author, a
-- string value (empty for none), and whole-second times with the signing
-- no earlier than the value. An adopted card's first author (`d`) may be
-- its signer: an officer who adopts back a card first their own.
function CardStore.IsCard(card)
    return type(card) == "table" and isText(card.k) and isText(card.s) and type(card.v) == "string"
        and isTimestamp(card.t) and isText(card.a) and isTimestamp(card.g) and card.g >= card.t
        and (card.d == nil or isText(card.d))
end

-- Newest wins, for a settings record's own stamp (when, by whom): the later
-- time, then the greater author, so every add-on settles two edits made in
-- the same second the same way.
function CardStore.IsNewerStamp(at, by, heldAt, heldBy)
    if at ~= heldAt then
        return at > heldAt
    end
    return by > (heldBy or "")
end

-- Who first wrote `card`: its author, or for an adopted card, the author
-- it was adopted from.
function CardStore.FirstAuthor(card)
    return card.d or card.a
end

-- Whether card `a` beats card `b`, two cards about the same thing: the
-- later value time, then the greater first author (for EARLIEST_WINS
-- kinds the earlier time, then the lesser first author), then an adopted
-- card over the one it was adopted from, then the later signing, then the
-- greater signer. The value settles the last tie, so even two cards that
-- agree on everything else are ordered the same way everywhere. An
-- adoption keeps the value time, so it never beats a newer edit.
function CardStore.IsNewer(a, b)
    local firstA, firstB = CardStore.FirstAuthor(a), CardStore.FirstAuthor(b)
    if CardStore.EARLIEST_WINS[a.k] then
        if a.t ~= b.t then
            return a.t < b.t
        end
        if firstA ~= firstB then
            return firstA < firstB
        end
    end
    if a.t ~= b.t then
        return a.t > b.t
    end
    if firstA ~= firstB then
        return firstA > firstB
    end
    if (a.d ~= nil) ~= (b.d ~= nil) then
        return a.d ~= nil
    end
    if a.g ~= b.g then
        return a.g > b.g
    end
    if a.a ~= b.a then
        return a.a > b.a
    end
    return a.v > b.v
end

-- Cards grouped by a key their subject gives (see Group), per saved table
-- and kind, so every Store over the same table shares them: built on first
-- use, then kept by put and Remove. Never saved.
local groupings = setmetatable({}, { __mode = "k" })

-- `data` is the saved table the cards live in (created by the caller).
function CardStore.Create(data)
    return setmetatable({ data = data }, Store)
end

-- The card held for (kind, subject), in its travelling form, or nil.
function Store:Get(kind, subject)
    local held = self.data[kind] and self.data[kind][subject]
    if held == nil then
        return nil
    end
    return { k = kind, s = subject, v = held.v, t = held.t, a = held.a, g = held.g, d = held.d }
end

-- The value held for (kind, subject), or nil.
function Store:Value(kind, subject)
    local held = self.data[kind] and self.data[kind][subject]
    return held and held.v
end

-- The grouping kept for `kind`'s cards in this store's table, or nil.
function Store:grouping(kind)
    local kinds = groupings[self.data]
    return kinds and kinds[kind]
end

-- Takes `subject` out of the group it was in.
local function leaveGroup(grouping, subject)
    local key = grouping.keys[subject]
    if key ~= nil then
        grouping.groups[key][subject] = nil
        grouping.keys[subject] = nil
    end
end

-- Puts `subject`, held as `held`, in its group.
local function addToGroup(grouping, subject, held)
    leaveGroup(grouping, subject)
    local key = grouping.keyOf(subject, held)
    if key ~= nil then
        grouping.groups[key] = grouping.groups[key] or {}
        grouping.groups[key][subject] = true
        grouping.keys[subject] = key
    end
end

-- `kind`'s grouping by `keyOf`, made on first use.
function Store:grouped(kind, keyOf)
    local grouping = self:grouping(kind)
    if grouping == nil then
        groupings[self.data] = groupings[self.data] or {}
        grouping = { keyOf = keyOf, groups = {}, keys = {} }
        groupings[self.data][kind] = grouping
        local subject, held
        for subject, held in pairs(self.data[kind] or {}) do
            addToGroup(grouping, subject, held)
        end
    end
    return grouping
end

-- Every key that some held card of `kind` is grouped under (see Group),
-- sorted.
function Store:GroupKeys(kind, keyOf)
    local keys = {}
    local key, members
    for key, members in pairs(self:grouped(kind, keyOf).groups) do
        if next(members) ~= nil then
            table.insert(keys, key)
        end
    end
    table.sort(keys)
    return keys
end

-- How many times a card of each kind was stored or dropped, in any store:
-- kind -> count. See KindRevision.
local kindRevisions = {}

local function touched(kind)
    kindRevisions[kind] = (kindRevisions[kind] or 0) + 1
end

-- Goes up whenever any store holds a new card of `kind` or drops one, so
-- what's worked out from that kind's cards (in whichever partition) can be
-- kept until it changes.
function CardStore.KindRevision(kind)
    return kindRevisions[kind] or 0
end

function Store:put(card)
    touched(card.k)
    self.data[card.k] = self.data[card.k] or {}
    self.data[card.k][card.s] = { v = card.v, t = card.t, a = card.a, g = card.g, d = card.d }
    local grouping = self:grouping(card.k)
    if grouping ~= nil then
        addToGroup(grouping, card.s, self.data[card.k][card.s])
    end
end

-- Stamps a new card saying (kind, subject) is `value`, signed by `author`
-- at `now`: at the later of `now` and one second after the held card, so a
-- new card always beats the one it replaces. The only way to change a
-- value. Returns the card.
function Store:Write(kind, subject, value, author, now)
    local held = self:Get(kind, subject)
    local at = now
    if held ~= nil and held.t >= at then
        at = held.t + 1
    end
    local card = { k = kind, s = subject, v = value, t = at, a = author, g = at }
    self:put(card)
    return card
end

-- Takes in a received card: keeps it when it beats the held one. Returns
-- true, or false and why it was refused. Order-independent and idempotent:
-- the same cards merged in any order, any number of times, end the same.
function Store:Merge(card)
    if not CardStore.IsCard(card) then
        return false, CardStore.REFUSED_MALFORMED
    end
    local held = self:Get(card.k, card.s)
    if held ~= nil and not CardStore.IsNewer(card, held) then
        return false, CardStore.REFUSED_OLDER
    end
    self:put(card)
    return true
end

-- Drops the card held for (kind, subject): only Migration does, for the
-- converted cards of an origin that lost, and GuildLog's compaction, for
-- copies another card holds everything of.
function Store:Remove(kind, subject)
    touched(kind)
    if self.data[kind] ~= nil then
        self.data[kind][subject] = nil
    end
    local grouping = self:grouping(kind)
    if grouping ~= nil then
        leaveGroup(grouping, subject)
    end
end

-- Calls `callback(card)` for every held card of `kind` that
-- `keyOf(subject, held)` (`held` the stored { v, t, a, g, d }) maps to
-- `key`, without walking the kind's other cards. `keyOf` must be the same
-- function on every call for a kind: the first call groups the kind's
-- cards with it, and each card is grouped again when it's replaced.
function Store:Group(kind, keyOf, key, callback)
    local grouping = self:grouped(kind, keyOf)
    local subject
    for subject in pairs(grouping.groups[key] or {}) do
        local card = self:Get(kind, subject)
        if card ~= nil then
            callback(card)
        end
    end
end

-- Calls `callback(card)` for every held card of `kind`.
function Store:Each(kind, callback)
    local subject, held
    for subject, held in pairs(self.data[kind] or {}) do
        callback({ k = kind, s = subject, v = held.v, t = held.t, a = held.a, g = held.g, d = held.d })
    end
end

-- Calls `callback(subject, held)` for every held card of `kind`, with its
-- stored entry ({ v, t, a, g, d }) itself, never copied: for reading only.
function Store:EachHeld(kind, callback)
    local subject, held
    for subject, held in pairs(self.data[kind] or {}) do
        callback(subject, held)
    end
end

-- Whether `held` (an entry EachHeld gave) is still the one held for (kind,
-- subject): not removed or replaced since.
function Store:StillHeld(kind, subject, held)
    return held ~= nil and self.data[kind] ~= nil and self.data[kind][subject] == held
end

-- Every held card of the given kinds (a list), sorted by kind and subject.
function Store:List(kinds)
    local cards = {}
    local index
    for index = 1, #kinds do
        self:Each(kinds[index], function(card)
            table.insert(cards, card)
        end)
    end
    table.sort(cards, function(a, b)
        if a.k ~= b.k then
            return a.k < b.k
        end
        return a.s < b.s
    end)
    return cards
end

-- Whether any card of the given kinds is held.
function Store:Holds(kinds)
    local index
    for index = 1, #kinds do
        if next(self.data[kinds[index]] or {}) ~= nil then
            return true
        end
    end
    return false
end
