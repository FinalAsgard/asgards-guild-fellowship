local _, addon = ...

-- Guild Greet: turns guild members coming online into greet prompts, and a
-- press of Greet into one random greeting in guild chat. It wires
-- GreetPolicy (who gets a prompt), GreetPromptQueue (what's waiting), and
-- GreetingLibrary (what to say) to the game through the functions it's
-- given, so it never touches the game itself. Nothing is ever posted
-- without the user pressing Greet.
--
-- Greeters coordinate through guild chat itself: a guild chat line that
-- names someone with a waiting prompt (their character, main or alias, as
-- a whole word) counts as a greeting for them, from whoever sent it, add-on
-- or not, and GreetTally counts each player's greetings. Once a player has
-- had as many as the user's cap for that prompt, the prompt quietly closes,
-- and they aren't prompted again until the welcome-back window passes. A
-- prompt also closes when its player goes offline.
--
-- After each greeting, Greet is locked for a cooldown, so one user can't
-- flood guild chat: 2 seconds after the first in a row, then 4, then 6. The
-- game only lets chat go out inside a button press, so nothing waits to
-- post: the prompts stay, and the user presses Greet again once it unlocks.
-- A prompt whose player has had enough greetings meanwhile closes as usual.
-- Once a cooldown ends with no prompt showing, the next starts at 2 again.
--
-- So the same quick greeters don't take every greeting, each press of Greet
-- adds to the user's greet weight (GreetWeight), and while enough add-on
-- users are online a new prompt waits longer the more weight there is.
-- Greetings from others during the wait count as usual.
--
-- Slow mode (the officers' setting, in minutes; 0 is off) limits each
-- greeter: a press of Greet on a prompt other than a join saves the press
-- time account-wide and closes every other non-join prompt, and until the
-- press time plus the current setting's minutes no new non-join prompt is
-- raised (arrivals then are skipped, never queued). Join prompts are exempt.
-- Only Greet presses start it: typed greetings and other users' don't.
-- While highlighting is on, group friends with the perks (Frequent and Top
-- 5) are held instead: their prompts stay, and their arrivals are prompted,
-- with Greet locked until the cooldown ends. They still close when the
-- player logs off, leaves, or has had their (doubled) cap.
--
-- With "only greet players I've grouped with" on, highlighting or not, a
-- player the user never grouped with gets no prompt of any kind: checked
-- when a prompt is raised and again at each draw, so turning it on closes
-- their waiting prompts.
local GuildGreet = {
    -- The "greeted" message older versions (v0.9.4 and before) close their
    -- prompts by: { v = PROTOCOL, t = TYPE_GREETED, c = the greeted
    -- character's key, a = when they arrived (server time) }. The greeter
    -- is whoever the game says sent it. Greetings are counted from guild
    -- chat now, but it's still sent after a Greet press, and counted when
    -- heard, so guildmates who haven't updated aren't nudged into greeting
    -- again. Turn LEGACY_GREETED off (and remove it) once they have.
    PROTOCOL = 1,
    TYPE_GREETED = "greeted",
    LEGACY_GREETED = true,
    -- The greetings a starred friend's login or welcome back uses.
    FRIENDS = "friends",
    -- Name parts shorter than this never count as naming someone, so a
    -- one-letter part of a two-part name doesn't match "a".
    MIN_NAME_LETTERS = 2,
    -- A prompt shows a random whole number of seconds in this range after
    -- the arrival, so the greeting doesn't reach a player whose game is
    -- still loading.
    SHOW_DELAY_MIN = 5,
    SHOW_DELAY_MAX = 10,
    -- How much longer Greet stays locked after each greeting in a row.
    COOLDOWN_STEP_SECONDS = 2,
    -- How long the Greetings card's Snooze lasts.
    SNOOZE_SECONDS = 30 * 60,
    -- Arrivals `/agf probe greet` lists, newest first.
    ARRIVALS_KEPT = 5,
}
addon.GuildGreet = GuildGreet

local Greet = {}
Greet.__index = Greet

-- options:
--   context       function() -> partition, normalizer, or nil
--   selfKey       function() -> the logged-in character's key, or nil
--   store         function() -> the FellowshipStore, or nil
--   now           function() -> seconds
--   after         function(seconds, callback) -> false when there's no timer
--   random        function(low, high) -> a whole number
--   send          function(text) -> true when posted to guild chat
--   announce      function(message) -> sends a "greeted" message to the
--                 guild's add-on users. Optional.
--   showDelay     function() -> seconds a new prompt waits before showing.
--                 Optional; a random 5 to 10 otherwise.
--   addonOnline   function() -> how many guildmates with the add-on are
--                 online, counting the user, or nil when unknown. Optional;
--                 without it, greet weight never delays a prompt.
--   inInstance    function() -> true in a dungeon, raid, battleground,
--                 arena or keystone run, where greetings snooze unless the
--                 user turned that off. Optional.
--   className     function(classToken) -> the class as the game names it,
--                 or nil. Optional; no class is known without it.
--   inParty       function() -> true in a party or raid group, where the
--                 user can snooze greetings. Optional.
--   onSnoozeChanged function() called after the Greetings card's Snooze
--                 starts or is woken. Optional.
--   slowModeMinutes function() -> the guild's Slow mode minutes (0 is
--                 off). Optional; off without it.
--   friendTier    function(key) -> the group friend tier (GroupFriends) of
--                 the player character `key` belongs to, or nil. Optional;
--                 nobody is a group friend without it.
--   view         { Show = function(view, prompts, handlers) }: draws the
--                 prompts; handlers.greet(player), handlers.close(player),
--                 handlers.dismissAll() and handlers.snooze()
function GuildGreet.Create(options)
    local greet = setmetatable({
        context = options.context,
        className = options.className,
        selfKey = options.selfKey,
        store = options.store,
        now = options.now,
        after = options.after,
        random = options.random,
        send = options.send,
        announce = options.announce or function()
            return false
        end,
        view = options.view,
        showDelay = options.showDelay,
        addonOnline = options.addonOnline,
        inInstance = options.inInstance or function()
            return false
        end,
        inParty = options.inParty or function()
            return false
        end,
        onSnoozeChanged = options.onSnoozeChanged or function() end,
        slowModeMinutes = options.slowModeMinutes,
        friendTier = options.friendTier,
        arrivals = {},
        queue =addon.GreetPromptQueue.Create(),
        -- Greetings posted in a row, and when Greet unlocks.
        streak = 0,
        readyAt = nil,
        -- Bumped by each cooldown, so an older one's countdown stops.
        cooldownId = 0,
    }, Greet)
    greet.tally = addon.GreetTally.Create(function()
        return greet.policy:WelcomeBackSeconds()
    end)
    greet.policy = addon.GreetPolicy.Create({
        playerOf = function(key)
            local service = greet:service()
            return service and (service:PlayerOf(key)) or nil
        end,
        isMember = function(key)
            local partition = greet.context()
            return partition ~= nil and partition:IsInGuild(key)
        end,
        isOwn = function(key)
            return greet:IsOwn(key)
        end,
        enabled = function()
            return greet:IsEnabled()
        end,
        categoryEnabled = function(category)
            local store = greet.store()
            return store == nil or store:GreetCategoryEnabled(category)
        end,
        welcomeBackSeconds = function()
            return greet:Setting("welcomeBackMinutes") * 60
        end,
    })
    return greet
end

-- A PlayerService over the current guild, or nil.
function Greet:service()
    local partition, normalizer = self.context()
    if partition == nil then
        return nil
    end
    return addon.PlayerService.Create(partition, { normalizer = normalizer })
end

-- The user's greetings (a GreetingLibrary over the saved state).
function Greet:Library()
    local store = self.store()
    return addon.GreetingLibrary.Create(store and store:GetGreetState(), self.random)
end

-- How many greetings a player must already have before the user's prompt
-- for them closes: the welcome cap for someone who just joined (a "join"
-- prompt), the greeting cap otherwise. Twice that for a group friend with
-- the perks (Frequent or Top 5) while highlighting is on; `key` is the
-- prompt's character.
function Greet:Cap(category, key)
    local cap
    if category == addon.GreetPolicy.JOIN then
        cap = self:Setting("welcomeCap")
    else
        local store = self.store()
        cap = store and store:GreetCap() or addon.FellowshipStore.GREET_CAP_DEFAULT
    end
    if self:HasPerks(key) then
        cap = cap * 2
    end
    return cap
end

-- Whether the player character `key` belongs to is a group friend with
-- Guild Greet's perks (Frequent or Top 5), while highlighting is on.
function Greet:HasPerks(key)
    local tier = key and self:FriendTier(key)
    return tier ~= nil and addon.GroupFriends.HasPerks(tier)
end

-- A Guild Greet number setting (FellowshipStore.GREET_NUMBERS), or its
-- default without saved data.
function Greet:Setting(name)
    local store = self.store()
    if store == nil then
        return addon.FellowshipStore.GREET_NUMBERS[name].default
    end
    return store:GreetNumber(name)
end

-- On unless turned off, everywhere or on the logged-in character.
function Greet:IsEnabled()
    local store = self.store()
    if store == nil then
        return true
    end
    local selfKey = self.selfKey()
    return store:GreetEnabled() and (selfKey == nil or store:GreetOnCharacter(selfKey))
end

-- Whether `callback` answers true, false when it fails.
local function holds(callback)
    local ok, result = pcall(callback)
    return ok and result == true
end

-- Whether greetings are snoozed at `now`: the Greetings card's Snooze is
-- running, or the user is inside an instance (unless they turned that
-- snooze off) or in a party with that snooze on.
function Greet:Snoozed(now)
    local store = self.store()
    if store == nil then
        return false
    end
    local snoozedUntil = store:GreetSnoozedUntil()
    if snoozedUntil ~= nil and type(now) == "number" and now < snoozedUntil then
        return true
    end
    if not store:GreetInInstances() and holds(self.inInstance) then
        return true
    end
    return store:GreetSnoozeInParty() and holds(self.inParty)
end

-- Whether a snooze at `now` leaves out the player character `key` belongs
-- to: everyone, except the group friends whose name a prompt stars
-- (Frequent, Top 5 and Friends) while Greet friends while snoozed is on.
function Greet:SnoozedOut(key, now)
    if not self:Snoozed(now) then
        return false
    end
    local store = self.store()
    if not store:GreetFriendsWhileSnoozed() then
        return true
    end
    local tier = self:groupedTier(key)
    return not (tier == addon.GroupFriends.FREQUENT or addon.GroupFriends.IsStarred(tier))
end

-- When the Greetings card's Snooze ends, or nil when it isn't running at
-- `now`.
function Greet:SnoozedUntil(now)
    local store = self.store()
    local snoozedUntil = store and store:GreetSnoozedUntil()
    if snoozedUntil == nil or type(now) ~= "number" or now >= snoozedUntil then
        return nil
    end
    return snoozedUntil
end

-- The user pressed Snooze on the Greetings card: greetings snooze for
-- SNOOZE_SECONDS, and the prompts showing close (a friend's stays while
-- Greet friends while snoozed is on). When it runs out, onSnoozeChanged
-- runs again (see watchSnooze). Returns true when it was saved.
function Greet:Snooze()
    local now = self.now()
    local store = self.store()
    if type(now) ~= "number" or store == nil or not store:SetGreetSnoozedUntil(now + GuildGreet.SNOOZE_SECONDS) then
        return false
    end
    pcall(self.onSnoozeChanged)
    self:Refresh()
    return true
end

-- Runs onSnoozeChanged when the running snooze ends, once per snooze, so a
-- Snooze button showing "Wake greetings" turns back. Covers a snooze kept
-- through a reload too. Harmless after a Wake or a later Snooze: it only
-- redraws.
function Greet:watchSnooze(now)
    local snoozedUntil = self:SnoozedUntil(now)
    if snoozedUntil == nil or snoozedUntil == self.watchedSnooze or self.after == nil then
        return
    end
    -- Marked watched only once a timer is set, so a refresh tries again.
    local ok, scheduled = pcall(self.after, snoozedUntil - now, function()
        pcall(self.onSnoozeChanged)
    end)
    if ok and scheduled then
        self.watchedSnooze = snoozedUntil
    end
end

-- Ends the Greetings card's Snooze early.
function Greet:Wake()
    local store = self.store()
    if store == nil or not store:SetGreetSnoozedUntil(nil) then
        return false
    end
    pcall(self.onSnoozeChanged)
    return true
end

-- The player moved, joined or left a group, or a snooze setting changed:
-- while snoozed, waiting prompts close (see dropSnoozed), and arrivals then
-- are never prompted later.
function Greet:OnSnoozeChanged()
    self:Refresh()
end

-- While greetings are snoozed, closes every prompt the snooze leaves out
-- (SnoozedOut), shown or waiting to show. Returns true when any closed.
function Greet:dropSnoozed(now)
    local prompts = self.queue:All(now)
    if prompts[1] == nil or not self:Snoozed(now) then
        return false
    end
    local removed = false
    local index
    for index = 1, #prompts do
        if not prompts[index].preview and self:SnoozedOut(prompts[index].key, now) then
            removed = self.queue:Remove(prompts[index].player) or removed
        end
    end
    return removed
end

-- True for any of the user's own characters.
function Greet:IsOwn(key)
    local selfKey = self.selfKey()
    if selfKey == nil then
        return false
    end
    if selfKey == key then
        return true
    end
    local service = self:service()
    local ownPlayer = service and service:PlayerOf(selfKey)
    return ownPlayer ~= nil and ownPlayer == service:PlayerOf(key)
end

-- The first and last words of a two-part (Forever) name, or the whole name
-- twice on Retail, where names are one word. `display` is the name as shown,
-- used when the name can't be split.
local function nameParts(normalizer, rawName, display)
    if normalizer == nil or not normalizer.twoPartNames then
        return display, display
    end
    local name = normalizer:Split(rawName)
    if name == nil then
        return display, display
    end
    return string.match(name, "^(%S+)"), string.match(name, "(%S+)$")
end

-- The texts for a greeting's placeholders, keyed in lowercase:
--   name                         the alias, else the main's name, else the
--                                character's
--   main, mainfirst, mainlast    the main's name and its first and last
--                                parts
--   character, characterfirst,   the character that logged in, as the game
--   characterlast                spells it, and its first and last parts
--   class, mainclass             the class of the character that logged in
--                                and of the main, as the game names it;
--                                absent when not known, which the greeting
--                                fills as "adventurer"
-- First and last parts only differ on Forever's two-part names. A character
-- the database doesn't know is its own main.
function Greet:Names(key, rawName)
    local partition, normalizer = self.context()
    return GuildGreet.NamesFor(partition, normalizer, key, rawName, self.className)
end

-- Greet:Names for character `key` (spelled `rawName`) in `partition`, with
-- the guild's name `normalizer`; either may be nil. Guild Mail fills in
-- the same placeholders with it. `className(classToken)` gives the class
-- as the game names it, or nil; without it no class is known.
function GuildGreet.NamesFor(partition, normalizer, key, rawName, className)
    local character = normalizer and normalizer:Display(rawName) or rawName
    local characterFirst, characterLast = nameParts(normalizer, rawName, character)
    local names = {
        name = character,
        character = character, characterfirst = characterFirst, characterlast = characterLast,
        main = character, mainfirst = characterFirst, mainlast = characterLast,
    }
    if partition == nil then
        return names
    end
    local service = addon.PlayerService.Create(partition, { normalizer = normalizer })
    local _, player = service:PlayerOf(key)
    local mainRecord = player and partition:GetCharacter(player.main)
    local function classOf(record)
        local token = type(record) == "table" and record.class or nil
        local name = type(className) == "function" and type(token) == "string" and className(token) or nil
        if type(name) == "string" and name ~= "" then
            return name
        end
        return nil
    end
    names.class = classOf(partition:GetCharacter(key))
    names.mainclass = classOf(mainRecord)
    if key ~= nil and player ~= nil and player.main == key then
        names.mainclass = names.class
    end
    if mainRecord ~= nil then
        names.main = service:CharacterName(player.main) or character
        names.mainfirst, names.mainlast = nameParts(normalizer, mainRecord.name or player.main, names.main)
    end
    names.name = player and player.alias or names.main
    return names
end

-- Whole hours since the roster's last-online time ({ years, months, days,
-- hours }), counting a month as 30 days and a year as 12 months. Guild
-- mail's audience uses it.
function GuildGreet.HoursAway(lastOnline)
    if type(lastOnline) ~= "table" then
        return nil
    end
    local months = (lastOnline.years or 0) * 12 + (lastOnline.months or 0)
    return (months * 30 + (lastOnline.days or 0)) * 24 + (lastOnline.hours or 0)
