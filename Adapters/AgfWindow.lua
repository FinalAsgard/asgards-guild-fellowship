local _, addon = ...

-- The add-on's window, drawn with the Theme and Widgets. Each feature is a
-- module with a button in the sidebar: the Roster, Friends, the Guild LFG
-- Board, Greetings, Recruitment, and the officers' pages.
--
-- One fixed size (1100x680), movable, with its position saved per character.
-- The left sidebar card holds the tree and the add-on's name, a button per
-- module, Settings pinned at the bottom, and the character and version. At
-- the top right are an X that closes the window and a gear that toggles the
-- current module's settings popup, pinned under the gear and titled with
-- the module's name; a module may add a switch beside the gear for its
-- main setting. A click anywhere else in the window closes the popup,
-- and switching modules keeps it open, retitled. The Settings page holds
-- settings that belong to no module, in tabs across the top; each switch
-- there is a SettingsModel toggle, so it always agrees with the slash
-- commands.
--
-- The window is made on first open. Like the other adapters, a frame call
-- that fails is reported back rather than raised.
local Theme = addon.Theme

local AgfWindow = {
    WIDTH = 1100,
    HEIGHT = 680,
    SIDEBAR_WIDTH = 200,
    MARGIN = 12,
    ICON_SIZE = 28,
    POPUP_WIDTH = 300,
    -- Gear popup rows: a switch's, an action button's, and a choice's
    -- (its label, then the segmented control under it).
    POPUP_ROW_HEIGHT = 30,
    POPUP_ACTION_HEIGHT = 34,
    POPUP_CHOICE_HEIGHT = 58,
    -- A switch row with a description line under its label, and the room
    -- a divider above a row takes.
    POPUP_DESCRIBED_HEIGHT = 42,
    POPUP_DIVIDER_HEIGHT = 13,
    MODULE_ROW_HEIGHT = 32,
    -- The sidebar's own name and level line, and its tooltip.
    PROFILE_HEIGHT = 40,
    PROFILE_TITLE = "Your profile",
    PROFILE_HINT = "Your characters, roles and Bio on the Roster.",
    GROUP_LABEL_HEIGHT = 24,
    SETTINGS_ROW_HEIGHT = 44,
    -- Room for a settings tab's heading above its rows.
    SETTINGS_HEADING_HEIGHT = 18,
    -- A color setting's swatches, and its Custom... button.
    SWATCH_SIZE = 20,
    CUSTOM_WIDTH = 84,
    -- The Settings page, which isn't a module.
    SETTINGS = "settings",
    -- Beside the version once a guildmate runs a newer release, flashing
    -- from full to PULSE_ALPHA every PULSE_SECONDS.
    OUT_OF_DATE = "Out of date",
    OUT_OF_DATE_HINT = "A guildmate has version %s. Update the add-on to get it.",
    PULSE_ALPHA = 0.25,
    PULSE_SECONDS = 0.8,
}
addon.AgfWindow = AgfWindow

local Window = {}
Window.__index = Window

-- options:
--   frameName     the window's global name, so Escape closes it
--   modules       a list of { id, label, title, draw(content, ui),
--                 settingsRows, headerSwitch, onShow }: label names the
--                 sidebar button and the gear popup, title heads the page;
--                 draw is optional, settingsRows ({ id, label, info }
--                 entries in `settings`) are the gear popup's rows, drawn
--                 by the entry's kind: a toggle as a switch, an action as
--                 a button reading Label() (its activeLabel while active;
--                 one marked offOnClose is ended when the window hides),
--                 and a choice as a segmented control under its label.
--                 label defaults to the entry's; info (text, or true for
--                 the entry's own info) puts an info icon by the label,
--                 divider (true) draws a line above the row, visible
--                 (function() -> whether it shows, read each time the
--                 popup opens) hides it, and a
--                 switch's description (text) is a muted line under its
--                 semibold label,
--                 headerSwitch (optional, { id, label, on, off }: a toggle
--                 in `settings`, and its text while on and off) is a
--                 switch beside the gear while the module shows, and
--                 onShow(argument) (optional) runs each time the page is
--                 shown, with what Open or ShowPage was given for it (e.g.
--                 the player Friends shows), or nil, and badge (optional,
--                 function() -> a number) puts that count in gold on the
--                 sidebar button, hidden at 0 or nil (RefreshBadges reads
--                 it again); visible (optional, function() -> whether the
--                 module shows, e.g. officers only) is read again on each
--                 page shown; group (optional) puts the module under that
--                 label in the sidebar ("Officer"), after the modules
--                 before it
--   settings      the SettingsModel the Settings page's switches use
--   settingsTabs  a list of { id, label, heading, rows = { { id, label, info } } },
--                 each row a toggle in `settings`; `heading` (optional) is a
--                 small label above the tab's rows. A tab with draw(content,
--                 ui) (optional) draws its own content instead, and
--                 onShow() (optional) runs each time it's shown
--   character     function() -> { name, level, className, classColor }
--   profile       optional function() -> the user's own player id, or nil
--                 and why it isn't known: the sidebar's name opens it on
--                 the Roster's Characters tab
--   version       the add-on's version text
--   newerVersion  optional function() -> a newer release a guildmate has,
--                 or nil: "Out of date" flashes beside the version while
--                 there is one (SetNewerVersion changes it later)
--   loadPosition  function() -> saved { point, relativePoint, x, y } or nil
--   savePosition  function(position)
--   onError       optional function(text): tells the player why something
--                 (ending a mode as the window closes) didn't happen
function AgfWindow.Create(client, options)
    local window = setmetatable({
        client = client,
        environment = client.environment,
        options = options,
        modules = options.modules or {},
        switches = {},
        colorRows = {},
        choiceRows = {},
        actionRows = {},
        infoIcons = {},
        headers = {},
        pages = {},
        moduleButtons = {},
        badges = {},
    }, Window)
    window.current = window.modules[1] and window.modules[1].id or AgfWindow.SETTINGS
    window.gearModule = window.modules[1] and window.modules[1].id or nil
    if options.settings ~= nil then
        options.settings:OnChange(function(id)
            window:refreshSwitch(id)
        end)
    end
    return window
