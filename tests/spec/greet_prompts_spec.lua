local test = require("tests.test_helper")

-- A stand-in for the game's frames, just enough to see the Greetings card:
-- each frame records its last point, size, text, scripts and shown state;
-- every other method does nothing. The screen is 1000 high with its
-- top-left at (0, 1000). With `screen.letterWidth`, text measures that many
-- pixels a letter; without it the client can't measure text.
local function newScreen()
    local screen = { frames = {} }
    local function newFrame(parent)
        local frame = { parent = parent, shown = true, scripts = {} }
        function frame:SetPoint(point, relativeTo, relativePoint, x, y)
            self.point = { point = point, relativeTo = relativeTo, relativePoint = relativePoint, x = x, y = y }
        end
        function frame:ClearAllPoints() self.point = nil end
        function frame:SetScript(name, handler) self.scripts[name] = handler end
        function frame:Show() self.shown = true end
        function frame:Hide() self.shown = false end
        function frame:IsShown() return self.shown end
        function frame:GetLeft() return self.left end
        function frame:GetTop() return self.top end
        function frame:SetWidth(width) self.width = width end
        function frame:SetHeight(height) self.height = height end
        function frame:SetText(text) self.text = text end
        function frame:SetMovable(movable) self.movable = movable end
        function frame:RegisterForDrag(button) self.dragButton = button end
        function frame:StartMoving() self.moving = true end
        function frame:StopMovingOrSizing() self.moving = false end
        function frame:CreateTexture() return newFrame(frame) end
        function frame:CreateFontString() return newFrame(frame) end
        function frame:GetStringWidth()
            if screen.letterWidth == nil then
                return nil
            end
            return #(self.text or "") * screen.letterWidth
        end
        table.insert(screen.frames, frame)
        return setmetatable(frame, {
            __index = function()
                return function() end
            end,
        })
    end
    screen.UIParent = newFrame(nil)
    screen.UIParent.top = 1000
    screen.CreateFrame = function(_, _, parent)
        return newFrame(parent)
    end
    return screen
end

local function newPrompts(saved, letterWidth)
    local addon = test.newAddon("Adapters/Theme.lua", "Adapters/Widgets.lua", "Adapters/GreetPrompts.lua")
    local screen = newScreen()
    screen.letterWidth = letterWidth
    local world = { saved = saved, screen = screen }
    world.prompts = addon.GreetPrompts.Create({ environment = screen }, {
        loadAnchor = function()
            return world.saved
        end,
        saveAnchor = function(anchor)
            world.saved = anchor
        end,
        -- Slow mode is off unless a spec sets `world.slowMinutes`.
        slowModeMinutes = function()
            return world.slowMinutes or 0
        end,
    })
    return world, addon
end

local function prompt(player, category)
    return { player = player, label = "Player " .. player, category = category }
end

local function prompts(count)
    local list = {}
    local index
    for index = 1, count do
        table.insert(list, prompt(index, "login"))
    end
    return list
end

test.test("greet prompts: one card titled Greetings on the left of the screen, a row per prompt", function()
    local world = newPrompts(nil)

    world.prompts:Show({ prompt(1), prompt(2) }, {})

    local card = world.prompts.card
    test.assertTrue(card.shown)
    test.assertEqual("Greetings", card.title.text)
    test.assertEqual("LEFT", card.point.point)
    test.assertEqual(40, card.point.x)
    test.assertEqual(120, card.point.y)
    -- Each prompt is a row in the card's list, one below the other.
    local rows = world.prompts.rows
    test.assertEqual(card.list, rows[1].frame.point.relativeTo)
    test.assertEqual(0, rows[1].frame.point.y)
    test.assertEqual(-40, rows[2].frame.point.y)
    test.assertEqual("Player 2", rows[2].name.text)
end)

test.test("greet prompts: the card opens where it was last dropped", function()
    local world = newPrompts({ point = "TOPLEFT", x = 600, y = -200 })

    world.prompts:Show({ prompt(1) }, {})

    local point = world.prompts.card.point
    test.assertEqual("TOPLEFT", point.point)
    test.assertEqual(world.screen.UIParent, point.relativeTo)
    test.assertEqual(600, point.x)
    test.assertEqual(-200, point.y)
end)

