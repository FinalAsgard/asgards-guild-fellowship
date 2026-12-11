local _, addon = ...

-- Rank management's Placement tab, shown while 2+ guilds are linked (see
-- PlacementPolicy). Two segments:
--   Breaking a rule  the players breaking a guild's placement rule, a row
--                    each: the player, the guild's tag, their rank there,
--                    the rule in plain words with the characters involved,
--                    and Whisper and Open icons; a search box narrows it.
--                    The add-on never moves anyone: an officer decides.
--   Rules            the picked guild's ranks, each with three boxes (alts
--                    in this guild, alt offline days, main offline days);
--                    an empty box is no limit. Under them, whether a main
--                    must be in the home guild, with a way to Settings.
-- Every change goes through `actions` (true, or false and why not); the
-- tab is drawn again from what was saved.
local Theme = addon.Theme

local PlacementView = {
    SEGMENTS = {
        { id = "flagged", label = "Breaking a rule" },
        { id = "rules", label = "Rules" },
    },
    FLAGGED_LABEL = "Breaking a rule · %d",
    SEGMENT_WIDTH = 280,
    SEARCH_WIDTH = 240,
    SEARCH_PLACEHOLDER = "Search by alias or character name",
    ROW_HEIGHT = 52,
    SCROLL_STEP = 52,
    VIEWPORT = 440,
    ICON_SIZE = 26,
    -- The list's columns, from the left.
    NAME_WIDTH = 190,
    TAG_WIDTH = 60,
    RANK_WIDTH = 100,
    COLUMNS = { "PLAYER", "GUILD", "RANK", "RULE BROKEN" },
    FOOTER = "%d %s · checked against each guild they're in",
    FOOTER_RIGHT = "An officer picks which character moves or leaves.",
    EMPTY = "Nobody is breaking a placement rule.",
    NO_MATCHES = "No players match.",
    WHISPER_HINT = "Whisper",
    OPEN_HINT = "Open the player",
    -- Rules.
    NO_LIMIT_NOTE = "An empty box means no limit.",
    RULE_COLUMNS = { "ALTS IN THIS GUILD", "ALT OFFLINE, DAYS", "MAIN OFFLINE, DAYS" },
    RULE_FIELDS = { "alts", "altDays", "mainDays" },
    RANK_LABEL = "RANK IN %s",
    RULE_HEIGHT = 36,
    BOX_WIDTH = 90,
    BOX_COLUMN = 150,
    NO_RANKS = "This guild's ranks aren't known yet.",
    HOME = "Main must be in the home guild (%s): %s",
    NO_HOME = "Main must be in the home guild: no home guild is set",
    SETTINGS = "Change in Settings",
    SETTINGS_WIDTH = 130,
    RULES_NOTE = "Checked on the player's highest rank in this guild. Alt offline counts each alt; main offline"
        .. " counts the main.",
}
addon.PlacementView = PlacementView

local View = {}
View.__index = View

local function setShown(frame, shown)
    if shown then
        frame:Show()
    else
        frame:Hide()
    end
end

-- Draws the tab into `parent` with widget factory `ui`. actions:
--   flagged  function(search) -> { rows, count (players) }, rows each
--            { playerId, name, sub, tag, rankText, reason, charactersText,
--            whisper (who a whisper goes to) }, or nil
--   rules    function() -> { guild, ranks ({ { rank, text, alts, altDays,
--            mainDays } }), home (the home guild, or nil), mainInHome },
--            or nil
--   setRule  function(rank, field, value): value nil for no limit
--   onWhisper function(target), onOpen function(playerId), onSettings
--   onError  function(text)
function PlacementView.Create(parent, ui, actions)
    local view = setmetatable({ parent = parent, ui = ui, actions = actions, query = "", segment = "flagged",
        ruleRows = {} }, View)
    view:build()
    return view
end

