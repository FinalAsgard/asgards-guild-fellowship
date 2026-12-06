local _, addon = ...

-- Members' requests: a member asks for a change to their own player, and
-- any officer's add-on makes it official, with no click.
--
-- A request is a card (CardRules' "request") in the requester's name:
--   subject  requester .. "|" .. what   ("alias", "declared" or "discord"),
--            or requester .. "|" .. what .. "|" .. target ("link" or
--            "split", one per character moved), or requester .. "|bridge|"
--            .. a Discord member ID (one per member)
--   value    target .. "=" .. text      ("" once withdrawn)
-- `target` is the character the request is about, and `text` what it
-- asks for: an alias ("" clears it), the character declared main ("" takes
-- it back), a Discord alias ("" clears it), the character whose player
-- `target` joins (link), nothing (split: `target` becomes its own
-- player), or the Discord ID the bridge sent (bridge, see below). Asking
-- again replaces the request; there's one per requester and kind.
--
-- A bridge request is a guildmate's add-on reporting a line the Discord
-- bridge posted (DiscordSightings): the member it came from isn't anchored
-- to a player yet, so `target` (the linked character, or the main of the
-- player whose Discord ID matched) should be; or it is anchored, but under
-- another Discord ID. An officer's add-on applies it as any request: the
-- member card and the Discord ID it locks, on the player's main. Its
-- receipt is never told to the member: their add-on asked, not them.
--
-- Links and splits are proven by account mates (AccountMates): a link
-- applies only when the moving character's and the anchor's cards list
-- each other, and both only when asked from the moving character's own
-- account. A character listed by two accounts (a sold or handed-over
-- character) is flagged for an officer and never applied. A link moves
-- only that character and never changes the player's main.
--
-- An officer's add-on answers with a receipt (CardRules' "receipt", same
-- subject), whose value records the outcome and the request it answered:
--   status .. ":" .. reason .. ":@" .. request time .. ":" .. request value
-- with status "applied" or "rejected" (a note's receipt has no time). A
-- request is waiting while no receipt answers its very value and time, so
-- each request is handled once, however many officers see it, and a new
-- one (another value, or the same value asked again) is handled anew.
--
-- Plan decides one request's outcome from the cards alone, so two
-- officers' add-ons handling the same request decide the same. It never
-- changes anything.
local RequestEngine = {
    STATUS_APPLIED = "applied",
    STATUS_REJECTED = "rejected",
    -- A note's request as it read when the official roster was published:
    -- handled by being left alone (see NoteInbox).
    STATUS_SKIPPED = "skipped",
    WHAT_ALIAS = "alias",
    WHAT_DECLARED = "declared",
    -- The Discord alias. Named "discord" from when it set the Discord ID,
    -- so a guild note's `Discord:` already answered stays answered.
    WHAT_DISCORD = "discord",
    WHAT_LINK = "link",
    WHAT_SPLIT = "split",
    WHAT_BRIDGE = "bridge",
    -- Why a request was rejected, as receipts carry it.
    REASON_NOT_OWN = "not-own",
    REASON_ALIAS_TAKEN = "alias-taken",
    REASON_ALIAS_LONG = "alias-long",
    REASON_NOT_MAIN = "not-main",
    -- Discord username rules and uniqueness, before v1.0: kept for the
    -- receipts that carry them.
    REASON_DISCORD_INVALID = "discord-invalid",
    REASON_DISCORD_TAKEN = "discord-taken",
    REASON_DISCORD_LONG = "discord-long",
    REASON_UNREADABLE = "unreadable",
    REASON_NOT_PROVEN = "not-proven",
    REASON_CLAIMED_TWICE = "claimed-twice",
    REASON_NO_CHARACTER = "no-character",
    REASON_DISCORD_ID = "discord-id",
}
RequestEngine.WHATS = {
    [RequestEngine.WHAT_ALIAS] = true,
    [RequestEngine.WHAT_DECLARED] = true,
    [RequestEngine.WHAT_DISCORD] = true,
    [RequestEngine.WHAT_LINK] = true,
    [RequestEngine.WHAT_SPLIT] = true,
    [RequestEngine.WHAT_BRIDGE] = true,
}
-- The kinds whose subject names one more thing after the kind: the
-- character moved (link, split), or the Discord member (bridge).
local PER_TARGET = {
    [RequestEngine.WHAT_LINK] = true,
    [RequestEngine.WHAT_SPLIT] = true,
    [RequestEngine.WHAT_BRIDGE] = true,
}
-- Each reason in words, for the member.
RequestEngine.REASONS = {
    [RequestEngine.REASON_NOT_OWN] = "members can only change their own player",
    [RequestEngine.REASON_ALIAS_TAKEN] = "another player already goes by that alias",
    [RequestEngine.REASON_ALIAS_LONG] = "aliases can be at most 48 characters",
    [RequestEngine.REASON_NOT_MAIN] = "only a player's main can be declared",
    [RequestEngine.REASON_DISCORD_INVALID] = "that isn't a Discord username",
    [RequestEngine.REASON_DISCORD_TAKEN] = "another player already has that Discord username",
    [RequestEngine.REASON_DISCORD_LONG] = "Discord aliases can be at most 32 characters",
    [RequestEngine.REASON_UNREADABLE] = "the request couldn't be read",
    [RequestEngine.REASON_NOT_PROVEN] = "both characters need to have logged in with the add-on on the same "
        .. "WoW account",
    [RequestEngine.REASON_CLAIMED_TWICE] = "the character is listed by two WoW accounts, so an officer has to decide",
    [RequestEngine.REASON_NO_CHARACTER] = "no character in the guild has that name",
    [RequestEngine.REASON_DISCORD_ID] = "Only officers can set a Discord ID. Ask one in Discord.",
}
addon.RequestEngine = RequestEngine

local MAX_ALIAS_LENGTH = 48
local MAX_DISCORD_ALIAS_LENGTH = 32

-- The subject of `requester`'s request of `what`. Links and splits are one
-- per character moved (`target`), the rest one per kind.
function RequestEngine.SubjectOf(requester, what, target)
    if PER_TARGET[what] and target ~= nil then
        return requester .. "|" .. what .. "|" .. target
    end
    return requester .. "|" .. what
end

function RequestEngine.ValueOf(target, text)
    return target .. "=" .. text
end

-- The subject of the receipt for a guild note's request of `what` on
-- `key`'s note (see NoteInbox): kept apart from the add-on's requests.
function RequestEngine.NoteSubject(key, what)
    return key .. "|" .. what .. "|note"
end

-- The requester and kind a request's (or receipt's) subject names, or nil.
function RequestEngine.ParseSubject(subject)
    if type(subject) ~= "string" then
        return nil
    end
    local requester, what = string.match(subject, "^([^|]+)|(%a+)$")
    if requester == nil then
        local third
        requester, what, third = string.match(subject, "^([^|]+)|(%a+)|([^|]+)$")
        if third ~= "note" and not PER_TARGET[what] then
            return nil
        end
    end
    if requester == nil or not RequestEngine.WHATS[what] then
        return nil
    end
    return requester, what
