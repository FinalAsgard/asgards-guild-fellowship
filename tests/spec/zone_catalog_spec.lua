local test = require("tests.test_helper")

-- ZoneCatalog ---------------------------------------------------------------

local function newCatalogModule()
    return test.newAddon("Core/ZoneCatalog.lua").ZoneCatalog
end

local SAMPLE = {
    { mapId = 1431, name = "Duskwood", minLevel = 18, maxLevel = 30 },
    { mapId = 1429, name = "Elwynn Forest", minLevel = 1, maxLevel = 10 },
    { mapId = 1436, name = "Westfall", minLevel = 9, maxLevel = 18 },
    { mapId = 1434, name = "Stranglethorn Vale", minLevel = 30, maxLevel = 45 },
    { mapId = 1453, name = "Stormwind City" },
}

local function names(list)
    local result = {}
    local index
    for index = 1, #list do
        result[index] = list[index].name
    end
    return table.concat(result, ", ")
end

test.test("zone catalog: the zones a level fits, then the rest, each by name", function()
    local catalog = newCatalogModule().Create(SAMPLE)

    local fitting, others = catalog:Search("", 18)
    test.assertEqual("Duskwood, Westfall", names(fitting))
    -- A zone without a range is among the others.
    test.assertEqual("Elwynn Forest, Stormwind City, Stranglethorn Vale", names(others))
    test.assertEqual(1431, fitting[1].mapId)
    test.assertEqual(1431, fitting[1].id)
end)

test.test("zone catalog: search ignores case and keeps the split", function()
    local catalog = newCatalogModule().Create(SAMPLE)

    local fitting, others = catalog:Search("  WEST ", 12)
    test.assertEqual("Westfall", names(fitting))
    test.assertEqual("", names(others))
    fitting, others = catalog:Search("st", 12)
    test.assertEqual("Westfall", names(fitting))
    test.assertEqual("Elwynn Forest, Stormwind City, Stranglethorn Vale", names(others))
    fitting, others = catalog:Search("nowhere", 12)
    test.assertEqual(0, #fitting + #others)
end)

test.test("zone catalog: the current zone joins a list that lacks it; unusable entries are left out", function()
    local ZoneCatalog = newCatalogModule()

    local catalog = ZoneCatalog.Create({}, { name = "Ironforge" })
    test.assertEqual(1, #catalog.zones)
    test.assertEqual("Ironforge", catalog:Named("Ironforge").id)
    local fitting, others = catalog:Search("", 60)
    test.assertEqual(0, #fitting)
    test.assertEqual("Ironforge", names(others))

    -- A listed zone isn't added twice; the list's entry wins.
    catalog = ZoneCatalog.Create(SAMPLE, { name = "Duskwood", minLevel = 99, maxLevel = 99 })
    test.assertEqual(5, #catalog.zones)
    test.assertEqual(18, catalog:Named("Duskwood").minLevel)

    catalog = ZoneCatalog.Create({ { name = "" }, "Duskwood", { name = "Bad", minLevel = 30, maxLevel = 20 },
        { name = "Half", minLevel = 5 } })
    test.assertEqual("Bad, Half", names(catalog.zones))
    test.assertEqual(nil, catalog:Named("Bad").minLevel)
    test.assertEqual(nil, catalog:Named("Half").minLevel)

    -- Nothing at all: an empty catalog.
    catalog = ZoneCatalog.Create(nil, nil)
    test.assertEqual(0, #catalog.zones)
    fitting, others = catalog:Search("", 10)
    test.assertEqual(0, #fitting + #others)
end)

-- ZoneLevels ----------------------------------------------------------------

local function newLevelsModule()
    return test.newAddon("Core/ZoneLevels.lua").ZoneLevels
end

test.test("zone levels: the game's range first, then the table's, then the party's levels", function()
    local ZoneLevels = newLevelsModule()
    local duskwood = ZoneLevels.Table("forever", "Duskwood")
    test.assertEqual(20, duskwood.minLevel)
    test.assertEqual(30, duskwood.maxLevel)

    local game = ZoneLevels.For({ minLevel = 18, maxLevel = 30 }, { 50 }, duskwood)
    test.assertEqual(18, game.minLevel)
    test.assertEqual(ZoneLevels.GAME, game.source)

    -- No usable game range: the table's.
    local fromTable = ZoneLevels.For({ minLevel = 0, maxLevel = 0 }, { 50 }, duskwood)
    test.assertEqual(20, fromTable.minLevel)
    test.assertEqual(30, fromTable.maxLevel)
    test.assertEqual(ZoneLevels.TABLE, fromTable.source)

    -- A zone the table doesn't cover, such as a city: the party's levels.
    test.assertEqual(nil, ZoneLevels.Table("forever", "Ironforge"))
    local fallback = ZoneLevels.For(nil, { 24 }, ZoneLevels.Table("forever", "Ironforge"))
    test.assertEqual(19, fallback.minLevel)
    test.assertEqual(29, fallback.maxLevel)
    test.assertEqual(ZoneLevels.FALLBACK, fallback.source)
    test.assertEqual(nil, ZoneLevels.For(nil, {}, nil))

    -- Retail's client has its own data; its table is empty for now.
    test.assertEqual(nil, ZoneLevels.Table("retail", "Duskwood"))
    test.assertEqual(nil, ZoneLevels.Table("unknown", "Duskwood"))
    test.assertEqual(nil, ZoneLevels.Table("forever", nil))
end)

test.test("zone levels: the table fills the zone list where the game gave no range", function()
    local ZoneLevels = newLevelsModule()
    local zones = {
        { mapId = 1431, name = "Duskwood" },
        { mapId = 1436, name = "Westfall", minLevel = 9, maxLevel = 18 },
        { mapId = 1455, name = "Ironforge" },
    }

    local filled = ZoneLevels.Fill("forever", zones)
    test.assertEqual(zones, filled)
    test.assertEqual(20, zones[1].minLevel)
    test.assertEqual(30, zones[1].maxLevel)
    -- The game's range stays.
    test.assertEqual(9, zones[2].minLevel)
    test.assertEqual(nil, zones[3].minLevel)
    -- The filled list sorts Duskwood among the zones a level fits.
    local fitting = newCatalogModule().Create(zones):Search("", 25)
    test.assertEqual("Duskwood", names(fitting))
    test.assertEqual(0, #ZoneLevels.Fill("forever", {}))
    test.assertEqual(nil, ZoneLevels.Fill("forever", nil))
end)

-- MajorCities ---------------------------------------------------------------

test.test("major cities: the six capitals on Forever, plus Silvermoon City on Retail", function()
    local MajorCities = test.newAddon("Core/MajorCities.lua").MajorCities
    local capitals = { "Darnassus", "Stormwind City", "Ironforge", "Orgrimmar", "Thunder Bluff", "Undercity" }
    local index
    for index = 1, #capitals do
        test.assertTrue(MajorCities.IsCity(capitals[index], "forever"))
        test.assertTrue(MajorCities.IsCity(capitals[index], "retail"))
    end
    test.assertFalse(MajorCities.IsCity("Silvermoon City", "forever"))
    test.assertTrue(MajorCities.IsCity("Silvermoon City", "retail"))
    test.assertFalse(MajorCities.IsCity("Duskwood", "forever"))
    test.assertFalse(MajorCities.IsCity("stormwind city", "forever"))
    test.assertFalse(MajorCities.IsCity(nil, "retail"))
    test.assertFalse(MajorCities.IsCity("Ironforge", "unknown"))
end)
