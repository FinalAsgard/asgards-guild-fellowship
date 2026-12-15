local _, addon = ...

-- Which guilds make up the Fellowship. Guilds are equal peers: two link
-- once an officer of each lists the other (mutual listing), and a guild
-- joins through any linked guild that lists it back, so three guilds can
-- chain. One linked guild may be marked home.
--
-- Everything lives in officer cards (CardRules' "fellowship", tier 4), one
-- per fact, so two officers listing different guilds at once never undo
-- each other:
--   list:<from>|<to>  "1" while guild <from> lists guild <to>, "" once it
--                     doesn't (a tombstone, so it beats the older listing)
--   tag:<guild>       the guild's short tag on the Roster ("AG")
--   home              the home guild's name ("" for none)
--   mainInHome        "1" while a player's main must be in the home guild
--   channel           "<name>:<password>": the hidden custom channel the
--                     linked guilds' add-ons share (see FellowshipNetwork),
--                     made by an officer's add-on once 2+ guilds link
--   greater           "1" while the Fellowship has joined the Greater
--                     Fellowship (see PartnerLinks)
--   partner:<guild>   "1" while the Fellowship lists <guild> as a partner,
--                     "" once it doesn't
--   ignored:<guild>   "1" while the Fellowship ignores <guild>'s partner
--                     request, "" once it doesn't
-- The newest card per subject wins (value time, then author), wherever it
-- was held, so every add-on settles on the same Fellowship.
--
-- Pure: Resolve takes the cards and our guild's name.
local FellowshipLinks = {
    KIND = "fellowship",
    HOME_SUBJECT = "home",
    MAIN_IN_HOME_SUBJECT = "mainInHome",
    CHANNEL_SUBJECT = "channel",
    GREATER_SUBJECT = "greater",
    -- A made channel's name: CHANNEL_PREFIX and CHANNEL_LETTERS random
    -- letters and digits; its password PASSWORD_LETTERS of them.
    CHANNEL_PREFIX = "AGF",
    CHANNEL_LETTERS = 12,
    PASSWORD_LETTERS = 12,
    -- The game's longest channel name.
    MAX_CHANNEL = 31,
    -- The game's own limit on a guild's name, in letters; bytes allow
    -- accented ones.
    MAX_GUILD_BYTES = 48,
    MAX_TAG = 6,
    STATUS_SELF = "self",
    STATUS_LINKED = "linked",
    STATUS_WAITING = "waiting",
    STATUS_INCOMING = "incoming",
}
addon.FellowshipLinks = FellowshipLinks

-- Status order in the list: ours, then linked, waiting and incoming.
local STATUS_ORDER = { self = 1, linked = 2, waiting = 3, incoming = 4 }

local function isText(value)
    return type(value) == "string" and value ~= ""
end

-- Whether `name` can be a guild's name: text, not too long, and free of
-- the characters subjects use to split.
function FellowshipLinks.IsGuildName(name)
    return isText(name) and #name <= FellowshipLinks.MAX_GUILD_BYTES and string.find(name, "[|\30\31]") == nil
        and string.find(name, "%S") ~= nil
end

-- Whether `tag` can be a guild's tag.
function FellowshipLinks.IsTag(tag)
    return isText(tag) and #tag <= FellowshipLinks.MAX_TAG and string.find(tag, "|", 1, true) == nil
        and string.find(tag, "%S") ~= nil
end

-- A guild's name as typed: spaces round it and runs of spaces inside it
-- dropped. Nil when it can't be a guild's name.
function FellowshipLinks.Tidy(name)
    if type(name) ~= "string" then
        return nil
    end
    local tidied = string.gsub(string.gsub(name, "^%s+", ""), "%s+$", "")
    tidied = string.gsub(tidied, "%s+", " ")
    return FellowshipLinks.IsGuildName(tidied) and tidied or nil
end

-- The tag a guild has until an officer sets one: its words' initials
-- ("Asgard's Guild" -> "AG"), or a one-word name's first three letters.
function FellowshipLinks.DefaultTag(name)
    if not isText(name) then
        return ""
    end
    local initials, words = {}, 0
    local word
    for word in string.gmatch(name, "%S+") do
        words = words + 1
        local letter = string.match(word, "%w")
        if letter ~= nil then
            table.insert(initials, string.upper(letter))
        end
    end
    if words <= 1 then
        return string.sub(string.gsub(name, "%W", ""), 1, 3)
    end
    return string.sub(table.concat(initials), 1, FellowshipLinks.MAX_TAG)
end

function FellowshipLinks.ListSubject(from, to)
    return "list:" .. from .. "|" .. to
end

function FellowshipLinks.TagSubject(guild)
    return "tag:" .. guild
end

function FellowshipLinks.PartnerSubject(guild)
    return "partner:" .. guild
end

function FellowshipLinks.IgnoredSubject(guild)
    return "ignored:" .. guild
end

-- What a fellowship card's subject is about: "list", from, to; "tag",
-- guild; "partner", guild; "ignored", guild; "home"; "mainInHome"; "channel"; "greater"; or
-- nil.
function FellowshipLinks.ParseSubject(subject)
    if subject == FellowshipLinks.HOME_SUBJECT or subject == FellowshipLinks.MAIN_IN_HOME_SUBJECT
        or subject == FellowshipLinks.CHANNEL_SUBJECT or subject == FellowshipLinks.GREATER_SUBJECT
    then
        return subject
    end
    if type(subject) ~= "string" then
        return nil
    end
    local from, to = string.match(subject, "^list:([^|]+)|([^|]+)$")
    if from ~= nil and FellowshipLinks.IsGuildName(from) and FellowshipLinks.IsGuildName(to) and from ~= to then
        return "list", from, to
    end
    local guild = string.match(subject, "^tag:(.+)$")
    if guild ~= nil and FellowshipLinks.IsGuildName(guild) then
        return "tag", guild
    end
    guild = string.match(subject, "^partner:(.+)$")
    if guild ~= nil and FellowshipLinks.IsGuildName(guild) then
        return "partner", guild
    end
    guild = string.match(subject, "^ignored:(.+)$")
    if guild ~= nil and FellowshipLinks.IsGuildName(guild) then
        return "ignored", guild
    end
    return nil
end

-- Whether `card`'s subject and value make sense for a fellowship card.
function FellowshipLinks.IsValid(card)
    local what = FellowshipLinks.ParseSubject(card.s)
    if what == "list" or what == "partner" or what == "ignored" or what == FellowshipLinks.MAIN_IN_HOME_SUBJECT
        or what == FellowshipLinks.GREATER_SUBJECT
    then
        return card.v == "1" or card.v == ""
    end
    if what == "tag" then
        return FellowshipLinks.IsTag(card.v)
    end
    if what == FellowshipLinks.HOME_SUBJECT then
        return card.v == "" or FellowshipLinks.IsGuildName(card.v)
    end
    if what == FellowshipLinks.CHANNEL_SUBJECT then
        return FellowshipLinks.ParseChannel(card.v) ~= nil
    end
    return false
end

-- A channel card's value as its name and password, or nil.
function FellowshipLinks.ParseChannel(value)
    if type(value) ~= "string" then
        return nil
    end
    local name, password = string.match(value, "^(%a%w+):(%w+)$")
    if name == nil or #name > FellowshipLinks.MAX_CHANNEL or #password > FellowshipLinks.MAX_CHANNEL then
        return nil
    end
    return name, password
end

local ALPHABET = "abcdefghijklmnopqrstuvwxyz0123456789"

-- A new channel name and password, from `random(low, high)` (a whole
-- number from low to high).
function FellowshipLinks.NewChannel(random)
    local function letters(count)
        local picked = {}
        local index
        for index = 1, count do
            local at = random(1, #ALPHABET)
            picked[index] = string.sub(ALPHABET, at, at)
        end
        return table.concat(picked)
    end
    return FellowshipLinks.CHANNEL_PREFIX .. letters(FellowshipLinks.CHANNEL_LETTERS),
        letters(FellowshipLinks.PASSWORD_LETTERS)
end

local function card(subject, value, author, now)
    return { k = FellowshipLinks.KIND, s = subject, v = value, t = now, a = author, g = now }
end

-- Guild `from` lists (or, `listed` false, stops listing) guild `to`.
function FellowshipLinks.ListCard(from, to, listed, author, now)
    return card(FellowshipLinks.ListSubject(from, to), listed and "1" or "", author, now)
end

function FellowshipLinks.TagCard(guild, tag, author, now)
    return card(FellowshipLinks.TagSubject(guild), tag, author, now)
end

-- `guild` becomes home, or none with nil.
function FellowshipLinks.HomeCard(guild, author, now)
    return card(FellowshipLinks.HOME_SUBJECT, guild or "", author, now)
end

function FellowshipLinks.MainInHomeCard(on, author, now)
    return card(FellowshipLinks.MAIN_IN_HOME_SUBJECT, on and "1" or "", author, now)
end

function FellowshipLinks.ChannelCard(name, password, author, now)
    return card(FellowshipLinks.CHANNEL_SUBJECT, name .. ":" .. password, author, now)
end

-- The newest valid fellowship card per subject among `cards`: subject ->
-- card.
function FellowshipLinks.Newest(cards)
    local held = {}
    local index
    for index = 1, #(cards or {}) do
        local candidate = cards[index]
        if type(candidate) == "table" and candidate.k == FellowshipLinks.KIND and addon.CardStore.IsCard(candidate)
            and FellowshipLinks.IsValid(candidate)
        then
            local current = held[candidate.s]
            if current == nil or addon.CardStore.IsNewerStamp(candidate.t, candidate.a, current.t, current.a) then
                held[candidate.s] = candidate
            end
        end
    end
    return held
end

-- The Fellowship as `ours` (our guild's name) sees it from `cards` (any
-- fellowship cards, from any guild's store):
--   ours        our guild's name
--   guilds      a list, ours first, then linked, waiting and incoming
--               guilds (each by name): { name, status, tag, home,
--               listedAt, listedBy (our newest listing of it),
--               listsUsAt (its newest listing of us) }
--   linked      set of the linked guilds' names, ours included
--   linkedCount how many guilds are linked, ours included
--   home        the home guild's name, only while it's linked; else nil
--   mainInHome  whether the switch is on (it only bites with a home)
--   channel     { name, password } of the Fellowship's channel (the
--               newest card's), only while 2+ guilds are linked; else nil
function FellowshipLinks.Resolve(ours, cards)
    local held = FellowshipLinks.Newest(cards)
    -- Who lists whom, from the live listings.
    local lists = {}
    local subject, chosen
    for subject, chosen in pairs(held) do
        local what, from, to = FellowshipLinks.ParseSubject(subject)
        if what == "list" and chosen.v == "1" then
            lists[from] = lists[from] or {}
            lists[from][to] = chosen
        end
    end
    local function mutual(a, b)
        return lists[a] ~= nil and lists[a][b] ~= nil and lists[b] ~= nil and lists[b][a] ~= nil
    end

    -- Linked: every guild reached from ours through mutual pairs.
    local linked, count = { [ours] = true }, 1
    local queue = { ours }
    while #queue > 0 do
        local guild = table.remove(queue, 1)
        local other
        for other in pairs(lists[guild] or {}) do
            if not linked[other] and mutual(guild, other) then
                linked[other] = true
                count = count + 1
                table.insert(queue, other)
            end
        end
    end

    local entries, byName = {}, {}
    local function entry(name, status)
        if byName[name] ~= nil then
            return
        end
        local tagCard = held[FellowshipLinks.TagSubject(name)]
        local ourListing = lists[ours] and lists[ours][name] or nil
        local theirListing = lists[name] and lists[name][ours] or nil
        byName[name] = {
            name = name,
            status = status,
            tag = tagCard and tagCard.v or FellowshipLinks.DefaultTag(name),
            listedAt = ourListing and ourListing.t or nil,
            listedBy = ourListing and addon.CardStore.FirstAuthor(ourListing) or nil,
            listsUsAt = theirListing and theirListing.t or nil,
        }
        table.insert(entries, byName[name])
    end
    entry(ours, FellowshipLinks.STATUS_SELF)
    local name
    for name in pairs(linked) do
        entry(name, FellowshipLinks.STATUS_LINKED)
    end
    for name in pairs(lists[ours] or {}) do
        entry(name, FellowshipLinks.STATUS_WAITING)
    end
    local from, listed
    for from, listed in pairs(lists) do
        if listed[ours] ~= nil then
            entry(from, FellowshipLinks.STATUS_INCOMING)
        end
    end
    table.sort(entries, function(a, b)
        if STATUS_ORDER[a.status] ~= STATUS_ORDER[b.status] then
            return STATUS_ORDER[a.status] < STATUS_ORDER[b.status]
        end
        return a.name < b.name
    end)

    local homeCard = held[FellowshipLinks.HOME_SUBJECT]
    local home = homeCard and homeCard.v ~= "" and linked[homeCard.v] and homeCard.v or nil
    local index
    for index = 1, #entries do
        entries[index].home = entries[index].name == home
    end
    local switch = held[FellowshipLinks.MAIN_IN_HOME_SUBJECT]
    local channelCard = held[FellowshipLinks.CHANNEL_SUBJECT]
    local channel
    if channelCard ~= nil and count >= 2 then
        local channelName, password = FellowshipLinks.ParseChannel(channelCard.v)
        channel = { name = channelName, password = password }
    end
    return {
        channel = channel,
        ours = ours,
        guilds = entries,
        linked = linked,
        linkedCount = count,
        home = home,
        mainInHome = switch ~= nil and switch.v == "1",
    }
end

-- Each FellowshipStore's last realm view: store -> { stamp, view }.
local realmViews = setmetatable({}, { __mode = "k" })

-- Guild `guild`'s ({ name, realm }) Fellowship as the fellowship cards
-- held on its realm say (every partition `store`, a FellowshipStore,
-- holds): Resolve over the realm's listings and the cards of our guild and
-- the guilds linked with it, with `cards` (those cards, for PartnerLinks)
-- added. The same view until a fellowship card changes anywhere
-- (CardStore.KindRevision: by this add-on; the realm's card stamp: in
-- saved data, by anyone) or the guild does: read-only for callers.
-- `fresh` works it out again regardless, leaving the kept one be.
function FellowshipLinks.RealmView(store, guild, fresh)
    local stamp = tostring(guild.name) .. "#" .. tostring(guild.realm) .. "#"
        .. addon.CardStore.KindRevision(FellowshipLinks.KIND) .. "#"
        .. store:RealmCardStamp(guild, FellowshipLinks.KIND)
    local cached = realmViews[store]
    if not fresh and cached ~= nil and cached.stamp == stamp then
        return cached.view
    end
    local cards = {}
    store:EachRealmCard(guild, FellowshipLinks.KIND, function(card, from)
        table.insert(cards, { card = card, from = from })
    end)
    local all = {}
    local index
    for index = 1, #cards do
        all[index] = cards[index].card
    end
    local linked = FellowshipLinks.Resolve(guild.name, all).linked
    local ours = {}
    for index = 1, #cards do
        local card = cards[index].card
        if string.sub(card.s, 1, 5) == "list:" or cards[index].from == guild.name or linked[cards[index].from] then
            table.insert(ours, card)
        end
    end
    local view = FellowshipLinks.Resolve(guild.name, ours)
    view.cards = ours
    if not fresh then
        realmViews[store] = { stamp = stamp, view = view }
    end
    return view
end
