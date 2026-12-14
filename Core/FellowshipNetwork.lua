local _, addon = ...

-- Linked guilds talking to each other. Once 2+ guilds are linked
-- (FellowshipLinks):
--   * an officer's add-on makes the Fellowship's channel (a name and
--     password, as a fellowship card, which syncs over guild chat like any
--     other), and every add-on joins it, hidden from chat. A single guild
--     never joins one;
--   * the Fellowship-wide cards (CardRules) also sync over that channel,
--     through a second card conversation (`sync`, a CardSync carrying only
--     those kinds), so players, their links, aliases, Discord, roles and
--     Bio are one across guilds;
--   * every add-on reports its own guild's membership as cards
--     (MembershipCards): after each full scan, and, for online and the
--     like, as the game reports roster changes. The other guilds' members
--     are recorded in the partition and shown on the Roster as live.
-- The channel's pacing is a best guess (Comm.CHANNEL_GAP_SECONDS);
-- `/agf probe channel` (Probe) measures what it takes.
--
-- Pure: everything it touches is passed in.
--   comm             Comm endpoint (UseChannel, BroadcastChannel)
--   join(name, password) -> the joined channel's number, or nil for now
--   leave(name)
--   view()           -> FellowshipLinks view of our guild, or nil
--   store()          -> our guild's CardStore, or nil
--   partition()      -> our guild's partition, or nil
--   liveMembers()    -> our guild's live roster, key -> member
--   rankNames()      -> our guild's rank names from the game, or nil
--   isOfficer(key)   -> whether our guild's member `key` is an officer
--   selfIsOfficer()  -> whether the logged-in character is one
--   selfKey(), now(), random(low, high), preciseMs()
--   write(cards)     merges and sends cards this add-on wrote
--   after(seconds, callback) -> false when there are no timers
--   sync             the channel's CardSync (Start, Receive)
--   onChanged()      the other guilds' members changed
--   print(text)
local FellowshipNetwork = {
    -- Joining a channel takes the client a moment: it's checked again
    -- this often until it's joined.
    JOIN_RETRY_SECONDS = 10,
    -- Leaving waits for what's still going out over the channel: checked
    -- this often, at most this many times.
    LEAVE_WAIT_SECONDS = 5,
    LEAVE_TRIES = 12,
    -- After a roster update, membership goes out after a random wait in
    -- this range (a burst of updates waits once), then only what the store
    -- doesn't hold yet: every add-on user sees the same update, and the
    -- first to publish makes the others' cards unnecessary.
    PUBLISH_DELAY_MIN_SECONDS = 5,
    PUBLISH_DELAY_MAX_SECONDS = 30,
    -- While linked, our guild's rank list card goes out again this often:
    -- word that someone's watching our roster. Another guild's online
    -- counts only while its word is newer than WATCH_STALE_SECONDS; after
    -- that, nobody's there to report who logged off, so all show offline.
    WATCH_SECONDS = 5 * 60,
    WATCH_STALE_SECONDS = 12 * 60,
    -- The probe: how many messages it sends at once, and how long it
    -- listens for them coming back.
    PROBE_COUNT = 40,
    PROBE_SECONDS = 20,
    TYPE_PROBE = "fprobe",
}
addon.FellowshipNetwork = FellowshipNetwork

local Network = {}
Network.__index = Network

function FellowshipNetwork.Create(options)
    return setmetatable({ options = options, others = {}, live = {}, liveStamp = "" }, Network)
end

-- The Fellowship as it stands, or nil.
function Network:view()
    return self.options.view()
end

-- Whether 2+ guilds are linked.
function Network:Linked()
    local view = self:view()
    return view ~= nil and view.linkedCount >= 2
end

-- How many guilds are linked, when that's 2 or more; else nil.
function Network:GuildCount()
    local view = self:view()
    return view ~= nil and view.linkedCount >= 2 and view.linkedCount or nil
end

-- The channel's name while this add-on is in it, else nil.
function Network:Channel()
    return self.joined