test.test("greet prompts: dragging the title moves the card, and dropping it saves the place", function()
    local world = newPrompts(nil)
    world.prompts:Show({ prompt(1) }, {})
    local card, header = world.prompts.card, world.prompts.header

    test.assertTrue(card.movable)
    test.assertEqual("LeftButton", header.dragButton)
    header.scripts.OnDragStart()
    test.assertTrue(card.moving)
    -- Dropped so its top-left sits at (300, 700) on screen.
    card.left, card.top = 300, 700
    header.scripts.OnDragStop()

    test.assertFalse(card.moving)
    test.assertEqual("TOPLEFT", world.saved.point)
    test.assertEqual(300, world.saved.x)
    test.assertEqual(-300, world.saved.y)
    test.assertEqual(-300, card.point.y)
end)

test.test("greet prompts: with no prompts the card is hidden, and a new prompt shows it again", function()
    local world = newPrompts(nil)

    world.prompts:Show({}, {})
    test.assertEqual(nil, world.prompts.card, "nothing is drawn before the first prompt")

    world.prompts:Show({ prompt(1) }, {})
    test.assertTrue(world.prompts.card.shown)
    world.prompts:Show({}, {})
    test.assertFalse(world.prompts.card.shown)
    test.assertFalse(world.prompts.rows[1].frame.shown)
    world.prompts:Show({ prompt(2) }, {})
    test.assertTrue(world.prompts.card.shown)
end)

test.test("greet prompts: the X dismisses every prompt in the card", function()
    local world = newPrompts(nil)
    local dismissed = 0
    local closed = {}

    world.prompts:Show({ prompt(1), prompt(2) }, {
        dismissAll = function() dismissed = dismissed + 1 end,
        close = function(player) table.insert(closed, player) end,
    })
    world.prompts.card.close.scripts.OnClick(world.prompts.card.close)
    test.assertEqual(1, dismissed)

    -- A row's own close closes just that prompt.
    local row = world.prompts.rows[2]
    row.close.scripts.OnClick(row.close)
    test.assertEqual("2", table.concat(closed, ","))
end)

test.test("greet prompts: past six prompts the card stops growing and its list scrolls", function()
    local world = newPrompts(nil)

    world.prompts:Show(prompts(3), {})
    local card = world.prompts.card
    test.assertEqual(3 * 40 - 4, card.area.height)
    test.assertEqual(36 + 3 * 40 - 4 + 12, card.height)

    world.prompts:Show(prompts(9), {})
    test.assertEqual(6 * 40 - 4, card.area.height, "six rows show")
    test.assertEqual(9 * 40 - 4, card.list.height, "the list holds all nine")
    test.assertEqual(36 + 6 * 40 - 4 + 12, card.height)
    test.assertTrue(world.prompts.rows[9].frame.shown)
end)

test.test("greet prompts: unlocking shows the empty card to move it; locking hides it again", function()
    local world = newPrompts(nil)

    test.assertFalse(world.prompts:IsUnlocked())
    test.assertTrue(world.prompts:SetUnlocked(true))
    test.assertTrue(world.prompts:IsUnlocked())
    test.assertTrue(world.prompts.card.shown)
    test.assertTrue(world.prompts.card.hint.shown)

    world.prompts:Show({ prompt(1) }, {})
    test.assertFalse(world.prompts.card.hint.shown)
    world.prompts:Show({}, {})
    test.assertTrue(world.prompts.card.shown, "it stays while unlocked")

    test.assertTrue(world.prompts:SetUnlocked(false))
    test.assertFalse(world.prompts:IsUnlocked())
    test.assertFalse(world.prompts.card.shown)
end)

test.test("greet prompts: a client that can't draw them refuses to unlock", function()
    local addon = test.newAddon("Adapters/Theme.lua", "Adapters/Widgets.lua", "Adapters/GreetPrompts.lua")
    local prompts = addon.GreetPrompts.Create({ environment = {} })

    local ok, reason = prompts:SetUnlocked(true)

    test.assertEqual(nil, ok)
    test.assertContains(reason, "can't be drawn")
    test.assertFalse(prompts:IsUnlocked())
end)