end

-- Called on every roster update. The first one with a loaded roster tells
-- the policy who was already online. `readRoster()` returns the members
-- ({ name, online }), or nil while the roster is still loading.
function Greet:OnRosterUpdate(readRoster)
    if self.policy:IsReady() then
        return
    end
    local _, normalizer = self.context()
    local members = normalizer and readRoster()
    if members == nil then
        return
    end
    local online = {}
    local index
    for index = 1, #members do
        local member = members[index]
        local key = normalizer:Key(member.name)
        if key ~= nil and member.online then
            table.insert(online, key)
        end
    end
    self.policy:Seed(online)
end

-- A guild member came online ("online"), went offline ("offline"), left
-- the guild ("leave") or was removed from it ("removed"), or someone joined
-- the guild ("join").
-- `rawName` is the name the game's message reported.
function Greet:OnPresence(kind, rawName)
    local _, normalizer = self.context()
    local key = normalizer and normalizer:Key(rawName)
    local now = self.now()
    if key == nil or type(now) ~= "number" then
        return
    end
    if kind == "offline" or kind == "leave" or kind == "removed" then
        if kind == "offline" then
            self.policy:WentOffline(key, now)
        end
        -- Nobody to greet any more: the prompt raised for this character,
        -- not one for another of its player's characters still online.
        -- Matched by character, so a prompt raised before a scan linked
        -- them still closes.
        local removed = false
        local prompts = self.queue:All(now)
        local index
        for index = 1, #prompts do
            if prompts[index].key == key then
                removed = self.queue:Remove(prompts[index].player) or removed
            end
        end
        if removed then
            self:Refresh()
        end
        return
    end
    local prompt
    if kind == "online" then
        prompt = self.policy:CameOnline(key, now)
    elseif kind == "join" then
        prompt = self.policy:Joined(key, now)
    end
    -- A category with no greetings has nothing to say, so it never prompts,
    -- and a player who has had enough greetings already isn't prompted.
    -- During Slow mode's cooldown only joins and held friends are, and while
    -- greetings are snoozed only the friends a snooze spares.
    local skipped
    if prompt == nil then
        skipped = self:IsEnabled() and "no prompt: a relog or alt switch, or that kind of greeting is off"
            or "no prompt: Greet is off on this character"
    elseif self:SnoozedOut(key, now) then
        skipped = "no prompt: greetings are snoozed"
    elseif #self:Library():Greetings(prompt.category) == 0 then
        skipped = "no prompt: no " .. prompt.category .. " greetings are written"
    elseif self:NeverGrouped(key) then
        skipped = "no prompt: Greet prompts for leaves out who you never grouped with"
    elseif prompt.category ~= addon.GreetPolicy.JOIN and self:SlowFor(now) > 0 and not self:HasPerks(key) then
        skipped = "no prompt: Slow mode's cooldown"
    elseif self.tally:Reached(prompt.player, self:Cap(prompt.category, prompt.key), now) then
        skipped = "no prompt: greeted enough already"
    end
    if skipped ~= nil then
        self:noteArrival(rawName, kind, skipped, now)
        return
    end
    prompt.rawName = rawName
    prompt.label = self:Names(key, rawName).name
    -- Redraw when it's due and when it expires, so it comes and goes on time.
    -- Without a timer to show it later, it shows at once.
    local delay = self:ShowDelay() + self:WeightDelay(now)
    if delay > 0 and not self.after(delay, function()
        self:Refresh()
    end) then
        delay = 0
    end
    self:noteArrival(rawName, kind, "prompted, showing after " .. delay .. "s", now)
    local expiresAt = self.queue:Add(prompt, now, delay)
    self.after(expiresAt - now, function()
        self:Refresh()
    end)
    self:Refresh()
