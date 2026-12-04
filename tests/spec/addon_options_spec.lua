local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")
local fakeFrames = require("tests.fake_frames")

local contains = fakeFrames.contains

-- Fake LibDataBroker and LibDBIcon registered with the fixture's LibStub,
-- so the add-on makes its minimap button.
local function installMinimapLibraries(environment)
    local broker = { objects = {} }
    function broker:NewDataObject(name, object)
        self.objects[name] = object
        return object
    end
    local icon = {}
    function icon:Register() end
    function icon:Show() end
    function icon:Hide() end
    environment.LibStub.libs["LibDataBroker-1.1"] = broker
    environment.LibStub.libs["LibDBIcon-1.0"] = icon
    return broker
end

-- The add-on loaded from the client's manifest and logged in, then given
-- frames that can draw and the client's options API, and its AddOns
-- options registered. Retail is given the newer Settings API, Forever the
-- older Interface Options. Returns the world, the add-on, the options
-- pages in order ({ name, frame, parent }), and the minimap broker.
local function withOptions(profile)
    local world = fixtures.newEnvironment(profile)
    local broker = installMinimapLibraries(world.environment)
    local addon = fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")

    local environment = world.environment
    fakeFrames.install(environment)
    local pages = {}
    if profile == "Retail" then
        environment.Settings = {
            RegisterCanvasLayoutCategory = function(page, name)
                table.insert(pages, { name = name, frame = page })
                return { ID = 1 }
            end,
            RegisterCanvasLayoutSubcategory = function(parent, page, name)
                table.insert(pages, { name = name, frame = page, parent = parent })
                return { ID = #pages }
            end,
            RegisterAddOnCategory = function() end,
        }
    else
        environment.InterfaceOptions_AddCategory = function(page)
            table.insert(pages, { name = page.name, frame = page, parent = rawget(page, "parent") })
        end
    end
    test.assertTrue(addon.addonOptions:Register(), profile .. " registers its options")
    return world, addon, pages, broker
end

local function registerProfileTests(profile)
    test.test(profile .. " AddOns options: one page with the name, version and Open Guild Fellowship, and no settings",
        function()
            local _, addon, pages = withOptions(profile)

            test.assertEqual(1, #pages)
            test.assertEqual(addon.Identity.displayName, pages[1].name)
            test.assertEqual(nil, pages[1].parent)
            local texts = pages[1].frame.texts
            test.assertTrue(contains(texts, addon.Identity.displayName))
            test.assertTrue(contains(texts, "Version " .. addon.version))
            test.assertTrue(contains(texts, addon.AddonOptions.NOTE))
            test.assertTrue(contains(texts, "Open Guild Fellowship"))
            test.assertTrue(contains(texts, "Also from the minimap button, or type /agf."))
            -- No setting is drawn here any more.
            test.assertFalse(contains(texts, "Show the minimap button"))
            test.assertFalse(contains(texts, "Tag guild and party chat speakers with their alias or main"))
            test.assertFalse(contains(texts, "Show greet prompts"))
            test.assertEqual(5, #texts)
        end)

    test.test(profile .. " AddOns options: Open Guild Fellowship opens the AGF window on the Guild Roster", function()
        local _, addon = withOptions(profile)
        local button = addon.addonOptions.button

        button.scripts.OnClick(button)

        test.assertTrue(addon.agfWindow:IsOpen())
        test.assertEqual("roster", addon.agfWindow:Page())
        -- Pressed again, it stays open.
        button.scripts.OnClick(button)
        test.assertTrue(addon.agfWindow:IsOpen())
    end)

    test.test(profile .. " the minimap button opens and closes the AGF window", function()
        local _, addon, _, broker = withOptions(profile)
        local launcher = broker.objects[addon.Identity.addonName]

        launcher.OnClick()
        test.assertTrue(addon.agfWindow:IsOpen())
        test.assertEqual("roster", addon.agfWindow:Page())

        launcher.OnClick()
        test.assertFalse(addon.agfWindow:IsOpen())
    end)

    test.test(profile .. " /agf options opens Settings, whose General tab holds the minimap button", function()
        local world, addon = withOptions(profile)

        fixtures.slash(world, "options")

        test.assertTrue(addon.agfWindow:IsOpen())
        test.assertEqual("settings", addon.agfWindow:Page())
        local switch = addon.agfWindow.switches.minimap[1]
        test.assertTrue(switch:IsOn())
        -- /agf minimap and the switch agree.
        fixtures.slash(world, "minimap")
        test.assertFalse(switch:IsOn())
        test.assertFalse(addon.entryPoints:MinimapShown())
        switch.scripts.OnClick(switch, "LeftButton")
        test.assertTrue(addon.entryPoints:MinimapShown())
        test.assertTrue(switch:IsOn())
    end)
end

local index
for index = 1, #fixtures.PROFILES do
    registerProfileTests(fixtures.PROFILES[index])
end

test.test("AddOns options: with neither options API, nothing is registered and nothing raises", function()
    local world = fixtures.newEnvironment("Forever")
    local addon = fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    fakeFrames.install(world.environment)

    local ok, registered = pcall(addon.addonOptions.Register, addon.addonOptions)

    test.assertTrue(ok)
    test.assertFalse(registered)
end)

test.test("the old window's saved place and size are kept as they were, unused", function()
    local frame = { point = "CENTER", relativePoint = "CENTER", x = 10, y = -20, width = 760, height = 560 }
    local window = { point = "TOPLEFT", relativePoint = "TOPLEFT", x = 40, y = -60, width = 640, height = 440 }
    local world = fixtures.newEnvironment("Retail", { database = { frame = frame, window = window } })
    fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world)

    test.assertEqual(frame, world.database.frame)
    test.assertEqual(760, world.database.frame.width)
    test.assertEqual(window, world.database.window)
    test.assertEqual(40, world.database.window.x)
end)
