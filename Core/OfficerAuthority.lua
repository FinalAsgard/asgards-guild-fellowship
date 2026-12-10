local _, addon = ...

-- Decides who counts as an officer: a guild member whose rank can view
-- officer notes. The guild master's rank always counts. This is the one
-- officer rule, for guild sync and every later officer feature, so promoting
-- or demoting someone changes their authority with nothing to set up.
--
-- Pure: the guild facts are passed in.
--   rankOf(key)                     -> the character's 0-based guild rank
--                                      index, or nil when it isn't a current
--                                      guild member
--   rankCanViewOfficerNotes(rank)   -> true, false, or nil when the client
--                                      can't say
--   elsewhere(key)                  -> optional: whether `key` is an
--                                      officer in another linked guild, by
--                                      that guild's own ranks (its add-ons
--                                      say so in its membership cards, see
--                                      MembershipCards); `rankOf` covers
--                                      only our own guild's characters
local OfficerAuthority = {
    GUILD_MASTER_RANK = 0,
}
addon.OfficerAuthority = OfficerAuthority

local Authority = {}
Authority.__index = Authority

function OfficerAuthority.Create(options)
    return setmetatable({
        rankOf = options.rankOf,
        rankCanViewOfficerNotes = options.rankCanViewOfficerNotes,
        elsewhere = options.elsewhere or function()
            return false
        end,
    }, Authority)
end

-- True only when `key` is a current guild member with an officer rank, or,
-- with linked guilds, an officer in whichever linked guild it's in. An
-- unknown character, or a rank the client can't describe, is not an officer.
function Authority:IsOfficer(key)
    if type(key) ~= "string" then
        return false
    end
    return self:IsOfficerRank(self.rankOf(key)) or self.elsewhere(key) == true
end

-- True only for an officer rank: the guild master's, or one that can view
-- officer notes. For a rank read live, such as the logged-in character's.
function Authority:IsOfficerRank(rank)
    if type(rank) ~= "number" then
        return false
    end
    if rank == OfficerAuthority.GUILD_MASTER_RANK then
        return true
    end
    return self.rankCanViewOfficerNotes(rank) == true
end
