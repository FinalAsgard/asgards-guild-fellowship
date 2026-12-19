local test = require("tests.test_helper")

-- Guild sync v2's cards: newest wins, merging in any order ends the same,
-- and who may write a card is judged once, when it arrives.
local NOW = 1790000000
local OFFICER = "toolbox-area52"
local GM = "grandmaster-area52"
local MEMBER = "wrench-area52"

local function load()
    return test.newAddon("Core/FellowshipStore.lua", "Core/CardStore.lua", "Core/CardRules.lua")
end

local function card(fields)
    return {
        k = fields.k or "alias", s = fields.s or "hammer-area52", v = fields.v or "",
        t = fields.t or NOW, a = fields.a or OFFICER, g = fields.g or fields.t or NOW,
    }
end

-- The store's whole content, as one comparable string.
local function dump(store, kinds)
    local cards = store:List(kinds)
    local parts = {}
    local index
    for index = 1, #cards do
        local held = cards[index]
        table.insert(parts, table.concat({ held.k, held.s, held.v, held.t, held.a, held.g }, "|"))
    end
    return table.concat(parts, "\n")
end

-- CardStore -------------------------------------------------------------------

test.test("a written card always beats the one it replaces", function()
    local addon = load()
    local store = addon.CardStore.Create({})

    local first = store:Write("alias", "hammer-area52", "The Tool", OFFICER, NOW)
    test.assertEqual(NOW, first.t)
    test.assertEqual(NOW, first.g)
    -- Written again in the same second, and once from a clock that's behind.
    local second = store:Write("alias", "hammer-area52", "Big Tool", OFFICER, NOW)
    test.assertEqual(NOW + 1, second.t)
    local third = store:Write("alias", "hammer-area52", "Small Tool", GM, NOW - 60)
    test.assertEqual(NOW + 2, third.t)
    test.assertTrue(addon.CardStore.IsNewer(third, second))
    test.assertEqual("Small Tool", store:Value("alias", "hammer-area52"))
    test.assertEqual(GM, store:Get("alias", "hammer-area52").a)
end)

test.test("merge keeps the newer card by value time, then author, then signing time", function()
    local addon = load()
    local store = addon.CardStore.Create({})

    test.assertTrue(store:Merge(card({ v = "A", t = NOW })))
    -- An older value time loses, whoever wrote it.
    local ok, why = store:Merge(card({ v = "Older", t = NOW - 1, a = "zz-area52" }))
    test.assertFalse(ok)
    test.assertEqual(addon.CardStore.REFUSED_OLDER, why)
    -- The same time: the greater author wins.
    test.assertTrue(store:Merge(card({ v = "B", t = NOW, a = "zz-area52" })))
    test.assertFalse(store:Merge(card({ v = "C", t = NOW, a = OFFICER })))
    -- The same time and author: the later signing wins (an adopted card).
    test.assertTrue(store:Merge(card({ v = "B", t = NOW, a = "zz-area52", g = NOW + 5 })))
    test.assertEqual(NOW + 5, store:Get("alias", "hammer-area52").g)
    test.assertEqual("B", store:Value("alias", "hammer-area52"))
end)

