local _, addon = ...

-- The login hand-off: partner listings are only re-sent on the Greater
-- channel for the slow keep-alive, so a player logging in asks the guild
-- (and the Fellowship's channel) for the ones guildmates hold. Each add-on
-- holding fresh partner listings waits a random while; the first to finish
-- claims the request (LfgProtocol.TYPE_PARTNERS_TAKEN) and whispers them
-- (TYPE_PARTNERS), and the others, hearing the claim, stay quiet. Pure:
-- times, rolls and the board are handed in.
local LfgHandoff = {
    -- The random wait before answering, in seconds.
    WAIT_LOW = 1,
    WAIT_HIGH = 6,
}
addon.LfgHandoff = LfgHandoff

local Handoff = {}
Handoff.__index = Handoff

-- The answering side: the requests heard, waiting or already answered.
function LfgHandoff.Create()
    return setmetatable({ waiting = {}, done = {} }, Handoff)
end

-- Request `request` from `requester` was heard at `now`. `roll` is a
-- random number in [0, 1). Returns the seconds to wait before answering,
-- or nil when it's already waiting, claimed or answered.
function Handoff:OnAsk(request, requester, now, roll)
    if request == nil or self.waiting[request] ~= nil or self.done[request] then
        return nil
    end
    local wait = LfgHandoff.WAIT_LOW + (LfgHandoff.WAIT_HIGH - LfgHandoff.WAIT_LOW) * (roll or 0)
    self.waiting[request] = { requester = requester, due = (now or 0) + wait }
    return wait
end

-- Someone else claimed request `request`: ours is cancelled.
function Handoff:OnClaim(request)
    if request == nil then
        return
    end
    self.waiting[request] = nil
    self.done[request] = true
end

-- The wait for request `request` is over: who to answer, or nil when
-- someone else claimed it first. Answering claims it.
function Handoff:Take(request)
    local waiting = request ~= nil and self.waiting[request] or nil
    if waiting == nil then
        return nil
    end
    self.waiting[request] = nil
    self.done[request] = true
    return waiting.requester
end

-- Board `listing` back as the TYPE_LISTING message it was heard as.
local function messageOf(listing)
    local members = {}
    local index
    for index = 1, #(listing.members or {}) do
        local member = listing.members[index]
        members[index] = { n = member.name, c = member.classToken, l = member.level, r = member.role }
    end
    local roles
    if listing.openRoles ~= nil then
        roles = {}
        for index = 1, #listing.openRoles do
            roles[index] = listing.openRoles[index]
        end
    end
    return addon.LfgProtocol.Listing({
        k = listing.kind, p = listing.purpose, lo = listing.minLevel, hi = listing.maxLevel, r = roles,
        s = listing.size, x = listing.maxSize, no = listing.note, mb = members, aj = listing.acceptsAsk == true,
        ct = listing.contact == true or nil, li = listing.instance, g = listing.guild,
        pi = listing.partyId, di = listing.dungeonId, sh = listing.shared == true or nil,
    })
end

-- The partner listings among `listings` (a board's, fresh at `now`) as a
-- TYPE_PARTNERS answer's entries; an empty list when there are none.
function LfgHandoff.Pack(listings, now)
    local entries = {}
    local index
    for index = 1, #(listings or {}) do
        local listing = listings[index]
        if listing.scope == addon.LfgReach.PARTNER then
            table.insert(entries, {
                m = messageOf(listing),
                sd = listing.sender,
                ag = math.max(0, math.floor((now or 0) - (listing.heardAt or now or 0))),
            })
        end
    end
    return entries
end

-- The other Fellowships' presences (GreaterFellowshipNetwork's
-- Presences, each { guilds, partners, heard }) as an answer's `pr`, each
-- with how many seconds ago it was heard.
function LfgHandoff.PackPresences(presences, now)
    local packed = {}
    local index
    for index = 1, #(presences or {}) do
        local held = presences[index]
        table.insert(packed, {
            g = held.guilds,
            p = held.partners,
            ag = math.max(0, math.floor((now or 0) - (held.heard or now or 0))),
        })
    end
    return packed
end

-- A handed-over presence (an answer's `pr` entry) as the presence message
-- it was heard as, and when: (message, heardAt), or nil once it's older
-- than `staleSeconds`.
function LfgHandoff.Presence(entry, now, staleSeconds)
    if type(entry) ~= "table" or type(entry.ag) ~= "number" or entry.ag < 0 or entry.ag >= staleSeconds then
        return nil
    end
    local network = addon.GreaterFellowshipNetwork
    return { v = network.VERSION, t = network.TYPE_PRESENCE, g = entry.g, p = entry.p }, (now or 0) - entry.ag
end

-- When a handed-over entry was heard, so it keeps the freshness it had
-- left: `now` less its age, or nil when it's already stale.
function LfgHandoff.HeardAt(entry, now)
    local age = type(entry) == "table" and entry.ag or nil
    if type(age) ~= "number" or age < 0 or age >= addon.LfgReach.PARTNER_STALE_SECONDS then
        return nil
    end
    return (now or 0) - age
end

-- Merges answer `entries` into `board` at `now`. `place(message, sender)`
-- says where each goes: (key, scope, guild), or nil to drop it (not a
-- connected partner's, hidden, full, or our own). An entry is skipped when
-- the board holds that leader's listing (still fresh) or saw it end: whatever we
-- heard live since logging in is newer than the copy, whose age doesn't
-- count its time in transit. Returns how many were taken.
function LfgHandoff.Merge(board, entries, now, place)
    local taken = 0
    local index
    for index = 1, #(entries or {}) do
        local entry = entries[index]
        local heardAt = LfgHandoff.HeardAt(entry, now)
        local key, scope, guild
        if heardAt ~= nil then
            key, scope, guild = place(entry.m, entry.sd)
        end
        if key ~= nil and scope ~= nil and board:Get(key, now) == nil and not board:Gone(key)
            and not board:HasParty(entry.m.pi, now)
        then
            board:OnListing(entry.m, key, entry.sd, heardAt, scope, guild)
            taken = taken + 1
        end
    end
    return taken
end
