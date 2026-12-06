local _, addon = ...

-- Guild Greet's prompts, as one card in the new UI's look: a Theme panel
-- titled "Greetings", with each prompt a row inside it holding the player's
-- name, a short button named for the kind of greeting ("WB", with the
-- kind in full on hover) and sized to its text, and a small close. A
-- group friend's name is marked by their tier (GroupFriends): blue when grouped with, the raid target star before
-- it too when Frequent, and the star with the name in purple for the Top 5
-- and pinned Friends.
-- The card grows with its prompts up to MAX_ROWS, then its list scrolls.
-- While Slow mode is on, a short "Slow mode · 15 min" sits in its header.
-- Snooze in the header snoozes greetings for half an hour, and the X at its
-- top right closes the card and dismisses every prompt in it.
-- With no prompts it's hidden, unless it's unlocked for moving, when it
-- shows empty with a hint. It can always be dragged by its title bar, and
-- its place is saved when the drag ends; it defaults to the left side of
-- the screen (the right side holds the quest log). Frames are made on
-- first use and reused. Like the other adapters, a failing frame call
-- hides the card rather than raising an error.
local Theme = addon.Theme

local GreetPrompts = {
    TITLE = "Greetings",
    HEADER_HEIGHT = 36,
    ROW_HEIGHT = 36,
    ROW_GAP = 4,
    -- Rows shown before the list scrolls.
    MAX_ROWS = 6,
    PADDING = 12,
    -- Room for the player's name, and for the star before a group
    -- friend's name.
    NAME_WIDTH = 118,
    STAR_WIDTH = 16,
    -- The game's raid target star, drawn inline at the text's height.
    STAR = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:0|t ",
    -- How each group friend tier (GroupFriends) marks the name: a color
    -- (hex RGB) and whether the star goes first.
    FRIEND_MARKS = {
        grouped = { color = "4da6ff" },
        frequent = { color = "4da6ff", star = true },
        top5 = { color = "a335ee", star = true },
        friend = { color = "a335ee", star = true },
    },
    -- The greeting button's width when the client can't measure its labels.
    BUTTON_WIDTH = 110,
    -- Room around a button's label.
    BUTTON_TEXT_PADDING = 12,
    CLOSE_SIZE = 20,
    ROW_CLOSE_SIZE = 18,
    -- The scroll step, a row and its gap.
    SCROLL_STEP = 40,
    -- The card's default place, relative to the screen's left edge.
    DEFAULT_ANCHOR = { point = "LEFT", x = 40, y = 120 },
    -- The greeting button's label for each kind of prompt (GreetPolicy's
    -- categories), and for any other.
    -- Kept short so the card stays narrow; LABEL_HINTS says each in full.
    LABELS = {
        join = "Welcome",
        login = "Greet",
        welcomeBack = "WB",
    },
    LABEL_HINTS = {
        join = "Welcome them to the guild: they just joined.",
        login = "Greet them: they just logged in.",
        welcomeBack = "Welcome them back: they were away a while.",
    },
    DEFAULT_LABEL = "Greet",
    -- The widest countdown a locked button adds to its label: a held
    -- prompt's runs to Slow mode's 15 minutes.
    WIDEST_COUNTDOWN = " (88:88)",
    -- The header's Snooze button.
    SNOOZE = "Snooze",
    SNOOZE_WIDTH = 56,
    SNOOZE_HINT = "Snooze greetings for 30 minutes",
    -- The Slow mode line's hover: what Slow mode does, for `%d` minutes.
    SLOW_HINT = {
        "Officers set Slow mode to cut down how many greetings are posted, so they don't spam guild chat.",
        "Each Greet you press starts a %d-minute cooldown. Until it ends, you get no new prompts, and your other "
            .. "prompts close.",
        "Your Frequent and Top 5 group friends still get prompts, locked until the cooldown ends. "
            .. "Welcomes for new members are never held back.",
    },
    -- Shown in the card while it's unlocked with no prompts.
    MOVE_HINT = "Drag the title to move the card.",
    STRATA = "MEDIUM",
}
addon.GreetPrompts = GreetPrompts

