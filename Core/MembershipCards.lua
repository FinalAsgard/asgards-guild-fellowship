local _, addon = ...

-- Membership across linked guilds. Each guild's add-on users tell the rest
-- of the Fellowship who's in their guild, as cards (CardRules' "member"
-- and "ranks", tier 3, anyone's):
--   member  subject: a character key   value: its membership facts
--           subject: "left|" guild "|" key   value: the facts it had when
--           it left that guild
--   ranks   subject: a guild's name    value: its rank names, highest first
-- The newest scan wins per character, whoever reported it, so membership
-- converges however many add-ons report the same guild. A character that
-- moves guild is reported by its new guild with a newer card. A guild's
-- word that one left is a card of its own, which counts only against
-- that guild's report of them: it never undoes a report from the guild
-- they moved to, whichever is newer or heard first.
--
-- A member card's facts, as a table:
--   name      the name as that guild's roster spells it
--   guild     the guild it's in (or was in, when `left`)
--   rank      rank index (0 = Guild Master), rankName its name
--   level, class (token)
--   seen      the day (server days since 1970) it was last online
--   online    whether it's online now
--   note      its public note
--   left      when it left that guild, or nil
--   officer   whether its rank counts as officer in that guild
--
-- Pure: the card store, the live roster and the clock are passed in.
local MembershipCards = {
    KIND = "member",
    KIND_RANKS = "ranks",
    -- Fields in a member card's value, in order.
    FIELDS = { "guild", "rank", "rankName", "level", "class", "seen", "online", "note", "left", "officer", "name" },
    SEPARATOR = "\t",
    -- The game's limit on guild ranks.
    MAX_RANKS = 10,
    DAY = 86400,
}
addon.MembershipCards = MembershipCards

local function isText(value)
    return type(value) == "string" and value ~= ""
end

local function isWhole(value)
    return type(value) == "number" and value >= 0 and math.floor(value) == value
end

-- Text as it goes in a value: never the separator.
local function clean(text)
    return (string.gsub(tostring(text or ""), MembershipCards.SEPARATOR, " "))
end

local function split(value)
    local parts = {}
    local part
    for part in string.gmatch(value .. MembershipCards.SEPARATOR, "([^" .. MembershipCards.SEPARATOR .. "]*)"
        .. MembershipCards.SEPARATOR) do
        table.insert(parts, part)
    end
    return parts
end

-- `facts` as a member card's value.
function MembershipCards.Encode(facts)
    local parts = {
        clean(facts.guild),
        tostring(facts.rank or ""),
        clean(facts.rankName),
        tostring(facts.level or ""),
        clean(facts.class),
        tostring(facts.seen or ""),
        facts.online and "1" or "",
        clean(facts.note),
        tostring(facts.left or ""),
        facts.officer and "1" or "",
        clean(facts.name),
    }
    return table.concat(parts, MembershipCards.SEPARATOR)
end

local function number(text)
    if text == "" then
        return nil
    end
    local value = tonumber(text)
    return isWhole(value) and value or false
end

-- A member card's value as facts, or nil when it isn't one.
function MembershipCards.Decode(value)
    if type(value) ~= "string" then
        return nil
    end
    local parts = split(value)
    if #parts ~= #MembershipCards.FIELDS then
        return nil
    end
    local facts = {
        guild = parts[1],
        rank = number(parts[2]),
        rankName = parts[3] ~= "" and parts[3] or nil,
        level = number(parts[4]),
        class = parts[5] ~= "" and parts[5] or nil,
        seen = number(parts[6]),
        online = parts[7] == "1",
        note = parts[8],
        left = number(parts[9]),
        officer = parts[10] == "1",
        name = parts[11] ~= "" and parts[11] or nil,
    }
    if not addon.FellowshipLinks.IsGuildName(facts.guild) or facts.rank == false or facts.level == false
        or facts.seen == false or facts.left == false
    then
        return nil
    end
    return facts
end

-- Whether `card` is a sensible member or ranks card.
function MembershipCards.IsValid(card)
    if card.k == MembershipCards.KIND then
        return isText(card.s) and MembershipCards.Decode(card.v) ~= nil
    end
    if card.k == MembershipCards.KIND_RANKS then
        if not addon.FellowshipLinks.IsGuildName(card.s) or not isText(card.v) then
            return false
        end
        local names = split(card.v)
        if #names > MembershipCards.MAX_RANKS then
            return false
        end
        local index
        for index = 1, #names do
            if names[index] == "" then
                return false
            end
        end
        return true
    end
    return false
