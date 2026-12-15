local test = require("tests.test_helper")

-- Each linked guild's add-on users report its membership as cards; the
-- newest scan wins.
local AG, IV = "Knights of Camelot", "Iron Vanguard"
local DAY = 86400
local NOW = 1000 * DAY + 3600

local function load()
    local addon = test.newAddon("Core/CardStore.lua", "Core/FellowshipLinks.lua", "Core/FellowshipStore.lua",
        "Core/MembershipCards.lua", "Core/CardRules.lua")
    return addon.MembershipCards, addon
end

local function member(name, rank, rankName, online, extra)
    local facts = { name = name, rankIndex = rank, rankName = rankName, level = 80, classToken = "MAGE",
        online = online, note = "", lastOnline = not online and { years = 0, months = 0, days = 3, hours = 2 } or nil }
    local key, value
    for key, value in pairs(extra or {}) do
        facts[key] = value
    end
    return facts
end

local function publish(Cards, store, members, now, full)
    local cards = Cards.Publish({
        store = store,
        guild = IV,
        members = members,
        full = full,
        now = now,
        author = "forge-area52",
        isOfficer = function(key)
            return key == "forge-area52"
        end,
    })
    local index
    for index = 1, #cards do
        store:Merge(cards[index])
    end
    return cards
end

