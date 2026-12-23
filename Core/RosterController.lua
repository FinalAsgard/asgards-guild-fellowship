local _, addon = ...

-- Connects the guild roster, the store and the scan scheduler, for the AGF
-- window's pages and `/agf rescan`.
--
-- Opening the window never scans: it only reads live roster facts for
-- display. Scans are the ScanScheduler's job (daily at login, new members
-- as they appear, and on request).
-- Counts an expensive operation for `/agf perf`.
local function bump(name)
    if addon.PerfCounters ~= nil then
        addon.PerfCounters.Bump(name)
    end
end

local RosterController = {}
addon.RosterController = RosterController

local Controller = {}
Controller.__index = Controller

-- options:
--   client        the compatibility adapter
--   nameRules     the client profile's name rules
--   getDatabase   function() -> the SavedVariables root, or nil
--   onMainLinksChanged  optional function(keys, before): after a manual
--                 change to main links, with the set of every character
--                 key whose player was involved, and each one's main before
--                 the change (for guild sync)
--   onDeclaredChanged optional function(key, before): after `key` was
--                 declared its player's main by hand, or that was taken back,
--                 with whether it was declared before (for guild sync)
--   onOrganized   optional function(operation, key, argument): after any
--                 manual change made, with what it was (an Organize
--                 operation, its character and argument), for guild sync v2
--   onDiscordChanged  optional function(key, text) -> a card or nil: this
--                 user, an officer, set the Discord ID of `key`'s player
--                 from the player panel ("" clears it); nil when it wasn't
--                 saved
--   isDiscordLocked optional function(key) -> true while the Discord bridge
--                 locks the Discord ID of `key`'s player (DiscordSightings)
--   onProfileTextChanged optional function(key, kind, text) -> facts or
--                 nil: this user set the Discord alias, location or bio
--                 ("discordAlias", "location" or "bio") of `key`'s player
--                 from the player panel ("" clears it): their own player's
--                 as their own, an officer's for anyone else; nil when it
--                 wasn't saved
--   onAliasChanged  optional function(key, before): after a manual alias
--                 change to the player of `key`, with the alias before it
--                 ("" for none) (for guild sync)
--   onScanStarted  optional function(mode): a scan (full or incremental)
--                   begins
--   onScanFinished  optional function(summary, result): after every
--                   completed scan, with its summary and what ReconcileEngine
--                   applied (result.newKeys: the characters new to the store)
--   onChanged     optional function(): after anything the roster shows
--                 changed (a scan, sync, manual change, or roster update)
--   recruitRecord optional function(keys) -> a player's ad record (see
--                 RecruitStats), for the Recruiters leaderboard
--   isOfficer     optional function() -> true when the logged-in character
--                 is an officer
--   recentAds     optional function() -> the channels advertised in lately,
--                 newest first, as { label, ago } (see GuildRecruit:KnownAds)
--   offZones      optional function() -> the zones turned off with Off
--                 here, as { key, name, at } (see GuildRecruit:OffZones)
--   turnBackOn    optional function(zoneKey): turns a zone's prompts back on
--   onGuildLogChanged optional function(): the Guild Log or its filters
--                 changed (the Guild Log page draws itself again); it may
--                 also be set on the controller later
--   fellowshipMembers optional function() -> the other linked guilds'
--                 members, as live roster members by key (see
--                 MembershipCards.LiveOf); it may also be set later
function RosterController.Create(options)
    local controller = setmetatable({
        client = options.client,
        recruitRecord = options.recruitRecord,
        recentAds = options.recentAds,
        offZones = options.offZones,
        turnBackOn = options.turnBackOn,
        guildLog = options.guildLog,
        onGuildLogChanged = options.onGuildLogChanged,
        rankName = options.rankName,
        isOfficer = options.isOfficer or function()
            return false
        end,
        onMainLinksChanged = options.onMainLinksChanged,
        onAliasChanged = options.onAliasChanged,
        onDiscordChanged = options.onDiscordChanged,
        isDiscordLocked = options.isDiscordLocked,
        onProfileTextChanged = options.onProfileTextChanged,
        onDeclaredChanged = options.onDeclaredChanged,
        onOrganized = options.onOrganized,
        onScanFinished = options.onScanFinished,
        onChanged = options.onChanged,
        getDatabase = options.getDatabase,
        nameRules = options.nameRules or {},
        fellowshipMembers = options.fellowshipMembers,
    }, Controller)
    controller.scheduler = addon.ScanScheduler.Create({
        client = controller.client,
        rules = controller.nameRules,
        context = function()
            return controller:QuietContext()
        end,
        onStarted = function(mode)
            if options.onScanStarted ~= nil then
                options.onScanStarted(mode)
            end
        end,
        onFinished = function(result, summary)
            controller:OnScanFinished(result, summary)
        end,
        sharedRoster = function(normalizer)
            return controller:SharedRoster(normalizer)
        end,
    })
    return controller
end

function Controller:Print(message)
    self.client:Print(addon.Identity.chatPrefix .. " " .. message)
end

-- The name normalizer for `guild`, made once per guild and reused: it only
-- depends on the guild's home realm and the client's name rules.
function Controller:Normalizer(guild)
    local key = addon.FellowshipStore.PartitionKey(guild) or tostring(guild.realm)
    self.normalizers = self.normalizers or {}
    if self.normalizers[key] == nil then
        self.normalizers[key] = addon.NameNormalizer.Create({
            homeRealm = guild.realm,
            twoPartNames = self.nameRules.twoPartNames,
        })
    end
    return self.normalizers[key]
