local _, addon = ...

-- The Greater Fellowship page (boards P4, P5): the partner guilds our
-- Fellowship shares the LFG Board with. Officers get the Join switch,
-- every partner we list with its status, a box to add one by its exact
-- name, and Remove; members see the connected partners read-only.
--
-- options:
--   view()          -> GreaterFellowshipViewModel.Build's view, or nil
--                      outside a guild
--   onSwitch(on)    turns the Join switch on or off
--   onAdd(name)     -> true, or false (it says why)
--   onRemove(name)  stops listing `name` as a partner
local Theme = addon.Theme

local GreaterFellowshipPage = {
    WIDTH = 700,
    SWITCH_HEIGHT = 58,
    ROW_HEIGHT = 46,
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
    local column = ui:frame("Frame", content)
    column:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
    column:SetPoint("BOTTOM", content, "BOTTOM", 0, 0)
    column:SetWidth(GreaterFellowshipPage.WIDTH)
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
        self.shownRows = 0
        return
    end
    local canEdit = view.canEdit == true
    setShown(self.switch, canEdit)
    self.toggle:SetOn(view.on == true)
    setShown(self.intro, view.intro ~= nil)
    self.intro:SetText(view.intro or "")
    -- The heading sits under the switch (officers) or the intro (members).
    local above = canEdit and self.switch or self.intro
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

-- The rows on show, for tests.
function Page:Rows()
    local shown = {}
    local index
    for index = 1, self.shownRows or 0 do
        shown[index] = self.rows[index]
    end
    return shown
end