end

function Window:module(id)
    local index
    for index = 1, #self.modules do
        if self.modules[index].id == id then
            return self.modules[index]
        end
    end
    return nil
end

-- Building ------------------------------------------------------------------

function Window:buildBackground(frame)
    local ui = self.ui
    -- The window's rounded gray with its faint edge; the green sweep is laid
    -- over it, its own corners rounded to match.
    ui:Round(frame, Theme.RADIUS.window, "background", "border")
    local sweep = frame:CreateTexture(nil, "BORDER")
    sweep:SetTexture(Theme.TEXTURES.sweep)
    sweep:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
    sweep:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 1)
end

function Window:buildSidebar(frame)
    local ui = self.ui
    local margin = AgfWindow.MARGIN
    local sidebar = ui:Panel(frame, { fill = "surface" })
    sidebar:SetPoint("TOPLEFT", frame, "TOPLEFT", margin, -margin)
    sidebar:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", margin, margin)
    sidebar:SetWidth(AgfWindow.SIDEBAR_WIDTH)
    self.sidebar = sidebar

    local tree = sidebar:CreateTexture(nil, "ARTWORK")
    tree:SetTexture(Theme.TEXTURES.tree)
    tree:SetSize(30, 30)
    tree:SetPoint("TOPLEFT", sidebar, "TOPLEFT", margin, -margin)
    local name = ui:Text(sidebar, addon.Identity.displayName, "semibold", "body", "text")
    name:SetPoint("LEFT", tree, "RIGHT", Theme.SPACING.s, 0)
    name:SetPoint("RIGHT", sidebar, "RIGHT", -Theme.SPACING.s, 0)
    name:SetJustifyH("LEFT")
    name:SetWordWrap(true)

    local window = self
    local function moduleButton(id, label)
        local button = ui:frame("Button", sidebar)
        button:SetHeight(AgfWindow.MODULE_ROW_HEIGHT)
        button:SetPoint("LEFT", sidebar, "LEFT", Theme.SPACING.s, 0)
        button:SetPoint("RIGHT", sidebar, "RIGHT", -Theme.SPACING.s, 0)
        -- The button is its own rounded fill: a child panel would draw over
        -- the label.
        ui:Round(button, Theme.RADIUS.button, "surface", false)
        button.panel = button
        button.id = id
        button.label = ui:Text(button, label, "semibold", "body", "muted")
        button.label:SetPoint("LEFT", button, "LEFT", Theme.SPACING.m, 0)
        button:SetScript("OnEnter", function(self)
            if self.id ~= window.current then
                self.panel:SetFill("hover")
            end
        end)
        button:SetScript("OnLeave", function(self)
            if self.id ~= window.current then
                self.panel:SetFill("surface")
            end
        end)
        button:SetScript("OnClick", function(self)
            window:ShowPage(self.id)
        end)
        self.moduleButtons[#self.moduleButtons + 1] = button
        return button
    end
    self.sidebarTop = -margin - 30 - Theme.SPACING.l
    self.buttonFor, self.groupLabels = {}, {}
    local index
    for index = 1, #self.modules do
        local module = self.modules[index]
        local button = moduleButton(module.id, module.label)
        self.buttonFor[module.id] = button
        if module.group ~= nil and self.groupLabels[module.group] == nil then
            self.groupLabels[module.group] = ui:SectionLabel(sidebar, module.group)
        end
        if module.badge ~= nil then
            local badge = ui:CountBadge(button)
            badge:SetPoint("RIGHT", button, "RIGHT", -Theme.SPACING.m, 0)
            self.badges[module.id] = { badge = badge, count = module.badge }
        end
    end

    -- At the bottom: the version, above it the character, and above that
    -- Settings.
    local version = ui:Text(sidebar, "Version " .. tostring(self.options.version or "unknown"), "regular", "small",
        "label")
    version:SetPoint("BOTTOMLEFT", sidebar, "BOTTOMLEFT", margin, margin)
    self.versionText = version
    self:buildOutOfDate(sidebar, version)
    -- The character's name and level line are one button: it opens the
    -- user's own player.
    local profile = ui:frame("Button", sidebar)
    profile:SetHeight(AgfWindow.PROFILE_HEIGHT)
    profile:SetPoint("BOTTOMLEFT", version, "TOPLEFT", -Theme.SPACING.s, Theme.SPACING.xs)
    profile:SetPoint("RIGHT", sidebar, "RIGHT", -Theme.SPACING.s, 0)
    ui:Round(profile, Theme.RADIUS.button, "surface", false)
    self.profileButton = profile
    local details = ui:Text(profile, "", "regular", "small", "muted")
    details:SetPoint("BOTTOMLEFT", profile, "BOTTOMLEFT", Theme.SPACING.s, Theme.SPACING.s)
    self.characterDetails = details
    local character = ui:Text(profile, "", "semibold", "body", "text")
    character:SetPoint("BOTTOMLEFT", details, "TOPLEFT", 0, 2)
    self.characterName = character
    local environment = self.environment
    profile:SetScript("OnEnter", function(button)
        button:SetFill("hover")
        local tooltip = environment.GameTooltip
        if type(tooltip) == "table" then
            local _, reason = window:ProfileTarget()
            tooltip:SetOwner(button, "ANCHOR_RIGHT")
            tooltip:SetText(AgfWindow.PROFILE_TITLE, 1, 1, 1)
            tooltip:AddLine(reason or AgfWindow.PROFILE_HINT, nil, nil, nil, true)
            tooltip:Show()
        end
    end)
    profile:SetScript("OnLeave", function(button)
        button:SetFill("surface")
        local tooltip = environment.GameTooltip
        if type(tooltip) == "table" then
            tooltip:Hide()
        end
    end)
    profile:SetScript("OnClick", function()
        window:OpenProfile()
    end)
    local settingsButton = moduleButton(AgfWindow.SETTINGS, "Settings")
    settingsButton:SetPoint("BOTTOM", profile, "TOP", 0, Theme.SPACING.s)
    settingsButton:SetPoint("LEFT", sidebar, "LEFT", Theme.SPACING.s, 0)
    settingsButton:SetPoint("RIGHT", sidebar, "RIGHT", -Theme.SPACING.s, 0)
end

-- Whether module `module` shows now (see Create's `visible`).
local function visible(module)
    if module.visible == nil then
        return true
    end
    local ok, shown = pcall(module.visible)
    return ok and shown == true
end

-- "Out of date" beside the version, hidden until a newer release is
-- heard, with a hint naming it. Its flashing is left out on a client that
-- can't animate.
function Window:buildOutOfDate(sidebar, version)
    local ui = self.ui
    local flag = ui:frame("Button", sidebar)
    flag.label = ui:Text(flag, AgfWindow.OUT_OF_DATE, "semibold", "small", "red")
    flag.label:SetPoint("LEFT", flag, "LEFT", 0, 0)
    flag:SetSize(AgfWindow.SIDEBAR_WIDTH / 2, Theme.FONT_SIZE.small + Theme.SPACING.xs)
    flag:SetPoint("LEFT", version, "RIGHT", Theme.SPACING.s, 0)
    ui:Hint(flag, "")
    pcall(function()
        local pulse = flag:CreateAnimationGroup()
        pulse:SetLooping("BOUNCE")
        local fade = pulse:CreateAnimation("Alpha")
        fade:SetFromAlpha(1)
        fade:SetToAlpha(AgfWindow.PULSE_ALPHA)
        fade:SetDuration(AgfWindow.PULSE_SECONDS)
        flag.pulse = pulse
    end)
    flag:Hide()
    self.outOfDate = flag
    local newer = self.newerVersion
    if self.options.newerVersion ~= nil then
        local ok, heard = pcall(self.options.newerVersion)
        if ok and type(heard) == "string" then
            newer = heard
        end
    end
    self:SetNewerVersion(newer)
end

-- Shows "Out of date" for `newer`, a newer release a guildmate has, or
-- hides it for nil. Set before the window is made, it's kept and shown as
-- the window opens.
function Window:SetNewerVersion(newer)
    self.newerVersion = type(newer) == "string" and newer or nil
    local flag = self.outOfDate
    if flag == nil then
        return
    end
    pcall(function()
        if self.newerVersion == nil then
            if flag.pulse ~= nil then
                flag.pulse:Stop()
            end
            flag:Hide()
            return
        end
        flag.hint = string.format(AgfWindow.OUT_OF_DATE_HINT, newer)
        flag:Show()
        if flag.pulse ~= nil then
            flag.pulse:Play()
        end
    end)
end

-- Whether "Out of date" shows now.
function Window:IsOutOfDate()
    return self.newerVersion ~= nil
end

-- Lays the sidebar's module buttons out top to bottom, leaving out the
-- hidden ones, with each group's label over its first shown module.
function Window:layoutSidebar()
    if self.sidebar == nil then
        return
    end
    local top = self.sidebarTop
    local labeled = {}
    local group, label
    for group, label in pairs(self.groupLabels) do
        label:Hide()
    end
    local index
    for index = 1, #self.modules do
        local module = self.modules[index]
        local button = self.buttonFor[module.id]
        if visible(module) then
            if module.group ~= nil and not labeled[module.group] then
                labeled[module.group] = true
                local groupLabel = self.groupLabels[module.group]
                groupLabel:ClearAllPoints()
                groupLabel:SetPoint("TOPLEFT", self.sidebar, "TOPLEFT", Theme.SPACING.m, top - Theme.SPACING.s)
                groupLabel:Show()
                top = top - AgfWindow.GROUP_LABEL_HEIGHT
            end
            button:ClearAllPoints()
            button:SetPoint("LEFT", self.sidebar, "LEFT", Theme.SPACING.s, 0)
            button:SetPoint("RIGHT", self.sidebar, "RIGHT", -Theme.SPACING.s, 0)
            button:SetPoint("TOP", self.sidebar, "TOP", 0, top)
            button:Show()
            top = top - AgfWindow.MODULE_ROW_HEIGHT - 4
        else
            button:Hide()
        end
    end
end

-- Whether module `id` shows in the sidebar now.
function Window:ModuleShown(id)
    local module = self:module(id)
    return module ~= nil and visible(module)
end

-- The area right of the sidebar a page draws into, with its title.
function Window:newPage(frame, title)
    local ui = self.ui
    local page = ui:frame("Frame", frame)
    page:SetPoint("TOPLEFT", self.sidebar, "TOPRIGHT", Theme.SPACING.xl, -Theme.SPACING.s)
    page:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -Theme.SPACING.xl, Theme.SPACING.l)
    page.title = ui:Text(page, title, "semibold", "heading", "text")
    page.title:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -6)
    -- Where the page's own content goes, under its title.
    page.body = ui:frame("Frame", page)
    page.body:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -48)
    page.body:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", 0, 0)
    page:Hide()
    return page
