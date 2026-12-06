local test = require("tests.test_helper")

local function load()
    return test.newAddon("Core/AddonVersion.lua").AddonVersion
end

test.test("add-on version: releases are read as the packager stamps them, and nothing else is one", function()
    local AddonVersion = load()

    local version = AddonVersion.Parse("v1.0.0")
    test.assertEqual(1, version[1])
    test.assertEqual(0, version[2])
    test.assertEqual(0, version[3])
    test.assertEqual(12, AddonVersion.Parse("0.12.4")[2])
    -- A build between releases reads as the release before it.
    test.assertEqual(17, AddonVersion.Parse("v0.17.0-3-gabc1234")[2])
    test.assertEqual(nil, AddonVersion.Parse("dev"))
    test.assertEqual(nil, AddonVersion.Parse("@project-version@"))
    test.assertEqual(nil, AddonVersion.Parse("v1.0"))
    test.assertEqual(nil, AddonVersion.Parse(nil))
    test.assertEqual(nil, AddonVersion.Parse(100))

    test.assertEqual("v1.0.0", AddonVersion.Advertised("v1.0.0"))
    test.assertEqual(nil, AddonVersion.Advertised("dev"))
    test.assertEqual(nil, AddonVersion.Advertised("unknown"))
end)

test.test("add-on version: newer compares major, then minor, then patch, as numbers", function()
    local AddonVersion = load()

    test.assertTrue(AddonVersion.IsNewer("v1.0.0", "v0.17.0"))
    test.assertTrue(AddonVersion.IsNewer("v0.10.0", "v0.9.4"), "10 is more than 9")
    test.assertTrue(AddonVersion.IsNewer("v0.12.4", "v0.12.3"))
    test.assertFalse(AddonVersion.IsNewer("v0.12.3", "v0.12.3"))
    test.assertFalse(AddonVersion.IsNewer("v0.9.4", "v0.10.0"))
    test.assertFalse(AddonVersion.IsNewer("v1.0.0", "dev"), "a Dev build never warns")
    test.assertFalse(AddonVersion.IsNewer("garbage", "v0.1.0"))
end)

test.test("add-on version: the watcher keeps the newest release heard that's newer than this one", function()
    local AddonVersion = load()
    local watcher = AddonVersion.Create("v0.17.0")

    test.assertEqual(nil, watcher:Newer())
    test.assertFalse(watcher:Heard("v0.17.0", "Anvil"))
    test.assertFalse(watcher:Heard("v0.16.0", "Anvil"))
    test.assertFalse(watcher:Heard(nil, "Anvil"))
    test.assertEqual(nil, watcher:Newer())

    test.assertTrue(watcher:Heard("v1.0.0", "Bolt"))
    local newer, sender = watcher:Newer()
    test.assertEqual("v1.0.0", newer)
    test.assertEqual("Bolt", sender)
    -- Heard again, or an older newer one, changes nothing.
    test.assertFalse(watcher:Heard("v1.0.0", "Rust"))
    test.assertFalse(watcher:Heard("v0.18.0", "Rust"))
    test.assertEqual("v1.0.0", (watcher:Newer()))
    test.assertTrue(watcher:Heard("v1.0.1", "Rust"))
    test.assertEqual("v1.0.1", (watcher:Newer()))

    -- A Dev build never has a newer one.
    local dev = AddonVersion.Create("dev")
    test.assertFalse(dev:Heard("v9.9.9", "Bolt"))
    test.assertEqual(nil, dev:Newer())
end)
