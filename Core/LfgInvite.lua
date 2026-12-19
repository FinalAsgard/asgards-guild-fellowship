local _, addon = ...

-- The AGF invite: a leader clicks a character on an available player's Up
-- for card, and the player is asked "Join <dungeon> as <character>
-- (<role>)?" with Accept and Decline. Accept tells the leader, whose own
-- click then sends the game's invite (the game only lets a click change a
-- party); Decline tells them politely. Either side forgets an invite left
-- unanswered for EXPIRE_SECONDS. Accept on an alt picks one of the
-- player's alts in range that plays the role: the leader holds the slot
-- for it (every board counts it filled) for HOLD_SECONDS, and once the alt
-- logs in, ARRIVAL_SECONDS later asks "<Alt> is here — Invite?". Pure:
-- messages, senders and times are handed in.
local LfgInvite = {
    EXPIRE_SECONDS = 120,
    HOLD_SECONDS = 300,
    ARRIVAL_SECONDS = 5,
    SENT = "sent",
    ACCEPTED = "accepted",
    DECLINED = "declined",
    ROLE_LABELS = { tank = "Tank", healer = "Healer", dps = "DPS" },
}
addon.LfgInvite = LfgInvite

local Invites = {}
Invites.__index = Invites

function LfgInvite.Create()
    return setmetatable({ sent = {}, prompt = nil, holds = {}, count = 0 }, Invites)
end

local function roleLabel(role)
    return LfgInvite.ROLE_LABELS[role] or tostring(role)
end

-- What the invited player is asked: "Join Stratholme as Bolt (Healer)?".
function LfgInvite.Text(prompt)
    local text = "Join " .. tostring(prompt.dungeon) .. " as " .. tostring(prompt.character)
    if prompt.role ~= nil then
        text = text .. " (" .. roleLabel(prompt.role) .. ")"
    end
    return text .. "?"
end

-- The leader's note when `name` says no to `dungeon`.
function LfgInvite.DeclinedText(name, dungeon)
    return tostring(name) .. " can't make " .. tostring(dungeon) .. " this time. Thanks for asking!"
end

-- The leader's note when a slot is held: "Bolt is logging over to Ember;
-- the Healer slot is held for 5 minutes."
function LfgInvite.HeldText(hold)
    local role = hold.role ~= nil and (roleLabel(hold.role) .. " ") or ""
    return tostring(hold.name) .. " is logging over to " .. tostring(hold.alt) .. "; the " .. role ..
        "slot is held for " .. math.floor(LfgInvite.HOLD_SECONDS / 60) .. " minutes."
end

-- The leader's prompt once the alt is here: "Ember is here — Invite?".
function LfgInvite.ArrivalText(hold)
    return tostring(hold.alt) .. " is here \226\128\148 Invite?"
end

-- The leader's note when a hold runs out: the alt didn't log in, or (once
-- it had) didn't join.
function LfgInvite.ExpiredText(hold)
    local missed = hold.arrivedAt ~= nil and " didn't join within " or " didn't log in within "
    return tostring(hold.alt) .. missed .. math.floor(LfgInvite.HOLD_SECONDS / 60) ..
        " minutes, so their slot is open again."
end

-- Whether `alt` ({ level, role }) fits `prompt`'s role and levels.
local function fits(alt, prompt)
    return type(alt.level) == "number" and (prompt.minLevel == nil or alt.level >= prompt.minLevel)
        and (prompt.maxLevel == nil or alt.level <= prompt.maxLevel)
        and (prompt.role == nil or alt.role == prompt.role)
end

-- Accept on an alt's choices: the `alts` ({ name, level, roles?, ... })
-- whose level is within `minLevel`..`maxLevel` (either may be nil) and who
-- play `role` (any, when nil). Each is { name, level, role, classToken? }.
function LfgInvite.AltChoices(alts, role, minLevel, maxLevel)
    local choices = {}
    local index
    for index = 1, #(alts or {}) do
        local alt = alts[index]
        local level = alt.level
        local inRange = type(level) == "number" and (minLevel == nil or level >= minLevel)
            and (maxLevel == nil or level <= maxLevel)
        local plays = role == nil
        local position
        for position = 1, #(alt.roles or {}) do
            if alt.roles[position] == role then
                plays = true
            end
        end
        if inRange and plays then
            table.insert(choices, { name = alt.name, level = level, role = role, classToken = alt.classToken })
        end
    end
    return choices
