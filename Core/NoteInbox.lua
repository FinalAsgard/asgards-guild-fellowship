local _, addon = ...

-- Guild notes as a second door for requests (NoteRequests, RequestEngine):
-- an officer's add-on reads every member's note, makes each new request in
-- it official the way it makes add-on requests official, and tells the
-- officer which notes to clear and what each should read after.
--
-- Each request in `key`'s note is a request by `key` about its own player:
--   Alias:    its alias          Discord:   its Discord alias
--   ^         declared its main  Alt:/Main: a link to the named main
--   DiscordId: rejected (only officers set a Discord ID)
-- An `Alt:` applies only when the named main's own note holds `Confirm:`
-- naming this very character in the same read; until then it waits, with
-- no marker. A `Confirm:` is cleared once its alt's link was handled.
--
-- Receipts (subject RequestEngine.NoteSubject) make each request apply
-- once, by any officer's add-on. Every note as it read when the official
-- roster was published gets a "skipped" receipt (Launch), so only notes
-- changed after launch are requests.
--
-- Pure: the guild's RosterCards and the live notes are passed in.
--   keyOf(name) -> the character key a name in a note names, or nil (an
--                  exact name, never an alias)
--   twoPartNames  names in notes may have two words (Forever)
-- A name in an `Alt:` or `Confirm:` that no character has may be an alias:
-- it then names the main of the one player holding that alias.
local NoteInbox = {
    -- What each kind of note request asks for (RequestEngine's whats).
    -- `Discord:` asks for the Discord alias.
    WHATS = {
        alias = "alias",
        discord = "discord",
        selfMain = "declared",
        alt = "link",
        discordId = "discord",
    },
    -- How an item of a read note stands: handled (its receipt's status),
    -- or "new" (to handle), "waiting" (an `Alt:` without its `Confirm:`),
    -- "confirmed" (a `Confirm:` whose alt was handled) or "pending" (one
    -- whose alt wasn't yet).
    NEW = "new",
    WAITING = "waiting",
    CONFIRMED = "confirmed",
    PENDING = "pending",
}
addon.NoteInbox = NoteInbox

local Inbox = {}
Inbox.__index = Inbox

function NoteInbox.Create(roster, options)
    options = options or {}
    return setmetatable({
        roster = roster,
        store = roster.store,
        partition = roster.partition,
        keyOf = options.keyOf or function(name)
            return name
        end,
        twoPartNames = options.twoPartNames == true,
    }, Inbox)
end

-- The character key `text` names: an exact name, or else the alias of one
-- player (that player's main). Nil for none, or for an alias two players
-- hold.
function Inbox:targetOf(text)
    if text == "" then
        return nil
    end
    local key = self.keyOf(text)
    if key ~= nil then
        return key
    end
    local ids = self.partition:PlayersWithAlias(text)
    local player = #ids == 1 and self.partition:GetPlayer(ids[1]) or nil
    return player and player.main or nil
end

-- The requests in `key`'s `note`, each { kind, text, first, last, what,
-- subject, value, target?, reason?, status, handled? } before receipts are
-- read (Read sets `handled` when a receipt answers it):
-- what's decided from the note alone ("unreadable" with a reason, or
-- "new").
function Inbox:requestsIn(key, note)
    local engine = addon.RequestEngine
    local items = addon.NoteRequests.Parse(note, { twoPartNames = self.twoPartNames })
    local index
    for index = 1, #items do
        local item = items[index]
        item.status = NoteInbox.NEW
        if item.kind == addon.NoteRequests.KIND_CONFIRM then
            item.target = self:targetOf(item.text)
        else
            item.what = NoteInbox.WHATS[item.kind]
            item.subject = engine.NoteSubject(key, item.what)
            local text = item.text
            if item.kind == addon.NoteRequests.KIND_SELF_MAIN then
                text = key
            elseif item.kind == addon.NoteRequests.KIND_ALT then
                item.target = self:targetOf(item.text)
                text = item.target or ("?" .. item.text)
                if item.target == nil then
                    item.status, item.reason = engine.STATUS_REJECTED, engine.REASON_NO_CHARACTER
                end
            end
            if item.kind == addon.NoteRequests.KIND_DISCORD_ID then
                item.status, item.reason = engine.STATUS_REJECTED, engine.REASON_DISCORD_ID
                -- Its own subject, so it never answers a Discord alias.
                item.subject = key .. "|discordId|note"
                item.what = nil
            end
            item.value = engine.ValueOf(key, text)
        end
    end
    return items
end

-- Every note in `notes` (key -> note text), read: { [key] = { note, items }
-- } for each note holding requests, each item's status settled by the
-- receipts held and the `Confirm:`s in the other notes. `others`
-- (optional, key -> note text): other linked guilds' notes, read only for
-- their `Confirm:`s, so a main in another guild can confirm an alt here;
-- their own requests are that guild's officers' to handle.
function Inbox:Read(notes, others)
    local engine, rules = addon.RequestEngine, addon.CardRules
    local read = {}
    local key, note
    for key, note in pairs(notes) do
        local items = self:requestsIn(key, note)
        if items[1] ~= nil then
            read[key] = { note = note, items = items }
        end
    end
    -- Who confirms whom: confirms[main][alt].
    local confirms = {}
    for key, note in pairs(others or {}) do
        if notes[key] == nil then
            local items = self:requestsIn(key, note)
            local index
            for index = 1, #items do
                if items[index].kind == addon.NoteRequests.KIND_CONFIRM and items[index].target ~= nil then
                    confirms[key] = confirms[key] or {}
                    confirms[key][items[index].target] = true
                end
            end
        end
    end
    for key, note in pairs(read) do
        local index
        for index = 1, #note.items do
            local item = note.items[index]
            if item.kind == addon.NoteRequests.KIND_CONFIRM and item.target ~= nil then
                confirms[key] = confirms[key] or {}
                confirms[key][item.target] = true
            end
        end
    end
    for key, note in pairs(read) do
        local index
        for index = 1, #note.items do
            local item = note.items[index]
            if item.subject ~= nil then
                local receipt = self.store:Get(rules.KIND_RECEIPT, item.subject)
                local status, reason, answered = engine.ParseReceipt(receipt and receipt.v or nil)
                if answered == item.value then
                    item.handled = true
                    item.status, item.reason = status, reason ~= "" and reason or nil
                elseif item.status == NoteInbox.NEW and item.kind == addon.NoteRequests.KIND_ALT
                    and not (confirms[item.target] and confirms[item.target][key])
                then
                    item.status = NoteInbox.WAITING
                end
            end
        end
    end
    -- A `Confirm:` is done once its alt's link was handled.
    for key, note in pairs(read) do
        local index
        for index = 1, #note.items do
            local item = note.items[index]
            if item.kind == addon.NoteRequests.KIND_CONFIRM then
                item.status = NoteInbox.PENDING
                local alt = item.target and read[item.target]
                local altIndex
                for altIndex = 1, #(alt and alt.items or {}) do
                    local other = alt.items[altIndex]
                    if other.kind == addon.NoteRequests.KIND_ALT and other.target == key
                        and other.status ~= NoteInbox.NEW and other.status ~= NoteInbox.WAITING
                    then
                        item.status = NoteInbox.CONFIRMED
                    end
                end
            end
        end
    end
    return read
end

-- An officer's (`officer`'s) add-on handles every new request in `notes`
-- at `now`: the official card when it changes, and a receipt, for each;
-- an unreadable one gets its receipt alone. `others` as for Read. Returns
-- the written cards.
function Inbox:Handle(notes, officer, now, others)
    local engine, rules = addon.RequestEngine, addon.CardRules
    local written = {}
    local read = self:Read(notes, others)
    local keys = {}
    local key
    for key in pairs(read) do
        table.insert(keys, key)
    end
    table.sort(keys)
    local index, itemIndex
    for index = 1, #keys do
        local items = read[keys[index]].items
        for itemIndex = 1, #items do
            local item = items[itemIndex]
            -- Not answered yet, and not waiting for its `Confirm:`.
            if item.subject ~= nil and not item.handled and item.status ~= NoteInbox.WAITING then
                local status, reason = item.status, item.reason
                if status == NoteInbox.NEW then
                    local request = { k = rules.KIND_REQUEST, s = engine.SubjectOf(keys[index], item.what),
                        v = item.value, t = now, a = keys[index], g = now }
                    local plan = engine.Plan(self.store, self.roster:Project(), request, {
                        confirmed = item.kind == addon.NoteRequests.KIND_ALT,
                    })
                    status, reason = plan.status, plan.reason
                    if plan.card ~= nil and self.store:Value(plan.card.k, plan.card.s) ~= plan.card.v then
                        table.insert(written, self.store:Write(plan.card.k, plan.card.s, plan.card.v, officer, now))
                    end
                end
                table.insert(written, self.store:Write(rules.KIND_RECEIPT, item.subject,
                    engine.ReceiptValue(status, reason, item.value), officer, now))
            end
        end
    end
    return written
end

-- At the official roster's publishing: a "skipped" receipt for every
-- request in every note in `notes` as it reads now, so none of them ever
-- applies. Returns the written cards.
function Inbox:Launch(notes, officer, now)
    local engine, rules = addon.RequestEngine, addon.CardRules
    local written = {}
    local keys = {}
    local key
    for key in pairs(notes) do
        table.insert(keys, key)
    end
    table.sort(keys)
    local index, itemIndex
    for index = 1, #keys do
        local items = self:requestsIn(keys[index], notes[keys[index]])
        for itemIndex = 1, #items do
            local item = items[itemIndex]
            if item.subject ~= nil then
                table.insert(written, self.store:Write(rules.KIND_RECEIPT, item.subject,
                    engine.ReceiptValue(engine.STATUS_SKIPPED, nil, item.value), officer, now))
            end
        end
    end
    return written
end

-- Whether `item` (from Read) is handled in a way the officer should clear
-- from the note: applied, rejected or unreadable, or a confirmed
-- `Confirm:`. Skipped ones, waiting ones and new ones aren't.
function NoteInbox.ToClear(item)
    return item.status == addon.RequestEngine.STATUS_APPLIED or item.status == addon.RequestEngine.STATUS_REJECTED
        or item.status == NoteInbox.CONFIRMED
end

-- What the officer sees for one read note (`entry` from Read, the note of
-- `key`): { lines = { text, ... }, shouldRead, clear } where `lines` says
-- what happened to each request, `shouldRead` is the note with the handled
-- requests taken out, and `clear` whether any needs clearing (a waiting
-- `Alt:` alone has its line and no marker). Nil when there's nothing to
-- say. `name(key)` -> how a character is shown.
function NoteInbox.Describe(entry, name)
    local engine = addon.RequestEngine
    local lines, cleared = {}, {}
    local index
    for index = 1, #entry.items do
        local item = entry.items[index]
        local said = item.kind == addon.NoteRequests.KIND_SELF_MAIN and "^ (main)"
            or ((NoteInbox.SAID[item.kind] or item.kind) .. ": " .. item.text)
        local line
        if item.status == engine.STATUS_APPLIED then
            line = said .. " - saved to the guild"
        elseif item.status == engine.STATUS_REJECTED then
            local reason = engine.REASONS[item.reason] or tostring(item.reason)
            line = said .. " - " .. (item.reason == engine.REASON_UNREADABLE and "unreadable" or "rejected")
                .. ": " .. reason
        elseif item.status == NoteInbox.WAITING then
            line = said .. " - waiting for Confirm: on " .. name(item.target)
        elseif item.status == NoteInbox.CONFIRMED then
            line = said .. " - its alt is linked"
        end
        if line ~= nil then
            table.insert(lines, line)
        end
        if NoteInbox.ToClear(item) then
            table.insert(cleared, item)
        end
    end
    if lines[1] == nil then
        return nil
    end
    return {
        lines = lines,
        clear = cleared[1] ~= nil,
        shouldRead = addon.NoteRequests.Without(entry.note, cleared),
    }
end

-- The officers' Note requests page: a flat list of rows for every note
-- whose requests need clearing (or wait for a `Confirm:`), A to Z by name:
--   { kind = "name", text, key }, then { kind = "line", text } for each
--   request, and { kind = "should", text = "Note should now read: …" } when
--   it needs clearing; or one { kind = "empty", text } when none does.
-- `read` is from Read; `name(key)` -> how a character is shown.
function NoteInbox.PageRows(read, name)
    local entries = {}
    local key, entry
    for key, entry in pairs(read) do
        local described = NoteInbox.Describe(entry, name)
        if described ~= nil then
            table.insert(entries, { key = key, name = name(key), described = described })
        end
    end
    table.sort(entries, function(a, b)
        if a.name ~= b.name then
            return a.name < b.name
        end
        return a.key < b.key
    end)
    local rows = {}
    local index, lineIndex
    for index = 1, #entries do
        local entry = entries[index]
        table.insert(rows, { kind = "name", text = entry.name, key = entry.key })
        for lineIndex = 1, #entry.described.lines do
            table.insert(rows, { kind = "line", text = entry.described.lines[lineIndex] })
        end
        if entry.described.clear then
            table.insert(rows, { kind = "should", text = NoteInbox.SHOULD_READ .. NoteInbox.Shown(entry.described) })
        end
    end
    if rows[1] == nil then
        table.insert(rows, { kind = "empty", text = "No guild notes have requests to clear." })
    end
    return rows
end

-- What a cleared note should read, as shown: "(empty)" for nothing left.
function NoteInbox.Shown(described)
    return described.shouldRead ~= "" and described.shouldRead or "(empty)"
end

NoteInbox.SHOULD_READ = "Note should now read: "
-- How a request's keyword reads on the Note requests page, when not as its
-- kind.
NoteInbox.SAID = { discord = "Discord alias", discordId = "Discord ID" }