end

-- Brings the channel in line with the Fellowship: makes one when 2+ guilds
-- are linked and none was made yet (an officer's add-on only), joins it,
-- or leaves it once the guild isn't linked any more. Then applies the
-- other guilds' members. Returns what that apply returned (see Apply).
function Network:Refresh()
    local options = self.options
    local view = self:view()
    if view == nil then
        return 0
    end
    local linked = view.linkedCount >= 2
    if not linked then
        self.watchSent = nil
    end
    if linked and view.channel == nil and options.selfIsOfficer() then
        local selfKey, now = options.selfKey(), options.now()
        if selfKey ~= nil and now ~= nil then
            local name, password = addon.FellowshipLinks.NewChannel(options.random)
            options.write({ addon.FellowshipLinks.ChannelCard(name, password, selfKey, now) })
            view = self:view() or view
        end
    end
    local channel = linked and view.channel or nil
    if self.joined ~= nil and (channel == nil or channel.name ~= self.joined) then
        -- What's still going out (an unlink, say) goes first: the channel
        -- is left once it's sent, or after LEAVE_TRIES waits at most.
        if self:waitToLeave() then
            local changed = self:Apply()
            -- Unlinked already, so linking again while it waits publishes.
            self.wasLinked = linked
            return changed
        end
        options.leave(self.joined)
        options.comm:UseChannel(nil)
        self.joined = nil
    end
    self.leaveTries = nil
    if channel ~= nil and self.joined == nil then
        self:join(channel)
    end
    local changed = self:Apply()
    -- Newly linked (a link card, after this guild was scanned): its
    -- membership goes out now. Before the first scan there's no roster
    -- yet, and the scan publishes it.
    if linked and self.wasLinked == false then
        self:Publish(true)
    end
    self.wasLinked = linked
    -- Watching our roster: said once at once, then every WATCH_SECONDS.
    -- Linking again says it at once too.
    if linked then
        if not self.watchSent then
            self.watchSent = self:Watch()
        end
        self:watch()
    end
    return changed
end

-- Whether leaving the channel waits for messages still to go out over
-- it; then Refresh runs again in LEAVE_WAIT_SECONDS.
function Network:waitToLeave()
    local options = self.options
    if self.leaveWaiting then
        return true
    end
    local pending = (options.comm.ChannelPending ~= nil and options.comm:ChannelPending())
        or (options.sync.Pending ~= nil and options.sync:Pending())
    if not pending or (self.leaveTries or 0) >= FellowshipNetwork.LEAVE_TRIES then
        return false
    end
    self.leaveTries = (self.leaveTries or 0) + 1
    if not options.after(FellowshipNetwork.LEAVE_WAIT_SECONDS, function()
        self.leaveWaiting = false
        self:Refresh()
    end) then
        return false
    end
    self.leaveWaiting = true
    return true
end

function Network:join(channel)
    local options = self.options
    local number = options.join(channel.name, channel.password)
    if number == nil then
        if not self.retrying then
            self.retrying = true
            if not options.after(FellowshipNetwork.JOIN_RETRY_SECONDS, function()
                self.retrying = false
                self:Refresh()
            end) then
                self.retrying = false
            end
        end
        return
    end
    options.comm:UseChannel(number)
    self.joined = channel.name
    -- Each time in the channel catches up afresh: edits made while
    -- unlinked reach the others.
    if self.sessions == nil then
        self.sessions = 1
        options.sync:Start()
    else
        self.sessions = self.sessions + 1
        options.sync:Restart()
    end
end

-- Records the other guilds' members, as the cards held now say, and which
-- guilds are linked, and tells whoever shows them when anything changed.
-- Returns how many characters it added or changed (being online or not
-- isn't a change), with 1 more when the linked guilds changed.
function Network:Apply()
    local options = self.options
    local view, store, partition = self:view(), options.store(), options.partition()
    if view == nil or store == nil or partition == nil then
        return 0
    end
    if addon.PerfCounters ~= nil then
        addon.PerfCounters.Bump("membershipApplies")
    end
    local others = {}
    if view.linkedCount >= 2 then
        others = addon.MembershipCards.Others(store, view.linked, view.ours)
    end
    self:offlineUnwatched(others, store, partition)
    local here = {}
    local key
    for key in pairs(options.liveMembers() or {}) do
        here[key] = true
    end
    -- Only the linked guilds' characters count as in the guild: after an
    -- unlink, the other guild's keep everything, as Not in a linked guild.
    local changed = partition:SetLinkedGuilds(view.linked) and 1 or 0
    changed = changed + addon.MembershipCards.Apply(partition, others, here)
    local live = addon.MembershipCards.LiveOf(others)
    local before = self.liveStamp
    local stamp = {}
    local facts
    for key, facts in pairs(live) do
        table.insert(stamp, key .. "=" .. tostring(facts.online) .. tostring(facts.rankIndex) .. tostring(facts.level))
    end
    table.sort(stamp)
    stamp = table.concat(stamp, ",")
    self.others, self.live, self.liveStamp = others, live, stamp
    if changed > 0 or stamp ~= before then
        options.onChanged()
    end
    return changed
end

-- Marks offline, in `others` (as Others gives them), whoever can't be
-- online: this install's other characters (only the one logged in can
-- be), and everyone in a guild nobody's been watching for
-- WATCH_STALE_SECONDS, whose logging off nobody would report.
function Network:offlineUnwatched(others, store, partition)
    local options = self.options
    local now = options.now()
    local own = {}
    local keys = partition.OwnCharacters and partition:OwnCharacters() or {}
    local index
    for index = 1, #keys do
        own[keys[index]] = true
    end
    local watched = {}
    local key, facts
    for key, facts in pairs(others) do
        if facts.online then
            local guild = facts.guild
            if watched[guild] == nil then
                local at = addon.MembershipCards.WatchedAt(store, guild)
                watched[guild] = now == nil or (at ~= nil and now - at < FellowshipNetwork.WATCH_STALE_SECONDS)
            end
            if own[key] or not watched[guild] then
                facts.online = false
            end
        end
    end
end

-- While linked: our guild's word that someone's watching its roster goes
-- out every WATCH_SECONDS, and the other guilds' members are looked at
-- again, so a guild nobody watches any more goes offline.
function Network:watch()
    local options = self.options
    if self.watching or not self:Linked() then
        return
    end
    self.watching = options.after(FellowshipNetwork.WATCH_SECONDS, function()
        self.watching = false
        if not self:Linked() then
            return
        end
        self:Watch()
        self:Apply()
        self:watch()
    end) == true
end

-- Sends our guild's rank list card anew: someone's watching its roster.
-- Skipped while the one held is younger than half WATCH_SECONDS: a
-- guildmate's add-on just said so. True when it went out or was skipped.
function Network:Watch()
    local options = self.options
    local view, store = self:view(), options.store()
    local selfKey, now = options.selfKey(), options.now()
    if view == nil or view.linkedCount < 2 or store == nil or selfKey == nil or now == nil then
        return false
    end
    local at = addon.MembershipCards.WatchedAt(store, view.ours)
    if at ~= nil and now - at < FellowshipNetwork.WATCH_SECONDS / 2 then
        return true
    end
    local card = addon.MembershipCards.WatchCard(store, view.ours, options.rankNames and options.rankNames() or nil,
        selfKey, now)
    if card == nil then
        return false
    end
    options.write({ card })
    return true
end

-- The other linked guilds' members, as live roster members (key ->
-- member); empty unless 2+ guilds are linked. The same table until they
-- change.
function Network:Members()
    return self.live
