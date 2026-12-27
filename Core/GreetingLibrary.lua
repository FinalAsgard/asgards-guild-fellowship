local _, addon = ...

-- The user's greetings, by category, kept in Guild Greet's saved state
-- (FellowshipStore:GetGreetState). Every category starts with the starter
-- greetings the first time it's used. Picking a greeting never repeats the
-- one used last in that category when there is another to choose, and the
-- last one used is saved so that holds across sessions.
--
-- Greetings may use {name}, {main}, {mainFirst}, {mainLast}, {character},
-- {characterFirst}, {characterLast}, {class} and {mainClass}, in any case (GuildGreet:Names says
-- what each holds). Anything else in braces is left as written.
local GreetingLibrary = {
    -- One guild chat message holds at most this many characters.
    MAX_LENGTH = 255,
    STARTERS = {
        join = {
            "Welcome to the guild, {name}!",
            "Welcome aboard, {name}! Glad to have you.",
            "Hey {name}, welcome! Shout if you need anything.",
        },
        login = {
            "Hey {name}!",
            "Hi {name}, good to see you!",
            "Hello, {name}!",
        },
        welcomeBack = {
            "Welcome back, {name}!",
            "WB {name}!",
            "Look who's back, {name}!",
        },
        friends = {
            "There you are, {name}!",
            "{name}! Good to see you, friend!",
            "Hey {name}, ready for another run?",
        },
    },
    -- Starters that were replaced, and what replaces them in saved
    -- greetings that still have the old wording.
    RETIRED = {
        ["Evening, {name}!"] = "Hello, {name}!",
    },
    -- The categories in the order the Greetings window and the settings
    -- panel list them, with the panel's on/off label for each, and the
    -- switch's label beside them on the new window's Greetings page.
    -- whenMinutes (a format given the minutes and "minute"/"minutes") is
    -- the "when" line once the minutes are known. empty is what the page
    -- says while the category has no greetings, and lastOne marks one
    -- whose last greeting's delete warns that it will stop prompting. off
    -- is the note while it's switched off, when it differs from the
    -- page's usual one.
    --
    -- Friends isn't an occasion: a starred friend's login or welcome back
    -- picks its words from it (GuildGreet.GreetingsCategory), so its
    -- switch only changes the words, and without it they get the usual
    -- ones.
    CATEGORIES = {
        { id = "join", label = "Join", when = "Someone joins the guild.",
            toggle = "Prompt when someone joins the guild", switch = "Prompt me", lastOne = true,
            empty = "No Join greetings yet. You won't get join prompts until you add one." },
        { id = "login", label = "Login", when = "Someone's first login you see this session.",
            toggle = "Prompt for first logins", switch = "Prompt me", lastOne = true,
            empty = "No Login greetings yet. You won't get login prompts until you add one." },
        { id = "welcomeBack", label = "Welcome back", when = "Someone you saw log off comes back after a break.",
            whenMinutes = "Someone you saw log off comes back after more than %d %s away.",
            toggle = "Prompt for welcome backs", switch = "Prompt me", lastOne = true,
            empty = "No Welcome back greetings yet. You won't get welcome back prompts until you add one." },
        { id = "friends", label = "Friends", when = "A starred friend logs in or comes back.",
            toggle = "Use friend greetings for starred friends", switch = "Use for friends",
            empty = "No Friends greetings yet. Friends get your Login and Welcome back greetings until you add one.",
            off = "Switched off: friends get your Login and Welcome back greetings. These are kept, but not used." },
    },
    -- Every placeholder and what it's filled with. Case doesn't matter.
    PLACEHOLDERS = {
        { "{name}", "their alias, else their main's name" },
        { "{main}", "their main's name, even when they have an alias" },
        { "{mainFirst}", "the first part of their main's name" },
        { "{mainLast}", "the last part of their main's name" },
        { "{character}", "the character that logged in" },
        { "{characterFirst}", "the first part of that character's name" },
        { "{characterLast}", "the last part of that character's name" },
        { "{class}", "the class of the character that logged in, else adventurer" },
        { "{mainClass}", "the class of their main, else adventurer" },
    },
    -- The placeholders (lowercase) that are always filled, and what an
    -- unknown class becomes.
    CLASS_KEYS = { class = true, mainclass = true },
    FALLBACK_CLASS = "adventurer",
    -- The Greetings page's Insert chips, and the rarer ones under More.
    CHIPS = { "{name}", "{main}", "{character}", "{class}" },
    MORE = { "{mainFirst}", "{mainLast}", "{characterFirst}", "{characterLast}", "{mainClass}" },
    MORE_NOTE = "The first and last parts differ only on WoW Forever's two-part names.",
}
addon.GreetingLibrary = GreetingLibrary

local Library = {}
Library.__index = Library