end

-- The target and text a request's value asks for, or nil (withdrawn, or
-- unreadable).
function RequestEngine.ParseValue(value)
    if type(value) ~= "string" then
        return nil
    end
    local target, text = string.match(value, "^([^=]+)=(.*)$")
    return target, text
end

-- A receipt's value for an outcome. `revision`, for an add-on request, is
-- the request card's value time: asking for the same value again is a new
-- request, answered anew (a note's request has none: its text is all).
function RequestEngine.ReceiptValue(status, reason, requestValue, revision)
    local answered = revision ~= nil and ("@" .. string.format("%d", revision) .. ":") or ""
    return status .. ":" .. (reason or "") .. ":" .. answered .. requestValue
end

-- A receipt's status, reason ("" for none), the request value it answered
-- and that request's revision (nil for a note's), or nil.
function RequestEngine.ParseReceipt(value)
    if type(value) ~= "string" then
        return nil
    end
    local status, reason, request = string.match(value, "^(%a+):([^:]*):(.*)$")
    local revision, rest = string.match(request or "", "^@(%d+):(.*)$")
    if revision ~= nil then
        request = rest
    end
    if status ~= RequestEngine.STATUS_APPLIED and status ~= RequestEngine.STATUS_REJECTED
        and status ~= RequestEngine.STATUS_SKIPPED
    then
        return nil
    end
    return status, reason, request, tonumber(revision)
end

-- Whether `request` (a request card) still waits for an officer's add-on:
-- not withdrawn, and no receipt in `store` answers this very request (its
-- value, and its revision when the receipt has one).
function RequestEngine.IsWaiting(store, request)
    if request == nil or request.v == "" then
        return false
    end
    local receipt = store:Get(addon.CardRules.KIND_RECEIPT, request.s)
    if receipt == nil then
        return true
    end
    local _, _, answered, revision = RequestEngine.ParseReceipt(receipt.v)
    return answered ~= request.v or (revision ~= nil and revision ~= request.t)
