local _, addon = ...

-- Dev build only (demo mode, for screenshots): the fake guild, "The
-- Fellowship of the Addon", built the same way every time. Its guildmates
-- are named from The Lord of the Rings, The Dresden Files, Firefly and He
-- Who Fights with Monsters: a two-part name on WoW Forever, one word on
-- Retail. The user's own character leads it as Guild Master.
--
-- Pure: the client profile, the user's character and the clock are handed
-- in. Build returns everything as the game would report it (roster members
-- shaped like the WoW adapter's GetGuildMember, the guild event log like
-- ReadGuildEventLog), plus what the add-on's own data holds (Discord,
-- parties).
local DemoGuild = {
    NAME = "The Fellowship of the Addon",
    RANKS = { "Guild Master", "Officer", "Veteran", "Member", "Initiate" },
    DAY = 86400,
    HOUR = 3600,
    -- The highest level on each client when the user's own is lower.
    TOP_LEVEL = { forever = 60, retail = 80 },
    ZONES = {
        forever = { "Ironforge", "Stormwind City", "Elwynn Forest", "Stranglethorn Vale", "Blackrock Mountain",
            "Westfall" },
        retail = { "Dornogal", "Valdrakken", "Isle of Dorn", "The Ringing Deeps", "Hallowfall", "Azj-Kahet" },
    },
    DUNGEONS = {
        forever = { "The Deadmines", "Shadowfang Keep", "Scarlet Monastery", "Uldaman", "Blackrock Depths",
            "Stratholme" },
        retail = { "The Stonevault", "City of Threads", "Ara-Kara, City of Echoes", "The Dawnbreaker",
            "Priory of the Sacred Flame", "Cinderbrew Meadery" },
    },
}
addon.DemoGuild = DemoGuild