end

function Window:buildSettingsPage(frame)
    local ui = self.ui
    local page = self:newPage(frame, "Settings")
    local tabs = self.options.settingsTabs or {}
    local items, contents = {}, {}
    local index
    for index = 1, #tabs do
        items[index] = { id = tabs[index].id, label = tabs[index].label }
    end
    local window = self
    local row = ui:Tabs(page.body, items, function(id)
        window:showSettingsTab(id)
    end)
    row:SetPoint("TOPLEFT", page.body, "TOPLEFT", 0, 0)
    row:SetPoint("RIGHT", page.body, "RIGHT", 0, 0)
    self.settingsTabRow = row
    for index = 1, #tabs do
        local content = ui:frame("Frame", page.body)
        content:SetPoint("TOPLEFT", row, "BOTTOMLEFT", 0, -Theme.SPACING.l)
        content:SetPoint("BOTTOMRIGHT", page.body, "BOTTOMRIGHT", 0, 0)
        if tabs[index].draw ~= nil then
            tabs[index].draw(content, ui)
        end
        local rows = tabs[index].rows or {}
        local top = 0
        if tabs[index].heading ~= nil then
            content.heading = ui:Text(content, string.upper(tabs[index].heading), "semibold", "small", "label")
            content.heading:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
            top = AgfWindow.SETTINGS_HEADING_HEIGHT + Theme.SPACING.s
        end
        local position
        for position = 1, #rows do
            local entry = self.options.settings and self.options.settings:Entry(rows[position].id) or nil
            if entry ~= nil and entry.kind == "color" then
                top = top + self:buildColorRow(content, rows[position], entry, top) + Theme.SPACING.s
            else
                top = top + self:buildSwitchRow(content, rows[position], top) + Theme.SPACING.s
            end
        end
        contents[tabs[index].id] = content
    end
    self.settingsContents = contents
    self.settingsTabs = tabs
    self.pages[AgfWindow.SETTINGS] = page
    if items[1] ~= nil then
        self:showSettingsTab(items[1].id)
    end
