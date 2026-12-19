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
    test.assertTrue(Protocol.IsValid(Protocol.Invite("Stratholme", "Hammer", "tank", 58, 60)))
    test.assertFalse(Protocol.IsValid(Protocol.Invite("Stratholme", "Hammer", "tank", 60, 58)))
end)

local function strat58()
    local invite = strat()
    invite.minLevel, invite.maxLevel = 58, 60
    return invite
end

test.test("lfg invite: Accept on an alt lists only alts in range that play the invited role", function()
    local Invite = load().LfgInvite
    local alts = {
        { name = "Ember", level = 59, roles = { "tank", "dps" }, classToken = "WARRIOR" },
        { name = "Sprout", level = 30, roles = { "tank" } },
        { name = "Mend", level = 60, roles = { "healer" } },
        { name = "Shield", level = 58, roles = { "tank" } },
    }
    local choices = Invite.AltChoices(alts, "tank", 58, 60)
    test.assertEqual(2, #choices)
    test.assertEqual("Ember", choices[1].name)
    test.assertEqual("tank", choices[1].role)
    test.assertEqual("WARRIOR", choices[1].classToken)
    test.assertEqual("Shield", choices[2].name)
    test.assertEqual(0, #Invite.AltChoices({}, "tank", 58, 60))

    -- The prompt carries the dungeon's levels from the invite.
    local leader, player = Invite.Create(), Invite.Create()
    local prompt = player:OnInvite(leader:Send(strat58(), 100), "bolt", "Tool-Camelot", "Tool", 100)
    test.assertEqual(58, prompt.minLevel)
    test.assertEqual(60, prompt.maxLevel)
end)

test.test("lfg invite: Accept on an alt holds the slot for the alt, shown by the alt's name", function()
    local addon = load()
    local Invite, Protocol = addon.LfgInvite, addon.LfgProtocol
    local leader, player = Invite.Create(), Invite.Create()
    player:OnInvite(leader:Send(strat58(), 100), "tool", "Tool-Camelot", "Tool", 100)
    local prompt, hold = player:AnswerAlt({ name = "Ember", level = 59, role = "tank", classToken = "WARRIOR" })
    test.assertEqual("Tool-Camelot", prompt.sender)
    test.assertEqual(Protocol.TYPE_HOLD, hold.t)
    test.assertTrue(Protocol.IsValid(hold))
    test.assertEqual(nil, player:Prompt(110), "answered")

    local held = leader:OnHold("bolt", hold, 110)
    test.assertEqual("Ember", held.alt)
    test.assertEqual("Hammer", held.name)
    test.assertEqual("tank", held.role)
    test.assertEqual(59, held.altLevel)
    test.assertEqual(held, leader:Hold("Ember"))
    test.assertEqual(1, #leader:Holds())
    test.assertEqual(nil, leader:Sent("bolt", 110), "the invite became the hold")
    test.assertEqual("Hammer is logging over to Ember; the Tank slot is held for 5 minutes.", Invite.HeldText(held))
    test.assertEqual(nil, leader:OnHold("bolt", hold, 111), "held once")
    test.assertEqual(nil, Invite.Create():OnHold("bolt", hold, 110), "nothing was sent")
end)

test.test("lfg invite: a hold reopens after 5 minutes", function()
    local Invite = load().LfgInvite
    local leader, player = Invite.Create(), Invite.Create()
    player:OnInvite(leader:Send(strat58(), 100), "tool", "Tool-Camelot", "Tool", 100)
    local _, hold = player:AnswerAlt({ name = "Ember", level = 59, role = "tank" })
    leader:OnHold("bolt", hold, 100)
    test.assertEqual(0, #leader:Expired(100 + Invite.HOLD_SECONDS - 1))
    test.assertTrue(leader:Hold("Ember") ~= nil)
    local expired = leader:Expired(100 + Invite.HOLD_SECONDS)
    test.assertEqual(1, #expired)
    test.assertEqual("Ember", expired[1].alt)
    test.assertEqual(nil, leader:Hold("Ember"))
    test.assertEqual("Ember didn't log in within 5 minutes, so their slot is open again.",
        Invite.ExpiredText(expired[1]))
end)

test.test("lfg invite: the leader is asked to invite the alt 5 seconds after it logs in", function()
    local Invite = load().LfgInvite
    local leader, player = Invite.Create(), Invite.Create()
    player:OnInvite(leader:Send(strat58(), 100), "tool", "Tool-Camelot", "Tool", 100)
    local _, hold = player:AnswerAlt({ name = "Ember", level = 59, role = "tank" })
    leader:OnHold("bolt", hold, 100)
    test.assertEqual(nil, leader:Arrival(200), "not logged in yet")
    test.assertEqual(nil, leader:Arrived("Someone", 150), "nothing held for them")
    leader:Arrived("Ember", 150)
    test.assertEqual(nil, leader:Arrival(150 + Invite.ARRIVAL_SECONDS - 1))
    local arrival = leader:Arrival(150 + Invite.ARRIVAL_SECONDS)
    test.assertEqual("Ember", arrival.alt)
    test.assertEqual("Ember is here \226\128\148 Invite?", Invite.ArrivalText(arrival))
    -- Invited: no more asking, but the slot stays held until they join.
    leader:Invited("Ember", 160)
    test.assertEqual(nil, leader:Arrival(170))
    test.assertTrue(leader:Hold("Ember") ~= nil)
end)

test.test("lfg invite: the leader can reopen a held slot", function()
    local Invite = load().LfgInvite
    local leader = Invite.Create()
    leader:AddHold({ alt = "Ember", role = "dps", standIn = true }, 100)
    test.assertEqual("Ember", leader:Release("Ember").alt)
    test.assertEqual(nil, leader:Release("Ember"))
    test.assertEqual(0, #leader:Holds())
    leader:AddHold({ alt = "Ember" }, 100)
    leader:ClearHolds()
    test.assertEqual(nil, leader:Hold("Ember"))
end)

test.test("lfg invite: an answer to an earlier invite isn't taken for the one that replaced it", function()
    local Invite = load().LfgInvite
    local leader, player = Invite.Create(), Invite.Create()
    player:OnInvite(leader:Send(strat58(), 100), "tool", "Tool-Camelot", "Tool", 100)
    local _, tankAnswer = player:Answer(Invite.ACCEPTED)
    local healer = strat58()
    healer.role = "healer"
    player:OnInvite(leader:Send(healer, 105), "tool", "Tool-Camelot", "Tool", 105)
    test.assertEqual(nil, leader:OnAnswer("bolt", tankAnswer, 110), "the tank answer")
    test.assertEqual("healer", leader:Sent("bolt", 110).role, "the healer invite still waits")
    local _, healerHold = player:AnswerAlt({ name = "Mend", level = 59, role = "healer" })
    test.assertEqual("healer", leader:OnHold("bolt", healerHold, 111).role)

    -- After a reload, numbering starts again from the time, past any old one.
    local reloaded = Invite.Create()
    test.assertTrue(reloaded:Send(strat58(), 5000).i > 2, "not 1 again")
end)

test.test("lfg invite: an alt that doesn't fit the invite is refused, and the invite waits", function()
    local Invite = load().LfgInvite
    local leader, player = Invite.Create(), Invite.Create()
    player:OnInvite(leader:Send(strat58(), 100), "tool", "Tool-Camelot", "Tool", 100)
    test.assertEqual(nil, player:AnswerAlt({ name = "Mend", level = 59, role = "healer" }), "another role")
    test.assertEqual(nil, player:AnswerAlt({ name = "Sprout", level = 30, role = "tank" }), "out of range")
    test.assertTrue(player:Prompt(101) ~= nil)
end)

test.test("lfg invite: an answer that couldn't be sent leaves the invite waiting", function()
    local Invite = load().LfgInvite
    local leader, player = Invite.Create(), Invite.Create()
    player:OnInvite(leader:Send(strat58(), 100), "tool", "Tool-Camelot", "Tool", 100)
    local prompt = player:Answer(Invite.ACCEPTED)
    player:Restore(prompt)
    test.assertEqual(prompt, player:Prompt(101))
    -- Not over a newer invite.
    player:Answer(Invite.ACCEPTED)
    local newer = player:OnInvite(leader:Send(strat58(), 102), "tool", "Tool-Camelot", "Tool", 102)
    player:Restore(prompt)
    test.assertEqual(newer, player:Prompt(103))
end)

test.test("lfg invite: an alt that logs out waits again, and a run-out hold isn't offered", function()
    local Invite = load().LfgInvite
    local leader = Invite.Create()
    leader:AddHold({ alt = "Ember", role = "tank" }, 100)
    leader:Arrived("Ember", 110)
    leader:Left("Ember")
    test.assertEqual(nil, leader:Arrival(200), "logged out")
    test.assertTrue(leader:Hold("Ember") ~= nil, "still held")
    leader:Arrived("Ember", 250)
    test.assertEqual(nil, leader:Arrival(254))
    test.assertEqual("Ember", leader:Arrival(255).alt)
    test.assertEqual(nil, leader:Arrival(100 + Invite.HOLD_SECONDS), "run out")
    -- Here, but never joined: said so.
    test.assertEqual("Ember didn't join within 5 minutes, so their slot is open again.",
        Invite.ExpiredText(leader:Expired(100 + Invite.HOLD_SECONDS)[1]))
end)

test.test("lfg invite: hold and release are versioned messages; bad shapes are dropped", function()
    local Protocol = load().LfgProtocol
    test.assertTrue(Protocol.IsValid(Protocol.Hold("Hammer", { name = "Ember" })))
    test.assertTrue(Protocol.IsValid(Protocol.Release("Ember")))
    test.assertFalse(Protocol.IsValid(Protocol.Hold("Hammer", { name = "" })))
    test.assertFalse(Protocol.IsValid(Protocol.Hold(nil, { name = "Ember" })))
    test.assertFalse(Protocol.IsValid(Protocol.Hold("Hammer", { name = "Ember", role = "bard" })))
    test.assertFalse(Protocol.IsValid(Protocol.Hold("Hammer", { name = "Ember", level = 0 })))
    test.assertFalse(Protocol.IsValid(Protocol.Release(nil)))
    local message = Protocol.Release("Ember")
    message.v = 2
    test.assertFalse(Protocol.IsValid(message))
end)
