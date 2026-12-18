local _, addon = ...

-- The Roster page in the AGF window. Across the top, the guild's player
-- and online counts and when it last synced, with Rescan on the right.
-- Under that, the left column has a search box, Sort and Rank buttons that
-- open menus of their choices, and an Online only switch; under them it
-- lists one player card per player (RosterListModel), in a pooled list:
-- only the cards in view have frames, so hundreds of players scroll
-- smoothly. The cards are the Friends page's (PlayerCards).
--
-- The right side shows the selected player in the shared player detail
-- panel (PlayerDetailPanel), with the Friend star and a ⋯ menu.
--
-- Right-clicking a player card, or a character card in the panel's
-- Characters tab, opens the old roster's organizing actions for it
-- (RosterController's entries, so a member only gets what they may do to
-- their own player); the panel's ⋯ button has the player-wide ones. Link as
-- alt of..., Merge into player... and the Characters tab's Add alt... open
-- a picker popup over the dimmed page: a title, a prompt, a search box,
-- the candidates, a footnote and Cancel. Set alias..., Set Discord...
-- and the Bio tab's Edit ask for the text in a small prompt.
--
-- Officers get tabs across the top: Members (all of the above), Departed
-- (a table of the characters that left the guild, each with Purge, and
-- Purge all departed, which asks first) and Review (board D3: the Discord
-- bridge's merge offers, each with Different people and Merge X into Y).
-- Members get no tabs.
--
-- It's built when the page is shown (Refresh). When the roster changes on
-- its own (Update), the cards show what's new but keep their order and the
-- list its place, so it doesn't jump while it's being scrolled; a sort,
-- filter or search change sorts it again.
local Theme = addon.Theme
local DOT = " · "

local function setShown(frame, shown)
    if shown then
        frame:Show()
    else
        frame:Hide()
    end
end

local RosterPage = {
    COLUMN_WIDTH = 260,
    HEADER_HEIGHT = 28,
    RESCAN_WIDTH = 90,
    SECTION_HEIGHT = 24,
    -- A card and the gap under it.
    CARD_HEIGHT = addon.PlayerCards.SMALL_HEIGHT + Theme.SPACING.xs,
    SCROLL_STEP = 48,
    SEARCH_PLACEHOLDER = "Search players",
    ANY_RANK = "Any rank",
    -- Linked guilds: the Guild filter's choices.
    ALL_GUILDS = "All guilds",
    FORMER = "Former",
    ONLINE_ONLY = "Online only",
    -- The column's height to lay out for until the frame can say.
    VIEWPORT = 560,
    EMPTY = "No guildmates to show yet. The roster fills in once it's scanned.",
    PICKER_ROW_HEIGHT = 44,
    PICKER_WIDTH = 360,
    -- The ⋯ menu's item for a main nobody has declared yet.
    DECLARE = "Declare as main",
    -- The player panel behind an open picker.
    DIMMED_ALPHA = 0.45,
    PICKER_SEARCH = "Search by alias, character or Discord",
    -- An officer setting a Discord ID another player already has.
    DISCORD_TAKEN = "Discord ID Already Used",
    -- The Set Discord... popup's boxes (board D2): each one's name and the
    -- small grey note under it, for an officer and for a member's own.
    DISCORD_ALIAS = "Discord alias",
    DISCORD_ALIAS_NOTE = "Their nickname on our Discord server. Leave empty to clear.",
    DISCORD_ALIAS_OWN_NOTE = "Your nickname on our Discord server. Leave empty to clear.",
    DISCORD_ID = "Discord ID (officers)",
    DISCORD_ID_NOTE = "Their real Discord name, the one you can @. Unique: one player only. Leave empty to clear.",
    DISCORD_ID_MEMBER_NOTE = "Only officers set the Discord ID. Ask one in Discord.",
    -- Under a Discord ID the Discord bridge set: it can't be typed over.
    DISCORD_ID_LOCKED_NOTE = "Set by the Discord bridge. It updates itself if their Discord name changes.",
    NO_MATCHES = "No players match.",
    -- The picker's modes: its title, prompt (given the name it's
    -- for), search placeholder, the list's label, what it says when
    -- nothing matches, and its footnote.
    PICKER_MODES = {
        link = { title = "Link as alt of", search = "Search by alias, character or Discord", label = "Players",
            empty = "No players match.",
            footnote = "Matches aliases, every character's name, Discord aliases and Discord IDs.",
            prompt = function(name)
                return "Link " .. name .. " as an alt of:"
            end },
        merge = { title = "Merge into player", search = "Search by alias, character or Discord", label = "Players",
            empty = "No players match.",
            footnote = "Matches aliases, every character's name, Discord aliases and Discord IDs. The whole player "
                .. "joins the one you pick.",
            prompt = function(name)
                return "Merge " .. name .. " into player:"
            end },
        addAlt = { title = "Add alt", search = "Search characters", label = "Characters on their own",
            empty = "No characters on their own match.",
            footnote = "Only characters that aren't part of a player yet are listed. To move an alt between "
                .. "players, right-click it and use Link as alt of...",
            prompt = function(name)
                return "Add a character to " .. name .. "'s player:"
            end },
    },
    ALIAS_LETTERS = 48,
    -- Under the title of the boxes for an alias, Discord, location or bio.
    EMPTY_CLEARS = "Leave empty to clear.",
    TABS = {
        { id = "members", label = "Members" },
        { id = "departed", label = "Departed" },
        { id = "review", label = "Review" },
    },
    TABS_HEIGHT = 28,
    -- A merge offer on the Review tab: its head, two lines of body, when it
    -- was seen and its buttons.
    REVIEW_ROW_HEIGHT = 128,
    REVIEW_BUTTON_WIDTH = 120,
    REVIEW_HEADING = "From the Discord bridge",
    NO_REVIEWS = "Nothing to review. The Discord bridge's merge offers show here.",
    -- The split question's choice for the character split off.
    OWN_PLAYER = "becomes its own player",
    SPLIT_OFFICERS_TITLE = "Ask an Officer",
    DEPARTED_ROW_HEIGHT = 54,
    PURGE_WIDTH = 80,
    PURGE_ALL_WIDTH = 160,
    NO_DEPARTED = "Nobody has left the guild.",
    WHOLE_PLAYER_LEFT = "The whole player left",
}
addon.RosterPage = RosterPage

local Page = {}
Page.__index = Page

