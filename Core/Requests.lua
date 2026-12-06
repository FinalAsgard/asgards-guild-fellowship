local _, addon = ...

-- Members' requests in one guild (see RequestEngine): a member asks, any
-- officer's add-on answers, and the member hears how it went.
--
--   Ask / Withdraw   a member's own request, written as a card in their
--                    name. Asking for what's already official withdraws it.
--   Overlay          shows the logged-in member their own waiting
--                    requests on their stored players, marked as waiting,
--                    and nobody else's: display only.
--   Handle           an officer's add-on applies every waiting request:
--                    the official card (in the officer's name) and a
--                    receipt for each.
--   Outcomes         the receipts for the member's requests they haven't
--                    been told about yet.
--
-- Pure: works on the guild's RosterCards (its partition and cards).
local Requests = {}
addon.Requests = Requests

local Service = {}
Service.__index = Service

function Requests.Create(roster)
    return setmetatable({ roster = roster, partition = roster.partition, store = roster.store }, Service)
end

-- The official value a request of `what` by `requester` would replace.
function Service:Official(requester, what)
    local rules, engine = addon.CardRules, addon.RequestEngine
    local identity = addon.RosterProjection.IdentityOf(self.store, requester)
    if what == engine.WHAT_ALIAS then
        return self.store:Value(rules.KIND_ALIAS, identity) or ""
    end
    if what == engine.WHAT_DECLARED then
        return self.store:Value(rules.KIND_DECLARED, identity) or ""
    end
    return nil
end

-- `requester` asks for `what` (see RequestEngine) about `target` to be
-- `text`, at `now`. Asking for what's already official withdraws an
-- earlier request instead. Returns the written card, or nil when there was
-- nothing to write.
function Service:Ask(requester, what, target, text, now)
    local engine = addon.RequestEngine
    local subject = engine.SubjectOf(requester, what, target)
    local held = self.store:Get(addon.CardRules.KIND_REQUEST, subject)
    if text == self:Official(requester, what) then
        if held == nil or held.v == "" then
            return nil
        end
        return self.store:Write(addon.CardRules.KIND_REQUEST, subject, "", requester, now)
    end
    local value = engine.ValueOf(target, text)
    if held ~= nil and held.v == value and engine.IsWaiting(self.store, held) then
        return nil
    end
    return self.store:Write(addon.CardRules.KIND_REQUEST, subject, value, requester, now)
end

-- Takes back `requester`'s waiting request of `what` (about `target`, for
-- a link or split). Returns the written card, or nil when none was waiting.
function Service:Withdraw(requester, what, now, target)
    local subject = addon.RequestEngine.SubjectOf(requester, what, target)
    local held = self.store:Get(addon.CardRules.KIND_REQUEST, subject)
    if not addon.RequestEngine.IsWaiting(self.store, held) then
        return nil
    end
    return self.store:Write(addon.CardRules.KIND_REQUEST, subject, "", requester, now)
end

-- Every request card still waiting, oldest first (then by subject), or only
-- `requester`'s.
function Service:Waiting(requester)
    local waiting = {}
    self.store:Each(addon.CardRules.KIND_REQUEST, function(card)
        local by = addon.RequestEngine.ParseSubject(card.s)
        if (requester == nil or by == requester) and addon.RequestEngine.IsWaiting(self.store, card) then
            table.insert(waiting, card)
        end
    end)
    table.sort(waiting, function(a, b)
        if a.t ~= b.t then
            return a.t < b.t
        end
        return a.s < b.s
    end)
    return waiting
end

-- Shows `selfKey`'s own waiting requests on the stored players: the alias
-- or declared main asked for, and `waiting` on the player ({ alias = true,
-- declared = true }). Clears every other player's marks.
function Service:Overlay(selfKey)
    local engine = addon.RequestEngine
    local partition = self.partition
    partition:EachPlayer(function(_, player)
        player.waiting = nil
    end)
    local own = selfKey and partition:GetCharacter(selfKey)
    local player = own and partition:GetPlayer(own.player)
    if player == nil then
        return
    end
    local waiting = self:Waiting(selfKey)
    local index
    for index = 1, #waiting do
        local _, what = engine.ParseSubject(waiting[index].s)
        local target, text = engine.ParseValue(waiting[index].v)
        player.waiting = player.waiting or {}
        if what == engine.WHAT_ALIAS then
            local alias = string.gsub(text, "^%s*(.-)%s*$", "%1")
            player.alias = alias ~= "" and alias or nil
            player.waiting.alias = true
        elseif what == engine.WHAT_DECLARED then
            local keys = partition:CharactersOf(own.player)
            local keyIndex
            for keyIndex = 1, #keys do
                local character = partition:GetCharacter(keys[keyIndex])
                character.declared = (text ~= "" and keys[keyIndex] == text) or nil
            end
            player.waiting.declared = true
        elseif target ~= nil then
            -- A Discord alias, link or split: marked, not shown.
            player.waiting[what] = true
        end
    end
end

-- An officer's (`officer`'s) add-on applies every waiting request at
-- `now`: each one's official cards, unless they're already official, and
-- its receipt. Returns the written cards, and what the Discord bridge's
-- requests did that the Guild Log tells (see RequestEngine.Plan's `logs`).
function Service:Handle(officer, now)
    local engine, rules = addon.RequestEngine, addon.CardRules
    local written, changes = {}, {}
    local waiting = self:Waiting()
    local index
    for index = 1, #waiting do
        local request = waiting[index]
        -- Judged against the cards as earlier requests left them.
        local plan = engine.Plan(self.store, self.roster:Project(), request)
        local cards = plan.cards or { plan.card }
        local cardIndex
        for cardIndex = 1, #cards do
            local card = cards[cardIndex]
            if self.store:Value(card.k, card.s) ~= card.v then
                table.insert(written, self.store:Write(card.k, card.s, card.v, officer, now))
            end
        end
        local logIndex
        for logIndex = 1, #(plan.logs or {}) do
            table.insert(changes, plan.logs[logIndex])
        end
        table.insert(written, self.store:Write(rules.KIND_RECEIPT, request.s,
            engine.ReceiptValue(plan.status, plan.reason, request.v, request.t), officer, now))
    end
    return written, changes
end

-- The receipts for `selfKey`'s requests not told about yet, each { request
-- (the card it answered, rebuilt from the receipt), status, reason }, and
-- marks them told (kept in the partition, on this computer only).
function Service:Outcomes(selfKey)
    local engine, rules = addon.RequestEngine, addon.CardRules
    local told = self.partition:RequestOutcomes()
    local outcomes = {}
    self.store:Each(rules.KIND_RECEIPT, function(receipt)
        local requester, what = engine.ParseSubject(receipt.s)
        -- A bridge request was the add-on's, not the member's.
        if requester == selfKey and what ~= engine.WHAT_BRIDGE and told[receipt.s] ~= receipt.v then
            local status, reason, value = engine.ParseReceipt(receipt.v)
            if status ~= nil then
                told[receipt.s] = receipt.v
            end
            -- A note left alone at launch (skipped) was never a request of
            -- theirs to hear about.
            if status ~= nil and status ~= engine.STATUS_SKIPPED then
                table.insert(outcomes, {
                    request = { k = rules.KIND_REQUEST, s = receipt.s, v = value },
                    status = status,
                    reason = reason ~= "" and reason or nil,
                })
            end
        end
    end)
    table.sort(outcomes, function(a, b)
        return a.request.s < b.request.s
    end)
    return outcomes
end
