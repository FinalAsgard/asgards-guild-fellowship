local _, addon = ...

-- "I'm available": a player who'd run a dungeon without leading one says
-- so, for specific dungeons or for anything their characters are in the
-- level range for, with an optional note, whether they'd switch to an alt,
-- and whether partner guilds (the Greater Fellowship) see it. There's one
-- availability per player: posting again replaces it. It ends when they
-- join any party, log out, or Stop; it never runs out on its own (the
-- keep-alive check asks "still available?" now and then, as for a dungeon
-- listing, see LfgKeepAlive). Its add-on re-announces it every
-- LfgProtocol.HEARTBEAT_SECONDS while it lasts.
--
-- Guildmates' add-ons hold what they hear (Heard): one per player, until it
-- ends, its player logs off, or nothing is heard of it for
-- LfgBoard.STALE_SECONDS (a partner's, LfgReach.PARTNER_STALE_SECONDS).
-- Pure: choices, messages and times are handed in.
local LfgAvailability = {
    -- The most dungeons one availability names.
    MOST_DUNGEONS = addon.LfgProtocol.MOST_DUNGEONS,
    NO_CHOICE = "pick a dungeon, or anything in your level range",
    TOO_MANY = "pick at most 20 dungeons",
    LONG_NOTE = "the note is too long",
    ANYTHING_TEXT = "anything in your level range",
}
addon.LfgAvailability = LfgAvailability

local function copyList(list)
    local copy = {}
    local index
    for index = 1, #(list or {}) do
        copy[index] = list[index]
    end
    return copy
end

-- The player's own availability --------------------------------------------------

local Own = {}
Own.__index = Own

function LfgAvailability.Create()
    return setmetatable({ choice = nil, startedAt = nil, posts = 0 }, Own)
end

-- Why `choice` can't be posted, or nil. choice: { dungeons = list of
-- dungeon ids, anything = true for anything in range, note?, alts =
-- willing to switch to an alt, share = shared with the Greater Fellowship }.
function LfgAvailability.Problem(choice)
    if type(choice) ~= "table" then
        return LfgAvailability.NO_CHOICE
    end
    local dungeons = choice.dungeons or {}
    if choice.anything ~= true and dungeons[1] == nil then
        return LfgAvailability.NO_CHOICE
    end
    if choice.anything ~= true and #dungeons > LfgAvailability.MOST_DUNGEONS then
        return LfgAvailability.TOO_MANY
    end
    if choice.note ~= nil and (type(choice.note) ~= "string"
        or addon.LfgProtocol.Length(choice.note) > addon.LfgProtocol.TEXT_LETTERS)
    then
        return LfgAvailability.LONG_NOTE
    end
    return nil
end

-- Posts `choice` at `now`, replacing any earlier one: true, or false and
-- why not.
function Own:Post(choice, now)
    local problem = LfgAvailability.Problem(choice)
    if problem ~= nil then
        return false, problem
    end
    local note = choice.note
    if type(note) == "string" then
        note = string.gsub(note, "^%s*(.-)%s*$", "%1")
    end
    self.choice = {
        anything = choice.anything == true,
        dungeons = choice.anything == true and {} or copyList(choice.dungeons),
        note = note ~= "" and note or nil,
        alts = choice.alts == true,
        share = choice.share == true,
    }
    self.startedAt = now
    self.posts = self.posts + 1
    return true
end

function Own:IsActive()
    return self.choice ~= nil
end

-- The posted choice (a copy), or nil.
function Own:Choice()
    if self.choice == nil then
        return nil
    end
    local copy = {}
    local name, value
    for name, value in pairs(self.choice) do
        copy[name] = value
    end
    copy.dungeons = copyList(self.choice.dungeons)
    return copy
end

-- When it was posted, or nil.
function Own:StartedAt()
    return self.startedAt
end

-- Which post it is (each new one counts), for keeping a keep-alive check
-- with the post it belongs to.
function Own:Instance()
    return self.choice ~= nil and self.posts or nil
end