end

local function trimmed(text)
    return (string.gsub(string.gsub(text, "^%s*(.-)%s*$", "%1"), "%s+", " "))
end

-- The characters `key`'s account-mates card lists, as a set (empty
-- without one).
function RequestEngine.MatesOf(store, key)
    local mates = {}
    local value = store:Value(addon.CardRules.KIND_MATES, key)
    local mate
    for mate in string.gmatch(value or "", "[^,]+") do
        mates[mate] = true
    end
    return mates
end

-- Whether `a` and `b` are proven to share a WoW account: the same
-- character, or each one's card lists the other.
function RequestEngine.SameAccount(store, a, b)
    if a == b then
        return true
    end
    return RequestEngine.MatesOf(store, a)[b] == true and RequestEngine.MatesOf(store, b)[a] == true
end

-- Whether `key` is listed by the cards of characters on two accounts (two
-- accounts claim it). A card lists only its own account's characters, so
-- one listing either way puts two listers on one account; listers count as
-- two accounts only when no chain of listings joins them, so an account
-- whose characters haven't all listed each other yet isn't mistaken for
-- two.
function RequestEngine.ClaimedTwice(store, key)
    local listers, mates = {}, {}
    store:Each(addon.CardRules.KIND_MATES, function(card)
        local listed = RequestEngine.MatesOf(store, card.s)
        if card.s ~= key and listed[key] then
            table.insert(listers, card.s)
            mates[card.s] = listed
        end
    end)
    if listers[2] == nil then
        return false
    end
    -- Every lister joined to the first, through listings either way.
    local joined, pending = { [listers[1]] = true }, { listers[1] }
    while pending[1] ~= nil do
        local from = table.remove(pending)
        local index
        for index = 1, #listers do
            local other = listers[index]
            if not joined[other] and (mates[from][other] or mates[other][from]) then
                joined[other] = true
                table.insert(pending, other)
            end
        end
    end
    local index
    for index = 1, #listers do
        if not joined[listers[index]] then
            return true
        end
    end
    return false
end

-- A link or split's outcome (see Plan).
local function planMove(store, projection, request, requester, what, target, text, confirmed)
    local rules = addon.CardRules
    local function rejected(reason)
        return { status = RequestEngine.STATUS_REJECTED, reason = reason }
    end
    if RequestEngine.ClaimedTwice(store, target) or (text ~= "" and RequestEngine.ClaimedTwice(store, text)) then
        return rejected(RequestEngine.REASON_CLAIMED_TWICE)
    end
    if not confirmed and not RequestEngine.SameAccount(store, requester, target) then
        return rejected(RequestEngine.REASON_NOT_PROVEN)
    end
    if what == RequestEngine.WHAT_SPLIT then
        -- An identity no add-on can pick differently: from the request.
        return { status = RequestEngine.STATUS_APPLIED,
            card = { k = rules.KIND_BELONGS, s = target, v = target .. "#" .. request.t } }
    end
    if text == "" or (not confirmed and not RequestEngine.SameAccount(store, target, text)) then
        return rejected(RequestEngine.REASON_NOT_PROVEN)
    end
    local identity = projection.playerOf[text] or addon.RosterProjection.IdentityOf(store, text)
    return { status = RequestEngine.STATUS_APPLIED, card = { k = rules.KIND_BELONGS, s = target, v = identity } }
end

-- The Discord ID card of each player in `projection`, by identity: the
-- newest across its characters (its value "" for a cleared one).
local function discordIds(store, projection)
    local newest = {}
    local key, of
    for key, of in pairs(projection.playerOf) do
        local card = store:Get(addon.CardRules.KIND_DISCORD, key)
        if card ~= nil and (newest[of] == nil or addon.CardStore.IsNewer(card, newest[of])) then
            newest[of] = card
        end
    end
    return newest
end

-- The player (identity) member ID `memberId` is anchored to in `projection`,
-- or nil: the newest member card naming it.
function RequestEngine.AnchoredTo(store, projection, memberId)
    local newest
    store:Each(addon.CardRules.KIND_DISCORD_MEMBER, function(card)
        if card.v == memberId and (newest == nil or addon.CardStore.IsNewer(card, newest)) then
            newest = card
        end
    end)
    if newest == nil then
        return nil
    end
    return projection.playerOf[newest.s] or addon.RosterProjection.IdentityOf(store, newest.s)
end

-- The subject of the bridge's offer and split marker cards about member
-- `memberId` and character `key`.
function RequestEngine.PairSubject(memberId, key)
    return memberId .. "|" .. key
