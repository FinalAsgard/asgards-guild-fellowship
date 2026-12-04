local _, addon = ...

-- The Recruitment page in the AGF window, for every member. Tabs across the
-- top; the My ads tab holds the user's own recruitment settings:
--   - their ad counts
--   - the per-character opt-in switch
--   - "Ads you post": My ad and Guild ad as two matching cards, each with
--     its own switch; each prompt picks one of the ads that are on, at
--     random
--   - their General and Trade timers as sliders, the guild's minimum wait
--     hatched on each track
-- On a character that can't invite, the tab is greyed with one line saying
-- why. While the officers have paused recruitment, a banner says so; the
-- settings stay editable.
--
-- The Advertised Zones tab lists each channel advertised in lately: who posted
-- (their name a Button in class color that opens them on the Roster, their
-- alias in grey), how long ago, and when the next guild ad is welcome
-- there. Under it, the zones turned off with Off here, each with a Turn
-- back on button. Its times refresh on a timer while it shows.
--
-- The Recruiters tab ranks every player by ads in the last 30 days, then
-- all time: place, the player's name (a Button in class color that opens
-- them on the Roster) with their alias in grey, and both counts. The
-- user's own row is highlighted.
--
-- The Officer Settings tab, shown only to officers: Pause recruitment for
-- the whole guild, the guild ad with its counter, and the guild's minimum
-- waits in General and Trade as sliders. They save through the officer
-- settings, which sync to every add-on, and My ads follows them at once.
-- The guild ad saves when its box is left, and every slider (here and on
-- My ads) when it's let go, so typing or dragging sends one change, not one
-- per minute it passes.
--
-- Every switch, the ad and the timers are SettingsModel entries, so they
-- always agree with the slash commands.
local RecruitmentPage = {
    MY_ADS = "myads",
    RECENT = "recent",
    RECRUITERS = "recruiters",
    OFFICER = "officer",
    -- The Advertised Zones tab: its rows, its columns' left edges, and how often
    -- its times refresh while it shows.
    RECENT_ROW_HEIGHT = 30,
    RECENT_COLUMNS = { channel = 0, by = 260, recent = 480, next = 620 },
    RECENT_TICK_SECONDS = 30,
    -- The Recruiters tab: its card's width, its rows, and its columns: the
    -- place's and the player's left edges, and the counts' right edges.
    RECRUITERS_WIDTH = 620,
    RECRUITER_ROW_HEIGHT = 32,
    RECRUITER_COLUMNS = { place = 8, player = 48, recent = 470, total = 572 },
    RECRUITERS_NOTE = "Ranked by the last 30 days, then all time. Counts every character of a player. "
        .. "Click a name to open that player on the Roster.",
    YOU = " · you",
    SCROLL_STEP = 60,
    LIST_WIDTH = 840,
    NOT_KNOWN = "not known",
    QUIET = "858c8a",
    CARD_HEIGHT = 150,
    ROW_HEIGHT = 52,
    -- A My ads timer: its label on one line, the slider centered under it,
    -- and the guild floor under that.
    TIMER_HEIGHT = 80,
    TIMER_SLIDER_TOP = 34,
    BANNER_HEIGHT = 36,
    AD_WIDTH = 380,
    SLIDER_WIDTH = 420,
    HEADING = "Ads you post · each prompt picks one that's enabled, at random",
    EXPLAIN = "With both enabled, each prompt picks one of them at random. With one enabled, it's always that one.",
    TIMERS = "Your timers",
    OFFICERS_ONLY = "Only officers can change it.",
    NO_GUILD_AD = "The officers haven't set a guild ad yet.",
    PAUSED = "The officers have paused recruitment for the whole guild, so no prompts come. "
        .. "Your ad and timers are kept.",
    -- Greyed out while the character can't invite.
    DISABLED_ALPHA = 0.45,
    -- The SettingsModel entries the tab draws.
    OPT_IN = "recruitOptIn",
    OWN_AD = "recruitAd",
    USE_OWN = "recruitUseOwnAd",
    USE_GUILD = "recruitUseOfficerAd",
    CANT_INVITE = "recruitCantInvite",
    PAUSE = "recruitPaused",
    GUILD_AD = "recruitGuildAd",
    OFFICER_AD_HEADING = "Guild ad · for every member who posts it",
    OFFICER_FLOORS_HEADING = "Guild floors · no member's timer goes below these",
    PAUSE_NOTE = "Stops every member's prompts at once. Their ads and timers are kept.",
    FLOOR_ROWS = {
        { id = "recruitGeneralGap", label = "A zone's General" },
        { id = "recruitTradeGap", label = "Trade" },
    },
    TIMER_ROWS = {
        { id = "recruitMyGeneralGap", channel = "general",
            label = "Ask me to post in a zone's General after it's gone this long without a guild ad" },
        { id = "recruitMyTradeGap", channel = "trade",
            label = "Ask me to post in Trade after it's gone this long without a guild ad" },
    },
}
addon.RecruitmentPage = RecruitmentPage

local Page = {}
Page.__index = Page

