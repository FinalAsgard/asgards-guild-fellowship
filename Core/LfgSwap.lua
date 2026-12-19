local _, addon = ...

-- The Swap prompt, in any party or raid, listed or not: a group member logs
-- out and the same Fellowship player logs in on another character, so
-- whoever leads the group now is asked "<Old> switched to <New>. Swap them
-- in?" (Swap / Not now). Swap gives Kick <Old>, then Invite <New>, each on
-- the leader's own click (the game blocks party changes an add-on makes on
-- its own). Kick shows only while the old character is still in the group;
-- once clicked, both buttons gray and Invite lights up KICK_DELAY seconds
-- later, so the game has the kick first. With the old character already
-- gone, Invite is lit from the start.
--
-- Every group member's add-on sees the same logouts and logins; only the
-- leader's shows the prompt, so when the leader was the one who switched,
-- it's the new leader's. Pure: who's who, the group and times are handed
-- in.
local LfgSwap = {
    -- A Kick's head start before Invite lights up.
    KICK_DELAY = 2,
    -- How long after a member logs out their login on another character
    -- still counts as a switch.
    WINDOW_SECONDS = 15 * 60,
    -- The prompt's states: asking Swap / Not now, then Kick and Invite.
    ASK = "ask",
    SWAP = "swap",
}
addon.LfgSwap = LfgSwap

local Swap = {}
Swap.__index = Swap

function LfgSwap.Create()
    return setmetatable({ gone = {}, prompt = nil }, Swap)
end

local function isCharacter(character)
    return type(character) == "table" and type(character.key) == "string" and character.key ~= ""
end

-- Group member `character` ({ key, name, fullName?, player }) logged out at
-- `now`. `player` is their Fellowship player (its id; the character's key
-- when no profile places it).
function Swap:OnOffline(character, now)
    if not isCharacter(character) then
        return
    end
    local player = character.player or character.key
    self.gone[player] = { key = character.key, name = character.name, fullName = character.fullName, at = now }
end

-- Guildmate `character` ({ key, name, fullName?, player }) logged in at
-- `now`. When the same player logged a group member out within
-- WINDOW_SECONDS, on another character, it's a switch: the prompt, which
-- is returned (and replaces any earlier one). The same character back is
-- no switch; a different player never is.
function Swap:OnOnline(character, now)
    if not isCharacter(character) then
        return nil
    end
    local player = character.player or character.key
    local left = self.gone[player]
    if left == nil then
        return nil
    end
    self.gone[player] = nil
    if left.key == character.key or type(now) ~= "number" or type(left.at) ~= "number"
        or now - left.at > LfgSwap.WINDOW_SECONDS
    then
        return nil
    end
    self.prompt = {
        old = { key = left.key, name = left.name, fullName = left.fullName },
        new = { key = character.key, name = character.name, fullName = character.fullName },
        state = LfgSwap.ASK,
    }
    return self.prompt
end

-- The prompt waiting, or nil.
function Swap:Prompt()
    return self.prompt
end

-- Not now: the prompt goes, the group stays as it is.
function Swap:NotNow()
    self.prompt = nil
end

-- Swap: on to Kick and Invite.
function Swap:Swap()
    if self.prompt ~= nil then
        self.prompt.state = LfgSwap.SWAP
    end
end

-- The leader's Kick went through at `now`.
function Swap:Kicked(now)
    if self.prompt ~= nil then
        self.prompt.kickedAt = now
    end
end

-- The game refused the Kick: it's usable again. The swap stays under way
-- (Pending), so the leader removing them by hand still ends on Invite.
function Swap:KickFailed()
    if self.prompt ~= nil then
        self.prompt.kickedAt = nil
        self.prompt.kickTried = true
    end
end

-- Whether the leader has started removing the old character (a Kick went
-- through, or was tried): the prompt outlasts a party of two going solo.
function Swap:Pending()
    local prompt = self.prompt
    return prompt ~= nil and (prompt.kickedAt ~= nil or prompt.kickTried == true)
end

-- The leader's Invite went through: done.
function Swap:Invited()
    self.prompt = nil
end

-- The group ended: nothing to swap.
function Swap:Forget()
    self.gone = {}
    self.prompt = nil
end

-- A stand-in prompt (for /agfdev lfgtest): `old` switched to `new` (each {
-- key, name }), never sent anywhere.
function Swap:StandIn(old, new)
    self.prompt = { old = old, new = new, state = LfgSwap.ASK, standIn = true }
    return self.prompt
end

-- The Kick and Invite buttons at `now`, with the old character still in the
-- group or not (`oldInGroup`): { kick = { shown, active }, invite = {
-- active }, wait = seconds until Invite lights up, or nil }.
function Swap:Buttons(oldInGroup, now)
    local prompt = self.prompt
    if prompt == nil then
        return nil
    end
    if prompt.kickedAt ~= nil then
        local waited = type(now) == "number" and now - prompt.kickedAt or 0
        local lit = waited >= LfgSwap.KICK_DELAY
        return { kick = { shown = true, active = false }, invite = { active = lit },
            wait = not lit and (LfgSwap.KICK_DELAY - waited) or nil }
    end
    if oldInGroup then
        return { kick = { shown = true, active = true }, invite = { active = false } }
    end
    return { kick = { shown = false, active = false }, invite = { active = true } }
end

-- The prompt's line: "Hammer switched to Nail. Swap them in?"
function LfgSwap.Text(prompt)
    return tostring(prompt.old.name) .. " switched to " .. tostring(prompt.new.name) .. ". Swap them in?"
end
