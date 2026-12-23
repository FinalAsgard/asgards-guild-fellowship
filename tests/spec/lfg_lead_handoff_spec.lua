local test = require("tests.test_helper")

local function load()
    return test.newAddon("Core/LfgProtocol.lua", "Core/LfgRun.lua", "Core/LfgListing.lua", "Core/ZoneLevels.lua",
        "Core/LfgRelevance.lua", "Core/LfgReach.lua", "Core/LfgBoard.lua", "Core/LfgTrigger.lua",
        "Core/LfgLeadHandoff.lua")
end

local STRAT = { kind = "dungeon", dungeon = { id = "strat", name = "Stratholme", minLevel = 58, maxLevel = 60 } }

-- A listing started at 100 for `purpose`, shared with partners, with a note.
local function listed(addon, purpose)
    local listing = addon.LfgListing.Create()
    test.assertTrue(listing:Start(purpose or STRAT, "Live side", 100, true, true, nil, "tool"))
    listing:SetShared(false)
    return listing
end

-- The message the old leader whispers, as the new leader would hear it.
local function handOver(addon, listing)
    local fields = addon.LfgLeadHandoff.Message(listing:State())
    test.assertTrue(fields ~= nil)
    return addon.LfgProtocol.Lead(fields)
end

-- What's built ----------------------------------------------------------------------

