local _, addon = ...

-- Builds Rank management's Requirements tab (the requirements editor).
-- Pure: the caller passes the requirements (RankRequirements) and the
-- game's rank names.
local PromotionsViewModel = {
    NONE_ANYWHERE = "No rank has promotion requirements yet. Pick a rank and add the first item.",
    NONE_HERE = "This rank has no requirements.",
    NO_CUSTOM = "No custom requirements at this rank.",
    NO_RANKS = "The guild's ranks aren't known yet.",
    -- Linked guilds: each has its own ranks and requirements.
    IN_GUILD = "Checked on the player's highest character in this guild",
    -- The guild rank check's rank picker, before that guild's ranks are
    -- known (its add-on users haven't shared them yet).
    RANKS_UNKNOWN = "Ranks unknown",
}

-- Linked guilds: the guild the guild rank check names by default: the
-- home guild, else the first linked guild other than `guild`.
function PromotionsViewModel.DefaultGuild(guilds, home, guild)
    if home ~= nil then
        return home
    end
    local index
    for index = 1, #(guilds or {}) do
        if guilds[index] ~= guild then
            return guilds[index]
        end
    end
    return guild
end

-- The guild rank check's label: "Disciple in Asgard's Guild".
function PromotionsViewModel.GuildRankLabel(names, n, guild)
    return tostring((names or {})[n + 1] or ("Rank " .. n)) .. " in " .. tostring(guild)
end
addon.PromotionsViewModel = PromotionsViewModel

-- The ranks an officer can give requirements: every rank but the guild
-- master's (index 0), which has no rank above it. `rankNames` is the
-- game's list, the guild master's first.
function PromotionsViewModel.EditableRanks(rankNames)
    local ranks = {}
    local index
    for index = 2, #(rankNames or {}) do
        table.insert(ranks, index - 1)
    end
    return ranks
end

-- The rank to show: `rank` when it can be edited, else the lowest rank
-- that has requirements, else the lowest rank of all (the newest members').
function PromotionsViewModel.PickRank(rank, requirements, rankNames)
    local ranks = PromotionsViewModel.EditableRanks(rankNames)
    local index
    for index = 1, #ranks do
        if ranks[index] == rank then
            return rank
        end
    end
    local withItems = requirements:Ranks()
    for index = #withItems, 1, -1 do
        if withItems[index] >= 1 and withItems[index] <= #ranks then
            return withItems[index]
        end
    end
    return ranks[#ranks]
end

-- Rank management's Requirements tab: each rank that can have requirements,
-- named by the rank promoted to, the newest members' first:
--   { { rank (the rank the requirements are on), text ("→ Member"), count
--       (how many requirements), countText ("3 requirements") } }
function PromotionsViewModel.RankList(requirements, rankNames)
    local names = rankNames or {}
    local ranks = PromotionsViewModel.EditableRanks(names)
    local list = {}
    local index
    for index = #ranks, 1, -1 do
        local rank = ranks[index]
        local count = #requirements:Items(rank)
        table.insert(list, {
            rank = rank,
            text = "→ " .. tostring(names[rank] or ("Rank " .. (rank - 1))),
            count = count,
            countText = count == 0 and "None" or (count .. (count == 1 and " requirement" or " requirements")),
        })
    end
    return list
end

-- The guild rank check's editor line (see Editor) for the item `held`,
-- or for a new one: the default guild, at its lowest rank.
function PromotionsViewModel.GuildRankLine(inputs, held)
    local Requirements = addon.RankRequirements
    local guild = held and held.inGuild or PromotionsViewModel.DefaultGuild(inputs.guilds, inputs.home, inputs.guild)
    local names = inputs.rankNamesIn and inputs.rankNamesIn(guild) or {}
    local ranks = {}
    local index
    for index = 1, math.min(#names, Requirements.MAX_RANK + 1) do
        table.insert(ranks, { rank = index - 1, text = names[index] })
    end
    local n = held and held.n or (ranks[1] and ranks[#ranks].rank or nil)
    local rankText = PromotionsViewModel.RANKS_UNKNOWN
    if n ~= nil and (names[n + 1] ~= nil or held ~= nil) then
        rankText = names[n + 1] or ("Rank " .. n)
    end
    return {
        kind = Requirements.KIND_GUILD_RANK,
        text = Requirements.KINDS[Requirements.KIND_GUILD_RANK],
        enabled = held ~= nil,
        id = held and held.id or nil,
        n = n,
        inGuild = guild,
        guilds = inputs.guilds,
        ranks = ranks,
        rankText = rankText,
        label = n ~= nil and PromotionsViewModel.GuildRankLabel(names, n, guild) or nil,
    }
end

-- An item's kind in words, with its number: "Days at rank: 14".
function PromotionsViewModel.KindText(item)
    local text = addon.RankRequirements.KINDS[item.kind] or tostring(item.kind)
    if item.n ~= nil and addon.RankRequirements.HasNumber(item.kind) then
        text = text .. ": " .. item.n
    end
    return text
end

-- inputs: requirements, rank (the one the officer picked, or nil),
-- rankNames (the game's rank names, the guild master's first), guild
-- (the linked guild they're for, nil while only one is linked); with
-- linked guilds also guilds (their names), home (the home guild, or nil)
-- and rankNamesIn(guild) -> that guild's rank names.
-- Returns { rank, rankText, nextText, mismatch, items, automated, empty }:
--   rank      the rank shown (nil when no rank can be edited)
--   rankText  "Veteran (rank 3)"
--   nextText  "Promotes to Officer", "... in Iron Vanguard" with a guild
--   guildText IN_GUILD with a guild, else nil
--   mismatch  a warning when the rank was set up under another name, or nil
--   items     the custom (checkbox) items in order:
--             { id, label, needsNote, kindText, canUp, canDown }
--   automated one line per automated check, in AUTOMATED_ORDER:
--             { kind, text, enabled, id?, n?, numberText? }, `numberText`
--             what `n` is called ("Days"), nil for a check without one.
--             The guild rank check, only with linked guilds, has instead
--             { inGuild, guilds, ranks ({ { rank, text } } of inGuild's
--             ranks), rankText, label } and no numberText
--   empty     what to say instead of custom items, or nil
--   matchAlts whether the rank's "Alts should match this rank" box is
--             ticked (nil for the guild master's rank, which has none)
--   snoozeDays how many days Not ready snoozes for at the rank (nil for
--             the guild master's rank, likewise)
function PromotionsViewModel.Editor(inputs)
    local requirements, names = inputs.requirements, inputs.rankNames or {}
    local rank = PromotionsViewModel.PickRank(inputs.rank, requirements, names)
    if rank == nil then
        return { items = {}, automated = {}, empty = PromotionsViewModel.NO_RANKS }
    end
    local name = names[rank + 1]
    local model = {
        rank = rank,
        rankText = tostring(name) .. " (rank " .. rank .. ")",
        nextText = "Promotes to " .. tostring(names[rank]) .. (inputs.guild and (" in " .. inputs.guild) or ""),
        guildText = inputs.guild and PromotionsViewModel.IN_GUILD or nil,
        items = {},
        automated = {},
    }
    if rank >= 1 then
        model.matchAlts = requirements:MatchesAlts(rank)
        model.snoozeDays = requirements:SnoozeDays(rank)
    end
    if requirements:Mismatch(rank, name) then
        model.mismatch = "Set up when rank " .. rank .. " was called \"" .. requirements:RankName(rank) ..
            "\"; the game now calls it \"" .. tostring(name) .. "\". Check these still belong here."
    end
    local Requirements = addon.RankRequirements
    local items = requirements:Items(rank)
    local custom = {}
    local index
    for index = 1, #items do
        if not Requirements.IsAutomated(items[index].kind) then
            table.insert(custom, items[index])
        end
    end
    for index = 1, #custom do
        table.insert(model.items, {
            id = custom[index].id,
            label = custom[index].label,
            needsNote = custom[index].kind == Requirements.KIND_CHECK_NOTE,
            kindText = PromotionsViewModel.KindText(custom[index]),
            canUp = index > 1,
            canDown = index < #custom,
        })
    end
    for index = 1, #Requirements.AUTOMATED_ORDER do
        local kind = Requirements.AUTOMATED_ORDER[index]
        local held = requirements:ItemOfKind(rank, kind)
        if kind == Requirements.KIND_GUILD_RANK then
            -- Once saved, it stays to be turned off after an unlink.
            if inputs.guilds ~= nil or held ~= nil then
                table.insert(model.automated, PromotionsViewModel.GuildRankLine(inputs, held))
            end
        else
            table.insert(model.automated, {
                kind = kind,
                text = Requirements.KINDS[kind],
                enabled = held ~= nil,
                id = held and held.id or nil,
                n = held and Requirements.HasNumber(kind) and held.n or nil,
                numberText = Requirements.AUTOMATED[kind].number,
            })
        end
    end
    if items[1] == nil then
        model.empty = requirements:Ranks()[1] == nil and PromotionsViewModel.NONE_ANYWHERE
            or PromotionsViewModel.NONE_HERE
    elseif custom[1] == nil then
        model.empty = PromotionsViewModel.NO_CUSTOM
    end
    return model
end