-- Each player: names on each client, class, how many levels under the top
-- (`under`), rank (1 Officer to 4 Initiate), online, or how long since
-- (`last` = { years, months, days, hours }), zone (an index into ZONES),
-- days in the guild, parties grouped with the user (GroupFriends tiers: 4
-- or more is Frequent, the most are Top 5), an alias, Discord (`discord` =
-- { id, alias, verified }), a pinned Friend, a declared main, a short note,
-- and alts { forever, retail, class, under }.
local PLAYERS = {
    -- The Lord of the Rings.
    { forever = "Aragorn Elessar", retail = "Aragorn", class = "WARRIOR", under = 0, rank = 1, online = true,
        zone = 1, days = 420, parties = 14, alias = "Strider", friend = true, declared = true, note = "Raid lead",
        discord = { id = "strider", alias = "Strider", verified = true },
        alts = { { forever = "Strider Dunadan", retail = "Strider", class = "HUNTER", under = 4 } } },
    { forever = "Gandalf Greyhame", retail = "Gandalf", class = "MAGE", under = 0, rank = 1, online = true,
        zone = 2, days = 512, parties = 11, alias = "Mithrandir", note = "Officer",
        discord = { id = "gandalf.grey", alias = "Mithrandir", verified = true },
        alts = { { forever = "Olorin Maia", retail = "Olorin", class = "PRIEST", under = 2 } } },
    { forever = "Legolas Greenleaf", retail = "Legolas", class = "HUNTER", under = 0, rank = 2, online = true,
        zone = 3, days = 300, parties = 9, alias = "Legolas", discord = { id = "greenleaf", verified = true } },
    { forever = "Gimli Gloinson", retail = "Gimli", class = "WARRIOR", under = 0, rank = 2, online = true, zone = 1,
        days = 298, parties = 8, alias = "Gimli", discord = { id = "gimli.axe", verified = true },
        alts = { { forever = "Gloin Axehand", retail = "Gloin", class = "PALADIN", under = 12 } } },
    { forever = "Samwise Gamgee", retail = "Samwise", class = "DRUID", under = 0, rank = 3, online = true,
        zone = 4, days = 210, parties = 6, alias = "Sam", note = "Healer",
        discord = { id = "sam.gamgee", alias = "Sam", verified = true } },
    { forever = "Frodo Baggins", retail = "Frodo", class = "ROGUE", under = 3, rank = 3, last = { 0, 0, 1, 4 },
        days = 205, parties = 3, alias = "Frodo", discord = { id = "ringbearer" } },
    { forever = "Meriadoc Brandybuck", retail = "Merry", class = "ROGUE", under = 6, rank = 3,
        last = { 0, 0, 0, 5 }, days = 150, parties = 2, alias = "Merry" },
    { forever = "Peregrin Took", retail = "Pippin", class = "WARLOCK", under = 9, rank = 4, online = true,
        zone = 6, days = 9, parties = 1, alias = "Pippin" },
    { forever = "Boromir Denethor", retail = "Boromir", class = "PALADIN", under = 0, rank = 3,
        last = { 0, 1, 2, 0 }, days = 260, parties = 4, alias = "Boromir" },
    { forever = "Faramir Ithilien", retail = "Faramir", class = "HUNTER", under = 1, rank = 3, online = true,
        zone = 5, days = 180, parties = 2, alias = "Faramir", discord = { id = "faramir", verified = true } },
    { forever = "Eowyn Rohan", retail = "Eowyn", class = "WARRIOR", under = 0, rank = 2, online = true, zone = 2,
        days = 240, parties = 5, alias = "Eowyn", discord = { id = "shieldmaiden", alias = "Eowyn",
            verified = true } },
    { forever = "Arwen Undomiel", retail = "Arwen", class = "PRIEST", under = 0, rank = 3, last = { 0, 0, 3, 0 },
        days = 160, alias = "Arwen" },
    { forever = "Galadriel Lorien", retail = "Galadriel", class = "MAGE", under = 0, rank = 2,
        last = { 0, 0, 0, 20 }, days = 480, alias = "Galadriel", discord = { id = "lady.of.light",
            verified = true } },
    -- The Dresden Files.
    { forever = "Harry Dresden", retail = "Dresden", class = "MAGE", under = 0, rank = 1, online = true, zone = 1,
        days = 390, parties = 12, alias = "Harry", friend = true, declared = true, note = "Wizard, Chicago",
        discord = { id = "hdresden", alias = "Harry", verified = true },
        alts = { { forever = "Bob Skull", retail = "Bobskull", class = "WARLOCK", under = 15 } } },
    { forever = "Karrin Murphy", retail = "Murphy", class = "PALADIN", under = 0, rank = 2, online = true,
        zone = 2, days = 350, parties = 10, alias = "Murph", discord = { id = "murph", alias = "Murph",
            verified = true } },
    { forever = "Molly Carpenter", retail = "Molly", class = "PRIEST", under = 2, rank = 3, online = true,
        zone = 3, days = 120, parties = 7, alias = "Molly", discord = { id = "grasshopper", alias = "Molly",
            verified = true } },
    { forever = "Michael Carpenter", retail = "Michael", class = "PALADIN", under = 0, rank = 2,
        last = { 0, 0, 2, 0 }, days = 330, parties = 4, alias = "Michael", declared = true },
    { forever = "Thomas Raith", retail = "Thomas", class = "ROGUE", under = 0, rank = 3, last = { 0, 0, 0, 2 },
        days = 200, parties = 2, alias = "Thomas", discord = { id = "thomasraith" } },
    { forever = "Waldo Butters", retail = "Butters", class = "SHAMAN", under = 5, rank = 3, online = true,
        zone = 4, days = 95, parties = 4, alias = "Butters", discord = { id = "polka.butters", verified = true } },
    { forever = "Sanya Rus", retail = "Sanya", class = "PALADIN", under = 1, rank = 3, last = { 0, 2, 0, 0 },
        days = 230, alias = "Sanya" },
    { forever = "Ebenezar McCoy", retail = "Ebenezar", class = "DRUID", under = 0, rank = 2,
        last = { 0, 0, 5, 0 }, days = 500, alias = "Ebenezar" },
    { forever = "Anastasia Luccio", retail = "Luccio", class = "WARRIOR", under = 0, rank = 3,
        last = { 1, 0, 0, 0 }, days = 600, alias = "Luccio" },
    -- Firefly.
    { forever = "Malcolm Reynolds", retail = "Reynolds", class = "WARRIOR", under = 0, rank = 1, online = true,
        zone = 5, days = 365, parties = 13, alias = "Mal", friend = true, declared = true, note = "Captain",
        discord = { id = "captain.mal", alias = "Mal", verified = true },
        alts = { { forever = "Serenity Firefly", retail = "Serenity", class = "HUNTER", under = 8 } } },
    { forever = "Zoe Washburne", retail = "Zoe", class = "HUNTER", under = 0, rank = 2, online = true, zone = 5,
        days = 360, parties = 9, alias = "Zoe", discord = { id = "zoe.w", verified = true } },
    { forever = "Hoban Washburne", retail = "Wash", class = "SHAMAN", under = 1, rank = 3, online = true,
        zone = 5, days = 355, parties = 8, alias = "Wash", note = "Leaf on the wind",
        discord = { id = "leafonthewind", alias = "Wash", verified = true } },
    { forever = "Inara Serra", retail = "Inara", class = "PRIEST", under = 0, rank = 3, last = { 0, 0, 0, 8 },
        days = 280, parties = 3, alias = "Inara" },
    { forever = "Jayne Cobb", retail = "Jayne", class = "WARRIOR", under = 0, rank = 3, online = true, zone = 6,
        days = 270, parties = 6, alias = "Jayne", discord = { id = "vera" } },
    { forever = "Kaylee Frye", retail = "Kaylee", class = "SHAMAN", under = 4, rank = 3, online = true,
        zone = 4, days = 250, parties = 7, alias = "Kaylee", discord = { id = "kaylee.shiny", alias = "Kaylee",
            verified = true } },
    { forever = "Simon Tam", retail = "Simon", class = "PRIEST", under = 0, rank = 3, last = { 0, 0, 1, 0 },
        days = 140, parties = 2, alias = "Simon" },
    { forever = "River Tam", retail = "River", class = "ROGUE", under = 7, rank = 4, online = true, zone = 3,
        days = 12, parties = 1, alias = "River" },
    { forever = "Derrial Book", retail = "Book", class = "PALADIN", under = 0, rank = 3, last = { 0, 3, 0, 0 },
        days = 300, alias = "Shepherd" },
    -- He Who Fights with Monsters.
    { forever = "Jason Asano", retail = "Asano", class = "WARLOCK", under = 0, rank = 2, online = true, zone = 6,
        days = 190, parties = 10, alias = "Jason", friend = true, note = "Unorthodox",
        discord = { id = "jason.asano", alias = "Jason", verified = true },
        alts = { { forever = "Colin Leech", retail = "Colin", class = "PRIEST", under = 20 } } },
    { forever = "Farrah Hurin", retail = "Farrah", class = "MAGE", under = 0, rank = 2, online = true, zone = 1,
        days = 185, parties = 8, alias = "Farrah", discord = { id = "farrah.h", verified = true } },
    { forever = "Humphrey Geller", retail = "Humphrey", class = "WARRIOR", under = 0, rank = 3, online = true,
        zone = 2, days = 175, parties = 7, alias = "Humphrey", discord = { id = "humphrey.g", verified = true } },
    { forever = "Sophie Wexler", retail = "Sophie", class = "ROGUE", under = 1, rank = 3, last = { 0, 0, 0, 3 },
        days = 110, parties = 4, alias = "Sophie" },
    { forever = "Belinda Callahan", retail = "Belinda", class = "ROGUE", under = 3, rank = 3,
        last = { 0, 0, 4, 0 }, days = 105, parties = 3, alias = "Belinda" },
    { forever = "Clive Standish", retail = "Clive", class = "MAGE", under = 2, rank = 3, online = true, zone = 3,
        days = 160, parties = 5, alias = "Clive", note = "Astral magic nerd", discord = { id = "clive.s" } },
    { forever = "Neil Davies", retail = "Neil", class = "PRIEST", under = 1, rank = 3, last = { 0, 0, 0, 1 },
        days = 150, parties = 3, alias = "Neil" },
    { forever = "Rufus Remore", retail = "Rufus", class = "DRUID", under = 0, rank = 2, last = { 0, 0, 6, 0 },
        days = 400, alias = "Rufus", discord = { id = "rufus.remore", verified = true } },
    { forever = "Taika Pirika", retail = "Taika", class = "WARRIOR", under = 10, rank = 4, online = true,
        zone = 4, days = 6, alias = "Taika" },
    { forever = "Gary Leonid", retail = "Gary", class = "PALADIN", under = 0, rank = 3, last = { 0, 0, 2, 6 },
        days = 220, parties = 2, alias = "Gary" },
    { forever = "Danielle Geller", retail = "Danielle", class = "PALADIN", under = 0, rank = 2,
        last = { 0, 1, 0, 0 }, days = 520, alias = "Danielle" },
    { forever = "Emir Bahadir", retail = "Emir", class = "WARLOCK", under = 0, rank = 3, last = { 0, 0, 0, 12 },
        days = 130, alias = "Emir" },
    { forever = "Arabelle Remore", retail = "Arabelle", class = "PRIEST", under = 4, rank = 4,
        last = { 0, 0, 1, 2 }, days = 18, alias = "Arabelle" },
}
DemoGuild.PLAYERS = PLAYERS

