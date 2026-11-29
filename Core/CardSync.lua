local _, addon = ...

-- Guild sync v2's conversation (protocol 2). Live: a card written here goes
-- out to the guild at once, ahead of bulk sync traffic, and every add-on
-- that hears it judges it (CardRules) and merges it (CardStore).
--
-- Every message is { v = PROTOCOL, t = type, ... }. A message with another
-- protocol version, or a type this version doesn't know, is ignored, so
-- v1 and v2 add-ons in one guild never touch each other's data.
--
--   "cards": { c = { card, ... } }, cards in their travelling form
--
-- Never in the way of play: while the player is busy (in combat, a boss
-- encounter or a keystone run), nothing is sent or merged; it waits, in
-- order, until they aren't.
--
-- Pure: the transport and the guild's data are passed in.
--   comm          { Broadcast(message, priority) } sending to the guild
--   context()     -> store (CardStore), rules (CardRules) for the current
--                    guild, or nil
--   onMerged(cards, sender) called after received cards were accepted:
--                    the accepted cards, and who relayed them (a name as
--                    the game reports it)
--   busy()        -> whether the player is busy
--   after(seconds, callback) -> false when there are no timers
local CardSync = {
    PROTOCOL = 2,
    TYPE_CARDS = "cards",
    -- Live cards go out ahead of bulk sync traffic (Comm's NORMAL).
    LIVE_PRIORITY = "NORMAL",
    -- While the player is busy, check again this often.
    PAUSE_SECONDS = 2,
}
CardSync.TYPES = { [CardSync.TYPE_CARDS] = true }
addon.CardSync = CardSync

local Sync = {}
Sync.__index = Sync

function CardSync.Create(options)
    return setmetatable({
        comm = options.comm,
        context = options.context,
        onMerged = options.onMerged or function() end,
        busy = options.busy or function()
            return false
        end,
        after = options.after or function()
            return false
        end,
        -- Work held back while the player is busy, oldest first.
        waiting = {},
    }, Sync)
end

-- Whether `message` is a protocol 2 message this version handles.
function CardSync.IsMessage(message)
    return type(message) == "table" and message.v == CardSync.PROTOCOL and CardSync.TYPES[message.t] == true
end

-- Runs `work` now, or, while the player is busy, once they aren't (after
-- the work held back before it).
function Sync:Run(work)
    if self.waiting[1] == nil and not self.busy() then
        work()
        return
    end
    table.insert(self.waiting, work)
    if self.waiting[2] == nil then
        self:Resume()
    end
end

function Sync:Resume()
    if self.busy() and self.after(CardSync.PAUSE_SECONDS, function()
        self:Resume()
    end) then
        return
    end
    -- With no timers there's no waiting, so the work runs now.
    while self.waiting[1] ~= nil do
        table.remove(self.waiting, 1)()
    end
end

-- Sends `cards` (a list, as Write returned them) to the guild now, or once
-- the player isn't busy.
function Sync:Send(cards)
    if type(cards) ~= "table" or cards[1] == nil then
        return
    end
    self:Run(function()
        self.comm:Broadcast({ v = CardSync.PROTOCOL, t = CardSync.TYPE_CARDS, c = cards }, CardSync.LIVE_PRIORITY)
    end)
end

-- Handles a message heard from `sender`, now or once the player isn't busy.
function Sync:Receive(message, sender)
    if not CardSync.IsMessage(message) or type(message.c) ~= "table" then
        return
    end
    self:Run(function()
        self:Merge(message.c, sender)
    end)
end

-- Merges each of `cards`, heard from `sender`, that the rules accept.
-- Returns the accepted cards (an empty list when nothing was).
function Sync:Merge(cards, sender)
    local accepted = {}
    local store, rules = self.context()
    if store == nil then
        return accepted
    end
    local index
    for index = 1, #cards do
        local card = cards[index]
        if rules:Judge(card) and store:Merge(card) then
            table.insert(accepted, card)
        end
    end
    if accepted[1] ~= nil then
        self.onMerged(accepted, sender)
    end
    return accepted
end