end

-- A setting's card on the Settings page, `height` tall at `top`, with its
-- label and info at the top left.
function Window:settingCard(content, setting, top, height)
    local ui = self.ui
    local card = ui:Panel(content, { fill = "surface" })
    card:SetHeight(height)
    card:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -top)
    card:SetPoint("RIGHT", content, "RIGHT", 0, 0)
    card.label = ui:Text(card, setting.label, "semibold", "body", "text")
    card.label:SetPoint("TOPLEFT", card, "TOPLEFT", Theme.SPACING.l, -Theme.SPACING.m)
    if setting.info ~= nil then
        card.info = ui:Text(card, setting.info, "regular", "small", "muted")
        card.info:SetPoint("TOPLEFT", card.label, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    end
    return card
end

-- One on/off setting on the Settings page: its label and info on the
-- left, its switch on the right, on a card at `top`. Returns its height.
function Window:buildSwitchRow(content, setting, top)
    local height = AgfWindow.SETTINGS_ROW_HEIGHT + 12
    local card = self:settingCard(content, setting, top, height)
    local switch = self:newSwitch(card, setting)
    switch:SetPoint("RIGHT", card, "RIGHT", -Theme.SPACING.l, 0)
    return height
end

-- One color setting (SettingsModel `entry`) on the Settings page: its label
-- with a sample in the chosen color, then a row of swatches, the chosen one
-- outlined, and Custom... for any other color, on a card at `top`. Returns
-- its height.
function Window:buildColorRow(content, setting, entry, top)
    local ui, window = self.ui, self
    local height = AgfWindow.SETTINGS_ROW_HEIGHT + 12 + AgfWindow.SWATCH_SIZE + Theme.SPACING.s
    local card = self:settingCard(content, setting, top, height)
    card.sample = ui:Text(card, entry.sample or "", "semibold", "body", "text")
    card.sample:SetPoint("LEFT", card.label, "RIGHT", Theme.SPACING.s, 0)
    card.id = setting.id
    card.swatches = {}
    local index
    for index = 1, #(entry.swatches or {}) do
        local choice = entry.swatches[index]
        local swatch = ui:frame("Button", card)
        swatch:SetSize(AgfWindow.SWATCH_SIZE, AgfWindow.SWATCH_SIZE)
        swatch:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT",
            Theme.SPACING.l + (index - 1) * (AgfWindow.SWATCH_SIZE + Theme.SPACING.s), Theme.SPACING.m)
        ui:Round(swatch, Theme.RADIUS.small, "surface", "border")
        swatch.fillShape:SetColor(Theme.Hex(choice.color))
        swatch.color = choice.color
        swatch.label = choice.label
        swatch:SetScript("OnClick", function(self)
            local changed, reason = window.options.settings:Set(setting.id, self.color)
            if not changed then
                window.client:Print(addon.Identity.chatPrefix .. " " .. setting.label .. " can't be changed: " ..
                    tostring(reason) .. ".")
            end
            window:refreshSwitch(setting.id)
        end)
        card.swatches[index] = swatch
    end
    -- Where the client has the game's color picker, Custom... opens it for
    -- any other color: saved as it changes, the old one back on cancel.
    if type(self.client.environment.ColorPickerFrame) == "table" then
        card.custom = ui:Button(card, "Custom...", "secondary", function()
            local settings = window.options.settings
            local start = settings:Get(setting.id) or (entry.swatches[1] and entry.swatches[1].color) or "ffffff"
            addon.Widgets.OpenColorPicker(window.client.environment, start, function(color, cancelled)
                if cancelled and settings:Get(setting.id) == start then
                    return
                end
                local changed, reason = settings:Set(setting.id, color)
                if not changed and not cancelled then
                    window.client:Print(addon.Identity.chatPrefix .. " " .. setting.label .. " can't be changed: " ..
                        tostring(reason) .. ".")
                end
                window:refreshSwitch(setting.id)
            end)
        end)
        card.custom:SetWidth(AgfWindow.CUSTOM_WIDTH)
        card.custom:SetPoint("LEFT", card.swatches[#card.swatches] or card, #card.swatches > 0 and "RIGHT" or "LEFT",
            Theme.SPACING.m, 0)
    end
    self.colorRows[setting.id] = self.colorRows[setting.id] or {}
    table.insert(self.colorRows[setting.id], card)
    self:refreshSwitch(setting.id)
    return height
end

-- A switch for the SettingsModel toggle `setting`. Every switch for the
-- same setting shows what's saved, wherever it's drawn.
function Window:newSwitch(parent, setting)
    local settings = self.options.settings
    local window = self
    local switch = self.ui:Toggle(parent, function(wanted)
        local changed, reason = settings:Set(setting.id, wanted)
        if not changed then
            window.client:Print(addon.Identity.chatPrefix .. " " .. setting.label .. " can't be changed: " ..
                tostring(reason) .. ".")
        end
        -- Whatever happened, it shows what's saved now.
        window:refreshSwitch(setting.id)
    end)
    self.switches[setting.id] = self.switches[setting.id] or {}
    table.insert(self.switches[setting.id], switch)
    self:refreshSwitch(setting.id)
    return switch
end

-- Redraws what shows setting `id`: its switches, or its color rows (the
-- sample in the saved color, that swatch outlined).
function Window:refreshSwitch(id)
    local switches = self.switches[id] or {}
    local index
    for index = 1, #switches do
        switches[index]:SetOn(self.options.settings:Get(id) == true)
    end
    local headerId, header
    for headerId, header in pairs(self.headers) do
        if header.setting.id == id then
            header.label:SetText(self.options.settings:Get(id) == true and header.setting.on or header.setting.off)
        end
    end
    local strips = self.choiceRows[id] or {}
    for index = 1, #strips do
        strips[index]:Select(self.options.settings:Get(id))
    end
    local buttons = self.actionRows[id] or {}
    for index = 1, #buttons do
        buttons[index]:SetLabel(self.options.settings:Label(id) or buttons[index].setting.label)
    end
    local cards = self.colorRows[id] or {}
    for index = 1, #cards do
        local card = cards[index]
        local color = self.options.settings:Get(id)
        local text = self.options.settings:Entry(id) and self.options.settings:Entry(id).sample or ""
        card.sample:SetText(type(color) == "string" and ("|cff" .. color .. text .. "|r") or text)
        local position
        for position = 1, #card.swatches do
            local swatch = card.swatches[position]
            swatch.selected = swatch.color == color
            swatch:SetBorder(swatch.selected and "text" or "border")
        end
    end
end

-- The switches drawn for setting `id`, in the order they were made.
function Window:Switches(id)
    return self.switches[id] or {}
end

function Window:showSettingsTab(id)
    self.settingsTab = id
    if self.settingsTabRow ~= nil then
        self.settingsTabRow:Select(id)
    end
    local tabId, content
    for tabId, content in pairs(self.settingsContents or {}) do
        if tabId == id then
            content:Show()
        else
            content:Hide()
        end
    end
    local index
    for index = 1, #(self.settingsTabs or {}) do
        local tab = self.settingsTabs[index]
        if tab.id == id and tab.onShow ~= nil then
            tab.onShow()
        end
    end
end

-- Each module's header switch, left of the gear: its text ("Greet prompts
-- on") and the switch, shown while that module's page is.
function Window:buildHeaderSwitches(frame)
    local ui = self.ui
    local index
    for index = 1, #self.modules do
        local module = self.modules[index]
        local setting = module.headerSwitch
        if setting ~= nil then
            local holder = ui:frame("Frame", frame)
            holder:SetSize(220, AgfWindow.ICON_SIZE)
            holder:SetPoint("RIGHT", self.gear, "LEFT", -Theme.SPACING.l, 0)
            local header = { frame = holder, setting = setting }
            header.label = ui:Text(holder, "", "semibold", "title", "text")
            header.label:SetJustifyH("RIGHT")
            self.headers[module.id] = header
            header.switch = self:newSwitch(holder, setting)
            header.switch:SetPoint("RIGHT", holder, "RIGHT", 0, 0)
            header.label:SetPoint("RIGHT", header.switch, "LEFT", -Theme.SPACING.s, 0)
            holder:Hide()
        end
    end
end

-- Module `id`'s header switch ({ frame, label, switch, setting }), or nil.
function Window:HeaderSwitch(id)
    return self.headers[id]
end

-- The gear popup, pinned under the gear: the current module's name and its
-- settings. Above it in the window, a catcher covering the rest closes it
-- on any click there.
function Window:buildPopup(frame)
    local ui = self.ui
    local window = self
    local level = frame:GetFrameLevel() or 1
    local catcher = ui:frame("Button", frame)
    catcher:SetAllPoints(frame)
    catcher:SetFrameLevel(level + 40)
    catcher:RegisterForClicks("AnyDown")
    catcher:SetScript("OnClick", function()
        window:CloseSettingsPopup()
    end)
    catcher:Hide()
    self.catcher = catcher

    local popup = ui:Panel(frame, { fill = "raised" })
    popup:SetWidth(AgfWindow.POPUP_WIDTH)
    popup:SetHeight(120)
    popup:SetPoint("TOPRIGHT", self.gear, "BOTTOMRIGHT", 0, -6)
    popup:SetFrameLevel(level + 50)
    popup:EnableMouse(true)
    popup.title = ui:Text(popup, "", "semibold", "title", "text")
    popup.title:SetPoint("TOPLEFT", popup, "TOPLEFT", Theme.SPACING.l, -Theme.SPACING.m)
    popup.bodies = {}
    local index
    for index = 1, #self.modules do
        local module = self.modules[index]
        local body = ui:frame("Frame", popup)
        body:SetPoint("TOPLEFT", popup, "TOPLEFT", Theme.SPACING.l, -40)
        body:SetPoint("BOTTOMRIGHT", popup, "BOTTOMRIGHT", -Theme.SPACING.l, Theme.SPACING.m)
        -- Each row on its own holder, so one that isn't visible leaves no
        -- gap (layoutPopupBody).
        local rows = module.settingsRows or {}
        body.rows = {}
        local position
        for position = 1, #rows do
            local holder = ui:frame("Frame", body)
            local height = self:buildPopupRow(holder, rows[position], 0)
            holder:SetHeight(height)
            table.insert(body.rows, { holder = holder, row = rows[position], height = height })
        end
        self:layoutPopupBody(body)
        body:Hide()
        popup.bodies[module.id] = body
    end
    popup:Hide()
    self.popup = popup
end

function Window:build()
    local environment = self.environment
    self.ui = addon.Widgets.Create(environment)
    local ui = self.ui
    local frame = environment.CreateFrame("Frame", self.options.frameName, environment.UIParent)
    frame:SetSize(AgfWindow.WIDTH, AgfWindow.HEIGHT)
    frame:SetFrameStrata("HIGH")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:RegisterForDrag("LeftButton")
    self.frame = frame
    self:place()
    local window = self
    frame:SetScript("OnDragStart", function(self)
        self:StartMoving()
    end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        window:savePosition()
    end)
    frame:SetScript("OnHide", function()
        window:CloseSettingsPopup()
        window:endModes()
    end)
    -- Hidden until it's all built.
    frame:Hide()

    self:buildBackground(frame)
    self:buildSidebar(frame)

    local close = ui:IconButton(frame, Theme.TEXTURES.close, AgfWindow.ICON_SIZE, function()
        window:Close()
    end)
    close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -AgfWindow.MARGIN, -AgfWindow.MARGIN)
    self.close = close
    local gear = ui:IconButton(frame, Theme.TEXTURES.gear, AgfWindow.ICON_SIZE, function()
        window:ToggleSettingsPopup()
    end)
    gear:SetPoint("RIGHT", close, "LEFT", -Theme.SPACING.xs, 0)
    self.gear = gear
    self:buildHeaderSwitches(frame)

    local index
    for index = 1, #self.modules do
        local module = self.modules[index]
        local page = self:newPage(frame, module.title or module.label)
        if module.draw ~= nil then
            module.draw(page.body, ui)
        end
        self.pages[module.id] = page
    end
    self:buildSettingsPage(frame)
    self:buildPopup(frame)
    -- The gear, the X and the sidebar's buttons stay clickable over the
    -- catcher, so switching modules keeps the popup open.
    local level = frame:GetFrameLevel() or 1
    close:SetFrameLevel(level + 50)
    gear:SetFrameLevel(level + 50)
    for index = 1, #self.moduleButtons do
        self.moduleButtons[index]:SetFrameLevel(level + 50)
    end
    -- Escape closes it, once it's built.
    if type(self.options.frameName) == "string" and type(environment.UISpecialFrames) == "table" then
        table.insert(environment.UISpecialFrames, self.options.frameName)
    end