test.test("greet prompt position: saved account-wide, and an unusable one counts as none", function()
    local addon = test.newAddon("Core/FellowshipStore.lua")
    local database = { schemaVersion = 1, guilds = {} }
    local store = addon.FellowshipStore.Create(database)

    test.assertEqual(nil, store:GreetAnchor())
    test.assertTrue(store:SetGreetAnchor({ point = "TOPLEFT", x = 300, y = -300 }))
    local anchor = addon.FellowshipStore.Create(database):GreetAnchor()
    test.assertEqual("TOPLEFT", anchor.point)
    test.assertEqual(300, anchor.x)
    test.assertEqual(-300, anchor.y)

    local unusable = {
        "corrupt",
        { point = "SIDEWAYS", x = 1, y = 1 },
        { point = "TOPLEFT", x = "1", y = 1 },
        { point = "TOPLEFT", x = 0 / 0, y = 1 },
        { point = "TOPLEFT", x = 1, y = math.huge },
    }
    local index
    for index = 1, #unusable do
        database.greet.anchor = unusable[index]
        test.assertEqual(nil, store:GreetAnchor(), tostring(index))
        test.assertFalse(store:SetGreetAnchor(unusable[index]), tostring(index))
    end
    -- Placing the card again replaces the unusable value.
    test.assertTrue(store:SetGreetAnchor({ point = "LEFT", x = 40, y = 120 }))
    test.assertEqual("LEFT", store:GreetAnchor().point)

    database.greet = "corrupt"
    test.assertFalse(store:SetGreetAnchor({ point = "LEFT", x = 40, y = 120 }))
    test.assertEqual("corrupt", database.greet)
end)

test.test("greet prompts: while Greet is locked, its buttons are greyed out and count down", function()
    local world = newPrompts(nil)

    world.prompts:Show({ prompt(1, "welcomeBack"), prompt(2, "login") }, {}, 3)
    test.assertEqual("WB (3)", world.prompts.rows[1].greet.labelText)
    test.assertEqual("Greet (3)", world.prompts.rows[2].greet.labelText)
    test.assertFalse(world.prompts.rows[2].greet.active)

    world.prompts:Show({ prompt(1, "welcomeBack") }, {}, 0)
    test.assertEqual("WB", world.prompts.rows[1].greet.labelText)
    test.assertTrue(world.prompts.rows[1].greet.active)
end)

test.test("greet prompts: each button has a short name for its kind of greeting, in full on hover, and answers",
    function()
    local world = newPrompts(nil)
    local greeted = {}

    world.prompts:Show({ prompt(1, "join"), prompt(2, "login"), prompt(3, "welcomeBack"),
        prompt(4, "friends"), prompt(5, "unknown") }, {
        greet = function(player) table.insert(greeted, player) end,
    })

    local rows = world.prompts.rows
    test.assertEqual("Welcome", rows[1].greet.labelText)
    test.assertEqual("Greet", rows[2].greet.labelText)
    test.assertEqual("WB", rows[3].greet.labelText)
    test.assertEqual("Welcome them to the guild: they just joined.", rows[1].greet.hint)
    test.assertEqual("Welcome them back: they were away a while.", rows[3].greet.hint)
    -- There's no long-absence prompt any more, or a Friends one: an
    -- unknown kind is a plain Greet.
    test.assertEqual("Greet", rows[4].greet.labelText)
    test.assertEqual("Greet", rows[5].greet.labelText)
    rows[3].greet.scripts.OnClick(rows[3].greet)
    test.assertEqual("3", table.concat(greeted, ","))
end)