-- options:
--   settings   the SettingsModel holding the recruitment entries
--   summary    function() -> the user's ad counts line
--   guildAd    function() -> the guild ad's text ("" when there's none)
--   floors     function() -> { general = minutes, trade = minutes }: the
--              guild's minimum waits
--   paused     function() -> whether the officers paused recruitment
--   format     function(minutes) -> text ("1 hr 30 min")
--   onError    function(text): a setting that couldn't be saved
--   recentAds  function() -> RosterController:RecentAdsView's rows
--   onTurnBackOn function(zoneKey): a zone's Turn back on was pressed
--   recruiters function() -> RosterController:RecruitersView's rows
--   onOpenPlayer function(playerId): a poster's or recruiter's name was
--              clicked
--   after      function(seconds, callback): runs callback later
--   shown      function() -> whether the page is showing in the window
function RecruitmentPage.Create(content, ui, options)
    local page = setmetatable({ content = content, ui = ui, options = options or {}, switches = {},
        sliders = {}, officerSwitches = {}, officerSliders = {}, recentRows = {}, recruiterRows = {}, ticks = 0 },
        Page)
    page:build()
    local settings = page.options.settings
    if settings ~= nil then
        settings:OnChange(function(id)
            if page.switches[id] ~= nil then
                page.switches[id]:SetOn(settings:Get(id) == true)
            end
            -- The guild ad card and the floors on My ads follow at once.
            if id == RecruitmentPage.PAUSE or id == RecruitmentPage.GUILD_AD or page.officerSliders[id] ~= nil then
                page:Refresh()
            end
        end)
    end
    page:Refresh()
    return page
end

function Page:call(name, ...)
    local callback = self.options[name]
    if callback == nil then
        return nil
    end
    local ok, result = pcall(callback, ...)
    if not ok then
        return nil
    end
    return result
end

-- Saves setting `id` as `value`, saying in chat why when it can't.
function Page:set(id, value)
    local settings = self.options.settings
    local changed, reason = settings:Set(id, value)
    if not changed and self.options.onError ~= nil then
        local entry = settings:Entry(id) or {}
        self.options.onError(addon.Identity.chatPrefix .. " " .. tostring(entry.label or id) .. " can't be changed: "
            .. tostring(reason) .. ".")
    end
    return changed
end

-- A switch for setting `id`, showing what's saved.
function Page:switch(parent, id)
    local page = self
    local switch
    switch = self.ui:Toggle(parent, function(wanted)
        page:set(id, wanted)
        switch:SetOn(page.options.settings:Get(id) == true)
    end)
    self.switches[id] = switch
    return switch
end

function Page:build()
    local ui, content = self.ui, self.content
    local Theme = addon.Theme
    local page = self
    self.tabRow = ui:Tabs(content, {
        { id = RecruitmentPage.MY_ADS, label = "My ads" },
        { id = RecruitmentPage.RECENT, label = "Advertised Zones" },
        { id = RecruitmentPage.RECRUITERS, label = "Recruiters" },
        { id = RecruitmentPage.OFFICER, label = "Officer Settings" },
    }, function(id)
        page:ShowTab(id)
    end)
    self.tabRow:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
    self.tabRow:SetPoint("RIGHT", content, "RIGHT", 0, 0)
    self.tabs = {}

    local mine = ui:frame("Frame", content)
    mine:SetPoint("TOPLEFT", self.tabRow, "BOTTOMLEFT", 0, -Theme.SPACING.l)
    mine:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", 0, 0)
    self.tabs[RecruitmentPage.MY_ADS] = mine
    self:buildMyAds(mine)

    local recent = ui:frame("Frame", content)
    recent:SetPoint("TOPLEFT", self.tabRow, "BOTTOMLEFT", 0, -Theme.SPACING.l)
    recent:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", 0, 0)
    self.tabs[RecruitmentPage.RECENT] = recent
    self.recentArea, self.recentList = ui:ScrollList(recent, RecruitmentPage.SCROLL_STEP, RecruitmentPage.LIST_WIDTH)
    self.recentArea:SetAllPoints(recent)

    local board = ui:frame("Frame", content)
    board:SetPoint("TOPLEFT", self.tabRow, "BOTTOMLEFT", 0, -Theme.SPACING.l)
    board:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", 0, 0)
    self.tabs[RecruitmentPage.RECRUITERS] = board
    self:buildRecruiters(board)

    local officer = ui:frame("Frame", content)
    officer:SetPoint("TOPLEFT", self.tabRow, "BOTTOMLEFT", 0, -Theme.SPACING.l)
    officer:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", 0, 0)
    self.tabs[RecruitmentPage.OFFICER] = officer
    self:buildOfficer(officer)
    self:ShowTab(RecruitmentPage.MY_ADS)
end

local function colored(text, hex)
    return "|cff" .. hex .. text .. "|r"
end