end

-- Position ------------------------------------------------------------------

function Window:place()
    local frame = self.frame
    local saved = self.options.loadPosition and self.options.loadPosition() or nil
    frame:ClearAllPoints()
    if type(saved) == "table" and pcall(frame.SetPoint, frame, saved.point, self.environment.UIParent,
        saved.relativePoint, saved.x, saved.y)
    then
        return
    end
    frame:ClearAllPoints()
    frame:SetPoint("CENTER", self.environment.UIParent, "CENTER", 0, 0)
end

function Window:savePosition()
    if self.options.savePosition == nil then
        return
    end
    local point, _, relativePoint, x, y = self.frame:GetPoint(1)
    if type(point) == "string" and type(x) == "number" and type(y) == "number" then
        self.options.savePosition({ point = point, relativePoint = relativePoint or point, x = x, y = y })
    end
end

-- Showing -------------------------------------------------------------------

function Window:refreshCharacter()
    local character = self.options.character and self.options.character() or nil
    if type(character) ~= "table" then
        character = {}
    end
    local name = character.name or "Unknown"
    if type(character.classColor) == "string" then
        name = "|c" .. character.classColor .. name .. "|r"
    end
    self.characterName:SetText(name)
    local details = {}
    if type(character.level) == "number" then
        details[#details + 1] = "Level " .. character.level
    end
    if type(character.className) == "string" then
        details[#details + 1] = character.className
    end
    self.characterDetails:SetText(table.concat(details, " "))
end

-- The user's own player id (see Create's `profile`), or nil and why it
-- isn't known.
function Window:ProfileTarget()
    if self.options.profile == nil then
        return nil, "Your profile isn't available."
    end
    local ok, playerId, reason = pcall(self.options.profile)
    if not ok or playerId == nil then
        return nil, ok and reason or nil
    end
    return playerId
end

-- The sidebar's own name: the Roster on the user's own player, at the
-- Characters tab. Does nothing while the roster doesn't know them. True
-- when it opened.
function Window:OpenProfile()
    local playerId = self:ProfileTarget()
    if playerId == nil then
        return false
    end
    return (self:Open("roster", { player = playerId, tab = "characters" }))
end

-- Opens the window on page `id` (a module's id or "settings"; nil keeps
-- the page it showed last), handing `argument` to the module's onShow.
-- True, or false and why it couldn't open.
function Window:Open(id, argument)
    if self.frame == nil then
        local ok, failure = pcall(self.build, self)
        if not ok then
            -- What was built is put away, and the next open starts over.
            if self.frame ~= nil then
                self.frame:Hide()
            end
            self.frame = nil
            self.pages, self.moduleButtons, self.switches, self.colorRows, self.headers = {}, {}, {}, {}, {}
            self.badges = {}
            self.choiceRows, self.actionRows, self.infoIcons = {}, {}, {}
            return false, failure
        end
    end
    local ok, failure = pcall(function()
        self:refreshCharacter()
        self:ShowPage(id or self.current, argument)
    end)
    if not ok then
        self:Close()
        return false, failure
    end
    self.frame:Show()
    self.open = true
    return true
end

function Window:Close()
    if self.frame ~= nil then
        self.frame:Hide()
    end
    self:CloseSettingsPopup()
    self:endModes()
    self.open = false
end

-- Whether the window is showing. Escape hides it without a Close, so the
-- frame is asked where it can say.
function Window:IsOpen()
    if self.frame == nil then
        return false
    end
    if type(self.frame.IsShown) == "function" then
        local shown = self.frame:IsShown()
        if shown ~= nil then
            return shown == true
        end
    end
    return self.open == true
end

-- The page showing (or that will show on the next open).
function Window:Page()
    return self.current
end

-- Reads each module's badge count again and shows it on its button.
function Window:RefreshBadges()
    local _, entry
    for _, entry in pairs(self.badges) do
        local ok, count = pcall(entry.count)
        entry.badge:SetCount(ok and type(count) == "number" and count or 0)
    end
end

-- Shows and hides the sidebar's modules again after a promotion or
-- demotion. A page that's hidden now gives way to the first one that shows.
function Window:RefreshModules()
    local current = self.current
    if current ~= nil and current ~= AgfWindow.SETTINGS and not self:ModuleShown(current) then
        self:ShowPage(current)
    else
        self:layoutSidebar()
    end
end

-- Module `id`'s count badge, or nil (none, or the window isn't built).
function Window:Badge(id)
    local entry = self.badges[id]
    return entry and entry.badge or nil