-- What `placeholder` (as PLACEHOLDERS writes it) is filled with, or nil.
function GreetingLibrary.Fills(placeholder)
    local index
    for index = 1, #GreetingLibrary.PLACEHOLDERS do
        if GreetingLibrary.PLACEHOLDERS[index][1] == placeholder then
            return GreetingLibrary.PLACEHOLDERS[index][2]
        end
    end
    return nil
end

-- The placeholders in two groups, each a list of { text, fills }: the
-- chips, and the rarer ones offered under More.
function GreetingLibrary.PlaceholderGroups()
    local function group(list)
        local result = {}
        local index
        for index = 1, #list do
            result[index] = { text = list[index], fills = GreetingLibrary.Fills(list[index]) }
        end
        return result
    end
    return { chips = group(GreetingLibrary.CHIPS), more = group(GreetingLibrary.MORE) }
end

local function copy(list)
    local result = {}
    local index
    for index = 1, #list do
        result[index] = list[index]
    end
    return result
end

-- `state` is Guild Greet's saved state, or nil when saved data is
-- unavailable (then there are no greetings). `random(low, high)` picks a
-- whole number.
function GreetingLibrary.Create(state, random)
    return setmetatable({
        state = state,
        random = random or function(low)
            return low
        end,
    }, Library)
end

-- The first `limit` bytes of `text`, backed off to the start of a whole
-- character so a name with letters like é is never cut mid-letter.
local function cut(text, limit)
    if #text <= limit then
        return text
    end
    local length = limit
    -- Bytes 0x80-0xBF continue a character started earlier.
    while length > 0 do
        local nextByte = string.byte(text, length + 1)
        if nextByte < 0x80 or nextByte >= 0xC0 then
            break
        end
        length = length - 1
    end
    return string.sub(text, 1, length)
end

-- Trimmed, with line breaks folded to spaces. Nil when nothing is left.
local function tidy(text)
    if type(text) ~= "string" then
        return nil
    end
    text = string.gsub(text, "[\r\n]+", " ")
    text = string.gsub(text, "^%s+", "")
    text = string.gsub(text, "%s+$", "")
    if text == "" then
        return nil
    end
    return text
end

-- A greeting as it would be saved: trimmed, with line breaks folded to
-- spaces. Nil when nothing is left.
function GreetingLibrary.Tidy(text)
    return tidy(text)
end

-- A greeting cleaned for chat: trimmed, with line breaks folded to spaces,
-- and cut to one message. Nil when nothing is left.
function GreetingLibrary.Clean(text)
    text = tidy(text)
    return text and cut(text, GreetingLibrary.MAX_LENGTH)
end

-- A greeting the user typed, tidied the same way. Returns nil and the reason
-- when it's empty or won't fit in one chat message; a long greeting is
-- refused rather than cut, so nothing is silently lost.
function GreetingLibrary.Check(text)
    local tidied = tidy(text)
    if tidied == nil then
        return nil, "it's empty"
    end
    if #tidied > GreetingLibrary.MAX_LENGTH then
        return nil, "it's longer than one guild chat message (" .. GreetingLibrary.MAX_LENGTH .. " characters)"
    end
    return tidied
end

-- Fills in `text`'s placeholders from `names`, keyed in lowercase (see
-- GuildGreet:Names), at any length. Placeholders ignore case, so
-- {MainLast} and {mainlast} are the same.
--
-- {class} and {mainClass} are always filled: a class that isn't known
-- (nil or empty) becomes "adventurer", capitalized when it starts the
-- text or follows . ! or ? and whitespace. A known class name is used as
-- given.
function GreetingLibrary.Fill(text, names)
    names = names or {}
    local pieces = {}
    local written = ""
    local cursor = 1
    while cursor <= #text do
        local first, last, placeholder = string.find(text, "{(%a+)}", cursor)
        if first == nil then
            break
        end
        local key = string.lower(placeholder)
        local value = names[key]
        local replacement
        if GreetingLibrary.CLASS_KEYS[key] then
            if type(value) == "string" and value ~= "" then
                replacement = value
            else
                replacement = GreetingLibrary.FALLBACK_CLASS
                local before = written .. string.sub(text, cursor, first - 1)
                local trimmed = string.gsub(before, "%s+$", "")
                if trimmed == "" or (trimmed ~= before and string.find(trimmed, "[%.!%?]$")) then
                    replacement = string.upper(string.sub(replacement, 1, 1)) .. string.sub(replacement, 2)
                end
            end
        elseif type(value) == "string" then
            replacement = value
        end
        local piece = string.sub(text, cursor, first - 1) .. (replacement or string.sub(text, first, last))
        table.insert(pieces, piece)
        written = written .. piece
        cursor = last + 1
    end
    table.insert(pieces, string.sub(text, cursor))
    return table.concat(pieces)
end