end

function Controller:Store()
    local database = self.getDatabase()
    if database == nil then
        return nil
    end
    if self.store == nil or self.store.database ~= database then
        self.store = addon.FellowshipStore.Create(database)
    end
    return self.store
end

-- The current guild, its partition, and a normalizer, or nil and the
-- message explaining why not.
function Controller:QuietContext()
    local guild = self.client:GetGuildIdentity()
    if guild == nil then
        if self.client:IsInGuild() then
            return nil, "Guild information isn't available yet. Try again in a moment."
        end
        return nil, "You're not in a guild, so there is no roster to show."
    end
    local store = self:Store()
    if store == nil then
        return nil, "Saved data is unavailable, so the roster can't be shown."
    end
    local partition, reason = store:Partition(guild)
    if partition == nil then
        return nil, "The roster can't be shown: " .. tostring(reason) .. "."
    end
    return guild, partition, self:Normalizer(guild)
end

-- The logged-in character's key in the current guild's roster, or nil.
-- The game spells the player's own name differently from the roster on
-- some clients (WoW Forever reports only the first name), so the roster
-- decides: the stored character named "Name-Realm" when there is one,
-- otherwise the roster member with the player's GUID, otherwise (with
-- two-part names) the only roster member with the player's first name.
-- A key found in the roster is remembered for this guild and character.
function Controller:SelfKey()
    local guild, partition, normalizer = self:QuietContext()
    local fullName = self.client:GetPlayerFullName()
    if guild == nil or fullName == nil then
        return nil
    end
    local guid = self.client:GetPlayerGuid()
    local cache = self.selfKeyCache
    if cache ~= nil and cache.partition == partition.key and cache.fullName == fullName and cache.guid == guid then
        return cache.key
    end
    local key = normalizer:Key(fullName)
    if key == nil or partition:GetCharacter(key) == nil then
        key = self:FindInRoster(normalizer, fullName, guid)
        if key == nil then
            -- Not in the roster yet: Name-Realm is the best guess, except
            -- where it can't be right (only the first name).
            return not self.nameRules.twoPartNames and normalizer:Key(fullName) or nil
        end
    end
    self.selfKeyCache = { partition = partition.key, fullName = fullName, guid = guid, key = key }
    return key
end

-- Another character's key in the current guild's roster (a party member,
-- say), by the same rules as SelfKey: the stored character named
-- "Name-Realm", otherwise the roster member with that GUID, otherwise (with
-- two-part names) the only roster member with that first name and no
-- other GUID. Nil when they aren't in the guild, or the first name is
-- shared.
function Controller:RosterKeyFor(name, guid)
    local guild, partition, normalizer = self:QuietContext()
    if guild == nil then
        return nil
    end
    local key = normalizer:Key(name)
    if key ~= nil and partition:GetCharacter(key) ~= nil then
        return key
    end
    return self:FindInRoster(normalizer, name, guid)
end

function Controller:FindInRoster(normalizer, fullName, guid)
    local firstName = normalizer:FirstName(fullName)
    local byName
    local key, member
    for key, member in pairs(self:LiveMembers(normalizer)) do
        if member ~= nil then
            if guid ~= nil and member.guid == guid then
                return key
            end
            -- A member whose GUID differs is someone else with that first
            -- name (an outsider in the party, say).
            if firstName ~= nil and normalizer:FirstName(member.name) == firstName
                and (guid == nil or member.guid == nil or member.guid == guid) then
                -- Two members sharing the first name: can't tell which.
                byName = byName == nil and normalizer:Key(member.name) or false
            end
        end
    end
    return byName or nil
end

function Controller:Context()
    local guild, partition, normalizer = self:QuietContext()
    if guild == nil then
        self:Print(partition)
        return nil
    end
    return guild, partition, normalizer
end

-- Saved data is ready (after login): let the scheduler run its daily check.
function Controller:OnSavedDataReady()
    self.scheduler:OnSavedDataReady()
end

function Controller:OnRosterUpdate()
    -- The shared roster copy is stale now (see LiveMembers).
    self.rosterGeneration = (self.rosterGeneration or 0) + 1
    self.snapshot = nil
    self.scheduler:OnRosterUpdate()
    self:Invalidate(true)
end

-- Changes whenever saved data the roster shows changes (local edits,
-- scans, guild sync), not on roster updates alone.
function Controller:DataRevision()
    return self.dataRevision or 0
end

-- A stamp for things worked out from saved data and the roster's notes,
-- ranks and levels (the guild note audit): it changes when saved data or
-- what the roster says about anyone changes, not on every roster update.
-- Read the roster (LiveMembers) first, so a new update is counted.
function Controller:AuditStamp(partition)
    return partition.key .. "#" .. tostring(self.dataRevision or 0) .. "#" .. tostring(self.rosterVersion or 0)
end

-- Changes whenever what the roster says about anyone (notes, ranks,
-- levels) changes, as part of AuditStamp. Read the roster (LiveMembers)
-- first, so a new update is counted.
function Controller:RosterVersion()
    return self.rosterVersion or 0
end

-- `/agf rescan` and the Guild Roster's Rescan.
function Controller:Rescan()
    if self.scheduler:IsRunning() then
        self:Print("A roster scan is already running.")
        return false
    end
    local guild = self:Context()
    if guild == nil then
        return false
    end
    self:Print("Scanning the guild roster...")
    return self.scheduler:RequestFull(true)
end

local function plural(count, word, many)
    return count .. " " .. (count == 1 and word or (many or (word .. "s")))
end

