local _, addon = ...

-- The player detail panel for the new window: one player's header and
-- tiles, drawn from PlayerDetailViewModel. The header has the big name, a
-- gold Friend or Most grouped badge, the main's name in class color with
-- their level, class and rank, and where they are (wrapping to a second
-- line when it's long), with a star button at the top right, then Whisper
-- and Invite on a row of their own. Four tiles sit under it: Discord,
-- Grouped, Last grouped and Last online (the join date on hover).
--
-- It takes the view and callbacks only, with no Friends-specific code, so
-- the roster can embed it as-is when it moves to the new window.
--
-- The Rank tab, shown only when the view has a checklist (an officer on
-- anyone, a member on their own player), has the player's status, the
-- rank promoted to, the characters to promote, and every requirement with
-- its detail. An officer ticks checks there (one that needs a note asks
-- for it), right-clicks a failed automated one to override it, and snoozes
-- a Due player; a member's own is read-only.
local Theme = addon.Theme
local DOT = " · "

local PlayerDetailPanel = {
    STAR_SIZE = 28,
    -- Linked guilds: the placement flag line's height.
    FLAG_HEIGHT = 30,
    BADGE_STAR_SIZE = 12,
    -- "Your other characters on this computer".
    OWN_HEADING = "Your other characters on this computer",
    OWN_LABEL_HEIGHT = 22,
    OWN_ROW_HEIGHT = 36,
    ADOPT = "Add as alt",
    ADOPT_WIDTH = 86,
    DISMISS = "Dismiss",
    WAIT_HEADING = "Waiting for an officer",
    UNDO = "Undo",
    DISMISS_WIDTH = 70,
    -- The Characters tab's button that opens the Add alt picker.
    ADD_ALT = "Add alt...",
    ADD_ALT_WIDTH = 100,
    -- The Log tab's Guild Log section, for officers.
    GUILD_LOG = "Guild Log",
    OPEN_GUILD_LOG = "Open in Guild Log",
    OPEN_GUILD_LOG_WIDTH = 110,
    GUILD_LOG_LABEL_HEIGHT = 30,
    GUILD_LOG_ROW_HEIGHT = 28,
    GUILD_LOG_DATE_WIDTH = 84,
    -- The "You" badge on the user's own player.
    YOU = "You",
    YOU_WIDTH = 30,
    YOU_HEIGHT = 16,
    BUTTON_WIDTH = 84,
    TILE_HEIGHT = 52,
    -- After a verified player's Discord: the Discord bubble, at the text's
    -- size (set once Theme is read, below).
    VERIFIED_MARK_SIZE = 14,
    TILE_COUNT = 4,
    FRIEND = "Friend",
    MOST_GROUPED = "Most grouped",
    SCROLL_STEP = 48,
    -- The Theme's gold, for this player's own characters in a party.
    THEIRS_COLOR = "ffd9b038",
    LINE_HEIGHT = 18,
    PARTY_MEMBER_HEIGHT = 16,
    -- The ⋯ actions button, and the Bio tab's Edit buttons.
    ACTIONS = "•••",
    ACTIONS_WIDTH = 32,
    EDIT = "Edit",
    EDIT_WIDTH = 44,
    TABS = {
        { id = "characters", label = "Characters" },
        { id = "bio", label = "Bio" },
        { id = "grouped", label = "Grouped" },
        { id = "log", label = "Log" },
        { id = "rank", label = "Rank" },
    },
    RANK_ROW_HEIGHT = 38,
    -- A requirement's detail color, by its state.
    RANK_COLORS = { met = "green", missing = "red", overridden = "gold", ticked = "muted", unticked = "muted" },
    READ_ONLY = "Only officers can change this checklist.",
    NO_REQUIREMENTS = "This rank has no requirements to show.",
    OVERRIDE = "Override as met...",
    REMOVE_OVERRIDE = "Remove override",
    -- A Grouped party's right-click menu.
    RENAME_PARTY = "Rename...",
    DELETE_PARTY = "Delete...",
    DELETE_PARTY_TITLE = "Delete this party?",
    DELETE_PARTY_NOTE = "It's gone from your Grouped history for good, and no longer counts toward group friends.",
    -- The most a note or reason holds (PromotionChecks' limit).
    NOTE_LETTERS = 100,
    SNOOZE = "Snooze",
}
addon.PlayerDetailPanel = PlayerDetailPanel
-- The Discord bubble inline, after a verified player's Discord.
PlayerDetailPanel.VERIFIED_MARK = "|T" .. Theme.TEXTURES.discord .. ":" .. PlayerDetailPanel.VERIFIED_MARK_SIZE .. ":"
    .. PlayerDetailPanel.VERIFIED_MARK_SIZE .. "|t"

-- `text` in `color` ("ffrrggbb"), where it's known.
local function colored(text, color)
    if type(color) ~= "string" then
        return text
    end
    return "|c" .. color .. text .. "|r"
end

local function setShown(frame, shown)
    if shown then
        frame:Show()
    else
        frame:Hide()
    end
end

-- The badge's words: "Friend" or "Most grouped · #2", or nil.
function PlayerDetailPanel.BadgeText(badge)
    if type(badge) ~= "table" then
        return nil
    end
    if badge.kind == addon.PlayerDetailViewModel.FRIEND then
        return PlayerDetailPanel.FRIEND
    end
    if badge.kind == addon.PlayerDetailViewModel.TOP then
        return PlayerDetailPanel.MOST_GROUPED .. DOT .. "#" .. tostring(badge.rank)
    end
    return nil
end

-- The sub line: the main's name in class color (when the big name is an
-- alias), the level, class and rank, and where they are.
local function subLine(header)
    local parts = {}
    if header.alias ~= nil and header.mainName ~= nil then
        table.insert(parts, colored(header.mainName, header.color))
    end
    if header.facts ~= nil and header.facts ~= "" then
        table.insert(parts, header.alias == nil and colored(header.facts, header.color) or header.facts)
    end
    if header.status ~= nil and header.status ~= "" then
        table.insert(parts, header.status)
    end
    if header.waiting ~= nil then
        table.insert(parts, header.waiting)
    end
    return table.concat(parts, DOT)
end

-- The Rank tab's onRankTick and onRankSnooze for a page whose `options`
-- has onRankTick(key, item, ticked, note) and onSnooze(key) (each true, or
-- false and why not) and onError(text); `refresh()` shows the panel again
-- after each.
function PlayerDetailPanel.RankCallbacks(options, refresh)
    local function report(ok, why, what)
        if ok == false and options.onError ~= nil then
            options.onError(what .. " wasn't changed: " .. tostring(why) .. ".")
        end
        refresh()
    end
    return function(view, item, ticked, note)
        if options.onRankTick ~= nil and view.rank ~= nil then
            local ok, why = options.onRankTick(view.rank.key, item, ticked, note)
            report(ok, why, (view.header.name or "") .. "'s checklist")
        end
    end, function(view)
        if options.onSnooze ~= nil and view.rank ~= nil then
            local ok, why = options.onSnooze(view.rank.key)
            report(ok, why, (view.header.name or "") .. "'s snooze")
        end
    end
end

-- Draws the panel on `parent` with widget factory `ui`. callbacks (each
-- given the target or player id, then the view):
--   onWhisper       function(target, view)
--   onInvite        function(target, view)
--   onToggleFriend  function(view): the star button
--   onMoreGrouped   function(view): Show more on the Grouped tab; the
--                   owner shows the view again with another page
--   formatDate      function(at) -> text, for the Grouped tab's dates
--   onRenameParty   function(entry, name, view): Rename... on a Grouped
--                   party's right-click menu, saved; blank clears the name
--                   (optional; without it and onDeleteParty, no menu)
--   onDeleteParty   function(entry, view): Delete... on that menu, once
--                   the player confirmed
--   onCharacterMenu function(card, character, view): a right click on a
--                   Characters tab card (optional; without it, no menu)
--   onActions       function(button, view): the ⋯ button left of the star
--                   (optional; without it, there's no button). The owner's
--                   menu holds Whisper and Invite, so the panel then has
--                   no buttons for them.
--   onEditProfile   function(field, view): Edit by the Bio tab's Location
--                   or Bio heading ("location" or "bio"), shown while
--                   view.canEdit is true
--   onRankTick      function(view, item, ticked, note): the Rank tab ticks
--                   or unticks requirement `item` (an override for an
--                   automated one), with `note`; the owner saves it and
--                   shows the view again
--   onRankSnooze    function(view): the Rank tab's Snooze, likewise
--   onRoleToggle    function(role, on, view, key): a role toggle on one of
--                   the user's own characters' cards (character `key`,
--                   whose view has roleToggles)
--   onAdoptOwn      function(key, view) and onDismissOwn(key, view): Add as
--                   alt and Dismiss on a row of "Your other characters on
--                   this computer" (view.suggested), on the user's own player
--   onUndoRequest   function(item, view): Undo on a row of "Waiting for an
--                   officer" (view.waiting), on the user's own player
--   onAddAlt        function(view): Add alt... under the Characters tab's
--                   cards, shown while view.canEdit is true
--   onOpenPlayer    function(playerId): a name in the Log tab's Guild Log
--                   (view.guildLog, for officers)
--   onOpenGuildLog  function(search, view): that section's Open in Guild
--                   Log (optional; without it, there's no link)
--   onClose         function(): an X at the top right, right of the star,
--                   while SetClosable(true) (optional; without it, no X),
--                   with `closeHint` on mouseover
-- ShowPlayer(view) fills and shows it; ShowEmpty(text) shows only `text`.
function PlayerDetailPanel.Create(ui, parent, callbacks)
    callbacks = callbacks or {}
    local pad = Theme.SPACING.l
    local panel = ui:frame("Frame", parent)
    panel:SetAllPoints(parent)
    -- What's shown, kept off the frame.
    local state = {}

    panel.name = ui:Text(panel, "", "semibold", "heading", "text")
    panel.name:SetPoint("TOPLEFT", panel, "TOPLEFT", pad, -pad)
    panel.name:SetJustifyH("LEFT")
    panel.name:SetWordWrap(false)
    -- "You", by the name of the user's own player.
    panel.you = ui:frame("Frame", panel)
    ui:Round(panel.you, Theme.RADIUS.small, "surface", "green")
    panel.you:SetSize(PlayerDetailPanel.YOU_WIDTH, PlayerDetailPanel.YOU_HEIGHT)
    panel.you:SetPoint("LEFT", panel.name, "RIGHT", Theme.SPACING.s, 0)
    panel.you.label = ui:Text(panel.you, PlayerDetailPanel.YOU, "semibold", "small", "green")
    panel.you.label:SetPoint("CENTER", panel.you, "CENTER", 0, 0)
    panel.you:Hide()
    panel.badgeStar = panel:CreateTexture(nil, "ARTWORK")
    panel.badgeStar:SetTexture(Theme.TEXTURES.star)
    panel.badgeStar:SetVertexColor(Theme.Color("gold"))
    panel.badgeStar:SetSize(PlayerDetailPanel.BADGE_STAR_SIZE, PlayerDetailPanel.BADGE_STAR_SIZE)
    panel.badgeStar:SetPoint("LEFT", panel.name, "RIGHT", Theme.SPACING.s, 0)
    panel.badge = ui:Text(panel, "", "semibold", "small", "gold")
    panel.badge:SetPoint("LEFT", panel.badgeStar, "RIGHT", Theme.SPACING.xs, 0)
    panel.sub = ui:Text(panel, "", "regular", "body", "muted")
    panel.sub:SetPoint("TOPLEFT", panel.name, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    panel.sub:SetPoint("RIGHT", panel, "RIGHT", -pad, 0)
    panel.sub:SetJustifyH("LEFT")
    panel.sub:SetWordWrap(true)
    if type(panel.sub.SetMaxLines) == "function" then
        panel.sub:SetMaxLines(2)
    end

    -- Whisper and Invite on their own row under it.
    panel.invite = ui:Button(panel, "Invite", "secondary", function()
        local view = state.view
        if view ~= nil and view.header.target ~= nil and callbacks.onInvite ~= nil then
            callbacks.onInvite(view.header.target, view)
        end
    end)
    panel.invite:SetWidth(PlayerDetailPanel.BUTTON_WIDTH)
    panel.whisper = ui:Button(panel, "Whisper", "secondary", function()
        local view = state.view
        if view ~= nil and view.header.target ~= nil and callbacks.onWhisper ~= nil then
            callbacks.onWhisper(view.header.target, view)
        end
    end)
    panel.whisper:SetWidth(PlayerDetailPanel.BUTTON_WIDTH)
    panel.whisper:SetPoint("TOPLEFT", panel.sub, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    panel.invite:SetPoint("LEFT", panel.whisper, "RIGHT", Theme.SPACING.s, 0)
    panel.star = ui:IconButton(panel, Theme.TEXTURES.star, PlayerDetailPanel.STAR_SIZE, function()
        local view = state.view
        if view ~= nil and view.header.canToggle and callbacks.onToggleFriend ~= nil then
            callbacks.onToggleFriend(view)
        end
    end)
    panel.star:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -pad, -pad)
    if callbacks.onClose ~= nil then
        panel.close = ui:IconButton(panel, Theme.TEXTURES.close, PlayerDetailPanel.STAR_SIZE, function()
            callbacks.onClose()
        end)
        panel.close:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -pad, -pad)
        ui:Hint(panel.close, callbacks.closeHint)
        panel.close:Hide()
    end
    if callbacks.onActions ~= nil then
        panel.actions = ui:TextButton(panel, PlayerDetailPanel.ACTIONS, PlayerDetailPanel.ACTIONS_WIDTH, function(button)
            if state.view ~= nil then
                callbacks.onActions(button, state.view)
            end
        end)
        panel.actions:SetPoint("RIGHT", panel.star, "LEFT", -Theme.SPACING.xs, 0)
    end
    -- Gold for a Friend, grey to add one, dim when every slot is taken.
    local function tintStar(hovered)
        local header = state.view and state.view.header or {}
        local color = "muted"
        if header.isFriend then
            color = "gold"
        elseif not header.canToggle then
            color = "disabled"
        elseif hovered then
            color = "text"
        end
        panel.star.icon:SetVertexColor(Theme.Color(color))
    end
    panel.star:HookScript("OnEnter", function()
        tintStar(true)
    end)
    panel.star:HookScript("OnLeave", function()
        tintStar(false)
    end)

    -- The tiles, side by side under Whisper and Invite.
    panel.tiles = {}
    local index
    for index = 1, PlayerDetailPanel.TILE_COUNT do
        local box = ui:Panel(panel, { radius = Theme.RADIUS.button, fill = "raised", border = false })
        box:SetHeight(PlayerDetailPanel.TILE_HEIGHT)
        box.label = ui:Text(box, "", "semibold", "small", "label")
        box.label:SetPoint("TOPLEFT", box, "TOPLEFT", Theme.SPACING.s, -Theme.SPACING.s)
        box.value = ui:Text(box, "", "semibold", "body", "text")
        box.value:SetPoint("TOPLEFT", box.label, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
        box.value:SetPoint("RIGHT", box, "RIGHT", -Theme.SPACING.s, 0)
        box.value:SetJustifyH("LEFT")
        box.value:SetWordWrap(false)
        -- A date's tile shows the date itself on hover (fact.hint).
        box:EnableMouse(true)
        ui:Hint(box, nil)
        panel.tiles[index] = box
    end
    -- The tiles sit under Whisper and Invite, or under the sub line when
    -- the ⋯ menu has them instead.
    local tilesUnder = callbacks.onActions ~= nil and panel.sub or panel.whisper
    if callbacks.onActions ~= nil then
        panel.whisper:Hide()
        panel.invite:Hide()
    end
    -- Each tile takes a quarter of the width.
    local function layoutTiles(width)
        local gap = Theme.SPACING.s
        local tileWidth = math.max(1, (width - 2 * pad - (PlayerDetailPanel.TILE_COUNT - 1) * gap)
            / PlayerDetailPanel.TILE_COUNT)
        local tileIndex
        for tileIndex = 1, #panel.tiles do
            local box = panel.tiles[tileIndex]
            box:ClearAllPoints()
            box:SetPoint("TOPLEFT", tilesUnder, "BOTTOMLEFT", (tileIndex - 1) * (tileWidth + gap), -Theme.SPACING.m)
            box:SetWidth(tileWidth)
        end
    end
    layoutTiles(parent:GetWidth() or 0)
    panel:SetScript("OnSizeChanged", function(_, width)
        if type(width) == "number" and width > 0 then
            layoutTiles(width)
        end
    end)

    -- The tabs over a scrolling body.
    panel.tab = PlayerDetailPanel.TABS[1].id
    panel.tabs = ui:Tabs(panel, PlayerDetailPanel.TABS, function(id)
        panel:ShowTab(id)
    end)
    panel.tabs:SetPoint("TOPLEFT", panel.tiles[1], "BOTTOMLEFT", 0, -Theme.SPACING.m)
    panel.tabs:SetPoint("RIGHT", panel, "RIGHT", -pad, 0)
    -- Linked guilds, officers: the placement rule the player breaks, a
    -- red-tinted line under the tabs.
    panel.flag = ui:Panel(panel, { radius = Theme.RADIUS.button, fill = "redSoft", border = true })
    panel.flag:SetBorder("redEdge")
    panel.flag:SetHeight(PlayerDetailPanel.FLAG_HEIGHT)
    panel.flag:SetPoint("TOPLEFT", panel.tabs, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    panel.flag:SetPoint("RIGHT", panel, "RIGHT", -pad, 0)
    panel.flag.icon = panel.flag:CreateTexture(nil, "ARTWORK")
    panel.flag.icon:SetTexture(Theme.TEXTURES.flag)
    panel.flag.icon:SetVertexColor(Theme.Color("red"))
    panel.flag.icon:SetSize(13, 13)
    panel.flag.icon:SetPoint("LEFT", panel.flag, "LEFT", Theme.SPACING.s, 0)
    panel.flag.text = ui:Text(panel.flag, "", "regular", "small", "text")
    panel.flag.text:SetPoint("LEFT", panel.flag.icon, "RIGHT", Theme.SPACING.s, 0)
    panel.flag.text:SetPoint("RIGHT", panel.flag, "RIGHT", -Theme.SPACING.s, 0)
    panel.flag.text:SetJustifyH("LEFT")
    panel.flag.text:SetWordWrap(true)
    panel.flag:Hide()
    local area = ui:frame("ScrollFrame", panel)
    area:SetPoint("TOPLEFT", panel.tabs, "BOTTOMLEFT", 0, -Theme.SPACING.m)
    area:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -pad, pad)
    local list = ui:frame("Frame", area)
    list:SetSize(400, 1)
    area:SetScrollChild(list)
    area:EnableMouseWheel(true)
    area:SetScript("OnMouseWheel", function(self, delta)
        local most = self:GetVerticalScrollRange() or 0
        local scroll = (self:GetVerticalScroll() or 0) - delta * PlayerDetailPanel.SCROLL_STEP
        self:SetVerticalScroll(math.max(0, math.min(most, scroll)))
    end)
    area:SetScript("OnSizeChanged", function(_, width)
        if type(width) == "number" and width > 0 then
            list:SetWidth(width)
        end
    end)
    panel.area, panel.list = area, list
    panel.characterCards, panel.lines, panel.parties, panel.edits = {}, {}, {}, {}
    panel.more = ui:Button(list, "Show more", "secondary", function()
        if state.view ~= nil and callbacks.onMoreGrouped ~= nil then
            callbacks.onMoreGrouped(state.view)
        end
    end)
    panel.more:SetWidth(120)
    panel.more:Hide()
    panel.addAlt = ui:Button(list, PlayerDetailPanel.ADD_ALT, "secondary", function()
        if state.view ~= nil and callbacks.onAddAlt ~= nil then
            callbacks.onAddAlt(state.view)
        end
    end)
    panel.addAlt:SetWidth(PlayerDetailPanel.ADD_ALT_WIDTH)
    panel.addAlt:Hide()
    -- "Your other characters on this computer", each with Add as alt and
    -- Dismiss.
    panel.ownLabel = ui:SectionLabel(list, PlayerDetailPanel.OWN_HEADING)
    panel.ownLabel:Hide()
    -- Linked guilds: a heading over each guild's characters.
    panel.groupLabels = {}
    panel.ownRows = {}
    -- "Waiting for an officer": the user's requests no officer's add-on has
    -- applied yet, each with Undo.
    panel.waitLabel = ui:SectionLabel(list, "")
    panel.waitLabel:Hide()
    panel.waitRows = {}
    -- The Log tab's Guild Log, for officers: its heading, Open in Guild
    -- Log, and the player's entries.
    panel.logLabel = ui:SectionLabel(list, "")
    panel.logLabel:Hide()
    panel.openLog = ui:TextButton(list, PlayerDetailPanel.OPEN_GUILD_LOG, PlayerDetailPanel.OPEN_GUILD_LOG_WIDTH,
        function()
            local log = state.view and state.view.guildLog
            if log ~= nil and callbacks.onOpenGuildLog ~= nil then
                callbacks.onOpenGuildLog(log.search, state.view)
            end
        end)
    panel.openLog:Hide()
    panel.logEntries = {}
    panel.rankRows = {}
    panel.snooze = ui:Button(list, PlayerDetailPanel.SNOOZE, "secondary", function()
        if state.view ~= nil and callbacks.onRankSnooze ~= nil then
            callbacks.onRankSnooze(state.view)
        end
    end)
    panel.snooze:SetWidth(80)
    panel.snooze:Hide()
    panel.menu = ui:ContextMenu(panel)
    panel.prompt = ui:TextPrompt(panel)
    panel.confirm = ui:ConfirmPrompt(panel)

    -- Places `frame` at height `top` of the list, across it, `inset` in
    -- from each side.
    local function place(frame, top, height, inset)
        inset = inset or 0
        frame:ClearAllPoints()
        frame:SetPoint("TOPLEFT", list, "TOPLEFT", inset, -top)
        frame:SetPoint("RIGHT", list, "RIGHT", -inset, 0)
        if height ~= nil then
            frame:SetHeight(height)
        end
        frame:Show()
    end
    -- Line `index` of the Bio and Log tabs, made on first use.
    local function line(index)
        local text = panel.lines[index]
        if text == nil then
            text = ui:Text(list, "", "regular", "body", "text")
            text:SetJustifyH("LEFT")
            text:SetWordWrap(false)
            panel.lines[index] = text
        end
        return text
    end
    -- Row `index` of "Your other characters on this computer", made on
    -- first use: the name, its facts, Add as alt and Dismiss.
    local function ownRow(index)
        local row = panel.ownRows[index]
        if row ~= nil then
            return row
        end
        row = ui:Panel(list, { radius = Theme.RADIUS.button, fill = "surface" })
        row.name = ui:Text(row, "", "semibold", "body", "text")
        row.name:SetPoint("LEFT", row, "LEFT", Theme.SPACING.m, 0)
        row.facts = ui:Text(row, "", "regular", "small", "muted")
        row.facts:SetPoint("LEFT", row.name, "RIGHT", Theme.SPACING.s, 0)
        row.dismiss = ui:Button(row, PlayerDetailPanel.DISMISS, "secondary", function()
            if state.view ~= nil and callbacks.onDismissOwn ~= nil then
                callbacks.onDismissOwn(row.key, state.view)
            end
        end)
        row.dismiss:SetWidth(PlayerDetailPanel.DISMISS_WIDTH)
        row.dismiss:SetPoint("RIGHT", row, "RIGHT", -Theme.SPACING.xs, 0)
        row.adopt = ui:Button(row, PlayerDetailPanel.ADOPT, "primary", function()
            if state.view ~= nil and callbacks.onAdoptOwn ~= nil then
                callbacks.onAdoptOwn(row.key, state.view)
            end
        end)
        row.adopt:SetWidth(PlayerDetailPanel.ADOPT_WIDTH)
        row.adopt:SetPoint("RIGHT", row.dismiss, "LEFT", -Theme.SPACING.xs, 0)
        panel.ownRows[index] = row
        return row
    end
    -- Row `index` of "Waiting for an officer", made on first use: what the
    -- request does and when it was sent, and Undo.
    local function waitRow(index)
        local row = panel.waitRows[index]
        if row ~= nil then
            return row
        end
        row = ui:Panel(list, { radius = Theme.RADIUS.button, fill = "surface", border = "gold" })
        row.text = ui:Text(row, "", "regular", "body", "text")
        row.text:SetPoint("LEFT", row, "LEFT", Theme.SPACING.m, 0)
        row.undo = ui:Button(row, PlayerDetailPanel.UNDO, "secondary", function()
            if state.view ~= nil and callbacks.onUndoRequest ~= nil then
                callbacks.onUndoRequest(row.item, state.view)
            end
        end)
        row.undo:SetWidth(PlayerDetailPanel.DISMISS_WIDTH)
        row.undo:SetPoint("RIGHT", row, "RIGHT", -Theme.SPACING.xs, 0)
        row.text:SetPoint("RIGHT", row.undo, "LEFT", -Theme.SPACING.s, 0)
        row.text:SetJustifyH("LEFT")
        row.text:SetWordWrap(false)
        panel.waitRows[index] = row
        return row
    end
    -- Entry `index` of the Log tab's Guild Log, made on first use, drawn as
    -- the Guild Log page draws its entries.
    local function logEntry(index)
        local row = panel.logEntries[index]
        if row == nil then
            row = addon.GuildLogPage.Entry(ui, list, function(playerId)
                if callbacks.onOpenPlayer ~= nil then
                    callbacks.onOpenPlayer(playerId)
                end
            end, PlayerDetailPanel.GUILD_LOG_DATE_WIDTH)
            panel.logEntries[index] = row
        end
        return row
    end
    -- Characters group heading `index`, made on first use.
    local function groupLabel(index)
        local label = panel.groupLabels[index]
        if label == nil then
            label = ui:SectionLabel(list, "")
            panel.groupLabels[index] = label
        end
        return label
    end
    local function characterCard(index)
        local card = panel.characterCards[index]
        if card == nil then
            local onRightClick
            if callbacks.onCharacterMenu ~= nil then
                onRightClick = function(clicked)
                    if state.view ~= nil and clicked.fields ~= nil then
                        callbacks.onCharacterMenu(clicked, clicked.fields, state.view)
                    end
                end
            end
            local onRoleToggle
            if callbacks.onRoleToggle ~= nil then
                onRoleToggle = function(clicked, role, on)
                    if state.view ~= nil then
                        callbacks.onRoleToggle(role, on, state.view, clicked.fields and clicked.fields.key or nil)
                    end
                end
            end
            card = addon.PlayerCards.Character(ui, list, onRightClick, onRoleToggle)
            panel.characterCards[index] = card
        end
        return card
    end
    -- The Edit button for Bio heading `index`, made on first use.
    local function editButton(index)
        local button = panel.edits[index]
        if button == nil then
            button = ui:TextButton(list, PlayerDetailPanel.EDIT, PlayerDetailPanel.EDIT_WIDTH, function(self)
                if state.view ~= nil and callbacks.onEditProfile ~= nil then
                    callbacks.onEditProfile(self.field, state.view)
                end
            end)
            panel.edits[index] = button
        end
        return button
    end
    -- A Grouped party's title: its date, then its name, dungeon or "Party".
    local function partyTitle(party)
        local date = callbacks.formatDate and callbacks.formatDate(party.at) or nil
        local title = {}
        if date ~= nil then
            table.insert(title, date)
        end
        table.insert(title, party.place or "Party")
        return table.concat(title, DOT)
    end
    -- A Grouped party's right-click menu: Rename... and Delete... (its date
    -- and who was in it never change). Each passes the view it was opened
    -- on, so a refresh to another player can't move it to them.
    local function partyMenu(anchor, party)
        local view = state.view
        local items = {}
        if callbacks.onRenameParty ~= nil then
            table.insert(items, { label = PlayerDetailPanel.RENAME_PARTY, onClick = function()
                panel.prompt:Open({
                    title = "Name this party",
                    text = party.place or "",
                    maxLetters = addon.FellowshipStore.PARTY_NAME_MAX,
                    onSave = function(name)
                        callbacks.onRenameParty(party.entry, name, view)
                    end,
                })
            end })
        end
        if callbacks.onDeleteParty ~= nil then
            table.insert(items, { label = PlayerDetailPanel.DELETE_PARTY, onClick = function()
                panel.confirm:Open({
                    title = PlayerDetailPanel.DELETE_PARTY_TITLE,
                    text = partyTitle(party) .. "\n" .. PlayerDetailPanel.DELETE_PARTY_NOTE,
                    action = "Delete",
                    onConfirm = function()
                        callbacks.onDeleteParty(party.entry, view)
                    end,
                })
            end })
        end
        if items[1] ~= nil then
            panel.menu:Open(anchor, items, partyTitle(party))
        end
    end
    -- A Grouped party: its date and name, dungeon or "Party", then its
    -- members. A right click opens its menu.
    local function partyRow(index)
        local row = panel.parties[index]
        if row == nil then
            row = ui:frame("Button", list)
            ui:Round(row, Theme.RADIUS.card, "surface", "border")
            row:RegisterForClicks("RightButtonUp")
            row:SetScript("OnClick", function(self, button)
                if button == "RightButton" and self.party ~= nil and self.party.entry ~= nil then
                    partyMenu(self, self.party)
                end
            end)
            row.title = ui:Text(row, "", "semibold", "body", "text")
            row.title:SetPoint("TOPLEFT", row, "TOPLEFT", Theme.SPACING.m, -Theme.SPACING.s)
            row.members = ui:Text(row, "", "regular", "body", "muted")
            row.members:SetPoint("TOPLEFT", row.title, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
            row.members:SetPoint("RIGHT", row, "RIGHT", -Theme.SPACING.m, 0)
            row.members:SetJustifyH("LEFT")
            row.members:SetWordWrap(true)
            panel.parties[index] = row
        end
        return row
    end
    local function hideAll(frames)
        local frameIndex
        for frameIndex = 1, #frames do
            frames[frameIndex]:Hide()
        end
    end

    -- Bio and Log rows: section headings, lines, history entries and empty
    -- states.
    local function textRows(rows, top, editable)
        local used, edits = 0, 0
        local rowIndex
        for rowIndex = 1, #(rows or {}) do
            local row = rows[rowIndex]
            used = used + 1
            local text = line(used)
            local words, color, style, size = row.text or "", "text", "regular", "body"
            if row.kind == "section" then
                words, color, style, size = Theme.Label(row.text), "label", "semibold", "small"
                if rowIndex > 1 then
                    top = top + Theme.SPACING.s
                end
            elseif row.kind == "empty" then
                color = "muted"
            elseif row.kind == "history" then
                local parts = { row.name, row.role }
                if row.dates ~= nil and row.dates ~= "" then
                    table.insert(parts, row.dates)
                end
                if row.reason ~= nil and row.reason ~= "" then
                    table.insert(parts, row.reason)
                end
                words = table.concat(parts, DOT)
            end
            Theme.Font(text, style, size, color)
            text:SetText(words)
            text.kind = row.kind
            place(text, top, PlayerDetailPanel.LINE_HEIGHT)
            if editable and row.kind == "section" and row.field ~= nil then
                edits = edits + 1
                local button = editButton(edits)
                button.field = row.field
                button:ClearAllPoints()
                button:SetPoint("RIGHT", list, "RIGHT", 0, 0)
                button:SetPoint("TOP", text, "TOP", 0, 2)
                button:Show()
            end
            top = top + PlayerDetailPanel.LINE_HEIGHT
        end
        return top
    end

    -- The Rank tab ticking `item` for `view` (the shown player when
    -- omitted). A prompt passes the view it was opened on, so a refresh
    -- to another player can't move its Save to them.
    local function tick(item, ticked, note, view)
        view = view or state.view
        if view ~= nil and callbacks.onRankTick ~= nil then
            callbacks.onRankTick(view, item.id, ticked, note)
        end
    end
    -- A click on a check box: unticking, or ticking a check without a
    -- note, at once; one that needs a note asks for it first.
    local function check(item, wanted)
        if not wanted or not item.needsNote then
            tick(item, wanted, nil)
            return
        end
        local view = state.view
        panel.prompt:Open({
            title = item.label .. " for " .. (view and view.header.name or ""),
            maxLetters = PlayerDetailPanel.NOTE_LETTERS,
            onSave = function(note)
                tick(item, true, note, view)
            end,
        })
    end
    -- A failed automated requirement's right-click menu: Override as met...
    -- (with an optional reason), or Remove override for an overridden one.
    local function itemMenu(anchor, item)
        local items = {}
        local view = state.view
        if item.state == addon.RankUpViewModel.MISSING then
            table.insert(items, { label = PlayerDetailPanel.OVERRIDE, onClick = function()
                panel.prompt:Open({
                    title = "Override " .. item.label .. " for " .. (view and view.header.name or "")
                        .. " (reason optional)",
                    maxLetters = PlayerDetailPanel.NOTE_LETTERS,
                    onSave = function(reason)
                        tick(item, true, reason, view)
                    end,
                })
            end })
        elseif item.state == addon.RankUpViewModel.OVERRIDDEN then
            table.insert(items, { label = PlayerDetailPanel.REMOVE_OVERRIDE, onClick = function()
                tick(item, false, nil, view)
            end })
        end
        if items[1] ~= nil then
            panel.menu:Open(anchor, items, item.label)
        end
    end
    -- Requirement row `index` of the Rank tab, made on first use: a check
    -- box for an officer check, then the label and its detail.
    local function rankRow(index)
        local row = panel.rankRows[index]
        if row == nil then
            row = ui:frame("Button", list)
            row:RegisterForClicks("RightButtonUp")
            row:SetScript("OnClick", function(self, button)
                local rank = state.view and state.view.rank
                if button == "RightButton" and self.item ~= nil and not self.item.check and rank ~= nil
                    and rank.editable
                then
                    itemMenu(self, self.item)
                end
            end)
            row.box = ui:CheckBox(row, function(wanted)
                local rank = state.view and state.view.rank
                if row.item ~= nil and rank ~= nil and rank.editable then
                    check(row.item, wanted)
                end
            end)
            row.box:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -2)
            row.label = ui:Text(row, "", "semibold", "body", "text")
            row.label:SetPoint("TOPLEFT", row, "TOPLEFT", addon.Widgets.CHECK_SIZE + Theme.SPACING.s, 0)
            row.label:SetPoint("RIGHT", row, "RIGHT", 0, 0)
            row.label:SetJustifyH("LEFT")
            row.label:SetWordWrap(false)
            row.detail = ui:Text(row, "", "regular", "small", "muted")
            row.detail:SetPoint("TOPLEFT", row.label, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
            row.detail:SetPoint("RIGHT", row, "RIGHT", 0, 0)
            row.detail:SetJustifyH("LEFT")
            row.detail:SetWordWrap(false)
            panel.rankRows[index] = row
        end
        return row
    end
    -- The Rank tab: the status and rank promoted to, who to promote, the
    -- Snooze button for a Due player, then a row per requirement.
    local function rankBody(rank, top)
        local status = rank.statusText .. (rank.rankText and (DOT .. rank.rankText) or "")
        local rows = { { kind = "line", text = status } }
        if rank.promoteText ~= nil and rank.promoteText ~= "" then
            table.insert(rows, { kind = "line", text = "Promote: " .. rank.promoteText })
        end
        if not rank.editable then
            table.insert(rows, { kind = "empty", text = PlayerDetailPanel.READ_ONLY })
        end
        if rank.items[1] == nil then
            table.insert(rows, { kind = "empty", text = PlayerDetailPanel.NO_REQUIREMENTS })
        end
        top = textRows(rows, top)
        if rank.editable and rank.status == addon.RankUpViewModel.DUE then
            panel.snooze:ClearAllPoints()
            panel.snooze:SetPoint("TOPRIGHT", list, "TOPRIGHT", 0, 0)
            panel.snooze:Show()
        end
        top = top + Theme.SPACING.s
        local index
        for index = 1, #rank.items do
            local item = rank.items[index]
            local row = rankRow(index)
            row.item = item
            place(row, top, PlayerDetailPanel.RANK_ROW_HEIGHT)
            setShown(row.box, item.check)
            if item.check then
                row.box:SetChecked(item.checked)
                row.box:EnableMouse(rank.editable == true)
            end
            row.label:SetText(item.label or "")
            row.detail:SetText(item.detail or "")
            row.color = PlayerDetailPanel.RANK_COLORS[item.state] or "muted"
            row.detail:SetTextColor(Theme.Color(row.color))
            top = top + PlayerDetailPanel.RANK_ROW_HEIGHT + Theme.SPACING.xs
        end
        return top
    end
    -- Draws the selected tab's body.
    function panel.refreshBody()
        hideAll(panel.characterCards)
        hideAll(panel.groupLabels)
        hideAll(panel.lines)
        hideAll(panel.parties)
        hideAll(panel.edits)
        hideAll(panel.rankRows)
        panel.more:Hide()
        panel.addAlt:Hide()
        panel.ownLabel:Hide()
        hideAll(panel.ownRows)
        panel.waitLabel:Hide()
        hideAll(panel.waitRows)
        panel.logLabel:Hide()
        panel.openLog:Hide()
        hideAll(panel.logEntries)
        panel.snooze:Hide()
        local view = state.view
        if view == nil then
            return
        end
        local top = 0
        if panel.tab == "characters" then
            local characters = view.characters or {}
            -- Room around each card for the online one's glow, which the
            -- scrolling list would otherwise clip.
            local glow = addon.PlayerCards.CHARACTER_GLOW
            top = glow
            -- Linked guilds: under a heading per guild ("Asgard's Guild ·
            -- Disciple"), then Not in a linked guild.
            local groups = view.characterGroups or { { characters = characters } }
            local cardIndex, groupIndex = 0, nil
            for groupIndex = 1, #groups do
                local group = groups[groupIndex]
                if group.label ~= nil then
                    local label = groupLabel(groupIndex)
                    label:SetText(Theme.Label(group.label))
                    label:ClearAllPoints()
                    label:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -top)
                    label:Show()
                    top = top + PlayerDetailPanel.OWN_LABEL_HEIGHT
                end
                local index
                for index = 1, #group.characters do
                    cardIndex = cardIndex + 1
                    local card = characterCard(cardIndex)
                    place(card, top, addon.PlayerCards.CHARACTER_HEIGHT, glow)
                    card:ShowCharacter(group.characters[index])
                    top = top + addon.PlayerCards.CHARACTER_HEIGHT + glow
                end
            end
            -- Add alt..., right under the cards, for a player the user may
            -- change.
            if view.canEdit == true and callbacks.onAddAlt ~= nil then
                panel.addAlt:ClearAllPoints()
                panel.addAlt:SetPoint("TOPRIGHT", list, "TOPRIGHT", 0, -top - Theme.SPACING.xs)
                panel.addAlt:Show()
                top = top + addon.Widgets.BUTTON_HEIGHT + Theme.SPACING.s
            end
            local suggested = view.suggested or {}
            if suggested[1] ~= nil and callbacks.onAdoptOwn ~= nil then
                panel.ownLabel:ClearAllPoints()
                panel.ownLabel:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -top - Theme.SPACING.xs)
                panel.ownLabel:Show()
                top = top + PlayerDetailPanel.OWN_LABEL_HEIGHT
                local ownIndex
                for ownIndex = 1, #suggested do
                    local row = ownRow(ownIndex)
                    local item = suggested[ownIndex]
                    row.key = item.key
                    row.name:SetText(colored(item.name, item.color))
                    row.facts:SetText(item.facts or "")
                    place(row, top, PlayerDetailPanel.OWN_ROW_HEIGHT)
                    top = top + PlayerDetailPanel.OWN_ROW_HEIGHT + Theme.SPACING.xs
                end
            end
            local waiting = view.waiting or {}
            if waiting[1] ~= nil and callbacks.onUndoRequest ~= nil then
                panel.waitLabel:SetText(Theme.Label(PlayerDetailPanel.WAIT_HEADING) .. DOT .. #waiting)
                panel.waitLabel:ClearAllPoints()
                panel.waitLabel:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -top - Theme.SPACING.xs)
                panel.waitLabel:Show()
                top = top + PlayerDetailPanel.OWN_LABEL_HEIGHT
                local waitIndex
                for waitIndex = 1, #waiting do
                    local row = waitRow(waitIndex)
                    local item = waiting[waitIndex]
                    row.item = item
                    local ago = (item.ago ~= nil and item.ago ~= "") and colored(DOT .. item.ago, "ff858c8a") or ""
                    row.text:SetText((item.text or "") .. ago)
                    place(row, top, PlayerDetailPanel.OWN_ROW_HEIGHT)
                    top = top + PlayerDetailPanel.OWN_ROW_HEIGHT + Theme.SPACING.xs
                end
            end
        elseif panel.tab == "bio" then
            top = textRows(view.bioRows, top, view.canEdit == true and callbacks.onEditProfile ~= nil)
        elseif panel.tab == "grouped" then
            local grouped = view.grouped or { parties = {} }
            if grouped.parties[1] == nil then
                top = textRows({ { kind = "empty", text = grouped.empty } }, top)
            end
            local partyIndex
            for partyIndex = 1, #grouped.parties do
                local party = grouped.parties[partyIndex]
                local row = partyRow(partyIndex)
                row.party = party
                row.title:SetText(partyTitle(party))
                -- Their character in gold, the rest in grey.
                local names = {}
                local memberIndex
                for memberIndex = 1, #party.members do
                    local member = party.members[memberIndex]
                    table.insert(names, member.theirs and colored(member.name, PlayerDetailPanel.THEIRS_COLOR) or member.name)
                end
                row.members:SetText(table.concat(names, ", "))
                local lines = math.max(1, math.ceil(#party.members / 6))
                local height = 2 * Theme.SPACING.s + PlayerDetailPanel.LINE_HEIGHT + Theme.SPACING.xs
                    + lines * PlayerDetailPanel.PARTY_MEMBER_HEIGHT
                place(row, top, height)
                top = top + height + Theme.SPACING.xs
            end
            if grouped.more then
                panel.more:ClearAllPoints()
                panel.more:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -top - Theme.SPACING.xs)
                panel.more:Show()
                top = top + addon.Widgets.BUTTON_HEIGHT + Theme.SPACING.s
            end
        elseif panel.tab == "rank" and view.rank ~= nil then
            top = rankBody(view.rank, top)
        else
            top = textRows(view.logRows, top)
            local log = view.guildLog
            if log ~= nil then
                -- "GUILD LOG · 6 ENTRIES, ALL CHARACTERS", Open in Guild
                -- Log, then each entry, newest first.
                top = top + Theme.SPACING.s
                local count = log.count == 1 and "1 entry" or (tostring(log.count or 0) .. " entries")
                panel.logLabel:SetText(Theme.Label(PlayerDetailPanel.GUILD_LOG .. DOT .. count .. ", all characters"))
                panel.logLabel:ClearAllPoints()
                panel.logLabel:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -top - Theme.SPACING.s)
                panel.logLabel:Show()
                if callbacks.onOpenGuildLog ~= nil then
                    panel.openLog:ClearAllPoints()
                    panel.openLog:SetPoint("RIGHT", list, "RIGHT", 0, 0)
                    panel.openLog:SetPoint("TOP", panel.logLabel, "TOP", 0, 4)
                    panel.openLog:Show()
                end
                top = top + PlayerDetailPanel.GUILD_LOG_LABEL_HEIGHT
                local entryIndex
                for entryIndex = 1, #(log.entries or {}) do
                    local row = logEntry(entryIndex)
                    addon.GuildLogPage.FillEntry(row, log.entries[entryIndex], true)
                    place(row, top, PlayerDetailPanel.GUILD_LOG_ROW_HEIGHT)
                    top = top + PlayerDetailPanel.GUILD_LOG_ROW_HEIGHT
                end
            end
        end
        list:SetHeight(math.max(top, 1))
    end

    -- Shows tab `id` from the top.
    function panel.ShowTab(_, id)
        panel.tab = id
        panel.tabs:Select(id)
        area:SetVerticalScroll(0)
        panel.refreshBody()
    end

    -- The empty state's words.
    panel.hint = ui:Text(panel, "", "regular", "body", "muted")
    panel.hint:SetPoint("TOPLEFT", panel, "TOPLEFT", pad, -pad)
    panel.hint:SetPoint("RIGHT", panel, "RIGHT", -pad, 0)
    panel.hint:SetJustifyH("LEFT")
    panel.hint:SetWordWrap(true)

    local function showParts(shown)
        local parts = { panel.name, panel.sub, panel.star, panel.tabs, panel.area }
        if callbacks.onActions ~= nil then
            table.insert(parts, panel.actions)
        else
            table.insert(parts, panel.whisper)
            table.insert(parts, panel.invite)
        end
        local partIndex
        for partIndex = 1, #parts do
            setShown(parts[partIndex], shown)
        end
        if not shown then
            panel.flag:Hide()
        end
        for partIndex = 1, #panel.tiles do
            setShown(panel.tiles[partIndex], shown)
        end
        setShown(panel.hint, not shown)
    end

    function panel.ShowPlayer(_, view)
        -- Another player starts at the top; the same one (Show more) keeps
        -- its place.
        if state.view == nil or state.view.playerId ~= view.playerId then
            area:SetVerticalScroll(0)
        end
        state.view, panel.view = view, view
        local header = view.header
        showParts(true)
        panel.name:SetText(header.name or "")
        panel.name:SetTextColor(Theme.Color(header.left and "disabled" or "text"))
        -- "You" comes first, then a Friend or Top badge after it.
        setShown(panel.you, view.isSelf == true)
        panel.badgeStar:ClearAllPoints()
        panel.badgeStar:SetPoint("LEFT", view.isSelf and panel.you or panel.name, "RIGHT", Theme.SPACING.s, 0)
        local badge = PlayerDetailPanel.BadgeText(header.badge)
        panel.badge:SetText(badge or "")
        setShown(panel.badge, badge ~= nil)
        setShown(panel.badgeStar, badge ~= nil)
        panel.sub:SetText(subLine(header))
        panel.hint:SetText("")
        panel.whisper:SetActive(header.target ~= nil)
        panel.invite:SetActive(header.target ~= nil)
        panel.star:SetSelected(false)
        tintStar(false)
        local tiles = view.tiles or {}
        local tileIndex
        for tileIndex = 1, #panel.tiles do
            local box, fact = panel.tiles[tileIndex], tiles[tileIndex]
            if fact ~= nil then
                box.label:SetText(Theme.Label(fact.label))
                local mark = fact.verified and (" " .. PlayerDetailPanel.VERIFIED_MARK) or ""
                box.value:SetText((fact.value or "") .. mark)
                box.value:SetTextColor(Theme.Color(fact.notSet and "muted" or "text"))
                box.notSet = fact.notSet
                box.hint = fact.hint
                box:Show()
            else
                box:Hide()
            end
        end
        local count = #(view.characters or {})
        local grouped = view.grouped and view.grouped.total or 0
        panel.tabs:SetLabel("characters", "Characters" .. DOT .. count)
        panel.tabs:SetLabel("grouped", "Grouped" .. DOT .. grouped)
        -- The Rank tab only for those who may see it; a player without it
        -- opens on Characters.
        setShown(panel.tabs.tabs[#panel.tabs.tabs], view.rank ~= nil)
        if panel.tab == "rank" and view.rank == nil then
            panel.tab = PlayerDetailPanel.TABS[1].id
        end
        panel.tabs:Select(panel.tab)
        -- The body starts under the flag line while there is one.
        local flag = type(header.flag) == "string" and header.flag ~= "" and header.flag or nil
        panel.flag.text:SetText(flag or "")
        setShown(panel.flag, flag ~= nil)
        area:SetPoint("TOPLEFT", flag and panel.flag or panel.tabs, "BOTTOMLEFT", 0, -Theme.SPACING.m)
        panel.refreshBody()
        panel:Show()
    end

    -- Shows or hides the X (with onClose), the star moving left of it.
    function panel.SetClosable(_, closable)
        if panel.close == nil then
            return
        end
        setShown(panel.close, closable)
        panel.star:ClearAllPoints()
        if closable then
            panel.star:SetPoint("RIGHT", panel.close, "LEFT", -Theme.SPACING.xs, 0)
        else
            panel.star:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -pad, -pad)
        end
    end

    function panel.ShowEmpty(_, text)
        state.view, panel.view = nil, nil
        showParts(false)
        panel.badge:Hide()
        panel.badgeStar:Hide()
        panel.you:Hide()
        panel.name:SetText("")
        panel.sub:SetText("")
        panel.hint:SetText(text or "")
        panel.refreshBody()
        panel:Show()
    end

    return panel
end
