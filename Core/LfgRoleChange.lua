local _, addon = ...

-- Who may change which party member's dungeon role, and to what. The
-- leader (or the party's lister) may change anyone's; a member only their
-- own. The choices are the roles their class can play that are still open
-- in the party (1 tank, 1 healer, 3 DPS), counting everyone but them, and
-- their current role. Pure: the members and the class's roles are handed
-- in.
local LfgRoleChange = {
    ORDER = { "tank", "healer", "dps" },
    NOT_YOURS = "only the party's leader can change someone else's role",
    CLASS = "their class can't play that role",
    TAKEN = "that role is taken",
}
addon.LfgRoleChange = LfgRoleChange

-- How many of each role a dungeon party has room for.
local function limits()
    local found = {}
    local index
    for index = 1, #addon.LfgListing.DUNGEON_ROLES do
        local slot = addon.LfgListing.DUNGEON_ROLES[index]
        found[slot.role] = slot.count
    end
    return found
end

-- Whether `target` (a party member) is `member`: the player is the
-- player (the board's My role keys them as "player"), else by key when
-- both have one, else the same table.
local function same(member, target)
    if member.isPlayer == true and target.isPlayer == true then
        return true
    end
    if member.key ~= nil and target.key ~= nil then
        return member.key == target.key
    end
    return member == target
end

-- Whether the role menu opens on `target` for the player: true for a
-- leader (`isLeader`), else only on the player's own (`target.isPlayer`).
function LfgRoleChange.CanChange(target, isLeader)
    return type(target) == "table" and (isLeader == true or target.isPlayer == true)
end

-- The roles `target` may take in `members` (each { key?, role?,
-- classToken? }), in tank, healer, DPS order, each { role, current }:
-- their current role, and the others their class plays (`rolesFor`,
-- function(classToken) -> roles, or every role when it gives none) that
-- are still open.
function LfgRoleChange.Choices(members, target, rolesFor)
    local playable = {}
    local roles = type(rolesFor) == "function" and rolesFor(target.classToken) or nil
    local index
    for index = 1, #(roles or {}) do
        playable[roles[index]] = true
    end
    if roles == nil or roles[1] == nil then
        playable = { tank = true, healer = true, dps = true }
    end
    local taken = {}
    for index = 1, #(members or {}) do
        local member = members[index]
        if member.role ~= nil and not same(member, target) then
            taken[member.role] = (taken[member.role] or 0) + 1
        end
    end
    local room = limits()
    local choices = {}
    for index = 1, #LfgRoleChange.ORDER do
        local role = LfgRoleChange.ORDER[index]
        if role == target.role then
            table.insert(choices, { role = role, current = true })
        elseif playable[role] and (taken[role] or 0) < (room[role] or 0) then
            table.insert(choices, { role = role, current = false })
        end
    end
    return choices
end

-- `members` with `target` set to `role` by the player (`isLeader` when
-- they lead or list the party): a copy of the members, each { ..., role },
-- or nil and why not.
function LfgRoleChange.Change(members, target, role, isLeader, rolesFor)
    if not LfgRoleChange.CanChange(target, isLeader) then
        return nil, LfgRoleChange.NOT_YOURS
    end
    local allowed = false
    local choices = LfgRoleChange.Choices(members, target, rolesFor)
    local index
    for index = 1, #choices do
        allowed = allowed or choices[index].role == role
    end
    if not allowed then
        local roles = type(rolesFor) == "function" and rolesFor(target.classToken) or nil
        local plays = roles == nil or roles[1] == nil
        for index = 1, #(roles or {}) do
            plays = plays or roles[index] == role
        end
        return nil, plays and LfgRoleChange.TAKEN or LfgRoleChange.CLASS
    end
    local changed = {}
    for index = 1, #members do
        local copy = {}
        local name, value
        for name, value in pairs(members[index]) do
            copy[name] = value
        end
        if same(members[index], target) then
            copy.role = role
        end
        changed[index] = copy
    end
    return changed
end