-- What a scan found, in words.
function RosterController.DescribeScan(summary)
    local parts = { plural(summary.newCharacters or 0, "new character") }
    if (summary.linked or 0) > 0 then
        table.insert(parts, plural(summary.linked, "alt") .. " linked")
    end
    if (summary.aliased or 0) > 0 then
        table.insert(parts, plural(summary.aliased, "alias", "aliases") .. " set")
    end
    if (summary.departed or 0) > 0 then
        table.insert(parts, plural(summary.departed, "character") .. " left")
    end
    if (summary.rejoined or 0) > 0 then
        table.insert(parts, plural(summary.rejoined, "character") .. " rejoined")
    end
    if (summary.promoted or 0) > 0 then
        table.insert(parts, plural(summary.promoted, "new acting main"))
    end
    return table.concat(parts, ", ")
end

function Controller:OnScanFinished(result, summary)
    -- A Rescan, the first scan, and any scan that found something are
    -- reported; a login scan or a quiet check that found nothing is not.
    local found = (summary.newCharacters or 0) + (summary.linked or 0) + (summary.aliased or 0)
        + (summary.departed or 0) + (summary.rejoined or 0) + (summary.promoted or 0)
    if summary.forced or summary.mode == "initial" or found > 0 then
        self:Print("Roster scanned: " .. RosterController.DescribeScan(summary) .. ".")
    end
    self:Invalidate()
    if self.onScanFinished ~= nil then
        self.onScanFinished(summary, result)
    end
end

-- For `/agf probe`: when the last full scan ran, and how many notes the
-- latest scan that found anything changed (an incremental scan that found
-- nothing records nothing). Returns lines of text.
function Controller:ScanProbeLines()
    local guild, partition = self:QuietContext()
    if guild == nil then
        return { partition }
    end
    local now = self.client:Timestamp()
    local function ago(at)
        return addon.RosterViewModel.Ago(math.max(0, (now or at) - at))
    end
    local lines = {}
    local full = partition:GetLastScan()
    table.insert(lines, "Last full scan: " .. (full ~= nil and ago(full) or "never") .. ".")
    local summary = partition:GetLastScanSummary()
    if summary == nil then
        table.insert(lines, "Last scan: none yet.")
    else
        local kind = summary.mode == "incremental" and "on a roster update" or "full"
        table.insert(lines, "Last scan (" .. kind .. ", " .. ago(summary.at) .. "): " ..
            plural(summary.notesChanged or 0, "note") .. " changed.")
    end
    if self.scheduler ~= nil and self.scheduler:IsRunning() then
        table.insert(lines, "A scan is running now.")
    end
    return lines
end

function Controller:Service()
    return addon.PlayerService.Create(self.current.partition, {
        normalizer = self:Normalizer(self.current.guild),
        now = function()
            return self.client:Timestamp() or 0
        end,
    })
end

-- Makes the current guild the one menus and organizing changes apply to,
-- for the AGF window's Roster. False without a guild.
function Controller:UseCurrentGuild()
    local guild, partition = self:QuietContext()
    if guild == nil then
        return false
    end
    if self.current == nil or self.current.partition ~= partition then
        self.current = { guild = guild, partition = partition }
    end
    return true
end

-- The right-click menu for a roster row: a list of { text, action }.
-- Character rows offer every organizing action that applies; player
-- headers offer the alias. A member is offered the alias only on their
-- own player.
function Controller:MenuFor(row)
    if self.current == nil or type(row) ~= "table" then
        return {}
    end
    if row.kind == "player" then
        local player = self.current.partition:GetPlayer(row.id)
        if player == nil then
            return {}
        end
        local entries = {}
        if self:CanEditPlayer(player.main) then
            table.insert(entries, { text = "Set alias...", action = "alias", key = player.main })
        end
        table.insert(entries, { text = "View player...", action = "view", key = player.main })
        return entries
    end
    local partition = self.current.partition
    local character = partition:GetCharacter(row.key)
    if character == nil then
        return {}
    end
    local player = partition:GetPlayer(character.player)
    local entries = {}
    -- A member gets the organizing actions only for their own characters.
    local editable = self:CanEditPlayer(row.key)
    if partition:IsInGuild(row.key) then
        -- A main with alts can't join another player.
        if not addon.PlayerService.HasAlts(partition, row.key)
            and (self:IsOfficerUser() or self:IsKnownOwn(row.key))
        then
            table.insert(entries, { text = "Link as alt of...", action = "setMain", key = row.key })
        end
        if editable and player ~= nil and player.main ~= row.key then
            table.insert(entries, { text = "Make this the main", action = "makeMain", key = row.key })
        end
    end
    if editable then
        table.insert(entries, { text = "Set alias...", action = "alias", key = row.key })
    end
    table.insert(entries, { text = "View player...", action = "view", key = row.key })
    if editable and partition:CharactersOf(character.player)[2] ~= nil then
        table.insert(entries, { text = "Split off as own player", action = "detach", key = row.key })
    end
    -- A character that left (greyed under Not in a linked guild): an officer
    -- can take it off its player for good. One still in a guild that was
    -- unlinked stays: it comes back when the guilds link again.
    if character.departed ~= nil and self:IsOfficerUser() then
        table.insert(entries, { text = "Remove from player", action = "purge", key = row.key })
    end
    return entries
end

