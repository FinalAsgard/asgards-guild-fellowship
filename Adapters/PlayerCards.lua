local _, addon = ...

-- Player cards for the new window, drawn with the Theme and Widgets in the
-- LFG Board's card look: rounded, bordered, a large class-colored initial
-- and large main text. Built for the Friends page and kept free of its
-- rules, so the roster can show them as-is when it moves to the new window.
local Theme = addon.Theme

local PlayerCards = {
    SMALL_HEIGHT = 44,
    CHARACTER_HEIGHT = 48,
    -- A role toggle on the logged-in character's card.
    TOGGLE_WIDTH = 52,
    TOGGLE_HEIGHT = 20,
    -- How far an online character card's glow spreads past its edge.
    CHARACTER_GLOW = 6,
    INITIAL_SIZE = 30,
    DOT_SIZE = 8,
    STAR_SIZE = 12,
    REMOVE_SIZE = 20,
    GUILD_PILL_HEIGHT = 14,
    GUILD_PILL_PAD = 10,
    -- Linked guilds: the red mark after a flagged player's name.
    FLAG_SIZE = 13,
    FLAG_TITLE = "Breaks a placement rule",
    -- A character no longer in any linked guild.
    GREYED_ALPHA = 0.7,
    -- What a long name leaves for the tag after it: the name yields, so a
    -- rank tag still shows.
    TAG_ROOM = 64,
    -- The game's class icons: one sheet, cut by its CLASS_ICON_TCOORDS.
    CLASS_ICONS = "Interface\\GLUES\\CHARACTERCREATE\\UI-CHARACTERCREATE-CLASSES",
    ICON_SIZE = 26,
    -- The game's guild note icon, after a character's sub line when it has
    -- a note; hovering it shows the note.
    NOTE_ICON = "Interface\\Buttons\\UI-GuildButton-PublicNote-Up",
    NOTE_SIZE = 14,
}
addon.PlayerCards = PlayerCards

-- Where class `token` ("WARRIOR") sits on the game's class icon sheet, as
-- { left, right, top, bottom }, or nil when the game doesn't say.
function PlayerCards.ClassIconCoords(environment, token)
    local coords = environment and rawget(environment, "CLASS_ICON_TCOORDS") or nil
    if type(token) ~= "string" or type(coords) ~= "table" or type(coords[token]) ~= "table" then
        return nil
    end
    return coords[token]
end

-- A UTF-8 character at the start of a string.
local CHARACTER = "^[%z\1-\127\194-\244][\128-\191]*"

-- The first letter of `name`, upper-cased where it's plain ASCII.
function PlayerCards.Initial(name)
    local first = string.match(name or "", CHARACTER) or ""
    return string.upper(first)
end

-- `text` in `color` ("ffrrggbb"), where it's known.
local function colored(text, color)
    if type(color) ~= "string" then
        return text
    end
    return "|c" .. color .. text .. "|r"
end