end

-- Notes for `/agf probe greet` that `name` arrived (`kind`) at `now` and
-- what came of it, keeping the newest ARRIVALS_KEPT.
function Greet:noteArrival(name, kind, outcome, now)
    table.insert(self.arrivals, 1, { name = name, kind = kind, outcome = outcome, at = now })
    self.arrivals[GuildGreet.ARRIVALS_KEPT + 1] = nil
end

-- What `/agf probe greet` says about prompts at `now`: whether greetings
-- are on and snoozed, then the latest arrivals, newest first, and whether
-- each got a prompt (and why not).
function Greet:ArrivalProbeLines(now)
    local lines = {
        "Greet on here: " .. (self:IsEnabled() and "yes" or "no") .. ", snoozed: "
            .. (self:Snoozed(now) and "yes" or "no") .. ", prompts showing: " .. #self.queue:Visible(now),
    }
    if self.arrivals[1] == nil then
        table.insert(lines, "No guildmate has come online or joined since you logged in.")
    end
    local index
    for index = 1, #self.arrivals do
        local arrival = self.arrivals[index]
        local ago = type(now) == "number" and math.max(0, math.floor(now - arrival.at)) or 0
        table.insert(lines, tostring(arrival.name) .. " (" .. arrival.kind .. ", " .. ago .. "s ago): "
            .. arrival.outcome)
    end
    return lines
