local _, addon = ...

-- Whether to ask a leader if they're still looking, in place of a listing
-- running out. A questing listing asks every QUESTING_SECONDS, and only
-- once the leader has left the zone it's listed for; a dungeon, raid or
-- other listing asks every OCCASIONAL_SECONDS wherever they are. The
-- question waits until it's answered (the LFG icon flashes): the listing
-- never ends on its own. A player's availability (LfgAvailability, kind
-- AVAILABLE) is asked "still available?" as a dungeon listing is. Pure: the
-- listing, times and zones are handed in.
local LfgKeepAlive = {
    QUESTING_SECONDS = 30 * 60,
    OCCASIONAL_SECONDS = 60 * 60,
    -- An availability's kind, for Interval and Due.
    AVAILABLE = "available",
}
addon.LfgKeepAlive = LfgKeepAlive

-- How long a listing of `kind` goes between checks.
function LfgKeepAlive.Interval(kind)
    if kind == "questing" then
        return LfgKeepAlive.QUESTING_SECONDS
    end
    return LfgKeepAlive.OCCASIONAL_SECONDS
end

-- Whether a check is due. facts:
--   kind        the listing's kind ("questing", "dungeon", "raid", "other"),
--               or AVAILABLE
--   listedZone  a questing listing's zone
--   zone        the zone the leader is in now, or nil when unknown
--   since       when the listing started, or the last check was answered
--   now         the time now
function LfgKeepAlive.Due(facts)
    if type(facts) ~= "table" or type(facts.now) ~= "number" or type(facts.since) ~= "number" then
        return false
    end
    if facts.now - facts.since < LfgKeepAlive.Interval(facts.kind) then
        return false
    end
    if facts.kind == "questing" then
        -- Still in the zone it's listed for (or where they are isn't
        -- known): nothing to ask.
        return type(facts.zone) == "string" and facts.zone ~= "" and facts.zone ~= facts.listedZone
    end
    return true
end

-- The check's line: "You're in Westfall, listed for Duskwood.", or just
-- what it's listed for when the zone isn't known.
function LfgKeepAlive.Text(zone, label)
    if type(zone) == "string" and zone ~= "" then
        return "You're in " .. zone .. ", listed for " .. tostring(label) .. "."
    end
    return "You're listed for " .. tostring(label) .. "."
end

-- The availability check's line: "You're available for The Deadmines."
function LfgKeepAlive.AvailableText(label)
    return "You're available for " .. tostring(label) .. "."
end
