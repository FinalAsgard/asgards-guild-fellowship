local _, addon = ...

-- Who hears the Guild LFG Board's messages, and what a heard one is.
-- Outgoing, a message always goes to the guild; listings, their ends,
-- Playing parties and availabilities also go over the Fellowship's channel
-- while 2+ guilds are linked, so every linked guild's board shows them. An
-- availability reaches partners only when its player shares it. A listing its leader
-- shares with partners also goes over the Greater Fellowship's public
-- channel, but only while it's open with room and we have a connected
-- partner (see Shared, ToPartners); Playing parties never do. Incoming, a
-- message is classed by where it came from and the guild it names: the
-- Fellowship (our guild or a linked one), a partner, or dropped. The same
-- message often arrives more than once (under the board's prefix, again
-- under the sync prefix for older add-ons, and over the Fellowship's
-- channel): Copies keeps one. Pure: it never touches the game.
local LfgReach = {
    -- Where a message came from: the guild (under any prefix), the
    -- Fellowship's channel, or the Greater Fellowship's public channel.
    ROUTE_CHANNEL = "channel",
    ROUTE_GREATER = "greater",
    -- A heard listing's scope: the board's Fellowship or Partners section.
    FELLOWSHIP = "fellowship",
    PARTNER = "partner",
    -- The board's sections in order, each { scope, label }.
    SECTIONS = {
        { scope = "fellowship", label = "Fellowship" },
        { scope = "partner", label = "Partners" },
    },
    -- What ToPartners sends: the listing itself, or its end.
    SEND = "send",
    END = "end",
    -- A shared listing goes to partners again this often with nothing
    -- changed (a best guess, see /agf probe greater); a partner listing
    -- unheard this long is dropped.
    PARTNER_KEEPALIVE_SECONDS = 5 * 60,
    PARTNER_STALE_SECONDS = 12 * 60,
}
addon.LfgReach = LfgReach

-- The types that go over the Fellowship's channel too while linked:
-- availability always reaches linked guilds.
local FELLOWSHIP_TYPES = {
    ["lfg-listing"] = true,
    ["lfg-end"] = true,
    ["lfg-party"] = true,
    ["lfg-contact"] = true,
    ["lfg-avail"] = true,
    ["lfg-avail-end"] = true,
}

-- The types partners hear: listings and their ends, and availabilities
-- their players share (see AvailabilityToPartners), never Playing parties.
local GREATER_TYPES = {
    ["lfg-listing"] = true,
    ["lfg-end"] = true,
    ["lfg-avail"] = true,
    ["lfg-avail-end"] = true,
}

-- Where a message of type `messageType` goes: { guild = true, fellowship =
-- whether it goes over the Fellowship's channel too }. `linked` is whether
-- 2+ guilds are linked.
function LfgReach.Outgoing(messageType, linked)
    return { guild = true, fellowship = linked == true and FELLOWSHIP_TYPES[messageType] == true }
end

-- Whether the player's listing reaches partners now. facts:
--   shared     its leader shares it with partners
--   on         we've joined the Greater Fellowship (the Join switch)
--   connected  how many partner Fellowships are connected
--   room       the party has room (fewer members than it holds)
function LfgReach.Shared(facts)
    facts = facts or {}
    return facts.shared == true and facts.on == true and type(facts.connected) == "number"
        and facts.connected >= 1 and facts.room == true
end

-- What goes to partners for an outgoing message of `messageType`, given
-- `facts` (as for Shared) and whether partners hold our listing now
-- (`sent`): SEND (the listing itself), END (they drop it: it's full, no
-- longer shared, ended or Playing), or nil.
function LfgReach.ToPartners(messageType, facts, sent)
    if messageType == "lfg-listing" and LfgReach.Shared(facts) then
        return LfgReach.SEND
    end
    -- A contact claim is for the party's own members: partners never held it.
    if sent == true and FELLOWSHIP_TYPES[messageType] == true and messageType ~= "lfg-contact" then
        return LfgReach.END
    end
    return nil
end

-- What goes to partners for the player's availability: SEND while it's on
-- and shared, we've joined the Greater Fellowship and a partner is
-- connected; END when partners hold it (`sent`) and that's stopped (it
-- ended, or is no longer shared); else nil. facts: { on = it's on, shared,
-- joined = the Join switch, connected = how many partner Fellowships are
-- connected }. Unlike a listing, it never waits for room.
function LfgReach.AvailabilityToPartners(facts, sent)
    facts = facts or {}
    if facts.on == true and facts.shared == true and facts.joined == true and type(facts.connected) == "number"
        and facts.connected >= 1
    then
        return LfgReach.SEND
    end
    if sent == true then
        return LfgReach.END
    end
    return nil
end

-- Whether a shared listing with contents `fingerprint` goes to partners at
-- `now`, given the last one sent to them (`last`, { fingerprint, at }, or
-- nil): when it's new or changed, else once PARTNER_KEEPALIVE_SECONDS have
-- passed.
function LfgReach.PartnersDue(fingerprint, last, now)
    if type(last) ~= "table" or last.fingerprint ~= fingerprint or type(now) ~= "number" then
        return true
    end
    return now - (last.at or 0) >= LfgReach.PARTNER_KEEPALIVE_SECONDS
end

-- Whether a message of type `messageType` carries the sender's guild (the
-- `g` field): the ones that may go over the Fellowship's channel.
function LfgReach.CarriesGuild(messageType)
    return FELLOWSHIP_TYPES[messageType] == true
end

