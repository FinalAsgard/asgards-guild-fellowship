local _, addon = ...

-- The player detail panel's header and tiles, for the new window. Built on
-- the old player panel's view model (PlayerPanelViewModel), which it keeps
-- as `panel` for the alias, main, characters, Bio and Log, so nothing is
-- worked out twice. Kept free of the Friends page's rules, so the roster
-- can show it as-is when it moves to the new window.
--
-- Pure: the partition, live roster facts and lookups are handed in.
local PlayerDetailViewModel = {
    NOT_SET = "Not set",
    NEVER = "Never",
    -- Under a verified player's Discord details.
    -- The Discord tile's hover (DiscordHint).
    VERIFIED_TITLE = "Verified on Discord",
    LOCKED_NOTE = "The Discord bridge set this Discord ID.",
    UNVERIFIED_NOTE = "Not verified: talking in our Discord with Battle.net linked verifies them.",
    UNKNOWN = "Unknown",
    ONLINE_NOW = "Online now",
    LEFT_GUILD = "Left the guild",
    -- Linked guilds: the Characters tab's group for characters in none.
    NOT_LINKED = "Not in a linked guild",
    FRIEND = "friend",
    TOP = "top",
}

-- "You haven't grouped with <name> yet": the Grouped tab with no parties.
function PlayerDetailViewModel.NeverGrouped(name)
    return "You haven't grouped with " .. tostring(name) .. " yet"
end
-- Your own player's Grouped tab with no parties.
PlayerDetailViewModel.NEVER_GROUPED_SELF = "You haven't grouped with anyone yet"
addon.PlayerDetailViewModel = PlayerDetailViewModel

local DAY = 24 * 60 * 60

local function plural(count, word)
    return count .. " " .. word .. (count == 1 and "" or "s")
end

-- How long before `now` the time `at` was, in its largest unit: "today",
-- "yesterday", "5 days ago", "3 weeks ago", "2 months ago", "1 year ago".
-- Nil without `now`.
function PlayerDetailViewModel.RelativeDate(at, now)
    if type(now) ~= "number" then
        return nil
    end
    local days = math.floor(math.max(0, now - at) / DAY)
    if days == 0 then
        return "today"
    elseif days == 1 then
        return "yesterday"
    elseif days < 14 then
        return plural(days, "day") .. " ago"
    elseif days < 30 then
        return plural(math.floor(days / 7), "week") .. " ago"
    elseif days < 365 then
        return plural(math.min(11, math.floor(days / 30)), "month") .. " ago"
    end
    return plural(math.floor(days / 365), "year") .. " ago"
end

local DOT = " · "

-- An optional input's answer (up to two values), or nil when it's missing
-- or fails.
local function ask(callback, ...)
    if callback == nil then
        return nil
    end
    local ok, first, second = pcall(callback, ...)
    if not ok then
        return nil
    end
    return first, second
end

-- How long ago `lastOnline` ({ years, months, days, hours }) was, in hours,
-- so two can be compared.
local function hoursAgo(lastOnline)
    if type(lastOnline) ~= "table" then
        return math.huge
    end
    return (lastOnline.years or 0) * 8760 + (lastOnline.months or 0) * 730 + (lastOnline.days or 0) * 24
        + (lastOnline.hours or 0)
end

-- "Level 60 Dwarf Warrior · Officer", leaving out what isn't known.
local function factsText(level, race, className, rank)
    local words = {}
    if type(level) == "number" then
        table.insert(words, "Level " .. level)
    end
    if type(race) == "string" and race ~= "" then
        table.insert(words, race)
    end
    if type(className) == "string" and className ~= "" then
        table.insert(words, className)
    end
    local parts = {}
    if words[1] ~= nil then
        table.insert(parts, table.concat(words, " "))
    end
    if type(rank) == "string" and rank ~= "" then
        table.insert(parts, rank)
    end
    return table.concat(parts, DOT)
end