-- A small player card on `parent`: the initial on a rounded tile, the big
-- name, a sub line, a gold star, an online dot, a hover X and a selected
-- state. callbacks (each optional, each given the card):
--   onClick       a left click
--   onRightClick  a right click
--   onRemove      the hover X; without it there's no X
-- ShowPlayer(fields) fills and shows it: name, initial?, classToken? (the
-- game's class icon in the initial's place, where the game has it), sub
-- (may carry color codes), color (the initial's class color, "ffrrggbb"), star,
-- online, count (text shown in the online dot's place), greyed, tag (quiet
-- text after the name and star), guildTag (linked guilds: a pill just
-- left of the online dot naming the guild of the character on display,
-- shown only while online), flag (officers,
-- linked guilds: the placement rule the player breaks, shown as a red mark
-- after the name whose tooltip says it), discord (the hover of the Discord mark
-- after the name, for a verified player; nil for none). ShowEmpty
-- (text) makes it an empty slot that only shows `text`. SetSelected(on)
-- borders it green.
function PlayerCards.Small(ui, parent, callbacks)
    callbacks = callbacks or {}
    local card = ui:frame("Button", parent)
    card:SetHeight(PlayerCards.SMALL_HEIGHT)
    ui:Round(card, Theme.RADIUS.card, "surface", "border")
    card:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    local pad = Theme.SPACING.s

    card.tile = ui:Panel(card, { radius = Theme.RADIUS.button, fill = "raised", border = false })
    card.tile:SetSize(PlayerCards.INITIAL_SIZE, PlayerCards.INITIAL_SIZE)
    card.tile:SetPoint("LEFT", card, "LEFT", pad + 2, 0)
    card.initial = ui:Text(card.tile, "", "semibold", "title", "text")
    card.initial:SetPoint("CENTER", card.tile, "CENTER", 0, 0)
    card.icon = card.tile:CreateTexture(nil, "ARTWORK")
    card.icon:SetSize(PlayerCards.ICON_SIZE, PlayerCards.ICON_SIZE)
    card.icon:SetPoint("CENTER", card.tile, "CENTER", 0, 0)
    card.icon:Hide()

    card.name = ui:Text(card, "", "semibold", "title", "text")
    card.name:SetPoint("TOPLEFT", card.tile, "TOPRIGHT", pad, -1)
    card.name:SetJustifyH("LEFT")
    card.name:SetWordWrap(false)
    card.sub = ui:Text(card, "", "regular", "small", "muted")
    card.sub:SetPoint("TOPLEFT", card.name, "BOTTOMLEFT", 0, -3)
    card.sub:SetPoint("RIGHT", card, "RIGHT", -pad, 0)
    card.sub:SetJustifyH("LEFT")
    card.sub:SetWordWrap(false)

    card.star = card:CreateTexture(nil, "ARTWORK")
    card.star:SetTexture(Theme.TEXTURES.star)
    card.star:SetVertexColor(Theme.Color("gold"))
    card.star:SetSize(PlayerCards.STAR_SIZE, PlayerCards.STAR_SIZE)
    card.star:SetPoint("LEFT", card.name, "RIGHT", 4, 0)
    -- A placement flag: hovered for its reason.
    card.flag = ui:frame("Frame", card)
    card.flag:SetSize(PlayerCards.FLAG_SIZE, PlayerCards.FLAG_SIZE)
    card.flag:EnableMouse(true)
    card.flag.icon = card.flag:CreateTexture(nil, "ARTWORK")
    card.flag.icon:SetTexture(Theme.TEXTURES.flag)
    card.flag.icon:SetVertexColor(Theme.Color("red"))
    card.flag.icon:SetAllPoints(card.flag)
    ui:Hint(card.flag, nil)
    card.flag:Hide()
    card.tag = ui:Text(card, "", "regular", "small", "label")
    card.tag:SetJustifyH("LEFT")
    card.tag:SetWordWrap(false)
    card.dot = card:CreateTexture(nil, "ARTWORK")
    card.dot:SetTexture(Theme.TEXTURES.rounded)
    card.dot:SetSize(PlayerCards.DOT_SIZE, PlayerCards.DOT_SIZE)
    card.dot:SetPoint("TOPRIGHT", card, "TOPRIGHT", -pad - 2, -pad - 2)
    card.count = ui:Text(card, "", "semibold", "small", "muted")
    card.count:SetPoint("TOPRIGHT", card, "TOPRIGHT", -pad, -pad)
    -- Linked guilds: the guild tag pill, on the first row just left of the
    -- online dot (placed as the card's shown).
    card.guild = ui:Panel(card, { radius = Theme.RADIUS.small, fill = "background", border = true })
    card.guild:SetHeight(PlayerCards.GUILD_PILL_HEIGHT)
    card.guild.label = ui:Text(card.guild, "", "semibold", "small", "muted")
    card.guild.label:SetPoint("CENTER", card.guild, "CENTER", 0, 0)
    card.guild:Hide()

    -- An empty slot's one line.
    card.emptyText = ui:Text(card, "", "semibold", "body", "muted")
    card.emptyText:SetPoint("CENTER", card, "CENTER", 0, 0)

    if callbacks.onRemove ~= nil then
        card.remove = ui:IconButton(card, Theme.TEXTURES.close, PlayerCards.REMOVE_SIZE, function()
            callbacks.onRemove(card)
        end)
        card.remove:SetPoint("RIGHT", card, "RIGHT", -pad, 0)
        card.remove:Hide()
        -- Moving onto the X leaves the card, but the X stays.
        card.remove:HookScript("OnLeave", function()
            if not (type(card.IsMouseOver) == "function" and card:IsMouseOver()) then
                card.remove:Hide()
            end
        end)
    end

    local function hovered(on)
        if not card.empty then
            card:SetFill(on and "hover" or "surface")
        end
        if card.remove ~= nil then
            if on and not card.empty then
                card.remove:Show()
            elseif not (type(card.remove.IsMouseOver) == "function" and card.remove:IsMouseOver()) then
                card.remove:Hide()
            end
        end
    end
    card:SetScript("OnEnter", function()
        hovered(true)
    end)
    card:SetScript("OnLeave", function()
        hovered(false)
    end)
    card:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            if callbacks.onRightClick ~= nil and not card.empty then
                callbacks.onRightClick(card)
            end
        elseif callbacks.onClick ~= nil then
            callbacks.onClick(card)
        end
    end)

    local function showParts(shown)
        local parts = { card.tile, card.initial, card.name, card.sub }
        local index
        for index = 1, #parts do
            if shown then
                parts[index]:Show()
            else
                parts[index]:Hide()
            end
        end
    end

    function card.ShowPlayer(_, fields)
        card.empty = false
        card.fields = fields
        showParts(true)
        card.emptyText:Hide()
        card.initial:SetText(fields.initial or PlayerCards.Initial(fields.name))
        if type(fields.color) == "string" and not fields.greyed then
            card.initial:SetText(colored(fields.initial or PlayerCards.Initial(fields.name), fields.color))
        end
        -- The class icon, where the game has one for the class, in the
        -- initial's place; greyed with the card.
        local coords = PlayerCards.ClassIconCoords(ui.environment, fields.classToken)
        card.iconShown = coords ~= nil
        if coords ~= nil then
            card.icon:SetTexture(PlayerCards.CLASS_ICONS)
            card.icon:SetTexCoord(coords[1], coords[2], coords[3], coords[4])
            card.icon:SetDesaturated(fields.greyed == true)
            card.icon:Show()
            card.initial:Hide()
        else
            card.icon:Hide()
        end
        card.name:SetText(fields.name or "")
        card.name:SetTextColor(Theme.Color(fields.greyed and "disabled" or "text"))
        card.sub:SetText(fields.sub or "")
        local starred = fields.star and not fields.greyed
        if starred then
            card.star:Show()
        else
            card.star:Hide()
        end
        card.tag:SetText(fields.tag or "")
        -- The guild pill, on the first row just left of the online dot (or
        -- the count in its place); the name, marks and tag stop short of it.
        -- Only while online: the guild they're playing in right now.
        local guildTag = fields.online and type(fields.guildTag) == "string" and fields.guildTag ~= ""
            and fields.guildTag or nil
        card.guild.label:SetText(guildTag or "")
        card.guild:ClearAllPoints()
        local guildRoom = 0
        if guildTag ~= nil then
            local width = card.guild.label:GetStringWidth()
            local pillWidth = (type(width) == "number" and width > 0 and width or 24) + PlayerCards.GUILD_PILL_PAD
            card.guild:SetWidth(pillWidth)
            card.guild:SetPoint("RIGHT", fields.count ~= nil and card.count or card.dot, "LEFT", -Theme.SPACING.xs, 0)
            card.guild:Show()
            guildRoom = pillWidth + Theme.SPACING.xs
        else
            card.guild:Hide()
        end
        -- A long name is cut short before it crowds out the marks and tag.
        local cardWidth, nameWidth = card:GetWidth(), card.name:GetStringWidth()
        if type(cardWidth) == "number" and type(nameWidth) == "number" and cardWidth > 0 and nameWidth > 0 then
            local room = cardWidth - (2 * pad + 2 + PlayerCards.INITIAL_SIZE) - (pad + PlayerCards.DOT_SIZE + 6)
                - (starred and PlayerCards.STAR_SIZE + 4 or 0) - ((fields.tag or "") ~= "" and PlayerCards.TAG_ROOM or 0)
                - (type(fields.flag) == "string" and PlayerCards.FLAG_SIZE + 4 or 0) - guildRoom
            card.name:SetWidth(math.max(1, math.min(nameWidth, room)))
        end
        -- The star, the placement flag, then the tag, after the name.
        card.star:ClearAllPoints()
        card.star:SetPoint("LEFT", card.name, "RIGHT", 4, 0)
        local flagged = type(fields.flag) == "string" and fields.flag ~= "" and not fields.greyed
        local last = starred and card.star or card.name
        card.flag:ClearAllPoints()
        card.flag:SetPoint("LEFT", last, "RIGHT", 4, 0)
        if flagged then
            card.flag.hint = { title = PlayerCards.FLAG_TITLE, titleColor = "red", notes = { fields.flag } }
            card.flag:Show()
            last = card.flag
        else
            card.flag.hint = nil
            card.flag:Hide()
        end
        card.tag:ClearAllPoints()
        card.tag:SetPoint("LEFT", last, "RIGHT", Theme.SPACING.xs + 2, 0)
        -- Clear of the online dot and the guild pill; a long tag is cut
        -- short.
        card.tag:SetPoint("RIGHT", card, "RIGHT", -pad - PlayerCards.DOT_SIZE - 6 - guildRoom, 0)
        card.dot:SetVertexColor(Theme.Color(fields.online and "green" or "disabled"))
        card.count:SetText(fields.count or "")
        if fields.greyed or fields.count ~= nil then
            card.dot:Hide()
        else
            card.dot:Show()
        end
        -- A card that was an empty slot gets an occupied card's fill back.
        local ok, over = pcall(card.IsMouseOver, card)
        card:SetFill(ok and over == true and "hover" or "surface")
        card:SetSelected(card.selected)
        card:Show()
    end

    function card.ShowEmpty(_, text)
        card.empty = true
        card.fields = nil
        showParts(false)
        card.icon:Hide()
        card.iconShown = false
        card.star:Hide()
        card.flag:Hide()
        card.dot:Hide()
        card.tag:SetText("")
        card.count:SetText("")
        card.guild:Hide()
        if card.remove ~= nil then
            card.remove:Hide()
        end
        card.emptyText:SetText(text or "")
        card.emptyText:Show()
        card:SetFill("background")
        card:SetSelected(false)
        card:Show()
    end

    function card.SetSelected(_, selected)
        card.selected = selected == true
        card:SetBorder(card.selected and "green" or "border")
    end

    return card
end

-- "Level 60 Dwarf Warrior", leaving out what isn't known.
local function levelRaceClass(fields)
    local words = {}
    if type(fields.level) == "number" then
        table.insert(words, "Level " .. fields.level)
    end
    if type(fields.race) == "string" and fields.race ~= "" then
        table.insert(words, fields.race)
    end
    if type(fields.className) == "string" and fields.className ~= "" then
        table.insert(words, fields.className)
    end
    return table.concat(words, " ")
end

-- A character card on `parent`: the game's class icon (or, without one,
-- the initial) on a rounded tile, the name in class color with a MAIN
-- badge for the main, "Level 60 Dwarf Warrior", status, and the roles on
-- the right. ShowCharacter(fields) fills and shows it: name, color
-- ("ffrrggbb"), isMain, level, race, classToken, className, status, roles
-- (text), online (a gold edge and a golden glow around the card), greyed (never
-- glows), note (the guild note: an icon after the sub line that shows it
-- on hover), roleToggles ({ role, label, on } each: a toggle Button for each,
-- in place of the roles text). Given `onRightClick` (function(card)), a
-- right click on the card calls it; given `onRoleToggle` (function(card,
-- role, on)), a toggle's click asks for that role on or off. `card.fields`
-- holds what it shows.
function PlayerCards.Character(ui, parent, onRightClick, onRoleToggle)
    local card = ui:frame(onRightClick ~= nil and "Button" or "Frame", parent)
    if onRightClick ~= nil then
        card:RegisterForClicks("RightButtonUp")
        card:SetScript("OnClick", function(self, button)
            if button == "RightButton" then
                onRightClick(self)
            end
        end)
    end
    card:SetHeight(PlayerCards.CHARACTER_HEIGHT)
    ui:Round(card, Theme.RADIUS.card, "surface", "border")
    local pad = Theme.SPACING.s

    card.tile = ui:Panel(card, { radius = Theme.RADIUS.button, fill = "raised", border = false })
    card.tile:SetSize(PlayerCards.INITIAL_SIZE, PlayerCards.INITIAL_SIZE)
    card.tile:SetPoint("LEFT", card, "LEFT", pad + 2, 0)
    card.initial = ui:Text(card.tile, "", "semibold", "title", "text")
    card.initial:SetPoint("CENTER", card.tile, "CENTER", 0, 0)
    card.icon = card.tile:CreateTexture(nil, "ARTWORK")
    card.icon:SetSize(PlayerCards.ICON_SIZE, PlayerCards.ICON_SIZE)
    card.icon:SetPoint("CENTER", card.tile, "CENTER", 0, 0)
    card.icon:Hide()

    card.name = ui:Text(card, "", "semibold", "title", "text")
    card.name:SetPoint("TOPLEFT", card.tile, "TOPRIGHT", pad, -1)
    card.name:SetWordWrap(false)
    card.main = ui:Panel(card, { radius = Theme.RADIUS.small, fill = "green", border = false })
    card.main:SetSize(38, 14)
    card.main:SetPoint("LEFT", card.name, "RIGHT", Theme.SPACING.s, 0)
    card.main.label = ui:Text(card.main, "MAIN", "semibold", "small", "text")
    card.main.label:SetPoint("CENTER", card.main, "CENTER", 0, 0)
    card.sub = ui:Text(card, "", "regular", "small", "muted")
    card.sub:SetPoint("TOPLEFT", card.name, "BOTTOMLEFT", 0, -3)
    card.sub:SetJustifyH("LEFT")
    card.sub:SetWordWrap(false)
    card.note = ui:frame("Frame", card)
    card.note:SetSize(PlayerCards.NOTE_SIZE, PlayerCards.NOTE_SIZE)
    card.note:SetPoint("LEFT", card.sub, "RIGHT", Theme.SPACING.xs, 0)
    card.note.icon = card.note:CreateTexture(nil, "ARTWORK")
    card.note.icon:SetAllPoints(card.note)
    card.note.icon:SetTexture(PlayerCards.NOTE_ICON)
    card.note:EnableMouse(true)
    ui:Hint(card.note, nil)
    card.note:Hide()
    card.roles = ui:Text(card, "", "regular", "small", "muted")
    card.roles:SetPoint("RIGHT", card, "RIGHT", -pad - 2, 0)
    card.roles:SetJustifyH("RIGHT")
    card.toggles = {}
    card.glow = ui:Glow(card, PlayerCards.CHARACTER_GLOW)

    -- The `index`th role toggle, made on first use: a pill, green while on.
    local function toggle(index)
        local button = card.toggles[index]
        if button ~= nil then
            return button
        end
        button = ui:frame("Button", card)
        button:SetSize(PlayerCards.TOGGLE_WIDTH, PlayerCards.TOGGLE_HEIGHT)
        ui:Round(button, PlayerCards.TOGGLE_HEIGHT / 2, "surface", "border")
        button.label = ui:Text(button, "", "semibold", "small", "muted")
        button.label:SetPoint("CENTER", button, "CENTER", 0, 0)
        button:SetScript("OnClick", function(self)
            if onRoleToggle ~= nil and self.role ~= nil then
                onRoleToggle(card, self.role, not self.on)
            end
        end)
        card.toggles[index] = button
        return button
    end

    function card.ShowCharacter(_, fields)
        card.fields = fields
        -- Set on every show, so a reused card never keeps another's glow.
        local glowing = fields.online == true and fields.greyed ~= true
        card.glow:SetGlow(glowing and "gold" or nil)
        card:SetBorder(glowing and "gold" or "border")
        -- Greyed (no longer in a linked guild): faded, its name grey.
        local greyed = fields.greyed == true
        card:SetAlpha(greyed and PlayerCards.GREYED_ALPHA or 1)
        card:SetFill(greyed and "background" or "surface")
        local color = not greyed and fields.color or nil
        local initial = PlayerCards.Initial(fields.name)
        card.initial:SetText(colored(initial, color))
        local coords = PlayerCards.ClassIconCoords(ui.environment, fields.classToken)
        card.iconShown = coords ~= nil
        if coords ~= nil then
            card.icon:SetTexture(PlayerCards.CLASS_ICONS)
            card.icon:SetTexCoord(coords[1], coords[2], coords[3], coords[4])
            card.icon:SetDesaturated(greyed)
            card.icon:Show()
            card.initial:Hide()
        else
            card.icon:Hide()
            card.initial:Show()
        end
        card.name:SetText(colored(fields.name or "", color))
        card.name:SetTextColor(Theme.Color(greyed and "disabled" or "text"))
        if fields.isMain then
            card.main:Show()
        else
            card.main:Hide()
        end
        local parts = {}
        local facts = levelRaceClass(fields)
        if facts ~= "" then
            table.insert(parts, facts)
        end
        if type(fields.status) == "string" and fields.status ~= "" then
            table.insert(parts, fields.status)
        end
        card.sub:SetText(table.concat(parts, " · "))
        local note = type(fields.note) == "string" and fields.note ~= "" and fields.note or nil
        card.note.hint = note
        if note ~= nil then
            card.note:Show()
        else
            card.note:Hide()
        end
        -- The user's own characters' roles (the logged-in one and its
        -- account mates) are toggles; anyone else's are text.
        local toggles = onRoleToggle ~= nil and fields.roleToggles or nil
        card.roles:SetText(toggles == nil and (fields.roles or "") or "")
        local count = toggles and #toggles or 0
        local index
        for index = 1, math.max(count, #card.toggles) do
            if index <= count then
                local button, item = toggle(index), toggles[index]
                button.role, button.on = item.role, item.on == true
                button.label:SetText(item.label)
                button.label:SetTextColor(Theme.Color(button.on and "text" or "muted"))
                button:SetFill(button.on and "greenSoft" or "surface")
                button:SetBorder(button.on and "green" or "border")
                button:ClearAllPoints()
                button:SetPoint("RIGHT", card, "RIGHT",
                    -pad - 2 - (count - index) * (PlayerCards.TOGGLE_WIDTH + Theme.SPACING.xs), 0)
                button:Show()
            else
                card.toggles[index]:Hide()
            end
        end
        card:Show()
    end

    return card
end