-- Whether it shows to partner guilds.
function Own:Shared()
    return self.choice ~= nil and self.choice.share == true
end

-- Ends it. True when it was on.
function Own:End()
    local was = self.choice ~= nil
    self.choice = nil
    self.startedAt = nil
    return was
end

-- Whether it ends now. facts: { grouped = in a party or raid on any
-- character, loggedOut = logging out }.
function LfgAvailability.Ends(facts)
    facts = facts or {}
    return facts.grouped == true or facts.loggedOut == true
end

-- The message announcing it (LfgProtocol.Available), with the character's
-- `level` and `classToken` when known; nil when it's off.
function Own:Message(level, classToken)
    local choice = self.choice
    if choice == nil then
        return nil
    end
    return addon.LfgProtocol.Available({
        d = not choice.anything and copyList(choice.dungeons) or nil,
        an = choice.anything or nil,
        no = choice.note,
        al = choice.alts or nil,
        sh = choice.share or nil,
        l = level,
        c = classToken,
    })
end

-- What it's for, as the drawer's strip says it ("The Deadmines, Shadowfang
-- Keep", or ANYTHING_TEXT): dungeons by name from `catalog` (a
-- DungeonCatalog), in the order chosen; an unknown id shows as itself.
function LfgAvailability.Label(choice, catalog)
    if type(choice) ~= "table" then
        return ""
    end
    if choice.anything then
        return LfgAvailability.ANYTHING_TEXT
    end
    local names = {}
    local index
    for index = 1, #(choice.dungeons or {}) do
        local id = choice.dungeons[index]
        local dungeon = catalog ~= nil and catalog:Get(id) or nil
        names[index] = dungeon ~= nil and dungeon.name or tostring(id)
    end
    return table.concat(names, ", ")
end

-- The dungeons the form offers: those `catalog` holds that any of
-- `levels` (the player's characters' levels) fits, lowest range first.
function LfgAvailability.Dungeons(catalog, levels)
    local offered = {}
    if catalog == nil then
        return offered
    end
    -- No level fits nil: every dungeon, lowest range first.
    local _, all = catalog:Split(nil)
    local index
    for index = 1, #all do
        local dungeon = all[index]
        local fits = false
        local position
        for position = 1, #(levels or {}) do
            if catalog:Fits(dungeon.id, levels[position]) then
                fits = true
            end
        end
        if fits then
            table.insert(offered, dungeon)
        end
    end
    return offered
end

-- New listings for an available player ---------------------------------------
--
-- While the player is available, a new dungeon listing that matches it
-- pulses the LFG icon and prints one chat line, even when nudges are muted;
-- each listing once, however often it's heard again.