end

-- Shows page `id`: a module's or "settings", handing `argument` to the
-- module's onShow. An unknown id keeps the current page, without the
-- argument.
function Window:ShowPage(id, argument)
    if id ~= AgfWindow.SETTINGS and self:module(id) == nil then
        id, argument = self.current, nil
    end
    -- A module that's hidden now (the user was demoted) gives way to the
    -- first one that shows.
    if id ~= AgfWindow.SETTINGS and not visible(self:module(id)) then
        id, argument = AgfWindow.SETTINGS, nil
        local index
        for index = 1, #self.modules do
            if visible(self.modules[index]) then
                id = self.modules[index].id
                break
            end
        end
    end
    self:layoutSidebar()
    self.current = id
    if self.frame == nil then
        return
    end
    local pageId, page
    for pageId, page in pairs(self.pages) do
        if pageId == id then
            page:Show()
        else
            page:Hide()
        end
    end
    local index
    for index = 1, #self.moduleButtons do
        local button = self.moduleButtons[index]
        local on = button.id == id
        button.panel:SetFill(on and "green" or "surface")
        button.label:SetTextColor(Theme.Color(on and "text" or "muted"))
    end
    local headerId, header
    for headerId, header in pairs(self.headers) do
        if headerId == id then
            header.frame:Show()
        else
            header.frame:Hide()
        end
    end
    -- The gear belongs to modules; Settings has its own page.
    if id == AgfWindow.SETTINGS then
        self:CloseSettingsPopup()
        self.gear:Hide()
        if self.settingsTab ~= nil then
            self:showSettingsTab(self.settingsTab)
        end
    else
        self.gearModule = id
        self.gear:Show()
        if self.popupOpen then
            self:showPopupFor(id)
        end
        local module = self:module(id)
        if module.onShow ~= nil then
            module.onShow(argument)
        end
    end
    self:RefreshBadges()