test.test("merge is order-independent and idempotent", function()
    local addon = load()
    local authors = { OFFICER, GM, "zz-area52" }
    local cards = {}
    local index
    -- Many cards about a few subjects, with clashing times and authors.
    for index = 1, 60 do
        table.insert(cards, card({
            k = index % 2 == 0 and "alias" or "main",
            s = "player" .. (index % 4),
            v = "value" .. index,
            t = NOW + (index % 5),
            a = authors[(index % 3) + 1],
            g = NOW + (index % 5) + (index % 7),
        }))
    end
    local kinds = { "alias", "main" }
    local expected
    local seed
    for seed = 1, 25 do
        math.randomseed(seed)
        local store = addon.CardStore.Create({})
        local order = {}
        for index = 1, #cards do
            table.insert(order, math.random(#order + 1), cards[index])
        end
        for index = 1, #order do
            store:Merge(order[index])
            -- Some arrive twice.
            if math.random(3) == 1 then
                store:Merge(order[math.random(index)])
            end
        end
        local result = dump(store, kinds)
        expected = expected or result
        test.assertEqual(expected, result, "seed " .. seed .. " ends the same")
    end
end)

test.test("cards about characters this add-on hasn't seen are kept", function()
    local addon = load()
    local store = addon.CardStore.Create({})

    test.assertTrue(store:Merge(card({ k = "belongs", s = "stranger-area52", v = "kitt-area52" })))

    test.assertEqual("kitt-area52", store:Value("belongs", "stranger-area52"))
end)

test.test("a malformed card is refused", function()
    local addon = load()
    local store = addon.CardStore.Create({})

    local bad = card({})
    bad.v = nil
    local ok, why = store:Merge(bad)
    test.assertFalse(ok)
    test.assertEqual(addon.CardStore.REFUSED_MALFORMED, why)
    -- Signed before its value was set.
    test.assertFalse(store:Merge(card({ t = NOW, g = NOW - 1 })))
    test.assertEqual(nil, store:Get("alias", "hammer-area52"))
end)

test.test("a group finds its cards without walking the kind's others, and keeps up as cards change", function()
    local addon = load()
    local data = {}
    local store = addon.CardStore.Create(data)
    local looked = 0
    -- Grouped by all of the subject but its last part.
    local function keyOf(subject)
        looked = looked + 1
        return string.match(subject, "^(.+):[^:]+$")
    end
    local function subjects(group)
        local found = {}
        addon.CardStore.Create(data):Group("date", keyOf, group, function(held)
            table.insert(found, held.s .. "=" .. held.v)
        end)
        table.sort(found)
        return table.concat(found, " ")
    end
    local index
    for index = 1, 50 do
        store:Merge(card({ k = "date", s = "joined:member" .. index .. ":" .. OFFICER, v = "x" }))
    end
    store:Merge(card({ k = "date", s = "joined:hammer:" .. OFFICER, v = "a" }))
    store:Merge(card({ k = "alias", s = "joined:hammer:" .. GM, v = "not a date" }))

    test.assertEqual("joined:hammer:" .. OFFICER .. "=a", subjects("joined:hammer"))
    test.assertEqual(51, looked, "grouped once, on first use")
    looked = 0
    test.assertEqual("joined:hammer:" .. OFFICER .. "=a", subjects("joined:hammer"))
    test.assertEqual(0, looked, "then found without walking")

    -- Merged, written and replaced, through any store over the same table.
    addon.CardStore.Create(data):Merge(card({ k = "date", s = "joined:hammer:" .. GM, v = "b" }))
    store:Write("date", "joined:hammer:" .. MEMBER, "c", MEMBER, NOW)
    store:Merge(card({ k = "date", s = "joined:hammer:" .. OFFICER, v = "a2", t = NOW + 5 }))
    test.assertEqual(table.concat({ "joined:hammer:" .. GM .. "=b", "joined:hammer:" .. OFFICER .. "=a2",
        "joined:hammer:" .. MEMBER .. "=c" }, " "), subjects("joined:hammer"))
    test.assertEqual(3, looked, "one look per card put")
    -- Removed.
    store:Remove("date", "joined:hammer:" .. MEMBER)
    test.assertEqual(table.concat({ "joined:hammer:" .. GM .. "=b", "joined:hammer:" .. OFFICER .. "=a2" }, " "),
        subjects("joined:hammer"))
    test.assertEqual("", subjects("joined:nobody"))
    -- Another saved table keeps its own.
    test.assertEqual("", (function()
        local found = {}
        addon.CardStore.Create({}):Group("date", keyOf, "joined:hammer", function(held)
            table.insert(found, held.s)
        end)
        return table.concat(found, " ")
    end)())
end)

-- CardRules -------------------------------------------------------------------

local function rules(addon, officers, now)
    return addon.CardRules.Create({
        isOfficer = function(key)
            return officers[key] == true
        end,
        now = function()
            return now or NOW
        end,
    })
end

test.test("an officer kind is accepted only from an officer as the roster stands on arrival", function()
    local addon = load()
    local officers = { [OFFICER] = true }
    local judge = rules(addon, officers)
    local store = addon.CardStore.Create({})

    test.assertTrue(judge:Judge(card({ v = "The Tool" })))
    local ok, why = judge:Judge(card({ v = "Forged", a = MEMBER, t = NOW + 1 }))
    test.assertFalse(ok)
    test.assertEqual(addon.CardRules.REFUSED_NOT_OFFICER, why)

    -- Accepted while they were an officer, kept after they're demoted: it
    -- is never judged again.
    test.assertTrue(store:Merge(card({ v = "The Tool" })))
    officers[OFFICER] = nil
    test.assertEqual("The Tool", store:Value("alias", "hammer-area52"))
    test.assertFalse(judge:Judge(card({ v = "Later", t = NOW + 2 })), "a new card of theirs is refused")
end)

test.test("cards dated more than the future margin ahead of server time are refused", function()
    local addon = load()
    local judge = rules(addon, { [OFFICER] = true })
    local margin = addon.CardRules.FUTURE_SECONDS

    test.assertTrue(judge:Judge(card({ t = NOW + margin })))
    local ok, why = judge:Judge(card({ t = NOW + margin + 1 }))
    test.assertFalse(ok)
    test.assertEqual(addon.CardRules.REFUSED_FUTURE, why)
    test.assertFalse(judge:Judge(card({ t = NOW, g = NOW + margin + 1 })), "signed in the future")
end)

test.test("unknown kinds and invalid values are refused", function()
    local addon = load()
    local judge = rules(addon, { [OFFICER] = true })

    local ok, why = judge:Judge(card({ k = "spaceship" }))
    test.assertFalse(ok)
    test.assertEqual(addon.CardRules.REFUSED_UNKNOWN, why)
    test.assertFalse(judge:Judge(card({ k = "belongs", v = "" })), "a belongs-to card names a player")
    test.assertFalse(judge:Judge(card({ k = "main", v = "" })), "a main card names a character")
    test.assertTrue(judge:Judge(card({ k = "alias", v = "" })), "an empty alias clears it")
    test.assertTrue(judge:Judge(card({ k = "declared", v = "" })), "an empty declared main takes it back")
    test.assertFalse(judge:Judge(card({ v = string.rep("x", addon.CardRules.MAX_ALIAS_LENGTH + 1) })))
end)

test.test("without the server time nothing is judged", function()
    local addon = load()
    local judge = addon.CardRules.Create({
        isOfficer = function()
            return true
        end,
        now = function()
            return nil
        end,
    })

    local ok, why = judge:Judge(card({}))
    test.assertFalse(ok)
    test.assertEqual(addon.CardRules.REFUSED_NO_CLOCK, why)
end)

test.test("a profile card is refused unless its author is its character, or an officer for text", function()
    local addon = load()
    local judge = rules(addon, { [OFFICER] = true })
    local rules = addon.CardRules

    test.assertTrue(judge:Judge(card({ k = "roles", s = MEMBER, a = MEMBER, v = "tank,healer" })))
    local ok, why = judge:Judge(card({ k = "roles", s = MEMBER, a = OFFICER, v = "dps" }))
    test.assertFalse(ok, "nobody else sets a character's roles, not even an officer")
    test.assertEqual(rules.REFUSED_NOT_SELF, why)
    local kind
    for _, kind in ipairs({ "discordAlias", "location", "bio" }) do
        test.assertTrue(judge:Judge(card({ k = kind, s = MEMBER, a = MEMBER, v = "own" })), kind .. " by itself")
        test.assertTrue(judge:Judge(card({ k = kind, s = MEMBER, a = OFFICER, v = "set" })), kind .. " by an officer")
        test.assertFalse(judge:Judge(card({ k = kind, s = MEMBER, a = "hammer-area52", v = "x" })),
            kind .. " by another member")
    end
    test.assertFalse(judge:Judge(card({ k = "roles", s = MEMBER, a = MEMBER, v = "tank,wizard" })))
    test.assertFalse(judge:Judge(card({ k = "roles", s = MEMBER, a = MEMBER, v = "tank,tank" })))
    test.assertTrue(judge:Judge(card({ k = "roles", s = MEMBER, a = MEMBER, v = "" })), "none")
    test.assertFalse(judge:Judge(card({ k = "discord", s = MEMBER, a = MEMBER, v = string.rep("x", 33) })))
    test.assertEqual(2, rules.KINDS.roles.tier)
    test.assertEqual(2, rules.KINDS.discord.tier)
    test.assertEqual(2, rules.KINDS.discordAlias.tier)
    test.assertEqual(3, rules.KINDS.location.tier)
    test.assertEqual(3, rules.KINDS.bio.tier)
end)

test.test("a roles card is accepted from its character or an account mate, and refused from anyone else", function()
    local addon = load()
    local ALT = "wrenchalt-area52"
    local STRANGER = "hammer-area52"
    local judge = addon.CardRules.Create({
        isOfficer = function(key)
            return key == OFFICER
        end,
        now = function()
            return NOW
        end,
        sameAccount = function(a, b)
            local account = { [MEMBER] = 1, [ALT] = 1, [STRANGER] = 2, [OFFICER] = 3 }
            return account[a] ~= nil and account[a] == account[b]
        end,
    })

    test.assertTrue(judge:Judge(card({ k = "roles", s = ALT, a = ALT, v = "healer" })), "itself")
    test.assertTrue(judge:Judge(card({ k = "roles", s = ALT, a = MEMBER, v = "tank,healer" })), "an account mate")
    local ok, why = judge:Judge(card({ k = "roles", s = ALT, a = STRANGER, v = "dps" }))
    test.assertFalse(ok, "another player")
    test.assertEqual(addon.CardRules.REFUSED_NOT_SELF, why)
    test.assertFalse(judge:Judge(card({ k = "roles", s = ALT, a = OFFICER, v = "dps" })), "not even an officer")
    -- An add-on that can't tell account mates (as older ones can't) refuses
    -- a mate's card, without an error.
    ok, why = rules(addon, {}):Judge(card({ k = "roles", s = ALT, a = MEMBER, v = "tank" }))
    test.assertFalse(ok)
    test.assertEqual(addon.CardRules.REFUSED_NOT_SELF, why)
    -- Only roles: a mate still can't write another kind it doesn't own.
    test.assertFalse(judge:Judge(card({ k = "mates", s = ALT, a = MEMBER, v = ALT })))
end)

test.test("only an officer writes a Discord ID, but one a character wrote for itself before v1.0 still counts", function()
    local addon = load()
    local rules = addon.CardRules
    local since = rules.DISCORD_ID_OFFICER_SINCE
    local judge = rules.Create({
        isOfficer = function(key)
            return key == OFFICER
        end,
        now = function()
            return since + 1000
        end,
    })

    local ok, why = judge:Judge(card({ k = "discord", s = MEMBER, a = MEMBER, v = "wrench", t = since }))
    test.assertFalse(ok, "a member's own Discord ID from v1.0 on")
    test.assertEqual(rules.REFUSED_NOT_OFFICER, why)
    test.assertFalse(judge:Judge(card({ k = "discord", s = MEMBER, a = "hammer-area52", v = "x", t = since - 5 })),
        "another member's, even an early one")
    test.assertTrue(judge:Judge(card({ k = "discord", s = MEMBER, a = MEMBER, v = "wrench", t = since - 5 })),
        "a member's own from before v1.0 is kept")
    test.assertTrue(judge:Judge(card({ k = "discord", s = MEMBER, a = MEMBER, v = "wrench",
        t = rules.CONVERTED_TIME })), "converted from v1")
    test.assertTrue(judge:Judge(card({ k = "discord", s = MEMBER, a = OFFICER, v = "FinalAsgard", t = since })),
        "an officer's, with capitals")
    test.assertTrue(judge:Judge(card({ k = "discord", s = MEMBER, a = OFFICER, v = "Final Asgard", t = since })),
        "and spaces")
    test.assertTrue(judge:Judge(card({ k = "discordAlias", s = MEMBER, a = MEMBER, v = "Zel windran", t = since })))

    -- An early ID of a character's own never needs adopting by an officer.
    test.assertFalse(rules.NeedsOfficer(card({ k = "discord", s = MEMBER, a = MEMBER, t = since - 5 })))
    test.assertTrue(rules.NeedsOfficer(card({ k = "discord", s = MEMBER, a = OFFICER, t = since })))
    test.assertFalse(rules.NeedsOfficer(card({ k = "discordAlias", s = MEMBER, a = MEMBER, t = since })))
end)
