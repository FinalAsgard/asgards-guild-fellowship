local _, addon = ...

-- The Greater Fellowship page (boards P4, P5): the partner guilds our
-- Fellowship shares the LFG Board with. Officers get the Join switch,
-- requests from Fellowships that added us (Ignore, Accept), every partner
-- we list with its status, a box to add one by its exact name, Remove, and
-- a collapsed Ignored requests list, each with Accept; members see the
-- connected partners read-only. Everyone sees the partner guilds they hid
-- on their own account, each with Show again.
--
-- options:
--   view()          -> GreaterFellowshipViewModel.Build's view, or nil
--                      outside a guild
--   onSwitch(on)    turns the Join switch on or off
--   onAdd(name)     -> true, or false (it says why)
--   onRemove(name)  stops listing `name` as a partner
--   onAccept(name)  lists `name` (a request, or an ignored one) as a partner
--   onIgnore(name)  ignores `name`'s request
--   onShowGuild(name) shows a hidden guild's groups again
local Theme = addon.Theme

local GreaterFellowshipPage = {
    WIDTH = 700,
    SWITCH_HEIGHT = 58,
    ROW_HEIGHT = 46,
    REQUEST_HEIGHT = 50,
    REQUEST_GAP = 6,
    INPUT_ROW_HEIGHT = 50,
    STATUS_WIDTH = 220,
    ACTION_WIDTH = 32,
    PLACEHOLDER = "Guild name, exactly as in game",
    ADD = "Add partner",
    NOT_IN_GUILD = "Not in a guild.",
}
addon.GreaterFellowshipPage = GreaterFellowshipPage

local Page = {}
Page.__index = Page

function GreaterFellowshipPage.Create(content, ui, options)
    local page = setmetatable({ content = content, ui = ui, options = options or {}, rows = {} }, Page)
    page:build()
    page:Refresh()
    return page
end

function Page:call(name, ...)
    local callback = self.options[name]
    if callback == nil then
        return nil
    end
    return callback(...)
end

local function setShown(frame, shown)
    if shown then
        frame:Show()
    else
        frame:Hide()
    end
end