-- Whether board listing `listing` matches `choice` (an availability):
-- a dungeon listing for one of its dungeons (by name, from `catalog`), or,
-- for anything in range, one whose range any of `levels` fits (the
-- current character's, and its alts' when it's willing to switch).
function LfgAvailability.Matches(choice, listing, levels, catalog)
    if type(choice) ~= "table" or type(listing) ~= "table" or listing.kind ~= "dungeon" then
        return false
    end
    if choice.anything then
        if type(listing.minLevel) ~= "number" or type(listing.maxLevel) ~= "number" then
            return false
        end
        local index
        for index = 1, #(levels or {}) do
            local level = levels[index]
            if type(level) == "number" and level >= listing.minLevel and level <= listing.maxLevel then
                return true
            end
        end
        return false
    end
    local index
    for index = 1, #(choice.dungeons or {}) do
        local dungeon = catalog ~= nil and catalog:Get(choice.dungeons[index]) or nil
        if dungeon ~= nil and dungeon.name == listing.purpose then
            return true
        end
    end
    return false
end

local Watch = {}
Watch.__index = Watch

-- Which listings an available player has been told about.
function LfgAvailability.Watch()
    return setmetatable({ seen = {} }, Watch)
end

-- A listing's key: its leader and the instance it announces (the same
-- after a gap that dropped it from the board), else when it was first
-- heard (an older sender's).
local function listingKey(listing)
    return tostring(listing.id) .. "@" .. tostring(listing.instance or listing.listedAt)
end

-- Marks `listings` as already there (the player just became available:
-- only new ones count).
function Watch:Seen(listings)
    local index
    for index = 1, #(listings or {}) do
        self.seen[listingKey(listings[index])] = true
    end
end

-- Of `listings`, those `matches(listing)` accepts that weren't told about
-- yet; each is marked, so it's told once.
function Watch:New(listings, matches)
    local fresh = {}
    local index
    for index = 1, #(listings or {}) do
        local listing = listings[index]
        local key = listingKey(listing)
        if not self.seen[key] and matches(listing) then
            self.seen[key] = true
            table.insert(fresh, listing)
        end
    end
    return fresh
end

-- The chat line for `listing`: "<Leader>'s group for <Dungeon> is looking,
-- and you're available for it."
function LfgAvailability.NudgeLine(listing)
    return tostring(listing.leader) .. "'s group for " .. tostring(listing.purpose) ..
        " is looking, and you're available for it."
end

-- Guildmates' availabilities, as heard -----------------------------------------

local Heard = {}
Heard.__index = Heard

function LfgAvailability.Heard()
    return setmetatable({ entries = {} }, Heard)
end

-- Character `key` (named `sender`, of player `player`, its key when the
-- roster doesn't know) announced availability `message` at `now`. It
-- replaces any other of the same player's: there's one a player. `scope`
-- and `guild` as LfgReach.Classify gives them.
function Heard:OnPost(message, key, sender, player, now, scope, guild)
    player = player or key
    local id, entry
    for id, entry in pairs(self.entries) do
        if entry.player == player and id ~= key then
            self.entries[id] = nil
        end
    end
    local known = self.entries[key]
    self.entries[key] = {
        key = key,
        sender = sender,
        name = string.match(sender or "", "^([^%-]+)") or sender or key,
        player = player,
        anything = message.an == true,
        dungeons = copyList(message.d),
        note = message.no,
        alts = message.al == true,
        shared = message.sh == true,
        level = message.l,
        classToken = message.c,
        scope = scope or addon.LfgReach.FELLOWSHIP,
        guild = guild or message.g,
        postedAt = known ~= nil and known.postedAt or now,
        heardAt = now,
    }
end

-- Character `key`'s availability ended (Stop, a party, or logging off).
-- True when one was held.
function Heard:OnEnd(key)
    local held = key ~= nil and self.entries[key] ~= nil
    if held then
        self.entries[key] = nil
    end
    return held
end

local function isStale(entry, now)
    local seconds = entry.scope == addon.LfgReach.PARTNER and addon.LfgReach.PARTNER_STALE_SECONDS
        or addon.LfgBoard.STALE_SECONDS
    return type(now) == "number" and now - entry.heardAt >= seconds
end

-- Character `key`'s availability, unless it's gone stale by `now`.
function Heard:Get(key, now)
    local entry = key ~= nil and self.entries[key] or nil
    if entry == nil or isStale(entry, now) then
        return nil
    end
    return entry
end

-- The availabilities at `now`, oldest post first (then by name); stale
-- ones are dropped.
function Heard:List(now)
    local list = {}
    local key, entry
    for key, entry in pairs(self.entries) do
        if isStale(entry, now) then
            self.entries[key] = nil
        else
            table.insert(list, entry)
        end
    end
    table.sort(list, function(a, b)
        if a.postedAt ~= b.postedAt then
            return a.postedAt < b.postedAt
        end
        return a.key < b.key
    end)
    return list
end

-- Drops every partner availability whose guild isn't in `guilds` (a set of
-- names, or nil for none). True when any went.
function Heard:KeepPartners(guilds)
    local dropped = false
    local key, entry
    for key, entry in pairs(self.entries) do
        if entry.scope == addon.LfgReach.PARTNER and not (guilds ~= nil and guilds[entry.guild] == true) then
            self.entries[key] = nil
            dropped = true
        end
    end
    return dropped
end
