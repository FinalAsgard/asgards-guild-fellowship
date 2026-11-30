local _, addon = ...

-- Officers' settings records (rank requirements, and the like) as cards
-- (CardStore): a record's fields, except its stamp, packed into a card's
-- value, and the stamp carried by the card itself:
--   record { field = value, ..., at, by }  <->  card { v = packed, t = at, a = by }
-- Each field keeps its type (text, number or true/false), so a record
-- comes back exactly as it went. Fields come in name order, so the same
-- record always packs the same way.
--
-- Pure: works on tables and text.
local SettingCards = {}
addon.SettingCards = SettingCards

local FIELD = "\30"
local VALUE = "\31"

-- `record` packed into a card value: every field but `at` and `by`.
function SettingCards.Pack(record)
    local names = {}
    local name
    for name in pairs(record) do
        if name ~= "at" and name ~= "by" then
            table.insert(names, name)
        end
    end
    table.sort(names)
    local parts = {}
    local index
    for index = 1, #names do
        name = names[index]
        local value = record[name]
        local kind = type(value)
        local text
        if kind == "number" then
            text = "n" .. tostring(value)
        elseif kind == "boolean" then
            text = value and "b1" or "b0"
        elseif kind == "string" then
            text = "s" .. value
        end
        if text ~= nil then
            table.insert(parts, name .. VALUE .. text)
        end
    end
    return table.concat(parts, FIELD)
end

-- The record a card value (Pack) holds, or nil when it can't be read.
function SettingCards.Unpack(value)
    if type(value) ~= "string" then
        return nil
    end
    local record = {}
    if value == "" then
        return record
    end
    local part
    for part in string.gmatch(value .. FIELD, "(.-)" .. FIELD) do
        local name, kind, text = string.match(part, "^([^" .. VALUE .. "]+)" .. VALUE .. "(%a)(.*)$")
        if name == nil then
            return nil
        end
        if kind == "n" then
            record[name] = tonumber(text)
            if record[name] == nil then
                return nil
            end
        elseif kind == "b" then
            record[name] = text == "1"
        elseif kind == "s" then
            record[name] = text
        else
            return nil
        end
    end
    return record
end

-- The card of kind `kind` for `record`, about `subject`.
function SettingCards.ToCard(kind, subject, record)
    return { k = kind, s = subject, v = SettingCards.Pack(record), t = record.at, a = record.by, g = record.at }
end

-- The record a card holds, stamped with its value time and first author
-- (an adopted card keeps the author who set it), or nil.
function SettingCards.FromCard(card)
    local record = SettingCards.Unpack(card.v)
    if record == nil then
        return nil
    end
    record.at, record.by = card.t, addon.CardStore.FirstAuthor(card)
    return record
end
