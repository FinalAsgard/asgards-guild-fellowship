local _, addon = ...

-- Who hears the Guild LFG Board's messages, and what a heard one is.
-- Outgoing, a message always goes to the guild; listings, their ends and
-- Playing parties also go over the Fellowship's channel while 2+ guilds are
-- linked, so every linked guild's board shows them. Incoming, a message is classed by where
-- it came from and the guild it names: the Fellowship (our guild or a linked
-- one), or dropped. The same message often arrives more than once (under
-- the board's prefix, again under the sync prefix for older add-ons, and
-- over the Fellowship's channel): Copies keeps one. Pure: it never touches
-- the game.
local LfgReach = {
    -- Where a message came from: the guild (under any prefix), or the
    -- Fellowship's channel.
    ROUTE_CHANNEL = "channel",
    -- A heard listing's scope: the board's Fellowship section.
    FELLOWSHIP = "fellowship",
    -- The board's sections in order, each { scope, label }.
    SECTIONS = {
        { scope = "fellowship", label = "Fellowship" },
    },
}
addon.LfgReach = LfgReach

-- The types that go over the Fellowship's channel too while linked.
local FELLOWSHIP_TYPES = {
    ["lfg-listing"] = true,
    ["lfg-end"] = true,
    ["lfg-party"] = true,
}

-- Where a message of type `messageType` goes: { guild = true, fellowship =
-- whether it goes over the Fellowship's channel too }. `linked` is whether
-- 2+ guilds are linked.
function LfgReach.Outgoing(messageType, linked)
    return { guild = true, fellowship = linked == true and FELLOWSHIP_TYPES[messageType] == true }
end

-- Whether a message of type `messageType` carries the sender's guild (the
-- `g` field): the ones that may go over the Fellowship's channel.
function LfgReach.CarriesGuild(messageType)
    return FELLOWSHIP_TYPES[messageType] == true
end

-- What heard `message` is, and the guild it comes from: (scope, guild), or
-- nil when it's dropped. `route` is where it came from (ROUTE_CHANNEL, or
-- anything else for the guild); facts: { ours = our guild's name, linked =
-- set of the linked guilds' names, ours included, or nil }.
--   * From the guild, it's ours: the Fellowship, whatever it names.
--   * Over the Fellowship's channel, it must name another linked guild. One
--     naming ours is dropped: our guildmates' messages are heard over the
--     guild, in order, while the channel's copy may come late. One naming
--     no guild, or a guild no longer linked, is dropped too.
function LfgReach.Classify(message, route, facts)
    facts = facts or {}
    if type(message) ~= "table" then
        return nil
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

-- `listings` (each with a `scope`) split into the board's sections, in
-- SECTIONS order, empty ones left out: a list of { scope, label?, listings }.
-- `headings` gives each its label; without it, none has one (a single
-- guild's board looks as it always has).
function LfgReach.Sections(listings, headings)
    local byScope = {}
    local index
    for index = 1, #(listings or {}) do
        local listing = listings[index]
        local scope = listing.scope or LfgReach.FELLOWSHIP
        byScope[scope] = byScope[scope] or {}
        table.insert(byScope[scope], listing)
    end
    local sections = {}
    for index = 1, #LfgReach.SECTIONS do
        local section = LfgReach.SECTIONS[index]
        if byScope[section.scope] ~= nil then
            table.insert(sections, { scope = section.scope, label = headings and section.label or nil,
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