test.test("greet prompts: each button fits its own label, and the card has room for the longest", function()
    -- 6 pixels a letter, plus 12 of padding.
    local world = newPrompts(nil, 6)

    world.prompts:Show({ prompt(1, "login"), prompt(2, "join") }, {})

    local rows = world.prompts.rows
    test.assertEqual(#"Greet" * 6 + 12, rows[1].greet.width)
    test.assertEqual(#"Welcome" * 6 + 12, rows[2].greet.width)
    -- The rows match, with room for "Welcome (88:88)".
    local room = #"Welcome (88:88)" * 6 + 12
    local rowWidth = 12 + 16 + 118 + 8 + room + 4 + 18 + 8
    test.assertEqual(rowWidth, rows[1].frame.width)
    test.assertEqual(rows[1].frame.width, rows[2].frame.width)
    test.assertEqual(rowWidth + 24, world.prompts.card.width)

    -- While locked, a button grows to fit its countdown.
    world.prompts:Show({ prompt(1, "login") }, {}, 3)
    test.assertEqual(#"Greet (3)" * 6 + 12, rows[1].greet.width)

    -- A client that can't measure text gets the fixed width.
    world = newPrompts(nil)
    world.prompts:Show({ prompt(1, "login") }, {})
    test.assertEqual(110, world.prompts.rows[1].greet.width)
end)

test.test("greet prompts: while Slow mode is on, the header says so in a few words", function()
    local world, addon = newPrompts(nil)
    world.slowMinutes = 5

    world.prompts:Show({ prompt(1, "login") }, {})

    local slow = world.prompts.card.slow
    test.assertTrue(slow.shown)
    test.assertEqual("Slow mode · 5 min", slow.text)
    test.assertEqual("Slow mode · 15 min", addon.GreetPrompts.SlowText(15))

    -- A changed setting shows at the next redraw.
    world.slowMinutes = 12
    world.prompts:Show({ prompt(1, "login") }, {})
    test.assertEqual("Slow mode · 12 min", slow.text)
end)

test.test("greet prompts: hovering the Slow mode text explains what Slow mode does", function()
    local world = newPrompts(nil)
    world.slowMinutes = 5

    world.prompts:Show({ prompt(1, "login") }, {})

    local hover = world.prompts.card.slowHover
    test.assertTrue(hover.shown)
    test.assertEqual("Slow mode · 5 min", hover.hint.title)
    test.assertContains(hover.hint.notes[1], "don't spam guild chat")
    test.assertContains(hover.hint.notes[2], "starts a 5-minute cooldown")
    test.assertContains(hover.hint.notes[3], "Frequent and Top 5")

    -- With Slow mode off, there's nothing to hover.
    world.slowMinutes = 0
    world.prompts:Show({ prompt(1, "login") }, {})
    test.assertFalse(hover.shown)
end)

test.test("greet prompts: the Slow mode text is hidden at 0, and when the setting can't be read", function()
    local world = newPrompts(nil)
    world.slowMinutes = 5
    world.prompts:Show({ prompt(1, "login") }, {})

    world.slowMinutes = 0
    world.prompts:Show({ prompt(1, "login") }, {})
    test.assertFalse(world.prompts.card.slow.shown)

    world.slowMinutes = "five"
    world.prompts:Show({ prompt(1, "login") }, {})
    test.assertFalse(world.prompts.card.slow.shown)
    test.assertTrue(world.prompts.card.shown, "the prompts still show")
end)

test.test("greet prompts: a failing frame call hides the card without an error", function()
    local world = newPrompts(nil)
    world.prompts:Show({ prompt(1, "login") }, {})
    world.prompts.rows[1].name.SetText = function()
        error("broken")
    end

    test.assertFalse(world.prompts:Show({ prompt(1, "login") }, {}))
    test.assertFalse(world.prompts.card.shown)
end)

test.test("greet prompts: group friends' names are marked by tier, everyone else's left as they are", function()
    local world, addon = newPrompts(nil)
    local GreetPrompts = addon.GreetPrompts
    local star = GreetPrompts.STAR

    test.assertEqual("Bolt", GreetPrompts.NameText("Bolt", nil))
    test.assertEqual("|cff4da6ffBolt|r", GreetPrompts.NameText("Bolt", "grouped"))
    test.assertEqual(star .. "|cff4da6ffBolt|r", GreetPrompts.NameText("Bolt", "frequent"))
    test.assertEqual(star .. "|cffa335eeBolt|r", GreetPrompts.NameText("Bolt", "top5"))
    -- A pinned Friend is marked as the Top 5 are.
    test.assertEqual(star .. "|cffa335eeBolt|r", GreetPrompts.NameText("Bolt", "friend"))
    test.assertContains(star, "UI-RaidTargetingIcon_1")

    local plain, top = prompt(1, "login"), prompt(2, "login")
    top.friendTier = "top5"
    world.prompts:Show({ plain, top }, {})

    test.assertEqual("Player 1", world.prompts.rows[1].name.text)
    test.assertEqual(star .. "|cffa335eePlayer 2|r", world.prompts.rows[2].name.text)
    -- The Greet button keeps its normal look.
    test.assertEqual("Greet", world.prompts.rows[2].greet.labelText)
end)

test.test("greet prompts: a prompt held through Slow mode is locked with the time left, in minutes from a minute up", function()
    local world, addon = newPrompts(nil)
    local held, free = prompt(1, "login"), prompt(2, "join")
    held.heldFor = 272

    world.prompts:Show({ held, free }, {})

    test.assertEqual("Greet (4:32)", world.prompts.rows[1].greet.labelText)
    test.assertFalse(world.prompts.rows[1].greet.active)
    test.assertEqual("Welcome", world.prompts.rows[2].greet.labelText)
    test.assertTrue(world.prompts.rows[2].greet.active)

    -- Under a minute it's whole seconds; the longer of the two locks shows.
    held.heldFor = 45
    world.prompts:Show({ held }, {}, 3)
    test.assertEqual("Greet (45)", world.prompts.rows[1].greet.labelText)
    test.assertEqual("1:05", addon.GreetPrompts.Countdown(65))
    test.assertEqual("15:00", addon.GreetPrompts.Countdown(900))
end)

test.test("greet prompts: Snooze in the card's header snoozes greetings", function()
    local world = newPrompts(nil)
    local snoozed = 0

    world.prompts:Show({ prompt(1) }, { snooze = function() snoozed = snoozed + 1 end })
    local snooze = world.prompts.card.snooze
    test.assertEqual("Snooze", snooze.label.text)
    test.assertEqual("Snooze greetings for 30 minutes", snooze.hint)
    snooze.scripts.OnClick(snooze)

    test.assertEqual(1, snoozed)
end)

test.test("greet prompts: a card that fails part way through being made is made anew at the next draw", function()
    local world = newPrompts(nil)
    local createFrame = world.screen.CreateFrame
    local made = 0
    world.screen.CreateFrame = function(kind, name, parent)
        made = made + 1
        -- The title bar is the second frame the card makes.
        if made == 2 then
            error("broken")
        end
        return createFrame(kind, name, parent)
    end

    test.assertFalse(world.prompts:Show({ prompt(1) }, {}))
    test.assertEqual(nil, world.prompts.card, "the half-made card isn't kept")

    world.screen.CreateFrame = createFrame
    test.assertTrue(world.prompts:Show({ prompt(1) }, {}))
    test.assertTrue(world.prompts.card.shown)
    test.assertEqual("Greetings", world.prompts.card.title.text)
end)

test.test("greet prompts: after a failed draw, no row keeps a player it may not show", function()
    local world = newPrompts(nil)
    local greeted = {}
    world.prompts:Show({ prompt(1) }, { greet = function(player) table.insert(greeted, player) end })
    world.prompts.rows[1].name.SetText = function()
        error("broken")
    end

    test.assertFalse(world.prompts:Show({ prompt(2) }, { greet = function(player) table.insert(greeted, player) end }))
    local row = world.prompts.rows[1]
    test.assertEqual(nil, row.player)
    test.assertFalse(row.frame.shown)
    row.greet.scripts.OnClick(row.greet)
    test.assertEqual(0, #greeted, "a stale row greets nobody")
end)

test.test("greet prompts: probe greet says whether the card is made and showing, and the last draw error", function()
    local world = newPrompts(nil)

    test.assertEqual("Greetings card: not made yet, rows: 0", world.prompts:ProbeLines()[1])

    world.prompts:Show({ prompt(1) }, {})
    test.assertEqual("Greetings card: showing, rows: 1", world.prompts:ProbeLines()[1])
    test.assertEqual(1, #world.prompts:ProbeLines(), "no error to report")

    world.prompts.rows[1].greet.SetLabel = function()
        error("SetLabel broke")
    end
    world.prompts:Show({ prompt(1) }, {})
    test.assertEqual("Greetings card: hidden, rows: 0", world.prompts:ProbeLines()[1])
    test.assertContains(world.prompts:ProbeLines()[2], "Last draw failed:")
    test.assertContains(world.prompts:ProbeLines()[2], "SetLabel broke")
end)

test.test("greet prompts: a row that fails part way through being made never shows", function()
    local world = newPrompts(nil)
    world.prompts:Show({ prompt(1) }, {})
    local list = world.prompts.card.list
    local ui = world.prompts.ui
    ui.Button = function()
        error("no button")
    end

    test.assertFalse(world.prompts:Show({ prompt(1), prompt(2) }, {}))

    local index
    for index = 1, #world.screen.frames do
        local frame = world.screen.frames[index]
        if frame.parent == list then
            test.assertFalse(frame.shown, "no row frame is left showing")
        end
    end
end)