-- A countdown of `seconds`: whole seconds, or minutes and seconds ("4:05")
-- from a minute up.
function GreetPrompts.Countdown(seconds)
    if seconds < 60 then
        return tostring(seconds)
    end
    return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

-- The greeting button's label for a prompt in `category`, with the
-- countdown while Greet is locked for `lockedFor` seconds.
function GreetPrompts.Label(category, lockedFor)
    local label = GreetPrompts.LABELS[category] or GreetPrompts.DEFAULT_LABEL
    if type(lockedFor) == "number" and lockedFor > 0 then
        return label .. " (" .. GreetPrompts.Countdown(lockedFor) .. ")"
    end
    return label
end

-- The name as a prompt shows it: `label`, marked for group friend `tier`
-- (nil for none, shown just as it is).
function GreetPrompts.NameText(label, tier)
    label = label or ""
    local mark = tier and GreetPrompts.FRIEND_MARKS[tier]
    if mark == nil then
        return label
    end
    local text = "|cff" .. mark.color .. label .. "|r"
    if mark.star then
        text = GreetPrompts.STAR .. text
    end
    return text
end

-- The header's Slow mode text for `minutes`.
function GreetPrompts.SlowText(minutes)
    return "Slow mode · " .. minutes .. " min"
end

-- The Slow mode line's hover for `minutes`: a hint table (Widgets' Hint)
-- titled like the line, explaining what Slow mode does.
function GreetPrompts.SlowHint(minutes)
    local notes = {}
    local index
    for index = 1, #GreetPrompts.SLOW_HINT do
        notes[index] = string.format(GreetPrompts.SLOW_HINT[index], minutes)
    end
    return { title = GreetPrompts.SlowText(minutes), rows = {}, notes = notes }
end

local Prompts = {}
Prompts.__index = Prompts

-- `options.loadAnchor()` returns the saved position ({ point, x, y }) or
-- nil; `options.saveAnchor(anchor)` saves a new one;
-- `options.slowModeMinutes()` returns the guild's Slow mode minutes (0 is
-- off; off without it).
function GreetPrompts.Create(client, options)
    options = options or {}
    return setmetatable({
        environment = client.environment,
        loadAnchor = options.loadAnchor or function() return nil end,
        saveAnchor = options.saveAnchor or function() end,
        slowModeMinutes = options.slowModeMinutes or function() return 0 end,
        shownCount = 0,
        rows = {},
        unlocked = false,
    }, Prompts)
end

-- Places `card` at the saved position, else the default.
function Prompts:placeCard(card)
    local ok, saved = pcall(self.loadAnchor)
    local anchor = ok and type(saved) == "table" and saved or GreetPrompts.DEFAULT_ANCHOR
    local parent = self.environment.UIParent
    card:ClearAllPoints()
    if not pcall(card.SetPoint, card, anchor.point, parent, anchor.point, anchor.x, anchor.y) then
        anchor = GreetPrompts.DEFAULT_ANCHOR
        card:ClearAllPoints()
        card:SetPoint(anchor.point, parent, anchor.point, anchor.x, anchor.y)
    end
end

-- How wide `button` needs to be for its current label, as its font draws
-- it, plus padding; nil when the client can't measure text.
local function fittedWidth(button)
    local ok, width = pcall(function()
        return button.label:GetStringWidth()
    end)
    if not ok or type(width) ~= "number" or width <= 0 then
        return nil
    end
    return math.ceil(width) + GreetPrompts.BUTTON_TEXT_PADDING
end

-- The room a row keeps for its greeting button: the longest label with a
-- countdown, as the button's font draws it, plus padding. BUTTON_WIDTH
-- when the client can't measure text.
function Prompts:measureButton(parent)
    local width
    pcall(function()
        local text = self.ui:Text(parent, "", "semibold", "body")
        local _, label
        for _, label in pairs(GreetPrompts.LABELS) do
            text:SetText(label .. GreetPrompts.WIDEST_COUNTDOWN)
            local textWidth = text:GetStringWidth()
            if type(textWidth) == "number" and textWidth > 0 and (width == nil or textWidth > width) then
                width = textWidth
            end
        end
        text:Hide()
    end)
    if width == nil then
        return GreetPrompts.BUTTON_WIDTH
    end
    return math.ceil(width) + GreetPrompts.BUTTON_TEXT_PADDING
