local _, addon = ...

-- The only code that touches AceComm-3.0, ChatThrottleLib, AceSerializer-3.0,
-- the guild rank permission API, and combat, encounter and keystone state.
-- Messages are tables, serialized and sent to the guild (or only its
-- officers, or whispered to one guildmate) at ChatThrottleLib's
-- lowest ("BULK") priority, so sync traffic always yields to chat and other
-- add-ons. Small messages others should hear within seconds (Guild Greet's
-- "greeted") can ask for "NORMAL" instead. Like the WoW adapter, every method returns nil or false instead
-- of raising.
--
-- The game limits how fast each add-on message prefix may send, and
-- ChatThrottleLib holds a prefix's queue back while it's over that limit,
-- so a big sync backlog would hold up everything sent under the same
-- prefix. Messages others must hear within seconds (Guild Greet's
-- "greeted", Guild Recruit's ad times, the officer channel probe) go out
-- "live", under a second prefix of their own, at NORMAL priority. Until
-- every guildmate's add-on listens on the live prefix, each live message
-- is also sent under the sync prefix for older versions; both prefixes
-- reach the same receivers, which already ignore a message heard twice.
-- The Guild LFG Board has a prefix of its own (the "LFG" prefix), so its
-- listings and asks never wait on sync's limit or the live messages';
-- they too are copied under the sync prefix for older versions.
--
-- Linked guilds (see FellowshipNetwork) share a hidden custom channel:
-- once joined (UseChannel), BroadcastChannel sends there, paced a
-- message every CHANNEL_GAP_SECONDS, a best guess until `/agf probe
-- channel` measures what the channel takes.
--
-- The Greater Fellowship (see GreaterFellowshipNetwork) shares a public
-- channel anyone can join. Its messages go under a prefix of their own
-- (the "Greater" prefix), only ever to that channel (UseGreaterChannel,
-- BroadcastGreater), and are heard only by onGreater: nothing said there
-- under another prefix is taken from it, and nothing under the Greater
-- prefix reaches the other handlers.
--
-- A message heard on a custom channel isn't taken for the Fellowship's
-- until the client's own add-on message event says which channel it came on
-- (ObserveAddonMessages): it is handled one frame later, so that fact is
-- there whichever of AceComm's frame and ours heard the event first. One
-- from a channel that isn't the Fellowship's (the Greater Fellowship's
-- public one) is dropped, and its sender is ignored on the Fellowship's
-- route for the rest of the session. A client that gives no channel facts
-- keeps the old behavior: everything heard on a channel is accepted.
--
-- Every message sent carries the add-on's release version (SetVersion) as
-- its VERSION_FIELD, which older versions ignore, and every message heard
-- passes its sender's on to OnHeard.
local Comm = {
    DISTRIBUTION = "GUILD",
    WHISPER = "WHISPER",
    OFFICER = "OFFICER",
    CHANNEL = "CHANNEL",
    -- Best-guess pacing on the Fellowship's channel.
    CHANNEL_GAP_SECONDS = 0.25,
    PRIORITY = "BULK",
    PRIORITY_NORMAL = "NORMAL",
    PRIORITY_ALERT = "ALERT",
    -- Indexes in a rank's permission flags: listening and speaking in
    -- officer chat, and "view officer note".
    OFFICER_CHAT_LISTEN_FLAG = 3,
    OFFICER_CHAT_SPEAK_FLAG = 4,
    VIEW_OFFICER_NOTE_FLAG = 11,
    -- The field each message carries the sender's release version in.
    VERSION_FIELD = "av",
}
addon.Comm = Comm

local Endpoint = {}
Endpoint.__index = Endpoint

-- `client` is the WoW adapter; `prefix` the build's add-on message prefix,
-- `livePrefix`, when given, its prefix for live messages, `lfgPrefix`,
-- when given, its prefix for the Guild LFG Board's, and `greaterPrefix`,
-- when given, its prefix for the Greater Fellowship's public channel.
function Comm.Create(client, prefix, livePrefix, lfgPrefix, greaterPrefix)
    return setmetatable({ client = client, prefix = prefix, livePrefix = livePrefix, lfgPrefix = lfgPrefix,
        greaterPrefix = greaterPrefix, gate = addon.WhisperGate.Create(), pipes = {}, facts = {}, tainted = {} }, Endpoint)
end

-- Starts listening: onMessage(message, sender, prefix) runs for every guild
-- message with this prefix that deserializes to a table, onWhisper(message,
-- sender, prefix), when given, for every whispered one,
-- onOfficer(message, sender, prefix), when given, for every one sent to the
-- officer channel, and onChannel(message, sender, prefix), when given, for
-- every one sent to a custom channel (the Fellowship's), and
-- onGreater(message, sender), when given, for every one sent to a channel
-- under the Greater prefix (the Greater Fellowship's). `prefix` is the one
-- it came under, so a copy sent under two can be told from a message sent
-- twice. onChannel also gets the channel verdict ("fellowship" or
-- "unknown") and the channel facts as its fourth and fifth arguments, and
-- onRejected(message, sender, prefix, verdict, facts), when given, hears
-- the ones refused for coming from another channel or a tainted sender.
-- onGreater also gets a function that answers verdict, facts for the
-- sender's latest message on the channel (the event may come after it).
-- Returns false when the libraries are missing, so sync simply
-- stays off.
function Endpoint:Start(onMessage, onWhisper, onOfficer, onChannel, onGreater, onRejected)
    if self.endpoint ~= nil then
        return true
    end
    local aceComm = self.client:GetLibrary("AceComm-3.0")
    local serializer = self.client:GetLibrary("AceSerializer-3.0")
    if aceComm == nil or serializer == nil or type(onMessage) ~= "function" then
        return false
    end
    local endpoint = {}
    if not pcall(aceComm.Embed, aceComm, endpoint) then
        return false
    end
    local function heard(prefix, text, distribution, sender)
        local greater = self.greaterPrefix ~= nil and prefix == self.greaterPrefix
        local receive
        if greater then
            if distribution ~= Comm.CHANNEL then
                return
            end
            receive = onGreater
        else
            receive = distribution == Comm.DISTRIBUTION and onMessage
                or distribution == Comm.WHISPER and onWhisper
                or distribution == Comm.OFFICER and onOfficer
                or distribution == Comm.CHANNEL and onChannel or nil
        end
        if type(text) ~= "string" or type(sender) ~= "string" then
            return
        end
        local decoded, success, message = pcall(serializer.Deserialize, serializer, text)
        if not (decoded and success and type(message) == "table") then
            return
        end
        if type(self.onHeard) == "function" then
            local version = message[Comm.VERSION_FIELD]
            pcall(self.onHeard, sender, type(version) == "string" and version or nil)
        end
        if type(receive) ~= "function" then
            return
        end
        if greater then
            pcall(receive, message, sender, function()
                return self:ChannelVerdict(prefix, sender)
            end)
        elseif distribution == Comm.CHANNEL then
            local function handle()
                local verdict, facts = self:ChannelVerdict(prefix, sender)
                -- Each raw event speaks for one message.
                self.facts[prefix .. "\n" .. sender] = nil
                if verdict == "public" or self.tainted[sender] then
                    if type(onRejected) == "function" then
                        pcall(onRejected, message, sender, prefix, verdict == "public" and verdict or "tainted", facts)
                    end
                    return
                end
                pcall(receive, message, sender, prefix, verdict, facts)
            end
            if not self.client:After(0, handle) then
                handle()
            end
        else
            pcall(receive, message, sender, prefix)
        end
    end
    if not pcall(endpoint.RegisterComm, endpoint, self.prefix, heard) then
        return false
    end
    -- Without the live prefix, live messages still go out under the sync
    -- prefix.
    if self.livePrefix ~= nil and not pcall(endpoint.RegisterComm, endpoint, self.livePrefix, heard) then
        self.livePrefix = nil
    end
    -- Without the LFG prefix, the board's messages go out live instead.
    if self.lfgPrefix ~= nil and not pcall(endpoint.RegisterComm, endpoint, self.lfgPrefix, heard) then
        self.lfgPrefix = nil
    end
    -- Without the Greater prefix, nothing goes to the public channel.
    if self.greaterPrefix ~= nil and not pcall(endpoint.RegisterComm, endpoint, self.greaterPrefix, heard) then
        self.greaterPrefix = nil
    end
    self.endpoint = endpoint
    self.serializer = serializer
    if type(self.client.ObserveAddonMessages) == "function" then
        self.client:ObserveAddonMessages(function(prefix, distribution, sender, facts)
            self:observe(prefix, distribution, sender, facts)
        end)
    end
    return true
end

-- A channel message's raw event: remembers which channel it came on, and
-- taints a sender seen on another with one of this endpoint's own Fellowship
-- prefixes (sync, live or LFG). Other add-ons' prefixes, and the Greater one,
-- never taint.
function Endpoint:observe(prefix, distribution, sender, facts)
    if distribution ~= Comm.CHANNEL or type(prefix) ~= "string" or type(sender) ~= "string" then
        return
    end
    local own = prefix == self.prefix or prefix == self.livePrefix or prefix == self.lfgPrefix
    if not own and prefix ~= self.greaterPrefix then
        return
    end
    self.facts[prefix .. "\n" .. sender] = facts
    if own and self:verdictOf(facts) == "public" then
        self.tainted[sender] = true
    end
end

-- A channel's name for comparing: without case, and without a "5. " number
-- in front, should the game give one.
local function channelKey(name)
    if type(name) ~= "string" then
        return nil
    end
    return string.lower((string.gsub(name, "^%d+%.%s*", "")))
end

-- "fellowship" when `facts` put a message on the Fellowship's channel,
-- "public" when everything they say puts it on another, and "unknown" when
-- the client gave nothing to tell by (or no Fellowship channel is in use).
function Endpoint:verdictOf(facts)
    local number = self.channelNumber
    if type(facts) ~= "table" or number == nil or (facts.number == nil and facts.name == nil) then
        return "unknown"
    end
    local mine = facts.name ~= nil and channelKey(self.client:ChannelFullName(number)) or nil
    if facts.number == number or (mine ~= nil and channelKey(facts.name) == mine) then
        return "fellowship"
    end
    if facts.name ~= nil and mine == nil and facts.number == nil then
        return "unknown"
    end
    return "public"
end

-- The verdict and the facts for the latest message `sender` sent under
-- `prefix` on a channel.
function Endpoint:ChannelVerdict(prefix, sender)
    local facts = self.facts[prefix .. "\n" .. sender]
    return self:verdictOf(facts), facts
end

-- Calls onHeard(sender, version) for every add-on message with this prefix
-- heard from anyone, on any channel, before it's handled: proof that sender
-- has the add-on, and the release version their message carried (nil for
-- none). Set it before or after Start.
function Endpoint:OnHeard(onHeard)
    self.onHeard = onHeard
end

-- Puts `version` (a release version, or nil for none) on every message sent
-- from now on.
function Endpoint:SetVersion(version)
    self.version = type(version) == "string" and version or nil
end

-- `message` as it goes out: a copy carrying the add-on's version, or
-- `message` itself without one, so the caller's table never changes.
function Endpoint:stamped(message)
    if self.version == nil or message[Comm.VERSION_FIELD] ~= nil then
        return message
    end
    local copy = {}
    local key, value
    for key, value in pairs(message) do
        copy[key] = value
    end
    copy[Comm.VERSION_FIELD] = self.version
    return copy
end

-- Serializes `message` and sends it on `distribution` (to `target` for a
-- whisper) at `priority`. A live message goes under the live prefix (or,
-- with `live` "lfg", the LFG prefix, else the live one), with a copy under
-- the sync prefix for older add-ons. `onProgress(sent, total)`, when given,
-- hears the bytes sent so far after each piece goes out. Returns false when
-- it couldn't be sent.
function Endpoint:send(message, distribution, target, priority, live, onProgress)
    if self.endpoint == nil or type(message) ~= "table" then
        return false
    end
    local serialized, text = pcall(self.serializer.Serialize, self.serializer, self:stamped(message))
    if not serialized or type(text) ~= "string" then
        return false
    end
    local progress
    if type(onProgress) == "function" then
        progress = function(_, sent, total)
            pcall(onProgress, sent, total)
        end
    end
    local function sendUnder(prefix, sendPriority)
        local ok = pcall(self.endpoint.SendCommMessage, self.endpoint, prefix, text, distribution, target,
            sendPriority, progress)
        return ok
    end
    local fast = live == "lfg" and self.lfgPrefix or self.livePrefix
    if not live or fast == nil then
        return sendUnder(self.prefix, live and Comm.PRIORITY_NORMAL or priority)
    end
    local ok = sendUnder(fast, Comm.PRIORITY_NORMAL)
    -- A whisper goes once: a copy would double the errors when its target
    -- logs off. Every version that whispers listens on the live and LFG
    -- prefixes.
    if distribution ~= Comm.WHISPER then
        sendUnder(self.prefix, Comm.PRIORITY_NORMAL)
    end
    return ok
end

-- Sends `message` to the guild at `priority` (BULK when nil). Returns false
-- when it couldn't be sent.
function Endpoint:Broadcast(message, priority)
    return self:send(message, Comm.DISTRIBUTION, nil, priority or Comm.PRIORITY, false)
end

-- Sends `message` to the guild live: heard within seconds, however much
-- sync traffic is waiting. Returns false when it couldn't be sent.
function Endpoint:BroadcastLive(message)
    return self:send(message, Comm.DISTRIBUTION, nil, Comm.PRIORITY_NORMAL, true)
end

-- Sends Guild LFG Board `message` to the guild under the LFG prefix (live
-- without one), with the copy for older add-ons. Returns false when it
-- couldn't be sent.
function Endpoint:BroadcastLfg(message)
    return self:send(message, Comm.DISTRIBUTION, nil, Comm.PRIORITY_NORMAL, "lfg")
end

-- Sends to channel number `number` from now on (nil: none).
function Endpoint:UseChannel(number)
    self.channelNumber = type(number) == "number" and number or nil
    if self.channelNumber == nil then
        self.channelQueue = nil
    end
end

-- Whether a channel is in use.
function Endpoint:HasChannel()
    return self.channelNumber ~= nil
end

-- Sends `message` to the channel in use at `priority` (BULK when nil),
-- paced: one message every CHANNEL_GAP_SECONDS, the rest waiting in turn.
-- One above BULK (an LFG listing) waits only behind others above BULK, not
-- behind a card sync's backlog. `unpaced` sends at once (the probe).
-- Returns false without a channel or when it couldn't be sent; true when it
-- was sent, or is waiting its turn.
function Endpoint:BroadcastChannel(message, priority, unpaced)
    if self.channelNumber == nil or self.endpoint == nil or type(message) ~= "table" then
        return false
    end
    if unpaced then
        return self:send(message, Comm.CHANNEL, self.channelNumber, priority or Comm.PRIORITY, false)
    end
    self.channelQueue = self.channelQueue or {}
    priority = priority or Comm.PRIORITY
    local position = #self.channelQueue + 1
    if priority ~= Comm.PRIORITY then
        position = 1
        while self.channelQueue[position] ~= nil and self.channelQueue[position].priority ~= Comm.PRIORITY do
            position = position + 1
        end
    end
    table.insert(self.channelQueue, position, { message = message, priority = priority })
    if not self.pacing then
        return self:drainChannel() ~= false
    end
    return true
end

-- Sends to the Greater Fellowship's public channel, number `number`, from
-- now on (nil: none).
function Endpoint:UseGreaterChannel(number)
    self.greaterNumber = type(number) == "number" and number or nil
end

-- Sends `message` to the Greater Fellowship's public channel under the
-- Greater prefix (at BULK priority), never under another. Returns false
-- without that channel or prefix, or when it couldn't be sent.
function Endpoint:BroadcastGreater(message)
    if self.greaterNumber == nil or self.greaterPrefix == nil or self.endpoint == nil or type(message) ~= "table"
    then
        return false
    end
    local serialized, text = pcall(self.serializer.Serialize, self.serializer, self:stamped(message))
    if not serialized or type(text) ~= "string" then
        return false
    end
    return (pcall(self.endpoint.SendCommMessage, self.endpoint, self.greaterPrefix, text, Comm.CHANNEL,
        self.greaterNumber, Comm.PRIORITY))
end

-- Whether channel messages are still waiting their turn (or the last one
-- went out less than CHANNEL_GAP_SECONDS ago).
function Endpoint:ChannelPending()
    return self.pacing == true or (self.channelQueue ~= nil and self.channelQueue[1] ~= nil)
end

-- Sends the next queued channel message, and waits the gap before the
-- one after it. Returns whether that one was sent (nil with none).
function Endpoint:drainChannel()
    local queue = self.channelQueue
    local next = queue and table.remove(queue, 1)
    if next == nil or self.channelNumber == nil then
        self.pacing = false
        return nil
    end
    self.pacing = true
    local sent = self:send(next.message, Comm.CHANNEL, self.channelNumber, next.priority, false)
    if type(self.client.After) ~= "function" or not self.client:After(Comm.CHANNEL_GAP_SECONDS, function()
        self:drainChannel()
    end) then
        -- With no timers there's no pacing.
        self:drainChannel()
    end
    return sent
end

-- Calls online(name) before each whisper goes out: true, false, or nil when
-- the caller can't say whether that character is playing (the roster's live
-- flag, the party's units).
function Endpoint:SetOnlineCheck(online)
    self.onlineCheck = type(online) == "function" and online or nil
end

-- Whispers `message` to the character named `target` (at BULK priority,
-- or live when `live`). `options.priority` sends it at another priority,
-- `options.onProgress(sent, total)` hears how many bytes have gone out, and
-- `options.feature` names what whispers (else the message's type). Every
-- whisper goes through the WhisperGate: one message per target at a time,
-- checked for being online just before it goes out. Returns false when it
-- couldn't be sent (whispered add-on messages may not work on every
-- client), or false and "offline" when the target isn't playing; true when
-- it was sent or waits its turn.
function Endpoint:Whisper(message, target, live, options)
    if type(target) ~= "string" or target == "" or type(message) ~= "table" then
        return false
    end
    options = type(options) == "table" and options or {}
    self.gate:Enqueue(target, {
        message = message,
        live = live == "lfg" and "lfg" or live == true,
        options = options,
        feature = options.feature or message.t,
    })
    return self:pump(target)
end

-- Sends the next message waiting for `target`, if none is going out.
function Endpoint:pump(target)
    local now = self.client:Timestamp()
    local entry, token = self.gate:Next(target, now)
    if entry == nil then
        return true
    end
    local online
    if self.onlineCheck ~= nil then
        local ok, answer = pcall(self.onlineCheck, target)
        if ok then
            online = answer
        end
    end
    if not self.gate:CanSend(target, now, { online = online }) then
        self.gate:CountHeldBack()
        self.gate:Done(target, token)
        -- Whatever waits behind it is for the same absent player.
        local behind, behindToken = self.gate:Next(target, now)
        while behind ~= nil do
            self.gate:CountHeldBack()
            self.gate:Done(target, behindToken)
            behind, behindToken = self.gate:Next(target, now)
        end
        return false, "offline"
    end
    local function progress(sent, total)
        self.gate:PartSent(target, self.client:Timestamp(), entry.feature)
        if type(entry.options.onProgress) == "function" then
            pcall(entry.options.onProgress, sent, total)
        end
        if type(sent) == "number" and type(total) == "number" and sent >= total then
            -- A late finish of a message that was given up on as stuck
            -- releases nothing: only the message going out now does.
            if self.gate:Done(target, token) then
                self:pump(target)
            end
        end
    end
    local sent = self:send(entry.message, Comm.WHISPER, target, entry.options.priority or Comm.PRIORITY,
        entry.live, progress)
    if not sent then
        self.gate:Done(target, token)
        return false
    end
    self.gate:CountSent()
    self:notePipe(target, entry.live)
    return true
end

-- Remembers which library queue holds `target`'s parts, for purging.
function Endpoint:notePipe(target, live)
    local prefix = self.prefix
    if live then
        prefix = (live == "lfg" and self.lfgPrefix or self.livePrefix) or self.prefix
    end
    self.pipes[string.lower(target)] = { target = target, name = prefix .. Comm.WHISPER .. target }
end

-- Removes the parts still waiting in ChatThrottleLib's queue for whispers
-- to the character the game named `errorName`. Best effort: only when the
-- library's queue has the shape this knows, otherwise nothing is touched.
-- Returns how many parts were removed (nil when the shape isn't known).
function Endpoint:purgePipes(errorName)
    local library = self.client:GetGlobal("ChatThrottleLib")
    if type(library) ~= "table" or type(library.Prio) ~= "table" then
        return nil
    end
    local doomed = {}
    local key, pipeInfo
    for key, pipeInfo in pairs(self.pipes) do
        if addon.WhisperGate.SameName(pipeInfo.target, errorName) then
            table.insert(doomed, pipeInfo.name)
            self.pipes[key] = nil
        end
    end
    local queues = {}
    local priority, queue
    for priority, queue in pairs(library.Prio) do
        if type(queue) ~= "table" or type(queue.ByName) ~= "table" or type(queue.Ring) ~= "table" then
            return nil
        end
        table.insert(queues, queue)
    end
    local index, queueIndex
    for queueIndex = 1, #queues do
        for index = 1, #doomed do
            local pipe = queues[queueIndex].ByName[doomed[index]]
            if pipe ~= nil and (type(pipe) ~= "table" or type(pipe.prev) ~= "table" or type(pipe.next) ~= "table") then
                return nil
            end
        end
    end
    local parts = 0
    for queueIndex = 1, #queues do
        local ring = queues[queueIndex].Ring
        for index = 1, #doomed do
            local pipe = queues[queueIndex].ByName[doomed[index]]
            if pipe ~= nil then
                parts = parts + #pipe
                pipe.prev.next = pipe.next
                pipe.next.prev = pipe.prev
                if ring.pos == pipe then
                    ring.pos = pipe.next
                    if ring.pos == pipe then
                        ring.pos = nil
                    end
                end
                queues[queueIndex].ByName[doomed[index]] = nil
            end
        end
    end
    return parts
end

-- Whispers Guild LFG Board `message` to the character named `target`, as
-- BroadcastLfg sends. Returns as Whisper does.
function Endpoint:WhisperLfg(message, target, options)
    return self:Whisper(message, target, "lfg", options)
end

-- Sends `message` to the guild's officer channel (at BULK priority, or
-- live when `live`): only guildmates whose rank can listen to officer chat
-- get it. Returns false when it couldn't be sent.
function Endpoint:SendOfficers(message, live)
    return self:send(message, Comm.OFFICER, nil, Comm.PRIORITY, live == true)
end

-- The game said no player named `name` (as it printed it) is playing:
-- what waits for them is dropped, their parts are purged from the
-- library's queue, and they're not whispered for a few minutes. Returns
-- whether the line answers one of our whispers.
function Endpoint:NotFound(name)
    local ours = self.gate:NotFound(name, self.client:Timestamp())
    local ok, parts = pcall(self.purgePipes, self, name)
    if ok and type(parts) == "number" then
        self.gate:CountPurged(parts)
    end
    return ours
end

-- Notes that `name` is playing (a fresh online report).
function Endpoint:MarkOnline(name)
    self.gate:MarkOnline(name, self.client:Timestamp())
end

-- Notes that `name` is not playing, by a presence line or a roster or
-- party report.
function Endpoint:MarkOffline(name)
    self.gate:MarkOffline(name, self.client:Timestamp(), "offline")
end

-- The lines `/agf probe whispers` prints.
function Endpoint:WhisperProbeLines()
    return self.gate:ProbeLines()
end

-- Whether this add-on whispered anyone in the last WHISPER_ANSWER_SECONDS:
-- otherwise no "No player named ..." line can answer it, and nothing needs
-- to be checked.
function Endpoint:WhisperedAnyRecently()
    return self.gate:AnyRecently(self.client:Timestamp())
end

-- Whether this add-on whispered the character named `name` (as the game's
-- error message gives it, with or without a realm) within
-- WHISPER_ANSWER_SECONDS of its last part going out, so the game's "No
-- player named ..." line answers the add-on, not the player.
function Endpoint:WhisperedRecently(name)
    return self.gate:Answers(name, self.client:Timestamp())
end

-- Whether guild rank `rankIndex` (0-based, as the roster reports it) has
-- permission flag `flag`: true, false, or nil when the client can't say.
function Endpoint:RankHasFlag(rankIndex, flag)
    if type(rankIndex) ~= "number" then
        return nil
    end
    local guildInfo = self.client:GetGlobal("C_GuildInfo")
    local getFlags = type(guildInfo) == "table" and guildInfo.GuildControlGetRankFlags or nil
    if type(getFlags) ~= "function" then
        return nil
    end
    local ok, flags = pcall(getFlags, rankIndex + 1)
    if not ok or type(flags) ~= "table" then
        return nil
    end
    return flags[flag] == true
end

-- The officer-related flags of guild rank `rankIndex` in one read:
-- { view, listen, speak } (view officer notes, listen to and speak in
-- officer chat), each true, false, or nil when the client can't say.
function Endpoint:RankFlags(rankIndex)
    if type(rankIndex) ~= "number" then
        return {}
    end
    local guildInfo = self.client:GetGlobal("C_GuildInfo")
    local getFlags = type(guildInfo) == "table" and guildInfo.GuildControlGetRankFlags or nil
    if type(getFlags) ~= "function" then
        return {}
    end
    local ok, flags = pcall(getFlags, rankIndex + 1)
    if not ok or type(flags) ~= "table" then
        return {}
    end
    return {
        view = flags[Comm.VIEW_OFFICER_NOTE_FLAG] == true,
        listen = flags[Comm.OFFICER_CHAT_LISTEN_FLAG] == true,
        speak = flags[Comm.OFFICER_CHAT_SPEAK_FLAG] == true,
    }
end

-- Whether guild rank `rankIndex` can view officer notes: true, false, or
-- nil when the client can't say.
function Endpoint:RankCanViewOfficerNotes(rankIndex)
    return self:RankHasFlag(rankIndex, Comm.VIEW_OFFICER_NOTE_FLAG)
end

-- Calls the global function at `path` (a list of names) with no arguments:
-- true when it answers true. A missing or failing check answers false.
local function answersTrue(client, path)
    local value = client:GetGlobal(path[1])
    local index
    for index = 2, #path do
        value = type(value) == "table" and value[path[index]] or nil
    end
    if type(value) ~= "function" then
        return false
    end
    local ok, answer = pcall(value)
    return ok and answer == true
end

-- True while the player is in combat, or, on clients that have them, in a
-- boss encounter or a keystone run. Sync waits until they aren't.
function Endpoint:IsBusy()
    return answersTrue(self.client, { "InCombatLockdown" })
        or answersTrue(self.client, { "IsEncounterInProgress" })
        or answersTrue(self.client, { "C_ChallengeMode", "IsChallengeModeActive" })
end
