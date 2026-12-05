local _, addon = ...

-- Guild Recruit's prompts: one window of its own in the new UI's look (a
-- Theme panel with a gold edge, Inter text and Widgets buttons), centered
-- horizontally about a quarter to a third of the way down the screen, well
-- away from the Greetings card on the left. A "Guild Recruit" title heads
-- it, then one row per prompt with its question and Post, Not now and Off
-- here buttons. It can always be dragged somewhere else, and it stays where
-- it's dropped, across reloads and on every character. The frame is made on
-- first use and reused. Like the other adapters, a failing frame call hides
-- the prompts rather than raising an error.
local Theme = addon.Theme

local RecruitPrompts = {
    WIDTH = 480,
    HEADER_HEIGHT = 36,
    ROW_HEIGHT = 36,
    PADDING = 14,
    BUTTON_WIDTH = 72,
    SMALL_BUTTON_WIDTH = 56,
    CLOSE_SIZE = 20,
    -- How far down the screen the window's top sits, as a share of the
    -- screen's height, and the offset used when the height is unknown.
    DOWN_SHARE = 0.28,
    DEFAULT_OFFSET = 220,
    -- The layer the window is drawn on: above the add-on's window.
    STRATA = "DIALOG",
}
addon.RecruitPrompts = RecruitPrompts

local Prompts = {}
Prompts.__index = Prompts

-- `options.loadAnchor()` returns the saved position ({ point, x, y }) or
-- nil; `options.saveAnchor(anchor)` saves a new one.
function RecruitPrompts.Create(client, options)
    options = options or {}
    return setmetatable({
        environment = client.environment,
        loadAnchor = options.loadAnchor or function() return nil end,
        saveAnchor = options.saveAnchor or function() end,
        rows = {},
        prompts = {},
    }, Prompts)
end

-- Puts the window where it was last dropped, else at its default place.
function Prompts:place(frame)
    local parent = self.environment.UIParent
    local ok, saved = pcall(self.loadAnchor)
    frame:ClearAllPoints()
    if ok and type(saved) == "table"
        and pcall(frame.SetPoint, frame, saved.point, parent, saved.point, saved.x, saved.y)
    then
        return
    end
    frame:ClearAllPoints()
    frame:SetPoint("TOP", parent, "TOP", 0, -self:offset())
end

-- Saves where the window was dropped, as its top-left corner's offset from
-- the screen's top-left, and pins it there, so it grows downward from that
-- corner as prompts come and go.
function Prompts:saveCurrent()
    pcall(function()
        local parent = self.environment.UIParent
        local left, top = self.frame:GetLeft(), self.frame:GetTop()
        local parentTop = parent:GetTop()
        if left == nil or top == nil or parentTop == nil then
            return
        end
        local position = { point = "TOPLEFT", x = left, y = top - parentTop }
        self.frame:ClearAllPoints()
        self.frame:SetPoint(position.point, parent, position.point, position.x, position.y)
        self.saveAnchor(position)
    end)
end

-- How far below the screen's top edge the window sits.
function Prompts:offset()
    local parent = self.environment.UIParent
    local ok, height = pcall(function()
        return parent:GetHeight()
    end)
    if ok and type(height) == "number" and height > 0 then
        return math.floor(height * RecruitPrompts.DOWN_SHARE)
    end
    return RecruitPrompts.DEFAULT_OFFSET
end

-- The window, made on first use.
function Prompts:window()
    if self.frame ~= nil then
        return self.frame
    end
    local ui = addon.Widgets.Create(self.environment)
    self.ui = ui
    local frame = ui:Panel(self.environment.UIParent, { fill = "background", border = "gold" })
    frame:SetWidth(RecruitPrompts.WIDTH)
    frame:SetHeight(RecruitPrompts.HEADER_HEIGHT + RecruitPrompts.ROW_HEIGHT)
    -- A strata of its own, above the add-on's window (HIGH): sharing a
    -- strata, the game layers frames by level, which put this window's
    -- text and buttons above that window's background but its own
    -- background below it. Its rows and buttons inherit this strata, so
    -- the whole window stays together on top.
    frame:SetFrameStrata(RecruitPrompts.STRATA)
    frame:SetClampedToScreen(true)
    self.frame = frame
    self:place(frame)
    -- Dragging anywhere but its buttons moves it.
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function()
        frame:StartMoving()
    end)
    frame:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        self:saveCurrent()
    end)

    frame.title = ui:Text(frame, "Guild Recruit", "semibold", "title", "text")
    frame.title:SetPoint("TOPLEFT", frame, "TOPLEFT", RecruitPrompts.PADDING, -RecruitPrompts.PADDING)

    frame:Hide()
    return frame
end

-- A row's frame, the window's full width; the layout places it.
function Prompts:rowFrame()
    local frame = self.environment.CreateFrame("Frame", nil, self:window())
    frame:SetWidth(RecruitPrompts.WIDTH)
    frame:SetHeight(RecruitPrompts.ROW_HEIGHT)
    return frame
end

