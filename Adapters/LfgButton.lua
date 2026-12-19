local _, addon = ...

-- The LFG button: a small rounded-square tile with a thin green frame and
-- the tree icon, free on the screen and separate from the minimap icon.
-- It's dragged anywhere, with its place saved per character, and stays put
-- in instances. Right-click gives Open Guild LFG Board, Open Roster, Open
-- Friends, Show Nearby and Hide LFG button.
-- Whether it shows is the caller's (a per-character setting); hidden means
-- "not participating right now", and it never comes back by itself.
--
-- A gold count in its lower corner says how many listed groups the
-- character could join (gray in a full party), and a strong glow says something's new (see
-- LfgDrawerModel, whose view Update draws). Left-click slides the drawer
-- out to its left. Its top is the player's slot: Start a group when
-- they're alone, else their party with its role tiles (theirs glowing
-- white; a click changes a role) and its actions. Under it, the groups
-- that fit them scroll in a short list, one card and a peek of the next:
-- each with its role tiles (hover a filled one for who's in it), a gold
-- star when friends are in it (hover it for their names), and Ask to
-- join. Start a group and List your party open the quick start beside it.
-- Its X closes only the drawer, and a click anywhere else in it that
-- isn't a button opens the Guild LFG Board.
--
-- Made the first time it shows. Like the other adapters, a frame call that
-- fails just leaves it out.
local Theme = addon.Theme

local LfgButton = {
    SIZE = 40,
    ICON_INSET = 7,
    -- Where it starts before it's ever moved: near the minimap.
    DEFAULT_POINT = { point = "TOPRIGHT", relativePoint = "TOPRIGHT", x = -230, y = -30 },
    -- The glow is this many layers of the soft glow: about 3x as strong.
    GLOW_SPREAD = 14,
    GLOW_LAYERS = 3,
    DRAWER_WIDTH = 280,
    DRAWER_GAP = 6,
    -- How far the drawer slides in from.
    SLIDE = 24,
    -- The questions' heights (the party's and Start a group's are laid
    -- out as they show).
    DRAWER_HEIGHTS = { ask = 178, gate = 146, slot = 164 },
    -- The player's slot: Start a group's height, the party's role tiles.
    START_HEIGHT = 52,
    TILE_SIZE = 26,
    -- Groups for you: each card's height and role tiles, the gap between
    -- cards, and the list's height (one card and a peek of the next).
    CARD_HEIGHT = 64,
    -- The nudge card's "needs <roles>" line, under its details.
    NEEDS_LINE = 14,
    CARD_TILE = 20,
    CARD_GAP = 6,
    LIST_HEIGHT = 100,
    -- A section's heading inside the list (Partners).
    SECTION_LABEL_HEIGHT = 22,
    FADE_HEIGHT = 24,
    ASK_WIDTH = 78,
    STAR_SIZE = 11,
    -- I'm available: the button, the strip's Stop, and the form's dungeon
    -- list (AVAILABLE_ROWS rows show; more scroll).
    AVAILABLE_TEXT = "I'm available",
    STOP_AVAILABLE_WIDTH = 44,
    AVAILABLE_ROWS = 8,
    AVAILABLE_ROW_HEIGHT = 22,
    NONE_TEXT = "No groups for you right now",
    SOLO_TEXT = "You're not in a party",
    ASK_GUILD_TEXT = "Ask in guild",
    TOAST_STRATA = "DIALOG",
    STOP_TEXT = "Stop looking",
    WHO_TEXT = "Who might join",
    LIST_TEXT = "List your party",
    ASK_TEXT = "You're leading a party. List it on the Guild LFG Board?",
    GATE_TEXT = "Your party has players from outside the guild. List it on the Guild LFG Board?",
    SLOT_TEXT = "Someone left \226\128\148 fill the empty slot?",
    -- Show Nearby: the names it lists (more are counted), each row's
    -- height, and the levels' column.
    NEARBY_ROWS = 25,
    NEARBY_ROW_HEIGHT = 18,
    LEVEL_WIDTH = 22,
    NEARBY_NONE_TEXT = "No guildmates nearby right now.",
    -- An Ask to join request under the drawer.
    TOAST_HEIGHT = 74,
    -- The quick start: its choices' height, and the dungeons it lists.
    CHOICE_HEIGHT = 44,
    QUICK_ROWS = 10,
    QUICK_ROW_HEIGHT = 26,
    OTHER_DUNGEON_TEXT = "Other\226\128\166",
    SHARE_TEXT = "Share with partners",
    OTHER_DUNGEON_HINT = "Search all dungeons on the LFG Board",
    -- Who might join: its width, each row's height, and the rows it lists
    -- (more are counted).
    WHO_WIDTH = 300,
    -- The party card's "Your role: Healer".
    MY_ROLE_WIDTH = 140,
    -- Each guildmate is a small card, WHO_CARD_GAP apart.
    WHO_ROW_HEIGHT = 38,
    WHO_CARD_GAP = 4,
    WHO_ROWS = 12,
    -- The sections scroll past this height, so an open Up for card's
    -- characters stay reachable.
    WHO_LIST_HEIGHT = 420,
    WHO_NONE_TEXT = "Nobody online fits right now.",
    WHO_OTHER_TEXT = "Who might join is for questing and dungeon groups.",
    -- An Up for card's characters, one line each when it's open.
    UP_FOR_LINE_HEIGHT = 18,
    UP_FOR_HINT = "Click to see their characters; click a character to invite it",
    -- The tags on a row whose guildmate answered a nudge, in the greet
    -- prompts' light blue and light purple. Snoozed reads as Busy.
    REPLY_TAGS = { busy = "|cff4da6ffBusy|r", ignored = "|cffa335eeIgnored|r" },
    TREE_TAG = "|T" .. Theme.TEXTURES.tree .. ":12|t",
    CHECK_HEIGHT = 140,
    RUN_CHOOSE_TEXT = "Choose a dungeon",
    RUN_OPEN_TEXT = "Still open to any",
    -- A request from an AGF invite the player said yes to.
    ACCEPTED_TEXT = "Said yes",
    -- Accept on an alt, and its hint when no alt fits.
    ALT_TEXT = "On an alt",
    ALT_HINT = "Accept on an alt: pick one to log over to",
    NO_ALT_HINT = "None of your alts is in range and plays that role",
    -- A slot held while someone logs over.
    HOLDING_TEXT = "logging over",
    RELEASE_HINT = "Right-click to reopen the slot",
    REOPEN_TEXT = "Reopen slot",
    SNOOZE_TEXT = "Snooze 30 min",
}
addon.LfgButton = LfgButton

local DOT = " \194\183 "

local Button = {}
Button.__index = Button

-- Font string `text` wraps within `width` at spaces, never inside a word.
local function wrapAtWords(text, width)
    text:SetWidth(width)
    text:SetJustifyH("LEFT")
    text:SetWordWrap(true)
    if type(text.SetNonSpaceWrap) == "function" then
        text:SetNonSpaceWrap(false)
    end
end

-- How much taller font string `text` is than `lines` lines of it, as the
-- client lays it out: 0 where the client can't say.
local function extraHeight(text, lines)
    if type(text.GetStringHeight) ~= "function" or type(text.GetNumLines) ~= "function" then
        return 0
    end
    local height, count = text:GetStringHeight(), text:GetNumLines()
    height, count = tonumber(height), tonumber(count)
    if height == nil or count == nil or count <= lines or height <= 0 then
        return 0
    end
    return height * (count - lines) / count
end

