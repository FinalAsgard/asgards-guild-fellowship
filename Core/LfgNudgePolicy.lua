local _, addon = ...

-- Whether a new group on the Guild LFG Board nudges the player (opens
-- their LFG drawer on it): now, later, or never. It nudges once per
-- listing, for a group that fits them (LfgRelevance) and isn't theirs,
-- while nudges are on and they haven't ignored it. A partner guild's group
-- never nudges. Combat, an instance,
-- being in a party, Do Not Disturb or a snooze hold it for later; it's
-- decided again once that's over, if the group is still there. Snooze
-- holds every nudge for SNOOZE_SECONDS; Ignore is one listing's. Kept for
-- the session only. Pure: the facts are handed in.
local LfgNudgePolicy = {
    NOW = "now",
    LATER = "later",
    NEVER = "never",
    SNOOZE_SECONDS = 30 * 60,
}
addon.LfgNudgePolicy = LfgNudgePolicy

local Policy = {}
Policy.__index = Policy

function LfgNudgePolicy.Create()
    return setmetatable({ nudged = {}, ignored = {} }, Policy)
end

-- A listing as one appearance: a leader listing again later is new again;
-- editing it is not, nor is passing its lead on (the party's ID, when it
-- has one, stands for its lister).
local function keyOf(listing)
    return tostring(listing.partyId or listing.id) .. "@" .. tostring(listing.listedAt)
end

-- Whether to nudge for `listing` (a board listing). facts:
--   fits      it fits the current character (LfgRelevance)
--   own       it's the player's own (or their party's)
--   enabled   "Open the drawer for new groups" is on
--   now       the time now
--   combat, instance, party, dnd   what holds a nudge
-- Returns NOW, LATER or NEVER.
function Policy:Decide(listing, facts)
    -- "partner": LfgReach.PARTNER.
    if type(listing) ~= "table" or listing.scope == "partner" or not facts.fits or facts.own
        or not facts.enabled
    then
        return LfgNudgePolicy.NEVER
    end
    local key = keyOf(listing)
    if self.nudged[key] or self.ignored[key] then
        return LfgNudgePolicy.NEVER
    end
    if self:Snoozed(facts.now) or facts.combat or facts.instance or facts.party or facts.dnd then
        return LfgNudgePolicy.LATER
    end
    return LfgNudgePolicy.NOW
end

-- `listing` was nudged: never again.
function Policy:Nudged(listing)
    self.nudged[keyOf(listing)] = true
end

-- Ignore: `listing` never nudges again.
function Policy:Ignore(listing)
    self.ignored[keyOf(listing)] = true
end

-- Snooze: no nudges until SNOOZE_SECONDS after `now`.
function Policy:Snooze(now)
    self.snoozedUntil = (now or 0) + LfgNudgePolicy.SNOOZE_SECONDS
end

-- Whether nudges are snoozed at `now`.
function Policy:Snoozed(now)
    return self.snoozedUntil ~= nil and type(now) == "number" and now < self.snoozedUntil
end
