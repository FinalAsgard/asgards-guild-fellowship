local _, addon = ...

-- The Greater Fellowship's shared public channel. While our Fellowship has
-- joined (PartnerLinks' Join switch), every add-on joins one built-in
-- channel with a fixed name, hidden from chat, and listens. Nothing goes
-- out while we list no partner.
--
-- Presence: a Fellowship's guilds and the guilds it lists as partners, so
-- two Fellowships can see they list each other (PartnerLinks). Only
-- officers' add-ons send it, on a slow randomized timer, and one skips its
-- turn when it heard our Fellowship's same presence from another add-on
-- recently, so a Fellowship's presence goes out about once per round
-- however many officers are online. A changed presence (a partner added or
-- removed, a guild linked) goes out within seconds. Presences not heard
-- again for PRESENCE_STALE_SECONDS are dropped. The numbers are a best
-- guess, still to be measured in game.
--
-- Pure: everything it touches is passed in.
--   comm             Comm endpoint (UseGreaterChannel, BroadcastGreater)
--   channel          the public channel's name
--   join(name)       -> the joined channel's number, or nil for now
--   leave(name)
--   links()          -> FellowshipLinks view of our Fellowship, or nil
--   partners()       -> PartnerLinks.Resolve's result, or nil
--   selfIsOfficer()  -> whether the logged-in character is an officer
--   now(), random(low, high)
--   after(seconds, callback) -> false when there are no timers
--   onChanged()      the heard presences changed
local GreaterFellowshipNetwork = {
    VERSION = 1,
    TYPE_PRESENCE = "gf-presence",
    -- Joining a channel takes the client a moment: it's checked again
    -- this often until it's joined.
    JOIN_RETRY_SECONDS = 10,
    -- An officer's add-on's turn to send our presence comes this often,
    -- plus up to PRESENCE_JITTER_SECONDS at random.
    PRESENCE_SECONDS = 10 * 60,
    PRESENCE_JITTER_SECONDS = 5 * 60,
    -- A changed presence goes out after this many seconds, at random.
    CHANGE_MIN_SECONDS = 5,
    CHANGE_MAX_SECONDS = 30,
    -- A presence not heard again for this long is dropped.
    PRESENCE_STALE_SECONDS = 35 * 60,
    -- The most guilds a presence names, of either kind.
    MAX_GUILDS = 20,
    -- `/agf probe greater`: how many messages it sends at once, and how
    -- long it listens for them coming back. The pacing it measures is
    -- tuned here (presence) and in LfgReach (the listings' keep-alive).
    PROBE_COUNT = 20,
    PROBE_SECONDS = 20,
    TYPE_PROBE = "gf-probe",
}
addon.GreaterFellowshipNetwork = GreaterFellowshipNetwork

local Network = {}
Network.__index = Network

function GreaterFellowshipNetwork.Create(options)
    return setmetatable({ options = options, presences = {} }, Network)
end

local function isGuildList(list, least)
    if type(list) ~= "table" or #list < least or #list > GreaterFellowshipNetwork.MAX_GUILDS then
        return false
    end
    local index
    for index = 1, #list do
        if not addon.FellowshipLinks.IsGuildName(list[index]) then
            return false
        end
    end
    return true
end

-- Whether `message` is a presence this version understands.
function GreaterFellowshipNetwork.IsPresence(message)
    return type(message) == "table" and message.v == GreaterFellowshipNetwork.VERSION
        and message.t == GreaterFellowshipNetwork.TYPE_PRESENCE and isGuildList(message.g, 1)
        and isGuildList(message.p, 0)
end

local function sortedCopy(list)
    local copy = {}
    local index
    for index = 1, #(list or {}) do
        copy[index] = list[index]
    end
    table.sort(copy)
    return copy
end

-- Our Fellowship's presence: { v, t, g = our linked guilds, p = the guilds
-- we list as partners }, each by name. `view` is FellowshipLinks', `state`
-- PartnerLinks'.
function GreaterFellowshipNetwork.Presence(view, state)
    local guilds = {}
    local name
    for name in pairs(view.linked or {}) do
        table.insert(guilds, name)
    end
    if view.linked == nil or not view.linked[view.ours] then
        table.insert(guilds, view.ours)
    end
    return {
        v = GreaterFellowshipNetwork.VERSION,
        t = GreaterFellowshipNetwork.TYPE_PRESENCE,
        g = sortedCopy(guilds),
        p = sortedCopy(state.listed),
    }
end

-- What a presence says, as one line: the same for the same Fellowship and
-- partner list.
function GreaterFellowshipNetwork.Signature(message)
    return table.concat(sortedCopy(message.g), "|") .. ">" .. table.concat(sortedCopy(message.p), "|")
end

-- Whether an officer's add-on whose turn came at `now` sends our presence
-- (`signature`): not when it sent the same, or heard another add-on send
-- the same, within PRESENCE_SECONDS. timing: { now, signature, sentAt,
-- sentSignature, heardAt, heardSignature }.
function GreaterFellowshipNetwork.Due(timing)
    local window = GreaterFellowshipNetwork.PRESENCE_SECONDS
    local now = timing.now
    if type(now) ~= "number" then
        return false
    end
    if timing.heardSignature == timing.signature and timing.heardAt ~= nil and now - timing.heardAt < window then
        return false
    end
    if timing.sentSignature == timing.signature and timing.sentAt ~= nil and now - timing.sentAt < window then
        return false
    end
    return true
end

-- Whether we've joined (the Join switch is on).
function Network:wanted()
    local state = self.options.partners()
    return self.options.links() ~= nil and state ~= nil and state.on == true
end

-- The public channel's name while this add-on is in it, else nil.
function Network:Channel()
    return self.joined
end

-- Brings the channel in line with the Join switch: joins it (retrying
-- until the client has), or leaves it once the switch is off. Then makes
-- sure our presence goes out when it's this add-on's to send.
function Network:Refresh()
    local options = self.options
    if self:wanted() then
        if self.joined == nil then
            local number = options.join(options.channel)
            if number ~= nil then
                self.joined = options.channel
                self.pending = nil
                options.comm:UseGreaterChannel(number)
            else
                -- The client may finish joining later.
                self.pending = true
            end
            if number == nil and not self.retrying then
                self.retrying = options.after(GreaterFellowshipNetwork.JOIN_RETRY_SECONDS, function()
                    self.retrying = false
                    self:Refresh()
                end) == true
            end
        end
    elseif self.joined ~= nil then
        options.comm:UseGreaterChannel(nil)
        options.leave(self.joined)
        self.joined = nil
        if next(self.presences) ~= nil then
            self.presences = {}
            options.onChanged()
        end
    elseif self.pending then
        -- Switched off while a join was still on its way: leave, in case
        -- the client finished it.
        self.pending = nil
        options.leave(options.channel)
    end
    self:schedule()
end

-- Our presence, while this add-on is the kind that sends one: an officer's,
-- in the channel, with 1+ partner listed. Else nil. With none listed now
-- but some last said (sent or heard from our Fellowship), one with no
-- partners, so a removed partner stops showing us Connected.
function Network:ownPresence()
    local options = self.options
    if self.joined == nil or not options.selfIsOfficer() then
        return nil
    end
    local view, state = options.links(), options.partners()
    if view == nil or state == nil then
        return nil
    end
    if #(state.listed or {}) == 0 and not self.advertised then
        return nil
    end
    return GreaterFellowshipNetwork.Presence(view, state)
end

-- Sets the next turn: soon after our presence changed, else a slow
-- randomized round.
function Network:schedule()
    local options = self.options
    local presence = self:ownPresence()
    if presence == nil then
        return
    end
    local signature = GreaterFellowshipNetwork.Signature(presence)
    -- What we heard counts only while it would still skip our turn (Due).
    local now = options.now()
    local heard = self.heardSignature
    if self.heardAt == nil or type(now) ~= "number" or now - self.heardAt >= GreaterFellowshipNetwork.PRESENCE_SECONDS then
        heard = nil
    end
    local changed = signature ~= self.sentSignature and signature ~= heard
    if changed and not self.soon then
        self.soon = options.after(options.random(GreaterFellowshipNetwork.CHANGE_MIN_SECONDS,
            GreaterFellowshipNetwork.CHANGE_MAX_SECONDS), function()
            self.soon = false
            self:Turn()
        end) == true
        if not self.soon then
            -- No timers: sent now rather than not at all.
            self:Turn()
        end
    end
    if not self.round then
        self.round = options.after(GreaterFellowshipNetwork.PRESENCE_SECONDS
            + options.random(0, GreaterFellowshipNetwork.PRESENCE_JITTER_SECONDS), function()
            self.round = false
            self:Turn()
            self:schedule()
        end) == true
    end
end

-- This add-on's turn: sends our presence unless it's been sent or heard
-- recently. True when it went out.
function Network:Turn()
    local presence = self:ownPresence()
    if presence == nil then
        return false
    end
    local now = self.options.now()
    local signature = GreaterFellowshipNetwork.Signature(presence)
    if not GreaterFellowshipNetwork.Due({ now = now, signature = signature, sentAt = self.sentAt,
        sentSignature = self.sentSignature, heardAt = self.heardAt, heardSignature = self.heardSignature })
    then
        return false
    end
    if not self.options.comm:BroadcastGreater(presence) then
        return false
    end
    self.sentAt, self.sentSignature = now, signature
    self.advertised = #presence.p > 0
    return true
end

-- A message heard on the public channel. A presence naming any of our
-- guilds is our Fellowship's own (another add-on's turn, or ours coming
-- back): it counts for skipping our turn. Any other replaces what that
-- Fellowship said before. `heardAt` is when it was heard, for one a
-- guildmate handed over at login (LfgHandoff): it never replaces what that
-- Fellowship was heard saying since.
function Network:Heard(message, heardAt, channelFacts)
    local options = self.options
    if self:heardProbe(message, channelFacts) then
        return
    end
    if self.joined == nil or not GreaterFellowshipNetwork.IsPresence(message) then
        return
    end
    local view, now = options.links(), options.now()
    if view == nil or type(now) ~= "number" then
        return
    end
    local handed = type(heardAt) == "number"
    if handed then
        now = heardAt
    end
    local index
    for index = 1, #message.g do
        if view.linked[message.g[index]] or message.g[index] == view.ours then
            if not handed then
                self.heardAt, self.heardSignature = now, GreaterFellowshipNetwork.Signature(message)
                self.advertised = #message.p > 0
                -- Another add-on said something else since we sent ours: ours
                -- no longer stands, so saying it again isn't a repeat.
                if self.sentSignature ~= nil and self.sentSignature ~= self.heardSignature then
                    self.sentAt, self.sentSignature = nil, nil
                end
            end
            return
        end
    end
    local signature = GreaterFellowshipNetwork.Signature(message)
    local named = {}
    for index = 1, #message.g do
        named[message.g[index]] = true
    end
    local changed = true
    local kept = {}
    for index = 1, #self.presences do
        local held = self.presences[index]
        local shares = false
        local each
        for each = 1, #held.guilds do
            shares = shares or named[held.guilds[each]] == true
        end
        if not shares then
            table.insert(kept, held)
        elseif handed and options.now() - held.heard < GreaterFellowshipNetwork.PRESENCE_STALE_SECONDS then
            -- Heard live since logging in: newer than any handed copy.
            return
        elseif held.signature == signature
            and options.now() - held.heard < GreaterFellowshipNetwork.PRESENCE_STALE_SECONDS
        then
            -- A keep-alive; one heard again after going stale changed back.
            changed = false
        end
    end
    table.insert(kept, { guilds = sortedCopy(message.g), partners = sortedCopy(message.p), heard = now,
        signature = signature })
    self.presences = kept
    self:sweep()
    if changed then
        options.onChanged()
    end