-- A tile: { id, label, value, notSet }. `value` nil (or "") is not set and
-- reads as `missing`.
local function tile(id, label, value, missing)
    if type(value) ~= "string" or value == "" then
        return { id = id, label = label, value = missing, notSet = true }
    end
    return { id = id, label = label, value = value, notSet = false }
end

-- The role toggles for character `key` (class `classToken`): one for each
-- role its class can fill, on when it's willing to play it. Nil without a
-- catalog.
local function roleToggles(catalog, partition, key, classToken)
    if catalog == nil then
        return nil
    end
    local willing = {}
    local preferences = catalog:PreferencesOf(partition, key) or {}
    local index
    for index = 1, #preferences do
        willing[preferences[index]] = true
    end
    local toggles = {}
    local roles = catalog:RolesFor(classToken)
    for index = 1, #roles do
        table.insert(toggles, { role = roles[index], label = addon.RoleCatalog.LABELS[roles[index]],
            on = willing[roles[index]] == true })
    end
    return toggles
end

-- The user's waiting requests (see Build's `waiting`).
local function waitingRequests(inputs, partition)
    local waiting = {}
    local engine = addon.RequestEngine
    local requests = inputs.waiting or {}
    local index
    for index = 1, #requests do
        local request = requests[index]
        local by, what = engine.ParseSubject(request.s)
        -- A link or split names the character it moves.
        local target = string.match(request.s, "^[^|]+|%a+|(.+)$")
        local ago = ""
        if type(inputs.now) == "number" and type(request.t) == "number" then
            ago = "sent " .. addon.RosterViewModel.Ago(math.max(0, inputs.now - request.t))
        end
        table.insert(waiting, {
            character = by,
            what = what,
            target = target,
            text = engine.Describe(request, function(key)
                local character = partition:GetCharacter(key)
                local raw = character and character.name or key
                return inputs.normalizer and inputs.normalizer:Display(raw) or raw
            end),
            ago = ago,
        })
    end
    return waiting
end

-- The user's other characters to suggest adding to player `playerId` (see
-- Build's `suggested`).
local function suggestedOwn(inputs, partition, members, playerId)
    local suggested = {}
    local keys = partition:OwnCharacters()
    local index
    for index = 1, #keys do
        local key = keys[index]
        local character = partition:GetCharacter(key)
        if character ~= nil and character.player ~= playerId and partition:IsInGuild(key)
            and not partition:IsOwnCharacterDismissed(key)
        then
            local live = members[key] or {}
            local token = live.classToken or character.class
            local facts = {}
            local level = live.level or character.level
            local className = ask(inputs.className, token)
            if level ~= nil or className ~= nil then
                table.insert(facts, (level and tostring(level) or "") .. ((level and className) and " " or "")
                    .. (className or ""))
            end
            if live.rankName ~= nil then
                table.insert(facts, live.rankName)
            end
            local player = partition:GetPlayer(character.player)
            if player ~= nil and (player.alias ~= nil or partition:CharactersOf(character.player)[2] ~= nil) then
                local main = partition:GetCharacter(player.main)
                local owner = player.alias or (inputs.normalizer and inputs.normalizer:Display(main and main.name
                    or player.main)) or player.main
                table.insert(facts, "on " .. owner .. "'s player")
            else
                table.insert(facts, "on its own")
            end
            table.insert(suggested, {
                key = key,
                name = inputs.normalizer and inputs.normalizer:Display(live.name or character.name) or key,
                color = ask(inputs.classColor, token),
                facts = table.concat(facts, " · "),
            })
        end
    end
    table.sort(suggested, function(first, second)
        return string.lower(first.name) < string.lower(second.name)
    end)
    return suggested
end