end

-- The guild's Slow mode minutes: 0 when off or unknown.
function Greet:SlowMinutes()
    if self.slowModeMinutes == nil then
        return 0
    end
    local ok, minutes = pcall(self.slowModeMinutes)
    if not ok or type(minutes) ~= "number" or minutes <= 0 then
        return 0
    end
    return minutes
end

-- Seconds left of the user's Slow mode cooldown at `now`: 0 when none. The
-- end is worked out from the current setting, so lowering it shortens a
-- running cooldown and 0 ends it.
function Greet:SlowFor(now)
    local store = self.store()
    local pressedAt = store and store:GreetSlowPressedAt()
    if pressedAt == nil or type(now) ~= "number" then
        return 0
    end
    local minutes = self:SlowMinutes()
    if minutes == 0 then
        return 0
    end
    return math.max(0, pressedAt + minutes * 60 - now)
end

-- Seconds a new prompt waits before showing.
function Greet:ShowDelay()
    local ok, delay
    if self.showDelay ~= nil then
        ok, delay = pcall(self.showDelay)
    else
        ok, delay = pcall(self.random, GuildGreet.SHOW_DELAY_MIN, GuildGreet.SHOW_DELAY_MAX)
    end
    if not ok or type(delay) ~= "number" or delay < 0 then
        return GuildGreet.SHOW_DELAY_MIN
    end
    return delay