end

-- A row's width: padding, the name with room for a star, room for the
-- widest greeting button, and its close.
function Prompts:rowWidth()
    return GreetPrompts.PADDING + GreetPrompts.STAR_WIDTH + GreetPrompts.NAME_WIDTH + Theme.SPACING.s
        + self.buttonWidth + Theme.SPACING.xs + GreetPrompts.ROW_CLOSE_SIZE + Theme.SPACING.s
end

-- The card's width: its rows, with padding on both sides.
function Prompts:width()
    return self:rowWidth() + 2 * GreetPrompts.PADDING
end

-- The card, made on first use: its title bar (title, Slow mode, Snooze, X)
-- and the scrolling list under it.
function Prompts:cardFrame()
    if self.card ~= nil then
        return self.card
    end
    local ui = addon.Widgets.Create(self.environment)
    self.ui = ui
    local parent = self.environment.UIParent
    local card = ui:Panel(parent, { fill = "background", border = "border" })
    -- Hidden until it's complete: a frame call failing part way leaves an
    -- empty frame behind, never shown, and the next draw builds it anew.
    card:Hide()
    self.buttonWidth = self:measureButton(card)
    card:SetWidth(self:width())
    card:SetHeight(GreetPrompts.HEADER_HEIGHT + GreetPrompts.ROW_HEIGHT + GreetPrompts.PADDING)
    card:SetFrameStrata(GreetPrompts.STRATA)
    card:SetMovable(true)
    card:SetClampedToScreen(true)
    self:placeCard(card)

    -- The title bar drags the card; dropping it saves the place.
    local header = self.environment.CreateFrame("Frame", nil, card)
    header:SetPoint("TOPLEFT", card, "TOPLEFT", 0, 0)
    header:SetPoint("TOPRIGHT", card, "TOPRIGHT", 0, 0)
    header:SetHeight(GreetPrompts.HEADER_HEIGHT)
    header:EnableMouse(true)
    header:RegisterForDrag("LeftButton")
    header:SetScript("OnDragStart", function()
        card:StartMoving()
    end)
    header:SetScript("OnDragStop", function()
        card:StopMovingOrSizing()
        self:saveCurrent()
    end)
    self.header = header

    card.title = ui:Text(header, GreetPrompts.TITLE, "semibold", "title", "text")
    card.title:SetPoint("LEFT", header, "LEFT", GreetPrompts.PADDING, 0)
    card.close = ui:IconButton(header, Theme.TEXTURES.close, GreetPrompts.CLOSE_SIZE, function()
        if self.handlers ~= nil and self.handlers.dismissAll ~= nil then
            self.handlers.dismissAll()
        end
    end)
    card.close:SetPoint("RIGHT", header, "RIGHT", -Theme.SPACING.s, 0)
    ui:Hint(card.close, "Close, and dismiss these greetings")
    card.snooze = ui:TextButton(header, GreetPrompts.SNOOZE, GreetPrompts.SNOOZE_WIDTH, function()
        if self.handlers ~= nil and self.handlers.snooze ~= nil then
            self.handlers.snooze()
        end
    end)
    card.snooze:SetPoint("RIGHT", card.close, "LEFT", -Theme.SPACING.xs, 0)
    ui:Hint(card.snooze, GreetPrompts.SNOOZE_HINT)
    card.slow = ui:Text(header, "", "regular", "small", "muted")
    card.slow:SetPoint("RIGHT", card.snooze, "LEFT", -Theme.SPACING.s, 0)
    card.slow:Hide()
    -- Text can't be hovered, so a frame over it carries the explanation.
    card.slowHover = self.environment.CreateFrame("Frame", nil, header)
    card.slowHover:SetAllPoints(card.slow)
    card.slowHover:EnableMouse(true)
    ui:Hint(card.slowHover, nil)
    card.slowHover:Hide()

    card.area, card.list = ui:ScrollList(card, GreetPrompts.SCROLL_STEP, self:rowWidth())
    card.area:SetPoint("TOPLEFT", card, "TOPLEFT", GreetPrompts.PADDING, -GreetPrompts.HEADER_HEIGHT)
    card.area:SetPoint("TOPRIGHT", card, "TOPRIGHT", -GreetPrompts.PADDING, -GreetPrompts.HEADER_HEIGHT)
    card.hint = ui:Text(card, GreetPrompts.MOVE_HINT, "regular", "small", "muted")
    card.hint:SetPoint("TOPLEFT", card, "TOPLEFT", GreetPrompts.PADDING, -GreetPrompts.HEADER_HEIGHT)
    card.hint:Hide()

    self.card = card
    return card
