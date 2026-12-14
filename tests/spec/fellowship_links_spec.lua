local test = require("tests.test_helper")

-- Guilds link into one Fellowship only by listing each other.
local AG, HALL, VR, BW = "Asgard's Guild", "Asgard's Hall", "Valhalla Reserve", "Bifrost Wardens"

local function load()
    local addon = test.newAddon("Core/CardStore.lua", "Core/FellowshipLinks.lua")
    return addon.FellowshipLinks
end

local function statusOf(view, name)
    local index
    for index = 1, #view.guilds do
        if view.guilds[index].name == name then
            return view.guilds[index].status
        end
    end
    return nil
end

local function names(view)
    local list = {}
    local index
    for index = 1, #view.guilds do
        list[index] = view.guilds[index].name
    end
    return table.concat(list, ", ")
end

test.test("fellowship links: alone, a guild is just itself", function()
    local Links = load()
    local view = Links.Resolve(AG, {})

    test.assertEqual(1, view.linkedCount)
    test.assertEqual(AG, names(view))
    test.assertEqual("self", statusOf(view, AG))
    test.assertEqual(nil, view.home)
    test.assertFalse(view.mainInHome)
end)

test.test("fellowship links: two guilds link only once each lists the other", function()
    local Links = load()
    local ours = { Links.ListCard(AG, HALL, true, "brightmane-area52", 100) }

    local view = Links.Resolve(AG, ours)
    test.assertEqual("waiting", statusOf(view, HALL))
    test.assertEqual(1, view.linkedCount)
    test.assertEqual(100, view.guilds[2].listedAt)
    test.assertEqual("brightmane-area52", view.guilds[2].listedBy)

    -- Seen from the Hall, we listed them.
    local theirs = Links.Resolve(HALL, ours)
    test.assertEqual("incoming", statusOf(theirs, AG))
    test.assertEqual(100, theirs.guilds[2].listsUsAt)

    -- They list us back: linked on both sides.
    table.insert(ours, Links.ListCard(HALL, AG, true, "warden-area52", 200))
    test.assertEqual("linked", statusOf(Links.Resolve(AG, ours), HALL))
    test.assertEqual("linked", statusOf(Links.Resolve(HALL, ours), AG))
    test.assertEqual(2, Links.Resolve(AG, ours).linkedCount)
end)

test.test("fellowship links: a guild can't pull itself into the Fellowship alone", function()
    local Links = load()
    local view = Links.Resolve(AG, { Links.ListCard(BW, AG, true, "bw-area52", 100) })

    test.assertEqual("incoming", statusOf(view, BW))
    test.assertFalse(view.linked[BW] == true)
end)

test.test("fellowship links: three guilds chain through mutual pairs", function()
    local Links = load()
    local cards = {
        Links.ListCard(AG, HALL, true, "a", 1), Links.ListCard(HALL, AG, true, "b", 2),
        Links.ListCard(HALL, VR, true, "b", 3), Links.ListCard(VR, HALL, true, "c", 4),
    }

    local view = Links.Resolve(AG, cards)
    test.assertEqual(3, view.linkedCount)
    test.assertEqual("linked", statusOf(view, VR), "linked through the Hall, though we never listed it")
    test.assertEqual(AG .. ", " .. HALL .. ", " .. VR, names(view))
    test.assertEqual(3, Links.Resolve(VR, cards).linkedCount)

    -- One-sided at the end of the chain: not linked.
    cards[4] = Links.ListCard(VR, HALL, false, "c", 5)
    view = Links.Resolve(AG, cards)
    test.assertEqual(2, view.linkedCount)
    test.assertEqual(nil, statusOf(view, VR), "not ours to list, nor listing us")
end)

test.test("fellowship links: removing a listing unlinks both sides, newest card winning", function()
    local Links = load()
    local cards = { Links.ListCard(AG, HALL, true, "a", 100), Links.ListCard(HALL, AG, true, "b", 100),
        Links.ListCard(AG, HALL, false, "a", 300) }

    test.assertEqual("incoming", statusOf(Links.Resolve(AG, cards), HALL))
    test.assertEqual("waiting", statusOf(Links.Resolve(HALL, cards), AG))
    -- An older listing heard later doesn't bring it back.
    table.insert(cards, Links.ListCard(AG, HALL, true, "z", 200))
    test.assertEqual("incoming", statusOf(Links.Resolve(AG, cards), HALL))
end)