end

-- Leader: invites `invite` ({ from = the key of the player's character
-- that's online, which hears it; to = its full name, to whisper; name =
-- the character asked for; whisper = that character's full name, for the
-- game's invite; class?; level?; role?; dungeon = the dungeon's name }) at
-- `now`. A new invite to the same player replaces the last, and an answer
-- to the last is then ignored. Returns the message to whisper to
-- `invite.to`.
function Invites:Send(invite, now)
    local kept = {}
    local name, value
    for name, value in pairs(invite) do
        kept[name] = value
    end
    -- Counted up from the time, so an answer to an invite sent before a
    -- reload can't match a new one.
    self.count = math.max(self.count + 1, type(now) == "number" and math.floor(now) or 0)
    kept.id = self.count
    kept.state = LfgInvite.SENT
    kept.sentAt = now
    self.sent[invite.from] = kept
    return addon.LfgProtocol.Invite(invite.dungeon, invite.name, invite.role, invite.minLevel, invite.maxLevel,
        kept.id)
end

-- Leader: the invite waiting on the player whose online character is
-- `from`, or nil (one unanswered too long is forgotten).
function Invites:Sent(from, now)
    local invite = from ~= nil and self.sent[from] or nil
    if invite ~= nil and type(now) == "number" and now - invite.sentAt >= LfgInvite.EXPIRE_SECONDS then
        self.sent[from] = nil
        return nil
    end
    return invite
end

-- Leader: `from` answered (`message`, an LfgProtocol invite answer) at
-- `now`. Returns the invite, with its state ACCEPTED or DECLINED, and
-- forgets it; nil when nothing waits on them or it answers another
-- invite.
function Invites:OnAnswer(from, message, now)
    local invite = self:Sent(from, now)
    if invite == nil or message.n ~= invite.name or message.i ~= invite.id then
        return nil
    end
    self.sent[from] = nil
    invite.state = message.a == LfgInvite.ACCEPTED and LfgInvite.ACCEPTED or LfgInvite.DECLINED
    return invite
end

-- Invited player: leader `sender` (their key `from`, their name as shown
-- `leader`) sent `message` (an LfgProtocol invite) at `now`. It replaces
-- any invite still waiting. Returns the prompt.
function Invites:OnInvite(message, from, sender, leader, now)
    self.prompt = { from = from, sender = sender, leader = leader, dungeon = message.d, character = message.n,
        role = message.r, minLevel = message.lo, maxLevel = message.hi, id = message.i, receivedAt = now }
    return self.prompt
end

-- Invited player: an answer to `prompt` that couldn't be sent leaves it
-- waiting again, unless another invite came since.
function Invites:Restore(prompt)
    if self.prompt == nil then
        self.prompt = prompt
    end
end

-- Invited player: the invite waiting for an answer, or nil (one left too
-- long is forgotten).
function Invites:Prompt(now)
    local prompt = self.prompt
    if prompt ~= nil and type(now) == "number" and type(prompt.receivedAt) == "number"
        and now - prompt.receivedAt >= LfgInvite.EXPIRE_SECONDS
    then
        self.prompt = nil
        return nil
    end
    return prompt
end

-- Invited player: answers the waiting invite with ACCEPTED or DECLINED.
-- Returns the prompt and the message to whisper to its `sender`, or nil
-- when nothing waits.
function Invites:Answer(answer)
    local prompt = self.prompt
    if prompt == nil then
        return nil
    end
    self.prompt = nil
    local reply = answer == LfgInvite.ACCEPTED and LfgInvite.ACCEPTED or LfgInvite.DECLINED
    return prompt, addon.LfgProtocol.InviteAnswer(reply, prompt.character, prompt.id)
end

-- Invited player: Accept on an alt, logging over to `alt` (one of
-- AltChoices'). Returns the prompt and the hold message to whisper to its
-- `sender`, or nil when nothing waits or `alt` doesn't fit it (a menu left
-- open from an earlier invite), which leaves the prompt waiting.
function Invites:AnswerAlt(alt)
    local prompt = self.prompt
    if prompt == nil or type(alt) ~= "table" or alt.name == nil or not fits(alt, prompt) then
        return nil
    end
    self.prompt = nil
    return prompt, addon.LfgProtocol.Hold(prompt.character, { name = alt.name, role = prompt.role,
        classToken = alt.classToken, level = alt.level }, prompt.id)
