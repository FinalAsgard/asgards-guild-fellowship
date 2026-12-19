local _, addon = ...

-- What the LFG button and its drawer show, from the party's state and the
-- board. Pure: the facts are handed in on every Update.
--
-- The count is how many listed groups the current character could join,
-- in a party or not. The gold glow means a relevant group appeared since
-- the drawer was last opened; each new one pulses once (and, when the
-- player wants it, gets a chat line). It never shows in a party, in combat,
-- in an instance or in Do Not Disturb. Groups that appear while in a party
-- or in Do Not Disturb never glow later; ones that appear in combat or an
-- instance glow once that's over, if they're still there. The orange glow
-- (a slot opened in the player's party) wins over gold.
--
-- The drawer's top section, the player's slot, asks whether to list a
-- party with outsiders in it, or the leader what their party is for, while
-- they're being asked; then whether to fill a slot someone left open; else
-- it's the player's party (listed or not) when they're in one or listed,
-- otherwise Start a group. Below it are the groups that fit the player, as
-- cards: role tiles (who's in each filled one, which is the player) and
-- the friends in the group, for its star.
local LfgDrawerModel = {
    -- Not in a party and not listed: Start a group.
    START = "start",
    PARTY = "party",
    -- The leader is asked what their party is for.
    ASK = "ask",
    -- The player is asked whether to list a party with players outside the
    -- guild.
    GATE = "gate",
    -- Someone left the player's full party: fill the empty slot?
    SLOT = "slot",
    -- The keep-alive check: still looking?
    CHECK = "check",
    -- The availability's keep-alive check: still available?
    AVAILABLE_CHECK = "availcheck",
    -- A group member came back on another character: swap them in?
    SWAP = "swap",
    -- A run's first passenger joined: which dungeon?
    RUN_CHOICE = "runchoice",
    -- A leader's AGF invite: join as this character?
    INVITE = "invite",
    -- A held slot.s alt logged in: invite them?
    ARRIVAL = "arrival",
    -- A nudge: a new group that fits the player.
    NUDGE = "nudge",
}
addon.LfgDrawerModel = LfgDrawerModel

local Model = {}
Model.__index = Model

function LfgDrawerModel.Create()
    return setmetatable({ known = {}, unseen = {}, deferred = {} }, Model)
end

-- The role tiles of a group (a listing on the board, or the player's
-- party), each { role, filled, who?, classToken?, you?, holding? (a slot
-- held while they log over) }. A dungeon has
-- one tile a slot: its members in their roles (a member whose role isn't
-- known takes a person tile), then its open roles (those `group.openRoles`
-- asks for, when given) in tank, healer, DPS order. A raid has one person
-- tile, filled when full; any other group a person tile a slot, its
-- members first. `group` is { kind, size, maxSize, members? = { { name?,
-- role?, classToken?, you? } }, openRoles?, tileKind? ("dungeon" for an
-- unlisted party whose members fit a dungeon's roles) }.
function LfgDrawerModel.Tiles(group)
    local tiles = {}
    if type(group) ~= "table" then
        return tiles
    end
    local members = group.members or {}
    local size = math.max(group.size or #members, #members)
    if group.kind == "raid" then
        return { { role = "any", filled = size >= (group.maxSize or 0) } }
    end
    local dungeon = (group.tileKind or group.kind) == "dungeon"
    local index
    for index = 1, size do
        local member = members[index] or {}
        table.insert(tiles, { role = dungeon and member.role or "any", filled = true, who = member.name,
            classToken = member.classToken, you = member.you == true, key = member.key, member = members[index],
            holding = member.holding == true or nil })
    end
    local open = math.max((group.maxSize or 0) - size, 0)
    if not dungeon then
        for index = 1, open do
            table.insert(tiles, { role = "any", filled = false })
        end
        return tiles
    end
    local taken = {}
    for index = 1, #members do
        if members[index].role ~= nil then
            taken[members[index].role] = (taken[members[index].role] or 0) + 1
        end
    end
    local wanted
    if group.openRoles ~= nil then
        wanted = {}
        for index = 1, #group.openRoles do
            wanted[group.openRoles[index]] = true
        end
    end
    local slots = addon.LfgListing.DUNGEON_ROLES
    for index = 1, #slots do
        local slot = slots[index]
        local count
        for count = (taken[slot.role] or 0) + 1, slot.count do
            if open > 0 and (wanted == nil or wanted[slot.role]) then
                table.insert(tiles, { role = slot.role, filled = false })
                open = open - 1
            end
        end
    end
    return tiles
end

-- Whether `members` (each { role }) fit a dungeon's role tiles: one tank,
-- one healer and three DPS. Five DPS don't, and neither does a member
-- whose role isn't known yet: they're shown as person tiles instead, so
-- every member still fills one.
function LfgDrawerModel.FitsRoleRow(members)
    local limits = {}
    local index
    for index = 1, #addon.LfgListing.DUNGEON_ROLES do
        limits[addon.LfgListing.DUNGEON_ROLES[index].role] = addon.LfgListing.DUNGEON_ROLES[index].count
    end
    local counts = {}
    for index = 1, #(members or {}) do
        local role = members[index].role
        if role == nil then
            return false
        end
        counts[role] = (counts[role] or 0) + 1
        if counts[role] > (limits[role] or 0) then
            return false
        end
    end
    return true
end

-- The friends in `listing` (by `isFriend`, function(name) -> true for a
-- starred friend), by name in member order.
local function friendsIn(listing, isFriend)
    local friends = {}
    if type(isFriend) ~= "function" then
        return friends
    end
    local index
    for index = 1, #(listing.members or {}) do
        local name = listing.members[index].name
        if type(name) == "string" and isFriend(name) then
            table.insert(friends, name)
        end
    end
    return friends
end

-- A listing as one appearance: a leader listing again later is new again.
local function keyOf(listing)
    return tostring(listing.id) .. "@" .. tostring(listing.listedAt)
end

-- What to show now. facts:
--   groups    LfgBoard:Groups for the current character ({ relevant, ... })
--   party     nil when not in a party, else { label?, kind?, size, maxSize,
--             openRoles?, note?, slotRole?, guildLine?, solo?, own? }: the
--             party and its listing (guildLine: what Ask in guild would
--             type), if any; slotRole is the role an open slot would be
--             posted as. A player with a live listing and no party has a
--             party too, with `solo` set, so the drawer shows their
--             listing; it doesn't hide the glow as a real party does.
--             `own` marks the player's own listing (Edit and End listing)
--   combat    in combat, a boss encounter or a keystone run
--   instance  in an instance
--   dnd       Do Not Disturb is on
--   slotOpen  a slot opened in the player's party
--   ask       the leader is being asked what their party is for
--   gate      the player is being asked whether to list a party with
--             players outside the guild
--   requests  the Ask to join requests to the player's listing (LfgRequests)
--   requestOf function(id) -> the player's own request to join leader
--             `id`'s listing (LfgBoard:Request), or nil
--   player    { level?, zone? } for Start a group's line
--   isFriend  function(name) -> true for a starred friend, for the cards'
--             stars
--   check     the keep-alive check while it waits for an answer ({ text }:
--             "You're in Westfall, listed for Duskwood."), or nil
--   swap      the Swap prompt for the group's leader ({ text, state =
--             LfgSwap.ASK or SWAP, old, new, buttons = LfgSwap's
--             Buttons }), or nil; it glows orange, as a slot to fill does
--   invite    a leader's AGF invite waiting for the player's answer ({ text,
--             leader }), or nil; it glows orange
--   runChoice the runner's "choose a dungeon?" ({ text, choices = LfgRun's
--             Choices }), or nil; it glows orange too
--   available the player's availability while it's on ({ label: what it's
--             for }), shown as Start a group's "You're available for …"
--             strip, or nil
--   availableCheck the availability's keep-alive check while it waits for
--             an answer ({ text }), or nil
--   nudge     the listing the player is being nudged about, or nil
--   headings  whether the groups' sections carry headings (2+ guilds are
--             linked); without it the drawer looks as it always has
--   tagOf     function(guild) -> that linked guild's tag, for each card's
--             `guildTag` (only with `headings`); a partner's card names its
--             guild instead (`guildTag`, with `plainTag`)
-- The party's `members` ({ name, role?, classToken?, you?, key? }) give
-- its tiles; `listed` marks a party on the board, and `canList` one the
-- player may list (List your party).
-- Returns { count, countMuted = true in a full party (the count shows
-- gray), glow = nil | "gold" | "orange", flash = true while the
-- check waits (the icon flashes gold), fresh = the relevant
-- listings new since the last Update that may pulse, top = { kind,
-- party?, tiles?, player? }, cards = { { listing, tiles, friends,
-- request, guildTag?, plainTag? } } for the relevant groups, in section order, sections = the
-- same cards split by board section ({ scope, label?, cards }, see
-- LfgReach.Sections), requests = the requests to the player }.
-- A card's guild: a linked guild's tag while there are headings, or a
-- partner's guild by name (plain, not a pill).
local function guildTagOf(listing, facts)
    if listing.guild == nil then
        return nil, nil
    end
    if listing.scope == addon.LfgReach.PARTNER then
        return listing.guild, true
    end
    return facts.headings and facts.tagOf ~= nil and facts.tagOf(listing.guild) or nil, nil
