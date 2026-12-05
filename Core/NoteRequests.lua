local _, addon = ...

-- Reads the requests in one public guild note, and gives the note back with
-- given requests taken out. A guild note is a second door for members'
-- requests (see RequestEngine): the add-on never writes notes, so an
-- officer clears a handled one by hand.
--
-- Keywords, in any case, each starting the note or following a character
-- that can't be part of a word ("Domain:" isn't `Main:`):
--   Alias: <text>       the player's alias, to the end of the line or the
--                       next keyword ("Alias:" alone clears it)
--   Discord: <alias>    the player's Discord alias, to the end of the line
--                       or the next keyword ("Discord:" alone clears it)
--   DiscordId: <id>     a Discord ID, which only officers set (read, to
--                       answer it); `Discord ID:` and `Discord Id:` too
--   Alt: <name>         this character is an alt of <name>; `Main:` too
--   Confirm: <name>     on the main's note: <name> really is an alt of it
-- and the old spellings, each starting the note or after a space: `>Name`
-- (Alt:), `@Alias` (one word) and `^` starting the note ("this is my
-- main"). A note can hold several, one of each kind counting (the first).
-- Names are one word, or on Forever up to two (a two-part name); only
-- names are read, never aliases.
--
-- Pure: works on text and never touches the game.
local NoteRequests = {
    KIND_ALIAS = "alias",
    KIND_DISCORD = "discord",
    KIND_DISCORD_ID = "discordId",
    KIND_ALT = "alt",
    KIND_CONFIRM = "confirm",
    -- `^`: this character is its player's main.
    KIND_SELF_MAIN = "selfMain",
}
NoteRequests.LABELS = {
    alias = NoteRequests.KIND_ALIAS,
    discord = NoteRequests.KIND_DISCORD,
    discordid = NoteRequests.KIND_DISCORD_ID,
    alt = NoteRequests.KIND_ALT,
    main = NoteRequests.KIND_ALT,
    confirm = NoteRequests.KIND_CONFIRM,
}
-- Kinds whose value is a character's name.
NoteRequests.NAME_KINDS = { [NoteRequests.KIND_ALT] = true, [NoteRequests.KIND_CONFIRM] = true }
addon.NoteRequests = NoteRequests

-- Characters that can't be part of a name.
local NAME_WORD = "^([^%s,;:!%?%(%)%[%]{}\"<>@/|%^]+)"
-- An old `@` alias: one word.
local ALIAS_WORD = "^([%w\128-\255_'%-]+)"

local function isWordByte(byte)
    return byte ~= nil and (byte >= 128 or string.match(string.char(byte), "[%w_]") ~= nil)
end

-- Every keyword and old marker in `note`, in order: { kind, first, valueAt
-- } where `first` is where it starts and `valueAt` where its value does.
local function tokens(note)
    local found = {}
    local lower = string.lower(note)
    local position = 1
    while position <= #note do
        local char = string.sub(note, position, position)
        local before = position > 1 and string.byte(note, position - 1) or nil
        local word, gap = string.match(lower, "^(%a+)(%s*):", position)
        -- "Discord ID:" is two words.
        local spaced = string.match(lower, "^(discord%s+id)%s*:", position)
        if spaced ~= nil then
            word, gap = spaced, string.match(lower, "^discord%s+id(%s*):", position)
        end
        local kind = word and (NoteRequests.LABELS[word] or (spaced and NoteRequests.KIND_DISCORD_ID))
        if kind ~= nil and not isWordByte(before) then
            local valueAt = position + #word + #gap + 1
            -- "Main: >Name" and "Alias: @Name" are one marker.
            local skip = string.match(note, "^%s*[>@]", valueAt)
            if skip ~= nil then
                valueAt = valueAt + #skip
            end
            table.insert(found, { kind = kind, first = position, valueAt = valueAt })
            position = valueAt
        elseif (char == ">" or char == "@") and (before == nil or string.match(string.char(before), "%s")) then
            table.insert(found, { kind = char == ">" and NoteRequests.KIND_ALT or NoteRequests.KIND_ALIAS,
                first = position, valueAt = position + 1, symbol = char })
            position = position + 1
        elseif char == "^" and string.match(string.sub(note, 1, position - 1), "^%s*$") then
            table.insert(found, { kind = NoteRequests.KIND_SELF_MAIN, first = position, valueAt = position + 1 })
            position = position + 1
        else
            position = position + 1
        end
    end
    return found
end

-- Up to `count` name words from `text`'s start (after spaces): the name and
-- how many bytes it took, or nil.
local function nameAt(text, count)
    local words = {}
    local used = 0
    local rest = text
    while #words < count do
        local spaces = string.match(rest, "^%s*")
        local word = string.match(string.sub(rest, #spaces + 1), NAME_WORD)
        if word == nil then
            break
        end
        local bare = string.gsub(word, "%.+$", "")
        if bare == "" then
            break
        end
        used = used + #spaces + #bare
        table.insert(words, bare)
        rest = string.sub(rest, #spaces + #bare + 1)
        -- A next word needs a space before it, on the same line.
        if string.match(rest, "^[ \t]+[^%s]") == nil then
            break
        end
    end
    if words[1] == nil then
        return nil
    end
    return table.concat(words, " "), used
end

-- The requests in `note`: a list of { kind, text, first, last } in the
-- order they appear, `first` to `last` being the bytes to take out to clear
-- it. `options.twoPartNames` reads names of up to two words (Forever).
-- The first of each kind counts; later ones are left in the note.
function NoteRequests.Parse(note, options)
    local requests = {}
    if type(note) ~= "string" or note == "" then
        return requests
    end
    options = options or {}
    local found = tokens(note)
    local seen = {}
    local index
    for index = 1, #found do
        local token = found[index]
        -- The value ends at the line's end or the next keyword.
        local stop = #note
        local lineEnd = string.find(note, "\n", token.valueAt, true)
        if lineEnd ~= nil then
            stop = lineEnd - 1
        end
        if found[index + 1] ~= nil and found[index + 1].first - 1 < stop then
            stop = found[index + 1].first - 1
        end
        local region = string.sub(note, token.valueAt, stop)
        local text, last
        if token.kind == NoteRequests.KIND_SELF_MAIN then
            text, last = "", token.valueAt - 1
        elseif NoteRequests.NAME_KINDS[token.kind] then
            local name, used = nameAt(region, options.twoPartNames and 2 or 1)
            if name ~= nil then
                text, last = name, token.valueAt + used - 1
            else
                -- Nothing readable: an empty name.
                text, last = "", token.valueAt - 1
            end
        elseif token.symbol == "@" then
            local word = string.match(region, ALIAS_WORD)
            if word ~= nil then
                text, last = word, token.valueAt + #word - 1
            end
        else
            -- Alias, Discord and Discord ID: spaces allowed.
            local trimmed = string.gsub(region, "%s+$", "")
            text, last = (string.gsub(trimmed, "^%s+", "")), token.valueAt + #trimmed - 1
        end
        if text ~= nil and not seen[token.kind] then
            seen[token.kind] = true
            table.insert(requests, { kind = token.kind, text = text, first = token.first, last = last })
        end
    end
    return requests
end

-- `note` with `requests` (from Parse) taken out, the rest left as it was
-- but for the spaces around each gap.
function NoteRequests.Without(note, requests)
    local ordered = {}
    local index
    for index = 1, #requests do
        table.insert(ordered, requests[index])
    end
    table.sort(ordered, function(a, b)
        return a.first > b.first
    end)
    local text = note
    for index = 1, #ordered do
        local request = ordered[index]
        local before = string.gsub(string.sub(text, 1, request.first - 1), "[ \t]+$", "")
        local after = string.gsub(string.sub(text, request.last + 1), "^[ \t]+", "")
        if before ~= "" and after ~= "" and not string.match(before, "\n$") and not string.match(after, "^\n") then
            text = before .. " " .. after
        else
            text = before .. after
        end
    end
    return (string.gsub(text, "^%s+", ""))
end
