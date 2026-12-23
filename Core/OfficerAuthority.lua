local _, addon = ...

-- Decides who counts as an officer: a guild member whose rank is the guild
-- master's (rank 0), or can both view officer notes AND listen to officer
-- chat. Speaking in officer chat is not part of the rule, and a flag the
-- client can't report counts as no. This is the one officer rule, for guild
-- sync and every officer feature, so promoting or demoting someone changes
-- their authority with nothing to set up. (Add-on v1.4.0 counted view
-- officer notes alone: `IsOfficerRankV140` keeps that answer for the probe.)
--
-- Pure: the guild facts are passed in.
--   rankOf(key, context) -> the character's 0-based guild rank index, or nil
--                         when it isn't a current guild member. `context` is
--                         what a pass over many cards worked out once (the
--                         guild's identity and partition), or nil
--   rankFlags(rank)    -> { view = , listen = , speak = }, each true, false
--                         or nil when the client can't say; nil for an
--                         unknown rank. Read once per rank and kept (the
--                         memo) until `Reset`: at the start of each scan, and on
--                         every roster update and GUILD_RANKS_UPDATE
--   elsewhere(key)     -> optional: whether `key` is an officer in another
--                         linked guild, by that guild's own ranks (its
--                         add-ons say so in its membership cards, see
--                         MembershipCards); `rankOf` covers only our own
--                         guild's characters
local OfficerAuthority = {
    GUILD_MASTER_RANK = 0,
}
addon.OfficerAuthority = OfficerAuthority

local Authority = {}
Authority.__index = Authority

function OfficerAuthority.Create(options)
    return setmetatable({
        rankOf = options.rankOf,
        rankFlags = options.rankFlags,
        memo = {},
        elsewhere = options.elsewhere or function()
            return false
        end,
    }, Authority)
end

-- Forgets the answers kept per rank: the next question reads the flags again.
function Authority:Reset()
    self.memo = {}
end

-- The three flags of `rank`, { view, listen, speak }: read once per rank.
function Authority:RankFlags(rank)
    if type(rank) ~= "number" then
        return {}
    end
    local flags = self.memo[rank]
    if flags == nil then
        if addon.PerfCounters ~= nil then
            addon.PerfCounters.Bump("rankFlagReads")
        end
        flags = self.rankFlags(rank)
        if type(flags) ~= "table" then
            flags = {}
        end
        self.memo[rank] = flags
    end
    return flags
end

-- True only when `key` is a current guild member with an officer rank, or,
-- with linked guilds, an officer in whichever linked guild it's in. An
-- unknown character, or a rank the client can't describe, is not an officer.
function Authority:IsOfficer(key, context)
    if type(key) ~= "string" then
        return false
    end
    return self:IsOfficerRank(self.rankOf(key, context)) or self.elsewhere(key) == true
end

-- True only for an officer rank: the guild master's, or one that can view
-- officer notes and listen to officer chat. For a rank read live, such as
-- the logged-in character's.
function Authority:IsOfficerRank(rank)
    if type(rank) ~= "number" then
        return false
    end
    if rank == OfficerAuthority.GUILD_MASTER_RANK then
        return true
    end
    local flags = self:RankFlags(rank)
    return flags.view == true and flags.listen == true
end

-- What v1.4.0 answered for a rank: the guild master's, or one that can view
-- officer notes. Only for `/agf probe ranks`, to show who stops counting.
function Authority:IsOfficerRankV140(rank)
    if type(rank) ~= "number" then
        return false
    end
    return rank == OfficerAuthority.GUILD_MASTER_RANK or self:RankFlags(rank).view == true
end

local function yesNo(value)
    if value == true then
        return "yes"
    elseif value == false then
        return "no"
    end
    return "unknown"
end

local function rankLabel(rank, names)
    return tostring(rank) .. " " .. tostring(names[rank + 1] or ("Rank " .. rank))
end

-- `/agf probe ranks`: the lines to print. A dry run, it sends nothing.
--   facts.selfRank     this character's rank index, or nil
--   facts.rankNames    the guild's rank names, entry 1 being rank 0
--   facts.online       the other members online: { name, rank }, rank may be nil
function OfficerAuthority.ProbeLines(authority, facts)
    local names = facts.rankNames or {}
    local lines = {}
    local selfFlags = authority:RankFlags(facts.selfRank)
    if facts.selfRank == nil then
        table.insert(lines, "This character: no guild rank known.")
    else
        table.insert(lines, "This character: rank " .. rankLabel(facts.selfRank, names) .. "; view officer notes "
            .. yesNo(selfFlags.view) .. ", listen to officer chat " .. yesNo(selfFlags.listen)
            .. ", speak in officer chat " .. yesNo(selfFlags.speak) .. ".")
    end
    table.insert(lines, "Can speak in officer chat: " .. yesNo(selfFlags.speak) .. ". Officer now: "
        .. yesNo(authority:IsOfficerRank(facts.selfRank)) .. "; under v1.4.0: "
        .. yesNo(authority:IsOfficerRankV140(facts.selfRank)) .. ".")
    local count = #names
    local index
    local first
    local identical = count > 1
    for index = 1, count do
        local rank = index - 1
        local flags = authority:RankFlags(rank)
        table.insert(lines, "Rank " .. rankLabel(rank, names) .. ": view officer notes " .. yesNo(flags.view)
            .. ", listen " .. yesNo(flags.listen) .. ", speak " .. yesNo(flags.speak) .. "; officer now "
            .. yesNo(authority:IsOfficerRank(rank)) .. ", under v1.4.0 " .. yesNo(authority:IsOfficerRankV140(rank)))
        local signature = tostring(flags.view) .. tostring(flags.listen) .. tostring(flags.speak)
        if first == nil then
            first = signature
        elseif signature ~= first then
            identical = false
        end
    end
    if identical then
        table.insert(lines, "Warning: every rank reports the same flags; the game may not be reporting them.")
    end
    local officers, whispered = 0, {}
    local online = facts.online or {}
    for index = 1, #online do
        local member = online[index]
        if authority:IsOfficerRank(member.rank) then
            officers = officers + 1
        end
        local memberFlags = authority:RankFlags(member.rank)
        if authority:IsOfficerRankV140(member.rank) and (selfFlags.speak == false or memberFlags.listen == false) then
            table.insert(whispered, member.name)
        end
    end
    table.sort(whispered)
    table.insert(lines, "Online members counted as officers: " .. officers .. ".")
    table.insert(lines, "Online members v1.4.0 would whisper officer data to: "
        .. (whispered[1] ~= nil and table.concat(whispered, ", ") or "nobody") .. ".")
    table.insert(lines, "This version whispers officer data to nobody.")
    local scan = facts.lastScan
    if scan ~= nil then
        table.insert(lines, "Last finished scan: " .. (scan.flagReads or 0) .. " rank-flag read"
            .. ((scan.flagReads or 0) == 1 and "" or "s") .. ", " .. (scan.steps or 0) .. " orphan-check step"
            .. ((scan.steps or 0) == 1 and "" or "s") .. ", longest step " .. string.format("%.1f", scan.longestMs or 0)
            .. " ms.")
        table.insert(lines, "Last finished scan: adoption and note handling "
            .. (scan.held ~= nil and ("held back (" .. (scan.held == "instance" and "in an instance"
                or "in combat") .. "); they run once it ends") or "not held back") .. ".")
    end
    return lines
end