end

-- One timer for every presence heard: it looks at them again once the
-- oldest would go stale (heard again by then, it stays), and again for
-- the next. A presence that goes stale sooner than the timer is set for
-- (one handed over, heard earlier) sets it sooner; the later one then
-- does nothing.
function Network:sweep()
    local options = self.options
    local now = options.now()
    if self.presences[1] == nil or type(now) ~= "number" then
        return
    end
    local oldest
    local index
    for index = 1, #self.presences do
        local heard = self.presences[index].heard
        if oldest == nil or heard < oldest then
            oldest = heard
        end
    end
    local at = oldest + GreaterFellowshipNetwork.PRESENCE_STALE_SECONDS + 1
    if self.sweepAt ~= nil and self.sweepAt <= at then
        return
    end
    -- The timer set before stays the one that counts until this one's set.
    local token = (self.sweepToken or 0) + 1
    if options.after(math.max(1, at - now), function()
        if self.sweepToken ~= token then
            return
        end
        self.sweepAt = nil
        self:Expire()
        self:sweep()
    end) then
        self.sweepToken = token
        self.sweepAt = at
    end
end

-- Drops the presences gone stale, telling onChanged when any went.
function Network:Expire()
    local fresh = self:Presences()
    if #fresh < #self.presences then
        self.presences = fresh
        self.options.onChanged()
    end
