local _, addon = ...

-- The officers' Guild Log page in the AGF window: how many entries show of
-- the whole log, a search box, a Range dropdown and a Show dropdown (All
-- events, or one event type), then the feed: a pooled scroll list, newest
-- first, under day headings with their counts. Each entry reads as a
-- sentence (GuildLogView); a character the roster knows is a Button in its
-- class color that opens its player on the Roster, and one it no longer
-- knows is grey text.
local GuildLogPage = {
    SEARCH = "Search characters, players, officers",
    SEARCH_WIDTH = 280,
    RANGE_WIDTH = 170,
    SHOW_WIDTH = 170,
    ROW_HEIGHT = 30,
    DAY_HEIGHT = 30,
    TIME_WIDTH = 72,
    DOT_SIZE = 7,
    SCROLL_STEP = 60,
    VIEWPORT = 460,
    EMPTY = "Nothing in the guild log matches.",
    FOOTER = "Click a name to open that player on the Roster. Names in grey aren't on the roster, so they "
        .. "have no player to open.",
    -- The Range dropdown: days back, or nil for all time.
    RANGES = {
        { label = "All time" },
        { days = 7, label = "Last 7 days" },
        { days = 30, label = "Last 30 days" },
        { days = 90, label = "Last 90 days" },
    },
    -- Each event type's color: arrivals green, departures orange and red,
    -- rank changes blue and purple, and the Discord bridge Discord's blurple.
    TYPE_COLORS = {
        join = "6fcf8e",
        invite = "a6e0b8",
        leave = "f0a35a",
        kick = "f07878",
        promote = "6fb2ff",
        demote = "b89aff",
        discord = "5865f2",
        ["discord-link"] = "7983f5",
    },
    -- Grey for the sentence's own words, an alias, and a name the roster no
    -- longer knows.
    WORDS = "c3c8c6",
    QUIET = "858c8a",
}
addon.GuildLogPage = GuildLogPage

local Page = {}
Page.__index = Page

local DOT = " · "

-- A number with thousands commas: 1,284.
local function withCommas(number)
    local text = tostring(number)
    local formatted
    repeat
        text, formatted = string.gsub(text, "^(%d+)(%d%d%d)", "%1,%2")
    until formatted == 0
    return text
end

local function colored(text, hex)
    return "|cff" .. hex .. text .. "|r"
end

