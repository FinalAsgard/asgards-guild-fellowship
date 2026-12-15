local _, addon = ...

-- Checksums of the cards (CardStore) in one tier, two levels deep, so two
-- add-ons can tell whether they agree, and if not, which small part of
-- their data differs, without sending the cards themselves.
--
-- Every card lands in one of PILES piles and, within it, one of SUB_PILES
-- sub-piles, chosen by what it's about (its kind and subject), so the same
-- card lands in the same place on every add-on. A checksum is the sum of
-- its cards' hashes, which doesn't depend on the order cards are found in;
-- 0 for an empty one. A sub-pile is named by one number:
-- (pile - 1) * SUB_PILES + sub.
--
-- Pure: works on card tables and never touches the game.
local CardDigest = {
    PILES = 16,
    SUB_PILES = 16,
}
addon.CardDigest = CardDigest

local MODULUS = 4294967296
local SEPARATOR = "\31"

-- The same string hash as note fingerprints. Every step stays below 2^53,
-- so it's exact in Lua 5.1's doubles.
local function hash(text)
    local value = 5381
    local index
    for index = 1, #text do
        value = (value * 33 + string.byte(text, index)) % MODULUS
    end
    return value
end

-- The pile (1 to PILES) and sub-pile number of `card`.
function CardDigest.PlaceOf(card)
    local value = hash(card.k .. SEPARATOR .. card.s)
    local pile = value % CardDigest.PILES + 1
    local sub = math.floor(value / CardDigest.PILES) % CardDigest.SUB_PILES + 1
    return pile, (pile - 1) * CardDigest.SUB_PILES + sub
end

local function cardHash(card)
    return hash(table.concat({ card.k, card.s, card.v, tostring(card.t), card.a, tostring(card.g), card.d or "" },
        SEPARATOR))
end

-- The digest of a list of cards: { piles = { checksum, ... }, subs = {
-- [sub-pile] = checksum } } (empty sub-piles left out). `checkpoint`, when
-- given, is called after each card so a scheduler can spread the work
-- across frames.
function CardDigest.Of(cards, checkpoint)
    if addon.PerfCounters ~= nil then
        addon.PerfCounters.Bump("checksums")
    end
    local piles, subs = {}, {}
    local index
    for index = 1, CardDigest.PILES do
        piles[index] = 0
    end
    for index = 1, #cards do
        local card = cards[index]
        local pile, sub = CardDigest.PlaceOf(card)
        local value = cardHash(card)
        piles[pile] = (piles[pile] + value) % MODULUS
        subs[sub] = ((subs[sub] or 0) + value) % MODULUS
        if checkpoint ~= nil then
            checkpoint()
        end
    end
    return { piles = piles, subs = subs }
end

-- Each stored card entry's hash, pile and sub-pile: { hash, pile, sub },
-- keyed by the entry itself. A store replaces an entry rather than
-- changing it, so a changed card is a new key, and a dropped one goes
-- with its entry.
local remembered = setmetatable({}, { __mode = "k" })

