local _, addon = ...

-- The Guild LFG Board's messages between add-on users, and their
-- validation. Every message is a table { v = VERSION, t = type, ... } sent
-- to the guild through the add-on's comm endpoint. A message with another
-- version, a type this version doesn't know, or fields of the wrong shape
-- is ignored, so mixed add-on versions in one guild never break each
-- other. Types are prefixed "lfg-"; the Group Finder's old "gf-" messages
-- are never understood here. Pure: it never touches the game.
local LfgProtocol = {
    VERSION = 1,
    PREFIX = "lfg-",
    -- { v, t, k = purpose kind, p = purpose text?, lo, hi = level range?,
    -- r = open roles (dungeon only), s = size, x = most players, no = note?,
    -- mb = the members, each { n = name, c = class token?, l = level?,
    -- r = role?, h = true for a slot held while they log over?, lf = true
    -- for one a held listing still shows who has left the party?, rm = the
    -- realm of one from another realm than the lister's? }, aj =
    -- accepts Ask to join, ct = true when the sender is
    -- the contact for a party whose leader isn't in the guild, li = which
    -- of the sender's listings it is?, g = the sender's guild?, pi = the
    -- party's ID (first lister's key and the time), which outlives its
    -- leader?, di = the dungeon's id (a dungeon listing)?, sh = true when
    -- shared with partners? }: the
    -- sender's party listing, re-sent every HEARTBEAT_SECONDS while it
    -- lasts. The sender leads it, or is its contact. An add-on that doesn't
    -- know `g`, `pi`, `di` or `sh` still takes it.
    TYPE_LISTING = "lfg-listing",
    -- { v, t, lf = true when the sender left the party, g = the sender's
    -- guild?, pi = the party's ID? }: the sender's
    -- listing ended. One that ended by leaving can be handed on. It also
    -- ends the sender's party announcement (TYPE_PARTY).
    TYPE_END = "lfg-end",
    -- { v, t, s = size, mb = the members, each { n = name, c = class
    -- token?, l = level? }, w = where it is (a dungeon or zone)?, g = the
    -- sender's guild? }: the
    -- party the sender leads, unlisted, with a guildmate in it: Playing on
    -- guildmates' boards, with nothing to join. Re-sent every
    -- HEARTBEAT_SECONDS while it lasts; a listing of the party replaces it.
    -- An add-on that doesn't know the type ignores it.
    TYPE_PARTY = "lfg-party",
    -- { v, t, ld = the party leader's name, g = the sender's guild? }: the
    -- sender claims contact for their party, whose leader isn't in the
    -- guild. The party's other guildmates stop being asked about it. It goes
    -- over the Fellowship's channel too, so a linked guild's add-ons hear it.
    TYPE_CONTACT = "lfg-contact",
    -- { v, t, r = the role asked for (dungeon only)?, l = level, c = class
    -- token?, g = the sender's guild?, d = the dungeon wanted (an open run
    -- only, one of its dungeons' ids)? }: whispered to a listing's leader,
    -- asking to join it as the sender's current character. The guild lets
    -- a linked or partner guild's player ask.
    TYPE_ASK = "lfg-ask",
    -- { v, t, a = one of ANSWERS, or MOVED with to = the party's lister now }:
    -- whispered back to whoever asked. MOVED comes from a party's old
    -- leader (the lead was passed on): the asker asks `to` instead. An
    -- add-on that doesn't know it rejects the answer, and the ask expires.
    TYPE_ANSWER = "lfg-answer",
    ANSWERS = { invited = true, declined = true, expired = true, roleFilled = true },
    MOVED = "moved",
    -- { v, t, y = true to post the open slot, false to keep it off }: a
    -- guildmate in the sender's party answered "Someone left — fill the
    -- empty slot?". The others stop being asked.
    TYPE_SLOT = "lfg-slot",
    -- { v, t, r = a role, q = the request's number?, rf = true? }:
    -- whispered to the party's lister by a member choosing their own role
    -- in the party (on the board, not the game's party menu). The lister's
    -- listing then shows it; when the role isn't open, the lister whispers
    -- it back with rf (refused) and the request's q.
    TYPE_ROLE = "lfg-role",
    -- { v, t, a = one of REPLIES, li }: whispered to a listing's leader by a
    -- guildmate it nudged who chose Snooze ("busy") or Ignore ("ignored"),
    -- for Who might join. An add-on that doesn't know it ignores it.
    TYPE_REPLY = "lfg-reply",
    REPLIES = { busy = true, ignored = true },
    -- The login hand-off (LfgHandoff). { v, t, q = the request's id }: the
    -- sender just logged in and asks the guild (and the Fellowship's
    -- channel) for the partner groups they hold.
    TYPE_PARTNERS_ASK = "lfg-partners-ask",
    -- { v, t, q }: the sender answers request q; the others stay quiet.
    TYPE_PARTNERS_TAKEN = "lfg-partners-taken",
    -- { v, t, q, ls = the partner listings, each { m = its TYPE_LISTING
    -- message, sd = its sender, ag = how many seconds ago it was heard },
    -- pr = the other Fellowships' presences heard, each { g = their guilds,
    -- p = their partners, ag }? }: whispered to whoever asked. The
    -- presences come too, so the partners show as connected at once.
    TYPE_PARTNERS = "lfg-partners",
    -- "I'm available" (LfgAvailability). { v, t, d = the dungeons' ids
    -- (1 to MOST_DUNGEONS)?, an = true for anything in the
    -- player's level range (exactly one of d and an), no = note?, al = true
    -- when willing to switch to an alt?, sh = true when partner guilds see
    -- it?, l = the character's level?, c = its class token?, g = the
    -- sender's guild? }: the sender's player is available, re-sent every
    -- HEARTBEAT_SECONDS while it lasts. An add-on that doesn't know the
    -- type ignores it.
    TYPE_AVAILABLE = "lfg-avail",
    -- { v, t, g? }: the sender's availability ended.
    TYPE_AVAILABLE_END = "lfg-avail-end",
    -- The AGF invite (LfgInvite). { v, t, d = the dungeon's name, n = the
    -- character invited, r = the role?, lo, hi = the dungeon's levels?, i =
    -- the invite's number, echoed by its answer or hold }:
    -- whispered by a leader to an available player's online character. An
    -- add-on that doesn't know the type ignores it.
    TYPE_INVITE = "lfg-invite",
    -- { v, t, a = one of INVITE_ANSWERS, n = the character invited, i? }:
    -- whispered back to the leader.
    TYPE_INVITE_ANSWER = "lfg-invite-answer",
    INVITE_ANSWERS = { accepted = true, declined = true },
    -- { v, t, n = the character invited, a = the alt they're logging over
    -- to, r = its role?, c = its class token?, l = its level?, i? }: whispered
    -- back to the leader for Accept on an alt. The leader holds the slot
    -- for the alt (a listing's member with h = true) until it arrives.
    TYPE_HOLD = "lfg-hold",
    -- { v, t, a = the alt }: whispered by the leader to the alt when they
    -- reopen the slot held for it.
    TYPE_RELEASE = "lfg-release",
    -- The lead hand-off (LfgLeadHandoff). { v, t, pi = the party's ID, k, p,
    -- lo, hi, di, rr, cd = the purpose as a listing carries it (a run's
    -- range and chosen dungeon too), no = note?, sh = true when shared with
    -- partners?, gs = true when the purpose is a guess?, la = when it was
    -- first listed, li = which of its lister's listings it is?, hm = the
    -- members it was held as?, hs = the slots held for players logging
    -- over?, op = the one role posted for?, ra = true for a run kept open to
    -- any dungeon? }: whispered by a party's old leader to the player they passed
    -- the lead to, who takes the listing over exactly. An add-on that
    -- doesn't know the type ignores it.
    TYPE_LEAD = "lfg-lead",
    HEARTBEAT_SECONDS = 60,
    -- Guild messages go out live and, for older add-ons, again under the
    -- sync prefix: a copy heard within this long is the same message.
    COPY_SECONDS = 10,
    -- The most characters a note or a free-text purpose holds.
    TEXT_LETTERS = 60,
    -- The largest party a listing can carry: a raid.
    MOST_PLAYERS = 40,
    -- The most dungeons one availability names.
    MOST_DUNGEONS = 20,
    -- A run (WoW Forever, see LfgRun) also carries rr = its range: "all",
    -- a highest dungeon level, or the dungeons' ids; once the runner
    -- chooses one, cd = its id (and p names it). An add-on that doesn't know
    -- the kind drops it.
    KINDS = { dungeon = true, questing = true, raid = true, other = true, run = true },
}
addon.LfgProtocol = LfgProtocol

local ROLES = { tank = true, healer = true, dps = true }

-- The number of characters in `text`, counting each UTF-8 character once.
function LfgProtocol.Length(text)
    local _, count = string.gsub(text or "", "[^\128-\191]", "")
    return count
end

local function isText(value)
    return type(value) == "string" and value ~= ""
end

local function isShortText(value)
    return isText(value) and LfgProtocol.Length(value) <= LfgProtocol.TEXT_LETTERS
end

local function isCount(value, low, high)
    return type(value) == "number" and value == math.floor(value) and value >= low and value <= high
end

local function isLevel(value)
    return type(value) == "number" and value >= 1 and value == math.floor(value)
end

-- A list of distinct roles, possibly empty.
local function isOpenRoles(roles)
    if type(roles) ~= "table" or #roles > 3 then
        return false
    end
    local seen = {}
    local index
    for index = 1, #roles do
        if not ROLES[roles[index]] or seen[roles[index]] then
            return false
        end
        seen[roles[index]] = true
    end
    return true
end

local function isMember(member)
    return type(member) == "table" and isText(member.n)
        and (member.c == nil or isText(member.c))
        and (member.l == nil or isLevel(member.l))
        and (member.r == nil or ROLES[member.r] == true)
        and (member.h == nil or member.h == true)
        and (member.lf == nil or member.lf == true)
        and (member.rm == nil or isText(member.rm))
end

-- A list of members (a handed-over listing's held ones), possibly empty.
local function isMemberList(members)
    if type(members) ~= "table" or #members > LfgProtocol.MOST_PLAYERS then
        return false
    end
    local index
    for index = 1, #members do
        if not isMember(members[index]) then
            return false
        end
    end
    return true
end

local function isMembers(members, size)
    if type(members) ~= "table" or #members ~= size then
        return false
    end
    local index
    for index = 1, #members do
        if not isMember(members[index]) then
            return false
        end
    end
    return true
end

local function isRange(message)
    if message.lo == nil and message.hi == nil then
        return true
    end
    return isLevel(message.lo) and isLevel(message.hi) and message.lo <= message.hi
end

-- A list of short texts (a presence's guild names).
local function isNames(list)
    if type(list) ~= "table" then
        return false
    end
    local index
    for index = 1, #list do
        if not isShortText(list[index]) then
            return false
        end
    end
    return true
end

-- A dungeon id: the Dungeon Finder's number, or the static table's text.
local function isDungeonId(value)
    return isShortText(value) or isCount(value, 1, math.huge)
end

-- 1 to MOST_DUNGEONS dungeon ids.
local function isDungeonIds(list)
    if type(list) ~= "table" or list[1] == nil or #list > LfgProtocol.MOST_DUNGEONS then
        return false
    end
    local index
    for index = 1, #list do
        if not isDungeonId(list[index]) then
            return false
        end
    end
    return true
end

-- A run's range: "all", a highest dungeon level, or dungeon ids.
local function isRunRange(range)
    if range == "all" or isLevel(range) then
        return true
    end
    return isDungeonIds(range)
end

local CHECKS = {
    [LfgProtocol.TYPE_LISTING] = function(message)
        if not LfgProtocol.KINDS[message.k] or not isRange(message) then
            return false
        end
        -- Every kind but a raid names what it's for.
        if message.k ~= "raid" and not isShortText(message.p) then
            return false
        end
        if message.k == "raid" and message.p ~= nil and not isShortText(message.p) then
            return false
        end
        if message.k == "dungeon" then
            if not isOpenRoles(message.r) then
                return false
            end
        elseif message.r ~= nil then
            return false
        end
        if message.k == "run" then
            if not isRunRange(message.rr) then
                return false
            end
        elseif message.rr ~= nil then
            return false
        end
        -- A run's chosen dungeon, by id.
        if message.cd ~= nil and (message.k ~= "run" or not isDungeonId(message.cd)) then
            return false
        end
        return isCount(message.x, 1, LfgProtocol.MOST_PLAYERS) and isCount(message.s, 1, message.x)
            and isMembers(message.mb, message.s)
            and (message.no == nil or isShortText(message.no))
            and type(message.aj) == "boolean"
            and (message.ct == nil or message.ct == true)
            and (message.li == nil or isShortText(message.li))
            and (message.g == nil or isShortText(message.g))
            and (message.pi == nil or isShortText(message.pi))
            and (message.di == nil or message.k == "dungeon" and isDungeonId(message.di))
            and (message.sh == nil or message.sh == true)
    end,
    [LfgProtocol.TYPE_END] = function(message)
        return (message.lf == nil or message.lf == true) and (message.g == nil or isShortText(message.g))
            and (message.pi == nil or isShortText(message.pi))
    end,
    [LfgProtocol.TYPE_PARTY] = function(message)
        return isCount(message.s, 2, LfgProtocol.MOST_PLAYERS) and isMembers(message.mb, message.s)
            and (message.w == nil or isShortText(message.w))
            and (message.g == nil or isShortText(message.g))
    end,
    [LfgProtocol.TYPE_CONTACT] = function(message)
        return isShortText(message.ld) and (message.g == nil or isShortText(message.g))
    end,
    [LfgProtocol.TYPE_ASK] = function(message)
        return (message.r == nil or ROLES[message.r] == true) and isLevel(message.l)
            and (message.d == nil or isDungeonId(message.d))
            and (message.c == nil or isShortText(message.c))
            and (message.g == nil or isShortText(message.g))
    end,
    [LfgProtocol.TYPE_ANSWER] = function(message)
        if message.a == LfgProtocol.MOVED then
            return isShortText(message.to)
        end
        return LfgProtocol.ANSWERS[message.a] == true and message.to == nil
    end,
    [LfgProtocol.TYPE_SLOT] = function(message)
        return type(message.y) == "boolean"
    end,
    [LfgProtocol.TYPE_ROLE] = function(message)
        return ROLES[message.r] == true and (message.rf == nil or message.rf == true)
            and (message.q == nil or isCount(message.q, 1, math.huge))
    end,
    [LfgProtocol.TYPE_REPLY] = function(message)
        return LfgProtocol.REPLIES[message.a] == true and (message.li == nil or isShortText(message.li))
    end,
    [LfgProtocol.TYPE_LEAD] = function(message)
        if not isShortText(message.pi) or not LfgProtocol.KINDS[message.k] or not isRange(message) then
            return false
        end
        if message.k == "raid" then
            if message.p ~= nil and not isShortText(message.p) then
                return false
            end
        elseif not isShortText(message.p) then
            return false
        end
        -- A dungeon and a run are rebuilt from their levels.
        if message.k == "dungeon" and (message.lo == nil or message.hi == nil) then
            return false
        end
        if message.k == "run" and message.hi == nil then
            return false
        end
        if message.k == "run" then
            if not isRunRange(message.rr) then
                return false
            end
        elseif message.rr ~= nil then
            return false
        end
        return (message.cd == nil or message.k == "run" and isDungeonId(message.cd))
            and (message.ra == nil or message.ra == true and message.k == "run" and message.cd == nil)
            and (message.op == nil or ROLES[message.op] == true)
            and (message.di == nil or message.k == "dungeon" and isDungeonId(message.di))
            and (message.no == nil or isShortText(message.no))
            and (message.sh == nil or message.sh == true)
            and (message.gs == nil or message.gs == true)
            and type(message.la) == "number" and message.la >= 0
            and (message.li == nil or isShortText(message.li))
            and (message.hm == nil or isMemberList(message.hm))
            and (message.hs == nil or isMemberList(message.hs))
    end,
    [LfgProtocol.TYPE_PARTNERS_ASK] = function(message)
        return isShortText(message.q)
    end,
    [LfgProtocol.TYPE_PARTNERS_TAKEN] = function(message)
        return isShortText(message.q)
    end,
    [LfgProtocol.TYPE_PARTNERS] = function(message)
        if not isShortText(message.q) or type(message.ls) ~= "table" then
            return false
        end
        local index
        for index = 1, #message.ls do
            local entry = message.ls[index]
            if type(entry) ~= "table" or not isShortText(entry.sd) or not isCount(entry.ag, 0, math.huge)
                or type(entry.m) ~= "table" or entry.m.t ~= LfgProtocol.TYPE_LISTING
                or not LfgProtocol.IsValid(entry.m)
            then
                return false
            end
        end
        if message.pr == nil then
            return true
        end
        if type(message.pr) ~= "table" then
            return false
        end
        for index = 1, #message.pr do
            local presence = message.pr[index]
            if type(presence) ~= "table" or not isCount(presence.ag, 0, math.huge)
                or not isNames(presence.g) or not isNames(presence.p)
            then
                return false
            end
        end
        return true
    end,
    [LfgProtocol.TYPE_AVAILABLE] = function(message)
        if message.an ~= nil then
            if message.an ~= true or message.d ~= nil then
                return false
            end
        else
            if not isDungeonIds(message.d) then
                return false
            end
        end
        return (message.no == nil or isShortText(message.no))
            and (message.al == nil or message.al == true)
            and (message.sh == nil or message.sh == true)
            and (message.l == nil or isLevel(message.l))
            and (message.c == nil or isShortText(message.c))
            and (message.g == nil or isShortText(message.g))
    end,
    [LfgProtocol.TYPE_AVAILABLE_END] = function(message)
        return message.g == nil or isShortText(message.g)
    end,
    [LfgProtocol.TYPE_INVITE] = function(message)
        return isShortText(message.d) and isShortText(message.n) and (message.r == nil or ROLES[message.r] == true)
            and isRange(message) and (message.i == nil or isLevel(message.i))
    end,
    [LfgProtocol.TYPE_INVITE_ANSWER] = function(message)
        return LfgProtocol.INVITE_ANSWERS[message.a] == true and isShortText(message.n)
            and (message.i == nil or isLevel(message.i))
    end,
    [LfgProtocol.TYPE_HOLD] = function(message)
        return isShortText(message.n) and isShortText(message.a) and (message.r == nil or ROLES[message.r] == true)
            and (message.c == nil or isShortText(message.c)) and (message.l == nil or isLevel(message.l))
            and (message.i == nil or isLevel(message.i))
    end,
    [LfgProtocol.TYPE_RELEASE] = function(message)
        return isShortText(message.a)
    end,
}

-- Every Guild LFG Board message type, for routing.
LfgProtocol.TYPES = {}
local type_
for type_ in pairs(CHECKS) do
    LfgProtocol.TYPES[type_] = true
end

-- A listing message carrying `fields` (k, p, lo, hi, r, rr, s, x, no, mb, aj, ct),
-- as LfgListing's Announcement gives them.
function LfgProtocol.Listing(fields)
    local message = { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_LISTING }
    local name, value
    for name, value in pairs(fields) do
        message[name] = value
    end
    return message
end

-- The listing's end; `left` when it ended because the sender left the
-- party; `partyId` the ended listing's party ID (or nil).
function LfgProtocol.End(left, partyId)
    return { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_END, lf = left == true or nil, pi = partyId }
end

-- The lead hand-off carrying `fields` (see TYPE_LEAD), as LfgLeadHandoff
-- gives them.
function LfgProtocol.Lead(fields)
    local message = { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_LEAD }
    local name, value
    for name, value in pairs(fields) do
        message[name] = value
    end
    return message
end

-- The sender's unlisted party: `members` ({ name, classToken?, level? },
-- the leader first) and where it is (`place`, a dungeon or zone, or nil).
function LfgProtocol.Party(members, place)
    local list = {}
    local index
    for index = 1, #members do
        local member = members[index]
        list[index] = { n = member.name, c = member.classToken, l = member.level }
    end
    return { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_PARTY, s = #list, mb = list, w = place }
end

-- A contact claim for the party led by `leaderName`.
function LfgProtocol.Contact(leaderName)
    return { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_CONTACT, ld = leaderName }
end

-- Asking to join as `role` (a dungeon's; nil otherwise), at `level`, as a
-- `classToken`, from `guild` (the asker's guild's name, or nil), for
-- `dungeon` (an open run's dungeon id, or nil).
function LfgProtocol.Ask(role, level, classToken, guild, dungeon)
    return { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_ASK, r = role, l = level, c = classToken, g = guild,
        d = dungeon }
end

-- The answer `answer` (invited, declined, expired or roleFilled) to an ask;
-- MOVED names where the party went (`to`, the new lister's name).
function LfgProtocol.Answer(answer, to)
    return { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_ANSWER, a = answer, to = to }
end

-- The AGF invite to join `dungeon` (its name) as character `name`, in
-- `role` (or nil), with the dungeon's levels (`low` and `high`, or nil);
-- `id` numbers it, so its answer can't be taken for a later one's.
function LfgProtocol.Invite(dungeon, name, role, low, high, id)
    return { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_INVITE, d = dungeon, n = name, r = role, lo = low,
        hi = high, i = id }
end

-- The invited player's `answer` (accepted or declined) for character
-- `name`, to the invite numbered `id`.
function LfgProtocol.InviteAnswer(answer, name, id)
    return { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_INVITE_ANSWER, a = answer, n = name, i = id }
end

-- Accept on an alt: the invite (numbered `id`) for character `name` taken
-- by `alt` ({ name, role?, classToken?, level? }).
function LfgProtocol.Hold(name, alt, id)
    return { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_HOLD, n = name, a = alt.name, r = alt.role,
        c = alt.classToken, l = alt.level, i = id }
end

-- The slot held for `alt` (its name) was reopened.
function LfgProtocol.Release(alt)
    return { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_RELEASE, a = alt }
end

-- The answer to "fill the empty slot?": `yes` posts it.
function LfgProtocol.Slot(yes)
    return { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_SLOT, y = yes == true }
end

-- A message's contents as one string, so two copies of it (the live one
-- and the one under the sync prefix) can be told for the same: its fields
-- in order, nested tables (the members, the open roles) included.
function LfgProtocol.Fingerprint(message)
    local function flat(value, depth)
        if type(value) ~= "table" then
            return type(value) .. ":" .. tostring(value)
        end
        if depth > 3 then
            return "{...}"
        end
        local keys = {}
        local key
        for key in pairs(value) do
            table.insert(keys, key)
        end
        table.sort(keys, function(a, b)
            return tostring(a) < tostring(b)
        end)
        local parts = {}
        local index
        for index = 1, #keys do
            parts[index] = tostring(keys[index]) .. "=" .. flat(value[keys[index]], depth + 1)
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    return flat(message, 0)
end

-- Why `message` isn't understood ("version 2", "unknown type", or for a
-- listing the first field that's wrong), or nil when it is. For /agf probe
-- lfg, so a listing that never shows can be traced.
function LfgProtocol.Problem(message)
    if type(message) ~= "table" then
        return "not a table"
    end
    if message.v ~= LfgProtocol.VERSION then
        return "version " .. tostring(message.v)
    end
    local check = CHECKS[message.t]
    if check == nil then
        return "unknown type " .. tostring(message.t)
    end
    if check(message) == true then
        return nil
    end
    if message.t ~= LfgProtocol.TYPE_LISTING then
        return "bad fields"
    end
    local checks = {
        { "kind", LfgProtocol.KINDS[message.k] == true },
        { "levels", isRange(message) },
        { "purpose", message.k == "raid" and (message.p == nil or isShortText(message.p)) or isShortText(message.p) },
        { "roles", message.k == "dungeon" and isOpenRoles(message.r) or message.k ~= "dungeon" and message.r == nil },
        { "run", message.k == "run" and isRunRange(message.rr) or message.k ~= "run" and message.rr == nil },
        { "chosen", message.cd == nil or message.k == "run" and isShortText(message.cd) },
        { "size", isCount(message.x, 1, LfgProtocol.MOST_PLAYERS) and isCount(message.s, 1, message.x) },
        { "members", isMembers(message.mb, message.s) },
        { "note", message.no == nil or isShortText(message.no) },
        { "asks", type(message.aj) == "boolean" },
        { "contact", message.ct == nil or message.ct == true },
        { "guild", message.g == nil or isShortText(message.g) },
        { "party id", message.pi == nil or isShortText(message.pi) },
        { "dungeon id", message.di == nil or message.k == "dungeon" and isDungeonId(message.di) },
        { "shared", message.sh == nil or message.sh == true },
    }
    local index
    for index = 1, #checks do
        if not checks[index][2] then
            return "bad " .. checks[index][1]
        end
    end
    return "bad fields"
end

-- A party member's own role, `role`, for the lister, as their request
-- number `request`; or, `refused`, the lister's answer that it isn't open.
function LfgProtocol.Role(role, refused, request)
    return { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_ROLE, r = role, rf = refused == true or nil,
        q = request }
end

-- A nudged guildmate's reply, `reply` ("busy" or "ignored"), for the
-- listing's leader, naming the listing it answers (`instance`, its
-- announcement's `li`).
function LfgProtocol.Reply(reply, instance)
    return { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_REPLY, a = reply, li = instance }
end

-- The login hand-off's request `request` (its id).
function LfgProtocol.PartnersAsk(request)
    return { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_PARTNERS_ASK, q = request }
end

-- The claim on request `request`: the sender answers it.
function LfgProtocol.PartnersTaken(request)
    return { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_PARTNERS_TAKEN, q = request }
end

-- The answer to request `request`: `entries` (LfgHandoff.Pack) and
-- `presences` (LfgHandoff.PackPresences), or nil.
function LfgProtocol.Partners(request, entries, presences)
    return { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_PARTNERS, q = request, ls = entries, pr = presences }
end

-- The sender's availability, carrying `fields` (d, an, no, al, sh, l, c),
-- as LfgAvailability gives them.
function LfgProtocol.Available(fields)
    local message = { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_AVAILABLE }
    local name, value
    for name, value in pairs(fields) do
        message[name] = value
    end
    return message
end

-- The sender's availability ended.
function LfgProtocol.AvailableEnd()
    return { v = LfgProtocol.VERSION, t = LfgProtocol.TYPE_AVAILABLE_END }
end

-- Whether `message` is a Guild LFG Board message this version understands.
function LfgProtocol.IsValid(message)
    if type(message) ~= "table" or message.v ~= LfgProtocol.VERSION then
        return false
    end
    local check = CHECKS[message.t]
    return check ~= nil and check(message) == true
end