end

-- Another linked guild's member `key`'s membership facts (see
-- MembershipCards: seen, online, ...), or nil.
function Network:FactsOf(key)
    return self.others[key]
end

-- Whether `key` is an officer in another linked guild, by its guild's
-- membership card.
function Network:IsOfficerElsewhere(key)
    local facts = self.others[key]
    return facts ~= nil and facts.officer == true and facts.left == nil
end

-- Reports our guild's membership, when 2+ guilds are linked: `full` after
-- a full scan (anyone our guild's cards hold that's missing has left), at
-- once. Without `full` (a roster update), after a random wait (see
-- PUBLISH_DELAY_MIN_SECONDS), comparing against the store as it is then.
function Network:Publish(full)
    local options = self.options
    if not full then
        if self.publishWaiting or not self:Linked() then
            return
        end
        local low, high = FellowshipNetwork.PUBLISH_DELAY_MIN_SECONDS, FellowshipNetwork.PUBLISH_DELAY_MAX_SECONDS
        local wait = options.random and options.random(low, high) or high
        self.publishWaiting = true
        if options.after(wait, function()
            self.publishWaiting = false
            self:publish(false)
        end) then
            return
        end
        -- No timer: published now rather than not at all.
        self.publishWaiting = false
    end
    self:publish(full)