-- Manual changes that move characters between players or change a main.
local MAIN_LINK_OPERATIONS = { SetMainPlayer = true, MakeMain = true, Detach = true }
-- Manual changes a member may make only to their own player.
local OWN_PLAYER_OPERATIONS = { SetAlias = true, MakeMain = true, Detach = true, SetDeclared = true }
local NOT_OWN_PLAYER = "members can only change their own player"
local NOT_KNOWN_OWN = "members can only link characters the add-on knows are theirs"

function Controller:IsOfficerUser()
    local ok, officer = pcall(self.isOfficer)
    return ok and officer == true
end

-- Whether `key` is on the logged-in character's player.
function Controller:IsOwnPlayer(key)
    local guild, partition = self:QuietContext()
    local selfKey = self:SelfKey()
    if guild == nil or selfKey == nil or type(key) ~= "string" then
        return false
    end
    if key == selfKey then
        return true
    end
    local own = partition:GetCharacter(selfKey)
    local character = partition:GetCharacter(key)
    return own ~= nil and character ~= nil and own.player == character.player
end

-- Whether this user may change the player of `key`: an officer anyone's,
-- a member only their own (the logged-in character's player).
function Controller:CanEditPlayer(key)
    return self:IsOfficerUser() or self:IsOwnPlayer(key)
end

-- Whether the add-on knows `key` is this user's character: on their
-- player, or one this install has logged in on.
function Controller:IsKnownOwn(key)
    if self:IsOwnPlayer(key) then
        return true
    end
    local guild, partition = self:QuietContext()
    if guild == nil then
        return false
    end
    local owned = partition:OwnCharacters()
    local index
    for index = 1, #owned do
        if owned[index] == key then
            return true
        end
    end
    return false
end

-- Whether the player `playerId` has a character the add-on knows is this
-- user's.
function Controller:IsKnownOwnPlayer(playerId)
    local guild, partition = self:QuietContext()
    if guild == nil or playerId == nil then
        return false
    end
    local keys = partition:CharactersOf(playerId)
    local index
    for index = 1, #keys do
        if self:IsKnownOwn(keys[index]) then
            return true
        end
    end
    return false
end

-- Whether this user may link `key` as an alt of the player `playerId`: an
-- officer any; a member only a character the add-on knows is theirs, onto
-- a player the add-on knows is theirs.
function Controller:CanLink(key, playerId)
    return self:IsOfficerUser() or (self:IsKnownOwn(key) and self:IsKnownOwnPlayer(playerId))
end

-- Adds every character of `key`'s player to the set `keys`.
function Controller:AddPlayerKeys(keys, key)
    local character = self.current.partition:GetCharacter(key)
    if character == nil then
        return keys
    end
    local members = self.current.partition:CharactersOf(character.player)
    local index
    for index = 1, #members do
        keys[members[index]] = true
    end
    return keys
end

-- The main of each character's player, for a set of character keys.
function Controller:MainsOf(keys)
    local mains = {}
    local key
    for key in pairs(keys) do
        local character = self.current.partition:GetCharacter(key)
        local player = character and self.current.partition:GetPlayer(character.player)
        mains[key] = player and player.main
    end
    return mains
end

-- Runs a manual change, reports a refusal, and redraws at once (no scan).
-- A change to main links reports every character of the players involved,
-- before and after, to onMainLinksChanged, with each one's main before the
-- change; an alias change reports its character to onAliasChanged, with
-- the alias before the change ("" for none).
function Controller:Organize(operation, key, ...)
    if self.current == nil then
        return false
    end
    if OWN_PLAYER_OPERATIONS[operation] and not self:CanEditPlayer(key) then
        self:Print("That change wasn't made: " .. NOT_OWN_PLAYER .. ".")
        return false
    end
    if operation == "SetMainPlayer" and not self:CanLink(key, (...)) then
        self:Print("That change wasn't made: " .. NOT_KNOWN_OWN .. ".")
        return false
    end
    local service = self:Service()
    local involved, before
    local aliasBefore = operation == "SetAlias" and self:AliasOf(key) or nil
    local declaredBefore = operation == "SetDeclared" and self.current.partition:IsDeclared(key) or nil
    if MAIN_LINK_OPERATIONS[operation] then
        involved = self:AddPlayerKeys({}, key)
        -- "Link as alt of…" also involves the player the character joins.
        local target = operation == "SetMainPlayer" and select(1, ...) or nil
        local joined = target ~= nil and self.current.partition:GetPlayer(target)
        if joined then
            self:AddPlayerKeys(involved, joined.main)
        end
        before = self:MainsOf(involved)
    end
    local ok, reason = service[operation](service, key, ...)
    if not ok then
        self:Print("That change wasn't made: " .. tostring(reason) .. ".")
    elseif involved ~= nil and self.onMainLinksChanged ~= nil then
        self.onMainLinksChanged(self:AddPlayerKeys(involved, key), before)
    elseif operation == "SetAlias" and self.onAliasChanged ~= nil then
        self.onAliasChanged(key, aliasBefore)
    elseif operation == "SetDeclared" and self.onDeclaredChanged ~= nil then
        self.onDeclaredChanged(key, declaredBefore == true)
    end
    if ok and self.onOrganized ~= nil then
        self.onOrganized(operation, key, ...)
    end
    self:Refresh()
    return ok == true
end

function Controller:SetMainPlayer(key, playerId)
    return self:Organize("SetMainPlayer", key, playerId)
end

function Controller:MakeMain(key)
    return self:Organize("MakeMain", key)
end

function Controller:SetAlias(key, alias)
    return self:Organize("SetAlias", key, alias)
end

function Controller:Detach(key)
    return self:Organize("Detach", key)
end

-- The other player that already has Discord ID `text` (see
-- PlayerService:DiscordOwner), as { id, label }, or nil.
function Controller:DiscordOwner(key, text)
    local guild, partition, normalizer = self:QuietContext()
    if guild == nil then
        return nil
    end
    local service = addon.PlayerService.Create(partition, { normalizer = normalizer })
    local id = service:DiscordOwner(key, text)
    return id ~= nil and { id = id, label = service:PlayerName(id) } or nil
end

-- "Set Discord…" from the player panel: an officer sets the Discord ID
-- of `key`'s player to `text` ("" clears it), and redraws. The add-on's
-- window needn't have been opened. A Discord ID the Discord bridge locked
-- isn't changed. A Discord ID belongs to one player: one another player
-- already has isn't saved, and a warning says whose it is.
function Controller:SetDiscord(key, text)
    if self.onDiscordChanged == nil or (self.current == nil and self:QuietContext() == nil) then
        return false
    end
    if not self:IsOfficerUser() then
        self:Print("That Discord ID wasn't saved: only officers can set a Discord ID.")
        return false
    end
    if self.isDiscordLocked ~= nil and self.isDiscordLocked(key) == true then
        self:Print("That Discord ID wasn't saved: it was set by the Discord bridge, and only the bridge changes it.")
        return false
    end
    local other = self:DiscordOwner(key, text)
    if other ~= nil then
        self:Print("That Discord ID wasn't saved: it's already on " .. tostring(other.label)
            .. "'s player, and a Discord ID can only be on one player.")
        return false
    end
    if self.onDiscordChanged(key, text) == nil then
        self:Print("That Discord ID wasn't saved: the server time isn't known yet.")
        return false
    end
    self:Refresh()
    return true
end

-- An officer merges `key`'s whole player into the player `playerId`: its
-- alts move first, then its main, each as "Link as alt of…" would. True
-- when every character moved.
function Controller:MergeInto(key, playerId)
    if self.current == nil then
        return false
    end
    if not self:IsOfficerUser() then
        self:Print("That change wasn't made: only officers can merge players.")
        return false
    end
    local partition = self.current.partition
    local character = partition:GetCharacter(key)
    local player = character and partition:GetPlayer(character.player)
    if player == nil or partition:GetPlayer(playerId) == nil then
        return false
    end
    local main = player.main
    local keys = partition:CharactersOf(character.player)
    local index
    for index = 1, #keys do
        if keys[index] ~= main and not self:Organize("SetMainPlayer", keys[index], playerId) then
            return false
        end
    end
    return self:Organize("SetMainPlayer", main, playerId)
end

-- How a profile field is named when it wasn't saved.
local PROFILE_LABELS = { bio = "That bio", location = "That location", discordAlias = "That Discord alias" }

-- The Bio tab's Edit: sets the Discord alias, location or bio (`kind`) of
-- `key`'s player to `text` ("" clears it), for the user's own player or,
-- as an officer, anyone's, and redraws.
function Controller:SetProfileText(key, kind, text)
    if self.onProfileTextChanged == nil or (self.current == nil and self:QuietContext() == nil) then
        return false
    end
    local label = PROFILE_LABELS[kind] or "That location"
    if not addon.FellowshipStore.IsProfileText(kind, text) then
        self:Print(label .. " wasn't saved: it's longer than " .. tostring(addon.FellowshipStore.PROFILE_FIELDS[kind])
            .. " bytes (an accented letter takes two).")
        return false
    end
    if not self:CanEditPlayer(key) then
        self:Print(label .. " wasn't saved: " .. NOT_OWN_PLAYER .. ".")
        return false
    end
    if self.onProfileTextChanged(key, kind, text) == nil then
        self:Print(label .. " wasn't saved: this character isn't in the guild roster yet, or the server time "
            .. "isn't known yet.")
        return false
    end
    -- The panel can be open without the window.
    self:Invalidate()
    return true
end

-- "Declare as my main": `key` must be its player's main.
function Controller:SetDeclared(key, declared)
    return self:Organize("SetDeclared", key, declared)
end

-- How many players the "Link as alt of…" picker lists at most.
RosterController.SEARCH_LIMIT = 50

-- Results for the "Link as alt of…" picker, without `key`'s own player; a
-- member gets only players the add-on knows are theirs.
function Controller:SearchPlayers(key, query)
    if self.current == nil then
        return {}
    end
    local service = self:Service()
    local ownPlayer = service:PlayerOf(key)
    local results = {}
    -- Filtered before the limit, so a member's own players aren't crowded
    -- out by matches they can't pick.
    local found = service:SearchPlayers(query)
    local index
    for index = 1, #found do
        if #results >= RosterController.SEARCH_LIMIT then
            break
        end
        if found[index].id ~= ownPlayer and self:CanLink(key, found[index].id) then
            local entry = found[index]
            -- The main's name in its class color.
            local main = self.current.partition:GetCharacter(entry.main)
            entry.color = type(self.client.GetClassColor) == "function" and main ~= nil
                and self.client:GetClassColor(main.class) or nil
            table.insert(results, entry)
        end
    end
    return results
end

-- The Add alt picker's characters for player `playerId` (see
-- PlayerPanelViewModel.AltCandidates); a member gets only characters the
-- add-on knows are theirs, so every pick is one they may make.
function Controller:AltCandidates(playerId, query)
    local guild, partition, normalizer = self:QuietContext()
    if guild == nil then
        return {}
    end
    local client = self.client
    local controller = self
    return addon.PlayerPanelViewModel.AltCandidates({
        partition = partition,
        playerId = playerId,
        members = self:LiveMembers(normalizer),
        normalizer = normalizer,
        classColor = type(client.GetClassColor) == "function" and function(classToken)
            return client:GetClassColor(classToken)
        end or nil,
        className = type(client.GetClassName) == "function" and function(classToken)
            return client:GetClassName(classToken)
        end or nil,
        known = not self:IsOfficerUser() and function(key)
            return controller:IsKnownOwn(key)
        end or nil,
    }, query, RosterController.SEARCH_LIMIT)