test.test("membership cards: a guild's members and rank list go out once, and again only when they change", function()
    local Cards, addon = load()
    local store = addon.CardStore.Create({})
    local members = {
        ["forge-area52"] = member("Forge-Area52", 1, "Captain", true),
        ["ember-area52"] = member("Ember-Area52", 3, "Recruit", false),
        ["anvil-area52"] = member("Anvil-Area52", 0, "Warlord", false),
    }
    members["anvil-area52"].note = "Bank\tnote"

    local cards = publish(Cards, store, members, NOW, true)
    test.assertEqual(4, #cards, "three members and the rank list")
    local forge = Cards.Held(store, "forge-area52")
    test.assertEqual(IV, forge.guild)
    test.assertEqual(1, forge.rank)
    test.assertEqual("Captain", forge.rankName)
    test.assertTrue(forge.online)
    test.assertTrue(forge.officer)
    test.assertEqual(1000, forge.seen)
    local ember = Cards.Held(store, "ember-area52")
    test.assertFalse(ember.online)
    test.assertFalse(ember.officer)
    test.assertEqual(996, ember.seen, "last online 3 days and 2 hours ago")
    test.assertEqual("Bank note", Cards.Held(store, "anvil-area52").note)
    test.assertEqual("Warlord,Captain,Rank 3,Recruit", table.concat(Cards.RanksOf(store, IV), ","),
        "a rank nobody holds goes by its number")
    test.assertTrue(addon.MembershipCards.IsValid(cards[1]))

    -- Nothing changed: nothing goes out, even a day's drift in last online.
    members["ember-area52"].lastOnline.days = 2
    test.assertEqual(0, #publish(Cards, store, members, NOW + 60, true))

    -- The game's own rank list wins.
    cards = Cards.Publish({ store = store, guild = IV, members = members, now = NOW + 90, author = "forge-area52",
        isOfficer = function(key)
            return key == "forge-area52"
        end, rankNames = { "Warlord", "Captain", "Veteran", "Recruit" } })
    test.assertEqual(1, #cards)
    store:Merge(cards[1])
    test.assertEqual("Warlord,Captain,Veteran,Recruit", table.concat(Cards.RanksOf(store, IV), ","))

    -- Going online is news.
    members["ember-area52"].online = true
    cards = publish(Cards, store, members, NOW + 120, false)
    test.assertEqual(1, #cards)
    test.assertEqual("ember-area52", cards[1].s)
    test.assertTrue(Cards.Held(store, "ember-area52").online)
end)

test.test("membership cards: a full scan reports who left our guild; a partial one never does", function()
    local Cards, addon = load()
    local store = addon.CardStore.Create({})
    local members = {
        ["forge-area52"] = member("Forge-Area52", 1, "Captain", true),
        ["ember-area52"] = member("Ember-Area52", 3, "Recruit", true),
    }
    publish(Cards, store, members, NOW, true)
    members["ember-area52"] = nil

    test.assertEqual(0, #publish(Cards, store, members, NOW + 10, false))
    local cards = publish(Cards, store, members, NOW + 20, true)
    test.assertEqual(1, #cards)
    local ember = Cards.Held(store, "ember-area52")
    test.assertEqual(NOW + 20, ember.left)
    test.assertFalse(ember.online)
    test.assertEqual(IV, ember.guild, "the guild it left")
    test.assertEqual(0, #publish(Cards, store, members, NOW + 30, true), "said once")
end)

test.test("membership cards: the newest scan wins, so a character that moves guild ends up in its new one",
    function()
        local Cards, addon = load()
        local store = addon.CardStore.Create({})
        local left = { guild = IV, rank = 3, level = 70, seen = 1000, online = false, note = "", left = NOW + 10 }
        local joined = { guild = AG, rank = 4, level = 70, seen = 1000, online = true, note = "" }

        store:Merge(Cards.MemberCard("ember-area52", joined, "toolbox-area52", NOW + 20))
        test.assertFalse(store:Merge(Cards.MemberCard("ember-area52", left, "forge-area52", NOW + 10)),
            "the older scan loses, whenever it's heard")
        test.assertEqual(AG, Cards.Held(store, "ember-area52").guild)
        test.assertEqual(nil, Cards.Held(store, "ember-area52").left)
    end)

test.test("membership cards: our report that one left never beats a newer one from the guild it moved to", function()
    local Cards, addon = load()
    local store = addon.CardStore.Create({})
    local members = { ["forge-area52"] = member("Forge-Area52", 1, "Captain", true),
        ["ember-area52"] = member("Ember-Area52", 3, "Recruit", true) }
    publish(Cards, store, members, NOW, true)
    -- Ember joins Knights, whose add-on reports it before we scan.
    local elsewhere = addon.CardStore.Create({})
    elsewhere:Merge(Cards.MemberCard("ember-area52", { name = "Ember-Area52", guild = AG, rank = 4, level = 70,
        online = true, note = "" }, "toolbox-area52", NOW + 50))
    members["ember-area52"] = nil
    local cards = publish(Cards, store, members, NOW + 100, true)

    test.assertEqual(NOW + 100, Cards.Decode(cards[1].v).left, "the day it was seen gone")
    test.assertEqual(NOW + 100, cards[1].t, "stamped when it was seen gone")
    -- A third guild hearing both, in either order, keeps Ember in Knights.
    elsewhere:Merge(cards[1])
    test.assertEqual(AG, Cards.Held(elsewhere, "ember-area52").guild)
    test.assertEqual(nil, Cards.Held(elsewhere, "ember-area52").left)
    local first = addon.CardStore.Create({})
    first:Merge(cards[1])
    first:Merge(elsewhere:Get("member", "ember-area52"))
    test.assertEqual(AG, Cards.Held(first, "ember-area52").guild)
    test.assertEqual(nil, Cards.Held(first, "ember-area52").left)
    -- Our own view: Ember left us.
    test.assertEqual(NOW + 100, Cards.Held(store, "ember-area52").left)
end)

test.test("membership cards: our word that one left beats an earlier report of them from our own guild",
    function()
        local Cards, addon = load()
        local store = addon.CardStore.Create({})
        local members = { ["forge-area52"] = member("Forge-Area52", 1, "Captain", true),
            ["ember-area52"] = member("Ember-Area52", 3, "Recruit", true) }
        publish(Cards, store, members, NOW, true)
        -- Another of our add-ons reported Ember at +50 (a rank change).
        local facts = Cards.Held(store, "ember-area52")
        facts.rank = 2
        store:Merge(Cards.MemberCard("ember-area52", facts, "anvil-area52", NOW + 50))
        members["ember-area52"] = nil
        publish(Cards, store, members, NOW + 100, true)

        local receiver = addon.CardStore.Create({})
        local subject
        for _, subject in ipairs({ "ember-area52", Cards.LeftSubject("ember-area52", IV) }) do
            receiver:Merge(store:Get("member", subject))
        end
        test.assertEqual(NOW + 100, Cards.Held(receiver, "ember-area52").left, "it left after that report")

        -- Back in our guild later: in again.
        members["ember-area52"] = member("Ember-Area52", 3, "Recruit", true)
        publish(Cards, store, members, NOW + 200, true)
        test.assertEqual(nil, Cards.Held(store, "ember-area52").left)
    end)

test.test("membership cards: an offline member with no last online is unknown, not seen today", function()
    local Cards = load()
    local facts = Cards.FactsOf({ name = "Ember-Area52", rankIndex = 3, level = 70, online = false }, IV, NOW, false)
    test.assertEqual(nil, facts.seen)
    test.assertEqual(Cards.Day(NOW), Cards.FactsOf({ name = "Ember-Area52", online = true }, IV, NOW, false).seen)
end)

test.test("membership cards: other linked guilds' members are recorded and shown live; ours are the game's",
    function()
        local Cards, addon = load()
        local store = addon.CardStore.Create({})
        local fellowship = addon.FellowshipStore.Create({ schemaVersion = 1, guilds = {} })
        local partition = fellowship:Partition({ name = AG, realm = "Area 52" })
        partition:RecordCharacter("toolbox-area52", { name = "Toolbox-Area52", level = 80 })
        -- Ember was seen in Iron Vanguard before it left.
        partition:RecordCharacter("ember-area52", { name = "Ember-Area52", level = 70, guild = IV })
        local function card(key, facts, at)
            store:Merge(Cards.MemberCard(key, facts, "someone", at))
        end
        card("forge-area52", { name = "Forge-Area52", guild = IV, rank = 1, rankName = "Captain", level = 80,
            class = "MAGE", seen = 1000, online = true, note = "", officer = true }, NOW)
        card("ember-area52", { name = "Ember-Area52", guild = IV, rank = 3, level = 70, seen = 990, online = false,
            note = "", left = NOW - 5 }, NOW)
        card("toolbox-area52", { name = "Toolbox-Area52", guild = AG, rank = 1, level = 80, seen = 1000,
            online = true, note = "" }, NOW)
        card("stranger-area52", { name = "Stranger-Area52", guild = "Not Linked", rank = 1, level = 80, seen = 1000,
            online = true, note = "" }, NOW)

        local others = Cards.Others(store, { [AG] = true, [IV] = true }, AG)
        test.assertTrue(others["forge-area52"] ~= nil)
        test.assertEqual(nil, others["toolbox-area52"], "our own guild's are the game's to report")
        test.assertEqual(nil, others["stranger-area52"], "only linked guilds")

        test.assertEqual(2, Cards.Apply(partition, others, { ["toolbox-area52"] = true }))
        test.assertEqual(IV, partition:GuildOf("forge-area52"))
        test.assertEqual(1, partition:GetCharacter("forge-area52").rank)
        test.assertEqual(NOW - 5, partition:GetCharacter("ember-area52").departed, "left that guild")
        test.assertEqual(0, Cards.Apply(partition, others, {}), "nothing new")
        others["forge-area52"].name = "FORGE-Area52"
        test.assertEqual(1, Cards.Apply(partition, others, {}), "a new spelling counts")
        others["ember-area52"].left = NOW + 50
        test.assertEqual(1, Cards.Apply(partition, others, {}))
        test.assertEqual(NOW + 50, partition:GetCharacter("ember-area52").departed, "the date the card says")

        local live = Cards.LiveOf(others)
        test.assertTrue(live["forge-area52"].online)
        test.assertEqual("Captain", live["forge-area52"].rankName)
        test.assertEqual(IV, live["forge-area52"].guild)
        test.assertEqual(nil, live["ember-area52"], "a character that left isn't live")
        -- An officer removes Ember; the report that it left doesn't bring it
        -- back, but seeing it in a guild again does.
        test.assertTrue(partition:Purge("ember-area52", NOW + 60))
        test.assertEqual(0, Cards.Apply(partition, others, {}))
        test.assertEqual(nil, partition:GetCharacter("ember-area52"))
        others["ember-area52"].left = nil
        test.assertEqual(1, Cards.Apply(partition, others, {}))
        test.assertTrue(partition:GetCharacter("ember-area52") ~= nil)
    end)

test.test("membership cards: anyone's sensible card is accepted, and nonsense is refused", function()
    local Cards, addon = load()
    local rules = addon.CardRules.Create({
        isOfficer = function()
            return false
        end,
        now = function()
            return NOW
        end,
    })
    local facts = { guild = IV, rank = 3, level = 70, seen = 1000, online = true, note = "" }

    test.assertTrue(rules:Judge(Cards.MemberCard("ember-area52", facts, "ember-area52", NOW)))
    test.assertTrue(rules:Judge(Cards.RanksCard(IV, { "Warlord", "Captain" }, "ember-area52", NOW)))
    local accepted, reason = rules:Judge({ k = "member", s = "ember-area52", v = "nonsense", t = NOW,
        a = "ember-area52", g = NOW })
    test.assertFalse(accepted)
    test.assertEqual(addon.CardRules.REFUSED_VALUE, reason)
    test.assertFalse((rules:Judge(Cards.RanksCard(IV, { "Warlord", "" }, "ember-area52", NOW))))
    test.assertTrue(addon.CardRules.IsFellowshipWide("member"))
    test.assertFalse(addon.CardRules.IsFellowshipWide("setting"), "officers' settings stay each guild's own")
    test.assertFalse(addon.CardRules.IsFellowshipWide("origin"))
end)

-- Another guild's members, held in `store`.
local function heldElsewhere(Cards, store, count)
    local index
    for index = 1, count do
        store:Merge(Cards.MemberCard("knight" .. index .. "-area52", { guild = AG, rank = 2, rankName = "Knight",
            level = 60, online = index % 2 == 0, note = "", name = "Knight" .. index }, "toolbox-area52", NOW))
    end
end

-- A copy of `store`'s held cards in a freshly loaded add-on: nothing
-- decoded before.
local function coldCopy(store)
    local Cards, addon = load()
    local copy = addon.CardStore.Create({})
    store:Each(Cards.KIND, function(card)
        copy:Merge(card)
    end)
    store:Each(Cards.KIND_RANKS, function(card)
        copy:Merge(card)
    end)
    return Cards, copy
end

local function described(cards)
    local lines = {}
    local index
    for index = 1, #cards do
        local card = cards[index]
        table.insert(lines, table.concat({ card.k, card.s, card.v, tostring(card.t), card.a }, "|"))
    end
    return table.concat(lines, "\n")
end

test.test("membership cards: publishing from decoded cards held gives the same cards as decoding afresh", function()
    local Cards, addon = load()
    local store = addon.CardStore.Create({})
    heldElsewhere(Cards, store, 5)
    local members = {
        ["forge-area52"] = member("Forge-Area52", 1, "Captain", true),
        ["ember-area52"] = member("Ember-Area52", 3, "Recruit", false),
        ["anvil-area52"] = member("Anvil-Area52", 0, "Warlord", false),
        ["bolt-area52"] = member("Bolt-Area52", 3, "Recruit", true),
    }
    publish(Cards, store, members, NOW, true)

    -- Ember levels, Forge logs off, Bolt and Anvil leave.
    members["ember-area52"].level = 81
    members["forge-area52"].online = false
    members["forge-area52"].lastOnline = { years = 0, months = 0, days = 0, hours = 1 }
    members["bolt-area52"], members["anvil-area52"] = nil, nil
    local ColdCards, cold = coldCopy(store)
    local expected = described(publish(ColdCards, cold, members, NOW + 600, true))
    local cards = publish(Cards, store, members, NOW + 600, true)

    test.assertEqual(expected, described(cards))
    test.assertEqual(4, #cards, "two members and two left cards")
    test.assertEqual(NOW + 600, Cards.Held(store, "bolt-area52").left)

    -- Again, with nothing new.
    ColdCards, cold = coldCopy(store)
    test.assertEqual(described(publish(ColdCards, cold, members, NOW + 700, true)),
        described(publish(Cards, store, members, NOW + 700, true)))
end)

test.test("membership cards: a held card replaced by a newer one is read afresh, and what's read can be changed",
    function()
        local Cards, addon = load()
        local store = addon.CardStore.Create({})
        store:Merge(Cards.MemberCard("anvil-area52", { guild = IV, rank = 1, rankName = "Member", level = 60,
            online = true, note = "", name = "Anvil" }, "forge-area52", NOW))
        local held = Cards.Held(store, "anvil-area52")
        held.online = false
        test.assertTrue(Cards.Held(store, "anvil-area52").online, "a change to what was read isn't held")

        store:Merge(Cards.MemberCard("anvil-area52", { guild = IV, rank = 0, rankName = "Leader", level = 61,
            online = false, note = "", name = "Anvil" }, "ember-area52", NOW + 1))
        held = Cards.Held(store, "anvil-area52")
        test.assertEqual(0, held.rank)
        test.assertEqual(61, held.level)
        test.assertFalse(held.online)
    end)

test.test("membership cards: a full scan's look for who left passes over other guilds' cards undecoded", function()
    local Cards, addon = load()
    local store = addon.CardStore.Create({})
    heldElsewhere(Cards, store, 8)
    local members = { ["forge-area52"] = member("Forge-Area52", 1, "Captain", true) }
    local decode = Cards.Decode
    local elsewhere = 0
    Cards.Decode = function(value)
        if type(value) == "string" and string.sub(value, 1, #AG) == AG then
            elsewhere = elsewhere + 1
        end
        return decode(value)
    end

    publish(Cards, store, members, NOW, true)
    Cards.Decode = decode

    test.assertEqual(0, elsewhere)
    test.assertEqual(AG, Cards.Held(store, "knight1-area52").guild, "and they're left as they were")
end)