end

function Network:publish(full)
    local options = self.options
    local view, store = self:view(), options.store()
    local selfKey, now = options.selfKey(), options.now()
    if view == nil or view.linkedCount < 2 or store == nil or selfKey == nil or now == nil then
        return
    end
    local members = options.liveMembers() or {}
    if next(members) == nil then
        return
    end
    local cards = addon.MembershipCards.Publish({
        store = store,
        guild = view.ours,
        members = members,
        full = full == true,
        now = now,
        author = selfKey,
        isOfficer = options.isOfficer,
        rankNames = options.rankNames and options.rankNames() or nil,
    })
    if cards[1] ~= nil then
        options.write(cards)
    end
end

-- The probe ----------------------------------------------------------------------

-- `/agf probe channel`: sends PROBE_COUNT messages to the channel at once,
-- unpaced, and listens PROBE_SECONDS for them coming back. Reports what
-- went out, what came back, and how fast, through `report(lines)`.
function Network:Probe(report)
    local options = self.options
    if self.joined == nil then
        report({ "Not in a Fellowship channel: this guild isn't linked with another, or the channel isn't"
            .. " joined yet." })
        return
    end
    if self.probe ~= nil then
        report({ "A channel probe is already running." })
        return
    end
    local probe = { id = tostring(options.random(1, 999999)), heard = 0, sent = 0,
        started = options.preciseMs() or 0 }
    self.probe = probe
    local index
    for index = 1, FellowshipNetwork.PROBE_COUNT do
        if options.comm:BroadcastChannel({ t = FellowshipNetwork.TYPE_PROBE, p = probe.id, n = index }, "ALERT",
            true)
        then
            probe.sent = probe.sent + 1
        end
    end
    local function finish()
        self.probe = nil
        local seconds = probe.last and (probe.last - probe.started) / 1000 or nil
        local lines = {
            "Fellowship channel " .. tostring(self.joined) .. ": sent " .. probe.sent .. " probe messages at once.",
            "Heard back " .. probe.heard .. " of them in " .. FellowshipNetwork.PROBE_SECONDS .. " seconds.",
        }
        if seconds ~= nil and seconds > 0 then
            table.insert(lines, string.format("The last came back after %.1f seconds: about %.1f messages a second.",
                seconds, probe.heard / seconds))
        end
        table.insert(lines, "Current pacing: one message every " .. addon.Comm.CHANNEL_GAP_SECONDS .. " seconds.")
        report(lines)
    end
    if not options.after(FellowshipNetwork.PROBE_SECONDS, finish) then
        finish()
    end
end

-- A probe message heard on the channel from `sender`: one of ours coming
-- back counts.
function Network:Heard(message, senderKey)
    local probe = self.probe
    if probe == nil or message.p ~= probe.id or senderKey ~= self.options.selfKey() then
        return
    end
    probe.heard = probe.heard + 1
    probe.last = self.options.preciseMs() or probe.started
end