-- A small round dot in `hex`'s color, inline in a line of text.
function GuildLogPage.DotText(hex)
    local r, g, b = addon.Theme.Hex(hex)
    return string.format("|T%s:8:8:0:0:8:8:0:8:0:8:%d:%d:%d|t", addon.Theme.TEXTURES.rounded,
        math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end

-- options:
--   feed          function() -> GuildLogView.Build's result plus `filters`
--                 ({ search, range, show }), or nil for anyone who isn't an
--                 officer
--   onSearch      function(text)
--   onRange       function(days): days back, or nil for all time
--   onShow        function(eventType): one event type, or nil for all
--   onOpenPlayer  function(playerId): a name in an entry was clicked
function GuildLogPage.Create(content, ui, options)
    local page = setmetatable({ content = content, ui = ui, options = options or {} }, Page)
    page:build()
    return page
end

function Page:call(name, ...)
    local callback = self.options[name]
    if callback == nil then
        return nil
    end
    return callback(...)
end

function Page:build()
    local ui, content, owner = self.ui, self.content, self
    local Theme = addon.Theme
    local gap = Theme.SPACING.s
    self.counts = ui:Text(content, "", "regular", "body", "muted")
    self.counts:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -6)
    self.search = ui:SearchBox(content, GuildLogPage.SEARCH_WIDTH, GuildLogPage.SEARCH, function(text)
        owner:call("onSearch", text)
    end)
    self.search:SetPoint("TOPLEFT", self.counts, "BOTTOMLEFT", 0, -Theme.SPACING.m)
    self.rangeButton = ui:Button(content, "", "secondary", function(button)
        owner:rangeMenu(button)
    end)
    self.rangeButton:SetWidth(GuildLogPage.RANGE_WIDTH)
    self.rangeButton:SetPoint("LEFT", self.search, "RIGHT", gap, 0)
    self.showButton = ui:Button(content, "", "secondary", function(button)
        owner:showMenu(button)
    end)
    self.showButton:SetWidth(GuildLogPage.SHOW_WIDTH)
    self.showButton:SetPoint("LEFT", self.rangeButton, "RIGHT", gap, 0)
    self.menu = ui:ContextMenu(content)

    self.footer = ui:Text(content, GuildLogPage.FOOTER, "regular", "small", "label")
    self.footer:SetPoint("BOTTOMLEFT", content, "BOTTOMLEFT", 0, 0)
    local panel = ui:Panel(content)
    panel:SetPoint("TOPLEFT", self.search, "BOTTOMLEFT", 0, -Theme.SPACING.m)
    panel:SetPoint("RIGHT", content, "RIGHT", 0, 0)
    panel:SetPoint("BOTTOM", self.footer, "TOP", 0, Theme.SPACING.s)
    self.panel = panel
    self.list = ui:PooledList(panel, {
        height = function(row)
            return row.kind == "day" and GuildLogPage.DAY_HEIGHT or GuildLogPage.ROW_HEIGHT
        end,
        step = GuildLogPage.SCROLL_STEP,
        viewport = GuildLogPage.VIEWPORT,
        build = function(kind, parent)
            if kind == "day" then
                return owner:buildDay(parent)
            end
            return owner:buildEntry(parent)
        end,
        fill = function(frame, row)
            if row.kind == "day" then
                owner:fillDay(frame, row)
            else
                owner:fillEntry(frame, row)
            end
        end,
    })
    self.list:SetPoint("TOPLEFT", panel, "TOPLEFT", Theme.SPACING.l, -Theme.SPACING.s)
    self.list:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -Theme.SPACING.l, Theme.SPACING.s)
    self.empty = ui:Text(panel, GuildLogPage.EMPTY, "regular", "body", "muted")
    self.empty:SetPoint("TOPLEFT", panel, "TOPLEFT", Theme.SPACING.l, -Theme.SPACING.l)
    self.empty:Hide()
end

-- A day heading: its label, a line, and its count.
function Page:buildDay(parent)
    local ui, Theme = self.ui, addon.Theme
    local frame = ui:frame("Frame", parent)
    frame.label = ui:Text(frame, "", "semibold", "small", "label")
    frame.label:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 6)
    frame.count = ui:Text(frame, "", "regular", "small", "label")
    frame.count:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 6)
    frame.line = frame:CreateTexture(nil, "ARTWORK")
    frame.line:SetTexture(Theme.TEXTURES.white)
    frame.line:SetVertexColor(Theme.Color("border"))
    frame.line:SetHeight(1)
    frame.line:SetPoint("LEFT", frame.label, "RIGHT", Theme.SPACING.m, 0)
    frame.line:SetPoint("RIGHT", frame.count, "LEFT", -Theme.SPACING.m, 0)
    return frame
end

function Page:fillDay(frame, row)
    frame.label:SetText(addon.Theme.Label(row.label))
    frame.count:SetText(row.count or "")
end

-- An entry: its time, its type's dot, the sentence (names as Buttons) and,
-- for one from the game's log, the tag.
function Page:buildEntry(parent)
    local owner = self
    return GuildLogPage.Entry(self.ui, parent, function(playerId)
        owner:call("onOpenPlayer", playerId)
    end)
end

function Page:fillEntry(frame, row)
    GuildLogPage.FillEntry(frame, row)
end

