local _, addon = ...

-- Passing a listed party's lead keeps one listing: the old leader hands the
-- listing to the new one, who carries on under the same party ID. (Not the
-- partners login hand-off, LfgHandoff.) Pure: the facts and times are
-- handed in.
--
--   old leader   builds the hand-off from its listing's State (Message) and
--                whispers it to the new leader as an lfg-lead. It then
--                waits for the new leader's listing carrying the party ID,
--                heard on any route; once heard, it withdraws (Heard).
--                Nothing heard in LEAD_HANDOFF_SECONDS (an older add-on, no
--                add-on, a missed event): it stays on as the listing's
--                contact (Timeout) until it hears the party's current
--                leader list it, so the party never drops off the board.
--   new leader   takes a hand-off only from a member of its own party,
--                while it leads (Accept), and takes the listing over
--                exactly (State, then LfgListing's TakeOver).
--   afterwards   the old leader remembers where the party went for
--                MOVED_SECONDS (Moved), to answer a stray ask.
local LfgLeadHandoff = {
    -- How long the old leader waits for the new leader's listing before it
    -- stays on as contact.
    LEAD_HANDOFF_SECONDS = 10,
    -- How long the old leader remembers where the party went.
    MOVED_SECONDS = 5 * 60,
}
addon.LfgLeadHandoff = LfgLeadHandoff

local Protocol = addon.LfgProtocol

-- An id a listing message can carry.
local function carriableId(id)
    return type(id) == "string" and id ~= "" and Protocol.Length(id) <= Protocol.TEXT_LETTERS
        or type(id) == "number" and id >= 1 and id == math.floor(id)
end

local function memberFields(member)
    return { n = member.name, c = member.classToken, l = member.level, r = member.role, rm = member.realm }
end

local function memberOf(field)
    return { name = field.n, classToken = field.c, level = field.l, role = field.r, realm = field.rm }
end

-- The lfg-lead's fields for a listing's `state` (LfgListing's State), as
-- LfgProtocol.Lead takes them; nil without a state or a party ID.
function LfgLeadHandoff.Message(state)
    if type(state) ~= "table" or type(state.partyId) ~= "string" or type(state.purpose) ~= "table" then
        return nil
    end
    local purpose = state.purpose
    local fields = { pi = state.partyId, k = purpose.kind, no = state.note, sh = state.shared == true or nil,
        gs = state.guessed == true or nil, la = state.startedAt or 0, li = state.instance, op = state.openRole }
    if purpose.kind == "dungeon" then
        fields.p = purpose.dungeon.name
        fields.lo = purpose.dungeon.minLevel
        fields.hi = purpose.dungeon.maxLevel
        fields.di = carriableId(purpose.dungeon.id) and purpose.dungeon.id or nil
    elseif purpose.kind == "questing" then
        fields.p = purpose.zone
        fields.lo = purpose.minLevel
        fields.hi = purpose.maxLevel
    elseif purpose.kind == "other" then
        fields.p = purpose.text
    elseif purpose.kind == "run" then
        fields.p = purpose.text
        fields.lo = purpose.minLevel
        fields.hi = purpose.maxLevel
        fields.rr = purpose.range
        fields.cd = state.runChosen ~= nil and state.runChosen.id or nil
        fields.ra = state.runChosen == nil and state.runAnswered == true or nil
    end
    local index
    if state.held ~= nil then
        fields.hm = {}
        for index = 1, #state.held do
            fields.hm[index] = memberFields(state.held[index])
        end
    end
    if state.heldSlots ~= nil and state.heldSlots[1] ~= nil then
        fields.hs = {}
        for index = 1, #state.heldSlots do
            fields.hs[index] = memberFields(state.heldSlots[index])
        end
    end
    return fields
end

-- The listing state an lfg-lead `message` carries (for LfgListing's
-- TakeOver), or nil when it isn't a valid one. A run's chosen dungeon comes
-- as `runChosenId`: the new leader looks it up.
function LfgLeadHandoff.State(message)
    if not Protocol.IsValid(message) or message.t ~= Protocol.TYPE_LEAD then
        return nil
    end
    local purpose
    if message.k == "dungeon" then
        purpose = { kind = "dungeon", dungeon = { id = message.di, name = message.p, minLevel = message.lo,
            maxLevel = message.hi } }
    elseif message.k == "questing" then
        purpose = { kind = "questing", zone = message.p, minLevel = message.lo, maxLevel = message.hi }
    elseif message.k == "raid" then
        purpose = { kind = "raid" }
    elseif message.k == "other" then
        purpose = { kind = "other", text = message.p }
    else
        purpose = { kind = "run", range = message.rr, text = message.p, minLevel = message.lo,
            maxLevel = message.hi }
    end
    local state = { partyId = message.pi, purpose = purpose, note = message.no, shared = message.sh == true,
        guessed = message.gs == true, startedAt = message.la, instance = message.li,
        runChosenId = message.cd, runAnswered = message.ra == true or nil, openRole = message.op, heldSlots = {} }
    local index
    if message.hm ~= nil then
        state.held = {}
        for index = 1, #message.hm do
            state.held[index] = memberOf(message.hm[index])
        end
    end
    for index = 1, #(message.hs or {}) do
        state.heldSlots[index] = memberOf(message.hs[index])
    end
    return state
end

-- A state (State) as a board listing shaped for taking over, which the
-- takeover of a party's board entry uses too: { partyId, kind, purpose (its
-- text), dungeonId, minLevel, maxLevel, runRange, runChosen (an id), note,
-- shared, guessed, listedAt, instance, heldSlots, members, size } (`members`
-- and `size` only for a listing held as the party was).
function LfgLeadHandoff.Listing(state)
    if type(state) ~= "table" then
        return nil
    end
    local purpose = state.purpose
    local listing = { partyId = state.partyId, kind = purpose.kind, note = state.note, shared = state.shared,
        guessed = state.guessed, listedAt = state.startedAt, instance = state.instance,
        heldSlots = state.heldSlots, runChosen = state.runChosenId, runAnswered = state.runAnswered,
        openRole = state.openRole, members = state.held,
        size = state.held ~= nil and #state.held or nil }
    if purpose.kind == "dungeon" then
        listing.purpose = purpose.dungeon.name
        listing.dungeonId = purpose.dungeon.id
        listing.minLevel = purpose.dungeon.minLevel
        listing.maxLevel = purpose.dungeon.maxLevel
    elseif purpose.kind == "questing" then
        listing.purpose = purpose.zone
        listing.minLevel = purpose.minLevel
        listing.maxLevel = purpose.maxLevel
    elseif purpose.kind == "other" then
        listing.purpose = purpose.text
    elseif purpose.kind == "run" then
        listing.purpose = purpose.text
        listing.minLevel = purpose.minLevel
        listing.maxLevel = purpose.maxLevel
        listing.runRange = purpose.range
    end
    return listing
end

-- Whether the player takes the hand-off. facts:
--   fromParty  the sender is another member of the player's party
--   leading    the player leads it now
--   listedAs   the party ID of the player's own live listing, or nil
--   partyId    the party ID the hand-off carries
-- Returns true, or false and why not.
function LfgLeadHandoff.Accept(facts)
    facts = facts or {}
    if facts.fromParty ~= true then
        return false, "not from your party"
    end
    if facts.leading ~= true then
        return false, "you don't lead the party"
    end
    if facts.listedAs ~= nil then
        return false, facts.listedAs == facts.partyId and "already yours" or "you list another party"
    end
    return true
end

-- Whether a heard listing is the party's current leader listing it: `pi`
-- is the party, and it isn't another contact's.
function LfgLeadHandoff.ListsParty(message, partyId)
    return type(message) == "table" and partyId ~= nil and message.pi == partyId and message.ct ~= true
end

-- The party on `listings` (a board's, each { id, leader, partyId, members })
-- the player is in, for a takeover that has no hand-off and no known
-- previous leader: by party ID when `facts.partyId` is known, else the
-- listing whose lister is in the player's party and whose members overlap
-- it. facts:
--   partyId   the party's ID, when known
--   others    the names of the party's other members (bare, as listings
--             show them)
--   names     every member's name, the player's too
-- Nil when none matches.
function LfgLeadHandoff.FindParty(listings, facts)
    facts = facts or {}
    local index
    for index = 1, #(listings or {}) do
        if facts.partyId ~= nil and listings[index].partyId == facts.partyId then
            return listings[index]
        end
    end
    local inParty = {}
    for index = 1, #(facts.names or {}) do
        inParty[facts.names[index]] = true
    end
    local isOther = {}
    for index = 1, #(facts.others or {}) do
        isOther[facts.others[index]] = true
    end
    for index = 1, #(listings or {}) do
        local listing = listings[index]
        if isOther[listing.leader] then
            local shared = 0
            local at
            for at = 1, #(listing.members or {}) do
                if inParty[listing.members[at].name] then
                    shared = shared + 1
                end
            end
            -- The lister and at least one more of the party.
            if shared >= 2 then
                return listing
            end
        end
    end
    return nil
end

-- The old leader's side ------------------------------------------------------------

local Handoff = {}
Handoff.__index = Handoff

function LfgLeadHandoff.Create()
    return setmetatable({ serial = 0 }, Handoff)
end

-- A hand-off of party `partyId` starts at `now` (the lead has gone to
-- someone else). Returns its number, which Timeout takes; one already under
-- way for the party goes on. A new one forgets where the party went before
-- (Moved): that leader no longer has it.
function Handoff:Begin(partyId, now)
    if self.pending ~= nil and self.pending.partyId == partyId then
        return self.pending.serial
    end
    self.moved = nil
    self.serial = self.serial + 1
    self.pending = { partyId = partyId, at = now, serial = self.serial, contact = false }
    return self.serial
end

-- The hand-off under way, { partyId, at, contact }, or nil.
function Handoff:Pending()
    return self.pending
end

-- Whether the old leader stays on as the listing's contact now.
function Handoff:IsContact()
    return self.pending ~= nil and self.pending.contact == true
end

-- Hand-off `serial` waited LEAD_HANDOFF_SECONDS. True when it's still the
-- one under way: the old leader stays on as contact, its listing going on,
-- until the party's leader lists it.
function Handoff:Timeout(serial)
    if self.pending == nil or self.pending.serial ~= serial or self.pending.contact then
        return false
    end
    self.pending.contact = true
    return true
end

-- Someone listed party `partyId` at `now` (their key `key`, named `sender`),
-- and this old leader withdraws: the party's move is remembered for
-- MOVED_SECONDS. False when a hand-off of another party is under way.
function Handoff:Heard(partyId, key, sender, now)
    if self.pending ~= nil and self.pending.partyId ~= partyId then
        return false
    end
    self.pending = nil
    self.moved = { partyId = partyId, key = key, sender = sender, expires = (now or 0) + LfgLeadHandoff.MOVED_SECONDS }
    return true
end

-- Where the party went, { partyId, key, sender }, when it moved within
-- MOVED_SECONDS of `now`; else nil.
function Handoff:Moved(now)
    if self.moved ~= nil and type(now) == "number" and now < self.moved.expires then
        return self.moved
    end
    return nil
end

-- The listing ended some other way (Not looking, the party gone): nothing
-- waits any more.
function Handoff:Cancel()
    self.pending = nil
end
