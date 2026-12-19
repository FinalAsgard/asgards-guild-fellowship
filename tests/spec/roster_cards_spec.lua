local test = require("tests.test_helper")

-- The roster on cards: officers' edits become cards, the roster is built
-- from cards alone, and several add-ons hearing the same cards in any
-- order end with the same roster.
local GUILD = { name = "Knights of Camelot", realm = "Area 52" }
local NOW = 1790000000
local GM = "grandmaster-area52"
local OFFICER = "toolbox-area52"
local KITT = "kitt-area52"
local MICHAEL = "michael-area52"
local KARR = "karr-area52"
local DEVON = "devon-area52"
local BONNIE = "bonnie-area52"

local CHARACTERS = {
    { key = GM, level = 80, rank = 0 },
    { key = OFFICER, level = 80, rank = 1 },
    { key = KITT, level = 80, rank = 3 },
    { key = MICHAEL, level = 70, rank = 3 },
    { key = KARR, level = 60, rank = 3 },
    { key = DEVON, level = 75, rank = 3 },
    { key = BONNIE, level = 50, rank = 3 },
}

local function load()
    return test.newAddon(
        "Core/NameNormalizer.lua",
        "Core/NoteParser.lua",
        "Core/FellowshipStore.lua",
        "Core/ReconcileEngine.lua",
        "Core/PlayerService.lua",
        "Core/PlayerAudit.lua",
        "Core/CardStore.lua",
        "Core/CardRules.lua",
        "Core/CardDigest.lua",
        "Core/RosterProjection.lua",
        "Core/RequestEngine.lua",
        "Core/Requests.lua",
        "Core/AccountMates.lua",
        "Core/NoteRequests.lua",
        "Core/NoteInbox.lua",
        "Core/RosterCards.lua",
        "Core/CardSync.lua",
        "Core/FellowshipLinks.lua",
        "Core/MembershipCards.lua"
    )
end

local function copy(value)
    if type(value) ~= "table" then
        return value
    end
    local result = {}
    local key, item
    for key, item in pairs(value) do
        result[key] = copy(item)
    end
    return result
end

-- One add-on: its own saved partition (every character known, each its
-- own player), cards and clock. With `options.active` false it holds no
-- origin card, so its stored players stay as they are.
local function newAddOn(addon, name, options)
    options = options or {}
    local database = { schemaVersion = 1, guilds = {} }
    local partition = addon.FellowshipStore.Create(database):Partition(GUILD)
    local index
    for index = 1, #CHARACTERS do
        local character = CHARACTERS[index]
        partition:RecordCharacter(character.key, {
            name = character.key, level = character.level, rankIndex = character.rank,
        })
    end
    if options.active ~= false then
        -- As the official roster's publishing will leave it (see Migration).
        partition:GetCards().origin = { guild = { v = GM, t = 1, a = GM, g = 1 } }
    end
    local node = { name = name, partition = partition, clock = options.now or NOW, sent = {} }
    node.store = addon.CardStore.Create(partition:GetCards())
    node.roster = addon.RosterCards.Create(partition, node.store)
    node.rules = addon.CardRules.Create({
        isOfficer = function(key)
            local character = partition:GetCharacter(key)
            return character ~= nil and partition:IsInGuild(key) and character.rank <= 1
        end,
        now = function()
            return node.clock
        end,
        sameAccount = function(a, b)
            return addon.RequestEngine.SameAccount(node.store, a, b)
        end,
    })
    node.sync = addon.CardSync.Create({
        comm = {
            Broadcast = function(_, message, priority)
                table.insert(node.sent, { message = copy(message), priority = priority })
                return true
            end,
        },
        context = function()
            return node.store, node.rules
        end,
        -- As the add-on does it.
        onMerged = function(_, sender)
            if node.roster:Active() then
                node.roster:Rebuild(nil, node.clock, "sync", sender)
            end
        end,
    })
    node.service = addon.PlayerService.Create(partition, { now = function()
        return node.clock
    end })
    return node
end

-- `node`'s user (`author`) makes `operation` by hand, as RosterController's
-- Organize does: the edit, then its cards, sent, then the rebuild.
local function edit(node, author, operation, key, argument)
    local ok = node.service[operation](node.service, key, argument)
    if not ok then
        return false
    end
    local cards = node.roster:Edit(operation, key, argument, author, node.clock)
    node.sync:Send(cards)
    if node.roster:Active() then
        node.roster:Rebuild(author, node.clock, "local")
    end
    return true, cards
end

local function playerIdOf(node, key)
    return node.partition:GetCharacter(key).player
end

local function playerOf(node, key)
    return node.partition:GetPlayer(playerIdOf(node, key))
end

