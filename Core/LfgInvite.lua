local _, addon = ...

-- The AGF invite: a leader clicks a character on an available player's Up
-- for card, and the player is asked "Join <dungeon> as <character>
-- (<role>)?" with Accept and Decline. Accept tells the leader, whose own
-- click then sends the game's invite (the game only lets a click change a
-- party); Decline tells them politely. Either side forgets an invite left
-- unanswered for EXPIRE_SECONDS. Pure: messages, senders and times are
-- handed in.
local LfgInvite = {
    EXPIRE_SECONDS = 120,
    SENT = "sent",
    ACCEPTED = "accepted",
    DECLINED = "declined",
    ROLE_LABELS = { tank = "Tank", healer = "Healer", dps = "DPS" },
}
addon.LfgInvite = LfgInvite

local Invites = {}
Invites.__index = Invites

function LfgInvite.Create()
    return setmetatable({ sent = {}, prompt = nil }, Invites)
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

-- Leader: invites `invite` ({ from = the key of the player's character
-- that's online, which hears it; to = its full name, to whisper; name =
-- the character asked for; whisper = that character's full name, for the
-- game's invite; class?; level?; role?; dungeon = the dungeon's name }) at
-- `now`. A new invite to the same player replaces the last. Returns the
-- message to whisper to `invite.to`.
function Invites:Send(invite, now)
    local kept = {}
    local name, value
    for name, value in pairs(invite) do
        kept[name] = value
    end
    kept.state = LfgInvite.SENT
    kept.sentAt = now
    self.sent[invite.from] = kept
    return addon.LfgProtocol.Invite(invite.dungeon, invite.name, invite.role)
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
-- forgets it; nil when nothing waits on them or it names another
-- character.
function Invites:OnAnswer(from, message, now)
    local invite = self:Sent(from, now)
    if invite == nil or message.n ~= invite.name then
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
        role = message.r, receivedAt = now }
    return self.prompt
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
    return prompt, addon.LfgProtocol.InviteAnswer(reply, prompt.character)
end