test.test("fellowship links: the home guild counts only while it's linked", function()
    local Links = load()
    local cards = { Links.ListCard(AG, HALL, true, "a", 1), Links.ListCard(HALL, AG, true, "b", 2),
        Links.HomeCard(HALL, "a", 3), Links.MainInHomeCard(true, "a", 3) }

    local view = Links.Resolve(AG, cards)
    test.assertEqual(HALL, view.home)
    test.assertTrue(view.mainInHome)
    test.assertTrue(view.guilds[2].home)
    test.assertFalse(view.guilds[1].home)

    -- Unset.
    table.insert(cards, Links.HomeCard(nil, "a", 4))
    test.assertEqual(nil, Links.Resolve(AG, cards).home)

    -- Set to a guild that then unlinks: no home.
    table.insert(cards, Links.HomeCard(HALL, "a", 5))
    table.insert(cards, Links.ListCard(HALL, AG, false, "b", 6))
    test.assertEqual(nil, Links.Resolve(AG, cards).home)
    -- Never linked at all.
    test.assertEqual(nil, Links.Resolve(AG, { Links.HomeCard(VR, "a", 1) }).home)
end)

test.test("fellowship links: each guild has a tag, its initials until an officer sets one", function()
    local Links = load()
    test.assertEqual("AG", Links.DefaultTag(AG))
    test.assertEqual("VR", Links.DefaultTag(VR))
    test.assertEqual("Hal", Links.DefaultTag("Hall"))

    local view = Links.Resolve(AG, { Links.ListCard(AG, HALL, true, "a", 1), Links.TagCard(HALL, "Hall", "a", 2) })
    test.assertEqual("AG", view.guilds[1].tag)
    test.assertEqual("Hall", view.guilds[2].tag)
end)

test.test("fellowship links: cards that don't make sense are ignored", function()
    local Links = load()
    local bad = {
        { k = "fellowship", s = "list:" .. AG .. "|" .. AG, v = "1", t = 1, a = "a", g = 1 },
        { k = "fellowship", s = "tag:" .. HALL, v = "MuchTooLong", t = 1, a = "a", g = 1 },
        { k = "fellowship", s = "list:" .. AG .. "|" .. HALL, v = "yes", t = 1, a = "a", g = 1 },
        { k = "other", s = "list:" .. AG .. "|" .. VR, v = "1", t = 1, a = "a", g = 1 },
    }
    local index
    for index = 1, #bad do
        test.assertFalse(bad[index].k == "fellowship" and Links.IsValid(bad[index]))
    end
    test.assertEqual(AG, names(Links.Resolve(AG, bad)))
    test.assertEqual(nil, Links.Tidy("   "))
    test.assertEqual("Asgard's Hall", Links.Tidy("  Asgard's   Hall "))
end)

test.test("fellowship links: only an officer's sensible fellowship card is accepted", function()
    local addon = test.newAddon("Core/CardStore.lua", "Core/FellowshipLinks.lua", "Core/CardRules.lua")
    local Links = addon.FellowshipLinks
    local rules = addon.CardRules.Create({
        isOfficer = function(key)
            return key == "officer"
        end,
        now = function()
            return 1000
        end,
    })

    test.assertTrue(rules:Judge(Links.ListCard(AG, HALL, true, "officer", 900)))
    test.assertTrue(rules:Judge(Links.HomeCard(HALL, "officer", 900)))
    local accepted, reason = rules:Judge(Links.ListCard(AG, HALL, true, "member", 900))
    test.assertFalse(accepted)
    test.assertEqual(addon.CardRules.REFUSED_NOT_OFFICER, reason)
    accepted, reason = rules:Judge(Links.TagCard(HALL, "Far too long", "officer", 900))
    test.assertFalse(accepted)
    test.assertEqual(addon.CardRules.REFUSED_VALUE, reason)
end)

