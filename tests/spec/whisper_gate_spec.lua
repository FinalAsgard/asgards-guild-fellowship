local test = require("tests.test_helper")

local T0 = 1000000

local function newGate()
    local addon = test.newAddon("Core/WhisperGate.lua")
    return addon.WhisperGate, addon.WhisperGate.Create()
end

test.test("whisper gate: a name marked offline is not sent to, an unknown one is", function()
    local _, gate = newGate()
    test.assertTrue(gate:CanSend("Stranger-Area52", T0, {}))
    gate:MarkOffline("Hammer-Area52", T0, "offline")
    local ok, why = gate:CanSend("Hammer-Area52", T0 + 1, {})
    test.assertFalse(ok)
    test.assertEqual("offline", why)
    -- Reported online again, by a fresh report or the roster.
    test.assertTrue(gate:CanSend("Hammer-Area52", T0 + 2, { online = true }))
    gate:MarkOffline("Hammer-Area52", T0, "offline")
    gate:MarkOnline("hammer-area52", T0 + 3)
    test.assertTrue(gate:CanSend("Hammer-Area52", T0 + 4, {}))
    -- The roster alone can say so too.
    test.assertFalse(gate:CanSend("Anvil-Area52", T0, { online = false }))
end)

test.test("whisper gate: after No player named a name stays blocked for the hold unless newer online evidence arrives",
    function()
        local WhisperGate, gate = newGate()
        gate:NotFound("Hammer", T0)
        -- The roster still says online: the hold stands.
        test.assertFalse(gate:CanSend("Hammer-Area52", T0 + 60, { online = true }))
        test.assertFalse(gate:CanSend("Hammer-Area52", T0 + WhisperGate.OFFLINE_HOLD_SECONDS - 1, {}))
        test.assertTrue(gate:CanSend("Hammer-Area52", T0 + WhisperGate.OFFLINE_HOLD_SECONDS, {}))

        gate:NotFound("Anvil-Area52", T0)
        test.assertFalse(gate:CanSend("Anvil-Area52", T0 + 30, {}))
        gate:MarkOnline("Anvil-Area52", T0 + 40)
        test.assertTrue(gate:CanSend("Anvil-Area52", T0 + 41, {}))
    end)

test.test("whisper gate: a fresh online report outweighs a roster that still says offline, for a while", function()
    local WhisperGate, gate = newGate()
    gate:MarkOnline("Hammer-Area52", T0)
    test.assertTrue(gate:CanSend("Hammer-Area52", T0 + 1, { online = false }))
    test.assertFalse(gate:CanSend("Hammer-Area52", T0 + WhisperGate.OFFLINE_HOLD_SECONDS, { online = false }))
    -- A later offline mark wins again.
    gate:MarkOnline("Hammer-Area52", T0 + 10)
    gate:MarkOffline("Hammer-Area52", T0 + 11, "offline")
    test.assertFalse(gate:CanSend("Hammer-Area52", T0 + 12, { online = false }))
end)

test.test("whisper gate: one message per target goes out at a time, the next after the last part", function()
    local _, gate = newGate()
    gate:Enqueue("Hammer-Area52", "first")
    gate:Enqueue("Hammer-Area52", "second")
    gate:Enqueue("Anvil-Area52", "other")
    local first, token = gate:Next("Hammer-Area52", T0)
    test.assertEqual("first", first)
    test.assertEqual(nil, gate:Next("Hammer-Area52", T0), "the first is still going out")
    test.assertEqual("other", gate:Next("Anvil-Area52", T0), "targets don't wait on each other")
    test.assertTrue(gate:Done("Hammer-Area52", token))
    test.assertEqual("second", gate:Next("Hammer-Area52", T0 + 1))
    test.assertEqual(nil, gate:Next("Hammer-Area52", T0 + 2))
end)