end

-- The alias to prefill in "Set alias…".
function Controller:AliasOf(key)
    if self.current == nil then
        return ""
    end
    local _, player = self:Service():PlayerOf(key)
    return player and player.alias or ""
end

-- Purges one departed character, keeping its player's history entry.
function Controller:Purge(key)
    if self.current == nil then
        return false
    end
    local ok, reason = self:Service():Purge(key)
    if not ok then
        self:Print("That character can't be purged: " .. reason .. ".")
    end
    self:Refresh()
    return ok
end

function Controller:PurgeAllDeparted()
    if self.current == nil then
        return 0
    end
    local purged = self:Service():PurgeAllDeparted()
    self:Print("Purged " .. plural(purged, "departed character") .. ".")
    self:Refresh()
    return purged
end

-- True when two roster reads hold the same characters with the same notes,
-- ranks and levels.
local function sameRosterFacts(members, last)
    if last == nil then
        return false
    end
    local count = 0
    local key, member
    for key, member in pairs(members) do
        local before = last[key]
        if before == nil or before.note ~= member.note or before.rankIndex ~= member.rankIndex
            or before.level ~= member.level
        then
            return false
        end
        count = count + 1
    end
    for _ in pairs(last) do
        count = count - 1
    end
    return count == 0
end

-- Live roster facts for display, keyed by character key. Unlike a scan,
-- this tolerates a partial roster.
--
-- The roster is read once per roster update and that one copy is shared by
-- every caller until the next update (OnRosterUpdate): callers must treat
-- it as read-only. An empty roster (not loaded yet) is read again next time.
function Controller:LiveMembers(normalizer)
    local snapshot = self.snapshot
    if snapshot ~= nil and snapshot.normalizer == normalizer and snapshot.generation == self.rosterGeneration then
        return snapshot.members
    end
    bump("rosterReads")
    local members = {}
    local count = self.client:GetGuildRosterCount() or 0
    -- Complete when every row has a key and no name repeats (see
    -- SharedRoster).
    local complete = count > 0
    local index
    for index = 1, count do
        local member = self.client:GetGuildMember(index)
        local key = member and normalizer:Key(member.name)
        if key == nil or members[key] ~= nil then
            complete = false
        end
        if key ~= nil then
            members[key] = member
        end
    end
    if next(members) ~= nil then
        self.snapshot = { normalizer = normalizer, generation = self.rosterGeneration, members = members,
            complete = complete }
        -- What the roster says about anyone changed (see AuditStamp).
        if not sameRosterFacts(members, self.lastMembers) then
            self.rosterVersion = (self.rosterVersion or 0) + 1
        end
        self.lastMembers = members
    end
    return members