-- The `index`th row frame of the Advertised Zones list, made on first use: the
-- channel, the poster (a name Button and a grey alias, or grey text), when,
-- the next ad, and a Turn back on button.
function Page:recentRow(index)
    local row = self.recentRows[index]
    if row ~= nil then
        return row
    end
    local ui, page = self.ui, self
    local columns = RecruitmentPage.RECENT_COLUMNS
    row = ui:frame("Frame", self.recentList)
    row:SetHeight(RecruitmentPage.RECENT_ROW_HEIGHT)
    row:SetPoint("TOPLEFT", self.recentList, "TOPLEFT", 0, -(index - 1) * RecruitmentPage.RECENT_ROW_HEIGHT)
    row:SetPoint("RIGHT", self.recentList, "RIGHT", 0, 0)
    row.channel = ui:Text(row, "", "regular", "body", "text")
    row.channel:SetPoint("LEFT", row, "LEFT", columns.channel, 0)
    row.poster = ui:frame("Button", row)
    row.poster:SetHeight(RecruitmentPage.RECENT_ROW_HEIGHT)
    row.poster:SetPoint("LEFT", row, "LEFT", columns.by, 0)
    row.poster.label = ui:Text(row.poster, "", "semibold", "body", "text")
    row.poster.label:SetPoint("LEFT", row.poster, "LEFT", 0, 0)
    row.poster:SetScript("OnClick", function(self)
        if self.playerId ~= nil then
            page:call("onOpenPlayer", self.playerId)
        end
    end)
    row.by = ui:Text(row, "", "regular", "body", "muted")
    row.recent = ui:Text(row, "", "regular", "body", "muted")
    row.recent:SetPoint("LEFT", row, "LEFT", columns.recent, 0)
    row.next = ui:Text(row, "", "semibold", "body", "text")
    row.next:SetPoint("LEFT", row, "LEFT", columns.next, 0)
    row.action = ui:Button(row, "Turn back on", "secondary", function(self)
        if self.zoneKey ~= nil then
            page:call("onTurnBackOn", self.zoneKey)
            page:RefreshRecent()
        end
    end)
    row.action:SetWidth(120)
    row.action:SetPoint("LEFT", row, "LEFT", columns.next, 0)
    self.recentRows[index] = row
    return row
end

-- Fills row frame `row` for RecentAdsView row `data`.
function Page:fillRecentRow(row, data)
    local Theme = addon.Theme
    local columns = RecruitmentPage.RECENT_COLUMNS
    row.kind = data.kind
    row.poster:Hide()
    row.action:Hide()
    row.poster.playerId = nil
    row.action.zoneKey = nil
    row.by:ClearAllPoints()
    row.by:SetPoint("LEFT", row, "LEFT", columns.by, 0)
    row.by:SetText("")
    row.recent:SetText("")
    row.next:SetText("")
    if data.kind == "heading" then
        row.channel:SetText(colored(string.upper(data.label or ""), RecruitmentPage.QUIET))
        row.by:SetText(colored(string.upper(data.by or ""), RecruitmentPage.QUIET))
        row.recent:SetText(colored(string.upper(data.recent or ""), RecruitmentPage.QUIET))
        row.next:SetText(colored(string.upper(data.next or ""), RecruitmentPage.QUIET))
    elseif data.kind == "ad" then
        row.channel:SetText(data.label or "")
        local poster = data.poster
        if type(poster) == "table" and poster.name ~= nil then
            row.poster.playerId = poster.playerId
            row.poster.label:SetText(poster.color and ("|c" .. poster.color .. poster.name .. "|r") or poster.name)
            local width = row.poster.label:GetStringWidth()
            row.poster:SetWidth(type(width) == "number" and width > 0 and width or 120)
            row.poster:Show()
            if poster.alias ~= nil then
                row.by:ClearAllPoints()
                row.by:SetPoint("LEFT", row.poster, "RIGHT", Theme.SPACING.xs, 0)
                row.by:SetText(colored(poster.alias, RecruitmentPage.QUIET))
            end
        else
            row.by:SetText(colored(RecruitmentPage.NOT_KNOWN, RecruitmentPage.QUIET))
        end
        row.recent:SetText(data.recent or "")
        row.next:SetText(data.next == "Due" and colored("Due", "6fcf8e") or (data.next or ""))
    elseif data.kind == "off" then
        row.channel:SetText(data.label or "")
        row.by:SetText(data.by or "")
        row.action.zoneKey = data.zoneKey
        row.action:Show()
    else
        row.channel:SetText(colored(data.label or "", RecruitmentPage.QUIET))
    end
    row:Show()
end