-- A Guild Log entry row, on the page or the player panel's Log tab, to
-- fill with FillEntry: the time `timeWidth` wide (TIME_WIDTH by default),
-- its type's dot, the sentence, and the "from the game's log" tag. A
-- known name is a Button calling `onOpenPlayer(playerId)`.
function GuildLogPage.Entry(ui, parent, onOpenPlayer, timeWidth)
    local Theme = addon.Theme
    local frame = ui:frame("Frame", parent)
    frame.ui, frame.onOpenPlayer = ui, onOpenPlayer
    frame.timeWidth = timeWidth or GuildLogPage.TIME_WIDTH
    frame.time = ui:Text(frame, "", "regular", "small", "label")
    frame.time:SetPoint("LEFT", frame, "LEFT", 0, 0)
    frame.dot = frame:CreateTexture(nil, "ARTWORK")
    frame.dot:SetTexture(Theme.TEXTURES.rounded)
    frame.dot:SetSize(GuildLogPage.DOT_SIZE, GuildLogPage.DOT_SIZE)
    frame.dot:SetPoint("LEFT", frame, "LEFT", frame.timeWidth, 0)
    frame.tag = ui:frame("Frame", frame)
    ui:Round(frame.tag, Theme.RADIUS.small, "surface", "border")
    frame.tag.label = ui:Text(frame.tag, addon.GuildLogView.FROM_LOG, "regular", "small", "label")
    frame.tag.label:SetPoint("CENTER", frame.tag, "CENTER", 0, 0)
    frame.tag:SetHeight(16)
    frame.tag:SetPoint("RIGHT", frame, "RIGHT", 0, 0)
    frame.names, frame.words = {}, {}
    return frame
end

-- The `index`th name Button on entry `frame`, made on first use.
local function nameButton(frame, index)
    local button = frame.names[index]
    if button ~= nil then
        return button
    end
    button = frame.ui:frame("Button", frame)
    button:SetHeight(GuildLogPage.ROW_HEIGHT - 8)
    button.label = frame.ui:Text(button, "", "semibold", "body", "text")
    button.label:SetPoint("LEFT", button, "LEFT", 0, 0)
    button:SetScript("OnClick", function(self)
        if self.playerId ~= nil and frame.onOpenPlayer ~= nil then
            frame.onOpenPlayer(self.playerId)
        end
    end)
    frame.names[index] = button
    return button
end

-- The `index`th plain text on entry `frame`, made on first use.
local function wordText(frame, index)
    local text = frame.words[index]
    if text == nil then
        text = frame.ui:Text(frame, "", "regular", "body", "text")
        frame.words[index] = text
    end
    return text
end

local function widthOf(text)
    local ok, width = pcall(text.GetStringWidth, text)
    return ok and type(width) == "number" and width or 0
end

-- Fills entry `frame` (see Entry) with GuildLogView entry `row`. `compact`
-- shows the row's `date` (its day as well as its time) and no tag, for a
-- list without day headings.
function GuildLogPage.FillEntry(frame, row, compact)
    local Theme = addon.Theme
    frame.time:SetText((compact and row.date or row.time) or "")
    frame.dot:SetVertexColor(Theme.Hex(GuildLogPage.TYPE_COLORS[row.eventType]))
    -- With the tag, the sentence ends where the tag starts.
    local limit
    if row.fromLog and not compact then
        local tagWidth = widthOf(frame.tag.label) + 2 * Theme.SPACING.s
        frame.tag:SetWidth(tagWidth)
        frame.tag:Show()
        local ok, rowWidth = pcall(frame.GetWidth, frame)
        if ok and type(rowWidth) == "number" and rowWidth > 0 then
            limit = rowWidth - tagWidth - Theme.SPACING.s
        end
    else
        frame.tag:Hide()
    end
    local x = frame.timeWidth + GuildLogPage.DOT_SIZE + Theme.SPACING.m
    local names, words = 0, 0
    local clipped = false
    -- Places `piece` next, its `label` cut short with "..." where it would
    -- run under the tag; anything after that is hidden.
    local function place(piece, width, label)
        label = label or piece
        if clipped then
            piece:Hide()
            return
        end
        if limit ~= nil and x + width > limit then
            width = math.max(limit - x, 1)
            label:SetWordWrap(false)
            label:SetWidth(width)
            clipped = true
        end
        if label ~= piece then
            piece:SetWidth(math.max(width, 1))
        end
        piece:ClearAllPoints()
        piece:SetPoint("LEFT", frame, "LEFT", x, 0)
        piece:Show()
        x = x + width
    end
    -- `label`'s width with `text`, not cut short by an earlier fill.
    local function measure(label, text)
        label:SetWidth(0)
        label:SetText(text)
        return widthOf(label)
    end
    local function word(text)
        words = words + 1
        local label = wordText(frame, words)
        place(label, measure(label, text))
        return label
    end
    local _, segment
    for _, segment in ipairs(row.segments or {}) do
        if segment.kind == "name" then
            names = names + 1
            local button = nameButton(frame, names)
            button.playerId = segment.playerId
            button.key = segment.key
            local text = segment.color and ("|c" .. segment.color .. segment.text .. "|r") or segment.text
            place(button, measure(button.label, text), button.label)
            if segment.alias ~= nil then
                word(colored(" (" .. segment.alias .. ")", GuildLogPage.QUIET))
            end
        elseif segment.kind == "unknown" then
            word(colored(segment.text, GuildLogPage.QUIET))
        elseif segment.kind == "verb" then
            word(colored(segment.text, GuildLogPage.TYPE_COLORS[segment.eventType] or GuildLogPage.WORDS))
        else
            word(colored(segment.text, GuildLogPage.WORDS))
        end
    end
    frame.shownNames, frame.shownWords = names, words
    local index
    for index = names + 1, #frame.names do
        frame.names[index]:Hide()
    end
    for index = words + 1, #frame.words do
        frame.words[index]:Hide()
    end