-- The digest (as Of) of every card of `kinds` (a list) held in card store
-- `store`, straight from its stored entries, each one's hash remembered
-- for the next time. The same as Of over the same cards. `checkpoint`,
-- when given, is called after each card hashed.
function CardDigest.OfStore(store, kinds, checkpoint)
    local perf = addon.PerfCounters
    if perf ~= nil then
        perf.Bump("checksums")
    end
    local piles, subs = {}, {}
    local index
    for index = 1, CardDigest.PILES do
        piles[index] = 0
    end
    local hits = 0
    for index = 1, #kinds do
        local kind = kinds[index]
        local function add(subject, held)
            local known = remembered[held]
            if known == nil then
                local pile, sub = CardDigest.PlaceOf({ k = kind, s = subject })
                known = { cardHash({ k = kind, s = subject, v = held.v, t = held.t, a = held.a, g = held.g,
                    d = held.d }), pile, sub }
                remembered[held] = known
                if checkpoint ~= nil then
                    checkpoint()
                end
            else
                hits = hits + 1
            end
            piles[known[2]] = (piles[known[2]] + known[1]) % MODULUS
            subs[known[3]] = ((subs[known[3]] or 0) + known[1]) % MODULUS
        end
        if checkpoint == nil then
            store:EachHeld(kind, add)
        else
            -- A checkpoint can yield, and a card merged meanwhile would add
            -- a key to the table being walked: walk a list of the entries
            -- instead. A card replaced after the list is taken is hashed as
            -- it was.
            local subjects, entries = {}, {}
            store:EachHeld(kind, function(subject, held)
                subjects[#subjects + 1] = subject
                entries[#entries + 1] = held
            end)
            local at
            for at = 1, #subjects do
                add(subjects[at], entries[at])
            end
        end
    end
    if hits > 0 and perf ~= nil then
        perf.Bump("checksumHits", hits)
    end
    return { piles = piles, subs = subs }
end

local function isChecksum(value)
    return type(value) == "number" and value >= 0 and value < MODULUS and value == math.floor(value)
end

-- True when `piles` is a list of pile checksums (it came from another
-- add-on).
function CardDigest.IsPiles(piles)
    if type(piles) ~= "table" or #piles ~= CardDigest.PILES then
        return false
    end
    local index
    for index = 1, CardDigest.PILES do
        if not isChecksum(piles[index]) then
            return false
        end
    end
    return true
end

-- The piles where two pile lists differ, in order. Empty when they agree.
function CardDigest.DifferingPiles(mine, theirs)
    local piles = {}
    local index
    for index = 1, CardDigest.PILES do
        if mine[index] ~= theirs[index] then
            table.insert(piles, index)
        end
    end
    return piles
end

-- The sub-pile checksums of `digest` inside `piles` (a list of pile
-- numbers), as { [pile] = { checksum per sub, in order } }, for a reply.
function CardDigest.SubsOf(digest, piles)
    local result = {}
    local index, sub
    for index = 1, #piles do
        local pile = piles[index]
        local list = {}
        for sub = 1, CardDigest.SUB_PILES do
            list[sub] = digest.subs[(pile - 1) * CardDigest.SUB_PILES + sub] or 0
        end
        result[pile] = list
    end
    return result
end

-- The sub-piles where `digest` differs from `theirs` (SubsOf from another
-- add-on), as a sorted list of sub-pile numbers; nil when `theirs` isn't
-- shaped like SubsOf's.
function CardDigest.DifferingSubs(digest, theirs)
    if type(theirs) ~= "table" then
        return nil
    end
    local subs = {}
    local pile, list, sub
    for pile, list in pairs(theirs) do
        if type(pile) ~= "number" or pile < 1 or pile > CardDigest.PILES or pile ~= math.floor(pile)
            or type(list) ~= "table" or #list ~= CardDigest.SUB_PILES
        then
            return nil
        end
        for sub = 1, CardDigest.SUB_PILES do
            if not isChecksum(list[sub]) then
                return nil
            end
            local number = (pile - 1) * CardDigest.SUB_PILES + sub
            if (digest.subs[number] or 0) ~= list[sub] then
                table.insert(subs, number)
            end
        end
    end
    table.sort(subs)
    return subs
end

-- True when `subs` is a list of sub-pile numbers (it came from another
-- add-on).
function CardDigest.IsSubList(subs)
    local count = CardDigest.PILES * CardDigest.SUB_PILES
    if type(subs) ~= "table" or #subs > count then
        return false
    end
    local index
    for index = 1, #subs do
        local sub = subs[index]
        if type(sub) ~= "number" or sub < 1 or sub > count or sub ~= math.floor(sub) then
            return false
        end
    end
    return true
end

-- The cards from `cards` that lie in any of `subs`. `checkpoint`, as for
-- Of.
function CardDigest.CardsIn(cards, subs, checkpoint)
    local wanted = {}
    local index
    for index = 1, #subs do
        wanted[subs[index]] = true
    end
    local found = {}
    for index = 1, #cards do
        local _, sub = CardDigest.PlaceOf(cards[index])
        if wanted[sub] then
            table.insert(found, cards[index])
        end
        if checkpoint ~= nil then
            checkpoint()
        end
    end
    return found
end
