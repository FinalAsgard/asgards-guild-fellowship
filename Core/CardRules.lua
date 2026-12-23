local _, addon = ...

-- Who may write each kind of card (CardStore), judged once, when a card
-- arrives, and never again: a card an officer signed stays accepted after
-- they're demoted or leave, so add-ons that already hold it never come to
-- disagree about it.
--
-- The roster's cards are officers' (tier 1, who's who):
--   belongs  subject: a character key    value: its player's identity
--   main     subject: a player identity  value: the main's character key
--   alias    subject: a player identity  value: the alias ("" for none)
--   declared subject: a player identity  value: the character key the
--                                         player declared its main ("" for none)
--
-- A player's identity is the same on every add-on. A character no card
-- places is its own player, whose identity is its own key.
--
-- Profile cards are a character's own (subject: a character key):
--   roles        tier 2, the roles it's willing to play ("tank,healer"; "" for none)
--   discordAlias tier 2, the player's nickname on the guild's Discord
--                server ("" clears it; two players may share one)
--   discord      tier 2, the player's Discord ID: their real Discord name
--                ("" clears it), unique to one player
--   location     tier 3, where the player is
--   bio          tier 3, the player's bio
-- Only the character itself, or one of its account mates (proven by both
-- mates cards, see AccountMates), writes its roles, and only an officer the
-- Discord ID (on that player's main). The Discord alias, location and bio
-- may be written by the character itself or by an officer, for a
-- guildmate (on that player's main). The player's value is the newest
-- across its characters. A Discord ID a character wrote for itself before
-- officers alone could (DISCORD_ID_OFFICER_SINCE) still counts.
--
-- The Discord bridge (see DiscordSightings), each about a character (the
-- player's main when written); the player's value comes from all of its
-- characters:
--   dmember tier 2, an officer's: the Discord member ID anchored to the
--           player ("" for none). It locks the player's Discord ID.
--   dfirst  tier 3, anyone's: the player was first seen talking from
--           Discord at the card's time, by its author; the value is the
--           linked character's key ("" when unknown). The earliest wins.
--   dseen   tier 3, anyone's: the same, for the newest sighting.
--   dreset  tier 3, an officer's: the character's sightings up to the
--           card's time no longer count ("1"): they went with the other
--           side of a split (see DiscordSightings:Split).
-- And two officers' cards (tier 4), each about a member and a character
-- (subject member ID .. "|" .. character key):
--   doffer  the bridge saw the member on a character of another player
--           ("char"), or under another player's Discord ID ("id", the
--           character being that player's main): "<type>:<reporter
--           key>:<Discord ID>". Officers merge, or say Different people.
--   dsplit  the member and the character are different people ("1", ""
--           for none): the bridge never links or offers that pair.
--
-- Account mates (see AccountMates), tier 2, a character's own: the guild
-- characters its WoW account has logged in on with the add-on, as a
-- sorted, comma-separated list of keys.
--
-- Requests and receipts (see RequestEngine), tier 2: a request is its
-- requester's own (its subject starts with the requester's key), a
-- receipt an officer's.
--
-- Linked guilds (tier 3, anyone's; see MembershipCards):
--   member  subject: a character key  value: its membership facts in its
--                                       guild, as that guild's add-ons saw them
--   ranks   subject: a guild's name     value: its rank names
--
-- The origin (subject "guild") says the guild's official roster was
-- published, and by whom; the earliest wins, then the lesser author. A
-- roster card converted from v1 (stamped CONVERTED_TIME) counts only when
-- its author published the origin this add-on holds, so two officers'
-- conversions are never mixed (see Migration).
--
-- Adoption: a card that counts only from an officer stays valid where it's
-- held after its signer is demoted or leaves, but a fresh install would
-- refuse it. A current officer re-signs it (Adopt): the same value and
-- value time, a new signer and signing time, and the first author kept,
-- so it never beats a newer edit, and two officers adopting the same card
-- settle on the same one.
--
-- Whatever the kind, a card signed further ahead of server time than
-- FUTURE_SECONDS is refused, so nobody can plant one that beats every real
-- edit.
--
-- Pure: the officer rule and the clock are passed in.
--   isOfficer(key) -> boolean, as the roster stands now (and, for
--                     adoption, whether a card's signer still is one)
--   now()          -> server time in seconds, or nil
--   origin()       -> the origin card this add-on holds, or nil
--   isMember(key)  -> whether `key` is a member of our guild (default: yes)
--   ourGuild()     -> our guild's name, or nil
--   sameAccount(a, b) -> whether characters `a` and `b` are proven to
--                     share a WoW account (default: no)
--
-- Linked guilds: a fellowship card (FellowshipLinks) whose author isn't a
-- member of our guild comes from another guild's officer, who can't be
-- judged here before membership crosses (it's how two guilds' add-ons find
-- each other, see FellowshipNetwork): it's accepted, unless it's a listing
-- made in our guild's name.
local CardRules = {
    KIND_BELONGS = "belongs",
    KIND_MAIN = "main",
    KIND_ALIAS = "alias",
    KIND_DECLARED = "declared",
    -- The guild's official roster was published (see Migration): from then
    -- on its players are built from cards alone.
    KIND_ORIGIN = "origin",
    KIND_ROLES = "roles",
    KIND_DISCORD = "discord",
    KIND_DISCORD_ALIAS = "discordAlias",
    KIND_DISCORD_MEMBER = "dmember",
    KIND_DISCORD_FIRST = "dfirst",
    KIND_DISCORD_SEEN = "dseen",
    KIND_DISCORD_RESET = "dreset",
    KIND_DISCORD_OFFER = "doffer",
    KIND_DISCORD_SPLIT = "dsplit",
    KIND_LOCATION = "location",
    KIND_BIO = "bio",
    KIND_MATES = "mates",
    KIND_REQUEST = "request",
    KIND_RANK_REQUIREMENT = "rankreq",
    KIND_SETTING = "setting",
    KIND_DATE = "date",
    KIND_LOG_ENTRY = "logentry",
    KIND_TICK = "tick",
    -- Which guilds are linked into the Fellowship (FellowshipLinks).
    KIND_FELLOWSHIP = "fellowship",
    -- Linked guilds' membership and rank lists (MembershipCards).
    KIND_MEMBER = "member",
    KIND_RANKS = "ranks",
    -- Officers' eyes only: the Guild Log and promotion ticks and snoozes.
    -- Its cards travel only on the officer channel, and only officers'
    -- add-ons keep them.
    OFFICER_TIER = 5,
    KIND_WELCOMED = "welcomed",
    KIND_RECEIPT = "receipt",
    WRITER_OFFICER = "officer",
    -- Only the character whose request it is.
    WRITER_REQUESTER = "requester",
    -- Only the character the card is about.
    WRITER_SELF = "self",
    -- That character, or an officer.
    WRITER_SELF_OR_OFFICER = "self or officer",
    -- That character, or another on its WoW account (`sameAccount`).
    WRITER_SELF_OR_MATE = "self or mate",
    -- Any guildmate's add-on (a Discord sighting).
    WRITER_ANYONE = "anyone",
    -- The longest Discord member ID or character key a Discord card holds.
    MAX_DISCORD_VALUE = 64,
    -- Enough for clocks that disagree a little.
    FUTURE_SECONDS = 300,
    -- From this server time on (2026-12-04, v1.0), only officers write the
    -- Discord ID: one a character wrote for itself before then still counts.
    DISCORD_ID_OFFICER_SINCE = 1796342400,
    -- The same limit "Set alias…" enforces.
    MAX_ALIAS_LENGTH = 48,
    REFUSED_UNKNOWN = "this add-on doesn't know that kind of card",
    REFUSED_FUTURE = "it's dated in the future",
    REFUSED_NOT_OFFICER = "its author isn't an officer",
    REFUSED_NOT_SELF = "its author isn't the character it's about",
    REFUSED_NO_CLOCK = "the server time isn't known yet",
    REFUSED_VALUE = "its value is invalid",
    REFUSED_NOT_ORIGIN = "it was converted by an officer whose official roster lost",
    REFUSED_COMPACTED = "another card already holds everything this Guild Log copy does",
    -- The origin's subject: there's one per guild.
    ORIGIN_SUBJECT = "guild",
    -- The value time of every card converted from v1 data: older than any
    -- real edit, so any edit made after launch wins over it.
    CONVERTED_TIME = 1,
}
addon.CardRules = CardRules

-- Each kind's writer and tier, and whether it's Fellowship-wide
-- (`fellowship`): the same for every linked guild, so it also syncs over
-- the Fellowship's channel (see FellowshipNetwork). The others (the
-- origin, requests and receipts, and officers' bookkeeping) are each
-- guild's own and sync over guild chat alone. `roster`: the roster
-- projection reads it (requests and receipts through its overlay), so
-- merging one rebuilds the roster.
CardRules.KINDS = {
    [CardRules.KIND_BELONGS] = { writer = CardRules.WRITER_OFFICER, tier = 1, fellowship = true, roster = true },
    [CardRules.KIND_MAIN] = { writer = CardRules.WRITER_OFFICER, tier = 1, fellowship = true, roster = true },
    [CardRules.KIND_ALIAS] = { writer = CardRules.WRITER_OFFICER, tier = 1, fellowship = true, roster = true },
    [CardRules.KIND_DECLARED] = { writer = CardRules.WRITER_OFFICER, tier = 1, fellowship = true, roster = true },
    [CardRules.KIND_ORIGIN] = { writer = CardRules.WRITER_OFFICER, tier = 1, roster = true },
    [CardRules.KIND_ROLES] = { writer = CardRules.WRITER_SELF_OR_MATE, tier = 2, fellowship = true, roster = true },
    [CardRules.KIND_DISCORD] = { writer = CardRules.WRITER_OFFICER, tier = 2, fellowship = true, roster = true },
    [CardRules.KIND_DISCORD_ALIAS] = { writer = CardRules.WRITER_SELF_OR_OFFICER, tier = 2, fellowship = true,
        roster = true },
    [CardRules.KIND_DISCORD_MEMBER] = { writer = CardRules.WRITER_OFFICER, tier = 2, fellowship = true },
    [CardRules.KIND_DISCORD_FIRST] = { writer = CardRules.WRITER_ANYONE, tier = 3, fellowship = true },
    [CardRules.KIND_DISCORD_SEEN] = { writer = CardRules.WRITER_ANYONE, tier = 3, fellowship = true },
    [CardRules.KIND_DISCORD_RESET] = { writer = CardRules.WRITER_OFFICER, tier = 3, fellowship = true },
    [CardRules.KIND_DISCORD_OFFER] = { writer = CardRules.WRITER_OFFICER, tier = 4, fellowship = true },
    [CardRules.KIND_DISCORD_SPLIT] = { writer = CardRules.WRITER_OFFICER, tier = 4, fellowship = true },
    [CardRules.KIND_LOCATION] = { writer = CardRules.WRITER_SELF_OR_OFFICER, tier = 3, fellowship = true,
        roster = true },
    [CardRules.KIND_BIO] = { writer = CardRules.WRITER_SELF_OR_OFFICER, tier = 3, fellowship = true,
        roster = true },
    [CardRules.KIND_MATES] = { writer = CardRules.WRITER_SELF, tier = 2, fellowship = true },
    [CardRules.KIND_REQUEST] = { writer = CardRules.WRITER_REQUESTER, tier = 2, roster = true },
    -- Officers' bookkeeping (tier 4): promotion requirements and rank
    -- settings (RankRequirements). Each guild has its own: only those
    -- that name their guild cross the Fellowship (CrossesFellowship).
    [CardRules.KIND_RANK_REQUIREMENT] = { writer = CardRules.WRITER_OFFICER, tier = 4, fellowship = true },
    -- ... the guild ad and Welcome mail settings (RecruitConfig), and who
    -- was welcomed (GuildWelcome).
    [CardRules.KIND_SETTING] = { writer = CardRules.WRITER_OFFICER, tier = 4 },
    [CardRules.KIND_WELCOMED] = { writer = CardRules.WRITER_OFFICER, tier = 4 },
    -- ... and membership dates (MembershipDates).
    [CardRules.KIND_DATE] = { writer = CardRules.WRITER_OFFICER, tier = 4 },
    -- ... and the guilds the Fellowship links (FellowshipLinks).
    [CardRules.KIND_FELLOWSHIP] = { writer = CardRules.WRITER_OFFICER, tier = 4, fellowship = true },
    [CardRules.KIND_LOG_ENTRY] = { writer = CardRules.WRITER_OFFICER, tier = 5, officerOnly = true },
    [CardRules.KIND_TICK] = { writer = CardRules.WRITER_OFFICER, tier = 5, officerOnly = true },
    [CardRules.KIND_RECEIPT] = { writer = CardRules.WRITER_OFFICER, tier = 2, roster = true },
    -- Linked guilds' membership (tier 3, with the other cards anyone
    -- writes): any add-on user's word on their own guild, the newest scan
    -- winning.
    [CardRules.KIND_MEMBER] = { writer = CardRules.WRITER_ANYONE, tier = 3, fellowship = true },
    [CardRules.KIND_RANKS] = { writer = CardRules.WRITER_ANYONE, tier = 3, fellowship = true },
}
-- The profile's kinds that carry text, each a FellowshipStore profile
-- field of the same name.
CardRules.TEXT_KINDS = {
    CardRules.KIND_DISCORD, CardRules.KIND_DISCORD_ALIAS, CardRules.KIND_LOCATION, CardRules.KIND_BIO,
}

-- The roles a roles card's value names, as a list, or nil when it isn't
-- one.
function CardRules.RolesOf(value)
    local roles = {}
    if type(value) ~= "string" then
        return nil
    end
    local role
    for role in string.gmatch(value, "[^,]+") do
        table.insert(roles, role)
    end
    if table.concat(roles, ",") ~= value or not addon.FellowshipStore.IsRoleList(roles) then
        return nil
    end
    return roles
end
-- The tiers that hold kinds, in the order catch-up works them (who's who
-- first).
function CardRules.Tiers()
    local seen, tiers = {}, {}
    local kind, rule
    for kind, rule in pairs(CardRules.KINDS) do
        if not seen[rule.tier] then
            seen[rule.tier] = true
            table.insert(tiers, rule.tier)
        end
    end
    table.sort(tiers)
    return tiers
end

-- Whether `kind`'s cards are officers' eyes only.
function CardRules.IsOfficerOnly(kind)
    local rule = CardRules.KINDS[kind]
    return rule ~= nil and rule.officerOnly == true
end

-- Whether `kind`'s cards are Fellowship-wide.
function CardRules.IsFellowshipWide(kind)
    local rule = CardRules.KINDS[kind]
    return rule ~= nil and rule.fellowship == true
end

-- Whether `kind`'s cards can change the roster projection.
function CardRules.AffectsRoster(kind)
    local rule = CardRules.KINDS[kind]
    return rule ~= nil and rule.roster == true
end

-- Whether `card` crosses the Fellowship's channel: a Fellowship-wide
-- kind's, except a requirement that names no guild (from before guilds
-- linked), which only its own guild's chat carries.
function CardRules.CrossesFellowship(card)
    if type(card) ~= "table" or not CardRules.IsFellowshipWide(card.k) then
        return false
    end
    return card.k ~= CardRules.KIND_RANK_REQUIREMENT or addon.RankRequirements.GuildOfCard(card) ~= nil
end

-- The Fellowship-wide kinds, as a set.
function CardRules.FellowshipKinds()
    local kinds = {}
    local kind, rule
    for kind, rule in pairs(CardRules.KINDS) do
        if rule.fellowship then
            kinds[kind] = true
        end
    end
    return kinds
end

-- Whether tier `tier` is the officers-only one.
function CardRules.IsOfficerTier(tier)
    return tier == CardRules.OFFICER_TIER
end

-- The kinds in tier `tier`, sorted.
function CardRules.KindsOf(tier)
    local kinds = {}
    local kind, rule
    for kind, rule in pairs(CardRules.KINDS) do
        if rule.tier == tier then
            table.insert(kinds, kind)
        end
    end
    table.sort(kinds)
    return kinds
end

-- The roster's kinds, in the order RosterProjection reads them.
CardRules.ROSTER_KINDS = {
    CardRules.KIND_BELONGS, CardRules.KIND_MAIN, CardRules.KIND_ALIAS, CardRules.KIND_DECLARED,
}

-- Whether `card` is a Discord ID a character wrote for itself before only
-- officers could: it counts as its own, as it did then.
function CardRules.IsOwnEarlyDiscordId(card)
    return CardRules.IsOwnEarlyDiscordIdHeld(card.k, card.s, card)
end

-- The same, for a held entry ({ a, t, ... }) of `kind` about `subject`, so
-- no card has to be built to ask.
function CardRules.IsOwnEarlyDiscordIdHeld(kind, subject, held)
    return kind == CardRules.KIND_DISCORD and held.a == subject and type(held.t) == "number"
        and held.t < CardRules.DISCORD_ID_OFFICER_SINCE
end

-- Who may write the card: its kind's writer, or the character itself for
-- an early Discord ID of its own.
local function writerOfHeld(kind, subject, held, rule)
    if CardRules.IsOwnEarlyDiscordIdHeld(kind, subject, held) then
        return CardRules.WRITER_SELF
    end
    return rule.writer
end

local function writerOf(card, rule)
    return writerOfHeld(card.k, card.s, card, rule)
end

local Rules = {}
Rules.__index = Rules

function CardRules.Create(options)
    return setmetatable({
        isOfficer = options.isOfficer,
        now = options.now,
        origin = options.origin or function()
            return nil
        end,
        isMember = options.isMember or function()
            return true
        end,
        ourGuild = options.ourGuild or function()
            return nil
        end,
        sameAccount = options.sameAccount or function()
            return false
        end,
        -- Whether a Guild Log entry card is a copy compaction drops, given
        -- the cards that arrived with it (GuildLog.Compacted).
        compacted = options.compacted or function()
            return false
        end,
    }, Rules)
end

local function valueProblem(card)
    if card.k == CardRules.KIND_ALIAS then
        if #card.v > CardRules.MAX_ALIAS_LENGTH then
            return CardRules.REFUSED_VALUE
        end
        return nil
    end
    if card.k == CardRules.KIND_DECLARED then
        return nil
    end
    if card.k == CardRules.KIND_LOG_ENTRY then
        return addon.GuildLog.EntryOf(card) == nil and CardRules.REFUSED_VALUE or nil
    end
    if card.k == CardRules.KIND_TICK then
        return addon.PromotionChecks.RecordOf(card) == nil and CardRules.REFUSED_VALUE or nil
    end
    if card.k == CardRules.KIND_DATE then
        return addon.MembershipDates.FactOfCard(card) == nil and CardRules.REFUSED_VALUE or nil
    end
    if card.k == CardRules.KIND_FELLOWSHIP then
        return not addon.FellowshipLinks.IsValid(card) and CardRules.REFUSED_VALUE or nil
    end
    if card.k == CardRules.KIND_MEMBER or card.k == CardRules.KIND_RANKS then
        return not addon.MembershipCards.IsValid(card) and CardRules.REFUSED_VALUE or nil
    end
    if card.k == CardRules.KIND_SETTING then
        return addon.RecruitConfig.EntryOf(card) == nil and CardRules.REFUSED_VALUE or nil
    end
    if card.k == CardRules.KIND_WELCOMED then
        return addon.GuildWelcome.RecordOf(card) == nil and CardRules.REFUSED_VALUE or nil
    end
    if card.k == CardRules.KIND_RANK_REQUIREMENT then
        return addon.RankRequirements.RecordOf(card) == nil and CardRules.REFUSED_VALUE or nil
    end
    if card.k == CardRules.KIND_MATES then
        local key
        for key in string.gmatch(card.v .. ",", "([^,]*),") do
            if key == "" then
                return CardRules.REFUSED_VALUE
            end
        end
        return nil
    end
    if card.k == CardRules.KIND_REQUEST then
        local engine = addon.RequestEngine
        if engine.ParseSubject(card.s) == nil or (card.v ~= "" and engine.ParseValue(card.v) == nil) then
            return CardRules.REFUSED_VALUE
        end
        return nil
    end
    if card.k == CardRules.KIND_RECEIPT then
        local engine = addon.RequestEngine
        if engine.ParseSubject(card.s) == nil or engine.ParseReceipt(card.v) == nil then
            return CardRules.REFUSED_VALUE
        end
        return nil
    end
    if card.k == CardRules.KIND_ROLES then
        return CardRules.RolesOf(card.v) == nil and CardRules.REFUSED_VALUE or nil
    end
    if card.k == CardRules.KIND_DISCORD_MEMBER or card.k == CardRules.KIND_DISCORD_FIRST
        or card.k == CardRules.KIND_DISCORD_SEEN
    then
        return (#card.v > CardRules.MAX_DISCORD_VALUE or string.find(card.v, "|", 1, true) ~= nil)
            and CardRules.REFUSED_VALUE or nil
    end
    if card.k == CardRules.KIND_DISCORD_OFFER then
        return (card.v ~= "" and addon.RequestEngine.ParseOffer(card.v) == nil) and CardRules.REFUSED_VALUE or nil
    end
    if card.k == CardRules.KIND_DISCORD_SPLIT or card.k == CardRules.KIND_DISCORD_RESET then
        return (card.v ~= "" and card.v ~= "1") and CardRules.REFUSED_VALUE or nil
    end
    if addon.FellowshipStore.PROFILE_FIELDS[card.k] ~= nil then
        return not addon.FellowshipStore.IsProfileText(card.k, card.v) and CardRules.REFUSED_VALUE or nil
    end
    -- A belongs-to or main card always names something.
    if card.v == "" then
        return CardRules.REFUSED_VALUE
    end
    return nil
end

-- Whether a card that just arrived may be merged: true, or false and why
-- not. `alongside`, when given, lists cards that arrived with it, for
-- telling a Guild Log copy (`compacted`).
function Rules:Judge(card, alongside)
    if not addon.CardStore.IsCard(card) then
        return false, addon.CardStore.REFUSED_MALFORMED
    end
    local rule = CardRules.KINDS[card.k]
    if rule == nil then
        return false, CardRules.REFUSED_UNKNOWN
    end
    local now = self.now()
    if now == nil then
        return false, CardRules.REFUSED_NO_CLOCK
    end
    if card.t > now + CardRules.FUTURE_SECONDS or card.g > now + CardRules.FUTURE_SECONDS then
        return false, CardRules.REFUSED_FUTURE
    end
    local problem = valueProblem(card)
    if problem ~= nil then
        return false, problem
    end
    local writer = writerOf(card, rule)
    if card.k == CardRules.KIND_FELLOWSHIP and not self.isOfficer(card.a) and not self.isMember(card.a) then
        local what, from = addon.FellowshipLinks.ParseSubject(card.s)
        if what == "list" and from == self.ourGuild() then
            return false, CardRules.REFUSED_NOT_OFFICER
        end
        return true
    end
    if writer == CardRules.WRITER_OFFICER and not self.isOfficer(card.a) then
        return false, CardRules.REFUSED_NOT_OFFICER
    end
    if writer == CardRules.WRITER_OFFICER and card.k ~= CardRules.KIND_ORIGIN
        and card.t == CardRules.CONVERTED_TIME
    then
        local origin = self.origin()
        if origin ~= nil and addon.CardStore.FirstAuthor(origin) ~= addon.CardStore.FirstAuthor(card) then
            return false, CardRules.REFUSED_NOT_ORIGIN
        end
    end
    if card.k == CardRules.KIND_LOG_ENTRY and self.compacted(card, alongside) then
        return false, CardRules.REFUSED_COMPACTED
    end
    if writer == CardRules.WRITER_SELF and card.a ~= card.s then
        return false, CardRules.REFUSED_NOT_SELF
    end
    if writer == CardRules.WRITER_SELF_OR_OFFICER and card.a ~= card.s and not self.isOfficer(card.a) then
        return false, CardRules.REFUSED_NOT_SELF
    end
    if writer == CardRules.WRITER_SELF_OR_MATE and card.a ~= card.s and not self.sameAccount(card.a, card.s) then
        return false, CardRules.REFUSED_NOT_SELF
    end
    if writer == CardRules.WRITER_REQUESTER and addon.RequestEngine.ParseSubject(card.s) ~= card.a then
        return false, CardRules.REFUSED_NOT_SELF
    end
    return true
end

-- Adoption ---------------------------------------------------------------------

-- Whether `card` counts only from an officer: an officer kind (but for an
-- early Discord ID of a character's own), or a Discord alias, location or
-- bio written for someone else.
function CardRules.NeedsOfficer(card)
    return CardRules.NeedsOfficerHeld(card.k, card.s, card)
end

-- The same, for a held entry ({ a, t, ... }) of `kind` about `subject`:
-- the entry is only read, never copied.
function CardRules.NeedsOfficerHeld(kind, subject, held)
    local rule = CardRules.KINDS[kind]
    if rule == nil then
        return false
    end
    local writer = writerOfHeld(kind, subject, held, rule)
    return writer == CardRules.WRITER_OFFICER
        or (writer == CardRules.WRITER_SELF_OR_OFFICER and held.a ~= subject)
end

-- How many held cards a stepped check reads between two looks at the
-- frame's budget.
CardRules.CHECK_BATCH = 32

-- The work every adoption check shares, for one pass over `store`: the
-- officer answer (`pass.isOfficer`, else the rules', kept per signer for the
-- pass), and the stepping. `pass.checkpoint()`, when given, yields once the
-- frame's budget is spent and answers true once it was resumed;
-- `pass.nowMs()` is a clock in milliseconds; `pass.perf` receives
-- `Bump(name)` and `Max(name, value)` for the counters. All optional: a pass
-- with none of them runs in one go, as before. `pass.skipRoster`: leave out
-- the kinds that change the roster projection (CardRules.AffectsRoster), as
-- before the guild's official roster exists: those wait for it.
local function walk(self, store, pass, visit)
    pass = pass or {}
    local isOfficer = pass.isOfficer or self.isOfficer
    local answers = {}
    local function officer(key)
        local answer = answers[key]
        if answer == nil then
            answer = isOfficer(key) == true
            answers[key] = answer
        end
        return answer
    end
    local nowMs = pass.nowMs
    local startedAt = nowMs and nowMs() or nil
    local steps, sinceLook = 1, 0
    local kind
    local stop = false
    local kinds = {}
    for kind in pairs(CardRules.KINDS) do
        if not (pass.skipRoster == true and CardRules.AffectsRoster(kind)) then
            table.insert(kinds, kind)
        end
    end
    for _, kind in ipairs(kinds) do
        -- A kind's entries are listed first (the store's own entries, not
        -- copies), then worked through across steps: a card merged while the
        -- check waits can't disturb the walk.
        local subjects, entries, count = {}, {}, 0
        store:EachHeld(kind, function(subject, held)
            count = count + 1
            subjects[count], entries[count] = subject, held
        end)
        local index
        for index = 1, count do
            if visit(kind, subjects[index], entries[index], officer) == false then
                stop = true
                break
            end
            sinceLook = sinceLook + 1
            if pass.checkpoint ~= nil and sinceLook >= CardRules.CHECK_BATCH then
                sinceLook = 0
                local before = nowMs and nowMs() or nil
                if pass.checkpoint() == true then
                    steps = steps + 1
                    if pass.perf ~= nil and before ~= nil and startedAt ~= nil then
                        pass.perf.Max("longestStepMs", before - startedAt)
                    end
                    startedAt = nowMs and nowMs() or nil
                end
            end
        end
        if stop then
            break
        end
    end
    if pass.perf ~= nil then
        pass.perf.Bump("orphanPasses")
        pass.perf.Bump("orphanSteps", steps)
        local finished = nowMs and nowMs() or nil
        if finished ~= nil and startedAt ~= nil then
            pass.perf.Max("longestStepMs", finished - startedAt)
        end
    end
end

-- The cards `store` holds that count only from an officer but whose signer
-- isn't one any more (demoted, or gone): sorted by kind and subject. Each
-- is { k, s, held }, `held` the store's own entry (read only): nothing is
-- copied here, only an adopted card is (Adopt). `pass`: see `walk`.
function Rules:Orphans(store, pass)
    local orphans = {}
    walk(self, store, pass, function(kind, subject, held, officer)
        if CardRules.NeedsOfficerHeld(kind, subject, held) and not officer(held.a) then
            table.insert(orphans, { k = kind, s = subject, held = held })
        end
    end)
    table.sort(orphans, function(a, b)
        if a.k ~= b.k then
            return a.k < b.k
        end
        return a.s < b.s
    end)
    return orphans
end

-- Whether `store` holds any card that counts only from an officer and was
-- signed by a current one: the guild's officers' data is still alive.
function Rules:HasLiveOfficerCards(store, pass)
    local live = false
    walk(self, store, pass, function(kind, subject, held, officer)
        if CardRules.NeedsOfficerHeld(kind, subject, held) and officer(held.a) then
            live = true
            return false
        end
    end)
    return live
end

-- `officer` adopts every orphaned card `store` holds at `now`: each is
-- re-signed with the same value and value time, recorded as adopted from
-- its first author (CardStore.FirstAuthor). Returns the adopted cards.
function Rules:Adopt(store, officer, now, pass)
    local adopted = {}
    local orphans = self:Orphans(store, pass)
    -- The scan may have yielded: an officer demoted meanwhile adopts nothing
    -- (peers would reject cards signed by them).
    local isOfficer = (pass and pass.isOfficer) or self.isOfficer
    if isOfficer ~= nil and isOfficer(officer) ~= true then
        return adopted
    end
    local index
    for index = 1, #orphans do
        local held = orphans[index].held
        -- The check may have waited between steps: a card removed (Guild Log
        -- compaction) or replaced meanwhile isn't adopted.
        if store:StillHeld(orphans[index].k, orphans[index].s, held) then
            local card = { k = orphans[index].k, s = orphans[index].s, v = held.v, t = held.t, a = held.a, g = held.g,
                d = held.d }
            local first = addon.CardStore.FirstAuthor(card)
            -- Always an adoption, even by its first author back (`d` == `a`),
            -- so it orders after the held adoption of the same edit.
            local copy = { k = card.k, s = card.s, v = card.v, t = card.t, a = officer, g = math.max(now, card.g),
                d = first }
            if store:Merge(copy) then
                table.insert(adopted, copy)
            end
        end
    end
    return adopted
end