end

-- Saves where the card was dropped, as its top-left corner's offset from
-- the screen's top-left, and re-pins it there, so it grows downward.
function Prompts:saveCurrent()
    pcall(function()
        local parent = self.environment.UIParent
        local left, top = self.card:GetLeft(), self.card:GetTop()
        local parentTop = parent:GetTop()
        if left == nil or top == nil or parentTop == nil then
            return
        end
        local position = { point = "TOPLEFT", x = left, y = top - parentTop }
        self.card:ClearAllPoints()
        self.card:SetPoint(position.point, parent, position.point, position.x, position.y)
        self.saveAnchor(position)
    end)
end

function Prompts:IsUnlocked()
    return self.unlocked
end

-- Unlocked (true), the card shows even with no prompts, so it can be
-- dragged into place; locked (false), it hides again when empty. Returns
-- true, or nil and the reason when the client can't draw it.
function Prompts:SetUnlocked(unlocked)
    if type(self.environment.CreateFrame) ~= "function" then
        return nil, "the prompts can't be drawn on this client"
    end
    self.unlocked = unlocked == true
    if not pcall(self.layout, self) then
        self.unlocked = false
        self:hide()
        return nil, "the prompts can't be drawn on this client"
    end
    return true
end

-- Prompt row `index`, made on first use.
function Prompts:row(index)
    if self.rows[index] ~= nil then
        return self.rows[index]
    end
    local ui, list = self.ui, self.card.list
    local frame = ui:Panel(list, { radius = Theme.RADIUS.button, fill = "surface", border = false })
    -- Hidden until Show fills it: a row whose build fails part way never
    -- shows.
    frame:Hide()
    frame:SetWidth(self:rowWidth())
    frame:SetHeight(GreetPrompts.ROW_HEIGHT)
    frame:SetPoint("TOPLEFT", list, "TOPLEFT", 0,
        -(index - 1) * (GreetPrompts.ROW_HEIGHT + GreetPrompts.ROW_GAP))

    local row = { frame = frame }
    -- The close sits at the far right, the greeting button just left of
    -- it, and the name fills the rest.
    row.close = ui:IconButton(frame, Theme.TEXTURES.close, GreetPrompts.ROW_CLOSE_SIZE, function()
        if row.player ~= nil and self.handlers ~= nil then
            self.handlers.close(row.player)
        end
    end)
    row.close:SetPoint("RIGHT", frame, "RIGHT", -Theme.SPACING.xs, 0)
    row.greet = ui:Button(frame, GreetPrompts.DEFAULT_LABEL, "primary", function()
        if row.player ~= nil and self.handlers ~= nil then
            self.handlers.greet(row.player)
        end
    end)
    row.greet:SetWidth(self.buttonWidth)
    row.greet:SetPoint("RIGHT", row.close, "LEFT", -Theme.SPACING.xs, 0)
    ui:Hint(row.greet, nil)
    row.name = ui:Text(frame, "", "semibold", "body", "text")
    row.name:SetPoint("LEFT", frame, "LEFT", Theme.SPACING.s, 0)
    row.name:SetPoint("RIGHT", row.greet, "LEFT", -Theme.SPACING.s, 0)
    row.name:SetJustifyH("LEFT")
    if type(row.name.SetWordWrap) == "function" then
        row.name:SetWordWrap(false)
    end

    self.rows[index] = row
    return row
end