test.test("lfg lead handoff: the hand-off carries every field of the listing", function()
    local addon = load()
    local listing = listed(addon)
    listing:HoldSlot({ name = "Zap", role = "healer", classToken = "MAGE", level = 59 })
    listing:Hold({ { name = "Tool", classToken = "WARRIOR", level = 60, role = "tank" },
        { name = "Hammer", classToken = "PALADIN", level = 60, role = "healer" } })
    local message = handOver(addon, listing)

    test.assertEqual("lfg-lead", message.t)
    test.assertTrue(addon.LfgProtocol.IsValid(message))
    test.assertEqual(listing:PartyId(), message.pi)
    test.assertEqual("dungeon", message.k)
    test.assertEqual("Stratholme", message.p)
    test.assertEqual("strat", message.di)
    test.assertEqual(58, message.lo)
    test.assertEqual(60, message.hi)
    test.assertEqual("Live side", message.no)
    test.assertEqual(nil, message.sh)
    test.assertEqual(true, message.gs)
    test.assertEqual(100, message.la)
    test.assertEqual(listing:Instance(), message.li)
    test.assertEqual(2, #message.hm)
    test.assertEqual("Tool", message.hm[1].n)
    test.assertEqual("healer", message.hs[1].r)

    local state = addon.LfgLeadHandoff.State(message)
    test.assertEqual(listing:PartyId(), state.partyId)
    test.assertEqual("strat", state.purpose.dungeon.id)
    test.assertEqual(false, state.shared)
    test.assertEqual(100, state.startedAt)
    test.assertEqual(listing:Instance(), state.instance)
    test.assertEqual("Zap", state.heldSlots[1].name)
    test.assertEqual("Hammer", state.held[2].name)
end)

test.test("lfg lead handoff: every kind of purpose, a run's range and chosen dungeon, and a shared flag go over", function()
    local addon = load()
    local purposes = {
        { kind = "questing", zone = "Duskwood", minLevel = 20, maxLevel = 30 },
        { kind = "raid" },
        { kind = "other", text = "Fishing contest" },
        { kind = "run", range = { "strat", "scholo" }, text = "Gear runs", minLevel = 1, maxLevel = 60 },
    }
    local index
    for index = 1, #purposes do
        local listing = addon.LfgListing.Create()
        test.assertTrue(listing:Start(purposes[index], nil, 5, true, nil, nil, "tool"))
        listing:SetShared(true)
        if purposes[index].kind == "run" then
            listing:ChooseRun({ id = "scholo", name = "Scholomance", minLevel = 58, maxLevel = 60 })
        end
        local message = handOver(addon, listing)
        test.assertTrue(addon.LfgProtocol.IsValid(message))
        local state = addon.LfgLeadHandoff.State(message)
        test.assertEqual(purposes[index].kind, state.purpose.kind)
        test.assertEqual(true, state.shared)
        test.assertEqual(false, state.guessed)
        if purposes[index].kind == "run" then
            test.assertEqual("scholo", state.runChosenId)
            test.assertEqual("strat,scholo", table.concat(state.purpose.range, ","))
            test.assertEqual("Gear runs", state.purpose.text)
        end
        if purposes[index].kind == "questing" then
            test.assertEqual("Duskwood", state.purpose.zone)
            test.assertEqual(30, state.purpose.maxLevel)
        end
        -- The new leader's listing is the old one's, by LfgListing's TakeOver.
        local taken = addon.LfgListing.Create()
        test.assertTrue(taken:TakeOver(state, 999, "hammer"))
        test.assertEqual(listing:PartyId(), taken:PartyId())
    end
end)

test.test("lfg lead handoff: a message that isn't a whole listing is refused", function()
    local addon = load()
    local message = handOver(addon, listed(addon))
    test.assertTrue(addon.LfgLeadHandoff.State(message) ~= nil)
    local broken = addon.LfgProtocol.Lead({ pi = message.pi, k = "dungeon", p = "Stratholme", la = 1 })
    test.assertFalse(addon.LfgProtocol.IsValid(broken))
    test.assertEqual(nil, addon.LfgLeadHandoff.State(broken))
    test.assertEqual(nil, addon.LfgLeadHandoff.State(addon.LfgProtocol.Lead({ k = "raid", la = 1 })))
    test.assertEqual(nil, addon.LfgLeadHandoff.State(addon.LfgProtocol.Ask(nil, 60)))
    test.assertEqual("bad fields", addon.LfgProtocol.Problem(broken))
end)

-- Restore ----------------------------------------------------------------------------

test.test("lfg lead handoff: a same-party hand-off restores the missing role and kept-open run answer only", function()
    local addon = load()
    local listing = listed(addon)
    listing:Post("healer")
    local state = addon.LfgLeadHandoff.State(handOver(addon, listing))
    local inferred = addon.LfgListing.Create()
    test.assertTrue(inferred:TakeOver({ partyId = state.partyId, purpose = state.purpose }, 999, "hammer"))
    test.assertTrue(inferred:Restore(state))
    test.assertEqual("healer", inferred:State().openRole)
    -- What the listing already set stays, and a second restore changes nothing.
    inferred:Post("tank")
    test.assertFalse(inferred:Restore(state))
    test.assertEqual("tank", inferred:State().openRole)
    test.assertFalse(addon.LfgListing.Create():Restore(state), "an unlisted one restores nothing")

    local run = addon.LfgListing.Create()
    local purpose = { kind = "run", range = { "strat", "scholo" }, text = "Gear runs", minLevel = 1, maxLevel = 60 }
    test.assertTrue(run:Start(purpose, nil, 5, true, nil, nil, "tool"))
    run:ChooseRun(nil)
    local runState = addon.LfgLeadHandoff.State(handOver(addon, run))
    local same = addon.LfgListing.Create()
    test.assertTrue(same:Start(purpose, nil, 6, true, nil, nil, "tool"))
    test.assertFalse(same:RunAnswered())
    test.assertTrue(same:Restore(runState))
    test.assertTrue(same:RunAnswered())
    -- A range edited since stays open.
    local edited = addon.LfgListing.Create()
    test.assertTrue(edited:Start({ kind = "run", range = { "scholo" }, text = "Gear runs", minLevel = 1,
        maxLevel = 60 }, nil, 6, true, nil, nil, "tool"))
    test.assertFalse(edited:Restore(runState))
    test.assertFalse(edited:RunAnswered())
end)

-- TakeOver ---------------------------------------------------------------------------

test.test("lfg lead handoff: the role posted for and a run kept open to any dungeon go over", function()
    local addon = load()
    local listing = listed(addon)
    listing:Post("healer")
    local message = handOver(addon, listing)
    test.assertTrue(addon.LfgProtocol.IsValid(message))
    local taken = addon.LfgListing.Create()
    test.assertTrue(taken:TakeOver(addon.LfgLeadHandoff.State(message), 999, "hammer"))
    local four = { { name = "Hammer", isPlayer = true, role = "tank" }, { name = "A", role = "dps" },
        { name = "B", role = "dps" }, { name = "C" } }
    test.assertEqual("healer", table.concat(taken:Announcement(four).r, ","))

    local run = addon.LfgListing.Create()
    test.assertTrue(run:Start({ kind = "run", range = { "strat", "scholo" }, text = "Gear runs", minLevel = 1,
        maxLevel = 60 }, nil, 5, true, nil, nil, "tool"))
    run:ChooseRun(nil)
    test.assertTrue(run:RunAnswered())
    message = handOver(addon, run)
    test.assertTrue(addon.LfgProtocol.IsValid(message))
    test.assertEqual(true, message.ra)
    local carried = addon.LfgListing.Create()
    test.assertTrue(carried:TakeOver(addon.LfgLeadHandoff.State(message), 999, "hammer"))
    test.assertTrue(carried:RunAnswered())
    test.assertEqual(nil, carried:RunChosen())
    -- Only a run can be kept open, and only a known role posted.
    message.k, message.rr, message.p = "raid", nil, nil
    test.assertFalse(addon.LfgProtocol.IsValid(message))
    test.assertFalse(addon.LfgProtocol.IsValid(addon.LfgProtocol.Lead({ pi = "x", k = "raid", la = 1, op = "bard" })))
end)

test.test("lfg listing: taking a listing over keeps its party ID, shared flag, instance and listing time", function()
    local addon = load()
    local old = listed(addon)
    local state = addon.LfgLeadHandoff.State(handOver(addon, old))
    local listing = addon.LfgListing.Create()
    test.assertTrue(listing:TakeOver(state, 5000, "hammer"))

    test.assertEqual(old:PartyId(), listing:PartyId())
    test.assertEqual(false, listing:Shared())
    test.assertEqual(old:Instance(), listing:Instance())
    test.assertEqual(100, listing:StartedAt())
    test.assertEqual("Live side", listing:Note())
    test.assertTrue(listing:Guessed())
    local fields = listing:Announcement({ { name = "Hammer", isPlayer = true, role = "healer" } })
    test.assertEqual(old:PartyId(), fields.pi)
    test.assertEqual("strat", fields.di)
    test.assertEqual(old:Instance(), fields.li)

    -- Start, unlike it, begins a new listing.
    local started = addon.LfgListing.Create()
    test.assertTrue(started:Start(STRAT, nil, 5000, true, nil, nil, "hammer"))
    test.assertTrue(started:Instance() ~= old:Instance())
    test.assertTrue(started:PartyId() ~= old:PartyId())

    -- Ending it forgets the carried instance.
    listing:End()
    test.assertTrue(listing:Start(STRAT, nil, 6000, true, nil, nil, "hammer"))
    test.assertEqual("6000.2", listing:Instance())
    test.assertFalse(addon.LfgListing.Create():TakeOver({ purpose = { kind = "dungeon" } }, 1, "x"))
end)

test.test("lfg listing: a state with no party ID gets one, and held slots stay held", function()
    local addon = load()
    local listing = addon.LfgListing.Create()
    test.assertTrue(listing:TakeOver({ purpose = STRAT, startedAt = 30, heldSlots = { { name = "Zap" } } }, 99, "hammer"))
    test.assertEqual(addon.LfgListing.NewPartyId("hammer", 30), listing:PartyId())
    test.assertEqual("Zap", listing:HeldSlots()[1].name)
    test.assertEqual(nil, addon.LfgListing.Create():State())
end)

-- Who takes it --------------------------------------------------------------------------

test.test("lfg lead handoff: accepted only from a member of the party, while leading", function()
    local handoff = load().LfgLeadHandoff
    test.assertTrue(handoff.Accept({ fromParty = true, leading = true, partyId = "a@1" }))
    local ok, why = handoff.Accept({ fromParty = false, leading = true, partyId = "a@1" })
    test.assertFalse(ok)
    test.assertEqual("not from your party", why)
    ok, why = handoff.Accept({ fromParty = true, leading = false, partyId = "a@1" })
    test.assertFalse(ok)
    test.assertEqual("you don't lead the party", why)
    ok, why = handoff.Accept({ fromParty = true, leading = true, listedAs = "a@1", partyId = "a@1" })
    test.assertFalse(ok)
    test.assertEqual("already yours", why)
    ok, why = handoff.Accept({ fromParty = true, leading = true, listedAs = "b@2", partyId = "a@1" })
    test.assertFalse(ok)
    test.assertEqual("you list another party", why)
    test.assertFalse(handoff.Accept(nil))
end)

test.test("lfg lead handoff: the party's board entry, by party ID, else its lister in my party with the same members",
function()
    local handoff = load().LfgLeadHandoff
    local listings = {
        { leader = "Stranger", partyId = nil, members = { { name = "Stranger" }, { name = "Zap" } } },
        { leader = "Tool", partyId = "tool@100", members = { { name = "Tool" }, { name = "Hammer" } } },
    }
    local facts = { names = { "Tool", "Hammer" }, others = { "Tool" } }
    test.assertEqual("tool@100", handoff.FindParty(listings, facts).partyId)
    -- By its party ID, whoever lists it.
    test.assertEqual("tool@100", handoff.FindParty(listings, { partyId = "tool@100", names = {}, others = {} }).partyId)
    -- Its lister is in my party but the members don't overlap: not mine.
    test.assertEqual(nil, handoff.FindParty(listings, { names = { "Tool", "Bolt" }, others = { "Tool" } }))
    -- Its members overlap but its lister isn't in my party.
    test.assertEqual(nil, handoff.FindParty(listings, { names = { "Hammer", "Zap" }, others = { "Zap" } }))
    test.assertEqual(nil, handoff.FindParty({}, facts))
end)

-- The old leader ------------------------------------------------------------------------

test.test("lfg lead handoff: the old leader withdraws on hearing the party's listing, and remembers where it went",
function()
    local handoff = load().LfgLeadHandoff
    local old = handoff.Create()
    test.assertEqual(nil, old:Pending())
    local serial = old:Begin("tool@100", 50)
    test.assertEqual("tool@100", old:Pending().partyId)
    -- Begun again for the same party: the same hand-off.
    test.assertEqual(serial, old:Begin("tool@100", 52))
    test.assertFalse(old:Heard("other@1", "k", "Other", 60))
    test.assertTrue(old:Heard("tool@100", "hammer", "Hammer-Camelot", 60))
    test.assertEqual(nil, old:Pending())
    test.assertEqual("hammer", old:Moved(61).key)
    test.assertEqual("Hammer-Camelot", old:Moved(61).sender)
    test.assertEqual("tool@100", old:Moved(60 + handoff.MOVED_SECONDS - 1).partyId)
    test.assertEqual(nil, old:Moved(60 + handoff.MOVED_SECONDS))
    test.assertEqual(300, handoff.MOVED_SECONDS)
    -- The party came back and the lead goes on again: the earlier leader
    -- isn't where it went any more.
    old:Begin("tool@100", 70)
    test.assertEqual(nil, old:Moved(71))
    -- A listing of the party isn't a contact's.
    test.assertTrue(handoff.ListsParty({ pi = "tool@100" }, "tool@100"))
    test.assertFalse(handoff.ListsParty({ pi = "tool@100", ct = true }, "tool@100"))
    test.assertFalse(handoff.ListsParty({}, "tool@100"))
end)

test.test("lfg lead handoff: with nothing heard in time the old leader stays contact until the new leader lists",
function()
    local handoff = load().LfgLeadHandoff
    test.assertEqual(10, handoff.LEAD_HANDOFF_SECONDS)
    local old = handoff.Create()
    local serial = old:Begin("tool@100", 0)
    test.assertFalse(old:IsContact())
    test.assertFalse(old:Timeout(serial + 1))
    test.assertTrue(old:Timeout(serial))
    test.assertTrue(old:IsContact())
    test.assertTrue(old:Pending() ~= nil)
    -- Still waiting: the contact keeps the listing for as long as it takes.
    test.assertFalse(old:Timeout(serial))
    test.assertTrue(old:Heard("tool@100", "hammer", "Hammer", 400))
    test.assertFalse(old:IsContact())

    -- Ended some other way: nothing waits.
    serial = old:Begin("tool@100", 500)
    old:Cancel()
    test.assertEqual(nil, old:Pending())
    test.assertFalse(old:Timeout(serial))
end)

-- LfgTrigger ------------------------------------------------------------------------------

local function names(actions)
    local list = {}
    local index
    for index = 1, #actions do
        list[index] = actions[index].action
    end
    return table.concat(list, ",")
end

local function party(fields)
    local facts = { inGroup = true, isLeader = false, isRaid = false, leaderKey = "tool", listed = false,
        autoList = false, canGuess = false }
    local name, value
    for name, value in pairs(fields or {}) do
        facts[name] = value
    end
    return facts
end

test.test("lfg trigger: made leader with the previous leader unknown, I take the party's board entry over", function()
    local addon = load()
    local entry = { id = "tool", partyId = "tool@100", kind = "dungeon", purpose = "Stratholme" }
    local trigger = addon.LfgTrigger.Create()
    trigger:Observe({ inGroup = false }, 0)
    -- The first update saw no leader (the roster came before the units' info).
    trigger:Observe(party({ leaderKey = nil }), 1)
    local actions = trigger:Observe(party({ isLeader = true, leaderKey = "hammer", listingOf = function() return nil end,
        partyListing = function() return entry end }), 2)
    test.assertEqual("takeOver", names(actions))
    test.assertEqual("tool@100", actions[1].listing.partyId)

    -- No entry for the party: nothing to take over (Auto-list is off).
    trigger = addon.LfgTrigger.Create()
    trigger:Observe({ inGroup = false }, 0)
    trigger:Observe(party({ leaderKey = nil }), 1)
    test.assertEqual("", names(trigger:Observe(party({ isLeader = true, leaderKey = "hammer",
        partyListing = function() return nil end }), 2)))
end)

test.test("lfg trigger: a hand-off that got here first wins, and the board's takeover doesn't do it twice", function()
    local addon = load()
    local handoff = { partyId = "tool@100", kind = "dungeon", purpose = "Stratholme" }
    local entry = { id = "tool", partyId = "tool@100", kind = "dungeon", purpose = "Stratholme" }
    local trigger = addon.LfgTrigger.Create()
    trigger:Observe({ inGroup = false }, 0)
    trigger:Observe(party(), 1)
    -- Both apply: the hand-off is the one taken over.
    local actions = trigger:Observe(party({ isLeader = true, leaderKey = "hammer", handoff = handoff,
        listingOf = function() return entry end }), 2)
    test.assertEqual("takeOver", names(actions))
    test.assertEqual(handoff, actions[1].listing)

    -- Taken over already (listed): the roster event that comes later does nothing.
    test.assertEqual("", names(trigger:Observe(party({ isLeader = true, leaderKey = "hammer", listed = true,
        handoff = handoff, listingOf = function() return entry end }), 3)))

    -- Listed before the leader event was seen: no second takeover either.
    trigger = addon.LfgTrigger.Create()
    trigger:Observe({ inGroup = false }, 0)
    trigger:Observe(party(), 1)
    test.assertEqual("", names(trigger:Observe(party({ isLeader = true, leaderKey = "hammer", listed = true,
        listingOf = function() return entry end }), 2)))

    -- A hand-off that comes when the player already led takes over once.
    trigger = addon.LfgTrigger.Create()
    trigger:Observe({ inGroup = false }, 0)
    trigger:Observe(party({ isLeader = true, leaderKey = "hammer" }), 1)
    test.assertEqual("takeOver", names(trigger:Observe(party({ isLeader = true, leaderKey = "hammer",
        handoff = handoff }), 2)))
    test.assertEqual("", names(trigger:Observe(party({ isLeader = true, leaderKey = "hammer", listed = true,
        handoff = handoff }), 3)))
    -- First seen grouped already leading, with a hand-off here and a purpose
    -- auto-list could guess: the hand-off is taken over, not a new listing.
    trigger = addon.LfgTrigger.Create()
    trigger:Observe({ inGroup = false }, 0)
    test.assertEqual("takeOver", names(trigger:Observe(party({ isLeader = true, leaderKey = "hammer",
        handoff = handoff, autoList = true, canGuess = true }), 1)))
    -- Never for a player who doesn't lead.
    trigger = addon.LfgTrigger.Create()
    trigger:Observe({ inGroup = false }, 0)
    test.assertEqual("", names(trigger:Observe(party({ leaderKey = "tool", handoff = handoff }), 1)))
end)

test.test("lfg trigger: handed the lead on with nothing heard, I stay contact whoever leads, until I lead again", function()
    local addon = load()
    local trigger = addon.LfgTrigger.Create()
    trigger:Observe({ inGroup = false }, 0)
    trigger:Observe(party({ isLeader = true, leaderKey = "tool", listed = true }), 1)
    test.assertEqual("handOff", names(trigger:Observe(party({ leaderKey = "hammer", listed = true, guildLed = true }), 2)))
    trigger:Hold("tool")
    -- Later party updates, led by a guildmate, don't forget it.
    trigger:Observe(party({ leaderKey = "hammer", listed = true, guildLed = true, size = 3 }), 3)
    test.assertEqual("tool", trigger:Contact())
    trigger:Release()
    test.assertEqual(nil, trigger:Contact())
    -- Leading again ends it too.
    trigger:Hold("tool")
    trigger:Observe(party({ isLeader = true, leaderKey = "tool", listed = true }), 4)
    test.assertEqual(nil, trigger:Contact())
end)