-- Its text, on the left up to `rightOf`, one line in the body font.
function Prompts:rowText(frame, rightOf)
    local text = self.ui:Text(frame, "", "regular", "body", "text")
    text:SetPoint("LEFT", frame, "LEFT", RecruitPrompts.PADDING, 0)
    text:SetPoint("RIGHT", rightOf, "LEFT", -Theme.SPACING.s, 0)
    text:SetJustifyH("LEFT")
    if type(text.SetWordWrap) == "function" then
        text:SetWordWrap(false)
    end
    return text
end

function Prompts:row(index)
    if self.rows[index] ~= nil then
        return self.rows[index]
    end
    local ui = self.ui or addon.Widgets.Create(self.environment)
    local frame = self:rowFrame()
    local row = { frame = frame }
    local function answer(name)
        return function()
            if row.key ~= nil and self.handlers ~= nil then
                self.handlers[name](row.key)
            end
        end
    end
    local function button(text, kind, width, name)
        local made = ui:Button(frame, text, kind, answer(name))
        made:SetWidth(width)
        return made
    end
    -- Off here sits at the far right, Not now left of it, then Post.
    row.offHere = button("Off here", "secondary", RecruitPrompts.BUTTON_WIDTH, "offHere")
    row.offHere:SetPoint("RIGHT", frame, "RIGHT", -RecruitPrompts.PADDING, 0)
    row.notNow = button("Not now", "secondary", RecruitPrompts.BUTTON_WIDTH, "notNow")
    row.notNow:SetPoint("RIGHT", row.offHere, "LEFT", -Theme.SPACING.xs, 0)
    row.post = button("Post", "primary", RecruitPrompts.SMALL_BUTTON_WIDTH, "post")
    row.post:SetPoint("RIGHT", row.notNow, "LEFT", -Theme.SPACING.xs, 0)
    row.text = self:rowText(frame, row.post)

    self.rows[index] = row
    return row
end

-- The question's row, made on first use.
function Prompts:questionRow()
    if self.question ~= nil then
        return self.question
    end
    local ui = self.ui or addon.Widgets.Create(self.environment)
    local frame = self:rowFrame()
    frame:SetPoint("TOPLEFT", self:window(), "TOPLEFT", 0, -RecruitPrompts.HEADER_HEIGHT)

    local row = { frame = frame }
    local function answer(name)
        return function()
            if self.questionHandlers ~= nil then
                self.questionHandlers[name]()
            end
        end
    end
    row.close = ui:IconButton(frame, Theme.TEXTURES.close, RecruitPrompts.CLOSE_SIZE, answer("close"))
    row.close:SetPoint("RIGHT", frame, "RIGHT", -RecruitPrompts.PADDING, 0)
    row.no = ui:Button(frame, "No", "secondary", answer("no"))
    row.no:SetWidth(RecruitPrompts.SMALL_BUTTON_WIDTH)
    row.no:SetPoint("RIGHT", row.close, "LEFT", -Theme.SPACING.xs, 0)
    row.yes = ui:Button(frame, "Yes", "primary", answer("yes"))
    row.yes:SetWidth(RecruitPrompts.SMALL_BUTTON_WIDTH)
    row.yes:SetPoint("RIGHT", row.no, "LEFT", -Theme.SPACING.xs, 0)
    row.text = self:rowText(frame, row.yes)
    self.question = row
    return row
end

-- Lays out the question (when there is one) above the prompts, and hides
-- the window when there's nothing to show.
function Prompts:layout()
    local count = #self.prompts
    if count == 0 and self.questionText == nil and self.frame == nil then
        return
    end
    local window = self:window()
    local top = 0
    if self.questionText ~= nil then
        local question = self:questionRow()
        question.text:SetText(self.questionText)
        question.frame:Show()
        top = 1
    elseif self.question ~= nil then
        self.question.frame:Hide()
    end
    local index
    for index = 1, count do
        local row = self:row(index)
        row.key = self.prompts[index].key
        row.text:SetText(self.prompts[index].text or "")
        row.frame:ClearAllPoints()
        row.frame:SetPoint("TOPLEFT", window, "TOPLEFT", 0,
            -RecruitPrompts.HEADER_HEIGHT - (top + index - 1) * RecruitPrompts.ROW_HEIGHT)
        row.frame:Show()
    end
    for index = count + 1, #self.rows do
        self.rows[index].key = nil
        self.rows[index].frame:Hide()
    end
    if count + top == 0 then
        window:Hide()
    else
        window:SetHeight(RecruitPrompts.HEADER_HEIGHT + (count + top) * RecruitPrompts.ROW_HEIGHT
            + RecruitPrompts.PADDING / 2)
        window:Show()
    end
end

-- Draws `prompts` ({ key, text } each). `handlers.post(key)`,
-- `handlers.notNow(key)` and `handlers.offHere(key)` answer the buttons.
function Prompts:Show(prompts, handlers)
    if type(self.environment.CreateFrame) ~= "function" then
        return false
    end
    self.handlers = handlers
    self.prompts = prompts or {}
    return (pcall(self.layout, self))
end

-- Shows the login question (`question` is its text) or hides it (nil).
-- `handlers.yes()`, `handlers.no()` and `handlers.close()` answer its
-- buttons.
function Prompts:Ask(question, handlers)
    if type(self.environment.CreateFrame) ~= "function" then
        return false
    end
    self.questionHandlers = handlers
    self.questionText = question
    return (pcall(self.layout, self))
end