end

-- A merge offer's value: its type ("char" or "id"), who saw it, and the
-- Discord ID it came with.
function RequestEngine.OfferValue(kind, reporter, discordId)
    return kind .. ":" .. reporter .. ":" .. discordId
end

-- A merge offer's type, reporter and Discord ID, or nil.
function RequestEngine.ParseOffer(value)
    if type(value) ~= "string" then
        return nil
    end
    local kind, reporter, discordId = string.match(value, "^(%a+):([^:]+):(.+)$")
    if kind ~= "char" and kind ~= "id" then
        return nil
    end
    return kind, reporter, discordId
end

-- A Discord ID as it's compared: trimmed, ignoring case.
local function folded(text)
    return string.lower(string.match(text or "", "^%s*(.-)%s*$"))
end

-- A bridge request's outcome (see Plan), rules 2 to 6 of DiscordSightings:
--   * a member not anchored yet is anchored to the target's player;
--   * an anchored member seen on a character of another player: that
--     character is linked to the member's player when it's alone in its
--     own, else officers get a merge offer ("char");
--   * the player's Discord ID is set to the one the bridge sent, unless it's
--     that already, and any other player holding it gets a merge offer
--     ("id").
-- A split marker for the member and a character blocks both the link and
-- the offer. The bridge never changes a main, and never splits anyone. A
-- report older than the Discord ID it would replace leaves the ID alone.
-- The plan's `logs` are what the Guild Log says: { type = "discord",
-- character (the player's main), from, to } for a replaced Discord ID, and
-- { type = "link", character (the linked one), into (the player's main),
-- discordId }.
local function planBridge(store, projection, request, memberId, target, text)
    local rules = addon.CardRules
    if text == "" or #text > addon.FellowshipStore.PROFILE_FIELDS.discord then
        return { status = RequestEngine.STATUS_REJECTED, reason = RequestEngine.REASON_UNREADABLE }
    end
    local reporter = RequestEngine.ParseSubject(request.s)
    local function marked(key)
        return store:Value(rules.KIND_DISCORD_SPLIT, RequestEngine.PairSubject(memberId, key)) == "1"
    end
    local function offer(kind, key)
        return { k = rules.KIND_DISCORD_OFFER, s = RequestEngine.PairSubject(memberId, key),
            v = RequestEngine.OfferValue(kind, reporter, text) }
    end
    local anchored = RequestEngine.AnchoredTo(store, projection, memberId)
    local identity = anchored or projection.playerOf[target] or addon.RosterProjection.IdentityOf(store, target)
    local player = projection.players[identity]
    local main = player and player.main or target
    local cards, logs = {}, {}
    if anchored == nil then
        table.insert(cards, { k = rules.KIND_DISCORD_MEMBER, s = main, v = memberId })
    else
        -- Seen on a character of another player.
        local other = projection.playerOf[target]
        local owner = other and projection.players[other]
        if owner ~= nil and other ~= anchored and not marked(target) then
            if #owner.characters <= 1 then
                table.insert(cards, { k = rules.KIND_BELONGS, s = target, v = anchored })
                -- Pinned, so the new character doesn't become main.
                if player ~= nil and player.mainCard == nil and player.main ~= anchored then
                    table.insert(cards, { k = rules.KIND_MAIN, s = anchored, v = main })
                end
                table.insert(logs, { type = "link", character = target, into = main, discordId = text })
            else
                table.insert(cards, offer("char", target))
            end
        end
    end
    local ids = discordIds(store, projection)
    local heldCard = ids[identity]
    local held = heldCard and heldCard.v or ""
    if held ~= text and (heldCard == nil or heldCard.t <= request.t) then
        table.insert(cards, { k = rules.KIND_DISCORD, s = main, v = text })
        if held ~= "" then
            table.insert(logs, { type = "discord", character = main, from = held, to = text })
        end
    end
    -- Another player with the same Discord ID: maybe the same person.
    local otherIdentity, otherCard
    for otherIdentity, otherCard in pairs(ids) do
        local otherPlayer = projection.players[otherIdentity]
        if otherIdentity ~= identity and otherPlayer ~= nil and folded(otherCard.v) == folded(text)
            and not marked(otherPlayer.main)
        then
            table.insert(cards, offer("id", otherPlayer.main))
        end
    end
    -- Already-official cards are left out, so a request asked again writes
    -- nothing new.
    local fresh = {}
    local index
    for index = 1, #cards do
        if store:Value(cards[index].k, cards[index].s) ~= cards[index].v then
            table.insert(fresh, cards[index])
        end
    end
    return { status = RequestEngine.STATUS_APPLIED, card = fresh[1], cards = fresh, logs = logs }
end

-- The outcome of `request` (a request card) against the cards in `store`
-- and the players they make (`projection`, RosterProjection.Project):
--   { status, reason?, card = { k, s, v }?, cards?, logs? }
-- `card` is the official card to write when it's applied, or, for a bridge
-- request, `cards` (the first of them is `card`), and `logs` the Guild Log
-- entries it calls for (see planBridge). With
-- `options.confirmed`, a link was proven another way (a guild note's
-- `Alt:` and `Confirm:` handshake) instead of by account mates.
function RequestEngine.Plan(store, projection, request, options)
    local rules = addon.CardRules
    local requester, what = RequestEngine.ParseSubject(request.s)
    local target, text = RequestEngine.ParseValue(request.v)
    local function rejected(reason)
        return { status = RequestEngine.STATUS_REJECTED, reason = reason }
    end
    if requester == nil or target == nil then
        return rejected(RequestEngine.REASON_UNREADABLE)
    end
    if what == RequestEngine.WHAT_BRIDGE then
        local memberId = string.match(request.s, "^[^|]+|%a+|(.+)$")
        if memberId == nil then
            return rejected(RequestEngine.REASON_UNREADABLE)
        end
        return planBridge(store, projection, request, memberId, target, text)
    end
    if what == RequestEngine.WHAT_LINK or what == RequestEngine.WHAT_SPLIT then
        return planMove(store, projection, request, requester, what, target, text,
            options ~= nil and options.confirmed == true)
    end
    local identity = projection.playerOf[requester] or addon.RosterProjection.IdentityOf(store, requester)
    local targetIdentity = projection.playerOf[target] or addon.RosterProjection.IdentityOf(store, target)
    if identity ~= targetIdentity then
        return rejected(RequestEngine.REASON_NOT_OWN)
    end
    if what == RequestEngine.WHAT_ALIAS then
        local alias = trimmed(text)
        if #alias > MAX_ALIAS_LENGTH then
            return rejected(RequestEngine.REASON_ALIAS_LONG)
        end
        if alias ~= "" then
            local folded = string.lower(alias)
            local other, player
            for other, player in pairs(projection.players) do
                if other ~= identity and player.alias ~= nil and string.lower(player.alias) == folded then
                    return rejected(RequestEngine.REASON_ALIAS_TAKEN)
                end
            end
        end
        return { status = RequestEngine.STATUS_APPLIED, card = { k = rules.KIND_ALIAS, s = identity, v = alias } }
    end
    if what == RequestEngine.WHAT_DECLARED then
        if text ~= "" then
            local player = projection.players[identity]
            if text ~= target or player == nil or player.main ~= text then
                return rejected(RequestEngine.REASON_NOT_MAIN)
            end
        end
        return { status = RequestEngine.STATUS_APPLIED, card = { k = rules.KIND_DECLARED, s = identity, v = text } }
    end
    -- The Discord alias: any text that fits, which other players may share.
    local alias = trimmed(text)
    if #alias > MAX_DISCORD_ALIAS_LENGTH then
        return rejected(RequestEngine.REASON_DISCORD_LONG)
    end
    return { status = RequestEngine.STATUS_APPLIED, card = { k = rules.KIND_DISCORD_ALIAS, s = target, v = alias } }
end

-- A request in plain words, for Waiting for an officer and chat: "Alias: Michael
-- Knight". `name(key)` -> how a character is shown.
function RequestEngine.Describe(request, name)
    local _, what = RequestEngine.ParseSubject(request.s)
    local target, text = RequestEngine.ParseValue(request.v)
    if what == RequestEngine.WHAT_ALIAS then
        return text == "" and "No alias" or ("Alias: " .. text)
    end
    if what == RequestEngine.WHAT_DECLARED then
        return text == "" and (name(target) .. " no longer declared main") or (name(text) .. " declared as main")
    end
    if what == RequestEngine.WHAT_DISCORD then
        return text == "" and "No Discord alias" or ("Discord alias: " .. text)
    end
    if what == RequestEngine.WHAT_LINK then
        return name(target) .. " as an alt of " .. name(text)
    end
    if what == RequestEngine.WHAT_SPLIT then
        return name(target) .. " as its own player"
    end
    if what == RequestEngine.WHAT_BRIDGE then
        return name(target) .. " seen on Discord as " .. text
    end
    return "A change"
end