-- inputs: everything PlayerPanelViewModel.Build takes (partition, playerId,
-- members, normalizer, formatDate, classColor, grouped, joined, ...), plus
--   className   function(classToken) -> the class as the game names it
--   raceOf      function(key) -> the character's race, or nil when unknown
--   friendKeys  the pinned character keys (FellowshipStore:GetFriends)
--   mostGrouped GroupFriends:MostGrouped(): { { player, count } } in order
--   history     function() -> the user's GroupHistory entries ({ at,
--               characters, dungeon? })
--   historyMember function(key) -> a guildmate's { name, whisper,
--               classToken? }, or nil for one no longer known
--   tierOf      function(key) -> their GroupFriends tier, or nil
--   groupedShown how many of the Grouped tab's parties to show (default
--               LfgHistoryView.PAGE_SIZE; Show more adds a page)
--   roleCatalog optional: the client's RoleCatalog, for the role toggles
--               on the user's logged-in character (`selfKey`)
--   rankChecklist function(playerId) -> the Rank tab's checklist
--               (RankUpViewModel.Checklist, plus `editable`), or nil when
--               the user may not see it
--   guildLog    optional function(playerId) -> the player's Guild Log
--               entries for the Log tab ({ entries, count, search }, see
--               RosterController:PlayerGuildLog), or nil for a member
-- Returns nil when the player no longer exists, or:
--   { playerId, panel (PlayerPanelViewModel's view), header, tiles,
--     characters, bioRows, grouped, logRows, rank (the Rank tab's
--     checklist, nil when it isn't shown), isSelf (the player is the
--     user's own, from `inputs.selfKey`) }
-- header: { name (the alias, else the main's name), alias, mainName,
--   color, level, race, className, rank, facts ("Level 60 Dwarf Warrior ·
--   Officer"), badge (nil, or { kind = FRIEND } or { kind = TOP, rank }),
--   online, left, status ("Online, Ironforge", "Last online 2 days ago",
--   "Left the guild" or ""), target (the character to whisper or invite:
--   the online main, else an online alt, else nil), key (the character to
--   pin: the main when it's in the guild, else the first one that is),
--   isFriend, full (every Friend slot is taken), canToggle (the star button
--   can add or remove them) }
-- tiles: Discord, Grouped, Last grouped and Last online, each { id, label,
--   value, notSet, hint }: Discord shows the Discord alias, else the
--   Discord ID, with `verified` once the player was seen talking from
--   Discord (`inputs.discord(playerId)`, DiscordSightings:Verification),
--   and the details as a hint table `hint` (see DiscordHint); it also marks
--   `panel.discordLocked` while the Discord bridge locks the Discord ID. Last grouped reads as how long ago ("3 days
--   ago"), with the date itself as `hint`. Last online is "Online now"
--   while any character is, else how long ago the latest of them was (any
--   character), with "Last online: <date>" and "Joined guild: <date>" as
--   `hint`. `inputs.now` is the time to count from, and
--   `inputs.joined(keys)` gives the player's earliest join record
--   (MembershipDates), or nil.
-- fellowship (input): with 2+ guilds linked, { guilds (names, ours
--   first), tags (name -> tag) }. Then `characters` also holds those no
--   longer in any linked guild, `greyed`, with status "Left <guild> on
--   <date>"; `characterGroups` lists { guild, label ("<guild> · <their
--   highest rank there>"), characters } per guild they're in, then { label
--   NOT_LINKED, characters } for the greyed ones; and `header.guildRanks`
--   ("Disciple in AG · Member in Hall") stands in for the rank in `facts`.
-- characters: the in-guild characters, main first, each { key, name,
--   color, level, race, classToken, className, isMain, status, roles,
--   online, note (the live guild note), roleToggles } (the Characters
--   tab; departed characters are left out). `roleToggles`, only on the user's own player for the
--   character they're logged in on and the others this WoW account has
--   logged in on (only a character or its account mates write its roles),
--   is { role, label, on } for each role its class can fill; every other
--   character's roles are read-only text.
-- suggested: only on the user's own player, the other characters this
--   install has logged in on (partition:OwnCharacters) that are in the
--   guild, outside this player and not dismissed, by name, each { key, name,
--   color, facts ("70 Mage · Initiate · on its own", or "on Ragna's
--   player") }; nil elsewhere.
-- waiting: only on the user's own player, their requests no officer's
--   add-on has applied yet (`inputs.waiting`, request cards oldest
--   first), each { character, what, target, text ("Alias: TheTool"), ago
--   ("sent 2 hours ago", counted from `inputs.now`) } for Undo; nil
--   elsewhere.
-- bioRows and logRows: the old player panel's Bio and Log rows, as-is.
-- guildLog: `inputs.guildLog`'s answer, shown under the Log tab's rows; nil
--   for a member.
-- grouped: the Grouped tab, LfgHistoryView's page of the parties holding
--   any of this player's characters: { parties = { { at, place?, members =
--   { { key, name, whisper, classToken?, tier?, friend, theirs } } } },
--   more, total, empty (the words for no parties) }; `theirs` marks this
--   player's characters.
-- The Discord tile's hover (board D1), as a hint table (Widgets' Hint):
-- titled "Verified on Discord" once verified, else "Discord", with the
-- alias and Discord ID, then when the player was first verified and last
-- seen (and by whom) and the character they were last online on, and a
-- note when the bridge locks the ID or they aren't verified yet.
-- `name(key)` names a character, `formatDate(at)` a date.
function PlayerDetailViewModel.DiscordHint(panel, verification, name, formatDate)
    local NOT_SET = PlayerDetailViewModel.NOT_SET
    local hint = {
        title = verification.verified and PlayerDetailViewModel.VERIFIED_TITLE or "Discord",
        titleColor = verification.verified and "green" or nil,
        rows = {
            { "Alias", panel.discordAlias or NOT_SET },
            { "Discord ID", panel.discord or NOT_SET },
        },
        notes = {},
    }
    local function seen(label, sighting)
        if sighting ~= nil then
            table.insert(hint.rows, { label, formatDate(sighting.at) .. " · " .. tostring(name(sighting.by)) })
        end
    end
    seen("Verified", verification.first)
    seen("Last seen", verification.last)
    local linked = verification.last and verification.last.linked
    if linked ~= nil then
        table.insert(hint.rows, { "Last online as", tostring(name(linked)) })
    end
    if verification.locked then
        table.insert(hint.notes, PlayerDetailViewModel.LOCKED_NOTE)
    end
    if not verification.verified then
        table.insert(hint.notes, PlayerDetailViewModel.UNVERIFIED_NOTE)
    end
    return hint
end

function PlayerDetailViewModel.Build(inputs)
    local panel = addon.PlayerPanelViewModel.Build(inputs)
    if panel == nil then
        return nil
    end
    local partition, playerId = inputs.partition, inputs.playerId
    local members = inputs.members or {}
    local formatDate = inputs.formatDate or function(timestamp)
        return tostring(timestamp)
    end
    local keys = partition:CharactersOf(playerId)
    local mainKey = panel.main
    local alias = panel.alias
    if type(alias) ~= "string" or alias == "" then
        alias = nil
    end

    -- Who's online, and which character to reach: the main first.
    local inGuild, onlineKey, lastKey = {}, nil, nil
    local index
    for index = 1, #keys do
        local key = keys[index]
        if partition:IsInGuild(key) then
            table.insert(inGuild, key)
            local live = members[key] or {}
            if live.online and (onlineKey == nil or key == mainKey) then
                onlineKey = key
            end
            if lastKey == nil or hoursAgo(live.lastOnline) < hoursAgo((members[lastKey] or {}).lastOnline) then
                lastKey = key
            end
        end
    end
    local left = inGuild[1] == nil
    local status = ""
    if left then
        status = PlayerDetailViewModel.LEFT_GUILD
    elseif onlineKey ~= nil then
        local zone = (members[onlineKey] or {}).zone
        status = "Online" .. (zone and (", " .. zone) or "")
    else
        local ago = addon.RosterViewModel.FormatLastOnline((members[lastKey] or {}).lastOnline)
        status = ago and ("Last online " .. ago) or ""
    end
    local target
    if onlineKey ~= nil then
        local character = partition:GetCharacter(onlineKey) or {}
        target = (members[onlineKey] or {}).name or character.name or onlineKey
    end

    -- The main's facts, live where the roster has them.
    local main = partition:GetCharacter(mainKey) or {}
    local live = members[mainKey] or {}
    local classToken = live.classToken or main.class
    local rankKey = partition:IsInGuild(mainKey) and mainKey or inGuild[1]
    local rank = rankKey and (members[rankKey] or {}).rankName or nil
    local className = ask(inputs.className, classToken)
    local race = ask(inputs.raceOf, mainKey)
    local level = live.level or main.level

    -- Why they're starred: pinned, else their place in Most grouped.
    local friends, friendCount, isFriend = {}, 0, false
    local friendKeys = inputs.friendKeys or {}
    for index = 1, #friendKeys do
        local character = partition:GetCharacter(friendKeys[index])
        local owner = character and character.player or friendKeys[index]
        if not friends[owner] then
            friends[owner] = true
            friendCount = friendCount + 1
        end
        if owner == playerId then
            isFriend = true
        end
    end
    local badge
    if isFriend then
        badge = { kind = PlayerDetailViewModel.FRIEND }
    else
        local mostGrouped = inputs.mostGrouped or {}
        for index = 1, #mostGrouped do
            if mostGrouped[index].player == playerId then
                badge = { kind = PlayerDetailViewModel.TOP, rank = index }
                break
            end
        end
    end
    local full = friendCount >= addon.FellowshipStore.FRIEND_SLOTS

    -- The tiles.
    local count, last = ask(inputs.grouped, keys)
    if type(count) ~= "number" then
        count = 0
    end
    -- Dates read as how long ago, with the date itself as the hint.
    local now = type(inputs.now) == "number" and inputs.now or nil
    local lastGrouped = tile("lastGrouped", "Last grouped",
        count > 0 and type(last) == "number" and (PlayerDetailViewModel.RelativeDate(last, now) or formatDate(last))
            or nil,
        PlayerDetailViewModel.NEVER)
    if count > 0 and type(last) == "number" then
        lastGrouped.hint = formatDate(last)
    end
    -- Last online: now while any character is, else the latest of theirs.
    -- Its date and the join date show on hover.
    local seen, seenDate
    if onlineKey ~= nil then
        seen, seenDate = PlayerDetailViewModel.ONLINE_NOW, PlayerDetailViewModel.ONLINE_NOW
    elseif not left then
        local away = (members[lastKey] or {}).lastOnline
        seen = addon.RosterViewModel.FormatLastOnline(away)
        seenDate = seen
        if seen ~= nil and now ~= nil then
            seenDate = formatDate(now - hoursAgo(away) * 3600)
        end
    end
    local record = ask(inputs.joined, keys)
    local joinedDate = PlayerDetailViewModel.NOT_SET
    if type(record) == "table" and (record.beforeTracking or record.source == "before-tracking") then
        joinedDate = "Before tracking"
    elseif type(record) == "table" and type(record.time) == "number" then
        local approximate = record.approximate or record.source == "first-seen" or record.source == "seen"
        joinedDate = formatDate(record.time) .. (approximate and " (approx.)" or "")
    end
    local lastOnline = tile("lastOnline", "Last online", seen, PlayerDetailViewModel.UNKNOWN)
    lastOnline.hint = "Last online: " .. (seenDate or PlayerDetailViewModel.UNKNOWN)
        .. "\nJoined guild: " .. joinedDate
    -- Discord: the alias, else the Discord ID, verified or not; the details
    -- on hover.
    local discord = tile("discord", "Discord", panel.discordAlias or panel.discord, PlayerDetailViewModel.NOT_SET)
    local verification = ask(inputs.discord, playerId) or {}
    discord.verified = verification.verified == true
    panel.discordLocked = verification.locked == true
    discord.hint = PlayerDetailViewModel.DiscordHint(panel, verification, function(key)
        local character = key and partition:GetCharacter(key)
        local name = character and character.name or key
        return name and inputs.normalizer and inputs.normalizer:Display(name) or name
    end, formatDate)
    local tiles = {
        discord,
        tile("grouped", "Grouped", count > 0 and (count .. (count == 1 and " time" or " times")) or nil,
            PlayerDetailViewModel.NEVER),
        lastGrouped,
        lastOnline,
    }

    -- The Characters tab: in-guild characters, main first (as the old
    -- panel lists them). With linked guilds, those that left one too,
    -- greyed, and the lot grouped by guild.
    local fellowship = inputs.fellowship
    -- After an unlink leaves our guild alone, a player's characters in the
    -- guild it left still show, under Not in a linked guild.
    if fellowship == nil then
        local ours, apart
        for index = 1, #panel.rows do
            local row = panel.rows[index]
            if row.kind == "character" and row.inGuild then
                ours = ours or partition:GuildOf(row.key)
            elseif row.kind == "character" and (partition:GetCharacter(row.key) or {}).departed == nil then
                apart = true
            end
        end
        -- A player with no character left here is still shown in ours.
        ours = ours or partition.guild
        if ours ~= nil and apart then
            fellowship = { guilds = { ours }, tags = {}, alone = true }
        end
    end
    local linked = {}
    for index = 1, fellowship and #fellowship.guilds or 0 do
        linked[fellowship.guilds[index]] = true
    end
    local characters = {}
    for index = 1, #panel.rows do
        local row = panel.rows[index]
        if row.kind == "character" and (row.inGuild or fellowship ~= nil) then
            local character = partition:GetCharacter(row.key) or {}
            local token = (members[row.key] or {}).classToken or character.class
            local entry = {
                key = row.key,
                name = row.name,
                color = row.color,
                level = row.level,
                race = ask(inputs.raceOf, row.key),
                classToken = token,
                className = ask(inputs.className, token),
                isMain = row.isMain,
                status = row.status,
                roles = row.roles,
                online = (members[row.key] or {}).online == true,
                note = (members[row.key] or {}).note,
                roleToggles = panel.isSelf
                    and (row.key == inputs.selfKey or row.inGuild and partition:IsOwnCharacter(row.key))
                    and roleToggles(inputs.roleCatalog, partition, row.key, token) or nil,
            }
            local guild = partition:GuildOf(row.key)
            if not row.inGuild and character.departed ~= nil then
                entry.greyed, entry.online, entry.note = true, false, nil
                entry.status = "Left " .. tostring(guild) .. " on " .. formatDate(character.departed)
            elseif not row.inGuild or (fellowship ~= nil and not linked[guild]) then
                -- In a guild that's no longer linked.
                entry.greyed, entry.online, entry.note = true, false, nil
                entry.status = "In " .. tostring(guild)
            end
            table.insert(characters, entry)
        end
    end
    local groups, guildRanks
    if fellowship ~= nil then
        groups, guildRanks = {}, {}
        local guildIndex
        for guildIndex = 1, #fellowship.guilds do
            local guild = fellowship.guilds[guildIndex]
            local group = { guild = guild, characters = {} }
            local best, bestName
            for index = 1, #characters do
                local entry = characters[index]
                if not entry.greyed and partition:GuildOf(entry.key) == guild then
                    table.insert(group.characters, entry)
                    local rankIndex = (members[entry.key] or {}).rankIndex
                        or (partition:GetCharacter(entry.key) or {}).rank
                    if type(rankIndex) == "number" and (best == nil or rankIndex < best) then
                        best = rankIndex
                        bestName = (members[entry.key] or {}).rankName or ("Rank " .. rankIndex)
                    end
                end
            end
            if group.characters[1] ~= nil then
                group.label = guild .. (bestName and (DOT .. bestName) or "")
                table.insert(groups, group)
                if bestName ~= nil then
                    table.insert(guildRanks, bestName .. " in " .. (fellowship.tags[guild] or guild))
                end
            end
        end
        local gone = { label = PlayerDetailViewModel.NOT_LINKED, characters = {} }
        for index = 1, #characters do
            if characters[index].greyed then
                table.insert(gone.characters, characters[index])
            end
        end
        if gone.characters[1] ~= nil then
            table.insert(groups, gone)
        end
        guildRanks = guildRanks[1] ~= nil and not fellowship.alone and table.concat(guildRanks, DOT) or nil
    end

    -- The Grouped tab: the parties holding any of this player's
    -- characters, newest first, a page at a time. Your own player has
    -- every party: the history leaves your characters out (GroupHistory).
    local own = {}
    for index = 1, #keys do
        own[keys[index]] = true
    end
    local together = {}
    local entries = ask(inputs.history)
    for index = 1, type(entries) == "table" and #entries or 0 do
        local entry = entries[index]
        local characterIndex
        if panel.isSelf and type(entry) == "table" then
            table.insert(together, entry)
        end
        for characterIndex = 1, panel.isSelf and 0 or #(entry.characters or {}) do
            if own[entry.characters[characterIndex]] then
                table.insert(together, entry)
                break
            end
        end
    end
    local history = addon.LfgHistoryView.Create()
    if type(inputs.groupedShown) == "number" and inputs.groupedShown > 0 then
        history.shown = inputs.groupedShown
    end
    local grouped = history:Page(together, function(key)
        return ask(inputs.historyMember, key)
    end, function(key)
        return ask(inputs.tierOf, key)
    end)
    for index = 1, #grouped.parties do
        local partyMembers = grouped.parties[index].members
        local memberIndex
        for memberIndex = 1, #partyMembers do
            partyMembers[memberIndex].theirs = own[partyMembers[memberIndex].key] == true
        end
    end
    grouped.empty = panel.isSelf and PlayerDetailViewModel.NEVER_GROUPED_SELF
        or PlayerDetailViewModel.NeverGrouped(alias or panel.mainName)

    return {
        playerId = playerId,
        panel = panel,
        isSelf = panel.isSelf,
        characters = characters,
        characterGroups = groups,
        suggested = panel.isSelf and suggestedOwn(inputs, partition, members, playerId) or nil,
        waiting = panel.isSelf and waitingRequests(inputs, partition) or nil,
        bioRows = panel.bioRows,
        logRows = panel.logRows,
        guildLog = ask(inputs.guildLog, playerId),
        grouped = grouped,
        rank = ask(inputs.rankChecklist, playerId),
        header = {
            name = alias or panel.mainName,
            alias = alias,
            mainName = panel.mainName,
            color = ask(inputs.classColor, classToken),
            level = level,
            race = race,
            className = className,
            rank = rank,
            -- Linked guilds: "Disciple in AG · Member in Hall".
            guildRanks = guildRanks,
            facts = factsText(level, race, className, guildRanks or rank),
            -- Officers, linked guilds: the placement rule the player breaks
            -- ("3 alts in Asgard's Guild; Disciple allows 1. An officer
            -- picks which one moves."), or nil.
            flag = ask(inputs.placementLine, playerId),
            badge = badge,
            online = onlineKey ~= nil,
            left = left,
            status = status,
            -- The user's own change, not saved to the guild yet.
            waiting = (partition:GetPlayer(playerId) or {}).waiting ~= nil and addon.RosterViewModel.WAITING_TEXT
                or nil,
            target = target,
            key = (partition:IsInGuild(mainKey) and mainKey) or inGuild[1] or mainKey,
            isFriend = isFriend,
            full = full,
            canToggle = isFriend or not full,
        },
        tiles = tiles,
    }
end