end

-- The gear popup -----------------------------------------------------------

-- Stacks a popup body's rows top to bottom, leaving out each whose
-- visible() says no, and keeps its height.
function Window:layoutPopupBody(body)
    local top = 0
    local index
    for index = 1, #(body.rows or {}) do
        local entry = body.rows[index]
        local holder = entry.holder
        if entry.row.visible == nil or entry.row.visible() == true then
            holder:ClearAllPoints()
            holder:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -top)
            holder:SetPoint("RIGHT", body, "RIGHT", 0, 0)
            holder:Show()
            top = top + entry.height
        else
            holder:Hide()
        end
    end
    body.height = top
end

-- One row of a gear popup's `body` at `top`, for settingsRows entry `row`
-- (see Create). Returns its height.
function Window:buildPopupRow(body, row, top)
    local ui, window = self.ui, self
    local settings = self.options.settings
    local entry = settings:Entry(row.id) or {}
    local text = row.label or entry.label or row.id
    local above = 0
    if row.divider then
        local divider = body:CreateTexture(nil, "ARTWORK")
        divider:SetTexture(Theme.TEXTURES.white)
        divider:SetVertexColor(Theme.Color("border"))
        divider:SetHeight(1)
        divider:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -top - 6)
        divider:SetPoint("RIGHT", body, "RIGHT", 0, 0)
        above = AgfWindow.POPUP_DIVIDER_HEIGHT
        top = top + above
    end
    local function info(anchor)
        if row.info == nil then
            return
        end
        local icon = ui:InfoIcon(body, text, function()
            if row.info == true then
                return settings:Info(row.id)
            end
            return row.info
        end)
        icon:SetPoint("LEFT", anchor, "RIGHT", Theme.SPACING.xs, 0)
        window.infoIcons[row.id] = icon
        return icon
    end
    if entry.kind == "action" then
        local button = ui:Button(body, settings:Label(row.id) or text, "secondary", function()
            local ran, reason = settings:Run(row.id)
            if not ran and reason ~= nil then
                window.client:Print(addon.Identity.chatPrefix .. " " .. text .. ": " .. tostring(reason) .. ".")
            end
            window:refreshSwitch(row.id)
        end)
        button:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -top)
        button:SetPoint("RIGHT", body, "RIGHT", 0, 0)
        button.setting = row
        self.actionRows[row.id] = self.actionRows[row.id] or {}
        table.insert(self.actionRows[row.id], button)
        return above + AgfWindow.POPUP_ACTION_HEIGHT
    end
    local label = ui:Text(body, text, row.description ~= nil and "semibold" or "regular", "body", "text")
    label:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -top - 4)
    info(label)
    if entry.kind == "choice" then
        local items = {}
        local index
        for index = 1, #(entry.choices or {}) do
            items[index] = { id = entry.choices[index].id, label = entry.choices[index].label }
        end
        local strip = ui:Segmented(body, items, AgfWindow.POPUP_WIDTH - 2 * Theme.SPACING.l, function(id)
            local changed, reason = settings:Set(row.id, id)
            if not changed then
                window.client:Print(addon.Identity.chatPrefix .. " " .. text .. " can't be changed: " ..
                    tostring(reason) .. ".")
            end
            window:refreshSwitch(row.id)
        end)
        strip:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -top - 24)
        self.choiceRows[row.id] = self.choiceRows[row.id] or {}
        table.insert(self.choiceRows[row.id], strip)
        self:refreshSwitch(row.id)
        return above + AgfWindow.POPUP_CHOICE_HEIGHT
    end
    local switch = self:newSwitch(body, { id = row.id, label = text })
    switch:SetPoint("TOPRIGHT", body, "TOPRIGHT", 0, -top)
    if row.description ~= nil then
        local description = ui:Text(body, row.description, "regular", "small", "muted")
        description:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
        return above + AgfWindow.POPUP_DESCRIBED_HEIGHT
    end
    return above + AgfWindow.POPUP_ROW_HEIGHT
