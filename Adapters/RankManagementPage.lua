local _, addon = ...

-- The officers' Rank management page in the AGF window. Its Due tab lists
-- the players up for a rank (RankUpViewModel.Due) in a pooled list: each
-- row names the player and the rank they'd be promoted to ("→ Member"),
-- says Ready, Match or Due, and lists the characters to promote or what
-- the player is still waiting on. A search box
-- narrows the list; the footer counts Ready, Match, Due and snoozed and
-- says that the promotion itself happens on the guild roster.
--
-- Promotions for picks one rank (or All ranks): the list narrows to the
-- players up for it and becomes a grid, a column per requirement of the
-- rank, each headed by its label. Clicking a header puts the players who
-- meet that requirement first (its label turns green); clicking it again
-- goes back to the usual order. An automated cell says met or missing with the
-- add-on's detail; an officer check is a check box, ticked or unticked at
-- once with no confirm. A check that needs a note asks for it first (Save
-- ticks it, Cancel leaves it unticked), and a ticked one shows its note or
-- who ticked it. Right-clicking a failed automated cell offers Override as
-- met... (with an optional reason), and an overridden one Remove override.
--
-- In the grid a player's name is a button: clicking it narrows the page to
-- the list column and that player's panel, the rank still picked, and the
-- panel's X brings the full grid back.
--
-- Missing picks one requirement of the picked rank (or of any rank): the
-- list keeps the Due players missing it, a chip with an X names it, its
-- column header is highlighted in the grid, and the footer counts them.
--
-- The All players tab (labelled with the player count) lists every player
-- with its status in words (RankUpViewModel.All), the soonest first, and
-- a status filter: All, Snoozed or Not yet.
--
-- Right-clicking a player's row, on Due, All players or the grid, opens a
-- menu headed by the player, where they're online and their status: Whisper
-- and Invite to group (to the online character; offline, Whisper goes to
-- the main and Invite is greyed out), then, for a Due player, Snooze with
-- the rank's snooze length, the same snooze as the panel's.
--
-- The Requirements tab is the requirements editor (RequirementsEditor).
--
-- With 2+ guilds linked, a Guild picker sits at the top right: Due, All
-- players, the grid and Requirements are all the picked guild's, its own
-- ranks and characters. With one guild it's hidden. Linked guilds also get
-- the Placement tab (PlacementView): the players breaking a placement
-- rule, across All guilds (the picker's first choice there) or one, and
-- the picked guild's rules.
--
-- Outside the grid the list is a column on the left, and the selected
-- player (the first row until another is clicked) shows on the right in
-- the shared player panel (PlayerDetailPanel), on its Rank tab: every
-- requirement with its detail and the characters to promote, where an
-- officer ticks, notes, overrides and snoozes without leaving the page.
--
-- It's built when the page is shown (Refresh), and again when the owner
-- says something changed (Update), keeping the list where it's scrolled.
local Theme = addon.Theme

local RankManagementPage = {
    TABS = {
        { id = "due", label = "Due" },
        { id = "all", label = "All players" },
        { id = "requirements", label = "Requirements" },
        { id = "placement", label = "Placement" },
    },
    PLACEMENT_LABEL = "Placement · %d",
    ALL_GUILDS = "All guilds",
    ALL_LABEL = "All players (%d)",
    -- All players' status filter.
    FILTERS = {
        { id = "all", label = "All" },
        { id = "snoozed", label = "Snoozed" },
        { id = "notyet", label = "Not yet" },
    },
    FILTER_WIDTH = 240,
    EMPTY_ALL = "No players in the guild yet.",
    SEARCH_WIDTH = 260,
    -- The list's column beside the player panel, outside the grid.
    LIST_WIDTH = 360,
    DETAIL_EMPTY = "Click a player to see their checklist.",
    -- The panel's X while a grid player is open.
    CLOSE_HINT = "Back to the full grid",
    NAME_HINT = "Click to see their checklist beside the list.",
    PICKER_HINT = "Pick a rank to see everyone due for it in a grid, a column per requirement, and tick checks there.",
    SEARCH_PLACEHOLDER = "Search by alias or character name",
    ROW_HEIGHT = 54,
    STATUS_WIDTH = 70,
    PICKER_WIDTH = 200,
    -- The grid: the player's name and sub line, then a column per
    -- requirement, each a share of GRID_SPACE between its narrowest and
    -- widest.
    NAME_WIDTH = 190,
    GRID_SPACE = 440,
    CELL_MIN = 56,
    CELL_MAX = 110,
    HEADER_HEIGHT = 30,
    SCROLL_STEP = 54,
    VIEWPORT = 480,
    EMPTY = "Nobody is due a promotion right now.",
    NO_MATCHES = "No players match.",
    EMPTY_RANK = "Nobody is up for %s right now.",
    PROMOTE_TO = "Promotions for: ",
    -- The sorted column's header.
    SORTED = "green",
    SORT_HINT = "Click to put the players who meet this first. Click again for the usual order.",
    -- A column with a number (days, level).
    SORT_NUMBER_HINT = "Click to sort highest first, again for lowest first, and once more for the usual order.",
    MISSING = "Missing...",
    MISSING_WIDTH = 100,
    MISSING_CHIP = "Missing: ",
    NO_MISSING = "Nobody due is missing that.",
    -- The filtered requirement's header.
    HIGHLIGHT = "gold",
    -- An automated cell's color, by its state.
    CELL_COLORS = { met = "green", missing = "red", overridden = "gold" },
    OVERRIDE = "Override as met...",
    REMOVE_OVERRIDE = "Remove override",
    -- The most a note or reason holds (PromotionChecks' limit).
    NOTE_LETTERS = 100,
    -- The row menu.
    WHISPER = "Whisper",
    INVITE = "Invite to group",
    SNOOZE = "Snooze",
    ONLINE_AS = "Online as %s",
    OFFLINE = "Offline",
    -- Linked guilds' Guild picker.
    GUILD_LABEL = "Guild: %s",
    GUILD_WIDTH = 200,
    GUILD_HINT = "Each guild has its own ranks and requirements.",
}
addon.RankManagementPage = RankManagementPage

local Page = {}
Page.__index = Page

local function setShown(frame, shown)
    if shown then
        frame:Show()
    else
        frame:Hide()
    end
end

-- Draws the page into `content` with widget factory `ui`. options:
--   model  function(search) -> RankUpViewModel.Due's view, or nil outside
--          a guild
--   onSnooze function(key) -> true, or false and why not: snoozes the
--          player whose profile character is `key`
--   onError function(text): tells the user why something didn't happen
--   targets function() -> RankUpViewModel.Targets' choices, for Promotions for
--   missing function(rank) -> RankUpViewModel.MissingChoices' choices for
--           the picked rank (nil for All ranks), for Missing
--   players function(search, filter) -> RankUpViewModel.All's view, for All
--           players, or nil outside a guild
--   detail  function(playerId, groupedShown) -> PlayerDetailViewModel's
--           view, for the player panel beside the list
--   onWhisper, onInvite function(target); onToggleFriend function(view) ->
--           true, or false and why not; formatDate function(at) -> text:
--           the player panel's buttons and dates
--   onRenameParty function(entry, name), onDeleteParty function(entry):
--           a Grouped party's right-click menu (see PlayerDetailPanel)
--   requirements the Requirements tab's actions (see RequirementsEditor
--           .Create)
--   reach   function(playerId, key) -> { online (the online character to
--           whisper or invite, nil while offline), main (the main's name),
--           snoozeDays (how long a snooze lasts at their rank) }, for the
--           row menu
--   guilds  function() -> the linked guilds' names (ours first) and the
--           picked one, or nil while only one guild is linked
--   onPickGuild function(name): the Guild picker picked guild `name`
--   placement the Placement tab's actions (see PlacementView.Create), with
--           flagged(search, guild) and rules(guild), `guild` the one
--           picked there (nil for All guilds)
--   onTick  function(key, item, ticked, note) -> true, or false and why
--           not: ticks or unticks officer check `item` for the player whose
--           profile character is `key`, with `note` (a check's note, or an
--           override's reason); ticking a failed automated item overrides
--           it, and unticking it takes the override back
-- `model` is called as model(search, rank, missing, sortBy), `rank` the
-- rank promoted to that was picked, or nil for All ranks, `missing` the
-- Missing choice picked, or nil, `sortBy` the id of the grid's sorted
-- column, or nil, and `sortAscending` true when a numeric column sorts
-- lowest first.
function RankManagementPage.Create(content, ui, options)
    local page = setmetatable({ content = content, ui = ui, options = options, query = "", tab = "due",
        filter = "all" }, Page)
    page:build()
    return page
end

function Page:build()
    local ui, content, owner = self.ui, self.content, self
    self.tabs = ui:Tabs(content, RankManagementPage.TABS, function(id)
        owner:showTab(id)
    end)
    self.tabs:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
    self.tabs:SetPoint("RIGHT", content, "RIGHT", 0, 0)
    self.guildPicker = ui:Button(content, "", "secondary", function(button)
        owner:guildMenu(button)
    end)
    self.guildPicker:SetWidth(RankManagementPage.GUILD_WIDTH)
    self.guildPicker:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, 0)
    ui:Hint(self.guildPicker, RankManagementPage.GUILD_HINT)
    self.guildPicker:Hide()
    self.search = ui:SearchBox(content, RankManagementPage.SEARCH_WIDTH, RankManagementPage.SEARCH_PLACEHOLDER,
        function(text)
            owner.query = text
            owner:rebuild(true)
        end)
    self.search:SetPoint("TOPLEFT", self.tabs, "BOTTOMLEFT", 0, -Theme.SPACING.m)
    self.picker = ui:Button(content, "", "secondary", function(button)
        owner:pickerMenu(button)
    end)
    self.picker:SetWidth(RankManagementPage.PICKER_WIDTH)
    self.picker:SetPoint("LEFT", self.search, "RIGHT", Theme.SPACING.m, 0)
    ui:Hint(self.picker, RankManagementPage.PICKER_HINT)
    self.missingPicker = ui:Button(content, RankManagementPage.MISSING, "secondary", function(button)
        owner:missingMenu(button)
    end)
    self.missingPicker:SetWidth(RankManagementPage.MISSING_WIDTH)
    self.missingPicker:SetPoint("LEFT", self.picker, "RIGHT", Theme.SPACING.m, 0)
    self.chip = ui:Chip(content, function()
        owner:filterMissing(nil)
    end)
    self.chip:SetPoint("LEFT", self.missingPicker, "RIGHT", Theme.SPACING.m, 0)
    self.chip:Hide()
    -- All players' status filter, where Promotions for is on Due.
    self.filterBar = ui:Segmented(content, RankManagementPage.FILTERS, RankManagementPage.FILTER_WIDTH,
        function(id)
            owner.filter = id
            owner:rebuild(false)
        end)
    self.filterBar:SetPoint("LEFT", self.search, "RIGHT", Theme.SPACING.m, 0)
    self.filterBar:Hide()
    self.menu = ui:ContextMenu(content)
    self.prompt = ui:TextPrompt(content)
    -- The grid's column labels, over the list while a rank is picked.
    self.header = ui:frame("Frame", content)
    self.header:SetHeight(RankManagementPage.HEADER_HEIGHT)
    self.header:SetPoint("TOPLEFT", self.search, "BOTTOMLEFT", 0, -Theme.SPACING.m)
    self.header:SetPoint("RIGHT", content, "RIGHT", 0, 0)
    self.header.labels = {}
    self.footer = ui:Text(content, "", "regular", "body", "muted")
    self.footer:SetPoint("BOTTOMLEFT", content, "BOTTOMLEFT", 0, 0)
    self.footer:SetPoint("RIGHT", content, "RIGHT", 0, 0)
    self.footer:SetJustifyH("LEFT")
    self.list = ui:PooledList(content, {
        height = RankManagementPage.ROW_HEIGHT,
        gap = Theme.SPACING.xs,
        step = RankManagementPage.SCROLL_STEP,
        viewport = RankManagementPage.VIEWPORT,
        build = function(_, parent)
            return owner:buildRow(parent)
        end,
        fill = function(frame, row)
            owner:fillRow(frame, row)
        end,
    })
    self.empty = ui:Text(content, RankManagementPage.EMPTY, "regular", "body", "muted")
    self:buildDetail()
    -- The Requirements tab, under the tabs.
    self.editorHost = ui:frame("Frame", content)
    self.editorHost:SetPoint("TOPLEFT", self.tabs, "BOTTOMLEFT", 0, -Theme.SPACING.m)
    self.editorHost:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", 0, 0)
    self.editor = addon.RequirementsEditor.Create(self.editorHost, ui, self.options.requirements or {})
    self.editorHost:Hide()
    -- The Placement tab, under the tabs: its guild is All guilds (nil)
    -- until one is picked there.
    self.placementHost = ui:frame("Frame", content)
    self.placementHost:SetPoint("TOPLEFT", self.tabs, "BOTTOMLEFT", 0, -Theme.SPACING.m)
    self.placementHost:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", 0, 0)
    local placement = self.options.placement or {}
    self.placement = addon.PlacementView.Create(self.placementHost, ui, {
        flagged = placement.flagged and function(search)
            return placement.flagged(search, owner.placementGuild)
        end,
        rules = placement.rules and function()
            return placement.rules(owner.placementGuild)
        end,
        setRule = placement.setRule and function(rank, field, value)
            return placement.setRule(owner.placementGuild, rank, field, value)
        end,
        onWhisper = placement.onWhisper,
        onOpen = placement.onOpen,
        onSettings = placement.onSettings,
        onError = placement.onError,
    })
    self.placementHost:Hide()
    self:placeList(false)
    self:labelPicker()
end

-- The player panel beside the list, opening on its Rank tab.
function Page:buildDetail()
    local ui, owner, options = self.ui, self, self.options
    local side = ui:Panel(self.content)
    side:SetPoint("TOPLEFT", self.list, "TOPRIGHT", Theme.SPACING.l, 0)
    side:SetPoint("BOTTOMRIGHT", self.content, "BOTTOMRIGHT", 0, 24)
    self.side = side
    local onRankTick, onRankSnooze = addon.PlayerDetailPanel.RankCallbacks({
        onRankTick = options.onTick,
        onSnooze = options.onSnooze,
        onError = options.onError,
    }, function()
        owner:Update()
    end)
    self.detail = addon.PlayerDetailPanel.Create(ui, side, {
        onRankTick = onRankTick,
        onRankSnooze = onRankSnooze,
        onWhisper = function(target)
            if options.onWhisper ~= nil then
                options.onWhisper(target)
            end
        end,
        onInvite = function(target)
            if options.onInvite ~= nil then
                options.onInvite(target)
            end
        end,
        onToggleFriend = function(view)
            owner:toggleFriend(view)
        end,
        onMoreGrouped = function()
            owner.groupedShown = (owner.groupedShown or addon.LfgHistoryView.PAGE_SIZE)
                + addon.LfgHistoryView.PAGE_SIZE
            owner:showDetail()
        end,
        formatDate = function(at)
            return options.formatDate and options.formatDate(at) or nil
        end,
        onRenameParty = function(entry, name)
            if options.onRenameParty ~= nil then
                options.onRenameParty(entry, name)
            end
            owner:showDetail()
        end,
        onDeleteParty = function(entry)
            if options.onDeleteParty ~= nil then
                options.onDeleteParty(entry)
            end
            owner:showDetail()
        end,
        onClose = function()
            owner:closePlayer()
        end,
        closeHint = RankManagementPage.CLOSE_HINT,
    })
    self.detail:ShowTab("rank")
    self.detail:ShowEmpty(RankManagementPage.DETAIL_EMPTY)
end

-- The panel's star: pins or unpins the player as a Friend.
function Page:toggleFriend(view)
    local ok, why = true, nil
    if self.options.onToggleFriend ~= nil then
        ok, why = self.options.onToggleFriend(view)
    end
    if ok == false and self.options.onError ~= nil then
        self.options.onError("That friend wasn't changed: " .. tostring(why) .. ".")
    end
    self:showDetail()
end

-- A click on a name in the grid: the list column and that player's panel,
-- the picked rank kept.
function Page:openPlayer(playerId)
    if playerId == nil then
        return
    end
    self.focused, self.selected = playerId, playerId
    self:rebuild(true)
end

-- The panel's X: the full grid again.
function Page:closePlayer()
    self.focused = nil
    self:rebuild(true)
end

-- Whether `entry`'s row is drawn in the grid: a rank is picked and no
-- player is open from it.
function Page:inGrid(entry)
    return entry.cells ~= nil and self.focused == nil
end

-- A click on a row: that player in the panel.
function Page:select(playerId)
    if playerId == nil then
        return
    end
    self.selected = playerId
    -- Refills the rows in view, moving the green border.
    self.list.Layout()
    self:showDetail()
end

-- The selected player in the panel, or its empty state.
function Page:showDetail()
    if self.selected ~= self.detailFor then
        self.detailFor, self.groupedShown = self.selected, nil
    end
    local view = nil
    if self.selected ~= nil and self.options.detail ~= nil then
        view = self.options.detail(self.selected, self.groupedShown)
    end
    if view == nil then
        self.detail:ShowEmpty(RankManagementPage.DETAIL_EMPTY)
    else
        self.detail:ShowPlayer(view)
    end
end

-- After the list is built: the selection kept while its player is listed.
-- Gone from the same list (an Update: snoozed, ticked, promoted), the
-- next player below it as the list was, else the one above; otherwise
-- the first row's player. Then the panel beside the list (none beside the
-- grid).
function Page:follow(grid)
    local rows = self.view and self.view.rows or {}
    local listed = {}
    local _, row
    for _, row in ipairs(rows) do
        if row.playerId ~= nil then
            listed[row.playerId] = true
        end
    end
    if not listed[self.selected] and not grid then
        local before, at = self.updating and self.order or {}, nil
        local index
        for index = 1, #before do
            if before[index] == self.selected then
                at = index
            end
        end
        local following = nil
        if at ~= nil then
            for index = at + 1, #before do
                if following == nil and listed[before[index]] then
                    following = before[index]
                end
            end
            for index = at - 1, 1, -1 do
                if following == nil and listed[before[index]] then
                    following = before[index]
                end
            end
        end
        self.selected = following or (rows[1] and rows[1].playerId or nil)
        self.list.Layout()
    end
    -- The list's order, for the next time its selection goes.
    self.order = {}
    for _, row in ipairs(rows) do
        if row.playerId ~= nil then
            table.insert(self.order, row.playerId)
        end
    end
    setShown(self.side, not grid)
    if not grid then
        self.detail:SetClosable(self.focused ~= nil)
        self:showDetail()
    end
end

-- Shows tab `id`: Due's picker and Missing, or All players' filter.
function Page:showTab(id)
    self.tab = id
    self.focused = nil
    local all, placement = id == "all", id == "placement"
    local editing = id == "requirements" or placement
    local due = not all and not editing
    setShown(self.picker, due)
    setShown(self.missingPicker, due)
    setShown(self.chip, due and self.missing ~= nil)
    setShown(self.filterBar, all)
    -- The Requirements tab has none of the lists' parts.
    setShown(self.search, not editing)
    setShown(self.list, not editing)
    setShown(self.footer, not editing)
    setShown(self.editorHost, id == "requirements")
    setShown(self.placementHost, placement)
    self:labelGuild()
    if editing then
        self.header:Hide()
        self.empty:Hide()
        self.side:Hide()
    end
    self:rebuild(false)
end

-- The Placement tab's label, with how many players break a rule (in the
-- guild picked there).
function Page:labelPlacement()
    local placement = self.options.placement
    local count = 0
    if self.tab == "placement" then
        count = self.placement:Count()
    elseif placement ~= nil and placement.flagged ~= nil then
        local result = placement.flagged("", self.placementGuild)
        count = result and result.count or 0
    end
    self.tabs:SetLabel("placement", string.format(RankManagementPage.PLACEMENT_LABEL, count))
