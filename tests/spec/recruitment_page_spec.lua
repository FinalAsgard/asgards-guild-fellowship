local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")
local fakeFrames = require("tests.fake_frames")

-- The AGF window's Recruitment page: its My ads tab.

local OFFICER = "Toolbox-Area52"
local MEMBER = "Visitor-Stormrage"

-- The whole add-on logged in on Retail as `playerName`, with the roster
-- scanned. `options.before(world)` runs before the add-on loads.
local function login(playerName, options)
    options = options or {}
    local world = fixtures.newEnvironment("Retail", { playerName = playerName, addonName = options.addonName })
    if options.before ~= nil then
        options.before(world)
    end
    fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    fixtures.fire(world, "PLAYER_ENTERING_WORLD")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world)
    return world
end

-- Opens the AGF window on Recruitment with `/agf recruit`, on frames that
-- draw (installed after login, so the fixtures' event frames keep working).
local function open(world)
    if world.addon.recruitmentPage == nil then
        fakeFrames.install(world.environment)
    end
    fixtures.slash(world, "recruit")
    test.assertTrue(world.addon.agfWindow:IsOpen())
    test.assertEqual("recruitment", world.addon.agfWindow:Page())
    return world.addon.recruitmentPage
end

local function click(button)
    button.scripts.OnClick(button, "LeftButton")
end

-- Types `text` into input field `field`, as the player would.
local function typeInto(field, text)
    field.box:SetText(text)
    field.box.scripts.OnTextChanged(field.box, true)
end

test.test("recruitment page: a member gets Recruitment after Greetings, and /agf recruit opens it on My ads", function()
    local world = login(MEMBER)
    fixtures.slash(world, "help")
    test.assertContains(table.concat(world.messages, "\n"), "/agf recruit - open your Guild Recruit settings")

    local page = open(world)
    local window = world.addon.agfWindow

    test.assertTrue(window:ModuleShown("recruitment"))
    local order = {}
    local index
    for index = 1, #window.moduleButtons do
        order[index] = window.moduleButtons[index].id
    end
    test.assertContains(table.concat(order, ","), "greetings,recruitment")
    test.assertEqual("Recruitment", window.pages.recruitment.title.text)
    test.assertEqual("myads", page:Tab())
    test.assertEqual("myads", page.tabRow:Selected())
end)

test.test("recruitment page: the header shows the user's ad count, as RecruitStats' own summary does", function()
    local world = login(MEMBER)
    local store = world.addon.rosterController:Store()
    local stats = store:RecruitOwnStats()
    stats.n = 4
    stats.t = { world.time - 60 }

    local page = open(world)

    test.assertEqual(world.addon.RecruitStats.OwnSummary(stats, world.time), page.summary.text)
    test.assertContains(page.summary.text, "4")
end)

test.test("recruitment page: the opt-in switch reads and writes the character's setting", function()
    local world = login(MEMBER)
    local page = open(world)
    local switch = page.switches.recruitOptIn
    local store, selfKey = world.addon.rosterController:Store(), world.addon.rosterController:SelfKey()

    test.assertFalse(switch:IsOn())
    click(switch)
    test.assertTrue(switch:IsOn())
    test.assertTrue(store:RecruitOptedIn(selfKey))

    -- Changed elsewhere (a slash command, the old window), the switch follows.
    world.addon.settings:Set("recruitOptIn", false)
    test.assertFalse(switch:IsOn())
end)

test.test("recruitment page: My ad and Guild ad are matching cards, each with its own switch", function()
    local world = login(OFFICER)
    world.addon.settings:Set("recruitGuildAd", "Knights recruit! Whisper for an invite.")
    local page = open(world)

    test.assertEqual("My ad", page.myAd.title.text)
    test.assertEqual("Guild ad", page.guildAd.title.text)
    test.assertEqual(page.myAd.height, page.guildAd.height)
    test.assertTrue(page.myAd.switch:IsOn())
    test.assertTrue(page.guildAd.switch:IsOn())
    test.assertEqual("ADS YOU POST · EACH PROMPT PICKS ONE THAT'S ENABLED, AT RANDOM", string.upper(page.heading.text))
    test.assertContains(page.explain.text, "With both enabled, each prompt picks one of them at random")
    test.assertContains(page.explain.text, "With one enabled, it's always that one")

    -- The guild ad reads in full, and only officers change it.
    test.assertEqual("Knights recruit! Whisper for an invite.", page.guildAd.text.text)
    test.assertEqual("Only officers can change it.", page.guildAd.note.text)

    -- Each switch saves its own setting.
    click(page.myAd.switch)
    test.assertFalse(world.addon.rosterController:Store():RecruitUseOwnAd())
    test.assertFalse(page.myAd.switch:IsOn())
    click(page.guildAd.switch)
    test.assertFalse(world.addon.rosterController:Store():RecruitUseOfficerAd())
    test.assertFalse(page.guildAd.switch:IsOn())
end)

test.test("recruitment page: My ad is edited in place with a live counter out of 255", function()
    local world = login(MEMBER)
    local page = open(world)

    typeInto(page.myAd.input, "Join us!")

    test.assertEqual("Join us!", world.addon.rosterController:Store():RecruitAd())
    test.assertEqual("8/255", page.myAd.input.counter.text)
    test.assertTrue(page.myAd.input.box.multiLine)

    -- Saved elsewhere, it shows on the next refresh.
    world.addon.settings:Set("recruitAd", "Another ad")
    page:Refresh()
    test.assertEqual("Another ad", page.myAd.input:GetValue())
end)

test.test("recruitment page: with no guild ad, its card says the officers haven't set one", function()
    local world = login(MEMBER)
    local page = open(world)

    test.assertEqual("The officers haven't set a guild ad yet.", page.guildAd.text.text)
    test.assertEqual("", page.guildAd.note.text)
end)

test.test("recruitment page: each timer slider shows its value and the guild's minimum hatched on its track", function()
    local world = login(OFFICER)
    world.addon.settings:Set("recruitGeneralGap", 45)
    world.addon.settings:Set("recruitMyTradeGap", 90)
    local page = open(world)
    local general, trade = page.sliders.recruitMyGeneralGap, page.sliders.recruitMyTradeGap

    test.assertEqual(60, general.slider:GetValue())
    test.assertEqual("1 h", general.slider.text.text)
    test.assertEqual(90, trade.slider:GetValue())
    test.assertEqual("1 h 30 min", trade.slider.text.text)
    -- Today's bounds: 5 minutes to 4 hours.
    test.assertEqual(5, general.min)
    test.assertEqual(240, general.max)

    test.assertEqual("Guild floor: 45 min", general.floor.text)
    test.assertEqual("Guild floor: 10 min", trade.floor.text)
    test.assertTrue(general.hatch.shown)
    test.assertEqual(world.addon.RecruitmentPage.HatchWidth(45, 5, 240, general.trackWidth), general.hatch.width)
    test.assertEqual(world.addon.RecruitmentPage.HatchWidth(10, 5, 240, trade.trackWidth), trade.hatch.width)

    -- Dragging saves nothing until the slider is let go, so no chat line per
    -- minute it passes; any whole minute is taken.
    local lines = #world.messages
    general.slider.slider.scripts.OnValueChanged(general.slider.slider, 121, true)
    test.assertEqual(60, world.addon.rosterController:Store():RecruitMyGap("general"))
    general.slider.slider.scripts.OnMouseUp(general.slider.slider)
    test.assertEqual(121, world.addon.rosterController:Store():RecruitMyGap("general"))
    test.assertEqual(lines, #world.messages)
end)

test.test("recruitment page: the hatched floor's width is its share of the track", function()
    local world = login(MEMBER)
    local HatchWidth = world.addon.RecruitmentPage.HatchWidth

    test.assertEqual(0, HatchWidth(5, 5, 240, 350))
    test.assertEqual(350, HatchWidth(240, 5, 240, 350))
    test.assertEqual(350, HatchWidth(300, 5, 240, 350))
    test.assertEqual(37, HatchWidth(30, 5, 240, 350))
    test.assertEqual(0, HatchWidth(nil, 5, 240, 350))
end)

test.test("recruitment page: on a character that can't invite, the tab is greyed with the reason", function()
    local world = login(MEMBER)
    world.canInvite = false
    local page = open(world)

    test.assertFalse(page:IsEnabled())
    test.assertTrue(page.cantInvite.shown)
    test.assertContains(page.cantInvite.text, "can't invite to the guild")
    test.assertEqual(world.addon.RecruitmentPage.DISABLED_ALPHA, page.controls.alpha)

    -- Back on a character that can, it's live again.
    world.canInvite = true
    page:Refresh()
    test.assertTrue(page:IsEnabled())
    test.assertFalse(page.cantInvite.shown)
    test.assertEqual(1, page.controls.alpha)
end)

test.test("recruitment page: while the guild is paused, the banner shows and settings stay editable", function()
    local world = login(OFFICER)
    world.addon.settings:Set("recruitPaused", true)
    local page = open(world)

    test.assertTrue(page:IsPaused())
    test.assertTrue(page.banner.shown)
    test.assertContains(page.banner.text.text, "paused recruitment")
    test.assertContains(page.banner.text.text, "Your ad and timers are kept")
    test.assertTrue(page:IsEnabled())
    click(page.switches.recruitOptIn)
    test.assertTrue(page.switches.recruitOptIn:IsOn())

    world.addon.settings:Set("recruitPaused", false)
    page:Refresh()
    test.assertFalse(page:IsPaused())
    test.assertFalse(page.banner.shown)
end)

-- Recent ads ------------------------------------------------------------------

local GENERAL = "general:map:2339"

-- The shown Recent ads row frames of `kind`.
local function recentRows(page, kind)
    local rows = {}
    local _, row
    for _, row in ipairs(page:RecentRows()) do
        if row.kind == kind then
            table.insert(rows, row)
        end
    end
    return rows
end

-- Hears that `sender` advertised in channel `key`, `ago` seconds back.
local function heard(world, key, sender, ago)
    world.addon.guildRecruit:OnMessage({ v = 1, t = "advertised", k = key,
        n = key == "trade" and "Trade" or "General", a = world.time - ago }, sender)
end

test.test("recent ads: Next ad is Due once the guild's minimum wait has passed, else In N min rounded up", function()
    local world = login(MEMBER)
    local GuildRecruit = world.addon.GuildRecruit
    local config = world.addon.guildRecruit:Config()
    local now = world.time

    -- General waits 30 minutes, Trade 10, by default.
    test.assertEqual("In 30 min", GuildRecruit.NextAd(GENERAL, now, now, config))
    test.assertEqual("In 21 min", GuildRecruit.NextAd(GENERAL, now - 9 * 60 - 1, now, config))
    test.assertEqual("In 1 min", GuildRecruit.NextAd(GENERAL, now - 29 * 60 - 59, now, config))
    test.assertEqual("Due", GuildRecruit.NextAd(GENERAL, now - 30 * 60, now, config))
    test.assertEqual("In 10 min", GuildRecruit.NextAd("trade", now, now, config))
    test.assertEqual("In 4 min", GuildRecruit.NextAd("trade", now - 6 * 60 - 30, now, config))
    test.assertEqual("Due", GuildRecruit.NextAd("trade", now - 10 * 60, now, config))
    test.assertEqual("Due", GuildRecruit.NextAd("trade", now - 3600, now, config))
end)

test.test("recent ads: Next ad follows the officers' minimum waits for each channel type", function()
    local world = login(OFFICER)
    world.addon.settings:Set("recruitGeneralGap", 90)
    world.addon.settings:Set("recruitTradeGap", 20)
    heard(world, GENERAL, MEMBER, 60 * 60)
    heard(world, "trade", MEMBER, 15 * 60)

    local rows = {}
    local _, row
    for _, row in ipairs(world.addon.rosterController:RecentAdsView()) do
        if row.kind == "ad" then
            rows[row.label] = row.next
        end
    end
    test.assertEqual("In 30 min", rows["Dornogal General"])
    test.assertEqual("In 5 min", rows["Trade"])
end)

test.test("recent ads: the tab lists each channel, its poster as a Button to the Roster, when, and Next ad", function()
    local world = login(MEMBER)
    heard(world, "trade", OFFICER, 4 * 60)
    world.addon.guildRecruit:OnMessage({ v = 1, t = "channel-time", k = GENERAL, a = world.time - 40 * 60 },
        OFFICER)
    local page = open(world)
    click(page.tabRow.tabs[2])

    test.assertEqual("recent", page:Tab())
    test.assertTrue(page.tabs.recent.shown)
    test.assertFalse(page.tabs.myads.shown)
    local ads = recentRows(page, "ad")
    test.assertEqual(2, #ads)
    test.assertEqual("Trade", ads[1].channel.text)
    test.assertEqual("4 min ago", ads[1].recent.text)
    test.assertContains(ads[1].next.text, "In 6 min")
    -- The poster: their name in class color, their alias in grey.
    test.assertTrue(ads[1].poster.shown)
    test.assertContains(ads[1].poster.label.text, "Toolbox")
    test.assertContains(ads[1].poster.label.text, "|c")
    test.assertContains(ads[1].by.text, "TheTool")
    -- A time heard without a poster: "not known", and no Button.
    test.assertEqual("Dornogal General", ads[2].channel.text)
    test.assertFalse(ads[2].poster.shown)
    test.assertContains(ads[2].by.text, "not known")
    test.assertContains(ads[2].next.text, "Due")

    -- The name is a Button that opens the poster on the Roster.
    click(ads[1].poster)
    test.assertEqual("roster", world.addon.agfWindow:Page())
    local _, partition = world.addon.rosterController:QuietContext()
    test.assertEqual(partition:GetCharacter("toolbox-area52").player, world.addon.rosterPage:Selected())
end)

test.test("recent ads: with no recent ads known, the tab says so", function()
    local world = login(MEMBER)
    local page = open(world)
    page:ShowTab("recent")

    test.assertEqual(0, #recentRows(page, "ad"))
    local empty = recentRows(page, "empty")
    test.assertEqual(1, #empty)
    test.assertContains(empty[1].channel.text, "No advertised zones known.")
end)

test.test("recent ads: zones turned off with Off here list with their date and a Turn back on button", function()
    local world = login(MEMBER)
    local store = world.addon.rosterController:Store()
    store:SetRecruitOffZone("map:2339", "Dornogal", world.time - 3600)
    local page = open(world)
    page:ShowTab("recent")

    local off = recentRows(page, "off")
    test.assertEqual(1, #off)
    test.assertEqual("Dornogal (General and Trade)", off[1].channel.text)
    test.assertEqual(world.addon.rosterController.client:FormatDate(world.time - 3600), off[1].by.text)
    test.assertTrue(off[1].action.shown)
    test.assertTrue(type(off[1].action.scripts.OnClick) == "function")

    click(off[1].action)
    test.assertEqual(nil, store:RecruitOffZones()["map:2339"])
    test.assertEqual(0, #recentRows(page, "off"))
end)

test.test("recent ads: /agfdev adstest fills the tab with stand-ins on this screen alone", function()
    local world = login(MEMBER, { addonName = "AsgardsGuildFellowshipDev" })
    local store = world.addon.rosterController:Store()
    local page = open(world)
    test.assertEqual(0, #recentRows(page, "ad"))

    fixtures.slash(world, "adstest")

    test.assertContains(table.concat(world.messages, "\n"),
        "Stand-in ads are on the Recruitment window's Advertised Zones")
    test.assertEqual("recent", page:Tab())
    local ads = recentRows(page, "ad")
    test.assertEqual(4, #ads)
    test.assertEqual("Trade", ads[1].channel.text)
    test.assertEqual("3 min ago", ads[1].recent.text)
    -- Only the spacer above the off zones; no "none known" line.
    test.assertEqual(1, #recentRows(page, "empty"))
    -- Turn back on drops the stand-in zone, and nothing was ever saved.
    local off = recentRows(page, "off")
    test.assertEqual(1, #off)
    test.assertEqual("Desolace (General and Trade)", off[1].channel.text)
    click(off[1].action)
    test.assertEqual(0, #recentRows(page, "off"))
    test.assertEqual(nil, next(store:RecruitOffZones()))
    local _, partition = world.addon.rosterController:QuietContext()
    test.assertEqual(nil, next(partition:GetRecruitLedger()))
end)

test.test("recent ads: /agfdev adstest is only in the Dev build", function()
    local world = login(MEMBER)
    open(world)

    fixtures.slash(world, "adstest")

    test.assertFalse(string.find(table.concat(world.messages, "\n"), "Stand-in ads", 1, true) ~= nil)
end)

test.test("recent ads: the times refresh on a timer while the tab shows, and stop once it's hidden", function()
    local world = login(MEMBER)
    heard(world, "trade", OFFICER, 0)
    local page = open(world)
    page:ShowTab("recent")
    test.assertEqual("just now", recentRows(page, "ad")[1].recent.text)

    fixtures.runTimers(world, 60)
    test.assertEqual("1 min ago", recentRows(page, "ad")[1].recent.text)
    fixtures.runTimers(world, 60)
    test.assertEqual("2 min ago", recentRows(page, "ad")[1].recent.text)

    -- Hidden: the timer stops and nothing redraws.
    world.addon.agfWindow:Close()
    fixtures.runTimers(world, 120)
    test.assertEqual("2 min ago", recentRows(page, "ad")[1].recent.text)
    -- And another tab stops it too.
    test.assertTrue(world.addon.agfWindow:Open("recruitment"))
    page:ShowTab("myads")
    local drawn = recentRows(page, "ad")[1].recent.text
    fixtures.runTimers(world, 120)
    test.assertEqual(drawn, recentRows(page, "ad")[1].recent.text)
end)

-- The shown Recruiters row frames of `kind`.
local function recruiterRows(page, kind)
    local rows = {}
    local _, row
    for _, row in ipairs(page:RecruiterRows()) do
        if row.kind == kind then
            table.insert(rows, row)
        end
    end
    return rows
end

test.test("recruiters: a member gets the tab, ranked by 30 days then all time, with their own row highlighted", function()
    local world = login(MEMBER)
    local stats = world.addon.rosterController:Store():RecruitOwnStats()
    stats.n = 5
    stats.t = { world.time - 60, world.time - 120 }
    world.addon.guildRecruit:OnMessage({ v = 1, t = "advertised", k = "trade", n = "Trade", a = world.time,
        r = { n = 40, t = { world.time } } }, OFFICER)
    local page = open(world)
    click(page.tabRow.tabs[3])

    test.assertEqual("recruiters", page:Tab())
    test.assertTrue(page.tabs.recruiters.shown)
    test.assertFalse(page.tabs.myads.shown)
    local heading = recruiterRows(page, "heading")
    test.assertContains(heading[1].recent.text, "LAST 30 DAYS")
    test.assertContains(heading[1].total.text, "ALL TIME")
    local rows = recruiterRows(page, "recruiter")
    test.assertEqual(2, #rows)
    -- The member's 2 in the last 30 days beat the officer's 1, despite 40 all time.
    test.assertEqual("1", rows[1].place.text)
    test.assertContains(rows[1].player.label.text, "Visitor")
    test.assertEqual("2", rows[1].recent.text)
    test.assertEqual("5", rows[1].total.text)
    test.assertTrue(rows[1].own)
    test.assertTrue(rows[1].fillShape.bands[1].shown)
    test.assertContains(rows[1].alias.text, "you")
    -- The officer: class-colored name, grey alias, not highlighted.
    test.assertEqual("2", rows[2].place.text)
    test.assertContains(rows[2].player.label.text, "|c")
    test.assertContains(rows[2].player.label.text, "Toolbox")
    test.assertContains(rows[2].alias.text, "TheTool")
    test.assertEqual("40", rows[2].total.text)
    test.assertFalse(rows[2].own)
    test.assertFalse(rows[2].fillShape.bands[1].shown)
end)

test.test("recruiters: a name is a Button that opens that player on the Roster", function()
    local world = login(MEMBER)
    world.addon.guildRecruit:OnMessage({ v = 1, t = "advertised", k = "trade", n = "Trade", a = world.time,
        r = { n = 1, t = { world.time } } }, OFFICER)
    local page = open(world)
    page:ShowTab("recruiters")

    local row = recruiterRows(page, "recruiter")[1]
    test.assertTrue(row.player.shown)
    test.assertTrue(type(row.player.scripts.OnClick) == "function")
    click(row.player)
    test.assertEqual("roster", world.addon.agfWindow:Page())
    local _, partition = world.addon.rosterController:QuietContext()
    test.assertEqual(partition:GetCharacter("toolbox-area52").player, world.addon.rosterPage:Selected())
end)

test.test("recruiters: when nobody has advertised, the tab says so", function()
    local world = login(MEMBER)
    local page = open(world)
    page:ShowTab("recruiters")

    test.assertEqual(0, #recruiterRows(page, "recruiter"))
    local empty = recruiterRows(page, "empty")
    test.assertEqual(1, #empty)
    test.assertContains(empty[1].alias.text, "Nobody has advertised yet.")
end)

-- Officer Settings --------------------------------------------------------------

test.test("officer settings: the tab is hidden from members, who can't open it", function()
    local world = login(MEMBER)
    local page = open(world)

    test.assertFalse(page:IsOfficer())
    test.assertFalse(page.tabRow.tabs[4].shown)
    page:ShowTab("officer")
    test.assertEqual("myads", page:Tab())
    test.assertFalse(page.tabs.officer.shown)
end)

test.test("officer settings: an officer gets the tab, with Pause first, the guild ad and both floors", function()
    local world = login(OFFICER)
    world.addon.settings:Set("recruitGuildAd", "Join us")
    local page = open(world)

    test.assertTrue(page:IsOfficer())
    test.assertTrue(page.tabRow.tabs[4].shown)
    click(page.tabRow.tabs[4])
    test.assertEqual("officer", page:Tab())
    test.assertTrue(page.tabs.officer.shown)
    test.assertFalse(page.tabs.myads.shown)
    test.assertEqual("Pause recruitment for the whole guild", page.pause.label.text)
    test.assertEqual("Join us", page.officerAd:GetValue())
    -- Today's bounds: General from 15 min, Trade from 5, both up to 4 hours.
    local general, trade = page.officerSliders.recruitGeneralGap, page.officerSliders.recruitTradeGap
    test.assertEqual(15, general.min)
    test.assertEqual(240, general.max)
    test.assertEqual(5, trade.min)
    test.assertEqual(240, trade.max)
    test.assertEqual(30, general.slider:GetValue())
    test.assertEqual(10, trade.slider:GetValue())
end)

test.test("officer settings: an officer's changes save as officer settings and show at once on My ads", function()
    local world = login(OFFICER)
    local page = open(world)
    page:ShowTab("officer")
    local config = function()
        return world.addon.guildRecruit:Config()
    end

    -- Pause: saved, and My ads shows its banner.
    click(page.pause.switch)
    test.assertTrue(config():Get("paused"))
    test.assertTrue(page.pause.switch:IsOn())
    test.assertTrue(page:IsPaused())

    -- The guild ad saves when its box is left, with a live counter as it's typed.
    typeInto(page.officerAd, "Raids and M+")
    test.assertEqual("12/255", page.officerAd.counter.text)
    test.assertEqual("", config():Get("guildAd") or "")
    page.officerAd.box.hooks.OnEditFocusLost(page.officerAd.box)
    test.assertEqual("Raids and M+", config():Get("guildAd"))
    test.assertEqual("Raids and M+", page.guildAd.text.text)

    -- A floor saves when the slider is let go, and My ads' track follows.
    local general = page.officerSliders.recruitGeneralGap
    general.slider.slider.scripts.OnValueChanged(general.slider.slider, 61, true)
    test.assertEqual(30, config():Get("generalGapMinutes"))
    general.slider.slider.scripts.OnMouseUp(general.slider.slider)
    test.assertEqual(61, config():Get("generalGapMinutes"))
    test.assertEqual("Guild floor: 1 h 1 min", page.sliders.recruitMyGeneralGap.floor.text)
end)

test.test("officer settings: switches stay usable on an officer that can't invite", function()
    local world = login(OFFICER, { before = function(world)
        world.canInvite = false
    end })
    local page = open(world)

    test.assertFalse(page:IsEnabled())
    test.assertTrue(page:IsOfficer())
    click(page.pause.switch)
    test.assertTrue(world.addon.guildRecruit:Config():Get("paused"))
end)
