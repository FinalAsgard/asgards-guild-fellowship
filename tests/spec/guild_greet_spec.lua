local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")

local START = 1790000000
local MINUTE = 60

local RULES = {
    Retail = { twoPartNames = false, homeRealm = "Area52" },
    Forever = { twoPartNames = true, homeRealm = "Camelot" },
}

-- Per client: the user (Toolbox) with an alt; Anvil with an alt; Bishop with
-- the alias Rip; Bolt on their own; and Rust, away for two months. Names as
-- each client's roster and system messages spell them.
local NAMES = {
    Retail = {
        me = "Toolbox-Area52", myAlt = "Hammer-Area52", anvil = "Anvil-Area52", tongs = "Tongs-Area52",
        bishop = "Bishop-Area52", bolt = "Bolt-Area52", rust = "Rust-Area52", friend = "Pal-Stormrage",
        newt = "Newt-Area52",
    },
    Forever = {
        me = "Tool Box", myAlt = "Hammer Smith", anvil = "Anvil Stone", tongs = "Tongs Stone",
        bishop = "Bishop Gray", bolt = "Bolt Iron", rust = "Rust Iron", friend = "Pal Friend",
        newt = "Newt Scamander",
    },
}

local function load()
    return test.newAddon(
        "Core/NameNormalizer.lua",
        "Core/NoteParser.lua",
        "Core/FellowshipStore.lua",
        "Core/ReconcileEngine.lua",
        "Core/PlayerService.lua",
        "Core/GreetPolicy.lua",
        "Core/GreetingLibrary.lua",
        "Core/GreetPromptQueue.lua",
        "Core/GreetTally.lua",
        "Core/GreetWeight.lua",
        "Core/GroupFriends.lua",
        "Core/GuildGreet.lua"
    )
end

-- A scanned guild with Guild Greet over it. The world records what was sent
-- and what the prompts view was last asked to show; `world.time` is the
-- clock and `world.timers` the pending timers.
local function setup(profile)
    local addon = load()
    local names = NAMES[profile]
    local rules = RULES[profile]
    local database = { schemaVersion = 1, guilds = {} }
    local store = addon.FellowshipStore.Create(database)
    local partition = store:Partition({ name = "Knights", realm = rules.homeRealm })
    local normalizer = addon.NameNormalizer.Create(rules)
    local world = {
        addon = addon, names = names, database = database, store = store,
        sent = {}, timers = {}, time = START, shown = {},
    }
    -- Each entry: name, note, and the roster's last-online time ({ years,
    -- months, days, hours }; nil while online). Tongs has been away 45 days,
    -- but its main Anvil logged in 2 days ago.
    local entries = {
        { names.me, "" },
        { names.myAlt, ">" .. names.me, { years = 0, months = 0, days = 0, hours = 3 } },
        { names.anvil, "", { years = 0, months = 0, days = 2, hours = 0 } },
        { names.tongs, ">" .. names.anvil, { years = 0, months = 1, days = 15, hours = 0 } },
        { names.bishop, "@Rip", { years = 0, months = 0, days = 1, hours = 0 } },
        { names.bolt, "", { years = 0, months = 0, days = 0, hours = 5 } },
        { names.rust, "", { years = 0, months = 2, days = 0, hours = 0 } },
    }
    local members = {}
    local index
    for index = 1, #entries do
        members[normalizer:Key(entries[index][1])] = {
            name = entries[index][1], note = entries[index][2], level = 60,
        }
    end
    addon.ReconcileEngine.Apply(partition, addon.ReconcileEngine.Plan({
        partition = partition, members = members, normalizer = normalizer,
        rules = rules, mode = "initial", now = START,
    }))
    world.options = {
        context = function()
            return partition, normalizer
        end,
        selfKey = function()
            return normalizer:Key(names.me)
        end,
        store = function()
            return store
        end,
        now = function()
            return world.time
        end,
        after = function(seconds, callback)
            table.insert(world.timers, { at = world.time + seconds, callback = callback })
            return true
        end,
        random = function(low)
            return low
        end,
        send = function(text)
            table.insert(world.sent, text)
            return true
        end,
        announce = function(message)
            world.announced = world.announced or {}
            table.insert(world.announced, message)
            return true
        end,
        -- Prompts show at once unless a spec sets `world.showDelay`.
        showDelay = function()
            return world.showDelay or 0
        end,
        inInstance = function()
            return world.inInstance == true
        end,
        -- Unknown (no greet weight delay) unless a spec sets it.
        addonOnline = function()
            return world.addonOnline
        end,
        -- Slow mode is off unless a spec sets `world.slowMinutes`.
        slowModeMinutes = function()
            return world.slowMinutes or 0
        end,
        view = {
            Show = function(_, prompts, handlers, lockedFor)
                world.lockedFor = lockedFor
                world.shown = {}
                local promptIndex
                for promptIndex = 1, #prompts do
                    table.insert(world.shown, prompts[promptIndex])
                end
                world.handlers = handlers
            end,
        },
    }
    world.greet = addon.GuildGreet.Create(world.options)
    world.readRoster = function()
        local roster = {}
        local entryIndex
        for entryIndex = 1, #entries do
            table.insert(roster, {
                name = entries[entryIndex][1],
                online = entries[entryIndex][3] == nil,
                lastOnline = entries[entryIndex][3],
            })
        end
        return roster
    end
    world.greet:OnRosterUpdate(world.readRoster)
    return world
end