-- Draws the page into `content` with widget factory `ui`. options:
--   model     function(selected, filters) -> RosterListModel.Build's view,
--             or nil outside a guild; filters is { search, sort, rank,
--             onlineOnly }, as Build takes them
--   detail    function(playerId, groupedShown) -> PlayerDetailViewModel
--             .Build's view (showing `groupedShown` Grouped parties, nil for
--             the first page), or nil when the player is gone
--   formatDate function(at) -> text, for the Grouped tab
--   onRenameParty function(entry, name), onDeleteParty function(entry):
--             a Grouped party's right-click menu (see PlayerDetailPanel)
--   onWhisper function(target): whispers that character
--   onInvite  function(target): invites that character
--   onToggleFriend function(view) -> true, or false and why not: the star
--             button, pinning or unpinning the panel's player
--   onRescan  function(): rescans the guild roster
--   countsTooltip function() -> lines: what hovering the counts shows (the
--             guild's size, as RosterViewModel.CountsTooltip words it)
--   isOfficer function() -> whether the user is an officer, who gets the tabs
--   departed  function() -> RosterListModel.Departed's rows
--   onPurge   function(key): purges one departed character
--   onPurgeAll function(): purges every departed character
--   reviews   function() -> the Review tab's merge offers, each { subject,
--             head, body, seen, action } (see DiscordSightings:OfferText)
--   onMergeOffer function(review): merges the offer's players
--   onSeparate function(review): "Different people" for the offer
--   discordSplit function(key) -> what splitting `key` off asks, when the
--             Discord bridge anchored a member to its player: { discordId,
--             playerName, playerSub (its other characters) }; nil asks
--             nothing
--   onError   function(text): tells the user why something didn't happen
--   onRankTick, onSnooze  the panel's Rank tab (see
--             PlayerDetailPanel.RankCallbacks)
--   onOpenGuildLog function(search): opens the Guild Log page searched
--             for `search` (the panel's Log tab, for officers)
-- and, for organizing players (RosterController's calls, by character key):
--   menuFor   function(target) -> { { text, action, key } }: the right-click
--             entries for { kind = "player", id } or { kind = "character",
--             key }; action is "alias", "view", "setMain", "makeMain" or
--             "detach"
--   canEdit   function(key) -> whether the user may change key's player
--   playerOf  function(key) -> key's player id
--   aliasOf   function(key) -> the alias to start Set alias... with
--   searchPlayers function(key, query) -> { { id, label, matched } }: the
--             players `key` may be linked to
--   discordOwner function(key, text) -> { id, label } of the other player
--             that already has Discord ID `text`, or nil
--   onMergeInto function(key, playerId): merges `key`'s whole player into
--             `playerId` (officers)
--   onSetAlias, onSetDiscord (the Discord ID), onSetMain(key, playerId),
--   onMakeMain(key), onDetach(key, keep) (`keep`, after the split question:
--   "player" or "character", the side keeping the Discord identity),
--   onSetProfileText(key, field, text)
--   (the Discord alias, location or bio), onDeclare(key)
function RosterPage.Create(content, ui, options)
    local page = setmetatable({ content = content, ui = ui, options = options, query = "",
        sort = addon.RosterListModel.SORTS[1].id, onlineOnly = false }, Page)
    page:build()
    return page
end

-- Building ------------------------------------------------------------------

function Page:build()
    local ui = self.ui
    local owner = self
    self:buildTabs()
    -- The Members tab: everything but the officers' other tabs.
    local content = ui:frame("Frame", self.content)
    self.membersBody = content
    self.counts = ui:Text(content, "", "regular", "body", "muted")
    self.counts:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -6)
    -- Hovering the counts shows the guild's size in full: characters,
    -- alts, who's active.
    self.countsHover = ui:frame("Frame", content)
    self.countsHover:SetPoint("TOPLEFT", self.counts, "TOPLEFT", 0, 0)
    self.countsHover:SetPoint("BOTTOMRIGHT", self.counts, "BOTTOMRIGHT", 0, 0)
    self.countsHover:EnableMouse(true)
    self.countsHover:SetScript("OnEnter", function(frame)
        owner:showCountsTooltip(frame)
    end)
    self.countsHover:SetScript("OnLeave", function()
        local tooltip = ui.environment.GameTooltip
        if type(tooltip) == "table" then
            tooltip:Hide()
        end
    end)
    self.rescan = ui:Button(content, "Rescan", "secondary", function()
        if owner.options.onRescan ~= nil then
            owner.options.onRescan()
        end
    end)
    self.rescan:SetWidth(RosterPage.RESCAN_WIDTH)
    self.rescan:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, 0)

    local column = ui:frame("Frame", content)
    column:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -RosterPage.HEADER_HEIGHT - Theme.SPACING.m)
    column:SetPoint("BOTTOMLEFT", content, "BOTTOMLEFT", 0, 0)
    column:SetWidth(RosterPage.COLUMN_WIDTH)
    self.column = column
    local bottom = self:buildControls(column)
    self.list = ui:PooledList(column, {
        height = function(row)
            return row.kind == "section" and RosterPage.SECTION_HEIGHT or RosterPage.CARD_HEIGHT
        end,
        gap = Theme.SPACING.xs,
        step = RosterPage.SCROLL_STEP,
        viewport = RosterPage.VIEWPORT,
        build = function(kind, parent)
            return owner:buildRow(kind, parent)
        end,
        fill = function(frame, row)
            owner:fillRow(frame, row)
        end,
    })
    self.list:SetPoint("TOPLEFT", bottom, "BOTTOMLEFT", 0, -Theme.SPACING.m)
    self.list:SetPoint("BOTTOMRIGHT", column, "BOTTOMRIGHT", 0, 0)
    self.menu = ui:ContextMenu(content)
    self.prompt = ui:TextPrompt(content)
    self.confirm = ui:ConfirmPrompt(content)

    local side = ui:Panel(content)
    side:SetPoint("TOPLEFT", column, "TOPRIGHT", Theme.SPACING.l, 0)
    side:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", 0, 0)
    self.side = side
    local onRankTick, onRankSnooze = addon.PlayerDetailPanel.RankCallbacks(self.options, function()
        owner:showDetail()
    end)
    self.detail = addon.PlayerDetailPanel.Create(ui, side, {
        onRankTick = onRankTick,
        onRankSnooze = onRankSnooze,
        onWhisper = function(target)
            if owner.options.onWhisper ~= nil then
                owner.options.onWhisper(target)
            end
        end,
        onInvite = function(target)
            if owner.options.onInvite ~= nil then
                owner.options.onInvite(target)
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
            return owner.options.formatDate and owner.options.formatDate(at) or nil
        end,
        onCharacterMenu = function(card, character)
            owner:openMenu(card, { kind = "character", key = character.key }, character.name)
        end,
        onActions = function(button, view)
            owner:actionsMenu(button, view)
        end,
        onEditProfile = function(field, view)
            owner:editProfile(field, view)
        end,
        onAddAlt = function(view)
            owner:OpenAddAlt(view)
        end,
        onRoleToggle = function(role, on, _, key)
            owner:call("onRoleToggle", role, on, key)
            owner:showDetail()
        end,
        -- Your other characters on this computer: linked to this player, or
        -- not suggested again.
        onAdoptOwn = function(key, view)
            owner:call("onSetMain", key, view.playerId)
            owner:changed()
        end,
        onRenameParty = function(entry, name)
            owner:call("onRenameParty", entry, name)
            owner:showDetail()
        end,
        onDeleteParty = function(entry)
            owner:call("onDeleteParty", entry)
            owner:showDetail()
        end,
        onDismissOwn = function(key)
            owner:call("onDismissOwn", key)
            owner:showDetail()
        end,
        -- Waiting for an officer: Undo takes the request back.
        onUndoRequest = function(item)
            owner:call("onUndoRequest", item)
            owner:Refresh()
        end,
        -- The Log tab's Guild Log: a name opens its player here, and Open
        -- in Guild Log opens the page searched for this player.
        onOpenPlayer = function(playerId)
            owner:Focus(playerId)
        end,
        onOpenGuildLog = function(search)
            owner:call("onOpenGuildLog", search)
        end,
    })
    self:buildPicker(content)
end