-- Deletes what's saved for the retired Long absence category in Guild
-- Greet's saved state `state`: its greetings, last-used greeting and on/off
-- switch. Run at every load; once they're gone it changes nothing. A
-- deliberate exception to keeping saved data: the category no longer
-- exists. True when something was deleted.
function GreetingLibrary.RemoveLongAbsence(state)
    if type(state) ~= "table" then
        return false
    end
    local removed = false
    local field
    for _, field in ipairs({ "greetings", "lastUsed", "categories" }) do
        local entries = state[field]
        if type(entries) == "table" and entries.longAbsence ~= nil then
            entries.longAbsence = nil
            removed = true
        end
    end
    return removed
end

-- Fills in a greeting's placeholders (Fill), cut to one chat message.
function GreetingLibrary.Render(text, names)
    return cut(GreetingLibrary.Fill(text, names), GreetingLibrary.MAX_LENGTH)
end

-- The saved greetings table, created (with the starters) on first use. Nil
-- when saved data is unavailable or the stored value is unusable.
function Library:stored()
    if type(self.state) ~= "table" then
        return nil
    end
    if self.state.greetings == nil then
        local greetings = {}
        local category, starters
        for category, starters in pairs(GreetingLibrary.STARTERS) do
            greetings[category] = copy(starters)
        end
        self.state.greetings = greetings
    end
    if type(self.state.greetings) ~= "table" then
        return nil
    end
    return self.state.greetings
end

-- A category's greetings, cleaned. Empty when there are none, or the
-- category or its saved list is unusable.
function Library:Greetings(category)
    local greetings = self:stored()
    local starters = GreetingLibrary.STARTERS[category]
    if greetings == nil or starters == nil then
        return {}
    end
    if greetings[category] == nil then
        greetings[category] = copy(starters)
    end
    local saved = greetings[category]
    if type(saved) ~= "table" then
        return {}
    end
    local result = {}
    local index
    for index = 1, #saved do
        if GreetingLibrary.RETIRED[saved[index]] ~= nil then
            saved[index] = GreetingLibrary.RETIRED[saved[index]]
        end
        local cleaned = GreetingLibrary.Clean(saved[index])
        if cleaned ~= nil then
            table.insert(result, cleaned)
        end
    end
    return result
end

-- Picks a greeting from `category` at random, never the one used last time
-- when there's another. Returns the greeting (placeholders unfilled), or nil
-- when the category has none.
function Library:Pick(category)
    local greetings = self:Greetings(category)
    if #greetings == 0 then
        return nil
    end
    local lastUsed = self.state.lastUsed
    if type(lastUsed) ~= "table" then
        lastUsed = nil
    end
    local choices = greetings
    if #greetings > 1 and lastUsed ~= nil then
        choices = {}
        local index
        for index = 1, #greetings do
            if greetings[index] ~= lastUsed[category] then
                table.insert(choices, greetings[index])
            end
        end
        if #choices == 0 then
            choices = greetings
        end
    end
    local ok, chosen = pcall(self.random, 1, #choices)
    if not ok or type(chosen) ~= "number" or choices[chosen] == nil then
        chosen = 1
    end
    local greeting = choices[chosen]
    if self.state.lastUsed == nil then
        self.state.lastUsed = {}
        lastUsed = self.state.lastUsed
    end
    if lastUsed ~= nil then
        lastUsed[category] = greeting
    end
    return greeting
end

-- The category's saved list, rewritten as Greetings(category) shows it so
-- positions match what the user sees. Nil and the reason when it can't be
-- edited; an unusable saved list is left alone.
function Library:editable(category)
    if GreetingLibrary.STARTERS[category] == nil then
        return nil, "there is no such category"
    end
    local greetings = self:stored()
    if greetings == nil then
        return nil, "saved data is unavailable"
    end
    local cleaned = self:Greetings(category)
    if type(greetings[category]) ~= "table" then
        return nil, "the saved greetings are unreadable"
    end
    greetings[category] = cleaned
    return cleaned
end

-- Adds a greeting to the end of `category`. Returns its position, or nil and
-- the reason.
function Library:Add(category, text)
    local list, reason = self:editable(category)
    if list == nil then
        return nil, reason
    end
    local greeting
    greeting, reason = GreetingLibrary.Check(text)
    if greeting == nil then
        return nil, reason
    end
    table.insert(list, greeting)
    return #list
end

-- Replaces the greeting at `index` in `category`. Returns true, or nil and
-- the reason.
function Library:Edit(category, index, text)
    local list, reason = self:editable(category)
    if list == nil then
        return nil, reason
    end
    if list[index] == nil then
        return nil, "that greeting is gone"
    end
    local greeting
    greeting, reason = GreetingLibrary.Check(text)
    if greeting == nil then
        return nil, reason
    end
    list[index] = greeting
    return true
end

-- Deletes the greeting at `index` in `category`. A category may be left
-- empty: it then shows no prompts. Returns true, or nil and the reason.
function Library:Remove(category, index)
    local list, reason = self:editable(category)
    if list == nil then
        return nil, reason
    end
    if list[index] == nil then
        return nil, "that greeting is gone"
    end
    table.remove(list, index)
    return true
end
