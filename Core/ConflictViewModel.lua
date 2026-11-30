local _, addon = ...

-- Builds the rows of the conflict review panel: guild notes that disagree
-- with something set by hand, from before the guild moved onto guild sync
-- v2's cards (on cards, notes are requests and never conflict; see
-- NoteInbox). Pure: the caller passes the partition, live roster facts (the
-- note text is read live and never stored), and a NameNormalizer for
-- display names.
local ConflictViewModel = {}
addon.ConflictViewModel = ConflictViewModel

local PROBLEMS = {
    ["self reference"] = "Note names the character itself as main",
}

local SOURCES = {
    note = "From a note",
    manual = "Set by hand",
    roster = "From the roster",
    sync = "From guild sync",
}

-- The queue entries to show: notes that disagree with something
-- submitted. Entries of kinds an earlier build queued (members'
-- suggestions among them) are left out.
local function shownEntries(partition)
    local entries = {}
    local conflicts = partition:GetConflicts() or {}
    local index
    for index = 1, #conflicts do
        local entry = conflicts[index]
        if type(entry) == "table" and entry.from == nil and addon.ReconcileEngine.CONFLICT_KINDS[entry.kind] == true then
            table.insert(entries, entry)
        end
    end
    return entries
end

local function displayName(inputs, key)
    local live = inputs.members[key]
    local character = inputs.partition:GetCharacter(key)
    local raw = (live and live.name) or (character and character.name)
    return inputs.normalizer:Display(raw) or key
end

-- What the database says now about the character's player.
local function currentText(inputs, key, kind)
    local character = inputs.partition:GetCharacter(key)
    local player = character and inputs.partition:GetPlayer(character.player)
    if player == nil then
        return "Not organized yet"
    end
    if kind == "alias" then
        return player.alias and ("Alias \"" .. player.alias .. "\"") or "No alias"
    end
    if player.main == key then
        local count = #inputs.partition:CharactersOf(character.player)
        if count > 1 then
            return "Main, with " .. (count - 1) .. (count == 2 and " alt" or " alts")
        end
        return "Own player"
    end
    return "Alt of " .. displayName(inputs, player.main)
end

local function sourceText(inputs, key, kind)
    local character = inputs.partition:GetCharacter(key)
    if character == nil then
        return ""
    end
    local source = character.source
    if kind == "alias" then
        local player = inputs.partition:GetPlayer(character.player)
        source = player and player.aliasSource
    end
    return SOURCES[source] or ""
end

-- How many note conflicts need a decision (for the Conflicts button and the
-- minimap tooltip).
function ConflictViewModel.CountQueue(partition)
    return #shownEntries(partition)
end

-- The one wrapped column of a note conflict: the live note, what it
-- suggests, and the current state, one per line.
local function detailsText(row)
    return "Note: " .. (row.note or "(not in the roster)") ..
        "\nSuggests: " .. tostring(row.suggests) ..
        "\nCurrently: " .. tostring(row.current)
end

-- inputs: partition, members (live roster facts by key), normalizer.
-- Returns one row per note conflict:
--   { section = "notes", character, kind, name, details, note, suggests,
--     current, source, canAccept }
-- `details` is the one wrapped column: the live note, what it suggests, and
-- the current state. `note` is the live public note, or nil when the
-- character isn't in the current roster.
function ConflictViewModel.Build(inputs)
    inputs.members = inputs.members or {}
    local rows = {}
    local conflicts = shownEntries(inputs.partition)
    local index
    for index = 1, #conflicts do
        local conflict = conflicts[index]
        local key = conflict.character
        local suggests
        if conflict.kind == "main" and conflict.suggestion then
            suggests = "Alt of " .. displayName(inputs, conflict.suggestion.main)
        elseif conflict.kind == "alias" and conflict.suggestion then
            suggests = "Alias \"" .. conflict.suggestion.alias .. "\""
        else
            suggests = PROBLEMS[conflict.kind] or conflict.kind
        end
        local live = inputs.members[key]
        local row = {
            section = "notes",
            character = key,
            kind = conflict.kind,
            name = displayName(inputs, key),
            note = live and live.note or nil,
            suggests = suggests,
            current = currentText(inputs, key, conflict.kind),
            source = sourceText(inputs, key, conflict.kind),
            canAccept = addon.PlayerService.ACCEPTABLE[conflict.kind] == true
                and type(conflict.suggestion) == "table",
        }
        row.details = detailsText(row)
        table.insert(rows, row)
    end
    return rows
end

-- How many rows still need a decision here.
function ConflictViewModel.CountToReview(rows)
    return #rows
end