end

-- Ends every mode a popup action row turned on that lasts only while the
-- window is open (an offOnClose action, e.g. Move greeting pop-ups).
function Window:endModes()
    local settings = self.options.settings
    if settings == nil then
        return
    end
    local id
    for id in pairs(self.actionRows) do
        local entry = settings:Entry(id)
        if entry ~= nil and entry.offOnClose and settings:IsActive(id) then
            -- A mode that won't end says why, rather than staying on
            -- unnoticed.
            local ended, reason = settings:Run(id)
            if not ended and self.options.onError ~= nil then
                self.options.onError("Couldn't end " .. tostring(settings:Label(id)) .. ": "
                    .. tostring(reason or "it refused") .. ".")
            end
            self:refreshSwitch(id)
        end
    end
end

-- The popup rows drawn for setting `id`: its action buttons and its
-- choices' segmented controls, in the order they were made.
function Window:PopupRows(id)
    return self.actionRows[id] or {}, self.choiceRows[id] or {}
end

function Window:showPopupFor(id)
    local module = self:module(id)
    if module == nil then
        return
    end
    self.popup.title:SetText(module.label)
    -- An action's mode can change outside the window (the Greetings card's
    -- Snooze, or one running out), so its label is read again.
    local actionId
    for actionId in pairs(self.actionRows) do
        self:refreshSwitch(actionId)
    end
    local bodyId, body
    for bodyId, body in pairs(self.popup.bodies) do
        if bodyId == id then
            self:layoutPopupBody(body)
            self.popup:SetHeight(40 + math.max(body.height or 0, AgfWindow.POPUP_ROW_HEIGHT) + Theme.SPACING.m)
            body:Show()
        else
            body:Hide()
        end
    end
end

-- Opens the current module's settings popup, or closes it when open.
function Window:ToggleSettingsPopup()
    if self.popupOpen then
        self:CloseSettingsPopup()
        return
    end
    if self.frame == nil or self:module(self.gearModule) == nil then
        return
    end
    self.popupOpen = true
    self:showPopupFor(self.gearModule)
    self.catcher:Show()
    self.popup:Show()
    self.gear:SetSelected(true)
end

function Window:CloseSettingsPopup()
    self.popupOpen = false
    if self.popup ~= nil then
        self.popup:Hide()
        self.catcher:Hide()
        self.gear:SetSelected(false)
    end
end

-- Whether the gear popup is open, and its title.
function Window:SettingsPopupOpen()
    return self.popupOpen == true
end

function Window:SettingsPopupTitle()
    if self.popup == nil or not self.popupOpen then
        return nil
    end
    return self.popup.title:GetText()
end