function Page:build()
    local ui, content, owner = self.ui, self.content, self
    -- Everything scrolls with the mouse wheel once it's taller than the
    -- page (many partners, requests or hidden guilds).
    local area, column = ui:ScrollList(content, 48, GreaterFellowshipPage.WIDTH)
    area:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
    area:SetPoint("BOTTOM", content, "BOTTOM", 0, 0)
    area:SetWidth(GreaterFellowshipPage.WIDTH)
    self.area = area
    self.column = column

    -- Officers: the Join switch.
    local switch = ui:Panel(column, { radius = Theme.RADIUS.button, fill = "surface" })
    switch:SetHeight(GreaterFellowshipPage.SWITCH_HEIGHT)
    switch:SetPoint("TOPLEFT", column, "TOPLEFT", 0, 0)
    switch:SetPoint("RIGHT", column, "RIGHT", 0, 0)
    switch.label = ui:Text(switch, addon.GreaterFellowshipViewModel.SWITCH_LABEL, "semibold", "body", "text")
    switch.label:SetPoint("TOPLEFT", switch, "TOPLEFT", Theme.SPACING.m, -Theme.SPACING.m)
    switch.info = ui:Text(switch, addon.GreaterFellowshipViewModel.SWITCH_INFO, "regular", "body", "muted")
    switch.info:SetPoint("TOPLEFT", switch.label, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    self.toggle = ui:Toggle(switch, function(wanted)
        owner:call("onSwitch", wanted)
        owner:Refresh()
    end)
    self.toggle:SetPoint("RIGHT", switch, "RIGHT", -Theme.SPACING.m, 0)
    self.switch = switch

    -- Members: a line on what the page is.
    self.intro = ui:Text(column, "", "regular", "body", "muted")
    self.intro:SetPoint("TOPLEFT", column, "TOPLEFT", 0, 0)
    self.intro:SetPoint("RIGHT", column, "RIGHT", 0, 0)
    self.intro:SetJustifyH("LEFT")

    -- Officers: requests from Fellowships that added us.
    self.requestsHeading = ui:SectionLabel(column, addon.GreaterFellowshipViewModel.REQUESTS_HEADING)
    self.requestRows = {}

    self.heading = ui:SectionLabel(column, addon.GreaterFellowshipViewModel.HEADING)
    self.legend = ui:Text(column, "", "regular", "small", "label")

    local table_ = ui:Panel(column, { radius = Theme.RADIUS.button, fill = "surface" })
    table_:SetPoint("TOPLEFT", self.heading, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    table_:SetPoint("RIGHT", column, "RIGHT", 0, 0)
    self.table = table_
    self.emptyText = ui:Text(table_, "", "regular", "body", "muted")
    self.emptyText:SetPoint("LEFT", table_, "TOPLEFT", Theme.SPACING.m, -GreaterFellowshipPage.ROW_HEIGHT / 2)

    -- The box to add a partner, and Add partner.
    local input = ui:frame("Frame", table_)
    input:SetHeight(GreaterFellowshipPage.INPUT_ROW_HEIGHT)
    input:SetPoint("LEFT", table_, "LEFT", 0, 0)
    input:SetPoint("RIGHT", table_, "RIGHT", 0, 0)
    self.inputRow = input
    self.add = ui:Button(input, GreaterFellowshipPage.ADD, "secondary", function()
        owner:Add()
    end)
    self.add:SetWidth(110)
    self.add:SetPoint("RIGHT", input, "RIGHT", -Theme.SPACING.m, 0)
    self.nameBox = ui:SearchBox(input, 300, GreaterFellowshipPage.PLACEHOLDER)
    self.nameBox:SetPoint("LEFT", input, "LEFT", Theme.SPACING.m, 0)
    self.nameBox:SetPoint("RIGHT", self.add, "LEFT", -Theme.SPACING.s, 0)
    self.nameBox.box:SetScript("OnEnterPressed", function()
        owner:Add()
    end)

    -- Officers: Ignored requests (n), collapsed until clicked.
    self.ignoredToggle = ui:TextButton(column, "", 160, function()
        owner.ignoredOpen = not owner.ignoredOpen
        owner:Refresh()
    end)
    self.ignoredTable = ui:Panel(column, { radius = Theme.RADIUS.button, fill = "surface" })
    self.ignoredTable:SetPoint("TOPLEFT", self.ignoredToggle, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    self.ignoredTable:SetPoint("RIGHT", column, "RIGHT", 0, 0)
    self.ignoredRows = {}

    -- Everyone: the partner guilds hidden on this account.
    self.hiddenHeading = ui:SectionLabel(column, addon.GreaterFellowshipViewModel.HIDDEN_HEADING)
    self.hiddenLegend = ui:Text(column, addon.GreaterFellowshipViewModel.HIDDEN_LEGEND, "regular", "small", "label")
    self.hiddenLegend:SetPoint("RIGHT", column, "RIGHT", 0, 0)
    self.hiddenLegend:SetPoint("BOTTOM", self.hiddenHeading, "BOTTOM", 0, 0)
    self.hiddenTable = ui:Panel(column, { radius = Theme.RADIUS.button, fill = "surface" })
    self.hiddenTable:SetPoint("TOPLEFT", self.hiddenHeading, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    self.hiddenTable:SetPoint("RIGHT", column, "RIGHT", 0, 0)
    self.hiddenRows = {}

    self.empty = ui:Text(column, GreaterFellowshipPage.NOT_IN_GUILD, "regular", "body", "muted")
    self.empty:SetPoint("TOPLEFT", column, "TOPLEFT", 0, 0)
    self.empty:Hide()

    self.confirm = ui:ConfirmPrompt(content)
end

-- Row `index`'s frames, made on first use.
function Page:row(index)
    local row = self.rows[index]
    if row ~= nil then
        return row
    end
    local ui, owner = self.ui, self
    row = ui:frame("Frame", self.table)
    row:SetHeight(GreaterFellowshipPage.ROW_HEIGHT)
    row:SetPoint("TOPLEFT", self.table, "TOPLEFT", 0, -(index - 1) * GreaterFellowshipPage.ROW_HEIGHT)
    row:SetPoint("RIGHT", self.table, "RIGHT", 0, 0)
    if index > 1 then
        row.line = row:CreateTexture(nil, "BORDER")
        row.line:SetTexture(Theme.TEXTURES.white)
        row.line:SetVertexColor(Theme.Color("border"))
        row.line:SetHeight(1)
        row.line:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
        row.line:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
    end
    local action = ui:frame("Frame", row)
    action:SetSize(GreaterFellowshipPage.ACTION_WIDTH, GreaterFellowshipPage.ROW_HEIGHT)
    action:SetPoint("RIGHT", row, "RIGHT", -Theme.SPACING.m, 0)
    local status = ui:frame("Frame", row)
    status:SetSize(GreaterFellowshipPage.STATUS_WIDTH, GreaterFellowshipPage.ROW_HEIGHT)
    status:SetPoint("RIGHT", action, "LEFT", -Theme.SPACING.m, 0)

    row.name = ui:Text(row, "", "semibold", "body", "text")
    row.name:SetPoint("TOPLEFT", row, "TOPLEFT", Theme.SPACING.m, -9)
    row.name:SetPoint("RIGHT", status, "LEFT", -Theme.SPACING.m, 0)
    row.name:SetJustifyH("LEFT")
    row.sub = ui:Text(row, "", "regular", "small", "label")
    row.sub:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -3)
    row.sub:SetPoint("RIGHT", status, "LEFT", -Theme.SPACING.m, 0)
    row.sub:SetJustifyH("LEFT")

    row.dot = row:CreateTexture(nil, "ARTWORK")
    row.dot:SetTexture(Theme.TEXTURES.rounded)
    row.dot:SetSize(7, 7)
    row.dot:SetPoint("LEFT", status, "LEFT", 0, 0)
    row.status = ui:Text(row, "", "regular", "body", "text")
    row.status:SetPoint("LEFT", row.dot, "RIGHT", Theme.SPACING.s, 0)

    row.remove = ui:IconButton(row, Theme.TEXTURES.trash, 26, function(self)
        owner:ConfirmRemove(self.guild)
    end)
    row.remove:SetPoint("CENTER", action, "CENTER", 0, 0)
    ui:Hint(row.remove, "Remove partner")
    self.rows[index] = row
    return row
end

-- Request `index`'s card, made on first use: a gold dot, "<Guild> added
-- you as a partner", the line under it, Ignore and Accept.
function Page:requestRow(index)
    local row = self.requestRows[index]
    if row ~= nil then
        return row
    end
    local ui, owner = self.ui, self
    row = ui:Panel(self.column, { radius = Theme.RADIUS.button, fill = "surface", border = "gold" })
    row:SetHeight(GreaterFellowshipPage.REQUEST_HEIGHT)
    row.dot = row:CreateTexture(nil, "ARTWORK")
    row.dot:SetTexture(Theme.TEXTURES.rounded)
    row.dot:SetSize(7, 7)
    row.dot:SetPoint("LEFT", row, "LEFT", Theme.SPACING.m, 0)
    row.dot:SetVertexColor(Theme.Color("gold"))
    row.accept = ui:Button(row, "Accept", "primary", function(self)
        owner:call("onAccept", self.guild)
        owner:Refresh()
    end)
    row.accept:SetWidth(80)
    row.accept:SetPoint("RIGHT", row, "RIGHT", -Theme.SPACING.m, 0)
    row.ignore = ui:Button(row, "Ignore", "secondary", function(self)
        owner:call("onIgnore", self.guild)
        owner:Refresh()
    end)
    row.ignore:SetWidth(80)
    row.ignore:SetPoint("RIGHT", row.accept, "LEFT", -Theme.SPACING.s, 0)
    row.title = ui:Text(row, "", "semibold", "body", "text")
    row.title:SetPoint("TOPLEFT", row, "TOPLEFT", Theme.SPACING.m + 7 + Theme.SPACING.s, -10)
    row.title:SetPoint("RIGHT", row.ignore, "LEFT", -Theme.SPACING.m, 0)
    row.title:SetJustifyH("LEFT")
    row.sub = ui:Text(row, "", "regular", "small", "label")
    row.sub:SetPoint("TOPLEFT", row.title, "BOTTOMLEFT", 0, -3)
    row.sub:SetPoint("RIGHT", row.ignore, "LEFT", -Theme.SPACING.m, 0)
    row.sub:SetJustifyH("LEFT")
    self.requestRows[index] = row
    return row
end

-- Ignored request `index`'s row, made on first use: the guild, the line
-- under it, and Accept.
function Page:ignoredRow(index)
    local row = self.ignoredRows[index]
    if row ~= nil then
        return row
    end
    local ui, owner = self.ui, self
    row = ui:frame("Frame", self.ignoredTable)
    row:SetHeight(GreaterFellowshipPage.ROW_HEIGHT)
    row:SetPoint("TOPLEFT", self.ignoredTable, "TOPLEFT", 0, -(index - 1) * GreaterFellowshipPage.ROW_HEIGHT)
    row:SetPoint("RIGHT", self.ignoredTable, "RIGHT", 0, 0)
    row.accept = ui:Button(row, "Accept", "secondary", function(self)
        owner:call("onAccept", self.guild)
        owner:Refresh()
    end)
    row.accept:SetWidth(80)
    row.accept:SetPoint("RIGHT", row, "RIGHT", -Theme.SPACING.m, 0)
    row.name = ui:Text(row, "", "semibold", "body", "muted")
    row.name:SetPoint("TOPLEFT", row, "TOPLEFT", Theme.SPACING.m, -9)
    row.name:SetPoint("RIGHT", row.accept, "LEFT", -Theme.SPACING.m, 0)
    row.name:SetJustifyH("LEFT")
    row.sub = ui:Text(row, "", "regular", "small", "label")
    row.sub:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -3)
    row.sub:SetPoint("RIGHT", row.accept, "LEFT", -Theme.SPACING.m, 0)
    row.sub:SetJustifyH("LEFT")
    self.ignoredRows[index] = row
    return row
end

-- Hidden row `index`'s frames, made on first use: the guild and Show again.
function Page:hiddenRow(index)
    local row = self.hiddenRows[index]
    if row ~= nil then
        return row
    end
    local ui, owner = self.ui, self
    row = ui:frame("Frame", self.hiddenTable)
    row:SetHeight(GreaterFellowshipPage.ROW_HEIGHT)
    row:SetPoint("TOPLEFT", self.hiddenTable, "TOPLEFT", 0, -(index - 1) * GreaterFellowshipPage.ROW_HEIGHT)
    row:SetPoint("RIGHT", self.hiddenTable, "RIGHT", 0, 0)
    row.show = ui:Button(row, "Show again", "secondary", function(self)
        owner:call("onShowGuild", self.guild)
        owner:Refresh()
    end)
    row.show:SetWidth(100)
    row.show:SetPoint("RIGHT", row, "RIGHT", -Theme.SPACING.m, 0)
    row.name = ui:Text(row, "", "semibold", "body", "muted")
    row.name:SetPoint("TOPLEFT", row, "TOPLEFT", Theme.SPACING.m, -9)
    row.name:SetPoint("RIGHT", row.show, "LEFT", -Theme.SPACING.m, 0)
    row.name:SetJustifyH("LEFT")
    row.sub = ui:Text(row, "", "regular", "small", "label")
    row.sub:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -3)
    row.sub:SetPoint("RIGHT", row.show, "LEFT", -Theme.SPACING.m, 0)
    row.sub:SetJustifyH("LEFT")
    self.hiddenRows[index] = row
    return row
end

function Page:fill(row, partner)
    row.name:SetText(partner.name)
    row.sub:SetText(partner.sub or "")
    row.status:SetText(partner.statusText or "")
    local connected = partner.status == addon.PartnerLinks.STATUS_CONNECTED
    row.status:SetTextColor(Theme.Color(connected and "text" or "muted"))
    row.dot:SetVertexColor(Theme.Color(partner.dot or "disabled"))
    row.remove.guild = partner.name
    setShown(row.remove, partner.canRemove == true)
end

-- Shows the Greater Fellowship as it is now.
function Page:Refresh()
    local ok, view = pcall(self.options.view or function() end)
    view = ok and view or nil
    self.view = view
    setShown(self.empty, view == nil)
    local shown = view ~= nil
    setShown(self.heading, shown)
    setShown(self.legend, shown)
    setShown(self.table, shown)
    if view == nil then
        self.switch:Hide()
        self.intro:Hide()
        self.requestsHeading:Hide()
        self.ignoredToggle:Hide()
        self.ignoredTable:Hide()
        self:showHidden({})
        self.shownRows = 0
        self:showRequests({})
        return
    end
    local canEdit = view.canEdit == true
    setShown(self.switch, canEdit)
    self.toggle:SetOn(view.on == true)
    setShown(self.intro, view.intro ~= nil)
    self.intro:SetText(view.intro or "")
    -- The heading sits under the requests, else the switch (officers) or
    -- the intro (members).
    local above = self:showRequests(view.requests or {}) or (canEdit and self.switch or self.intro)
    self.heading:SetText(Theme.Label(view.heading or addon.GreaterFellowshipViewModel.HEADING))
    self.heading:ClearAllPoints()
    self.heading:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -Theme.SPACING.l)
    self.legend:ClearAllPoints()
    self.legend:SetPoint("RIGHT", self.column, "RIGHT", 0, 0)
    self.legend:SetPoint("BOTTOM", self.heading, "BOTTOM", 0, 0)
    self.legend:SetText(view.legend or "")
    local partners = view.partners or {}
    local index
    for index = 1, #partners do
        local row = self:row(index)
        self:fill(row, partners[index])
        row:Show()
    end
    self.shownRows = #partners
    for index = #partners + 1, #self.rows do
        self.rows[index]:Hide()
    end
    local lines = #partners
    setShown(self.emptyText, view.empty ~= nil)
    self.emptyText:SetText(view.empty or "")
    if view.empty ~= nil then
        lines = 1
    end
    setShown(self.inputRow, canEdit)
    self.inputRow:ClearAllPoints()
    self.inputRow:SetPoint("TOPLEFT", self.table, "TOPLEFT", 0, -lines * GreaterFellowshipPage.ROW_HEIGHT)
    self.inputRow:SetPoint("RIGHT", self.table, "RIGHT", 0, 0)
    self.table:SetHeight(lines * GreaterFellowshipPage.ROW_HEIGHT
        + (canEdit and GreaterFellowshipPage.INPUT_ROW_HEIGHT or 0))
    self.hiddenHeading:SetText(Theme.Label(view.hiddenHeading or addon.GreaterFellowshipViewModel.HIDDEN_HEADING))
    self.hiddenLegend:SetText(view.hiddenLegend or "")
    self:showHidden(view.hidden or {}, self:showIgnored(view))
    self.column:SetHeight(self:height(view, lines))
