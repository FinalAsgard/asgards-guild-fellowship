local _, addon = ...

-- One party's Guild LFG Board listing, as its leader sees it: what it's
-- for, the note, and what the guild is told. It never runs out on its own:
-- LfgKeepAlive asks now and then whether the leader's still looking, and
-- it ends on Stop looking, logging out or the party ending. Pure: members
-- and times are handed in.
--
-- A purpose is one of:
--   { kind = "dungeon", dungeon = { id, name, minLevel, maxLevel } }
--   { kind = "questing", zone = the zone's name, minLevel?, maxLevel? (its
--     ZoneLevels range) }
--   { kind = "raid" }
--   { kind = "other", text = what it's for }
--   { kind = "run", range, text, minLevel, maxLevel } (WoW Forever: see
--     LfgRun.Purpose): a runner and four passenger seats, no roles
local Protocol = addon.LfgProtocol

local LfgListing = {
    NOTE_LETTERS = Protocol.TEXT_LETTERS,
    -- Ask in guild's line: one guild chat message, and what goes before the
    -- listing's note in it.
    CHAT_BYTES = 255,
    NOTE_PREFIX = " Note: ",
    PURPOSE_LETTERS = Protocol.TEXT_LETTERS,
    PARTY_SIZE = 5,
    RAID_SIZE = 40,
    -- A dungeon party's roles: 1 tank, 1 healer, 3 DPS.
    DUNGEON_ROLES = { { role = "tank", count = 1 }, { role = "healer", count = 1 }, { role = "dps", count = 3 } },
    KIND_LABELS = { dungeon = "Dungeon", questing = "Questing", raid = "Raid", other = "Other", run = "Run" },
    -- A run's label starts with this, so it's never taken for a group that
    -- gives XP.
    RUN_PREFIX = "Run (no XP): ",
}
addon.LfgListing = LfgListing

local Listing = {}
Listing.__index = Listing

function LfgListing.Create()
    return setmetatable({ active = false }, Listing)
end


local OPEN_ROLES = { tank = true, healer = true, dps = true }
local function trim(text)
    return (string.gsub(text or "", "^%s*(.-)%s*$", "%1"))
end

-- `text` cut to at most `letters` characters, never inside a UTF-8
-- character.
function LfgListing.Truncate(text, letters)
    text = text or ""
    if Protocol.Length(text) <= letters then
        return text
    end
    local count, position = 0, 1
    while position <= #text do
        local byte = string.byte(text, position)
        if byte < 128 or byte >= 192 then
            count = count + 1
            if count > letters then
                return string.sub(text, 1, position - 1)
            end
        end
        position = position + 1
    end
    return text
end

-- The note as it's kept: trimmed, at most NOTE_LETTERS characters, nil
-- when empty.
local function cleanNote(note)
    note = trim(LfgListing.Truncate(trim(note), LfgListing.NOTE_LETTERS))
    return note ~= "" and note or nil
end

-- A purpose as it's kept, or nil and why it can't be.
function LfgListing.CleanPurpose(purpose)
    if type(purpose) ~= "table" then
        return nil, "choose what it's for"
    end
    if purpose.kind == "dungeon" then
        local dungeon = purpose.dungeon
        if type(dungeon) ~= "table" or type(dungeon.name) ~= "string" or dungeon.name == ""
            or type(dungeon.minLevel) ~= "number" or type(dungeon.maxLevel) ~= "number"
        then
            return nil, "choose a dungeon"
        end
        return { kind = "dungeon", dungeon = {
            id = dungeon.id, name = dungeon.name, minLevel = dungeon.minLevel, maxLevel = dungeon.maxLevel,
        } }
    elseif purpose.kind == "questing" then
        if type(purpose.zone) ~= "string" or purpose.zone == "" then
            return nil, "your zone isn't known yet"
        end
        local cleaned = { kind = "questing", zone = purpose.zone }
        if type(purpose.minLevel) == "number" and type(purpose.maxLevel) == "number"
            and purpose.minLevel <= purpose.maxLevel
        then
            cleaned.minLevel = purpose.minLevel
            cleaned.maxLevel = purpose.maxLevel
        end
        return cleaned
    elseif purpose.kind == "raid" then
        return { kind = "raid" }
    elseif purpose.kind == "other" then
        local text = trim(LfgListing.Truncate(trim(purpose.text), LfgListing.PURPOSE_LETTERS))
        if text == "" then
            return nil, "say what it's for"
        end
        return { kind = "other", text = text }
    elseif purpose.kind == "run" then
        local text = trim(LfgListing.Truncate(trim(purpose.text), LfgListing.PURPOSE_LETTERS))
        if text == "" or not addon.LfgRun.IsRange(purpose.range) or type(purpose.maxLevel) ~= "number" then
            return nil, addon.LfgRun.NO_DUNGEONS
        end
        local range = purpose.range
        if type(range) == "table" then
            range = {}
            local index
            for index = 1, #purpose.range do
                range[index] = purpose.range[index]
            end
        end
        return { kind = "run", range = range, text = text, minLevel = 1, maxLevel = purpose.maxLevel }
    end
    return nil, "choose what it's for"
end

-- How a listing's purpose reads: the dungeon, "Questing in <zone>", "Raid",
-- or the free text. `kind` and `text` as a listing message carries them.
function LfgListing.Label(kind, text)
    if kind == "questing" then
        return "Questing in " .. tostring(text)
    elseif kind == "raid" then
        return text or "Raid"
    elseif kind == "run" then
        return LfgListing.RUN_PREFIX .. tostring(text)
    end
    return text
end

-- The kind's name: Dungeon, Questing, Raid or Other.
function LfgListing.KindLabel(kind)
    return LfgListing.KIND_LABELS[kind] or ""
end

-- A purpose's text as a listing message carries it.
local function purposeText(purpose)
    if purpose.kind == "dungeon" then
        return purpose.dungeon.name
    elseif purpose.kind == "questing" then
        return purpose.zone
    elseif purpose.kind == "other" or purpose.kind == "run" then
        return purpose.text
    end
    return nil
end

-- A party's ID: its first lister's key and the time it was first listed.
-- It identifies the party on every board, whoever leads it, and fits a
-- listing message's short text.
function LfgListing.NewPartyId(key, now)
    local stamp = tostring(now or 0)
    return LfgListing.Truncate(tostring(key or "?"), LfgListing.PURPOSE_LETTERS - #stamp - 1) .. "@" .. stamp
end

-- Lists the player for `purpose`, with `note`, at `now`: as a group of one,
-- or for their party (`party` true). True, or false and why it can't be
-- listed.
-- `guessed` marks a purpose the add-on guessed rather than the leader set.
-- `carry` ({ partyId?, shared? }) carries what a listing taken over from a
-- board entry already has; without a party ID `lister` (the player's key)
-- starts a new one.
function Listing:Start(purpose, note, now, party, guessed, carry, lister)
    local cleaned, reason = LfgListing.CleanPurpose(purpose)
    if cleaned == nil then
        return false, reason
    end
    self.active = true
    self.purpose = cleaned
    self.note = cleanNote(note)
    self.startedAt = now
    -- Each start counts, so two in one second are still two listings.
    self.starts = (self.starts or 0) + 1
    self.guessed = guessed == true
    self.held = nil
    self.openRole = nil
    self.heldSlots = {}
    self.held = nil
    self.openRole = nil
    -- A run's chosen dungeon, and whether the runner answered "choose a
    -- dungeon?" (chose one or kept it open).
    self.runChosen = nil
    self.runAnswered = nil
    -- Shared with partners or not: set once it's listed (SetShared), or
    -- carried from the listing it takes over.
    self.shared = carry and carry.shared
    -- The party's ID: kept by the listing for as long as it lasts.
    self.partyId = carry and carry.partyId or LfgListing.NewPartyId(lister, now)
    self.carriedInstance = nil
    return true
end

-- What a listing taken over keeps, as TakeOver wants it: { partyId, purpose,
-- note, shared, guessed, startedAt, instance, runChosen?, runAnswered?,
-- openRole?, heldSlots?, held? }.
-- Nil when it isn't listed.
function Listing:State()
    if not self.active then
        return nil
    end
    local slots = {}
    local index
    for index = 1, #(self.heldSlots or {}) do
        slots[index] = self.heldSlots[index]
    end
    return { partyId = self.partyId, purpose = self.purpose, note = self.note, shared = self.shared,
        guessed = self.guessed == true, startedAt = self.startedAt, instance = self:Instance(),
        runChosen = self.runChosen, runAnswered = self.runAnswered == true or nil, openRole = self.openRole,
        heldSlots = slots, held = self.held }
end

-- Takes over the listing `state` (see State) from the lister before: unlike
-- Start, it keeps the party's ID, whether it's shared with partners, which
-- listing it is (a nudged guildmate's reply names it) and when it was
-- first listed. `now` and `lister` stand in for a state without them.
-- True, or false and why it can't be listed.
function Listing:TakeOver(state, now, lister)
    if type(state) ~= "table" then
        return false, "choose what it's for"
    end
    local cleaned, reason = LfgListing.CleanPurpose(state.purpose)
    if cleaned == nil then
        return false, reason
    end
    local startedAt = type(state.startedAt) == "number" and state.startedAt or now
    self.active = true
    self.purpose = cleaned
    self.note = cleanNote(state.note)
    self.startedAt = startedAt
    self.starts = (self.starts or 0) + 1
    self.guessed = state.guessed == true
    self.held = state.held
    -- The role a full-but-one party posted for stays posted.
    self.openRole = OPEN_ROLES[state.openRole] and state.openRole or nil
    self.heldSlots = {}
    local index
    for index = 1, #(state.heldSlots or {}) do
        self.heldSlots[index] = state.heldSlots[index]
    end
    self.runChosen = cleaned.kind == "run" and state.runChosen or nil
    -- A run kept open to any dungeon was answered too.
    self.runAnswered = (self.runChosen ~= nil or cleaned.kind == "run" and state.runAnswered == true) or nil
    self.shared = state.shared
    self.partyId = state.partyId or LfgListing.NewPartyId(lister, startedAt)
    self.carriedInstance = state.instance
    return true
end

-- The party's ID, or nil when it isn't listed.
function Listing:PartyId()
    return self.active and self.partyId or nil
end

-- Shares the listing with partner guilds (`shared` true) or keeps it to
-- the Fellowship.
function Listing:SetShared(shared)
    if self.active then
        self.shared = shared == true
    end
end

-- Whether the listing is shared with partners: true or false, or nil while
-- it hasn't been set (or it isn't listed).
function Listing:Shared()
    if not self.active then
        return nil
    end
    return self.shared
end

-- Whether the purpose is the add-on's guess, not the leader's choice.
function Listing:Guessed()
    return self.active and self.guessed == true
end

-- A best guess at a party's purpose: the dungeon it's in (`dungeon`, {
-- name, minLevel, maxLevel }, or nil), otherwise questing in `zone` (its
-- name) within `levels` ({ minLevel, maxLevel } or nil). Nil when neither
-- is known.
function LfgListing.Guess(dungeon, zone, levels)
    if dungeon ~= nil then
        return { kind = "dungeon", dungeon = dungeon }
    end
    if type(zone) ~= "string" or zone == "" then
        return nil
    end
    return { kind = "questing", zone = zone, minLevel = levels and levels.minLevel or nil,
        maxLevel = levels and levels.maxLevel or nil }
end

-- The party entered dungeon `dungeon`: a guessed purpose becomes it; one the
-- leader set is left alone. True when the purpose changed.
function Listing:EnteredDungeon(dungeon)
    if not self:Guessed() or dungeon == nil then
        return false
    end
    local current = self.purpose
    if current.kind == "dungeon" and current.dungeon.name == dungeon.name then
        return false
    end
    local cleaned = LfgListing.CleanPurpose({ kind = "dungeon", dungeon = dungeon })
    if cleaned == nil then
        return false
    end
    self.purpose = cleaned
    return true
end

-- Someone left: the listing is announced with `members` (the party as it
-- was) until the open slot is posted or the party fills up again.
function Listing:Hold(members)
    if self.active and self.held == nil then
        self.held = members
    end
end

-- Whether the listing is held as the party was.
function Listing:Held()
    return self.held ~= nil
end

-- Posts the open slot: the listing is announced as the party is now, and a
-- dungeon's one open slot as `role` (the role of whoever left, where it's
-- known), until the party changes size.
function Listing:Post(role)
    self.held = nil
    self.openRole = role
end

-- Holds a dungeon listing's slot for `hold` ({ name, role?, classToken?,
-- level? }), a player logging over to that character: it's announced as a
-- member marked h (logging over), so every board counts the slot filled.
-- A new hold for the same name replaces the last. With `members` (the
-- party's size), only while a seat is left. True when held.
function Listing:HoldSlot(hold, members)
    if not self.active or self.purpose.kind ~= "dungeon" or type(hold) ~= "table" or type(hold.name) ~= "string" then
        return false
    end
    self:ReleaseSlot(hold.name)
    if type(members) == "number" and members + #self.heldSlots >= LfgListing.PARTY_SIZE then
        return false
    end
    table.insert(self.heldSlots, { name = hold.name, role = hold.role, classToken = hold.classToken,
        level = hold.level })
    return true
end

-- Reopens the slot held for `name`. True when one was held.
function Listing:ReleaseSlot(name)
    local index
    for index = #(self.heldSlots or {}), 1, -1 do
        if self.heldSlots[index].name == name then
            table.remove(self.heldSlots, index)
            return true
        end
    end
    return false
end

-- The slots held, each { name, role?, classToken?, level? }.
function Listing:HeldSlots()
    return self.active and self.heldSlots or {}
end

-- `members` with the held slots after them, each marked holding, up to a
-- full party. A held character already in the party isn't added twice.
local function withHeldSlots(members, heldSlots)
    if heldSlots == nil or heldSlots[1] == nil then
        return members
    end
    local present = {}
    local all = {}
    local index
    for index = 1, #members do
        present[members[index].name] = true
        all[index] = members[index]
    end
    for index = 1, #heldSlots do
        local hold = heldSlots[index]
        if not present[hold.name] and #all < LfgListing.PARTY_SIZE then
            table.insert(all, { name = hold.name, role = hold.role, classToken = hold.classToken, level = hold.level,
                holding = true })
        end
    end
    return all
end

-- `members` (each { key, classToken, chosen?, assignedRole?, role?, ... })
-- with each one's dungeon role: the one chosen on the board (by the party's
-- lister, or the member for themself), else the game's (set in the game's
-- party menu), else the one they have (the player's own preference), else
-- the first `rolesFor(classToken)` gives.
function LfgListing.FillRoles(members, rolesFor)
    local filled = {}
    local index
    for index = 1, #members do
        local member = members[index]
        local copy = {}
        local name, value
        for name, value in pairs(member) do
            copy[name] = value
        end
        local playable = rolesFor(member.classToken) or {}
        copy.role = member.chosen or member.assignedRole or member.role or playable[1]
        filled[index] = copy
    end
    return filled
end

-- Whether two run ranges are the same: equal, or the same dungeon ids in
-- any order.
local function sameRange(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then
        return a == b
    end
    if #a ~= #b then
        return false
    end
    local inA = {}
    local index
    for index = 1, #a do
        inA[a[index]] = true
    end
    for index = 1, #b do
        if not inA[b[index]] then
            return false
        end
    end
    return true
end

-- The dungeon a purpose lists, for a dungeon listing; else nil.
local function listedDungeon(purpose)
    return purpose.kind == "dungeon" and purpose.dungeon ~= nil and purpose.dungeon.id or nil
end

-- Changes a live listing's purpose and note. True, or false and why not.
function Listing:Update(purpose, note)
    if not self.active then
        return false, "you're not listed"
    end
    local cleaned, reason = LfgListing.CleanPurpose(purpose)
    if cleaned == nil then
        return false, reason
    end
    -- A run edited into a new range is open again.
    if cleaned.kind ~= "run" or self.purpose.kind ~= "run" or not sameRange(cleaned.range, self.purpose.range) then
        self.runChosen = nil
        self.runAnswered = nil
    end
    -- Slots held for another dungeon reopen.
    if listedDungeon(cleaned) == nil or listedDungeon(cleaned) ~= listedDungeon(self.purpose) then
        self.heldSlots = {}
    end
    self.purpose = cleaned
    self.note = cleanNote(note)
    -- Set by hand now.
    self.guessed = false
    return true
end

-- A same-party hand-off `state` (see State) fills in what a takeover from
-- the board couldn't know: the posted role and a run's "kept open" answer.
-- Anything the listing already set stays, and a run whose range was edited
-- since stays open. True when something was filled in.
function Listing:Restore(state)
    if not self.active or type(state) ~= "table" then
        return false
    end
    local changed = false
    if self.openRole == nil and OPEN_ROLES[state.openRole] then
        self.openRole = state.openRole
        changed = true
    end
    if self.runAnswered == nil and self.purpose ~= nil and self.purpose.kind == "run" and state.runAnswered == true
        and type(state.purpose) == "table" and state.purpose.kind == "run"
        and sameRange(state.purpose.range, self.purpose.range)
    then
        self.runAnswered = true
        changed = true
    end
    return changed
end

-- Takes the listing off the board (Not looking, or it expired).
function Listing:End()
    -- A run is kept, so the runner can list the next one in a click.
    if self.purpose ~= nil and self.purpose.kind == "run" then
        self.lastRun = self.purpose
    end
    self.runChosen = nil
    self.runAnswered = nil
    self.active = false
    self.purpose = nil
    self.note = nil
    self.startedAt = nil
    self.held = nil
    self.openRole = nil
    self.heldSlots = {}
    self.shared = nil
    self.partyId = nil
    self.carriedInstance = nil
end

function Listing:IsActive()
    return self.active == true
end

-- The runner chose dungeon `dungeon` ({ id, name, minLevel, maxLevel },
-- one the run covers) for their run, or kept it open to any (nil). The
-- board then shows the chosen one. False when not listed for a run.
function Listing:ChooseRun(dungeon)
    if not self.active or self.purpose.kind ~= "run" then
        return false
    end
    self.runChosen = dungeon
    self.runAnswered = true
    return true
end

-- The run's chosen dungeon, or nil while it's open to any.
function Listing:RunChosen()
    return self.active and self.runChosen or nil
end

-- Whether the runner answered "choose a dungeon?".
function Listing:RunAnswered()
    return self.active and self.runAnswered == true
end

-- The last run the player listed, after it ended (for listing the next
-- one), or nil.
function Listing:LastRun()
    return self.lastRun
end

function Listing:Purpose()
    return self.purpose
end

function Listing:Note()
    return self.note
end

-- When the listing started, or nil when it isn't listed.
function Listing:StartedAt()
    return self.active and self.startedAt or nil
end

-- Which listing this is, different on every start ("<started>.<count>"),
-- or nil when it isn't listed. A nudged guildmate's reply names it.
function Listing:Instance()
    if not self.active then
        return nil
    end
    return self.carriedInstance or (tostring(self.startedAt) .. "." .. tostring(self.starts or 0))
end

-- A dungeon party's open roles, given its `members`' roles; none once it's
-- full.
local function openRoles(members)
    if #members >= LfgListing.PARTY_SIZE then
        return {}
    end
    local taken = {}
    local index
    for index = 1, #members do
        local role = members[index].role
        if role ~= nil then
            taken[role] = (taken[role] or 0) + 1
        end
    end
    local open = {}
    for index = 1, #LfgListing.DUNGEON_ROLES do
        local slot = LfgListing.DUNGEON_ROLES[index]
        if (taken[slot.role] or 0) < slot.count then
            table.insert(open, slot.role)
        end
    end
    return open
end

-- What the guild is told of the listing, as LfgProtocol.Listing's fields,
-- given the party's `members` (each { name, classToken?, level?, role?,
-- isPlayer? }, the leader first); nil when it isn't listed. When the
-- leader isn't the player (isPlayer false), the player is its contact.
-- Ask to join is accepted unless `accepts` is false (the LFG button is
-- hidden) or the player is the contact (they can't invite). While held,
-- it's the party as it was, until the party is that big again; those who
-- have left it since are marked lf (a board lets none of them take it over).
function Listing:Announcement(members, accepts)
    if not self.active then
        return nil
    end
    local present
    if self.held ~= nil then
        if #members >= #self.held then
            self.held = nil
        else
            present = {}
            local index
            for index = 1, #members do
                present[members[index].name] = true
            end
            members = self.held
        end
    end
    -- Held slots count as filled.
    if self.purpose.kind == "dungeon" then
        members = withHeldSlots(members, self.heldSlots)
    end
    if self.held == nil and #members ~= LfgListing.PARTY_SIZE - 1 then
        self.openRole = nil
    end
    local purpose = self.purpose
    local listed = {}
    local index
    for index = 1, #members do
        local member = members[index]
        listed[index] = { n = member.name, c = member.classToken, l = member.level, r = member.role,
            h = member.holding == true or nil, rm = member.realm, lf = present ~= nil and not present[member.name] or nil }
    end
    local fields = {
        k = purpose.kind,
        p = purposeText(purpose),
        s = #members,
        x = purpose.kind == "raid" and LfgListing.RAID_SIZE or LfgListing.PARTY_SIZE,
        no = self.note,
        mb = listed,
        ct = members[1] ~= nil and members[1].isPlayer == false or nil,
        -- Which listing it is: a nudged guildmate's reply names it.
        li = self:Instance(),
        pi = self.partyId,
        sh = self.shared == true or nil,
    }
    fields.aj = accepts ~= false and not fields.ct
    if purpose.kind == "dungeon" then
        fields.lo = purpose.dungeon.minLevel
        fields.hi = purpose.dungeon.maxLevel
        -- Only an id a listing message can carry.
        local id = purpose.dungeon.id
        if type(id) == "string" and id ~= "" and Protocol.Length(id) <= Protocol.TEXT_LETTERS
            or type(id) == "number" and id >= 1 and id == math.floor(id)
        then
            fields.di = id
        end
        fields.r = openRoles(members)
        if self.openRole ~= nil then
            fields.r = { self.openRole }
        end
    elseif purpose.kind == "questing" then
        fields.lo = purpose.minLevel
        fields.hi = purpose.maxLevel
    elseif purpose.kind == "run" then
        -- Anyone below the highest dungeon it covers; the range says which.
        fields.lo = purpose.minLevel
        fields.hi = purpose.maxLevel
        fields.rr = purpose.range
        -- Chosen: the board names that dungeon, and it's for anyone below
        -- it.
        local chosen = self.runChosen
        if chosen ~= nil then
            fields.p = LfgListing.Truncate(chosen.name, Protocol.TEXT_LETTERS)
            fields.hi = chosen.maxLevel
            fields.cd = chosen.id
        end
    end
    return fields
end

-- The line Ask in guild types into guild chat for guildmates without the
-- add-on, from an Announcement's `fields`: the open roles for a dungeon
-- ("LF healer and 2 DPS for Stratholme (58–60), whisper me!"), else how
-- many more players, then the listing's note when it has one ("... whisper
-- me! Note: bring a key"). Nil when nobody's needed. A note too long for
-- one chat message is shortened to fit.
function LfgListing.GuildLine(fields)
    if type(fields) ~= "table" then
        return nil
    end
    local label = LfgListing.Label(fields.k, fields.p)
    -- A run's range is everyone below its top dungeon, not a level band.
    if fields.lo ~= nil and fields.hi ~= nil and fields.k ~= "run" then
        label = label .. " (" .. fields.lo .. "\226\128\147" .. fields.hi .. ")"
    end
    local wanted = {}
    if fields.k == "dungeon" then
        local taken = {}
        local index
        for index = 1, #(fields.mb or {}) do
            local role = fields.mb[index].r
            if role ~= nil then
                taken[role] = (taken[role] or 0) + 1
            end
        end
        local open = {}
        for index = 1, #(fields.r or {}) do
            open[fields.r[index]] = true
        end
        for index = 1, #LfgListing.DUNGEON_ROLES do
            local slot = LfgListing.DUNGEON_ROLES[index]
            if open[slot.role] then
                local count = math.max(slot.count - (taken[slot.role] or 0), 1)
                local name = slot.role == "dps" and "DPS" or slot.role
                table.insert(wanted, count > 1 and (count .. " " .. name) or name)
            end
        end
    else
        local more = (fields.x or 0) - (fields.s or 0)
        if more > 0 then
            wanted[1] = more .. " more"
        end
    end
    if wanted[1] == nil then
        return nil
    end
    local roles = wanted[1]
    local index
    for index = 2, #wanted do
        roles = roles .. (index == #wanted and " and " or ", ") .. wanted[index]
    end
    local line = "LF " .. roles .. " for " .. label .. ", whisper me!"
    local note = type(fields.no) == "string" and string.match(fields.no, "^%s*(.-)%s*$") or ""
    if note == "" then
        return line
    end
    local room = LfgListing.CHAT_BYTES - #line - #LfgListing.NOTE_PREFIX
    local letters = Protocol.Length(note)
    while #note > room and letters > 0 do
        letters = letters - 1
        note = LfgListing.Truncate(note, letters)
    end
    if note == "" then
        return line
    end
    return line .. LfgListing.NOTE_PREFIX .. note
end