-- A new Guild Greet over the same saved data and guild (a reload), logged in
-- as `name` (the user's character by default).
local function reload(world, name)
    local options = {}
    local key, value
    for key, value in pairs(world.options) do
        options[key] = value
    end
    if name ~= nil then
        options.selfKey = function()
            local _, normalizer = world.options.context()
            return normalizer:Key(name)
        end
    end
    world.greet = world.addon.GuildGreet.Create(options)
    world.greet:OnRosterUpdate(world.readRoster)
end

local function advance(world, seconds)
    world.time = world.time + seconds
    local index = 1
    while index <= #world.timers do
        if world.timers[index].at <= world.time then
            local timer = table.remove(world.timers, index)
            timer.callback()
        else
            index = index + 1
        end
    end
end

local index
for index = 1, #fixtures.PROFILES do
    local profile = fixtures.PROFILES[index]

    test.test(profile .. ": a guild member logging in gets a prompt, and Greet posts a starter greeting", function()
        local world = setup(profile)

        world.greet:OnPresence("online", world.names.bolt)

        test.assertEqual(1, #world.shown)
        test.assertEqual("login", world.shown[1].category)
        test.assertEqual(string.match(world.names.bolt, "^[^%-]+"), world.shown[1].label)

        world.handlers.greet(world.shown[1].player)

        test.assertEqual("Hey " .. string.match(world.names.bolt, "^[^%-]+") .. "!", world.sent[1])
        test.assertEqual(0, #world.shown)
        test.assertEqual("table", type(world.database.greet.greetings.join))
    end)

    test.test(profile .. ": {name} uses the alias or main, {character} the character that logged in", function()
        local world = setup(profile)
        world.store:GetGreetState().greetings = { login = { "Hi {name} on {character}" } }

        world.greet:OnPresence("online", world.names.tongs)
        world.greet:OnPresence("online", world.names.bishop)
        world.handlers.greet(world.shown[1].player)
        -- Greet unlocks 2 seconds after the first greeting.
        advance(world, 2)
        world.handlers.greet(world.shown[1].player)

        local anvil = string.match(world.names.anvil, "^[^%-]+")
        local tongs = string.match(world.names.tongs, "^[^%-]+")
        local bishop = string.match(world.names.bishop, "^[^%-]+")
        test.assertEqual("Hi " .. anvil .. " on " .. tongs, world.sent[1])
        test.assertEqual("Hi Rip on " .. bishop, world.sent[2])
    end)

    test.test(profile .. ": {main} and the first and last name placeholders", function()
        local world = setup(profile)
        world.store:GetGreetState().greetings = {
            login = { "{main}|{mainFirst}|{MAINLAST}|{characterfirst}|{CharacterLast}|{name}" },
        }

        world.greet:OnPresence("online", world.names.tongs)
        world.greet:OnPresence("online", world.names.bishop)
        world.handlers.greet(world.shown[1].player)
        -- Greet unlocks 2 seconds after the first greeting.
        advance(world, 2)
        world.handlers.greet(world.shown[1].player)

        if profile == "Forever" then
            test.assertEqual("Anvil Stone|Anvil|Stone|Tongs|Stone|Anvil Stone", world.sent[1])
            -- {main} is the main's name even when the player has an alias.
            test.assertEqual("Bishop Gray|Bishop|Gray|Bishop|Gray|Rip", world.sent[2])
        else
            -- Retail names are one word, so first and last are the whole name.
            test.assertEqual("Anvil|Anvil|Anvil|Tongs|Tongs|Anvil", world.sent[1])
            test.assertEqual("Bishop|Bishop|Bishop|Bishop|Bishop|Rip", world.sent[2])
        end
    end)

    test.test(profile .. ": a character the database doesn't know is its own main", function()
        local world = setup(profile)
        local raw = profile == "Forever" and "Newt Scamander" or "Newt-Area52"
        local _, normalizer = world.greet.context()

        local names = world.greet:Names(normalizer:Key(raw), raw)

        local first = "Newt"
        local last = profile == "Forever" and "Scamander" or "Newt"
        test.assertEqual(first, names.mainfirst)
        test.assertEqual(last, names.mainlast)
        test.assertEqual(names.character, names.main)
        test.assertEqual(names.character, names.name)
    end)

    test.test(profile .. ": {class} and {mainClass} come from the saved classes, localized by the adapter", function()
        local world = setup(profile)
        local partition, normalizer = world.options.context()
        local function key(raw)
            return normalizer:Key(raw)
        end
        local localized = { WARRIOR = "Krieger", MAGE = "Magier" }
        local function named(greet)
            return greet:Names(key(world.names.tongs), world.names.tongs)
        end
        world.greet = world.addon.GuildGreet.Create(setmetatable({
            className = function(token)
                return localized[token]
            end,
        }, { __index = world.options }))

        -- Nothing saved: no class is known.
        test.assertEqual(nil, named(world.greet).class)
        test.assertEqual(nil, named(world.greet).mainclass)

        -- An alt logging in: its own class, and its main's.
        partition:GetCharacter(key(world.names.tongs)).class = "MAGE"
        partition:GetCharacter(key(world.names.anvil)).class = "WARRIOR"
        test.assertEqual("Magier", named(world.greet).class)
        test.assertEqual("Krieger", named(world.greet).mainclass)

        -- The main logging in: {mainClass} equals {class}.
        local main = world.greet:Names(key(world.names.anvil), world.names.anvil)
        test.assertEqual("Krieger", main.class)
        test.assertEqual("Krieger", main.mainclass)

        -- A token the client doesn't know, or a main with no class, is unknown.
        partition:GetCharacter(key(world.names.tongs)).class = "DEMONHUNTER"
        partition:GetCharacter(key(world.names.anvil)).class = nil
        test.assertEqual(nil, named(world.greet).class)
        test.assertEqual(nil, named(world.greet).mainclass)

        -- A character the database doesn't know has no class.
        local stranger = world.greet:Names(key("Newt-Area52"), "Newt-Area52")
        test.assertEqual(nil, stranger.class)
        test.assertEqual(nil, stranger.mainclass)

        -- Without a localizer nothing is known; a greeting still reads fine.
        local plain = world.addon.GuildGreet.Create(world.options)
        partition:GetCharacter(key(world.names.tongs)).class = "MAGE"
        test.assertEqual(nil, named(plain).class)
        test.assertEqual("Hi, adventurer!", (world.addon.GreetingLibrary.Fill("Hi, {class}!", named(plain))))
    end)

    test.test(profile .. ": a greeting with {class} sends the logged-in character's class, or adventurer", function()
        local world = setup(profile)
        local partition, normalizer = world.options.context()
        partition:GetCharacter(normalizer:Key(world.names.bolt)).class = "MAGE"
        world.greet = world.addon.GuildGreet.Create(setmetatable({
            className = function(token)
                return token == "MAGE" and "Mage" or nil
            end,
        }, { __index = world.options }))
        world.greet:OnRosterUpdate(world.readRoster)
        local names = world.greet:Names(normalizer:Key(world.names.bolt), world.names.bolt)
        test.assertEqual("Mage rules, a Mage", world.addon.GreetingLibrary.Fill("{class} rules, a {mainClass}", names))
        local other = world.greet:Names(normalizer:Key(world.names.rust), world.names.rust)
        test.assertEqual("Adventurer rules, a adventurer",
            world.addon.GreetingLibrary.Fill("{class} rules, a {mainClass}", other))
    end)

    test.test(profile .. ": a welcome back follows a logoff of 60 minutes, and relogs are quiet", function()
        local world = setup(profile)
        world.greet:OnPresence("online", world.names.anvil)
        world.handlers.close(world.shown[1].player)

        world.greet:OnPresence("offline", world.names.anvil)
        advance(world, 60 * MINUTE - 1)
        world.greet:OnPresence("online", world.names.tongs)
        test.assertEqual(0, #world.shown)

        world.greet:OnPresence("offline", world.names.tongs)
        advance(world, 60 * MINUTE)
        world.greet:OnPresence("online", world.names.anvil)
        test.assertEqual("welcomeBack", world.shown[1].category)
        world.handlers.greet(world.shown[1].player)
        test.assertEqual("Welcome back, " .. string.match(world.names.anvil, "^[^%-]+") .. "!", world.sent[1])
    end)

    test.test(profile .. ": no prompts for the user's characters, friends, or players already online", function()
        local world = setup(profile)

        world.greet:OnPresence("online", world.names.myAlt)
        world.greet:OnPresence("online", world.names.friend)
        world.greet:OnPresence("online", world.names.me)

        test.assertEqual(0, #world.shown)
    end)
end

test.test("guild greet: a prompt leaves the screen when its 90 seconds are up", function()
    local world = setup("Retail")
    world.greet:OnPresence("online", world.names.bolt)

    advance(world, 89)
    test.assertEqual(1, #world.shown)
    advance(world, 1)
    test.assertEqual(0, #world.shown)
end)

test.test("guild greet: turning Guild Greet off clears prompts and stops new ones", function()
    local world = setup("Retail")
    world.greet:OnPresence("online", world.names.bolt)

    world.store:SetGreetEnabled(false)
    world.greet:OnEnabledChanged(false)
    test.assertEqual(0, #world.shown)

    world.greet:OnPresence("online", world.names.anvil)
    test.assertEqual(0, #world.shown)
    test.assertEqual(0, #world.sent)
end)

test.test("guild greet: nothing is prompted until the first loaded roster", function()
    local addon = load()
    local greet = addon.GuildGreet.Create({
        context = function() return nil end,
        selfKey = function() return nil end,
        store = function() return nil end,
        now = function() return START end,
        after = function() return true end,
        random = function(low) return low end,
        send = function() return true end,
    })

    greet:OnRosterUpdate(function() return {} end)
    greet:OnPresence("online", "Bolt-Area52")

    test.assertFalse(greet.policy:IsReady())
    test.assertEqual(0, #greet.queue:Visible(START))
end)

test.test("guild greet: the Guild Greet setting is on by default and saved account-wide", function()
    local addon = test.newAddon("Core/FellowshipStore.lua")
    local database = { schemaVersion = 1, guilds = {} }
    local store = addon.FellowshipStore.Create(database)

    test.assertTrue(store:GreetEnabled())
    test.assertTrue(store:SetGreetEnabled(false))
    test.assertFalse(addon.FellowshipStore.Create(database):GreetEnabled())

    database.greet = { enabled = "off" }
    test.assertTrue(store:GreetEnabled())
    test.assertFalse(store:SetGreetEnabled(false))
    test.assertEqual("off", database.greet.enabled)

    database.greet = "corrupt"
    test.assertEqual(nil, store:GetGreetState())
    test.assertFalse(store:SetGreetEnabled(true))
end)

-- The adapter -----------------------------------------------------------------

local function client(profile)
    local world = fixtures.newEnvironment(profile)
    local addon = test.newAddon("Adapters/ClientProfile.lua", "Adapters/WoW.lua")
    return addon.Compatibility.Create(world.environment), world, addon
end

test.test("presence patterns match the client's online and offline messages", function()
    local addon = test.newAddon("Adapters/ClientProfile.lua", "Adapters/WoW.lua")
    local patternFor = addon.Compatibility.PatternFor

    test.assertEqual("Bolt Iron", string.match("|Hplayer:Bolt Iron|h[Bolt Iron]|h has come online.",
        (patternFor("|Hplayer:%s|h[%s]|h has come online."))))
    test.assertEqual("Bolt-Area52", string.match("Bolt-Area52 has gone offline.",
        (patternFor("%s has gone offline."))))
    test.assertEqual("Bolt", string.match("Bolt ist jetzt offline.", (patternFor("%1$s ist jetzt offline."))))
    test.assertEqual(nil, string.match("Bolt has gone offline. Really.", (patternFor("%s has gone offline."))))
    test.assertEqual(nil, patternFor(nil))
end)

local profileIndex
for profileIndex = 1, #fixtures.PROFILES do
    local profile = fixtures.PROFILES[profileIndex]

    test.test(profile .. ": system messages become online, offline, and join events", function()
        local compat, world = client(profile)
        world.environment.ERR_FRIEND_ONLINE_SS = "|Hplayer:%s|h[%s]|h has come online."
        world.environment.ERR_FRIEND_OFFLINE_S = "%s has gone offline."
        world.environment.ERR_GUILD_JOIN_S = "%s has joined the guild."
        world.environment.ERR_GUILD_LEAVE_S = "%s has left the guild."
        world.environment.ERR_GUILD_REMOVE_SS = "%s has been kicked out of the guild by %s."
        local heard = {}

        test.assertTrue(compat:ObservePresence(function(kind, name)
            table.insert(heard, kind .. ":" .. name)
        end))
        fixtures.fire(world, "CHAT_MSG_SYSTEM", "|Hplayer:Bolt Iron|h[Bolt Iron]|h has come online.")
        fixtures.fire(world, "CHAT_MSG_SYSTEM", "Bolt-Area52 has gone offline.")
        fixtures.fire(world, "CHAT_MSG_SYSTEM", "Bolt Iron has joined the guild.")
        fixtures.fire(world, "CHAT_MSG_SYSTEM", "No player named 'Bolt-Area52' is currently playing.")
        fixtures.fire(world, "CHAT_MSG_SYSTEM", "Bolt Iron has left the guild.")
        fixtures.fire(world, "CHAT_MSG_SYSTEM", "Rust has been kicked out of the guild by Toolbox.")
        fixtures.fire(world, "CHAT_MSG_SYSTEM", nil)

        test.assertEqual("online:Bolt Iron,offline:Bolt-Area52,join:Bolt Iron,notFound:Bolt-Area52," ..
            "leave:Bolt Iron,removed:Rust", table.concat(heard, ","))
    end)

    test.test(profile .. ": a translation that names the officer first still reports who was removed", function()
        local compat, world = client(profile)
        world.environment.ERR_GUILD_REMOVE_SS = "%2$s hat %1$s aus der Gilde geworfen."
        local heard = {}

        test.assertTrue(compat:ObservePresence(function(kind, name)
            table.insert(heard, kind .. ":" .. name)
        end))
        fixtures.fire(world, "CHAT_MSG_SYSTEM", "Toolbox hat Rust aus der Gilde geworfen.")

        test.assertEqual("removed:Rust", table.concat(heard, ","))
    end)
end

test.test("presence events skip messages the client hides from add-ons", function()
    local compat, world = client("Retail")
    world.environment.issecretvalue = function(value)
        return value == "secret"
    end
    world.environment.ERR_FRIEND_OFFLINE_S = "%s has gone offline."
    local heard = 0
    compat:ObservePresence(function()
        heard = heard + 1
    end)

    fixtures.fire(world, "CHAT_MSG_SYSTEM", "secret")
    test.assertEqual(0, heard)
end)

test.test("greetings are posted to guild chat on either client", function()
    local retail, retailWorld = client("Retail")
    local posted
    retailWorld.environment.C_ChatInfo = {
        SendChatMessage = function(text, channel)
            posted = channel .. ":" .. text
        end,
    }
    test.assertTrue(retail:SendGuildMessage("Hey Bolt!"))
    test.assertEqual("GUILD:Hey Bolt!", posted)

    local forever, foreverWorld = client("Forever")
    foreverWorld.environment.SendChatMessage = function(text, channel)
        posted = channel .. ":" .. text
    end
    test.assertTrue(forever:SendGuildMessage("Hi Bolt!"))
    test.assertEqual("GUILD:Hi Bolt!", posted)

    foreverWorld.environment.SendChatMessage = function()
        error("restricted")
    end
    test.assertFalse(forever:SendGuildMessage("Hi Bolt!"))
    test.assertFalse(forever:SendGuildMessage(""))
end)

-- Logins after a long time away, and joins ------------------------------------

local function firstWord(name)
    return string.match(name, "^[^%-]+")
end

local joinIndex
for joinIndex = 1, #fixtures.PROFILES do
    local profile = fixtures.PROFILES[joinIndex]

    test.test(profile .. ": a player away 30+ days gets an ordinary Login prompt and greeting", function()
        local world = setup(profile)

        world.greet:OnPresence("online", world.names.rust)

        test.assertEqual("login", world.shown[1].category)
        world.handlers.greet(world.shown[1].player)
        test.assertEqual("Hey " .. firstWord(world.names.rust) .. "!", world.sent[1])
    end)

    test.test(profile .. ": someone joining gets a join prompt, and their login no separate one", function()
        local world = setup(profile)

        world.greet:OnPresence("join", world.names.newt)
        world.greet:OnPresence("online", world.names.newt)

        test.assertEqual(1, #world.shown)
        test.assertEqual("join", world.shown[1].category)
        test.assertEqual(firstWord(world.names.newt), world.shown[1].label)
        world.handlers.greet(world.shown[1].player)
        test.assertEqual("Welcome to the guild, " .. firstWord(world.names.newt) .. "!", world.sent[1])
    end)

    test.test(profile .. ": someone not yet in the guild is ignored until their join message", function()
        local world = setup(profile)
        local _, normalizer = world.greet.context()
        world.greet:OnPresence("online", world.names.newt)
        test.assertEqual(0, #world.shown)

        world.greet:OnPresence("join", world.names.newt)
        test.assertEqual("join", world.shown[1].category)
        test.assertEqual("character:" .. normalizer:Key(world.names.newt), world.shown[1].player)
    end)
end

test.test("guild greet: roster last-online times convert to hours away", function()
    local addon = load()
    local hoursAway = addon.GuildGreet.HoursAway

    test.assertEqual(5, hoursAway({ years = 0, months = 0, days = 0, hours = 5 }))
    test.assertEqual(30 * 24, hoursAway({ years = 0, months = 1, days = 0, hours = 0 }))
    test.assertEqual(360 * 24 + 26, hoursAway({ years = 1, months = 0, days = 1, hours = 2 }))
    test.assertEqual(nil, hoursAway(nil))
end)

-- Combat ---------------------------------------------------------------------

test.test("guild greet: prompts wait out combat and appear afterward if still current", function()
    local world = setup("Retail")

    world.greet:OnCombatChanged(true)
    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual(0, #world.shown)

    advance(world, 60)
    world.greet:OnPresence("online", world.names.rust)
    advance(world, 61)
    world.greet:OnCombatChanged(false)

    -- Bolt's prompt expired during the fight; Rust's is still current.
    test.assertEqual(1, #world.shown)
    test.assertEqual(firstWord(world.names.rust), world.shown[1].label)
end)

local combatIndex
for combatIndex = 1, #fixtures.PROFILES do
    local profile = fixtures.PROFILES[combatIndex]

    test.test(profile .. ": entering and leaving combat is reported", function()
        local compat, world = client(profile)
        local states = {}

        test.assertEqual(false, compat:ObserveCombat(function(busy)
            table.insert(states, tostring(busy))
        end))
        fixtures.fire(world, "PLAYER_REGEN_DISABLED")
        fixtures.fire(world, "PLAYER_REGEN_ENABLED")
        fixtures.fire(world, "ENCOUNTER_START")
        fixtures.fire(world, "PLAYER_REGEN_DISABLED")
        fixtures.fire(world, "PLAYER_REGEN_ENABLED")
        -- Still in the encounter after combat drops between pulls.
        fixtures.fire(world, "ENCOUNTER_END")

        test.assertEqual("true,false,true,true,true,false", table.concat(states, ","))
    end)
end

test.test("combat that's already under way when Greet starts is reported", function()
    local compat, world = client("Retail")
    world.inCombat = true
    test.assertEqual(true, compat:ObserveCombat(function() end))

    local encounter, encounterWorld = client("Retail")
    encounterWorld.inEncounter = true
    test.assertEqual(true, encounter:ObserveCombat(function() end))
end)

-- Editing greetings -------------------------------------------------------------

test.test("guild greet: a category with no greetings shows no prompts, and adding one brings them back", function()
    local world = setup("Retail")
    local library = world.greet:Library()
    while #library:Greetings("login") > 0 do
        library:Remove("login", 1)
    end

    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual(0, #world.shown)
    -- Other categories still prompt.
    world.greet:OnPresence("join", world.names.newt)
    test.assertEqual(1, #world.shown)
    test.assertEqual("join", world.shown[1].category)

    world.greet:Library():Add("login", "Hi {name}")
    world.greet:OnPresence("online", world.names.anvil)
    test.assertEqual(2, #world.shown)
    test.assertEqual("login", world.shown[2].category)
end)

test.test("guild greet: a greeting added or edited in the window is used by the next greet", function()
    local world = setup("Forever")
    local library = world.greet:Library()
    library:Remove("login", 3)
    library:Remove("login", 2)
    library:Edit("login", 1, "Ahoy {characterFirst}!")

    world.greet:OnPresence("online", world.names.bolt)
    world.handlers.greet(world.shown[1].player)

    test.assertEqual("Ahoy Bolt!", world.sent[1])
end)

-- Greeter coordination -------------------------------------------------------------

-- The first word of a name as the roster spells it: how guildmates write it
-- in chat ("Anvil" for Anvil-Area52 or Anvil Stone).
local function spoken(name)
    return string.match(name, "^[^%-%s]+")
end

-- `greeter` says `text` in guild chat: by default a greeting naming `name`.
-- Returns whether it counted for any prompt.
local function greeted(world, greeter, name, text)
    return world.greet:OnGuildChat(text or ("Hi " .. spoken(name) .. "!"), world.names[greeter]) > 0
end

local coordinationIndex
for coordinationIndex = 1, #fixtures.PROFILES do
    local profile = fixtures.PROFILES[coordinationIndex]

    test.test(profile .. ": the user's own greeting counts once, even when it shows in guild chat", function()
        local world = setup(profile)
        local _, normalizer = world.greet.context()
        world.store:SetGreetCap(3)
        world.greet:OnPresence("online", world.names.tongs)
        world.greet:OnPresence("online", world.names.bolt)

        world.handlers.greet(world.shown[1].player)
        world.greet:OnGuildChat(world.sent[1], world.names.me)

        local tongs = world.greet.policy:PlayerOf(normalizer:Key(world.names.tongs))
        test.assertEqual(1, world.greet.tally:Count(tongs, world.time))
    end)

    test.test(profile .. ": with no prompt waiting, guild chat isn't looked at; with one, it still counts", function()
        local world = setup(profile)
        local asked = 0
        local context = world.greet.context
        world.greet.context = function()
            asked = asked + 1
            return context()
        end

        test.assertFalse(greeted(world, "bishop", world.names.tongs))
        test.assertEqual(0, asked, "no context, name or text work")

        world.greet:OnPresence("online", world.names.tongs)
        test.assertTrue(greeted(world, "bishop", world.names.tongs))
    end)

    test.test(profile .. ": two greetings in guild chat close the prompt, naming the character or the main", function()
        local world = setup(profile)
        -- Tongs is Anvil's alt.
        world.greet:OnPresence("online", world.names.tongs)

        test.assertTrue(greeted(world, "bishop", world.names.tongs))
        test.assertEqual(1, #world.shown)

        test.assertTrue(greeted(world, "bolt", world.names.anvil, "wb " .. string.lower(spoken(world.names.anvil))))
        test.assertEqual(0, #world.shown)
    end)
end

test.test("guild greet: the cap setting decides when the prompt closes", function()
    local world = setup("Retail")
    world.store:SetGreetCap(1)
    world.greet:OnPresence("online", world.names.anvil)
    greeted(world, "bishop", world.names.anvil)
    test.assertEqual(0, #world.shown)

    world = setup("Retail")
    world.store:SetGreetCap(3)
    world.greet:OnPresence("online", world.names.anvil)
    greeted(world, "bishop", world.names.anvil)
    greeted(world, "bolt", world.names.anvil)
    test.assertEqual(1, #world.shown)
    greeted(world, "rust", world.names.anvil)
    test.assertEqual(0, #world.shown)
end)

test.test("guild greet: a player greeted enough is prompted again once the welcome-back window passes", function()
    local world = setup("Retail")
    world.greet:OnPresence("online", world.names.bolt)
    greeted(world, "bishop", world.names.bolt)
    greeted(world, "anvil", world.names.bolt)
    test.assertEqual(0, #world.shown)

    world.greet:OnPresence("offline", world.names.bolt)
    advance(world, 60 * MINUTE)
    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual(1, #world.shown)
    test.assertEqual("welcomeBack", world.shown[1].category)
end)

test.test("guild greet: only lines naming the arrival count, once per greeter, never their own", function()
    local world = setup("Retail")
    world.store:SetGreetCap(3)
    world.greet:OnPresence("online", world.names.bishop)

    -- Nameless greetings, and the name inside a longer word, don't count.
    test.assertFalse(greeted(world, "bolt", nil, "wb!"))
    test.assertFalse(greeted(world, "bolt", nil, "hi all"))
    test.assertFalse(greeted(world, "bolt", nil, "who has bishops?"))
    -- The arrival's own lines don't count.
    test.assertFalse(greeted(world, "bishop", world.names.bishop))
    -- Their alias does, in any case, but each greeter only once.
    test.assertTrue(greeted(world, "bolt", nil, "hey RIP"))
    test.assertFalse(greeted(world, "bolt", world.names.bishop))
    -- The user's own typed greeting counts, once for all their characters.
    test.assertTrue(greeted(world, "me", world.names.bishop))
    test.assertFalse(greeted(world, "myAlt", world.names.bishop))
    test.assertEqual(1, #world.shown)
    test.assertTrue(greeted(world, "anvil", world.names.bishop))
    test.assertEqual(0, #world.shown)
end)

test.test("guild greet: a line naming two arrivals counts for both", function()
    local world = setup("Retail")
    world.store:SetGreetCap(1)
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.rust)

    test.assertTrue(greeted(world, "bishop", nil, "hey Bolt and Rust"))
    test.assertEqual(0, #world.shown)
end)

test.test("guild greet: a guildmate from a connected realm is named without the realm", function()
    local world = setup("Retail")
    world.store:SetGreetCap(1)
    world.greet:OnPresence("join", "Visitor-Stormrage")
    world.store:SetGreetNumber("welcomeCap", 1)
    test.assertEqual(1, #world.shown)

    test.assertTrue(greeted(world, "bishop", nil, "welcome Visitor!"))
    test.assertEqual(0, #world.shown)
end)

test.test("guild greet: someone who just joined is greeted by name before the roster knows them", function()
    local world = setup("Retail")
    world.store:SetGreetNumber("welcomeCap", 1)

    world.greet:OnPresence("join", world.names.newt)
    test.assertEqual(1, #world.shown)
    test.assertTrue(greeted(world, "bishop", world.names.newt))
    test.assertEqual(0, #world.shown)
end)

test.test("guild greet: a prompt closes when its player goes offline", function()
    local world = setup("Retail")
    world.greet:OnPresence("online", world.names.anvil)
    world.greet:OnPresence("online", world.names.bolt)

    world.greet:OnPresence("offline", world.names.anvil)

    test.assertEqual(1, #world.shown)
    test.assertContains(world.shown[1].label, "Bolt")
end)

test.test("guild greet: a prompt closes when its player leaves the guild or is removed, even before it shows",
    function()
        local world = setup("Retail")
        world.greet:OnPresence("online", world.names.anvil)
        world.greet:OnPresence("online", world.names.bolt)
        world.showDelay = 10
        world.greet:OnPresence("online", world.names.rust)

        world.greet:OnPresence("leave", world.names.anvil)
        world.greet:OnPresence("removed", world.names.rust)
        advance(world, 10)

        test.assertEqual(1, #world.shown)
        test.assertContains(world.shown[1].label, "Bolt")
        test.assertEqual(0, #world.sent)
    end)

test.test("guild greet: a prompt for someone a roster scan saw leave closes, and pressing it sends nothing",
    function()
        local world = setup("Retail")
        local partition, normalizer = world.greet.context()
        world.greet:OnPresence("online", world.names.bolt)
        world.greet:OnPresence("online", world.names.rust)
        local bolt = world.shown[1].player

        partition:MarkDeparted(normalizer:Key(world.names.bolt), world.time)
        test.assertEqual(nil, world.greet:Greet(bolt))
        test.assertEqual(0, #world.sent)
        test.assertEqual(1, #world.shown)
        test.assertContains(world.shown[1].label, "Rust")

        partition:MarkDeparted(normalizer:Key(world.names.rust), world.time)
        advance(world, 1)
        world.greet:Refresh()
        test.assertEqual(0, #world.shown)
    end)

test.test("guild greet: a login prompt for a purged character closes, but a join prompt before its scan stays",
    function()
        local world = setup("Retail")
        local partition, normalizer = world.greet.context()
        world.greet:OnPresence("online", world.names.bolt)
        world.greet:OnPresence("join", "Newcomer")
        test.assertEqual(2, #world.shown)

        local bolt = normalizer:Key(world.names.bolt)
        partition:MarkDeparted(bolt, world.time)
        partition:Purge(bolt, world.time)
        world.greet:Refresh()

        test.assertEqual(1, #world.shown)
        test.assertContains(world.shown[1].label, "Newcomer")
    end)

test.test("guild greet: accented names match whatever their case, but a one-letter name never does", function()
    local world = setup("Retail")
    world.store:SetGreetCap(1)
    local partition, normalizer = world.greet.context()
    local bolt = partition:GetCharacter(normalizer:Key(world.names.bolt)).player
    partition:SetAlias(bolt, "\195\137owyn", "manual")
    world.greet:OnPresence("online", world.names.bolt)

    -- "É" is one letter, two bytes.
    partition:SetAlias(bolt, "\195\137", "manual")
    test.assertFalse(greeted(world, "bishop", nil, "\195\169 verdade"))
    partition:SetAlias(bolt, "\195\137owyn", "manual")
    test.assertTrue(greeted(world, "bishop", nil, "welcome \195\169owyn"))
    test.assertEqual(0, #world.shown)
end)

test.test("guild greet: an alias with a dash is matched whole, never cut like a realm", function()
    local world = setup("Retail")
    world.store:SetGreetCap(1)
    local partition, normalizer = world.greet.context()
    local bolt = partition:GetCharacter(normalizer:Key(world.names.bolt)).player
    partition:SetAlias(bolt, "Tank-Healer", "manual")
    world.greet:OnPresence("online", world.names.bolt)

    test.assertFalse(greeted(world, "bishop", nil, "need a tank"))
    test.assertTrue(greeted(world, "bishop", nil, "hey Tank-Healer"))
end)

test.test("guild greet: another character of the player going offline leaves the prompt", function()
    local world = setup("Retail")
    -- Tongs is Anvil's alt: both online at once, Tongs' prompt showing.
    world.greet:OnPresence("online", world.names.tongs)
    test.assertEqual(1, #world.shown)

    world.greet:OnPresence("offline", world.names.anvil)
    test.assertEqual(1, #world.shown)
    world.greet:OnPresence("offline", world.names.tongs)
    test.assertEqual(0, #world.shown)
end)

test.test("guild greet: a newcomer linked by a scan after joining still can't greet themselves, and going "
    .. "offline closes the prompt", function()
    local world = setup("Retail")
    world.store:SetGreetNumber("welcomeCap", 1)
    world.greet:OnPresence("join", world.names.newt)
    test.assertEqual(1, #world.shown)

    -- The scan records Newt, with a player of their own.
    local partition, normalizer = world.greet.context()
    partition:RecordCharacter(normalizer:Key(world.names.newt), { name = world.names.newt, level = 1 })
    test.assertFalse(greeted(world, "newt", world.names.newt))
    test.assertEqual(1, #world.shown)

    world.greet:OnPresence("offline", world.names.newt)
    test.assertEqual(0, #world.shown)
end)

-- Older versions' "greeted" message (GuildGreet.LEGACY_GREETED) --------------------

-- A "greeted" message from `greeter` about `name`, for an arrival at `at`.
local function legacyGreeted(world, greeter, name, at)
    local _, normalizer = world.greet.context()
    return world.greet:OnGreeted({
        v = world.addon.GuildGreet.PROTOCOL,
        t = world.addon.GuildGreet.TYPE_GREETED,
        c = normalizer:Key(name),
        a = at or world.time,
    }, world.names[greeter])
end

test.test("guild greet: pressing Greet tells older versions, a typed greeting doesn't", function()
    local world = setup("Retail")
    local _, normalizer = world.greet.context()
    world.store:SetGreetCap(3)
    world.greet:OnPresence("online", world.names.tongs)

    test.assertTrue(greeted(world, "me", world.names.tongs))
    test.assertEqual(nil, world.announced, "typed by hand: nothing sent")

    world.greet:OnPresence("online", world.names.bolt)
    world.handlers.greet(world.shown[2].player)
    test.assertEqual(1, #world.announced)
    local message = world.announced[1]
    test.assertEqual(1, message.v)
    test.assertEqual("greeted", message.t)
    test.assertEqual(normalizer:Key(world.names.bolt), message.c)
    test.assertEqual(START, message.a)
end)

test.test("guild greet: an older version's greeted message counts once per greeter and closes the prompt", function()
    local world = setup("Retail")
    world.greet:OnPresence("online", world.names.anvil)

    -- Heard in guild chat and as the message: one greeting.
    test.assertTrue(greeted(world, "bishop", world.names.anvil))
    test.assertFalse(legacyGreeted(world, "bishop", world.names.anvil))
    test.assertEqual(1, #world.shown)
    -- The message alone counts, for any of the player's characters.
    test.assertTrue(legacyGreeted(world, "bolt", world.names.tongs))
    test.assertEqual(0, #world.shown)
end)

test.test("guild greet: own, late, unplaceable and malformed greeted messages don't count", function()
    local world = setup("Retail")
    world.greet:OnPresence("online", world.names.anvil)

    test.assertFalse(legacyGreeted(world, "me", world.names.anvil))
    test.assertFalse(legacyGreeted(world, "myAlt", world.names.anvil))
    test.assertFalse(legacyGreeted(world, "bolt", world.names.anvil, START - 60 * MINUTE))
    test.assertFalse(legacyGreeted(world, "bolt", world.names.friend))
    test.assertFalse(world.greet:OnGreeted({ v = 1, t = "greeted", c = 42, a = START }, world.names.bolt))
    test.assertFalse(world.greet:OnGreeted({ v = 99, t = "greeted", c = "anvil", a = START }, world.names.bolt))
    test.assertEqual(1, #world.shown)
end)

test.test("guild greet: with LEGACY_GREETED off, the greeted message is neither sent nor counted", function()
    local world = setup("Retail")
    world.addon.GuildGreet.LEGACY_GREETED = false
    world.store:SetGreetCap(1)
    world.greet:OnPresence("online", world.names.anvil)

    test.assertFalse(legacyGreeted(world, "bishop", world.names.anvil))
    test.assertEqual(1, #world.shown)
    world.handlers.greet(world.shown[1].player)
    test.assertEqual(nil, world.announced)
end)

test.test("guild greet: the greeting cap is saved account-wide, from 1 to 10, default 2", function()
    local addon = test.newAddon("Core/FellowshipStore.lua")
    local database = { schemaVersion = 1, guilds = {} }
    local store = addon.FellowshipStore.Create(database)

    test.assertEqual(2, store:GreetCap())
    test.assertTrue(store:SetGreetCap(10))
    test.assertEqual(10, addon.FellowshipStore.Create(database):GreetCap())
    test.assertFalse(store:SetGreetCap(0))
    test.assertFalse(store:SetGreetCap(11))
    test.assertFalse(store:SetGreetCap(2.5))
    test.assertEqual(10, store:GreetCap())

    database.greet.cap = "lots"
    test.assertEqual(2, store:GreetCap())
    test.assertFalse(store:SetGreetCap(3))
    test.assertEqual("lots", database.greet.cap)
end)

-- Settings ------------------------------------------------------------------------

test.test("guild greet settings: categories, thresholds and characters default on, and save account-wide", function()
    local addon = test.newAddon("Core/FellowshipStore.lua")
    local database = { schemaVersion = 1, guilds = {} }
    local store = addon.FellowshipStore.Create(database)

    test.assertTrue(store:GreetCategoryEnabled("login"))
    test.assertEqual(60, store:GreetNumber("welcomeBackMinutes"))
    test.assertEqual(3, store:GreetNumber("welcomeCap"))
    test.assertEqual(nil, store:GreetNumber("longAbsenceDays"), "a long absence is a fixed 30 days")
    test.assertTrue(store:GreetOnCharacter("toolbox"))

    test.assertTrue(store:SetGreetCategoryEnabled("login", false))
    test.assertTrue(store:SetGreetNumber("welcomeBackMinutes", 120))
    test.assertTrue(store:SetGreetNumber("welcomeCap", 1))
    test.assertTrue(store:SetGreetOnCharacter("toolbox", false))

    local again = addon.FellowshipStore.Create(database)
    test.assertFalse(again:GreetCategoryEnabled("login"))
    test.assertTrue(again:GreetCategoryEnabled("join"))
    test.assertEqual(120, again:GreetNumber("welcomeBackMinutes"))
    test.assertEqual(1, again:GreetNumber("welcomeCap"))
    test.assertFalse(again:GreetOnCharacter("toolbox"))
    test.assertTrue(again:GreetOnCharacter("hammer"))

    test.assertTrue(store:SetGreetOnCharacter("toolbox", true))
    test.assertTrue(store:GreetOnCharacter("toolbox"))
    test.assertEqual(nil, next(database.greet.offCharacters))
end)

test.test("guild greet settings: ranges are enforced and unusable saved values are left alone", function()
    local addon = test.newAddon("Core/FellowshipStore.lua")
    local database = { schemaVersion = 1, guilds = {} }
    local store = addon.FellowshipStore.Create(database)

    test.assertFalse(store:SetGreetNumber("welcomeBackMinutes", 0))
    test.assertFalse(store:SetGreetNumber("welcomeBackMinutes", 121))
    test.assertFalse(store:SetGreetNumber("welcomeCap", 11))
    test.assertFalse(store:SetGreetNumber("welcomeCap", 1.5))
    test.assertFalse(store:SetGreetNumber("longAbsenceDays", 2))
    test.assertFalse(store:SetGreetNumber("nonsense", 3))
    test.assertEqual(nil, store:GreetNumber("nonsense"))

    database.greet = {
        welcomeBackMinutes = "soon", welcomeCap = -4,
        categories = "corrupt", offCharacters = "corrupt",
    }
    test.assertEqual(60, store:GreetNumber("welcomeBackMinutes"))
    test.assertEqual(3, store:GreetNumber("welcomeCap"))
    test.assertTrue(store:GreetCategoryEnabled("login"))
    test.assertTrue(store:GreetOnCharacter("toolbox"))
    test.assertFalse(store:SetGreetNumber("welcomeBackMinutes", 20))
    test.assertFalse(store:SetGreetCategoryEnabled("login", false))
    test.assertFalse(store:SetGreetOnCharacter("toolbox", false))
    test.assertEqual("soon", database.greet.welcomeBackMinutes)
    test.assertEqual("corrupt", database.greet.categories)
    test.assertEqual("corrupt", database.greet.offCharacters)
end)

test.test("guild greet: turning a category off stops its prompts only, and closes any waiting", function()
    local world = setup("Retail")
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.rust)
    test.assertEqual(2, #world.shown)

    world.store:SetGreetCategoryEnabled("login", false)
    world.greet:OnCategoryChanged("login", false)

    test.assertEqual(0, #world.shown)
    world.greet:OnPresence("online", world.names.bishop)
    test.assertEqual(0, #world.shown)
    -- Joins still prompt.
    world.greet:OnPresence("join", world.names.newt)
    test.assertEqual("join", world.shown[1].category)
end)

test.test("guild greet: a welcome-back time saved before the new default is kept and used", function()
    local world = setup("Retail")
    world.store:GetGreetState().welcomeBackMinutes = 15
    world.greet:OnPresence("online", world.names.anvil)
    world.handlers.close(world.shown[1].player)

    test.assertEqual(15, world.store:GreetNumber("welcomeBackMinutes"))
    world.greet:OnPresence("offline", world.names.anvil)
    advance(world, 15 * MINUTE)
    world.greet:OnPresence("online", world.names.anvil)
    test.assertEqual("welcomeBack", world.shown[1].category)
end)

test.test("guild greet: the saved threshold changes the welcome-back boundary; a long absence stays 30 days", function()
    local world = setup("Retail")
    world.store:SetGreetNumber("welcomeBackMinutes", 5)
    -- Older saved data may still hold a long-absence setting; it's ignored.
    world.store:GetGreetState().longAbsenceDays = 2

    -- Anvil last logged in 2 days ago: a plain login.
    world.greet:OnPresence("online", world.names.anvil)
    test.assertEqual("login", world.shown[1].category)
    world.handlers.close(world.shown[1].player)

    world.greet:OnPresence("offline", world.names.anvil)
    advance(world, 5 * MINUTE)
    world.greet:OnPresence("online", world.names.anvil)
    test.assertEqual("welcomeBack", world.shown[1].category)
end)

test.test("guild greet: turning Greet off on one character keeps it on the others", function()
    local world = setup("Retail")
    local _, normalizer = world.greet.context()
    local me = normalizer:Key(world.names.me)
    world.store:SetGreetOnCharacter(me, false)

    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual(0, #world.shown)

    -- The same saved data, logged in on the alt.
    world.greet.selfKey = function()
        return normalizer:Key(world.names.myAlt)
    end
    world.greet:OnPresence("online", world.names.bishop)
    test.assertEqual(1, #world.shown)
    test.assertEqual("table", type(world.store:GetGreetState().greetings))
end)

test.test("leaving an instance mid-encounter releases prompts after the loading screen", function()
    local compat, world = client("Retail")
    local states = {}
    compat:ObserveCombat(function(busy)
        table.insert(states, tostring(busy))
    end)

    world.inEncounter = true
    fixtures.fire(world, "ENCOUNTER_START")
    -- Hearthed out: no ENCOUNTER_END, then a loading screen.
    world.inEncounter = false
    fixtures.fire(world, "PLAYER_ENTERING_WORLD")

    test.assertEqual("true,false", table.concat(states, ","))
end)

test.test("guild greet: greeting still finishes when the guild data is gone", function()
    local world = setup("Retail")
    world.greet:OnPresence("online", world.names.bolt)
    local player = world.shown[1].player
    world.greet.context = function()
        return nil
    end

    world.handlers.greet(player)

    test.assertEqual(1, #world.sent)
    test.assertEqual(0, #world.shown)
end)

-- Show delay -----------------------------------------------------------------------

test.test("guild greet: a prompt shows 5 to 10 seconds after the arrival, picked at random", function()
    local world = setup("Retail")
    world.greet.showDelay = nil
    local asked
    world.greet.random = function(low, high)
        asked = low .. "-" .. high
        return 8
    end

    world.greet:OnPresence("join", world.names.newt)
    test.assertEqual("5-10", asked)
    test.assertEqual(0, #world.shown)
    advance(world, 7)
    test.assertEqual(0, #world.shown)
    advance(world, 1)
    test.assertEqual(1, #world.shown)
    -- It still gets its full 90 seconds on screen.
    advance(world, 89)
    test.assertEqual(1, #world.shown)
    advance(world, 1)
    test.assertEqual(0, #world.shown)
end)

test.test("guild greet: a player greeted enough while their prompt waits never gets one", function()
    local world = setup("Retail")
    world.showDelay = 10
    world.store:SetGreetCap(1)

    world.greet:OnPresence("online", world.names.bolt)
    greeted(world, "bishop", world.names.bolt)
    advance(world, 10)

    test.assertEqual(0, #world.shown)
end)

test.test("guild greet: guild chat is watched from the arrival, before the prompt shows, until enough greetings", function()
    local world = setup("Retail")
    world.showDelay = 10
    world.store:SetGreetCap(2)
    local asked = 0
    local context = world.greet.context
    world.greet.context = function()
        asked = asked + 1
        return context()
    end

    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual(0, #world.shown)
    -- Welcomes in the moments before the prompt shows still count.
    test.assertTrue(greeted(world, "bishop", world.names.bolt))
    advance(world, 10)
    test.assertEqual(1, #world.shown)
    test.assertTrue(greeted(world, "rust", world.names.bolt))
    test.assertEqual(0, #world.shown)

    -- With enough greetings, guild chat isn't looked at any more.
    asked = 0
    test.assertFalse(greeted(world, "anvil", world.names.bolt))
    test.assertEqual(0, asked)
end)

test.test("guild greet: a failing random pick still delays the prompt", function()
    local world = setup("Retail")
    world.greet.showDelay = nil
    world.greet.random = function()
        error("boom")
    end

    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual(0, #world.shown)
    advance(world, 5)
    test.assertEqual(1, #world.shown)
end)

test.test("guild greet: without timers, a prompt shows at once instead of never", function()
    local world = setup("Retail")
    world.showDelay = 7
    world.greet.after = function()
        return false
    end

    world.greet:OnPresence("online", world.names.bolt)

    test.assertEqual(1, #world.shown)
end)

test.test("guild greet: each Greet adds weight, and with 3 add-on users online new prompts wait 2.5s a weight", function()
    local world = setup("Retail")
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.rust)
    world.greet:Greet(world.shown[1].player)
    advance(world, 2)
    world.greet:Greet(world.shown[1].player)
    -- The first press's 1 faded for the 2 seconds before the second.
    test.assertTrue(math.abs(world.store:GreetWeight().weight - (2 - 0.2 * 2 / 60)) < 1e-9)
    world.store:SetGreetWeight({ weight = 2, at = world.time })
    world.addonOnline = 3

    -- 2 weight: 5 seconds on top of the usual delay (0 here).
    advance(world, 30)
    local weight = world.greet:Weight(world.time)
    test.assertEqual(1.9, math.floor(weight * 10 + 0.5) / 10, "0.2 a minute fades 0.1 in 30 seconds")
    world.greet:OnPresence("online", world.names.anvil)
    test.assertEqual(0, #world.shown)
    advance(world, 4)
    test.assertEqual(0, #world.shown)
    advance(world, 1)
    test.assertEqual(1, #world.shown)
end)

test.test("guild greet: greet weight never delays with fewer than 3 add-on users online, or when unknown", function()
    local world = setup("Retail")
    world.store:SetGreetWeight({ weight = 6, at = world.time })

    world.addonOnline = 2
    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual(1, #world.shown)

    world.addonOnline = nil
    world.greet:OnPresence("online", world.names.rust)
    test.assertEqual(2, #world.shown)
end)

test.test("guild greet: weight caps at 6 (15 seconds) and fades 1 every 5 minutes, also while away", function()
    local world = setup("Retail")
    world.store:SetGreetWeight({ weight = 6, at = world.time })
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:Greet(world.shown[1].player)
    test.assertEqual(6, world.store:GreetWeight().weight, "no more than 6")
    world.addonOnline = 5

    -- Logged out for 10 minutes: 2 faded.
    advance(world, 600)
    test.assertEqual(4, world.greet:Weight(world.time))
    world.greet:OnPresence("online", world.names.rust)
    advance(world, 9)
    test.assertEqual(0, #world.shown)
    advance(world, 1)
    test.assertEqual(1, #world.shown)

    -- Gone entirely after 30 minutes.
    advance(world, 1800)
    test.assertEqual(0, world.greet:Weight(world.time))
end)

test.test("guild greet: others' greetings during the extra wait count, and the prompt never shows once enough", function()
    local world = setup("Retail")
    world.addonOnline = 4
    world.store:SetGreetCap(2)
    world.store:SetGreetWeight({ weight = 6, at = world.time })

    world.greet:OnPresence("online", world.names.bolt)
    test.assertTrue(greeted(world, "bishop", world.names.bolt))
    test.assertTrue(greeted(world, "rust", world.names.bolt))
    advance(world, 15)

    test.assertEqual(0, #world.shown)
end)

test.test("guild greet: a press while Greet is locked adds no weight", function()
    local world = setup("Retail")
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.rust)
    world.greet:Greet(world.shown[1].player)
    test.assertEqual(nil, world.greet:Greet(world.shown[1].player))

    test.assertEqual(1, world.store:GreetWeight().weight)
end)

test.test("greet: prompts in instances are off by default, and turned on show inside one", function()
    local world = setup("Retail")
    world.inInstance = true

    -- Off by default: inside an instance, nobody is prompted.
    test.assertFalse(world.store:GreetInInstances())
    world.greet:OnPresence("online", world.names.rust)
    test.assertEqual(0, #world.shown)

    -- Turned on, arrivals inside are prompted as anywhere.
    test.assertTrue(world.store:SetGreetInInstances(true))
    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual(1, #world.shown)

    -- Turned off, the waiting prompt closes and new arrivals aren't prompted.
    test.assertTrue(world.store:SetGreetInInstances(false))
    world.greet:OnSnoozeChanged()
    test.assertEqual(0, #world.shown)
    world.greet:OnPresence("online", world.names.bishop)
    test.assertEqual(0, #world.shown)

    -- Out in the world again, arrivals are prompted, and the ones that came
    -- online inside aren't brought back.
    world.inInstance = false
    world.greet:OnSnoozeChanged()
    test.assertEqual(0, #world.shown)
    world.greet:OnPresence("online", world.names.anvil)
    test.assertEqual(1, #world.shown)

    -- The setting is kept, and an unusable saved value is left alone.
    test.assertFalse(world.store:GreetInInstances())
    world.database.greet.inInstances = "yes"
    test.assertFalse(world.store:GreetInInstances())
    test.assertFalse(world.store:SetGreetInInstances(false))
    test.assertFalse(world.store:SetGreetInInstances("off"))
end)

-- Snoozing ---------------------------------------------------------------------

-- A world whose Bolt is a Frequent group friend (starred) and Bishop only
-- grouped with, and whose party state is `world.inParty`.
local function snoozeWorld()
    local world = setup("Retail")
    world.tiers = {}
    world.options.friendTier = function(key)
        return world.tiers[key]
    end
    world.options.inParty = function()
        return world.inParty == true
    end
    reload(world)
    local _, normalizer = world.options.context()
    world.tiers[normalizer:Key(world.names.bolt)] = "frequent"
    world.tiers[normalizer:Key(world.names.bishop)] = "grouped"
    return world
end

test.test("greet: a party snoozes greetings only while Snooze greetings when in party is on", function()
    local world = snoozeWorld()
    world.inParty = true

    -- Off by default: in a party, arrivals are prompted as anywhere.
    test.assertFalse(world.store:GreetSnoozeInParty())
    world.greet:OnPresence("online", world.names.rust)
    test.assertEqual(1, #world.shown)

    -- Turned on, the waiting prompt closes and new arrivals aren't prompted.
    test.assertTrue(world.store:SetGreetSnoozeInParty(true))
    world.greet:OnSnoozeChanged()
    test.assertEqual(0, #world.shown)
    world.greet:OnPresence("online", world.names.anvil)
    test.assertEqual(0, #world.shown)

    -- Out of the party, arrivals are prompted again; the ones from before
    -- aren't brought back.
    world.inParty = false
    world.greet:OnSnoozeChanged()
    world.greet:OnPresence("online", world.names.bishop)
    test.assertEqual(1, #world.shown)

    -- An unusable saved value counts as off and is left alone.
    world.database.greet.snoozeInParty = "yes"
    test.assertFalse(world.store:GreetSnoozeInParty())
    test.assertFalse(world.store:SetGreetSnoozeInParty(true))
    test.assertFalse(world.store:SetGreetSnoozeInParty("on"))
end)

test.test("greet: Greet friends while snoozed lets starred friends through every snooze", function()
    local world = snoozeWorld()
    world.inParty = true
    world.inInstance = true
    test.assertTrue(world.store:SetGreetSnoozeInParty(true))

    -- Off by default: nobody is prompted, friends included.
    test.assertFalse(world.store:GreetFriendsWhileSnoozed())
    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual(0, #world.shown)

    -- On: a starred friend is prompted inside the instance and the party,
    -- but a player only grouped with isn't.
    test.assertTrue(world.store:SetGreetFriendsWhileSnoozed(true))
    world.greet:OnPresence("offline", world.names.bolt)
    advance(world, 60 * MINUTE)
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.bishop)
    test.assertEqual(1, #world.shown)
    test.assertEqual("Bolt", world.shown[1].label)

    -- The Greetings card's Snooze spares them too.
    world.inParty, world.inInstance = false, false
    test.assertTrue(world.greet:Snooze())
    test.assertEqual(1, #world.shown, "the friend's prompt stays")

    -- Turned off while snoozed, the friend's prompt closes too.
    test.assertTrue(world.store:SetGreetFriendsWhileSnoozed(false))
    world.greet:OnSnoozeChanged()
    test.assertEqual(0, #world.shown)
end)

test.test("greet: Snooze stops prompts for 30 minutes, survives a reload, and can be woken early", function()
    local world = snoozeWorld()
    world.greet:OnPresence("online", world.names.rust)
    test.assertEqual(1, #world.shown)

    test.assertTrue(world.greet:Snooze())
    test.assertEqual(0, #world.shown, "the prompt showing closes")
    test.assertEqual(START + 30 * MINUTE, world.greet:SnoozedUntil(START))
    world.greet:OnPresence("online", world.names.anvil)
    test.assertEqual(0, #world.shown)

    -- Still snoozed after a reload.
    reload(world)
    advance(world, 29 * MINUTE)
    world.greet:OnPresence("online", world.names.bishop)
    test.assertEqual(0, #world.shown)

    -- Over after 30 minutes.
    advance(world, MINUTE)
    test.assertEqual(nil, world.greet:SnoozedUntil(world.time))
    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual(1, #world.shown)

    -- Woken early, arrivals are prompted at once.
    test.assertTrue(world.greet:Snooze())
    test.assertEqual(0, #world.shown)
    test.assertTrue(world.greet:Wake())
    test.assertEqual(nil, world.greet:SnoozedUntil(world.time))
    world.greet:OnPresence("offline", world.names.rust)
    advance(world, 60 * MINUTE)
    world.greet:OnPresence("online", world.names.rust)
    test.assertEqual(1, #world.shown)

    -- An unusable saved value counts as never pressed, and is replaced.
    world.database.greet.snoozedUntil = "later"
    test.assertEqual(nil, world.store:GreetSnoozedUntil())
    test.assertFalse(world.store:SetGreetSnoozedUntil("later"))
    test.assertTrue(world.store:SetGreetSnoozedUntil(START))
    test.assertEqual(START, world.store:GreetSnoozedUntil())
end)

-- Greet cooldown ---------------------------------------------------------------

-- Bolt, Bishop and Anvil come online.
local function threeArrive(world)
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.bishop)
    world.greet:OnPresence("online", world.names.anvil)
    test.assertEqual(3, #world.shown)
end

test.test("guild greet: Greet locks 2, then 4 seconds after greetings in a row, and resets once a lock ends unused",
    function()
        local world = setup("Retail")
        threeArrive(world)

        test.assertEqual("Hey Bolt!", world.greet:Greet(world.shown[1].player))
        test.assertEqual(2, world.lockedFor)
        -- A press while locked does nothing; the prompt stays.
        test.assertEqual(nil, world.greet:Greet(world.shown[1].player))
        test.assertEqual(2, #world.shown)
        test.assertEqual(1, #world.sent)
        advance(world, 1)
        test.assertEqual(1, world.lockedFor, "the countdown redraws every second")
        advance(world, 1)
        test.assertEqual(0, world.lockedFor)

        test.assertTrue(world.greet:Greet(world.shown[1].player) ~= nil)
        test.assertEqual(4, world.lockedFor, "the second greeting in a row locks for 4")
        advance(world, 4)
        test.assertTrue(world.greet:Greet(world.shown[1].player) ~= nil)
        test.assertEqual(6, world.lockedFor)
        test.assertEqual(3, #world.sent)

        -- The lock ends with no prompt showing, so the next starts at 2.
        advance(world, 6)
        world.greet:OnPresence("online", world.names.rust)
        world.greet:Greet(world.shown[1].player)
        test.assertEqual(4, #world.sent)
        test.assertEqual(2, world.lockedFor)
    end)

test.test("guild greet: a lock that ends with prompts still showing keeps the streak", function()
    local world = setup("Retail")
    threeArrive(world)

    world.greet:Greet(world.shown[1].player)
    advance(world, 30)
    world.greet:Greet(world.shown[1].player)

    test.assertEqual(4, world.lockedFor)
end)

test.test("guild greet: a prompt whose player others greeted enough during the lock closes unposted", function()
    local world = setup("Retail")
    threeArrive(world)
    world.greet:Greet(world.shown[1].player)

    test.assertTrue(greeted(world, "bolt", world.names.bishop))
    test.assertTrue(greeted(world, "rust", world.names.bishop))

    test.assertEqual(1, #world.shown, "only Anvil's prompt is left")
    advance(world, 2)
    world.greet:Greet(world.shown[1].player)
    test.assertEqual(2, #world.sent)
    test.assertContains(world.sent[2], string.match(world.names.anvil, "^[^%-]+"))
end)

test.test("guild greet: without timers, Greet never locks", function()
    local world = setup("Retail")
    world.greet.after = function()
        return false
    end
    world.showDelay = 0
    threeArrive(world)

    local index
    for index = 1, 3 do
        world.greet:Greet(world.shown[1].player)
    end

    test.assertEqual(3, #world.sent)
    test.assertEqual(0, world.lockedFor)
end)

-- Slow mode ----------------------------------------------------------------

-- The labels of the prompts showing.
local function shownLabels(world)
    local labels = {}
    local index
    for index = 1, #world.shown do
        table.insert(labels, world.shown[index].label)
    end
    return table.concat(labels, ",")
end

test.test("guild greet: Slow mode off (0), Greet closes only its own prompt and starts no cooldown", function()
    local world = setup("Retail")
    world.slowMinutes = 0
    threeArrive(world)

    world.greet:Greet(world.shown[1].player)

    test.assertEqual(2, #world.shown)
    test.assertEqual(nil, world.store:GreetSlowPressedAt())
    world.greet:OnPresence("online", world.names.rust)
    test.assertEqual(3, #world.shown)
end)

test.test("guild greet: in Slow mode, greeting one of three prompts posts it and closes the other two", function()
    local world = setup("Retail")
    world.slowMinutes = 5
    threeArrive(world)

    test.assertEqual("Hey Rip!", world.greet:Greet(world.shown[2].player))

    test.assertEqual(1, #world.sent)
    test.assertEqual(0, #world.shown)
    test.assertEqual(START, world.store:GreetSlowPressedAt())
end)

test.test("guild greet: in Slow mode, no new prompts until the cooldown ends, and arrivals then are skipped", function()
    local world = setup("Retail")
    world.slowMinutes = 5
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.bishop)
    world.greet:Greet(world.shown[1].player)

    world.greet:OnPresence("online", world.names.anvil)
    advance(world, 5 * MINUTE - 1)
    world.greet:OnPresence("online", world.names.rust)
    test.assertEqual(0, #world.shown)

    -- Over: new arrivals prompt again, but those skipped aren't brought back.
    advance(world, 1)
    test.assertEqual(0, #world.shown)
    world.greet:OnPresence("online", world.names.tongs)
    test.assertEqual(0, #world.shown, "Tongs is Anvil's alt, and Anvil is still online")
    world.greet:OnPresence("offline", world.names.rust)
    world.greet:OnPresence("offline", world.names.anvil)
    world.greet:OnPresence("offline", world.names.tongs)
    advance(world, 60 * MINUTE)
    world.greet:OnPresence("online", world.names.rust)
    test.assertEqual("Rust", shownLabels(world))
end)

test.test("guild greet: in Slow mode, a prompt still waiting to show when Greet is pressed never shows", function()
    local world = setup("Retail")
    world.slowMinutes = 5
    world.showDelay = 7
    world.greet:OnPresence("online", world.names.bolt)
    advance(world, 7)
    world.greet:OnPresence("online", world.names.bishop)
    test.assertEqual(1, #world.shown)

    world.greet:Greet(world.shown[1].player)
    advance(world, 30)

    test.assertEqual(0, #world.shown)
end)

test.test("guild greet: in Slow mode, join prompts show, stay open, and greeting one starts no cooldown", function()
    local world = setup("Retail")
    world.slowMinutes = 5
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("join", world.names.newt)
    test.assertEqual(2, #world.shown)

    -- Greeting Bolt leaves Newt's join prompt open.
    world.greet:Greet(world.shown[1].player)
    test.assertEqual("Newt", shownLabels(world))
    world.greet:OnPresence("online", world.names.rust)
    test.assertEqual("Newt", shownLabels(world), "no login prompt during the cooldown")

    -- Greeting the join prompt doesn't start (or restart) the cooldown.
    advance(world, 2)
    world.greet:Greet(world.shown[1].player)
    test.assertEqual(2, #world.sent)
    test.assertEqual(START, world.store:GreetSlowPressedAt())

    -- And outside one, a join greeting leaves the next arrival prompted.
    world = setup("Retail")
    world.slowMinutes = 5
    world.greet:OnPresence("join", world.names.newt)
    world.greet:Greet(world.shown[1].player)
    test.assertEqual(nil, world.store:GreetSlowPressedAt())
    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual("Bolt", shownLabels(world))
end)

test.test("guild greet: in Slow mode, typed and others' greetings don't start the cooldown", function()
    local world = setup("Retail")
    world.slowMinutes = 5
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.bishop)

    test.assertTrue(greeted(world, "me", world.names.bolt))
    test.assertTrue(greeted(world, "anvil", world.names.bishop))
    world.greet:OnGreeted({ v = 1, t = "greeted", c = "bishop-area52", a = START }, world.names.rust)

    test.assertEqual(nil, world.store:GreetSlowPressedAt())
    world.greet:OnPresence("online", world.names.rust)
    test.assertContains(shownLabels(world), "Rust")
end)

test.test("guild greet: the Slow mode cooldown carries across a reload and to another character", function()
    local world = setup("Retail")
    world.slowMinutes = 5
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:Greet(world.shown[1].player)

    reload(world)
    world.greet:OnPresence("online", world.names.rust)
    test.assertEqual(0, #world.shown)

    reload(world, world.names.myAlt)
    world.greet:OnPresence("online", world.names.anvil)
    test.assertEqual(0, #world.shown)

    advance(world, 5 * MINUTE)
    world.greet:OnPresence("online", world.names.bishop)
    test.assertEqual("Rip", shownLabels(world))
end)

test.test("guild greet: lowering Slow mode shortens a running cooldown, and 0 ends it", function()
    local world = setup("Retail")
    world.slowMinutes = 10
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:Greet(world.shown[1].player)

    advance(world, 4 * MINUTE)
    world.greet:OnPresence("online", world.names.rust)
    test.assertEqual(0, #world.shown)
    world.slowMinutes = 5
    advance(world, MINUTE)
    world.greet:OnPresence("online", world.names.anvil)
    test.assertEqual("Anvil", shownLabels(world))

    world.greet:Greet(world.shown[1].player)
    world.slowMinutes = 0
    world.greet:OnPresence("online", world.names.bishop)
    test.assertEqual("Rip", shownLabels(world))
end)

test.test("guild greet: a prompt raised before Slow mode was turned back up closes and can't be greeted", function()
    local world = setup("Retail")
    world.slowMinutes = 5
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:Greet(world.shown[1].player)
    -- Turned off, an arrival is prompted; turned back on, the cooldown from
    -- the earlier press is running again.
    world.slowMinutes = 0
    advance(world, 2)
    world.greet:OnPresence("online", world.names.bishop)
    world.greet:OnPresence("join", world.names.newt)
    local bishop = world.shown[1].player
    world.slowMinutes = 5

    test.assertEqual(nil, world.greet:Greet(bishop))
    test.assertEqual(1, #world.sent)
    test.assertEqual(START, world.store:GreetSlowPressedAt(), "the cooldown isn't restarted")
    test.assertEqual("Newt", shownLabels(world), "the join prompt stays")

    -- Redrawing closes them too, without a press.
    world.slowMinutes = 0
    world.greet:OnPresence("online", world.names.rust)
    world.slowMinutes = 5
    world.greet:Refresh()
    test.assertEqual("Newt", shownLabels(world))
end)

test.test("guild greet: the Slow mode press time is saved account-wide, and an unusable one is left alone", function()
    local world = setup("Retail")

    test.assertTrue(world.store:SetGreetSlowPressedAt(START))
    test.assertEqual(START, world.database.greet.slowPressedAt)
    test.assertFalse(world.store:SetGreetSlowPressedAt("now"))
    world.database.greet.slowPressedAt = "soon"
    test.assertEqual(nil, world.store:GreetSlowPressedAt())
    test.assertFalse(world.store:SetGreetSlowPressedAt(START))
end)

test.test("guild greet: each prompt carries its player's group friend tier, looked up as it's drawn", function()
    local world = setup("Retail")
    world.tiers = {}
    world.options.friendTier = function(key)
        return world.tiers[key]
    end
    reload(world)
    local _, normalizer = world.options.context()
    world.tiers[normalizer:Key(world.names.bolt)] = "frequent"

    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.bishop)

    test.assertEqual("frequent", world.shown[1].friendTier)
    test.assertEqual(nil, world.shown[2].friendTier)

    -- A tier that changes shows at the next draw.
    world.tiers[normalizer:Key(world.names.bishop)] = "grouped"
    world.greet:Refresh()
    test.assertEqual("grouped", world.shown[2].friendTier)
end)

test.test("guild greet: without a group friend lookup, or when it fails, nobody has a tier", function()
    local world = setup("Retail")
    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual(nil, world.shown[1].friendTier)

    world.options.friendTier = function()
        error("no history")
    end
    reload(world)
    world.greet:OnPresence("online", world.names.bishop)
    test.assertEqual(1, #world.shown)
    test.assertEqual(nil, world.shown[1].friendTier)
end)

test.test("guild greet: highlighting group friends is on by default, saved, and an unusable value is left alone", function()
    local world = setup("Retail")

    test.assertTrue(world.store:GreetHighlightFriends())
    test.assertTrue(world.greet:HighlightsFriends())
    test.assertTrue(world.store:SetGreetHighlightFriends(false))
    test.assertFalse(world.database.greet.highlightFriends)
    test.assertFalse(world.addon.FellowshipStore.Create(world.database):GreetHighlightFriends())
    test.assertFalse(world.greet:HighlightsFriends())
    test.assertTrue(world.store:SetGreetHighlightFriends(true))
    test.assertTrue(world.store:GreetHighlightFriends())

    test.assertFalse(world.store:SetGreetHighlightFriends("off"))
    world.database.greet.highlightFriends = "no"
    test.assertTrue(world.store:GreetHighlightFriends())
    test.assertFalse(world.store:SetGreetHighlightFriends(false))
    test.assertEqual("no", world.database.greet.highlightFriends)
end)

test.test("guild greet: with highlighting off, prompts carry no group friend tier until it's back on", function()
    local world = setup("Retail")
    world.options.friendTier = function()
        return "top5"
    end
    reload(world)
    world.store:SetGreetHighlightFriends(false)

    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual(nil, world.shown[1].friendTier)

    world.store:SetGreetHighlightFriends(true)
    world.greet:Refresh()
    test.assertEqual("top5", world.shown[1].friendTier)
end)

-- Group friend caps -------------------------------------------------------------

-- A Retail Guild Greet whose group friend tiers are `world.tiers`, by name
-- (world.names' keys), with a greet cap of 1.
local function withFriends(tiers)
    local world = setup("Retail")
    local _, normalizer = world.options.context()
    world.tiers = {}
    local name, tier
    for name, tier in pairs(tiers) do
        world.tiers[normalizer:Key(world.names[name])] = tier
    end
    world.options.friendTier = function(key)
        return world.tiers[key]
    end
    reload(world)
    world.store:SetGreetCap(1)
    return world
end

test.test("guild greet: a Frequent, Top 5 or pinned Friend's prompt stays open up to twice the greet cap", function()
    local _, tier
    for _, tier in ipairs({ "frequent", "top5", "friend" }) do
        local world = withFriends({ bolt = tier })
        world.greet:OnPresence("online", world.names.bolt)

        test.assertTrue(greeted(world, "bishop", world.names.bolt))
        test.assertEqual(1, #world.shown, tier)
        test.assertTrue(greeted(world, "anvil", world.names.bolt))
        test.assertEqual(0, #world.shown, tier)
    end
end)

test.test("guild greet: a Grouped-only or never-grouped player's prompt closes at the normal cap", function()
    local world = withFriends({ bolt = "grouped" })
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.rust)

    test.assertTrue(greeted(world, "bishop", world.names.bolt))
    test.assertTrue(greeted(world, "bishop", world.names.rust))
    test.assertEqual(0, #world.shown)
end)

test.test("guild greet: a friend's join prompt stays open up to twice the welcome cap", function()
    local world = withFriends({ newt = "top5" })
    world.store:SetGreetNumber("welcomeCap", 1)
    world.greet:OnPresence("join", world.names.newt)
    test.assertEqual(1, #world.shown)

    test.assertTrue(greeted(world, "bishop", world.names.newt, "welcome Newt!"))
    test.assertEqual(1, #world.shown)
    test.assertTrue(greeted(world, "bolt", world.names.newt, "welcome Newt!"))
    test.assertEqual(0, #world.shown)
end)

test.test("guild greet: Greet on a friend's prompt still posts while they're under the doubled cap", function()
    local world = withFriends({ bolt = "frequent" })
    world.greet:OnPresence("online", world.names.bolt)
    greeted(world, "bishop", world.names.bolt)

    test.assertEqual(1, #world.shown)
    test.assertTrue(world.greet:Greet(world.shown[1].player) ~= nil)
    test.assertEqual(1, #world.sent)
end)

test.test("guild greet: with highlighting off, a friend's prompt uses the normal cap", function()
    local world = withFriends({ bolt = "top5", newt = "friend" })
    world.store:SetGreetHighlightFriends(false)
    world.store:SetGreetNumber("welcomeCap", 1)
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("join", world.names.newt)

    test.assertTrue(greeted(world, "bishop", world.names.bolt))
    test.assertTrue(greeted(world, "bishop", world.names.newt, "welcome Newt!"))
    test.assertEqual(0, #world.shown)
end)

-- Group friends held through Slow mode ------------------------------------------

-- The prompt showing for `name` (a world.names key), or nil.
local function shownFor(world, name)
    local index
    for index = 1, #world.shown do
        if world.shown[index].rawName == world.names[name] then
            return world.shown[index]
        end
    end
    return nil
end

test.test("guild greet: in Slow mode, a Frequent or Top 5 friend's prompt stays, locked, when another is greeted", function()
    local world = withFriends({ anvil = "frequent", bishop = "grouped" })
    world.slowMinutes = 5
    threeArrive(world)

    test.assertEqual("Hey Bolt!", world.greet:Greet(shownFor(world, "bolt").player))

    -- Bishop is only Grouped, so their prompt closes as before.
    test.assertEqual("Anvil", shownLabels(world))
    test.assertEqual(5 * MINUTE, world.shown[1].heldFor)
    test.assertEqual(nil, world.greet:Greet(world.shown[1].player))
    test.assertEqual(1, #world.sent)
    test.assertEqual("Anvil", shownLabels(world))
end)

test.test("guild greet: in Slow mode, a Frequent or Top 5 friend arriving during the cooldown is prompted, locked", function()
    local world = withFriends({ rust = "top5", bishop = "grouped" })
    world.slowMinutes = 5
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:Greet(world.shown[1].player)
    advance(world, MINUTE)

    world.greet:OnPresence("online", world.names.rust)
    world.greet:OnPresence("online", world.names.bishop)

    test.assertEqual("Rust", shownLabels(world))
    test.assertEqual(4 * MINUTE, world.shown[1].heldFor)
    test.assertEqual(nil, world.greet:Greet(world.shown[1].player))
end)

test.test("guild greet: once the cooldown ends, Greet on a held friend posts and starts a new cooldown", function()
    local world = withFriends({ anvil = "frequent", bishop = "top5" })
    world.slowMinutes = 5
    threeArrive(world)
    world.greet:Greet(shownFor(world, "bolt").player)
    test.assertEqual("Rip,Anvil", shownLabels(world))

    -- Held well past a prompt's usual lifetime, the countdown running down.
    advance(world, 3 * MINUTE)
    test.assertEqual("Rip,Anvil", shownLabels(world))
    test.assertEqual(2 * MINUTE, world.shown[1].heldFor)
    advance(world, 2 * MINUTE)
    world.greet:Refresh()
    test.assertEqual("Rip,Anvil", shownLabels(world))
    test.assertEqual(nil, world.shown[1].heldFor)

    test.assertTrue(world.greet:Greet(world.shown[1].player) ~= nil)
    test.assertEqual(2, #world.sent)
    test.assertEqual(START + 5 * MINUTE, world.store:GreetSlowPressedAt())
    -- The other held friend is held again by the new cooldown.
    test.assertEqual("Anvil", shownLabels(world))
    test.assertEqual(5 * MINUTE, world.shown[1].heldFor)
end)

test.test("guild greet: a held prompt closes on log off, leaving the guild, or the doubled cap", function()
    local world = withFriends({ anvil = "frequent", bishop = "top5", rust = "top5" })
    world.slowMinutes = 5
    threeArrive(world)
    world.greet:OnPresence("online", world.names.rust)
    world.greet:Greet(shownFor(world, "bolt").player)
    test.assertEqual("Rip,Anvil,Rust", shownLabels(world))

    world.greet:OnPresence("offline", world.names.anvil)
    test.assertEqual("Rip,Rust", shownLabels(world))
    world.greet:OnPresence("leave", world.names.rust)
    test.assertEqual("Rip", shownLabels(world))
    greeted(world, "anvil", world.names.bishop)
    test.assertEqual("Rip", shownLabels(world))
    greeted(world, "rust", world.names.bishop)
    test.assertEqual("", shownLabels(world))
end)

test.test("guild greet: with highlighting off or Slow mode at 0, friends aren't held", function()
    local world = withFriends({ anvil = "top5", rust = "top5" })
    world.store:SetGreetHighlightFriends(false)
    world.slowMinutes = 5
    threeArrive(world)
    world.greet:Greet(shownFor(world, "bolt").player)
    test.assertEqual("", shownLabels(world))
    world.greet:OnPresence("online", world.names.rust)
    test.assertEqual("", shownLabels(world))

    world = withFriends({ anvil = "top5" })
    world.slowMinutes = 0
    threeArrive(world)
    world.greet:Greet(shownFor(world, "bolt").player)
    test.assertEqual("Rip,Anvil", shownLabels(world))
    test.assertEqual(nil, world.shown[2].heldFor)
end)

-- Only greet players I've grouped with ------------------------------------------

test.test("guild greet: who to greet is everyone by default, saved as one value, and an unusable value is left alone", function()
    local world = setup("Retail")

    test.assertEqual("everyone", world.store:GreetFor())
    test.assertFalse(world.greet:OnlyGrouped())
    test.assertTrue(world.store:SetGreetFor("friends"))
    test.assertEqual("friends", world.database.greet.greetFor)
    test.assertEqual("friends", world.addon.FellowshipStore.Create(world.database):GreetFor())
    test.assertTrue(world.greet:OnlyGrouped())
    test.assertTrue(world.store:SetGreetFor("grouped"))
    test.assertEqual("grouped", world.store:GreetFor())
    test.assertTrue(world.store:SetGreetFor("everyone"))
    test.assertFalse(world.greet:OnlyGrouped())

    test.assertFalse(world.store:SetGreetFor("some"))
    world.database.greet.greetFor = "yes"
    test.assertEqual("everyone", world.store:GreetFor())
    test.assertFalse(world.store:SetGreetFor("grouped"))
    test.assertEqual("yes", world.database.greet.greetFor)
end)

test.test("guild greet: the old only-grouped check box migrates on read, and its accessors work over the choice", function()
    local world = setup("Retail")
    world.database.greet = { onlyGrouped = true }
    test.assertEqual("grouped", world.store:GreetFor())
    test.assertTrue(world.store:GreetOnlyGrouped())
    world.database.greet = { onlyGrouped = false }
    test.assertEqual("everyone", world.store:GreetFor())
    world.database.greet = { onlyGrouped = "yes" }
    test.assertEqual("everyone", world.store:GreetFor())
    -- A saved choice wins over the old check box.
    world.database.greet = { onlyGrouped = true, greetFor = "friends" }
    test.assertEqual("friends", world.store:GreetFor())
    test.assertFalse(world.store:GreetOnlyGrouped())

    world.database.greet = {}
    test.assertTrue(world.store:SetGreetOnlyGrouped(true))
    test.assertEqual("grouped", world.database.greet.greetFor)
    test.assertTrue(world.store:SetGreetOnlyGrouped(false))
    test.assertEqual("everyone", world.store:GreetFor())
    test.assertFalse(world.store:SetGreetOnlyGrouped("on"))
end)

test.test("guild greet: Grouped with passes any tier, Friends included", function()
    local world = withFriends({ bolt = "friend", anvil = "grouped" })
    world.store:SetGreetFor("grouped")

    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.anvil)
    world.greet:OnPresence("online", world.names.rust)

    test.assertEqual("Bolt,Anvil", shownLabels(world))
end)

test.test("guild greet: My Friends passes only Friends and Top 5, welcomes included, highlighting on or off", function()
    local world = withFriends({ bolt = "friend", anvil = "grouped", bishop = "top5", newt = "frequent" })
    world.store:SetGreetFor("friends")

    world.greet:OnPresence("online", world.names.anvil)
    world.greet:OnPresence("join", world.names.newt)
    world.greet:OnPresence("online", world.names.rust)
    test.assertEqual("", shownLabels(world))
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.bishop)
    -- Bishop's prompt shows their alias, Rip.
    test.assertEqual("Bolt,Rip", shownLabels(world))

    world = withFriends({ bolt = "friend", anvil = "grouped" })
    world.store:SetGreetHighlightFriends(false)
    world.store:SetGreetFor("friends")
    world.greet:OnPresence("online", world.names.anvil)
    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual("Bolt", shownLabels(world))
    test.assertEqual(nil, world.shown[1].friendTier)
end)

test.test("guild greet: choosing My Friends closes waiting prompts that no longer pass", function()
    local world = withFriends({ bolt = "friend", anvil = "grouped" })
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.anvil)
    world.greet:OnPresence("online", world.names.rust)
    test.assertEqual(3, #world.shown)

    world.store:SetGreetFor("grouped")
    world.greet:Refresh()
    test.assertEqual("Bolt,Anvil", shownLabels(world))
    world.store:SetGreetFor("friends")
    world.greet:Refresh()
    test.assertEqual("Bolt", shownLabels(world))
end)

test.test("guild greet: off, never-grouped players are prompted as before", function()
    local world = withFriends({ bolt = "grouped" })

    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.rust)
    world.greet:OnPresence("join", world.names.newt)

    test.assertEqual(3, #world.shown)
end)

test.test("guild greet: on, only grouped-with players are prompted, for logins, long absences and joins alike", function()
    local world = withFriends({ bolt = "grouped", anvil = "frequent", bishop = "top5" })
    world.store:SetGreetOnlyGrouped(true)

    world.greet:OnPresence("online", world.names.rust)
    world.greet:OnPresence("join", world.names.newt)
    test.assertEqual("", shownLabels(world))

    threeArrive(world)
    test.assertEqual("Bolt,Rip,Anvil", shownLabels(world))
end)

test.test("guild greet: on, a never-grouped player gets no welcome back, a grouped one does", function()
    local world = withFriends({ anvil = "grouped" })
    world.greet:OnPresence("online", world.names.anvil)
    world.greet:OnPresence("online", world.names.bolt)
    world.handlers.close(world.shown[1].player)
    world.handlers.close(world.shown[1].player)
    world.greet:OnPresence("offline", world.names.anvil)
    world.greet:OnPresence("offline", world.names.bolt)
    advance(world, 60 * MINUTE)
    world.store:SetGreetOnlyGrouped(true)

    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.anvil)

    test.assertEqual("Anvil", shownLabels(world))
    test.assertEqual("welcomeBack", world.shown[1].category)
end)

test.test("guild greet: turning it on closes waiting prompts for never-grouped players, shown or not yet", function()
    local world = withFriends({ anvil = "grouped" })
    world.options.showDelay = function() return 5 end
    reload(world)
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.anvil)
    world.greet:OnPresence("join", world.names.newt)
    advance(world, 5)
    test.assertEqual(3, #world.shown)

    world.store:SetGreetOnlyGrouped(true)
    world.greet:Refresh()
    test.assertEqual("Anvil", shownLabels(world))

    -- One raised before the change and still waiting to show never shows.
    world.store:SetGreetOnlyGrouped(false)
    world.greet:OnPresence("online", world.names.rust)
    world.store:SetGreetOnlyGrouped(true)
    advance(world, 5)
    world.greet:Refresh()
    test.assertEqual("Anvil", shownLabels(world))
end)

test.test("guild greet: a player grouped with for the first time is prompted from then on", function()
    local world = withFriends({})
    world.store:SetGreetOnlyGrouped(true)
    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual("", shownLabels(world))
    world.greet:OnPresence("offline", world.names.bolt)

    local _, normalizer = world.options.context()
    world.tiers[normalizer:Key(world.names.bolt)] = "grouped"
    advance(world, 60 * MINUTE)
    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual("Bolt", shownLabels(world))
end)

test.test("guild greet: it works with highlighting off, and nobody is prompted without a group friend lookup", function()
    local world = withFriends({ bolt = "top5" })
    world.store:SetGreetHighlightFriends(false)
    world.store:SetGreetOnlyGrouped(true)
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.rust)

    test.assertEqual("Bolt", shownLabels(world))
    -- Highlighting off still removes the mark and the perks.
    test.assertEqual(nil, world.shown[1].friendTier)

    world = setup("Retail")
    world.store:SetGreetOnlyGrouped(true)
    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual("", shownLabels(world))
end)

test.test("guild greet: it doesn't change caps, marks or Slow mode for the players prompted", function()
    local world = withFriends({ bolt = "grouped", anvil = "top5", bishop = "grouped" })
    world.store:SetGreetOnlyGrouped(true)
    world.slowMinutes = 5
    threeArrive(world)
    test.assertEqual("grouped", shownFor(world, "bolt").friendTier)
    test.assertEqual("top5", shownFor(world, "anvil").friendTier)

    -- The Top 5 friend keeps the doubled cap; a Grouped one closes at 1.
    test.assertTrue(greeted(world, "rust", world.names.bishop))
    test.assertTrue(greeted(world, "rust", world.names.anvil))
    test.assertEqual("Bolt,Anvil", shownLabels(world))

    -- Slow mode closes the Grouped prompt and holds the Top 5 one.
    world.greet:Greet(shownFor(world, "bolt").player)
    test.assertEqual("Anvil", shownLabels(world))
    test.assertEqual(5 * MINUTE, world.shown[1].heldFor)
end)

-- Review follow-ups ---------------------------------------------------------------

test.test("guild greet: turning highlighting off closes a friend's prompt that's had the normal cap", function()
    local world = withFriends({ bolt = "frequent", anvil = "frequent" })
    world.store:SetGreetCap(2)
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.anvil)
    greeted(world, "bishop", world.names.bolt)
    greeted(world, "rust", world.names.bolt)
    greeted(world, "bishop", world.names.anvil)
    test.assertEqual("Bolt,Anvil", shownLabels(world))

    world.store:SetGreetHighlightFriends(false)
    world.greet:Refresh()

    -- Bolt has had 2, the normal cap; Anvil only 1.
    test.assertEqual("Anvil", shownLabels(world))
end)

test.test("guild greet: shortening Slow mode shortens how long a held prompt stays", function()
    local world = withFriends({ anvil = "frequent" })
    world.slowMinutes = 5
    threeArrive(world)
    world.greet:Greet(shownFor(world, "bolt").player)
    test.assertEqual("Anvil", shownLabels(world))

    advance(world, 30)
    world.slowMinutes = 1
    world.greet:Refresh()
    test.assertEqual(30, world.shown[1].heldFor)

    -- The cooldown ends at 1 minute; the prompt stays its usual 90 seconds
    -- after, not 90 seconds after the old 5.
    advance(world, 30 + world.greet.queue.lifetime - 1)
    world.greet:Refresh()
    test.assertEqual("Anvil", shownLabels(world))
    advance(world, 1)
    world.greet:Refresh()
    test.assertEqual("", shownLabels(world))
end)

-- Test prompts (the Dev build's greettest) ---------------------------------------

test.test("guild greet: a test prompt shows at once with its friend mark, and Greet on it posts nothing", function()
    local world = withFriends({ bolt = "grouped" })
    local _, normalizer = world.options.context()

    test.assertEqual(1, world.greet:Preview({ { key = normalizer:Key(world.names.bolt), tier = "grouped" } }))

    test.assertEqual(1, #world.shown)
    test.assertEqual("grouped", world.shown[1].friendTier)
    test.assertEqual(nil, world.greet:Greet(world.shown[1].player))
    test.assertEqual(0, #world.sent)
    test.assertEqual(0, #world.shown)
    test.assertEqual(0, world.greet:LockedFor(world.time))
end)

test.test("guild greet: a held test prompt counts down for a Frequent or Top 5 friend only, then can be closed", function()
    local world = withFriends({ anvil = "frequent", bolt = "grouped" })
    local _, normalizer = world.options.context()

    world.greet:Preview({
        { key = normalizer:Key(world.names.anvil), tier = "frequent" },
        { key = normalizer:Key(world.names.bolt), tier = "grouped" },
    }, 30)

    test.assertEqual(30, shownFor(world, "anvil").heldFor)
    test.assertEqual(nil, shownFor(world, "bolt").heldFor)
    test.assertEqual(nil, world.greet:Greet(shownFor(world, "anvil").player))
    test.assertTrue(shownFor(world, "anvil") ~= nil)
    advance(world, 10)
    test.assertEqual(20, shownFor(world, "anvil").heldFor)
    advance(world, 20)
    test.assertEqual(nil, shownFor(world, "anvil").heldFor)
    world.greet:Greet(shownFor(world, "anvil").player)
    test.assertEqual(nil, shownFor(world, "anvil"))
    test.assertEqual(0, #world.sent)
end)

test.test("guild greet: Slow mode and the greet cap leave test prompts alone", function()
    local world = withFriends({ bolt = "grouped" })
    local _, normalizer = world.options.context()
    world.slowMinutes = 5
    world.greet:OnPresence("online", world.names.anvil)
    advance(world, 10)
    world.greet:Greet(shownFor(world, "anvil").player)

    world.greet:Preview({ { key = normalizer:Key(world.names.bolt), tier = "grouped" } })
    greeted(world, "bishop", world.names.bolt)

    test.assertTrue(shownFor(world, "bolt") ~= nil)
    test.assertEqual(nil, shownFor(world, "bolt").heldFor)
end)

test.test("guild greet: a test prompt is drawn in the tier it's given, not the player's own, while highlighting is on", function()
    local world = withFriends({})
    local _, normalizer = world.options.context()

    world.greet:Preview({
        { key = normalizer:Key(world.names.bolt), tier = "top5" },
        { key = normalizer:Key(world.names.rust), tier = nil },
    }, 30)

    test.assertEqual("top5", shownFor(world, "bolt").friendTier)
    test.assertEqual(30, shownFor(world, "bolt").heldFor)
    test.assertEqual(nil, shownFor(world, "rust").friendTier)
    world.store:SetGreetHighlightFriends(false)
    world.greet:Refresh()
    test.assertEqual(nil, shownFor(world, "bolt").friendTier)
end)

-- Friends greetings -------------------------------------------------------------

test.test("guild greet: which greetings a prompt uses, Friends or its own", function()
    local addon = load()
    local choose = addon.GuildGreet.GreetingsCategory

    -- A starred friend's login or welcome back, Friends on with greetings.
    test.assertEqual("friends", choose("login", true, true, 3))
    test.assertEqual("friends", choose("welcomeBack", true, true, 1))
    -- Friends off or empty, or not a friend: the occasion's own.
    test.assertEqual("login", choose("login", true, false, 3))
    test.assertEqual("login", choose("login", true, true, 0))
    test.assertEqual("welcomeBack", choose("welcomeBack", false, true, 3))
    -- A join is always a join.
    test.assertEqual("join", choose("join", true, true, 3))
end)

test.test("guild greet: a starred friend's login and welcome back use the Friends greetings, with the usual prompt", function()
    local world = withFriends({ bolt = "friend", bishop = "top5", anvil = "frequent" })
    local library = world.greet:Library()
    while #library:Greetings("friends") > 0 do
        library:Remove("friends", 1)
    end
    library:Add("friends", "Hey friend {name}!")
    local function greetLatest()
        world.handlers.greet(world.shown[#world.shown].player)
        advance(world, 5 * MINUTE)
        return world.sent[#world.sent]
    end

    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual("login", world.shown[1].category)
    test.assertEqual("Hey friend " .. firstWord(world.names.bolt) .. "!", greetLatest())

    -- Top 5 counts too; Frequent isn't starred, so it gets a Login greeting.
    world.greet:OnPresence("online", world.names.bishop)
    test.assertContains(greetLatest(), "Hey friend ")
    world.greet:OnPresence("online", world.names.anvil)
    test.assertFalse(string.find(greetLatest(), "Hey friend", 1, true) ~= nil)

    -- Coming back: still a Welcome back prompt, with the Friends words.
    world.greet:OnPresence("offline", world.names.bolt)
    advance(world, 2 * world.store:GreetNumber("welcomeBackMinutes") * MINUTE)
    world.greet:OnPresence("online", world.names.bolt)
    test.assertEqual("welcomeBack", world.shown[#world.shown].category)
    test.assertEqual("Hey friend " .. firstWord(world.names.bolt) .. "!", greetLatest())
end)

test.test("guild greet: with Friends off, friends get the Login greetings, and Login's switch still decides", function()
    local world = withFriends({ bolt = "friend", rust = "friend" })
    world.store:SetGreetCategoryEnabled("friends", false)
    world.greet:Library():Add("friends", "Hey friend {name}!")

    world.greet:OnPresence("online", world.names.bolt)
    world.handlers.greet(world.shown[1].player)
    test.assertFalse(string.find(world.sent[1], "Hey friend", 1, true) ~= nil)

    -- Friends on doesn't bring back a prompt Login's switch turned off.
    world.store:SetGreetCategoryEnabled("friends", true)
    world.store:SetGreetCategoryEnabled("login", false)
    world.greet:OnPresence("online", world.names.rust)
    test.assertEqual(0, #world.shown)
end)

test.test("closing the Greetings card dismisses every prompt showing, and keeps ones still waiting to show", function()
    local world = setup("Retail")
    world.greet:OnPresence("online", world.names.bolt)
    world.greet:OnPresence("online", world.names.bishop)
    world.showDelay = 10
    world.greet:OnPresence("online", world.names.anvil)
    test.assertEqual(2, #world.shown)

    world.handlers.dismissAll()

    test.assertEqual(0, #world.shown)
    test.assertEqual(0, #world.sent, "nobody is greeted")
    -- Anvil's prompt was still waiting, so it shows when it's due.
    advance(world, 10)
    test.assertEqual(1, #world.shown)
    test.assertEqual(string.match(world.names.anvil, "^[^%-]+"), world.shown[1].label)
end)

test.test("greet: probe greet says who came online lately and whether each got a prompt, and why not", function()
    local world = snoozeWorld()

    local lines = world.greet:ArrivalProbeLines(world.time)
    test.assertEqual("Greet on here: yes, snoozed: no, prompts showing: 0", lines[1])
    test.assertEqual("No guildmate has come online or joined since you logged in.", lines[2])

    world.greet:OnPresence("online", world.names.rust)
    world.inParty = true
    test.assertTrue(world.store:SetGreetSnoozeInParty(true))
    world.greet:OnPresence("online", world.names.anvil)

    lines = world.greet:ArrivalProbeLines(world.time)
    test.assertEqual("Greet on here: yes, snoozed: yes, prompts showing: 1", lines[1])
    test.assertContains(lines[2], world.names.anvil .. " (online, 0s ago): no prompt: greetings are snoozed")
    test.assertContains(lines[3], world.names.rust .. " (online, 0s ago): prompted")

    local index
    for index = 1, 6 do
        world.greet:OnPresence("online", world.names.anvil)
    end
    test.assertEqual(1 + 5, #world.greet:ArrivalProbeLines(world.time), "only the newest five are kept")
end)

test.test("greet: when Snooze runs out, the Snooze setting is told, so its button turns back", function()
    local world = snoozeWorld()
    local changed = 0
    world.options.onSnoozeChanged = function()
        changed = changed + 1
    end
    reload(world)

    test.assertTrue(world.greet:Snooze())
    test.assertEqual(1, changed, "told as it starts")
    advance(world, 30 * MINUTE - 1)
    test.assertEqual(1, changed)
    advance(world, 1)
    test.assertEqual(2, changed, "and again as it runs out")
    test.assertEqual(nil, world.greet:SnoozedUntil(world.time))
end)

test.test("greet: a Snooze kept through a reload still tells the Snooze setting when it runs out", function()
    local world = snoozeWorld()
    local changed = 0
    world.options.onSnoozeChanged = function()
        changed = changed + 1
    end
    reload(world)
    test.assertTrue(world.greet:Snooze())
    advance(world, 10 * MINUTE)

    -- A reload drops every timer; the saved snooze is read back.
    world.timers = {}
    reload(world)
    world.greet:Refresh()
    changed = 0
    advance(world, 20 * MINUTE - 1)
    test.assertEqual(0, changed)
    advance(world, 1)
    test.assertEqual(1, changed, "told as it runs out")
    world.greet:Refresh()
    advance(world, 30 * MINUTE)
    test.assertEqual(1, changed, "only once")
end)

test.test("greet: when no timer could be set for a Snooze's end, the next refresh tries again", function()
    local world = snoozeWorld()
    local changed = 0
    world.options.onSnoozeChanged = function()
        changed = changed + 1
    end
    local refuse = true
    local after = world.options.after
    world.options.after = function(seconds, callback)
        if refuse then
            return false
        end
        return after(seconds, callback)
    end
    reload(world)
    test.assertTrue(world.greet:Snooze())

    refuse = false
    world.greet:Refresh()
    changed = 0
    advance(world, 30 * MINUTE)
    test.assertEqual(1, changed, "told as it runs out")
end)