end

-- The other Fellowships' presences heard in the last
-- PRESENCE_STALE_SECONDS: each { guilds, partners, heard }. Reading leaves
-- the stale ones in place for Expire, which drops them and says so.
function Network:Presences()
    local now = self.options.now()
    local fresh = {}
    local index
    for index = 1, #self.presences do
        local held = self.presences[index]
        if type(now) ~= "number" or now - held.heard < GreaterFellowshipNetwork.PRESENCE_STALE_SECONDS then
            table.insert(fresh, held)
        end
    end
    return fresh
end

-- The probe ----------------------------------------------------------------------

local function minutes(seconds)
    return string.format("%g", seconds / 60)
end

-- `/agf probe greater`: sends PROBE_COUNT messages to the public channel
-- at once and listens PROBE_SECONDS for them coming back. Reports what went
-- out, what came back, how fast, and the pacing in use, through
-- `report(lines)`.
function Network:Probe(report)
    local options = self.options
    if self.joined == nil then
        report({ "Not in the Greater Fellowship channel: the Join switch is off, or the channel isn't joined yet." })
        return
    end
    if self.probe ~= nil then
        report({ "A Greater Fellowship probe is already running." })
        return
    end
    local function clock()
        if options.preciseMs ~= nil and options.preciseMs() ~= nil then
            return options.preciseMs()
        end
        return (options.now() or 0) * 1000
    end
    local probe = { id = tostring(options.random(1, 999999)), heard = 0, sent = 0, started = clock(), clock = clock }
    self.probe = probe
    local index
    for index = 1, GreaterFellowshipNetwork.PROBE_COUNT do
        if options.comm:BroadcastGreater({ v = GreaterFellowshipNetwork.VERSION, t = GreaterFellowshipNetwork.TYPE_PROBE,
            p = probe.id, n = index })
        then
            probe.sent = probe.sent + 1
        end
    end
    local function finish()
        self.probe = nil
        local seconds = probe.last and (probe.last - probe.started) / 1000 or nil
        local lines = {
            "Greater Fellowship channel " .. tostring(self.joined) .. ": sent " .. probe.sent
                .. " probe messages at once.",
            "Heard back " .. probe.heard .. " of them in " .. GreaterFellowshipNetwork.PROBE_SECONDS .. " seconds.",
        }
        if seconds ~= nil and seconds > 0 then
            table.insert(lines, string.format("The last came back after %.1f seconds: about %.1f messages a second.",
                seconds, probe.heard / seconds))
        end
        local reach = addon.LfgReach
        table.insert(lines, "Current pacing: shared listings again every " .. minutes(reach.PARTNER_KEEPALIVE_SECONDS)
            .. " minutes, dropped after " .. minutes(reach.PARTNER_STALE_SECONDS) .. "; presence every "
            .. minutes(GreaterFellowshipNetwork.PRESENCE_SECONDS) .. "-"
            .. minutes(GreaterFellowshipNetwork.PRESENCE_SECONDS + GreaterFellowshipNetwork.PRESENCE_JITTER_SECONDS)
            .. " minutes, dropped after " .. minutes(GreaterFellowshipNetwork.PRESENCE_STALE_SECONDS) .. ".")
        local entries = {}
        local lookup
        for _, lookup in ipairs(probe.lookups or {}) do
            local verdict, facts = lookup()
            table.insert(entries, { verdict = verdict, facts = facts })
        end
        local factLines = addon.FellowshipNetwork.ChannelFactLines(entries)
        local factIndex
        for factIndex = 1, #factLines do
            table.insert(lines, factLines[factIndex])
        end
        report(lines)
    end
    if not options.after(GreaterFellowshipNetwork.PROBE_SECONDS, finish) then
        finish()
    end
end

-- Whether `message` is one of the running probe's own, come back: it counts.
function Network:heardProbe(message, channelFacts)
    local probe = self.probe
    if type(message) ~= "table" or message.t ~= GreaterFellowshipNetwork.TYPE_PROBE then
        return false
    end
    if probe ~= nil and message.p == probe.id then
        probe.heard = probe.heard + 1
        probe.last = probe.clock()
        if type(channelFacts) == "function" then
            probe.lookups = probe.lookups or {}
            table.insert(probe.lookups, channelFacts)
        end
    end
    return true
end
