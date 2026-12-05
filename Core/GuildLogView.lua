local _, addon = ...

-- The Guild Log as rows to read: newest first, grouped under day headings
-- with their counts, each entry a sentence ("Ragnhild (Ragna) promoted
-- Lumashield (Brightmane) to Member"). The Guild Log page and the player
-- panel's Log tab both show these rows.
--
-- Pure: the caller passes the entries and everything needed to name the
-- characters in them and to tell dates apart.
local GuildLogView = {
    -- The verb each event type reads with.
    VERBS = {
        join = "joined",
        invite = "invited",
        leave = "left",
        kick = "kicked",
        promote = "promoted",
        demote = "demoted",
        discord = "Discord ID",
        ["discord-link"] = "linked",
    },
    -- Each type's name in the Show dropdown.
    LABELS = {
        join = "Joined",
        invite = "Invited",
        leave = "Left",
        kick = "Kicked",
        promote = "Promoted",
        demote = "Demoted",
        discord = "Discord ID changed",
        ["discord-link"] = "Linked by the Discord bridge",
    },
    ALL_EVENTS = "All events",
    FROM_LOG = "from the game's log",
    MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" },
}
addon.GuildLogView = GuildLogView

local DOT = " · "

-- The day number of a calendar date (days since 1970-01-01), so two dates
-- can be counted apart.
local function dayNumber(year, month, day)
    local y = month <= 2 and year - 1 or year
    local era = math.floor(y / 400)
    local yearOfEra = y - era * 400
    local shifted = (month + 9) % 12
    local dayOfYear = math.floor((153 * shifted + 2) / 5) + day - 1
    local dayOfEra = yearOfEra * 365 + math.floor(yearOfEra / 4) - math.floor(yearOfEra / 100) + dayOfYear
    return era * 146097 + dayOfEra - 719468
end

-- "Nov 26", with the year when it isn't `currentYear`.
local function dateText(parts, currentYear)
    local text = GuildLogView.MONTHS[parts.month] .. " " .. parts.day
    if currentYear ~= nil and parts.year ~= currentYear then
        text = text .. ", " .. parts.year
    end
    return text
end

-- "9:14 PM".
local function timeText(parts)
    local hour = parts.hour % 12
    if hour == 0 then
        hour = 12
    end
    return string.format("%d:%02d %s", hour, parts.min or 0, parts.hour < 12 and "AM" or "PM")
end

-- Whether an entry's time came from the game's guild log, which only gives
-- a rough age.
local function approximate(entry)
    return entry.source == addon.GuildLog.SOURCE_LOG
end

-- Whether `entry` passes `filters` ({ show, from, characters }): `show` one
-- event type (nil for every type), `from` the earliest time, `characters`
-- a set of keys the entry's character or actor must be in.
function GuildLogView.Passes(entry, filters)
    filters = filters or {}
    if filters.show ~= nil and entry.type ~= filters.show then
        return false
    end
    if filters.from ~= nil and entry.at < filters.from then
        return false
    end
    if filters.characters ~= nil and not filters.characters[entry.character]
        and not (entry.actor ~= nil and filters.characters[entry.actor])
    then
        return false
    end
    return true
end

-- The sentence for `entry`, as a list of segments:
--   { kind = "text", text }
--   { kind = "verb", text, eventType }
--   { kind = "name", text, key, playerId, color, alias } a character the
--     roster knows (`alias` its player's, when it differs from the name)
--   { kind = "unknown", text } a character it no longer knows
-- `characterOf(key)` gives { name, color, alias, playerId } or nil;
-- `rankName(index)` names a rank (nil when unknown).
function GuildLogView.Sentence(entry, characterOf, rankName)
    local segments = {}
    local function add(segment)
        table.insert(segments, segment)
    end
    local function text(value)
        add({ kind = "text", text = value })
    end
    local function person(key, given)
        local known = key ~= nil and characterOf(key) or nil
        if known ~= nil then
            local alias = known.alias
            if alias == known.name then
                alias = nil
            end
            add({ kind = "name", text = known.name, key = key, playerId = known.playerId, color = known.color,
                alias = alias })
        else
            add({ kind = "unknown", text = given or key or "Someone" })
        end
    end
    local function verb()
        add({ kind = "verb", text = GuildLogView.VERBS[entry.type] or tostring(entry.type), eventType = entry.type })
    end
    local rank = entry.toRank ~= nil and rankName and rankName(entry.toRank) or nil
    rank = rank or entry.rankName
    local hasActor = entry.actor ~= nil or entry.actorName ~= nil
    local kind = entry.type
    if kind == "discord-link" then
        -- "Bridge: Zelbank linked to Zel (same Battle.net as Zelwindran)".
        text("Bridge: ")
        person(entry.character, entry.name)
        text(" ")
        verb()
        text(" to ")
        person(entry.actor, entry.actorName)
        text(" (same Battle.net as " .. tostring(entry.to) .. ")")
        return segments
    elseif kind == "discord" then
        -- "Brightmane's Discord ID was changed by the Discord bridge from
        -- zadethor to Brightmane".
        person(entry.character, entry.name)
        text("'s ")
        verb()
        text(" was changed by the Discord bridge" .. (entry.from and (" from " .. entry.from) or "")
            .. " to " .. tostring(entry.to))
        return segments
    elseif kind == "join" or kind == "leave" then
        person(entry.character, entry.name)
        text(" ")
        verb()
        text(" the guild")
    elseif hasActor then
        person(entry.actor, entry.actorName)
        text(" ")
        verb()
        text(" ")
        person(entry.character, entry.name)
    else
        person(entry.character, entry.name)
        text(" was ")
        verb()
    end
    if kind == "kick" then
        text(" from the guild")
    elseif (kind == "promote" or kind == "demote") and rank ~= nil then
        text(" to " .. rank)
    end
    return segments
end

-- inputs:
--   entries      the log's entries, newest first (GuildLog:Entries)
--   filters      { show, from, characters } (see Passes)
--   characterOf  function(key) -> { name, color, alias, playerId } or nil
--   rankName     optional function(index) -> a rank's name
--   dateOf       function(at) -> { year, month, day, hour, min } in local
--                time, or nil when the client can't say
--   now          the time "Today" is counted from
-- Returns { rows, shown, total }: `total` entries in the log, `shown` of
-- them passing the filters, and `rows`:
--   { kind = "day", label ("Today", "Yesterday · Nov 28", "About 3 days
--     ago · Nov 26" for a day known only from the game's log, "Nov 20"),
--     count ("4 entries") }
--   { kind = "entry", entry, eventType, time ("9:14 PM", or "~ Nov 26"),
--     date (the time with its day, for a list without day headings:
--     "Today 9:14 PM", "Nov 2", or "~ Nov 26"), fromLog (its time is the
--     game log's rough age), segments }
function GuildLogView.Build(inputs)
    local entries = inputs.entries or {}
    local dateOf = inputs.dateOf or function()
        return nil
    end
    local today = inputs.now ~= nil and dateOf(inputs.now) or nil
    local todayNumber = today and dayNumber(today.year, today.month, today.day) or nil
    local currentYear = today and today.year or nil
    -- Each rank is named once per build, not once per rank change.
    local rankNames, rankName = {}, nil
    if inputs.rankName ~= nil then
        rankName = function(index)
            if rankNames[index] == nil then
                rankNames[index] = inputs.rankName(index) or false
            end
            return rankNames[index] or nil
        end
    end
    local rows, shown = {}, 0
    local group
    local function closeGroup()
        if group == nil then
            return
        end
        local heading = group.heading
        local label
        local ago = todayNumber and group.number and (todayNumber - group.number) or nil
        if group.parts == nil then
            label = "Earlier"
        elseif ago == 0 then
            label = "Today"
        elseif ago == 1 then
            label = "Yesterday" .. DOT .. dateText(group.parts, currentYear)
        elseif group.allApproximate and ago ~= nil and ago > 1 then
            label = "About " .. ago .. " days ago" .. DOT .. dateText(group.parts, currentYear)
        else
            label = dateText(group.parts, currentYear)
        end
        heading.label = label
        heading.count = group.count == 1 and "1 entry" or (group.count .. " entries")
    end
    local index
    for index = 1, #entries do
        local entry = entries[index]
        if GuildLogView.Passes(entry, inputs.filters) then
            shown = shown + 1
            local parts = dateOf(entry.at)
            local number = parts and dayNumber(parts.year, parts.month, parts.day) or nil
            if group == nil or group.number ~= number then
                closeGroup()
                group = { number = number, parts = parts, count = 0, allApproximate = true,
                    heading = { kind = "day" } }
                table.insert(rows, group.heading)
            end
            group.count = group.count + 1
            local fromLog = approximate(entry)
            group.allApproximate = group.allApproximate and fromLog
            -- Without the calendar, the raw timestamp rather than nothing.
            local time = tostring(entry.at or "")
            local date = time
            if parts ~= nil then
                time = fromLog and ("~ " .. dateText(parts, currentYear)) or timeText(parts)
                if fromLog or todayNumber ~= number then
                    date = fromLog and time or dateText(parts, currentYear)
                else
                    date = "Today " .. time
                end
            end
            table.insert(rows, {
                kind = "entry",
                entry = entry,
                eventType = entry.type,
                time = time,
                date = date,
                fromLog = fromLog,
                segments = GuildLogView.Sentence(entry, inputs.characterOf, rankName),
            })
        end
    end
    closeGroup()
    return { rows = rows, shown = shown, total = #entries }
end
