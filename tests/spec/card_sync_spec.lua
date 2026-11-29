local test = require("tests.test_helper")

-- Guild sync v2 catching up: per-tier digests, one reply per
-- announcement (an officer's first), only the sub-piles that differ, tiers
-- in order, chunks kept when a transfer is cut short, and nothing while
-- the player is busy. Every add-on shares one fake clock and timers, and
-- one fake guild channel that can lose, repeat and reorder messages.
local GUILD = { name = "Knights of Camelot", realm = "Area 52" }
local NOW = 1790000000
local GM = "grandmaster-area52"
local OFFICER = "toolbox-area52"
local HAMMER = "hammer-area52"
local WRENCH = "wrench-area52"
local BONNIE = "bonnie-area52"
local RANKS = { [GM] = 0, [OFFICER] = 1, [HAMMER] = 3, [WRENCH] = 3, [BONNIE] = 3 }

local function load()
    return test.newAddon(
        "Core/NameNormalizer.lua",
        "Core/NoteParser.lua",
        "Core/FellowshipStore.lua",
        "Core/ReconcileEngine.lua",
        "Core/PlayerService.lua",
        "Core/CardStore.lua",
        "Core/CardRules.lua",
        "Core/CardDigest.lua",
        "Core/RosterProjection.lua",
        "Core/RosterCards.lua",
        "Core/CardSync.lua"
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

-- The guild: a clock, timers, the channel and its add-ons.
-- options.drop: the chance (0 to 1) a delivery is lost; options.repeats:
-- the chance one is delivered twice.
local function newNet(options)
    options = options or {}
    return { time = NOW, timers = {}, flight = {}, nodes = {}, drop = options.drop or 0,
        repeats = options.repeats or 0 }
end

-- An add-on in `net` for character `key`, with the guild's characters
-- known and an official roster.
local function join(net, addon, key)
    local partition = addon.FellowshipStore.Create({ schemaVersion = 1, guilds = {} }):Partition(GUILD)
    local character
    for character in pairs(RANKS) do
        partition:RecordCharacter(character, { name = character, level = 80, rankIndex = RANKS[character] })
    end
    partition:GetCards().origin = { guild = { v = GM, t = 1, a = GM, g = 1 } }
    local node = { key = key, online = true, busy = false, sent = {}, partition = partition }
    node.store = addon.CardStore.Create(partition:GetCards())
    node.roster = addon.RosterCards.Create(partition, node.store)
    node.rules = addon.CardRules.Create({
        isOfficer = function(other)
            return RANKS[other] ~= nil and RANKS[other] <= 1
        end,
        now = function()
            return net.time
        end,
    })
    node.sync = addon.CardSync.Create({
        comm = {
            Broadcast = function(_, message, priority)
                if not node.online then
                    return false
                end
                local sent = copy(message)
                table.insert(node.sent, { message = sent, priority = priority, at = net.time })
                local other
                for other = 1, #net.nodes do
                    if net.nodes[other] ~= node then
                        table.insert(net.flight, { to = net.nodes[other], from = key, message = sent,
                            live = priority == "NORMAL" })
                    end
                end
                return true
            end,
        },
        context = function()
            return node.store, node.rules
        end,
        selfKey = function()
            return key
        end,
        isOfficer = function(other)
            return RANKS[other] ~= nil and RANKS[other] <= 1
        end,
        now = function()
            return net.time
        end,
        busy = function()
            return node.busy
        end,
        after = function(seconds, callback)
            table.insert(net.timers, { at = net.time + seconds, callback = callback, node = node })
            return true
        end,
        random = function(low, high)
            if node.delay ~= nil then
                return math.max(low, math.min(high, node.delay))
            end
            return math.random(low, high)
        end,
        onMerged = function(cards, sender)
            node.merged = (node.merged or 0) + #cards
            node.roster:Rebuild(nil, net.time, "sync", sender)
        end,
    })
    table.insert(net.nodes, node)
    return node
end

-- Messages from `items` in a random order, except that each sender's
-- reach each receiver in the order they were sent, as the game delivers
-- them.
local function shuffled(items)
    local queues, keys = {}, {}
    local index
    for index = 1, #items do
        local key = items[index].from .. ">" .. items[index].to.key
        if queues[key] == nil then
            queues[key] = {}
            table.insert(keys, key)
        end
        table.insert(queues[key], items[index])
    end
    local order = {}
    while keys[1] ~= nil do
        local pick = math.random(#keys)
        local queue = queues[keys[pick]]
        table.insert(order, table.remove(queue, 1))
        if queue[1] == nil then
            table.remove(keys, pick)
        end
    end
    return order
end

-- Delivers everything in flight once, live messages first, the rest in a
-- random order (see shuffled); some are lost or repeated, as the net says.
local function deliver(net)
    local flight = net.flight
    net.flight = {}
    local live, bulk = {}, {}
    local index
    for index = 1, #flight do
        table.insert(flight[index].live and live or bulk, flight[index])
    end
    local order = shuffled(live)
    bulk = shuffled(bulk)
    for index = 1, #bulk do
        table.insert(order, bulk[index])
    end
    for index = 1, #order do
        local item = order[index]
        if item.to.online and math.random() >= net.drop then
            item.to.sync:Receive(copy(item.message), item.from)
            if math.random() < net.repeats then
                item.to.sync:Receive(copy(item.message), item.from)
            end
        end
    end
end

-- Lets `seconds` pass, a second at a time: due timers run (an offline
-- add-on's are lost), then messages are delivered.
local function run(net, seconds)
    local step
    for step = 1, seconds do
        net.time = net.time + 1
        -- Frames: timers set for "next frame" run within the same second.
        local frames = 0
        repeat
            local due, kept = {}, {}
            local index
            for index = 1, #net.timers do
                local timer = net.timers[index]
                if timer.at <= net.time then
                    table.insert(due, timer)
                else
                    table.insert(kept, timer)
                end
            end
            net.timers = kept
            for index = 1, #due do
                if due[index].node.online then
                    due[index].callback()
                end
            end
            deliver(net)
            frames = frames + 1
        until due[1] == nil or frames > 1000
    end
end

-- `node` logs in again: its catch-up starts over.
local function relog(node)
    node.sync.started = nil
    node.sync.catchUp = nil
    node.sync:Start()
end

local function sentOf(node, kind)
    local found = {}
    local index
    for index = 1, #node.sent do
        if kind == nil or node.sent[index].message.t == kind then
            table.insert(found, node.sent[index])
        end
    end
    return found
end

local function cardsOf(node)
    local kinds = {}
    local kind
    for kind in pairs(node.store.data) do
        if kind ~= "origin" then
            table.insert(kinds, kind)
        end
    end
    table.sort(kinds)
    local cards = node.store:List(kinds)
    local parts = {}
    local index
    for index = 1, #cards do
        local card = cards[index]
        table.insert(parts, table.concat({ card.k, card.s, card.v, card.t, card.a, card.g }, "|"))
    end
    return table.concat(parts, "\n")
end

-- `count` alias cards, as an officer wrote them, on every node given.
local function seed(count, ...)
    local nodes = { ... }
    local index, nodeIndex
    for index = 1, count do
        local card = { k = "alias", s = "player" .. index, v = "Alias " .. index, t = NOW - 1000 + index,
            a = OFFICER, g = NOW - 1000 + index }
        for nodeIndex = 1, #nodes do
            nodes[nodeIndex].store:Merge(copy(card))
        end
    end
end

-- Agreement ----------------------------------------------------------------------

test.test("two add-ons that agree exchange only the announcement", function()
    local addon = load()
    local net = newNet()
    local hammer = join(net, addon, HAMMER)
    local wrench = join(net, addon, WRENCH)
    seed(50, hammer, wrench)

    hammer.sync:Start()
    run(net, 120)

    test.assertEqual(#addon.CardRules.Tiers(), #hammer.sent, "one announcement per tier")
    test.assertEqual("digest", hammer.sent[1].message.t)
    test.assertEqual(nil, hammer.sent[1].priority, "catch-up goes at the default (bulk) priority")
    test.assertEqual(0, #wrench.sent)
    test.assertEqual(nil, hammer.sync.catchUp, "the catch-up finished")
end)

test.test("one changed card causes only its sub-pile to be sent, not its whole pile", function()
    local addon = load()
    local net = newNet()
    local hammer = join(net, addon, HAMMER)
    local officer = join(net, addon, OFFICER)
    seed(400, hammer, officer)
    local changed = officer.store:Write("alias", "player7", "Renamed", OFFICER, NOW)

    hammer.sync:Start()
    run(net, 120)

    test.assertEqual("Renamed", hammer.store:Value("alias", "player7"))
    local pile, sub = addon.CardDigest.PlaceOf(changed)
    local inPile, inSub = 0, 0
    officer.store:Each("alias", function(card)
        local cardPile, cardSub = addon.CardDigest.PlaceOf(card)
        inPile = inPile + (cardPile == pile and 1 or 0)
        inSub = inSub + (cardSub == sub and 1 or 0)
    end)
    local sent = 0
    local index
    local chunks = sentOf(officer, "cards")
    for index = 1, #chunks do
        sent = sent + #chunks[index].message.c
    end
    test.assertEqual(inSub, sent, "the officer sent the sub-pile's cards")
    test.assertTrue(sent < inPile, "fewer than the whole pile's " .. inPile)
    test.assertEqual(0, #sentOf(hammer, "cards"), "hammer had nothing the officer lacked")
    test.assertEqual(cardsOf(officer), cardsOf(hammer))
end)

-- Tiers --------------------------------------------------------------------------

test.test("tier 1 is complete on a fresh add-on before tier 2 cards are requested", function()
    local addon = load()
    -- A stand-in for the later tiers' kinds.
    addon.CardRules.KINDS.later = { writer = addon.CardRules.WRITER_OFFICER, tier = 2 }
    local net = newNet()
    local officer = join(net, addon, OFFICER)
    local fresh = join(net, addon, WRENCH)
    seed(120, officer)
    local index
    for index = 1, 60 do
        officer.store:Write("later", "thing" .. index, "value", OFFICER, NOW - 50)
    end
    local tierOneAtFirstAsk
    local broadcast = fresh.sync.Broadcast
    fresh.sync.Broadcast = function(sync, message)
        if message.t == "want" and message.tier == 2 and tierOneAtFirstAsk == nil then
            local count = 0
            fresh.store:Each("alias", function()
                count = count + 1
            end)
            tierOneAtFirstAsk = count
        end
        return broadcast(sync, message)
    end

    fresh.sync:Start()
    run(net, 300)

    test.assertEqual(120, tierOneAtFirstAsk, "every tier 1 card was held before tier 2 was asked for")
    test.assertEqual(cardsOf(officer), cardsOf(fresh))
end)

-- Interrupted transfers -------------------------------------------------------------

test.test("a transfer cut short keeps every chunk and completes from another add-on user", function()
    local addon = load()
    local net = newNet()
    local officer = join(net, addon, OFFICER)
    local hammer = join(net, addon, HAMMER)
    local fresh = join(net, addon, WRENCH)
    seed(200, officer, hammer)
    -- The officer goes offline right after its first chunk.
    local broadcast = officer.sync.comm.Broadcast
    officer.sync.comm.Broadcast = function(comm, message, priority)
        local ok = broadcast(comm, message, priority)
        if message.t == "cards" and message.re == WRENCH then
            officer.online = false
        end
        return ok
    end

    fresh.sync:Start()
    run(net, 70)
    local held = 0
    fresh.store:Each("alias", function()
        held = held + 1
    end)
    test.assertFalse(officer.online, "the officer left mid-transfer")
    test.assertTrue(held > 0 and held < 200, "the first chunk was kept: " .. held)
    local hammerSent = 0

    run(net, 300)

    local chunks = sentOf(hammer, "cards")
    local index
    for index = 1, #chunks do
        hammerSent = hammerSent + #chunks[index].message.c
    end
    test.assertEqual(cardsOf(hammer), cardsOf(fresh), "completed from hammer")
    test.assertTrue(hammerSent <= 200 - held + addon.CardSync.CHUNK * 4,
        "hammer didn't resend everything: " .. hammerSent)
end)

-- Who replies ------------------------------------------------------------------------

local function repliesTo(node, announcer)
    local count = 0
    local index
    for index = 1, #node.sent do
        if node.sent[index].message.t == "subs" and node.sent[index].message.re == announcer then
            count = count + 1
        end
    end
    return count
end

test.test("an online officer's reply goes first, and only another officer's silences it", function()
    local addon = load()
    local net = newNet()
    local fresh = join(net, addon, WRENCH)
    local hammer = join(net, addon, HAMMER)
    local bonnie = join(net, addon, BONNIE)
    local officer = join(net, addon, OFFICER)
    seed(30, hammer, bonnie, officer)

    fresh.sync:Start()
    run(net, 70)
    test.assertEqual(1, repliesTo(officer, WRENCH), "the officer answered")
    test.assertEqual(0, repliesTo(hammer, WRENCH) + repliesTo(bonnie, WRENCH), "members heard it and kept quiet")

    -- A member's reply comes first this time: an officer still answers.
    local net2 = newNet()
    fresh = join(net2, addon, WRENCH)
    hammer = join(net2, addon, HAMMER)
    officer = join(net2, addon, OFFICER)
    local leader = join(net2, addon, GM)
    seed(30, hammer, officer, leader)
    -- The member answers after 1 second, the officer after 2, the guild
    -- master (slow this time) after 5.
    local function waits(node, seconds)
        node.sync.random = function(low)
            return low == 0 and 0 or seconds
        end
    end
    waits(hammer, 1)
    waits(officer, 2)
    waits(leader, 5)
    fresh.sync:Start()
    run(net2, 70)
    test.assertEqual(1, repliesTo(hammer, WRENCH))
    test.assertEqual(1, repliesTo(officer, WRENCH), "a member's reply doesn't silence an officer")
    test.assertEqual(0, repliesTo(leader, WRENCH), "another officer's reply does")
    test.assertEqual(cardsOf(officer), cardsOf(fresh))
end)

-- Busy ----------------------------------------------------------------------------

test.test("nothing is sent or worked on while the player is busy", function()
    local addon = load()
    local net = newNet()
    local officer = join(net, addon, OFFICER)
    local fresh = join(net, addon, WRENCH)
    seed(40, officer)

    fresh.busy = true
    fresh.sync:Start()
    run(net, 120)
    test.assertEqual(0, #fresh.sent, "no announcement while busy")

    fresh.busy = false
    run(net, 30)
    test.assertEqual(cardsOf(officer), cardsOf(fresh))

    -- Cards heard while busy wait too.
    officer.sync:Send({ officer.store:Write("alias", "player1", "Fighting", OFFICER, net.time) })
    fresh.busy = true
    run(net, 10)
    test.assertEqual("Alias 1", fresh.store:Value("alias", "player1"), "nothing merged in combat")
    fresh.busy = false
    run(net, 3)
    test.assertEqual("Fighting", fresh.store:Value("alias", "player1"))
end)

test.test("live edits are sent ahead of catch-up traffic", function()
    local addon = load()
    local net = newNet()
    local officer = join(net, addon, OFFICER)
    local fresh = join(net, addon, WRENCH)
    seed(200, officer)
    fresh.sync:Start()
    -- Mid-transfer, the officer makes an edit.
    run(net, 63)
    officer.sync:Send({ officer.store:Write("alias", "player199", "Live", OFFICER, net.time) })

    local live = officer.sent[#officer.sent]
    test.assertEqual("NORMAL", live.priority)
    local index
    for index = 1, #officer.sent - 1 do
        test.assertEqual(nil, officer.sent[index].priority, "catch-up goes at the default priority")
    end
    run(net, 1)
    test.assertEqual("Live", fresh.store:Value("alias", "player199"), "heard before the transfer ended")
end)

-- Status and probe ------------------------------------------------------------------

test.test("the status says whether an official roster exists and how many requests wait", function()
    local addon = load()
    local net = newNet()
    local node = join(net, addon, WRENCH)

    local status = node.sync:Status()
    test.assertTrue(status.official)
    test.assertEqual(0, status.waiting)
    node.partition:GetCards().origin = nil
    test.assertFalse(node.sync:Status().official)
end)

test.test("probe sync prints card counts and digests per tier, the origin, and waiting requests", function()
    local addon = load()
    local net = newNet()
    local node = join(net, addon, WRENCH)
    seed(3, node)
    local before = cardsOf(node)

    local lines = table.concat(node.sync:ProbeLines(function(at)
        return "at " .. at
    end), "\n")

    test.assertContains(lines, "Tier 1: 3 cards (alias, belongs, declared, main)")
    test.assertContains(lines, "Digest: ")
    test.assertContains(lines, "Origin: published by " .. GM)
    test.assertContains(lines, "Waiting requests: 0")
    test.assertContains(lines, "Receipts: 0")
    test.assertEqual(before, cardsOf(node), "nothing changed")
    test.assertEqual(0, #node.sent, "nothing sent")
end)

-- Convergence ----------------------------------------------------------------------

test.test("convergence: offline add-ons, lost and repeated messages, and a fresh install always converge",
    function()
        local addon = load()
        local seedNumber
        for seedNumber = 1, 12 do
            math.randomseed(seedNumber)
            local net = newNet({ drop = 0.1, repeats = 0.1 })
            local nodes = {
                join(net, addon, GM),
                join(net, addon, OFFICER),
                join(net, addon, HAMMER),
                join(net, addon, WRENCH),
            }
            local officers = { nodes[1], nodes[2] }
            local index
            for index = 1, #nodes do
                nodes[index].sync:Start()
            end
            local fresh
            local step
            for step = 1, 40 do
                -- An officer edits: an alias, a link or a main.
                local officer = officers[math.random(2)]
                if officer.online then
                    local subject = "player" .. math.random(12)
                    local roll = math.random(3)
                    local card
                    if roll == 1 then
                        card = officer.store:Write("alias", subject, "Alias " .. math.random(5), officer.key, net.time)
                    elseif roll == 2 then
                        card = officer.store:Write("belongs", HAMMER, subject, officer.key, net.time)
                    else
                        card = officer.store:Write("main", subject, WRENCH, officer.key, net.time)
                    end
                    officer.sync:Send({ card })
                end
                -- Someone edits their own profile (tiers 2 and 3), or an
                -- officer a guildmate's Discord.
                local writer = nodes[math.random(#nodes)]
                if writer.online then
                    local kinds = { "roles", "discord", "location", "bio" }
                    local kind = kinds[math.random(#kinds)]
                    local value = kind == "roles" and ({ "", "tank", "healer,dps" })[math.random(3)]
                        or (kind .. " " .. math.random(9))
                    local subject = writer.key
                    if kind == "discord" and RANKS[writer.key] <= 1 and math.random(2) == 1 then
                        subject = HAMMER
                    end
                    writer.sync:Send({ writer.store:Write(kind, subject, value, writer.key, net.time) })
                end
                -- Someone goes offline, or comes back and logs in.
                local node = nodes[math.random(#nodes)]
                if math.random(4) == 1 then
                    node.online = not node.online
                    if node.online then
                        relog(node)
                    end
                end
                -- A fresh install arrives mid-stream.
                if step == 20 then
                    fresh = join(net, addon, BONNIE)
                    table.insert(nodes, fresh)
                    fresh.sync:Start()
                end
                run(net, math.random(1, 20))
            end
            -- Everyone back, nothing lost any more, and two logins each.
            net.drop, net.repeats = 0, 0
            local round
            for round = 1, 2 do
                for index = 1, #nodes do
                    nodes[index].online = true
                    relog(nodes[index])
                    run(net, 70)
                end
            end
            run(net, 200)

            local expected = cardsOf(nodes[1])
            for index = 2, #nodes do
                test.assertEqual(expected, cardsOf(nodes[index]),
                    "seed " .. seedNumber .. ": " .. nodes[index].key .. " holds the same cards")
                nodes[index].roster:Restore()
            end
            nodes[1].roster:Restore()
            local projection = nodes[1].roster:Project()
            for index = 2, #nodes do
                local other = nodes[index].roster:Project()
                local key
                for key in pairs(RANKS) do
                    local field
                    for _, field in ipairs({ "discord", "location", "bio" }) do
                        test.assertEqual(nodes[1].partition:GetProfileText(key, field),
                            nodes[index].partition:GetProfileText(key, field), "seed " .. seedNumber .. " " .. field)
                    end
                    test.assertEqual(table.concat(nodes[1].partition:GetRoles(key) or { "none" }, ","),
                        table.concat(nodes[index].partition:GetRoles(key) or { "none" }, ","), "seed " .. seedNumber)
                    test.assertEqual(projection.playerOf[key], other.playerOf[key], "seed " .. seedNumber)
                    test.assertEqual(projection.players[projection.playerOf[key]].main,
                        other.players[other.playerOf[key]].main, "seed " .. seedNumber)
                end
            end
        end
    end)