end

-- Leader: `from` took the invite on an alt (`message`, an LfgProtocol
-- hold) at `now`. The slot is held for the alt: returns the hold (the
-- invite's fields, with alt, role, class, level and heldAt), or nil when
-- nothing waits on them or it's for another invite.
function Invites:OnHold(from, message, now)
    local invite = self:Sent(from, now)
    if invite == nil or message.n ~= invite.name or message.i ~= invite.id then
        return nil
    end
    self.sent[from] = nil
    invite.state = LfgInvite.ACCEPTED
    invite.alt = message.a
    invite.role = message.r or invite.role
    invite.altClass = message.c
    invite.altLevel = message.l
    invite.heldAt = now
    self.holds[message.a] = invite
    return invite
end

-- Leader: holds a slot for `hold` ({ alt, role?, ... }) at `now` without
-- an invite (a stand-in).
function Invites:AddHold(hold, now)
    hold.heldAt = now
    self.holds[hold.alt] = hold
    return hold
end

-- Leader: the slots held, oldest first.
function Invites:Holds()
    local holds = {}
    local _, hold
    for _, hold in pairs(self.holds) do
        table.insert(holds, hold)
    end
    table.sort(holds, function(a, b)
        if (a.heldAt or 0) ~= (b.heldAt or 0) then
            return (a.heldAt or 0) < (b.heldAt or 0)
        end
        return tostring(a.alt) < tostring(b.alt)
    end)
    return holds
end

-- Leader: the hold for `alt`, or nil.
function Invites:Hold(alt)
    return alt ~= nil and self.holds[alt] or nil
end

-- Leader: the holds that ran out by `now` (HOLD_SECONDS), forgotten.
function Invites:Expired(now)
    local expired = {}
    local holds = self:Holds()
    local index
    for index = 1, #holds do
        if type(now) == "number" and now - holds[index].heldAt >= LfgInvite.HOLD_SECONDS then
            self.holds[holds[index].alt] = nil
            table.insert(expired, holds[index])
        end
    end
    return expired
end

-- Leader: reopens the slot held for `alt`. Returns the hold, or nil.
function Invites:Release(alt)
    local hold = self:Hold(alt)
    if hold ~= nil then
        self.holds[alt] = nil
    end
    return hold
end

-- Leader: forgets every hold (the listing ended).
function Invites:ClearHolds()
    self.holds = {}
end

-- Leader: forgets every invite still waiting (the listing ended), so a
-- late answer can't land on the next listing.
function Invites:ClearSent()
    self.sent = {}
end

-- Leader: `alt` logged in at `now`. Returns its hold, or nil.
function Invites:Arrived(alt, now)
    local hold = self:Hold(alt)
    if hold ~= nil and hold.arrivedAt == nil then
        hold.arrivedAt = now
    end
    return hold
end

-- Leader: `alt` logged out; its slot stays held, and its next login starts
-- the wait again. Returns its hold, or nil.
function Invites:Left(alt)
    local hold = self:Hold(alt)
    if hold ~= nil then
        hold.arrivedAt, hold.invitedAt = nil, nil
    end
    return hold
end

-- Leader: the hold whose alt logged in at least ARRIVAL_SECONDS before
-- `now` and isn't invited yet, for "<Alt> is here — Invite?", or nil (one
-- run out isn't, though it's still to be reopened).
function Invites:Arrival(now)
    local holds = self:Holds()
    local index
    for index = 1, #holds do
        local hold = holds[index]
        if hold.arrivedAt ~= nil and hold.invitedAt == nil and type(now) == "number"
            and now - hold.arrivedAt >= LfgInvite.ARRIVAL_SECONDS
            and now - hold.heldAt < LfgInvite.HOLD_SECONDS
        then
            return hold
        end
    end
    return nil
end

-- Leader: the game's invite went to `alt` at `now`; its slot stays held
-- until it joins (or the hold runs out).
function Invites:Invited(alt, now)
    local hold = self:Hold(alt)
    if hold ~= nil then
        hold.invitedAt = now
    end
    return hold
end