end

-- The Range button's menu: each range, picking one filters the feed.
function Page:rangeMenu(anchor)
    local owner, items = self, {}
    local _, range
    for _, range in ipairs(GuildLogPage.RANGES) do
        local days = range.days
        table.insert(items, { label = range.label, onClick = function()
            owner:call("onRange", days)
        end })
    end
    self.menu:Open(anchor, items)
end

-- The Show button's menu: All events, then each event type with its color
-- dot.
function Page:showMenu(anchor)
    local owner = self
    local items = { { label = addon.GuildLogView.ALL_EVENTS, onClick = function()
        owner:call("onShow", nil)
    end } }
    local _, eventType
    for _, eventType in ipairs(addon.GuildLog.TYPES) do
        local chosen = eventType
        table.insert(items, {
            label = GuildLogPage.DotText(GuildLogPage.TYPE_COLORS[eventType]) .. " "
                .. addon.GuildLogView.LABELS[eventType],
            onClick = function()
                owner:call("onShow", chosen)
            end,
        })
    end
    self.menu:Open(anchor, items)
end

local function rangeLabel(days)
    local _, range
    for _, range in ipairs(GuildLogPage.RANGES) do
        if range.days == days then
            return range.label
        end
    end
    return GuildLogPage.RANGES[1].label
end

-- Draws the page again from the feed: the count, the controls, the rows.
function Page:Refresh()
    local feed = self:call("feed")
    if feed == nil then
        self.counts:SetText("")
        self.list:SetRows({})
        self.empty:Hide()
        return
    end
    local filters = feed.filters or {}
    self.counts:SetText("Showing " .. withCommas(feed.shown) .. " of " .. withCommas(feed.total) .. " entries")
    self.rangeButton:SetLabel(colored("Range ", GuildLogPage.QUIET) .. rangeLabel(filters.range))
    local show = filters.show and addon.GuildLogView.LABELS[filters.show] or addon.GuildLogView.ALL_EVENTS
    self.showButton:SetLabel(colored("Show ", GuildLogPage.QUIET) .. show)
    if (self.search:GetValue() or "") ~= (filters.search or "") then
        self.search:SetValue(filters.search or "")
    end
    self.list:SetRows(feed.rows or {})
    -- New filters start at the top; new entries under the same ones keep
    -- the place.
    local filterKey = table.concat({ filters.search or "", tostring(filters.range), tostring(filters.show) }, "\n")
    if filterKey ~= self.filterKey then
        self.filterKey = filterKey
        self.list:ScrollTo(0)
    end
    if feed.shown == 0 then
        self.empty:Show()
    else
        self.empty:Hide()
    end
end