-- Whether a message of type `messageType` heard on the Greater
-- Fellowship's public channel is the board's (not a presence).
function LfgReach.IsGreater(messageType)
    return GREATER_TYPES[messageType] == true
end

-- What heard `message` is, and the guild it comes from: (scope, guild), or
-- nil when it's dropped. `route` is where it came from (ROUTE_CHANNEL,
-- ROUTE_GREATER, or anything else for the guild); facts: { ours = our
-- guild's name, linked = set of the linked guilds' names, ours included,
-- or nil, partners = set of the connected partner Fellowships' guilds'
-- names, or nil, hidden = set of the guilds the player hid, or nil }.
--   * From the guild, it's ours: the Fellowship, whatever it names.
--   * Over the Fellowship's channel, it must name another linked guild. One
--     naming ours is dropped: our guildmates' messages are heard over the
--     guild, in order, while the channel's copy may come late. One naming
--     no guild, or a guild no longer linked, is dropped too.
--   * Over the Greater channel, it's a partner's: a listing, an
--     availability or their ends, naming a guild of a connected partner
--     Fellowship (never ours, nor a linked one), and not one the player
--     hid. A listing that's full, or an availability not shared, is
--     dropped.
function LfgReach.Classify(message, route, facts)
    facts = facts or {}
    if type(message) ~= "table" then
        return nil
    end
    if route == LfgReach.ROUTE_GREATER then
        local guild = message.g
        if GREATER_TYPES[message.t] ~= true or type(guild) ~= "string" or guild == facts.ours
            or (facts.linked ~= nil and facts.linked[guild] == true)
            or facts.partners == nil or facts.partners[guild] ~= true
            or (facts.hidden ~= nil and facts.hidden[guild] ~= nil)
        then
            return nil
        end
        if message.t == "lfg-listing" and (type(message.s) ~= "number" or type(message.x) ~= "number"
            or message.s >= message.x)
        then
            return nil
        end
        -- An availability its player didn't share never counts here.
        if message.t == "lfg-avail" and message.sh ~= true then
            return nil
        end
        return LfgReach.PARTNER, guild
    end
    if route ~= LfgReach.ROUTE_CHANNEL then
        return LfgReach.FELLOWSHIP, facts.ours
    end
    if FELLOWSHIP_TYPES[message.t] ~= true then
        return nil
    end
    local guild = message.g
    if type(guild) ~= "string" or guild == facts.ours or facts.linked == nil or facts.linked[guild] ~= true then
        return nil
    end
    return LfgReach.FELLOWSHIP, guild
end

-- Whether an Ask to join may reach the player's listing, and the guild its
-- toast names. facts:
--   inGuild   the asker is in our guild's roster
--   guild     the guild the ask names (LfgProtocol's `g`), or nil
--   ours      our guild's name
--   linked    set of the linked guilds' names, or nil
--   partners  set of the connected partner Fellowships' guilds' names, or
--             nil
--   shared    the listing is shared with partners
-- Returns (true, nil) for our guild or a linked one, (true, guild) for a
-- connected partner's player while the listing is shared, else false. An
-- ask naming our own guild from someone not in it is refused.
function LfgReach.Asker(facts)
    facts = facts or {}
    if facts.inGuild == true then
        return true, nil
    end
    local guild = facts.guild
    if type(guild) ~= "string" or guild == facts.ours then
        return false, nil
    end
    if facts.linked ~= nil and facts.linked[guild] == true then
        return true, nil
    end
    if facts.shared == true and facts.partners ~= nil and facts.partners[guild] == true then
        return true, guild
    end
    return false, nil
end

-- `listings` (each with a `scope`) split into the board's sections, in
-- SECTIONS order, empty ones left out: a list of { scope, label?, listings }.
-- `headings` gives each its label; without it, none has one (a single
-- guild's board looks as it always has) unless partners' groups show, when
-- each section is named.
function LfgReach.Sections(listings, headings)
    local byScope = {}
    local index
    for index = 1, #(listings or {}) do
        local listing = listings[index]
        local scope = listing.scope or LfgReach.FELLOWSHIP
        byScope[scope] = byScope[scope] or {}
        table.insert(byScope[scope], listing)
    end
    local named = headings or byScope[LfgReach.PARTNER] ~= nil
    local sections = {}
    for index = 1, #LfgReach.SECTIONS do
        local section = LfgReach.SECTIONS[index]
        if byScope[section.scope] ~= nil then
            table.insert(sections, { scope = section.scope, label = named and section.label or nil,
                listings = byScope[section.scope] })
        end
    end
    return sections
end

-- Copies ---------------------------------------------------------------------------

local Copies = {}
Copies.__index = Copies

-- Keeps one of each message heard more than once within `seconds`.
function LfgReach.Copies(seconds)
    return setmetatable({ seconds = seconds, heard = {} }, Copies)
end

-- Message `fingerprint` (its sender and contents) was heard over `route` at
-- `now`. True when it's new; false when it's a copy of one heard over
-- another route in the last `seconds`. The same message heard again over a
-- route it already came by was sent again (listed again, asked again), and
-- is new.
function Copies:Heard(fingerprint, route, now)
    local seen, entry
    for seen, entry in pairs(self.heard) do
        if now - entry.at > self.seconds then
            self.heard[seen] = nil
        end
    end
    route = route or ""
    local earlier = self.heard[fingerprint]
    if earlier ~= nil and not earlier.routes[route] then
        earlier.routes[route] = true
        return false
    end
    self.heard[fingerprint] = { at = now, routes = { [route] = true } }
    return true
end