end

-- Whether two sets of facts say the same.
function MembershipCards.Same(a, b)
    return a ~= nil and b ~= nil and MembershipCards.Encode(a) == MembershipCards.Encode(b)
end

-- The server day of `time`.
function MembershipCards.Day(time)
    return math.floor(time / MembershipCards.DAY)
end

-- The facts of live roster `member` (as the WoW adapter reads one) in
-- guild `guild` at `now`; `officer` whether its rank counts as officer.
function MembershipCards.FactsOf(member, guild, now, officer)
    -- Offline with no last online known: unknown, not today.
    local seen = member.online and MembershipCards.Day(now) or nil
    local last = member.lastOnline
    if not member.online and type(last) == "table" then
        local days = (last.years or 0) * 365 + (last.months or 0) * 30 + (last.days or 0)
        seen = MembershipCards.Day(now - days * MembershipCards.DAY - (last.hours or 0) * 3600)
    end
    return {
        name = member.name,
        guild = guild,
        rank = isWhole(member.rankIndex) and member.rankIndex or nil,
        rankName = isText(member.rankName) and member.rankName or nil,
        level = isWhole(member.level) and member.level or nil,
        class = isText(member.classToken) and member.classToken or nil,
        seen = seen,
        online = member.online == true,
        note = type(member.note) == "string" and member.note or "",
        officer = officer == true,
    }
end

function MembershipCards.MemberCard(key, facts, author, now)
    return { k = MembershipCards.KIND, s = key, v = MembershipCards.Encode(facts), t = now, a = author, g = now }
end

-- The subject of guild `guild`'s word that character `key` left it.
function MembershipCards.LeftSubject(key, guild)
    return "left|" .. guild .. "|" .. key
end

local function isLeftSubject(subject)
    return string.sub(subject, 1, 5) == "left|"
end

-- The character a member card's subject is about: the key itself, or the
-- key in a left card's subject. Nil for anything else.
function MembershipCards.KeyOf(subject)
    if type(subject) ~= "string" or subject == "" then
        return nil
    end
    if isLeftSubject(subject) then
        local key = string.match(subject, "^left|.*|([^|]+)$")
        return key
    end
    return subject
end

-- `facts` (with `left` set) as guild `facts.guild`'s word that character
-- `key` left it.
function MembershipCards.LeftCard(key, facts, author, now)
    local card = MembershipCards.MemberCard(key, facts, author, now)
    card.s = MembershipCards.LeftSubject(key, facts.guild)
    return card
end

-- `names`: guild `guild`'s rank names, by rank index + 1.
function MembershipCards.RanksCard(guild, names, author, now)
    return { k = MembershipCards.KIND_RANKS, s = guild, v = table.concat(names, MembershipCards.SEPARATOR), t = now,
        a = author, g = now }
end

-- Held cards' facts, as decoded once, per store's saved table: subject
-- -> { t, a, v, facts }. A card replaced by a newer one has another
-- time, author or value, so it's decoded afresh.
local decoded = setmetatable({}, { __mode = "k" })

-- Held member card `card`'s facts, or nil: a fresh copy each time, since
-- callers change them.
local function factsOfHeld(store, card)
    local byData = store.data ~= nil and decoded[store.data] or nil
    if byData == nil then
        byData = {}
        if store.data ~= nil then
            decoded[store.data] = byData
        end
    end
    local known = byData[card.s]
    if known == nil or known.t ~= card.t or known.a ~= card.a or known.v ~= card.v then
        known = { t = card.t, a = card.a, v = card.v, facts = MembershipCards.Decode(card.v) or false }
        byData[card.s] = known
    end
    if not known.facts then
        return nil
    end
    local copy = {}
    local name, value
    for name, value in pairs(known.facts) do
        copy[name] = value
    end
    return copy
end