function View:build()
    local ui, parent, owner = self.ui, self.parent, self
    self.frame = ui:frame("Frame", parent)
    self.frame:SetAllPoints(parent)
    local frame = self.frame
    self.segments = ui:Segmented(frame, PlacementView.SEGMENTS, PlacementView.SEGMENT_WIDTH, function(id)
        owner.segment = id
        owner:Refresh()
    end)
    self.segments:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    self.search = ui:SearchBox(frame, PlacementView.SEARCH_WIDTH, PlacementView.SEARCH_PLACEHOLDER, function(text)
        owner.query = text
        owner:Refresh()
    end)
    self.search:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    self.noLimit = ui:Text(frame, PlacementView.NO_LIMIT_NOTE, "regular", "small", "muted")
    self.noLimit:SetPoint("RIGHT", frame, "RIGHT", 0, 0)
    self.noLimit:SetPoint("TOP", self.segments, "TOP", 0, -8)

    -- Breaking a rule.
    self.flaggedHost = ui:frame("Frame", frame)
    self.flaggedHost:SetPoint("TOPLEFT", self.segments, "BOTTOMLEFT", 0, -Theme.SPACING.m)
    self.flaggedHost:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    local host = self.flaggedHost
    self.columns = {}
    local x = Theme.SPACING.m
    local widths = { PlacementView.NAME_WIDTH, PlacementView.TAG_WIDTH, PlacementView.RANK_WIDTH }
    local index
    for index = 1, #PlacementView.COLUMNS do
        local label = ui:Text(host, PlacementView.COLUMNS[index], "semibold", "small", "muted")
        label:SetPoint("TOPLEFT", host, "TOPLEFT", x, 0)
        self.columns[index] = label
        x = x + (widths[index] or 0) + Theme.SPACING.m
    end
    self.footer = ui:Text(host, "", "regular", "small", "muted")
    self.footer:SetPoint("BOTTOMLEFT", host, "BOTTOMLEFT", 0, 0)
    self.footerRight = ui:Text(host, PlacementView.FOOTER_RIGHT, "regular", "small", "muted")
    self.footerRight:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
    self.list = ui:PooledList(host, {
        height = PlacementView.ROW_HEIGHT,
        gap = Theme.SPACING.xs,
        step = PlacementView.SCROLL_STEP,
        viewport = PlacementView.VIEWPORT,
        build = function(_, rowParent)
            return owner:buildRow(rowParent)
        end,
        fill = function(row, entry)
            owner:fillRow(row, entry)
        end,
    })
    self.list:SetPoint("TOPLEFT", host, "TOPLEFT", 0, -18)
    self.list:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 22)
    self.empty = ui:Text(host, PlacementView.EMPTY, "regular", "body", "muted")
    self.empty:SetPoint("TOPLEFT", self.list, "TOPLEFT", 0, 0)

    -- Rules.
    self.rulesHost = ui:frame("Frame", frame)
    self.rulesHost:SetPoint("TOPLEFT", self.segments, "BOTTOMLEFT", 0, -Theme.SPACING.m)
    self.rulesHost:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    local rules = self.rulesHost
    self.rankColumn = ui:Text(rules, "", "semibold", "small", "muted")
    self.rankColumn:SetPoint("TOPLEFT", rules, "TOPLEFT", Theme.SPACING.m, 0)
    self.ruleColumns = {}
    for index = 1, #PlacementView.RULE_COLUMNS do
        local label = ui:Text(rules, PlacementView.RULE_COLUMNS[index], "semibold", "small", "muted")
        label:SetPoint("TOPRIGHT", rules, "TOPRIGHT",
            -(#PlacementView.RULE_COLUMNS - index) * PlacementView.BOX_COLUMN - Theme.SPACING.m, 0)
        self.ruleColumns[index] = label
    end
    self.noRanks = ui:Text(rules, PlacementView.NO_RANKS, "regular", "body", "muted")
    self.home = ui:Panel(rules, { radius = Theme.RADIUS.button, fill = "surface" })
    self.home:SetHeight(36)
    self.homeText = ui:Text(self.home, "", "regular", "body", "text")
    self.homeText:SetPoint("LEFT", self.home, "LEFT", Theme.SPACING.m, 0)
    self.settings = ui:TextButton(self.home, PlacementView.SETTINGS, PlacementView.SETTINGS_WIDTH, function()
        if owner.actions.onSettings ~= nil then
            owner.actions.onSettings()
        end
    end)
    self.settings:SetPoint("RIGHT", self.home, "RIGHT", -Theme.SPACING.s, 0)
    self.rulesNote = ui:Text(rules, PlacementView.RULES_NOTE, "regular", "small", "muted")
end

-- A flagged player's row: not clickable itself; its icons are.
function View:buildRow(parent)
    local ui, owner = self.ui, self
    local row = ui:frame("Frame", parent)
    ui:Round(row, Theme.RADIUS.card, "surface", "border")
    row.name = ui:Text(row, "", "semibold", "body", "text")
    row.name:SetPoint("TOPLEFT", row, "TOPLEFT", Theme.SPACING.m, -Theme.SPACING.s)
    row.name:SetWidth(PlacementView.NAME_WIDTH)
    row.name:SetJustifyH("LEFT")
    row.sub = ui:Text(row, "", "regular", "small", "muted")
    row.sub:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -2)
    row.sub:SetWidth(PlacementView.NAME_WIDTH)
    row.sub:SetJustifyH("LEFT")
    row.sub:SetWordWrap(false)
    local x = Theme.SPACING.m + PlacementView.NAME_WIDTH + Theme.SPACING.m
    row.tag = ui:Text(row, "", "semibold", "small", "muted")
    row.tag:SetPoint("LEFT", row, "LEFT", x, 0)
    x = x + PlacementView.TAG_WIDTH + Theme.SPACING.m
    row.rank = ui:Text(row, "", "regular", "body", "text")
    row.rank:SetPoint("LEFT", row, "LEFT", x, 0)
    row.rank:SetWidth(PlacementView.RANK_WIDTH)
    row.rank:SetJustifyH("LEFT")
    x = x + PlacementView.RANK_WIDTH + Theme.SPACING.m
    -- Red is for placement flags alone.
    row.dot = row:CreateTexture(nil, "OVERLAY")
    row.dot:SetTexture(Theme.TEXTURES.rounded)
    row.dot:SetVertexColor(Theme.Color("red"))
    row.dot:SetSize(6, 6)
    row.dot:SetPoint("TOPLEFT", row, "TOPLEFT", x, -Theme.SPACING.s - 5)
    row.reason = ui:Text(row, "", "regular", "body", "text")
    row.reason:SetPoint("TOPLEFT", row, "TOPLEFT", x + 12, -Theme.SPACING.s)
    row.reason:SetPoint("RIGHT", row, "RIGHT", -(2 * PlacementView.ICON_SIZE + Theme.SPACING.m), 0)
    row.reason:SetJustifyH("LEFT")
    row.reason:SetWordWrap(false)
    row.characters = ui:Text(row, "", "regular", "small", "muted")
    row.characters:SetPoint("TOPLEFT", row.reason, "BOTTOMLEFT", 0, -2)
    row.characters:SetPoint("RIGHT", row.reason, "RIGHT", 0, 0)
    row.characters:SetJustifyH("LEFT")
    row.characters:SetWordWrap(false)
    row.open = ui:IconButton(row, Theme.TEXTURES.chevron, PlacementView.ICON_SIZE, function()
        if row.entry ~= nil and owner.actions.onOpen ~= nil then
            owner.actions.onOpen(row.entry.playerId)
        end
    end)
    row.open:SetPoint("RIGHT", row, "RIGHT", -Theme.SPACING.s, 0)
    ui:Hint(row.open, PlacementView.OPEN_HINT)
    row.whisper = ui:IconButton(row, Theme.TEXTURES.chat, PlacementView.ICON_SIZE, function()
        if row.entry ~= nil and row.entry.whisper ~= nil and owner.actions.onWhisper ~= nil then
            owner.actions.onWhisper(row.entry.whisper)
        end
    end)
    row.whisper:SetPoint("RIGHT", row.open, "LEFT", -2, 0)
    ui:Hint(row.whisper, PlacementView.WHISPER_HINT)
    return row
end

function View:fillRow(row, entry)
    row.entry = entry
    row.name:SetText(entry.name or "")
    row.sub:SetText(entry.sub or "")
    row.tag:SetText(entry.tag or "")
    row.rank:SetText(entry.rankText or "")
    row.reason:SetText(entry.reason or "")
    row.characters:SetText(entry.charactersText or "")
end

-- A rank's row of three boxes, made on first use.
function View:ruleRow(index)
    local row = self.ruleRows[index]
    if row ~= nil then
        return row
    end
    local ui, owner = self.ui, self
    row = ui:frame("Frame", self.rulesHost)
    row:SetHeight(PlacementView.RULE_HEIGHT)
    row.label = ui:Text(row, "", "semibold", "body", "text")
    row.label:SetPoint("LEFT", row, "LEFT", Theme.SPACING.m, 0)
    row.boxes = {}
    local position
    for position = 1, #PlacementView.RULE_FIELDS do
        local field = PlacementView.RULE_FIELDS[position]
        local box = ui:field(row, PlacementView.BOX_WIDTH)
        box:SetPoint("RIGHT", row, "RIGHT",
            -(#PlacementView.RULE_FIELDS - position) * PlacementView.BOX_COLUMN - Theme.SPACING.m
                - (PlacementView.BOX_COLUMN - PlacementView.BOX_WIDTH), 0)
        box.box:SetJustifyH("RIGHT")
        local function commit()
            -- Untouched since it was last shown: nothing typed, so nothing
            -- to save; it shows the rule as it is now.
            if box:GetValue() == box.shown then
                local now = row.values[field] and tostring(row.values[field]) or ""
                box:SetValue(now)
                box.shown = now
                return
            end
            local text = string.match(box:GetValue(), "^%s*(.-)%s*$")
            local value = nil
            if text ~= "" then
                value = tonumber(text)
                if value == nil then
                    box:SetValue(row.values[field] and tostring(row.values[field]) or "")
                    return
                end
            end
            if value ~= row.values[field] and row.rank ~= nil then
                owner:run(row.rank, field, value)
            end
        end
        box.box:SetScript("OnEnterPressed", function(self)
            self:ClearFocus()
        end)
        box.box:HookScript("OnEditFocusLost", commit)
        box.commit = commit
        row.boxes[field] = box
    end
    self.ruleRows[index] = row
    return row
end

function View:run(rank, field, value)
    local ok, why = true, nil
    if self.actions.setRule ~= nil then
        ok, why = self.actions.setRule(rank, field, value)
    end
    if ok == false and self.actions.onError ~= nil then
        self.actions.onError("The placement rule wasn't changed: " .. tostring(why) .. ".")
    end
    self:Refresh()
end

function View:Show()
    self.frame:Show()
    self:Refresh()
end

function View:Hide()
    self.frame:Hide()
end

-- The number of players breaking a rule, for the tab's label, as last
-- drawn.
function View:Count()
    return self.count or 0
end

-- Draws the segment showing from saved data.
function View:Refresh()
    local flagged = self.segment == "flagged"
    setShown(self.search, flagged)
    setShown(self.noLimit, not flagged)
    setShown(self.flaggedHost, flagged)
    setShown(self.rulesHost, not flagged)
    local result = self.actions.flagged ~= nil and self.actions.flagged(self.query) or nil
    result = result or { rows = {}, count = 0 }
    local total = self.actions.flagged ~= nil and self.query ~= "" and self.actions.flagged("") or result
    self.count = total and total.count or 0
    self.segments.buttons[1].label:SetText(string.format(PlacementView.FLAGGED_LABEL, self.count))
    if flagged then
        self.list:SetRows(result.rows)
        setShown(self.empty, result.rows[1] == nil)
        self.empty:SetText(self.count > 0 and PlacementView.NO_MATCHES or PlacementView.EMPTY)
        self.footer:SetText(string.format(PlacementView.FOOTER, result.count,
            result.count == 1 and "player" or "players"))
        return
    end
    self:drawRules()
end

function View:drawRules()
    local rules = self.actions.rules ~= nil and self.actions.rules() or nil
    rules = rules or { ranks = {} }
    self.rankColumn:SetText(string.format(PlacementView.RANK_LABEL, string.upper(tostring(rules.guild or ""))))
    local ranks = rules.ranks or {}
    local top = 18
    setShown(self.noRanks, ranks[1] == nil)
    self.noRanks:ClearAllPoints()
    self.noRanks:SetPoint("TOPLEFT", self.rulesHost, "TOPLEFT", Theme.SPACING.m, -top)
    if ranks[1] == nil then
        top = top + 24
    end
    local index
    for index = 1, math.max(#ranks, #self.ruleRows) do
        local entry = ranks[index]
        local row = entry ~= nil and self:ruleRow(index) or self.ruleRows[index]
        setShown(row, entry ~= nil)
        if entry ~= nil then
            -- A number being typed for the same guild and rank stays.
            local same = row.rank == entry.rank and row.guild == rules.guild
            row.rank, row.guild = entry.rank, rules.guild
            row.values = { alts = entry.alts, altDays = entry.altDays, mainDays = entry.mainDays }
            row.label:SetText(entry.text)
            local _, field
            for _, field in ipairs(PlacementView.RULE_FIELDS) do
                local box = row.boxes[field]
                local ok, focused = pcall(box.box.HasFocus, box.box)
                if not (same and ok and focused == true) then
                    box.shown = entry[field] and tostring(entry[field]) or ""
                    box:SetValue(box.shown)
                end
            end
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", self.rulesHost, "TOPLEFT", 0, -top)
            row:SetPoint("RIGHT", self.rulesHost, "RIGHT", 0, 0)
            top = top + PlacementView.RULE_HEIGHT
        end
    end
    top = top + Theme.SPACING.m
    if rules.home ~= nil then
        self.homeText:SetText(string.format(PlacementView.HOME, rules.home, rules.mainInHome and "On" or "Off"))
    else
        self.homeText:SetText(PlacementView.NO_HOME)
    end
    self.home:ClearAllPoints()
    self.home:SetPoint("TOPLEFT", self.rulesHost, "TOPLEFT", 0, -top)
    self.home:SetPoint("RIGHT", self.rulesHost, "RIGHT", 0, 0)
    top = top + 36 + Theme.SPACING.s
    self.rulesNote:ClearAllPoints()
    self.rulesNote:SetPoint("TOPLEFT", self.rulesHost, "TOPLEFT", 0, -top)
end
