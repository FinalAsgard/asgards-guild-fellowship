local _, addon = ...

-- Who might join the player's listed group, in sections, from
-- LfgFillCandidates' guildmates who fit it. Questing: those in the
-- listing's zone, then those idling in a major city at the right level;
-- never alts. Dungeon: an Up for section (LfgUpFor) of those who said
-- they're available for it, then those online now on a character that
-- fits, then those online on another with an alt that fits. Other groups
-- (and raids): no sections, since nothing says who'd fit. Within a section, friends
-- come first and guildmates already in a group last. Pure: the guild's
-- facts are handed in.
local LfgWhoMightJoin = {
    UP_FOR = "upfor",
    IN_ZONE = "zone",
    CITY = "city",
    ONLINE = "online",
    ALT = "alt",
}
addon.LfgWhoMightJoin = LfgWhoMightJoin

-- The range, as "20–30", or nil.
local function rangeText(listing)
    if type(listing.minLevel) == "number" and type(listing.maxLevel) == "number" then
        return listing.minLevel .. "\226\128\147" .. listing.maxLevel
    end
    return nil
end

local function bySection(a, b)
    if a.starred ~= b.starred then
        return a.starred
    end
    if a.inGroup ~= b.inGroup then
        return not a.inGroup
    end
    if a.name ~= b.name then
        return a.name < b.name
    end
    return a.key < b.key
end

-- inputs: LfgFillCandidates.List's (the listing's `purpose` is a
-- questing listing's zone; `members` carry each character's `zone`), and
--   clientId  the client profile id, for MajorCities
--   hasAddon  function(key) -> true when that character's add-on was heard
--   asked     set of the row keys already whispered for this listing
--   replyOf   optional function(key) -> BUSY, IGNORED or nil: what they
--             answered a nudge for this listing
--   upFor     optional: LfgUpFor.Section's for a dungeon listing; its
--             players come first, in their own section, and aren't repeated
-- Returns the sections, each { id, title, rows }: LfgFillCandidates' rows
-- with `zone` (where they are), `roles` (what they play), `hasAddon`,
-- `asked` and `reply`. Empty sections are left out. An Up for section
-- (id UP_FOR) is { id, title, rows = LfgUpFor's entries }.
function LfgWhoMightJoin.Sections(inputs)
    local listing = inputs.listing or {}
    local kind = listing.kind
    if kind ~= "questing" and kind ~= "dungeon" then
        return {}
    end
    local members = inputs.members or {}
    local asked = inputs.asked or {}
    local upFor = kind == "dungeon" and inputs.upFor or nil
    local candidates = addon.LfgFillCandidates.List(setmetatable({ skip = addon.LfgUpFor.Players(upFor) },
        { __index = inputs }))
    local sections
    if kind == "questing" then
        local range = rangeText(listing)
        sections = {
            { id = LfgWhoMightJoin.IN_ZONE, title = "In " .. tostring(listing.purpose), rows = {} },
            { id = LfgWhoMightJoin.CITY, title = "In a city" .. (range and (", level " .. range) or ""), rows = {} },
        }
    else
        sections = {
            { id = LfgWhoMightJoin.ONLINE, title = "Online now", rows = {} },
            { id = LfgWhoMightJoin.ALT, title = "Online on an alt", rows = {} },
        }
    end
    local index
    for index = 1, #candidates do
        local row = candidates[index]
        local live = members[row.key]
        row.zone = live and live.zone or nil
        row.roles = inputs.rolesOf and inputs.rolesOf(row.key) or nil
        row.hasAddon = inputs.hasAddon ~= nil and inputs.hasAddon(row.onlineKey or row.key) == true
        row.asked = asked[row.key] == true
        row.reply = inputs.replyOf and inputs.replyOf(row.onlineKey or row.key) or nil
        local section
        if kind == "questing" then
            -- Never alts: nobody logs over for a questing group.
            if row.kind == addon.LfgFillCandidates.ONLINE then
                if row.zone ~= nil and row.zone == listing.purpose then
                    section = sections[1]
                elseif addon.MajorCities.IsCity(row.zone, inputs.clientId) then
                    section = sections[2]
                end
            end
        else
            section = row.kind == addon.LfgFillCandidates.ONLINE and sections[1] or sections[2]
        end
        if section ~= nil then
            table.insert(section.rows, row)
        end
    end
    local kept = {}
    for index = 1, #sections do
        if sections[index].rows[1] ~= nil then
            table.sort(sections[index].rows, bySection)
            table.insert(kept, sections[index])
        end
    end
    if upFor ~= nil and upFor.entries[1] ~= nil then
        table.insert(kept, 1, { id = LfgWhoMightJoin.UP_FOR, title = upFor.title, rows = upFor.entries })
    end
    return kept
end

-- The whisper Who might join types for `row` (unsent, to change before
-- sending) about `listing` (its kind, purpose and open roles): the
-- log-over request for an alt, else a friendly ask.
function LfgWhoMightJoin.Whisper(listing, row)
    if row.kind == addon.LfgFillCandidates.ALT then
        return row.message or addon.LfgFillCandidates.LogOver(addon.LfgListing.Label(listing.kind, listing.purpose),
            row.name)
    end
    if listing.kind == "questing" then
        return "Hey! I'm questing in " .. tostring(listing.purpose) .. ", want to group up?"
    end
    return "Hey! We're putting together a group for " .. tostring(listing.purpose) .. ", want to join?"
end