-- Draws the Advertised Zones tab again from RecentAdsView.
function Page:RefreshRecent()
    local rows = self:call("recentAds") or {}
    local index
    for index = 1, #rows do
        self:fillRecentRow(self:recentRow(index), rows[index])
    end
    for index = #rows + 1, #self.recentRows do
        self.recentRows[index]:Hide()
    end
    self.recentShown = #rows
    self.recentList:SetHeight(math.max(#rows * RecruitmentPage.RECENT_ROW_HEIGHT, 1))
end

-- The Advertised Zones row frames showing, top to bottom.
function Page:RecentRows()
    local shown = {}
    local index
    for index = 1, self.recentShown or 0 do
        shown[index] = self.recentRows[index]
    end
    return shown
end

-- Whether the Advertised Zones tab is what the window shows.
function Page:recentShowing()
    return self.tab == RecruitmentPage.RECENT and self:call("shown") == true
end

-- Refreshes the Advertised Zones tab every RECENT_TICK_SECONDS while it shows;
-- the first tick after it's hidden stops. Starting again drops any earlier
-- timer.
function Page:tickRecent()
    self.ticks = self.ticks + 1
    local token, page = self.ticks, self
    local function tick()
        if page.ticks ~= token or not page:recentShowing() then
            return
        end
        page:RefreshRecent()
        page:call("after", RecruitmentPage.RECENT_TICK_SECONDS, tick)
    end
    self:call("after", RecruitmentPage.RECENT_TICK_SECONDS, tick)
end

function Page:buildRecruiters(tab)
    local ui = self.ui
    local Theme = addon.Theme
    self.recruitersNote = ui:Text(tab, RecruitmentPage.RECRUITERS_NOTE, "regular", "small", "label")
    self.recruitersNote:SetPoint("BOTTOMLEFT", tab, "BOTTOMLEFT", 0, 0)
    self.recruitersCard = ui:Panel(tab)
    self.recruitersCard:SetWidth(RecruitmentPage.RECRUITERS_WIDTH)
    self.recruitersCard:SetPoint("TOPLEFT", tab, "TOPLEFT", 0, 0)
    self.recruitersCard:SetPoint("BOTTOM", self.recruitersNote, "TOP", 0, Theme.SPACING.m)
    self.recruitersArea, self.recruitersList = ui:ScrollList(self.recruitersCard, RecruitmentPage.SCROLL_STEP,
        RecruitmentPage.RECRUITERS_WIDTH - 2 * Theme.SPACING.s)
    self.recruitersArea:SetPoint("TOPLEFT", self.recruitersCard, "TOPLEFT", Theme.SPACING.s, -Theme.SPACING.xs)
    self.recruitersArea:SetPoint("BOTTOMRIGHT", self.recruitersCard, "BOTTOMRIGHT", -Theme.SPACING.s, Theme.SPACING.xs)
end

-- The `index`th row frame of the Recruiters list, made on first use: a
-- highlight for the user's own row, the place, the player (a name Button,
-- a grey alias and a "you" tag), and both counts.
function Page:recruiterRow(index)
    local row = self.recruiterRows[index]
    if row ~= nil then
        return row
    end
    local ui, page = self.ui, self
    local Theme = addon.Theme
    local columns = RecruitmentPage.RECRUITER_COLUMNS
    local height = RecruitmentPage.RECRUITER_ROW_HEIGHT
    row = ui:frame("Frame", self.recruitersList)
    row:SetHeight(height)
    row:SetPoint("TOPLEFT", self.recruitersList, "TOPLEFT", 0, -(index - 1) * height)
    row:SetPoint("RIGHT", self.recruitersList, "RIGHT", 0, 0)
    ui:Round(row, Theme.RADIUS.button, "greenSoft")
    row.place = ui:Text(row, "", "regular", "body", "label")
    row.place:SetPoint("LEFT", row, "LEFT", columns.place, 0)
    row.player = ui:frame("Button", row)
    row.player:SetHeight(height)
    row.player:SetPoint("LEFT", row, "LEFT", columns.player, 0)
    row.player.label = ui:Text(row.player, "", "semibold", "body", "text")
    row.player.label:SetPoint("LEFT", row.player, "LEFT", 0, 0)
    row.player:SetScript("OnClick", function(self)
        if self.playerId ~= nil then
            page:call("onOpenPlayer", self.playerId)
        end
    end)
    row.alias = ui:Text(row, "", "regular", "body", "label")
    row.recent = ui:Text(row, "", "semibold", "body", "text")
    row.recent:SetPoint("RIGHT", row, "LEFT", columns.recent, 0)
    row.total = ui:Text(row, "", "regular", "body", "muted")
    row.total:SetPoint("RIGHT", row, "LEFT", columns.total, 0)
    self.recruiterRows[index] = row
    return row
end

-- Fills row frame `row` for RecruitersView row `data`.
function Page:fillRecruiterRow(row, data)
    local Theme = addon.Theme
    local columns = RecruitmentPage.RECRUITER_COLUMNS
    row.kind = data.kind
    row.own = data.kind == "recruiter" and data.own == true
    row.fillShape:SetShown(row.own)
    row.edgeShape:SetShown(row.own)
    row.player:Hide()
    row.player.playerId = nil
    row.alias:ClearAllPoints()
    row.alias:SetPoint("LEFT", row, "LEFT", columns.player, 0)
    row.alias:SetText("")
    row.place:SetText("")
    row.recent:SetText("")
    row.total:SetText("")
    if data.kind == "heading" then
        row.alias:SetText(colored(string.upper(data.label or ""), RecruitmentPage.QUIET))
        row.recent:SetText(colored(string.upper(tostring(data.recent or "")), RecruitmentPage.QUIET))
        row.total:SetText(colored(string.upper(tostring(data.total or "")), RecruitmentPage.QUIET))
    elseif data.kind == "recruiter" then
        row.place:SetText(tostring(data.place or ""))
        local you = row.own and colored(RecruitmentPage.YOU, "6fcf8e") or ""
        local player = data.player
        if type(player) == "table" and player.name ~= nil then
            row.player.playerId = player.playerId or data.playerId
            row.player.label:SetText(player.color and ("|c" .. player.color .. player.name .. "|r") or player.name)
            local width = row.player.label:GetStringWidth()
            row.player:SetWidth(type(width) == "number" and width > 0 and width or 120)
            row.player:Show()
            row.alias:ClearAllPoints()
            row.alias:SetPoint("LEFT", row.player, "RIGHT", Theme.SPACING.xs, 0)
            row.alias:SetText((player.alias and colored("(" .. player.alias .. ")", RecruitmentPage.QUIET) or "") .. you)
        else
            row.alias:SetText((data.label or "") .. you)
        end
        row.recent:SetText(tostring(data.recent or 0))
        row.total:SetText(tostring(data.total or 0))
    else
        row.alias:SetText(colored(data.label or "", RecruitmentPage.QUIET))
    end
    row:Show()
end

-- Draws the Recruiters tab again from RecruitersView.
function Page:RefreshRecruiters()
    local rows = self:call("recruiters") or {}
    local index
    for index = 1, #rows do
        self:fillRecruiterRow(self:recruiterRow(index), rows[index])
    end
    for index = #rows + 1, #self.recruiterRows do
        self.recruiterRows[index]:Hide()
    end
    self.recruitersShown = #rows
    self.recruitersList:SetHeight(math.max(#rows * RecruitmentPage.RECRUITER_ROW_HEIGHT, 1))
end

-- The Recruiters row frames showing, top to bottom.
function Page:RecruiterRows()
    local shown = {}
    local index
    for index = 1, self.recruitersShown or 0 do
        shown[index] = self.recruiterRows[index]
    end
    return shown
end

function Page:buildOfficer(tab)
    local ui = self.ui
    local Theme = addon.Theme
    local page = self
    local settings = self.options.settings
    local width = RecruitmentPage.RECRUITERS_WIDTH

    local pause = ui:Panel(tab, { fill = "surface" })
    pause:SetSize(width, RecruitmentPage.ROW_HEIGHT)
    pause:SetPoint("TOPLEFT", tab, "TOPLEFT", 0, 0)
    local entry = settings:Entry(RecruitmentPage.PAUSE) or {}
    pause.label = ui:Text(pause, entry.label or "", "semibold", "body", "text")
    pause.label:SetPoint("TOPLEFT", pause, "TOPLEFT", Theme.SPACING.l, -Theme.SPACING.m)
    pause.note = ui:Text(pause, RecruitmentPage.PAUSE_NOTE, "regular", "small", "muted")
    pause.note:SetPoint("TOPLEFT", pause.label, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    pause.switch = self:switch(pause, RecruitmentPage.PAUSE)
    pause.switch:SetPoint("RIGHT", pause, "RIGHT", -Theme.SPACING.l, 0)
    self.officerSwitches[RecruitmentPage.PAUSE] = pause.switch
    self.pause = pause

    local adHeading = ui:SectionLabel(tab, RecruitmentPage.OFFICER_AD_HEADING)
    adHeading:SetPoint("TOPLEFT", pause, "BOTTOMLEFT", 0, -Theme.SPACING.l)
    local adEntry = settings:Entry(RecruitmentPage.GUILD_AD) or {}
    local max = adEntry.maxLength or addon.RecruitConfig.AD_MAX
    local input = ui:TextInput(tab, width, max, nil, {
        multiline = true,
        maxLines = 4,
        maxBytes = max,
        onEnter = function()
            page.officerAd.box:ClearFocus()
        end,
    })
    input:SetPoint("TOPLEFT", adHeading, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    -- Saved once, when the box is left (Enter leaves it too).
    input.box:HookScript("OnEditFocusLost", function()
        page:saveOfficerAd()
    end)
    self.officerAd = input

    local floors = ui:SectionLabel(tab, RecruitmentPage.OFFICER_FLOORS_HEADING)
    floors:SetPoint("TOPLEFT", input, "BOTTOMLEFT", 0, -Theme.SPACING.l)
    local above = floors
    local index
    for index = 1, #RecruitmentPage.FLOOR_ROWS do
        above = self:buildFloor(tab, RecruitmentPage.FLOOR_ROWS[index], above)
    end
end

-- Saves the guild ad as typed on Officer Settings, when it changed.
function Page:saveOfficerAd()
    local text = self.officerAd:GetValue()
    if text ~= (self.options.settings:Get(RecruitmentPage.GUILD_AD) or "") then
        self:set(RecruitmentPage.GUILD_AD, text)
    end
    self:Refresh()
end

-- One of the guild's minimum waits on Officer Settings: its label and a
-- slider under `above`, saved when the slider is let go.
function Page:buildFloor(parent, row, above)
    local ui = self.ui
    local Theme = addon.Theme
    local page = self
    local entry = self.options.settings:Entry(row.id) or {}
    local panel = ui:Panel(parent, { fill = "surface" })
    panel:SetSize(RecruitmentPage.RECRUITERS_WIDTH, RecruitmentPage.ROW_HEIGHT)
    panel:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    panel.label = ui:Text(panel, row.label, "semibold", "body", "text")
    panel.label:SetPoint("LEFT", panel, "LEFT", Theme.SPACING.l, 0)
    panel.slider = ui:Slider(panel, RecruitmentPage.SLIDER_WIDTH, {
        min = entry.min,
        max = entry.max,
        format = entry.format,
    })
    panel.slider:SetPoint("RIGHT", panel, "RIGHT", -Theme.SPACING.l, 0)
    panel.slider.slider:SetScript("OnMouseUp", function()
        local value = panel.slider:GetValue()
        if value ~= page.options.settings:Get(row.id) then
            page:set(row.id, value)
        end
        page:Refresh()
    end)
    panel.min, panel.max = entry.min, entry.max
    self.officerSliders[row.id] = panel
    return panel
end

function Page:buildMyAds(tab)
    local ui = self.ui
    local Theme = addon.Theme
    local page = self

    -- The paused banner sits above the rest, which moves down for it.
    local banner = ui:Panel(tab, { fill = "raised", border = "border" })
    banner:SetHeight(RecruitmentPage.BANNER_HEIGHT)
    banner:SetPoint("TOPLEFT", tab, "TOPLEFT", 0, 0)
    banner:SetPoint("RIGHT", tab, "RIGHT", 0, 0)
    banner.text = ui:Text(banner, RecruitmentPage.PAUSED, "semibold", "body", "orange")
    banner.text:SetPoint("LEFT", banner, "LEFT", Theme.SPACING.l, 0)
    banner.text:SetPoint("RIGHT", banner, "RIGHT", -Theme.SPACING.l, 0)
    banner.text:SetJustifyH("LEFT")
    banner:Hide()
    self.banner = banner

    -- Everything under the banner, greyed out together when the character
    -- can't invite.
    local body = ui:frame("Frame", tab)
    body:SetPoint("BOTTOMRIGHT", tab, "BOTTOMRIGHT", 0, 0)
    self.body = body

    self.summary = ui:Text(body, "", "regular", "body", "muted")
    self.summary:SetPoint("TOPLEFT", body, "TOPLEFT", 0, 0)
    self.cantInvite = ui:Text(body, "", "semibold", "body", "orange")
    self.cantInvite:SetPoint("TOPRIGHT", body, "TOPRIGHT", 0, 0)
    self.cantInvite:SetJustifyH("RIGHT")
    self.cantInvite:Hide()

    -- Greyed with the rest, so the line saying why stays readable above it.
    local controls = ui:frame("Frame", body)
    controls:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -26)
    controls:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
    self.controls = controls

    local optIn = ui:Panel(controls, { fill = "surface" })
    optIn:SetHeight(RecruitmentPage.ROW_HEIGHT)
    optIn:SetPoint("TOPLEFT", controls, "TOPLEFT", 0, 0)
    optIn:SetPoint("RIGHT", controls, "RIGHT", 0, 0)
    local entry = self.options.settings:Entry(RecruitmentPage.OPT_IN) or {}
    optIn.label = ui:Text(optIn, entry.label or "", "semibold", "body", "text")
    optIn.label:SetPoint("LEFT", optIn, "LEFT", Theme.SPACING.l, 0)
    optIn.note = ui:Text(optIn, "Kept for this character.", "regular", "small", "muted")
    optIn.note:SetPoint("TOPLEFT", optIn.label, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    self:switch(optIn, RecruitmentPage.OPT_IN):SetPoint("RIGHT", optIn, "RIGHT", -Theme.SPACING.l, 0)
    self.optIn = optIn

    local heading = ui:SectionLabel(controls, RecruitmentPage.HEADING)
    heading:SetPoint("TOPLEFT", optIn, "BOTTOMLEFT", 0, -Theme.SPACING.l)
    self.heading = heading

    -- The two ad cards, side by side and drawn alike.
    local function card(title, switchId)
        local panel = ui:Panel(controls, { fill = "surface" })
        panel:SetHeight(RecruitmentPage.CARD_HEIGHT)
        panel.title = ui:Text(panel, title, "semibold", "title", "text")
        panel.title:SetPoint("TOPLEFT", panel, "TOPLEFT", Theme.SPACING.l, -Theme.SPACING.m)
        panel.switch = page:switch(panel, switchId)
        panel.switch:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -Theme.SPACING.l, -Theme.SPACING.m)
        return panel
    end
    local myAd = card("My ad", RecruitmentPage.USE_OWN)
    myAd:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    myAd:SetPoint("RIGHT", controls, "CENTER", -Theme.SPACING.s / 2, 0)
    myAd.input = ui:TextInput(myAd, RecruitmentPage.AD_WIDTH, addon.FellowshipStore.RECRUIT_AD_MAX, function(text)
        page:set(RecruitmentPage.OWN_AD, text)
    end, { multiline = true, maxLines = 4, maxBytes = addon.FellowshipStore.RECRUIT_AD_MAX })
    myAd.input:SetPoint("TOPLEFT", myAd.title, "BOTTOMLEFT", 0, -Theme.SPACING.m)
    myAd.input:SetPoint("RIGHT", myAd, "RIGHT", -Theme.SPACING.l, 0)
    myAd.note = ui:Text(myAd, "Posted exactly as written.", "regular", "small", "muted")
    myAd.note:SetPoint("BOTTOMLEFT", myAd, "BOTTOMLEFT", Theme.SPACING.l, Theme.SPACING.m)
    self.myAd = myAd

    local guildAd = card("Guild ad", RecruitmentPage.USE_GUILD)
    -- One left edge: My ad's right edge, a gap over.
    guildAd:SetPoint("TOPLEFT", myAd, "TOPRIGHT", Theme.SPACING.s, 0)
    guildAd:SetPoint("RIGHT", controls, "RIGHT", 0, 0)
    guildAd.text = ui:Text(guildAd, "", "regular", "body", "text")
    guildAd.text:SetPoint("TOPLEFT", guildAd.title, "BOTTOMLEFT", 0, -Theme.SPACING.m)
    guildAd.text:SetPoint("RIGHT", guildAd, "RIGHT", -Theme.SPACING.l, 0)
    guildAd.text:SetJustifyH("LEFT")
    guildAd.text:SetWordWrap(true)
    guildAd.note = ui:Text(guildAd, RecruitmentPage.OFFICERS_ONLY, "regular", "small", "muted")
    guildAd.note:SetPoint("BOTTOMLEFT", guildAd, "BOTTOMLEFT", Theme.SPACING.l, Theme.SPACING.m)
    self.guildAd = guildAd

    self.explain = ui:Text(controls, RecruitmentPage.EXPLAIN, "regular", "small", "muted")
    self.explain:SetPoint("TOPLEFT", myAd, "BOTTOMLEFT", 0, -Theme.SPACING.s)

    local timers = ui:SectionLabel(controls, RecruitmentPage.TIMERS)
    timers:SetPoint("TOPLEFT", self.explain, "BOTTOMLEFT", 0, -Theme.SPACING.l)
    local above = timers
    local index
    for index = 1, #RecruitmentPage.TIMER_ROWS do
        above = self:buildTimer(controls, RecruitmentPage.TIMER_ROWS[index], above)
    end
end

-- One timer: its label, the slider centered under it with the guild's
-- minimum hatched on the track, and "Guild floor: N" under that, on a card
-- under `above`. The timer saves when the slider is let go.
function Page:buildTimer(parent, row, above)
    local ui = self.ui
    local Theme = addon.Theme
    local page = self
    local settings = self.options.settings
    local entry = settings:Entry(row.id) or {}
    local panel = ui:Panel(parent, { fill = "surface" })
    panel:SetHeight(RecruitmentPage.TIMER_HEIGHT)
    panel:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    panel:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
    panel.label = ui:Text(panel, row.label, "semibold", "body", "text")
    panel.label:SetPoint("TOPLEFT", panel, "TOPLEFT", Theme.SPACING.l, -Theme.SPACING.m)
    panel.slider = ui:Slider(panel, RecruitmentPage.SLIDER_WIDTH, {
        min = entry.min,
        max = entry.max,
        format = entry.format,
    })
    panel.slider:SetPoint("TOP", panel, "TOP", 0, -RecruitmentPage.TIMER_SLIDER_TOP)
    panel.slider.slider:SetScript("OnMouseUp", function()
        local value = panel.slider:GetValue()
        if value ~= settings:Get(row.id) then
            page:set(row.id, value)
        end
        page:Refresh()
    end)
    -- The track runs the slider's width less the room for its value.
    panel.trackWidth = RecruitmentPage.SLIDER_WIDTH - 70
    local hatch = panel.slider.track:CreateTexture(nil, "ARTWORK")
    hatch:SetTexture(Theme.TEXTURES.hatch, "REPEAT", "REPEAT")
    hatch:SetVertexColor(Theme.Color("muted"))
    hatch:SetPoint("TOPLEFT", panel.slider.track, "TOPLEFT", 0, 0)
    hatch:SetPoint("BOTTOMLEFT", panel.slider.track, "BOTTOMLEFT", 0, 0)
    panel.hatch = hatch
    panel.floor = ui:Text(panel, "", "regular", "small", "muted")
    panel.floor:SetPoint("TOPLEFT", panel.slider, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    panel.min, panel.max, panel.channel = entry.min, entry.max, row.channel
    self.sliders[row.id] = panel
    return panel
end

-- How wide the hatched floor is on a track `width` wide from `min` to
-- `max`: none at or below min, the whole track at or above max.
function RecruitmentPage.HatchWidth(floor, min, max, width)
    if type(floor) ~= "number" or type(min) ~= "number" or type(max) ~= "number" or max <= min then
        return 0
    end
    local share = (math.min(math.max(floor, min), max) - min) / (max - min)
    return math.floor(width * share + 0.5)
end

function Page:ShowTab(id)
    if self.tabs[id] == nil or (id == RecruitmentPage.OFFICER and not self:IsOfficer()) then
        return
    end
    self.tab = id
    self.tabRow:Select(id)
    if id == RecruitmentPage.RECRUITERS then
        self:RefreshRecruiters()
    end
    if id == RecruitmentPage.RECENT then
        self:RefreshRecent()
        self:tickRecent()
    else
        -- Any running timer stops on its next tick.
        self.ticks = self.ticks + 1
    end
    local tabId, frame
    for tabId, frame in pairs(self.tabs) do
        if tabId == id then
            frame:Show()
        else
            frame:Hide()
        end
    end
end

-- The tab showing.
function Page:Tab()
    return self.tab
end

-- Whether the My ads tab's settings can be changed on this character.
function Page:IsEnabled()
    return self.enabled == true
end

-- Whether the paused banner shows.
function Page:IsPaused()
    return self.paused == true
end

function Page:setEnabled(enabled)
    self.enabled = enabled
    self.controls:SetAlpha(enabled and 1 or RecruitmentPage.DISABLED_ALPHA)
    local id, switch
    for id, switch in pairs(self.switches) do
        -- Officer Settings don't need a character that can invite.
        if self.officerSwitches[id] == nil then
            switch:EnableMouse(enabled)
        end
    end
    self.myAd.input.box:EnableMouse(enabled)
    if not enabled then
        self.myAd.input.box:ClearFocus()
    end
    local _, panel
    for _, panel in pairs(self.sliders) do
        panel.slider:SetEnabled(enabled)
    end
end

-- Reads everything again: counts, switches, ads, timers, floors, the
-- paused banner and whether the character can change these, and the Recent
-- ads or Recruiters tab while it's the one shown.
function Page:Refresh()
    local settings = self.options.settings
    if self.tab == RecruitmentPage.RECENT then
        self:RefreshRecent()
        self:tickRecent()
    elseif self.tab == RecruitmentPage.RECRUITERS then
        self:RefreshRecruiters()
    end
    local Theme = addon.Theme
    self.summary:SetText(self:call("summary") or "")

    local id, switch
    for id, switch in pairs(self.switches) do
        switch:SetOn(settings:Get(id) == true)
    end
    -- Not while it's being typed in.
    local box = self.myAd.input.box
    if not box:HasFocus() then
        self.myAd.input:SetValue(settings:Get(RecruitmentPage.OWN_AD) or "")
    end
    local guildAd = self:call("guildAd")
    if type(guildAd) == "string" and string.find(guildAd, "%S") ~= nil then
        self.guildAd.text:SetText(guildAd)
        self.guildAd.text:SetTextColor(Theme.Color("text"))
        self.guildAd.note:SetText(RecruitmentPage.OFFICERS_ONLY)
    else
        self.guildAd.text:SetText(RecruitmentPage.NO_GUILD_AD)
        self.guildAd.text:SetTextColor(Theme.Color("muted"))
        self.guildAd.note:SetText("")
    end

    local floors = self:call("floors") or {}
    local _, panel
    for id, panel in pairs(self.sliders) do
        local value = settings:Get(id)
        if type(value) == "number" then
            panel.slider:SetValue(value)
        end
        local floor = floors[panel.channel]
        local width = RecruitmentPage.HatchWidth(floor, panel.min, panel.max, panel.trackWidth)
        if width > 0 then
            panel.hatch:SetWidth(width)
            -- The stripes tile at their own size rather than stretching.
            panel.hatch:SetTexCoord(0, width / 16, 0, 6 / 16)
            panel.hatch:Show()
        else
            panel.hatch:Hide()
        end
        if type(floor) == "number" then
            local text = self.options.format and self:call("format", floor) or tostring(floor)
            panel.floor:SetText("Guild floor: " .. tostring(text))
        else
            panel.floor:SetText("")
        end
    end

    self.paused = self:call("paused") == true
    self.body:ClearAllPoints()
    if self.paused then
        self.banner:Show()
        self.body:SetPoint("TOPLEFT", self.banner, "BOTTOMLEFT", 0, -Theme.SPACING.m)
    else
        self.banner:Hide()
        self.body:SetPoint("TOPLEFT", self.tabs[RecruitmentPage.MY_ADS], "TOPLEFT", 0, 0)
    end
    self.body:SetPoint("BOTTOMRIGHT", self.tabs[RecruitmentPage.MY_ADS], "BOTTOMRIGHT", 0, 0)

    local enabled = settings:IsEnabled(RecruitmentPage.OPT_IN)
    if settings:IsShown(RecruitmentPage.CANT_INVITE) then
        self.cantInvite:SetText(settings:Get(RecruitmentPage.CANT_INVITE) or "")
        self.cantInvite:Show()
    else
        self.cantInvite:Hide()
    end
    self:setEnabled(enabled == true)
    self:refreshOfficer()
end

-- Officer Settings: the tab only for officers (moving off it for anyone
-- else), and its guild ad and sliders as saved.
function Page:refreshOfficer()
    local settings = self.options.settings
    local officer = settings:IsShown(RecruitmentPage.PAUSE) == true
    self.officer = officer
    local button = self.tabRow.tabs and self.tabRow.tabs[4]
    if button ~= nil then
        if officer then
            button:Show()
        else
            button:Hide()
        end
    end
    if not officer and self.tab == RecruitmentPage.OFFICER then
        self:ShowTab(RecruitmentPage.MY_ADS)
    end
    local box = self.officerAd.box
    if not box:HasFocus() then
        self.officerAd:SetValue(settings:Get(RecruitmentPage.GUILD_AD) or "")
    end
    local id, panel
    for id, panel in pairs(self.officerSliders) do
        local value = settings:Get(id)
        if type(value) == "number" then
            panel.slider:SetValue(value)
        end
    end
end

-- Whether the Officer Settings tab is offered (the user is an officer).
function Page:IsOfficer()
    return self.officer == true
end