-- Draws the card for the prompts last shown: the rows, the Slow mode
-- text, its height, and whether it shows at all.
function Prompts:layout()
    local count = self.shownCount
    if count == 0 and not self.unlocked then
        self:hide()
        return
    end
    local card = self:cardFrame()
    local read, minutes = pcall(self.slowModeMinutes)
    if count > 0 and read and type(minutes) == "number" and minutes > 0 then
        card.slow:SetText(GreetPrompts.SlowText(minutes))
        card.slow:Show()
        card.slowHover.hint = GreetPrompts.SlowHint(minutes)
        card.slowHover:Show()
    else
        card.slow:Hide()
        card.slowHover:Hide()
    end
    local step = GreetPrompts.ROW_HEIGHT + GreetPrompts.ROW_GAP
    local shownRows = math.max(1, math.min(count, GreetPrompts.MAX_ROWS))
    card.list:SetHeight(math.max(1, count * step - GreetPrompts.ROW_GAP))
    card.area:SetHeight(shownRows * step - GreetPrompts.ROW_GAP)
    card:SetHeight(GreetPrompts.HEADER_HEIGHT + shownRows * step - GreetPrompts.ROW_GAP + GreetPrompts.PADDING)
    if count == 0 then
        card.hint:Show()
    else
        card.hint:Hide()
    end
    card:Show()
end

-- What `/agf probe greet` says about the card: whether it's made and
-- shown, its rows, and the last error drawing it.
function Prompts:ProbeLines()
    local shown = self.card ~= nil and select(2, pcall(self.card.IsShown, self.card)) == true
    local lines = {
        "Greetings card: " .. (self.card == nil and "not made yet" or (shown and "showing" or "hidden"))
            .. ", rows: " .. self.shownCount,
    }
    if self.lastError ~= nil then
        table.insert(lines, "Last draw failed: " .. self.lastError)
    end
    return lines
end

-- Hides the card, if it was made.
function Prompts:hide()
    if self.card ~= nil then
        pcall(self.card.Hide, self.card)
    end
end

-- Draws `prompts` (from GreetPromptQueue:Visible), hiding unused rows.
-- `handlers.greet(player)` and `handlers.close(player)` answer a row's
-- buttons, `handlers.snooze()` the card's Snooze and `handlers.dismissAll()`
-- its X. Each greeting button
-- is named for its prompt's category and sized to fit its text. While
-- `lockedFor` (whole seconds) is above 0, each is greyed out and counts
-- down, as "WB (3)". A prompt held through Slow mode's cooldown
-- (`prompt.heldFor` seconds) is locked the same way, as "Greet (4:32)".
function Prompts:Show(prompts, handlers, lockedFor)
    if type(self.environment.CreateFrame) ~= "function" then
        return false
    end
    self.handlers = handlers
    local ok, problem = pcall(function()
        if #prompts > 0 then
            self:cardFrame()
        end
        local index
        for index = 1, #prompts do
            local prompt = prompts[index]
            local row = self:row(index)
            row.player = prompt.player
            row.name:SetText(GreetPrompts.NameText(prompt.label, prompt.friendTier))
            local waitFor = type(lockedFor) == "number" and lockedFor or 0
            if type(prompt.heldFor) == "number" and prompt.heldFor > waitFor then
                waitFor = prompt.heldFor
            end
            row.greet:SetLabel(GreetPrompts.Label(prompt.category, waitFor))
            row.greet.hint = GreetPrompts.LABEL_HINTS[prompt.category]
            row.greet:SetWidth(fittedWidth(row.greet) or self.buttonWidth)
            row.greet:SetActive(waitFor <= 0)
            row.frame:Show()
        end
        for index = #prompts + 1, #self.rows do
            self.rows[index].player = nil
            self.rows[index].frame:Hide()
        end
        self.shownCount = #prompts
        self:layout()
    end)
    self.lastError = not ok and tostring(problem) or nil
    if not ok then
        -- No row keeps a player it may not be showing.
        self.shownCount = 0
        local index
        for index = 1, #self.rows do
            self.rows[index].player = nil
            pcall(self.rows[index].frame.Hide, self.rows[index].frame)
        end
        self:hide()
    end
    return ok
end
