local test = require("tests.test_helper")

-- The Swap prompt: who switched, the prompt's state, and its buttons.
local function load()
    return test.newAddon("Core/LfgSwap.lua").LfgSwap
end

local NOW = 1790000000
local HAMMER = { key = "hammer-a", name = "Hammer", player = "p1" }
local NAIL = { key = "nail-a", name = "Nail", player = "p1" }
local BOLT = { key = "bolt-a", name = "Bolt", player = "p2" }

test.test("lfg swap: a member's logout, then the same player on another character, is a switch", function()
    local Swap = load()
    local swap = Swap.Create()
    swap:OnOffline(HAMMER, NOW)
    local prompt = swap:OnOnline(NAIL, NOW + 30)
    test.assertTrue(prompt ~= nil)
    test.assertEqual("hammer-a", prompt.old.key)
    test.assertEqual("nail-a", prompt.new.key)
    test.assertEqual(Swap.ASK, prompt.state)
    test.assertEqual("Hammer switched to Nail. Swap them in?", Swap.Text(prompt))
    test.assertTrue(swap:Prompt() == prompt)
end)

test.test("lfg swap: the same character back, another player, or a login long after is no switch", function()
    local Swap = load()
    local swap = Swap.Create()
    swap:OnOffline(HAMMER, NOW)
    test.assertEqual(nil, swap:OnOnline(HAMMER, NOW + 30), "Hammer back")
    test.assertEqual(nil, swap:OnOnline(NAIL, NOW + 40), "the logout was used up")

    swap:OnOffline(HAMMER, NOW)
    test.assertEqual(nil, swap:OnOnline(BOLT, NOW + 30), "a different player")
    test.assertEqual(nil, swap:Prompt())

    swap:OnOffline(HAMMER, NOW)
    test.assertEqual(nil, swap:OnOnline(NAIL, NOW + Swap.WINDOW_SECONDS + 1), "too long after")
    -- Without a player, a character is its own: it never matches another.
    swap:OnOffline({ key = "stray-a", name = "Stray" }, NOW)
    test.assertEqual(nil, swap:OnOnline({ key = "other-a", name = "Other" }, NOW + 1))
    test.assertEqual(nil, swap:OnOnline(nil, NOW))
end)

test.test("lfg swap: Not now drops the prompt; the group ending forgets everything", function()
    local swap = load().Create()
    swap:OnOffline(HAMMER, NOW)
    swap:OnOnline(NAIL, NOW + 1)
    swap:NotNow()
    test.assertEqual(nil, swap:Prompt())

    swap:OnOffline(HAMMER, NOW)
    swap:Forget()
    test.assertEqual(nil, swap:OnOnline(NAIL, NOW + 1))
end)

test.test("lfg swap: Kick shows while the old character is in the group; Invite lights up after it", function()
    local Swap = load()
    local swap = Swap.Create()
    test.assertEqual(nil, swap:Buttons(true, NOW))
    swap:OnOffline(HAMMER, NOW)
    swap:OnOnline(NAIL, NOW + 1)
    swap:Swap()
    test.assertEqual(Swap.SWAP, swap:Prompt().state)

    -- Still in the group: Kick first, Invite dark.
    local buttons = swap:Buttons(true, NOW + 2)
    test.assertTrue(buttons.kick.shown and buttons.kick.active)
    test.assertFalse(buttons.invite.active)

    -- Kicked: both gray, then Invite lights up KICK_DELAY later.
    swap:Kicked(NOW + 3)
    buttons = swap:Buttons(false, NOW + 3)
    test.assertTrue(buttons.kick.shown)
    test.assertFalse(buttons.kick.active)
    test.assertFalse(buttons.invite.active)
    test.assertEqual(Swap.KICK_DELAY, buttons.wait)
    buttons = swap:Buttons(false, NOW + 3 + Swap.KICK_DELAY)
    test.assertTrue(buttons.invite.active)
    test.assertEqual(nil, buttons.wait)

    -- The game refused the kick: Kick is usable again.
    swap:KickFailed()
    buttons = swap:Buttons(true, NOW + 10)
    test.assertTrue(buttons.kick.active)

    swap:Invited()
    test.assertEqual(nil, swap:Prompt())
end)

test.test("lfg swap: with the old character already gone, Invite is lit from the start", function()
    local swap = load().Create()
    swap:OnOffline(HAMMER, NOW)
    swap:OnOnline(NAIL, NOW + 1)
    swap:Swap()
    local buttons = swap:Buttons(false, NOW + 2)
    test.assertFalse(buttons.kick.shown)
    test.assertTrue(buttons.invite.active)
end)

test.test("lfg swap: a stand-in prompt for /agfdev lfgtest", function()
    local swap = load().Create()
    local prompt = swap:StandIn({ key = "lfgtest:old", name = "Tankard" }, { key = "lfgtest:new", name = "Alt" })
    test.assertTrue(prompt.standIn)
    test.assertTrue(swap:Prompt() == prompt)
end)
