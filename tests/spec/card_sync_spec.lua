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
        "Core/SettingCards.lua",
        "Core/RankRequirements.lua",
        "Core/RecruitConfig.lua",
        "Core/MembershipDates.lua",
        "Core/PromotionChecks.lua",
        "Core/RosterProjection.lua",
        "Core/RequestEngine.lua",
        "Core/Requests.lua",
        "Core/AccountMates.lua",
        "Core/NoteRequests.lua",
        "Core/NoteInbox.lua",
        "Core/RosterCards.lua",
        "Core/CardSync.lua",
        "Core/Migration.lua",
        "Core/GuildLog.lua",
        "Core/PerfCounters.lua"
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
-- known and an official roster. With `options.v1`, it comes from guild
-- sync v1 instead: no cards yet, `options.v1(partition)` sets up its
-- roster, and it migrates as the add-on does (see Migration).
local function join(net, addon, key, options)
    options = options or {}
    local partition = addon.FellowshipStore.Create({ schemaVersion = 1, guilds = {} }):Partition(GUILD)
    local character
    for character in pairs(RANKS) do
        partition:RecordCharacter(character, { name = character, level = 80, rankIndex = RANKS[character] })
    end
    -- The characters this account logged in on.
    local ownIndex
    for ownIndex = 1, #(options.own or {}) do
        partition:RecordOwnCharacter(options.own[ownIndex], NOW - 1000)
    end
    if options.v1 ~= nil then
        options.v1(partition)
    else
        partition:GetCards().origin = { guild = { v = GM, t = 1, a = GM, g = 1 } }
    end
    local node = { key = key, online = true, busy = false, sent = {}, partition = partition, told = {} }
    node.store = addon.CardStore.Create(partition:GetCards())
    node.roster = addon.RosterCards.Create(partition, node.store, key)
    node.requests = addon.Requests.Create(node.roster)
    local function isOfficer(other)
        return RANKS[other] ~= nil and RANKS[other] <= 1
    end
    node.rules = addon.CardRules.Create({
        isOfficer = isOfficer,
        now = function()
            return net.time
        end,
        origin = function()
            return node.store:Get("origin", "guild")
        end,
    })
    node.migration = addon.Migration.Create(node.roster, {
        isOfficer = isOfficer,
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
        -- As the add-on does it.
        onMerged = function(cards, sender)
            node.merged = (node.merged or 0) + #cards
            local index
            local requests, receipts
            for index = 1, #cards do
                if cards[index].k == "origin" then
                    node.migration:OnOrigin()
                    node.sync:Announce(1)
                end
                requests = requests or cards[index].k == "request"
                receipts = receipts or cards[index].k == "receipt"
            end
            if node.roster:Active() then
                node.roster:Rebuild(nil, net.time, "sync", sender)
            end
            if requests then
                node.handle()
            end
            if receipts then
                node.tell()
            end
        end,
        prepare = function()
            if options.prepare ~= nil then
                options.prepare(node)
            end
        end,
        onCaughtUp = function()
            if options.v1 ~= nil then
                node.sync:Publish(node.migration:OnCaughtUp(key))
            end
            if options.own ~= nil then
                local mates = addon.AccountMates.Publish(partition, node.store, key, net.time)
                if mates ~= nil then
                    node.sync:Send({ mates })
                end
            end
            node.adopt()
            node.handle()
            node.tell()
        end,
    })
    -- An officer's add-on adopts former officers' cards once caught up
    -- (always, here: the prompt is the add-on's).
    function node.adopt()
        if node.sync.caughtUp and isOfficer(key) and node.roster:Active() then
            local cards = node.rules:Adopt(node.store, key, net.time)
            if cards[1] ~= nil then
                node.sync:Publish(cards)
                node.roster:Restore()
            end
        end
    end
    -- An officer's add-on applies waiting requests once caught up.
    function node.handle()
        if node.sync.caughtUp and isOfficer(key) and node.roster:Active() then
            local cards = node.requests:Handle(key, net.time)
            if cards[1] ~= nil then
                node.sync:Publish(cards)
                node.roster:Rebuild(key, net.time, "local")
            end
        end
    end
    function node.tell()
        local outcomes = node.requests:Outcomes(key)
        local index
        for index = 1, #outcomes do
            table.insert(node.told, outcomes[index])
        end
    end
    -- The member asks, as the add-on does after their own edit.
    function node.ask(what, target, text)
        local card = node.requests:Ask(key, what, target, text, net.time)
        if card ~= nil then
            node.sync:Send({ card })
        end
        node.roster:Restore()
        return card
    end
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
            item.to.sync:Receive(copy(item.message), item.from, item.officer)
            if math.random() < net.repeats then
                item.to.sync:Receive(copy(item.message), item.from, item.officer)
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

-- The date settled from every officer's card `store` holds for (kind,
-- character).
local function settled(addon, store, kind, character)
    local facts = {}
    store:Each("date", function(card)
        local fact, date = addon.MembershipDates.FactOfCard(card)
        if date == addon.MembershipDates.DateSubject(kind, character) then
            table.insert(facts, fact)
        end
    end)
    return addon.MembershipDates.Settle(facts)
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

    -- A member's add-on skips the officers' tier.
    test.assertEqual(#addon.CardRules.Tiers() - 1, #hammer.sent, "one announcement per tier")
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

    test.assertContains(lines, "Tier 1: 4 cards (alias, belongs, declared, main, origin)")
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
                -- An officer records a membership date (tier 4).
                if officer.online and math.random(2) == 1 then
                    local kinds = { "joined", "rankSince", "addonSeen" }
                    local kind = kinds[math.random(#kinds)]
                    local sources = { joined = { "log", "live", "first-seen", "officer" },
                        rankSince = { "log", "seen", "officer" }, addonSeen = { "heard" } }
                    local fact = { kind = kind, character = HAMMER, time = NOW - math.random(1, 20) * 86400,
                        source = sources[kind][math.random(#sources[kind])], at = net.time, by = officer.key,
                        rank = kind == "rankSince" and math.random(2, 4) or nil }
                    officer.sync:Send({ officer.store:Write("date", addon.MembershipDates.DateSubject(kind, HAMMER)
                        .. ":" .. officer.key, addon.MembershipDates.CardFor(fact).v, officer.key, net.time) })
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
                -- Someone's add-on sees Hammer talk from Discord (tier 3):
                -- first verified and last seen.
                local reporter = nodes[math.random(#nodes)]
                if reporter.online and math.random(3) == 1 then
                    local kind = math.random(2) == 1 and "dfirst" or "dseen"
                    reporter.sync:Send({ reporter.store:Write(kind, HAMMER, ({ "", HAMMER })[math.random(2)],
                        reporter.key, net.time) })
                end
                -- An officer's add-on offers a Discord merge, or an officer
                -- says Different people (tier 4) or splits a Discord identity
                -- off (tier 3).
                if officer.online and math.random(4) == 1 then
                    local kind = ({ "doffer", "dsplit", "dreset" })[math.random(3)]
                    local value = kind ~= "doffer" and ({ "", "1" })[math.random(2)]
                        or ("char:" .. HAMMER .. ":Name" .. math.random(3))
                    local subject = kind == "dreset" and HAMMER or ("0x1|" .. HAMMER)
                    officer.sync:Send({ officer.store:Write(kind, subject, value, officer.key, net.time) })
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
                local kindIndex
                for _, kindIndex in ipairs({ "joined", "rankSince", "addonSeen" }) do
                    local first, other = settled(addon, nodes[1].store, kindIndex, HAMMER),
                        settled(addon, nodes[index].store, kindIndex, HAMMER)
                    test.assertEqual(first and first.time, other and other.time, "seed " .. seedNumber .. " " ..
                        kindIndex)
                end
                -- Every add-on settles on the same first and last sighting.
                local _, kind
                for _, kind in ipairs({ "dfirst", "dseen", "doffer", "dsplit", "dreset" }) do
                    local subject = (kind == "doffer" or kind == "dsplit") and ("0x1|" .. HAMMER) or HAMMER
                    local first, mine = nodes[1].store:Get(kind, subject), nodes[index].store:Get(kind, subject)
                    test.assertEqual(first and (first.t .. first.a .. first.v), mine and (mine.t .. mine.a .. mine.v),
                        "seed " .. seedNumber .. " " .. kind)
                end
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

-- Migration ---------------------------------------------------------------------------

-- A v1 roster: Hammer an alt of the officer, whose player goes by "The
-- Tool"; Wrench's own roles and bio, set on this install; an officer's
-- Discord for Bonnie; and v1's pending suggestions and ledger.
local function officerRoster(partition)
    partition:JoinPlayerOf(HAMMER, OFFICER, "manual")
    partition:SetAlias(partition:GetCharacter(OFFICER).player, "The Tool", "manual")
    partition:SetRoles(WRENCH, { "tank" }, NOW - 500, WRENCH)
    partition:SetProfileText(WRENCH, "bio", "Tanks on Fridays", NOW - 400, WRENCH)
    partition:SetProfileText(BONNIE, "discord", "bonnie.b", NOW - 300, OFFICER)
    partition:RecordOwnCharacter(WRENCH, NOW - 600)
    partition.data.suggestions = { { character = HAMMER, kind = "suggested main", from = WRENCH, at = NOW - 10 } }
    partition.data.ledger = { entries = { "kept" } }
end

-- The guild master's own v1 roster: Wrench an alt of theirs.
local function leaderRoster(partition)
    partition:JoinPlayerOf(WRENCH, GM, "manual")
end

local function mainOf(node, key)
    return node.partition:GetPlayer(node.partition:GetCharacter(key).player).main
end

test.test("an officer's add-on publishes the official roster only after a catch-up found none", function()
    local addon = load()
    local net = newNet()
    local officer = join(net, addon, OFFICER, { v1 = officerRoster })
    local member = join(net, addon, WRENCH, { v1 = officerRoster })
    test.assertEqual(nil, officer.store:Get("origin", "guild"), "nothing before catching up")

    officer.sync:Start()
    member.sync:Start()
    run(net, 150)

    local origin = member.store:Get("origin", "guild")
    test.assertEqual(OFFICER, origin.a)
    local converted = member.store:Get("belongs", HAMMER)
    test.assertEqual(OFFICER, converted.v)
    test.assertEqual(OFFICER, converted.a)
    test.assertEqual(addon.CardRules.CONVERTED_TIME, converted.t)
    test.assertEqual("The Tool", member.store:Value("alias", OFFICER))
    test.assertTrue(member.roster:Active())
    test.assertEqual(OFFICER, mainOf(member, HAMMER))
    local index
    for index = 1, #member.sent do
        local message = member.sent[index].message
        local cardIndex
        for cardIndex = 1, #(message.c or {}) do
            test.assertFalse(message.c[cardIndex].k == "origin" and message.c[cardIndex].a == WRENCH,
                "a member's add-on publishes no origin")
        end
    end

    -- An officer who upgrades later finds it, and publishes nothing.
    local leader = join(net, addon, GM, { v1 = leaderRoster })
    leader.sync:Start()
    run(net, 150)
    test.assertEqual(OFFICER, leader.store:Get("origin", "guild").a)
    test.assertEqual(OFFICER, mainOf(leader, HAMMER))
    test.assertEqual(WRENCH, mainOf(leader, WRENCH), "its own v1 link isn't on any card")
end)

test.test("two simultaneous origins settle on one, and the loser's roster matches the winner's", function()
    local addon = load()
    local net = newNet()
    local leader = join(net, addon, GM, { v1 = leaderRoster })
    local officer = join(net, addon, OFFICER, { v1 = officerRoster })
    local member = join(net, addon, HAMMER, { v1 = officerRoster })
    -- Everyone announces at once, so both officers publish in the same second.
    local index
    for index = 1, #net.nodes do
        net.nodes[index].sync.random = function(low)
            return low
        end
        net.nodes[index].sync:Start()
    end
    run(net, 300)

    -- Both published.
    local published = {}
    local sentIndex, cardIndex
    for index = 1, #net.nodes do
        for sentIndex = 1, #net.nodes[index].sent do
            local message = net.nodes[index].sent[sentIndex].message
            for cardIndex = 1, #(message.c or {}) do
                if message.c[cardIndex].k == "origin" then
                    published[message.c[cardIndex].a] = message.c[cardIndex].t
                end
            end
        end
    end
    test.assertTrue(published[GM] ~= nil and published[GM] == published[OFFICER], "both published at once")
    for index = 1, #net.nodes do
        local node = net.nodes[index]
        test.assertEqual(GM, node.store:Get("origin", "guild").a, node.key .. ": the lesser author wins the tie")
        test.assertEqual(nil, node.store:Get("belongs", HAMMER), node.key .. ": the loser's converted link is gone")
        test.assertEqual(GM, node.store:Value("belongs", WRENCH))
        test.assertEqual(HAMMER, mainOf(node, HAMMER), node.key .. ": the loser's roster isn't mixed in")
        test.assertEqual(GM, mainOf(node, WRENCH))
    end
    test.assertEqual(cardsOf(leader), cardsOf(officer))
    test.assertEqual(cardsOf(leader), cardsOf(member))
end)

test.test("converted cards lose to any real edit made after launch", function()
    local addon = load()
    local net = newNet()
    local officer = join(net, addon, OFFICER, { v1 = officerRoster })
    local member = join(net, addon, WRENCH, { v1 = officerRoster })
    -- A real edit made at launch, before the official roster reached the member.
    member.store:Merge({ k = "alias", s = OFFICER, v = "Real", t = NOW, a = GM, g = NOW })

    officer.sync:Start()
    run(net, 150)
    test.assertEqual("Real", member.store:Value("alias", OFFICER))
    officer.sync:Send({ officer.store:Write("belongs", HAMMER, HAMMER .. "#" .. net.time, OFFICER, net.time) })
    run(net, 2)
    test.assertEqual(HAMMER, mainOf(member, HAMMER))
end)

test.test("a member who takes in the official roster before converting keeps their own profile", function()
    local addon = load()
    local net = newNet()
    -- Wrench is the member's own character, not the officer's.
    local officer = join(net, addon, OFFICER, { v1 = leaderRoster })
    local member = join(net, addon, WRENCH, { v1 = officerRoster })

    -- The officer publishes first; the member's add-on hears the origin
    -- live, then catches up later.
    officer.sync:Start()
    run(net, 300)
    test.assertEqual("tank", table.concat(member.partition:GetRoles(WRENCH) or {}, ","), "kept until converted")
    member.sync:Start()
    run(net, 300)

    test.assertEqual("tank", officer.store:Value("roles", WRENCH))
    test.assertEqual("Tanks on Fridays", officer.store:Value("bio", WRENCH))
    test.assertEqual("tank", table.concat(member.partition:GetRoles(WRENCH), ","))
end)

test.test("each add-on converts its own characters' profile, and archives v1's data unused", function()
    local addon = load()
    local net = newNet()
    local officer = join(net, addon, OFFICER, { v1 = officerRoster })
    local member = join(net, addon, WRENCH, { v1 = officerRoster })

    member.sync:Start()
    officer.sync:Start()
    run(net, 300)

    local roles = officer.store:Get("roles", WRENCH)
    test.assertEqual("tank", roles.v)
    test.assertEqual(WRENCH, roles.a)
    test.assertEqual(addon.CardRules.CONVERTED_TIME, roles.t)
    test.assertEqual("Tanks on Fridays", officer.store:Value("bio", WRENCH))
    test.assertEqual(nil, officer.store:Get("discord", BONNIE), "only a character's own profile converts")
    test.assertEqual("tank", table.concat(officer.partition:GetRoles(WRENCH), ","))

    local archive = member.partition:GetV1Archive()
    test.assertEqual(1, #archive.suggestions)
    test.assertEqual("kept", archive.ledger.entries[1])
    test.assertEqual(0, #member.partition.data.suggestions)
    test.assertEqual(nil, member.partition.data.ledger)
    test.assertFalse(member.partition:ArchiveV1(net.time), "once")
    test.assertEqual(1, #member.partition:GetV1Archive().suggestions, "nothing is deleted")
end)

test.test("convergence: simultaneous origins and late upgraders always end with one official roster", function()
    local addon = load()
    local seedNumber
    for seedNumber = 1, 10 do
        math.randomseed(seedNumber)
        local net = newNet({ drop = 0.05, repeats = 0.1 })
        local leader = join(net, addon, GM, { v1 = leaderRoster })
        local officer = join(net, addon, OFFICER, { v1 = officerRoster })
        local members = { join(net, addon, HAMMER, { v1 = officerRoster }) }
        local index
        for index = 1, #net.nodes do
            -- Both officers often publish within a second or two.
            local spread = math.random(0, 2)
            net.nodes[index].sync.random = function(low, high)
                if high == addon.CardSync.START_SPREAD then
                    return spread
                end
                return math.random(low, high)
            end
            net.nodes[index].sync:Start()
        end
        run(net, math.random(40, 120))
        -- Late upgraders arrive, with their own v1 data.
        table.insert(members, join(net, addon, WRENCH, { v1 = officerRoster }))
        table.insert(members, join(net, addon, BONNIE, { v1 = leaderRoster }))
        members[2].sync:Start()
        members[3].sync:Start()
        run(net, 200)
        net.drop, net.repeats = 0, 0
        for index = 1, #net.nodes do
            relog(net.nodes[index])
            run(net, 70)
        end
        run(net, 200)

        local winner = leader.store:Get("origin", "guild").a
        for index = 1, #net.nodes do
            local node = net.nodes[index]
            test.assertEqual(winner, node.store:Get("origin", "guild").a, "seed " .. seedNumber .. ": one origin")
            test.assertEqual(cardsOf(leader), cardsOf(node), "seed " .. seedNumber .. ": " .. node.key)
            local key
            for key in pairs(RANKS) do
                test.assertEqual(mainOf(leader, key), mainOf(node, key), "seed " .. seedNumber .. ": " .. key)
            end
        end
        -- Never a mix: the winner's own v1 links, and none of the loser's.
        local hammerMain = winner == OFFICER and OFFICER or HAMMER
        test.assertEqual(hammerMain, mainOf(leader, HAMMER), "seed " .. seedNumber)
        test.assertEqual(winner == GM and GM or WRENCH, mainOf(officer, WRENCH), "seed " .. seedNumber)
    end
end)

-- Requests ------------------------------------------------------------------------------

local function aliasOf(node, key)
    return node.partition:GetPlayer(node.partition:GetCharacter(key).player).alias
end

local function waitingOf(node, key)
    return node.partition:GetPlayer(node.partition:GetCharacter(key).player).waiting
end

test.test("a member's alias request shows waiting on their own add-on only", function()
    local addon = load()
    local net = newNet()
    local member = join(net, addon, WRENCH)
    local bystander = join(net, addon, HAMMER)

    local card = member.ask("alias", WRENCH, "Sparky")
    run(net, 2)

    test.assertEqual("request", card.k)
    test.assertEqual(WRENCH, card.a)
    test.assertEqual("Sparky", aliasOf(member, WRENCH))
    test.assertTrue(waitingOf(member, WRENCH).alias)
    test.assertEqual(1, #member.requests:Waiting(WRENCH))
    -- The guildmate holds the request and passes it on, but sees only
    -- official data.
    test.assertEqual(card.v, bystander.store:Value("request", card.s))
    test.assertEqual(nil, aliasOf(bystander, WRENCH))
    test.assertEqual(nil, waitingOf(bystander, WRENCH))
end)

test.test("a guildmate carries a request to an officer who logs in later, and the member hears the outcome", function()
    local addon = load()
    local net = newNet()
    local member = join(net, addon, WRENCH)
    local bystander = join(net, addon, HAMMER)
    member.ask("alias", WRENCH, "Sparky")
    member.ask("declared", WRENCH, WRENCH)
    run(net, 2)
    member.online = false

    local officer = join(net, addon, OFFICER)
    officer.sync:Start()
    run(net, 300)

    test.assertEqual("Sparky", officer.store:Value("alias", WRENCH), "applied with no click")
    test.assertEqual(OFFICER, officer.store:Get("alias", WRENCH).a)
    test.assertEqual(WRENCH, officer.store:Value("declared", WRENCH))
    local receipt = officer.store:Get("receipt", "wrench-area52|alias")
    test.assertEqual("applied", (addon.RequestEngine.ParseReceipt(receipt.v)))
    test.assertEqual("Sparky", aliasOf(bystander, WRENCH))

    -- The member logs in later, catches up and is told.
    member.online = true
    relog(member)
    run(net, 300)
    test.assertEqual(2, #member.told)
    test.assertEqual("applied", member.told[1].status)
    test.assertEqual(0, #member.requests:Waiting(WRENCH))
    test.assertEqual(nil, waitingOf(member, WRENCH), "official now")
    test.assertEqual("Sparky", aliasOf(member, WRENCH))
    relog(member)
    run(net, 300)
    test.assertEqual(2, #member.told, "told once")
end)

test.test("a request is applied once, even by a second officer", function()
    local addon = load()
    local net = newNet()
    local member = join(net, addon, WRENCH)
    local officer = join(net, addon, OFFICER)
    officer.sync:Start()
    run(net, 120)
    member.ask("alias", WRENCH, "Sparky")
    run(net, 5)
    test.assertEqual("Sparky", officer.store:Value("alias", WRENCH))

    -- Someone else renames the player later; the stale request stays handled.
    officer.sync:Send({ officer.store:Write("alias", WRENCH, "Sparks", OFFICER, net.time + 1) })
    run(net, 5)
    local leader = join(net, addon, GM)
    leader.sync:Start()
    run(net, 300)
    test.assertEqual("Sparks", leader.store:Value("alias", WRENCH))
    test.assertEqual(0, #leader.requests:Handle(GM, net.time), "nothing left to handle")
    test.assertEqual("Sparks", aliasOf(member, WRENCH))
end)

test.test("a note left alone at launch is never told to its member as not saved", function()
    local addon = load()
    local net = newNet()
    local member = join(net, addon, WRENCH)
    local officer = join(net, addon, OFFICER)
    -- The officer's add-on publishes the official roster, skipping the
    -- member's note as it read then.
    officer.sync:Send({ officer.store:Write("receipt", WRENCH .. "|alias|note",
        addon.RequestEngine.ReceiptValue(addon.RequestEngine.STATUS_SKIPPED, nil, WRENCH .. "=Zel"), OFFICER,
        net.time) })
    officer.sync:Start()
    run(net, 120)

    test.assertTrue(member.store:Get("receipt", WRENCH .. "|alias|note") ~= nil, "the receipt reached the member")
    test.assertEqual(0, #member.told)
    test.assertContains(table.concat(member.sync:ProbeLines(tostring), "\n"), "Receipts: 1")
end)

test.test("a setting held from before guild sync v2 reaches guildmates through the catch-up it starts", function()
    local addon = load()
    local net = newNet()
    local member = join(net, addon, WRENCH)
    member.sync:Start()
    run(net, 300)
    -- The officer upgrades with a guild ad saved under the old sync.
    local officer = join(net, addon, OFFICER, { prepare = function(node)
        node.store:Merge(addon.RecruitConfig.CardFor("recruit", "guildAd",
            { value = "Join us!", at = NOW - 500, by = OFFICER }))
    end })
    officer.sync:Start()
    run(net, 300)

    local card = member.store:Get("setting", "recruit:guildAd")
    test.assertTrue(card ~= nil, "carried by the officer's catch-up")
    local _, _, entry = addon.RecruitConfig.EntryOf(card)
    test.assertEqual("Join us!", entry.value)
end)

test.test("a late last part of an earlier exchange doesn't finish the current transfer", function()
    local addon = load()
    local net = newNet()
    local member = join(net, addon, WRENCH)
    local tier = addon.CardRules.Tiers()[1]
    local state = { tier = 1, round = 2, phase = "wanting", from = OFFICER, x = 2, wanted = {}, heard = {},
        chunks = 0, token = {} }
    member.sync.catchUp = state

    member.sync:OnReplyChunk({ t = "cards", c = {}, last = true, re = WRENCH, tier = tier, x = 1 }, OFFICER,
        member.store)
    test.assertTrue(member.sync.catchUp == state, "still waiting for this exchange's reply")
    test.assertEqual(0, state.chunks)

    member.sync:OnReplyChunk({ t = "cards", c = {}, last = true, re = WRENCH, tier = tier, x = 2 }, OFFICER,
        member.store)
    test.assertEqual(1, state.chunks)
    test.assertTrue(member.sync.catchUp ~= state, "this exchange's last part finishes it")
end)

test.test("asking again for a value rejected earlier is a new request, handled anew", function()
    local addon = load()
    local net = newNet()
    local member = join(net, addon, WRENCH)
    local officer = join(net, addon, OFFICER)
    officer.sync:Send({ officer.store:Write("alias", HAMMER, "Knight", OFFICER, net.time) })
    officer.sync:Start()
    run(net, 120)
    member.ask("alias", WRENCH, "Knight")
    run(net, 5)
    test.assertEqual("rejected", member.told[1].status)

    -- Hammer's player gives the alias up; Wrench asks for it again.
    officer.sync:Send({ officer.store:Write("alias", HAMMER, "Hammers", OFFICER, net.time) })
    run(net, 5)
    test.assertTrue(member.ask("alias", WRENCH, "Knight") ~= nil, "a new request card")
    run(net, 5)

    test.assertEqual("Knight", officer.store:Value("alias", WRENCH))
    test.assertEqual(2, #member.told)
    test.assertEqual("applied", member.told[2].status)
end)

test.test("a rejected request drops from the preview with its reason, and nothing is reverted", function()
    local addon = load()
    local net = newNet()
    local member = join(net, addon, WRENCH)
    local officer = join(net, addon, OFFICER)
    officer.sync:Send({ officer.store:Write("alias", HAMMER, "Knight", OFFICER, net.time) })
    officer.sync:Send({ officer.store:Write("alias", WRENCH, "Wrenchy", OFFICER, net.time) })
    officer.sync:Start()
    run(net, 120)

    member.ask("alias", WRENCH, "knight")
    test.assertEqual("knight", aliasOf(member, WRENCH), "shown at once")
    run(net, 5)

    test.assertEqual(1, #member.told)
    test.assertEqual("rejected", member.told[1].status)
    test.assertEqual(addon.RequestEngine.REASON_ALIAS_TAKEN, member.told[1].reason)
    test.assertEqual("Wrenchy", aliasOf(member, WRENCH), "the official alias shows again")
    test.assertEqual(nil, waitingOf(member, WRENCH))
    test.assertEqual("Wrenchy", officer.store:Value("alias", WRENCH))
end)

test.test("re-editing replaces a request, editing back drops it, and Undo withdraws it", function()
    local addon = load()
    local net = newNet()
    local member = join(net, addon, WRENCH)

    member.ask("alias", WRENCH, "Sparky")
    member.ask("alias", WRENCH, "Sparks")
    local waiting = member.requests:Waiting(WRENCH)
    test.assertEqual(1, #waiting)
    test.assertEqual("wrench-area52=Sparks", waiting[1].v)
    -- Back to the official (none).
    member.ask("alias", WRENCH, "")
    test.assertEqual(0, #member.requests:Waiting(WRENCH))
    test.assertEqual(nil, aliasOf(member, WRENCH))

    member.ask("alias", WRENCH, "Sparky")
    test.assertTrue(member.requests:Withdraw(WRENCH, "alias", net.time) ~= nil)
    member.roster:Restore()
    test.assertEqual(0, #member.requests:Waiting(WRENCH))
    test.assertEqual(nil, aliasOf(member, WRENCH))
    test.assertEqual(nil, member.requests:Withdraw(WRENCH, "alias", net.time), "nothing left to withdraw")
end)

test.test("requests about another player, taken aliases, and too-long Discord aliases are rejected", function()
    local addon = load()
    local net = newNet()
    local node = join(net, addon, OFFICER)
    local store = node.store
    store:Write("alias", HAMMER, "Knight", OFFICER, NOW)
    store:Write("discordAlias", HAMMER, "Hammer Time", HAMMER, NOW)
    local engine = addon.RequestEngine
    local function plan(requester, what, target, text)
        local request = { k = "request", s = engine.SubjectOf(requester, what), v = engine.ValueOf(target, text),
            t = NOW, a = requester, g = NOW }
        return engine.Plan(store, node.roster:Project(), request)
    end

    test.assertEqual(engine.REASON_NOT_OWN, plan(WRENCH, "alias", HAMMER, "Mine").reason)
    test.assertEqual(engine.REASON_NOT_OWN, plan(WRENCH, "declared", BONNIE, BONNIE).reason)
    test.assertEqual(engine.REASON_ALIAS_TAKEN, plan(WRENCH, "alias", WRENCH, "KNIGHT").reason)
    test.assertEqual("applied", plan(HAMMER, "alias", HAMMER, "knight").status, "a player's own alias, recased")
    test.assertEqual(engine.REASON_DISCORD_LONG, plan(WRENCH, "discord", WRENCH, string.rep("w", 33)).reason)
    -- A Discord request sets the alias: spaces and capitals kept, and
    -- another player's alias is fine.
    local ok = plan(WRENCH, "discord", WRENCH, " Hammer  Time ")
    test.assertEqual("applied", ok.status)
    test.assertEqual("discordAlias", ok.card.k)
    test.assertEqual("Hammer Time", ok.card.v)
    test.assertEqual("applied", plan(WRENCH, "alias", WRENCH, "Sparky").status)
    -- The same inputs always give the same outcome.
    test.assertEqual(plan(WRENCH, "alias", WRENCH, "KNIGHT").reason, plan(WRENCH, "alias", WRENCH, "KNIGHT").reason)
end)

test.test("a request is refused unless the requester wrote it", function()
    local addon = load()
    local net = newNet()
    local member = join(net, addon, WRENCH)
    local forged = { k = "request", s = "hammer-area52|alias", v = "hammer-area52=Pwned", t = NOW, a = WRENCH, g = NOW }

    member.sync:Receive({ v = 2, t = "cards", c = { forged } }, BONNIE)
    run(net, 1)
    test.assertEqual(nil, member.store:Get("request", forged.s))
    local receipt = { k = "receipt", s = "wrench-area52|alias", v = "applied::wrench-area52=X", t = NOW, a = HAMMER,
        g = NOW }
    member.sync:Receive({ v = 2, t = "cards", c = { receipt } }, BONNIE)
    run(net, 1)
    test.assertEqual(nil, member.store:Get("receipt", receipt.s), "only an officer writes receipts")
end)

-- Account mates -------------------------------------------------------------------------

-- Hammer and Wrench share a WoW account; Bonnie is on another.
local ACCOUNT = { HAMMER, WRENCH }

local function playerOfKey(node, key)
    return node.partition:GetCharacter(key).player
end

test.test("logging in writes the character's account-mates card, listing only guild characters", function()
    local addon = load()
    local net = newNet()
    -- One of the account's characters is in another guild.
    local hammer = join(net, addon, HAMMER, { own = { HAMMER, WRENCH, "elsewhere-area52" } })
    local officer = join(net, addon, OFFICER)

    hammer.sync:Start()
    run(net, 120)

    local card = officer.store:Get("mates", HAMMER)
    test.assertEqual(HAMMER .. "," .. WRENCH, card.v)
    test.assertEqual(HAMMER, card.a)
    -- Nothing new to say at the next login.
    local sent = #sentOf(hammer, "cards")
    relog(hammer)
    run(net, 120)
    test.assertEqual(sent, #sentOf(hammer, "cards"))
end)

test.test("a link applies only when both characters' cards list each other, and never changes the main", function()
    local addon = load()
    local net = newNet()
    local hammer = join(net, addon, HAMMER, { own = ACCOUNT })
    local wrench = join(net, addon, WRENCH, { own = ACCOUNT })
    -- Bonnie's account never logged in on Hammer, so its card lists only
    -- Bonnie, and Hammer's doesn't list Bonnie.
    local bonnie = join(net, addon, BONNIE, { own = { BONNIE } })
    local officer = join(net, addon, OFFICER)
    -- Hammer's player has an alt already.
    officer.sync:Send({ officer.store:Write("belongs", GM, HAMMER, OFFICER, net.time) })
    local index
    for index = 1, #net.nodes do
        net.nodes[index].sync:Start()
    end
    run(net, 200)

    wrench.ask("link", WRENCH, HAMMER)
    bonnie.ask("link", BONNIE, HAMMER)
    run(net, 10)

    test.assertEqual(HAMMER, officer.store:Value("belongs", WRENCH), "Wrench is an alt of Hammer")
    test.assertEqual(playerOfKey(officer, HAMMER), playerOfKey(officer, WRENCH))
    test.assertEqual(HAMMER, mainOf(officer, WRENCH), "the main is untouched")
    test.assertEqual(nil, officer.store:Get("main", HAMMER), "no main was written")
    test.assertEqual(playerOfKey(officer, HAMMER), playerOfKey(officer, GM), "only Wrench moved")
    test.assertEqual(nil, officer.store:Get("belongs", BONNIE), "Bonnie's claim on Hammer isn't proven")
    test.assertEqual(1, #bonnie.told)
    test.assertEqual(addon.RequestEngine.REASON_NOT_PROVEN, bonnie.told[1].reason)
end)

test.test("a split applies when requested from a character on the same account", function()
    local addon = load()
    local net = newNet()
    local hammer = join(net, addon, HAMMER, { own = ACCOUNT })
    local wrench = join(net, addon, WRENCH, { own = ACCOUNT })
    local bonnie = join(net, addon, BONNIE, { own = { BONNIE } })
    local officer = join(net, addon, OFFICER)
    officer.sync:Send({ officer.store:Write("belongs", WRENCH, HAMMER, OFFICER, net.time) })
    local index
    for index = 1, #net.nodes do
        net.nodes[index].sync:Start()
    end
    run(net, 200)

    bonnie.ask("split", WRENCH, "")
    run(net, 10)
    test.assertEqual(HAMMER, officer.store:Value("belongs", WRENCH), "not from another account")
    test.assertEqual(addon.RequestEngine.REASON_NOT_PROVEN, bonnie.told[1].reason)

    local request = hammer.ask("split", WRENCH, "")
    run(net, 10)
    test.assertEqual(WRENCH .. "#" .. request.t, officer.store:Value("belongs", WRENCH))
    test.assertEqual(WRENCH, mainOf(officer, WRENCH))
    test.assertEqual(WRENCH, mainOf(wrench, WRENCH))
end)

test.test("an account whose characters haven't all listed each other yet isn't two accounts", function()
    local addon = load()
    local store = addon.CardStore.Create({})
    local function mates(key, list)
        store:Merge({ k = "mates", s = key, v = list, t = NOW, a = key, g = NOW })
    end
    -- Logged in on Hammer, Wrench, Hammer again, then Bonnie: Bonnie's card
    -- lists all three, Hammer's and Wrench's not Bonnie yet.
    mates(HAMMER, HAMMER .. "," .. WRENCH)
    mates(WRENCH, HAMMER .. "," .. WRENCH)
    mates(BONNIE, HAMMER .. "," .. WRENCH .. "," .. BONNIE)

    test.assertFalse(addon.RequestEngine.ClaimedTwice(store, WRENCH))
    test.assertTrue(addon.RequestEngine.SameAccount(store, WRENCH, HAMMER))

    -- A second account listing Wrench, with no listing joining it to these,
    -- is two accounts.
    mates(OFFICER, OFFICER .. "," .. WRENCH)
    test.assertTrue(addon.RequestEngine.ClaimedTwice(store, WRENCH))
end)

test.test("a character two accounts claim is flagged for an officer and nothing is applied", function()
    local addon = load()
    local net = newNet()
    local hammer = join(net, addon, HAMMER, { own = ACCOUNT })
    local wrench = join(net, addon, WRENCH, { own = ACCOUNT })
    -- Wrench was handed over: Bonnie's account lists it too.
    local bonnie = join(net, addon, BONNIE, { own = { BONNIE, WRENCH } })
    local officer = join(net, addon, OFFICER)
    local index
    for index = 1, #net.nodes do
        net.nodes[index].sync:Start()
    end
    run(net, 200)
    test.assertTrue(addon.RequestEngine.ClaimedTwice(officer.store, WRENCH))

    wrench.ask("link", WRENCH, HAMMER)
    run(net, 10)

    test.assertEqual(nil, officer.store:Get("belongs", WRENCH))
    test.assertEqual(addon.RequestEngine.REASON_CLAIMED_TWICE, wrench.told[1].reason)
end)

test.test("a fresh install keeps the guild's existing account-mates card valid", function()
    local addon = load()
    local net = newNet()
    local officer = join(net, addon, OFFICER)
    -- From an earlier install: Wrench vouched for Hammer.
    officer.store:Merge({ k = "mates", s = WRENCH, v = HAMMER .. "," .. WRENCH, t = NOW - 500, a = WRENCH,
        g = NOW - 500 })
    officer.store:Merge({ k = "mates", s = HAMMER, v = HAMMER .. "," .. WRENCH, t = NOW - 500, a = HAMMER,
        g = NOW - 500 })
    -- Reinstalled: this install has only met Wrench.
    local wrench = join(net, addon, WRENCH, { own = { WRENCH } })

    wrench.sync:Start()
    run(net, 200)

    test.assertEqual(HAMMER .. "," .. WRENCH, wrench.store:Value("mates", WRENCH), "still vouches for Hammer")
    test.assertEqual(NOW - 500, officer.store:Get("mates", WRENCH).t, "nothing needed rewriting")
    wrench.ask("link", WRENCH, HAMMER)
    officer.sync:Start()
    run(net, 200)
    test.assertEqual(HAMMER, officer.store:Value("belongs", WRENCH))
end)

-- Adoption ------------------------------------------------------------------------------

-- Runs `callback` with `key`'s rank changed, putting it back after.
local function withRank(key, rank, callback)
    local was = RANKS[key]
    RANKS[key] = rank
    local ok, problem = pcall(callback)
    RANKS[key] = was
    if not ok then
        error(problem, 0)
    end
end

test.test("after a demotion, a current officer re-signs the former officer's cards, and a fresh install accepts them",
    function()
        local addon = load()
        local net = newNet()
        local officer = join(net, addon, OFFICER)
        local leader = join(net, addon, GM)
        local member = join(net, addon, HAMMER)
        local alias = officer.store:Write("alias", WRENCH, "Sparky", OFFICER, net.time)
        local link = officer.store:Write("belongs", BONNIE, HAMMER, OFFICER, net.time)
        officer.sync:Send({ alias, link })
        run(net, 2)

        withRank(OFFICER, 3, function()
            leader.sync:Start()
            run(net, 150)

            local adopted = leader.store:Get("alias", WRENCH)
            test.assertEqual("Sparky", adopted.v)
            test.assertEqual(alias.t, adopted.t, "the value time stays")
            test.assertEqual(GM, adopted.a)
            test.assertEqual(OFFICER, adopted.d, "recorded as adopted")
            test.assertEqual(GM, member.store:Get("alias", WRENCH).a, "it replaced the old signature everywhere")

            local fresh = join(net, addon, BONNIE)
            fresh.sync:Start()
            run(net, 300)
            test.assertEqual("Sparky", fresh.store:Value("alias", WRENCH))
            test.assertEqual(HAMMER, fresh.store:Value("belongs", BONNIE))
            test.assertEqual(cardsOf(leader), cardsOf(fresh))
        end)
    end)

test.test("adopted cards never replace a newer real edit", function()
    local addon = load()
    local net = newNet()
    local leader = join(net, addon, GM)
    local old = { k = "alias", s = WRENCH, v = "Old", t = NOW - 100, a = OFFICER, g = NOW - 100 }
    leader.store:Merge(old)
    local newer = { k = "alias", s = WRENCH, v = "Newer", t = NOW - 50, a = HAMMER .. "x", g = NOW - 50 }

    withRank(OFFICER, 3, function()
        local adopted = leader.rules:Adopt(leader.store, GM, net.time)
        test.assertEqual(1, #adopted)
        -- Elsewhere, a newer real edit was held all along.
        local other = addon.CardStore.Create({})
        other:Merge(newer)
        test.assertFalse(other:Merge(adopted[1]), "the adoption loses to the newer edit")
        test.assertEqual("Newer", other:Value("alias", WRENCH))
    end)
end)

test.test("an officer restored to rank adopts back their own card that a former officer adopted", function()
    local addon = load()
    local officers = { [GM] = true }
    local rules = addon.CardRules.Create({
        isOfficer = function(key)
            return officers[key] == true
        end,
        now = function()
            return NOW
        end,
    })
    -- Bonnie adopted the guild master's card, then lost her rank.
    local store = addon.CardStore.Create({})
    store:Merge({ k = "alias", s = WRENCH, v = "Sparky", t = NOW - 100, a = BONNIE, g = NOW - 50, d = GM })

    local back = rules:Adopt(store, GM, NOW)[1]

    test.assertTrue(back ~= nil, "adopted back")
    test.assertEqual(GM, store:Get("alias", WRENCH).a)
    test.assertEqual(NOW - 100, store:Get("alias", WRENCH).t, "the value time stays")
    -- A fresh install accepts it.
    local fresh = addon.CardStore.Create({})
    test.assertTrue(fresh:Merge(back))
    test.assertEqual("Sparky", fresh:Value("alias", WRENCH))
end)

test.test("two officers adopting the same card settle on the same result", function()
    local addon = load()
    local card = { k = "alias", s = WRENCH, v = "Sparky", t = NOW - 100, a = OFFICER, g = NOW - 100 }
    local rules = addon.CardRules.Create({
        isOfficer = function(key)
            return key == GM or key == BONNIE
        end,
        now = function()
            return NOW
        end,
    })
    local first, second = addon.CardStore.Create({}), addon.CardStore.Create({})
    first:Merge(card)
    second:Merge(card)

    local byLeader = rules:Adopt(first, GM, NOW)[1]
    local byBonnie = rules:Adopt(second, BONNIE, NOW)[1]
    first:Merge(byBonnie)
    second:Merge(byLeader)

    test.assertEqual(first:Get("alias", WRENCH).a, second:Get("alias", WRENCH).a)
    test.assertEqual("Sparky", first:Value("alias", WRENCH))
    test.assertEqual(NOW - 100, first:Get("alias", WRENCH).t)
    -- The original never beats either adoption.
    test.assertFalse(first:Merge(card))
end)

test.test("a guild whose only officers left has no live officer cards; one with officers does", function()
    local addon = load()
    local net = newNet()
    local node = join(net, addon, HAMMER)
    -- Only the officer's card: no origin signed by the guild master.
    node.partition:GetCards().origin = nil
    node.store:Merge({ k = "alias", s = WRENCH, v = "Sparky", t = NOW - 100, a = OFFICER, g = NOW - 100 })

    test.assertTrue(node.rules:HasLiveOfficerCards(node.store))
    withRank(OFFICER, 3, function()
        test.assertFalse(node.rules:HasLiveOfficerCards(node.store))
        test.assertEqual(1, #node.rules:Orphans(node.store))
    end)
end)

-- A store of many officer-signed cards across a few ranks, as an add-on
-- holds after a big guild's sync.
local function bigStore(addon, count)
    local store = addon.CardStore.Create({})
    local signers = { GM, OFFICER, HAMMER, BONNIE }
    local index
    for index = 1, count do
        store:Merge({ k = "alias", s = "char" .. index .. "-area52", v = "A" .. index, t = NOW - 100, a = signers[index % 4 + 1],
            g = NOW - 100 })
    end
    return store
end

test.test("the orphan check reads held entries without copying and steps within the budget, same orphans", function()
    local addon = load()
    local store = bigStore(addon, 500)
    local isOfficer = function(key)
        return key == GM or key == OFFICER
    end
    local rules = addon.CardRules.Create({ isOfficer = isOfficer, now = function() return NOW end })
    local plain = rules:Orphans(store)

    -- No card may be copied by the check.
    local eachCalls = 0
    local realEach = store.Each
    store.Each = function(self, ...)
        eachCalls = eachCalls + 1
        return realEach(self, ...)
    end
    local counts = {}
    local yields = 0
    local perf = {
        Bump = function(name, amount)
            counts[name] = (counts[name] or 0) + (amount or 1)
        end,
        Max = function(name, value)
            counts[name] = math.max(counts[name] or 0, value)
        end,
    }
    local steppedOrphans
    local job = coroutine.create(function()
        steppedOrphans = rules:Orphans(store, {
            checkpoint = function()
                coroutine.yield()
                yields = yields + 1
                return true
            end,
            nowMs = function()
                return 0
            end,
            perf = perf,
        })
    end)
    while coroutine.status(job) ~= "dead" do
        local ok, problem = coroutine.resume(job)
        test.assertTrue(ok, tostring(problem))
    end

    test.assertEqual(0, eachCalls, "no card copied")
    test.assertTrue(yields > 3, "spread over several steps")
    test.assertEqual(yields + 1, counts.orphanSteps)
    test.assertEqual(1, counts.orphanPasses)
    test.assertEqual(#plain, #steppedOrphans)
    test.assertEqual(250, #plain)
    local index
    for index = 1, #plain do
        test.assertEqual(plain[index].s, steppedOrphans[index].s)
    end
    -- Only adopted orphans are copied, and adoption's result is the same.
    local adopted = rules:Adopt(store, GM, NOW)
    test.assertEqual(250, #adopted)
    test.assertEqual(0, #rules:Orphans(store))
    test.assertEqual(0, eachCalls)
end)

test.test("a card removed or replaced while the stepped orphan check waits isn't adopted", function()
    local addon = load()
    local store = bigStore(addon, 500)
    local isOfficer = function(key)
        return key == GM or key == OFFICER
    end
    local rules = addon.CardRules.Create({ isOfficer = isOfficer, now = function() return NOW end })
    local orphanSubjects = {}
    local _, entry
    for _, entry in ipairs(rules:Orphans(store)) do
        table.insert(orphanSubjects, entry.s)
    end
    local removed, replaced = orphanSubjects[1], orphanSubjects[2]
    local touched = false
    local adopted
    local job = coroutine.create(function()
        adopted = rules:Adopt(store, GM, NOW, {
            checkpoint = function()
                -- Guild Log compaction (or a newer card) lands mid-check.
                if not touched then
                    touched = true
                    store:Remove("alias", removed)
                    store:Merge({ k = "alias", s = replaced, v = "newer", t = NOW, a = HAMMER, g = NOW })
                end
                coroutine.yield()
                return true
            end,
        })
    end)
    while coroutine.status(job) ~= "dead" do
        local ok, problem = coroutine.resume(job)
        test.assertTrue(ok, tostring(problem))
    end
    test.assertTrue(touched)
    test.assertEqual(248, #adopted)
    test.assertEqual(nil, store:Get("alias", removed))
    test.assertEqual("newer", store:Value("alias", replaced))
    test.assertEqual(HAMMER, store:Get("alias", replaced).a)
    for _, entry in ipairs(adopted) do
        test.assertTrue(entry.s ~= removed and entry.s ~= replaced)
    end
end)

test.test("the live-officer check stops at the first live card and honors a pass's officer answer", function()
    local addon = load()
    local store = bigStore(addon, 200)
    local rules = addon.CardRules.Create({ isOfficer = function() return false end })
    test.assertFalse(rules:HasLiveOfficerCards(store))
    local asked = {}
    test.assertTrue(rules:HasLiveOfficerCards(store, {
        isOfficer = function(key)
            asked[key] = (asked[key] or 0) + 1
            return key == BONNIE
        end,
    }))
    -- The officer answer is worked out once per signer in a pass.
    local key, count
    for key, count in pairs(asked) do
        test.assertEqual(1, count, key)
    end
end)

test.test("a card signed by a rank the new officer rule no longer counts is an orphan and is re-signed", function()
    local addon = test.newAddon("Core/CardStore.lua", "Core/CardRules.lua", "Core/OfficerAuthority.lua")
    -- Rank 1 viewed officer notes (an officer under v1.4.0) but doesn't listen to officer chat.
    local flags = { [0] = {}, [1] = { view = true, listen = false, speak = true } }
    local authority = addon.OfficerAuthority.Create({
        rankOf = function(key)
            return RANKS[key]
        end,
        rankFlags = function(rank)
            return flags[rank]
        end,
    })
    local rules = addon.CardRules.Create({
        isOfficer = function(key)
            return authority:IsOfficer(key)
        end,
        now = function()
            return NOW
        end,
    })
    local store = addon.CardStore.Create({})
    store:Merge({ k = "alias", s = WRENCH, v = "Sparky", t = NOW - 100, a = OFFICER, g = NOW - 100 })

    local orphans = rules:Orphans(store)
    test.assertEqual(1, #orphans)
    test.assertFalse(rules:HasLiveOfficerCards(store))

    -- The guild master's add-on (rank 0) re-signs it, keeping value and time.
    local adopted = rules:Adopt(store, GM, NOW)
    test.assertEqual(1, #adopted)
    test.assertEqual(GM, store:Get("alias", WRENCH).a)
    test.assertEqual(OFFICER, store:Get("alias", WRENCH).d)
    test.assertEqual("Sparky", store:Value("alias", WRENCH))
    test.assertEqual(NOW - 100, store:Get("alias", WRENCH).t)
    test.assertEqual(0, #rules:Orphans(store))
    test.assertTrue(rules:HasLiveOfficerCards(store))
end)

test.test("convergence: a demotion, adoption and a fresh install afterwards always converge", function()
    local addon = load()
    local seedNumber
    for seedNumber = 1, 8 do
        math.randomseed(seedNumber)
        local net = newNet({ drop = 0.05, repeats = 0.1 })
        local leader = join(net, addon, GM)
        local officer = join(net, addon, OFFICER)
        local members = { join(net, addon, HAMMER), join(net, addon, WRENCH) }
        local index
        for index = 1, #net.nodes do
            net.nodes[index].sync:Start()
        end
        local step
        for step = 1, 20 do
            local writer = math.random(2) == 1 and officer or leader
            local subject = "player" .. math.random(8)
            writer.sync:Send({ writer.store:Write("alias", subject, "Alias " .. math.random(9), writer.key, net.time) })
            run(net, math.random(1, 10))
        end
        -- Everyone has caught up before the demotion: an adopter can only
        -- re-sign what it holds, since it refuses a former officer's card
        -- that reaches it afterwards.
        net.drop, net.repeats = 0, 0
        for index = 1, #net.nodes do
            relog(net.nodes[index])
            run(net, 70)
        end
        withRank(OFFICER, 3, function()
            -- Everyone sees the demotion; the guild master logs in again.
            relog(leader)
            run(net, 150)
            local fresh = join(net, addon, BONNIE)
            fresh.sync:Start()
            net.drop, net.repeats = 0, 0
            for index = 1, #net.nodes do
                relog(net.nodes[index])
                run(net, 70)
            end
            run(net, 200)
            -- Everyone but the demoted officer: a card it wrote that never
            -- reached anyone before the demotion stays on its own add-on,
            -- since nobody else accepts it now.
            for index = 2, #net.nodes do
                if net.nodes[index] ~= officer then
                    test.assertEqual(cardsOf(leader), cardsOf(net.nodes[index]),
                        "seed " .. seedNumber .. ": " .. net.nodes[index].key)
                end
            end
            test.assertEqual(0, #fresh.rules:Orphans(fresh.store), "seed " .. seedNumber .. ": nothing orphaned")
            local count = 0
            leader.store:Each("alias", function()
                count = count + 1
            end)
            local freshCount = 0
            fresh.store:Each("alias", function()
                freshCount = freshCount + 1
            end)
            test.assertEqual(count, freshCount, "seed " .. seedNumber .. ": the fresh install took every alias")
        end)
    end
end)

-- Rank requirements and settings on cards ----------------------------------------------------

test.test("a settings record packs into a card and comes back exactly", function()
    local addon = load()
    local record = { t = "item", id = "a1", rank = 3, label = "Raid twice: ICC & more", kind = "check",
        position = 2, at = NOW, by = OFFICER }

    local card = addon.RankRequirements.CardFor(record)
    test.assertEqual("rankreq", card.k)
    test.assertEqual("item:a1", card.s)
    test.assertEqual(NOW, card.t)
    test.assertEqual(OFFICER, card.a)
    local back = addon.RankRequirements.RecordOf(card)
    local key, value
    for key, value in pairs(record) do
        test.assertEqual(value, back[key], key)
    end
    test.assertEqual(nil, addon.RankRequirements.RecordOf({ k = "rankreq", s = "item:other", v = card.v, t = NOW,
        a = OFFICER, g = NOW }), "the subject must match the record")
    test.assertEqual(nil, addon.SettingCards.Unpack("nonsense"))
end)

-- `node`'s rank requirements, made from the cards it holds.
local function requirementsOf(addon, node)
    local requirements = addon.RankRequirements.Create({}, { isOfficer = function()
        return true
    end })
    node.store:Each("rankreq", function(card)
        requirements:Apply(addon.RankRequirements.RecordOf(card), true)
    end)
    return requirements
end

test.test("requirements travel as officer cards, pass from member to member, and survive their officer leaving",
    function()
        local addon = load()
        local net = newNet()
        local officer = join(net, addon, OFFICER)
        local leader = join(net, addon, GM)
        local hammer = join(net, addon, HAMMER)
        local saved = {}
        local requirements = addon.RankRequirements.Create(saved, { isOfficer = function(key)
            return RANKS[key] ~= nil and RANKS[key] <= 1
        end })
        local records = requirements:Add(3, "Raid twice", "check", "Member", OFFICER, net.time)
        local snooze = requirements:SetSnoozeDays(3, 14, OFFICER, net.time)
        local cards = {}
        local index
        for index = 1, #records do
            table.insert(cards, addon.RankRequirements.CardFor(records[index]))
        end
        for index = 1, #snooze do
            table.insert(cards, addon.RankRequirements.CardFor(snooze[index]))
        end
        for index = 1, #cards do
            officer.store:Merge(cards[index])
        end
        officer.sync:Send(cards)
        run(net, 2)
        test.assertEqual("Raid twice", requirementsOf(addon, hammer):Items(3)[1].label, "live")
        test.assertEqual(14, requirementsOf(addon, hammer):SnoozeDays(3))

        -- No officer online: one member passes them to another.
        officer.online, leader.online = false, false
        local wrench = join(net, addon, WRENCH)
        wrench.sync:Start()
        run(net, 300)
        test.assertEqual("Raid twice", requirementsOf(addon, wrench):Items(3)[1].label, "through catch-up")

        -- The officer leaves; the guild master adopts, and a fresh install takes them.
        leader.online = true
        withRank(OFFICER, nil, function()
            relog(leader)
            run(net, 150)
            local fresh = join(net, addon, BONNIE)
            fresh.sync:Start()
            run(net, 300)
            test.assertEqual("Raid twice", requirementsOf(addon, fresh):Items(3)[1].label)
            test.assertEqual(14, requirementsOf(addon, fresh):SnoozeDays(3))
            test.assertEqual(OFFICER, requirementsOf(addon, fresh):Items(3)[1].by, "still the officer who set it")
        end)
    end)

test.test("a deleted requirement stays deleted everywhere", function()
    local addon = load()
    local net = newNet()
    local officer = join(net, addon, OFFICER)
    local hammer = join(net, addon, HAMMER)
    local requirements = addon.RankRequirements.Create({}, { isOfficer = function()
        return true
    end })
    local added = requirements:Add(3, "Raid twice", "check", "Member", OFFICER, net.time)
    local item
    local index
    for index = 1, #added do
        if added[index].t == "item" then
            item = added[index]
        end
    end
    local original = addon.RankRequirements.CardFor(item)
    local deleted = requirements:Delete(item.id, OFFICER, net.time + 5)
    local tombstone = addon.RankRequirements.CardFor(deleted[1])
    officer.store:Merge(tombstone)
    officer.sync:Send({ tombstone })
    run(net, 2)

    -- The older card arrives late; it doesn't bring the item back.
    hammer.sync:Receive({ v = 2, t = "cards", c = { original } }, OFFICER)
    run(net, 2)
    test.assertEqual(0, #requirementsOf(addon, hammer):Items(3))
    local fresh = join(net, addon, WRENCH)
    fresh.sync:Start()
    run(net, 300)
    test.assertEqual(0, #requirementsOf(addon, fresh):Items(3))
end)

test.test("guild ad and Welcome mail settings survive the officer who set them leaving", function()
    local addon = load()
    local net = newNet()
    local officer = join(net, addon, OFFICER)
    local leader = join(net, addon, GM)
    local card = addon.SettingCards.ToCard("setting", "recruit:guildAd",
        { value = "Knights recruit!", at = net.time, by = OFFICER })
    officer.store:Merge(card)
    officer.sync:Send({ card })
    run(net, 2)
    test.assertTrue(leader.store:Get("setting", "recruit:guildAd") ~= nil)

    withRank(OFFICER, nil, function()
        relog(leader)
        run(net, 150)
        local fresh = join(net, addon, BONNIE)
        fresh.sync:Start()
        run(net, 300)
        local held = fresh.store:Get("setting", "recruit:guildAd")
        test.assertEqual(GM, held.a, "adopted")
        local record = addon.SettingCards.FromCard(held)
        test.assertEqual("Knights recruit!", record.value)
        test.assertEqual(OFFICER, record.by, "still the officer who set it")
    end)
end)

-- Membership dates on cards ---------------------------------------------------------------

local function dateCard(addon, kind, character, fields)
    local fact = { kind = kind, character = character, time = fields.time, source = fields.source,
        tolerance = fields.tolerance, rank = fields.rank, promoter = fields.promoter,
        at = fields.at or NOW, by = fields.by or OFFICER }
    return addon.MembershipDates.CardFor(fact)
end

test.test("each date kind settles by its own rule", function()
    local addon = load()
    local store = addon.CardStore.Create({})
    local DAY = 86400

    -- Joined: a logged join beats another officer's first-seen one, whatever
    -- their stamps; an officer's date beats a log's.
    store:Merge(dateCard(addon, "joined", WRENCH, { time = NOW - 10 * DAY, source = "log", at = NOW - 5 }))
    -- (Seen an hour after the logged join: the same join.)
    store:Merge(dateCard(addon, "joined", WRENCH, { time = NOW - 10 * DAY + 3600, source = "first-seen",
        at = NOW + 50, by = GM }))
    test.assertEqual("log", settled(addon, store, "joined", WRENCH).source, "first seen never beats a logged join")
    store:Merge(dateCard(addon, "joined", WRENCH, { time = NOW - 12 * DAY, source = "officer", at = NOW + 60,
        by = BONNIE }))
    test.assertEqual("officer", settled(addon, store, "joined", WRENCH).source)
    -- One officer's newer record replaces their older one.
    store:Merge(dateCard(addon, "joined", WRENCH, { time = NOW - 11 * DAY, source = "officer", at = NOW + 70,
        by = BONNIE }))
    test.assertEqual(NOW - 11 * DAY, settled(addon, store, "joined", WRENCH).time)

    -- Tracking: the earliest mark wins, even signed earlier.
    store:Merge(dateCard(addon, "tracking", OFFICER, { time = NOW - 100, at = NOW }))
    store:Merge(dateCard(addon, "tracking", GM, { time = NOW - 200, at = NOW - 50, by = GM }))
    test.assertEqual(NOW - 200, settled(addon, store, "tracking", OFFICER).time)

    -- Rank since: a newer rank's date wins.
    store:Merge(dateCard(addon, "rankSince", WRENCH, { time = NOW - 5 * DAY, source = "seen", rank = 4 }))
    store:Merge(dateCard(addon, "rankSince", WRENCH, { time = NOW - DAY, source = "log", rank = 3, at = NOW - 100,
        by = GM }))
    test.assertEqual(3, settled(addon, store, "rankSince", WRENCH).rank)
end)

test.test("date cards merged in any order settle on the same dates", function()
    local addon = load()
    local DAY = 86400
    local cards = {
        dateCard(addon, "joined", WRENCH, { time = NOW - 10 * DAY, source = "log", at = NOW - 5 }),
        dateCard(addon, "joined", WRENCH, { time = NOW - 9 * DAY, source = "first-seen", at = NOW + 50 }),
        dateCard(addon, "joined", WRENCH, { time = NOW - 12 * DAY, source = "officer", at = NOW, by = BONNIE }),
        dateCard(addon, "joined", WRENCH, { time = NOW - DAY, source = "live", at = NOW + 20, by = GM }),
        dateCard(addon, "addonSeen", WRENCH, { time = NOW - 30, source = "heard", at = NOW - 30 }),
        dateCard(addon, "addonSeen", WRENCH, { time = NOW - 10, source = "heard", at = NOW - 10, by = GM }),
        dateCard(addon, "tracking", OFFICER, { time = NOW - 100, at = NOW }),
        dateCard(addon, "tracking", GM, { time = NOW - 200, at = NOW - 50, by = GM }),
        dateCard(addon, "rankSince", WRENCH, { time = NOW - 5 * DAY, source = "seen", rank = 4 }),
        dateCard(addon, "rankSince", WRENCH, { time = NOW - DAY, source = "log", rank = 3, at = NOW - 100, by = GM }),
        dateCard(addon, "lastPromotion", WRENCH, { time = NOW - DAY, source = "log", rank = 3, promoter = GM }),
    }
    local kinds = { "joined", "addonSeen", "tracking", "rankSince", "lastPromotion" }
    local expected
    local seedNumber
    for seedNumber = 1, 30 do
        math.randomseed(seedNumber)
        local store = addon.CardStore.Create({})
        local order = {}
        local index
        for index = 1, #cards do
            table.insert(order, math.random(#order + 1), cards[index])
        end
        for index = 1, #order do
            store:Merge(copy(order[index]))
            if math.random(3) == 1 then
                store:Merge(copy(order[math.random(index)]))
            end
        end
        local parts = {}
        for index = 1, #kinds do
            local winner = settled(addon, store, kinds[index], WRENCH)
            table.insert(parts, kinds[index] .. "=" .. tostring(winner.time) .. "/" .. tostring(winner.source)
                .. "/" .. winner.by)
        end
        local result = table.concat(parts, "\n")
        expected = expected or result
        test.assertEqual(expected, result, "seed " .. seedNumber)
    end
end)

test.test("each date's officer cards, found by its group, settle as walking every date card does", function()
    local addon = load()
    local DAY = 86400
    local data = {}
    local store = addon.CardStore.Create(data)
    local officers = { OFFICER, GM, BONNIE }
    local kinds = { "joined", "addonSeen", "rankSince", "lastPromotion" }
    local sources = { joined = "officer", addonSeen = "heard", rankSince = "log", lastPromotion = "log" }
    local characters = { WRENCH, "hammer-area52", "nail-area52" }
    -- Several officers' cards for each date, and a mark from each.
    local function seedAll(offset)
        local o, k, c
        for o = 1, #officers do
            store:Merge(dateCard(addon, "tracking", officers[o], { time = NOW - 100 * o + offset, at = NOW + offset,
                by = officers[o] }))
            for k = 1, #kinds do
                for c = 1, #characters do
                    store:Merge(dateCard(addon, kinds[k], characters[c], {
                        time = NOW - (o + c + k) * DAY + offset,
                        source = o == 2 and kinds[k] == "joined" and "log" or sources[kinds[k]],
                        rank = kinds[k] ~= "addonSeen" and kinds[k] ~= "joined" and 3 + (o % 2) or nil,
                        promoter = kinds[k] == "lastPromotion" and officers[o] or nil,
                        at = NOW + 10 * o + offset, by = officers[o],
                    }))
                end
            end
        end
    end
    local function same()
        local k, c
        local function check(kind, character)
            local walked = settled(addon, store, kind, character)
            test.assertTrue(walked ~= nil, kind .. " " .. character .. " settles")
            local grouped = addon.MembershipDates.Settle(addon.MembershipDates.FactsFor(
                addon.CardStore.Create(data), addon.MembershipDates.DateSubject(kind, character)))
            test.assertEqual(addon.MembershipDates.CardFor(walked).v, addon.MembershipDates.CardFor(grouped).v,
                kind .. " " .. character)
            test.assertEqual(walked.by, grouped.by)
        end
        check("tracking", OFFICER)
        for k = 1, #kinds do
            for c = 1, #characters do
                check(kinds[k], characters[c])
            end
        end
    end
    seedAll(0)
    -- A tracking mark under any middle part is still the guild's: here the
    -- earliest, so it's the one that settles.
    store:Merge(addon.SettingCards.ToCard("date", "tracking:x:anvil-area52", { time = NOW - 1000, at = NOW,
        by = "anvil-area52" }))
    test.assertEqual("anvil-area52", settled(addon, store, "tracking", OFFICER).by)
    same()
    -- Officers' newer records replace their older ones.
    seedAll(1000)
    same()
    test.assertEqual(#officers, #addon.MembershipDates.FactsFor(store, "joined:" .. WRENCH),
        "one card per officer")
end)

test.test("membership dates travel as cards, live and through catch-up", function()
    local addon = load()
    local net = newNet()
    local officer = join(net, addon, OFFICER)
    local member = join(net, addon, HAMMER)
    local joined = dateCard(addon, "joined", WRENCH, { time = NOW - 86400, source = "log", at = net.time })
    officer.store:Merge(joined)
    officer.sync:Send({ joined })
    run(net, 2)
    test.assertEqual(joined.v, member.store:Value("date", joined.s))

    local fresh = join(net, addon, BONNIE)
    fresh.sync:Start()
    run(net, 300)
    local fact = settled(addon, fresh.store, "joined", WRENCH)
    test.assertEqual(NOW - 86400, fact.time)
    test.assertEqual(OFFICER, fact.by)
end)

test.test("an add-on takes the officers' settled date unless its own scan's date beats it", function()
    local addon = load()
    local saved = {}
    local dates = addon.MembershipDates.Create(saved, { isOfficer = function()
        return true
    end })
    -- This add-on's own (unstamped) first-seen date.
    dates:Offer(WRENCH, "joined", { time = NOW - 3600, source = "first-seen" })

    local logged = { kind = "joined", character = WRENCH, time = NOW - 3 * 3600, source = "log", at = NOW,
        by = OFFICER }
    test.assertTrue(dates:Settled(logged))
    test.assertEqual("log", dates:Joined(WRENCH).source)
    test.assertFalse(dates:Settled(logged), "nothing new the second time")
    -- Another officer's date replaces the first officer's when it settles so.
    local set = { kind = "joined", character = WRENCH, time = NOW - 10 * 86400, source = "officer", at = NOW + 5,
        by = GM }
    test.assertTrue(dates:Settled(set))
    test.assertEqual(NOW - 10 * 86400, dates:Joined(WRENCH).time)
end)

-- Officers' eyes only ----------------------------------------------------------------------

test.test("officer-only cards go only to the officer channel, and only officers' add-ons keep them", function()
    local addon = load()
    local net = newNet()
    local officer = join(net, addon, OFFICER)
    local officerSent = {}
    officer.sync.sendOfficers = function(message)
        table.insert(officerSent, copy(message))
    end
    local member = join(net, addon, HAMMER)
    local leader = join(net, addon, GM)
    leader.sync.selfIsOfficer = function()
        return true
    end
    local tick = addon.SettingCards.ToCard("tick", "tick:" .. WRENCH .. ":item1",
        { t = "tick", character = WRENCH, rank = 3, item = "item1", ticked = true, at = NOW, by = OFFICER })
    local alias = officer.store:Write("alias", WRENCH, "Sparky", OFFICER, NOW)

    officer.sync:Send({ tick, alias })
    test.assertEqual(1, #officerSent, "the tick went to the officers")
    test.assertEqual("tick", officerSent[1].c[1].k)
    test.assertEqual(1, #officer.sent, "the alias to the guild")
    test.assertEqual("alias", officer.sent[1].message.c[1].k)

    -- Heard on the guild channel, an officer-only card is ignored.
    leader.sync:Receive({ v = 2, t = "cards", c = { tick } }, OFFICER)
    run(net, 1)
    test.assertEqual(nil, leader.store:Get("tick", tick.s))
    -- On the officer channel: an officer keeps it, a member never does.
    leader.sync:Receive({ v = 2, t = "cards", c = { tick } }, OFFICER, true)
    member.sync:Receive({ v = 2, t = "cards", c = { tick } }, OFFICER, true)
    run(net, 1)
    test.assertTrue(leader.store:Get("tick", tick.s) ~= nil)
    test.assertEqual(nil, member.store:Get("tick", tick.s))
end)

test.test("a conversation that carries some kinds sends, catches up on and merges only those", function()
    local addon = load()
    local store = addon.CardStore.Create({})
    local sent, onSend = {}, {}
    local rules = addon.CardRules.Create({
        isOfficer = function()
            return true
        end,
        now = function()
            return NOW
        end,
    })
    local sync = addon.CardSync.Create({
        comm = {
            Broadcast = function(_, message)
                table.insert(sent, message)
            end,
        },
        kinds = addon.CardRules.FellowshipKinds(),
        context = function()
            return store, rules
        end,
        onSend = function(cards, published)
            table.insert(onSend, { cards = cards, published = published })
        end,
    })
    local roles = { k = "roles", s = HAMMER, v = "tank", t = NOW, a = HAMMER, g = NOW }
    local setting = { k = "setting", s = "ad", v = "x", t = NOW, a = OFFICER, g = NOW }

    sync:Send({ roles, setting })
    test.assertEqual(1, #sent)
    test.assertEqual(1, #sent[1].c)
    test.assertEqual("roles", sent[1].c[1].k)
    test.assertEqual(1, #onSend[1].cards)
    test.assertFalse(onSend[1].published)

    local tiers = sync:Tiers()
    local index
    for index = 1, #tiers do
        test.assertFalse(addon.CardRules.IsOfficerTier(tiers[index]), "the officers' tier isn't carried")
    end
    test.assertFalse(sync:Carries("origin"))

    local accepted = sync:Merge({ roles, setting }, "Hammer-Area52")
    test.assertEqual(1, #accepted)
    test.assertEqual(nil, store:Get("setting", "ad"), "each guild's own settings never cross")
end)

test.test("the Fellowship's channel carries only requirements that name their guild", function()
    local addon = load()
    local store = addon.CardStore.Create({})
    local sent = {}
    local rules = addon.CardRules.Create({
        isOfficer = function()
            return true
        end,
        now = function()
            return NOW
        end,
    })
    local sync = addon.CardSync.Create({
        comm = {
            Broadcast = function(_, message)
                table.insert(sent, message)
            end,
        },
        kinds = addon.CardRules.FellowshipKinds(),
        carriesCard = addon.CardRules.CrossesFellowship,
        context = function()
            return store, rules
        end,
    })
    local Requirements = addon.RankRequirements
    local named = Requirements.CardFor({ t = "rank", rank = 3, name = "Member", at = NOW, by = OFFICER,
        guild = "Iron Vanguard" })
    local unnamed = Requirements.CardFor({ t = "rank", rank = 3, name = "Member", at = NOW, by = OFFICER })

    test.assertTrue(addon.CardRules.CrossesFellowship(named))
    test.assertFalse(addon.CardRules.CrossesFellowship(unnamed), "from before guilds linked: its guild's alone")
    sync:Send({ named, unnamed })
    test.assertEqual(1, #sent[1].c)
    test.assertEqual(named.s, sent[1].c[1].s)

    test.assertEqual(1, #sync:Merge({ named, unnamed }, "Hammer-Area52"))
    test.assertEqual(nil, store:Get("rankreq", unnamed.s))
    store:Merge(unnamed)
    test.assertEqual(1, #sync:TierCards(store, 4), "nor is it caught up on")
end)

-- `/agf perf` ---------------------------------------------------------------------------

test.test("perf counts each date message sent and heard, each merged batch, rebuild and checksum once", function()
    local addon = load()
    local counters = addon.PerfCounters
    local net = newNet()
    local officer = join(net, addon, OFFICER)
    local hammer = join(net, addon, HAMMER)
    local function counts()
        return { sent = counters.Get("dateMessagesSent"), heard = counters.Get("dateMessagesHeard"),
            batches = counters.Get("cardBatches"), rebuilds = counters.Get("rosterRebuilds"),
            checksums = counters.Get("checksums") }
    end

    -- Two dates in one message.
    local before = counts()
    local joined = dateCard(addon, "joined", HAMMER, { time = NOW - 86400, source = "log", at = net.time })
    local seen = dateCard(addon, "addonSeen", HAMMER, { time = NOW - 3600, source = "heard", at = net.time })
    officer.store:Merge(joined)
    officer.store:Merge(seen)
    officer.sync:Send({ joined, seen })
    run(net, 1)
    local after = counts()
    test.assertEqual(before.sent + 1, after.sent)
    test.assertEqual(before.heard + 1, after.heard)
    test.assertEqual(before.batches + 1, after.batches)
    test.assertEqual(before.rebuilds + 1, after.rebuilds)

    -- A message without dates counts as neither.
    officer.sync:Send({ officer.store:Write("alias", HAMMER, "Hammer", OFFICER, net.time) })
    run(net, 1)
    local alias = counts()
    test.assertEqual(after.sent, alias.sent)
    test.assertEqual(after.heard, alias.heard)
    test.assertEqual(after.batches + 1, alias.batches)

    -- Each checksum computed counts once.
    addon.CardDigest.Of(hammer.store:List({ "date" }))
    addon.CardDigest.Of({})
    test.assertEqual(alias.checksums + 2, counts().checksums)
end)

test.test("perf counts an announcement's checksums: one per tier announced", function()
    local addon = load()
    local net = newNet()
    local hammer = join(net, addon, HAMMER)
    local before = addon.PerfCounters.Get("checksums")

    hammer.sync:Announce(1)

    test.assertEqual(before + 1, addon.PerfCounters.Get("checksums"))
end)

test.test("exactly the kinds the roster projection reads affect the roster; every known kind is judged", function()
    local addon = load()
    local rules = addon.CardRules
    local affects = {
        belongs = true, main = true, alias = true, declared = true, origin = true, roles = true, discord = true,
        discordAlias = true, location = true, bio = true, request = true, receipt = true,
    }
    local others = {
        "date", "logentry", "tick", "setting", "welcomed", "rankreq", "mates", "dmember", "dfirst", "dseen",
        "dreset", "doffer", "dsplit", "fellowship", "member", "ranks",
    }
    local judged = {}
    local kind
    for kind in pairs(affects) do
        test.assertTrue(rules.AffectsRoster(kind), kind .. " affects the roster")
        judged[kind] = true
    end
    local index
    for index = 1, #others do
        test.assertFalse(rules.AffectsRoster(others[index]), others[index] .. " doesn't")
        judged[others[index]] = true
    end
    for kind in pairs(rules.KINDS) do
        test.assertTrue(judged[kind], kind .. " is judged here")
    end
    test.assertFalse(rules.AffectsRoster("unknown"))
end)

test.test("dates shared together go out as one batch, chunked when large, and settle as when sent one by one",
    function()
        local addon = load()
        local counters = addon.PerfCounters
        local net = newNet()
        local officer = join(net, addon, OFFICER)
        local hammer = join(net, addon, HAMMER)
        local single = join(net, addon, WRENCH)
        local DAY = 86400
        local function facts(at)
            return {
                dateCard(addon, "joined", HAMMER, { time = NOW - 10 * DAY, source = "log", at = at }),
                dateCard(addon, "rankSince", HAMMER, { time = NOW - 2 * DAY, source = "log", rank = 3, at = at }),
                dateCard(addon, "addonSeen", HAMMER, { time = NOW - 60, source = "heard", at = at }),
                dateCard(addon, "joined", BONNIE, { time = NOW - 5 * DAY, source = "first-seen", at = at }),
            }
        end

        -- One officer's batch, and the same facts one message each to a
        -- guildmate offline for the batch.
        single.online = false
        local cards = facts(net.time)
        local index
        for index = 1, #cards do
            officer.store:Merge(cards[index])
        end
        local sent, before = #officer.sent, counters.Get("dateMessagesSent")
        officer.sync:Share(cards)
        test.assertEqual(sent + 1, #officer.sent, "one message")
        test.assertEqual(4, #officer.sent[#officer.sent].message.c)
        test.assertEqual("NORMAL", officer.sent[#officer.sent].priority, "live")
        test.assertEqual(before + 1, counters.Get("dateMessagesSent"))
        run(net, 1)
        for index = 1, #cards do
            single.store:Merge(copy(cards[index]))
        end

        local checks = { { "joined", HAMMER }, { "rankSince", HAMMER }, { "addonSeen", HAMMER },
            { "joined", BONNIE } }
        for index = 1, #checks do
            local kind, character = checks[index][1], checks[index][2]
            local batched = settled(addon, hammer.store, kind, character)
            local oneByOne = settled(addon, single.store, kind, character)
            test.assertTrue(batched ~= nil, kind .. " settled")
            test.assertEqual(oneByOne.time, batched.time, kind .. " time")
            test.assertEqual(oneByOne.source, batched.source, kind .. " source")
        end

        -- More than a chunk's worth goes out in chunks, still one batch.
        local many = {}
        for index = 1, addon.CardSync.CHUNK + 5 do
            local card = dateCard(addon, "addonSeen", "member" .. index .. "-area52",
                { time = NOW - index, source = "heard", at = net.time })
            officer.store:Merge(card)
            table.insert(many, card)
        end
        sent, before = #officer.sent, counters.Get("dateMessagesSent")
        officer.sync:Share(many)
        test.assertEqual(sent + 2, #officer.sent, "two chunks")
        test.assertEqual(before + 1, counters.Get("dateMessagesSent"), "one batch")
        run(net, 2)
        test.assertEqual(#many, #hammer.store:List({ "date" }) - #cards, "every one heard")
    end)

-- Guild Log compaction -------------------------------------------------------------

-- `node` is an officer's add-on, reached on the officer channel too.
local function officerChannel(net, node)
    node.sync.selfIsOfficer = function()
        return true
    end
    node.sync.sendOfficers = function(message, live)
        local sent = copy(message)
        table.insert(node.sent, { message = sent, at = net.time, officer = true })
        local other
        for other = 1, #net.nodes do
            if net.nodes[other] ~= node then
                table.insert(net.flight, { to = net.nodes[other], from = node.key, message = sent, live = live,
                    officer = true })
            end
        end
        return true
    end
end

test.test("an add-on refusing Guild Log copies an older one keeps sending stops after its rounds", function()
    local addon = load()
    local net = newNet()
    local newer = join(net, addon, OFFICER)
    local older = join(net, addon, GM)
    officerChannel(net, newer)
    officerChannel(net, older)
    -- The newer add-on drops copies and refuses them; the older one doesn't.
    newer.rules = addon.CardRules.Create({
        isOfficer = function(key)
            return RANKS[key] ~= nil and RANKS[key] <= 1
        end,
        now = function()
            return net.time
        end,
        compacted = function(card)
            return addon.GuildLog.Compacted(newer.store, card)
        end,
    })
    local q = math.floor(NOW / 3600) * 3600 - 86400
    local entry = { type = "promote", character = WRENCH, actor = OFFICER, toRank = 2, at = q,
        tolerance = 7200, source = "log" }
    local kept = addon.GuildLog.CardFor(entry, OFFICER, NOW - 100)
    entry.at = q + 3600
    local copied = addon.GuildLog.CardFor(entry, GM, NOW - 50)
    newer.store:Merge(copy(kept))
    older.store:Merge(copy(kept))
    older.store:Merge(copy(copied))

    local function officerDigests(node)
        local count = 0
        local index
        for index = 1, #node.sent do
            local message = node.sent[index].message
            if message.t == addon.CardSync.TYPE_DIGEST and message.tier == addon.CardRules.OFFICER_TIER then
                count = count + 1
            end
        end
        return count
    end
    newer.sync:Start()
    older.sync:Start()
    run(net, 1800)
    test.assertEqual(nil, newer.store:Get("logentry", copied.s), "never kept")
    test.assertTrue(newer.sync.caughtUp, "the newer add-on finished")
    test.assertTrue(older.sync.caughtUp, "and so did the older one")
    test.assertTrue(officerDigests(newer) > 1, "the copy kept the officers' tier differing")
    test.assertTrue(officerDigests(newer) <= addon.CardSync.MAX_ROUNDS, "rounds: " .. officerDigests(newer))
    test.assertTrue(officerDigests(older) <= addon.CardSync.MAX_ROUNDS, "rounds: " .. officerDigests(older))
    -- And then quiet.
    local sentBefore = #newer.sent + #older.sent
    run(net, 1800)
    test.assertEqual(sentBefore, #newer.sent + #older.sent)
end)

-- Checksums from remembered hashes ----------------------------------------------------

test.test("checksums from the store's remembered hashes equal those of its cards, however they change", function()
    local addon = load()
    local digests = addon.CardDigest
    local store = addon.CardStore.Create({})
    local kinds = { "alias", "date", "logentry" }
    local function same(what)
        local expected = digests.Of(store:List(kinds))
        local remembered = digests.OfStore(store, kinds)
        test.assertEqual(table.concat(expected.piles, ","), table.concat(remembered.piles, ","), what)
        local sub
        for sub = 1, digests.PILES * digests.SUB_PILES do
            test.assertEqual(expected.subs[sub], remembered.subs[sub], what .. " sub " .. sub)
        end
    end
    same("an empty store")
    local index
    for index = 1, 60 do
        store:Write("alias", "player" .. index, "Alias " .. index, OFFICER, NOW + index)
    end
    store:Merge(dateCard(addon, "joined", WRENCH, { time = NOW - 86400, source = "log" }))
    same("after writes")
    -- Merges that replace held cards, and an adopted one.
    for index = 1, 20 do
        test.assertTrue(store:Merge({ k = "alias", s = "player" .. index, v = "New " .. index, t = NOW + 500,
            a = GM, g = NOW + 500 }))
    end
    test.assertTrue(store:Merge({ k = "alias", s = "player30", v = "Alias 30", t = NOW + 30, a = GM, g = NOW + 600,
        d = OFFICER }))
    same("after replacing merges")
    for index = 40, 50 do
        store:Remove("alias", "player" .. index)
    end
    same("after removals")
    -- A card the other kinds hold isn't counted.
    store:Write("bio", WRENCH, "Hi", WRENCH, NOW)
    same("with other kinds held")
end)

test.test("a second checksum of an unchanged tier reuses every card's hash", function()
    local addon = load()
    local store = addon.CardStore.Create({})
    local index
    for index = 1, 40 do
        store:Write("alias", "player" .. index, "Alias " .. index, OFFICER, NOW + index)
    end
    local hits = addon.PerfCounters.Get("checksumHits")
    addon.CardDigest.OfStore(store, { "alias" })
    test.assertEqual(hits, addon.PerfCounters.Get("checksumHits"), "the first pass hashes every card")
    addon.CardDigest.OfStore(store, { "alias" })
    test.assertEqual(hits + 40, addon.PerfCounters.Get("checksumHits"))
    -- One changed card is hashed again; the rest are reused.
    store:Write("alias", "player1", "Changed", OFFICER, NOW + 100)
    local yielded = 0
    addon.CardDigest.OfStore(store, { "alias" }, function()
        yielded = yielded + 1
    end)
    test.assertEqual(hits + 79, addon.PerfCounters.Get("checksumHits"))
    test.assertEqual(1, yielded, "yields for each card hashed")
end)

test.test("a checksum that pauses between cards hashes the cards held when it began, whatever's merged meanwhile", function()
    local addon = load()
    local store = addon.CardStore.Create({})
    local index
    for index = 1, 40 do
        store:Write("alias", "player" .. index, "Alias " .. index, OFFICER, NOW + index)
    end
    local before = addon.CardDigest.Of(store:List({ "alias" }))
    local added = false
    -- The first pause is when a sync message arrives and adds many cards.
    local digest = addon.CardDigest.OfStore(store, { "alias" }, function()
        if not added then
            added = true
            for index = 41, 400 do
                store:Write("alias", "player" .. index, "Alias " .. index, OFFICER, NOW + index)
            end
        end
    end)
    test.assertTrue(added, "cards were merged mid-checksum")
    test.assertEqual(table.concat(before.piles, ","), table.concat(digest.piles, ","))
end)

-- An officer's sync over `store`, refusing Guild Log copies as the add-on does.
local function logSync(addon, store)
    return addon.CardSync.Create({
        comm = { Broadcast = function()
            return true
        end },
        context = function()
            return store, addon.CardRules.Create({ isOfficer = function()
                return true
            end, now = function()
                return NOW
            end, compacted = function(heard, alongside)
                return addon.GuildLog.Compacted(store, heard, alongside)
            end })
        end,
        selfKey = function()
            return OFFICER
        end,
        selfIsOfficer = function()
            return true
        end,
        now = function()
            return NOW
        end,
        after = function()
            return false
        end,
    })
end

test.test("a Guild Log card judged a copy is judged again once the rest of its batch is in", function()
    local addon = load()
    local GuildLog = addon.GuildLog
    local store = addon.CardStore.Create({})
    local q = math.floor(NOW / 3600) * 3600 - 3 * 86400
    local function card(kind, at, source)
        return GuildLog.CardFor({ type = kind, character = "nail", name = "Nail", at = at, source = source,
            tolerance = source == "log" and 7200 or nil }, OFFICER, NOW)
    end
    -- Held already: Nail's rejoin, seen live.
    local rejoin = card("join", q + 7140, "live")
    test.assertTrue(store:Merge(rejoin))
    -- Heard: the first join and the leave, read from the game log. The join
    -- comes first (the older), while the rejoin seems to hold it all.
    local join, leave = card("join", q, "log"), card("leave", q + 3600, "log")
    local sync = logSync(addon, store)
    test.assertTrue(GuildLog.Compacted(store, join), "alone, the join reads as a copy of the rejoin")
    local accepted = sync:Merge({ leave, join }, GM, true)
    test.assertEqual(2, #accepted)
    test.assertTrue(store:Get("logentry", join.s) ~= nil, "the join is kept")
    test.assertTrue(store:Get("logentry", leave.s) ~= nil)
    test.assertEqual(0, GuildLog.CompactAll(store), "and nothing is compacted")
end)

test.test("Guild Log cards that each separate the other's copy are both kept", function()
    local addon = load()
    local GuildLog = addon.GuildLog
    local store = addon.CardStore.Create({})
    local q = math.floor(NOW / 3600) * 3600 - 3 * 86400
    local function card(kind, at, source)
        return GuildLog.CardFor({ type = kind, character = "nail", name = "Nail", at = at, source = source,
            tolerance = source == "log" and 7200 or nil }, OFFICER, NOW)
    end
    -- Held already: a leave and a rejoin of Nail's, seen live hours apart.
    test.assertTrue(store:Merge(card("leave", q, "live")))
    test.assertTrue(store:Merge(card("join", q + 3 * 3600, "live")))
    -- Heard: the join and leave between, read from the game log. Each reads
    -- as a copy of the held one alone; the other separates them.
    local join, leave = card("join", q + 3600, "log"), card("leave", q + 2 * 3600, "log")
    test.assertTrue(GuildLog.Compacted(store, join))
    test.assertTrue(GuildLog.Compacted(store, leave))
    local accepted = logSync(addon, store):Merge({ join, leave }, GM, true)
    test.assertEqual(2, #accepted)
    test.assertEqual(4, #store:List({ "logentry" }))
    test.assertEqual(0, GuildLog.CompactAll(store), "and nothing is compacted")
end)

test.test("a conversation that picks cards one by one keeps checksumming the cards it carries", function()
    local addon = load()
    local store = addon.CardStore.Create({})
    store:Write("alias", "player1", "Carried", OFFICER, NOW)
    store:Write("alias", "player2", "Left out", OFFICER, NOW)
    local announced
    local sync = addon.CardSync.Create({
        comm = {
            Broadcast = function(_, message)
                announced = announced or message
                return true
            end,
        },
        context = function()
            return store, addon.CardRules.Create({ isOfficer = function()
                return true
            end, now = function()
                return NOW
            end })
        end,
        selfKey = function()
            return OFFICER
        end,
        carriesCard = function(card)
            return card.s == "player1"
        end,
        now = function()
            return NOW
        end,
        after = function()
            return false
        end,
    })
    local hits = addon.PerfCounters.Get("checksumHits")
    local digest = sync:TierDigest(store, 1)
    local expected = addon.CardDigest.Of({ store:Get("alias", "player1") })
    test.assertEqual(table.concat(expected.piles, ","), table.concat(digest.piles, ","))
    test.assertEqual(hits, addon.PerfCounters.Get("checksumHits"), "not from remembered hashes")
end)

-- Before the guild's official roster exists (#314): adoption passes
-- skip the kinds that change the roster, and take the rest.
-- Slow mode is the General gap; the guild ad is its own setting.
local SLOW, AD = "generalGapMinutes", "guildAd"
local function settingCard(addon, name, value, at, by)
    return addon.RecruitConfig.CardFor("recruit", name, { value = value, at = at, by = by })
end
local function valueOf(addon, store, name)
    local _, _, entry = addon.RecruitConfig.EntryOf(store:Get("setting", "recruit:" .. name))
    return entry.value
end

test.test("before the official roster, orphaned settings are adopted and roster kinds wait", function()
    local addon = load()
    local net = newNet()
    local leader = join(net, addon, GM)
    leader.partition:GetCards().origin = nil
    leader.store:Merge(settingCard(addon, SLOW, 60, NOW - 100, OFFICER))
    leader.store:Merge(settingCard(addon, AD, "Join us", NOW - 90, OFFICER))
    leader.store:Merge({ k = "alias", s = WRENCH, v = "Sparky", t = NOW - 80, a = OFFICER, g = NOW - 80 })
    test.assertFalse(leader.roster:Active())

    withRank(OFFICER, 3, function()
        local pass = { skipRoster = true }
        local orphans = leader.rules:Orphans(leader.store, pass)
        test.assertEqual(2, #orphans, "only the settings")
        test.assertEqual("setting", orphans[1].k)
        test.assertEqual("setting", orphans[2].k)
        test.assertEqual(3, #leader.rules:Orphans(leader.store), "all kinds without the skip")

        local adopted = leader.rules:Adopt(leader.store, GM, net.time, pass)
        test.assertEqual(2, #adopted)
        test.assertEqual(GM, leader.store:Get("setting", "recruit:" .. SLOW).a)
        test.assertEqual(OFFICER, leader.store:Get("setting", "recruit:" .. SLOW).d)
        test.assertEqual(NOW - 100, leader.store:Get("setting", "recruit:" .. SLOW).t, "the value time stays")
        test.assertEqual("Join us", valueOf(addon, leader.store, AD))
        -- The roster card still waits, signed by the former officer.
        test.assertEqual(OFFICER, leader.store:Get("alias", WRENCH).a)
        test.assertEqual(0, #leader.rules:Orphans(leader.store, pass))
        test.assertEqual(1, #leader.rules:Orphans(leader.store), "only the roster card is left")
    end)
end)

test.test("an adopting officer demoted while the scan ran adopts nothing", function()
    local addon = load()
    local net = newNet()
    local leader = join(net, addon, GM)
    leader.partition:GetCards().origin = nil
    leader.store:Merge(settingCard(addon, SLOW, 60, NOW - 100, OFFICER))
    withRank(OFFICER, 3, function()
        -- The scan finds the setting (its signer is no officer now), but the
        -- adopting GM isn't one when it ends: peers would reject their cards.
        local demoted = { skipRoster = true, isOfficer = function() return false end }
        test.assertEqual(1, #leader.rules:Orphans(leader.store, demoted))
        test.assertEqual(0, #leader.rules:Adopt(leader.store, GM, net.time, demoted))
        test.assertEqual(OFFICER, leader.store:Get("setting", "recruit:" .. SLOW).a, "left as it was")
        local still = { skipRoster = true, isOfficer = function(key) return key == GM end }
        test.assertEqual(1, #leader.rules:Adopt(leader.store, GM, net.time, still))
        test.assertEqual(GM, leader.store:Get("setting", "recruit:" .. SLOW).a)
    end)
end)

test.test("an officer demoted before the official roster: a fresh install gets the setting with its value time", function()
    local addon = load()
    local net = newNet()
    local officer = join(net, addon, OFFICER)
    local leader = join(net, addon, GM)
    local member = join(net, addon, HAMMER)
    local node
    for _, node in ipairs(net.nodes) do
        node.partition:GetCards().origin = nil
    end
    local slow = settingCard(addon, SLOW, 60, net.time - 500, OFFICER)
    local ad = settingCard(addon, AD, "Join us", net.time - 400, OFFICER)
    officer.store:Merge(slow)
    officer.store:Merge(ad)
    officer.sync:Send({ slow, ad })
    run(net, 2)

    withRank(OFFICER, 3, function()
        leader.sync:Start()
        run(net, 150)
        local adopted = leader.rules:Adopt(leader.store, GM, net.time, { skipRoster = true })
        test.assertEqual(2, #adopted)
        leader.sync:Send(adopted)
        run(net, 5)

        local fresh = join(net, addon, BONNIE)
        fresh.partition:GetCards().origin = nil
        fresh.sync:Start()
        run(net, 300)
        test.assertEqual(60, valueOf(addon, fresh.store, SLOW))
        test.assertEqual("Join us", valueOf(addon, fresh.store, AD))
        test.assertEqual(slow.t, fresh.store:Get("setting", "recruit:" .. SLOW).t, "A's value time")
        test.assertEqual(GM, fresh.store:Get("setting", "recruit:" .. SLOW).a)
        test.assertEqual(GM, member.store:Get("setting", "recruit:" .. AD).a)
    end)
end)

test.test("an adopted setting never beats a newer edit, before the official roster too", function()
    local addon = load()
    local store = addon.CardStore.Create({})
    local rules = addon.CardRules.Create({
        isOfficer = function(key)
            return key == GM
        end,
        now = function()
            return NOW
        end,
    })
    store:Merge(settingCard(addon, SLOW, 60, NOW - 100, OFFICER))
    local adopted = rules:Adopt(store, GM, NOW, { skipRoster = true })
    test.assertEqual(1, #adopted)
    local other = addon.CardStore.Create({})
    other:Merge(settingCard(addon, SLOW, 30, NOW - 50, GM))
    test.assertFalse(other:Merge(adopted[1]))
    test.assertEqual(30, valueOf(addon, other, SLOW))
end)
