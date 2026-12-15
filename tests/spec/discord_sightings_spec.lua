local test = require("tests.test_helper")

-- Crowd-sourced Discord verification: every guildmate's add-on records a
-- sighting when the Discord bridge posts a line, and an officer's add-on
-- anchors the Discord member to its player and locks its Discord ID.
local GUILD = { name = "Knights of Camelot", realm = "Area 52" }
local NOW = 1796400000
local DAY = 86400
local GM = "grandmaster-area52"
local OFFICER = "toolbox-area52"
local KITT = "kitt-area52"
local MICHAEL = "michael-area52"
local DEVON = "devon-area52"
local BONNIE = "bonnie-area52"

local CHARACTERS = {
    { key = GM, level = 80, rank = 0 },
    { key = OFFICER, level = 80, rank = 1 },
    { key = KITT, level = 80, rank = 3 },
    { key = MICHAEL, level = 70, rank = 3 },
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
        "Core/CardStore.lua",
        "Core/CardRules.lua",
        "Core/RosterProjection.lua",
        "Core/RequestEngine.lua",
        "Core/Requests.lua",
        "Core/AccountMates.lua",
        "Core/RosterCards.lua",
        "Core/DiscordBridge.lua",
        "Core/DiscordSightings.lua"
    )
end

-- Names from the bridge, as character keys.
local NORMALIZER = {
    Key = function(_, name)
        return string.lower(name)
    end,
}

-- One add-on, with every character known and the official roster
-- published. `node.sightings` is its DiscordSightings.
local function newAddOn(addon)
    local database = { schemaVersion = 1, guilds = {} }
    local partition = addon.FellowshipStore.Create(database):Partition(GUILD)
    local index
    for index = 1, #CHARACTERS do
        local character = CHARACTERS[index]
        partition:RecordCharacter(character.key, {
            name = character.key, level = character.level, rankIndex = character.rank,
        })
    end
    partition:GetCards().origin = { guild = { v = GM, t = 1, a = GM, g = 1 } }
    local node = { partition = partition }
    node.store = addon.CardStore.Create(partition:GetCards())
    node.roster = addon.RosterCards.Create(partition, node.store)
    node.sightings = addon.DiscordSightings.Create(node.roster, { normalizer = NORMALIZER })
    node.service = addon.PlayerService.Create(partition, {})
    return node
end

local function line(fields)
    local bridged = { discordId = "FinalAsgard", memberId = "0x02E1A", linkedName = "Kitt-Area52", text = "hi" }
    -- `false` leaves a field out.
    local key, value
    for key, value in pairs(fields or {}) do
        bridged[key] = value or nil
    end
    return bridged
end

local function kinds(cards)
    local list = {}
    local index
    for index = 1, #cards do
        table.insert(list, cards[index].k)
    end
    return table.concat(list, ",")
end

local function playerIdOf(node, key)
    return node.partition:GetCharacter(key).player
end

-- An officer's add-on applies the waiting requests, and the roster is
-- rebuilt from the cards.
local function handle(node, now)
    local written, changes = node.requests:Handle(OFFICER, now)
    node.roster:Rebuild(OFFICER, now, "local")
    return written, changes
end

local function setup()
    local addon = load()
    local node = newAddOn(addon)
    node.requests = addon.Requests.Create(node.roster)
    -- Michael is an alt of Kitt.
    node.store:Write("belongs", MICHAEL, KITT, OFFICER, NOW - 100)
    node.roster:Rebuild(OFFICER, NOW - 100, "local")
    return addon, node
end