-- options:
--   frameName       the button's global name
--   shown           function() -> whether it shows on this character
--   onOpenBoard     function(): the menu's Open Guild LFG Board, and a
--                   click in the drawer
--   onOpenRoster    function(): the menu's Open Roster (the Guild Roster)
--   onOpenFriends   function(): the menu's Open Friends
--   onHide          function(): the menu's Hide LFG button
--   onDrawerOpened  function(): the drawer opened, so what's new is seen
--   onListParty     function(): the leader chose to list their party, or
--                   the player said yes to listing one with outsiders (the
--                   quick start opens next)
--   onNotLooking    function(): the leader said Not looking (or no to
--                   listing a party with outsiders), or closed the drawer
--                   on the question
--   onSnooze        function(): "don't ask for 30 minutes"
--   onFillSlot      function(yes): the answer to "Someone left — fill the
--                   empty slot?"
--   quickStart      function() -> LfgQuickStart.Choices for the player
--   onQuickList     function(purpose, shared) -> true, or false and why:
--                   lists the party for a quick start purpose; `shared` is
--                   the Share with partners tick (nil when it wasn't shown)
--   shareState      function() -> the player's listing's sharing, {
--                   shared, guilds (the connected partner guilds' names) },
--                   while it could be shared, else nil (no shared icon)
--   onToggleShare   function(): the shared icon's click
--   sharing         function() -> { on (the tick's starting value), guilds
--                   (how many partner guilds would see it) } while the
--                   Fellowship has a connected partner, else nil
--   onOpenEditor    function(kind, shared): opens the full board's editor:
--                   on the player's listing (nil, the pencil), the dungeon
--                   search ("dungeon", Other…) or Other ("other"), with the
--                   quick start's Share with partners tick
--   whoMightJoin    function() -> { title, details, sections } for the
--                   player's listing (LfgWhoMightJoin.Sections), or nil
--   onWhoWhisper    function(row): whispers `row`'s guildmate, pre-filled
--                   and unsent, and marks them asked
--   onUpForInvite   function(character, entry): invites an Up for card's character
--                   (an LfgUpFor character line)
--   onStillLooking  function(): the keep-alive check's Still looking
--   onNudgeIgnore   function(listing): a nudge's Ignore (that listing only)
--   onNudgeSnooze   function(listing): a nudge's Snooze (every nudge, 30
--                   minutes)
--   onNudgeDone     function(): a nudge was answered with Ask to join, or
--                   closed
--   canSetRole      function(member) -> whether the player may change
--                   party member `member`'s role
--   roleChoices     function(member) -> LfgRoleChange.Choices for them
--   onSetRole       function(member, role)
--   nearby          function() -> { zone, people = { { name, whisper,
--                   level?, classToken? } } } of guildmates in the player's
--                   zone, or nil; the menu's Show Nearby lists them
--   askRoles        function(listing) -> the open roles the current
--                   character can ask to join a dungeon listing as
--   askDungeons     function(listing) -> the dungeons the current character
--                   may name asking to join an open run (LfgRun.AskChoices)
--   onAsk           function(listing, role?, dungeon?): Ask to join
--   onInviteAnswer  function(answer, alt?): "accepted" or "declined", for a
--                   leader's AGF invite; accepted with `alt` (one of the
--                   invite's `alts`) for Accept on an alt
--   onArrival       function(action): "invite" or "reopen", for "<Alt> is
--                   here — Invite?"
--   onReleaseHold   function(name): the leader right-clicked the slot held
--                   for `name`
--   onRunChoose     function(dungeon?): the runner's "choose a dungeon?"
--                   answer, a dungeon or nil for still open to any
--   onWhisper       function(name): whispers someone
--   onHideGuild     function(guild): hides a partner guild's groups (a
--                   partner group's right-click menu)
--   onEndListing    function(): Stop looking on the player's own listing
--   onAskInGuild    function(line): types `line` into guild chat, unsent;
--                   the drawer's Ask in guild for the player's listed
--                   party with open slots (the party's `guildLine`)
--   onInvite        function(request): the leader invited an asker
--   onDecline       function(request): the leader declined one
--   classColor      function(classToken) -> "ffrrggbb", or nil
--   dungeonIcon     function(name) -> the game's icon for a dungeon, or nil
--   loadPosition    function() -> saved { point, relativePoint, x, y } or nil
--   savePosition    function(position)
function LfgButton.Create(client, options)
    return setmetatable({
        client = client,
        environment = client.environment,
        options = options,
    }, Button)
end

function Button:build()
    local environment = self.environment
    local ui = addon.Widgets.Create(environment)
    self.ui = ui
    local button = environment.CreateFrame("Button", self.options.frameName, environment.UIParent)
    button:SetSize(LfgButton.SIZE, LfgButton.SIZE)
    button:SetFrameStrata("MEDIUM")
    button:SetClampedToScreen(true)
    button:SetMovable(true)
    button:EnableMouse(true)
    button:RegisterForDrag("LeftButton")
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    ui:Round(button, Theme.RADIUS.button, "surface", "green")
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetTexture(Theme.TEXTURES.tree)
    button.icon:SetPoint("TOPLEFT", button, "TOPLEFT", LfgButton.ICON_INSET, -LfgButton.ICON_INSET)
    button.icon:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -LfgButton.ICON_INSET, LfgButton.ICON_INSET)
    self.glow = ui:Glow(button, LfgButton.GLOW_SPREAD, LfgButton.GLOW_LAYERS)
    self.count = ui:CountBadge(button)
    self.count:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 2, -2)
    self.button = button
    self.menu = ui:ContextMenu(environment.UIParent)
    self:buildDrawer()
    self:place()

    local owner = self
    button:SetScript("OnEnter", function(self)
        self:SetFill("raised")
    end)
    button:SetScript("OnLeave", function(self)
        self:SetFill("surface")
    end)
    button:SetScript("OnDragStart", function(self)
        owner.menu:Close()
        self:StartMoving()
    end)
    button:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        owner:savePosition()
    end)
    button:SetScript("OnClick", function(_, mouseButton)
        if mouseButton == "RightButton" then
            owner:OpenMenu()
        else
            owner.menu:Close()
            owner:ToggleDrawer()
        end
    end)
    button:Hide()
    if self.view ~= nil then
        self:Update(self.view)
    end
end

-- The game's tooltip on `frame` with `text`, or hidden for nil.
function Button:tooltip(frame, text)
    local tooltip = self.environment.GameTooltip
    if type(tooltip) ~= "table" then
        return
    end
    if text == nil then
        tooltip:Hide()
        return
    end
    tooltip:SetOwner(frame, "ANCHOR_TOP")
    tooltip:SetText(text, 1, 1, 1, 1, true)
    tooltip:Show()
end

-- Role tiles ---------------------------------------------------------------------

-- One place in a row of role tiles, `size` square: a tile for each role,
-- the one its tile ({ role, filled, who?, you? }, LfgDrawerModel.Tiles')
-- names shown by Fill(tile). Hovering a filled one shows who's in it; a
-- player's own glows white. `onClick(slot)`, when given, runs on a click.
function Button:tileSlot(parent, size, onClick)
    local ui, owner = self.ui, self
    local slot = ui:frame("Frame", parent)
    slot:SetSize(size, size)
    slot.glow = ui:Glow(slot, 5)
    slot.tiles = {}
    local roles = { "tank", "healer", "dps", "any" }
    local index
    for index = 1, #roles do
        local tile = ui:RoleTile(slot, roles[index], size, size)
        tile:ShowIcon()
        tile:SetAllPoints(slot)
        tile:EnableMouse(true)
        tile:SetScript("OnEnter", function(self)
            if slot.data ~= nil and slot.data.filled and slot.data.who ~= nil then
                local role = addon.Widgets.ROLE_LABELS[slot.data.role]
                local text = slot.data.who .. (role and (" \194\183 " .. role) or "")
                if slot.data.holding then
                    text = text .. " \194\183 " .. LfgButton.HOLDING_TEXT
                    if slot.data.member ~= nil and slot.data.member.ownHold then
                        text = text .. "\n" .. LfgButton.RELEASE_HINT
                    end
                end
                owner:tooltip(self, text)
            end
        end)
        tile:SetScript("OnLeave", function()
            owner:tooltip(nil, nil)
        end)
        tile:SetScript("OnMouseUp", function(_, mouseButton)
            -- The leader's right-click on a slot they hold reopens it.
            local data = slot.data
            if mouseButton == "RightButton" and data ~= nil and data.holding and data.member ~= nil
                and data.member.ownHold
            then
                if owner.options.onReleaseHold ~= nil then
                    owner.options.onReleaseHold(data.who)
                end
                return
            end
            if onClick ~= nil then
                onClick(slot)
            end
        end)
        tile:Hide()
        slot.tiles[roles[index]] = tile
    end
    function slot.Fill(_, data)
        slot.data = data
        local role
        for role in pairs(slot.tiles) do
            slot.tiles[role]:Hide()
        end
        local tile = slot.tiles[data.role] or slot.tiles.any
        tile:SetFilled(data.filled)
        -- The player's own: a white outline, a pixel past the edge, and a
        -- white icon, so it stands out from the grey filled ones.
        tile.edgeShape:Place(data.you and -1 or 0, Theme.RADIUS.small + (data.you and 1 or 0))
        tile:SetBorder(data.you and "white" or nil)
        if data.you then
            tile.icon:SetVertexColor(Theme.Color("white"))
        end
        tile.you = data.you == true
        -- Held while they log over: filled, but faded.
        tile:SetAlpha(data.holding and 0.5 or 1)
        tile.holding = data.holding == true
        tile:Show()
        slot.glow:SetGlow(data.you and "white" or nil)
        slot:Show()
    end
    slot:Hide()
    return slot
end

-- Shows `tiles` (LfgDrawerModel.Tiles') on tile `slots`, a row from the
-- first, hiding the rest. Returns how many showed.
local function showTiles(slots, tiles)
    local index
    for index = 1, #slots do
        if tiles[index] ~= nil then
            slots[index]:Fill(tiles[index])
        else
            slots[index].data = nil
            slots[index]:Hide()
        end
    end
    return math.min(#tiles, #slots)
end

-- The drawer -----------------------------------------------------------------------

function Button:buildDrawer()
    local ui, owner = self.ui, self
    local drawer = ui:Panel(self.environment.UIParent, { fill = "background" })
    drawer:SetFrameStrata("MEDIUM")
    drawer:SetWidth(LfgButton.DRAWER_WIDTH)
    drawer:SetClampedToScreen(true)
    drawer:SetPoint("TOPRIGHT", self.button, "TOPLEFT", -LfgButton.DRAWER_GAP, 0)
    drawer:EnableMouse(true)
    -- A click on the drawer itself, not one of its buttons, opens the board.
    drawer:SetScript("OnMouseUp", function()
        owner.options.onOpenBoard()
    end)
    local pad = Theme.SPACING.m
    local inner = LfgButton.DRAWER_WIDTH - 2 * pad
    drawer.heading = ui:SectionLabel(drawer, "Guild LFG")
    drawer.heading:SetPoint("TOPLEFT", drawer, "TOPLEFT", pad, -pad)
    self.drawerClose = ui:IconButton(drawer, Theme.TEXTURES.close, 20, function()
        owner:CloseDrawer()
    end)
    self.drawerClose:SetPoint("TOPRIGHT", drawer, "TOPRIGHT", -Theme.SPACING.xs, -Theme.SPACING.xs)
    -- "4 for you", in gold, by the X.
    drawer.forYou = ui:Text(drawer, "", "semibold", "small", "gold")
    drawer.forYou:SetPoint("RIGHT", self.drawerClose, "LEFT", -Theme.SPACING.xs, 0)

    -- The player's slot, always on top: Start a group, or their party. A
    -- plain card like the groups below it, so its one green button stands
    -- out.
    local slot = ui:Panel(drawer, { fill = "surface", border = "border" })
    slot:SetPoint("TOPLEFT", drawer.heading, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    slot:SetWidth(inner)
    drawer.slot = slot
    drawer.party = ui:Text(slot, "", "semibold", "body", "text")
    drawer.party:SetPoint("TOPLEFT", slot, "TOPLEFT", Theme.SPACING.s + 2, -Theme.SPACING.s - 2)
    drawer.partyDetails = ui:Text(slot, "", "regular", "small", "muted")
    drawer.partyDetails:SetPoint("TOPLEFT", drawer.party, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    self.startButton = ui:Button(slot, "Start a group", "primary", function()
        owner:OpenQuickStart()
    end)
    self.startButton:SetWidth(104)
    self.startButton:SetPoint("TOPRIGHT", slot, "TOPRIGHT", -Theme.SPACING.s,
        -(LfgButton.START_HEIGHT - addon.Widgets.BUTTON_HEIGHT) / 2)
    -- I'm available: the form, under Start a group; while available, a
    -- strip saying what for, with Stop.
    self.availableButton = ui:Button(slot, LfgButton.AVAILABLE_TEXT, "secondary", function()
        owner:OpenAvailable()
    end)
    self.availableButton:SetPoint("TOPLEFT", slot, "TOPLEFT", Theme.SPACING.s, -LfgButton.START_HEIGHT)
    self.availableButton:SetPoint("RIGHT", slot, "RIGHT", -Theme.SPACING.s, 0)
    drawer.availableStrip = ui:Panel(slot, { fill = "raised" })
    drawer.availableStrip:SetHeight(addon.Widgets.BUTTON_HEIGHT)
    drawer.availableStrip:SetPoint("TOPLEFT", slot, "TOPLEFT", Theme.SPACING.s, -LfgButton.START_HEIGHT)
    drawer.availableStrip:SetPoint("RIGHT", slot, "RIGHT", -Theme.SPACING.s, 0)
    self.stopAvailableButton = ui:TextButton(drawer.availableStrip, "Stop", LfgButton.STOP_AVAILABLE_WIDTH, function()
        if owner.options.onStopAvailable ~= nil then
            owner.options.onStopAvailable()
        end
    end)
    self.stopAvailableButton:SetPoint("RIGHT", drawer.availableStrip, "RIGHT", -Theme.SPACING.xs, 0)
    ui:Hint(self.stopAvailableButton, "Guildmates stop seeing you as available.")
    -- The pencil: the form again, filled in, to change what's posted.
    self.editAvailableButton = ui:IconButton(drawer.availableStrip, Theme.TEXTURES.pencil, 18, function()
        owner:OpenAvailable()
    end)
    self.editAvailableButton:SetPoint("RIGHT", self.stopAvailableButton, "LEFT", -Theme.SPACING.xs, 0)
    ui:Hint(self.editAvailableButton, "Change what you're available for")
    drawer.availableText = ui:Text(drawer.availableStrip, "", "regular", "small", "text")
    drawer.availableText:SetPoint("LEFT", drawer.availableStrip, "LEFT", Theme.SPACING.s, 0)
    drawer.availableText:SetPoint("RIGHT", self.editAvailableButton, "LEFT", -Theme.SPACING.xs, 0)
    drawer.availableText:SetJustifyH("LEFT")
    drawer.availableText:SetWordWrap(false)
    drawer.availableStrip:Hide()
    -- Edit (the pencil): the full board's editor on the listing.
    self.editListingButton = ui:IconButton(slot, Theme.TEXTURES.pencil, 22, function()
        owner:CloseDrawer()
        if owner.options.onOpenEditor ~= nil then
            owner.options.onOpenEditor(nil)
        end
    end)
    self.editListingButton:SetPoint("TOPRIGHT", slot, "TOPRIGHT", -Theme.SPACING.xs, -Theme.SPACING.xs)
    ui:Hint(self.editListingButton, "Edit on the LFG Board")
    -- Shared with partners (two rings): its hint names the guilds that see
    -- it, a click switches between shared and Fellowship only.
    self.shareButton = ui:IconButton(slot, Theme.TEXTURES.shared, 22, function()
        if owner.options.onToggleShare ~= nil then
            owner.options.onToggleShare()
        end
    end)
    self.shareButton:SetPoint("RIGHT", self.editListingButton, "LEFT", -Theme.SPACING.xs, 0)
    ui:Hint(self.shareButton, "")
    self.shareButton:Hide()
    -- "Your role: Healer" over a dungeon party's tiles: a click changes it,
    -- as a click on the player's own tile does.
    self.myRoleButton = ui:TextButton(slot, "", LfgButton.MY_ROLE_WIDTH, function()
        local mine = owner:ownTileSlot()
        if mine ~= nil then
            owner:openRoleMenu(mine)
        end
    end)
    self.myRoleButton.label:ClearAllPoints()
    self.myRoleButton.label:SetPoint("LEFT", self.myRoleButton, "LEFT", Theme.SPACING.xs, 0)
    ui:Hint(self.myRoleButton, "Change your role")
    -- The party's role tiles: a click changes a role, as the player may.
    slot.tileSlots = {}
    local index
    for index = 1, 5 do
        slot.tileSlots[index] = self:tileSlot(slot, LfgButton.TILE_SIZE, function(tile)
            owner:openRoleMenu(tile)
        end)
        if index == 1 then
            slot.tileSlots[index]:SetPoint("TOPLEFT", drawer.partyDetails, "BOTTOMLEFT", 0, -Theme.SPACING.s)
        else
            slot.tileSlots[index]:SetPoint("LEFT", slot.tileSlots[index - 1], "RIGHT", 6, 0)
        end
    end
    -- The party's actions: Who might join (an icon), Ask in guild and Stop
    -- looking on a listed party; List your party on one that isn't.
    local half = (inner - 2 * Theme.SPACING.s - addon.Widgets.BUTTON_HEIGHT - 2 * Theme.SPACING.xs) / 2
    self.whoButton = ui:BoxedIconButton(slot, Theme.TEXTURES.person, addon.Widgets.BUTTON_HEIGHT, function()
        owner:OpenWhoMightJoin()
    end)
    ui:Hint(self.whoButton, LfgButton.WHO_TEXT)
    self.askGuildButton = ui:Button(slot, LfgButton.ASK_GUILD_TEXT, "secondary", function(button)
        if button.line ~= nil and owner.options.onAskInGuild ~= nil then
            owner:CloseDrawer()
            owner.options.onAskInGuild(button.line)
        end
    end)
    self.askGuildButton:SetWidth(half)
    self.endListingButton = ui:Button(slot, LfgButton.STOP_TEXT, "secondary", function()
        owner:CloseDrawer()
        if owner.options.onEndListing ~= nil then
            owner.options.onEndListing()
        end
    end)
    ui:Hint(self.endListingButton, "Your party stays together but shows as Playing.")
    self.endListingButton:SetWidth(half)
    -- A raid lists in the full board's editor; a party through the quick
    -- start.
    self.listPartyButton = ui:Button(slot, LfgButton.LIST_TEXT, "primary", function()
        if owner.listPartyRaid then
            owner:CloseDrawer()
            if owner.options.onOpenEditor ~= nil then
                owner.options.onOpenEditor("raid")
            end
            return
        end
        owner:OpenQuickStart()
    end)

    -- Groups for you: a short scrolling list, faded at the bottom.
    drawer.groupsLabel = ui:SectionLabel(drawer, "Groups for you")
    drawer.groupsArea, drawer.groupsList = ui:ScrollList(drawer, LfgButton.CARD_HEIGHT / 2, inner)
    drawer.groupsArea:SetWidth(inner)
    drawer.fade = drawer:CreateTexture(nil, "OVERLAY")
    drawer.fade:SetTexture(Theme.TEXTURES.fade)
    drawer.fade:SetVertexColor(Theme.Color("background"))
    drawer.fade:SetHeight(LfgButton.FADE_HEIGHT)
    drawer.fade:SetPoint("BOTTOMLEFT", drawer.groupsArea, "BOTTOMLEFT", 0, 0)
    drawer.fade:SetPoint("BOTTOMRIGHT", drawer.groupsArea, "BOTTOMRIGHT", 0, 0)
    drawer.empty = ui:Text(drawer, LfgButton.NONE_TEXT, "regular", "body", "muted")
    drawer.cards = {}

    -- Asking the leader: list the party (through the quick start), Not
    -- looking, or don't ask for a while.
    drawer.question = ui:Text(drawer, LfgButton.ASK_TEXT, "regular", "body", "text")
    drawer.question:SetPoint("TOPLEFT", drawer.heading, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    wrapAtWords(drawer.question, inner)
    -- The same Yes and No answer "fill the empty slot?".
    self.listButton = ui:Button(drawer, "Choose what it's for", "primary", function()
        local kind = drawer.kind
        owner:CloseDrawer(true)
        if kind == addon.LfgDrawerModel.SLOT then
            owner.options.onFillSlot(true)
        else
            owner.options.onListParty()
            owner:OpenDrawer()
            owner:OpenQuickStart()
        end
    end)
    self.listButton:SetPoint("TOPLEFT", drawer.question, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    self.listButton:SetPoint("RIGHT", drawer, "RIGHT", -pad, 0)
    self.notLookingButton = ui:Button(drawer, "Not looking", "secondary", function()
        local kind = drawer.kind
        owner:CloseDrawer(true)
        if kind == addon.LfgDrawerModel.SLOT then
            owner.options.onFillSlot(false)
        else
            owner.options.onNotLooking()
        end
    end)
    self.notLookingButton:SetPoint("TOPLEFT", self.listButton, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    self.notLookingButton:SetPoint("RIGHT", drawer, "RIGHT", -pad, 0)
    self.snoozeButton = ui:Button(drawer, "Don't ask for 30 minutes", "secondary", function()
        owner:CloseDrawer(true)
        owner.options.onSnooze()
    end)
    self.snoozeButton:SetPoint("TOPLEFT", self.notLookingButton, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    self.snoozeButton:SetPoint("RIGHT", drawer, "RIGHT", -pad, 0)
    -- The keep-alive check: Still looking and Stop looking, then Who might
    -- join and Ask in guild, two by two. Who might join and Ask in guild
    -- answer it too: whoever's filling the group is still looking.
    local half = (inner - Theme.SPACING.xs) / 2
    -- The availability's check uses the first two: Still available and
    -- Stop.
    self.stillButton = ui:Button(drawer, "Still looking", "primary", function()
        if drawer.kind == addon.LfgDrawerModel.AVAILABLE_CHECK then
            if owner.options.onStillAvailable ~= nil then
                owner.options.onStillAvailable()
            end
        elseif owner.options.onStillLooking ~= nil then
            owner.options.onStillLooking()
        end
    end)
    self.stillButton:SetWidth(half)
    self.stillButton:SetPoint("TOPLEFT", drawer.question, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    self.checkStopButton = ui:Button(drawer, LfgButton.STOP_TEXT, "secondary", function()
        local availability = drawer.kind == addon.LfgDrawerModel.AVAILABLE_CHECK
        owner:CloseDrawer()
        if availability then
            if owner.options.onStopAvailable ~= nil then
                owner.options.onStopAvailable()
            end
        elseif owner.options.onEndListing ~= nil then
            owner.options.onEndListing()
        end
    end)
    self.checkStopButton:SetWidth(half)
    self.checkStopButton:SetPoint("LEFT", self.stillButton, "RIGHT", Theme.SPACING.xs, 0)
    self.checkWhoButton = ui:Button(drawer, LfgButton.WHO_TEXT, "secondary", function()
        if owner.options.onStillLooking ~= nil then
            owner.options.onStillLooking()
        end
        owner:OpenWhoMightJoin()
    end)
    self.checkWhoButton:SetWidth(half)
    self.checkWhoButton:SetPoint("TOPLEFT", self.stillButton, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    self.checkAskButton = ui:Button(drawer, LfgButton.ASK_GUILD_TEXT, "secondary", function(button)
        if button.line ~= nil and owner.options.onAskInGuild ~= nil then
            if owner.options.onStillLooking ~= nil then
                owner.options.onStillLooking()
            end
            owner:CloseDrawer()
            owner.options.onAskInGuild(button.line)
        end
    end)
    self.checkAskButton:SetWidth(half)
    self.checkAskButton:SetPoint("LEFT", self.checkWhoButton, "RIGHT", Theme.SPACING.xs, 0)
    -- The Swap prompt: Swap and Not now, then Kick <Old> and Invite <New>,
    -- in the same place, each on the leader's own click.
    local function swapAction(name)
        return function()
            if owner.options[name] ~= nil then
                owner.options[name]()
            end
        end
    end
    self.swapButton = ui:Button(drawer, "Swap", "primary", swapAction("onSwap"))
    self.swapButton:SetWidth(half)
    self.swapButton:SetPoint("TOPLEFT", drawer.question, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    self.swapNotNowButton = ui:Button(drawer, "Not now", "secondary", function()
        owner:CloseDrawer(true)
        if owner.options.onSwapNotNow ~= nil then
            owner.options.onSwapNotNow()
        end
    end)
    self.swapNotNowButton:SetWidth(half)
    self.swapNotNowButton:SetPoint("LEFT", self.swapButton, "RIGHT", Theme.SPACING.xs, 0)
    self.kickButton = ui:Button(drawer, "Kick", "secondary", swapAction("onSwapKick"))
    self.kickButton:SetWidth(half)
    self.kickButton:SetPoint("TOPLEFT", drawer.question, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    self.swapInviteButton = ui:Button(drawer, "Invite", "primary", swapAction("onSwapInvite"))
    self.swapInviteButton:SetWidth(half)
    -- A run's "choose a dungeon?": a menu of its dungeons (the most picked
    -- first), and Still open to any.
    self.runChooseButton = ui:Button(drawer, LfgButton.RUN_CHOOSE_TEXT, "primary", function(button)
        local choices = owner.runChoices or {}
        local items = {}
        local index
        for index = 1, #choices do
            local dungeon = choices[index].dungeon
            items[index] = { label = choices[index].label, onClick = function()
                if owner.options.onRunChoose ~= nil then
                    owner.options.onRunChoose(dungeon)
                end
            end }
        end
        if items[1] ~= nil then
            owner.menu:Open(button, items)
        end
    end)
    self.runChooseButton:SetWidth(half)
    self.runChooseButton:SetPoint("TOPLEFT", drawer.question, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    self.runOpenButton = ui:Button(drawer, LfgButton.RUN_OPEN_TEXT, "secondary", function()
        if owner.options.onRunChoose ~= nil then
            owner.options.onRunChoose(nil)
        end
    end)
    self.runOpenButton:SetWidth(half)
    self.runOpenButton:SetPoint("LEFT", self.runChooseButton, "RIGHT", Theme.SPACING.xs, 0)
    -- A leader's AGF invite: Accept, Accept on an alt (a menu of the alts
    -- that fit) and Decline.
    local function inviteAnswer(answer)
        return function()
            if owner.options.onInviteAnswer ~= nil then
                owner.options.onInviteAnswer(answer)
            end
        end
    end
    local third = (inner - 2 * Theme.SPACING.xs) / 3
    self.inviteAcceptButton = ui:Button(drawer, "Accept", "primary", inviteAnswer("accepted"))
    self.inviteAcceptButton:SetWidth(third)
    self.inviteAcceptButton:SetPoint("TOPLEFT", drawer.question, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    self.inviteAltButton = ui:Button(drawer, LfgButton.ALT_TEXT, "secondary", function(button)
        local alts = owner.inviteAlts or {}
        local items = {}
        local index
        for index = 1, #alts do
            local alt = alts[index].alt
            items[index] = { label = alts[index].label, onClick = function()
                if owner.options.onInviteAnswer ~= nil then
                    owner.options.onInviteAnswer("accepted", alt)
                end
            end }
        end
        if items[1] ~= nil then
            owner.menu:Open(button, items)
        end
    end)
    self.inviteAltButton:SetWidth(third)
    self.inviteAltButton:SetPoint("LEFT", self.inviteAcceptButton, "RIGHT", Theme.SPACING.xs, 0)
    ui:Hint(self.inviteAltButton, LfgButton.ALT_HINT)
    self.inviteDeclineButton = ui:Button(drawer, "Decline", "secondary", inviteAnswer("declined"))
    self.inviteDeclineButton:SetWidth(third)
    self.inviteDeclineButton:SetPoint("LEFT", self.inviteAltButton, "RIGHT", Theme.SPACING.xs, 0)
    -- "<Alt> is here — Invite?": Invite, and Reopen slot.
    local function arrival(action)
        return function()
            if owner.options.onArrival ~= nil then
                owner.options.onArrival(action)
            end
        end
    end
    self.arrivalInviteButton = ui:Button(drawer, "Invite", "primary", arrival("invite"))
    self.arrivalInviteButton:SetWidth(half)
    self.arrivalInviteButton:SetPoint("TOPLEFT", drawer.question, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    self.arrivalReopenButton = ui:Button(drawer, LfgButton.REOPEN_TEXT, "secondary", arrival("reopen"))
    self.arrivalReopenButton:SetWidth(half)
    self.arrivalReopenButton:SetPoint("LEFT", self.arrivalInviteButton, "RIGHT", Theme.SPACING.xs, 0)

    -- A nudge: the new group's card, its note, Ask to join as the role the
    -- player would take, then Ignore and Snooze.
    drawer.nudgeCard = self:newCard(drawer)
    drawer.nudgeCard:SetPoint("TOPLEFT", drawer.heading, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    drawer.nudgeCard:SetWidth(inner)
    drawer.nudgeCard.ask:Hide()
    -- "needs <roles>" gets its own line, so it never runs off the card.
    drawer.nudgeCard.needs = ui:Text(drawer.nudgeCard, "", "regular", "small", "muted")
    drawer.nudgeCard.needs:SetPoint("TOPLEFT", drawer.nudgeCard.sub, "BOTTOMLEFT", 0, -2)
    drawer.nudgeCard.needs:SetWidth(inner - 3 * Theme.SPACING.s - 24)
    drawer.nudgeCard.needs:SetJustifyH("LEFT")
    drawer.nudgeCard.needs:SetWordWrap(false)
    drawer.nudgeNote = ui:Text(drawer, "", "italic", "small", "muted")
    drawer.nudgeNote:SetPoint("TOPLEFT", drawer.nudgeCard, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    wrapAtWords(drawer.nudgeNote, inner)
    self.nudgeAskButton = ui:Button(drawer, "Ask to join", "primary", function(button)
        local listing, role = button.listing, button.role
        if not listing then
            return
        end
        -- An open run: any dungeon, or one of its own, as on its card.
        local dungeons = listing.acceptsAsk and listing.kind == "run" and owner.options.askDungeons
            and owner.options.askDungeons(listing) or {}
        if dungeons[1] ~= nil then
            owner.menu:Open(button, addon.LfgRun.AskItems(dungeons, function(dungeon)
                owner:CloseDrawer(true)
                owner.options.onAsk(listing, nil, dungeon)
                if owner.options.onNudgeDone ~= nil then
                    owner.options.onNudgeDone()
                end
            end))
            return
        end
        owner:CloseDrawer(true)
        if listing.acceptsAsk then
            owner.options.onAsk(listing, role)
        else
            owner.options.onWhisper(listing.sender)
        end
        if owner.options.onNudgeDone ~= nil then
            owner.options.onNudgeDone()
        end
    end)
    self.nudgeAskButton:SetWidth(inner)
    self.nudgeIgnoreButton = ui:Button(drawer, "Ignore", "secondary", function()
        local listing = owner.nudgeAskButton.listing
        owner:CloseDrawer(true)
        if listing and owner.options.onNudgeIgnore ~= nil then
            owner.options.onNudgeIgnore(listing)
        end
    end)
    self.nudgeIgnoreButton:SetWidth(half)
    self.nudgeIgnoreButton:SetPoint("TOPLEFT", self.nudgeAskButton, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    self.nudgeSnoozeButton = ui:Button(drawer, LfgButton.SNOOZE_TEXT, "secondary", function()
        local listing = owner.nudgeAskButton.listing
        owner:CloseDrawer(true)
        if listing and owner.options.onNudgeSnooze ~= nil then
            owner.options.onNudgeSnooze(listing)
        end
    end)
    self.nudgeSnoozeButton:SetWidth(half)
    self.nudgeSnoozeButton:SetPoint("LEFT", self.nudgeIgnoreButton, "RIGHT", Theme.SPACING.xs, 0)
    -- Someone left: what the open slot would be posted as.
    drawer.slotDetails = ui:Text(drawer, "", "regular", "small", "muted")
    drawer.slotDetails:SetPoint("TOPLEFT", drawer.question, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    drawer.slotDetails:SetWidth(inner)

    -- Show Nearby (the button's menu): the guildmates in the player's zone,
    -- as the board's Nearby tab lists them, each name opening a menu to
    -- whisper them. Its rows are made as they're needed.
    drawer.nearby = ui:frame("Frame", drawer)
    drawer.nearby:SetPoint("TOPLEFT", drawer.heading, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    drawer.nearby:SetPoint("BOTTOMRIGHT", drawer, "BOTTOMRIGHT", -pad, pad)
    drawer.nearby.rows = {}
    drawer.nearby.empty = ui:Text(drawer.nearby, LfgButton.NEARBY_NONE_TEXT, "regular", "body", "muted")
    drawer.nearby.empty:SetPoint("TOPLEFT", drawer.nearby, "TOPLEFT", 0, 0)
    drawer.nearby.more = ui:Text(drawer.nearby, "", "regular", "small", "label")
    drawer.nearby:Hide()
    self.nameMenu = ui:ContextMenu(self.environment.UIParent)
    self.roleMenu = ui:ContextMenu(self.environment.UIParent)

    -- It slides in from the button's side where the client can animate.
    if type(drawer.CreateAnimationGroup) == "function" then
        local ok, group = pcall(drawer.CreateAnimationGroup, drawer)
        if ok and type(group) == "table" and type(group.CreateAnimation) == "function" then
            local slide = group:CreateAnimation("Translation")
            if type(slide) == "table" then
                slide:SetOffset(-LfgButton.SLIDE, 0)
                slide:SetDuration(0.15)
                self.drawerSlide = group
            end
        end
    end
    drawer:Hide()
    self.drawer = drawer
    self.toasts = {}
end

-- A group card in Groups for you, made on first use and placed in the
-- list.
function Button:card(index)
    local drawer = self.drawer
    local card = drawer.cards[index]
    if card ~= nil then
        return card
    end
    local list = drawer.groupsList
    card = self:newCard(list)
    card:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(index - 1) * (LfgButton.CARD_HEIGHT + LfgButton.CARD_GAP))
    card:SetPoint("RIGHT", list, "RIGHT", 0, 0)
    drawer.cards[index] = card
    return card
end

-- A group card on `parent`: the dungeon's icon (the tree for any other
-- group), what it is with a gold star when friends are in it, "leader ·
-- size · range", Ask to join, and its role tiles.
function Button:newCard(parent)
    local ui, owner = self.ui, self
    local card = ui:Panel(parent, { fill = "raised" })
    card:SetHeight(LfgButton.CARD_HEIGHT)
    local pad = Theme.SPACING.s
    card.icon = card:CreateTexture(nil, "ARTWORK")
    card.icon:SetSize(24, 24)
    card.icon:SetPoint("TOPLEFT", card, "TOPLEFT", pad, -pad)
    card.name = ui:Text(card, "", "semibold", "body", "text")
    card.name:SetPoint("TOPLEFT", card.icon, "TOPRIGHT", pad, 1)
    -- The friends' star, after the name; hovering it lists them.
    card.star = ui:frame("Button", card)
    card.star:SetSize(LfgButton.STAR_SIZE, LfgButton.STAR_SIZE)
    card.star:SetPoint("LEFT", card.name, "RIGHT", 4, 0)
    card.star.texture = card.star:CreateTexture(nil, "ARTWORK")
    card.star.texture:SetAllPoints(card.star)
    card.star.texture:SetTexture(Theme.TEXTURES.star)
    card.star.texture:SetVertexColor(Theme.Color("gold"))
    card.star:SetScript("OnEnter", function(self)
        if self.friends ~= nil and self.friends[1] ~= nil then
            owner:tooltip(self, "Friends here: " .. table.concat(self.friends, ", "))
        end
    end)
    card.star:SetScript("OnLeave", function()
        owner:tooltip(nil, nil)
    end)
    card.sub = ui:Text(card, "", "regular", "small", "muted")
    card.sub:SetPoint("TOPLEFT", card.name, "BOTTOMLEFT", 0, -2)
    -- Linked guilds: the leader's guild tag, after the details.
    card.guild = ui:GuildPill(card)
    card.guild:SetPoint("LEFT", card.sub, "RIGHT", 4, 0)
    card.ask = ui:Button(card, "Ask to join", "primary", function(button)
        owner:askOrWhisper(button, button.listing)
    end)
    card.ask:SetWidth(LfgButton.ASK_WIDTH)
    card.ask:SetPoint("TOPRIGHT", card, "TOPRIGHT", -pad, -pad)
    card.tileSlots = {}
    local slot
    for slot = 1, 5 do
        card.tileSlots[slot] = self:tileSlot(card, LfgButton.CARD_TILE)
        if slot == 1 then
            card.tileSlots[slot]:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", pad + 24 + pad, pad)
        else
            card.tileSlots[slot]:SetPoint("LEFT", card.tileSlots[slot - 1], "RIGHT", 5, 0)
        end
    end
    card:Hide()
    -- A right-click on a partner's group: Whisper, or hide its guild.
    card:EnableMouse(true)
    card:SetScript("OnMouseUp", function(self, button)
        if button == "RightButton" and owner:groupMenu(self, self.listing) then
            return
        end
        -- Any other click on a card, as on the drawer: the board.
        owner.options.onOpenBoard()
    end)
    return card
end


-- One Ask to join request under the drawer, made on first use: who, their
-- role and level, and Invite and Decline.
function Button:toast(index)
    local toast = self.toasts[index]
    if toast ~= nil then
        return toast
    end
    local ui, owner, pad = self.ui, self, Theme.SPACING.m
    toast = ui:Panel(self.environment.UIParent, { fill = "background", border = "gold" })
    -- Above the AGF window (HIGH) and every other window, so a request is
    -- never missed.
    toast:SetFrameStrata(LfgButton.TOAST_STRATA)
    toast:SetSize(LfgButton.DRAWER_WIDTH, LfgButton.TOAST_HEIGHT)
    toast:EnableMouse(true)
    if index == 1 then
        toast:SetPoint("TOPRIGHT", self.drawer, "BOTTOMRIGHT", 0, -LfgButton.DRAWER_GAP)
    else
        toast:SetPoint("TOPRIGHT", self.toasts[index - 1], "BOTTOMRIGHT", 0, -LfgButton.DRAWER_GAP)
    end
    toast.name = ui:Text(toast, "", "semibold", "body", "text")
    toast.name:SetPoint("TOPLEFT", toast, "TOPLEFT", pad, -pad)
    toast.details = ui:Text(toast, "", "regular", "small", "muted")
    toast.details:SetPoint("TOPLEFT", toast.name, "BOTTOMLEFT", 0, -2)
    local half = (LfgButton.DRAWER_WIDTH - 2 * pad - Theme.SPACING.s) / 2
    toast.invite = ui:Button(toast, "Invite", "primary", function()
        owner.options.onInvite(toast.request)
    end)
    toast.invite:SetWidth(half)
    toast.invite:SetPoint("BOTTOMLEFT", toast, "BOTTOMLEFT", pad, pad)
    toast.decline = ui:Button(toast, "Decline", "secondary", function()
        owner.options.onDecline(toast.request)
    end)
    toast.decline:SetWidth(half)
    toast.decline:SetPoint("BOTTOMRIGHT", toast, "BOTTOMRIGHT", -pad, pad)
    toast:Hide()
    self.toasts[index] = toast
    return toast
end

-- "Healer, 24" for a request with a role; "Level 24, wants to join"
-- without one.
-- A request's line under the asker's name: "Healer, 60", or "Level 60,
-- wants to join", then their guild when it isn't one of ours (a partner's:
-- "Healer, 60 · Bifrost Wardens").
function LfgButton.RequestDetails(request)
    local text
    if request.role ~= nil then
        text = (addon.Widgets.ROLE_LABELS[request.role] or request.role) .. ", " .. tostring(request.level)
    else
        text = "Level " .. tostring(request.level) .. ", wants to join"
    end
    -- An AGF invite they said yes to: the leader's Invite sends the game's.
    if request.accepted then
        text = LfgButton.ACCEPTED_TEXT .. " \194\183 " .. text
    end
    if type(request.guild) == "string" and request.guild ~= "" then
        text = text .. " \194\183 " .. request.guild
    end
    return text
end
local requestDetails = LfgButton.RequestDetails

-- The requests stacked under the open drawer.
function Button:refreshToasts()
    local requests = self.view and self.view.requests or {}
    local open = self:DrawerOpen()
    local index
    for index = 1, math.max(#requests, #self.toasts) do
        local request = requests[index]
        if request ~= nil and open then
            local toast = self:toast(index)
            toast.request = request
            local color = self.options.classColor and self.options.classColor(request.classToken) or nil
            toast.name:SetText(type(color) == "string" and ("|c" .. color .. request.name .. "|r") or request.name)
            toast.details:SetText(requestDetails(request))
            toast:Show()
        elseif self.toasts[index] ~= nil then
            self.toasts[index].request = false
            self.toasts[index]:Hide()
        end
    end
end

-- Ask to join `listing`: a dungeon's asks pick one open role the current
-- character can play (from a menu when there's a choice); an open run's may
-- name one of its dungeons. A leader who takes no asks is whispered
-- instead.
function Button:askOrWhisper(anchor, listing)
    if type(listing) ~= "table" then
        return
    end
    if not listing.acceptsAsk then
        self.options.onWhisper(listing.sender)
        return
    end
    -- An open run: any dungeon, or one of its own.
    local dungeons = self.options.askDungeons and self.options.askDungeons(listing) or {}
    if dungeons[1] ~= nil then
        self.menu:Open(anchor, addon.LfgRun.AskItems(dungeons, function(dungeon)
            self.options.onAsk(listing, nil, dungeon)
        end))
        return
    end
    if listing.kind ~= "dungeon" then
        self.options.onAsk(listing, nil)
        return
    end
    local roles = self.options.askRoles(listing)
    if #roles == 1 then
        self.options.onAsk(listing, roles[1])
    elseif #roles > 1 then
        local items = {}
        local index
        for index = 1, #roles do
            local role = roles[index]
            items[index] = { label = "Ask as " .. (addon.Widgets.ROLE_LABELS[role] or role), onClick = function()
                self.options.onAsk(listing, role)
            end }
        end
        self.menu:Open(anchor, items)
    end
end

local function setShown(frame, shown)
    if shown then
        frame:Show()
    else
        frame:Hide()
    end
end

-- The range, as "17–26", or nil.
local function rangeText(listing)
    if listing.kind == "run" and addon.LfgRun ~= nil then
        return addon.LfgRun.RangeText(listing.maxLevel)
    end
    if type(listing.minLevel) == "number" and type(listing.maxLevel) == "number" then
        return listing.minLevel .. "\226\128\147" .. listing.maxLevel
    end
    return nil
end

-- `parts` joined with dots, leaving out the empty ones. Its holes (nil
-- parts) make #parts unreliable, so it runs to the highest index.
local function join(parts)
    local last = 0
    local key
    for key in pairs(parts) do
        if type(key) == "number" and key > last then
            last = key
        end
    end
    local kept = {}
    local index
    for index = 1, last do
        if parts[index] ~= nil and parts[index] ~= "" then
            table.insert(kept, parts[index])
        end
    end
    return table.concat(kept, DOT)
end

-- "needs Healer, DPS" for a dungeon's open roles, or nil.
local function needs(listing)
    if listing.kind ~= "dungeon" or listing.openRoles == nil or listing.openRoles[1] == nil then
        return nil
    end
    local names = {}
    local index
    for index = 1, #listing.openRoles do
        names[index] = addon.Widgets.ROLE_LABELS[listing.openRoles[index]] or listing.openRoles[index]
    end
    return "needs " .. table.concat(names, ", ")
end

local function sizeText(listing)
    if listing.kind == "raid" then
        return listing.size .. " players"
    end
    return listing.size .. "/" .. listing.maxSize
end

-- Whether the drawer shows a question (list the party? fill the slot?)
-- in place of the player's slot and the groups.
local function asks(kind)
    return kind == addon.LfgDrawerModel.ASK or kind == addon.LfgDrawerModel.GATE
        or kind == addon.LfgDrawerModel.SLOT or kind == addon.LfgDrawerModel.CHECK
        or kind == addon.LfgDrawerModel.AVAILABLE_CHECK or kind == addon.LfgDrawerModel.SWAP
        or kind == addon.LfgDrawerModel.RUN_CHOICE or kind == addon.LfgDrawerModel.INVITE
        or kind == addon.LfgDrawerModel.ARRIVAL
end

-- Redraws the drawer from the last view.
function Button:refreshDrawer()
    local drawer, view = self.drawer, self.view
    if drawer == nil or view == nil then
        return
    end
    if self.nearbyMode then
        self:refreshNearby()
        self:refreshToasts()
        return
    end
    drawer.nearby:Hide()
    local top = view.top or { kind = addon.LfgDrawerModel.START }
    local kind = top.kind
    drawer.kind = kind
    local asking = asks(kind)
    local slot = kind == addon.LfgDrawerModel.SLOT
    local gate = kind == addon.LfgDrawerModel.GATE or slot
    local headings = { [addon.LfgDrawerModel.PARTY] = top.party ~= nil and top.party.solo and "Open to the guild"
        or "Your party", [addon.LfgDrawerModel.ASK] = "Open to the guild?",
        [addon.LfgDrawerModel.GATE] = "Open to the guild?", [addon.LfgDrawerModel.SLOT] = "Your party",
        [addon.LfgDrawerModel.CHECK] = "Still looking?", [addon.LfgDrawerModel.NUDGE] = "New group for you",
        [addon.LfgDrawerModel.AVAILABLE_CHECK] = "Still available?", [addon.LfgDrawerModel.SWAP] = "Swap?",
        [addon.LfgDrawerModel.RUN_CHOICE] = "Your run", [addon.LfgDrawerModel.INVITE] = "Invite",
        [addon.LfgDrawerModel.ARRIVAL] = "Your party" }
    drawer.heading:SetText(Theme.Label(headings[kind] or "Guild LFG"))
    drawer.forYou:SetText((view.count or 0) > 0 and (view.count .. " for you") or "")
    local nudge = kind == addon.LfgDrawerModel.NUDGE
    setShown(drawer.nudgeCard, nudge)
    setShown(drawer.nudgeNote, nudge)
    setShown(self.nudgeAskButton, nudge)
    setShown(self.nudgeIgnoreButton, nudge)
    setShown(self.nudgeSnoozeButton, nudge)
    if nudge then
        self:refreshNudge(top.card)
        setShown(drawer.question, false)
        setShown(drawer.slotDetails, false)
        setShown(self.listButton, false)
        setShown(self.notLookingButton, false)
        setShown(self.snoozeButton, false)
        setShown(self.stillButton, false)
        setShown(self.checkStopButton, false)
        setShown(self.checkWhoButton, false)
        setShown(self.checkAskButton, false)
        self:showSwap(nil)
        self:showRunChoice(nil)
        self:showInvite(nil)
        self:showArrival(nil)
        drawer.slot:Hide()
        drawer.groupsLabel:Hide()
        drawer.groupsArea:Hide()
        drawer.empty:Hide()
        drawer.fade:Hide()
        self:refreshToasts()
        return
    end
    -- Asking whether to list a party with outsiders, or to fill an empty
    -- slot, is a plain yes or no.
    local availableCheck = kind == addon.LfgDrawerModel.AVAILABLE_CHECK
    local check = kind == addon.LfgDrawerModel.CHECK or availableCheck
    local swap = kind == addon.LfgDrawerModel.SWAP and top.swap or nil
    local runChoice = kind == addon.LfgDrawerModel.RUN_CHOICE and top.runChoice or nil
    local invite = kind == addon.LfgDrawerModel.INVITE and top.invite or nil
    local arrival = kind == addon.LfgDrawerModel.ARRIVAL and top.arrival or nil
    -- Each has its own one row of buttons.
    local own = swap or runChoice or invite or arrival
    drawer.question:SetText(check and top.check.text or slot and LfgButton.SLOT_TEXT or swap and swap.text
        or runChoice and runChoice.text
        or invite and invite.text
        or arrival and arrival.text
        or kind == addon.LfgDrawerModel.GATE and LfgButton.GATE_TEXT or LfgButton.ASK_TEXT)
    setShown(drawer.question, asking)
    setShown(drawer.slotDetails, slot)
    setShown(self.listButton, asking and not check and not own)
    setShown(self.notLookingButton, asking and not check and not own)
    setShown(self.snoozeButton, asking and not gate and not check and not own)
    self:showSwap(swap)
    self:showRunChoice(runChoice)
    self:showInvite(invite)
    self:showArrival(arrival)
    setShown(self.stillButton, check)
    setShown(self.checkStopButton, check)
    setShown(self.checkWhoButton, check and not availableCheck)
    setShown(self.checkAskButton, check and not availableCheck)
    if availableCheck then
        self.stillButton:SetLabel("Still available")
        self.checkStopButton:SetLabel("Stop")
    elseif check then
        local line = top.party and top.party.guildLine or nil
        self.checkAskButton.line = line
        self.checkAskButton:SetActive(line ~= nil)
        self.stillButton:SetLabel("Still looking")
        self.checkStopButton:SetLabel(LfgButton.STOP_TEXT)
        self.checkWhoButton:SetLabel(LfgButton.WHO_TEXT)
        self.checkAskButton:SetLabel(LfgButton.ASK_GUILD_TEXT)
    elseif asking then
        self.listButton:SetLabel(gate and "Yes" or "Choose what it's for")
        self.notLookingButton:SetLabel(gate and "No" or "Not looking")
        self.listButton:ClearAllPoints()
        self.listButton:SetPoint("TOPLEFT", slot and drawer.slotDetails or drawer.question, "BOTTOMLEFT", 0,
            -Theme.SPACING.s)
        self.listButton:SetPoint("RIGHT", drawer, "RIGHT", -Theme.SPACING.m, 0)
    end
    if slot then
        -- Posted as: the purpose and the open role, where they're known.
        local info = top.party or {}
        local role = info.slotRole and ("needs " .. (addon.Widgets.ROLE_LABELS[info.slotRole] or info.slotRole))
        drawer.slotDetails:SetText(join({ info.label or "Playing", role }))
    end
    setShown(drawer.slot, not asking)
    setShown(drawer.groupsLabel, not asking)
    setShown(drawer.groupsArea, not asking)
    if asking then
        drawer.empty:Hide()
        drawer.fade:Hide()
        -- The availability's check, the Swap prompt and the run's choice have
        -- one row of buttons, not two.
        local height = (check or own) and LfgButton.CHECK_HEIGHT or LfgButton.DRAWER_HEIGHTS[kind]
        if availableCheck or own then
            height = height - addon.Widgets.BUTTON_HEIGHT - Theme.SPACING.xs
        end
        drawer:SetHeight(height + extraHeight(drawer.question, 2))
        self:refreshToasts()
        return
    end
    local height = self:refreshSlot(top)
    local pad = Theme.SPACING.m
    local y = pad + 14 + Theme.SPACING.s + height + Theme.SPACING.m
    -- Linked guilds: the groups' first section names itself (Fellowship).
    local first = view.sections ~= nil and view.sections[1] or nil
    drawer.groupsLabel:SetText(Theme.Label(first ~= nil and first.label or "Groups for you"))
    drawer.groupsLabel:ClearAllPoints()
    drawer.groupsLabel:SetPoint("TOPLEFT", drawer, "TOPLEFT", pad, -y)
    y = y + 14 + Theme.SPACING.xs
    local listed = self:refreshCards(view.cards or {}, view.sections)
    drawer.groupsArea:ClearAllPoints()
    drawer.groupsArea:SetPoint("TOPLEFT", drawer, "TOPLEFT", pad, -y)
    drawer.empty:ClearAllPoints()
    drawer.empty:SetPoint("TOPLEFT", drawer, "TOPLEFT", pad, -y)
    drawer.groupsArea:SetHeight(math.max(listed, 1))
    drawer:SetHeight(y + math.max(listed, 16) + pad)
    self:refreshToasts()
end

-- A leader's AGF invite's buttons for `invite` (the drawer model's), or
-- none: Accept and Decline.
function Button:showInvite(invite)
    self.inviteAlts = invite ~= nil and invite.alts or nil
    setShown(self.inviteAcceptButton, invite ~= nil)
    setShown(self.inviteAltButton, invite ~= nil)
    setShown(self.inviteDeclineButton, invite ~= nil)
    if invite ~= nil then
        local any = (invite.alts or {})[1] ~= nil
        self.inviteAltButton:SetActive(any)
        self.inviteAltButton.hint = any and LfgButton.ALT_HINT or LfgButton.NO_ALT_HINT
    end
end

-- "<Alt> is here — Invite?"'s buttons for `arrival` (the drawer model's),
-- or none: Invite and Reopen slot.
function Button:showArrival(arrival)
    setShown(self.arrivalInviteButton, arrival ~= nil)
    setShown(self.arrivalReopenButton, arrival ~= nil)
end

-- The run's "choose a dungeon?" buttons for `runChoice` (the drawer
-- model's), or none: Choose a dungeon (its menu lists `runChoice.choices`)
-- and Still open to any.
function Button:showRunChoice(runChoice)
    self.runChoices = runChoice ~= nil and runChoice.choices or nil
    setShown(self.runChooseButton, runChoice ~= nil)
    setShown(self.runOpenButton, runChoice ~= nil)
    if runChoice ~= nil then
        self.runChooseButton:SetLabel(LfgButton.RUN_CHOOSE_TEXT)
        self.runChooseButton:SetActive((runChoice.choices or {})[1] ~= nil)
        self.runOpenButton:SetLabel(LfgButton.RUN_OPEN_TEXT)
    end
end

-- The Swap prompt's buttons for `swap` (the drawer model's), or none: Swap
-- and Not now while it asks, then Kick <Old> (only while they're in the
-- group, grayed once clicked) and Invite <New> (lit once the kick has had
-- its head start, or at once with the old character gone).
function Button:showSwap(swap)
    local asking = swap ~= nil and swap.state == addon.LfgSwap.ASK
    local swapping = swap ~= nil and not asking
    setShown(self.swapButton, asking)
    setShown(self.swapNotNowButton, asking)
    if asking then
        self.swapButton:SetLabel("Swap")
        self.swapNotNowButton:SetLabel("Not now")
    end
    local buttons = swapping and swap.buttons or nil
    local kick = buttons ~= nil and buttons.kick.shown
    setShown(self.kickButton, kick)
    setShown(self.swapInviteButton, swapping)
    if not swapping then
        return
    end
    self.swapInviteButton:ClearAllPoints()
    if kick then
        self.kickButton:SetLabel("Kick " .. tostring(swap.old.name))
        self.kickButton:SetActive(buttons.kick.active)
        self.swapInviteButton:SetPoint("LEFT", self.kickButton, "RIGHT", Theme.SPACING.xs, 0)
    else
        self.swapInviteButton:SetPoint("TOPLEFT", self.drawer.question, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    end
    self.swapInviteButton:SetLabel("Invite " .. tostring(swap.new.name))
    self.swapInviteButton:SetActive(buttons ~= nil and buttons.invite.active)
end

-- The nudge from `card` (LfgDrawerModel's): the group, its note, and Ask
-- to join as the role the player would take (the first open one they
-- play), or Whisper when the leader takes no asks.
function Button:refreshNudge(card)
    local drawer = self.drawer
    local listing = card.listing
    self:fillCard(drawer.nudgeCard, card)
    drawer.nudgeCard.ask:Hide()
    local wanted = needs(listing)
    drawer.nudgeCard.needs:SetText(wanted or "")
    setShown(drawer.nudgeCard.needs, wanted ~= nil)
    -- The role tiles sit at the card's foot, so they move down with it.
    local cardHeight = LfgButton.CARD_HEIGHT + (wanted ~= nil and LfgButton.NEEDS_LINE or 0)
    drawer.nudgeCard:SetHeight(cardHeight)
    local note = type(listing.note) == "string" and listing.note ~= "" and ("\"" .. listing.note .. "\"") or ""
    drawer.nudgeNote:SetText(note)
    local role
    if listing.kind == "dungeon" and self.options.askRoles ~= nil then
        role = self.options.askRoles(listing)[1]
    end
    self.nudgeAskButton.listing = listing
    self.nudgeAskButton.role = role
    local label
    if not listing.acceptsAsk then
        label = "Whisper " .. tostring(listing.leader)
    elseif role ~= nil then
        label = "Ask to join as " .. (addon.Widgets.ROLE_LABELS[role] or role)
    else
        label = "Ask to join"
    end
    self.nudgeAskButton:SetLabel(label)
    self.nudgeAskButton:SetActive(card.request == nil or card.request.state ~= "pending")
    self.nudgeIgnoreButton:SetLabel("Ignore")
    self.nudgeSnoozeButton:SetLabel(LfgButton.SNOOZE_TEXT)
    local pad = Theme.SPACING.m
    local y = pad + 14 + Theme.SPACING.s + cardHeight + Theme.SPACING.s
    if note ~= "" then
        y = y + 14 + Theme.SPACING.s
    end
    self.nudgeAskButton:ClearAllPoints()
    self.nudgeAskButton:SetPoint("TOPLEFT", drawer, "TOPLEFT", pad, -y)
    y = y + 2 * addon.Widgets.BUTTON_HEIGHT + Theme.SPACING.xs + pad
    drawer:SetHeight(y)
end

-- The player's slot from `top`: Start a group, or their party with its
-- tiles and actions. Returns its height.
function Button:refreshSlot(top)
    local drawer = self.drawer
    local slot = drawer.slot
    local party = top.kind == addon.LfgDrawerModel.PARTY and top.party or nil
    local pad = Theme.SPACING.s
    local inner = LfgButton.DRAWER_WIDTH - 2 * Theme.SPACING.m
    setShown(self.startButton, party == nil)
    local own = party ~= nil and party.own == true
    local listed = party ~= nil and party.listed == true
    setShown(self.editListingButton, own)
    local actions = own and listed
    addon.Widgets.ShowShare(self.shareButton, actions and self.options.shareState and self.options.shareState() or nil)
    setShown(self.whoButton, actions)
    setShown(self.endListingButton, actions)
    local guildLine = actions and party.guildLine or nil
    self.askGuildButton.line = guildLine
    setShown(self.askGuildButton, actions)
    local canList = party ~= nil and not listed and party.canList == true
    setShown(self.listPartyButton, canList)
    self.listPartyRaid = canList and party.kind == "raid"
    local available = party == nil and top.available or nil
    setShown(self.availableButton, party == nil and available == nil)
    setShown(drawer.availableStrip, available ~= nil)
    if party == nil then
        local player = top.player or {}
        drawer.party:SetText(LfgButton.SOLO_TEXT)
        drawer.partyDetails:SetText(join({ player.level and ("Level " .. player.level) or nil, player.zone }))
        showTiles(slot.tileSlots, {})
        setShown(self.myRoleButton, false)
        self.startButton:SetLabel("Start a group")
        if available ~= nil then
            drawer.availableText:SetText("You're available for " .. tostring(available.label))
        else
            self.availableButton:SetLabel(LfgButton.AVAILABLE_TEXT)
        end
        local height = LfgButton.START_HEIGHT + addon.Widgets.BUTTON_HEIGHT + pad
        slot:SetHeight(height)
        return height
    end
    drawer.party:SetText(party.label or "Playing")
    local state = listed and "Open to guild" or "not on the board"
    drawer.partyDetails:SetText(join({ rangeText(party), sizeText(party), state }))
    self.partyTiles = top.tiles or {}
    showTiles(slot.tileSlots, self.partyTiles)
    -- Down the card: the title, its details, the player's role (a dungeon),
    -- the tiles, then the actions.
    local left = Theme.SPACING.s + 2
    local y = pad + 2 + 16 + Theme.SPACING.xs + 14
    local mine = self:ownTileSlot()
    local myRole = mine ~= nil and mine.data.role ~= "any" and mine.data.role or nil
    setShown(self.myRoleButton, myRole ~= nil)
    if myRole ~= nil then
        y = y + Theme.SPACING.s
        self.myRoleButton:ClearAllPoints()
        self.myRoleButton:SetPoint("TOPLEFT", slot, "TOPLEFT", left - Theme.SPACING.xs, -y)
        self.myRoleButton.label:SetText("Your role: |cffffffff" .. (addon.Widgets.ROLE_LABELS[myRole] or myRole) .. "|r")
        y = y + addon.Widgets.BUTTON_HEIGHT - 4
    end
    y = y + Theme.SPACING.s
    slot.tileSlots[1]:ClearAllPoints()
    slot.tileSlots[1]:SetPoint("TOPLEFT", slot, "TOPLEFT", left, -y)
    y = y + LfgButton.TILE_SIZE
    local height = y + pad
    local below = -(y + Theme.SPACING.m)
    if actions then
        self.whoButton:ClearAllPoints()
        self.whoButton:SetPoint("TOPLEFT", slot, "TOPLEFT", pad, below)
        self.askGuildButton:ClearAllPoints()
        self.askGuildButton:SetPoint("LEFT", self.whoButton, "RIGHT", Theme.SPACING.xs, 0)
        self.endListingButton:ClearAllPoints()
        self.endListingButton:SetPoint("LEFT", self.askGuildButton, "RIGHT", Theme.SPACING.xs, 0)
        -- Each button's words are set each time it shows: set only at
        -- build, before the drawer had a size, they showed blank in game
        -- (see Widgets' SetLabel).
        self.askGuildButton:SetLabel(LfgButton.ASK_GUILD_TEXT)
        self.askGuildButton:SetActive(guildLine ~= nil)
        self.endListingButton:SetLabel(LfgButton.STOP_TEXT)
        height = y + Theme.SPACING.m + addon.Widgets.BUTTON_HEIGHT + pad
    elseif canList then
        self.listPartyButton:ClearAllPoints()
        self.listPartyButton:SetPoint("TOPLEFT", slot, "TOPLEFT", pad, below)
        self.listPartyButton:SetPoint("RIGHT", slot, "RIGHT", -pad, 0)
        self.listPartyButton:SetLabel(LfgButton.LIST_TEXT)
        height = y + Theme.SPACING.m + addon.Widgets.BUTTON_HEIGHT + pad
    end
    slot:SetHeight(height)
    return height
end

-- Shows `entry` ({ listing, tiles, friends, request }) on `card`.
function Button:fillCard(card, entry)
    local options = self.options
    local listing = entry.listing
    local icon = listing.kind == "dungeon"
        and (options.dungeonIcon and options.dungeonIcon(listing.purpose) or Theme.TEXTURES.dungeon)
        or Theme.TEXTURES.tree
    card.icon:SetTexture(icon)
    card.iconTexture = icon
    card.name:SetText(addon.LfgListing.Label(listing.kind, listing.purpose))
    card.star.friends = entry.friends or {}
    setShown(card.star, card.star.friends[1] ~= nil)
    card.sub:SetText(join({ listing.leader, sizeText(listing), rangeText(listing) }))
    card.guild:SetTag(entry.guildTag, entry.plainTag)
    card.ask.listing = listing
    card.listing = listing
    if listing.acceptsAsk then
        local label, active = addon.LfgBoard.AskButton(entry.request)
        card.ask:SetLabel(label)
        card.ask:SetActive(active)
    else
        card.ask:SetLabel("Whisper")
        card.ask:SetActive(true)
    end
    showTiles(card.tileSlots, entry.tiles or {})
    card:Show()
end

-- The menu a partner's group opens on a right-click: its leader and guild,
-- Whisper, and Hide groups from <Guild>. True when it opened.
function Button:groupMenu(anchor, listing)
    if type(listing) ~= "table" or listing.scope ~= addon.LfgReach.PARTNER or type(listing.guild) ~= "string" then
        return false
    end
    local options, guild = self.options, listing.guild
    self.nameMenu:Open(anchor, {
        { label = "Whisper", onClick = function()
            if options.onWhisper ~= nil then
                options.onWhisper(listing.sender)
            end
        end },
        { label = "Hide groups from " .. guild, onClick = function()
            if options.onHideGuild ~= nil then
                options.onHideGuild(guild)
            end
        end },
    }, tostring(listing.leader) .. " \194\183 " .. guild)
    return true
end

-- Groups for you: a card per group that fits the player. Returns the
-- list's height: every card while one fits, else one card and a peek of
-- the next, faded at the bottom.
function Button:refreshCards(cards, sections)
    local drawer = self.drawer
    -- The cards by section (LfgDrawerModel's): the first one's heading is
    -- the drawer's own label; each after it (Partners) heads its cards.
    if sections == nil then
        sections = { { cards = cards } }
    end
    local list = drawer.groupsList
    self.sectionLabels = self.sectionLabels or {}
    local y, labels, position = 0, 0, 0
    local index
    for index = 1, #sections do
        local section = sections[index]
        if index > 1 and section.label ~= nil and section.cards[1] ~= nil then
            labels = labels + 1
            local label = self.sectionLabels[labels]
            if label == nil then
                label = self.ui:SectionLabel(list, "")
                self.sectionLabels[labels] = label
            end
            label:SetText(Theme.Label(section.label))
            label:ClearAllPoints()
            label:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(y + Theme.SPACING.xs))
            label:Show()
            y = y + LfgButton.SECTION_LABEL_HEIGHT
        end
        local card
        for card = 1, #section.cards do
            position = position + 1
            local frame = self:card(position)
            frame:ClearAllPoints()
            frame:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -y)
            frame:SetPoint("RIGHT", list, "RIGHT", 0, 0)
            self:fillCard(frame, section.cards[card])
            y = y + LfgButton.CARD_HEIGHT + LfgButton.CARD_GAP
        end
    end
    for index = labels + 1, #self.sectionLabels do
        self.sectionLabels[index]:Hide()
    end
    for index = position + 1, #drawer.cards do
        drawer.cards[index].ask.listing = false
        drawer.cards[index]:Hide()
    end
    setShown(drawer.empty, position == 0)
    setShown(drawer.fade, position > 1)
    if position == 0 then
        return 0
    end
    local all = y - LfgButton.CARD_GAP
    list:SetHeight(all)
    return math.min(all, LfgButton.LIST_HEIGHT)
end

-- The role menu on party tile `tile`: the roles the member may take, their
-- current one greyed, when the player may change it.
-- The party's tile slot showing the player's own role, or nil.
function Button:ownTileSlot()
    local slots = self.drawer and self.drawer.slot.tileSlots or {}
    local index
    for index = 1, #slots do
        local data = rawget(slots[index], "data")
        if type(data) == "table" and data.you then
            return slots[index]
        end
    end
    return nil
end

function Button:openRoleMenu(tile)
    local options = self.options
    local data = tile.data
    local member = data and data.member
    if member == nil or data.role == "any" or options.canSetRole == nil or not options.canSetRole(member)
        or options.roleChoices == nil
    then
        return false
    end
    local choices = options.roleChoices(member) or {}
    local items = {}
    local index
    for index = 1, #choices do
        local role = choices[index].role
        local current = choices[index].current
        items[index] = { label = (addon.Widgets.ROLE_LABELS[role] or role) .. (current and " (current)" or ""),
            disabled = current or nil, onClick = function()
                if options.onSetRole ~= nil then
                    options.onSetRole(member, role)
                end
            end }
    end
    if items[1] == nil then
        return false
    end
    self.roleMenu:Open(tile, items, (data.who or "") .. (data.you and " (you)" or ""))
    return true
end

-- Who might join -------------------------------------------------------------------

-- The Who might join panel, made on first use: the listing on top, then
-- its sections (LfgWhoMightJoin) of guildmates, each row their name (a tree
-- when they have the add-on, a star for a friend, Busy or Ignored when
-- they answered a nudge), their level, class and where they are, and
-- Whisper (Ask, to log over to an alt); greyed when they're in a group,
-- "Asked" once whispered. A legend explains the marks.
function Button:whoPanel()
    if self.who ~= nil then
        return self.who
    end
    local ui, owner = self.ui, self
    local pad = Theme.SPACING.m
    local inner = LfgButton.WHO_WIDTH - 2 * pad
    local who = ui:Panel(self.environment.UIParent, { fill = "background" })
    who:SetFrameStrata("HIGH")
    who:SetWidth(LfgButton.WHO_WIDTH)
    who:SetClampedToScreen(true)
    who:EnableMouse(true)
    who.heading = ui:SectionLabel(who, LfgButton.WHO_TEXT)
    who.heading:SetPoint("TOPLEFT", who, "TOPLEFT", pad, -pad)
    who.close = ui:IconButton(who, Theme.TEXTURES.close, 20, function()
        owner:CloseWhoMightJoin()
    end)
    who.close:SetPoint("TOPRIGHT", who, "TOPRIGHT", -Theme.SPACING.xs, -Theme.SPACING.xs)
    who.title = ui:Text(who, "", "semibold", "body", "text")
    who.title:SetPoint("TOPLEFT", who.heading, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    who.details = ui:Text(who, "", "regular", "small", "muted")
    who.details:SetPoint("TOPLEFT", who.title, "BOTTOMLEFT", 0, -2)
    -- The pencil: change the listing on the full board.
    who.edit = ui:IconButton(who, Theme.TEXTURES.pencil, 22, function()
        owner:CloseWhoMightJoin()
        owner:CloseDrawer()
        if owner.options.onOpenEditor ~= nil then
            owner.options.onOpenEditor(nil)
        end
    end)
    who.edit:SetPoint("TOPRIGHT", who, "TOPRIGHT", -Theme.SPACING.xs - 24, -Theme.SPACING.xs)
    ui:Hint(who.edit, "Change it on the LFG Board")
    -- The sections, in a list that scrolls when they're taller than
    -- WHO_LIST_HEIGHT.
    who.area, who.list = ui:ScrollList(who, LfgButton.WHO_ROW_HEIGHT, inner)
    who.empty = ui:Text(who.list, "", "regular", "body", "muted")
    wrapAtWords(who.empty, inner)
    who.labels = {}
    who.rows = {}
    self.upForCards = {}
    who.more = ui:Text(who.list, "", "regular", "small", "label")
    who.legend = ui:Text(who, "", "regular", "small", "muted")
    wrapAtWords(who.legend, inner)
    who:Hide()
    self.who = who
    return who
end

-- Section heading `index` of the panel, made on first use.
function Button:whoLabel(index)
    local who = self.who
    if who.labels[index] == nil then
        who.labels[index] = self.ui:SectionLabel(who.list, "")
    end
    return who.labels[index]
end

-- Row `index` of the panel, made on first use.
function Button:whoRow(index)
    local who = self.who
    if who.rows[index] ~= nil then
        return who.rows[index]
    end
    local ui, owner = self.ui, self
    local inner = LfgButton.WHO_WIDTH - 2 * Theme.SPACING.m
    local row = ui:frame("Frame", who.list)
    row:SetSize(inner, LfgButton.WHO_ROW_HEIGHT)
    -- A small card with a soft shadow.
    ui:Round(row, Theme.RADIUS.button, "surface", "border")
    ui:Shadow(row, Theme.RADIUS.button)
    row.name = ui:Text(row, "", "semibold", "body", "text")
    row.name:SetPoint("TOPLEFT", row, "TOPLEFT", Theme.SPACING.s, -4)
    row.sub = ui:Text(row, "", "regular", "small", "muted")
    row.sub:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -2)
    row.whisper = ui:Button(row, "Whisper", "secondary", function(button)
        if button.row ~= nil and not button.row.asked and owner.options.onWhoWhisper ~= nil then
            owner.options.onWhoWhisper(button.row)
            owner:refreshWho()
        end
    end)
    row.whisper:SetWidth(74)
    -- Both lines stop short of Whisper, cut with "..." rather than running
    -- under it or out of the panel.
    local textWidth = inner - Theme.SPACING.s - 74 - 2 * Theme.SPACING.xs
    row.name:SetWidth(textWidth)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row.sub:SetWidth(textWidth)
    row.sub:SetJustifyH("LEFT")
    row.sub:SetWordWrap(false)
    row.whisper:SetPoint("RIGHT", row, "RIGHT", -Theme.SPACING.xs, 0)
    who.rows[index] = row
    return row
end

-- `name` in class `class`'s color, where the client gives one.
function Button:classNamed(name, class)
    local color = self.options.classColor and self.options.classColor(class) or nil
    return type(color) == "string" and ("|c" .. color .. name .. "|r") or name
end

-- A row's name line: the name in class color (for a dungeon's rows, the
-- player's alias in plain text: who they are matters more than which
-- character), a tree
-- when they have the add-on, a star for a friend, and Busy or Ignored.
function Button:whoName(row, sectionId)
    local title
    if row.kind == addon.LfgFillCandidates.ALT or sectionId == addon.LfgWhoMightJoin.ONLINE then
        title = tostring(row.label or row.onlineName or row.name)
    else
        title = self:classNamed(row.name, row.class)
    end
    local parts = { title }
    if row.hasAddon then
        table.insert(parts, LfgButton.TREE_TAG)
    end
    if row.starred then
        table.insert(parts, "|cffd9b038*|r")
    end
    if row.reply ~= nil and LfgButton.REPLY_TAGS[row.reply] ~= nil then
        table.insert(parts, LfgButton.REPLY_TAGS[row.reply])
    end
    return table.concat(parts, " ")
end

-- A row's second line: level and class, then where they are (a city), or
-- that they're in a group. A dungeon's rows (online now or on an alt) give
-- the level and character name in class color under the alias, and what
-- an online one plays.
function Button:whoDetails(row, sectionId)
    if row.kind == addon.LfgFillCandidates.ALT then
        return join({ row.level and tostring(row.level) or nil, self:classNamed(row.name, row.class),
            row.inGroup and "In a group" or nil })
    end
    if sectionId == addon.LfgWhoMightJoin.ONLINE then
        -- As an alt's: the character under the alias, then what they play.
        local roles
        if row.roles ~= nil and row.roles[1] ~= nil then
            local names = {}
            local index
            for index = 1, #row.roles do
                names[index] = addon.Widgets.ROLE_LABELS[row.roles[index]] or row.roles[index]
            end
            roles = table.concat(names, ", ")
        end
        return join({ row.level and tostring(row.level) or nil, self:classNamed(row.name, row.class), roles,
            row.inGroup and "In a group" or nil })
    end
    local parts = { join({ row.level and tostring(row.level) or nil, row.className }) }
    if sectionId == addon.LfgWhoMightJoin.CITY then
        table.insert(parts, row.zone)
    end
    if row.inGroup then
        table.insert(parts, "In a group")
    end
    return join(parts)
end

-- Up for card `index` of the panel, made on first use: a Button, clicked
-- to show or hide the player's characters, each a line clicked to invite
-- it.
function Button:whoCard(index)
    local who = self.who
    if self.upForCards[index] ~= nil then
        return self.upForCards[index]
    end
    local ui, owner = self.ui, self
    local inner = LfgButton.WHO_WIDTH - 2 * Theme.SPACING.m
    local card = ui:frame("Button", who.list)
    card:SetWidth(inner)
    ui:Round(card, Theme.RADIUS.button, "surface", "border")
    ui:Shadow(card, Theme.RADIUS.button)
    card.name = ui:Text(card, "", "semibold", "body", "text")
    card.name:SetPoint("TOPLEFT", card, "TOPLEFT", Theme.SPACING.s, -4)
    card.sub = ui:Text(card, "", "regular", "small", "muted")
    card.sub:SetPoint("TOPLEFT", card.name, "BOTTOMLEFT", 0, -2)
    card.count = ui:Text(card, "", "regular", "small", "muted")
    card.count:SetPoint("TOPRIGHT", card, "TOPRIGHT", -Theme.SPACING.s, -6)
    local textWidth = inner - 2 * Theme.SPACING.s - 70
    card.name:SetWidth(textWidth)
    card.name:SetJustifyH("LEFT")
    card.name:SetWordWrap(false)
    card.sub:SetWidth(textWidth)
    card.sub:SetJustifyH("LEFT")
    card.sub:SetWordWrap(false)
    card:SetScript("OnClick", function(self)
        if self.entry ~= nil then
            owner.upForOpen = owner.upForOpen or {}
            owner.upForOpen[self.entry.player] = not owner.upForOpen[self.entry.player] or nil
            owner:refreshWho()
        end
    end)
    ui:Hint(card, LfgButton.UP_FOR_HINT)
    card.lines = {}
    self.upForCards[index] = card
    return card
end

-- Character line `index` of Up for card `card`, made on first use.
function Button:upForLine(card, index)
    if card.lines[index] ~= nil then
        return card.lines[index]
    end
    local ui, owner = self.ui, self
    local line = ui:frame("Button", card)
    line:SetSize(LfgButton.WHO_WIDTH - 2 * Theme.SPACING.m - 2 * Theme.SPACING.s, LfgButton.UP_FOR_LINE_HEIGHT)
    line:SetPoint("TOPLEFT", card, "TOPLEFT", Theme.SPACING.s,
        -(LfgButton.WHO_ROW_HEIGHT + (index - 1) * LfgButton.UP_FOR_LINE_HEIGHT))
    line.text = ui:Text(line, "", "regular", "small", "text")
    line.text:SetPoint("LEFT", line, "LEFT", 0, 0)
    line:SetScript("OnClick", function(self)
        if self.character ~= nil and owner.options.onUpForInvite ~= nil then
            owner.options.onUpForInvite(self.character, card.entry)
        end
    end)
    card.lines[index] = line
    return line
end

-- Draws `entry` (an LfgUpFor entry) on Up for card `index` at `y`; returns
-- the card's height.
function Button:drawUpForCard(index, entry, y)
    local who = self.who
    local card = self:whoCard(index)
    local open = self.upForOpen ~= nil and self.upForOpen[entry.player] == true
    card.entry = entry
    -- A runner's says what a run-through costs.
    card.hint = entry.hint or LfgButton.UP_FOR_HINT
    card:ClearAllPoints()
    card:SetPoint("TOPLEFT", who.list, "TOPLEFT", 0, -y)
    card.name:SetText(self:classNamed(tostring(entry.label), entry.best and entry.best.class))
    card.sub:SetText(addon.Widgets.UpForDetails(entry))
    local characters = entry.characters or {}
    card.count:SetText(#characters > 1 and (#characters .. " characters") or "")
    card:SetAlpha(entry.grayed and 0.5 or 1)
    local shown = open and #characters or 0
    local position
    for position = 1, shown do
        local character = characters[position]
        local line = self:upForLine(card, position)
        line.character = character
        line.text:SetText(addon.Widgets.UpForCharacter(character, function(name, class)
            return self:classNamed(name, class)
        end))
        line:SetAlpha((character.state == addon.LfgUpFor.GRAYED and not entry.grayed) and 0.45 or 1)
        line:Show()
    end
    for position = shown + 1, #card.lines do
        card.lines[position].character = nil
        card.lines[position]:Hide()
    end
    local height = LfgButton.WHO_ROW_HEIGHT + (shown > 0 and (shown * LfgButton.UP_FOR_LINE_HEIGHT + 4) or 0)
    card:SetHeight(height)
    card:Show()
    return height
end

-- Opens Who might join beside the drawer, on the player's listing.
function Button:OpenWhoMightJoin()
    if self.drawer == nil then
        return
    end
    local who = self:whoPanel()
    self:CloseQuickStart()
    self:CloseAvailable()
    who:ClearAllPoints()
    if self:DrawerOpen() then
        who:SetPoint("TOPRIGHT", self.drawer, "TOPLEFT", -LfgButton.DRAWER_GAP, 0)
    else
        who:SetPoint("TOPRIGHT", self.button, "TOPLEFT", -LfgButton.DRAWER_GAP, 0)
    end
    self.whoOpen = true
    self:refreshWho()
    who:Show()
end

function Button:CloseWhoMightJoin()
    self.whoOpen = false
    if self.who ~= nil then
        self.who:Hide()
    end
end

function Button:WhoMightJoinOpen()
    return self.whoOpen == true
end

-- Redraws Who might join from `whoMightJoin()`.
function Button:refreshWho()
    local who = self.who
    if who == nil or not self.whoOpen then
        return
    end
    local view = self.options.whoMightJoin and self.options.whoMightJoin() or nil
    local pad = Theme.SPACING.m
    who.title:SetText(view and view.title or "")
    who.details:SetText(view and view.details or "")
    setShown(who.edit, view ~= nil)
    local sections = view and view.sections or {}
    local top = pad + 14 + Theme.SPACING.s + 16 + 2 + 14 + Theme.SPACING.m
    local list = who.list
    -- Laid out on the list, from its top.
    local y = 0
    local used, labels, cards = 0, 0, 0
    local hidden = 0
    local index
    for index = 1, #sections do
        local section = sections[index]
        labels = labels + 1
        local label = self:whoLabel(labels)
        -- Up for's title counts its players itself.
        label:SetText(Theme.Label(section.id == addon.LfgWhoMightJoin.UP_FOR and section.title
            or (section.title .. " (" .. #section.rows .. ")")))
        label:ClearAllPoints()
        label:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -y)
        label:Show()
        y = y + 14 + Theme.SPACING.xs
        local position
        for position = 1, #section.rows do
            local entry = section.rows[position]
            if used + cards >= LfgButton.WHO_ROWS then
                hidden = hidden + 1
            elseif section.id == addon.LfgWhoMightJoin.UP_FOR then
                cards = cards + 1
                y = y + self:drawUpForCard(cards, entry, y) + LfgButton.WHO_CARD_GAP
            else
                used = used + 1
                local row = self:whoRow(used)
                row:ClearAllPoints()
                row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -y)
                row.name:SetText(self:whoName(entry, section.id))
                row.sub:SetText(self:whoDetails(entry, section.id))
                row:SetAlpha(entry.inGroup and 0.5 or 1)
                row.whisper.row = entry
                if entry.asked then
                    row.whisper:SetLabel("Asked")
                    row.whisper:SetActive(false)
                else
                    row.whisper:SetLabel(entry.kind == addon.LfgFillCandidates.ALT and "Ask" or "Whisper")
                    row.whisper:SetActive(true)
                end
                row:Show()
                y = y + LfgButton.WHO_ROW_HEIGHT + LfgButton.WHO_CARD_GAP
            end
        end
        y = y + Theme.SPACING.s
    end
    for index = labels + 1, #who.labels do
        who.labels[index]:Hide()
    end
    for index = used + 1, #who.rows do
        who.rows[index].whisper.row = false
        who.rows[index]:Hide()
    end
    for index = cards + 1, #self.upForCards do
        self.upForCards[index].entry = nil
        self.upForCards[index]:Hide()
    end
    who.more:ClearAllPoints()
    who.more:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -y)
    who.more:SetText(hidden > 0 and ("and " .. hidden .. " more on the LFG Board") or "")
    if hidden > 0 then
        y = y + 16
    end
    -- Nobody: why.
    local none = sections[1] == nil
    who.empty:SetText(view == nil and "You're not listed." or (view.kind ~= "questing" and view.kind ~= "dungeon")
        and LfgButton.WHO_OTHER_TEXT or LfgButton.WHO_NONE_TEXT)
    setShown(who.empty, none)
    if none then
        who.empty:ClearAllPoints()
        who.empty:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -y)
        y = y + 32
    end
    -- The list as tall as its sections, up to WHO_LIST_HEIGHT; past that
    -- it scrolls.
    local shown = math.min(y, LfgButton.WHO_LIST_HEIGHT)
    list:SetHeight(math.max(1, y))
    who.area:ClearAllPoints()
    who.area:SetPoint("TOPLEFT", who, "TOPLEFT", pad, -top)
    who.area:SetWidth(LfgButton.WHO_WIDTH - 2 * pad)
    who.area:SetHeight(math.max(1, shown))
    local most = math.max(0, y - shown)
    who.area:SetVerticalScroll(math.min(who.area:GetVerticalScroll() or 0, most))
    who.legend:ClearAllPoints()
    who.legend:SetPoint("TOPLEFT", who, "TOPLEFT", pad, -(top + shown))
    who.legend:SetText(LfgButton.TREE_TAG .. " add-on   |cffd9b038*|r friend   greyed: in a group or can't fill a slot")
    who:SetHeight(top + shown + 18 + pad)
end

-- The quick start ------------------------------------------------------------------

-- The quick start popup, made on first use: "What's it for?" with
-- Questing, Dungeon and Other; Dungeon turns it to the dungeons that fit
-- the player's level, with Other… for the board's search.
function Button:quickStartPanel()
    if self.quick ~= nil then
        return self.quick
    end
    local ui, owner = self.ui, self
    local pad = Theme.SPACING.m
    local width = LfgButton.DRAWER_WIDTH
    local inner = width - 2 * pad
    local quick = ui:Panel(self.environment.UIParent, { fill = "background" })
    quick:SetFrameStrata("HIGH")
    quick:SetWidth(width)
    quick:SetClampedToScreen(true)
    quick:EnableMouse(true)
    quick.heading = ui:SectionLabel(quick, "Start a group")
    quick.heading:SetPoint("TOPLEFT", quick, "TOPLEFT", pad, -pad)
    quick.close = ui:IconButton(quick, Theme.TEXTURES.close, 20, function()
        owner:CloseQuickStart()
    end)
    quick.close:SetPoint("TOPRIGHT", quick, "TOPRIGHT", -Theme.SPACING.xs, -Theme.SPACING.xs)
    quick.back = ui:TextButton(quick, "Back", 48, function()
        owner:showQuickPage("main")
    end)
    quick.back:SetPoint("RIGHT", quick.close, "LEFT", -Theme.SPACING.xs, 0)
    quick.title = ui:Text(quick, "What's it for?", "semibold", "title", "text")
    quick.title:SetPoint("TOPLEFT", quick.heading, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    -- A choice: a name over a grey line.
    local function choice(name, onClick)
        local button = ui:frame("Button", quick)
        button:SetSize(inner, LfgButton.CHOICE_HEIGHT)
        ui:Round(button, Theme.RADIUS.button, "raised", "border")
        button.name = ui:Text(button, name, "semibold", "body", "text")
        button.name:SetPoint("TOPLEFT", button, "TOPLEFT", Theme.SPACING.s + 2, -8)
        button.detail = ui:Text(button, "", "regular", "small", "muted")
        button.detail:SetPoint("TOPLEFT", button.name, "BOTTOMLEFT", 0, -2)
        button:SetScript("OnEnter", function(self)
            self:SetFill("hover")
        end)
        button:SetScript("OnLeave", function(self)
            self:SetFill("raised")
        end)
        button:SetScript("OnClick", onClick)
        return button
    end
    -- Questing lists where the player is now: moved since the choice
    -- showed, the new one shows first.
    quick.questing = choice("Questing", function()
        if owner:freshQuickChoices() then
            return
        end
        owner:quickList(addon.LfgQuickStart.Questing(owner.quickChoices and owner.quickChoices.questing))
    end)
    quick.questing:SetPoint("TOPLEFT", quick.title, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    quick.dungeon = choice("Dungeon", function()
        owner:showQuickPage("dungeon")
    end)
    quick.dungeon:SetPoint("TOPLEFT", quick.questing, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    quick.other = choice("Other", function()
        owner:CloseQuickStart()
        owner:CloseDrawer()
        if owner.options.onOpenEditor ~= nil then
            owner.options.onOpenEditor("other", owner:quickShareChoice())
        end
    end)
    quick.other:SetPoint("TOPLEFT", quick.dungeon, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    quick.other.detail:SetText("Raid or anything else: opens the LFG Board")
    -- The dungeons that fit, each a row: its icon, name and range.
    quick.fits = ui:SectionLabel(quick, "")
    quick.fits:SetPoint("TOPLEFT", quick.title, "BOTTOMLEFT", 0, -Theme.SPACING.s)
    quick.rows = {}
    local index
    for index = 1, LfgButton.QUICK_ROWS do
        local row = ui:frame("Button", quick)
        row:SetSize(inner, LfgButton.QUICK_ROW_HEIGHT)
        ui:Round(row, Theme.RADIUS.button, "background", false)
        row:SetPoint("TOPLEFT", quick.fits, "BOTTOMLEFT", 0, -Theme.SPACING.xs - (index - 1) * LfgButton.QUICK_ROW_HEIGHT)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(14, 14)
        row.icon:SetPoint("LEFT", row, "LEFT", Theme.SPACING.s, 0)
        row.name = ui:Text(row, "", "regular", "body", "text")
        row.name:SetPoint("LEFT", row.icon, "RIGHT", Theme.SPACING.s, 0)
        row.range = ui:Text(row, "", "regular", "small", "muted")
        row.range:SetPoint("RIGHT", row, "RIGHT", -Theme.SPACING.s, 0)
        row:SetScript("OnEnter", function(self)
            self:SetFill("green")
        end)
        row:SetScript("OnLeave", function(self)
            self:SetFill("background")
        end)
        row:SetScript("OnClick", function(self)
            if self.dungeon then
                owner:quickList(addon.LfgQuickStart.Dungeon(self.dungeon))
            end
        end)
        quick.rows[index] = row
    end
    quick.otherDungeon = ui:Button(quick, LfgButton.OTHER_DUNGEON_TEXT, "secondary", function()
        owner:CloseQuickStart()
        owner:CloseDrawer()
        if owner.options.onOpenEditor ~= nil then
            owner.options.onOpenEditor("dungeon", owner:quickShareChoice())
        end
    end)
    quick.otherDungeon:SetWidth(inner)
    ui:Hint(quick.otherDungeon, LfgButton.OTHER_DUNGEON_HINT)
    -- Share with partners: shown only while the Fellowship has a connected
    -- partner, starting from the player's setting.
    quick.share = ui:CheckBox(quick, function(wanted)
        owner.quickShared = wanted
        quick.share:SetChecked(wanted)
    end)
    quick.share:SetPoint("TOPLEFT", quick.other, "BOTTOMLEFT", 0, -Theme.SPACING.m)
    quick.shareLabel = ui:Text(quick, LfgButton.SHARE_TEXT, "regular", "body", "text")
    quick.shareLabel:SetPoint("LEFT", quick.share, "RIGHT", Theme.SPACING.s, 0)
    quick.shareCount = ui:Text(quick, "", "regular", "small", "muted")
    quick.shareCount:SetPoint("TOPRIGHT", quick.other, "BOTTOMRIGHT", 0, -Theme.SPACING.m - 1)
    -- Why a choice couldn't list.
    quick.error = ui:Text(quick, "", "regular", "small", "red")
    wrapAtWords(quick.error, inner)
    quick:Hide()
    self.quick = quick
    return quick
end

-- The quick start's Share with partners choice: true or false when its
-- tick showed, else nil (the setting decides).
function Button:quickShareChoice()
    if self.quickSharing == nil then
        return nil
    end
    return self.quickShared == true
end

-- Opens the quick start beside the drawer, on its first page.
function Button:OpenQuickStart()
    if self.drawer == nil then
        return
    end
    self:CloseAvailable()
    local quick = self:quickStartPanel()
    self.quickChoices = self.options.quickStart and self.options.quickStart() or {}
    self.quickSharing = self.options.sharing and self.options.sharing() or nil
    self.quickShared = self.quickSharing ~= nil and self.quickSharing.on == true
    quick:ClearAllPoints()
    if self:DrawerOpen() then
        quick:SetPoint("TOPRIGHT", self.drawer, "TOPLEFT", -LfgButton.DRAWER_GAP, 0)
    else
        quick:SetPoint("TOPRIGHT", self.button, "TOPLEFT", -LfgButton.DRAWER_GAP, 0)
    end
    self:showQuickPage("main")
    quick:Show()
    self.quickOpen = true
end

-- The quick start's choices again, shown when Questing's zone or range
-- changed (the player moved) while its first page is up. Returns whether
-- they changed.
local function questingText(choices)
    local questing = choices and choices.questing
    return questing and join({ questing.zone, rangeText(questing) }) or ""
end

function Button:freshQuickChoices()
    if not self.quickOpen or self.quick == nil or self.quick.page ~= "main" or self.options.quickStart == nil then
        return false
    end
    local choices = self.options.quickStart() or {}
    if questingText(choices) == questingText(self.quickChoices) then
        return false
    end
    self.quickChoices = choices
    self:showQuickPage("main")
    return true
end

function Button:CloseQuickStart()
    self.quickOpen = false
    if self.quick ~= nil then
        self.quick:Hide()
    end
end

function Button:QuickStartOpen()
    return self.quickOpen == true
end

-- Shows the quick start's "main" page (the three choices) or its
-- "dungeon" page (the dungeons that fit).
function Button:showQuickPage(page)
    local quick, choices = self.quick, self.quickChoices or {}
    local main = page == "main"
    quick.page = page
    quick.error:SetText("")
    quick.heading:SetText(Theme.Label(main and "Start a group" or "Dungeon"))
    quick.title:SetText(main and "What's it for?" or "Which dungeon?")
    setShown(quick.back, not main)
    setShown(quick.questing, main)
    setShown(quick.dungeon, main)
    setShown(quick.other, main)
    setShown(quick.fits, not main)
    setShown(quick.otherDungeon, not main)
    local sharingShown = main and self.quickSharing ~= nil
    setShown(quick.share, sharingShown)
    setShown(quick.shareLabel, sharingShown)
    setShown(quick.shareCount, sharingShown)
    local pad = Theme.SPACING.m
    local height
    local last
    if main then
        local questing = choices.questing
        quick.questing.detail:SetText(questing and ("Lists now: " .. join({ questing.zone, rangeText(questing) }))
            or ("Can't list: " .. tostring(choices.reason or addon.LfgQuickStart.NO_ZONE)))
        quick.dungeon.detail:SetText(choices.level and ("One that fits level " .. choices.level) or "Pick one")
        local index
        for index = 1, #quick.rows do
            quick.rows[index].dungeon = false
            quick.rows[index]:Hide()
        end
        last = quick.other
        height = pad + 14 + Theme.SPACING.s + 20 + Theme.SPACING.s + 3 * LfgButton.CHOICE_HEIGHT
            + 2 * Theme.SPACING.xs
        local sharing = self.quickSharing
        if sharing ~= nil then
            quick.share:SetChecked(self.quickShared)
            quick.shareCount:SetText(addon.Widgets.GuildCount(sharing.guilds))
            last = quick.share
            height = height + Theme.SPACING.m + addon.Widgets.CHECK_SIZE
        end
    else
        quick.fits:SetText(Theme.Label(choices.level and ("Fits level " .. choices.level) or "Dungeons"))
        local dungeons = choices.dungeons or {}
        local shown = math.min(#dungeons, LfgButton.QUICK_ROWS)
        local index
        for index = 1, #quick.rows do
            local row, dungeon = quick.rows[index], dungeons[index]
            if index <= shown then
                row.dungeon = dungeon
                local icon = self.options.dungeonIcon and self.options.dungeonIcon(dungeon.name) or Theme.TEXTURES.dungeon
                row.icon:SetTexture(icon)
                row.name:SetText(dungeon.name)
                row.range:SetText(rangeText(dungeon) or "")
                row:Show()
            else
                row.dungeon = false
                row:Hide()
            end
        end
        quick.otherDungeon:ClearAllPoints()
        quick.otherDungeon:SetPoint("TOPLEFT", quick.fits, "BOTTOMLEFT", 0,
            -Theme.SPACING.xs - shown * LfgButton.QUICK_ROW_HEIGHT - Theme.SPACING.xs)
        quick.otherDungeon:SetLabel(LfgButton.OTHER_DUNGEON_TEXT)
        last = quick.otherDungeon
        height = pad + 14 + Theme.SPACING.s + 20 + Theme.SPACING.s + 14 + Theme.SPACING.xs
            + shown * LfgButton.QUICK_ROW_HEIGHT + Theme.SPACING.xs + addon.Widgets.BUTTON_HEIGHT
    end
    quick.error:ClearAllPoints()
    quick.error:SetPoint("TOPLEFT", last, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    quick.lastHeight = height + pad
    quick:SetHeight(quick.lastHeight)
end

-- Lists the party for quick start `purpose`: the popup closes and the
-- drawer shows the listing, or the popup says why it couldn't.
function Button:quickList(purpose, reason)
    local listed = false
    if purpose ~= nil and self.options.onQuickList ~= nil then
        -- Shared or not, when the tick was shown; else nil: the setting
        -- decides.
        listed, reason = self.options.onQuickList(purpose, self:quickShareChoice())
    end
    if listed then
        self:CloseQuickStart()
        -- Questing and dungeon groups go straight on to who might join.
        if purpose.kind == "questing" or purpose.kind == "dungeon" then
            self:OpenWhoMightJoin()
        end
        return true
    end
    self.quick.error:SetText("Can't list: " .. tostring(reason or addon.LfgQuickStart.NO_ZONE) .. ".")
    self.quick:SetHeight(self.quick.lastHeight + 16)
    return false
end

-- I'm available's form, beside the drawer: anything in range or chosen
-- dungeons (those the player's characters fit), a note, Willing to switch
-- to an alt and Share with the Greater Fellowship (unticked to start), then
-- the button that posts it. Made on first use.
function Button:availablePanel()
    if self.availableForm ~= nil then
        return self.availableForm
    end
    local ui, owner = self.ui, self
    local pad = Theme.SPACING.m
    local width = LfgButton.DRAWER_WIDTH
    local inner = width - 2 * pad
    local form = ui:Panel(self.environment.UIParent, { fill = "background" })
    form:SetFrameStrata("HIGH")
    form:SetWidth(width)
    form:SetClampedToScreen(true)
    form:EnableMouse(true)
    form.heading = ui:SectionLabel(form, LfgButton.AVAILABLE_TEXT)
    form.heading:SetPoint("TOPLEFT", form, "TOPLEFT", pad, -pad)
    form.close = ui:IconButton(form, Theme.TEXTURES.close, 20, function()
        owner:CloseAvailable()
    end)
    form.close:SetPoint("TOPRIGHT", form, "TOPRIGHT", -Theme.SPACING.xs, -Theme.SPACING.xs)
    -- A tick with its words on the right.
    local function tick(text, onChange)
        local box = ui:CheckBox(form, onChange)
        box.label = ui:Text(form, text, "regular", "body", "text")
        box.label:SetPoint("LEFT", box, "RIGHT", Theme.SPACING.s, 0)
        return box
    end
    local y = pad + 14 + Theme.SPACING.s
    form.anything = tick("Anything I'm in the level range for", function(wanted)
        owner.availableDraft.anything = wanted
        if wanted then
            owner.availableDraft.dungeons = {}
        end
        owner:showAvailableDraft()
    end)
    form.anything:SetPoint("TOPLEFT", form, "TOPLEFT", pad, -y)
    y = y + addon.Widgets.CHECK_SIZE + Theme.SPACING.m
    form.dungeonsLabel = ui:SectionLabel(form, "Or these dungeons")
    form.dungeonsLabel:SetPoint("TOPLEFT", form, "TOPLEFT", pad, -y)
    y = y + 14 + Theme.SPACING.xs
    local listHeight = LfgButton.AVAILABLE_ROWS * LfgButton.AVAILABLE_ROW_HEIGHT
    form.area, form.list = ui:ScrollList(form, LfgButton.AVAILABLE_ROW_HEIGHT, inner)
    form.area:SetPoint("TOPLEFT", form, "TOPLEFT", pad, -y)
    form.area:SetSize(inner, listHeight)
    form.none = ui:Text(form, "No dungeons fit your characters' levels.", "regular", "small", "muted")
    form.none:SetPoint("TOPLEFT", form.area, "TOPLEFT", 0, -Theme.SPACING.xs)
    form.rows = {}
    y = y + listHeight + Theme.SPACING.m
    form.noteLabel = ui:SectionLabel(form, "Note")
    form.noteLabel:SetPoint("TOPLEFT", form, "TOPLEFT", pad, -y)
    y = y + 14 + Theme.SPACING.xs
    form.note = ui:TextInput(form, inner, addon.LfgProtocol.TEXT_LETTERS, function(text)
        owner.availableDraft.note = text
    end)
    form.note:SetPoint("TOPLEFT", form, "TOPLEFT", pad, -y)
    y = y + addon.Widgets.INPUT_HEIGHT + Theme.SPACING.m
    form.alts = tick("Willing to switch to an alt", function(wanted)
        owner.availableDraft.alts = wanted
        form.alts:SetChecked(wanted)
    end)
    form.alts:SetPoint("TOPLEFT", form, "TOPLEFT", pad, -y)
    y = y + addon.Widgets.CHECK_SIZE + Theme.SPACING.s
    form.share = tick("Share with the Greater Fellowship", function(wanted)
        owner.availableDraft.share = wanted
        form.share:SetChecked(wanted)
    end)
    form.share:SetPoint("TOPLEFT", form, "TOPLEFT", pad, -y)
    ui:Hint(form.share, "Linked guilds always see it; partner guilds only when this is ticked.")
    y = y + addon.Widgets.CHECK_SIZE + Theme.SPACING.m
    form.post = ui:Button(form, LfgButton.AVAILABLE_TEXT, "primary", function()
        owner:postAvailable()
    end)
    form.post:SetPoint("TOPLEFT", form, "TOPLEFT", pad, -y)
    form.post:SetWidth(inner)
    y = y + addon.Widgets.BUTTON_HEIGHT
    -- Why it couldn't post.
    form.error = ui:Text(form, "", "regular", "small", "red")
    form.error:SetPoint("TOPLEFT", form.post, "BOTTOMLEFT", 0, -Theme.SPACING.xs)
    wrapAtWords(form.error, inner)
    form.baseHeight = y + pad
    form:SetHeight(form.baseHeight)
    form:Hide()
    self.availableForm = form
    return form
end

-- The form's `index`th dungeon row, made on first use: a tick, the
-- dungeon's name and its range; a click anywhere on it ticks it.
function Button:availableRow(index)
    local form = self.availableForm
    local row = form.rows[index]
    if row ~= nil then
        return row
    end
    local ui, owner = self.ui, self
    local inner = LfgButton.DRAWER_WIDTH - 2 * Theme.SPACING.m
    row = ui:frame("Button", form.list)
    row:SetSize(inner, LfgButton.AVAILABLE_ROW_HEIGHT)
    row:SetPoint("TOPLEFT", form.list, "TOPLEFT", 0, -(index - 1) * LfgButton.AVAILABLE_ROW_HEIGHT)
    local function toggle()
        if row.dungeon then
            owner:toggleAvailableDungeon(row.dungeon.id)
        end
    end
    row.box = ui:CheckBox(row, toggle)
    row.box:SetPoint("LEFT", row, "LEFT", 0, 0)
    row.name = ui:Text(row, "", "regular", "body", "text")
    row.name:SetPoint("LEFT", row.box, "RIGHT", Theme.SPACING.s, 0)
    row.range = ui:Text(row, "", "regular", "small", "muted")
    row.range:SetPoint("RIGHT", row, "RIGHT", -Theme.SPACING.xs, 0)
    row:SetScript("OnClick", toggle)
    form.rows[index] = row
    return row
end

-- Ticks or unticks dungeon `id` in the draft; a dungeon picked means not
-- "anything".
function Button:toggleAvailableDungeon(id)
    local draft = self.availableDraft
    local kept, found = {}, false
    local index
    for index = 1, #draft.dungeons do
        if draft.dungeons[index] == id then
            found = true
        else
            table.insert(kept, draft.dungeons[index])
        end
    end
    if not found then
        table.insert(kept, id)
        draft.anything = false
    end
    draft.dungeons = kept
    self:showAvailableDraft()
end

-- Shows the draft on the form: the ticks, and the dungeon rows ticked.
function Button:showAvailableDraft()
    local form, draft = self.availableForm, self.availableDraft
    form.anything:SetChecked(draft.anything)
    form.alts:SetChecked(draft.alts)
    form.share:SetChecked(draft.share)
    local picked = {}
    local index
    for index = 1, #draft.dungeons do
        picked[draft.dungeons[index]] = true
    end
    local dungeons = self.availableDungeons or {}
    for index = 1, math.max(#dungeons, #form.rows) do
        local dungeon = dungeons[index]
        if dungeon ~= nil then
            local row = self:availableRow(index)
            row.dungeon = dungeon
            row.name:SetText(dungeon.name)
            row.range:SetText(rangeText(dungeon) or "")
            row.box:SetChecked(picked[dungeon.id] == true)
            row:Show()
        else
            form.rows[index].dungeon = false
            form.rows[index]:Hide()
        end
    end
    form.list:SetHeight(math.max(#dungeons * LfgButton.AVAILABLE_ROW_HEIGHT, 1))
    setShown(form.none, dungeons[1] == nil)
end

-- Opens I'm available's form beside the drawer, filled with the player's
-- availability when it's on (posting again replaces it).
function Button:OpenAvailable()
    if self.drawer == nil then
        return
    end
    self:CloseQuickStart()
    local form = self:availablePanel()
    local facts = self.options.availableForm and self.options.availableForm() or {}
    self.availableDungeons = facts.dungeons or {}
    local current = facts.current or {}
    local dungeons = {}
    local index
    for index = 1, #(current.dungeons or {}) do
        dungeons[index] = current.dungeons[index]
    end
    self.availableDraft = { anything = current.anything == true, dungeons = dungeons, note = current.note or "",
        alts = current.alts == true, share = current.share == true }
    form.note:SetValue(self.availableDraft.note)
    form.error:SetText("")
    form:SetHeight(form.baseHeight)
    form.area:SetVerticalScroll(0)
    self:showAvailableDraft()
    form:ClearAllPoints()
    if self:DrawerOpen() then
        form:SetPoint("TOPRIGHT", self.drawer, "TOPLEFT", -LfgButton.DRAWER_GAP, 0)
    else
        form:SetPoint("TOPRIGHT", self.button, "TOPLEFT", -LfgButton.DRAWER_GAP, 0)
    end
    form:Show()
    self.availableOpen = true
end

function Button:CloseAvailable()
    self.availableOpen = false
    if self.availableForm ~= nil then
        self.availableForm:Hide()
    end
end

function Button:AvailableOpen()
    return self.availableOpen == true
end

-- Posts the form's draft: the form closes, or says why it couldn't.
function Button:postAvailable()
    local draft = self.availableDraft
    local posted, reason = false, nil
    if self.options.onPostAvailable ~= nil then
        posted, reason = self.options.onPostAvailable({ anything = draft.anything, dungeons = draft.dungeons,
            note = draft.note, alts = draft.alts, share = draft.share })
    end
    if posted then
        self:CloseAvailable()
        return true
    end
    self.availableForm.error:SetText("Can't post: " .. tostring(reason) .. ".")
    self.availableForm:SetHeight(self.availableForm.baseHeight + 16)
    return false
end

-- A new nudge: the drawer opens on it, leaving Show Nearby.
function Button:ShowNudge()
    if self.drawer == nil then
        return
    end
    self.nearbyMode = false
    if self:DrawerOpen() then
        self:refreshDrawer()
    else
        self:OpenDrawer()
    end
end

-- Show Nearby: the drawer lists the guildmates in the player's zone in
-- place of its usual contents, until it's closed.
function Button:ShowNearby()
    if self.drawer == nil then
        return
    end
    self.nearbyMode = true
    if self:DrawerOpen() then
        self:refreshDrawer()
    else
        self:OpenDrawer()
    end
end

-- The drawer's Nearby list: "Nearby in <zone>", then a guildmate per line,
-- their level in a column left of their name in class color; a click on a
-- name opens a menu to whisper them.
function Button:refreshNearby()
    local drawer, options, ui, owner = self.drawer, self.options, self.ui, self
    drawer.kind = "nearby"
    local hidden = { drawer.slot, drawer.groupsLabel, drawer.groupsArea, drawer.fade, drawer.empty, drawer.question,
        drawer.slotDetails, self.listButton, self.notLookingButton, self.snoozeButton, self.stillButton,
        self.checkStopButton, self.checkWhoButton, self.checkAskButton, drawer.nudgeCard, drawer.nudgeNote,
        self.nudgeAskButton, self.nudgeIgnoreButton, self.nudgeSnoozeButton, self.swapButton, self.swapNotNowButton,
        self.kickButton, self.swapInviteButton, self.runChooseButton, self.runOpenButton,
        self.inviteAcceptButton, self.inviteAltButton, self.inviteDeclineButton, self.arrivalInviteButton,
        self.arrivalReopenButton }
    local index
    for index = 1, #hidden do
        hidden[index]:Hide()
    end
    local nearby = options.nearby and options.nearby() or nil
    local people = nearby ~= nil and nearby.people or {}
    drawer.heading:SetText(Theme.Label(nearby ~= nil and ("Nearby in " .. nearby.zone) or "Nearby"))
    local list = drawer.nearby
    setShown(list.empty, #people == 0)
    local shown = math.min(#people, LfgButton.NEARBY_ROWS)
    for index = 1, math.max(shown, #list.rows) do
        local row = list.rows[index]
        if index <= shown then
            if row == nil then
                row = ui:frame("Button", list)
                row:SetHeight(LfgButton.NEARBY_ROW_HEIGHT)
                row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(index - 1) * LfgButton.NEARBY_ROW_HEIGHT)
                row:SetPoint("RIGHT", list, "RIGHT", 0, 0)
                row.level = ui:Text(row, "", "regular", "small", "muted")
                row.level:SetWidth(LfgButton.LEVEL_WIDTH)
                row.level:SetJustifyH("RIGHT")
                row.level:SetPoint("LEFT", row, "LEFT", 0, 0)
                row.name = ui:Text(row, "", "regular", "body", "text")
                row.name:SetPoint("LEFT", row, "LEFT", LfgButton.LEVEL_WIDTH + Theme.SPACING.s, 0)
                row.index = index
                row:SetScript("OnClick", function(self)
                    local whisper = self.whisper
                    owner.nameMenuFor = { row = self, whisper = whisper }
                    owner.nameMenu:Open(self, {
                        { label = "Whisper", onClick = function()
                            if whisper then
                                options.onWhisper(whisper)
                            end
                        end },
                    }, self.title)
                end)
                list.rows[index] = row
            end
            local person = people[index]
            local color = options.classColor and options.classColor(person.classToken) or nil
            row.title = type(color) == "string" and ("|c" .. color .. person.name .. "|r") or person.name
            row.whisper = person.whisper or person.name
            row.level:SetText(person.level ~= nil and tostring(person.level) or "")
            row.name:SetText(row.title)
            row:Show()
        elseif row ~= nil then
            row:Hide()
        end
    end
    -- A name's menu goes once its row is hidden or shows someone else.
    local named = self.nameMenuFor
    if named ~= nil and self.nameMenu:IsOpen()
        and (named.row.index > shown or named.row.whisper ~= named.whisper)
    then
        self.nameMenu:Close()
        self.nameMenuFor = nil
    end
    local more = #people - shown
    list.more:ClearAllPoints()
    list.more:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -shown * LfgButton.NEARBY_ROW_HEIGHT)
    list.more:SetText(more > 0 and ("and " .. more .. " more") or "")
    list:Show()
    local pad = Theme.SPACING.m
    local rows = math.max(shown, 1) * LfgButton.NEARBY_ROW_HEIGHT + (more > 0 and 16 or 0)
    drawer:SetHeight(pad + 14 + Theme.SPACING.s + rows + pad)
end

-- The drawer opens to the button's left, or to its right when the button
-- sits too near the screen's left edge for it.
function Button:anchorDrawer()
    local left = type(self.button.GetLeft) == "function" and self.button:GetLeft() or nil
    local right = type(left) == "number" and left < LfgButton.DRAWER_WIDTH + LfgButton.DRAWER_GAP
    self.drawer:ClearAllPoints()
    if right then
        self.drawer:SetPoint("TOPLEFT", self.button, "TOPRIGHT", LfgButton.DRAWER_GAP, 0)
    else
        self.drawer:SetPoint("TOPRIGHT", self.button, "TOPLEFT", -LfgButton.DRAWER_GAP, 0)
    end
end

-- Opens the drawer, or closes it when open.
function Button:ToggleDrawer()
    if self:DrawerOpen() then
        self:CloseDrawer()
    else
        self:OpenDrawer()
    end
end

function Button:OpenDrawer()
    if self.drawer == nil then
        return
    end
    self.drawerOpen = true
    -- Seen: a matching group's glow goes.
    if self.matchGlow then
        self.matchGlow = nil
        self.glow:SetGlow(self.view and self.view.glow or nil)
    end
    self:anchorDrawer()
    self:refreshDrawer()
    self.drawer:Show()
    if self.drawerSlide ~= nil then
        self.drawerSlide:Stop()
        self.drawerSlide:Play()
    end
    if self.options.onDrawerOpened ~= nil then
        self.options.onDrawerOpened()
    end
end

-- Closes the drawer. Closing it on the leader's question without an answer
-- (`answered` false) is Not looking.
function Button:CloseDrawer(answered)
    local wasAsking = self:DrawerOpen() and self.drawer ~= nil
        and (self.drawer.kind == addon.LfgDrawerModel.ASK or self.drawer.kind == addon.LfgDrawerModel.GATE)
    local wasNudging = self:DrawerOpen() and self.drawer ~= nil and self.drawer.kind == addon.LfgDrawerModel.NUDGE
    self.drawerOpen = false
    -- Show Nearby lasts until the drawer closes.
    self.nearbyMode = false
    if self.nameMenu ~= nil then
        self.nameMenu:Close()
        self.roleMenu:Close()
    end
    -- The quick start, I'm available's form and Who might join go with it.
    self:CloseQuickStart()
    self:CloseAvailable()
    self:CloseWhoMightJoin()
    if self.drawer ~= nil then
        self.drawer:Hide()
        self:refreshToasts()
    end
    if wasAsking and not answered and self.options.onNotLooking ~= nil then
        self.options.onNotLooking()
    end
    -- Closing a nudge is done with it (it was shown once).
    if wasNudging and not answered and self.options.onNudgeDone ~= nil then
        self.options.onNudgeDone()
    end
end

function Button:DrawerOpen()
    return self.drawerOpen == true
end

-- Shows `view` (LfgDrawerModel:Update's): the count, the glow, one pulse
-- per fresh listing, and the drawer's contents.
function Button:Update(view)
    self.view = view
    if self.button == nil then
        return
    end
    self.count:SetCount(view.count)
    self.count:SetMuted(view.countMuted == true)
    -- A group matching the player's availability glows until the drawer
    -- opens, even where the usual glow is off.
    self.glow:SetGlow(view.glow or (self.matchGlow and "gold") or nil)
    -- The keep-alive check flashes the icon until it's answered.
    if (view.flash == true) ~= (self.glow.flashing == true) then
        self.glow:Flash(view.flash == true)
    end
    if view.glow == "gold" then
        local index
        for index = 1, #(view.fresh or {}) do
            self.glow:Pulse()
        end
    end
    self:refreshDrawer()
    self:freshQuickChoices()
    self:refreshWho()
end

-- One pulse of the icon's glow, whatever it's glowing (a listing the
-- player said they're available for). `pulses` counts them.
function Button:Pulse()
    self.pulses = (self.pulses or 0) + 1
    if self.glow ~= nil then
        if self.glow.color == nil and not self:DrawerOpen() then
            self.matchGlow = true
            self.glow:SetGlow("gold")
        end
        self.glow:Pulse()
    end
end

-- The rest --------------------------------------------------------------------------

function Button:place()
    local button = self.button
    local parent = self.environment.UIParent
    local saved = self.options.loadPosition and self.options.loadPosition() or nil
    button:ClearAllPoints()
    if type(saved) == "table" and pcall(button.SetPoint, button, saved.point, parent, saved.relativePoint, saved.x,
        saved.y)
    then
        return
    end
    local default = LfgButton.DEFAULT_POINT
    button:ClearAllPoints()
    button:SetPoint(default.point, parent, default.relativePoint, default.x, default.y)
end

function Button:savePosition()
    if self.options.savePosition == nil then
        return
    end
    local point, _, relativePoint, x, y = self.button:GetPoint(1)
    if type(point) == "string" and type(x) == "number" and type(y) == "number" then
        self.options.savePosition({ point = point, relativePoint = relativePoint or point, x = x, y = y })
    end
end

-- The right-click menu, under the button.
function Button:OpenMenu()
    local options, owner = self.options, self
    self.menu:Open(self.button, {
        { label = "Open Guild LFG Board", onClick = function()
            options.onOpenBoard()
        end },
        { label = "Open Roster", onClick = function()
            if options.onOpenRoster ~= nil then
                options.onOpenRoster()
            end
        end },
        { label = "Open Friends", onClick = function()
            if options.onOpenFriends ~= nil then
                options.onOpenFriends()
            end
        end },
        { label = "Show Nearby", onClick = function()
            owner:ShowNearby()
        end },
        { label = "Hide LFG button", onClick = function()
            options.onHide()
        end },
    })
end

-- Shows or hides the button as the setting says, making it the first time
-- it shows. True when it's showing.
function Button:Refresh()
    local shown = self.options.shown() == true
    if not shown then
        if self.button ~= nil then
            self.menu:Close()
            self:CloseDrawer()
            self.button:Hide()
        end
        self.showing = false
        return false
    end
    if self.button == nil and not pcall(self.build, self) then
        self.button = nil
        self.showing = false
        return false
    end
    self.button:Show()
    self.showing = true
    return true
end

-- Whether the button is on screen.
function Button:IsShowing()
    return self.showing == true
end
