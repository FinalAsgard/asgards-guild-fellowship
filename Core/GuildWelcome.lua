local _, addon = ...

-- Guild Mail's welcome mail: one guild setting, a subject and a message
-- (with Guild Mail's placeholders) and an on/off switch that starts off.
-- Officers change it; it's kept per guild as officer settings in Guild
-- Recruit's way (RecruitConfig: { value, at, by }, newest change wins, only
-- officers' changes accepted), so it lasts across reloads, and it travels
-- to the guild's other add-on users as guild sync officer cards
-- (`shareSetting`; see RecruitConfig's cards). When the switch was last
-- turned on is kept: only characters first seen after it get the welcome.
--
-- Newcomers: a character this add-on first sees in the guild while welcome
-- mail is on (the "has joined the guild" message, or new in a roster scan)
-- is noted with when it was seen; one it already knew (a rejoiner), or any
-- from the first scan of a guild, isn't. A noted character is due
-- DUE_SECONDS later, so an alt has time to be linked. When due it's
-- skipped for good if its player has a character that was in the guild
-- before it, or that has been welcomed. Each player is welcomed once: of a
-- new player's noted characters, only their main is due (else the first
-- seen). A noted character that leaves is dropped. Welcomes are recorded
-- (MarkWelcomed) with the player's main, when, and by whom, and kept; each
-- is a guild sync officer card too (`shareWelcomed`, CardFor), so no other
-- officer welcomes them again.
--
-- Pure: the saved data and the clock are handed in.
--   partition()   -> the current guild's partition, or nil
--   keyOf(rawName) -> a character key for a name from a game message
--   selfKey()     -> the logged-in character's key, or nil
--   isOfficer(key) -> true when that character is an officer
--   now()         -> wall-clock seconds, or nil
--   onChange()    called when the welcome mail changed
--   shareSetting(name, entry) shares a welcome mail setting just changed
--                 here; optional
--   shareWelcomed(key, record) shares that this add-on welcomed `key`
--                 (record { main, at, by }); optional
local GuildWelcome = {
    -- How long after first being seen a newcomer is due a welcome.
    DUE_SECONDS = 24 * 60 * 60,
}
addon.GuildWelcome = GuildWelcome
-- Who was welcomed, as guild sync v2 cards (CardRules' "welcomed", tier
-- 4): about the welcomed character, holding their player's main, stamped
-- with when they were welcomed and by whom.
GuildWelcome.CARD_KIND = "welcomed"

local function textUpTo(letters)
    return function(value)
        return type(value) == "string" and addon.GuildMailComposer.Letters(value) <= letters
    end
end

-- The welcome mail's officer settings.
GuildWelcome.SETTINGS = {
    subject = { default = "", valid = textUpTo(addon.GuildMailComposer.SUBJECT_LETTERS) },
    body = { default = "", valid = textUpTo(addon.GuildMailComposer.BODY_LETTERS) },
    on = {
        default = false,
        valid = function(value)
            return type(value) == "boolean"
        end,
    },
}

addon.RecruitConfig.SCOPES.welcome = GuildWelcome.SETTINGS

-- How often each ledger's welcomed table changed this session, keyed by
-- the table itself (see WelcomedRevision).
local welcomedRevisions = setmetatable({}, { __mode = "k" })

-- A number that changes whenever `welcomed` (a ledger's welcomed table)
-- does, for work done from it.
function GuildWelcome.WelcomedRevision(welcomed)
    return welcomedRevisions[welcomed] or 0
end

-- The card recording that `key` was welcomed (`record`, the ledger's {
-- main, at, by }).
function GuildWelcome.CardFor(key, record)
    return addon.SettingCards.ToCard(GuildWelcome.CARD_KIND, key, { main = record.main, at = record.at,
        by = record.by })
end

-- The welcomed character and record { main, at, by } `card` holds, or nil.
function GuildWelcome.RecordOf(card)
    local record = addon.SettingCards.FromCard(card)
    if record == nil or type(record.main) ~= "string" or record.main == "" then
        return nil
    end
    return card.s, record
end

local Welcome = {}
Welcome.__index = Welcome

function GuildWelcome.Create(options)
    options = options or {}
    local function option(name, fallback)
        return type(options[name]) == "function" and options[name] or fallback
    end
    local function none()
        return nil
    end
    return setmetatable({
        partition = option("partition", none),
        keyOf = option("keyOf", none),
        selfKey = option("selfKey", none),
        isOfficer = option("isOfficer", function()
            return false
        end),
        now = option("now", none),
        onChange = option("onChange", function() end),
        shareSetting = option("shareSetting", function() end),
        shareWelcomed = option("shareWelcomed", function() end),
    }, Welcome)
end

-- The current guild's settings, or nil outside a guild.
function Welcome:Config()
    local ok, partition = pcall(self.partition)
    if not ok or partition == nil then
        return nil
    end
    return addon.RecruitConfig.Create(partition:GetWelcomeConfig(), {
        settings = GuildWelcome.SETTINGS,
        isOfficer = self.isOfficer,
    })
end

local function ask(callback, ...)
    local ok, value = pcall(callback, ...)
    if ok then
        return value
    end
    return nil
end

function Welcome:get(name)
    local config = self:Config()
    if config == nil then
        return GuildWelcome.SETTINGS[name].default
    end
    return config:Get(name)
end

function Welcome:Subject()
    return self:get("subject")
end

function Welcome:Body()
    return self:get("body")
end

function Welcome:IsOn()
    return self:get("on") == true
end

-- When welcome mail was last switched on (wall-clock seconds), or nil while
-- it's off.
function Welcome:OnSince()
    local config = self:Config()
    local entry = config and config:entry("on") or nil
    if entry == nil or entry.value ~= true then
        return nil
    end
    return entry.at
end

function Welcome:IsOfficer()
    local selfKey = ask(self.selfKey)
    return selfKey ~= nil and ask(self.isOfficer, selfKey) == true
end

-- An officer changes the welcome mail: `changes` holds any of subject,
-- body and on. Each changed one is saved stamped with now and the officer,
-- and the guild's add-on users are told. Returns true, or nil and a reason
-- a player can read.
function Welcome:Set(changes)
    local selfKey, now = ask(self.selfKey), ask(self.now)
    if not self:IsOfficer() then
        return nil, "only officers can change it"
    end
    local config = self:Config()
    if config == nil or type(now) ~= "number" then
        return nil, "saved data is unavailable"
    end
    local name
    for name in pairs(changes or {}) do
        if GuildWelcome.SETTINGS[name] == nil or not GuildWelcome.SETTINGS[name].valid(changes[name]) then
            return nil, "it can't be set to that"
        end
    end
    local changed = false
    for name in pairs(changes or {}) do
        if config:Get(name) ~= changes[name] then
            local entry = config:Set(name, changes[name], now, selfKey)
            if entry ~= nil then
                pcall(self.shareSetting, name, entry)
            end
            changed = true
        end
    end
    if changed then
        pcall(self.onChange)
    end
    return true
end

-- The welcome ledger, or nil outside a guild.
function Welcome:ledger()
    local partition = ask(self.partition)
    if partition == nil then
        return nil, nil
    end
    return partition:GetWelcomeLedger(), partition
end

-- Notes `key` as first seen now, when welcome mail is on and it's new to
-- the ledger. Returns true when noted.
function Welcome:note(key, ledger)
    local now = ask(self.now)
    local since = self:OnSince()
    if type(key) ~= "string" or type(now) ~= "number" or since == nil or now < since
        or ledger.seen[key] ~= nil or ledger.welcomed[key] ~= nil
    then
        return false
    end
    ledger.seen[key] = now
    return true
end

-- The game said `rawName` joined the guild. A character this add-on already
-- knew is rejoining and isn't new.
function Welcome:OnJoined(rawName)
    local ledger, partition = self:ledger()
    local key = ask(self.keyOf, rawName)
    if ledger == nil or key == nil or partition:GetCharacter(key) ~= nil then
        return false
    end
    return self:note(key, ledger)
end

-- A roster scan found `keys`, characters new to this add-on. A scan that
-- found every character it knows is the guild's first, so nobody in it is
-- new to the guild. Returns how many were noted.
function Welcome:OnScan(keys)
    local ledger, partition = self:ledger()
    if ledger == nil or type(keys) ~= "table" or #keys == 0 then
        return 0
    end
    local known = 0
    partition:EachCharacter(function()
        known = known + 1
    end)
    if known <= #keys then
        return 0
    end
    local noted = 0
    local index
    for index = 1, #keys do
        if self:note(keys[index], ledger) then
            noted = noted + 1
        end
    end
    return noted
end

-- The main of `key`'s player (`key` itself without one).
local function mainOf(partition, key)
    local character = partition:GetCharacter(key)
    local player = character and partition:GetPlayer(character.player)
    return player and player.main or key
end

-- The noted characters due a welcome at `now`, oldest first: each a
-- character key. Ones skipped for good, or gone, are dropped from the
-- ledger.
function Welcome:Due(now)
    local ledger, partition = self:ledger()
    if ledger == nil or type(now) ~= "number" then
        return {}
    end
    -- Noted characters by player, dropping any that left. One the roster
    -- hasn't shown yet (heard joining, not yet scanned) waits.
    local players = {}
    local key, at
    for key, at in pairs(ledger.seen) do
        local character = partition:GetCharacter(key)
        if type(at) ~= "number" or (character ~= nil and character.departed ~= nil) then
            ledger.seen[key] = nil
            -- Remembered, so a new player's alt leaving never makes the
            -- player someone who was here before.
            ledger.gone[key] = true
        elseif character ~= nil then
            local player = character.player
            players[player] = players[player] or {}
            table.insert(players[player], key)
        end
    end
    local due = {}
    local player, keys
    for player, keys in pairs(players) do
        -- Anyone of the player's who isn't a noted newcomer was in the guild
        -- first, even if they've left since, or was welcomed: the whole
        -- player is skipped for good.
        local settled = false
        local members = partition:CharactersOf(player)
        local index
        for index = 1, #members do
            local member = members[index]
            if ledger.welcomed[member] ~= nil or (ledger.seen[member] == nil and not ledger.gone[member]) then
                settled = true
            end
        end
        if settled then
            for index = 1, #keys do
                ledger.seen[keys[index]] = nil
            end
        else
            -- The main when it's a noted newcomer, else the first seen.
            local record = partition:GetPlayer(player)
            local main = record and record.main or nil
            local target = main ~= nil and ledger.seen[main] ~= nil and main or nil
            if target == nil then
                table.sort(keys, function(a, b)
                    if ledger.seen[a] ~= ledger.seen[b] then
                        return ledger.seen[a] < ledger.seen[b]
                    end
                    return a < b
                end)
                target = keys[1]
            end
            if ledger.seen[target] + GuildWelcome.DUE_SECONDS <= now then
                table.insert(due, target)
            end
        end
    end
    table.sort(due, function(a, b)
        if ledger.seen[a] ~= ledger.seen[b] then
            return ledger.seen[a] < ledger.seen[b]
        end
        return a < b
    end)
    return due
end

-- Records that `key` was welcomed at `at` by `by` (a character key): it and
-- every other character of its player are done.
function Welcome:MarkWelcomed(key, at, by)
    local ledger, partition = self:ledger()
    if ledger == nil or type(key) ~= "string" or type(at) ~= "number" then
        return false
    end
    ledger.welcomed[key] = { main = mainOf(partition, key), at = at, by = by }
    welcomedRevisions[ledger.welcomed] = (welcomedRevisions[ledger.welcomed] or 0) + 1
    ledger.seen[key] = nil
    return true
end

function Welcome:IsWelcomed(key)
    local ledger = self:ledger()
    return ledger ~= nil and ledger.welcomed[key] ~= nil
end

-- This add-on welcomed `key` at `at`: recorded, and shared so no other
-- officer welcomes them too.
function Welcome:Welcomed(key, at)
    if not self:MarkWelcomed(key, at, ask(self.selfKey)) then
        return false
    end
    local ledger = self:ledger()
    pcall(self.shareWelcomed, key, ledger.welcomed[key])
    return true
end

-- Forgets the newcomer `key` (their welcome was cancelled): not due again.
function Welcome:Forget(key)
    local ledger = self:ledger()
    if ledger == nil or type(key) ~= "string" then
        return false
    end
    ledger.seen[key] = nil
    return true
end
