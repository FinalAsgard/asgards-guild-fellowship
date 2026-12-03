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
-- Every switch, the ad and the timers are SettingsModel entries, so they
-- always agree with the slash commands and the old window.
local RecruitmentPage = {
    MY_ADS = "myads",
    CARD_HEIGHT = 150,
    ROW_HEIGHT = 52,
    BANNER_HEIGHT = 36,
    AD_WIDTH = 380,
    SLIDER_WIDTH = 420,
    HEADING = "Ads you post · each prompt picks one that's on, at random",
    EXPLAIN = "With both on, each prompt picks one of them at random. With one on, it's always that one.",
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
function RecruitmentPage.Create(content, ui, options)
    local page = setmetatable({ content = content, ui = ui, options = options or {}, switches = {},
        sliders = {} }, Page)
    page:build()
    local settings = page.options.settings
    if settings ~= nil then
        settings:OnChange(function(id)
            if page.switches[id] ~= nil then
                page.switches[id]:SetOn(settings:Get(id) == true)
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
    self.tabRow = ui:Tabs(content, { { id = RecruitmentPage.MY_ADS, label = "My ads" } }, function(id)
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
    self:ShowTab(RecruitmentPage.MY_ADS)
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
    guildAd:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    guildAd:SetPoint("LEFT", controls, "CENTER", Theme.SPACING.s / 2, 0)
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

-- One timer: its label, the slider with the guild's minimum hatched on the
-- track, and "Guild floor: N" under it, on a card under `above`.
function Page:buildTimer(parent, row, above)
    local ui = self.ui
    local Theme = addon.Theme
    local page = self
    local settings = self.options.settings
    local entry = settings:Entry(row.id) or {}
    local panel = ui:Panel(parent, { fill = "surface" })
    panel:SetHeight(RecruitmentPage.ROW_HEIGHT + 12)
    panel:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    panel:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
    panel.label = ui:Text(panel, row.label, "semibold", "body", "text")
    panel.label:SetPoint("TOPLEFT", panel, "TOPLEFT", Theme.SPACING.l, -Theme.SPACING.m)
    panel.slider = ui:Slider(panel, RecruitmentPage.SLIDER_WIDTH, {
        min = entry.min,
        max = entry.max,
        format = entry.format,
        onChange = function(value)
            page:set(row.id, value)
        end,
    })
    panel.slider:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -Theme.SPACING.l, -Theme.SPACING.m)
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
    if self.tabs[id] == nil then
        return
    end
    self.tab = id
    self.tabRow:Select(id)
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
    local _, switch
    for _, switch in pairs(self.switches) do
        switch:EnableMouse(enabled)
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
-- paused banner and whether the character can change these.
function Page:Refresh()
    local settings = self.options.settings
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
end
