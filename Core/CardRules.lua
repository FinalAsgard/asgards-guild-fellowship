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
-- Whatever the kind, a card signed further ahead of server time than
-- FUTURE_SECONDS is refused, so nobody can plant one that beats every real
-- edit.
--
-- Pure: the officer rule and the clock are passed in.
--   isOfficer(key) -> boolean, as the roster stands now
--   now()          -> server time in seconds, or nil
local CardRules = {
    KIND_BELONGS = "belongs",
    KIND_MAIN = "main",
    KIND_ALIAS = "alias",
    KIND_DECLARED = "declared",
    -- The guild's official roster was published (see Migration): from then
    -- on its players are built from cards alone.
    KIND_ORIGIN = "origin",
    WRITER_OFFICER = "officer",
    -- Enough for clocks that disagree a little.
    FUTURE_SECONDS = 300,
    -- The same limit "Set alias…" enforces.
    MAX_ALIAS_LENGTH = 48,
    REFUSED_UNKNOWN = "this add-on doesn't know that kind of card",
    REFUSED_FUTURE = "it's dated in the future",
    REFUSED_NOT_OFFICER = "its author isn't an officer",
    REFUSED_NO_CLOCK = "the server time isn't known yet",
    REFUSED_VALUE = "its value is invalid",
}
addon.CardRules = CardRules

-- Each kind's writer and tier.
CardRules.KINDS = {
    [CardRules.KIND_BELONGS] = { writer = CardRules.WRITER_OFFICER, tier = 1 },
    [CardRules.KIND_MAIN] = { writer = CardRules.WRITER_OFFICER, tier = 1 },
    [CardRules.KIND_ALIAS] = { writer = CardRules.WRITER_OFFICER, tier = 1 },
    [CardRules.KIND_DECLARED] = { writer = CardRules.WRITER_OFFICER, tier = 1 },
}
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

local Rules = {}
Rules.__index = Rules

function CardRules.Create(options)
    return setmetatable({
        isOfficer = options.isOfficer,
        now = options.now,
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
    -- A belongs-to or main card always names something.
    if card.v == "" then
        return CardRules.REFUSED_VALUE
    end
    return nil
end

-- Whether a card that just arrived may be merged: true, or false and why
-- not.
function Rules:Judge(card)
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
    if rule.writer == CardRules.WRITER_OFFICER and not self.isOfficer(card.a) then
        return false, CardRules.REFUSED_NOT_OFFICER
    end
    return true
end

-- Whether this add-on's user, `author`, may write a card of `kind` now.
function Rules:MayWrite(kind, author)
    local rule = CardRules.KINDS[kind]
    if rule == nil then
        return false
    end
    if rule.writer == CardRules.WRITER_OFFICER then
        return self.isOfficer(author) == true
    end
    return false
end