end

-- The user's greet weight at `now`.
function Greet:Weight(now)
    local store = self.store()
    return addon.GreetWeight.Current(store and store:GreetWeight(), now)
end

-- How many guildmates with the add-on are online, counting the user, or nil
-- when unknown.
function Greet:AddonOnline()
    if self.addonOnline == nil then
        return nil
    end
    local ok, count = pcall(self.addonOnline)
    if not ok or type(count) ~= "number" then
        return nil
    end
    return count
end

-- Extra seconds a prompt raised at `now` waits for the user's greet weight.
function Greet:WeightDelay(now)
    local weight = self:Weight(now)
    if weight <= 0 then
        return 0
    end
    return addon.GreetWeight.ExtraDelay(weight, self:AddonOnline())
end

-- Probe lines: the user's greet weight and what it does now.
function Greet:WeightProbeLines(now)
    return addon.GreetWeight.ProbeLines(self:Weight(now), self:AddonOnline())
end

-- Closes the prompts for characters a roster scan saw leave the guild (in
-- case the game's message about it was missed), or that were since purged. Returns true when any
-- closed.
function Greet:dropDeparted(now)
    local prompts = self.queue:All(now)
    -- With nothing waiting, the guild's data isn't looked at (or created).
    if prompts[1] == nil then
        return false
    end
    local partition = self.context()
    if partition == nil then
        return false
    end
    local removed = false
    local index
    for index = 1, #prompts do
        local character = partition:GetCharacter(prompts[index].key)
        -- A login prompt is only raised for a stored guild member, so one
        -- whose character is gone (purged after a scan saw them leave) is
        -- closed too; a join prompt can come before the first scan.
        if (character ~= nil and character.departed ~= nil)
            or (character == nil and prompts[index].category ~= addon.GreetPolicy.JOIN)
        then
            removed = self.queue:Remove(prompts[index].player) or removed
        end
    end
    return removed
end

-- Whole seconds until Greet unlocks: 0 when it isn't locked.
function Greet:LockedFor(now)
    if self.readyAt == nil or type(now) ~= "number" or now >= self.readyAt then
        return 0
    end
    return math.ceil(self.readyAt - now)
end

-- Whether group friends are highlighted, and get Guild Greet's perks: the
-- user's setting, on without saved data.
function Greet:HighlightsFriends()
    local store = self.store()
    return store == nil or store:GreetHighlightFriends()
end

-- The group friend tier (GroupFriends) of the player character `key`
-- belongs to, or nil, as is everyone while highlighting is off.
function Greet:FriendTier(key)
    if not self:HighlightsFriends() then
        return nil
    end
    return self:groupedTier(key)
end

-- The group friend tier of `key`'s player, highlighting or not.
function Greet:groupedTier(key)
    if self.friendTier == nil then
        return nil
    end
    local ok, tier = pcall(self.friendTier, key)
    return ok and tier or nil
end

-- Who the user greets (FellowshipStore.GREET_FOR): everyone without saved
-- data.
function Greet:GreetFor()
    local store = self.store()
    return store ~= nil and store:GreetFor() or addon.FellowshipStore.GREET_FOR.everyone
end

-- Whether the user only greets players they've grouped with (or only their
-- Friends): a prompt then needs the player to pass (Passes).
function Greet:OnlyGrouped()
    return self:GreetFor() ~= addon.FellowshipStore.GREET_FOR.everyone
end

-- True when the user's choice of who to greet leaves out the player
-- character `key` belongs to: Grouped with needs any group friend tier
-- (Friend included), My Friends a Friend or Top 5. Highlighting on or off
-- doesn't matter.
function Greet:NeverGrouped(key)
    local choice = self:GreetFor()
    if choice == addon.FellowshipStore.GREET_FOR.everyone then
        return false
    end
    local tier = self:groupedTier(key)
    if choice == addon.FellowshipStore.GREET_FOR.friends then
        return not addon.GroupFriends.IsStarred(tier)
    end
    return tier == nil
end

