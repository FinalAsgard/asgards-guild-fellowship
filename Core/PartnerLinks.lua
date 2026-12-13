local _, addon = ...

-- Partner guilds: friendly guilds outside the Fellowship, which share the
-- LFG Board's open groups (the Greater Fellowship). A partner is a whole
-- Fellowship: listing any of its guilds covers all its linked guilds, and
-- one listing covers our whole Fellowship.
--
-- What we decide lives in fellowship officer cards (FellowshipLinks), so an
-- officer of any linked guild can change it, and it syncs like the rest:
--   greater           "1" while we've joined the Greater Fellowship
--   partner:<guild>   "1" while we list <guild> as a partner, "" once we
--                     don't (a tombstone, so it beats the older listing)
--   ignored:<guild>   "1" while we ignore <guild>'s request, "" once we
--                     don't
-- What they decide reaches us as presences (GreaterFellowshipNetwork): each
-- names a Fellowship's guilds and the guilds it lists as partners.
--
-- A partner we list is connected once its Fellowship's presence lists any
-- of our guilds; until then it's waiting. A Fellowship whose presence lists
-- us while we list none of its guilds is incoming, until an officer
-- accepts (lists it) or ignores it; ignored, it waits on the Ignored list,
-- where it can still be accepted. Removing from either
-- side disconnects both: our tombstone drops the row, theirs drops us from
-- their presence.
--
-- Pure: Resolve takes the Fellowship's view, its cards and the presences.
local PartnerLinks = {
    STATUS_CONNECTED = "connected",
    STATUS_WAITING = "waiting",
    STATUS_INCOMING = "incoming",
}
addon.PartnerLinks = PartnerLinks

local Links = addon.FellowshipLinks

local function card(subject, value, author, now)
    return { k = Links.KIND, s = subject, v = value, t = now, a = author, g = now }
end

-- The Join switch: on or off.
function PartnerLinks.GreaterCard(on, author, now)
    return card(Links.GREATER_SUBJECT, on and "1" or "", author, now)
end

-- We list (or, `listed` false, stop listing) `guild` as a partner.
function PartnerLinks.PartnerCard(guild, listed, author, now)
    return card(Links.PartnerSubject(guild), listed and "1" or "", author, now)
end

-- We ignore (or, `ignored` false, stop ignoring) `guild`'s request.
function PartnerLinks.IgnoredCard(guild, ignored, author, now)
    return card(Links.IgnoredSubject(guild), ignored and "1" or "", author, now)
end

local function setOf(list)
    local set = {}
    local index
    for index = 1, #(list or {}) do
        set[list[index]] = true
    end
    return set
end

local function sorted(set)
    local list = {}
    local name
    for name in pairs(set) do
        table.insert(list, name)
    end
    table.sort(list)
    return list
end

-- What the Greater Fellowship is for us:
--   view       FellowshipLinks view of our Fellowship ({ ours, linked })
--   cards      our Fellowship's fellowship cards
--   presences  the other Fellowships' heard presences, each { guilds,
--              partners } (lists of guild names)
-- Returns:
--   on         whether we've joined (the Join switch)
--   listed     the guilds we list as partners, by name
--   partners   a row per partner Fellowship we list: { name (the guild we
--              listed, the first by name when we list several of one
--              Fellowship), status (connected or waiting), guilds (its
--              linked guilds, by name, as its presence names them, else
--              just `name`), listedAt, listedBy }, connected first, then
--              by name
--   incoming   a row per Fellowship whose presence lists us while we list
--              none of its guilds nor ignore any: { name (its first
--              guild), status, guilds, heard (when its presence was last
--              heard) }, by name
--   ignored    a row per guild we ignore and don't list: { name, guilds
--              (its Fellowship's, when its presence is heard, else just
--              `name`), ignoredAt }, by name
--   connected  how many partner Fellowships are connected
function PartnerLinks.Resolve(view, cards, presences)
    local linked = {}
    local name
    for name in pairs((view and view.linked) or {}) do
        linked[name] = true
    end
    if view ~= nil and view.ours ~= nil then
        linked[view.ours] = true
    end
    local held = Links.Newest(cards)
    local switch = held[Links.GREATER_SUBJECT]
    local listedCards, ignoredCards = {}, {}
    local subject, chosen
    for subject, chosen in pairs(held) do
        local what, guild = Links.ParseSubject(subject)
        if what == "partner" and chosen.v == "1" and not linked[guild] then
            listedCards[guild] = chosen
        elseif what == "ignored" and chosen.v == "1" and not linked[guild] then
            ignoredCards[guild] = chosen
        end
    end
    for name in pairs(listedCards) do
        ignoredCards[name] = nil
    end
    -- Each other Fellowship's presence, and whether it lists us.
    local others = {}
    local index
    for index = 1, #(presences or {}) do
        local presence = presences[index]
        local guilds = setOf(presence.guilds)
        local ours = false
        local name
        for name in pairs(guilds) do
            ours = ours or linked[name] == true
        end
        if not ours and next(guilds) ~= nil then
            local listsUs = false
            for name in pairs(setOf(presence.partners)) do
                listsUs = listsUs or linked[name] == true
            end
            table.insert(others, { guilds = guilds, listsUs = listsUs, heard = presence.heard })
        end
    end
    local function presenceOf(guild)
        for index = 1, #others do
            if others[index].guilds[guild] then
                return others[index]
            end
        end
        return nil
    end
    local partners, rowOf = {}, {}
    local listed = sorted(listedCards)
    for index = 1, #listed do
        local guild = listed[index]
        local listing = listedCards[guild]
        local presence = presenceOf(guild)
        local row = presence ~= nil and rowOf[presence] or nil
        if row == nil then
            row = {
                name = guild,
                status = presence ~= nil and presence.listsUs and PartnerLinks.STATUS_CONNECTED
                    or PartnerLinks.STATUS_WAITING,
                guilds = presence ~= nil and sorted(presence.guilds) or { guild },
                listedAt = listing.t,
                listedBy = addon.CardStore.FirstAuthor(listing),
            }
            if presence ~= nil then
                rowOf[presence] = row
            end
            table.insert(partners, row)
        end
    end
    table.sort(partners, function(a, b)
        if a.status ~= b.status then
            return a.status == PartnerLinks.STATUS_CONNECTED
        end
        return a.name < b.name
    end)
    local incoming = {}
    for index = 1, #others do
        local presence = others[index]
        local ignoredOne = false
        local guild
        for guild in pairs(presence.guilds) do
            ignoredOne = ignoredOne or ignoredCards[guild] ~= nil
        end
        if presence.listsUs and rowOf[presence] == nil and not ignoredOne then
            local guilds = sorted(presence.guilds)
            table.insert(incoming, { name = guilds[1], status = PartnerLinks.STATUS_INCOMING, guilds = guilds,
                heard = presence.heard })
        end
    end
    table.sort(incoming, function(a, b)
        return a.name < b.name
    end)
    local connected = 0
    for index = 1, #partners do
        if partners[index].status == PartnerLinks.STATUS_CONNECTED then
            connected = connected + 1
        end
    end
    local ignored = {}
    local ignoredNames = sorted(ignoredCards)
    for index = 1, #ignoredNames do
        local guild = ignoredNames[index]
        local presence = presenceOf(guild)
        table.insert(ignored, { name = guild, guilds = presence ~= nil and sorted(presence.guilds) or { guild },
            ignoredAt = ignoredCards[guild].t })
    end
    return {
        on = switch ~= nil and switch.v == "1",
        ignored = ignored,
        listed = listed,
        partners = partners,
        incoming = incoming,
        connected = connected,
    }
end