test.test("discord sightings: a new member's first line anchors and verifies the player, and locks its ID", function()
    local _, node = setup()
    local kitt = playerIdOf(node, KITT)
    test.assertFalse(node.sightings:Verification(kitt).verified)

    local cards = node.sightings:Observe(line({ linkedName = "Michael-Area52" }), BONNIE, NOW)
    test.assertEqual("dfirst,dseen,request", kinds(cards))
    test.assertEqual(KITT, cards[1].s, "on the player's main")
    test.assertEqual(MICHAEL, cards[1].v, "with the linked character")
    test.assertEqual(BONNIE, cards[1].a, "by the guildmate whose add-on saw it")
    local verification = node.sightings:Verification(kitt)
    test.assertTrue(verification.verified)
    test.assertEqual(NOW, verification.first.at)
    test.assertEqual(BONNIE, verification.first.by)
    test.assertEqual(MICHAEL, verification.last.linked)
    test.assertFalse(verification.locked, "until an officer's add-on applies the anchor")

    local written, changes = handle(node, NOW + 5)
    test.assertEqual("dmember,discord,receipt", kinds(written))
    test.assertEqual(KITT, written[1].s)
    test.assertEqual("0x02E1A", written[1].v)
    test.assertEqual(OFFICER, written[1].a)
    test.assertEqual("FinalAsgard", written[2].v)
    test.assertEqual(0, #changes, "no Discord ID was replaced")
    verification = node.sightings:Verification(kitt)
    test.assertTrue(verification.locked)
    test.assertEqual("0x02E1A", verification.memberId)
    test.assertEqual("FinalAsgard", (node.partition:PlayerProfileText(kitt, "discord")))
    test.assertEqual(kitt, node.sightings:AnchoredPlayer("0x02E1A"))
end)

test.test("discord sightings: with an unknown linked character, the player whose Discord ID matches gets it", function()
    local _, node = setup()
    node.partition:SetProfileText(DEVON, "discord", "finalasgard", NOW - 50, OFFICER)

    local cards = node.sightings:Observe(line({ linkedName = "Stranger-Area52" }), BONNIE, NOW)
    test.assertEqual("dfirst,dseen,request", kinds(cards))
    test.assertEqual(DEVON, cards[1].s)
    test.assertEqual("", cards[1].v, "no linked character known")
    test.assertTrue(string.find(cards[3].v, DEVON .. "=", 1, true) == 1, "the request anchors Devon")

    -- Nobody matches: nothing is written.
    local _, other = setup()
    test.assertEqual(0, #other.sightings:Observe(line({ linkedName = "Stranger-Area52" }), BONNIE, NOW))
    test.assertEqual(0, #other.sightings:Observe(line({ linkedName = false }), BONNIE, NOW))
    -- Nor for a fallback line, with no member ID.
    test.assertEqual(0, #other.sightings:Observe(line({ memberId = false, linkedName = "Kitt-Area52" }), BONNIE,
        NOW))
end)

test.test("discord sightings: a line naming no linked character (no Battle.net link) verifies nobody", function()
    local _, node = setup()
    node.partition:SetProfileText(DEVON, "discord", "finalasgard", NOW - 50, OFFICER)

    test.assertEqual(0, #node.sightings:Observe(line({ linkedName = false }), BONNIE, NOW))
    test.assertFalse(node.sightings:Verification(DEVON).verified)

    -- A linked character's GUID alone is enough to count.
    test.assertEqual("dfirst,dseen,request", kinds(node.sightings:Observe(line({ linkedName = false,
        linkedGuid = "Player-1" }), BONNIE, NOW)))
end)

test.test("discord sightings: a line with no linked character still updates an anchored member's Discord ID",
    function()
    local _, node = setup()
    node.sightings:Observe(line(), BONNIE, NOW)
    handle(node, NOW + 5)
    local kitt = playerIdOf(node, KITT)
    local before = node.sightings:Verification(kitt)

    local cards = node.sightings:Observe(line({ linkedName = false, discordId = "NewName" }), BONNIE,
        NOW + 2 * DAY)
    test.assertEqual("request", kinds(cards), "only the ID update: no sighting")
    test.assertContains(cards[1].v, "NewName")
    test.assertEqual(before.last.at, node.sightings:Verification(kitt).last.at, "last seen unchanged")
end)

test.test("discord sightings: a later line from the same member credits the anchored player", function()
    local _, node = setup()
    node.sightings:Observe(line(), BONNIE, NOW)
    handle(node, NOW + 5)

    -- Devon's character was last online on the same Battle.net account.
    local cards = node.sightings:Observe(line({ linkedName = "Devon-Area52" }), GM, NOW + 2 * DAY)
    test.assertEqual("dseen,request", kinds(cards), "a request: Devon is on another player")
    test.assertEqual(KITT, cards[1].s)
    test.assertEqual(DEVON, cards[1].v)
    test.assertFalse(node.sightings:Verification(playerIdOf(node, DEVON)).verified)
end)

test.test("discord sightings: at most one last-seen update per player per day, and verification never expires",
    function()
        local _, node = setup()
        local kitt = playerIdOf(node, KITT)
        node.sightings:Observe(line(), BONNIE, NOW)
        handle(node, NOW + 5)

        test.assertEqual(0, #node.sightings:Observe(line(), BONNIE, NOW + 60), "seen within the day")
        test.assertEqual(0, #node.sightings:Observe(line(), GM, NOW + DAY - 1), "by anyone")
        test.assertEqual("dseen", kinds(node.sightings:Observe(line(), GM, NOW + DAY)))
        test.assertEqual(0, #node.sightings:Observe(line(), BONNIE, NOW + DAY + 10))

        -- Years later, still verified, and the first sighting kept.
        local verification = node.sightings:Verification(kitt)
        test.assertTrue(verification.verified)
        test.assertEqual(NOW, verification.first.at)
        test.assertEqual(NOW + DAY, verification.last.at)
        test.assertEqual(GM, verification.last.by)
    end)

test.test("discord sightings: first verified keeps the earliest and last seen the newest, in any order", function()
    local addon = load()
    local a, b = newAddOn(addon), newAddOn(addon)
    local early = { k = "dfirst", s = KITT, v = "", t = NOW, a = GM, g = NOW }
    local late = { k = "dfirst", s = KITT, v = KITT, t = NOW + 50, a = BONNIE, g = NOW + 50 }
    local seenEarly = { k = "dseen", s = KITT, v = "", t = NOW, a = GM, g = NOW }
    local seenLate = { k = "dseen", s = KITT, v = KITT, t = NOW + 50, a = BONNIE, g = NOW + 50 }
    a.store:Merge(early)
    a.store:Merge(late)
    a.store:Merge(seenEarly)
    a.store:Merge(seenLate)
    b.store:Merge(late)
    b.store:Merge(early)
    b.store:Merge(seenLate)
    b.store:Merge(seenEarly)

    local index
    for index, node in ipairs({ a, b }) do
        local verification = node.sightings:Verification(playerIdOf(node, KITT))
        test.assertEqual(NOW, verification.first.at, "add-on " .. index)
        test.assertEqual(GM, verification.first.by)
        test.assertEqual(NOW + 50, verification.last.at)
        test.assertEqual(BONNIE, verification.last.by)
    end
end)

test.test("discord sightings: a bridged name that differs from the anchored player's ID replaces it", function()
    local _, node = setup()
    local kitt = playerIdOf(node, KITT)
    node.sightings:Observe(line(), BONNIE, NOW)
    handle(node, NOW + 5)

    local cards = node.sightings:Observe(line({ discordId = "FinalAsgard2" }), BONNIE, NOW + 60)
    test.assertEqual("request", kinds(cards), "seen within the day: only the request")
    test.assertEqual(0, #node.sightings:Observe(line({ discordId = "FinalAsgard2" }), BONNIE, NOW + 70),
        "never asked twice")
    local written, changes = handle(node, NOW + 80)
    test.assertEqual("discord,receipt", kinds(written))
    test.assertEqual("FinalAsgard2", (node.partition:PlayerProfileText(kitt, "discord")))
    test.assertEqual(1, #changes)
    test.assertEqual(KITT, changes[1].character)
    test.assertEqual("FinalAsgard", changes[1].from)
    test.assertEqual("FinalAsgard2", changes[1].to)
    test.assertTrue(node.sightings:Verification(kitt).locked, "still locked")
end)

test.test("discord sightings: a renamed member, its ID made from its name, carries the player over", function()
    local _, node = setup()
    local kitt = playerIdOf(node, KITT)
    node.sightings:Observe(line({ memberId = "name:finalasgard" }), BONNIE, NOW)
    handle(node, NOW + 5)

    -- A new Discord name is a new member ID; the linked character still
    -- names the player.
    node.sightings:Observe(line({ discordId = "NewName", memberId = "name:newname" }), BONNIE, NOW + 60)
    handle(node, NOW + 80)
    test.assertEqual("NewName", (node.partition:PlayerProfileText(kitt, "discord")))
    test.assertEqual(kitt, node.sightings:AnchoredPlayer("name:newname"))
    test.assertTrue(node.sightings:Verification(kitt).locked, "still locked")
    test.assertTrue(node.sightings:Verification(kitt).verified)
end)

test.test("discord sightings: a bridge request's receipt isn't told to the reporter", function()
    local addon, node = setup()
    node.sightings:Observe(line(), BONNIE, NOW)
    handle(node, NOW + 5)

    test.assertEqual(0, #addon.Requests.Create(node.roster):Outcomes(BONNIE))
end)

test.test("discord sightings: anyone's add-on may write a sighting, only an officer's the member anchor", function()
    local addon = load()
    local rules = addon.CardRules.Create({
        isOfficer = function(key)
            return key == OFFICER
        end,
        now = function()
            return NOW
        end,
    })
    local function card(kind, author, value)
        return { k = kind, s = KITT, v = value or "", t = NOW, a = author, g = NOW }
    end

    test.assertTrue(rules:Judge(card("dfirst", BONNIE)))
    test.assertTrue(rules:Judge(card("dseen", BONNIE, MICHAEL)))
    test.assertTrue(rules:Judge(card("dmember", OFFICER, "0x02E1A")))
    local ok, why = rules:Judge(card("dmember", BONNIE, "0x02E1A"))
    test.assertFalse(ok)
    test.assertEqual(addon.CardRules.REFUSED_NOT_OFFICER, why)
    test.assertFalse(rules:Judge(card("dseen", BONNIE, string.rep("x", 65))))
    test.assertFalse(rules:Judge(card("dmember", OFFICER, "a|b")))
end)

-- Linking alts and merge offers -------------------------------------------------

-- Kitt's player anchored to the member, as the first sighting leaves it.
local function anchored()
    local addon, node = setup()
    node.sightings:Observe(line(), BONNIE, NOW)
    handle(node, NOW + 5)
    return addon, node
end

local function events(changes)
    local list = {}
    local index
    for index = 1, #changes do
        local change = changes[index]
        table.insert(list, change.type .. " " .. change.character .. (change.into and (" into " .. change.into) or ""))
    end
    return table.concat(list, ",")
end

test.test("discord bridge: a lone character the anchored member is seen on is linked as an alt", function()
    local _, node = anchored()
    local kitt = playerIdOf(node, KITT)

    node.sightings:Observe(line({ linkedName = "Devon-Area52" }), BONNIE, NOW + 60)
    local written, changes = handle(node, NOW + 70)
    test.assertEqual("belongs,receipt", kinds(written))
    test.assertEqual(DEVON, written[1].s)
    test.assertEqual(OFFICER, written[1].a, "applied by an officer's add-on")
    test.assertEqual("link " .. DEVON .. " into " .. KITT, events(changes))
    test.assertEqual("FinalAsgard", changes[1].discordId)
    test.assertEqual(kitt, playerIdOf(node, DEVON))
    test.assertEqual(KITT, node.partition:GetPlayer(kitt).main, "the main never changes")
    test.assertEqual(0, #node.sightings:Offers())
end)

test.test("discord bridge: a character of a player with others raises a merge offer, and nothing merges", function()
    local _, node = anchored()
    -- Bonnie's player also has Devon.
    node.store:Write("belongs", DEVON, BONNIE, OFFICER, NOW + 10)
    node.roster:Rebuild(OFFICER, NOW + 10, "local")
    local bonnie = playerIdOf(node, BONNIE)

    node.sightings:Observe(line({ linkedName = "Devon-Area52" }), GM, NOW + 60)
    local written, changes = handle(node, NOW + 70)
    test.assertEqual("doffer,receipt", kinds(written))
    test.assertEqual(0, #changes)
    test.assertEqual(bonnie, playerIdOf(node, DEVON), "nobody moved")
    test.assertEqual(bonnie, playerIdOf(node, BONNIE))

    local offers = node.sightings:Offers()
    test.assertEqual(1, #offers)
    test.assertEqual("char", offers[1].kind)
    test.assertEqual(DEVON, offers[1].key)
    test.assertEqual(bonnie, offers[1].from)
    test.assertEqual(playerIdOf(node, KITT), offers[1].into)
    local text = node.sightings:OfferText(offers[1], function(key)
        return key
    end, function(at)
        return "at " .. at
    end)
    test.assertEqual("FinalAsgard talked from Discord on " .. DEVON, text.head)
    test.assertContains(text.body, "Same Battle.net account")
    test.assertEqual("Seen by " .. GM .. " · at " .. (NOW + 70), text.seen)
    test.assertEqual("Merge " .. BONNIE .. " into " .. KITT, text.action)

    -- An officer merges: the offer is gone.
    node.service:SetMainPlayer(DEVON, playerIdOf(node, KITT))
    node.service:SetMainPlayer(BONNIE, playerIdOf(node, KITT))
    test.assertEqual(0, #node.sightings:Offers())
end)

test.test("discord bridge: \"Different people\" writes the split marker, and the pair is never offered again",
    function()
    local _, node = anchored()
    node.store:Write("belongs", DEVON, BONNIE, OFFICER, NOW + 10)
    node.roster:Rebuild(OFFICER, NOW + 10, "local")
    node.sightings:Observe(line({ linkedName = "Devon-Area52" }), GM, NOW + 60)
    handle(node, NOW + 70)

    local card = node.sightings:Separate(node.sightings:Offers()[1], OFFICER, NOW + 80)
    test.assertEqual("dsplit", card.k)
    test.assertEqual("0x02E1A|" .. DEVON, card.s)
    test.assertEqual(0, #node.sightings:Offers())

    -- Seen there again, by someone else: nothing is linked or offered.
    node.sightings:Observe(line({ linkedName = "Devon-Area52" }), MICHAEL, NOW + 2 * DAY)
    local written = handle(node, NOW + 2 * DAY + 5)
    test.assertEqual("receipt", kinds(written))
    test.assertEqual(0, #node.sightings:Offers())
end)

test.test("discord bridge: a split marker blocks linking a lone character", function()
    local _, node = anchored()
    node.store:Write("dsplit", "0x02E1A|" .. DEVON, "1", OFFICER, NOW + 10)

    node.sightings:Observe(line({ linkedName = "Devon-Area52" }), BONNIE, NOW + 60)
    local written = handle(node, NOW + 70)
    test.assertEqual("receipt", kinds(written))
    test.assertFalse(playerIdOf(node, DEVON) == playerIdOf(node, KITT))
end)

test.test("discord bridge: a bridged name another player has as their Discord ID raises the merge offer", function()
    local _, node = setup()
    node.partition:SetProfileText(DEVON, "discord", " finalasgard", NOW - 50, OFFICER)
    node.store:Write("discord", DEVON, " finalasgard", OFFICER, NOW - 50)

    -- Kitt's character is the one last online, so Kitt is anchored.
    node.sightings:Observe(line(), BONNIE, NOW)
    local written = handle(node, NOW + 5)
    test.assertEqual("dmember,discord,doffer,receipt", kinds(written))
    local offers = node.sightings:Offers()
    test.assertEqual(1, #offers)
    test.assertEqual("id", offers[1].kind)
    test.assertEqual(playerIdOf(node, DEVON), offers[1].from)
    test.assertEqual(playerIdOf(node, KITT), offers[1].into)
    test.assertEqual("FinalAsgard is the Discord ID of two players", node.sightings:OfferText(offers[1],
        function(key)
            return key
        end, tostring).head)
    test.assertFalse(playerIdOf(node, DEVON) == playerIdOf(node, KITT), "nothing merged")

    -- Once Devon's ID is fixed by hand, the offer goes away.
    node.store:Write("discord", DEVON, "devon", OFFICER, NOW + 10)
    node.roster:Rebuild(OFFICER, NOW + 10, "local")
    test.assertEqual(0, #node.sightings:Offers())
end)

test.test("discord bridge: a report older than the Discord ID it would replace leaves the ID alone", function()
    local _, node = anchored()
    local kitt = playerIdOf(node, KITT)
    node.store:Write("discord", KITT, "Newer", OFFICER, NOW + 200)
    node.roster:Rebuild(OFFICER, NOW + 200, "local")

    node.sightings:Observe(line({ discordId = "Older" }), GM, NOW + 100)
    local written, changes = handle(node, NOW + 300)
    test.assertEqual("receipt", kinds(written))
    test.assertEqual(0, #changes, "no Guild Log entry either")
    test.assertEqual("Newer", (node.partition:PlayerProfileText(kitt, "discord")))
end)

test.test("discord bridge: seen again after an officer's newer ID outdated the report, the bridge's ID wins",
    function()
    local _, node = anchored()
    local kitt = playerIdOf(node, KITT)
    node.sightings:Observe(line({ discordId = "NameA" }), GM, NOW + 100)
    node.store:Write("discord", KITT, "NameB", OFFICER, NOW + 200)
    node.roster:Rebuild(OFFICER, NOW + 200, "local")
    handle(node, NOW + 300)
    test.assertEqual("NameB", (node.partition:PlayerProfileText(kitt, "discord")), "the older report")

    local cards = node.sightings:Observe(line({ discordId = "NameA" }), GM, NOW + 400)
    test.assertEqual("request", kinds(cards))
    handle(node, NOW + 500)
    test.assertEqual("NameA", (node.partition:PlayerProfileText(kitt, "discord")))
    -- Asked once: the ID matches now.
    test.assertEqual("", kinds(node.sightings:Observe(line({ discordId = "NameA" }), GM, NOW + 600)))
end)

test.test("discord bridge: a bridge request with no Discord member is unreadable", function()
    local addon, node = setup()
    local plan = addon.RequestEngine.Plan(node.store, node.roster.projection or addon.RosterProjection.Project(
        node.store, {}), { s = GM .. "|bridge", v = addon.RequestEngine.ValueOf(KITT, "FinalAsgard"), t = NOW })
    test.assertEqual(addon.RequestEngine.STATUS_REJECTED, plan.status)
    test.assertEqual(addon.RequestEngine.REASON_UNREADABLE, plan.reason)
end)

test.test("discord bridge: a member's add-on only asks; it never links or offers by itself", function()
    local _, node = anchored()
    local cards = node.sightings:Observe(line({ linkedName = "Devon-Area52" }), BONNIE, NOW + 60)
    test.assertEqual("request", kinds(cards))
    test.assertFalse(playerIdOf(node, DEVON) == playerIdOf(node, KITT), "until an officer's add-on applies it")
end)

-- Splitting a shared Battle.net account ----------------------------------------

-- Kitt (with alt Michael) anchored to the member; Michael is split off.
local function split(keep)
    local addon, node = anchored()
    local choice = node.sightings:SplitChoice(MICHAEL)
    node.service:Detach(MICHAEL)
    node.store:Write("belongs", MICHAEL, MICHAEL .. "#1", OFFICER, NOW + 100)
    node.roster:Rebuild(OFFICER, NOW + 100, "local")
    local cards = node.sightings:Split(choice, keep, OFFICER, NOW + 100)
    node.roster:Rebuild(OFFICER, NOW + 100, "local")
    return addon, node, choice, cards
end

test.test("discord split: the choice names the member, the Discord ID and the player's other characters", function()
    local _, node = anchored()
    local choice = node.sightings:SplitChoice(MICHAEL)
    test.assertEqual("0x02E1A", choice.memberId)
    test.assertEqual("FinalAsgard", choice.discordId)
    test.assertEqual(KITT, choice.playerSide[1])

    -- A player with no anchor asks nothing.
    local _, plain = setup()
    test.assertEqual(nil, plain.sightings:SplitChoice(MICHAEL))
end)

test.test("discord split: the player keeps the Discord identity, and the bridge never links the pair again",
    function()
    local _, node = split("player")
    local kitt, michael = playerIdOf(node, KITT), playerIdOf(node, MICHAEL)
    test.assertFalse(kitt == michael)
    test.assertEqual("1", node.store:Value("dsplit", "0x02E1A|" .. MICHAEL))

    local kept = node.sightings:Verification(kitt)
    test.assertTrue(kept.verified)
    test.assertTrue(kept.locked)
    test.assertEqual("FinalAsgard", (node.partition:PlayerProfileText(kitt, "discord")))
    local left = node.sightings:Verification(michael)
    test.assertFalse(left.verified)
    test.assertFalse(left.locked)
    test.assertEqual(nil, (node.partition:PlayerProfileText(michael, "discord")))

    -- Seen on Michael again: no link, no offer.
    node.sightings:Observe(line({ linkedName = "Michael-Area52" }), BONNIE, NOW + 2 * DAY)
    local written = handle(node, NOW + 2 * DAY + 5)
    test.assertEqual("receipt", kinds(written))
    test.assertFalse(playerIdOf(node, MICHAEL) == playerIdOf(node, KITT))
    test.assertEqual(0, #node.sightings:Offers())

    -- An officer can still link them by hand.
    test.assertTrue(node.service:SetMainPlayer(MICHAEL, playerIdOf(node, KITT)))
    test.assertEqual(playerIdOf(node, KITT), playerIdOf(node, MICHAEL))
end)

test.test("discord split: the character split off keeps the Discord identity, with the sightings as they were",
    function()
    local _, node = split("character")
    local kitt, michael = playerIdOf(node, KITT), playerIdOf(node, MICHAEL)

    local moved = node.sightings:Verification(michael)
    test.assertTrue(moved.verified)
    test.assertTrue(moved.locked)
    test.assertEqual("0x02E1A", moved.memberId)
    test.assertEqual(NOW, moved.first.at, "first verified as it was")
    test.assertEqual(BONNIE, moved.first.by, "by who saw it")
    test.assertEqual("FinalAsgard", (node.partition:PlayerProfileText(michael, "discord")))
    test.assertEqual(michael, node.sightings:AnchoredPlayer("0x02E1A"))

    local left = node.sightings:Verification(kitt)
    test.assertFalse(left.verified)
    test.assertFalse(left.locked)
    test.assertEqual(nil, (node.partition:PlayerProfileText(kitt, "discord")))

    -- A later sighting of Kitt by someone else's member verifies Kitt anew.
    node.sightings:Observe(line({ memberId = "0xKITT", discordId = "KittReal", linkedName = "Kitt-Area52" }), GM,
        NOW + 3 * DAY)
    test.assertTrue(node.sightings:Verification(kitt).verified)
end)

test.test("discord split: the other side of the pair is never linked back either", function()
    local _, node = split("character")
    test.assertEqual("1", node.store:Value("dsplit", "0x02E1A|" .. KITT))

    -- Seen on Kitt, alone in its player now: no link, no offer.
    node.sightings:Observe(line(), GM, NOW + 2 * DAY)
    local written = handle(node, NOW + 2 * DAY + 5)
    test.assertEqual("receipt", kinds(written))
    test.assertFalse(playerIdOf(node, KITT) == playerIdOf(node, MICHAEL))
end)

test.test("discord split: every split writes the losers' reset anew, sightings or not", function()
    local _, node = anchored()
    local choice = node.sightings:SplitChoice(MICHAEL)
    -- Michael has no sightings of its own.
    test.assertEqual(nil, node.store:Get("dseen", MICHAEL))
    node.sightings:Split(choice, "player", OFFICER, NOW + 100)
    test.assertEqual(NOW + 100, node.store:Get("dreset", MICHAEL).t)
    node.sightings:Split(choice, "player", OFFICER, NOW + 400)
    test.assertEqual(NOW + 400, node.store:Get("dreset", MICHAEL).t, "restamped")
end)

test.test("discord split: a keeper reset by an earlier split gets its verification back", function()
    local _, node = split("character")
    -- Kitt lost it; then joins Michael's player by hand, and is split off
    -- again, keeping the Discord identity this time.
    node.store:Write("belongs", KITT, MICHAEL .. "#1", OFFICER, NOW + 200)
    node.roster:Rebuild(OFFICER, NOW + 200, "local")
    test.assertEqual(playerIdOf(node, MICHAEL), playerIdOf(node, KITT))
    local choice = node.sightings:SplitChoice(KITT)
    node.service:Detach(KITT)
    node.store:Write("belongs", KITT, KITT .. "#2", OFFICER, NOW + 300)
    node.roster:Rebuild(OFFICER, NOW + 300, "local")
    node.sightings:Split(choice, "character", OFFICER, NOW + 300)
    node.roster:Rebuild(OFFICER, NOW + 300, "local")

    local back = node.sightings:Verification(playerIdOf(node, KITT))
    test.assertTrue(back.verified)
    test.assertTrue(back.locked)
    test.assertEqual(NOW, back.first.at, "first verified as it was")
end)

test.test("discord sightings: seen again after a split reset its first sighting, the player is verified", function()
    local _, node = setup()
    local bonnie = playerIdOf(node, BONNIE)
    node.store:Write("dfirst", BONNIE, "", GM, NOW)
    node.store:Write("dreset", BONNIE, "1", OFFICER, NOW + 10)
    test.assertFalse(node.sightings:Verification(bonnie).verified)

    node.store:Write("dseen", BONNIE, "", GM, NOW + 20)
    local verification = node.sightings:Verification(bonnie)
    test.assertTrue(verification.verified)
    test.assertEqual(NOW + 20, verification.first.at)
end)

test.test("discord bridge: linking an alt into a player with no main card keeps its main", function()
    local _, node = split("character")
    local michael = playerIdOf(node, MICHAEL)
    test.assertEqual(MICHAEL, node.partition:GetPlayer(michael).main)

    -- Devon (level 75) is alone, and higher than Michael (70).
    node.sightings:Observe(line({ linkedName = "Devon-Area52" }), BONNIE, NOW + 2 * DAY)
    handle(node, NOW + 2 * DAY + 5)
    test.assertEqual(michael, playerIdOf(node, DEVON))
    test.assertEqual(MICHAEL, node.partition:GetPlayer(michael).main, "the main never changes")
end)

test.test("discord bridge: merge offers come from one walk of the member cards, the same as looking each one up",
    function()
        local addon, node = setup()
        local engine = addon.RequestEngine
        -- m1 on Kitt and on Devon at the same moment: the greater author's
        -- card wins the tie.
        node.store:Write("dmember", KITT, "m1", OFFICER, NOW + 1)
        node.store:Write("dmember", DEVON, "m1", GM, NOW + 1)
        -- Bonnie's member card named m2, then was replaced by m3: m2 is
        -- left with the officer's older card.
        node.store:Write("dmember", OFFICER, "m2", OFFICER, NOW + 1)
        node.store:Write("dmember", BONNIE, "m2", OFFICER, NOW + 2)
        node.store:Write("dmember", BONNIE, "m3", OFFICER, NOW + 3)
        local function offer(memberId, key, at)
            node.store:Write("doffer", memberId .. "|" .. key, engine.OfferValue("char", GM, "FinalAsgard"), OFFICER,
                at)
        end
        offer("m1", BONNIE, NOW + 10)
        offer("m2", DEVON, NOW + 11)
        offer("m3", GM, NOW + 12)
        offer("m1", MICHAEL, NOW + 13)
        offer("m9", DEVON, NOW + 14)

        local walks = 0
        local each = node.store.Each
        node.store.Each = function(store, kind, callback)
            if kind == "dmember" then
                walks = walks + 1
            end
            return each(store, kind, callback)
        end
        local offers = node.sightings:Offers()
        node.store.Each = nil
        test.assertEqual(1, walks, "one walk for every offer")

        local shown = {}
        local index
        for index = 1, #offers do
            local into = offers[index].into
            test.assertEqual(node.sightings:AnchoredPlayer(offers[index].memberId), into, offers[index].subject)
            table.insert(shown, offers[index].subject .. ">" .. tostring(into))
        end
        test.assertEqual(table.concat({
            "m3|" .. GM .. ">" .. playerIdOf(node, BONNIE),
            "m2|" .. DEVON .. ">" .. playerIdOf(node, OFFICER),
            "m1|" .. BONNIE .. ">" .. playerIdOf(node, KITT),
        }, ","), table.concat(shown, ","), "Kitt's own character and an unanchored member aren't offered")
    end)