end

-- The All players tab's label, with the player count.
function Page:labelAll(count)
    self.tabs:SetLabel("all", string.format(RankManagementPage.ALL_LABEL, count or 0))
end

-- The list under the grid's header, across the page; or under the search,
-- in a column beside the player panel.
function Page:placeList(grid)
    self.list:ClearAllPoints()
    if grid then
        self.list:SetPoint("TOPLEFT", self.header, "BOTTOMLEFT", 0, 0)
        self.list:SetPoint("BOTTOMRIGHT", self.content, "BOTTOMRIGHT", 0, 24)
    else
        self.list:SetPoint("TOPLEFT", self.search, "BOTTOMLEFT", 0, -Theme.SPACING.m)
        self.list:SetPoint("BOTTOMLEFT", self.content, "BOTTOMLEFT", 0, 24)
        self.list:SetWidth(RankManagementPage.LIST_WIDTH)
    end
    self.empty:ClearAllPoints()
    self.empty:SetPoint("TOPLEFT", self.list, "TOPLEFT", 0, 0)
    setShown(self.header, grid)
end

-- "Promotions for: Member", the picked rank by name, or All ranks.
function Page:labelPicker()
    local text, arrow = self.rankText, addon.RankUpViewModel.ARROW
    if text ~= nil and string.sub(text, 1, #arrow) == arrow then
        text = string.sub(text, #arrow + 1)
    end
    self.picker:SetLabel(RankManagementPage.PROMOTE_TO .. (text or addon.RankUpViewModel.ANY_RANK))
end

-- The Guild picker: shown, naming the picked guild, while 2+ guilds are
-- linked, the tabs ending beside it.
function Page:labelGuild()
    local guilds, picked
    if self.options.guilds ~= nil then
        guilds, picked = self.options.guilds()
    end
    -- The guild the lists work on changed under the page (it unlinked,
    -- say): its ranks went with it, so the rank filters start over.
    if picked ~= self.guild then
        if self.guild ~= nil then
            self.rank, self.rankText, self.selected, self.missing = nil, nil, nil, nil
            self.editor.rank = nil
            setShown(self.chip, false)
            self:labelPicker()
        end
        self.guild = picked
    end
    local linked = guilds ~= nil and guilds[2] ~= nil
    setShown(self.guildPicker, linked)
    -- Placement: linked guilds only.
    setShown(self.tabs.tabs[#self.tabs.tabs], linked)
    if not linked and self.tab == "placement" then
        self.tabs:Select("due")
        self:showTab("due")
        return
    end
    if linked then
        if self.tab == "placement" then
            -- A guild unlinked since it was picked: All guilds again
            -- (before the list is built).
            local still = false
            local index
            for index = 1, #guilds do
                still = still or guilds[index] == self.placementGuild
            end
            if not still then
                self.placementGuild = nil
            end
            picked = self.placementGuild or RankManagementPage.ALL_GUILDS
        end
        self.guildPicker:SetLabel(string.format(RankManagementPage.GUILD_LABEL, tostring(picked)))
        self.tabs:SetPoint("RIGHT", self.guildPicker, "LEFT", -Theme.SPACING.m, 0)
    else
        self.tabs:SetPoint("RIGHT", self.content, "RIGHT", 0, 0)
    end
end

-- The Guild picker's menu: each linked guild, after All guilds on the
-- Placement tab. Picking one starts the page over on it: another guild
-- has other ranks.
function Page:guildMenu(anchor)
    local owner, items = self, {}
    local guilds = self.options.guilds ~= nil and self.options.guilds() or {}
    if self.tab == "placement" then
        table.insert(items, { label = RankManagementPage.ALL_GUILDS, onClick = function()
            owner.placementGuild = nil
            owner:labelGuild()
            owner:rebuild(false)
        end })
    end
    local _, name
    for _, name in ipairs(guilds) do
        local picked = name
        table.insert(items, { label = name, onClick = function()
            owner.placementGuild = picked
            if owner.options.onPickGuild ~= nil then
                owner.options.onPickGuild(picked)
            end
            owner.rank, owner.rankText, owner.focused, owner.selected = nil, nil, nil, nil
            owner.sortBy, owner.sortAscending = nil, false
            owner.editor.rank = nil
            owner:labelPicker()
            owner:filterMissing(nil)
            owner:labelGuild()
            local players = owner.options.players ~= nil and owner.options.players("", "all") or nil
            owner:labelAll(players and players.count or 0)
            owner:rebuild(false)
        end })
    end
    self.menu:Open(anchor, items)
end

-- Promotions for's menu: All ranks, then each rank with requirements.
function Page:pickerMenu(anchor)
    local owner, items = self, {}
    local _, target
    for _, target in ipairs(self.options.targets ~= nil and self.options.targets() or {}) do
        local rank, label = target.rank, target.text
        table.insert(items, { label = label, onClick = function()
            owner.rank = rank
            owner.rankText = rank ~= nil and label or nil
            owner.focused = nil
            -- Another rank has other columns.
            owner.sortBy, owner.sortAscending = nil, false
            owner:labelPicker()
            -- A requirement of another rank isn't one this rank can miss.
            if owner.missing ~= nil and rank ~= nil and owner.missing.rank ~= rank then
                owner:filterMissing(nil)
            else
                owner:rebuild(false)
            end
        end })
    end
    self.menu:Open(anchor, items)
end

-- Missing's menu: the requirements the picked rank (or any rank) can miss.
function Page:missingMenu(anchor)
    local owner, items = self, {}
    local _, choice
    for _, choice in ipairs(self.options.missing ~= nil and self.options.missing(self.rank) or {}) do
        local picked = choice
        table.insert(items, { label = choice.text, onClick = function()
            owner:filterMissing(picked)
        end })
    end
    self.menu:Open(anchor, items)
end

-- Filters the list to the players missing `choice`, or clears the filter
-- for nil.
function Page:filterMissing(choice)
    self.missing = choice
    setShown(self.chip, choice ~= nil)
    if choice ~= nil then
        self.chip:SetLabel(RankManagementPage.MISSING_CHIP .. choice.text)
    end
    self:rebuild(false)
end

-- A grid column's width, for `count` columns.
local function cellWidth(count)
    local width = math.floor(RankManagementPage.GRID_SPACE / math.max(count, 1))
    return math.max(RankManagementPage.CELL_MIN, math.min(RankManagementPage.CELL_MAX, width))
end

-- Where column `index` starts on a row, or on the header.
local function cellLeft(index, width)
    return RankManagementPage.NAME_WIDTH + Theme.SPACING.m + (index - 1) * width
end

-- A click on column `id`'s header: the players who meet it first, or the
-- usual order again when it's the sorted one. A column with a number
-- (`numeric`) goes highest first, then lowest first, then the usual order.
function Page:sortColumn(id, numeric)
    if self.sortBy ~= id then
        self.sortBy, self.sortAscending = id, false
    elseif numeric and not self.sortAscending then
        self.sortAscending = true
    else
        self.sortBy, self.sortAscending = nil, false
    end
    self:rebuild(false)
end

-- The header's labels for `columns`, a label per column, each over a
-- button that sorts by it.
function Page:labelColumns(columns)
    local width = cellWidth(#columns)
    local owner = self
    local index
    for index = 1, math.max(#columns, #self.header.labels) do
        local label = self.header.labels[index]
        if label == nil and columns[index] ~= nil then
            local sorter = self.ui:frame("Button", self.header)
            sorter:RegisterForClicks("LeftButtonUp")
            sorter:SetScript("OnClick", function(self)
                if self.column ~= nil then
                    owner:sortColumn(self.column.id, self.column.numeric == true)
                end
            end)
            self.ui:Hint(sorter, RankManagementPage.SORT_HINT)
            label = self.ui:Text(sorter, "", "semibold", "small", "label")
            label:SetJustifyH("LEFT")
            label:SetJustifyV("BOTTOM")
            label:SetWordWrap(true)
            label:SetAllPoints(sorter)
            label.sorter = sorter
            self.header.labels[index] = label
        end
        if label ~= nil then
            local column = columns[index]
            setShown(label.sorter, column ~= nil)
            setShown(label, column ~= nil)
            label.sorter.column = column
            if column ~= nil then
                local sorter = label.sorter
                sorter.hint = column.numeric and RankManagementPage.SORT_NUMBER_HINT or RankManagementPage.SORT_HINT
                sorter:ClearAllPoints()
                sorter:SetPoint("BOTTOMLEFT", self.header, "BOTTOMLEFT", cellLeft(index, width), Theme.SPACING.xs)
                sorter:SetWidth(width - Theme.SPACING.s)
                sorter:SetHeight(RankManagementPage.HEADER_HEIGHT - Theme.SPACING.xs)
                label:SetText(column.label)
                local missing = self.missing
                label.highlighted = missing ~= nil and missing.rank == self.rank and missing.id == column.id
                label.sorted = self.sortBy == column.id
                local color = "label"
                if label.sorted then
                    color = RankManagementPage.SORTED
                elseif label.highlighted then
                    color = RankManagementPage.HIGHLIGHT
                end
                label:SetTextColor(Theme.Color(color))
            end
        end
    end
end

-- A player's row: the name and the rank promoted to, Ready or Due on the
-- right, and under them the characters to promote or what's missing. A
-- click shows the player in the panel beside the list.
function Page:buildRow(parent)
    local ui, owner = self.ui, self
    local row = ui:frame("Button", parent)
    ui:Round(row, Theme.RADIUS.card, "surface", "border")
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row:SetScript("OnClick", function(_, button)
        if row.entry == nil then
            return
        end
        if button == "RightButton" then
            owner:playerMenu(row, row.entry)
        elseif not owner:inGrid(row.entry) then
            owner:select(row.entry.playerId)
        end
    end)
    row:SetScript("OnEnter", function(self)
        if self.entry ~= nil and not owner:inGrid(self.entry) then
            self:SetFill("hover")
        end
    end)
    row:SetScript("OnLeave", function(self)
        self:SetFill("surface")
    end)
    row.name = ui:Text(row, "", "semibold", "body", "text")
    row.name:SetPoint("TOPLEFT", row, "TOPLEFT", Theme.SPACING.m, -Theme.SPACING.s)
    row.name:SetJustifyH("LEFT")
    row.sub = ui:Text(row, "", "regular", "small", "muted")
    row.sub:SetJustifyH("LEFT")
    row.sub:SetWordWrap(false)
    row.status = ui:Text(row, "", "semibold", "body", "text")
    row.status:SetPoint("RIGHT", row, "RIGHT", -Theme.SPACING.m, 0)
    row.status:SetWidth(RankManagementPage.STATUS_WIDTH)
    row.status:SetJustifyH("RIGHT")
    -- In the grid, the name's column opens the player.
    row.nameButton = ui:frame("Button", row)
    row.nameButton:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
    row.nameButton:SetSize(RankManagementPage.NAME_WIDTH, RankManagementPage.ROW_HEIGHT)
    row.nameButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.nameButton:SetScript("OnClick", function(_, button)
        if row.entry == nil then
            return
        end
        if button == "RightButton" then
            owner:playerMenu(row, row.entry)
        elseif owner:inGrid(row.entry) then
            owner:openPlayer(row.entry.playerId)
        end
    end)
    ui:Hint(row.nameButton, RankManagementPage.NAME_HINT)
    row.nameButton:HookScript("OnEnter", function()
        row:SetFill("hover")
    end)
    row.nameButton:HookScript("OnLeave", function()
        row:SetFill("surface")
    end)
    row.nameButton:Hide()
    row.cells = {}
    return row
end

-- What a row's status says in its menu's header: "Due → Member" on Due,
-- or All players' status in words.
local function statusWords(entry)
    if entry.statusText ~= nil then
        return entry.statusText
    end
    if entry.status == nil or entry.status == addon.RankUpViewModel.NONE then
        return nil
    end
    return entry.status .. (entry.rankText and (" " .. entry.rankText) or "")
end

-- A row's right-click menu, under `anchor`: Whisper, Invite to group, and
-- Snooze for a Due player, headed by the player, where they're online and
-- their status.
function Page:playerMenu(anchor, entry)
    local options, owner = self.options, self
    local reach = options.reach ~= nil and options.reach(entry.playerId, entry.key) or {}
    local online = reach.online
    local whisper = online or reach.main
    local where = online and string.format(RankManagementPage.ONLINE_AS, online) or RankManagementPage.OFFLINE
    local status = statusWords(entry)
    local items = {
        { label = RankManagementPage.WHISPER, disabled = whisper == nil, onClick = function()
            if options.onWhisper ~= nil then
                options.onWhisper(whisper)
            end
        end },
        { label = RankManagementPage.INVITE, disabled = online == nil, onClick = function()
            if options.onInvite ~= nil then
                options.onInvite(online)
            end
        end },
    }
    if entry.status == addon.RankUpViewModel.DUE and entry.key ~= nil and options.onSnooze ~= nil then
        local days = reach.snoozeDays
        table.insert(items, { divider = true })
        table.insert(items, { label = RankManagementPage.SNOOZE,
            detail = type(days) == "number" and (days .. (days == 1 and " day" or " days")) or nil,
            onClick = function()
                owner:snooze(entry)
            end })
    end
    self.menu:Open(anchor, items, entry.name, where .. (status and (" · " .. status) or ""))
end

-- The menu's Snooze: the same snooze as the panel's, then the list again.
function Page:snooze(entry)
    local ok, why = self.options.onSnooze(entry.key)
    if ok == false and self.options.onError ~= nil then
        self.options.onError(entry.name .. " wasn't snoozed: " .. tostring(why) .. ".")
    end
    self:Update()
end

-- Cell `index` of `row`, built the first time: a check box for an officer
-- check, a line of text for an automated one.
function Page:cellOf(row, index)
    if row.cells[index] ~= nil then
        return row.cells[index]
    end
    local ui, owner = self.ui, self
    -- A button, for an automated cell's right-click menu.
    local cell = ui:frame("Button", row)
    cell:SetHeight(RankManagementPage.ROW_HEIGHT)
    cell:RegisterForClicks("RightButtonUp")
    cell:SetScript("OnClick", function(_, button)
        if button == "RightButton" and row.entry ~= nil and cell.column ~= nil then
            owner:cellMenu(cell, row.entry, cell.column, cell.value)
        end
    end)
    cell.box = ui:CheckBox(cell, function(wanted)
        if row.entry ~= nil and cell.column ~= nil then
            owner:check(row.entry, cell.column, cell.value, wanted)
        end
    end)
    cell.box:SetPoint("LEFT", cell, "LEFT", 0, 0)
    cell.text = ui:Text(cell, "", "regular", "small", "text")
    cell.text:SetPoint("RIGHT", cell, "RIGHT", -Theme.SPACING.xs, 0)
    cell.text:SetJustifyH("LEFT")
    cell.text:SetWordWrap(false)
    row.cells[index] = cell
    return cell
end

-- A click on a check box: unticking, or ticking a check without a note,
-- saves at once; ticking one that needs a note asks for the note first.
function Page:check(entry, column, value, wanted)
    if not wanted or value == nil or not value.needsNote then
        self:tick(entry, column, wanted, nil, wanted and "ticked" or "unticked")
        return
    end
    local owner = self
    self.prompt:Open({
        title = column.label .. " for " .. entry.name,
        maxLetters = RankManagementPage.NOTE_LETTERS,
        onSave = function(note)
            owner:tick(entry, column, true, note, "ticked")
        end,
    })
end

-- An automated cell's right-click menu: Override as met... when it's
-- missing, Remove override when an override meets it.
function Page:cellMenu(anchor, entry, column, value)
    if value == nil or value.check then
        return
    end
    local owner, items = self, {}
    if value.state == addon.RankUpViewModel.MISSING then
        table.insert(items, { label = RankManagementPage.OVERRIDE, onClick = function()
            owner.prompt:Open({
                title = "Override " .. column.label .. " for " .. entry.name .. " (reason optional)",
                maxLetters = RankManagementPage.NOTE_LETTERS,
                onSave = function(reason)
                    owner:tick(entry, column, true, reason, "overridden")
                end,
            })
        end })
    elseif value.state == addon.RankUpViewModel.OVERRIDDEN then
        table.insert(items, { label = RankManagementPage.REMOVE_OVERRIDE, onClick = function()
            owner:tick(entry, column, false, nil, "un-overridden")
        end })
    end
    if items[1] ~= nil then
        self.menu:Open(anchor, items, entry.name)
    end
end

-- Ticks or unticks `column` for `entry`'s player, at once; `done` says
-- what didn't happen when it's refused ("ticked").
function Page:tick(entry, column, wanted, note, done)
    local ok, why = true, nil
    if self.options.onTick ~= nil then
        ok, why = self.options.onTick(entry.key, column.id, wanted, note)
    end
    if ok == false and self.options.onError ~= nil then
        self.options.onError(entry.name .. "'s " .. column.label .. " wasn't " .. done .. ": " .. tostring(why) .. ".")
    end
    self:Update()
end

-- The grid's cells on `frame` for `entry` (none outside the grid).
function Page:fillCells(frame, entry)
    local columns = self.view and self.view.columns or {}
    local cells = self:inGrid(entry) and entry.cells or {}
    local width = cellWidth(#columns)
    local index
    for index = 1, math.max(#cells, #frame.cells) do
        local value = cells[index]
        local cell = value ~= nil and self:cellOf(frame, index) or frame.cells[index]
        setShown(cell, value ~= nil)
        if value ~= nil then
            cell.column = columns[index]
            cell.value = value
            cell:ClearAllPoints()
            cell:SetPoint("TOPLEFT", frame, "TOPLEFT", cellLeft(index, width), 0)
            cell:SetWidth(width)
            setShown(cell.box, value.check)
            cell.text:ClearAllPoints()
            cell.text:SetPoint("RIGHT", cell, "RIGHT", -Theme.SPACING.xs, 0)
            cell.text:SetText(value.text or "")
            if value.check then
                -- A ticked check's note, or who ticked it, after the box.
                cell.text:SetPoint("LEFT", cell.box, "RIGHT", Theme.SPACING.xs, 0)
                cell.box:SetChecked(value.checked)
                cell.color = "muted"
            else
                cell.text:SetPoint("LEFT", cell, "LEFT", 0, 0)
                cell.color = RankManagementPage.CELL_COLORS[value.state] or "text"
            end
            cell.text:SetTextColor(Theme.Color(cell.color))
        end
    end
end

function Page:fillRow(frame, entry)
    frame.entry = entry
    local grid = self:inGrid(entry)
    setShown(frame.nameButton, grid and entry.playerId ~= nil)
    frame.selected = not grid and entry.playerId ~= nil and entry.playerId == self.selected
    frame:SetBorder(frame.selected and "green" or "border")
    -- In the grid, the name and sub line keep to their column; outside it
    -- they stop short of the status, so a long alias is cut there.
    frame.name:ClearAllPoints()
    frame.name:SetPoint("TOPLEFT", frame, "TOPLEFT", Theme.SPACING.m, -Theme.SPACING.s)
    frame.sub:ClearAllPoints()
    frame.sub:SetPoint("TOPLEFT", frame.name, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    if grid then
        frame.sub:SetWidth(RankManagementPage.NAME_WIDTH - Theme.SPACING.m)
        frame.name:SetWidth(RankManagementPage.NAME_WIDTH - Theme.SPACING.m)
    else
        local room = -RankManagementPage.STATUS_WIDTH - 2 * Theme.SPACING.m
        frame.sub:SetPoint("RIGHT", frame, "RIGHT", room, 0)
        frame.name:SetPoint("RIGHT", frame, "RIGHT", room, 0)
    end
    frame.name:SetWordWrap(false)
    self:fillCells(frame, entry)
    local RankUpViewModel = addon.RankUpViewModel
    frame.name:SetText(entry.name .. (entry.rankText and ("  |cff9d9d9d" .. entry.rankText .. "|r") or ""))
    frame.status:SetText(entry.status == RankUpViewModel.NONE and "" or entry.status)
    local due = entry.status == RankUpViewModel.DUE
    local color = "text"
    if entry.status == RankUpViewModel.READY then
        color = "green"
    elseif due then
        color = "gold"
    elseif entry.status == RankUpViewModel.SNOOZED or entry.status == RankUpViewModel.NOT_YET then
        color = "muted"
    end
    frame.status:SetTextColor(Theme.Color(color))
    if entry.statusText ~= nil then
        -- An All players row: its status in words, past what the column holds.
        local said = entry.status == RankUpViewModel.SNOOZED or entry.status == RankUpViewModel.NOT_YET
            or entry.status == RankUpViewModel.NONE
        frame.sub:SetText(said and entry.statusText or "")
    elseif due then
        frame.sub:SetText("Waiting on: " .. (entry.waitingText or ""))
    else
        frame.sub:SetText("Promote: " .. (entry.promoteText or ""))
    end
end

-- The list again from the rules engine; `keepPlace` leaves it scrolled
-- where it is, else it starts at the top.
function Page:rebuild(keepPlace)
    if self.tab == "requirements" then
        self.editor:Refresh()
        return
    end
    if self.tab == "placement" then
        self.placement:Refresh()
        self:labelPlacement()
        return
    end
    if self.tab == "all" then
        self:rebuildAll(keepPlace)
        return
    end
    self.view = self.options.model(self.query, self.rank, self.missing, self.sortBy, self.sortAscending)
        or { rows = {}, count = 0, footer = "" }
    local grid = self.view.columns ~= nil and self.focused == nil
    self:placeList(grid)
    self:labelColumns(grid and self.view.columns or {})
    if not keepPlace then
        self.list:ScrollTo(0)
    end
    self.list:SetRows(self.view.rows)
    self.footer:SetText(self.view.footer or "")
    local empty = RankManagementPage.EMPTY
    if self.missing ~= nil then
        empty = RankManagementPage.NO_MISSING
    elseif self.query ~= "" and self.view.count > 0 then
        empty = RankManagementPage.NO_MATCHES
    elseif self.rankText ~= nil then
        empty = string.format(RankManagementPage.EMPTY_RANK, self.rankText)
    end
    self.empty:SetText(empty)
    setShown(self.empty, self.view.rows[1] == nil)
    self:follow(grid)
end

-- All players again, filtered and searched.
function Page:rebuildAll(keepPlace)
    local players = self.options.players
    self.view = players ~= nil and players(self.query, self.filter) or nil
    self.view = self.view or { rows = {}, count = 0, snoozed = 0, notYet = 0 }
    self:placeList(false)
    self:labelColumns({})
    if not keepPlace then
        self.list:ScrollTo(0)
    end
    self.list:SetRows(self.view.rows)
    self:labelAll(self.view.count)
    self.footer:SetText(self.view.count .. (self.view.count == 1 and " player" or " players") .. " · "
        .. (self.view.snoozed or 0) .. " snoozed · " .. (self.view.notYet or 0) .. " not yet")
    local empty = RankManagementPage.EMPTY_ALL
    if self.view.count > 0 then
        empty = RankManagementPage.NO_MATCHES
    end
    self.empty:SetText(empty)
    setShown(self.empty, self.view.rows[1] == nil)
    self:follow(false)
end

-- Builds the page again, from the top, on Due.
function Page:Refresh()
    self.tabs:Select("due")
    self.focused = nil
    self:labelGuild()
    local players = self.options.players ~= nil and self.options.players("", "all") or nil
    self:labelAll(players and players.count or 0)
    self:labelPlacement()
    self:showTab("due")
end

-- Something changed (a tick, a scan): the list again, in its place, and
-- All players' count (its own list keeps it on that tab).
function Page:Update()
    self:labelGuild()
    if self.tab ~= "placement" then
        self:labelPlacement()
    end
    if self.tab ~= "all" and self.options.players ~= nil then
        local players = self.options.players("", "all")
        self:labelAll(players and players.count or 0)
    end
    -- The same list changed: a selected player who left it gives way to
    -- the next in line (see follow).
    self.updating = true
    self:rebuild(true)
    self.updating = false
end

-- The selected player's id, or nil.
function Page:Selected()
    return self.selected
end

-- The rows showing, for the owner.
function Page:Rows()
    return self.view and self.view.rows or {}
end