end

-- The shared roster read (LiveMembers), and whether it's complete: every
-- row had a key and no name repeated, so it can stand in for a scan's own
-- read (see ScanScheduler's sharedRoster).
function Controller:SharedRoster(normalizer)
    local members = self:LiveMembers(normalizer)
    local snapshot = self.snapshot
    return members, snapshot ~= nil and snapshot.members == members and snapshot.complete == true
end

-- The members the Roster shows: the live roster (LiveMembers), plus, in a
-- Fellowship of linked guilds, the other guilds' members as their add-on
-- users report them. Read-only, like LiveMembers. Everything else that
-- reads the roster (notes, greetings, promotions) stays with this guild's
-- own LiveMembers.
function Controller:FellowshipMembers(normalizer)
    local members = self:LiveMembers(normalizer)
    local others = type(self.fellowshipMembers) == "function" and self.fellowshipMembers() or nil
    if others == nil or next(others) == nil then
        return members
    end
    local cached = self.fellowshipSnapshot
    if cached ~= nil and cached.members == members and cached.others == others then
        return cached.combined
    end
    local combined = {}
    local key, member
    for key, member in pairs(others) do
        combined[key] = member
    end
    for key, member in pairs(members) do
        combined[key] = member
    end
    self.fellowshipSnapshot = { members = members, others = others, combined = combined }
    return combined
end

-- Something the roster shows changed (saved data, live facts, or a view
-- setting): bump the revision and tell whoever shows it.
function Controller:Refresh()
    self.dataRevision = (self.dataRevision or 0) + 1
    self:NotifyChanged()
end

function Controller:NotifyChanged()
    if self.onChanged ~= nil then
        self.onChanged()
    end
end

-- Data changed: whoever shows the roster draws it again. `fromRoster` when
-- it's only the live roster that may have changed (a roster update), not
-- saved data.
function Controller:Invalidate(fromRoster)
    if not fromRoster then
        self.dataRevision = (self.dataRevision or 0) + 1
    end
    self:NotifyChanged()
end

-- The Recruiters rows (see RecruitStats.Recruiters) for the current
-- guild, for every member; nil without a guild or a source of records.
function Controller:Recruiters()
    local guild, partition, normalizer = self:QuietContext()
    if guild == nil or self.recruitRecord == nil then
        return nil
    end
    return addon.RecruitStats.Recruiters({
        partition = partition,
        normalizer = normalizer,
        recordOf = self.recruitRecord,
        now = self.client:Timestamp(),
    })
end

-- The Recruiters leaderboard's rows, for every member, or nil without a
-- guild. It starts with a heading row ({ kind = "heading", label, recent,
-- total }: its column titles), and says so when nobody has advertised.
--   { kind = "recruiter", label, recent, total, place, playerId, player, own }
--       place: 1 for the top; player: the player's main as the roster knows
--       them ({ name, color, alias, playerId }, see GuildLogCharacter), or
--       nil; own: the logged-in character's player
--   { kind = "empty", label }
function Controller:RecruitersView()
    local recruiters = self:Recruiters()
    if recruiters == nil then
        return nil
    end
    local _, partition, normalizer = self:QuietContext()
    local selfKey = self:SelfKey()
    local own = selfKey ~= nil and partition:GetCharacter(selfKey) or nil
    local ownId = own and own.player or nil
    local rows = { { kind = "heading", label = "Player", recent = "Last 30 days", total = "All time" } }
    local index
    for index = 1, #recruiters do
        local row = recruiters[index]
        local player = row.playerId ~= nil and partition:GetPlayer(row.playerId) or nil
        table.insert(rows, {
            kind = "recruiter",
            label = row.label,
            recent = row.recent,
            total = row.total,
            place = index,
            playerId = row.playerId,
            player = player ~= nil and self:GuildLogCharacter(player.main, partition, normalizer) or nil,
            own = ownId ~= nil and row.playerId == ownId,
        })
    end
    if recruiters[1] == nil then
        table.insert(rows, { kind = "empty", label = "Nobody has advertised yet." })
    end
    return rows
end

-- Who posted an ad, as the Recruiters leaderboard names players: the alias,
-- else the main's name. Someone the roster doesn't know goes by their own
-- name. Nil when the poster isn't known.
function Controller:PosterLabel(poster, partition, normalizer)
    if type(poster) ~= "table" then
        return nil
    end
    local character = type(poster.k) == "string" and partition:GetCharacter(poster.k) or nil
    local player = character and partition:GetPlayer(character.player)
    if player ~= nil then
        if player.alias ~= nil then
            return player.alias
        end
        local main = partition:GetCharacter(player.main)
        return normalizer:Display(main and main.name or player.main)
    end
    local name = poster.n or poster.k
    return name and normalizer:Display(name) or nil
end

-- The Advertised Zones tab's rows, for every member: the channels this client
-- knows were advertised in lately, newest first, with who posted, how long
-- ago, and when the next guild ad is welcome there. It starts with a
-- heading row ({ kind = "heading", label, by, recent, next }: its column
-- titles), and says so when there are none. Then, when any zone was turned
-- off with Off here, a heading and a row for each, with when it was turned
-- off and a button (`action`) to turn it back on.
--   { kind = "ad", label, by, recent, next, poster }
--       recent: how long ago; next: "Due" or "In N min"; poster: the
--       character who posted, as the roster knows them ({ name, color,
--       alias, playerId }, see GuildLogCharacter), or nil
--   { kind = "empty", label }
--   { kind = "off", label, by, action, zoneKey }
function Controller:RecentAdsView()
    local rows = { { kind = "heading", label = "Channel", by = "Posted by", recent = "When", next = "Next ad" } }
    local guild, partition, normalizer = self:QuietContext()
    local ok, ads = pcall(self.recentAds or function() return {} end)
    ads = ok and type(ads) == "table" and ads or {}
    local index
    for index = 1, #ads do
        local by = guild ~= nil and self:PosterLabel(ads[index].poster, partition, normalizer) or nil
        local poster = ads[index].poster
        table.insert(rows, {
            kind = "ad",
            label = ads[index].label,
            by = by or "|cff9d9d9dnot known|r",
            recent = ads[index].ago,
            next = ads[index].next,
            poster = guild ~= nil and type(poster) == "table" and type(poster.k) == "string"
                and self:GuildLogCharacter(poster.k, partition, normalizer) or nil,
        })
    end
    if ads[1] == nil then
        table.insert(rows, { kind = "empty", label = "No advertised zones known." })
    end
    local okZones, zones = pcall(self.offZones or function() return {} end)
    zones = okZones and type(zones) == "table" and zones or {}
    if zones[1] ~= nil then
        table.insert(rows, { kind = "empty", label = "" })
        table.insert(rows, { kind = "heading", label = "Turned off with Off here", by = "Since", recent = "" })
    end
    for index = 1, #zones do
        table.insert(rows, {
            kind = "off",
            label = zones[index].name .. " (General and Trade)",
            by = self.client:FormatDate(zones[index].at),
            action = "Turn back on",
            zoneKey = zones[index].key,
        })
    end
    return rows
end

-- "Turn back on" on the Advertised Zones tab: prompts in the zone `zoneKey`
-- may show again.
function Controller:TurnBackOn(zoneKey)
    if self.turnBackOn ~= nil then
        pcall(self.turnBackOn, zoneKey)
    end
end

-- What the Guild Log page shows now: search text, range (days back, or
-- nil for all), and show (one event type, or nil for every event).
function Controller:GuildLogFilters()
    if self.logFilters == nil then
        self.logFilters = { search = "", range = nil, show = nil }
    end
    return self.logFilters
end

-- The characters a Guild Log search for `text` matches: every character of
-- each player whose alias, or any of whose characters' names, contains it,
-- and characters the roster no longer knows whose logged name contains it.
-- An entry matches when its character or the officer who acted is in the
-- set. Nil for no search.
function Controller:GuildLogSearchSet(text, log, partition, normalizer)
    local needle = string.lower((string.gsub(text or "", "^%s*(.-)%s*$", "%1")))
    if needle == "" then
        return nil
    end
    local function contains(value)
        return type(value) == "string" and string.find(string.lower(value), needle, 1, true) ~= nil
    end
    local set = {}
    if partition ~= nil then
        partition:EachPlayer(function(id, player)
            local keys = partition:CharactersOf(id)
            local matched = contains(player.alias)
            local index
            for index = 1, #keys do
                local character = partition:GetCharacter(keys[index])
                matched = matched or contains(normalizer:Display(character and character.name or keys[index]))
            end
            if matched then
                for index = 1, #keys do
                    set[keys[index]] = true
                end
            end
        end)
    end
    local entries = log:Entries()
    local index
    for index = 1, #entries do
        local entry = entries[index]
        local known = partition ~= nil and partition:GetCharacter(entry.character) ~= nil
        if not known and (contains(entry.name) or contains(entry.character)) then
            set[entry.character] = true
        end
    end
    return set
end

-- How the Guild Log names a character the roster knows: its name, class
-- color, its player's alias, and the player's id; nil for one it doesn't.
function Controller:GuildLogCharacter(key, partition, normalizer)
    local character = partition ~= nil and partition:GetCharacter(key) or nil
    if character == nil then
        return nil
    end
    local player = partition:GetPlayer(character.player)
    local client = self.client
    return {
        name = normalizer:Display(character.name or key) or key,
        color = type(client.GetClassColor) == "function" and client:GetClassColor(character.class) or nil,
        alias = player and player.alias or nil,
        playerId = character.player,
    }
end

-- The Guild Log page's feed, for officers (see GuildLogView.Build): the
-- whole log, newest first, that passes the filters (see GuildLogFilters),
-- in day groups. Also `filters`. Nil for anyone else (see GuildLog).
function Controller:GuildLogFeed()
    local ok, log = pcall(self.guildLog or function() return nil end)
    if not ok or log == nil then
        return nil
    end
    local guild, partition, normalizer = self:QuietContext()
    if guild == nil then
        partition, normalizer = nil, nil
    end
    local filters = self:GuildLogFilters()
    local now = self.client:Timestamp()
    local feed = self:buildGuildLog(log, {
        show = filters.show,
        from = (filters.range ~= nil and now ~= nil) and (now - filters.range * addon.GuildLog.DAY) or nil,
        characters = self:GuildLogSearchSet(filters.search, log, partition, normalizer),
    }, partition, normalizer, now)
    feed.filters = filters
    return feed
end

-- Player `playerId`'s Guild Log, for the panel's Log tab: every entry for
-- any of their characters (as the character or the officer who acted),
-- newest first, over the whole log. `entries` are GuildLogView's entry
-- rows, `count` how many, and `search` what the Guild Log page searches to
-- show the same player (their alias, or their main's name). Nil for anyone
-- who isn't an officer (see GuildLog), or a player the roster doesn't know.
function Controller:PlayerGuildLog(playerId)
    local ok, log = pcall(self.guildLog or function() return nil end)
    if not ok or log == nil then
        return nil
    end
    local guild, partition, normalizer = self:QuietContext()
    local player = guild ~= nil and partition:GetPlayer(playerId) or nil
    if player == nil then
        return nil
    end
    local keys = partition:CharactersOf(playerId)
    local set = {}
    local index
    for index = 1, #keys do
        set[keys[index]] = true
    end
    local feed = self:buildGuildLog(log, { characters = set }, partition, normalizer, self.client:Timestamp())
    local entries = {}
    for index = 1, #feed.rows do
        if feed.rows[index].kind == "entry" then
            table.insert(entries, feed.rows[index])
        end
    end
    local search = player.alias
    if search == nil or search == "" then
        local main = partition:GetCharacter(player.main)
        search = normalizer:Display(main and main.name or player.main) or player.main
    end
    return { entries = entries, count = #entries, search = search }
end

-- GuildLogView.Build over `log` with `filters`, naming characters from
-- `partition` (nil when not in a guild).
function Controller:buildGuildLog(log, filters, partition, normalizer, now)
    local client, controller = self.client, self
    return addon.GuildLogView.Build({
        entries = log:Entries(),
        filters = filters,
        characterOf = function(key)
            return controller:GuildLogCharacter(key, partition, normalizer)
        end,
        rankName = self.rankName,
        dateOf = type(client.DateParts) == "function" and function(at)
            return client:DateParts(at)
        end or nil,
        now = now,
    })
end

-- The Guild Log page's controls: each changes the filters and redraws.
function Controller:SetGuildLogSearch(text)
    self:GuildLogFilters().search = type(text) == "string" and text or ""
    self:RefreshGuildLog()
end

-- `days` back (7, 30, or 90), or nil for all.
function Controller:SetGuildLogRange(days)
    self:GuildLogFilters().range = type(days) == "number" and days or nil
    self:RefreshGuildLog()
end

-- One event type (a GuildLog type), or nil for every event.
function Controller:SetGuildLogShow(eventType)
    self:GuildLogFilters().show = addon.GuildLogView.VERBS[eventType] ~= nil and eventType or nil
    self:RefreshGuildLog()
end

-- The log changed, or its filters did: whoever shows it (the Guild Log
-- page, see `onGuildLogChanged`) draws it again.
function Controller:RefreshGuildLog()
    if self.onGuildLogChanged ~= nil then
        self.onGuildLogChanged()
    end
end