local function copy(list)
    local result = {}
    local index
    for index = 1, #list do
        result[index] = list[index]
    end
    return result
end

-- A member's name as the roster gives it: two-part on Forever, Name-Realm
-- on Retail (the realm without its spaces).
local function rosterName(names, client, realm)
    if client == "forever" then
        return names.forever
    end
    return names.retail .. "-" .. string.gsub(realm or "", "%s+", "")
end

-- How a note marks an alt's main: by full name on Forever, by name on
-- Retail.
local function mainMarker(main, client)
    return ">" .. (client == "forever" and main.forever or main.retail)
end

-- The whole fake guild. `inputs`:
--   client     "forever" or "retail"
--   realm      the guild's realm (or region, on Forever)
--   self       the user's character as the roster would give it: { name,
--              guid, classToken, level }
--   selfRank   the user's rank index (0 Guild Master, or a member rank)
--   now        server time
-- Returns {
--   guild      { name, realm }
--   rankNames  the rank names, entry 1 for rank 0
--   members    roster members (GetGuildMember's shape), the user first
--   events     guild event log entries (ReadGuildEventLog's shape)
--   players    one per player, in PLAYERS order: { name (the main's roster
--              name), alts (roster names), alias, discord, friend,
--              declared, parties }
-- }
function DemoGuild.Build(inputs)
    local client = inputs.client == "forever" and "forever" or "retail"
    local now = inputs.now or 0
    local top = math.max(inputs.self and inputs.self.level or 0, DemoGuild.TOP_LEVEL[client])
    local zones = DemoGuild.ZONES[client]
    local result = {
        guild = { name = DemoGuild.NAME, realm = inputs.realm },
        rankNames = copy(DemoGuild.RANKS),
        members = {},
        events = {},
        players = {},
    }
    local selfRank = inputs.selfRank or 0
    local self = inputs.self or {}
    table.insert(result.members, {
        name = self.name,
        guid = self.guid,
        classToken = self.classToken,
        level = self.level or top,
        rankIndex = selfRank,
        rankName = DemoGuild.RANKS[selfRank + 1],
        online = true,
        zone = self.zone or zones[1],
        note = "^ Guild Master",
    })
    local function member(names, class, under, rank, player, note)
        local online = player.online == true
        local last = player.last
        return {
            name = rosterName(names, client, inputs.realm),
            classToken = class,
            level = math.max(1, top - (under or 0)),
            rankIndex = rank,
            rankName = DemoGuild.RANKS[rank + 1],
            online = online,
            zone = online and zones[player.zone or 1] or zones[((player.zone or 1) % #zones) + 1],
            note = note,
            lastOnline = not online and last and { years = last[1], months = last[2], days = last[3],
                hours = last[4] } or (online and { years = 0, months = 0, days = 0, hours = 0 } or nil),
        }
    end
    local index
    for index = 1, #PLAYERS do
        local player = PLAYERS[index]
        local note = (player.declared and "^ " or "") .. (player.note or "")
            .. (player.alias and (" @" .. player.alias) or "")
        local main = member(player, player.class, player.under, player.rank, player, note)
        table.insert(result.members, main)
        local entry = { name = main.name, alts = {}, alias = player.alias, discord = player.discord,
            friend = player.friend == true, declared = player.declared == true, parties = player.parties or 0 }
        local altIndex
        for altIndex = 1, #(player.alts or {}) do
            local alt = player.alts[altIndex]
            -- An alt is offline, one rank down (no lower than Initiate).
            local altMember = member(alt, alt.class, alt.under, math.min(player.rank + 1, #DemoGuild.RANKS - 1),
                { last = player.last or { 0, 0, 0, 2 }, zone = player.zone }, mainMarker(player, client))
            table.insert(result.members, altMember)
            table.insert(entry.alts, altMember.name)
        end
        table.insert(result.players, entry)
        -- The log: each joined (an Initiate, invited by the user), and
        -- was promoted up to their rank, a few weeks apart.
        local joinedDays = player.days or 30
        local function age(days)
            return { years = 0, months = 0, days = math.max(0, days), hours = 2 }
        end
        if self.name ~= nil then
            table.insert(result.events, { type = "invite", actor = self.name, target = main.name,
                age = age(joinedDays) })
        end
        table.insert(result.events, { type = "join", actor = main.name, age = age(joinedDays) })
        local rank, step = #DemoGuild.RANKS - 1, 0
        while rank > player.rank and self.name ~= nil do
            rank = rank - 1
            step = step + 1
            table.insert(result.events, { type = "promote", actor = self.name, target = main.name,
                rank = DemoGuild.RANKS[rank + 1], age = age(joinedDays - step * 21) })
        end
    end
    -- Oldest first, as the game lists its log newest last.
    table.sort(result.events, function(a, b)
        if a.age.days ~= b.age.days then
            return a.age.days > b.age.days
        end
        return a.type < b.type
    end)
    result.now = now
    return result
end