test.test("fellowship links: the channel counts only while 2+ guilds are linked, the newest card winning", function()
    local Links = load()
    local picks = { 1, 2, 3 }
    local turn = 0
    local name, password = Links.NewChannel(function(low, high)
        turn = turn + 1
        return math.min(high, math.max(low, picks[(turn - 1) % #picks + 1]))
    end)
    test.assertEqual("AGFabcabcabcabc", name)
    test.assertEqual(12, #password)

    local cards = { Links.ChannelCard(name, password, "a", 5) }
    test.assertEqual(nil, Links.Resolve(AG, cards).channel, "a single guild has none")
    table.insert(cards, Links.ListCard(AG, HALL, true, "a", 1))
    table.insert(cards, Links.ListCard(HALL, AG, true, "b", 2))
    test.assertEqual(name, Links.Resolve(AG, cards).channel.name)
    test.assertEqual(password, Links.Resolve(AG, cards).channel.password)

    table.insert(cards, Links.ChannelCard("AGFnewer", "pw", "b", 9))
    test.assertEqual("AGFnewer", Links.Resolve(HALL, cards).channel.name)
    test.assertFalse(Links.IsValid({ k = "fellowship", s = "channel", v = "no colon", t = 1, a = "a", g = 1 }))
    test.assertFalse(Links.IsValid({ k = "fellowship", s = "channel", v = "9bad:pw", t = 1, a = "a", g = 1 }))
end)

test.test("fellowship links: another guild's officer's card is taken on its word, but never a listing in our name",
    function()
        local addon = test.newAddon("Core/CardStore.lua", "Core/FellowshipLinks.lua", "Core/CardRules.lua")
        local Links = addon.FellowshipLinks
        local rules = addon.CardRules.Create({
            isOfficer = function(key)
                return key == "officer"
            end,
            isMember = function(key)
                return key == "officer" or key == "member"
            end,
            ourGuild = function()
                return AG
            end,
            now = function()
                return 1000
            end,
        })

        test.assertTrue(rules:Judge(Links.ListCard(HALL, AG, true, "warden-area52", 900)))
        test.assertTrue(rules:Judge(Links.ChannelCard("AGFabc", "pw", "warden-area52", 900)))
        local accepted, reason = rules:Judge(Links.ListCard(AG, HALL, true, "warden-area52", 900))
        test.assertFalse(accepted, "only our officers list guilds for us")
        test.assertEqual(addon.CardRules.REFUSED_NOT_OFFICER, reason)
        accepted = rules:Judge(Links.HomeCard(HALL, "member", 900))
        test.assertFalse(accepted, "our members still can't")
    end)

-- A view as text, keys sorted, its cards left out: two views alike say
-- the same.
local function serialized(value, skip)
    if type(value) ~= "table" then
        return tostring(value)
    end
    local keys = {}
    local key
    for key in pairs(value) do
        if key ~= skip then
            table.insert(keys, tostring(key))
        end
    end
    table.sort(keys)
    local parts = {}
    local index
    for index = 1, #keys do
        local raw = value[keys[index]]
        if raw == nil then
            raw = value[tonumber(keys[index])]
        end
        table.insert(parts, keys[index] .. "=" .. serialized(raw))
    end
    return "{" .. table.concat(parts, ",") .. "}"
end

test.test("fellowship links: the realm's view is kept until a fellowship card changes, and matches a fresh one", function()
    local addon = test.newAddon("Core/CardStore.lua", "Core/FellowshipLinks.lua", "Core/FellowshipStore.lua")
    local Links = addon.FellowshipLinks
    local database = { schemaVersion = 1, guilds = {} }
    local store = addon.FellowshipStore.Create(database)
    local guild = { name = AG, realm = "Area 52" }
    local ours = addon.CardStore.Create(store:Partition(guild):GetCards())
    local theirs = addon.CardStore.Create(store:Partition({ name = HALL, realm = "Area 52" }):GetCards())

    local function same(step)
        local cached = Links.RealmView(store, guild)
        local fresh = Links.RealmView(store, guild, true)
        test.assertEqual(serialized(fresh, "cards"), serialized(cached, "cards"), step)
        test.assertEqual(#fresh.cards, #cached.cards, step .. ": its cards")
        return cached
    end

    local alone = same("alone")
    test.assertTrue(alone == Links.RealmView(store, guild), "nothing changed: the same view")

    ours:Merge(Links.ListCard(AG, HALL, true, "me", 10))
    theirs:Merge(Links.ListCard(HALL, AG, true, "them", 11))
    local linked = same("linked")
    test.assertEqual(2, linked.linkedCount)

    ours:Merge(Links.TagCard(HALL, "AH", "me", 12))
    local tagged = same("tagged")
    local tag
    local index
    for index = 1, #tagged.guilds do
        if tagged.guilds[index].name == HALL then
            tag = tagged.guilds[index].tag
        end
    end
    test.assertEqual("AH", tag)
    -- Another officer's tag at the same moment wins on its author: as many
    -- cards, at the same times, yet a change.
    ours:Merge(Links.TagCard(HALL, "HL", "zz", 12))
    tagged = same("tagged at the same moment")
    for index = 1, #tagged.guilds do
        if tagged.guilds[index].name == HALL then
            tag = tagged.guilds[index].tag
        end
    end
    test.assertEqual("HL", tag)

    theirs:Merge(Links.HomeCard(HALL, "them", 13))
    test.assertEqual(HALL, same("a home").home)

    ours:Merge(Links.ListCard(AG, HALL, false, "me", 14))
    test.assertEqual(1, same("unlinked").linkedCount)

    -- Another guild's view on the same account is its own.
    local hall = Links.RealmView(store, { name = HALL, realm = "Area 52" })
    test.assertEqual(serialized(Links.RealmView(store, { name = HALL, realm = "Area 52" }, true), "cards"),
        serialized(hall, "cards"))
end)
