local test = require("tests.test_helper")

-- The AGF invite: the leader's side (sent, answered, forgotten), the
-- invited player's prompt and answer, and the messages between them.
local function load()
    return test.newAddon("Core/LfgProtocol.lua", "Core/LfgInvite.lua")
end

local function strat()
    return { from = "bolt", to = "Bolt-Camelot", name = "Hammer", whisper = "Hammer-Camelot", class = "PALADIN",
        level = 58, role = "tank", dungeon = "Stratholme" }
end

test.test("lfg invite: the invited player is asked to join as that character, in that role", function()
    local addon = load()
    local Invite, Protocol = addon.LfgInvite, addon.LfgProtocol
    local leader = Invite.Create()
    local message = leader:Send(strat(), 100)
    test.assertEqual(Protocol.TYPE_INVITE, message.t)
    test.assertTrue(Protocol.IsValid(message))

    local player = Invite.Create()
    local prompt = player:OnInvite(message, "tool", "Tool-Camelot", "Tool", 100)
    test.assertEqual("Join Stratholme as Hammer (Tank)?", Invite.Text(prompt))
    test.assertEqual(prompt, player:Prompt(150))
    test.assertEqual("Join Strat as Bolt?", Invite.Text({ dungeon = "Strat", character = "Bolt" }))
end)

test.test("lfg invite: Accept tells the leader, whose click sends the game's invite", function()
    local addon = load()
    local Invite = addon.LfgInvite
    local leader, player = Invite.Create(), Invite.Create()
    player:OnInvite(leader:Send(strat(), 100), "tool", "Tool-Camelot", "Tool", 100)
    test.assertEqual("sent", leader:Sent("bolt", 110).state)

    local prompt, answer = player:Answer(Invite.ACCEPTED)
    test.assertEqual("Tool-Camelot", prompt.sender)
    test.assertEqual(nil, player:Prompt(110), "answered")
    test.assertEqual(nil, (player:Answer(Invite.ACCEPTED)), "nothing left to answer")
    test.assertTrue(addon.LfgProtocol.IsValid(answer))

    local invite = leader:OnAnswer("bolt", answer, 120)
    test.assertEqual(Invite.ACCEPTED, invite.state)
    test.assertEqual("Hammer-Camelot", invite.whisper, "the game's invite goes to the character asked for")
    test.assertEqual(nil, leader:Sent("bolt", 120))
    test.assertEqual(nil, leader:OnAnswer("bolt", answer, 121), "answered once")
end)

test.test("lfg invite: Decline gives the leader a polite note", function()
    local addon = load()
    local Invite = addon.LfgInvite
    local leader, player = Invite.Create(), Invite.Create()
    player:OnInvite(leader:Send(strat(), 100), "tool", "Tool-Camelot", "Tool", 100)
    local _, answer = player:Answer(Invite.DECLINED)
    test.assertEqual("declined", answer.a)
    local invite = leader:OnAnswer("bolt", answer, 105)
    test.assertEqual(Invite.DECLINED, invite.state)
    test.assertEqual("Hammer can't make Stratholme this time. Thanks for asking!",
        Invite.DeclinedText(invite.name, invite.dungeon))
end)

test.test("lfg invite: an answer from someone else, for another character, or too late is ignored", function()
    local addon = load()
    local Invite, Protocol = addon.LfgInvite, addon.LfgProtocol
    local leader = Invite.Create()
    leader:Send(strat(), 100)
    test.assertEqual(nil, leader:OnAnswer("zap", Protocol.InviteAnswer("accepted", "Hammer"), 110))
    test.assertEqual(nil, leader:OnAnswer("bolt", Protocol.InviteAnswer("accepted", "Bolt"), 110))
    test.assertEqual(nil, leader:OnAnswer("bolt", Protocol.InviteAnswer("accepted", "Hammer"),
        100 + Invite.EXPIRE_SECONDS))

    -- The invited player's prompt goes too, unanswered.
    local player = Invite.Create()
    player:OnInvite(Protocol.Invite("Stratholme", "Hammer", "tank"), "tool", "Tool-Camelot", "Tool", 100)
    test.assertEqual(nil, player:Prompt(100 + Invite.EXPIRE_SECONDS))
end)

test.test("lfg invite: the invite and its answer are versioned messages; bad shapes are dropped", function()
    local Protocol = load().LfgProtocol
    test.assertTrue(Protocol.IsValid(Protocol.Invite("Stratholme", "Hammer", nil)))
    test.assertFalse(Protocol.IsValid(Protocol.Invite("Stratholme", "Hammer", "bard")))
    test.assertFalse(Protocol.IsValid(Protocol.Invite(nil, "Hammer", "tank")))
    test.assertFalse(Protocol.IsValid(Protocol.Invite("Stratholme", "", "tank")))
    test.assertFalse(Protocol.IsValid(Protocol.InviteAnswer("maybe", "Hammer")))
    test.assertFalse(Protocol.IsValid(Protocol.InviteAnswer("accepted", nil)))
    local message = Protocol.Invite("Stratholme", "Hammer", "tank")
    message.v = 2
    test.assertFalse(Protocol.IsValid(message))
end)