-- The picker for Link as alt of..., Merge into player... and Add alt...: a
-- popup centred over the page, which it dims while it's open. A title with
-- an X, a prompt, the search box, a label over the candidates, a scrolling
-- list, a footnote and Cancel. A click anywhere else on the page closes it.
function Page:buildPicker(content)
    local ui, pad = self.ui, Theme.SPACING.l
    local owner = self
    -- Under the popup and over everything else in the window, the panel's
    -- cards included.
    local catcher = ui:frame("Button", content)
    catcher:SetAllPoints(content)
    catcher:SetFrameStrata("DIALOG")
    catcher:RegisterForClicks("AnyDown")
    catcher:SetScript("OnClick", function()
        owner:ClosePicker()
    end)
    catcher:Hide()
    local picker = ui:Panel(content, { fill = "raised", border = "green" })
    picker:SetPoint("TOP", content, "TOP", 0, -pad)
    picker:SetPoint("BOTTOM", content, "BOTTOM", 0, pad)
    picker:SetWidth(RosterPage.PICKER_WIDTH)
    picker:SetFrameStrata("DIALOG")
    picker:SetFrameLevel((catcher:GetFrameLevel() or 1) + 10)
    picker:EnableMouse(true)
    picker.catcher = catcher
    picker.title = ui:Text(picker, "", "semibold", "title", "text")
    picker.title:SetPoint("TOPLEFT", picker, "TOPLEFT", pad, -pad)
    picker.close = ui:IconButton(picker, Theme.TEXTURES.close, 20, function()
        owner:ClosePicker()
    end)
    picker.close:SetPoint("TOPRIGHT", picker, "TOPRIGHT", -Theme.SPACING.m, -Theme.SPACING.m)
    picker.prompt = ui:Text(picker, "", "regular", "body", "muted")
    picker.prompt:SetPoint("TOPLEFT", picker.title, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    picker.prompt:SetPoint("RIGHT", picker, "RIGHT", -pad, 0)
    picker.prompt:SetJustifyH("LEFT")
    picker.prompt:SetWordWrap(true)
    picker.search = ui:SearchBox(picker, RosterPage.PICKER_WIDTH - 2 * pad, RosterPage.PICKER_SEARCH,
        function(text)
            owner:showPickerRows(text)
        end)
    picker.search:SetPoint("TOPLEFT", picker.prompt, "BOTTOMLEFT", 0, -Theme.SPACING.m)
    picker.label = ui:SectionLabel(picker, "")
    picker.label:SetPoint("TOPLEFT", picker.search, "BOTTOMLEFT", 0, -Theme.SPACING.m)
    picker.cancel = ui:Button(picker, "Cancel", "secondary", function()
        owner:ClosePicker()
    end)
    picker.cancel:SetWidth(90)
    picker.cancel:SetPoint("BOTTOMRIGHT", picker, "BOTTOMRIGHT", -pad, pad)
    picker.footnote = ui:Text(picker, "", "regular", "small", "label")
    picker.footnote:SetPoint("BOTTOMLEFT", picker, "BOTTOMLEFT", pad, pad + addon.Widgets.BUTTON_HEIGHT
        + Theme.SPACING.m)
    picker.footnote:SetPoint("RIGHT", picker, "RIGHT", -pad, 0)
    picker.footnote:SetJustifyH("LEFT")
    picker.footnote:SetWordWrap(true)
    picker.area, picker.list = ui:ScrollList(picker, RosterPage.PICKER_ROW_HEIGHT)
    picker.area:SetPoint("TOPLEFT", picker.label, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    picker.area:SetPoint("RIGHT", picker, "RIGHT", -pad, 0)
    picker.area:SetPoint("BOTTOM", picker.footnote, "TOP", 0, Theme.SPACING.m)
    picker.empty = ui:Text(picker.list, RosterPage.NO_MATCHES, "regular", "body", "muted")
    picker.empty:SetPoint("TOPLEFT", picker.list, "TOPLEFT", 0, 0)
    picker.rows = {}
    picker:Hide()
    self.picker = picker
end

-- A picker row: a Button with the name, a line under it (a player's main
-- and character count, or a character's level, class and rank), and on the
-- right what a search hit (a player's alias, or one of its alts) or when a
-- character was last seen.
function Page:pickerRow(index)
    local picker = self.picker
    local row = picker.rows[index]
    if row ~= nil then
        return row
    end
    local ui, owner = self.ui, self
    row = ui:frame("Button", picker.list)
    ui:Round(row, Theme.RADIUS.button, "raised", false)
    row.name = ui:Text(row, "", "semibold", "body", "text")
    row.name:SetPoint("TOPLEFT", row, "TOPLEFT", Theme.SPACING.s, -6)
    row.sub = ui:Text(row, "", "regular", "small", "muted")
    row.sub:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -3)
    row.seen = ui:Text(row, "", "regular", "small", "label")
    row.seen:SetPoint("RIGHT", row, "RIGHT", -Theme.SPACING.s, 0)
    row:SetScript("OnEnter", function(self)
        self:SetFill("hover")
    end)
    row:SetScript("OnLeave", function(self)
        self:SetFill("raised")
    end)
    row:SetScript("OnClick", function(self)
        owner:pick(self.entry)
    end)
    picker.rows[index] = row
    return row
end

-- The officers' tabs, and the Departed tab's body.
function Page:buildTabs()
    local ui, owner, content = self.ui, self, self.content
    self.tab = RosterPage.TABS[1].id
    self.tabs = ui:Tabs(content, RosterPage.TABS, function(id)
        owner:ShowTab(id)
    end)
    self.tabs:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
    self.tabs:SetPoint("RIGHT", content, "RIGHT", 0, 0)
    self.tabs:Hide()
    self.departedBody = ui:frame("Frame", content)
    self:buildDeparted(self.departedBody)
    self.reviewBody = ui:frame("Frame", content)
    self:buildReview(self.reviewBody)
end

-- The Review tab: the Discord bridge's merge offers, newest first.
function Page:buildReview(body)
    local ui, owner = self.ui, self
    self.reviewHeading = ui:SectionLabel(body, Theme.Label(RosterPage.REVIEW_HEADING))
    self.reviewHeading:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -6)
    self.reviewList = ui:PooledList(body, {
        height = RosterPage.REVIEW_ROW_HEIGHT,
        gap = Theme.SPACING.s,
        step = RosterPage.SCROLL_STEP,
        viewport = RosterPage.VIEWPORT,
        build = function(_, parent)
            return owner:buildReviewRow(parent)
        end,
        fill = function(frame, row)
            owner:fillReviewRow(frame, row)
        end,
    })
    self.reviewList:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -RosterPage.HEADER_HEIGHT - Theme.SPACING.m)
    self.reviewList:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
    self.noReviews = ui:Text(body, RosterPage.NO_REVIEWS, "regular", "body", "muted")
    self.noReviews:SetPoint("TOPLEFT", self.reviewList, "TOPLEFT", 0, 0)
end

-- A merge offer: its head with the Discord bubble, what the bridge saw,
-- who saw it and when, and Different people and Merge X into Y.
function Page:buildReviewRow(parent)
    local ui, owner = self.ui, self
    local pad = Theme.SPACING.m
    local row = ui:Panel(parent)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetTexture(Theme.TEXTURES.discord)
    row.icon:SetSize(addon.Widgets.DISCORD_MARK_SIZE, addon.Widgets.DISCORD_MARK_SIZE)
    row.icon:SetPoint("TOPLEFT", row, "TOPLEFT", pad, -pad)
    row.head = ui:Text(row, "", "semibold", "body", "text")
    row.head:SetPoint("LEFT", row.icon, "RIGHT", Theme.SPACING.s, 0)
    row.head:SetPoint("RIGHT", row, "RIGHT", -pad, 0)
    row.head:SetJustifyH("LEFT")
    row.head:SetWordWrap(false)
    row.body = ui:Text(row, "", "regular", "body", "text")
    row.body:SetPoint("TOPLEFT", row.icon, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    row.body:SetPoint("RIGHT", row, "RIGHT", -pad, 0)
    row.body:SetJustifyH("LEFT")
    row.body:SetWordWrap(true)
    row.seen = ui:Text(row, "", "regular", "small", "muted")
    row.seen:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", pad, pad + 6)
    row.merge = ui:Button(row, "", "primary", function()
        if row.entry ~= nil then
            owner:call("onMergeOffer", row.entry)
            owner:refreshReview()
            owner:changed()
        end
    end)
    row.merge:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -pad, pad)
    row.different = ui:Button(row, "Different people", "secondary", function()
        if row.entry ~= nil then
            owner:call("onSeparate", row.entry)
            owner:refreshReview()
        end
    end)
    row.different:SetWidth(RosterPage.REVIEW_BUTTON_WIDTH)
    row.different:SetPoint("RIGHT", row.merge, "LEFT", -Theme.SPACING.s, 0)
    return row
end

function Page:fillReviewRow(frame, entry)
    frame.entry = entry
    frame.head:SetText(entry.head or "")
    frame.body:SetText(entry.body or "")
    frame.seen:SetText(entry.seen or "")
    frame.merge:SetLabel(entry.action or "Merge")
    -- Wide enough for "Merge Dawn into Bright".
    local ok, width = pcall(frame.merge.label.GetStringWidth, frame.merge.label)
    frame.merge:SetWidth(math.max(RosterPage.REVIEW_BUTTON_WIDTH,
        (ok and type(width) == "number" and width or 0) + 2 * Theme.SPACING.m))
end

-- The Review tab again, with its count in the tab.
function Page:refreshReview()
    local rows = self:call("reviews") or {}
    self.reviewRows = rows
    self.reviewList:SetRows(rows)
    self.tabs:SetLabel("review", "Review" .. (rows[1] ~= nil and (DOT .. #rows) or ""))
    setShown(self.noReviews, rows[1] == nil)
end

-- The Departed tab: a line saying how many left and Purge all departed
-- (a second click confirms, Cancel backs out), over a full-width list.
function Page:buildDeparted(body)
    local ui, owner = self.ui, self
    self.departedSummary = ui:Text(body, "", "regular", "body", "muted")
    self.departedSummary:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -6)
    self.purgeAll = ui:Button(body, "Purge all departed", "danger", function()
        owner:confirmPurgeAll()
    end)
    self.purgeAll:SetWidth(RosterPage.PURGE_ALL_WIDTH)
    self.purgeAll:SetPoint("TOPRIGHT", body, "TOPRIGHT", 0, 0)
    self.purgeCancel = ui:Button(body, "Cancel", "secondary", function()
        owner:cancelPurgeAll()
    end)
    self.purgeCancel:SetWidth(90)
    self.purgeCancel:SetPoint("RIGHT", self.purgeAll, "LEFT", -Theme.SPACING.s, 0)
    self.purgeCancel:Hide()
    self.departedList = ui:PooledList(body, {
        height = RosterPage.DEPARTED_ROW_HEIGHT,
        gap = Theme.SPACING.xs,
        step = RosterPage.SCROLL_STEP,
        viewport = RosterPage.VIEWPORT,
        build = function(_, parent)
            return owner:buildDepartedRow(parent)
        end,
        fill = function(frame, row)
            owner:fillDepartedRow(frame, row)
        end,
    })
    self.departedList:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -RosterPage.HEADER_HEIGHT - Theme.SPACING.m)
    self.departedList:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
    self.noDeparted = ui:Text(body, RosterPage.NO_DEPARTED, "regular", "body", "muted")
    self.noDeparted:SetPoint("TOPLEFT", self.departedList, "TOPLEFT", 0, 0)
end

-- A departed character's row: the name in class color with level and
-- class, then the player, when they left and who's still in the guild,
-- and Purge on the right.
function Page:buildDepartedRow(parent)
    local ui, owner = self.ui, self
    local row = ui:Panel(parent)
    row.name = ui:Text(row, "", "semibold", "body", "text")
    row.name:SetPoint("TOPLEFT", row, "TOPLEFT", Theme.SPACING.m, -Theme.SPACING.s)
    row.sub = ui:Text(row, "", "regular", "small", "muted")
    row.sub:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    row.sub:SetPoint("RIGHT", row, "RIGHT", -RosterPage.PURGE_WIDTH - 2 * Theme.SPACING.m, 0)
    row.sub:SetJustifyH("LEFT")
    row.sub:SetWordWrap(false)
    row.purge = ui:Button(row, "Purge", "secondary", function()
        if row.entry ~= nil then
            owner:call("onPurge", row.entry.key)
            owner:refreshDeparted()
        end
    end)
    row.purge:SetWidth(RosterPage.PURGE_WIDTH)
    row.purge:SetPoint("RIGHT", row, "RIGHT", -Theme.SPACING.m, 0)
    return row
end

function Page:fillDepartedRow(frame, entry)
    frame.entry = entry
    local facts = {}
    if type(entry.level) == "number" then
        table.insert(facts, "Level " .. entry.level)
    end
    if type(entry.className) == "string" then
        table.insert(facts, entry.className)
    end
    local name = type(entry.color) == "string" and ("|c" .. entry.color .. entry.name .. "|r") or entry.name
    if facts[1] ~= nil then
        name = name .. "  |cff9d9d9d" .. table.concat(facts, " ") .. "|r"
    end
    frame.name:SetText(name)
    local still = RosterPage.WHOLE_PLAYER_LEFT
    if entry.remaining[1] ~= nil then
        still = "Still in the guild: " .. table.concat(entry.remaining, ", ")
    end
    frame.sub:SetText(table.concat({ entry.player, entry.left, still }, DOT))
end

-- The Departed tab again, from saved data, with its count in the tab.
function Page:refreshDeparted()
    local rows = self:call("departed") or {}
    self.departedRows = rows
    self.departedList:SetRows(rows)
    self.tabs:SetLabel("departed", "Departed" .. DOT .. #rows)
    self.departedSummary:SetText(#rows == 1 and "1 character has left the guild."
        or (#rows .. " characters have left the guild."))
    if rows[1] == nil then
        self.noDeparted:Show()
        self.purgeAll:SetActive(false)
    else
        self.noDeparted:Hide()
        self.purgeAll:SetActive(true)
    end
    self:cancelPurgeAll()
end

-- Purge all departed: the first click asks, the second purges.
function Page:confirmPurgeAll()
    if not self.confirmingPurge then
        self.confirmingPurge = true
        self.purgeAll:SetLabel("Purge all " .. #(self.departedRows or {}) .. "?")
        self.purgeCancel:Show()
        return
    end
    self:call("onPurgeAll")
    self:refreshDeparted()
end

function Page:cancelPurgeAll()
    self.confirmingPurge = false
    self.purgeAll:SetLabel("Purge all departed")
    self.purgeCancel:Hide()
end

-- Shows tab `id` ("members", "departed" or "review").
function Page:ShowTab(id)
    self.tab = id
    self.tabs:Select(id)
    self.menu:Close()
    setShown(self.membersBody, id == "members")
    setShown(self.departedBody, id == "departed")
    setShown(self.reviewBody, id == "review")
    if id == "departed" then
        self:refreshDeparted()
    elseif id == "review" then
        self:refreshReview()
    end
end

-- The tabs for an officer, with each tab's body under them; none for a
-- member, whose Members body fills the page.
function Page:layoutTabs()
    local officer = self:call("isOfficer") == true
    self.laidOutOfficer = officer
    local top = officer and -(RosterPage.TABS_HEIGHT + Theme.SPACING.m) or 0
    local _, body
    for _, body in ipairs({ self.membersBody, self.departedBody, self.reviewBody }) do
        body:ClearAllPoints()
        body:SetPoint("TOPLEFT", self.content, "TOPLEFT", 0, top)
        body:SetPoint("BOTTOMRIGHT", self.content, "BOTTOMRIGHT", 0, 0)
    end
    setShown(self.tabs, officer)
    if officer then
        self:refreshDeparted()
        self:refreshReview()
    end
    self:ShowTab(officer and self.tab or "members")
end

-- The column's controls, top to bottom: the search box, Sort and Rank side
-- by side, and Online only. Returns the lowest, for the list to sit under.
function Page:buildControls(column)
    local ui, owner = self.ui, self
    local gap = Theme.SPACING.s
    self.search = ui:SearchBox(column, RosterPage.COLUMN_WIDTH, RosterPage.SEARCH_PLACEHOLDER, function(text)
        owner.query = text
        owner:applyFilters()
    end)
    self.search:SetPoint("TOPLEFT", column, "TOPLEFT", 0, 0)
    local half = (RosterPage.COLUMN_WIDTH - gap) / 2
    self.sortButton = ui:Button(column, "", "secondary", function(button)
        owner:sortMenu(button)
    end)
    self.sortButton:SetWidth(half)
    self.sortButton:SetPoint("TOPLEFT", self.search, "BOTTOMLEFT", 0, -gap)
    self.rankButton = ui:Button(column, "", "secondary", function(button)
        owner:rankMenu(button)
    end)
    self.rankButton:SetWidth(half)
    self.rankButton:SetPoint("LEFT", self.sortButton, "RIGHT", gap, 0)
    -- Linked guilds: Guild beside them (labelControls lays out the three).
    self.guildButton = ui:Button(column, "", "secondary", function(button)
        owner:guildMenu(button)
    end)
    self.guildButton:SetPoint("LEFT", self.rankButton, "RIGHT", gap, 0)
    self.guildButton:Hide()
    self.onlineSwitch = ui:Toggle(column, function(wanted)
        owner.onlineOnly = wanted
        owner.onlineSwitch:SetOn(wanted)
        owner:applyFilters()
    end)
    self.onlineSwitch:SetPoint("TOPLEFT", self.sortButton, "BOTTOMLEFT", 0, -gap)
    self.onlineLabel = ui:Text(column, RosterPage.ONLINE_ONLY, "regular", "body", "text")
    self.onlineLabel:SetPoint("LEFT", self.onlineSwitch, "RIGHT", gap, 0)
    self:labelControls()
    return self.onlineSwitch
end

-- The sort's label, by its id.
local function sortLabel(id)
    local _, sort
    for _, sort in ipairs(addon.RosterListModel.SORTS) do
        if sort.id == id then
            return sort.label
        end
    end
    return id
end

-- Sort, Rank and Guild name what they're set to. Guild shows only with
-- 2+ linked guilds, the three then sharing the row.
function Page:labelControls()
    self.sortButton:SetLabel("Sort: " .. sortLabel(self.sort))
    self.rankButton:SetLabel(self.rank == nil and RosterPage.ANY_RANK or ("Rank: " .. tostring(self.rankName)))
    local linked = self.view ~= nil and self.view.guilds ~= nil
    if not linked and (self.guild ~= nil or self.former) then
        self.guild, self.guildTag, self.former = nil, nil, nil
    end
    local gap = Theme.SPACING.s
    local count = linked and 3 or 2
    local width = (RosterPage.COLUMN_WIDTH - gap * (count - 1)) / count
    self.sortButton:SetWidth(width)
    self.rankButton:SetWidth(width)
    self.guildButton:SetWidth(width)
    setShown(self.guildButton, linked)
    self.guildButton:SetLabel(self.former and RosterPage.FORMER
        or ("Guild: " .. (self.guild ~= nil and tostring(self.guildTag or self.guild) or "All")))
end

-- Whether the Guild filter's choice is still offered: Former while any
-- guilds are linked, a guild while it's one of them.
function Page:guildAvailable()
    local guilds = self.view and self.view.guilds
    if guilds == nil then
        return false
    end
    if self.guild == nil then
        return true
    end
    local _, guild
    for _, guild in ipairs(guilds) do
        if guild.name == self.guild then
            return true
        end
    end
    return false
end

-- Guild's menu: all guilds, each linked guild, then Former (players with
-- no character in any linked guild).
function Page:guildMenu(anchor)
    local owner = self
    local items = { { label = RosterPage.ALL_GUILDS, onClick = function()
        owner.guild, owner.guildTag, owner.former = nil, nil, nil
        owner:applyFilters()
    end } }
    local _, guild
    for _, guild in ipairs(self.view and self.view.guilds or {}) do
        local name, tag = guild.name, guild.tag
        table.insert(items, { label = name, onClick = function()
            owner.guild, owner.guildTag, owner.former = name, tag, nil
            owner:applyFilters()
        end })
    end
    table.insert(items, { label = RosterPage.FORMER, onClick = function()
        owner.guild, owner.guildTag, owner.former = nil, nil, true
        owner:applyFilters()
    end })
    self.menu:Open(anchor, items)
end

-- Sort's menu: each sort, picking one re-sorts the list.
function Page:sortMenu(anchor)
    local owner, items = self, {}
    local _, sort
    for _, sort in ipairs(addon.RosterListModel.SORTS) do
        local id = sort.id
        table.insert(items, { label = sort.label, onClick = function()
            owner.sort = id
            owner:applyFilters()
        end })
    end
    self.menu:Open(anchor, items)
end

-- Rank's menu: Any rank, then each rank a player holds, highest first.
function Page:rankMenu(anchor)
    local owner = self
    local items = { { label = RosterPage.ANY_RANK, onClick = function()
        owner.rank, owner.rankName = nil, nil
        owner:applyFilters()
    end } }
    local _, rank
    for _, rank in ipairs(self.view and self.view.ranks or {}) do
        local index, name = rank.index, rank.name
        table.insert(items, { label = name, onClick = function()
            owner.rank, owner.rankName = index, name
            owner:applyFilters()
        end })
    end
    self.menu:Open(anchor, items)
end

-- The counts' tooltip, on `frame`: a title, then a line each.
function Page:showCountsTooltip(frame)
    local tooltip = self.ui.environment.GameTooltip
    local lines = self:call("countsTooltip")
    if type(tooltip) ~= "table" or type(lines) ~= "table" or lines[1] == nil then
        return
    end
    tooltip:SetOwner(frame, "ANCHOR_BOTTOMLEFT")
    tooltip:SetText(lines[1], 1, 1, 1)
    local index
    for index = 2, #lines do
        tooltip:AddLine(lines[index], nil, nil, nil, true)
    end
    tooltip:Show()
end

-- A new frame for the list: a section's label, or a player card.
function Page:buildRow(kind, parent)
    local ui, owner = self.ui, self
    if kind == "section" then
        local holder = ui:frame("Frame", parent)
        holder.label = ui:SectionLabel(holder, "")
        holder.label:SetPoint("BOTTOMLEFT", holder, "BOTTOMLEFT", 0, Theme.SPACING.xs)
        return holder
    end
    return addon.PlayerCards.Small(ui, parent, {
        onClick = function(card)
            owner:select(card.playerId)
        end,
        onRightClick = function(card)
            owner:openMenu(card, { kind = "player", id = card.playerId }, card.entry and card.entry.name)
        end,
    })
end

function Page:fillRow(frame, row)
    if row.kind == "section" then
        frame.label:SetText(Theme.Label(row.text .. DOT .. row.count))
        return
    end
    frame.playerId = row.playerId
    frame.entry = row
    frame:ShowPlayer({
        name = row.name,
        sub = row.sub,
        color = row.color,
        -- The game's class icon in the initial's place.
        classToken = row.classToken,
        star = row.star,
        online = row.online,
        tag = row.tag,
        guildTag = row.guildTag,
        flag = row.flag,
        discord = row.discord,
    })
    frame:SetSelected(row.playerId == self.selected)
end

-- Showing ---------------------------------------------------------------------

-- The picker's rows for what's typed, from the top.
function Page:showPickerRows(query)
    local picker = self.picker
    local linking = self.linking
    local rows = {}
    if linking ~= nil and linking.mode == "addAlt" then
        rows = self:call("altCandidates", linking.playerId, query or "") or {}
    elseif linking ~= nil and self.options.searchPlayers ~= nil then
        rows = self.options.searchPlayers(linking.key, query or "") or {}
    end
    local mode = RosterPage.PICKER_MODES[linking and linking.mode or "link"]
    if mode.label ~= nil then
        picker.label:SetText(Theme.Label(mode.label) .. DOT .. #rows)
        picker.label:Show()
    else
        picker.label:SetText("")
        picker.label:Hide()
    end
    picker.empty:SetText(mode.empty)
    picker.area:SetVerticalScroll(0)
    local index
    for index = 1, math.max(#rows, #picker.rows) do
        local entry = rows[index]
        if entry ~= nil then
            local row = self:pickerRow(index)
            row.entry = entry
            if linking.mode == "addAlt" then
                row.name:SetText(entry.color and ("|c" .. entry.color .. entry.name .. "|r") or entry.name)
                row.sub:SetText(entry.facts or "")
                row.seen:SetText(entry.seen or "")
            else
                -- The player's alias (else its main), the main in class
                -- color with how many characters, and what the search hit.
                local count = entry.count or 1
                local mainName = entry.mainName or entry.label or ""
                row.name:SetText(entry.alias or mainName)
                row.sub:SetText((entry.color and ("|c" .. entry.color .. mainName .. "|r") or mainName) .. DOT
                    .. count .. (count == 1 and " character" or " characters"))
                local hit = ""
                if entry.aliasMatched then
                    hit = "alias"
                elseif entry.discordMatched then
                    hit = "Discord: " .. tostring(entry.discord)
                elseif entry.matched ~= nil and entry.matched ~= mainName then
                    hit = "alt: " .. entry.matched
                end
                row.seen:SetText(hit)
            end
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", picker.list, "TOPLEFT", 0, -(index - 1) * RosterPage.PICKER_ROW_HEIGHT)
            row:SetPoint("RIGHT", picker.list, "RIGHT", 0, 0)
            row:SetHeight(RosterPage.PICKER_ROW_HEIGHT - 4)
            row:Show()
        elseif picker.rows[index] ~= nil then
            picker.rows[index]:Hide()
        end
    end
    picker.list:SetHeight(math.max(1, #rows * RosterPage.PICKER_ROW_HEIGHT))
    if rows[1] == nil then
        picker.empty:Show()
    else
        picker.empty:Hide()
    end
end

-- Opens the picker in `mode` (see PICKER_MODES) for `linking` ({ key } for
-- link and merge, { playerId } for addAlt), its prompt naming `name`. The
-- player panel dims behind it.
function Page:openPicker(mode, linking, name)
    self.menu:Close()
    linking.mode = mode
    self.linking = linking
    local picker, spec = self.picker, RosterPage.PICKER_MODES[mode]
    picker.title:SetText(spec.title)
    picker.prompt:SetText(spec.prompt(tostring(name)))
    picker.search.placeholder:SetText(spec.search)
    picker.footnote:SetText(spec.footnote or "")
    picker.search:SetValue("")
    self:showPickerRows("")
    self.side:SetAlpha(RosterPage.DIMMED_ALPHA)
    picker.catcher:Show()
    picker:Show()
end

-- Opens the picker to link character `key` (named `name`) to another
-- player: as an alt (Link as alt of...), or, with `merge`, its whole
-- player (Merge into player..., for the main).
function Page:OpenPicker(key, name, merge)
    self:openPicker(merge and "merge" or "link", { key = key }, name)
end

-- The Characters tab's Add alt...: picks a character on its own to add to
-- the player `view` shows.
function Page:OpenAddAlt(view)
    self:openPicker("addAlt", { playerId = view.playerId }, view.header and view.header.name or "")
end

function Page:ClosePicker()
    self.linking = nil
    self.picker:Hide()
    self.picker.catcher:Hide()
    self.side:SetAlpha(1)
end

-- Whether the player picker is showing.
function Page:PickerOpen()
    return self.linking ~= nil
end

-- The row index of player `playerId`'s card in the view, or nil.
local function rowOf(view, playerId)
    local index
    for index = 1, #view.rows do
        if view.rows[index].playerId == playerId then
            return index
        end
    end
    return nil
end

-- The list's rows again for the search and filters, keeping the selection
-- where that player still has a card, else selecting the first. Given
-- `focus` (a player id), selects that player instead. The selected card is
-- kept in view.
function Page:rebuild(focus, keepOrder)
    local function build()
        self.view = self.options.model(focus or self.selected, {
            search = self.query,
            sort = self.sort,
            rank = self.rank,
            guild = self.guild,
            former = self.former,
            -- An update keeps the cards of players who went offline (keepOrder).
            onlineOnly = self.onlineOnly and not keepOrder,
        })
        if self.view == nil then
            self.view = { rows = {}, cards = {}, ranks = {}, header = "", sync = "" }
        end
    end
    build()
    -- A player opened from elsewhere whom the search or a filter hides:
    -- they're cleared, so the player's card shows with the panel.
    local filtered = (self.query or "") ~= "" or self.rank ~= nil or self.onlineOnly or self.guild ~= nil
        or self.former
    if focus ~= nil and filtered and rowOf(self.view, focus) == nil then
        self.query, self.rank, self.rankName, self.onlineOnly = "", nil, nil, false
        self.guild, self.guildTag, self.former = nil, nil, nil
        self.search:SetValue("")
        self.onlineSwitch:SetOn(false)
        build()
    end
    -- A Guild or Former filter whose guild is no longer linked is cleared.
    if (self.guild ~= nil or self.former) and not self:guildAvailable() then
        self.guild, self.guildTag, self.former = nil, nil, nil
        build()
    end
    if keepOrder then
        self:keepOrder()
    end
    self.order = {}
    local index
    for index = 1, #self.view.cards do
        self.order[index] = self.view.cards[index].playerId
    end
    self.selected = focus or self.view.selected or self.view.default
    self:labelControls()
    local parts = {}
    if self.view.header ~= "" then
        table.insert(parts, self.view.header)
    end
    if self.view.sync ~= "" then
        table.insert(parts, self.view.sync)
    end
    self.counts:SetText(table.concat(parts, DOT))
    -- An update leaves the list where it's scrolled to.
    self.list:SetRows(self.view.rows, not keepOrder and rowOf(self.view, self.selected) or nil)
end

-- Puts the new view's cards back in the order shown before, under each
-- section's label, with players new to the list after the rest. Under
-- Online only, a player who went offline keeps their card, and only those
-- online are new.
function Page:keepOrder()
    local view, before = self.view, {}
    local index
    for index = 1, #(self.order or {}) do
        local playerId = self.order[index]
        before[playerId] = index
    end
    local sections, current = {}, nil
    for index = 1, #view.rows do
        local row = view.rows[index]
        if row.kind == "section" or current == nil then
            current = { label = row.kind == "section" and row or nil, cards = {} }
            table.insert(sections, current)
        end
        if row.kind ~= "section"
            and (before[row.playerId] ~= nil or not self.onlineOnly or row.online)
        then
            table.insert(current.cards, row)
        end
    end
    local rows, cards = {}, {}
    local _, section
    for _, section in ipairs(sections) do
        -- A stable sort: the cards' new order breaks ties among the new ones.
        local position = {}
        for index = 1, #section.cards do
            local entry = section.cards[index]
            position[entry] = index
        end
        table.sort(section.cards, function(a, b)
            local first, second = before[a.playerId], before[b.playerId]
            if first ~= nil and second ~= nil then
                return first < second
            end
            if (first ~= nil) ~= (second ~= nil) then
                return first ~= nil
            end
            return position[a] < position[b]
        end)
        if section.label ~= nil and section.cards[1] ~= nil then
            table.insert(rows, { kind = "section", text = section.label.text, count = #section.cards })
        end
        for index = 1, #section.cards do
            table.insert(rows, section.cards[index])
            table.insert(cards, section.cards[index])
        end
    end
    view.rows, view.cards = rows, cards
    view.default = cards[1] and cards[1].playerId or nil
    if rowOf(view, view.selected) == nil then
        view.selected = nil
    end
end

-- Builds the page again from saved data and the roster (see rebuild), and
-- the selected player's panel.
function Page:Refresh(focus)
    self.menu:Close()
    self:layoutTabs()
    self:rebuild(focus)
    self:showDetail()
end

-- Shows player `playerId` (opened from elsewhere: Open in Guild Fellowship,
-- or the sidebar's own name) on the Members tab, clearing a search or
-- filter that hides them, with their panel on tab `panelTab` when given
-- ("characters", say).
function Page:Focus(playerId, panelTab)
    if self.tab ~= "members" then
        self:ShowTab("members")
    end
    self:Refresh(playerId)
    if panelTab ~= nil and self.selected == playerId and self.detail.view ~= nil then
        self.detail:ShowTab(panelTab)
    end
end

-- The roster changed on its own (someone came online, a sync): the cards
-- and the panel show what's new, in the order and place they're in.
function Page:Update()
    local officer = self:call("isOfficer") == true
    -- Made or no longer an officer: the tabs show or go, as on a refresh.
    if officer ~= self.laidOutOfficer then
        self:layoutTabs()
    end
    self:rebuild(nil, true)
    self:showDetail()
    if self.tab == "departed" then
        self:refreshDeparted()
    elseif officer then
        -- Departed's count stays current without filling its hidden list.
        self.tabs:SetLabel("departed", "Departed" .. DOT .. #(self:call("departed") or {}))
    end
    if officer then
        self:refreshReview()
    end
end

-- Shows the selected player again, and the page, after an organizing
-- change.
function Page:changed()
    if self.linking ~= nil then
        self:ClosePicker()
    end
    self:Refresh()
end

-- The search or a filter changed: the list again, and the panel only when
-- the selected player changed with it.
function Page:applyFilters()
    local before = self.selected
    self:rebuild()
    if self.selected ~= before then
        self:showDetail()
    end
end

-- The panel with no player.
function Page:showEmptyDetail()
    self.detail:ShowEmpty(RosterPage.EMPTY)
end

function Page:showDetail()
    if self.selected == nil then
        self:showEmptyDetail()
        return
    end
    -- Another player's Grouped tab starts at its first page.
    if self.detailFor ~= self.selected then
        self.detailFor, self.groupedShown = self.selected, nil
    end
    local view = self.options.detail ~= nil and self.options.detail(self.selected, self.groupedShown) or nil
    if view == nil then
        self:showEmptyDetail()
        return
    end
    -- The ⋯ button and the Bio tab's Edit, for a player the user may change.
    local main = view.panel and view.panel.main or nil
    view.canEdit = main ~= nil and self.options.canEdit ~= nil and self.options.canEdit(main) == true
    self.detail:ShowPlayer(view)
end

-- Interactions ----------------------------------------------------------------

function Page:select(playerId)
    if playerId == nil then
        return
    end
    self.selected = playerId
    -- Refills the cards in view, moving the green border.
    self.list.Layout()
    self:showDetail()
end

-- The detail panel's star button: pins or unpins the player as a Friend.
-- They stay selected, and their card's star follows.
function Page:toggleFriend(view)
    local ok, why = true, nil
    if self.options.onToggleFriend ~= nil then
        ok, why = self.options.onToggleFriend(view)
    end
    if ok == false and self.options.onError ~= nil then
        self.options.onError("That friend wasn't changed: " .. tostring(why) .. ".")
    end
    self:Refresh(view.playerId)
end

-- Organizing ----------------------------------------------------------------

-- The right-click menu for `target` (see menuFor), under `anchor`, titled
-- `title`.
function Page:openMenu(anchor, target, title)
    local entries = self.options.menuFor ~= nil and self.options.menuFor(target) or {}
    if entries[1] == nil then
        return
    end
    local owner, items = self, {}
    local index
    for index = 1, #entries do
        local entry = entries[index]
        table.insert(items, { label = entry.text, onClick = function()
            owner:run(entry, title)
        end })
    end
    self.menu:Open(anchor, items, title)
end

-- The ⋯ menu: Whisper and Invite (greyed out while the player is
-- offline), then, for a player the user may change, Set alias..., Set
-- Discord... and Merge into player... (Merge only while it's just the
-- main).
function Page:actionsMenu(anchor, view)
    local panel = view.panel or {}
    local main, name = panel.main, view.header and view.header.name
    local target = view.header and view.header.target or nil
    local owner = self
    local items = {
        { label = "Whisper", disabled = target == nil, onClick = function()
            owner:call("onWhisper", target)
        end },
        { label = "Invite", disabled = target == nil, onClick = function()
            owner:call("onInvite", target)
        end },
    }
    if view.canEdit then
        table.insert(items, { label = "Set alias...", onClick = function()
            owner:run({ action = "alias", key = main }, name)
        end })
        table.insert(items, { label = "Set Discord...", onClick = function()
            owner:run({ action = "discord", key = main, current = panel.discord, alias = panel.discordAlias,
                locked = panel.discordLocked }, name)
        end })
    end
    if view.canEdit and panel.canMerge then
        table.insert(items, { label = "Merge into player...", onClick = function()
            owner:run({ action = "merge", key = main }, name)
        end })
    end
    -- Says the main is the player's main on purpose, even with no alts.
    if view.canEdit and panel.declared == false and main ~= nil then
        table.insert(items, { label = RosterPage.DECLARE, onClick = function()
            owner:call("onDeclare", main)
            owner:changed()
        end })
    end
    self.menu:Open(anchor, items, name)
end

-- Calls option `name` with the arguments, when it's there.
function Page:call(name, ...)
    local callback = self.options[name]
    if callback == nil then
        return nil
    end
    return callback(...)
end

-- Runs a menu entry ({ action, key }) for the player or character `title`
-- names.
function Page:run(entry, title)
    local owner, key = self, entry.key
    local action = entry.action
    if action == "view" then
        local playerId = self:call("playerOf", key)
        if playerId ~= nil then
            self:Refresh(playerId)
        end
    elseif action == "setMain" or action == "merge" then
        self:OpenPicker(key, title, action == "merge")
    elseif action == "makeMain" then
        self:call("onMakeMain", key)
        self:changed()
    elseif action == "detach" then
        self:detach(key, title)
    elseif action == "alias" then
        self.prompt:Open({
            title = "Alias for " .. tostring(title),
            note = RosterPage.EMPTY_CLEARS,
            text = self:call("aliasOf", key) or "",
            maxLetters = RosterPage.ALIAS_LETTERS,
            onSave = function(text)
                owner:call("onSetAlias", key, text)
                owner:changed()
            end,
        })
    elseif action == "discord" then
        self:openDiscord(key, title, entry.alias, entry.current, entry.locked)
    elseif action == "purge" then
        -- A character no longer in any linked guild leaves its player.
        self:call("onPurge", key)
        self:changed()
    end
end

-- Split off as own player: `key` (named `title`) leaves its player. When
-- the Discord bridge anchored a member to that player, the officer is asked
-- first which side is that member on Discord (board D4): that side keeps
-- the Discord identity, and the bridge never links the two again. Only an
-- officer can split such a player; a member is told to ask one.
function Page:detach(key, title)
    local owner = self
    local split = self:call("discordSplit", key)
    if split == nil then
        self:call("onDetach", key)
        self:changed()
        return
    end
    if split.officersOnly then
        self.confirm:Open({
            title = RosterPage.SPLIT_OFFICERS_TITLE,
            text = "The Discord bridge linked " .. tostring(title) .. " to " .. tostring(split.discordId) .. ". "
                .. "Only an officer can split it off, and picks which one keeps the Discord ID.",
            action = "OK",
        })
        return
    end
    self.confirm:Open({
        title = "Which one is " .. tostring(split.discordId) .. " on Discord?",
        text = "You're splitting " .. tostring(title) .. " off " .. tostring(split.playerName) .. ". The Discord "
            .. "bridge linked them because they share a Battle.net account. Whoever you pick keeps the Discord ID, "
            .. "the verified mark and the dates.",
        choices = {
            { label = split.playerName, sub = split.playerSub },
            { label = tostring(title), sub = RosterPage.OWN_PLAYER },
        },
        note = "The bridge won't link " .. tostring(title) .. " to " .. tostring(split.discordId) .. " again. You "
            .. "can still link them by hand.",
        action = "Split off",
        onConfirm = function(choice)
            -- The player changed while asking (guild sync): ask again.
            if owner:call("onDetach", key, choice == 2 and "character" or "player", split) == false then
                owner:detach(key, title)
                return
            end
            owner:changed()
        end,
    })
end

-- Set Discord... (board D2), from the ⋯ menu or the Bio tab's Discord row:
-- the Discord alias of `key`'s player (named `title`), and, for an officer,
-- its Discord ID under it, greyed out when the Discord bridge `locked` it. A
-- member sees the Discord ID, read-only.
function Page:openDiscord(key, title, alias, id, locked)
    local owner = self
    local officer = self:call("isOfficer") == true
    local limits = addon.FellowshipStore.PROFILE_FIELDS
    local second = {
        label = RosterPage.DISCORD_ID,
        note = RosterPage.DISCORD_ID_NOTE,
        text = id or "",
        maxLetters = limits.discord,
    }
    if locked then
        second.note, second.locked = RosterPage.DISCORD_ID_LOCKED_NOTE, true
    end
    if not officer then
        second = { readOnly = true, label = "Discord ID: " .. (id or "Not set"),
            note = RosterPage.DISCORD_ID_MEMBER_NOTE }
    end
    self.prompt:Open({
        title = officer and ("Discord for " .. tostring(title)) or "Your Discord",
        label = RosterPage.DISCORD_ALIAS,
        note = officer and RosterPage.DISCORD_ALIAS_NOTE or RosterPage.DISCORD_ALIAS_OWN_NOTE,
        text = alias or "",
        maxLetters = limits.discordAlias,
        second = second,
        onSave = function(newAlias, newId)
            if newAlias ~= (alias or "") then
                owner:call("onSetProfileText", key, "discordAlias", newAlias)
            end
            if officer and newId ~= nil and newId ~= (id or "") then
                owner:setDiscord(key, newId, title)
                return
            end
            owner:changed()
        end,
    })
end

-- An officer saves Discord ID `text` for `key`'s player (named `title`). A
-- Discord ID belongs to one player: when another player already has it,
-- the officer is asked whether to merge this player into that one (No
-- saves nothing).
function Page:setDiscord(key, text, title)
    local owner = self
    local other = self:call("discordOwner", key, text)
    if other ~= nil then
        self.confirm:Open({
            title = RosterPage.DISCORD_TAKEN,
            text = tostring(text) .. " is already on " .. tostring(other.label) .. "'s player, and a Discord "
                .. "ID can only be on one player. Merge " .. tostring(title) .. " with that player?\n\n"
                .. "Yes: " .. tostring(title) .. " and all its characters join " .. tostring(other.label)
                .. "'s player.\nNo: the Discord ID isn't saved, and nothing merges.",
            action = "Yes",
            cancel = "No",
            onConfirm = function()
                owner:call("onMergeInto", key, other.id)
                owner:changed()
            end,
        })
        return
    end
    self:call("onSetDiscord", key, text)
    self:changed()
end

-- The Bio tab's Edit: asks for the player's new location or bio, or opens
-- Set Discord....
function Page:editProfile(field, view)
    local panel = view.panel or {}
    local owner, key = self, panel.main
    if field == "discord" then
        self:openDiscord(key, view.header and view.header.name, panel.discordAlias, panel.discord,
            panel.discordLocked)
        return
    end
    local limit = addon.FellowshipStore.PROFILE_FIELDS[field]
    self.prompt:Open({
        title = (field == "bio" and "Bio" or "Location") .. " for " .. tostring(view.header and view.header.name),
        note = RosterPage.EMPTY_CLEARS,
        text = panel[field] or "",
        maxLetters = limit,
        maxBytes = field == "bio" and limit or nil,
        multiline = field == "bio",
        onSave = function(text)
            owner:call("onSetProfileText", key, field, text)
            owner:changed()
        end,
    })
end

-- Links the character being linked to the picked player.
function Page:pick(entry)
    if entry == nil or self.linking == nil then
        return
    end
    if self.linking.mode == "addAlt" then
        self:call("onSetMain", entry.key, self.linking.playerId)
    else
        self:call("onSetMain", self.linking.key, entry.id)
    end
    self:changed()
end

-- The selected player's id, or nil.
function Page:Selected()
    return self.selected
end
