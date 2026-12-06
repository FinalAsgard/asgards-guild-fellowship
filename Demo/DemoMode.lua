local _, addon = ...

-- Dev build only: demo mode, for screenshots. While it's on, the add-on
-- sees the fake guild (DemoGuild) in place of the real one: the client
-- adapter's guild reads answer from it, so the fake guild gets its own
-- partition in saved data and the real one is never read or written.
--
-- Nothing leaves the add-on while it's on: add-on messages are paused
-- (Comm's SetPaused), and guild chat, channel posts and party invites are
-- printed locally instead of sent. Real guild chat and system lines
-- (logins, joins) aren't heard. Turning it off puts back exactly what it
-- replaced. It's never saved, so a reload ends it.
--
-- Once the add-on has scanned the fake roster and published its official
-- roster, the add-on's own data is filled in (Seed): Discord IDs, aliases
-- and verification, parties grouped with the user, pinned Friends, and
-- promotion requirements.
local DemoMode = {
    -- How often Seed checks whether the fake roster is ready for it.
    SEED_POLL_SECONDS = 5,
    -- What a muted send prints, before its text.
    NOT_SENT = "[Demo, not sent] ",
    -- The user's rank when switched to a plain member.
    MEMBER_RANK = 3,
    -- The client reads demo mode answers.
    READS = { "GetGuildIdentity", "IsInGuild", "GetGuildRosterCount", "GetGuildMember",
        "GetPlayerGuildRankIndex", "GetGuildRankNames", "ReadGuildEventLog", "HasGuildEventLog" },
    -- The client sends demo mode mutes.
    SENDS = { "SendGuildMessage", "SendChannelMessage", "SendMail", "InviteToParty" },
    -- The client's event frames demo mode stops while on, and their events.
    FRAMES = {
        { field = "presenceFrame", event = "CHAT_MSG_SYSTEM" },
        { field = "guildChatFrame", event = "CHAT_MSG_GUILD" },
        { field = "guildChatArgumentsFrame", event = "CHAT_MSG_GUILD" },
    },
    -- Promotion requirements: Initiates move up after a week, Members once
    -- verified on Discord and half a year in.
    REQUIREMENTS = {
        { rank = 4, kind = "player-guild-days", n = 7 },
        { rank = 3, kind = "player-guild-days", n = 180 },
        { rank = 3, kind = "discord-verified" },
    },
}
addon.DemoMode = DemoMode

local Demo = {}
Demo.__index = Demo

-- options:
--   client      the WoW adapter (Compatibility)
--   comm        the add-on message endpoint
--   controller  the RosterController
--   sync        guild sync v2 (CardSync): its catch-up publishes the fake
--               guild's official roster, as at a real login
--   profile     "forever" or "retail"
--   print       function(text) for a line in chat
--   changed     function() run after demo mode turns on or off, or seeds
--               (redraws). Optional.
function DemoMode.Create(options)
    return setmetatable({
        client = options.client,
        comm = options.comm,
        controller = options.controller,
        sync = options.sync,
        profile = options.profile,
        print = options.print or function() end,
        changed = options.changed or function() end,
        on = false,
        selfRank = 0,
        wiped = {},
    }, Demo)
end

function Demo:IsOn()
    return self.on
end

-- Whether the user shows as a plain member, not the Guild Master.
function Demo:IsMember()
    return self.selfRank ~= 0
end

-- The user's own character, as the real roster gives it, read before
-- demo mode replaces the roster.
function Demo:readSelf()
    local client = self.client
    local guid = client:GetPlayerGuid()
    local total = client:GetGuildRosterCount() or 0
    local index
    for index = 1, total do
        local member = client:GetGuildMember(index)
        if member ~= nil and guid ~= nil and member.guid == guid then
            return { name = member.name, guid = guid, classToken = member.classToken, level = member.level,
                zone = member.zone }
        end
    end
    return { name = client:GetPlayerFullName(), guid = guid, classToken = client:GetPlayerClass(),
        level = client:GetPlayerLevel() }
end

-- The realm (or region) the fake guild is on: the user's own.
function Demo:readRealm()
    local client = self.client
    local guild = client:GetGuildIdentity()
    if guild ~= nil then
        return guild.realm
    end
    if client:RealmIsRegion() then
        return client:GetRegionName()
    end
    local fullName = client:GetPlayerFullName()
    return fullName and string.match(fullName, "%-(.+)$") or nil
end

function Demo:build()
    self.data = addon.DemoGuild.Build({
        client = self.profile,
        realm = self.realm,
        self = self.me,
        selfRank = self.selfRank,
        now = self.client:Timestamp(),
    })
end

-- Puts the demo's reads and muted sends on the client, and pauses what's
-- heard. The originals are the adapter's own methods, put back by
-- removing the replacements.
function Demo:install()
    local client, demo = self.client, self
    client.GetGuildIdentity = function()
        return { name = demo.data.guild.name, realm = demo.data.guild.realm }
    end
    client.IsInGuild = function()
        return true
    end
    client.GetGuildRosterCount = function()
        return #demo.data.members
    end
    client.GetGuildMember = function(_, index)
        local member = demo.data.members[index]
        if member == nil then
            return nil
        end
        local copy = {}
        local key, value
        for key, value in pairs(member) do
            copy[key] = value
        end
        return copy
    end
    client.GetPlayerGuildRankIndex = function()
        return demo.selfRank
    end
    client.GetGuildRankNames = function()
        local names = {}
        local index
        for index = 1, #demo.data.rankNames do
            names[index] = demo.data.rankNames[index]
        end
        return names
    end
    client.ReadGuildEventLog = function()
        return demo.data.events
    end
    client.HasGuildEventLog = function()
        return true
    end
    local function muted(what)
        return function(_, text, target)
            demo.print(DemoMode.NOT_SENT .. what .. ": " .. tostring(text or target))
            return true
        end
    end
    client.SendGuildMessage = muted("guild chat")
    client.SendChannelMessage = muted("channel")
    client.InviteToParty = muted("party invite")
    client.SendMail = function(_, to)
        demo.print(DemoMode.NOT_SENT .. "mail to " .. tostring(to))
        return false
    end
    -- The fake guild's officers are its top two ranks.
    self.comm.RankHasFlag = function(_, rankIndex)
        return type(rankIndex) == "number" and rankIndex <= 1
    end
    self.comm:SetPaused(true)
    local index
    for index = 1, #DemoMode.FRAMES do
        local frame = client[DemoMode.FRAMES[index].field]
        if frame ~= nil then
            pcall(frame.UnregisterEvent, frame, DemoMode.FRAMES[index].event)
        end
    end
end

function Demo:uninstall()
    local client = self.client
    local index
    for index = 1, #DemoMode.READS do
        client[DemoMode.READS[index]] = nil
    end
    for index = 1, #DemoMode.SENDS do
        client[DemoMode.SENDS[index]] = nil
    end
    self.comm.RankHasFlag = nil
    self.comm:SetPaused(false)
    for index = 1, #DemoMode.FRAMES do
        local frame = client[DemoMode.FRAMES[index].field]
        if frame ~= nil then
            pcall(frame.RegisterEvent, frame, DemoMode.FRAMES[index].event)
        end
    end
end

-- The fake guild's saved data starts fresh the first time demo mode turns
-- on in a session; turned on again, it carries on. Only its own partition
-- is touched.
function Demo:wipe()
    local key = addon.FellowshipStore.PartitionKey(self.data.guild)
    local store = self.controller:Store()
    if key == nil or store == nil or self.wiped[key] or type(store.database) ~= "table"
        or type(store.database.guilds) ~= "table" then
        return
    end
    self.wiped[key] = true
    store.database.guilds[key] = nil
    store.partitions[key] = nil
end

-- Asks the game for the roster and the guild event log; both answer from
-- the demo's reads (or the real ones, once off).
function Demo:requestRefresh()
    self.client:RequestGuildRoster()
    self.client:RequestGuildEventLog()
end

-- Turns demo mode on. Returns false when it's already on.
function Demo:TurnOn()
    if self.on then
        return false
    end
    self.me = self:readSelf()
    self.realm = self:readRealm()
    self:build()
    self:wipe()
    self:install()
    self.on = true
    self.seeded = false
    self.announced = false
    self:requestRefresh()
    self:pollSeed()
    pcall(self.changed)
    return true
end

-- Turns demo mode off, back to the real guild. Returns false when it
-- wasn't on.
function Demo:TurnOff()
    if not self.on then
        return false
    end
    self:uninstall()
    self.on = false
    self:requestRefresh()
    pcall(self.changed)
    return true
end

-- Shows the user as a plain member (`member` true) or the Guild Master.
function Demo:SetMember(member)
    self.selfRank = member and DemoMode.MEMBER_RANK or 0
    if self.on then
        self:build()
        self:requestRefresh()
        pcall(self.changed)
    end
end

-- Seeds once the fake roster is scanned and on cards, checking every
-- SEED_POLL_SECONDS while demo mode stays on.
function Demo:pollSeed()
    if not self.on or self.seeded then
        return
    end
    if self:Seed() then
        return
    end
    self.client:After(DemoMode.SEED_POLL_SECONDS, function()
        self:pollSeed()
    end)
end

-- Fills in the add-on's own data for the fake guild: Discord, parties,
-- Friends and promotion requirements. Waits (returns false) until the
-- roster is scanned and its official roster published; returns true once
-- done.
function Demo:Seed()
    if self.seeded then
        return true
    end
    local guild, partition, normalizer = self.controller:QuietContext()
    local selfKey = self.controller:SelfKey()
    if guild == nil or guild.name ~= addon.DemoGuild.NAME then
        return false
    end
    -- A first full scan, as at login: guild sync waits for one.
    if not partition:HasBeenScanned() then
        local scheduler = self.controller.scheduler
        if scheduler ~= nil and not scheduler:IsRunning() then
            scheduler:RequestFull(false)
        end
        return false
    end
    if selfKey == nil or partition:GetCharacter(selfKey) == nil then
        return false
    end
    if not partition:IsOnCards() then
        -- Scanned: a catch-up, as at login, publishes its official roster.
        if not self.announced and self.sync ~= nil then
            self.announced = true
            self.sync:Announce(1)
        end
        return false
    end
    local now = self.client:Timestamp() or 0
    local store = addon.CardStore.Create(partition:GetCards())
    local roster = addon.RosterCards.Create(partition, store, selfKey)
    local rules = addon.CardRules
    local players = self.data.players
    local dungeons = addon.DemoGuild.DUNGEONS[self.profile == "forever" and "forever" or "retail"]
    local partyAt = now - 400 * addon.DemoGuild.DAY
    local index
    for index = 1, #players do
        local player = players[index]
        local key = normalizer:Key(player.name)
        if key ~= nil and partition:GetCharacter(key) ~= nil then
            local discord = player.discord
            if discord ~= nil then
                store:Write(rules.KIND_DISCORD, key, discord.id, selfKey, now)
                if discord.alias ~= nil then
                    store:Write(rules.KIND_DISCORD_ALIAS, key, discord.alias, selfKey, now)
                end
                if discord.verified then
                    store:Write(rules.KIND_DISCORD_MEMBER, key, addon.DiscordBridge.MEMBER_PREFIX .. discord.id,
                        selfKey, now)
                    store:Write(rules.KIND_DISCORD_FIRST, key, key, selfKey, now - 30 * addon.DemoGuild.DAY)
                    store:Write(rules.KIND_DISCORD_SEEN, key, key, selfKey, now - addon.DemoGuild.HOUR)
                end
            end
            -- Parties with the user, spread over the last year.
            local party
            for party = 1, player.parties do
                partyAt = partyAt + 7 * addon.DemoGuild.HOUR
                partition:AddGroupHistory({ at = math.min(partyAt, now - addon.DemoGuild.HOUR),
                    characters = { selfKey, key }, dungeon = dungeons[(index + party) % #dungeons + 1] })
            end
            if player.friend then
                partition:AddFriend(key)
            end
        end
    end
    local requirements = addon.RankRequirements.Create(partition:GetRankRequirements(), {
        isOfficer = function()
            return true
        end,
    })
    for index = 1, #DemoMode.REQUIREMENTS do
        local wanted = DemoMode.REQUIREMENTS[index]
        local records = requirements:SetAutomated(wanted.rank, wanted.kind, true, wanted.n,
            self.data.rankNames[wanted.rank + 1], selfKey, now)
        local recordIndex
        for recordIndex = 1, #(records or {}) do
            store:Merge(addon.RankRequirements.CardFor(records[recordIndex]))
        end
    end
    roster:Rebuild(selfKey, now, "local")
    self.controller:Invalidate()
    self.seeded = true
    pcall(self.changed)
    return true
end