test.test("whisper gate: a message whose parts never report back stops holding the queue", function()
    local WhisperGate, gate = newGate()
    gate:Enqueue("Hammer-Area52", "first")
    gate:Enqueue("Hammer-Area52", "second")
    gate:Enqueue("Hammer-Area52", "third")
    local _, stuck = gate:Next("Hammer-Area52", T0)
    local second = gate:Next("Hammer-Area52", T0 + WhisperGate.STUCK_SECONDS)
    test.assertEqual("second", second)
    -- The first's late finish doesn't release the second's turn.
    test.assertFalse(gate:Done("Hammer-Area52", stuck))
    test.assertEqual(nil, gate:Next("Hammer-Area52", T0 + WhisperGate.STUCK_SECONDS + 1))
end)

test.test("whisper gate: Drop empties a target's queue, with or without the realm", function()
    local _, gate = newGate()
    gate:Enqueue("Hammer-Area52", "a")
    gate:Enqueue("Hammer-Area52", "b")
    gate:Enqueue("Anvil-Area52", "c")
    test.assertEqual(2, gate:Drop("Hammer"))
    test.assertEqual(nil, gate:Next("Hammer-Area52", T0))
    test.assertEqual("c", gate:Next("Anvil-Area52", T0))
end)

test.test("whisper gate: Answers follows the last part sent, not the time the message was queued", function()
    local WhisperGate, gate = newGate()
    gate:Enqueue("Hammer-Area52", "queued")
    -- It waited five minutes in the queue; its last part goes out now.
    gate:PartSent("Hammer-Area52", T0 + 300, "lfg-ask")
    test.assertTrue(gate:Answers("Hammer-Area52", T0 + 300 + 59))
    test.assertTrue(gate:Answers("Hammer-Area52", T0 + 300 + WhisperGate.WHISPER_ANSWER_SECONDS))
    test.assertFalse(gate:Answers("Hammer-Area52", T0 + 300 + 61))
    -- A later part restarts the window.
    gate:PartSent("Hammer-Area52", T0 + 300 + 50, "lfg-ask")
    test.assertTrue(gate:Answers("Hammer-Area52", T0 + 300 + 100))
end)

test.test("whisper gate: Answers matches with or without a realm on either side, and never for a stranger", function()
    local _, gate = newGate()
    gate:PartSent("Hammer-Area52", T0, "lfg-ask")
    gate:PartSent("Anvil", T0, "lfg-ask")
    test.assertTrue(gate:Answers("hammer", T0 + 1))
    test.assertTrue(gate:Answers("HAMMER-Area52", T0 + 1))
    test.assertTrue(gate:Answers("Anvil-Area52", T0 + 1))
    test.assertFalse(gate:Answers("Hammer-Stormrage", T0 + 1), "two realms are two characters")
    test.assertFalse(gate:Answers("Stranger", T0 + 1))
    test.assertFalse(gate:Answers(nil, T0 + 1))
end)

test.test("whisper gate: the probe counts what happened and lists the last lines each way", function()
    local WhisperGate, gate = newGate()
    gate:CountSent()
    gate:CountSent()
    gate:CountHeldBack()
    gate:CountPurged(3)
    gate:Enqueue("Hammer-Area52", "waiting")
    gate:PartSent("Hammer-Area52", T0, "lfg-ask")
    test.assertTrue(gate:NotFound("Hammer-Area52", T0 + 12))
    test.assertFalse(gate:NotFound("Typed", T0 + 12), "a whisper the player typed is shown")
    local text = table.concat(gate:ProbeLines(), "\n")
    test.assertContains(text, "2 sent, 1 held back as offline, 1 dropped after an error, 3 parts purged")
    test.assertContains(text, "1 hidden, 1 shown")
    test.assertContains(text, "Hidden Hammer-Area52: with a realm, 12 s after our last part, whispered by lfg-ask.")
    test.assertContains(text, "Shown Typed: without a realm, not ours.")
    local index
    for index = 1, WhisperGate.PROBE_LINES + 3 do
        gate:NotFound("Name" .. index, T0)
    end
    local shown = 0
    local line
    for _, line in ipairs(gate:ProbeLines()) do
        if string.find(line, "^Shown") then
            shown = shown + 1
        end
    end
    test.assertEqual(WhisperGate.PROBE_LINES, shown)
end)