end

function Model:Update(facts)
    local relevant = facts.groups and facts.groups.relevant or {}
    -- A solo lister isn't in a party: groups still glow and pulse for them.
    local inParty = facts.party ~= nil and facts.party.solo ~= true
    local hidden = inParty or facts.combat == true or facts.instance == true or facts.dnd == true
    -- A party or Do Not Disturb means "not now": what appears then never
    -- glows.
    local ignored = inParty or facts.dnd == true
    local current, fresh = {}, {}
    local index
    for index = 1, #relevant do
        local key = keyOf(relevant[index])
        current[key] = true
        -- A partner guild's group never glows or pulses: it's just there.
        local quiet = relevant[index].scope == addon.LfgReach.PARTNER
        if quiet then
            -- Nor does one that was the Fellowship's when first heard.
            self.unseen[key] = nil
            self.deferred[key] = nil
        end
        if not self.known[key] then
            self.known[key] = true
            if not ignored and not quiet then
                self.unseen[key] = true
                if hidden then
                    -- Held back in combat or an instance: its pulse (and
                    -- chat line) comes once that's over.
                    self.deferred[key] = true
                else
                    table.insert(fresh, relevant[index])
                end
            end
        elseif self.deferred[key] and not hidden then
            self.deferred[key] = nil
            table.insert(fresh, relevant[index])
        end
    end
    -- What's gone from the board no longer glows.
    local key
    for key in pairs(self.unseen) do
        if not current[key] then
            self.unseen[key] = nil
            self.deferred[key] = nil
        end
    end
    local glow
    if facts.slotOpen or facts.swap ~= nil or facts.runChoice ~= nil or facts.invite ~= nil
        or facts.arrival ~= nil
    then
        glow = "orange"
    elseif facts.check ~= nil or (facts.availableCheck ~= nil and not inParty) then
        glow = "gold"
    elseif not hidden and next(self.unseen) ~= nil then
        glow = "gold"
    end
    local top
    if facts.gate then
        top = { kind = LfgDrawerModel.GATE, party = facts.party }
    elseif facts.ask then
        top = { kind = LfgDrawerModel.ASK, party = facts.party }
    elseif facts.slotOpen and facts.party ~= nil then
        top = { kind = LfgDrawerModel.SLOT, party = facts.party }
    elseif facts.swap ~= nil then
        top = { kind = LfgDrawerModel.SWAP, swap = facts.swap }
    elseif facts.invite ~= nil then
        top = { kind = LfgDrawerModel.INVITE, invite = facts.invite }
    elseif facts.arrival ~= nil then
        top = { kind = LfgDrawerModel.ARRIVAL, arrival = facts.arrival }
    elseif facts.check ~= nil and facts.party ~= nil then
        top = { kind = LfgDrawerModel.CHECK, party = facts.party, check = facts.check }
    elseif facts.availableCheck ~= nil and not inParty then
        top = { kind = LfgDrawerModel.AVAILABLE_CHECK, check = facts.availableCheck }
    elseif facts.runChoice ~= nil then
        top = { kind = LfgDrawerModel.RUN_CHOICE, runChoice = facts.runChoice }
    elseif facts.nudge ~= nil then
        local listing = facts.nudge
        top = { kind = LfgDrawerModel.NUDGE, card = { listing = listing, tiles = LfgDrawerModel.Tiles(listing),
            friends = friendsIn(listing, facts.isFriend),
            request = facts.requestOf and facts.requestOf(listing.id) or nil,
            guildTag = guildTagOf(listing, facts),
            plainTag = select(2, guildTagOf(listing, facts)) } }
    elseif facts.party ~= nil then
        top = { kind = LfgDrawerModel.PARTY, party = facts.party }
    else
        top = { kind = LfgDrawerModel.START, player = facts.player or {}, available = facts.available }
    end
    if top.party ~= nil then
        top.tiles = LfgDrawerModel.Tiles(top.party)
    end
    local cards, sections = {}, {}
    local split = addon.LfgReach.Sections(relevant, facts.headings)
    for index = 1, #split do
        local section = { scope = split[index].scope, label = split[index].label, cards = {} }
        local position
        for position = 1, #split[index].listings do
            local listing = split[index].listings[position]
            local card = { listing = listing, tiles = LfgDrawerModel.Tiles(listing),
                friends = friendsIn(listing, facts.isFriend),
                request = facts.requestOf and facts.requestOf(listing.id) or nil,
                guildTag = guildTagOf(listing, facts),
                plainTag = select(2, guildTagOf(listing, facts)) }
            table.insert(section.cards, card)
            table.insert(cards, card)
        end
        table.insert(sections, section)
    end
    -- In a full party (a dungeon underway) the count stays, but gray.
    local party = facts.party
    local full = party ~= nil and party.solo ~= true and type(party.size) == "number"
        and type(party.maxSize) == "number" and party.size >= party.maxSize
    local flash = facts.check ~= nil or (facts.availableCheck ~= nil and not inParty)
    return { count = #relevant, countMuted = full or nil, glow = glow, flash = flash or nil,
        fresh = fresh, top = top, cards = cards, sections = sections,
        requests = facts.requests or {} }
end

-- The drawer was opened: everything on the board has been seen.
function Model:Seen()
    self.unseen = {}
    self.deferred = {}
end