-- The facts `store` holds for character `key`, or nil: its guild's
-- latest report, or that guild's newer word that it left.
function MembershipCards.Held(store, key)
    local card = store:Get(MembershipCards.KIND, key)
    local facts = card and factsOfHeld(store, card) or nil
    if facts == nil then
        return nil
    end
    local left = store:Get(MembershipCards.KIND, MembershipCards.LeftSubject(key, facts.guild))
    local gone = left and factsOfHeld(store, left) or nil
    if gone ~= nil and gone.left ~= nil and gone.guild == facts.guild and addon.CardStore.IsNewer(left, card) then
        return gone
    end
    return facts
end

-- Guild `guild`'s rank names, by rank index + 1, as `store` holds them, or
-- nil.
function MembershipCards.RanksOf(store, guild)
    local value = store:Value(MembershipCards.KIND_RANKS, guild)
    if not isText(value) then
        return nil
    end
    return split(value)
end

-- Guild `guild`'s rank list: the game's `rankNames`, else the ranks
-- members hold (`names`, by rank index + 1), keeping what `store` knew of
-- the others (a rank nobody ever held goes by its number). Then the list
-- `store` holds, or nil.
local function rankList(store, guild, rankNames, names)
    local list = {}
    local held = MembershipCards.RanksOf(store, guild)
    local index
    if type(rankNames) == "table" and rankNames[1] ~= nil then
        for index = 1, math.min(#rankNames, MembershipCards.MAX_RANKS) do
            list[index] = clean(rankNames[index])
        end
    else
        local highest = held and #held or 0
        for index in pairs(names) do
            highest = math.max(highest, index)
        end
        for index = 1, highest do
            list[index] = names[index] or (held and held[index]) or ("Rank " .. index)
        end
    end
    return list, held
end

-- The cards to publish for our guild, as `inputs` stand:
--   store     the card store (CardStore)
--   guild     our guild's name
--   members   the live roster: key -> member (WoW adapter facts)
--   full      whether `members` is the whole roster, so anyone missing
--             from it has left
--   now, author
--   isOfficer(key) -> whether that member's rank counts as officer
--   rankNames optional: the guild's rank names from the game, by rank
--             index + 1
-- A member card goes out for every member whose facts differ from the
-- card held for them (none held, another guild's, or older facts), and,
-- with `full`, a left card for every character our guild's card still
-- holds in it that the roster lacks. The rank list goes out when it
-- changed. Returns the cards, newest scan first in line.
function MembershipCards.Publish(inputs)
    local store, guild, now, author = inputs.store, inputs.guild, inputs.now, inputs.author
    local cards = {}
    local keys = {}
    local key
    for key in pairs(inputs.members) do
        table.insert(keys, key)
    end
    table.sort(keys)
    local names = {}
    local index
    for index = 1, #keys do
        key = keys[index]
        local member = inputs.members[key]
        local facts = MembershipCards.FactsOf(member, guild, now, inputs.isOfficer(key))
        local held = MembershipCards.Held(store, key)
        -- The roster gives last online in whole hours and days, so two
        -- add-ons may put it a day apart: that isn't news.
        if held ~= nil and not facts.online and not held.online and held.seen ~= nil and facts.seen ~= nil
            and math.abs(held.seen - facts.seen) <= 1
        then
            facts.seen = held.seen
        end
        if not MembershipCards.Same(held, facts) then
            table.insert(cards, MembershipCards.MemberCard(key, facts, author, now))
        end
        if facts.rank ~= nil and facts.rankName ~= nil and facts.rank < MembershipCards.MAX_RANKS then
            names[facts.rank + 1] = facts.rankName
        end
    end
    if inputs.full and keys[1] ~= nil then
        local left = {}
        -- A value starts with its guild: other guilds' cards are passed
        -- over without decoding them.
        local ours = clean(guild) .. MembershipCards.SEPARATOR
        store:Each(MembershipCards.KIND, function(card)
            local held = not isLeftSubject(card.s) and type(card.v) == "string"
                and string.sub(card.v, 1, #ours) == ours and MembershipCards.Held(store, card.s) or nil
            if held ~= nil and held.guild == guild and held.left == nil and inputs.members[card.s] == nil then
                held.left, held.online = now, false
                table.insert(left, MembershipCards.LeftCard(card.s, held, author, now))
            end
        end)
        table.sort(left, function(a, b)
            return a.s < b.s
        end)
        for index = 1, #left do
            table.insert(cards, left[index])
        end
    end
    local list, held = rankList(store, guild, inputs.rankNames, names)
    if list[1] ~= nil then
        if held == nil or table.concat(held, MembershipCards.SEPARATOR) ~= table.concat(list, MembershipCards.SEPARATOR)
        then
            table.insert(cards, MembershipCards.RanksCard(guild, list, author, now))
        end
    end
    return cards
end

-- Our guild's rank list card written anew at `now`, even unchanged: the
-- Fellowship's word that someone in guild `guild` is watching its roster,
-- so its members' online is current (see WatchedAt). From the game's
-- `rankNames`, else the list `store` holds; nil with neither.
function MembershipCards.WatchCard(store, guild, rankNames, author, now)
    local list = rankList(store, guild, rankNames, {})
    if list[1] == nil then
        return nil
    end
    return MembershipCards.RanksCard(guild, list, author, now)
end

-- When guild `guild`'s rank list card was last written, as `store` holds
-- it: the last time anyone said they were watching that guild's roster.
function MembershipCards.WatchedAt(store, guild)
    local card = store:Get(MembershipCards.KIND_RANKS, guild)
    return card and card.t or nil
end

-- The members of the other linked guilds, as `store` holds them:
-- key -> facts, for each member card whose guild is in `linked` (a set of
-- guild names) and isn't `ours`.
function MembershipCards.Others(store, linked, ours)
    local others = {}
    store:Each(MembershipCards.KIND, function(card)
        local facts = not isLeftSubject(card.s) and MembershipCards.Held(store, card.s) or nil
        if facts ~= nil and facts.guild ~= ours and linked[facts.guild] then
            others[card.s] = facts
        end
    end)
    return others
end

-- Others, for only the characters `keys` (a set of keys) names: what
-- Others would give for each of them, leaving out the same ones.
function MembershipCards.OthersOf(store, keys, linked, ours)
    local others = {}
    local key
    for key in pairs(keys) do
        local facts = MembershipCards.Held(store, key)
        if facts ~= nil and facts.guild ~= ours and linked[facts.guild] then
            others[key] = facts
        end
    end
    return others
end

-- The other guilds' members (`others`, as Others gives them) as live
-- roster members: key -> { name, guild, rankIndex, rankName, level,
-- classToken, online, note }, without those that left.
function MembershipCards.LiveOf(others)
    local live = {}
    local key, facts
    for key, facts in pairs(others) do
        if facts.left == nil then
            live[key] = {
                name = facts.name or key,
                guild = facts.guild,
                rankIndex = facts.rank,
                rankName = facts.rankName,
                level = facts.level,
                classToken = facts.class,
                online = facts.online,
                note = facts.note,
            }
        end
    end
    return live
end

-- Records the other guilds' members (`others`) in `partition`: each
-- character's name, class, level, rank and guild, and whether it left.
-- Characters in our own roster (`here`, a set of keys) are the game's to
-- report, so they're skipped. Returns how many characters were added or
-- changed (a new level counts: it can pick a player's main); a change of
-- online alone isn't counted.
function MembershipCards.Apply(partition, others, here)
    local changed = 0
    local key, facts
    local function snapshotOf(character)
        return table.concat({ tostring(character.guild), tostring(character.rank), tostring(character.level),
            tostring(character.departed), tostring(character.name), tostring(character.class) }, "|")
    end
    for key, facts in pairs(others) do
        -- A report that one we don't hold left never adds it: one an
        -- officer removed stays removed until it's seen in a guild again.
        if not (here and here[key]) and not (facts.left ~= nil and partition:GetCharacter(key) == nil) then
            local before = partition:GetCharacter(key)
            local snapshot = before and snapshotOf(before) or nil
            partition:RecordCharacter(key, {
                name = facts.name,
                classToken = facts.class,
                level = facts.level,
                rankIndex = facts.rank,
                guild = facts.guild,
            })
            if facts.left ~= nil then
                -- The date it left the guild the card names.
                local character = partition:GetCharacter(key)
                if character ~= nil and character.departed ~= facts.left then
                    partition:MarkDeparted(key, facts.left)
                end
            else
                partition:MarkRejoined(key)
            end
            local after = partition:GetCharacter(key)
            if snapshot ~= snapshotOf(after) then
                changed = changed + 1
            end
        end
    end
    return changed
end