end

-- How tall the page's content is, for its scrolling: a little over, never
-- under.
function Page:height(view, lines)
    local row, heading, gap = GreaterFellowshipPage.ROW_HEIGHT, 24, Theme.SPACING.l
    local total = (view.canEdit == true and GreaterFellowshipPage.SWITCH_HEIGHT or 40) + gap
    local requests = #(view.requests or {})
    if requests > 0 then
        total = total + heading + requests * (GreaterFellowshipPage.REQUEST_HEIGHT + GreaterFellowshipPage.REQUEST_GAP)
            + gap
    end
    total = total + heading + lines * row + (view.canEdit == true and GreaterFellowshipPage.INPUT_ROW_HEIGHT or 0)
    if view.ignoredLabel ~= nil then
        total = total + heading
        if self.ignoredOpen then
            total = total + math.max(#(view.ignored or {}), 1) * row
        end
    end
    local hidden = #(view.hidden or {})
    if hidden > 0 then
        total = total + gap + heading * 2 + hidden * row
    end
    return total + gap
end

-- The guilds hidden on this account, under `above` (the partners, or the
-- Ignored requests), with their heading; nothing with none.
function Page:showHidden(hidden, above)
    local shown = hidden[1] ~= nil
    setShown(self.hiddenHeading, shown)
    setShown(self.hiddenLegend, shown)
    setShown(self.hiddenTable, shown)
    self.hiddenHeading:ClearAllPoints()
    self.hiddenHeading:SetPoint("TOPLEFT", above or self.table, "BOTTOMLEFT", 0, -Theme.SPACING.l)
    local index
    for index = 1, #hidden do
        local row = self:hiddenRow(index)
        row.name:SetText(hidden[index].name)
        row.sub:SetText(hidden[index].sub or "")
        row.show.guild = hidden[index].name
        row:Show()
    end
    self.shownHidden = #hidden
    for index = #hidden + 1, #self.hiddenRows do
        self.hiddenRows[index]:Hide()
    end
    self.hiddenTable:SetHeight(math.max(#hidden, 1) * GreaterFellowshipPage.ROW_HEIGHT)
end

-- Lays out `requests` under the switch, with their heading. Returns the
-- last card, or nil with none.
function Page:showRequests(requests)
    setShown(self.requestsHeading, requests[1] ~= nil)
    self.requestsHeading:ClearAllPoints()
    self.requestsHeading:SetPoint("TOPLEFT", self.switch, "BOTTOMLEFT", 0, -Theme.SPACING.l)
    local above = self.requestsHeading
    local index
    for index = 1, #requests do
        local row = self:requestRow(index)
        row.dot:SetVertexColor(Theme.Color(requests[index].dot or "gold"))
        row.title:SetText(requests[index].title)
        row.sub:SetText(requests[index].sub or "")
        row.accept.guild = requests[index].name
        row.ignore.guild = requests[index].name
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, index == 1 and -Theme.SPACING.s
            or -GreaterFellowshipPage.REQUEST_GAP)
        row:SetPoint("RIGHT", self.column, "RIGHT", 0, 0)
        row:Show()
        above = row
    end
    self.shownRequests = #requests
    for index = #requests + 1, #self.requestRows do
        self.requestRows[index]:Hide()
    end
    return requests[1] ~= nil and above or nil
end

-- The Ignored requests line under the partners, and its list while open.
-- Returns the lowest of them on show, or nil with none.
function Page:showIgnored(view)
    local ignored = view.ignored or {}
    local shown = view.ignoredLabel ~= nil
    setShown(self.ignoredToggle, shown)
    self.ignoredToggle:ClearAllPoints()
    self.ignoredToggle:SetPoint("TOPLEFT", self.table, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    self.ignoredToggle.label:SetText(((self.ignoredOpen and shown) and "- " or "+ ") .. (view.ignoredLabel or ""))
    local open = shown and self.ignoredOpen == true
    setShown(self.ignoredTable, open)
    local index
    for index = 1, #ignored do
        local row = self:ignoredRow(index)
        row.name:SetText(ignored[index].name)
        row.sub:SetText(ignored[index].sub or "")
        row.accept.guild = ignored[index].name
        setShown(row, open)
    end
    self.shownIgnored = open and #ignored or 0
    for index = #ignored + 1, #self.ignoredRows do
        self.ignoredRows[index]:Hide()
    end
    self.ignoredTable:SetHeight(math.max(#ignored, 1) * GreaterFellowshipPage.ROW_HEIGHT)
    return open and self.ignoredTable or shown and self.ignoredToggle or nil
end

-- Adds the guild typed in the box as a partner.
function Page:Add()
    local name = self.nameBox:GetValue()
    local added = self:call("onAdd", name)
    if added then
        self.nameBox:SetValue("")
        self.nameBox.box:ClearFocus()
    end
    self:Refresh()
    return added
end

-- Asks before no longer listing `guild` as a partner.
function Page:ConfirmRemove(guild)
    local owner = self
    self.confirm:Open({
        title = "Remove " .. tostring(guild) .. "?",
        text = "Your Fellowship and theirs stop sharing groups, for everyone in both. Add them again to"
            .. " reconnect once they still list you.",
        action = "Remove",
        onConfirm = function()
            owner:call("onRemove", guild)
            owner:Refresh()
        end,
    })
end

-- The request cards and ignored rows on show, for tests.
function Page:Requests()
    local shown = {}
    local index
    for index = 1, self.shownRequests or 0 do
        shown[index] = self.requestRows[index]
    end
    return shown
end

function Page:IgnoredRows()
    local shown = {}
    local index
    for index = 1, self.shownIgnored or 0 do
        shown[index] = self.ignoredRows[index]
    end
    return shown
end

function Page:HiddenRows()
    local shown = {}
    local index
    for index = 1, self.shownHidden or 0 do
        shown[index] = self.hiddenRows[index]
    end
    return shown
end

-- The rows on show, for tests.
function Page:Rows()
    local shown = {}
    local index
    for index = 1, self.shownRows or 0 do
        shown[index] = self.rows[index]
    end
    return shown
end
