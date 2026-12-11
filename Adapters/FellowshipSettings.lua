local _, addon = ...

-- Settings › Fellowship (board G1): the guilds in the Fellowship, each with
-- its tag, status, a home radio and remove; a box to list another guild by
-- its exact name; and the "Main must be in the home guild" switch, which
-- needs a home guild. Officers edit; members see it read-only.
--
-- options:
--   view()            -> { guilds (FellowshipLinks.Resolve's), linkedCount,
--                        home, mainInHome, canEdit, players (ours, or nil) },
--                        or nil outside a guild
--   onAdd(name)       -> true, or false and why not
--   onRemove(name)    takes `name` off our list
--   onListBack(name)  lists back a guild that listed us
--   onHome(name)      makes `name` home, or none with nil
--   onTag(name, tag)  sets a guild's tag ("" for its initials)
--   onMainInHome(on)
--   formatDate(time)  -> "Dec 8"
--   nameOf(key)       -> a character's name to show
local Theme = addon.Theme

local FellowshipSettings = {
    WIDTH = 680,
    HEADER_HEIGHT = 30,
    ROW_HEIGHT = 46,
    INPUT_ROW_HEIGHT = 50,
    TAG_WIDTH = 70,
    STATUS_WIDTH = 170,
    HOME_WIDTH = 60,
    ACTION_WIDTH = 32,
    RADIO_SIZE = 14,
    HEADING = "Guilds in the Fellowship",
    LEGEND = "Two guilds link once each lists the other.",
    PLACEHOLDER = "Guild name, exactly as in game",
    ADD = "Add guild",
    HOME_HEADING = "Home guild",
    MAIN_IN_HOME = "Main must be in the home guild",
    MAIN_IN_HOME_INFO = "A player whose main is in another guild shows in Placement. Needs a home guild.",
    FOOTER = "Officers of any linked guild can change these. Members see this tab read-only.",
    STATUS = {
        linked = "Linked",
        waiting = "Waiting for them to list you",
        incoming = "They listed you",
    },
    ALONE = "Not linked yet",
    NOT_IN_GUILD = "Not in a guild.",
}
addon.FellowshipSettings = FellowshipSettings

local DOTS = { self = "green", linked = "green", waiting = "gold", incoming = "disabled" }

local Tab = {}
Tab.__index = Tab

function FellowshipSettings.Create(content, ui, options)
    local tab = setmetatable({ content = content, ui = ui, options = options or {}, rows = {} }, Tab)
    tab:build()
    tab:Refresh()
    return tab
end

function Tab:call(name, ...)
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

function Tab:build()
    local ui, content, owner = self.ui, self.content, self
    local column = ui:frame("Frame", content)
    column:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
    column:SetPoint("BOTTOM", content, "BOTTOM", 0, 0)
    column:SetWidth(FellowshipSettings.WIDTH)
    self.column = column

    self.heading = ui:SectionLabel(column, FellowshipSettings.HEADING)
    self.heading:SetPoint("TOPLEFT", column, "TOPLEFT", 0, -Theme.SPACING.xs)
    self.legend = ui:Text(column, FellowshipSettings.LEGEND, "regular", "small", "label")
    self.legend:SetPoint("TOPRIGHT", column, "TOPRIGHT", 0, -Theme.SPACING.xs)

    local table_ = ui:Panel(column, { radius = Theme.RADIUS.button, fill = "surface" })
    table_:SetPoint("TOPLEFT", column, "TOPLEFT", 0, -(Theme.SPACING.l + Theme.SPACING.s))
    table_:SetPoint("RIGHT", column, "RIGHT", 0, 0)
    self.table = table_
    local header = ui:frame("Frame", table_)
    header:SetHeight(FellowshipSettings.HEADER_HEIGHT)
    header:SetPoint("TOPLEFT", table_, "TOPLEFT", 0, 0)
    header:SetPoint("RIGHT", table_, "RIGHT", 0, 0)
    self:columns(header, function(cell, name)
        local label = ui:SectionLabel(header, name)
        label:SetPoint("LEFT", cell, "LEFT", 0, 0)
    end, { "Guild", "Tag", "Status", "Home" })
    self.header = header

    -- The box to list another guild, and Add guild.
    local input = ui:frame("Frame", table_)
    input:SetHeight(FellowshipSettings.INPUT_ROW_HEIGHT)
    input:SetPoint("LEFT", table_, "LEFT", 0, 0)
    input:SetPoint("RIGHT", table_, "RIGHT", 0, 0)
    self.inputRow = input
    self.add = ui:Button(input, FellowshipSettings.ADD, "primary", function()
        owner:Add()
    end)
    self.add:SetWidth(100)
    self.add:SetPoint("RIGHT", input, "RIGHT", -Theme.SPACING.m, 0)
    self.nameBox = ui:SearchBox(input, 300, FellowshipSettings.PLACEHOLDER)
    self.nameBox:SetPoint("LEFT", input, "LEFT", Theme.SPACING.m, 0)
    self.nameBox:SetPoint("RIGHT", self.add, "LEFT", -Theme.SPACING.s, 0)
    self.nameBox.box:SetScript("OnEnterPressed", function()
        owner:Add()
    end)

    self.homeHeading = ui:SectionLabel(column, FellowshipSettings.HOME_HEADING)
    self.homeHeading:SetPoint("TOPLEFT", table_, "BOTTOMLEFT", 0, -Theme.SPACING.l)
    local card = ui:Panel(column, { radius = Theme.RADIUS.button, fill = "surface" })
    card:SetHeight(58)
    card:SetPoint("TOPLEFT", self.homeHeading, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    card:SetPoint("RIGHT", column, "RIGHT", 0, 0)
    card.label = ui:Text(card, FellowshipSettings.MAIN_IN_HOME, "semibold", "body", "text")
    card.label:SetPoint("TOPLEFT", card, "TOPLEFT", Theme.SPACING.m, -Theme.SPACING.m)
    card.info = ui:Text(card, FellowshipSettings.MAIN_IN_HOME_INFO, "regular", "body", "muted")
    card.info:SetPoint("TOPLEFT", card.label, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    self.mainInHome = ui:Toggle(card, function(wanted)
        if owner.switchEnabled then
            owner:call("onMainInHome", wanted)
        end
        owner:Refresh()
    end)
    self.mainInHome:SetPoint("RIGHT", card, "RIGHT", -Theme.SPACING.m, 0)
    self.homeCard = card
    self.footer = ui:Text(column, FellowshipSettings.FOOTER, "regular", "small", "label")
    self.footer:SetPoint("TOPLEFT", card, "BOTTOMLEFT", 0, -Theme.SPACING.s)

    self.empty = ui:Text(column, FellowshipSettings.NOT_IN_GUILD, "regular", "body", "muted")
    self.empty:SetPoint("TOPLEFT", column, "TOPLEFT", 0, 0)
    self.empty:Hide()

    self.prompt = ui:TextPrompt(content)
    self.confirm = ui:ConfirmPrompt(content)
end

-- Lays out the columns across `frame`, right to left from the action
-- column: draw(cell, name) for each of `names` (guild, tag, status, home).
-- Returns the cells and the action cell.
function Tab:columns(frame, draw, names)
    local ui = self.ui
    local cells = {}
    local widths = { nil, FellowshipSettings.TAG_WIDTH, FellowshipSettings.STATUS_WIDTH, FellowshipSettings.HOME_WIDTH }
    local action = ui:frame("Frame", frame)
    action:SetSize(FellowshipSettings.ACTION_WIDTH, FellowshipSettings.ROW_HEIGHT)
    action:SetPoint("RIGHT", frame, "RIGHT", -Theme.SPACING.m, 0)
    local right = action
    local index
    for index = 4, 2, -1 do
        local cell = ui:frame("Frame", frame)
        cell:SetSize(widths[index], FellowshipSettings.ROW_HEIGHT)
        cell:SetPoint("RIGHT", right, "LEFT", -Theme.SPACING.m, 0)
        cells[index] = cell
        right = cell
    end
    local first = ui:frame("Frame", frame)
    first:SetHeight(FellowshipSettings.ROW_HEIGHT)
    first:SetPoint("LEFT", frame, "LEFT", Theme.SPACING.m, 0)
    first:SetPoint("RIGHT", right, "LEFT", -Theme.SPACING.m, 0)
    cells[1] = first
    if draw ~= nil then
        for index = 1, #names do
            draw(cells[index], names[index])
        end
    end
    return cells, action
end

-- Row `index`'s frames, made on first use.
function Tab:row(index)
    local row = self.rows[index]
    if row ~= nil then
        return row
    end
    local ui, owner = self.ui, self
    row = ui:frame("Frame", self.table)
    row:SetHeight(FellowshipSettings.ROW_HEIGHT)
    row:SetPoint("TOPLEFT", self.table, "TOPLEFT", 0,
        -(FellowshipSettings.HEADER_HEIGHT + (index - 1) * FellowshipSettings.ROW_HEIGHT))
    row:SetPoint("RIGHT", self.table, "RIGHT", 0, 0)
    row.line = row:CreateTexture(nil, "BORDER")
    row.line:SetTexture(Theme.TEXTURES.white)
    row.line:SetVertexColor(Theme.Color("border"))
    row.line:SetHeight(1)
    row.line:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
    row.line:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
    local cells, action = self:columns(row)

    row.name = ui:Text(row, "", "semibold", "body", "text")
    row.name:SetPoint("TOPLEFT", cells[1], "TOPLEFT", 0, -9)
    row.name:SetPoint("RIGHT", cells[1], "RIGHT", 0, 0)
    row.name:SetJustifyH("LEFT")
    row.sub = ui:Text(row, "", "regular", "small", "label")
    row.sub:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -3)
    row.sub:SetPoint("RIGHT", cells[1], "RIGHT", 0, 0)
    row.sub:SetJustifyH("LEFT")

    row.tag = ui:frame("Button", row)
    row.tag:SetSize(48, 18)
    row.tag:SetPoint("LEFT", cells[2], "LEFT", 0, 0)
    ui:Round(row.tag, Theme.RADIUS.small, "background", "border")
    row.tag.label = ui:Text(row.tag, "", "semibold", "small", "muted")
    row.tag.label:SetPoint("CENTER", row.tag, "CENTER", 0, 0)
    row.tag:SetScript("OnClick", function(self)
        owner:EditTag(self.guild)
    end)

    row.dot = row:CreateTexture(nil, "ARTWORK")
    row.dot:SetTexture(Theme.TEXTURES.rounded)
    row.dot:SetSize(7, 7)
    row.dot:SetPoint("LEFT", cells[3], "LEFT", 0, 0)
    row.status = ui:Text(row, "", "regular", "body", "text")
    row.status:SetPoint("LEFT", row.dot, "RIGHT", Theme.SPACING.s, 0)

    row.radio = ui:frame("Button", row)
    row.radio:SetSize(FellowshipSettings.RADIO_SIZE, FellowshipSettings.RADIO_SIZE)
    row.radio:SetPoint("LEFT", cells[4], "LEFT", 0, 0)
    ui:Round(row.radio, FellowshipSettings.RADIO_SIZE / 2, "surface", "border")
    row.radio.dot = row.radio:CreateTexture(nil, "OVERLAY")
    row.radio.dot:SetTexture(Theme.TEXTURES.rounded)
    row.radio.dot:SetSize(6, 6)
    row.radio.dot:SetPoint("CENTER", row.radio, "CENTER", 0, 0)
    row.radio.dot:SetVertexColor(Theme.Color("greenHover"))
    row.radio:SetScript("OnClick", function(self)
        if self.enabled then
            owner:call("onHome", (not self.on) and self.guild or nil)
            owner:Refresh()
        end
    end)

    row.remove = ui:IconButton(row, Theme.TEXTURES.trash, 26, function(self)
        owner:ConfirmRemove(self.guild)
    end)
    row.remove:SetPoint("CENTER", action, "CENTER", 0, 0)
    ui:Hint(row.remove, "Remove from the Fellowship")
    row.listBack = ui:Button(row, "+", "secondary", function(self)
        owner:call("onListBack", self.guild)
        owner:Refresh()
    end)
    row.listBack:SetSize(26, 26)
    row.listBack:SetPoint("CENTER", action, "CENTER", 0, 0)
    ui:Hint(row.listBack, "List them back")
    self.rows[index] = row
    return row
end

-- The grey line under a guild's name.
function Tab:subOf(guild, view)
    local options = self.options
    local function date(time)
        return options.formatDate and options.formatDate(time) or tostring(time)
    end
    if guild.status == "self" then
        return view.players and ("This guild · " .. view.players .. " players") or "This guild"
    end
    if guild.status == "waiting" and guild.listedAt ~= nil then
        local by = guild.listedBy and (options.nameOf and options.nameOf(guild.listedBy) or guild.listedBy)
        return "Listed " .. date(guild.listedAt) .. (by and (" by " .. by) or "")
    end
    if guild.status == "incoming" and guild.listsUsAt ~= nil then
        return "Listed you " .. date(guild.listsUsAt)
    end
    return ""
end

function Tab:fill(row, guild, view)
    local canEdit = view.canEdit == true
    local linked = guild.status == "self" or guild.status == "linked"
    row.guild = guild.name
    row.name:SetText(guild.name)
    row.name:SetTextColor(Theme.Color(guild.status == "incoming" and "muted" or "text"))
    row.sub:SetText(self:subOf(guild, view))
    row.tag.guild = guild.name
    row.tag.label:SetText(guild.tag or "")
    row.tag:EnableMouse(canEdit)
    local status = FellowshipSettings.STATUS[guild.status]
    if guild.status == "self" then
        status = view.linkedCount > 1 and FellowshipSettings.STATUS.linked or FellowshipSettings.ALONE
    end
    local alone = guild.status == "self" and view.linkedCount <= 1
    row.status:SetText(status)
    row.status:SetTextColor(Theme.Color(linked and not alone and "text" or "muted"))
    row.dot:SetVertexColor(Theme.Color(alone and "disabled" or DOTS[guild.status]))
    -- Home: any linked guild, once there's more than ours.
    row.radio.guild = guild.name
    row.radio.on = guild.home == true
    row.radio.enabled = canEdit and linked and view.linkedCount > 1
    setShown(row.radio, linked)
    row.radio.dot:SetShown(row.radio.on)
    row.radio:SetBorder(row.radio.on and "green" or (row.radio.enabled and "muted" or "border"))
    -- Remove only what we list; ＋ lists back who listed us.
    row.remove.guild = guild.name
    setShown(row.remove, canEdit and guild.status ~= "self" and guild.listedAt ~= nil)
    row.listBack.guild = guild.name
    setShown(row.listBack, canEdit and guild.status == "incoming")
end

-- Shows the Fellowship as it is now.
function Tab:Refresh()
    local ok, view = pcall(self.options.view or function() end)
    view = ok and view or nil
    self.view = view
    setShown(self.empty, view == nil)
    setShown(self.column, true)
    local shown = view ~= nil
    setShown(self.heading, shown)
    setShown(self.legend, shown)
    setShown(self.table, shown)
    setShown(self.homeHeading, shown)
    setShown(self.homeCard, shown)
    setShown(self.footer, shown)
    if view == nil then
        self.shownRows = 0
        return
    end
    local guilds = view.guilds or {}
    local index
    for index = 1, #guilds do
        local row = self:row(index)
        self:fill(row, guilds[index], view)
        row:Show()
    end
    self.shownRows = #guilds
    for index = #guilds + 1, #self.rows do
        self.rows[index]:Hide()
    end
    local canEdit = view.canEdit == true
    setShown(self.inputRow, canEdit)
    self.inputRow:ClearAllPoints()
    self.inputRow:SetPoint("TOPLEFT", self.table, "TOPLEFT", 0,
        -(FellowshipSettings.HEADER_HEIGHT + #guilds * FellowshipSettings.ROW_HEIGHT))
    self.inputRow:SetPoint("RIGHT", self.table, "RIGHT", 0, 0)
    self.table:SetHeight(FellowshipSettings.HEADER_HEIGHT + #guilds * FellowshipSettings.ROW_HEIGHT
        + (canEdit and FellowshipSettings.INPUT_ROW_HEIGHT or 0))
    self.switchEnabled = canEdit and view.home ~= nil
    self.mainInHome:SetOn(view.mainInHome == true and view.home ~= nil)
    self.mainInHome:SetAlpha(self.switchEnabled and 1 or 0.4)
end

-- Lists the guild typed in the box.
function Tab:Add()
    local name = self.nameBox:GetValue()
    local added = self:call("onAdd", name)
    if added then
        self.nameBox:SetValue("")
        self.nameBox.box:ClearFocus()
    end
    self:Refresh()
    return added
end

-- Asks before taking `guild` off our list.
function Tab:ConfirmRemove(guild)
    local owner = self
    self.confirm:Open({
        title = "Remove " .. tostring(guild) .. "?",
        text = "This breaks the link between our two guilds for everyone in both. Unless another linked guild"
            .. " still links it, its characters show as Not in a linked guild until both guilds list each"
            .. " other again. Nothing is deleted.",
        action = "Remove",
        onConfirm = function()
            owner:call("onRemove", guild)
            owner:Refresh()
        end,
    })
end

-- Opens the tag editor for `guild` (officers only).
function Tab:EditTag(guild)
    if self.view == nil or not self.view.canEdit then
        return
    end
    local current = ""
    local index
    for index = 1, #(self.view.guilds or {}) do
        if self.view.guilds[index].name == guild then
            current = self.view.guilds[index].tag or ""
        end
    end
    local owner = self
    self.prompt:Open({
        title = "Tag for " .. tostring(guild),
        note = "Up to " .. addon.FellowshipLinks.MAX_TAG .. " letters. Leave empty for the guild's initials.",
        text = current,
        maxLetters = addon.FellowshipLinks.MAX_TAG,
        onSave = function(text)
            owner:call("onTag", guild, text or "")
            owner:Refresh()
        end,
    })
end

-- The rows on show, for tests.
function Tab:Rows()
    local shown = {}
    local index
    for index = 1, self.shownRows or 0 do
        shown[index] = self.rows[index]
    end
    return shown
end