-- Closes the prompts whose player has had their current cap of greetings,
-- which can fall after they were counted (highlighting turned off, or a
-- friend's tier dropping). Returns true when any closed.
function Greet:dropCapped(now)
    local removed = false
    local prompts = self.queue:All(now)
    local index
    for index = 1, #prompts do
        local prompt = prompts[index]
        if not prompt.preview and self.tally:Reached(prompt.player, self:Cap(prompt.category, prompt.key), now) then
            removed = self.queue:Remove(prompt.player) or removed
        end
    end
    return removed
end

-- Closes the prompts, shown or waiting to show, for players the user's
-- choice of who to greet leaves out (NeverGrouped). Returns true when any
-- closed.
function Greet:dropUngrouped(now)
    if not self:OnlyGrouped() then
        return false
    end
    local removed = false
    local prompts = self.queue:All(now)
    local index
    for index = 1, #prompts do
        if self:NeverGrouped(prompts[index].key) then
            removed = self.queue:Remove(prompts[index].player) or removed
        end
    end
    return removed
end

-- Draws the waiting prompts, with Greet locked while a cooldown runs. Each
-- prompt's group friend tier is looked up as it's drawn, so a change shows
-- at the next draw. A cooldown that ended with no prompt showing resets the
-- streak.
function Greet:Refresh()
    local now = self.now()
    if type(now) ~= "number" then
        return
    end
    self:watchSnooze(now)
    if self.view == nil then
        return
    end
    self:dropDeparted(now)
    self:dropSnoozed(now)
    self:dropUngrouped(now)
    self:dropSlowed(now)
    self:dropCapped(now)
    local prompts = self.queue:Visible(now)
    -- A held prompt's Greet stays locked until Slow mode's cooldown ends.
    local slowFor = math.ceil(self:SlowFor(now))
    local holding = false
    local index
    for index = 1, #prompts do
        local prompt = prompts[index]
        prompt.friendTier = self:FriendTier(prompt.key)
        if prompt.preview and self:HighlightsFriends() then
            prompt.friendTier = prompt.previewTier
        end
        prompt.heldFor = nil
        if slowFor > 0 and prompt.category ~= addon.GreetPolicy.JOIN and not prompt.preview then
            prompt.heldFor = slowFor
            holding = true
        end
        local previewFor = prompt.previewHeldUntil and math.ceil(prompt.previewHeldUntil - now) or 0
        if previewFor > 0 then
            prompt.heldFor = previewFor
            holding = true
        end
    end
    if holding then
        self:tickHold()
    end
    local lockedFor = self:LockedFor(now)
    if lockedFor == 0 then
        self.readyAt = nil
        if #prompts == 0 then
            self.streak = 0
        end
    end
    pcall(self.view.Show, self.view, prompts, {
        greet = function(player)
            self:Greet(player)
        end,
        close = function(player)
            self:Close(player)
        end,
        dismissAll = function()
            self:DismissAll()
        end,
        snooze = function()
            self:Snooze()
        end,
    }, lockedFor)
end

-- The user pressed Greet: unless Greet is locked, posts a random greeting
-- from the prompt's category (inside the press, as the game requires),
-- closes the prompt, and locks Greet for the next cooldown. Returns the text
-- sent, or nil.
function Greet:Greet(player)
    local now = self.now()
    if type(now) == "number" and (self:dropDeparted(now) or self:dropUngrouped(now) or self:dropSlowed(now)) then
        self:Refresh()
    end
    local prompt = self.queue:Get(player)
    -- A test prompt posts nothing, counts nothing and starts no cooldown.
    if prompt ~= nil and prompt.preview then
        if type(now) == "number" and (prompt.previewHeldUntil or 0) <= now then
            self.queue:Remove(player)
            self:Refresh()
        end
        return nil
    end
    if prompt == nil or type(now) ~= "number" or self:LockedFor(now) > 0
        or (prompt.category ~= addon.GreetPolicy.JOIN and self:SlowFor(now) > 0)
    then
        return nil
    end
    self.queue:Remove(player)
    local text
    if not self.tally:Reached(prompt.player, self:Cap(prompt.category, prompt.key), now) then
        text = self:post(prompt, now)
    end
    if text ~= nil then
        self:startCooldown(now)
        local store = self.store()
        if store ~= nil then
            store:SetGreetWeight(addon.GreetWeight.Added(store:GreetWeight(), now))
        end
        if prompt.category ~= addon.GreetPolicy.JOIN and self:SlowMinutes() > 0 then
            self:startSlowMode(now)
        end
    end
    self:Refresh()
    return text
end

-- Test prompts (the Dev build's /agfdev greettest): a login prompt for each
-- of `entries` ({ key, tier }), shown at once, marked `preview`, and drawn
-- as group friend tier `tier` (GroupFriends) whatever the player's real
-- one, so the user can see how each tier looks without waiting for one to
-- log in. Greet on one posts nothing and just closes it. With
-- `holdSeconds`, a Frequent or Top 5 one shows as held in Slow mode,
-- counting down that long, whatever the guild's Slow mode. Returns how many
-- were raised.
function Greet:Preview(entries, holdSeconds)
    local partition = self.context()
    local now = self.now()
    if partition == nil or type(now) ~= "number" then
        return 0
    end
    local raised = 0
    local index
    for index = 1, #entries do
        local key = entries[index].key
        local character = partition:GetCharacter(key)
        if character ~= nil then
            local prompt = {
                category = addon.GreetPolicy.LOGIN,
                player = self.policy:PlayerOf(key),
                key = key,
                rawName = character.name or key,
                preview = true,
                previewTier = entries[index].tier,
            }
            prompt.label = self:Names(key, prompt.rawName).name
            self.queue:Add(prompt, now, 0)
            if type(holdSeconds) == "number" and holdSeconds > 0 and addon.GroupFriends.HasPerks(prompt.previewTier) then
                prompt.previewHeldUntil = now + holdSeconds
                self:holdUntil(prompt, prompt.previewHeldUntil + self.queue.lifetime, now)
            else
                self.after(prompt.expiresAt - now, function()
                    self:Refresh()
                end)
            end
            raised = raised + 1
        end
    end
    self:Refresh()
    return raised
end

-- Starts Slow mode's cooldown from `now`; the next Refresh closes every
-- other non-join prompt.
function Greet:startSlowMode(now)
    local store = self.store()
    if store ~= nil then
        store:SetGreetSlowPressedAt(now)
    end
end

-- During Slow mode's cooldown, closes every non-join prompt, shown or still
-- waiting to show (including one raised before the setting was turned up),
-- except held friends'. A held prompt is kept until the cooldown ends and
-- for a prompt's usual lifetime after, worked out again at each draw, so a
-- shortened cooldown shortens it too. Returns true when any closed.
function Greet:dropSlowed(now)
    local slowFor = self:SlowFor(now)
    if slowFor == 0 then
        return false
    end
    local removed = false
    local prompts = self.queue:All(now)
    local index
    for index = 1, #prompts do
        local prompt = prompts[index]
        if prompt.category ~= addon.GreetPolicy.JOIN and not prompt.preview then
            if self:HasPerks(prompt.key) then
                self:holdUntil(prompt, now + slowFor + self.queue.lifetime, now)
            else
                removed = self.queue:Remove(prompt.player) or removed
            end
        end
    end
    return removed
end

-- Keeps held `prompt` until `heldUntil`, or its usual expiry if that's
-- later, with a redraw then.
function Greet:holdUntil(prompt, heldUntil, now)
    local expiresAt = math.max(prompt.showAt + self.queue.lifetime, heldUntil)
    if prompt.expiresAt == expiresAt then
        return
    end
    prompt.expiresAt = expiresAt
    self.after(expiresAt - now, function()
        self:Refresh()
    end)
end

-- Redraws in a second, so a held prompt's countdown runs; one redraw at a
-- time.
function Greet:tickHold()
    if self.holdTicking then
        return
    end
    self.holdTicking = true
    if not self.after(1, function()
        self.holdTicking = false
        self:Refresh()
    end) then
        self.holdTicking = false
    end
end

-- Locks Greet for 2 seconds more than the last cooldown in a row, and
-- redraws every second until it unlocks. Without timers, Greet never locks.
function Greet:startCooldown(now)
    self.streak = self.streak + 1
    self.cooldownId = self.cooldownId + 1
    local id = self.cooldownId
    self.readyAt = now + GuildGreet.COOLDOWN_STEP_SECONDS * self.streak
    local function tick()
        if self.cooldownId ~= id then
            return
        end
        self:Refresh()
        if self.readyAt ~= nil then
            self.after(1, tick)
        end
    end
    if not self.after(1, tick) then
        self.readyAt = nil
        self.streak = 0
    end
end

-- Which greetings a prompt picks from (a GreetingLibrary category): the
-- Friends greetings for a login or welcome back of a starred friend
-- (GroupFriends.IsStarred) while Friends is on and has any, else the
-- prompt's own category. A join always uses Join. Only the words change:
-- the prompt itself (title, cap, switch) is the occasion's.
-- `starred`, `friendsOn` and `friendsCount` are what's known now.
function GuildGreet.GreetingsCategory(category, starred, friendsOn, friendsCount)
    if (category == addon.GreetPolicy.LOGIN or category == addon.GreetPolicy.WELCOME_BACK)
        and starred and friendsOn and (friendsCount or 0) > 0
    then
        return GuildGreet.FRIENDS
    end
    return category
end

-- The category `prompt`'s greeting comes from (GreetingsCategory).
function Greet:greetingsCategory(prompt, library)
    local store = self.store()
    local friendsOn = store == nil or store:GreetCategoryEnabled(GuildGreet.FRIENDS)
    local starred = addon.GroupFriends.IsStarred(self:groupedTier(prompt.key))
    return GuildGreet.GreetingsCategory(prompt.category, starred, friendsOn,
        #library:Greetings(GuildGreet.FRIENDS))
end

-- Posts a random greeting for `prompt` (from greetingsCategory), using the
-- names as they are now, counts it, and tells older versions (see
-- LEGACY_GREETED). Returns the text sent, or nil.
function Greet:post(prompt, now)
    local library = self:Library()
    local greeting = library:Pick(self:greetingsCategory(prompt, library))
    local text
    if greeting ~= nil then
        text = addon.GreetingLibrary.Render(greeting, self:Names(prompt.key, prompt.rawName))
        if not self.send(text) then
            text = nil
        end
    end
    if text ~= nil then
        self.tally:Add(prompt.player, self:ownGreeter(), prompt.raisedAt, now)
        if GuildGreet.LEGACY_GREETED then
            pcall(self.announce, {
                v = GuildGreet.PROTOCOL, t = GuildGreet.TYPE_GREETED, c = prompt.key, a = prompt.raisedAt,
            })
        end
    end
    return text
end

-- Another add-on user's "greeted" message (see LEGACY_GREETED), from
-- `sender` (a name as the game reports it). Counts their greeting, once per
-- greeter however it's heard (their line in guild chat too), and closes
-- the user's prompt once the player has had enough. Messages from the
-- user's own characters, about players this add-on can't place, or for an
-- arrival that's long past are ignored. Returns true when it was counted.
function Greet:OnGreeted(message, sender)
    if not GuildGreet.LEGACY_GREETED or type(message) ~= "table" or message.v ~= GuildGreet.PROTOCOL
        or message.t ~= GuildGreet.TYPE_GREETED or type(message.c) ~= "string" or type(message.a) ~= "number"
    then
        return false
    end
    local partition, normalizer = self.context()
    local now = self.now()
    local senderKey = normalizer and normalizer:Key(sender)
    if senderKey == nil or type(now) ~= "number" or self:IsOwn(senderKey) then
        return false
    end
    -- A player is placed by the database, or by a prompt the user has for
    -- them (someone who just joined isn't in the database yet).
    local player = self.policy:PlayerOf(message.c)
    local prompt = self.queue:Get(player)
    if partition:GetCharacter(message.c) == nil and prompt == nil then
        return false
    end
    local before = self.tally:Count(player, now)
    if self.tally:Add(player, self.policy:PlayerOf(senderKey), message.a, now) == before then
        return false
    end
    if prompt ~= nil and not prompt.preview and self.tally:Reached(player, self:Cap(prompt.category, prompt.key), now)
        and self.queue:Remove(player)
    then
        self:Refresh()
    end
    return true
end

-- Who the user counts as when they greet, on any of their characters.
function Greet:ownGreeter()
    local selfKey = self.selfKey()
    return selfKey and self.policy:PlayerOf(selfKey) or "self"
end

-- Whether `lowered` (a chat line, case-folded with NameNormalizer.Fold)
-- contains `name` as a whole word: not inside a longer word. Letters
-- outside ASCII count as part of a word, so accented names aren't matched
-- inside longer ones. A name shorter than MIN_NAME_LETTERS characters (not
-- bytes: "é" is one) never matches.
local function namesWord(lowered, name)
    if type(name) ~= "string" then
        return false
    end
    -- UTF-8 continuation bytes don't start a character.
    local letters = #name - select(2, string.gsub(name, "[\128-\191]", ""))
    if letters < GuildGreet.MIN_NAME_LETTERS then
        return false
    end
    name = addon.NameNormalizer.Fold(name)
    local function wordByte(index)
        local byte = string.byte(lowered, index)
        return byte ~= nil and (byte >= 128 or string.find(string.char(byte), "^%w") ~= nil)
    end
    local start = 1
    while true do
        local first, last = string.find(lowered, name, start, true)
        if first == nil then
            return false
        end
        if not wordByte(first - 1) and not wordByte(last + 1) then
            return true
        end
        start = first + 1
    end
end

-- Whether a chat line names `prompt`'s player: their alias as a whole, or
-- their character or main, or a part of a two-part name, each also without
-- a realm (a connected realm's "Anvil-Stormrage" is written "Anvil"; an
-- alias "Tank-Healer" is never cut to "Tank").
function Greet:NamedIn(lowered, prompt)
    local names = self:Names(prompt.key, prompt.rawName)
    if namesWord(lowered, names.name) then
        return true
    end
    local _, name
    for _, name in ipairs({ names.character, names.characterfirst, names.characterlast,
        names.main, names.mainfirst, names.mainlast })
    do
        if namesWord(lowered, name)
            or (type(name) == "string" and namesWord(lowered, string.match(name, "^([^%-]+)%-")))
        then
            return true
        end
    end
    return false
end

-- A line in guild chat, `message` from `sender` (a name as the game
-- reports it). Counts as a greeting from the sender for each waiting prompt
-- whose player it names, except the player's own lines, and closes those
-- prompts once their player has had enough. Returns how many prompts it
-- counted for.
function Greet:OnGuildChat(message, sender)
    local now = self.now()
    -- With no prompt waiting, a chat line can't count for anyone.
    if type(now) ~= "number" or not self.queue:HasAny(now) then
        if addon.PerfCounters ~= nil then
            addon.PerfCounters.Bump("greetChecksSkipped")
        end
        return 0
    end
    if addon.PerfCounters ~= nil then
        addon.PerfCounters.Bump("greetChecks")
    end
    local _, normalizer = self.context()
    local senderKey = normalizer and normalizer:Key(sender)
    if type(message) ~= "string" or senderKey == nil or type(now) ~= "number" then
        return 0
    end
    local greeter = self:IsOwn(senderKey) and self:ownGreeter() or self.policy:PlayerOf(senderKey)
    local lowered = addon.NameNormalizer.Fold(message)
    local counted, closed = 0, false
    local prompts = self.queue:All(now)
    local index
    for index = 1, #prompts do
        local prompt = prompts[index]
        -- The player's own lines don't count, even when a scan linked
        -- them after the prompt was raised.
        local own = greeter == prompt.player or greeter == self.policy:PlayerOf(prompt.key)
        if not own and not prompt.preview and self:NamedIn(lowered, prompt) then
            local before = self.tally:Count(prompt.player, now)
            if self.tally:Add(prompt.player, greeter, prompt.raisedAt, now) > before then
                counted = counted + 1
                if self.tally:Reached(prompt.player, self:Cap(prompt.category, prompt.key), now) then
                    closed = self.queue:Remove(prompt.player) or closed
                end
            end
        end
    end
    if closed then
        self:Refresh()
    end
    return counted
end

-- The user closed a prompt without greeting.
function Greet:Close(player)
    self.queue:Remove(player)
    self:Refresh()
end

-- The user closed the Greetings card: every prompt showing now closes
-- without a greeting. Ones still waiting to show are kept.
function Greet:DismissAll()
    local now = self.now()
    if type(now) ~= "number" then
        return
    end
    local prompts = self.queue:Visible(now)
    local index
    for index = 1, #prompts do
        self.queue:Remove(prompts[index].player)
    end
    self:Refresh()
end

-- The user entered (true) or left (false) combat or a boss encounter.
-- Prompts wait until it's over; any still current then appear.
function Greet:OnCombatChanged(inCombat)
    self.queue:SetHeld(inCombat)
    self:Refresh()
end

-- A category's prompts were turned on or off. Turning them off closes any
-- waiting.
function Greet:OnCategoryChanged(category, enabled)
    if not enabled then
        self.queue:RemoveCategory(category)
        self:Refresh()
    end
end

-- Guild Greet was turned on or off, everywhere or on this character.
-- Turning it off clears waiting prompts.
function Greet:OnEnabledChanged(enabled)
    if not enabled then
        self.queue:Clear()
        self:Refresh()
    end
end