local function deliverAll(nodes)
    local index, other, sentIndex
    for index = 1, #nodes do
        local sent = nodes[index].sent
        nodes[index].sent = {}
        for sentIndex = 1, #sent do
            for other = 1, #nodes do
                if other ~= index then
                    nodes[other].sync:Receive(copy(sent[sentIndex].message), nodes[index].name)
                end
            end
        end
    end
end

-- Edits ------------------------------------------------------------------------

test.test("each officer roster edit is one card, sent live", function()
    local addon = load()
    local node = newAddOn(addon, "Toolbox")

    local ok, cards = edit(node, OFFICER, "SetMainPlayer", MICHAEL, playerIdOf(node, KITT))
    test.assertTrue(ok)
    test.assertEqual(1, #cards)
    test.assertEqual("belongs", cards[1].k)
    test.assertEqual(MICHAEL, cards[1].s)
    test.assertEqual(KITT, cards[1].v, "Kitt's player's identity is Kitt's own key")
    test.assertEqual(OFFICER, cards[1].a)
    test.assertEqual(1, #node.sent)
    test.assertEqual(2, node.sent[1].message.v)
    test.assertEqual("cards", node.sent[1].message.t)
    test.assertEqual("NORMAL", node.sent[1].priority)

    _, cards = edit(node, OFFICER, "MakeMain", MICHAEL)
    test.assertEqual(1, #cards)
    test.assertEqual("main", cards[1].k)
    test.assertEqual(KITT, cards[1].s)
    test.assertEqual(MICHAEL, cards[1].v)

    _, cards = edit(node, OFFICER, "SetAlias", KITT, "Knight Industries")
    test.assertEqual(1, #cards)
    test.assertEqual("alias", cards[1].k)
    test.assertEqual(KITT, cards[1].s)
    test.assertEqual("Knight Industries", cards[1].v)

    _, cards = edit(node, OFFICER, "SetDeclared", MICHAEL, true)
    test.assertEqual("declared", cards[1].k)
    test.assertEqual(MICHAEL, cards[1].v)
    test.assertTrue(node.partition:IsDeclared(MICHAEL))

    _, cards = edit(node, OFFICER, "Detach", KITT)
    test.assertEqual(1, #cards)
    test.assertEqual("belongs", cards[1].k)
    test.assertEqual(KITT .. "#" .. NOW, cards[1].v, "a split gets a new identity")
end)

test.test("an alias stays with its player when the main changes", function()
    local addon = load()
    local node = newAddOn(addon, "Toolbox")

    edit(node, OFFICER, "SetMainPlayer", MICHAEL, playerIdOf(node, KITT))
    edit(node, OFFICER, "SetAlias", KITT, "Knight Industries")
    node.clock = NOW + 10
    edit(node, OFFICER, "MakeMain", MICHAEL)

    test.assertEqual(MICHAEL, playerOf(node, KITT).main)
    test.assertEqual("Knight Industries", playerOf(node, MICHAEL).alias)
    test.assertEqual(playerIdOf(node, KITT), playerIdOf(node, MICHAEL))
end)

test.test("a character with no cards is its own player", function()
    local addon = load()
    local node = newAddOn(addon, "Toolbox")

    node.roster:Restore()

    local projection = node.roster:Project()
    test.assertEqual(KARR, projection.playerOf[KARR])
    test.assertEqual(KARR, projection.players[KARR].main)
    test.assertEqual(nil, projection.players[KARR].alias)
    test.assertEqual(KARR, playerOf(node, KARR).main)
    test.assertEqual(KARR, playerOf(node, KARR).identity)
end)

test.test("the stand-in main while a main is out of the guild is never written into a card", function()
    local addon = load()
    local node = newAddOn(addon, "Toolbox")
    edit(node, OFFICER, "SetMainPlayer", MICHAEL, playerIdOf(node, KITT))
    edit(node, OFFICER, "SetMainPlayer", KARR, playerIdOf(node, KITT))

    node.partition:MarkDeparted(KITT, NOW)
    node.roster:Restore()

    test.assertEqual(MICHAEL, playerOf(node, KARR).main, "the highest-level one in the guild stands in")
    test.assertEqual(nil, node.store:Get("main", KITT), "nobody wrote a main")
    -- An alias set while the stand-in shows goes on the player, not the main.
    local _, cards = edit(node, OFFICER, "SetAlias", MICHAEL, "Knight Industries")
    test.assertEqual(KITT, cards[1].s)
    test.assertEqual(nil, node.store:Get("main", KITT))
    -- Kitt's return puts Kitt back.
    node.partition:MarkRejoined(KITT)
    node.roster:Restore()
    test.assertEqual(KITT, playerOf(node, MICHAEL).main)
end)

test.test("two add-ons splitting off the same character in the same second settle on one identity", function()
    local addon = load()
    local first = newAddOn(addon, "Toolbox")
    local second = newAddOn(addon, "Grandmaster")
    local nodes = { first, second }
    edit(first, OFFICER, "SetMainPlayer", MICHAEL, playerIdOf(first, KITT))
    deliverAll(nodes)

    edit(first, OFFICER, "Detach", MICHAEL)
    edit(second, GM, "Detach", MICHAEL)
    deliverAll(nodes)

    test.assertEqual(first.store:Value("belongs", MICHAEL), second.store:Value("belongs", MICHAEL))
    test.assertEqual(MICHAEL .. "#" .. NOW, playerOf(second, MICHAEL).identity)
end)

test.test("the Log records each change with its author and who passed it on", function()
    local addon = load()
    local officer = newAddOn(addon, "Toolbox")
    local member = newAddOn(addon, "Wrench")

    edit(officer, OFFICER, "SetMainPlayer", MICHAEL, playerIdOf(officer, KITT))
    edit(officer, OFFICER, "SetAlias", KITT, "Knight Industries")
    deliverAll({ officer, member })

    local changes = member.partition:GetChanges(playerIdOf(member, KITT))
    test.assertEqual(2, #changes)
    test.assertEqual("joined", changes[1].kind)
    test.assertEqual(MICHAEL, changes[1].character)
    test.assertEqual(OFFICER, changes[1].by)
    test.assertEqual("sync", changes[1].via)
    test.assertEqual("Toolbox", changes[1].relay)
    test.assertEqual("alias", changes[2].kind)
    test.assertEqual("Knight Industries", changes[2].to)
    local text = addon.PlayerAudit.ChangeText(changes[2], function(key)
        return key
    end)
    test.assertContains(text, "by " .. OFFICER)
    test.assertContains(text, "passed on by Toolbox")
end)

test.test("a member's add-on refuses roster cards a member wrote", function()
    local addon = load()
    local member = newAddOn(addon, "Wrench")
    local forged = addon.CardStore.Create({}):Write("belongs", KARR, KITT, "wrench-area52", NOW)

    member.sync:Receive({ v = 2, t = "cards", c = { forged } }, "Wrench")

    test.assertEqual(nil, member.store:Get("belongs", KARR))
    test.assertEqual(KARR, playerOf(member, KARR).main)
end)

test.test("before the official roster is published, cards are kept and the stored players left alone", function()
    local addon = load()
    local officer = newAddOn(addon, "Toolbox")
    local member = newAddOn(addon, "Wrench", { active = false })
    -- The member's own v1 link, from before v2.
    member.partition:JoinPlayerOf(KARR, BONNIE, "manual")

    edit(officer, OFFICER, "SetMainPlayer", MICHAEL, playerIdOf(officer, KITT))
    deliverAll({ officer, member })

    test.assertEqual(KITT, member.store:Value("belongs", MICHAEL))
    test.assertFalse(member.roster:Active())
    test.assertEqual(MICHAEL, playerOf(member, MICHAEL).main)
    test.assertEqual(BONNIE, playerOf(member, KARR).main)
end)

-- Protocol isolation -------------------------------------------------------------

test.test("messages of another protocol version, or another type, are ignored", function()
    local addon = load()
    local node = newAddOn(addon, "Wrench")
    local card = addon.CardStore.Create({}):Write("belongs", MICHAEL, KITT, OFFICER, NOW)

    -- A v1 facts message, and v1's types under v2.
    node.sync:Receive({ v = 1, t = "cards", c = { card } }, "Toolbox")
    node.sync:Receive({ v = 1, t = "facts", facts = {} }, "Toolbox")
    node.sync:Receive({ v = 2, t = "facts", c = { card } }, "Toolbox")
    test.assertEqual(nil, node.store:Get("belongs", MICHAEL))

end)

test.test("live cards wait while the player is busy", function()
    local addon = load()
    local busy = true
    local timers = {}
    local sent = 0
    local sync = addon.CardSync.Create({
        comm = { Broadcast = function()
            sent = sent + 1
        end },
        context = function() end,
        busy = function()
            return busy
        end,
        after = function(_, callback)
            table.insert(timers, callback)
            return true
        end,
    })
    local card = addon.CardStore.Create({}):Write("alias", KITT, "Knight", OFFICER, NOW)

    sync:Send({ card })
    sync:Send({ card })
    test.assertEqual(0, sent)
    table.remove(timers, 1)()
    test.assertEqual(0, sent, "still busy")
    busy = false
    table.remove(timers, 1)()
    test.assertEqual(2, sent)
end)

-- Convergence simulation -----------------------------------------------------------

-- The roster `node` shows, as one comparable string: each player's
-- identity, characters, main, alias and declared main.
local function rosterOf(node)
    local lines = {}
    node.partition:EachPlayer(function(id, player)
        local keys = node.partition:CharactersOf(id)
        table.insert(lines, table.concat({
            tostring(player.identity), table.concat(keys, ","), player.main, tostring(player.alias),
            tostring(node.partition:IsDeclared(player.main)),
        }, "|"))
    end)
    table.sort(lines)
    return table.concat(lines, "\n")
end

local function cardsOf(node, kinds)
    local cards = node.store:List(kinds)
    local parts = {}
    local index
    for index = 1, #cards do
        table.insert(parts, table.concat({ cards[index].k, cards[index].s, cards[index].v, cards[index].t,
            cards[index].a, cards[index].g }, "|"))
    end
    return table.concat(parts, "\n")
end

local OPERATIONS = { "SetMainPlayer", "SetMainPlayer", "MakeMain", "Detach", "SetAlias", "SetDeclared" }
local ALIASES = { "Knight Industries", "The Foundation", "", "Goliath" }

local function randomEdit(node, author)
    local key = CHARACTERS[math.random(#CHARACTERS)].key
    local operation = OPERATIONS[math.random(#OPERATIONS)]
    local argument
    if operation == "SetMainPlayer" then
        argument = playerIdOf(node, CHARACTERS[math.random(#CHARACTERS)].key)
    elseif operation == "SetAlias" then
        argument = ALIASES[math.random(#ALIASES)]
    elseif operation == "SetDeclared" then
        key = playerOf(node, key).main
        argument = math.random(2) == 1
    end
    edit(node, author, operation, key, argument)
end

test.test("convergence: random live delivery across several add-ons always ends with identical rosters", function()
    local addon = load()
    local kinds = addon.CardRules.ROSTER_KINDS
    local seed
    for seed = 1, 40 do
        math.randomseed(seed)
        local nodes = {
            newAddOn(addon, "Grandmaster"),
            newAddOn(addon, "Toolbox"),
            newAddOn(addon, "Kitt"),
            newAddOn(addon, "Bonnie"),
        }
        local authors = { GM, OFFICER }
        -- Messages in flight, each to one add-on.
        local flight = {}
        local function post(from)
            local sent = nodes[from].sent
            nodes[from].sent = {}
            local index, to
            for index = 1, #sent do
                for to = 1, #nodes do
                    if to ~= from then
                        table.insert(flight, { to = to, from = nodes[from].name, message = sent[index].message })
                    end
                end
            end
        end
        local function deliverOne()
            local item = table.remove(flight, math.random(#flight))
            nodes[item.to].sync:Receive(copy(item.message), item.from)
            -- Some arrive twice.
            if math.random(5) == 1 then
                table.insert(flight, item)
            end
        end
        local step
        for step = 1, 30 do
            local clock = NOW + math.floor(step / 3)
            local index
            for index = 1, #nodes do
                nodes[index].clock = clock
            end
            -- Both officers often edit before hearing each other: concurrent
            -- edits, sometimes to the same player.
            local officer = math.random(2)
            randomEdit(nodes[officer], authors[officer])
            post(officer)
            if math.random(3) == 1 then
                randomEdit(nodes[3 - officer], authors[3 - officer])
                post(3 - officer)
            end
            -- A main leaves the guild, seen by everyone's own roster scan.
            if step == 15 then
                for index = 1, #nodes do
                    nodes[index].partition:MarkDeparted(KITT, clock)
                    nodes[index].roster:Restore()
                end
            end
            local deliveries = math.random(0, #flight)
            for index = 1, deliveries do
                deliverOne()
            end
        end
        while flight[1] ~= nil do
            deliverOne()
        end

        local expected = rosterOf(nodes[1])
        local expectedCards = cardsOf(nodes[1], kinds)
        local index
        for index = 2, #nodes do
            test.assertEqual(expectedCards, cardsOf(nodes[index], kinds), "seed " .. seed .. ": " .. nodes[index].name ..
                " holds the same cards")
            test.assertEqual(expected, rosterOf(nodes[index]), "seed " .. seed .. ": " .. nodes[index].name ..
                " shows the same roster")
        end
    end
end)

-- Profile cards -----------------------------------------------------------------------

test.test("a profile edit is a card in the character's own name, or an officer's on a guildmate's main", function()
    local addon = load()
    local node = newAddOn(addon, "Toolbox")
    edit(node, OFFICER, "SetMainPlayer", MICHAEL, playerIdOf(node, KITT))
    local function isOfficer(key)
        return key == OFFICER
    end

    local own = node.roster:ProfileEdit("bio", nil, "Hello", MICHAEL, NOW, isOfficer)
    test.assertEqual(MICHAEL, own.s)
    test.assertEqual(MICHAEL, own.a)
    -- Through another character of the same player: still the user's own.
    own = node.roster:ProfileEdit("discordAlias", KITT, "kitt", MICHAEL, NOW, isOfficer)
    test.assertEqual(MICHAEL, own.s)

    local officers = node.roster:ProfileEdit("discordAlias", MICHAEL, "knight", OFFICER, NOW, isOfficer)
    test.assertEqual(KITT, officers.s, "on the player's main")
    test.assertEqual(OFFICER, officers.a)
    test.assertEqual(nil, node.roster:ProfileEdit("roles", MICHAEL, "dps", OFFICER, NOW, isOfficer),
        "an officer can't set someone's roles")
    test.assertEqual(nil, node.roster:ProfileEdit("bio", MICHAEL, "x", BONNIE, NOW, isOfficer),
        "a member can't edit someone else's")
    -- The Discord ID is an officer's, even on their own player.
    test.assertEqual(nil, node.roster:ProfileEdit("discord", nil, "michael", MICHAEL, NOW, isOfficer))
    test.assertEqual(KITT, node.roster:ProfileEdit("discord", MICHAEL, "FinalAsgard", OFFICER, NOW, isOfficer).s)
    test.assertEqual(OFFICER, node.roster:ProfileEdit("discord", nil, "Toolbox", OFFICER, NOW, isOfficer).s)
end)

test.test("the player shows the newest profile value across its characters, and the Log who set it", function()
    local addon = load()
    local member = newAddOn(addon, "Wrench")
    local officer = newAddOn(addon, "Toolbox")
    local kittsOwn = newAddOn(addon, "Kitt")
    local nodes = { member, officer, kittsOwn }
    edit(officer, OFFICER, "SetMainPlayer", MICHAEL, playerIdOf(officer, KITT))
    deliverAll(nodes)
    local function isOfficer(key)
        return key == OFFICER
    end

    kittsOwn.sync:Send({ kittsOwn.roster:ProfileEdit("discordAlias", nil, "kitt.old", KITT, NOW, isOfficer) })
    kittsOwn.sync:Send({ kittsOwn.roster:ProfileEdit("discordAlias", nil, "michael.new", MICHAEL, NOW + 5, isOfficer) })
    kittsOwn.sync:Send({ kittsOwn.roster:ProfileEdit("roles", nil, "tank,healer", KITT, NOW, isOfficer) })
    deliverAll(nodes)

    local playerId = playerIdOf(member, KITT)
    test.assertEqual("michael.new", member.partition:PlayerProfileText(playerId, "discordAlias"))
    test.assertEqual("tank,healer", table.concat(member.partition:GetRoles(KITT), ","))
    local changes = member.partition:GetChanges(playerId)
    local last = changes[#changes]
    test.assertEqual("discordAlias", last.kind)
    test.assertEqual("michael.new", last.to)
    test.assertEqual(MICHAEL, last.by)
    test.assertEqual("Kitt", last.relay)

    -- An officer's later edit wins for the player.
    member.clock = NOW + 10
    officer.clock = NOW + 10
    officer.sync:Send({ officer.roster:ProfileEdit("discordAlias", MICHAEL, "knight", OFFICER, NOW + 10, isOfficer) })
    deliverAll(nodes)
    test.assertEqual("knight", member.partition:PlayerProfileText(playerId, "discordAlias"))

    -- A member's forged card about someone else is refused.
    local forged = addon.CardStore.Create({}):Write("bio", KITT, "forged", BONNIE, NOW + 11)
    member.sync:Receive({ v = 2, t = "cards", c = { forged } }, "Bonnie")
    test.assertEqual(nil, member.partition:PlayerProfileText(playerId, "bio"))
end)

test.test("an alt's roles set from another character on its account reach guildmates; the newest card wins", function()
    local addon = load()
    local member = newAddOn(addon, "Wrench")
    local kitts = newAddOn(addon, "Kitt")
    local nodes = { member, kitts }
    local function isOfficer(key)
        return key == OFFICER
    end
    -- Kitt's WoW account has logged in on Kitt and Michael, and each says so.
    kitts.partition:RecordOwnCharacter(KITT, NOW - 100)
    kitts.partition:RecordOwnCharacter(MICHAEL, NOW - 50)
    -- Until both characters' account-mates cards list each other,
    -- guildmates would refuse it, so it isn't written.
    test.assertEqual(nil, kitts.roster:ProfileEdit("roles", MICHAEL, "tank", KITT, NOW - 45, isOfficer))
    kitts.sync:Send({ addon.AccountMates.Publish(kitts.partition, kitts.store, MICHAEL, NOW - 50) })
    test.assertEqual(nil, kitts.roster:ProfileEdit("roles", MICHAEL, "tank", KITT, NOW - 45, isOfficer),
        "only Michael's card says so")
    kitts.sync:Send({ addon.AccountMates.Publish(kitts.partition, kitts.store, KITT, NOW - 40) })
    deliverAll(nodes)

    -- On Kitt, Michael's roles: in Michael's name, signed by Kitt.
    local card = kitts.roster:ProfileEdit("roles", MICHAEL, "tank,healer", KITT, NOW, isOfficer)
    test.assertEqual(MICHAEL, card.s)
    test.assertEqual(KITT, card.a)
    kitts.sync:Send({ card })
    deliverAll(nodes)
    test.assertEqual("tank,healer", table.concat(member.partition:GetRoles(MICHAEL), ","))
    local at, by = member.partition:GetRolesStamp(MICHAEL)
    test.assertEqual(NOW, at)
    test.assertEqual(KITT, by)

    -- Michael's own later card wins, and a mate's older one doesn't undo it.
    member.clock, kitts.clock = NOW + 10, NOW + 10
    kitts.sync:Send({ kitts.roster:ProfileEdit("roles", nil, "dps", MICHAEL, NOW + 10, isOfficer) })
    deliverAll(nodes)
    test.assertEqual("dps", table.concat(member.partition:GetRoles(MICHAEL), ","))
    local stale = addon.CardStore.Create({}):Write("roles", MICHAEL, "tank", KITT, NOW + 5)
    member.sync:Receive({ v = 2, t = "cards", c = { stale } }, "Kitt")
    test.assertEqual("dps", table.concat(member.partition:GetRoles(MICHAEL), ","))

    -- Nobody off the account sets them: Bonnie's add-on won't write it, and
    -- a card she forged is refused.
    test.assertEqual(nil, member.roster:ProfileEdit("roles", MICHAEL, "tank", BONNIE, NOW + 11, isOfficer))
    local forged = addon.CardStore.Create({}):Write("roles", MICHAEL, "tank", BONNIE, NOW + 11)
    member.sync:Receive({ v = 2, t = "cards", c = { forged } }, "Bonnie")
    test.assertEqual("dps", table.concat(member.partition:GetRoles(MICHAEL), ","))
end)

-- Guild notes as requests -------------------------------------------------------------

local function inboxOf(addon, node)
    return addon.NoteInbox.Create(node.roster, {
        keyOf = function(name)
            local key = string.lower(name)
            if not string.find(key, "-", 1, true) then
                key = key .. "-area52"
            end
            return node.partition:GetCharacter(key) ~= nil and key or nil
        end,
    })
end

local function itemOf(read, key, kind)
    local index
    for index = 1, #((read[key] or {}).items or {}) do
        if read[key].items[index].kind == kind then
            return read[key].items[index]
        end
    end
    return nil
end

test.test("a note's requests go through the same checks and apply once", function()
    local addon = load()
    local node = newAddOn(addon, "Toolbox")
    local inbox = inboxOf(addon, node)
    node.store:Write("alias", BONNIE, "Goliath", OFFICER, NOW)
    local notes = {
        [KITT] = "Alias: Knight Industries Discord: Zel windran",
        [KARR] = "Alias: goliath",
        [DEVON] = "Discord: " .. string.rep("z", 33),
    }

    local written = inbox:Handle(notes, OFFICER, NOW)
    node.roster:Rebuild(OFFICER, NOW, "local")
    test.assertTrue(#written > 0)
    test.assertEqual("Knight Industries", node.store:Value("alias", KITT))
    test.assertEqual("Zel windran", node.store:Value("discordAlias", KITT), "Discord: sets the alias")
    test.assertEqual(nil, node.store:Get("discord", KITT), "never the Discord ID")
    test.assertEqual(OFFICER, node.store:Get("alias", KITT).a)
    test.assertEqual(nil, node.store:Get("alias", KARR), "a taken alias, ignoring case")
    test.assertEqual(nil, node.store:Get("discordAlias", DEVON))

    local read = inbox:Read(notes)
    test.assertEqual("applied", itemOf(read, KITT, "alias").status)
    test.assertEqual("rejected", itemOf(read, KARR, "alias").status)
    test.assertEqual(addon.RequestEngine.REASON_ALIAS_TAKEN, itemOf(read, KARR, "alias").reason)
    test.assertEqual(addon.RequestEngine.REASON_DISCORD_LONG, itemOf(read, DEVON, "discord").reason)
    test.assertEqual(0, #inbox:Handle(notes, GM, NOW + 5), "never twice, by any officer")

    -- A later edit stands; the stale note doesn't come back.
    node.store:Write("alias", KITT, "Kitt", GM, NOW + 10)
    test.assertEqual(0, #inbox:Handle(notes, OFFICER, NOW + 20))
    test.assertEqual("Kitt", node.store:Value("alias", KITT))
    -- A new note (other text) is a new request.
    notes[KITT] = "Alias: KITT"
    inbox:Handle(notes, OFFICER, NOW + 30)
    test.assertEqual("KITT", node.store:Value("alias", KITT))
end)

test.test("Alt: applies only with Confirm: on the exact named main in the same read", function()
    local addon = load()
    local node = newAddOn(addon, "Toolbox")
    local inbox = inboxOf(addon, node)
    local notes = { [MICHAEL] = "crafter Alt: Kitt", [KARR] = "Alt: Knight" }

    inbox:Handle(notes, OFFICER, NOW)
    local read = inbox:Read(notes)
    test.assertEqual(addon.NoteInbox.WAITING, itemOf(read, MICHAEL, "alt").status)
    test.assertEqual(nil, node.store:Get("belongs", MICHAEL))
    test.assertEqual(addon.RequestEngine.REASON_NO_CHARACTER, itemOf(read, KARR, "alt").reason,
        "no character or alias has that name")
    local described = addon.NoteInbox.Describe(read[MICHAEL], function(key)
        return key
    end)
    test.assertContains(described.lines[1], "waiting for Confirm: on " .. KITT)
    test.assertFalse(described.clear, "a waiting Alt: has no marker")

    -- Confirm: on another character doesn't count.
    notes[KITT] = "Confirm: Devon"
    inbox:Handle(notes, OFFICER, NOW + 1)
    test.assertEqual(nil, node.store:Get("belongs", MICHAEL))

    notes[KITT] = "Confirm: Michael"
    inbox:Handle(notes, OFFICER, NOW + 2)
    node.roster:Rebuild(OFFICER, NOW + 2, "local")
    test.assertEqual(KITT, node.store:Value("belongs", MICHAEL))
    test.assertEqual(KITT, playerOf(node, MICHAEL).main, "the main is unchanged")
    read = inbox:Read(notes)
    test.assertEqual("applied", itemOf(read, MICHAEL, "alt").status)
    test.assertEqual(addon.NoteInbox.CONFIRMED, itemOf(read, KITT, "confirm").status)
    described = addon.NoteInbox.Describe(read[KITT], function(key)
        return key
    end)
    test.assertTrue(described.clear)
    test.assertEqual("(empty)", addon.NoteInbox.Shown(described))
    described = addon.NoteInbox.Describe(read[MICHAEL], function(key)
        return key
    end)
    test.assertEqual("crafter", described.shouldRead, "the rest of the note stays")
end)

test.test("linked guilds: a main in another guild confirms an alt here; its own requests are left to its guild",
    function()
        local addon = load()
        local node = newAddOn(addon, "Toolbox")
        local inbox = inboxOf(addon, node)
        local notes = { [MICHAEL] = "Alt: Kitt" }
        -- Kitt's note, as the other guild's membership card carries it.
        local others = { [KITT] = "Confirm: Michael Alias: Hoff" }

        inbox:Handle(notes, OFFICER, NOW, others)
        node.roster:Rebuild(OFFICER, NOW, "local")
        test.assertEqual(KITT, node.store:Value("belongs", MICHAEL))
        test.assertEqual(nil, node.store:Get("alias", KITT), "the other guild's officers apply its notes")
        test.assertEqual(nil, inbox:Read(notes, others)[KITT])
    end)

test.test("Alt: and Confirm: may name a player by alias, meaning that player's main", function()
    local addon = load()
    local node = newAddOn(addon, "Toolbox")
    local inbox = inboxOf(addon, node)
    node.store:Write("alias", KITT, "Knight", OFFICER, NOW)
    node.store:Write("alias", KARR, "Goliath", OFFICER, NOW)
    node.store:Write("alias", BONNIE, "goliath", OFFICER, NOW)
    node.roster:Rebuild(OFFICER, NOW, "local")
    local notes = { [MICHAEL] = "Alt: knight", [KITT] = "Confirm: Michael", [DEVON] = "Alt: Goliath" }

    inbox:Handle(notes, OFFICER, NOW + 1)
    node.roster:Rebuild(OFFICER, NOW + 1, "local")
    test.assertEqual(KITT, node.store:Value("belongs", MICHAEL))
    local read = inbox:Read(notes)
    test.assertEqual("applied", itemOf(read, MICHAEL, "alt").status)
    test.assertEqual(addon.NoteInbox.CONFIRMED, itemOf(read, KITT, "confirm").status)
    test.assertEqual(addon.RequestEngine.REASON_NO_CHARACTER, itemOf(read, DEVON, "alt").reason,
        "an alias two players hold names no one")
end)

test.test("notes as they read when the official roster was published never apply; a changed one does, once", function()
    local addon = load()
    local node = newAddOn(addon, "Toolbox")
    local inbox = inboxOf(addon, node)
    local notes = { [KITT] = ">Michael @Hoff", [MICHAEL] = "^" }

    local skipped = inbox:Launch(notes, OFFICER, NOW)
    test.assertEqual(3, #skipped)
    test.assertEqual(0, #inbox:Handle(notes, OFFICER, NOW + 1))
    test.assertEqual(nil, node.store:Get("alias", KITT))
    local read = inbox:Read(notes)
    test.assertEqual("skipped", itemOf(read, KITT, "alias").status)
    test.assertEqual(nil, addon.NoteInbox.Describe(read[KITT], function(key)
        return key
    end), "nothing to show for a launch note")

    notes[KITT] = ">Michael @Hoffy"
    test.assertTrue(#inbox:Handle(notes, OFFICER, NOW + 2) > 0)
    test.assertEqual("Hoffy", node.store:Value("alias", KITT))
    test.assertEqual(0, #inbox:Handle(notes, OFFICER, NOW + 3))
end)

test.test("the Note requests page lists notes to clear with reasons, and waiting Alt:s", function()
    local addon = load()
    local node = newAddOn(addon, "Toolbox")
    local inbox = inboxOf(addon, node)
    node.store:Write("alias", BONNIE, "Goliath", OFFICER, NOW)
    local notes = { [KITT] = "Alias: Knight Discord: Zelwindran", [KARR] = "Alias: Goliath", [MICHAEL] = "Alt: Kitt",
        [DEVON] = "DiscordId: 1234" }
    inbox:Handle(notes, OFFICER, NOW)

    local rows = addon.NoteInbox.PageRows(inbox:Read(notes), function(key)
        return key
    end)
    local texts = {}
    local index
    for index = 1, #rows do
        table.insert(texts, rows[index].kind .. ": " .. rows[index].text)
    end
    local text = table.concat(texts, "\n")
    test.assertContains(text, "name: " .. KARR .. "\nline: alias: Goliath - rejected: another player already goes by")
    test.assertContains(text, "should: Note should now read: (empty)")
    test.assertContains(text, "line: Discord ID: 1234 - rejected: Only officers can set a Discord ID. Ask one in "
        .. "Discord.")
    test.assertContains(text, "line: Discord alias: Zelwindran - saved to the guild")
    test.assertContains(text, "line: alias: Knight - saved to the guild")
    test.assertContains(text, "line: alt: Kitt - waiting for Confirm: on " .. KITT)
    test.assertEqual("empty", addon.NoteInbox.PageRows({}, tostring)[1].kind)
end)

test.test("linked guilds: a new character from another guild, its belongs card held, lands on its main's player",
    function()
        local addon = load()
        local node = newAddOn(addon, "A")
        local ANVIL = "anvil-area52"
        local IRON = "Iron Vanguard"
        node.partition:SetLinkedGuilds({ [GUILD.name] = true, [IRON] = true })
        -- An officer linked Anvil to Kitt's player before its guild's
        -- membership was heard here.
        node.store:Merge({ k = "belongs", s = ANVIL, v = KITT, t = NOW, a = OFFICER, g = NOW })
        node.roster:Rebuild(nil, NOW, "sync", "Toolbox")
        test.assertEqual(nil, node.partition:GetCharacter(ANVIL))

        node.store:Merge(addon.MembershipCards.MemberCard(ANVIL, { guild = IRON, rank = 1, rankName = "Member",
            level = 60, online = true, note = "", name = "Anvil" }, "forge-area52", NOW))
        local here = {}
        local index
        for index = 1, #CHARACTERS do
            here[CHARACTERS[index].key] = true
        end
        local others = addon.MembershipCards.Others(node.store, { [GUILD.name] = true, [IRON] = true }, GUILD.name)
        local changed = addon.MembershipCards.Apply(node.partition, others, here)

        test.assertEqual(1, changed, "a new character is a change")
        test.assertTrue(playerIdOf(node, ANVIL) ~= playerIdOf(node, KITT), "not placed until the rebuild")
        -- The rebuild a change calls for.
        node.roster:Rebuild(nil, NOW, "sync", "Forge")
        test.assertEqual(playerIdOf(node, KITT), playerIdOf(node, ANVIL))

        -- Only coming online again is no change.
        others[ANVIL].online = false
        test.assertEqual(0, addon.MembershipCards.Apply(node.partition, others, here))
    end)
