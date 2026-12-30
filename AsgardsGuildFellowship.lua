local addonName, addon = ...

-- Composition root: builds the modules in order. Besides the adapter, this is
-- the only place that consults the client profile.
local client = addon.Compatibility.Create()
local clientProfile = client:GetClientProfile()
local version = client:GetAddOnMetadata("Version") or "unknown"
local router = addon.CommandRouter.Create(function(message)
    client:Print(message)
end)

local libraryCheck = addon.LibraryCheck.Create(client)

router:Register("help", "show available commands", function()
    router:PrintHelp()
    client:Print(addon.Identity.chatPrefix .. " Version " .. version ..
        " on " .. clientProfile.label .. ".")
    client:Print(libraryCheck:Summary())
end)

-- Libraries load before this file, so they are checked now. The router still
-- starts, so `help` works with libraries missing.
local missingLibraries = libraryCheck:MissingMessage()
if missingLibraries ~= nil then
    client:Print(missingLibraries)
end

local persistence, rosterController, entryPoints, chatAnnotator, comm, settings, addonOptions
-- Guild sync v2: the roster's cards, sent and heard live (set up with guild
-- sync below), and the current guild's roster on cards; withdrawRequest
-- takes back one of the user's waiting requests (see Requests:Withdraw).
local cardSync, rosterCardsOf, withdrawRequest
-- Takes in and sends an officer card just written here (set up with guild
-- sync below).
local shareOfficerCard = function() end
-- Officer settings on cards: taken in, and those held before v2 carried
-- (set up with guild sync below).
local settingCards = function() end
local settingsToCards = function() end
-- Settings › Fellowship: the linked guilds, read and edited (set up with
-- guild sync below), its tab once drawn, and fellowship cards taken in.
-- On the add-on's table: the main chunk has no locals to spare.
addon.fellowship = { cards = function() end }
-- Membership dates on cards (set up with the dates below).
local dateCards = function() end
local datesToCards = function() end
-- Officers' eyes only: the Guild Log and promotion ticks on cards (set up
-- with the guild log below).
local shareLogEntries = function() end
local officerCards = function() end
local officerToCards = function() end
-- The officer channel probe's own messages (set up with the guild log
-- below).
local onOfficerLogMessage = function() end
-- Writes and sends a guild sync v2 profile card (set up with guild sync
-- below).
local writeProfileCard = function() end
-- Logs this user's own roster edits (set up with guild sync below).
local logLocalLinks = function() end
local logLocalAlias = function() end
-- A member's roster edit as their request (set up with guild sync below).
local askFor = function() end
-- Guild notes as requests: an officer's add-on handles them, and the
-- guild's NoteInbox for showing them (set up with guild sync below).
local handleNotes = function() end
local noteInboxOf, liveNotes
-- Officers' add-ons adopt former officers' cards (set up with guild sync
-- below).
local adoptOrphans = function() end
-- The scan tail (adoption, note handling) waits out combat and instances:
-- `held` is why it waits ("combat", "instance"), or nil; `last` is the
-- last finished scan's cost, for `/agf probe ranks`; `run` and `resume`
-- are set up with guild sync below.
addon.scanTail = {
    held = nil,
    run = function() end,
    resume = function() end,
    hold = function() end,
    last = { held = nil, longestMs = 0, baseReads = 0, baseSteps = 0 },
}
-- The officers' view of guild notes as requests (set up with the guild
-- roster overlay below), and a counter that changes whenever cards that
-- could change it do.
local noteView = function() end
local noteVersion = 0
-- The officers' guild log for the current guild, or nil for everyone else
-- (set up with guild sync below).
local guildLogOf = function()
    return nil
end
local requestGuildLog, readGuildLog, recordLiveMembership = function() end, function() end, function() end
-- The officer channel probe (see GuildLogSync).
local guildLogSync
-- Membership dates (see MembershipDates), set up with guild sync below:
-- what a roster scan saw, and the officer's lines for the player panel.
local observeMembership, membershipLines, earliestJoin = function() end, function() end, function() end
-- An add-on message was heard from a character (see MembershipDates:Heard).
local heardFrom = function() end
-- A guild chat line, for the Discord bridge (see DiscordSightings), set up
-- with guild sync below.
local observeDiscordLine = function() end
-- A function(playerId) -> that player's Discord verification
-- (DiscordSightings:Verification), for the guild's cards as they are now;
-- nil before guild sync is set up.
local discordVerification = function() end
-- The Roster's Review tab: the Discord bridge's merge offers, each with
-- its words (DiscordSightings:Offers and OfferText); none for a member.
local discordReviews = function()
    return {}
end
-- Promotions: the requirements (see RankRequirements), ticks and snoozes,
-- set up with guild sync below; Rank management's pages read and edit them
-- through it.
local promotions = {
    askOnce = function() end,
    prune = function() end,
    changed = function() end,
    readyKeys = function()
        return nil
    end,
}
-- Catch-up's conversions of older officer data to cards (requirements,
-- settings, dates, the Guild Log and ticks): each step's source on its last
-- run this session, per saved card table.
promotions.converted = setmetatable({}, { __mode = "k" })
-- Whether catch-up's conversion `step` into `store` has its source changed
-- since its last run, the source being every value after `step` (saved
-- tables and their revisions). Unchanged, every card it would merge is
-- already held, or was replaced by a newer one.
promotions.sourceChanged = function(store, step, ...)
    local runs = promotions.converted[store.data]
    if runs == nil then
        runs = {}
        promotions.converted[store.data] = runs
    end
    local count, last = select("#", ...), runs[step]
    if last ~= nil and last.n == count then
        local index
        for index = 1, count do
            if last[index] ~= select(index, ...) then
                last = nil
                break
            end
        end
        if last ~= nil then
            return false
        end
    end
    runs[step] = { n = count, ... }
    return true
end
local guildGreet, greetPrompts, guildRecruit, recruitPrompts, officerAuthority, slowModeConfig
-- The releases guildmates' add-ons run, from their messages. Kept on the
-- add-on, since this file is at Lua's limit of top-level locals.
addon.versionWatcher = addon.AddonVersion.Create(version)
local guildMail, guildMailWindow, mailboxTab, guildWelcome
local guildNoteOverlay
-- The add-on's new window (see AgfWindow) and the LFG button (see
-- LfgButton), set up with the settings below.
local agfWindow, lfgButton
-- The Guild LFG Board: the player's own listing, the listings heard from
-- guildmates, and the page drawing them (set up with the settings below).
local lfgListing, lfgBoard, lfgPage, drawLfgBoard, onLfgMessage, probeLfg
-- What the LFG button and drawer show (LfgDrawerModel), and the redraw of
-- the button and the board when anything they show may have changed.
local lfgDrawer = addon.LfgDrawerModel.Create()
local lfgRefresh = function() end
-- When the party changes, what happens to the listing (LfgTrigger), and
-- how long a leader who handed the lead on keeps it before ending it.
local lfgTrigger = addon.LfgTrigger.Create()
local lfgOnParty = function() end
local lfgOnZone = function() end
-- The player says yes to listing a party led from outside the guild: they
-- claim contact (see LfgTrigger).
local lfgClaim = function() end
-- A guildmate logged off: their listing is handed on or dropped.
local lfgOnOffline = function() end
-- Ask to join: the roles the current character can ask a dungeon listing
-- for, asking, and the leader's Invite and Decline; and announcing the
-- player's listing again (when whether it takes asks changed); and the
-- slot-open path: the party as last seen, the open slot (false, or { role
-- }), the answer to "fill the empty slot?" and the party's listing.
-- (One table: the main chunk is near Lua's 200-local limit.)
local lfgJoin = {
    askRoles = function() return {} end,
    ask = function() end,
    invite = function() end,
    decline = function() end,
    announce = function() end,
    sweep = function() return {} end,
    before = {},
    slot = false,
    fillSlot = function() end,
    postSlot = function() end,
    partyListing = function() return nil end,
    -- Ends the player's listing (the drawer's End listing); set once the
    -- board's wiring is.
    endListing = function() end,
    -- Roles chosen on the board for the party's members, by member key: set
    -- by the lister for anyone, or heard from a member for themself. They
    -- win over the game's party menu, and go when the member leaves.
    roleChoices = {},
    -- The role the player chose for themself in someone else's party, until
    -- the lister's listing shows it.
    myRole = nil,
    -- The number of the player's latest role request, so a refusal of an
    -- older one doesn't undo it.
    roleRequest = 0,
    -- Drops the player's role choice once their lister's listing shows it;
    -- set once the board's wiring is.
    settleMyRole = function() end,
    -- For /agf probe lfg: board messages sent (and refused by the add-on
    -- channel), heard, and ignored, by reason, since login.
    stats = { sent = 0, refused = 0, heard = 0, ignored = {} },
    -- /agfdev lfgtest's stand-in "fill the empty slot?" is showing.
    standInSlot = false,
    -- The guildmates in the player's zone, for the button's Show Nearby.
    nearby = function() return nil end,
    -- The characters whose add-on was heard this session.
    heardAddon = {},
    -- Nudges: what's been nudged, ignored and snoozed this session, and the
    -- group the drawer is nudging about now, if any.
    nudges = addon.LfgNudgePolicy.Create(),
    nudge = nil,
    -- A run's passengers' picks (dungeon ids) by their key, from their asks,
    -- and /agfdev lfgtest's stand-in "choose a dungeon?" ({ range,
    -- passengers }), if any.
    runPicks = {},
    standInRun = nil,
    -- Passing the party's lead on (LfgLeadHandoff): this player's side as
    -- the old leader, and a hand-off that came before the player led (kept
    -- a few seconds), set up with the board's wiring.
    leadHandoff = addon.LfgLeadHandoff.Create(),
    pendingLead = nil,
    startLeadHandoff = function() end,
    takeOverLead = function() return false end,
}
local LFG_HAND_OFF_SECONDS = 5
-- A guildmate's group-friend tier by character key (set up with the group
-- friends below).
local lfgFriendTier = function() return nil end
-- The Friends page in the new window, and drawing it, set up with the group
-- friends below. (One table: the main chunk is near Lua's 200-local limit.)
local friendsUi = {
    page = nil,
    draw = function() end,
    -- The Roster page, which shares the Friends page's player panel.
    roster = nil,
    drawRoster = function() end,
    -- The officers' Rank management page.
    rankPage = nil,
}
-- `/agf` and the general entry points: opens the window on the Guild Roster,
-- or with `toggle`, closes it when it's already showing the Roster.
function friendsUi.showRoster(toggle)
    if agfWindow == nil then
        return false
    end
    if toggle and agfWindow:IsOpen() and agfWindow:Page() == "roster" then
        agfWindow:Close()
        return true
    end
    local opened, failure = agfWindow:Open("roster")
    if not opened then
        rosterController:Print("The Guild Roster can't open on this client: " .. tostring(failure))
    end
    return opened
end
-- A member selected in the game's guild roster: the Guild Roster shows
-- their player, when it's showing. False when it isn't, or the add-on has
-- no record of them.
function friendsUi.followGuildRoster(name)
    if agfWindow == nil or not agfWindow:IsOpen() or agfWindow:Page() ~= "roster" or friendsUi.roster == nil then
        return false
    end
    local guild, partition, normalizer = rosterController:QuietContext()
    local key = guild and type(name) == "string" and normalizer:Key(name) or nil
    local character = key and partition:GetCharacter(key)
    if character == nil or character.player == nil then
        return false
    end
    friendsUi.roster:Refresh(character.player)
    return true
end
-- Rank management, the Friends page's player panel, the sidebar and the
-- window's badges follow a change while the window is open. An officer
-- page open for a user who's no longer an officer gives way to a page they
-- may see.
function friendsUi.followRank()
    if agfWindow == nil or not agfWindow:IsOpen() then
        return
    end
    agfWindow:RefreshBadges()
    agfWindow:RefreshModules()
    if friendsUi.rankPage ~= nil and agfWindow:Page() == "rank" then
        friendsUi.rankPage:Update()
    elseif friendsUi.page ~= nil and agfWindow:Page() == "friends" then
        -- The panel's Rank tab follows, and goes for a demoted officer.
        friendsUi.page:Update()
    end
end
-- The Greetings page in the new window, once it's drawn.
local greetingsUi = {
    page = nil,
}
-- The key the new UI saves this character's layout under: its GUID, the
-- same in every guild (or with none), else its full name.
local function layoutKey()
    return client:GetPlayerGuid() or client:GetPlayerFullName()
end
local locationBoard, locationScheduler, mapPins, onLocationMessage, startLocations, shareLocationNow
local dropOfflineLocations, dropLocationOf
-- Records the party in the local group history (set up with the Guild LFG
-- Board below).
local recordParty = function() end
-- Remembers that this install logged in on the current character (set up
-- with the roster below).
local recordOwnCharacter = function() end
if clientProfile.supported then
    -- Where the region stands in for the realm (WoW Forever), data saved
    -- under the realm the game used to name moves to the region.
    persistence = addon.Persistence.Create(client, {
        homeRealm = function()
            return client:RealmIsRegion() and client:GetRegionName() or nil
        end,
    })
    comm = addon.Comm.Create(client, addon.Identity.commPrefix, addon.Identity.liveCommPrefix,
        addon.Identity.lfgCommPrefix, addon.Identity.greaterCommPrefix)
    -- Every message says which release sent it; a Dev build says nothing.
    comm:SetVersion(addon.AddonVersion.Advertised(version))
    -- Every whisper is checked just before it goes out: a guildmate the
    -- roster or the party says isn't playing isn't whispered.
    comm:SetOnlineCheck(function(name)
        if client:IsInGroup() then
            local members = client:GetGroupMembers()
            local index
            for index = 1, #members do
                if addon.WhisperGate.SameName(members[index].name, name) then
                    return members[index].online
                end
            end
        end
        local guild, _, normalizer = rosterController:QuietContext()
        local live = guild ~= nil and rosterController:LiveMembers(normalizer)[normalizer:Key(name)] or nil
        if live ~= nil then
            return live.online == true
        end
        return nil
    end)
    -- This install has logged in on this character: your own player on the
    -- Roster can offer it as an alt. Recorded once per session
    -- as soon as the roster knows the character (on a roster update or after
    -- a scan), not only after a scan that found something. Local only,
    -- never synced, never linked by itself.
    local recordedOwn
    recordOwnCharacter = function()
        local guild, partition = rosterController:QuietContext()
        local selfKey = rosterController:SelfKey()
        local now = client:Timestamp()
        if guild == nil or selfKey == nil or now == nil or partition:GetCharacter(selfKey) == nil then
            return
        end
        local recorded = partition.key .. "#" .. selfKey
        if recordedOwn ~= recorded and partition:RecordOwnCharacter(selfKey, now) then
            recordedOwn = recorded
        end
    end
    -- Which roles each class can fill here, for role preferences and the
    -- Guild LFG Board.
    local roleCatalog = addon.RoleCatalog.For(clientProfile.id)
    -- The roles a character is willing to play: its own preferences, else
    -- its class's roles. Nil outside a guild or for an unknown character.
    local function rolesOf(key)
        local guild, partition = rosterController:QuietContext()
        if guild == nil or key == nil then
            return nil
        end
        return roleCatalog:PreferencesOf(partition, key)
    end
    -- /agfdev adstest's stand-in Advertised Zones rows, while they show (the
    -- Dev build only, until a reload): when they started, who posted them,
    -- and the stand-in zones not yet turned back on.
    local recruitStandIns
    rosterController = addon.RosterController.Create({
        client = client,
        nameRules = clientProfile.nameRules,
        -- This user's own roster edits are logged to the players they
        -- changed.
        onMainLinksChanged = function(keys, before)
            logLocalLinks(keys, before)
        end,
        onAliasChanged = function(key, before)
            logLocalAlias(key, before)
        end,
        -- A Discord ID (an officer's), or a Discord alias, location or bio,
        -- set from the player panel: the user's own player's in their own
        -- name, an officer's for a guildmate on that player's main.
        onDiscordChanged = function(key, text)
            return writeProfileCard("discord", key, text)
        end,
        isDiscordLocked = function(key)
            local roster = rosterCardsOf()
            local character = roster and roster.partition:GetCharacter(key)
            return character ~= nil
                and addon.DiscordSightings.Create(roster):Verification(character.player).locked
        end,
        onProfileTextChanged = function(key, kind, text)
            return writeProfileCard(kind, key, text)
        end,
        -- An officer's edit is written as cards and sent at once; a
        -- member's alias or declared main becomes their request.
        onOrganized = function(operation, key, argument)
            local author, now = rosterController:SelfKey(), client:Timestamp()
            local roster = rosterCardsOf()
            if roster == nil or author == nil or now == nil then
                return
            end
            if not officerAuthority:IsOfficer(author) then
                askFor(roster, operation, key, argument, author, now)
                return
            end
            cardSync:Send(roster:Edit(operation, key, argument, author, now))
            if roster:Active() then
                roster:Rebuild(author, now, "local")
            end
        end,
        onScanStarted = function()
            -- Ranks may have changed since the last scan: read the flags again.
            if officerAuthority ~= nil then
                officerAuthority:Reset()
            end
            addon.scanTail.last.baseReads = addon.PerfCounters.Get("rankFlagReads")
            addon.scanTail.last.baseSteps = addon.PerfCounters.Get("orphanSteps")
            addon.scanTail.last.longestMs = 0
        end,
        onScanFinished = function(_, result)
            -- Once on cards, the roster is the cards', and notes are
            -- requests.
            local roster = rosterCardsOf()
            if roster ~= nil and roster:Active() then
                roster:Restore()
            end
            -- A scan is how a demotion or departure is seen. Held back while
            -- in combat or an instance. Before the official roster, only
            -- cards that don't change the roster are adopted (adoptOrphans),
            -- and notes wait (handleNotes).
            if roster ~= nil then
                addon.scanTail.run()
            end
            recordOwnCharacter()
            observeMembership()
            -- Linked guilds: the Fellowship's channel, and this guild's
            -- membership for the others.
            addon.fellowship.refresh()
            addon.fellowship.network:Publish(true)
            -- Once ranks are known, catch up on promotion requirements and
            -- ticks; a rank change makes a character's ticks stale.
            promotions.prune()
            promotions.askOnce()
            promotions.changed()
            -- Every add-on follows the guild's Slow mode setting, so each
            -- asks the officers' add-ons for it once ranks are known.
            -- Characters new to the guild may be due a welcome mail.
            if guildWelcome ~= nil and type(result) == "table" then
                guildWelcome:OnScan(result.newKeys)
            end
        end,
        -- Out-of-date guild notes are worked out again after every scan,
        -- sync, and manual change.
        onChanged = function()
            if guildNoteOverlay ~= nil then
                guildNoteOverlay:Refresh()
            end
            -- The new window's Roster and Rank management follow along while
            -- they show, and their badges while the window does.
            if agfWindow ~= nil and agfWindow:IsOpen() then
                if friendsUi.roster ~= nil and agfWindow:Page() == "roster" then
                    friendsUi.roster:Update()
                end
                -- Recruiters name players by alias or main, which a
                -- change here may have changed.
                local recruitment = friendsUi.recruitmentPage
                if recruitment ~= nil and agfWindow:Page() == "recruitment"
                    and recruitment:Tab() == addon.RecruitmentPage.RECRUITERS
                then
                    recruitment:RefreshRecruiters()
                end
                friendsUi.followRank()
            end
        end,
        recruitRecord = function(keys)
            return guildRecruit:RecordFor(keys)
        end,
        recentAds = function()
            if recruitStandIns ~= nil then
                return addon.RecruitStandIns.Ads(recruitStandIns.started, client:Timestamp() or 0,
                    recruitStandIns.posters, guildRecruit:Config())
            end
            return guildRecruit:KnownAds()
        end,
        guildLog = function()
            return (guildLogOf())
        end,
        rankName = function(index)
            local names = client:GetGuildRankNames()
            return names and names[index + 1] or nil
        end,
        offZones = function()
            if recruitStandIns ~= nil then
                return recruitStandIns.zones
            end
            return guildRecruit:OffZones()
        end,
        turnBackOn = function(zoneKey)
            if recruitStandIns ~= nil and addon.RecruitStandIns.IsStandIn(zoneKey) then
                local index
                for index = #recruitStandIns.zones, 1, -1 do
                    if recruitStandIns.zones[index].key == zoneKey then
                        table.remove(recruitStandIns.zones, index)
                    end
                end
                return
            end
            guildRecruit:TurnBackOn(zoneKey)
        end,
        isOfficer = function()
            return guildRecruit:IsOfficer()
        end,
        getDatabase = function()
            return persistence:GetDatabase()
        end,
    })
    router:Register("roster", "show or hide the Guild Roster", function()
        friendsUi.showRoster(true)
    end)
    router:Register("rescan", "rescan the guild roster now", function()
        rosterController:Rescan()
    end)
    -- Every setting, one section per feature. The AGF window and the slash
    -- commands both go through it.
    settings = addon.SettingsModel.Create()
    settings:AddSection("general", "General")
    settings:Add("general", {
        id = "minimap",
        kind = "toggle",
        label = "Show the minimap button",
        get = function()
            return entryPoints:MinimapShown()
        end,
        set = function(shown)
            return entryPoints:SetMinimapShown(shown)
        end,
    })
    -- The LFG button, per character. Hidden means "not participating right
    -- now"; later parts of the Guild LFG Board read it from here.
    settings:Add("general", {
        id = "lfgButton",
        kind = "toggle",
        label = "Show LFG button",
        get = function()
            local store, key = rosterController:Store(), layoutKey()
            return store == nil or key == nil or store:LfgButtonShown(key)
        end,
        set = function(shown)
            local store, key = rosterController:Store(), layoutKey()
            if store == nil or key == nil then
                return nil, "saved data is unavailable"
            end
            if not store:SetLfgButtonShown(key, shown) then
                return nil, "the saved layout is unreadable"
            end
            return true
        end,
    })
    -- A chat line for each new Guild LFG Board group the character could
    -- join, account-wide, off unless turned on.
    -- Account-wide: a new Ask to join request plays the ready-check sound.
    settings:Add("general", {
        id = "lfgAskSound",
        kind = "toggle",
        label = "Play a sound for Ask to join requests",
        get = function()
            local store = rosterController:Store()
            return store == nil or store:LfgAskSound()
        end,
        set = function(enabled)
            local store = rosterController:Store()
            if store == nil or not store:SetLfgAskSound(enabled) then
                return nil, "saved data is unavailable"
            end
            return true
        end,
    })
    -- Account-wide: a new group that fits opens the LFG drawer (a nudge),
    -- and plays a sound; both on unless turned off.
    settings:Add("general", {
        id = "lfgNudgeOpen",
        kind = "toggle",
        label = "Open the drawer for new groups",
        get = function()
            local store = rosterController:Store()
            return store == nil or store:LfgNudgeOpen()
        end,
        set = function(enabled)
            local store = rosterController:Store()
            if store == nil or not store:SetLfgNudgeOpen(enabled) then
                return nil, "saved data is unavailable"
            end
            return true
        end,
    })
    settings:Add("general", {
        id = "lfgNudgeSound",
        kind = "toggle",
        label = "Sound for new groups",
        get = function()
            local store = rosterController:Store()
            return store == nil or store:LfgNudgeSound()
        end,
        set = function(enabled)
            local store = rosterController:Store()
            if store == nil or not store:SetLfgNudgeSound(enabled) then
                return nil, "saved data is unavailable"
            end
            return true
        end,
    })
    -- Account-wide: a new listing starts shared with partner guilds (the
    -- Share with partners tick's starting value); on unless turned off.
    settings:Add("general", {
        id = "lfgSharePartners",
        kind = "toggle",
        label = "Share new groups with partners",
        get = function()
            local store = rosterController:Store()
            return store == nil or store:LfgSharePartners()
        end,
        set = function(enabled)
            local store = rosterController:Store()
            if store == nil or not store:SetLfgSharePartners(enabled) then
                return nil, "saved data is unavailable"
            end
            return true
        end,
    })
    settings:Add("general", {
        id = "lfgChatLine",
        kind = "toggle",
        label = "Chat line for new LFG groups for you",
        get = function()
            local store = rosterController:Store()
            return store ~= nil and store:LfgChatLine()
        end,
        set = function(enabled)
            local store = rosterController:Store()
            if store == nil then
                return nil, "saved data is unavailable"
            end
            if not store:SetLfgChatLine(enabled) then
                return nil, "the saved setting is unreadable"
            end
            return true
        end,
    })
    -- Whether the player's parties are listed on the Guild LFG Board when
    -- they form, account-wide, off unless turned on. Off, nothing is listed
    -- or asked until the player lists one.
    settings:Add("general", {
        id = "lfgAutoList",
        kind = "toggle",
        label = "Auto-list my parties on the Guild LFG Board",
        info = function()
            return "Off by default: a party you form or come to lead isn't listed, and you aren't asked. " ..
                "Turn it on to list it as soon as it forms, for what it looks like it's for, or to be asked " ..
                "when that isn't clear (or when someone in it isn't in the guild)."
        end,
        get = function()
            local store = rosterController:Store()
            return store ~= nil and store:LfgAutoList()
        end,
        set = function(enabled)
            local store = rosterController:Store()
            if store == nil then
                return nil, "saved data is unavailable"
            end
            if not store:SetLfgAutoList(enabled) then
                return nil, "the saved setting is unreadable"
            end
            return true
        end,
    })
    -- Whether the player's unlisted parties show on guildmates' Guild LFG
    -- Boards as Playing, account-wide, on unless turned off.
    settings:Add("general", {
        id = "lfgShareParty",
        kind = "toggle",
        label = "Show my party on the guild's board",
        info = function()
            return "On by default: a party you lead with a guildmate in it shows on the guild's Guild LFG " ..
                "Board as Playing, even when it isn't open to the guild. Nobody can ask to join it. Turn " ..
                "it off to keep your party to yourselves until you open it."
        end,
        get = function()
            local store = rosterController:Store()
            return store == nil or store:LfgShareParty()
        end,
        set = function(enabled)
            local store = rosterController:Store()
            if store == nil then
                return nil, "saved data is unavailable"
            end
            if not store:SetLfgShareParty(enabled) then
                return nil, "the saved setting is unreadable"
            end
            -- Off takes the party off guildmates' boards now; on puts it back.
            if lfgJoin.sharePlaying ~= nil then
                lfgJoin.sharePlaying()
            end
            return true
        end,
    })
    settings:AddSection("chatTags", "Chat Tags")
    settings:Add("chatTags", {
        id = "chatTags",
        kind = "toggle",
        label = "Tag guild and party chat speakers with their alias or main",
        get = function()
            local store = rosterController:Store()
            return store == nil or store:ChatTagsEnabled()
        end,
        set = function(enabled)
            local store = rosterController:Store()
            if store == nil then
                return nil, "saved data is unavailable"
            end
            if not store:SetChatTagsEnabled(enabled) then
                return nil, "the saved setting is unreadable, so they stay on"
            end
            return true
        end,
    })
    -- Each kind of tag's color, account-wide; unset, its default.
    local function tagColor(kind, label, sample)
        settings:Add("chatTags", {
            id = "chatTagColor:" .. kind,
            kind = "color",
            label = label,
            sample = sample,
            default = addon.ChatAnnotator.COLORS[kind],
            swatches = addon.ChatAnnotator.SWATCHES,
            get = function()
                local store = rosterController:Store()
                return store and store:ChatTagColor(kind) or addon.ChatAnnotator.COLORS[kind]
            end,
            set = function(color)
                local store = rosterController:Store()
                if store == nil then
                    return nil, "saved data is unavailable"
                end
                if not store:SetChatTagColor(kind, color) then
                    return nil, "the saved colors are unreadable"
                end
                return true
            end,
        })
    end
    tagColor("alias", "Alias tag color", "[TheTool]")
    tagColor("main", "Main's name tag color", "[Hammer]")
    settings:AddSection("guildGreet", "Guild Greet")
    settings:Add("guildGreet", {
        id = "guildGreet",
        kind = "toggle",
        label = "Show greet prompts",
        get = function()
            local store = rosterController:Store()
            return store == nil or store:GreetEnabled()
        end,
        set = function(enabled)
            local store = rosterController:Store()
            if store == nil then
                return nil, "saved data is unavailable"
            end
            if not store:SetGreetEnabled(enabled) then
                return nil, "the saved setting is unreadable, so it stays on"
            end
            return true
        end,
    })
    -- The character that's logged in; the set of characters it's off on is
    -- account-wide.
    settings:Add("guildGreet", {
        id = "greetCharacter",
        kind = "toggle",
        label = "Greet from this character",
        info = function()
            return "\"Show greet prompts\" turns Guild Greet on or off for every character on this account. " ..
                "This one only stops the prompts on the character you're playing now, for example an alt " ..
                "in another guild, and leaves your other characters as they are."
        end,
        get = function()
            local store, selfKey = rosterController:Store(), rosterController:SelfKey()
            return store == nil or selfKey == nil or store:GreetOnCharacter(selfKey)
        end,
        set = function(enabled)
            local store, selfKey = rosterController:Store(), rosterController:SelfKey()
            if store == nil then
                return nil, "saved data is unavailable"
            end
            if selfKey == nil then
                return nil, "this character isn't in a guild"
            end
            if not store:SetGreetOnCharacter(selfKey, enabled) then
                return nil, "the saved setting is unreadable, so it stays on"
            end
            return true
        end,
    })
    -- Saved as whether to greet inside instances, so on here is that off.
    settings:Add("guildGreet", {
        id = "greetInInstances",
        kind = "toggle",
        label = "Snooze greetings when in dungeon",
        info = function()
            return "On by default: you get no greet prompts inside dungeons, raids, battlegrounds, arenas and " ..
                "keystone runs. Guildmates who come online while you're inside aren't prompted for later. " ..
                "Turn this off to be prompted there too."
        end,
        get = function()
            local store = rosterController:Store()
            return store == nil or not store:GreetInInstances()
        end,
        set = function(enabled)
            local store = rosterController:Store()
            if store == nil then
                return nil, "saved data is unavailable"
            end
            if not store:SetGreetInInstances(not enabled) then
                return nil, "the saved setting is unreadable, so greetings stay snoozed there"
            end
            return true
        end,
    })
    settings:Add("guildGreet", {
        id = "greetSnoozeInParty",
        kind = "toggle",
        label = "Snooze greetings when in party",
        info = function()
            return "Off by default. While on, you get no greet prompts while you're in a party or raid group. " ..
                "Guildmates who come online then aren't prompted for later."
        end,
        get = function()
            local store = rosterController:Store()
            return store ~= nil and store:GreetSnoozeInParty()
        end,
        set = function(enabled)
            local store = rosterController:Store()
            if store == nil then
                return nil, "saved data is unavailable"
            end
            if not store:SetGreetSnoozeInParty(enabled) then
                return nil, "the saved setting is unreadable, so it stays off"
            end
            return true
        end,
    })
    settings:Add("guildGreet", {
        id = "greetFriendsWhileSnoozed",
        kind = "toggle",
        label = "Greet friends while snoozed",
        info = function()
            return "Off by default. While on, your starred group friends (Frequent, Top 5 and your Friends) " ..
                "still get greet prompts while greetings are snoozed."
        end,
        get = function()
            local store = rosterController:Store()
            return store ~= nil and store:GreetFriendsWhileSnoozed()
        end,
        set = function(enabled)
            local store = rosterController:Store()
            if store == nil then
                return nil, "saved data is unavailable"
            end
            if not store:SetGreetFriendsWhileSnoozed(enabled) then
                return nil, "the saved setting is unreadable, so it stays off"
            end
            return true
        end,
    })
    -- The Greetings card's Snooze, from the window too: snooze for half an
    -- hour, or wake greetings early.
    settings:Add("guildGreet", {
        id = "greetSnooze",
        kind = "action",
        label = "Snooze greetings for 30 minutes",
        activeLabel = "Wake greetings",
        info = function()
            local snoozedUntil = guildGreet and guildGreet:SnoozedUntil(client:Timestamp())
            if snoozedUntil == nil then
                return "Snooze stops greet prompts for 30 minutes. The Greetings card has a Snooze button too."
            end
            return "Snoozed: " .. math.ceil((snoozedUntil - client:Timestamp()) / 60) .. " min left."
        end,
        active = function()
            return guildGreet ~= nil and guildGreet:SnoozedUntil(client:Timestamp()) ~= nil
        end,
        run = function()
            if guildGreet == nil then
                return nil, "Guild Greet isn't running"
            end
            local done
            if guildGreet:SnoozedUntil(client:Timestamp()) ~= nil then
                done = guildGreet:Wake()
            else
                done = guildGreet:Snooze()
            end
            if not done then
                return nil, "saved data is unavailable"
            end
            return true
        end,
    })
    settings:Add("guildGreet", {
        id = "greetHighlightFriends",
        kind = "toggle",
        label = "Highlight group friends",
        info = function()
            return "On by default. Players you've grouped with show in blue on their prompts. The ones you've " ..
                "grouped with 4 or more times get a star too, and your 5 most grouped-with players a star and " ..
                "a purple name. It only uses your own party history, which is never shared."
        end,
        get = function()
            local store = rosterController:Store()
            return store == nil or store:GreetHighlightFriends()
        end,
        set = function(enabled)
            local store = rosterController:Store()
            if store == nil then
                return nil, "saved data is unavailable"
            end
            if not store:SetGreetHighlightFriends(enabled) then
                return nil, "the saved setting is unreadable, so it stays on"
            end
            return true
        end,
    })
    settings:Add("guildGreet", {
        id = "greetFor",
        kind = "choice",
        label = "Greet prompts for",
        choices = {
            { id = addon.FellowshipStore.GREET_FOR.everyone, label = "Everyone" },
            { id = addon.FellowshipStore.GREET_FOR.grouped, label = "Grouped with" },
            { id = addon.FellowshipStore.GREET_FOR.friends, label = "My Friends" },
        },
        info = function()
            return "Everyone by default. Grouped with: you only get greet prompts, welcomes to the guild " ..
                "included, for players you've grouped with at least once, and your Friends. My Friends: only " ..
                "for your Friends and your 5 most grouped-with players. Changing it closes waiting prompts " ..
                "that no longer fit. It works whether or not \"Highlight group friends\" is on."
        end,
        get = function()
            local store = rosterController:Store()
            return store ~= nil and store:GreetFor() or addon.FellowshipStore.GREET_FOR.everyone
        end,
        set = function(choice)
            local store = rosterController:Store()
            if store == nil then
                return nil, "saved data is unavailable"
            end
            if not store:SetGreetFor(choice) then
                return nil, "the saved setting is unreadable, so it stays as it is"
            end
            return true
        end,
    })
    -- Not saved, and only while the AGF window is open: closing it, or a
    -- reload, locks the prompts again.
    settings:Add("guildGreet", {
        id = "greetMove",
        kind = "action",
        offOnClose = true,
        label = "Move the Greetings card",
        activeLabel = "Done moving",
        active = function()
            return greetPrompts:IsUnlocked()
        end,
        run = function()
            return greetPrompts:SetUnlocked(not greetPrompts:IsUnlocked())
        end,
    })
    local categoryIndex
    for categoryIndex = 1, #addon.GreetingLibrary.CATEGORIES do
        local category = addon.GreetingLibrary.CATEGORIES[categoryIndex]
        settings:Add("guildGreet", {
            id = "greetCategory:" .. category.id,
            category = category.id,
            kind = "toggle",
            label = category.toggle,
            get = function()
                local store = rosterController:Store()
                return store == nil or store:GreetCategoryEnabled(category.id)
            end,
            set = function(enabled)
                local store = rosterController:Store()
                if store == nil then
                    return nil, "saved data is unavailable"
                end
                if not store:SetGreetCategoryEnabled(category.id, enabled) then
                    return nil, "the saved setting is unreadable, so it stays on"
                end
                return true
            end,
        })
    end
    local function greetNumber(id, label)
        local range = addon.FellowshipStore.GREET_NUMBERS[id]
        settings:Add("guildGreet", {
            id = id,
            kind = "number",
            label = label,
            min = range.min,
            max = range.max,
            get = function()
                local store = rosterController:Store()
                return store and store:GreetNumber(id) or range.default
            end,
            set = function(value)
                local store = rosterController:Store()
                if store == nil then
                    return nil, "saved data is unavailable"
                end
                if not store:SetGreetNumber(id, value) then
                    return nil, "the saved setting is unreadable"
                end
                return true
            end,
        })
    end
    greetNumber("welcomeBackMinutes", "Minutes away before coming back is a welcome back")
    settings:Add("guildGreet", {
        id = "greetCap",
        kind = "number",
        label = "Greetings (login, welcome back)",
        min = addon.FellowshipStore.GREET_CAP_MIN,
        max = addon.FellowshipStore.GREET_CAP_MAX,
        get = function()
            local store = rosterController:Store()
            return store and store:GreetCap() or addon.FellowshipStore.GREET_CAP_DEFAULT
        end,
        set = function(cap)
            local store = rosterController:Store()
            if store == nil then
                return nil, "saved data is unavailable"
            end
            if not store:SetGreetCap(cap) then
                return nil, "the saved setting is unreadable"
            end
            return true
        end,
    })
    greetNumber("welcomeCap", "Guild join welcomes")
    -- The greetings are edited on the AGF window's Greetings page, as /agf
    -- greet opens it.
    local function openGreetings()
        local opened, failure = agfWindow:Open("greetings")
        if not opened then
            rosterController:Print("The Greetings page can't open on this client: " .. tostring(failure))
        end
        return true
    end
    -- Officers set Slow mode for the whole guild; everyone else sees the
    -- guild's value but can't change it.
    local function slowModeOfficer()
        return slowModeConfig ~= nil and slowModeConfig:IsOfficer()
    end
    local slowMode = addon.SlowModeConfig.SETTINGS.slowModeMinutes
    settings:Add("guildGreet", {
        id = "greetSlowMode",
        kind = "number",
        slider = true,
        label = "Slow mode: minutes between each greeter's greetings (0 = off)",
        min = slowMode.min,
        max = slowMode.max,
        format = function(minutes)
            if minutes == 0 then
                return "Off"
            end
            return minutes .. " min"
        end,
        enabled = function()
            if not slowModeOfficer() then
                return false, "only officers can change it"
            end
            return true
        end,
        get = function()
            return slowModeConfig and slowModeConfig:Minutes() or slowMode.default
        end,
        set = function(minutes)
            if slowModeConfig == nil then
                return nil, "saved data is unavailable"
            end
            return slowModeConfig:SetMinutes(minutes)
        end,
    })
    -- Guild Recruit's settings only change for a character that can invite
    -- to the guild.
    local function recruitAvailable()
        if not client:CanGuildInvite() then
            return false, "this character can't invite to the guild"
        end
        return true
    end
    settings:AddSection("groupFinder", "Do Not Disturb")
    -- Account-wide, so it applies on every character.
    settings:Add("groupFinder", {
        id = "dnd",
        kind = "toggle",
        label = "Do Not Disturb: no group requests, on every character",
        get = function()
            local store = rosterController:Store()
            return store ~= nil and store:GroupFinderDnd()
        end,
        set = function(enabled)
            local store = rosterController:Store()
            if store == nil or not store:SetGroupFinderDnd(enabled) then
                return nil, "saved data is unavailable"
            end
            return true
        end,
    })
    -- Role preferences: which roles the logged-in character is willing to
    -- play, synced to the guild. The role toggles on your logged-in
    -- character's Roster card change them through these settings, offering
    -- only the roles the character's class can fill.
    local function rolesAvailable()
        if rosterController:SelfKey() == nil or rolesOf(rosterController:SelfKey()) == nil then
            return false, "this character isn't in the guild roster yet"
        end
        return true
    end
    -- Character `key`'s roles with `role` turned on or off, written and
    -- synced at once in its name: true, or nil and why not. On the
    -- add-on's table: the main chunk has no locals to spare.
    function addon.setCharacterRole(key, role, enabled)
        local roles = rolesOf(key)
        if roles == nil then
            return nil, "that character isn't in the guild roster yet"
        end
        local changed = {}
        local index
        for index = 1, #roles do
            if roles[index] ~= role then
                table.insert(changed, roles[index])
            end
        end
        if enabled then
            table.insert(changed, role)
        end
        local subject = key ~= rosterController:SelfKey() and key or nil
        local cards = rosterCardsOf()
        if subject ~= nil and cards ~= nil
            and not addon.RequestEngine.SameAccount(cards.store, rosterController:SelfKey(), subject)
        then
            return nil, "log in on " .. (string.match(subject, "^[^%-]+") or subject) .. " once, so guildmates accept roles set from your other characters"
        end
        if writeProfileCard("roles", subject, table.concat(addon.RoleCatalog.Ordered(changed), ",")) == nil then
            return nil, "the server time isn't known yet"
        end
        rosterController:Invalidate()
        return true
    end
    local ROLE_SETTING_LABELS = {
        tank = "Willing to tank on this character",
        healer = "Willing to heal on this character",
        dps = "Willing to DPS on this character",
    }
    local roleIndex
    for roleIndex = 1, #addon.RoleCatalog.ROLES do
        local role = addon.RoleCatalog.ROLES[roleIndex]
        settings:Add("groupFinder", {
            id = "role_" .. role,
            kind = "toggle",
            label = ROLE_SETTING_LABELS[role],
            enabled = rolesAvailable,
            -- Changed on the Roster card's role toggles only, never on a
            -- settings panel.
            shown = function()
                return false
            end,
            get = function()
                local roles = rolesOf(rosterController:SelfKey()) or {}
                local index
                for index = 1, #roles do
                    if roles[index] == role then
                        return true
                    end
                end
                return false
            end,
            set = function(enabled)
                if rolesOf(rosterController:SelfKey()) == nil then
                    return nil, "this character isn't in the guild roster yet"
                end
                return addon.setCharacterRole(rosterController:SelfKey(), role, enabled)
            end,
        })
    end
    settings:AddSection("guildMap", "Guild Map")
    -- Account-wide, so they apply on every character.
    local function guildMapToggle(id, setting, label, changed)
        settings:Add("guildMap", {
            id = id,
            kind = "toggle",
            label = label,
            get = function()
                local store = rosterController:Store()
                return store == nil or store:GuildMapEnabled(setting)
            end,
            set = function(enabled)
                local store = rosterController:Store()
                if store == nil or not store:SetGuildMapEnabled(setting, enabled) then
                    return nil, "saved data is unavailable"
                end
                changed()
                return true
            end,
        })
    end
    -- Turned off, the player's dot disappears for everyone at once.
    guildMapToggle("shareLocation", "share", "Share my location with the guild", function()
        if shareLocationNow ~= nil then
            shareLocationNow()
        end
    end)
    guildMapToggle("showGuildMap", "show", "Show guildmates on the map and minimap", function()
        if mapPins ~= nil then
            mapPins:Refresh()
        end
    end)
    settings:AddSection("friends", "Friends")
    -- Account-wide: officers get an Officers section on the Friends page and
    -- count as Friends for greetings.
    settings:Add("friends", {
        id = "friendsOfficers",
        kind = "toggle",
        label = "Count guild officers as friends",
        get = function()
            local store = rosterController:Store()
            return store ~= nil and store:FriendsCountOfficers()
        end,
        set = function(enabled)
            local store = rosterController:Store()
            if store == nil or not store:SetFriendsCountOfficers(enabled) then
                return nil, "saved data is unavailable"
            end
            return true
        end,
    })
    settings:AddSection("recruitment", "Recruitment")
    -- Says why the settings below are greyed out, only when they are.
    settings:Add("recruitment", {
        id = "recruitCantInvite",
        kind = "text",
        shown = function()
            return not client:CanGuildInvite()
        end,
        get = function()
            return "This character can't invite to the guild, so these settings can't be changed here."
        end,
    })
    -- Kept for the logged-in character.
    settings:Add("recruitment", {
        id = "recruitOptIn",
        kind = "toggle",
        label = "Offer to post my recruitment ad where the guild hasn't advertised lately",
        enabled = recruitAvailable,
        get = function()
            local store, selfKey = rosterController:Store(), rosterController:SelfKey()
            return store ~= nil and selfKey ~= nil and store:RecruitOptedIn(selfKey)
        end,
        set = function(enabled)
            local store, selfKey = rosterController:Store(), rosterController:SelfKey()
            if store == nil then
                return nil, "saved data is unavailable"
            end
            if selfKey == nil then
                return nil, "this character isn't in a guild"
            end
            if not store:SetRecruitOptIn(selfKey, enabled) then
                return nil, "the saved setting is unreadable, so it stays off"
            end
            return true
        end,
    })
    settings:Add("recruitment", {
        id = "recruitAd",
        kind = "input",
        label = "My ad, posted exactly as written",
        lines = 3,
        maxLength = addon.FellowshipStore.RECRUIT_AD_MAX,
        enabled = recruitAvailable,
        get = function()
            local store = rosterController:Store()
            return store and store:RecruitAd() or ""
        end,
        set = function(text)
            local store = rosterController:Store()
            if store == nil then
                return nil, "saved data is unavailable"
            end
            if not store:SetRecruitAd(text) then
                return nil, "the saved ad is unreadable"
            end
            return true
        end,
    })
    settings:Add("recruitment", {
        id = "recruitUseOfficerAd",
        kind = "toggle",
        label = "Also post the officers' guild ad",
        enabled = recruitAvailable,
        -- Mousing over the info icon shows the guild ad as it is now.
        info = function()
            local ad = guildRecruit:Config():Get("guildAd")
            if type(ad) ~= "string" or string.find(ad, "%S") == nil then
                return "The officers haven't set a guild ad yet."
            end
            return ad
        end,
        get = function()
            local store = rosterController:Store()
            return store == nil or store:RecruitUseOfficerAd()
        end,
        set = function(enabled)
            local store = rosterController:Store()
            if store == nil then
                return nil, "saved data is unavailable"
            end
            store:SetRecruitUseOfficerAd(enabled)
            return true
        end,
    })
    -- The My ad card's switch: whether the user's own ad is one of the ads
    -- a prompt picks from.
    settings:Add("recruitment", {
        id = "recruitUseOwnAd",
        kind = "toggle",
        label = "Post my own ad",
        enabled = recruitAvailable,
        get = function()
            local store = rosterController:Store()
            return store == nil or store:RecruitUseOwnAd()
        end,
        set = function(enabled)
            local store = rosterController:Store()
            if store == nil then
                return nil, "saved data is unavailable"
            end
            store:SetRecruitUseOwnAd(enabled)
            return true
        end,
    })
    -- The member's own timers: how long a channel goes without an ad before
    -- they're asked. The guild's gaps are a floor under them.
    local function myGap(id, channel, label)
        settings:Add("recruitment", {
            id = id,
            kind = "number",
            slider = true,
            label = label,
            min = addon.FellowshipStore.RECRUIT_MY_GAP_MIN,
            max = addon.FellowshipStore.RECRUIT_MY_GAP_MAX,
            format = addon.GuildRecruit.FormatMinutes,
            enabled = recruitAvailable,
            get = function()
                local store = rosterController:Store()
                return store and store:RecruitMyGap(channel)
                    or addon.FellowshipStore.RECRUIT_MY_GAPS[channel].default
            end,
            set = function(minutes)
                local store = rosterController:Store()
                if store == nil then
                    return nil, "saved data is unavailable"
                end
                if not store:SetRecruitMyGap(channel, minutes) then
                    return nil, "the saved timer is unreadable"
                end
                return true
            end,
        })
    end
    myGap("recruitMyGeneralGap", "general", "Ask me to post in a zone's General after it's gone this long without a guild ad")
    myGap("recruitMyTradeGap", "trade", "Ask me to post in Trade after it's gone this long without a guild ad")
    -- Officers only: the guild ad, saved per guild and sent to every
    -- add-on user.
    local function isOfficer()
        return guildRecruit ~= nil and guildRecruit:IsOfficer()
    end
    local function officerOnly()
        if not isOfficer() then
            return false, "only officers can change it"
        end
        return true
    end
    settings:Add("recruitment", {
        id = "recruitGuildAd",
        kind = "input",
        label = "Guild ad, for every member",
        maxLength = addon.RecruitConfig.AD_MAX,
        shown = isOfficer,
        enabled = officerOnly,
        get = function()
            return guildRecruit:Config():Get("guildAd")
        end,
        set = function(text)
            return guildRecruit:SetOfficerSetting("guildAd", text)
        end,
    })
    local function officerGap(id, setting, label)
        settings:Add("recruitment", {
            id = id,
            kind = "number",
            slider = true,
            label = label,
            min = addon.RecruitConfig.SETTINGS[setting].min,
            max = addon.RecruitConfig.GAP_MAX_MINUTES,
            format = addon.GuildRecruit.FormatMinutes,
            shown = isOfficer,
            enabled = officerOnly,
            get = function()
                return guildRecruit:Config():Get(setting)
            end,
            set = function(minutes)
                return guildRecruit:SetOfficerSetting(setting, minutes)
            end,
        })
    end
    officerGap("recruitGeneralGap", "generalGapMinutes",
        "Shortest time between guild ads in a zone's General (no member's timer goes below it)")
    officerGap("recruitTradeGap", "tradeGapMinutes",
        "Shortest time between guild ads in Trade (no member's timer goes below it)")
    settings:Add("recruitment", {
        id = "recruitPaused",
        kind = "toggle",
        label = "Pause recruitment for the whole guild",
        shown = isOfficer,
        enabled = officerOnly,
        get = function()
            return guildRecruit:Config():Get("paused")
        end,
        set = function(paused)
            return guildRecruit:SetOfficerSetting("paused", paused)
        end,
    })
    -- The game's AddOns options draw no settings: only a button that opens
    -- the AGF window on Settings, where every setting lives.
    addonOptions = addon.AddonOptions.Create(client, {
        version = version,
        open = function()
            local opened, failure = agfWindow:Open("settings")
            if not opened then
                rosterController:Print("Settings can't open on this client: " .. tostring(failure))
            end
        end,
    })
    router:Register("options", "open the add-on's settings", function()
        local opened, failure = agfWindow:Open("settings")
        if not opened then
            rosterController:Print("Settings can't open on this client: " .. tostring(failure))
        end
    end)
    router:Register("greet", "edit your Guild Greet greetings", openGreetings)
    router:Register("recruit", "open your Guild Recruit settings", function()
        local opened, failure = agfWindow:Open("recruitment")
        if not opened then
            rosterController:Print("Recruitment can't open on this client: " .. tostring(failure))
        end
    end)
    router:Register("minimap", "show or hide the minimap button", function()
        local shown, reason = settings:Toggle("minimap")
        if shown == nil then
            rosterController:Print("Can't change the minimap button: " .. reason .. ".")
        elseif shown then
            rosterController:Print("Minimap button shown.")
        else
            rosterController:Print("Minimap button hidden. Type the command again to bring it back.")
        end
    end)
    router:Register("tags", "turn chat tags on or off", function()
        local enabled, reason = settings:Toggle("chatTags")
        if enabled == nil then
            rosterController:Print("Chat tags can't be changed: " .. reason .. ".")
        elseif enabled then
            rosterController:Print("Chat tags on.")
        else
            rosterController:Print("Chat tags off.")
        end
    end)
    -- The add-on's new window, which features move into one at a time,
    -- opening on the Roster. Its fonts are shared through
    -- LibSharedMedia. It's made on first open, and its place is saved per
    -- character.
    addon.Theme.Register(client:GetLibrary("LibSharedMedia-3.0"))
    -- The fonts load now, long before a window draws, so no text in them
    -- is drawn blank.
    addon.Theme.Preload(function(name)
        return client:CreateFont(name)
    end)
    agfWindow = addon.AgfWindow.Create(client, {
        frameName = addon.Identity.addonName .. "Window",
        modules = {
            -- First, so it's the window's default page.
            { id = "roster", label = "Roster", title = "Guild Roster",
                -- Officers: the Discord bridge's merge offers on Review.
                badge = function()
                    return #discordReviews()
                end,
                draw = function(content, ui)
                    friendsUi.drawRoster(content, ui)
                end,
                -- Given a player id, shows them; given { player, tab }, on
                -- that panel tab (the sidebar's own name).
                onShow = function(focus)
                    if friendsUi.roster == nil then
                        return
                    end
                    if type(focus) == "table" then
                        friendsUi.roster:Focus(focus.player, focus.tab)
                    elseif focus ~= nil then
                        friendsUi.roster:Focus(focus)
                    else
                        friendsUi.roster:Refresh()
                    end
                end },
            { id = "friends", label = "Friends", title = "Friends",
                settingsRows = {
                    { id = "friendsOfficers", label = "Count guild officers as friends",
                        info = "Officers get an Officers section and your Friends greetings, and leave Most "
                            .. "grouped with." },
                },
                draw = function(content, ui)
                    friendsUi.draw(content, ui)
                end,
                -- Given a player id (Open in Guild Fellowship), shows them.
                onShow = function(playerId)
                    if friendsUi.page ~= nil then
                        friendsUi.page:Refresh(playerId)
                    end
                end },
            { id = "lfg", label = "LFG", title = "Guild LFG Board",
                settingsRows = {
                    { id = "lfgButton", label = "Show LFG button" },
                    { id = "lfgAutoList", label = "Auto-list my parties", info = true },
                    { id = "lfgShareParty", label = "Show my party on the guild's board", info = true },
                    { id = "lfgNudgeOpen", label = "Open the drawer for new groups",
                        description = "Off: new groups that fit you only glow on the button." },
                    { id = "lfgNudgeSound", label = "Sound for new groups",
                        description = "Off: the drawer still opens, quietly." },
                    -- Only once the guild has a partner.
                    { id = "lfgSharePartners", label = "Share new groups with partners",
                        description = "The Share with partners tick's starting value.",
                        visible = function()
                            local state = lfgJoin.partnerState and lfgJoin.partnerState() or nil
                            return state ~= nil and state.partners[1] ~= nil
                        end },
                    { id = "lfgChatLine", label = "Chat line for new groups",
                        info = "A line in chat for each new group you could join." },
                    { id = "lfgAskSound", label = "Play a sound for Ask to join requests",
                        info = "The ready-check sound, when a guildmate asks to join your group." },
                    -- The same account-wide setting as /agf dnd.
                    { id = "dnd", label = "Do Not Disturb", divider = true,
                        description = "No group requests or nudges reach you, on every character." },
                },
                draw = function(content, ui)
                    drawLfgBoard(content, ui)
                end,
                onShow = function()
                    if lfgPage ~= nil then
                        lfgPage:Refresh()
                    end
                end },
            -- The partner guilds the Fellowship shares the LFG Board with.
            { id = "greater", label = "Greater Fellowship", title = "Greater Fellowship",
                draw = function(content, ui)
                    addon.fellowship.greaterPage = addon.GreaterFellowshipPage.Create(content, ui, {
                        view = function()
                            return addon.fellowship.greaterView and addon.fellowship.greaterView() or nil
                        end,
                        onSwitch = function(on)
                            addon.fellowship.greaterSwitch(on)
                        end,
                        onAdd = function(name)
                            return addon.fellowship.addPartner(name)
                        end,
                        onRemove = function(name)
                            addon.fellowship.removePartner(name)
                        end,
                        onAccept = function(name)
                            addon.fellowship.acceptPartner(name)
                        end,
                        onIgnore = function(name)
                            addon.fellowship.ignorePartner(name)
                        end,
                        onShowGuild = function(name)
                            lfgJoin.hideGuild(name, false)
                        end,
                    })
                end,
                onShow = function()
                    if addon.fellowship.greaterPage ~= nil then
                        addon.fellowship.greaterPage:Refresh()
                    end
                end },
            -- Guild Greet's greetings, from saved data each time it's shown.
            { id = "greetings", label = "Greetings", title = "Greetings",
                headerSwitch = { id = "guildGreet", label = "Greet prompts", on = "Greet prompts on",
                    off = "Greet prompts off" },
                -- The Guild Greet settings' entries.
                settingsRows = {
                    { id = "greetCharacter", info = true },
                    { id = "greetInInstances", info = true },
                    { id = "greetSnoozeInParty", info = true },
                    { id = "greetFriendsWhileSnoozed", info = true },
                    { id = "greetSnooze", info = true },
                    { id = "greetHighlightFriends" },
                    { id = "greetFor" },
                    { id = "greetMove" },
                },
                draw = function(content, ui)
                    greetingsUi.page = addon.AgfGreetingsPage.Create(content, ui, {
                        editor = addon.GreetingsEditor.Create({
                            library = function()
                                return guildGreet:Library()
                            end,
                            enabled = function(category)
                                return settings:Get("greetCategory:" .. category) == true
                            end,
                            minutes = function()
                                return settings:Get("welcomeBackMinutes")
                            end,
                            promptsOn = function()
                                return settings:Get("guildGreet") == true
                            end,
                            -- The preview fills in the user's own names: their
                            -- alias and main, found by the roster's key for this
                            -- character (Forever's game reports only the first
                            -- name, which names no one in the roster).
                            names = function()
                                local _, partition, normalizer = rosterController:QuietContext()
                                local fullName = client:GetPlayerFullName()
                                local key = rosterController:SelfKey()
                                local stored = partition and key and partition:GetCharacter(key)
                                local name = stored and stored.name or fullName
                                if name == nil then
                                    return {}
                                end
                                return guildGreet:Names(key or (normalizer and normalizer:Key(name)) or name, name)
                            end,
                            now = function()
                                return client:Timestamp()
                            end,
                            characterOn = function()
                                return settings:Get("greetCharacter") ~= false
                            end,
                            -- As the roster spells it: Forever's game reports only
                            -- the first name.
                            character = function()
                                local _, partition, normalizer = rosterController:QuietContext()
                                local key = rosterController:SelfKey()
                                local stored = partition and key and partition:GetCharacter(key)
                                local name = stored and stored.name or client:GetPlayerFullName()
                                return name and normalizer and normalizer:Display(name) or name
                            end,
                        }),
                        settings = settings,
                        onError = function(text)
                            rosterController:Print(text)
                        end,
                        after = function(seconds, callback)
                            return client:After(seconds, callback)
                        end,
                    })
                    addon.greetingsPage = greetingsUi.page
                end,
                onShow = function()
                    if greetingsUi.page ~= nil then
                        greetingsUi.page:Refresh()
                    end
                end },
            -- Guild Recruit's settings, for every member.
            { id = "recruitment", label = "Recruitment", title = "Recruitment",
                draw = function(content, ui)
                    friendsUi.recruitmentPage = addon.RecruitmentPage.Create(content, ui, {
                        settings = settings,
                        summary = function()
                            local store = rosterController:Store()
                            return addon.RecruitStats.OwnSummary(store and store:RecruitOwnStats(), client:Timestamp())
                        end,
                        guildAd = function()
                            return guildRecruit:Config():Get("guildAd")
                        end,
                        floors = function()
                            local config = guildRecruit:Config()
                            return { general = config:Get("generalGapMinutes"), trade = config:Get("tradeGapMinutes") }
                        end,
                        paused = function()
                            return guildRecruit:Config():Get("paused") == true
                        end,
                        format = addon.GuildRecruit.FormatMinutes,
                        onError = function(text)
                            client:Print(text)
                        end,
                        recentAds = function()
                            return rosterController:RecentAdsView()
                        end,
                        recruiters = function()
                            return rosterController:RecruitersView()
                        end,
                        onTurnBackOn = function(zoneKey)
                            rosterController:TurnBackOn(zoneKey)
                        end,
                        onOpenPlayer = function(playerId)
                            agfWindow:Open("roster", playerId)
                        end,
                        after = function(seconds, callback)
                            return client:After(seconds, callback)
                        end,
                        shown = function()
                            return agfWindow:IsOpen() and agfWindow:Page() == "recruitment"
                        end,
                    })
                    -- Drawn on the window's first open; specs reach it here.
                    addon.recruitmentPage = friendsUi.recruitmentPage
                end,
                onShow = function()
                    if friendsUi.recruitmentPage ~= nil then
                        friendsUi.recruitmentPage:Refresh()
                    end
                end },
            -- Officers only, once the guild is on cards: guild notes whose
            -- requests were handled and need clearing.
            { id = "notes", label = "Note requests", title = "Note requests", group = "Officer",
                visible = function()
                    return noteView() ~= nil
                end,
                badge = function()
                    local view = noteView()
                    local count = 0
                    local _, described
                    for _, described in pairs(view and view.byKey or {}) do
                        count = count + (described.clear and 1 or 0)
                    end
                    return count
                end,
                draw = function(content, ui)
                    friendsUi.notesPage = addon.NoteRequestsPage.Create(content, ui, {
                        rows = function()
                            local view = noteView()
                            return view and addon.NoteInbox.PageRows(view.read, view.name) or nil
                        end,
                    })
                    addon.noteRequestsPage = friendsUi.notesPage
                end,
                onShow = function()
                    if friendsUi.notesPage ~= nil then
                        friendsUi.notesPage:Refresh()
                    end
                end },
            -- Officers only, under the Officer label at the bottom.
            { id = "rank", label = "Rank management", title = "Rank management", group = "Officer",
                visible = function()
                    return rosterController:IsOfficerUser()
                end,
                -- The players due a rank.
                badge = function()
                    local due = promotions.due()
                    return due and due.count or 0
                end,
                draw = function(content, ui)
                    friendsUi.rankPage = addon.RankManagementPage.Create(content, ui, {
                    onRenameParty = function(entry, name)
                        friendsUi.renameParty(entry, name)
                    end,
                    onDeleteParty = function(entry)
                        friendsUi.deleteParty(entry)
                    end,
                        model = function(search, rank, missing, sortBy, sortAscending)
                            return promotions.due(search, rank, missing, sortBy, sortAscending)
                        end,
                        targets = function()
                            local inputs = promotions.inputs(true)
                            return inputs and addon.RankUpViewModel.Targets(inputs) or {}
                        end,
                        missing = function(rank)
                            local inputs = promotions.inputs(true)
                            if inputs == nil then
                                return {}
                            end
                            inputs.rank = rank
                            return addon.RankUpViewModel.MissingChoices(inputs)
                        end,
                        players = function(search, filter)
                            return promotions.players(search, filter)
                        end,
                        onSnooze = function(key)
                            return promotions.onRankPage(promotions.snooze, key)
                        end,
                        reach = function(playerId, key)
                            return promotions.reach(playerId, key)
                        end,
                        onTick = function(key, item, ticked, note)
                            return promotions.onRankPage(promotions.tick, key, item, ticked, note)
                        end,
                        -- Linked guilds: the Placement tab.
                        placement = {
                            flagged = function(search, name)
                                return promotions.placement(search, name)
                            end,
                            rules = function()
                                return promotions.placementRules()
                            end,
                            setRule = function(_, rank, field, value)
                                return promotions.setPlacement(rank, field, value)
                            end,
                            onWhisper = function(target)
                                client:OpenWhisper(target)
                            end,
                            onOpen = function(playerId)
                                agfWindow:Open("roster", playerId)
                            end,
                            onSettings = function()
                                agfWindow.settingsTab = "fellowship"
                                agfWindow:Open("settings")
                            end,
                            onError = function(text)
                                rosterController:Print(text)
                            end,
                        },
                        -- Linked guilds: the Guild picker.
                        guilds = function()
                            local fellowship = addon.fellowship.roster()
                            return fellowship and fellowship.guilds or nil, (promotions.guildOf(true))
                        end,
                        onPickGuild = function(name)
                            promotions.picked = name
                        end,
                        requirements = {
                            ranks = function()
                                return promotions.rankList()
                            end,
                            view = function(rank)
                                return promotions.editor(rank)
                            end,
                            add = function(rank, label, needsNote)
                                return promotions.add(rank, label, needsNote)
                            end,
                            rename = function(_, id, label)
                                return promotions.rename(id, label)
                            end,
                            automated = function(rank, kind, enabled, n, inGuild)
                                return promotions.automated(rank, kind, enabled, n, inGuild)
                            end,
                            matchAlts = function(rank, on)
                                return promotions.matchAlts(rank, on)
                            end,
                            snoozeDays = function(rank, days)
                                return promotions.snoozeDays(rank, days)
                            end,
                            move = function(_, id, step)
                                return promotions.move(id, step)
                            end,
                            delete = function(_, id)
                                return promotions.delete(id)
                            end,
                            onError = function(text)
                                rosterController:Print(text)
                            end,
                        },
                        -- The player panel beside the list, its Rank tab for
                        -- the picked guild.
                        detail = function(playerId, groupedShown)
                            return promotions.onRankPage(friendsUi.detail, playerId, groupedShown)
                        end,
                        formatDate = function(at)
                            return client:FormatDate(at)
                        end,
                        onWhisper = function(target)
                            client:OpenWhisper(target)
                        end,
                        onInvite = function(target)
                            client:InviteToParty(target)
                        end,
                        onToggleFriend = function(view)
                            return friendsUi.toggleFriend(view)
                        end,
                        onError = function(text)
                            rosterController:Print(text)
                        end,
                    })
                    -- Drawn on the window's first open; specs reach it here.
                    addon.rankPage = friendsUi.rankPage
                end,
                onShow = function()
                    if friendsUi.rankPage ~= nil then
                        friendsUi.rankPage:Refresh()
                    end
                end },
            -- The officers' Guild Log: only an officer's add-on keeps one.
            { id = "guildlog", label = "Guild Log", title = "Guild Log", group = "Officer",
                visible = function()
                    return guildLogOf() ~= nil
                end,
                draw = function(content, ui)
                    friendsUi.guildLogPage = addon.GuildLogPage.Create(content, ui, {
                        feed = function()
                            return rosterController:GuildLogFeed()
                        end,
                        onSearch = function(text)
                            rosterController:SetGuildLogSearch(text)
                        end,
                        onRange = function(days)
                            rosterController:SetGuildLogRange(days)
                        end,
                        onShow = function(eventType)
                            rosterController:SetGuildLogShow(eventType)
                        end,
                        onOpenPlayer = function(playerId)
                            agfWindow:Open("roster", playerId)
                        end,
                    })
                    -- New entries show while the page is open.
                    rosterController.onGuildLogChanged = function()
                        if friendsUi.guildLogPage ~= nil and agfWindow:IsOpen() and agfWindow:Page() == "guildlog" then
                            friendsUi.guildLogPage:Refresh()
                        end
                    end
                    -- Drawn on the window's first open; specs reach it here.
                    addon.guildLogPage = friendsUi.guildLogPage
                end,
                -- Given search text (the panel's Open in Guild Log), the
                -- log is searched for it.
                onShow = function(search)
                    if type(search) == "string" then
                        rosterController:SetGuildLogSearch(search)
                    end
                    if friendsUi.guildLogPage ~= nil then
                        friendsUi.guildLogPage:Refresh()
                    end
                end },
        },
        settings = settings,
        settingsTabs = {
            -- The minimap button, also /agf minimap.
            {
                id = "general",
                label = "General",
                rows = {
                    { id = "minimap", label = "Minimap button",
                        info = "Show the add-on's button on the minimap. /agf minimap does the same." },
                },
            },
            {
                id = "chat",
                label = "Chat",
                rows = {
                    { id = "chatTags", label = "Chat tags",
                        info = "Tag guild and party chat speakers with their alias or main." },
                    { id = "chatTagColor:alias", label = "Alias tag color",
                        info = "The color of a speaker's alias tag." },
                    { id = "chatTagColor:main", label = "Main's name tag color",
                        info = "The color of a speaker's main's name tag." },
                },
            },
            {
                id = "map",
                label = "Map",
                heading = "Guild Map · on every character",
                rows = {
                    { id = "shareLocation", label = "Share my location with the guild",
                        info = "Guildmates with the add-on see your dot on their map and minimap. " ..
                            "Turned off, your dot disappears for everyone at once." },
                    { id = "showGuildMap", label = "Show guildmates on the map and minimap",
                        info = "Shows a dot for each guildmate who shares their location." },
                },
            },
            -- The guilds linked into the Fellowship (FellowshipLinks).
            {
                id = "fellowship",
                label = "Fellowship",
                draw = function(content, ui)
                    addon.fellowship.tab = addon.FellowshipSettings.Create(content, ui, {
                        view = function()
                            return addon.fellowship.view and addon.fellowship.view() or nil
                        end,
                        onAdd = function(name)
                            return addon.fellowship.add(name)
                        end,
                        onRemove = function(name)
                            addon.fellowship.list(name, false)
                        end,
                        onListBack = function(name)
                            addon.fellowship.list(name, true)
                        end,
                        onHome = function(name)
                            addon.fellowship.home(name)
                        end,
                        onTag = function(name, tag)
                            addon.fellowship.tag(name, tag)
                        end,
                        onMainInHome = function(on)
                            addon.fellowship.mainInHome(on)
                        end,
                        formatDate = function(at)
                            return client:FormatDate(at)
                        end,
                        nameOf = function(key)
                            local _, partition = rosterController:QuietContext()
                            local character = partition and partition:GetCharacter(key) or nil
                            return character and character.name or string.match(key, "^[^%-]+") or key
                        end,
                    })
                end,
                onShow = function()
                    if addon.fellowship.tab ~= nil then
                        addon.fellowship.tab:Refresh()
                    end
                end,
            },
        },
        -- The sidebar's own name opens the user's own player.
        profile = function()
            local guild, partition = rosterController:QuietContext()
            local key = guild and rosterController:SelfKey() or nil
            local character = key and partition:GetCharacter(key) or nil
            if character == nil then
                return nil, "The roster doesn't know your character yet. It will after the next roster scan."
            end
            return character.player
        end,
        character = function()
            local fullName = client:GetPlayerFullName()
            return {
                name = fullName and string.match(fullName, "^[^%-]+") or nil,
                level = client:GetPlayerLevel(),
                className = client:GetPlayerClassName(),
                classColor = client:GetClassColor(client:GetPlayerClass()),
            }
        end,
        version = version,
        newerVersion = function()
            return (addon.versionWatcher:Newer())
        end,
        loadPosition = function()
            local store, key = rosterController:Store(), layoutKey()
            return store and key and store:WindowPosition(key) or nil
        end,
        savePosition = function(position)
            local store, key = rosterController:Store(), layoutKey()
            if store ~= nil and key ~= nil then
                store:SetWindowPosition(key, position)
            end
        end,
        onError = function(text)
            rosterController:Print(text)
        end,
    })
    -- Opens the window on `page` (or switches it there), saying so in chat
    -- when it can't.
    local function openPage(page, title)
        local opened, failure = agfWindow:Open(page)
        if not opened then
            rosterController:Print("The " .. title .. " can't open on this client: " .. tostring(failure))
        end
    end
    local function openBoard()
        openPage("lfg", "Guild LFG Board")
    end
    lfgButton = addon.LfgButton.Create(client, {
        frameName = addon.Identity.addonName .. "LfgButton",
        shown = function()
            return settings:Get("lfgButton") == true
        end,
        onOpenBoard = openBoard,
        onOpenRoster = function()
            openPage("roster", "Guild Roster")
        end,
        onOpenFriends = function()
            openPage("friends", "Friends page")
        end,
        onAskInGuild = function(line)
            client:OpenGuildChat(line)
        end,
        -- The drawer's pencil (`kind` nil: the listing), the quick start's
        -- Other… ("dungeon": the dungeon search) and Other ("other") open
        -- the full board's editor.
        onOpenEditor = function(kind, shared)
            openBoard()
            if lfgPage ~= nil and (kind ~= nil or lfgListing:IsActive()) then
                lfgPage:StartEditing(kind, shared)
            end
        end,
        whoMightJoin = function()
            return lfgJoin.whoMightJoin()
        end,
        onWhoWhisper = function(row)
            lfgJoin.whoWhisper(row)
        end,
        onUpForInvite = function(character, entry)
            lfgJoin.upForInvite(character, entry)
        end,
        onNudgeIgnore = function(listing)
            lfgJoin.replyToNudge(listing, "ignored")
        end,
        onNudgeSnooze = function(listing)
            lfgJoin.replyToNudge(listing, "busy")
        end,
        onNudgeDone = function()
            lfgJoin.nudge = nil
            lfgRefresh()
        end,
        -- The keep-alive check: still looking, so ask again later.
        onStillLooking = function()
            local state = lfgJoin.listingState()
            state.checking = false
            state.since = client:Timestamp()
            lfgRefresh()
        end,
        -- I'm available: its form, posting it, Stop, and its keep-alive
        -- check's Still available (ask again later).
        availableForm = function()
            return lfgJoin.availableForm()
        end,
        onPostAvailable = function(choice)
            return lfgJoin.postAvailable(choice)
        end,
        onStopAvailable = function()
            lfgJoin.endAvailable()
        end,
        -- The Swap prompt's buttons.
        onSwap = function()
            lfgJoin.swap:Swap()
            lfgRefresh()
        end,
        onSwapNotNow = function()
            lfgJoin.swap:NotNow()
            lfgRefresh()
        end,
        onSwapKick = function()
            lfgJoin.swapKick()
        end,
        onSwapInvite = function()
            lfgJoin.swapInvite()
        end,
        onStillAvailable = function()
            local state = lfgJoin.availableState()
            state.checking = false
            state.since = client:Timestamp()
            lfgRefresh()
        end,
        quickStart = function()
            return lfgJoin.quickStart()
        end,
        onQuickList = function(purpose, shared)
            return lfgJoin.quickList(purpose, shared)
        end,
        sharing = function()
            return lfgJoin.sharing()
        end,
        shareState = function()
            return lfgJoin.shareState()
        end,
        onToggleShare = function()
            lfgJoin.toggleShare()
        end,
        onHideGuild = function(guild)
            lfgJoin.hideGuild(guild, true)
        end,
        canSetRole = function(member)
            return lfgJoin.canSetRole(member)
        end,
        roleChoices = function(member)
            return lfgJoin.roleOptions(member)
        end,
        onSetRole = function(member, role)
            lfgJoin.setRole(member, role)
        end,
        onEndListing = function()
            lfgTrigger:NotLooking()
            lfgJoin.endListing()
        end,
        onDrawerOpened = function()
            lfgDrawer:Seen()
            lfgRefresh()
        end,
        -- The leader's question: what it's for goes through the quick
        -- start; Not looking (or no answer) and the snooze ask nothing
        -- more. Yes to listing a party led from outside the guild makes the
        -- player its contact first.
        onListParty = function()
            if lfgTrigger:Gating() and client:IsInGroup() and not client:IsGroupLeader() then
                lfgClaim()
            else
                lfgTrigger:Answered()
            end
            lfgRefresh()
        end,
        onNotLooking = function()
            lfgTrigger:NotLooking()
            lfgRefresh()
        end,
        onSnooze = function()
            lfgTrigger:Snooze(client:Timestamp() or 0)
            lfgRefresh()
        end,
        onFillSlot = function(yes)
            lfgJoin.fillSlot(yes)
        end,
        nearby = function()
            return lfgJoin.nearby()
        end,
        dungeonIcon = function(name)
            return lfgJoin.dungeonIcon(name)
        end,
        askRoles = function(listing)
            return lfgJoin.askRoles(listing)
        end,
        askDungeons = function(listing)
            return lfgJoin.askDungeons(listing)
        end,
        onAsk = function(listing, role, dungeon)
            lfgJoin.ask(listing, role, dungeon)
        end,
        -- The invited player's Accept, Accept on an alt or Decline on an
        -- AGF invite.
        onInviteAnswer = function(answer, alt)
            lfgJoin.answerInvite(answer, alt)
        end,
        -- "<Alt> is here — Invite?": Invite or Reopen slot.
        onArrival = function(action)
            lfgJoin.arrive(action)
        end,
        -- The leader's right-click on a held slot.
        onReleaseHold = function(name)
            lfgJoin.releaseHold(name)
        end,
        -- The runner's "choose a dungeon?": one, or still open to any.
        onRunChoose = function(dungeon)
            lfgJoin.chooseRun(dungeon)
        end,
        onWhisper = function(name)
            client:OpenWhisper(name)
        end,
        onInvite = function(request)
            lfgJoin.invite(request)
        end,
        onDecline = function(request)
            lfgJoin.decline(request)
        end,
        classColor = function(classToken)
            return client:GetClassColor(classToken)
        end,
        onHide = function()
            local hidden, reason = settings:Set("lfgButton", false)
            if hidden then
                rosterController:Print("LFG button hidden. Type " .. addon.Identity.slashCommand ..
                    " lfg to bring it back.")
            else
                rosterController:Print("Can't hide the LFG button: " .. tostring(reason) .. ".")
            end
        end,
        loadPosition = function()
            local store, key = rosterController:Store(), layoutKey()
            return store and key and store:LfgButtonPosition(key) or nil
        end,
        savePosition = function(position)
            local store, key = rosterController:Store(), layoutKey()
            if store ~= nil and key ~= nil then
                store:SetLfgButtonPosition(key, position)
            end
        end,
    })
    -- However it's switched (the gear popup, the menu, a slash command), the
    -- button follows.
    settings:OnChange(function(id)
        if id == "lfgButton" then
            lfgButton:Refresh()
            -- A hidden button takes no asks: guildmates see Whisper.
            lfgJoin.announce()
            -- An open slot waits while it's hidden, and is asked about again
            -- when it's back.
            if settings:Get("lfgButton") ~= true then
                lfgTrigger:Pause()
            elseif lfgTrigger:Resume(client:Timestamp() or 0) then
                lfgRefresh()
                if lfgButton:IsShowing() and not lfgButton:DrawerOpen() then
                    lfgButton:OpenDrawer()
                end
            end
        end
        -- Do Not Disturb stops the glow; a shown button needs its count.
        if id == "lfgButton" or id == "dnd" then
            lfgRefresh()
        end
    end)
    -- Brings the button back if it was hidden, and opens the board.
    router:Register("lfg", "show the LFG button and open the Guild LFG Board", function()
        if settings:Get("lfgButton") ~= true then
            local shown, reason = settings:Set("lfgButton", true)
            if not shown then
                rosterController:Print("Can't show the LFG button: " .. tostring(reason) .. ".")
            end
        end
        openBoard()
    end)
    local function keyOfSender(sender)
        local guild, _, normalizer = rosterController:QuietContext()
        return guild and normalizer:Key(sender) or nil
    end
    -- The Guild LFG Board. The player's listing is announced when it
    -- starts or changes and every HEARTBEAT_SECONDS while it lasts; its end
    -- once. Nothing goes out in combat, a boss encounter or a keystone run:
    -- the latest announcement waits until they're over.
    lfgListing = addon.LfgListing.Create()
    lfgBoard = addon.LfgBoard.Create()
    -- Ask to join requests to the player's listing.
    lfgJoin.requests = addon.LfgRequests.Create()
    local lfgWaiting, lfgFlushing, lfgHeartbeat
    -- An End that waited when something else was announced: it goes out
    -- first, so a client that ignores what follows (a Playing party) still
    -- drops the listing.
    local lfgEndFirst
    local function refreshLfg()
        lfgRefresh()
    end
    -- While 2+ guilds are linked, the board's groups sit under section
    -- headings (Fellowship), each with its leader's guild tag.
    -- (Only once in the Fellowship's channel: a single guild never asks for
    -- its links, which would make its saved data before a scan.)
    function lfgJoin.linked()
        local network = addon.fellowship.network
        return network ~= nil and network:Channel() ~= nil and network:Linked()
    end
    function lfgJoin.guildTag(guild)
        local roster = addon.fellowship.roster and addon.fellowship.roster() or nil
        return roster ~= nil and roster.tags[guild] or nil
    end
    -- The Greater Fellowship as PartnerLinks resolves it, or nil while
    -- we're not on its public channel (the Join switch is off: nothing is
    -- shared, nothing heard, and a single guild's saved data isn't asked
    -- for before a scan).
    function lfgJoin.partnerState()
        local network = addon.fellowship.greaterNetwork
        if network == nil or network:Channel() == nil or addon.fellowship.partners == nil then
            return nil
        end
        return addon.fellowship.partners()
    end
    -- The guilds of the connected partner Fellowships, as a set, and how
    -- many.
    function lfgJoin.partnerGuilds(state)
        local set, count = {}, 0
        local index
        for index = 1, #((state or {}).partners or {}) do
            local row = state.partners[index]
            if row.status == addon.PartnerLinks.STATUS_CONNECTED then
                local position
                for position = 1, #(row.guilds or {}) do
                    if not set[row.guilds[position]] then
                        set[row.guilds[position]] = true
                        count = count + 1
                    end
                end
            end
        end
        return set, count
    end
    -- Whether `key` is in another linked guild, by its membership cards.
    function lfgJoin.linkedMember(key)
        local network = addon.fellowship.network
        local facts = network ~= nil and key ~= nil and network:FactsOf(key) or nil
        return facts ~= nil and facts.left == nil
    end
    -- Drops the board's partner groups from guilds no longer connected
    -- (or all of them, off the Greater channel). True when any went.
    function lfgJoin.keepPartners()
        local guilds = (lfgJoin.partnerGuilds(lfgJoin.partnerState()))
        local dropped = lfgJoin.heardAvailable ~= nil and lfgJoin.heardAvailable:KeepPartners(guilds)
        return lfgBoard:KeepPartners(guilds) or dropped
    end
    -- The partner guilds the player hid, { [guild] = when }: on this
    -- account only, never synced.
    function lfgJoin.hiddenGuilds()
        local store = rosterController:Store()
        return store ~= nil and store:HiddenGuilds() or {}
    end
    -- Hides partner guild `guild`'s groups (a partner group's right-click
    -- menu), or shows them again: off the board, drawer and count at once.
    function lfgJoin.hideGuild(guild, hidden)
        local store = rosterController:Store()
        if store == nil or not store:SetGuildHidden(guild, hidden ~= false, client:Timestamp()) then
            return false
        end
        if hidden ~= false then
            lfgBoard:DropPartnerGuild(guild)
        end
        lfgRefresh()
        if addon.fellowship.greaterPage ~= nil then
            addon.fellowship.greaterPage:Refresh()
        end
        return true
    end
    -- Share with partners' tick: { on (its starting value), guilds } while
    -- we've joined and have a connected partner, else nil (no tick).
    function lfgJoin.sharing()
        local state = lfgJoin.partnerState()
        if state == nil or not state.on or (state.connected or 0) < 1 then
            return nil
        end
        local _, count = lfgJoin.partnerGuilds(state)
        return { on = settings:Get("lfgSharePartners") ~= false, guilds = count }
    end
    -- What partners hear of an outgoing board message (LfgReach): the
    -- listing while it's shared, open with room and we have a connected
    -- partner, re-sent only when it changes or for the slow keep-alive;
    -- its end once that stops. Playing parties never.
    function lfgJoin.toPartners(message)
        local sent = lfgJoin.partnersSent ~= nil
        if not sent and not (message.t == addon.LfgProtocol.TYPE_LISTING and lfgListing:Shared() == true) then
            return
        end
        local state = lfgJoin.partnerState()
        local listing = message.t == addon.LfgProtocol.TYPE_LISTING
        local action = addon.LfgReach.ToPartners(message.t, {
            shared = lfgListing:Shared() == true,
            on = state ~= nil and state.on,
            connected = state ~= nil and state.connected or 0,
            room = listing and type(message.s) == "number" and type(message.x) == "number" and message.s < message.x,
        }, sent)
        local now = client:Timestamp() or 0
        if action == addon.LfgReach.SEND then
            local fingerprint = addon.LfgProtocol.Fingerprint(message)
            if addon.LfgReach.PartnersDue(fingerprint, lfgJoin.partnersSent, now)
                and comm:BroadcastGreater(message)
            then
                lfgJoin.partnersSent = { fingerprint = fingerprint, at = now }
            end
        elseif action == addon.LfgReach.END then
            local ended = message
            if message.t ~= addon.LfgProtocol.TYPE_END then
                ended = addon.LfgProtocol.End(nil, message.pi)
                ended.g = message.g
            end
            comm:BroadcastGreater(ended)
            -- Sent or not (we may have left the channel), partners drop it
            -- once it goes quiet.
            lfgJoin.partnersSent = nil
        end
    end
    -- The login hand-off (LfgHandoff): partner listings come only with
    -- the slow keep-alive, so a player logging in asks the guild (and the
    -- Fellowship's channel) once for the ones guildmates hold; one of them
    -- whispers them, with the presences they heard.
    lfgJoin.handoff = addon.LfgHandoff.Create()
    -- True when either route took it.
    function lfgJoin.sendHandoff(message)
        local sent = comm:BroadcastLfg(message) ~= false
        if lfgJoin.linked() and comm:BroadcastChannel(message, addon.Comm.PRIORITY_NORMAL) then
            sent = true
        end
        return sent
    end
    -- Asks once per session, once we're on the public channel with the
    -- Join switch on and a partner listed (connected or not: who's
    -- connected isn't known yet before a presence is heard).
    function lfgJoin.askPartners()
        if lfgJoin.partnersAsked ~= nil then
            return false
        end
        local state = lfgJoin.partnerState()
        if state == nil or not state.on or #(state.listed or {}) < 1 then
            return false
        end
        local request = tostring(client:Timestamp() or 0) .. "-" .. tostring(client:Random(1, 99999))
        -- Unsent on every route, the next tick asks again.
        if not lfgJoin.sendHandoff(addon.LfgProtocol.PartnersAsk(request)) then
            return false
        end
        lfgJoin.partnersAsked = request
        return true
    end
    function lfgJoin.freshPartners(now)
        return addon.LfgHandoff.Pack(lfgBoard:Listings(now), now)
    end
    -- A hand-off message heard over the guild, the Fellowship's channel or
    -- a whisper.
    function lfgJoin.onHandoff(message, sender)
        local senderKey = keyOfSender(sender)
        if not addon.LfgProtocol.IsValid(message) or senderKey == nil or senderKey == rosterController:SelfKey() then
            return
        end
        local now = client:Timestamp() or 0
        local request = message.q
        if message.t == addon.LfgProtocol.TYPE_PARTNERS_ASK then
            if lfgJoin.freshPartners(now)[1] == nil then
                return
            end
            local wait = lfgJoin.handoff:OnAsk(request, sender, now, client:Random(0, 999) / 1000)
            if wait == nil then
                return
            end
            client:After(wait, function()
                local requester = lfgJoin.handoff:Take(request)
                local at = client:Timestamp() or 0
                local entries = requester ~= nil and lfgJoin.freshPartners(at) or {}
                if entries[1] == nil then
                    return
                end
                local network = addon.fellowship.greaterNetwork
                -- The claim goes out only once the answer could be sent, so a
                -- failed whisper leaves the others answering.
                if comm:WhisperLfg(addon.LfgProtocol.Partners(request, entries,
                    addon.LfgHandoff.PackPresences(network ~= nil and network:Presences() or {}, at)), requester) ~= false then
                    lfgJoin.sendHandoff(addon.LfgProtocol.PartnersTaken(request))
                end
            end)
        elseif message.t == addon.LfgProtocol.TYPE_PARTNERS_TAKEN then
            lfgJoin.handoff:OnClaim(request)
        elseif message.t == addon.LfgProtocol.TYPE_PARTNERS and request == lfgJoin.partnersAsked then
            local network = addon.fellowship.greaterNetwork
            local index
            for index = 1, #(message.pr or {}) do
                local presence, heardAt = addon.LfgHandoff.Presence(message.pr[index], now,
                    addon.GreaterFellowshipNetwork.PRESENCE_STALE_SECONDS)
                if presence ~= nil and network ~= nil then
                    network:Heard(presence, heardAt)
                end
            end
            local view = addon.fellowship.links()
            local facts = {
                ours = view ~= nil and view.ours or nil,
                linked = view ~= nil and view.linked or nil,
                partners = (lfgJoin.partnerGuilds(lfgJoin.partnerState())),
                hidden = lfgJoin.hiddenGuilds(),
            }
            local taken = addon.LfgHandoff.Merge(lfgBoard, message.ls, now, function(listing, from)
                local key = keyOfSender(from)
                if key == nil or key == rosterController:SelfKey() then
                    return nil
                end
                local scope, guild = addon.LfgReach.Classify(listing, addon.LfgReach.ROUTE_GREATER, facts)
                return key, scope, guild
            end)
            if taken > 0 then
                lfgRefresh()
            end
        end
    end
    local function flushLfg()
        lfgFlushing = false
        if lfgWaiting == nil and lfgEndFirst == nil then
            return
        end
        if comm:IsBusy() then
            lfgFlushing = client:After(2, flushLfg)
            if not lfgFlushing then
                lfgWaiting, lfgEndFirst = nil, nil
            end
            return
        end
        local message = lfgEndFirst or lfgWaiting
        if lfgEndFirst ~= nil then
            lfgEndFirst = nil
        else
            lfgWaiting = nil
        end
        local stats = lfgJoin.stats
        -- Under the board's own prefix: under the sync prefix, a guild
        -- sync's backlog held it back.
        if comm:BroadcastLfg(message) then
            stats.sent = stats.sent + 1
            stats.sentAt = client:Timestamp()
            stats.sentType = message.t
        else
            stats.refused = stats.refused + 1
        end
        -- Linked guilds hear it over the Fellowship's channel (LfgReach).
        if addon.LfgReach.Outgoing(message.t, lfgJoin.linked()).fellowship then
            comm:BroadcastChannel(message, addon.Comm.PRIORITY_NORMAL)
        end
        -- Partners hear a shared listing over the Greater channel.
        lfgJoin.toPartners(message)
        if lfgWaiting ~= nil and not lfgFlushing then
            flushLfg()
        end
    end
    local function sendLfg(message)
        -- What may reach linked guilds names our guild, so their boards know
        -- where it's from.
        local guild = client:GetGuildIdentity()
        if guild ~= nil and addon.LfgReach.CarriesGuild(message.t) then
            message.g = guild.name
        end
        -- An End, and a contact claim, go out first, ahead of what replaces
        -- them (an End has the say over a claim).
        local ended, claim = addon.LfgProtocol.TYPE_END, addon.LfgProtocol.TYPE_CONTACT
        if lfgWaiting ~= nil and lfgWaiting.t ~= message.t and (lfgWaiting.t == ended
            or lfgWaiting.t == claim and lfgEndFirst == nil)
        then
            lfgEndFirst = lfgWaiting
        end
        lfgWaiting = message
        if not lfgFlushing then
            flushLfg()
        end
    end
    -- The party as the listing announces it, the leader first: the player
    -- alone, or their party (the whole raid in a raid). Each member's role
    -- is the game's (set in its party menu), else the first their class
    -- can play (the player's own: the first they're willing to).
    local function lfgMembers()
        local classToken = client:GetPlayerClass()
        local preferred = (rolesOf(rosterController:SelfKey()) or {})[1]
        local members = {}
        if client:IsInGroup() then
            local group = client:IsInRaid() and client:GetGroupMembers() or client:GetPartyMembers()
            local leaderIndex
            local index
            for index = 1, #(group or {}) do
                local member = group[index]
                local inGuild = member.inGuild
                if inGuild == nil then
                    -- The client can't say: the guild roster does.
                    local guildKey = rosterController:RosterKeyFor(member.name, member.guid)
                    local _, partition = rosterController:QuietContext()
                    inGuild = guildKey ~= nil and partition ~= nil and partition:IsInGuild(guildKey)
                end
                table.insert(members, {
                    key = member.key,
                    chosen = lfgJoin.roleChoices[member.key],
                    name = string.match(member.name, "^[^%-]+") or member.name,
                    -- Set for a member from another realm than the player's.
                    realm = string.match(member.name, "%-(.+)$"),
                    fullName = member.name,
                    guid = member.guid,
                    classToken = member.classToken,
                    level = member.level,
                    assignedRole = member.assignedRole,
                    role = member.isPlayer and preferred or nil,
                    isPlayer = member.isPlayer,
                    isLeader = member.isLeader,
                    inGuild = inGuild,
                    online = member.online,
                })
                if member.isLeader then
                    leaderIndex = #members
                end
            end
            if leaderIndex ~= nil and leaderIndex > 1 then
                table.insert(members, 1, table.remove(members, leaderIndex))
            end
        end
        if members[1] == nil then
            local fullName = client:GetPlayerFullName()
            members[1] = {
                key = "player",
                chosen = lfgJoin.roleChoices.player,
                name = fullName and string.match(fullName, "^[^%-]+") or fullName or "?",
                classToken = classToken,
                level = client:GetPlayerLevel(),
                role = preferred,
                isPlayer = true,
            }
        end
        return addon.LfgListing.FillRoles(members, function(token)
            return roleCatalog:RolesFor(token)
        end)
    end
    -- Whether the player speaks for their listing: solo, leading the
    -- party, or its contact.
    local function lfgLister()
        if not client:IsInGroup() or client:IsGroupLeader() then
            return true
        end
        local selfKey = rosterController:SelfKey()
        return selfKey ~= nil and lfgTrigger:Contact() == selfKey
    end
    local function announceListing()
        -- Only the lister announces: a listing that's no longer the player's
        -- (the lead went on) says nothing.
        if not lfgLister() then
            return
        end
        -- Shared with partners or not: the player's setting, unless they
        -- chose with the tick.
        if lfgListing:IsActive() and lfgListing:Shared() == nil then
            lfgListing:SetShared(settings:Get("lfgSharePartners") ~= false)
        end
        local fields = lfgListing:Announcement(lfgMembers(), settings:Get("lfgButton") == true)
        if fields ~= nil then
            sendLfg(addon.LfgProtocol.Listing(fields))
            -- The listing replaces a Playing party on guildmates' boards,
            -- so its end is the listing's own.
            lfgJoin.playingSent = false
        end
    end
    -- Ends the listing; `left` when the player left the party, so a
    -- guildmate still in it can take it over.
    local function endListing(left)
        lfgJoin.leadHandoff:Cancel()
        lfgTrigger:Release()
        if lfgListing:IsActive() then
            local partyId = lfgListing:PartyId()
            lfgListing:End()
            sendLfg(addon.LfgProtocol.End(left, partyId))
        end
        lfgJoin.requests:Clear()
        lfgJoin.runPicks = {}
        lfgJoin.invites:ClearHolds()
        lfgJoin.invites:ClearSent()
        -- Its keep-alive check, asked marks and replies go with it.
        lfgJoin.keepAlive = nil
        -- Stopped looking: the party, if it goes on, is Playing.
        if lfgJoin.sharePlaying ~= nil then
            lfgJoin.sharePlaying()
        end
        refreshLfg()
    end
    lfgJoin.endListing = endListing
    -- A listing on the board by its lister's key, or the one they had when
    -- they left the party or logged off.
    local function lfgListingOf(key, now)
        return lfgBoard:Get(key, now) or lfgBoard:Ended(key)
    end
    -- The party's members' roster keys.
    local function lfgKeyOf(member)
        return rosterController:RosterKeyFor(member.fullName or member.name, member.guid)
    end
    -- The player's party's listing on the board, by its contact or leader,
    -- when someone else lists it.
    lfgJoin.partyListing = function()
        local now = client:Timestamp()
        local key = lfgTrigger:Contact()
        local listing = key and lfgBoard:Get(key, now) or nil
        if listing == nil then
            -- The contact withdrew once the party's leader listed it (a
            -- linked guild's leader, say): the leader's listing is the
            -- party's.
            local leader = lfgMembers()[1]
            key = leader and leader.isLeader and lfgKeyOf(leader)
            listing = key and lfgBoard:Get(key, now) or nil
        end
        return listing
    end
    -- What's kept for the player's listing while it lasts, fresh for each
    -- new listing: when keep-alive last checked (or it started), whether
    -- a check waits for an answer, and who Who might join has asked.
    lfgJoin.listingState = function()
        local startedAt = lfgListing:StartedAt()
        local instance = lfgListing:Instance()
        local state = lfgJoin.keepAlive
        if state == nil or state.listing ~= instance then
            state = { listing = instance, since = startedAt, checking = false, asked = {}, replies = {} }
            lfgJoin.keepAlive = state
        end
        return state
    end
    -- What the listing is for, as the keep-alive check says it: the zone,
    -- the dungeon, "a raid" or the free text.
    local function lfgListedFor()
        local purpose = lfgListing:Purpose()
        if purpose == nil then
            return nil
        end
        if purpose.kind == "questing" then
            return purpose.zone
        elseif purpose.kind == "dungeon" then
            return purpose.dungeon.name
        elseif purpose.kind == "other" then
            return purpose.text
        elseif purpose.kind == "run" then
            return addon.LfgListing.Label("run", purpose.text)
        end
        return "a raid"
    end
    -- The keep-alive check waiting on the player, for the drawer, or nil.
    lfgJoin.check = function()
        if not lfgListing:IsActive() or not lfgJoin.listingState().checking then
            return nil
        end
        local zone = client:GetZone()
        return { text = addon.LfgKeepAlive.Text(zone and zone.name, lfgListedFor()) }
    end
    -- The party's lead went on and this listing is still the player's: it's
    -- handed to the new leader (an lfg-lead whisper), and waits for their
    -- listing. With nothing heard in LEAD_HANDOFF_SECONDS the player stays
    -- on as the listing's contact until they do, so the party never drops
    -- off the board.
    lfgJoin.startLeadHandoff = function()
        local state = lfgListing:State()
        if state == nil or lfgJoin.leadHandoff:Pending() ~= nil or not client:IsInGroup() then
            return
        end
        local serial = lfgJoin.leadHandoff:Begin(state.partyId, client:Timestamp() or 0)
        local leader = lfgMembers()[1]
        local fields = addon.LfgLeadHandoff.Message(state)
        if fields ~= nil and leader ~= nil and leader.isLeader and not leader.isPlayer and leader.inGuild == true then
            comm:WhisperLfg(addon.LfgProtocol.Lead(fields), leader.fullName or leader.name)
        end
        client:After(addon.LfgLeadHandoff.LEAD_HANDOFF_SECONDS, function()
            if lfgListing:IsActive() and lfgJoin.leadHandoff:Timeout(serial) then
                lfgTrigger:Hold(rosterController:SelfKey())
                lfgClaim()
                announceListing()
                if not lfgHeartbeat then
                    lfgHeartbeat = client:After(addon.LfgProtocol.HEARTBEAT_SECONDS, lfgJoin.tick)
                end
            end
        end)
    end
    local function lfgTick()
        lfgHeartbeat = false
        if not lfgListing:IsActive() then
            return
        end
        -- Listed, but no longer the lister, with no hand-off under way: a
        -- missed lead change. It's handed on now, and says nothing meanwhile.
        if not lfgLister() then
            lfgJoin.startLeadHandoff()
            lfgHeartbeat = client:After(addon.LfgProtocol.HEARTBEAT_SECONDS, lfgTick)
            return
        end
        -- The listing never runs out: now and then the leader is asked
        -- whether they're still looking, and the icon flashes until they
        -- answer.
        local state = lfgJoin.listingState()
        local purpose = lfgListing:Purpose()
        local zone = client:GetZone()
        if not state.checking and addon.LfgKeepAlive.Due({ kind = purpose.kind, listedZone = purpose.zone,
            zone = zone and zone.name, since = state.since, now = client:Timestamp() })
        then
            state.checking = true
            lfgRefresh()
        end
        announceListing()
        lfgHeartbeat = client:After(addon.LfgProtocol.HEARTBEAT_SECONDS, lfgTick)
    end
    lfgJoin.tick = lfgTick
    -- A zone's level range (ZoneLevels): the game's (`game`, else the
    -- player's zone's), else the table's for the player's zone, else the
    -- party's levels ± ZoneLevels.MARGIN. `game` false (a chosen zone with
    -- no range) skips both the game's and the table's.
    local function lfgZoneLevels(game)
        local levels = {}
        local members = lfgMembers()
        local index
        -- Only the levels known, with no gaps.
        for index = 1, #members do
            if members[index].level ~= nil then
                table.insert(levels, members[index].level)
            end
        end
        local zoneTable
        if game == nil then
            game = client:GetZoneLevels()
            local zone = client:GetZone()
            zoneTable = zone and addon.ZoneLevels.Table(clientProfile.id, zone.name)
        end
        return addon.ZoneLevels.For(game or nil, levels, zoneTable)
    end
    -- The art for the dungeon named `name`: the game's where it loads, else
    -- nil for the generic icon.
    lfgJoin.dungeonIcon = function(name)
        local dungeon = addon.DungeonCatalog.For(clientProfile.id, client:GetDungeonList()):Named(name)
        return addon.DungeonCatalog.Icon(dungeon, function(path)
            return client:TextureLoads(path)
        end)
    end
    -- The zones a questing listing can be in (a ZoneCatalog): the client's
    -- zone list, read once it has one, and the player's zone, each with the
    -- game's range, else the table's.
    lfgJoin.zones = function()
        if lfgJoin.zoneList == nil or #lfgJoin.zoneList == 0 then
            lfgJoin.zoneList = addon.ZoneLevels.Fill(clientProfile.id, client:GetZoneList())
        end
        local zone = client:GetZone()
        local current = zone and { name = zone.name } or nil
        if current ~= nil then
            local game = client:GetZoneLevels() or addon.ZoneLevels.Table(clientProfile.id, zone.name)
            current.minLevel = game and game.minLevel or nil
            current.maxLevel = game and game.maxLevel or nil
        end
        return addon.ZoneCatalog.Create(lfgJoin.zoneList, current)
    end
    -- Who the board is sorted for: the logged-in character ({ level, roles
    -- }), and its player's other characters in the guild as alts ({ name,
    -- level, roles, classToken }), highest level first.
    local function lfgCharacters()
        local selfKey = rosterController:SelfKey()
        local current = {
            level = client:GetPlayerLevel(),
            roles = rolesOf(selfKey) or roleCatalog:RolesFor(client:GetPlayerClass()),
        }
        local guild, partition, normalizer = rosterController:QuietContext()
        local own = guild and selfKey and partition:GetCharacter(selfKey)
        if own == nil then
            return current, {}
        end
        local live = rosterController:LiveMembers(normalizer)
        local alts = {}
        local keys = partition:CharactersOf(own.player)
        local index
        for index = 1, #keys do
            local key = keys[index]
            local character = partition:GetCharacter(key)
            if key ~= selfKey and character ~= nil and partition:IsInGuild(key) then
                table.insert(alts, {
                    name = normalizer:Display((live[key] and live[key].name) or character.name or key) or key,
                    level = (live[key] and live[key].level) or character.level,
                    roles = roleCatalog:PreferencesOf(partition, key) or {},
                    classToken = character.class,
                })
            end
        end
        table.sort(alts, function(a, b)
            if (a.level or 0) ~= (b.level or 0) then
                return (a.level or 0) > (b.level or 0)
            end
            return a.name < b.name
        end)
        return current, alts
    end
    -- I'm available (LfgAvailability): the player's own, announced when
    -- it's posted and every HEARTBEAT_SECONDS while it lasts (in combat it
    -- waits, as the listing does), and the ones heard from guildmates. It
    -- reaches the guild and linked guilds always, partners only when shared
    -- (LfgReach). It ends on Stop or joining a party; logging off, guildmates'
    -- add-ons drop it (lfgOnOffline).
    lfgJoin.available = addon.LfgAvailability.Create()
    lfgJoin.heardAvailable = addon.LfgAvailability.Heard()
    function lfgJoin.dungeonCatalog()
        return addon.DungeonCatalog.For(clientProfile.id, client:GetDungeonList())
    end
    function lfgJoin.availableToPartners(message)
        local own, state = lfgJoin.available, lfgJoin.partnerState()
        local action = addon.LfgReach.AvailabilityToPartners({
            on = message.t == addon.LfgProtocol.TYPE_AVAILABLE and own:IsActive(),
            shared = own:Shared(),
            joined = state ~= nil and state.on,
            connected = state ~= nil and state.connected or 0,
        }, lfgJoin.availablePartnersSent ~= nil)
        local now = client:Timestamp() or 0
        if action == addon.LfgReach.SEND then
            local fingerprint = addon.LfgProtocol.Fingerprint(message)
            if addon.LfgReach.PartnersDue(fingerprint, lfgJoin.availablePartnersSent, now)
                and comm:BroadcastGreater(message)
            then
                lfgJoin.availablePartnersSent = { fingerprint = fingerprint, at = now }
            end
        elseif action == addon.LfgReach.END then
            local ended = message
            if message.t ~= addon.LfgProtocol.TYPE_AVAILABLE_END then
                ended = addon.LfgProtocol.AvailableEnd()
                ended.g = message.g
            end
            if comm:BroadcastGreater(ended) then
                lfgJoin.availablePartnersSent = nil
            else
                -- Refused: tried again shortly (after Stop too), unless a
                -- newer shared post has gone out since.
                local pending = lfgJoin.availablePartnersSent
                client:After(5, function()
                    if pending ~= nil and lfgJoin.availablePartnersSent == pending then
                        lfgJoin.availableToPartners(ended)
                    end
                end)
            end
        end
    end
    -- Sends an availability message (or its end), naming our guild; in
    -- combat it waits, and a newer one replaces it.
    function lfgJoin.sendAvailable(message)
        local guild = client:GetGuildIdentity()
        if guild ~= nil then
            message.g = guild.name
        end
        if comm:IsBusy() then
            lfgJoin.availableWaiting = message
            if not lfgJoin.availableFlushing then
                lfgJoin.availableFlushing = client:After(2, lfgJoin.flushAvailable)
            end
            return
        end
        -- The latest choice wins: an older post still waiting is dropped.
        lfgJoin.availableWaiting = nil
        comm:BroadcastLfg(message)
        if addon.LfgReach.Outgoing(message.t, lfgJoin.linked()).fellowship then
            comm:BroadcastChannel(message, addon.Comm.PRIORITY_NORMAL)
        end
        lfgJoin.availableToPartners(message)
    end
    function lfgJoin.flushAvailable()
        lfgJoin.availableFlushing = false
        local message = lfgJoin.availableWaiting
        lfgJoin.availableWaiting = nil
        if message ~= nil then
            lfgJoin.sendAvailable(message)
        end
    end
    function lfgJoin.announceAvailable()
        local message = lfgJoin.available:Message(client:GetPlayerLevel(), client:GetPlayerClass())
        if message ~= nil then
            lfgJoin.sendAvailable(message)
        end
    end
    -- The keep-alive check's state, fresh for each post: when it last
    -- asked (or the post), and whether it waits for an answer.
    function lfgJoin.availableState()
        local own = lfgJoin.available
        local state = lfgJoin.availableKeepAlive
        if state == nil or state.post ~= own:Instance() then
            state = { post = own:Instance(), since = own:StartedAt(), checking = false }
            lfgJoin.availableKeepAlive = state
        end
        return state
    end
    function lfgJoin.availableTick()
        lfgJoin.availableHeartbeat = false
        if not lfgJoin.available:IsActive() then
            return
        end
        -- It never runs out: now and then "still available?", the icon
        -- flashing until it's answered.
        local state = lfgJoin.availableState()
        if not state.checking and addon.LfgKeepAlive.Due({ kind = addon.LfgKeepAlive.AVAILABLE, since = state.since,
            now = client:Timestamp() })
        then
            state.checking = true
            lfgRefresh()
        end
        lfgJoin.announceAvailable()
        lfgJoin.availableHeartbeat = client:After(addon.LfgProtocol.HEARTBEAT_SECONDS, lfgJoin.availableTick)
    end
    -- Posts the form's choice (replacing one that's on): true, or false and
    -- why not.
    function lfgJoin.postAvailable(choice)
        if client:IsInGroup() then
            return false, "you're in a party"
        end
        local posted, reason = lfgJoin.available:Post(choice, client:Timestamp() or 0)
        if not posted then
            return false, reason
        end
        -- Only listings from now on are new to them.
        lfgJoin.availableWatch = addon.LfgAvailability.Watch()
        lfgJoin.availableWatch:Seen(lfgBoard:Listings(client:Timestamp()))
        lfgJoin.announceAvailable()
        if not lfgJoin.availableHeartbeat then
            lfgJoin.availableHeartbeat = client:After(addon.LfgProtocol.HEARTBEAT_SECONDS, lfgJoin.availableTick)
        end
        lfgRefresh()
        return true
    end
    -- Ends it (Stop, or a party): guildmates hear at once.
    function lfgJoin.endAvailable()
        if lfgJoin.available:End() then
            lfgJoin.sendAvailable(addon.LfgProtocol.AvailableEnd())
        end
        lfgJoin.availableKeepAlive = nil
        lfgJoin.availableTold = {}
        lfgRefresh()
    end
    -- While available, each new listing that matches pulses the icon and
    -- prints one line, even with nudges muted. Returns the listings told
    -- about (by lfgJoin.toldKey) and not yet passed over by the usual
    -- new-group line, which may come later (held back in combat).
    lfgJoin.availableTold = {}
    function lfgJoin.toldKey(listing)
        return tostring(listing.id) .. "@" .. tostring(listing.instance or listing.listedAt)
    end
    function lfgJoin.nudgeAvailable()
        local told = lfgJoin.availableTold
        local choice = lfgJoin.available:Choice()
        local watch = lfgJoin.availableWatch
        if choice == nil or watch == nil then
            return told
        end
        local listings = lfgBoard:Listings(client:Timestamp())
        if listings[1] == nil then
            return told
        end
        local current, alts = lfgCharacters()
        local levels = { current.level }
        local index
        if choice.alts then
            for index = 1, #alts do
                table.insert(levels, alts[index].level)
            end
        end
        local catalog = lfgJoin.dungeonCatalog()
        local fresh = watch:New(listings, function(listing)
            return addon.LfgAvailability.Matches(choice, listing, levels, catalog)
        end)
        for index = 1, #fresh do
            told[lfgJoin.toldKey(fresh[index])] = true
            if lfgButton ~= nil then
                lfgButton:Pulse()
            end
            rosterController:Print(addon.LfgAvailability.NudgeLine(fresh[index]) .. " Type " ..
                addon.Identity.slashCommand .. " lfg to see it.")
        end
        return told
    end
    -- The drawer's strip while it's on ({ label }), or nil.
    function lfgJoin.availableStrip()
        local choice = lfgJoin.available:Choice()
        if choice == nil then
            return nil
        end
        return { label = addon.LfgAvailability.Label(choice, lfgJoin.dungeonCatalog()) }
    end
    -- The "still available?" check while it waits ({ text }), or nil.
    function lfgJoin.availableCheck()
        local strip = lfgJoin.availableStrip()
        if strip == nil or not lfgJoin.availableState().checking then
            return nil
        end
        return { text = addon.LfgKeepAlive.AvailableText(strip.label) }
    end
    -- The form's facts: the dungeons any of the player's characters fit,
    -- and the availability that's on, to start from.
    function lfgJoin.availableForm()
        local current, alts = lfgCharacters()
        local levels = { current.level }
        local index
        for index = 1, #alts do
            table.insert(levels, alts[index].level)
        end
        return { dungeons = addon.LfgAvailability.Dungeons(lfgJoin.dungeonCatalog(), levels),
            current = lfgJoin.available:Choice() }
    end
    -- The Swap prompt (LfgSwap): a group member logs out and the same
    -- player logs in on another character; the group's leader is asked to
    -- swap them in, then kicks and invites on their own clicks.
    lfgJoin.swap = addon.LfgSwap.Create()
    -- `key`'s Fellowship player (its id), or the key when no profile has it.
    function lfgJoin.playerOf(key)
        local _, partition = rosterController:QuietContext()
        local character = partition ~= nil and key ~= nil and partition:GetCharacter(key) or nil
        return character ~= nil and character.player or key
    end
    -- The group member who is character `key` (not the player), or nil.
    function lfgJoin.groupMemberOf(key)
        if key == nil or not client:IsInGroup() then
            return nil
        end
        local members = lfgMembers()
        local index
        for index = 1, #members do
            if not members[index].isPlayer and lfgKeyOf(members[index]) == key then
                return members[index]
            end
        end
        return nil
    end
    -- Whether a listing (`message`) from `senderKey` contradicts the party
    -- the player is in, as the game shows it at `now`. It does when it names
    -- the player's party (the one they list, or one the board shows them
    -- in), comes from someone other than its lister, and that someone isn't
    -- in the party, or, claiming to lead it, isn't its leader. The reason
    -- it's refused, or nil. A party the player isn't in is left to the
    -- board's own check (Board:MayList).
    function lfgJoin.partyContradicts(message, senderKey, now)
        local partyId = message.pi
        if partyId == nil or senderKey == nil or not client:IsInGroup() then
            return nil
        end
        local members = lfgMembers()
        local me, sender, leader
        local index
        for index = 1, #members do
            local member = members[index]
            if member.isPlayer then
                me = member
            elseif lfgKeyOf(member) == senderKey or keyOfSender(member.fullName or member.name) == senderKey then
                -- By name too: a linked guild's member has no roster key.
                sender = member
            end
            if member.isLeader == true then
                leader = member
            end
        end
        local entry = lfgBoard:Party(partyId, now)
        local ours = lfgListing:IsActive() and lfgListing:PartyId() == partyId
        if not ours and entry ~= nil and me ~= nil then
            -- By name and realm: a namesake from another realm isn't us.
            ours = lfgBoard:Lists(entry, rosterController:SelfKey() or lfgKeyOf(me), me.fullName or me.name)
        end
        if not ours or entry ~= nil and entry.id == senderKey then
            return nil
        end
        if sender == nil then
            return "not in the party it names"
        end
        if message.ct ~= true and leader ~= nil and leader ~= sender then
            return "not the party's leader"
        end
        return nil
    end
    -- Guildmate `name` logged out: a group member's logout is remembered.
    function lfgJoin.swapOffline(name)
        local key = keyOfSender(name)
        local member = lfgJoin.groupMemberOf(key)
        if member ~= nil then
            lfgJoin.swap:OnOffline({ key = key, name = member.name, fullName = member.fullName,
                player = lfgJoin.playerOf(key) }, client:Timestamp())
        end
    end
    -- Guildmate `name` logged in: on another character of a member who just
    -- logged out, the leader is asked (the drawer opens on it).
    function lfgJoin.swapOnline(name)
        local key = keyOfSender(name)
        if key == nil or not client:IsInGroup() then
            return
        end
        local prompt = lfgJoin.swap:OnOnline({ key = key, name = string.match(name, "^[^%-]+") or name,
            fullName = name, player = lfgJoin.playerOf(key) }, client:Timestamp())
        if prompt ~= nil and client:IsGroupLeader() then
            lfgRefresh()
            if lfgButton ~= nil and lfgButton:IsShowing() then
                lfgButton:OpenDrawer()
            end
        end
    end
    -- Whether the player may act on the Swap prompt: leading the group, or,
    -- once their kick emptied a party of two, no longer in one.
    function lfgJoin.swapLeading(prompt)
        if client:IsInGroup() then
            return client:IsGroupLeader() == true
        end
        return prompt ~= nil and prompt == lfgJoin.swap:Prompt() and lfgJoin.swap:Pending()
    end
    -- The drawer's prompt, for the group's leader only, or nil.
    function lfgJoin.swapFacts()
        local swap = lfgJoin.swap
        local prompt = swap:Prompt()
        if prompt == nil or not prompt.standIn and not lfgJoin.swapLeading(prompt) then
            return nil
        end
        local oldInGroup
        if prompt.standIn then
            oldInGroup = prompt.kickedAt == nil
        else
            oldInGroup = lfgJoin.groupMemberOf(prompt.old.key) ~= nil
        end
        return { text = addon.LfgSwap.Text(prompt), state = prompt.state, old = prompt.old, new = prompt.new,
            buttons = swap:Buttons(oldInGroup, client:Timestamp()) }
    end
    function lfgJoin.swapKick()
        local swap = lfgJoin.swap
        local prompt = swap:Prompt()
        if prompt == nil then
            return
        end
        if prompt.standIn then
            rosterController:Print(tostring(prompt.old.name) .. " is a stand-in; nobody was removed.")
            swap:Kicked(client:Timestamp())
        elseif client:UninviteFromParty(prompt.old.fullName or prompt.old.name) then
            swap:Kicked(client:Timestamp())
        else
            -- Best guess: the game lets the leader's click remove them. If it
            -- doesn't, Kick stays, and the leader can do it themselves.
            swap:KickFailed()
            rosterController:Print("The game didn't let the add-on remove " .. tostring(prompt.old.name) ..
                ". Remove them from the group yourself, then press Invite.")
        end
        lfgRefresh()
        -- Invite lights up once the kick has had its head start, unless the
        -- game quietly kept them: then Kick is back.
        client:After(addon.LfgSwap.KICK_DELAY, function()
            local kicked = lfgJoin.swap:Prompt()
            if kicked == prompt and not prompt.standIn and prompt.kickedAt ~= nil
                and lfgJoin.groupMemberOf(prompt.old.key) ~= nil
            then
                lfgJoin.swap:KickFailed()
                rosterController:Print(tostring(prompt.old.name) .. " is still in the group. Press Kick again," ..
                    " or remove them yourself.")
            end
            lfgRefresh()
        end)
    end
    function lfgJoin.swapInvite()
        local swap = lfgJoin.swap
        local prompt = swap:Prompt()
        if prompt == nil or not prompt.standIn and not lfgJoin.swapLeading(prompt) then
            return
        end
        if prompt.standIn then
            rosterController:Print(tostring(prompt.new.name) .. " is a stand-in; no invite was sent.")
            swap:Invited()
        elseif client:InviteToParty(prompt.new.fullName or prompt.new.name) then
            swap:Invited()
        else
            rosterController:Print("Couldn't invite " .. tostring(prompt.new.name) .. ". Try inviting them yourself.")
        end
        lfgRefresh()
    end
    -- The Fellowship's members for Nearby, Who might join and Find
    -- guildmates: our guild's live roster, plus, while linked, the other
    -- guilds' members, each in the zone of the map their shared location
    -- names (each map's name looked up once, by its id).
    function lfgJoin.members(normalizer)
        local network = addon.fellowship.network
        local others = network ~= nil and network:Members() or nil
        local ours = rosterController:LiveMembers(normalizer)
        if others == nil or next(others) == nil then
            return ours
        end
        lfgJoin.zoneNames = lfgJoin.zoneNames or {}
        local located = {}
        local entries = locationBoard ~= nil and locationBoard:All() or {}
        local index
        for index = 1, #entries do
            located[entries[index].key] = entries[index].mapId
        end
        return addon.LfgNearby.Members(ours, others, located, function(mapId)
            if mapId ~= nil and lfgJoin.zoneNames[mapId] == nil then
                lfgJoin.zoneNames[mapId] = client:GetMapName(mapId)
            end
            return mapId ~= nil and lfgJoin.zoneNames[mapId] or nil
        end)
    end
    -- Guildmates online in the player's zone, for the Nearby card: each
    -- character there, whispered by their full name.
    local function lfgNearby()
        local zone = client:GetZone()
        local guild, partition, normalizer = rosterController:QuietContext()
        if zone == nil or guild == nil then
            return nil
        end
        local entries = addon.LfgNearby.List({
            partition = partition,
            members = lfgJoin.members(normalizer),
            display = function(name)
                return normalizer:Display(name)
            end,
        }, zone.name, rosterController:SelfKey())
        local people = {}
        local index, position
        for index = 1, #entries do
            for position = 1, #entries[index].characters do
                local character = entries[index].characters[position]
                local saved = partition:GetCharacter(character.key)
                table.insert(people, { name = character.name, whisper = saved and saved.name or character.name,
                    level = character.level, classToken = character.class })
            end
        end
        return { zone = zone.name, people = people }
    end
    lfgJoin.nearby = lfgNearby
    -- Find guildmates: online guildmates who could fill a slot in the
    -- player's listing, those in a listed group on the board marked.
    -- The keys of guildmates in a group: in a listed group on the board, or
    -- in a party a guildmate's add-on said is Playing (so even those
    -- without the add-on show as grouped).
    lfgJoin.groupedKeys = function()
        local grouped = {}
        local now = client:Timestamp()
        local groups = { lfgBoard:Listings(now), lfgBoard:Parties(now) }
        local list, index, position
        for list = 1, #groups do
            for index = 1, #groups[list] do
                local group = groups[list][index]
                grouped[group.id] = true
                for position = 1, #(group.members or {}) do
                    local key = rosterController:RosterKeyFor(group.members[position].name)
                    if key ~= nil then
                        grouped[key] = true
                    end
                end
            end
        end
        return grouped
    end
    -- The "Up for <dungeon>" section (LfgUpFor) for `listing` (as
    -- LfgWhoMightJoin takes it), from the availabilities heard; nil but for
    -- a dungeon listing.
    -- The runners on the board with a seat left (LfgUpFor.Runners), for Up
    -- for and the demand summary.
    lfgJoin.runners = function(partition)
        return addon.LfgUpFor.Runners(lfgBoard:Listings(client:Timestamp()), lfgJoin.dungeonCatalog(), partition)
    end
    lfgJoin.upFor = function(listing, partition, normalizer, partyKeys)
        return addon.LfgUpFor.Section({
            heard = lfgJoin.heardAvailable:List(client:Timestamp()),
            partition = partition,
            members = lfgJoin.members(normalizer),
            rolesOf = rolesOf,
            classRoles = function(classToken)
                return roleCatalog:RolesFor(classToken)
            end,
            listing = listing,
            catalog = lfgJoin.dungeonCatalog(),
            selfKey = rosterController:SelfKey(),
            partyKeys = partyKeys,
            display = function(name)
                return normalizer:Display(name)
            end,
            altsOf = function(entry)
                return addon.LfgStandIns.Alts(entry)
            end,
            runners = lfgJoin.runners(partition),
        })
    end
    -- The board's demand summary (LfgDemand): who's up for each dungeon,
    -- from the availabilities heard. None outside a guild.
    lfgJoin.demand = function()
        local guild, partition, normalizer = rosterController:QuietContext()
        if guild == nil then
            return {}
        end
        return addon.LfgDemand.Lines({
            heard = lfgJoin.heardAvailable:List(client:Timestamp()),
            partition = partition,
            members = lfgJoin.members(normalizer),
            rolesOf = rolesOf,
            classRoles = function(classToken)
                return roleCatalog:RolesFor(classToken)
            end,
            catalog = lfgJoin.dungeonCatalog(),
            selfKey = rosterController:SelfKey(),
            altsOf = function(entry)
                return addon.LfgStandIns.Alts(entry)
            end,
            runners = lfgJoin.runners(partition),
        })
    end
    -- The AGF invite (LfgInvite): sent, and the invited player's prompt.
    lfgJoin.invites = addon.LfgInvite.Create()
    -- The invited player's prompt for the drawer ({ text, leader, alts =
    -- Accept on an alt's choices, each { label, alt } }), or nil.
    lfgJoin.inviteFacts = function()
        local prompt = lfgJoin.invites:Prompt(client:Timestamp())
        if prompt == nil then
            return nil
        end
        local _, alts = lfgCharacters()
        local choices = addon.LfgInvite.AltChoices(alts, prompt.role, prompt.minLevel, prompt.maxLevel)
        local listed = {}
        local index
        for index = 1, #choices do
            local name = string.match(choices[index].name, "^[^%-]+") or choices[index].name
            choices[index].name = name
            listed[index] = { label = name .. " \194\183 " .. tostring(choices[index].level), alt = choices[index] }
        end
        return { text = addon.LfgInvite.Text(prompt), leader = prompt.leader, alts = listed }
    end
    -- The invited player's Accept or Decline (LfgInvite.ACCEPTED or
    -- DECLINED), whispered to the leader; Accept with `alt` is Accept on
    -- an alt, and the leader holds the slot for it. A stand-in's goes
    -- nowhere.
    lfgJoin.answerInvite = function(answer, alt)
        if alt ~= nil and answer == addon.LfgInvite.ACCEPTED then
            local prompt, hold = lfgJoin.invites:AnswerAlt(alt)
            if prompt == nil then
                return
            end
            if prompt.standIn then
                rosterController:Print("Stand-in invite: you'd log over to " .. tostring(alt.name) ..
                    "; nothing was sent.")
            elseif not comm:WhisperLfg(hold, prompt.sender) then
                lfgJoin.invites:Restore(prompt)
                rosterController:Print("Couldn't answer " .. tostring(prompt.leader) .. ". Try again.")
            else
                rosterController:Print("You asked " .. tostring(prompt.leader) .. " to hold your slot while you " ..
                    "log over to " .. tostring(alt.name) .. ".")
            end
            lfgRefresh()
            return
        end
        local prompt, message = lfgJoin.invites:Answer(answer)
        if prompt == nil then
            return
        end
        local accepted = answer == addon.LfgInvite.ACCEPTED
        if prompt.standIn then
            rosterController:Print("Stand-in invite " .. (accepted and "accepted" or "declined") ..
                "; nothing was sent.")
        elseif not comm:WhisperLfg(message, prompt.sender) then
            lfgJoin.invites:Restore(prompt)
            rosterController:Print("Couldn't answer " .. tostring(prompt.leader) .. ". Try again.")
        elseif accepted then
            rosterController:Print("You told " .. tostring(prompt.leader) .. " yes; their invite is on its way.")
        end
        lfgRefresh()
    end
    -- Invites an Up for card's `character` (of `entry`, the player's card)
    -- with the AGF invite, whispered to the player's character that's
    -- online, for its first open role and the listed dungeon. A stand-in
    -- "says yes" at once: its request shows, and nothing is sent.
    lfgJoin.upForInvite = function(character, entry)
        local purpose = lfgListing:IsActive() and lfgListing:Purpose() or nil
        if purpose == nil or purpose.kind ~= "dungeon" then
            return
        end
        local role
        local index
        for index = 1, #(character.roles or {}) do
            if role == nil and character.roles[index].state == addon.LfgUpFor.LIT then
                role = character.roles[index].role
            end
        end
        role = role or (character.roles and character.roles[1] and character.roles[1].role) or nil
        local now = client:Timestamp() or 0
        if addon.LfgStandIns.IsStandIn(character.key) then
            lfgJoin.requests:Add({ key = character.key, sender = character.whisper, name = character.name,
                classToken = character.class, level = character.level, role = role, accepted = true,
                standIn = true }, now)
            rosterController:Print(tostring(character.name) .. " is a stand-in; they said yes, and nothing was sent.")
            lfgRefresh()
            return
        end
        -- Find guildmates keeps what it showed when it opened: a player who
        -- has stopped being available since isn't asked.
        if entry ~= nil and entry.key ~= nil and lfgJoin.heardAvailable:Get(entry.key, now) == nil then
            rosterController:Print(tostring(entry.name or character.name) .. " is no longer available.")
            lfgRefresh()
            return
        end
        -- The player hears it on the character that's online: the one that
        -- posted, else the one asked for.
        local to = character.whisper
        for index = 1, #((entry or {}).characters or {}) do
            if entry.characters[index].key == entry.key and entry.characters[index].whisper ~= nil then
                to = entry.characters[index].whisper
            end
        end
        local message = lfgJoin.invites:Send({ from = entry and entry.key or character.key, to = to,
            name = character.name, whisper = character.whisper, class = character.class, level = character.level,
            role = role, dungeon = purpose.dungeon.name, minLevel = purpose.dungeon.minLevel,
            maxLevel = purpose.dungeon.maxLevel }, now)
        if not comm:WhisperLfg(message, to) then
            rosterController:Print("Couldn't invite " .. tostring(character.name) .. ". Try whispering them.")
            return
        end
        rosterController:Print("Asked " .. tostring(character.name) .. " to join " .. purpose.dungeon.name ..
            "; you'll hear back here.")
    end
    -- Held slots (Accept on an alt): the listing announces each as a
    -- member logging over, so every board counts it filled, until the alt
    -- joins, the leader reopens it, or HOLD_SECONDS pass.
    -- A hold the listing can't take (it ended, isn't a dungeon, or has no
    -- seat left) is dropped, and the player hears the slot is open.
    lfgJoin.holdSlot = function(hold)
        if not lfgListing:HoldSlot({ name = hold.alt, role = hold.role, classToken = hold.altClass,
            level = hold.altLevel }, #lfgMembers())
        then
            lfgJoin.invites:Release(hold.alt)
            comm:WhisperLfg(addon.LfgProtocol.Release(hold.alt), hold.to)
            rosterController:Print("No slot left to hold for " .. tostring(hold.alt) .. "; " ..
                tostring(hold.name) .. " was told.")
            return
        end
        rosterController:Print(addon.LfgInvite.HeldText(hold))
        client:After(addon.LfgInvite.HOLD_SECONDS + 1, lfgJoin.expireHolds)
        announceListing()
        lfgRefresh()
    end
    -- Holds the listing no longer has (a new dungeon) are forgotten, and
    -- one whose alt joined the party is used up; stand-ins aren't listed.
    lfgJoin.syncHolds = function()
        local listed = {}
        local slots = lfgListing:HeldSlots()
        local index
        for index = 1, #slots do
            listed[slots[index].name] = true
        end
        local holds = lfgJoin.invites:Holds()
        for index = 1, #holds do
            local alt = holds[index].alt
            if (not holds[index].standIn and not listed[alt]) or lfgJoin.inParty(alt) then
                lfgJoin.invites:Release(alt)
                lfgListing:ReleaseSlot(alt)
            end
        end
    end
    -- Whether character `name` is in the player's party.
    lfgJoin.inParty = function(name)
        local members = lfgMembers()
        local index
        for index = 1, #members do
            if members[index].name == name then
                return true
            end
        end
        return false
    end
    -- Reopens the slot held for `name` (the leader's right-click, or Reopen
    -- slot); the alt hears it once it's here.
    lfgJoin.releaseHold = function(name)
        local hold = lfgJoin.invites:Release(name)
        if hold == nil then
            return
        end
        lfgListing:ReleaseSlot(name)
        if not hold.standIn and hold.arrivedAt ~= nil then
            comm:WhisperLfg(addon.LfgProtocol.Release(name), hold.altWhisper or name)
        end
        rosterController:Print("Reopened the slot held for " .. tostring(name) .. ".")
        announceListing()
        lfgRefresh()
    end
    -- Holds that ran out reopen with a note to the leader; one whose alt
    -- has joined just goes.
    lfgJoin.expireHolds = function()
        local expired = lfgJoin.invites:Expired(client:Timestamp())
        if expired[1] == nil then
            return
        end
        local index
        for index = 1, #expired do
            lfgListing:ReleaseSlot(expired[index].alt)
            if not expired[index].standIn and not lfgJoin.inParty(expired[index].alt) then
                rosterController:Print(addon.LfgInvite.ExpiredText(expired[index]))
            end
        end
        announceListing()
        lfgRefresh()
    end
    -- Guildmate `name` logged in: a held slot's alt brings "<Alt> is here
    -- — Invite?" ARRIVAL_SECONDS later, so they've finished loading.
    lfgJoin.holdOnline = function(name)
        local alt = string.match(name, "^[^%-]+") or name
        if lfgJoin.invites:Arrived(alt, client:Timestamp()) == nil then
            return
        end
        client:After(addon.LfgInvite.ARRIVAL_SECONDS, function()
            lfgRefresh()
            if lfgButton ~= nil and lfgButton:IsShowing() and not lfgButton:DrawerOpen() then
                lfgButton:OpenDrawer()
            end
        end)
    end
    -- "<Alt> is here — Invite?" for the drawer ({ text, alt }), or nil.
    lfgJoin.arrivalFacts = function()
        local hold = lfgJoin.invites:Arrival(client:Timestamp())
        if hold == nil then
            return nil
        end
        return { text = addon.LfgInvite.ArrivalText(hold), alt = hold.alt }
    end
    -- The leader's Invite ("invite", the game's invite on their click) or
    -- Reopen slot ("reopen") for the alt that's here. A stand-in is never
    -- invited.
    lfgJoin.arrive = function(action)
        local now = client:Timestamp()
        local hold = lfgJoin.invites:Arrival(now)
        if hold == nil then
            return
        end
        if action == "reopen" then
            lfgJoin.releaseHold(hold.alt)
            return
        end
        if hold.standIn then
            rosterController:Print(tostring(hold.alt) .. " is a stand-in; no invite was sent.")
            lfgJoin.invites:Invited(hold.alt, now)
        elseif client:InviteToParty(hold.altWhisper or hold.alt) then
            lfgJoin.invites:Invited(hold.alt, now)
        else
            rosterController:Print("Couldn't invite " .. tostring(hold.alt) .. ". Try inviting them yourself.")
        end
        lfgRefresh()
    end
    -- Who might join the player's listing: its line, and LfgWhoMightJoin's
    -- sections. Nil when they're not listed.
    lfgJoin.whoMightJoin = function()
        local fields = lfgListing:IsActive() and lfgListing:Announcement(lfgMembers()) or nil
        local guild, partition, normalizer = rosterController:QuietContext()
        if fields == nil or guild == nil then
            return nil
        end
        local listing = { kind = fields.k, purpose = fields.p, minLevel = fields.lo, maxLevel = fields.hi,
            openRoles = fields.r, size = fields.s, maxSize = fields.x, label = addon.LfgListing.Label(fields.k, fields.p) }
        local partyKeys = {}
        local members = lfgMembers()
        local index
        for index = 1, #members do
            table.insert(partyKeys, lfgKeyOf(members[index]))
        end
        local state = lfgJoin.listingState()
        local range = fields.lo and (fields.lo .. "\226\128\147" .. fields.hi) or nil
        return {
            kind = fields.k,
            title = listing.label,
            details = (range and (range .. " \194\183 ") or "") .. fields.s .. "/" .. fields.x,
            listing = listing,
            sections = addon.LfgWhoMightJoin.Sections({
                partition = partition,
                members = lfgJoin.members(normalizer),
                rolesOf = rolesOf,
                listing = listing,
                selfKey = rosterController:SelfKey(),
                partyKeys = partyKeys,
                grouped = lfgJoin.groupedKeys(),
                display = function(name)
                    return normalizer:Display(name)
                end,
                className = function(classToken)
                    return client:GetClassName(classToken)
                end,
                tierOf = function(key)
                    return lfgFriendTier(key)
                end,
                clientId = clientProfile.id,
                hasAddon = function(key)
                    return lfgJoin.heardAddon[key] == true
                end,
                asked = state.asked,
                replyOf = function(key)
                    return state.replies[key]
                end,
                upFor = lfgJoin.upFor(listing, partition, normalizer, partyKeys),
            }),
        }
    end
    -- Whispers a Who might join row's guildmate, the message typed in and
    -- unsent, and marks them asked for this listing.
    lfgJoin.whoWhisper = function(row)
        local view = lfgJoin.whoMightJoin()
        if view == nil then
            return
        end
        client:OpenWhisper(row.whisper, addon.LfgWhoMightJoin.Whisper(view.listing, row))
        lfgJoin.listingState().asked[row.key] = true
    end
    lfgJoin.fillCandidates = function()
        local fields = lfgListing:Announcement(lfgMembers())
        local guild, partition, normalizer = rosterController:QuietContext()
        if fields == nil or guild == nil then
            return {}
        end
        local listing = { kind = fields.k, purpose = fields.p, minLevel = fields.lo, maxLevel = fields.hi,
            openRoles = fields.r, size = fields.s, maxSize = fields.x, label = addon.LfgListing.Label(fields.k, fields.p) }
        local partyKeys = {}
        local members = lfgMembers()
        local index, position
        for index = 1, #members do
            table.insert(partyKeys, lfgKeyOf(members[index]))
        end
        local grouped = lfgJoin.groupedKeys()
        local upFor = lfgJoin.upFor(listing, partition, normalizer, partyKeys)
        local rows = addon.LfgFillCandidates.List({
            partition = partition,
            members = lfgJoin.members(normalizer),
            rolesOf = rolesOf,
            listing = listing,
            selfKey = rosterController:SelfKey(),
            partyKeys = partyKeys,
            grouped = grouped,
            display = function(name)
                return normalizer:Display(name)
            end,
            className = function(classToken)
                return client:GetClassName(classToken)
            end,
            tierOf = function(key)
                return lfgFriendTier(key)
            end,
            skip = addon.LfgUpFor.Players(upFor),
        })
        if lfgJoin.standInCandidates then
            local standIns = addon.LfgStandIns.Candidates(listing)
            for index = 1, #standIns do
                table.insert(rows, standIns[index])
            end
        end
        return rows, upFor
    end
    -- /agf probe lfg: where questing's zone levels come from, and what's on
    -- the board for this character.
    probeLfg = function()
        rosterController:Print("Guild LFG Board probe:")
        local zone = client:GetZone()
        local levels = lfgZoneLevels()
        local zoneLine = "  Zone levels" .. (zone and (" in " .. zone.name) or "") .. ": "
        if levels == nil then
            client:Print(zoneLine .. "unknown.")
        elseif levels.source == addon.ZoneLevels.GAME then
            client:Print(zoneLine .. levels.minLevel .. "-" .. levels.maxLevel .. ", from the game.")
        elseif levels.source == addon.ZoneLevels.TABLE then
            client:Print(zoneLine .. levels.minLevel .. "-" .. levels.maxLevel .. ", from the add-on's table;" ..
                " the game gives none here.")
        else
            client:Print(zoneLine .. levels.minLevel .. "-" .. levels.maxLevel .. ", the fallback (your party's" ..
                " levels, " .. addon.ZoneLevels.MARGIN .. " either way); the game and the table give none here.")
        end
        -- The zone-level API as the client has it, raw, to settle whether
        -- it can replace the table.
        local raw = client:ProbeZoneLevels()
        client:Print("  C_Map.GetMapLevels: " .. (raw.hasMapLevels and "exists" or "missing") .. ".")
        client:Print("  Our map: " .. tostring(raw.mapId) .. (raw.mapRaw and (", GetMapLevels returns " ..
            raw.mapRaw) or "") .. ".")
        client:Print("  World map (WorldMapFrame:GetMapID()): " .. tostring(raw.worldMapId) ..
            (raw.worldRaw and (", GetMapLevels returns " .. raw.worldRaw) or "") .. ".")
        client:Print("  Major city: " .. (zone and addon.MajorCities.IsCity(zone.name, clientProfile.id)
            and "yes" or "no") .. ".")
        -- Whether the game's dungeon art loads, dungeon by dungeon.
        local dungeons = addon.DungeonCatalog.For(clientProfile.id, client:GetDungeonList()).dungeons
        local drawn, missing = 0, {}
        local position
        for position = 1, #dungeons do
            if lfgJoin.dungeonIcon(dungeons[position].name) ~= nil then
                drawn = drawn + 1
            else
                table.insert(missing, dungeons[position].name)
            end
        end
        local loads = client:TextureLoads(addon.DungeonCatalog.IconGuess("Deadmines"))
        client:Print("  Dungeon icons: " .. drawn .. " of " .. #dungeons .. " load" ..
            (loads == nil and " (the client can't check files, so only the Dungeon Finder's own are used)" or "") ..
            (missing[1] and ("; generic for " .. table.concat(missing, ", ")) or "") .. ".")
        -- Questing's zone list: how many zones the map tree gave, and how
        -- many came with levels.
        local list = client:GetZoneList()
        local ranged = 0
        local index
        for index = 1, #list do
            if list[index].minLevel ~= nil then
                ranged = ranged + 1
            end
        end
        if #list == 0 then
            client:Print("  Questing zones: none read from the game's map tree; Questing offers your zone only.")
        else
            client:Print("  Questing zones: " .. #list .. " from the game's map tree, " .. ranged ..
                " with levels from the game.")
        end
        -- Which dungeon the add-on thinks the player is in, and from what:
        -- a run ends on entering one of its dungeons.
        local instanceName, instanceType = client:ProbeInstance()
        local here, source = lfgJoin.currentDungeon()
        client:Print("  Dungeon here: " .. (here and (here.name .. (source == "zone"
            and ", from the zone's name (the fallback)" or ", from the instance's name")) or "none") ..
            "; GetInstanceInfo gives " .. tostring(instanceName) .. " (" .. tostring(instanceType) .. "), in an" ..
            " instance: " .. (client:IsInInstance() and "yes" or "no") .. ".")
        local own =lfgListing:Announcement(lfgMembers(), settings:Get("lfgButton") == true)
        client:Print("  Your listing: " .. (own and addon.LfgListing.Label(own.k, own.p) or "none") .. ".")
        if own ~= nil then
            local problem = addon.LfgProtocol.Problem(addon.LfgProtocol.Listing(own))
            client:Print("    As sent: " .. (problem and ("guildmates would ignore it (" .. problem .. ")")
                or "valid") .. "; you " .. (lfgLister() and "list it" or "don't list it (not the leader or contact)")
                .. ".")
            if own.k == "run" then
                local chosen = lfgListing:RunChosen()
                client:Print("    Run: " .. (chosen and ("running " .. chosen.name) or addon.LfgRun.STILL_OPEN) ..
                    "; it ends when you enter one of its dungeons.")
            end
        end
        -- Passing the party's lead: whether the game tells the add-on when it
        -- changes, and which calls say who leads.
        local leader = client:LeaderFacts()
        client:Print("  Party-leader event (PARTY_LEADER_CHANGED): " .. (leader.event and "registered"
            or "not registered; a lead change is only seen with the roster's") .. ".")
        client:Print("  Leader calls: " .. (leader.calls[1] and table.concat(leader.calls, ", ")
            or "none; the add-on can't tell who leads") .. ".")
        -- What went out and came in since login.
        local stats = lfgJoin.stats
        local now = client:Timestamp()
        local function ago(at)
            return (type(at) == "number" and type(now) == "number") and (" " .. (now - at) .. "s ago") or ""
        end
        client:Print("  Sent: " .. stats.sent .. (stats.sentAt and (", last" .. ago(stats.sentAt) .. " (" ..
            tostring(stats.sentType) .. ")") or "") .. (stats.refused > 0 and (", " .. stats.refused ..
            " refused by the add-on channel") or "") .. (comm:IsBusy() and "; waiting: in combat or an encounter"
            or "") .. ".")
        local ignored = {}
        local reason, count
        for reason, count in pairs(stats.ignored) do
            table.insert(ignored, count .. " " .. reason)
        end
        table.sort(ignored)
        client:Print("  Heard: " .. stats.heard .. (stats.heardFrom and (", last from " .. stats.heardFrom ..
            ago(stats.heardAt) .. " (" .. tostring(stats.heardType) .. ")") or "") ..
            (ignored[1] and ("; ignored: " .. table.concat(ignored, ", ")) or "") .. ".")
        local current, alts = lfgCharacters()
        local groups = lfgBoard:Groups(client:Timestamp(), current, alts)
        client:Print("  On the board: " .. #groups.relevant .. " relevant, " .. #groups.alts .. " for your alts, " ..
            #groups.other .. " other.")
        local function describe(where, listing, alt)
            local parts = { where, addon.LfgListing.Label(listing.kind, listing.purpose), "by " .. listing.leader,
                listing.size .. "/" .. listing.maxSize }
            if listing.minLevel ~= nil then
                table.insert(parts, "levels " .. listing.minLevel .. "-" .. listing.maxLevel)
            end
            if alt ~= nil then
                table.insert(parts, "fits " .. alt.name)
            end
            client:Print("    " .. table.concat(parts, ", "))
        end
        local index
        for index = 1, #groups.relevant do
            describe("Relevant", groups.relevant[index])
        end
        for index = 1, #groups.alts do
            describe("Alts", groups.alts[index].listing, groups.alts[index].alt)
        end
        for index = 1, #groups.other do
            describe("Other", groups.other[index])
        end
    end
    -- The player's party for the drawer, or nil when they're not in one:
    -- its listing when they lead one, else just its size. A player with a
    -- live listing and no party gets one too, marked solo, so the drawer
    -- shows their listing.
    local function lfgParty()
        local grouped = client:IsInGroup()
        if not grouped and not lfgListing:IsActive() then
            return nil
        end
        local raid = grouped and client:IsInRaid() == true
        -- A raid's every subgroup, not just the player's own.
        local size = grouped and #((raid and client:GetGroupMembers() or client:GetPartyMembers()) or {}) or 1
        local party = { kind = raid and "raid" or "other", size = math.max(size, 1),
            maxSize = raid and addon.LfgListing.RAID_SIZE or addon.LfgListing.PARTY_SIZE, solo = not grouped or nil }
        local fields = lfgListing:IsActive() and lfgListing:Announcement(lfgMembers()) or nil
        local members = lfgMembers()
        -- A member as the drawer's tiles show it: by name, with the party's
        -- own record (its key, class, and whether it's the player) where
        -- the name is theirs alone. Two members of one name (from two
        -- realms) can't be told apart, so neither tile is bound.
        local function fromMember(member, role)
            return { key = member.key, name = member.name, role = role, classToken = member.classToken,
                isPlayer = member.isPlayer, you = member.isPlayer == true }
        end
        local function tileMember(name, role, classToken)
            local found
            local index
            for index = 1, #members do
                if members[index].name == name then
                    if found ~= nil then
                        return { name = name, role = role, classToken = classToken }
                    end
                    found = members[index]
                end
            end
            if found ~= nil then
                return fromMember(found, role)
            end
            return { name = name, role = role, classToken = classToken }
        end
        local index
        if fields ~= nil then
            party.own = true
            party.listed = true
            if not grouped then
                party.maxSize = fields.x or party.maxSize
            end
            party.kind, party.label, party.note = fields.k, addon.LfgListing.Label(fields.k, fields.p), fields.no
            party.minLevel, party.maxLevel = fields.lo, fields.hi
            party.openRoles = fields.r
            -- What the drawer's Ask in guild types, while slots are open.
            party.guildLine = addon.LfgListing.GuildLine(fields)
            -- The roster as announced, for the drawer's role tiles.
            party.members = {}
            for index = 1, #fields.mb do
                party.members[index] = tileMember(fields.mb[index].n, fields.mb[index].r, fields.mb[index].c)
                -- A slot the player holds: faded, a right-click reopens it.
                if fields.mb[index].h then
                    party.members[index].holding = true
                    party.members[index].ownHold = true
                end
            end
        elseif grouped then
            -- In a party someone else lists: its listing, read-only.
            local listing = lfgJoin.partyListing()
            party.members = {}
            if listing ~= nil then
                party.listed = true
                party.kind, party.label = listing.kind, addon.LfgListing.Label(listing.kind, listing.purpose)
                party.minLevel, party.maxLevel, party.openRoles = listing.minLevel, listing.maxLevel, listing.openRoles
                for index = 1, #(listing.members or {}) do
                    local member = listing.members[index]
                    party.members[index] = tileMember(member.name, member.role, member.classToken)
                    party.members[index].holding = member.holding
                end
            elseif not raid then
                -- An unlisted party (Playing): who's in it and their
                -- roles, as role tiles when they fit one tank, one healer
                -- and three DPS. Its lister may list it.
                for index = 1, #members do
                    party.members[index] = fromMember(members[index], members[index].role)
                end
                party.tileKind = addon.LfgDrawerModel.FitsRoleRow(party.members) and "dungeon" or nil
                party.canList = lfgLister()
            else
                -- An unlisted raid: its lister lists it in the editor, as a
                -- raid (Questing and dungeons are for five).
                party.canList = lfgLister()
            end
        end
        -- Fill the empty slot? What it would be posted as: the party's
        -- purpose (from the board when a guildmate lists it) and, for a
        -- dungeon, the open role.
        if lfgTrigger:SlotOpen() then
            local listing = fields == nil and lfgJoin.partyListing() or nil
            if listing ~= nil then
                party.kind, party.label = listing.kind, addon.LfgListing.Label(listing.kind, listing.purpose)
            end
            party.slotRole = party.kind == "dungeon" and lfgJoin.slot and lfgJoin.slot.role or nil
        end
        return party
    end
    -- Nudges: the group the drawer is nudging about stays until it's
    -- answered or gone from the board; then the first group that fits the
    -- player and LfgNudgePolicy says to nudge now becomes the next.
    -- `relevant` is the board's groups for the current character.
    lfgJoin.pickNudge = function(relevant)
        -- With nothing on the board, there's nothing to nudge about (and
        -- the guild's saved data isn't touched).
        if relevant[1] == nil then
            lfgJoin.nudge = nil
            return
        end
        local facts = {
            fits = true,
            enabled = settings:Get("lfgNudgeOpen") ~= false and settings:Get("lfgButton") == true,
            now = client:Timestamp(),
            combat = comm:IsBusy(),
            instance = client:IsInInstance(),
            party = client:IsInGroup(),
            dnd = settings:Get("dnd") == true,
        }
        local current = lfgJoin.nudge
        -- Joining a party or turning on Do Not Disturb puts a nudge away.
        if current ~= nil and (facts.party or facts.dnd or not facts.enabled) then
            lfgJoin.nudge = nil
            current = nil
        end
        if current ~= nil then
            local index
            for index = 1, #relevant do
                -- Kept while it's still there, unless it's now a partner's
                -- (which never nudges).
                -- (The same party, whoever lists it: the lead may have passed.)
                if (relevant[index].id == current.listing.id
                    or relevant[index].partyId ~= nil and relevant[index].partyId == current.listing.partyId)
                    and relevant[index].scope ~= addon.LfgReach.PARTNER
                then
                    current.listing = relevant[index]
                    return
                end
            end
            lfgJoin.nudge = nil
        end
        local selfKey = rosterController:SelfKey()
        local index
        for index = 1, #relevant do
            local listing = relevant[index]
            facts.own = listing.id == selfKey
            if lfgJoin.nudges:Decide(listing, facts) == addon.LfgNudgePolicy.NOW then
                lfgJoin.nudges:Nudged(listing)
                lfgJoin.nudge = { listing = listing, fresh = true }
                return
            end
        end
    end
    -- Answers a nudge: Ignore ("ignored") or Snooze ("busy") tells its
    -- leader, for their Who might join.
    lfgJoin.replyToNudge = function(listing, reply)
        if reply == "ignored" then
            lfgJoin.nudges:Ignore(listing)
        else
            lfgJoin.nudges:Snooze(client:Timestamp())
        end
        lfgJoin.nudge = nil
        -- To whoever lists the party now, looked up as it's sent: the lead
        -- may have passed since it was nudged. The reply names the listing
        -- instance that was nudged, which a takeover keeps.
        local current = lfgBoard:Current(listing, client:Timestamp() or 0)
        comm:WhisperLfg(addon.LfgProtocol.Reply(reply, listing.instance), current and current.sender or listing.sender)
        lfgRefresh()
    end
    -- Redraws the button (count, glow, drawer) and the board. New groups for
    -- the player get a chat line when they asked for one.
    lfgRefresh = function()
        lfgJoin.settleMyRole()
        if lfgPage ~= nil then
            lfgPage:Refresh()
        end
        -- With nothing heard, there's nothing to sort (and the guild's saved
        -- data isn't touched).
        local groups = { relevant = {}, alts = {}, other = {} }
        if lfgBoard:Listings(client:Timestamp())[1] ~= nil then
            local current, alts = lfgCharacters()
            groups = lfgBoard:Groups(client:Timestamp(), current, alts)
        end
        lfgJoin.pickNudge(groups.relevant)
        local view = lfgDrawer:Update({
            groups = groups,
            nudge = lfgJoin.nudge and lfgJoin.nudge.listing or nil,
            party = lfgJoin.standInSlot and addon.LfgStandIns.Party() or lfgParty(),
            combat = comm:IsBusy(),
            instance = client:IsInInstance(),
            dnd = settings:Get("dnd") == true,
            ask = lfgTrigger:Asking(),
            gate = lfgTrigger:Gating(),
            slotOpen = lfgTrigger:SlotOpen() or lfgJoin.standInSlot,
            requests = lfgJoin.sweep(),
            requestOf = function(id)
                return lfgBoard:Request(id, client:Timestamp())
            end,
            -- Start a group's line: the player's level and zone.
            player = { level = client:GetPlayerLevel(), zone = (client:GetZone() or {}).name },
            check = lfgJoin.check(),
            swap = lfgJoin.swapFacts(),
            runChoice = lfgJoin.runFacts(),
            invite = lfgJoin.inviteFacts(),
            arrival = lfgJoin.arrivalFacts(),
            available = lfgJoin.availableStrip(),
            availableCheck = lfgJoin.availableCheck(),
            -- A group's star: starred friends in it (Top 5 or pinned).
            isFriend = function(name)
                local key = keyOfSender(name)
                return key ~= nil and addon.GroupFriends.IsStarred(lfgFriendTier(key))
            end,
            headings = lfgJoin.linked(),
            tagOf = lfgJoin.guildTag,
        })
        if lfgButton ~= nil then
            lfgButton:Update(view)
            -- A new nudge opens the drawer on its card (leaving Show
            -- Nearby), with a sound when wanted. While a question of the
            -- leader's holds the drawer, it waits.
            if lfgJoin.nudge ~= nil and lfgJoin.nudge.fresh and view.top ~= nil
                and view.top.kind == addon.LfgDrawerModel.NUDGE
            then
                lfgJoin.nudge.fresh = false
                if lfgButton:IsShowing() then
                    lfgButton:ShowNudge()
                    if settings:Get("lfgNudgeSound") ~= false then
                        client:PlayNudgeSound()
                    end
                end
            end
        end
        -- What the player is available for comes first, muted or not.
        local told = lfgJoin.nudgeAvailable()
        local index
        for index = 1, #view.fresh do
            local listing = view.fresh[index]
            local key = lfgJoin.toldKey(listing)
            if told[key] then
                -- Told already, when it was heard.
                told[key] = nil
            elseif settings:Get("lfgChatLine") == true then
                rosterController:Print("New group for you on the Guild LFG Board: " ..
                    addon.LfgListing.Label(listing.kind, listing.purpose) .. " (" .. listing.leader .. "). Type " ..
                    addon.Identity.slashCommand .. " lfg to see it.")
            end
        end
    end
    -- Start a group (or Edit) saved: the listing starts or changes, and the
    -- guild hears it now. Questing is in the zone's level range.
    local function saveListing(purpose, note, shared)
        -- A run from the editor's choice (WoW Forever): its range and the
        -- highest dungeon it covers, for the runner's level.
        if type(purpose) == "table" and purpose.kind == "run" and purpose.range == nil then
            local built, why = addon.LfgRun.Purpose(clientProfile.id, client:GetPlayerLevel(), purpose.choice,
                lfgJoin.dungeonCatalog())
            if built == nil then
                return false, why
            end
            purpose = built
        end
        -- The chosen zone's game range (`game`), else the party's levels.
        if type(purpose) == "table" and purpose.kind == "questing" then
            local levels = lfgZoneLevels(purpose.game or false)
            purpose.game = nil
            purpose.minLevel = levels and levels.minLevel or nil
            purpose.maxLevel = levels and levels.maxLevel or nil
        end
        -- Only the party's leader lists it, or its contact when the leader
        -- isn't in the guild.
        local inGroup = client:IsInGroup()
        if not lfgLister() then
            return false, "only your party's leader can list it"
        end
        if type(purpose) == "table" and purpose.kind ~= "raid" and #lfgMembers() > addon.LfgListing.PARTY_SIZE then
            return false, "a group of more than five can only be listed as a raid"
        end
        local saved, reason
        if lfgListing:IsActive() then
            saved, reason = lfgListing:Update(purpose, note)
            lfgJoin.syncHolds()
        else
            saved, reason = lfgListing:Start(purpose, note, client:Timestamp() or 0, inGroup, nil, nil,
                rosterController:SelfKey())
        end
        if not saved then
            return false, reason
        end
        -- The Share with partners tick, where it showed.
        if shared ~= nil then
            lfgListing:SetShared(shared)
        end
        -- The party as last seen keeps its members, with the roles as
        -- they're listed now (the game's may have changed since), for
        -- whoever leaves next.
        local listed = {}
        local members = lfgMembers()
        local index
        for index = 1, #members do
            listed[members[index].key] = members[index].role
        end
        for index = 1, #(lfgJoin.before or {}) do
            local member = lfgJoin.before[index]
            if listed[member.key] ~= nil then
                member.role = listed[member.key]
            end
        end
        lfgTrigger:Answered()
        announceListing()
        if not lfgHeartbeat then
            lfgHeartbeat = client:After(addon.LfgProtocol.HEARTBEAT_SECONDS, lfgTick)
        end
        lfgRefresh()
        return true
    end
    -- A board listing's purpose, as the listing keeps it, for taking over
    -- the party's listing from the leader before.
    local function purposeOf(listing)
        if listing.kind == "dungeon" then
            -- The dungeon's id came with the listing, else it's the
            -- catalog's by exact name, else the purpose stays name-only.
            local id = listing.dungeonId
            if id == nil then
                local found = addon.DungeonCatalog.For(clientProfile.id, client:GetDungeonList()):Named(listing.purpose)
                id = found and found.id or nil
            end
            return { kind = "dungeon", dungeon = {
                id = id, name = listing.purpose, minLevel = listing.minLevel, maxLevel = listing.maxLevel,
            } }
        elseif listing.kind == "questing" then
            return { kind = "questing", zone = listing.purpose, minLevel = listing.minLevel,
                maxLevel = listing.maxLevel }
        elseif listing.kind == "other" then
            return { kind = "other", text = listing.purpose }
        elseif listing.kind == "run" then
            return { kind = "run", range = listing.runRange, text = listing.purpose, minLevel = listing.minLevel,
                maxLevel = listing.maxLevel }
        end
        return { kind = "raid" }
    end
    -- Takes a listing over exactly (LfgListing's TakeOver): `listing` is a
    -- board listing, or a hand-off as one (LfgLeadHandoff's Listing). The
    -- party keeps its ID, whether it's shared with partners, which listing
    -- it is and when it was listed; a run keeps its chosen dungeon, and the
    -- slots held for players logging over stay held. True when listed.
    lfgJoin.takeOver = function(listing, now, selfKey)
        -- A board listing shows the slots held for players logging over as
        -- members marked holding.
        local slots = listing.heldSlots
        if slots == nil then
            slots = {}
            local index
            for index = 1, #(listing.members or {}) do
                local member = listing.members[index]
                if member.holding then
                    table.insert(slots, { name = member.name, role = member.role, classToken = member.classToken,
                        level = member.level })
                end
            end
        end
        local state = { partyId = listing.partyId, purpose = purposeOf(listing), note = listing.note,
            shared = listing.shared, guessed = listing.guessed, startedAt = listing.listedAt,
            instance = listing.instance, heldSlots = slots, openRole = listing.openRole,
            runAnswered = listing.runAnswered }
        if listing.kind == "run" and listing.runChosen ~= nil then
            local catalog = addon.DungeonCatalog.For(clientProfile.id, client:GetDungeonList())
            state.runChosen = addon.LfgRun.Covered(listing.runRange, catalog, listing.runChosen)
        end
        return lfgListing:TakeOver(state, now, selfKey)
    end
    -- The party's listing on the board, for a takeover that doesn't know who
    -- led before: by the party ID a hand-off named, else the listing whose
    -- lister is in the player's party with the same members.
    lfgJoin.partyEntry = function(now)
        if not client:IsInGroup() then
            return nil
        end
        local names, others = {}, {}
        local members = lfgMembers()
        local index
        for index = 1, #members do
            table.insert(names, members[index].name)
            if not members[index].isPlayer then
                table.insert(others, members[index].name)
            end
        end
        local pending = lfgJoin.pendingLead
        return addon.LfgLeadHandoff.FindParty(lfgBoard:Listings(now), { partyId = pending and pending.listing.partyId,
            names = names, others = others })
    end
    -- A hand-off that came before the trigger knew the player leads (kept
    -- LEAD_HANDOFF_SECONDS), as a board listing, or nil.
    lfgJoin.heldHandoff = function(now)
        local pending = lfgJoin.pendingLead
        if pending ~= nil and now - pending.at > addon.LfgLeadHandoff.LEAD_HANDOFF_SECONDS then
            lfgJoin.pendingLead = nil
            pending = nil
        end
        return pending and pending.listing or nil
    end
    -- A listing was heard from `sender` (their key `senderKey`): the party's
    -- current leader listing the party this player listed (or handed on, or
    -- is the contact for) under its ID. The player withdraws, so there's one
    -- card. An older add-on's listing names no party ID: the party's leader
    -- listing it while a hand-off is under way counts.
    lfgJoin.heardListing = function(message, senderKey, sender, now)
        if not lfgListing:IsActive() or message.ct == true or senderKey == rosterController:SelfKey() then
            return
        end
        local partyId = lfgListing:PartyId()
        local mine = message.pi ~= nil and message.pi == partyId
        local pending = lfgJoin.leadHandoff:Pending()
        if not mine and message.pi == nil and pending ~= nil then
            local leader = lfgMembers()[1]
            mine = leader ~= nil and leader.isLeader == true and not leader.isPlayer and lfgKeyOf(leader) == senderKey
        end
        -- The party's leader keeps its listing; one still the player's after
        -- the lead went on (handed on, kept as contact, or the change
        -- missed) is withdrawn.
        if not mine or not client:IsInGroup() or client:IsGroupLeader() then
            return
        end
        lfgJoin.leadHandoff:Heard(partyId, senderKey, sender, now)
        lfgTrigger:Release(true)
        lfgJoin.endListing()
    end
    -- An lfg-lead came from `sender` (their key `senderKey`): the old leader
    -- passes the party's listing. It's taken over only from a member of the
    -- player's own party, while the player leads it; one that comes before
    -- the add-on sees the lead change waits for it.
    lfgJoin.onLead = function(message, senderKey)
        local state = addon.LfgLeadHandoff.State(message)
        if state == nil or not client:IsInGroup() then
            return
        end
        local fromParty = false
        local members = lfgMembers()
        local index
        for index = 1, #members do
            if not members[index].isPlayer and lfgKeyOf(members[index]) == senderKey then
                fromParty = true
            end
        end
        local leading = client:IsGroupLeader()
        local ok = addon.LfgLeadHandoff.Accept({ fromParty = fromParty, leading = leading,
            listedAs = lfgListing:PartyId(), partyId = state.partyId })
        if not ok and fromParty and leading and lfgListing:PartyId() == state.partyId then
            -- The roster update got here first and inferred the takeover:
            -- the hand-off only fills in what that couldn't know.
            if lfgListing:Restore(state) then
                announceListing()
            end
            return
        end
        if not ok and not (fromParty and not leading and not lfgListing:IsActive()) then
            return
        end
        lfgJoin.pendingLead = { listing = addon.LfgLeadHandoff.Listing(state), at = client:Timestamp() or 0 }
        if ok then
            lfgOnParty()
        end
    end
    -- The dungeon the player is in, from the dungeon list, or nil; and
    -- where it was read: "instance" (the best guess: the instance's name,
    -- in a party instance) or "zone" (the fallback: inside any instance,
    -- the zone's name, for a client that names or types it otherwise).
    local function lfgCurrentDungeon()
        local catalog = addon.DungeonCatalog.For(clientProfile.id, client:GetDungeonList())
        local name = client:GetDungeonInstanceName()
        local dungeon, source = name and catalog:Named(name), "instance"
        if dungeon == nil and client:IsInInstance() then
            local zone = client:GetZone()
            dungeon, source = zone and catalog:Named(zone.name), "zone"
        end
        if not dungeon then
            return nil
        end
        return { id = dungeon.id, name = dungeon.name, minLevel = dungeon.minLevel, maxLevel = dungeon.maxLevel },
            source
    end
    lfgJoin.currentDungeon = lfgCurrentDungeon
    -- A best guess at the party's purpose: its dungeon, else questing here.
    local function lfgGuess()
        local zone = client:GetZone()
        return addon.LfgListing.Guess(lfgCurrentDungeon(), zone and zone.name, lfgZoneLevels())
    end
    -- Entering a dungeon makes a guessed purpose that dungeon, and ends a
    -- run that covers it.
    lfgOnZone = function(again)
        local dungeon = lfgCurrentDungeon()
        if lfgJoin.runEntered(dungeon) then
            lfgRefresh()
            return
        end
        -- Listed for a run and inside an instance not known yet: the
        -- client may not have named it so soon, so look once more.
        local purpose = lfgListing:IsActive() and lfgListing:Purpose() or nil
        if not again and dungeon == nil and purpose ~= nil and purpose.kind == "run" and client:IsInInstance() then
            client:After(LFG_HAND_OFF_SECONDS, function()
                lfgOnZone(true)
            end)
        end
        if lfgListing:IsActive() and lfgListing:EnteredDungeon(dungeon) then
            announceListing()
        end
        lfgRefresh()
    end
    -- Playing: the party the player leads, unlisted, with a guildmate in it,
    -- shows on guildmates' boards (unless Show my party on the guild's board
    -- is off): announced when it changes and every HEARTBEAT_SECONDS while
    -- it lasts, and ended once it doesn't. A listing replaces it.
    lfgJoin.sharePlaying = function()
        local members = {}
        local share = settings:Get("lfgShareParty") ~= false and client:IsInGroup() and client:IsGroupLeader()
            and not lfgListing:IsActive()
        local guildmate = false
        if share then
            members = lfgMembers()
            local index
            for index = 1, #members do
                if not members[index].isPlayer and members[index].inGuild then
                    guildmate = true
                end
            end
        end
        if share and guildmate then
            local dungeon = lfgCurrentDungeon()
            local zone = client:GetZone()
            local place = dungeon and dungeon.name or (zone and zone.name) or nil
            if place ~= nil and addon.LfgProtocol.Length(place) > addon.LfgProtocol.TEXT_LETTERS then
                place = nil
            end
            sendLfg(addon.LfgProtocol.Party(members, place))
            lfgJoin.playingSent = true
            if not lfgJoin.playingTimer then
                lfgJoin.playingTimer = client:After(addon.LfgProtocol.HEARTBEAT_SECONDS, function()
                    lfgJoin.playingTimer = false
                    lfgJoin.sharePlaying()
                end)
            end
        elseif lfgJoin.playingSent then
            lfgJoin.playingSent = false
            -- A listing that took over says so itself.
            if not lfgListing:IsActive() then
                sendLfg(addon.LfgProtocol.End())
            end
        end
    end
    -- The party changed: LfgTrigger says what that means for the listing
    -- (ask, take over, hand off, end, become a raid's), and a live listing
    -- is announced with the party as it is now.
    lfgOnParty = function()
        local now = client:Timestamp() or 0
        local inGroup = client:IsInGroup()
        -- Joined a party: no longer available.
        if lfgJoin.available:IsActive() and addon.LfgAvailability.Ends({ grouped = inGroup }) then
            lfgJoin.endAvailable()
        end
        -- Out of the group: nothing to swap, unless the leader's Kick just
        -- emptied a party of two and Invite is still to come.
        local prompt = lfgJoin.swap:Prompt() or {}
        if not inGroup and not prompt.standIn and not lfgJoin.swap:Pending() then
            lfgJoin.swap:Forget()
        end
        local leaderKey
        local size, guildmates, outsiders = 0, 0, 0
        local guildLed = true
        local selfKey = rosterController:SelfKey()
        local present = {}
        if inGroup then
            local members = lfgMembers()
            if members[1] ~= nil and members[1].isLeader then
                leaderKey = lfgKeyOf(members[1])
                guildLed = members[1].isPlayer == true
                    or (members[1].inGuild == true and members[1].online ~= false)
            end
            size = #members
            local index
            for index = 1, #members do
                local member = members[index]
                if not member.isPlayer and member.inGuild then
                    guildmates = guildmates + 1
                elseif not member.isPlayer then
                    outsiders = outsiders + 1
                end
                if member.isPlayer then
                    table.insert(present, selfKey)
                elseif member.inGuild and member.online ~= false then
                    table.insert(present, lfgKeyOf(member))
                end
            end
            table.sort(present, function(a, b)
                return tostring(a) < tostring(b)
            end)
        end
        -- Chosen roles go with their members (all of them with the party).
        local still = {}
        local current = inGroup and lfgMembers() or {}
        local memberIndex
        for memberIndex = 1, #current do
            still[current[memberIndex].key] = true
        end
        local chosenKey
        for chosenKey in pairs(lfgJoin.roleChoices) do
            if not still[chosenKey] then
                lfgJoin.roleChoices[chosenKey] = nil
            end
        end
        if not inGroup then
            lfgJoin.myRole = nil
        end
        local actions = lfgTrigger:Observe({
            inGroup = inGroup,
            isLeader = inGroup and client:IsGroupLeader(),
            isRaid = inGroup and client:IsInRaid(),
            leaderKey = leaderKey,
            listed = lfgListing:IsActive(),
            listingOf = function(key)
                return lfgListingOf(key, now)
            end,
            partyListing = function()
                return lfgJoin.partyEntry(now)
            end,
            handoff = lfgJoin.heldHandoff(now),
            size = size,
            guildmates = guildmates,
            outsiders = outsiders,
            guildLed = guildLed,
            selfKey = selfKey,
            present = present,
            hidden = settings:Get("lfgButton") ~= true,
            autoList = settings:Get("lfgAutoList") == true,
            canGuess = inGroup and lfgGuess() ~= nil,
        }, now)
        local index
        for index = 1, #actions do
            local action = actions[index]
            if action.action == addon.LfgTrigger.ASK or action.action == addon.LfgTrigger.GATE then
                if lfgButton ~= nil and lfgButton:IsShowing() then
                    lfgRefresh()
                    lfgButton:OpenDrawer()
                end
            elseif action.action == addon.LfgTrigger.AUTO_LIST then
                -- Auto-list is on: listed for what it looks like it's for.
                local purpose = lfgGuess()
                if purpose ~= nil then
                    lfgListing:Start(purpose, nil, now, true, true, nil, selfKey)
                end
            elseif action.action == addon.LfgTrigger.REMIND then
                rosterController:Print("Your party wasn't listed on the Guild LFG Board: your LFG button is " ..
                    "hidden. Type " .. addon.Identity.slashCommand .. " lfg to list it.")
            elseif action.action == addon.LfgTrigger.TAKE_OVER then
                -- Exactly as it was: the party's ID, whether it's shared with
                -- partners, which listing it is, when it was listed, the
                -- run's chosen dungeon and the slots held.
                lfgJoin.takeOver(action.listing, now, selfKey)
                -- Never more open than the old listing showed: a party that
                -- shrank (a finished run, say) stays as it was listed until
                -- someone says Yes to filling the slot.
                local members, held = lfgMembers(), {}
                -- (Slots held for players logging over aren't party members.)
                local shown = {}
                local shownIndex
                for shownIndex = 1, #(action.listing.members or {}) do
                    if not action.listing.members[shownIndex].holding then
                        table.insert(shown, action.listing.members[shownIndex])
                    end
                end
                if action.listing.kind ~= "raid" and #shown > #members then
                    -- Who's still here keeps their isPlayer (a contact's
                    -- listing says so); whoever left has none. Whoever
                    -- leads now goes first, so the board names them as
                    -- the leader even when the old one stayed.
                    local isPlayer = {}
                    local index
                    for index = 1, #members do
                        isPlayer[members[index].name] = members[index].isPlayer
                    end
                    for index = 1, #shown do
                        local member = shown[index]
                        -- A member shown bare is from the old lister's realm,
                        -- which may not be this player's: keep it named.
                        local entry = { name = member.name, classToken = member.classToken,
                            level = member.level, role = member.role, isPlayer = isPlayer[member.name],
                            realm = member.realm or string.match(action.listing.id or "", "%-([^%-]+)$") }
                        table.insert(held, members[1] ~= nil and member.name == members[1].name and 1
                            or #held + 1, entry)
                    end
                    lfgListing:Hold(held)
                    -- The slot asked about next is one this listing showed.
                    lfgJoin.taken = held
                end
            elseif action.action == addon.LfgTrigger.RAID then
                lfgListing:Update({ kind = "raid" }, lfgListing:Note())
            elseif action.action == addon.LfgTrigger.CLAIM then
                lfgClaim()
            elseif action.action == addon.LfgTrigger.END then
                endListing(not inGroup)
            elseif action.action == addon.LfgTrigger.SLOT_OPEN or action.action == addon.LfgTrigger.SLOT_REMIND then
                -- The listing stays as the party was until someone says Yes
                -- to posting the slot; nothing is posted on a timer.
                -- Taken over, the open role is one the old listing showed,
                -- even when nobody left just now (the lead was passed).
                lfgJoin.slot = { role = lfgJoin.leftRole(lfgJoin.taken or lfgJoin.before, lfgMembers()) }
                lfgListing:Hold(lfgJoin.before)
                if action.action == addon.LfgTrigger.SLOT_REMIND then
                    rosterController:Print("Someone left your party. Type " .. addon.Identity.slashCommand ..
                        " lfg to fill the empty slot on the Guild LFG Board.")
                end
            elseif action.action == addon.LfgTrigger.HAND_OFF then
                -- The new leader is handed the listing and lists it under
                -- the same party ID; this one withdraws once that's heard, or
                -- stays on as contact until it is.
                lfgJoin.startLeadHandoff()
            end
        end
        lfgJoin.taken = nil
        -- A hand-off is taken (or not wanted) by now.
        if lfgListing:IsActive() then
            lfgJoin.pendingLead = nil
        end
        -- A hand-off kept for later belongs to the party it came for: leaving
        -- it drops the snapshot, so a group led next never takes it up.
        if not inGroup then
            lfgJoin.pendingLead = nil
        end
        -- Leading again: nothing is handed on.
        if inGroup and client:IsGroupLeader() and lfgJoin.leadHandoff:Pending() ~= nil then
            lfgJoin.leadHandoff:Cancel()
            lfgTrigger:Release()
        end
        if lfgListing:IsActive() and lfgLister() then
            -- Grown past five (a raid that filled up): only a raid listing
            -- can say so.
            local purpose = lfgListing:Purpose()
            if purpose.kind ~= "raid" and size > addon.LfgListing.PARTY_SIZE then
                lfgListing:Update({ kind = "raid" }, lfgListing:Note())
            end
            announceListing()
            if not lfgHeartbeat then
                lfgHeartbeat = client:After(addon.LfgProtocol.HEARTBEAT_SECONDS, lfgTick)
            end
        end
        lfgJoin.before = inGroup and lfgMembers() or {}
        lfgJoin.sharePlaying()
        lfgRefresh()
    end
    -- The role of whoever left (in `before`, not in `after`; by key, or by
    -- name for a listing's members, who have none): the one the party's
    -- slotting gave them (the game's, the leader's, or their class's); else
    -- DPS, the best guess.
    lfgJoin.leftRole = function(before, after)
        local still = {}
        local index
        for index = 1, #after do
            still[after[index].key or after[index].name] = true
            still[after[index].name or after[index].key] = true
        end
        for index = 1, #before do
            local member = before[index]
            if not still[member.key or member.name] then
                return member.role or "dps"
            end
        end
        return "dps"
    end
    -- The open slot goes on the board: the lister announces the party as it
    -- is now. Never with the button hidden.
    lfgJoin.postSlot = function()
        if lfgListing:IsActive() and lfgLister() and settings:Get("lfgButton") == true then
            lfgListing:Post(lfgJoin.slot and lfgJoin.slot.role or nil)
            announceListing()
        end
    end
    -- The player answered "fill the empty slot?": the party's other
    -- guildmates hear it (and stop being asked); Yes posts it.
    lfgJoin.fillSlot = function(yes)
        -- The stand-in's answer goes nowhere.
        if lfgJoin.standInSlot then
            lfgJoin.standInSlot = false
            rosterController:Print("Stand-in slot answered " .. (yes and "Yes" or "No") .. "; nothing was sent.")
        elseif lfgTrigger:SlotAnswered(yes) then
            comm:BroadcastLfg(addon.LfgProtocol.Slot(yes))
            if yes then
                lfgJoin.postSlot()
            end
        end
        lfgRefresh()
    end
    -- The player claims contact for their party, led from outside the
    -- guild, and tells its guildmates (they stop being asked).
    lfgClaim = function()
        lfgTrigger:Claim(rosterController:SelfKey())
        local leader = lfgMembers()[1]
        if client:IsInGroup() and leader ~= nil and leader.isPlayer == false then
            -- Through the listings' sender, so linked guilds hear it too.
            sendLfg(addon.LfgProtocol.Contact(leader.fullName or leader.name))
        end
        lfgRefresh()
    end
    -- A guildmate logged off: their listing comes off the board, kept so a
    -- guildmate in their party can take it over, and the party is looked
    -- at again.
    lfgOnOffline = function(name)
        local key = keyOfSender(name)
        if key ~= nil and lfgBoard:Get(key, client:Timestamp()) ~= nil then
            lfgBoard:OnEnd(key, true)
        end
        -- Logged off: no longer available.
        lfgJoin.heardAvailable:OnEnd(key)
        if client:IsInGroup() then
            lfgOnParty()
        else
            lfgRefresh()
        end
    end
    lfgJoin.announce = function()
        if lfgListing:IsActive() and lfgLister() then
            announceListing()
        end
    end
    -- Of a dungeon listing's open roles, those the current character plays.
    lfgJoin.askRoles = function(listing)
        local current = lfgCharacters()
        local playable = {}
        local index
        for index = 1, #(current.roles or {}) do
            playable[current.roles[index]] = true
        end
        local roles = {}
        for index = 1, #(listing.openRoles or {}) do
            if playable[listing.openRoles[index]] then
                table.insert(roles, listing.openRoles[index])
            end
        end
        return roles
    end
    -- The dungeons the current character may name asking to join an open
    -- run (LfgRun.AskChoices); none for anything else.
    lfgJoin.askDungeons = function(listing)
        return addon.LfgRun.AskChoices(listing, lfgJoin.dungeonCatalog(), client:GetPlayerLevel())
    end
    -- An asker's pick `id`, kept while the player's listing is an open run
    -- that covers it; nil otherwise.
    lfgJoin.askedRunDungeon = function(id)
        local purpose = lfgListing:IsActive() and lfgListing:Purpose() or nil
        if id == nil or purpose == nil or purpose.kind ~= "run" or lfgListing:RunChosen() ~= nil then
            return nil
        end
        local dungeon = addon.LfgRun.Covered(purpose.range, lfgJoin.dungeonCatalog(), id)
        return dungeon and dungeon.id or nil
    end
    -- Asks to join `listing` as the current character, whispered to its
    -- leader; for an open run, naming `dungeon` (an id) when given.
    lfgJoin.ask = function(listing, role, dungeon)
        -- A pick from a menu left open while the run changed (a new range,
        -- or a dungeon chosen): asked again on the run as it is now.
        if dungeon ~= nil then
            local current = lfgBoard:Get(listing.id, client:Timestamp() or 0)
            local still = false
            local choices = current ~= nil and lfgJoin.askDungeons(current) or {}
            local index
            for index = 1, #choices do
                still = still or choices[index].id == dungeon
            end
            if not still then
                rosterController:Print(listing.leader .. "'s run changed; choose again.")
                lfgRefresh()
                return
            end
        end
        -- A stand-in's leader isn't real: the request stays pending here.
        if addon.LfgStandIns.IsStandIn(listing.id) then
            lfgBoard:Ask(listing.id, role, client:Timestamp() or 0)
            local picked = dungeon and lfgJoin.dungeonCatalog():Get(dungeon) or nil
            rosterController:Print("Asked the stand-in " .. listing.leader .. (picked and (" for " .. picked.name)
                or "") .. "; nothing was sent.")
            lfgRefresh()
            return
        end
        -- Our guild's name, so a linked or partner guild's leader takes it.
        local guild = client:GetGuildIdentity()
        local message = addon.LfgProtocol.Ask(role, client:GetPlayerLevel(), client:GetPlayerClass(),
            guild and guild.name or nil, dungeon)
        if comm:WhisperLfg(message, listing.sender) then
            lfgBoard:Ask(listing.id, role, client:Timestamp() or 0, dungeon)
        else
            rosterController:Print("Couldn't ask to join " .. listing.leader .. "'s group. Try whispering them.")
        end
        lfgRefresh()
    end
    -- The old leader answered a stray ask "moved": the party's lister now is
    -- `message.to`. The pending request goes on with them, and the ask is
    -- sent to them (the Ask button stays pending meanwhile).
    lfgJoin.onMoved = function(message, senderKey)
        local toKey = keyOfSender(message.to)
        if toKey == nil or toKey == rosterController:SelfKey() then
            return
        end
        local request = lfgBoard:OnMoved(senderKey, toKey)
        if request == nil then
            return
        end
        local guild = client:GetGuildIdentity()
        comm:WhisperLfg(addon.LfgProtocol.Ask(request.role, client:GetPlayerLevel(), client:GetPlayerClass(),
            guild and guild.name or nil, request.dungeon), message.to)
    end
    -- The leader's answers: Invite sends the game's party invite (the
    -- add-on never invites by itself) and tells the asker; Decline tells
    -- them no.
    lfgJoin.answer = function(request, answer)
        if type(request) ~= "table" or lfgJoin.requests:Remove(request.key) == nil then
            return
        end
        if request.standIn then
            rosterController:Print("Stand-in request " .. answer .. "; nothing was sent.")
        else
            comm:WhisperLfg(addon.LfgProtocol.Answer(answer), request.sender)
        end
        lfgRefresh()
    end
    lfgJoin.invite = function(request)
        if type(request) == "table" and not request.standIn and lfgJoin.requests:Get(request.key) ~= nil
            and not client:InviteToParty(request.sender)
        then
            -- The request stays, to try again.
            rosterController:Print("Couldn't invite " .. tostring(request.name) .. ". Try inviting them yourself.")
            return
        end
        -- A run's passenger keeps their pick, for the runner's choice.
        if type(request) == "table" and request.dungeon ~= nil then
            lfgJoin.runPicks[request.key] = request.dungeon
        end
        lfgJoin.answer(request, "invited")
    end
    -- The runner's "choose a dungeon?" for the drawer, or nil: listed for
    -- a run not yet chosen or kept open, with a passenger in the party
    -- (or /agfdev lfgtest's stand-in one). { text, choices } as LfgRun's
    -- AskText and Choices give them.
    lfgJoin.runFacts = function()
        local catalog = lfgJoin.dungeonCatalog()
        local standIn = lfgJoin.standInRun
        if standIn ~= nil then
            return { text = addon.LfgRun.AskText(standIn.passengers, catalog),
                choices = addon.LfgRun.Choices(standIn.range, catalog, standIn.passengers), standIn = true }
        end
        -- Only a run's lister reads the party (and so the guild's data).
        if not lfgListing:IsActive() or lfgListing:Purpose().kind ~= "run" or not lfgLister() then
            return nil
        end
        local members = lfgMembers()
        if not addon.LfgRun.ShouldAsk(lfgListing:Purpose(), lfgListing:RunAnswered(), #members) then
            return nil
        end
        local passengers = {}
        local range = lfgListing:Purpose().range
        local index
        for index = 1, #members do
            local member = members[index]
            if not member.isPlayer then
                -- A pick the run no longer covers (its range was edited)
                -- isn't theirs for this run.
                local pick = lfgJoin.runPicks[lfgKeyOf(member)]
                if pick ~= nil and addon.LfgRun.Covered(range, catalog, pick) == nil then
                    pick = nil
                end
                table.insert(passengers, { name = member.name, level = member.level, pick = pick })
            end
        end
        return { text = addon.LfgRun.AskText(passengers, catalog),
            choices = addon.LfgRun.Choices(range, catalog, passengers) }
    end
    -- The runner chose `dungeon` (a catalog dungeon) for their run, or kept
    -- it open to any (nil): the board hears it now.
    lfgJoin.chooseRun = function(dungeon)
        if lfgJoin.standInRun ~= nil then
            lfgJoin.standInRun = nil
            rosterController:Print("Stand-in run: " .. (dungeon and ("you chose " .. dungeon.name)
                or addon.LfgRun.STILL_OPEN) .. "; nothing was changed.")
            lfgRefresh()
            return
        end
        local chosen = dungeon and addon.LfgRun.Covered(lfgListing:IsActive() and lfgListing:Purpose().range or nil,
            lfgJoin.dungeonCatalog(), dungeon.id) or nil
        if dungeon ~= nil and chosen == nil then
            return
        end
        if lfgListing:ChooseRun(chosen) then
            announceListing()
        end
        lfgRefresh()
    end
    -- Entering a dungeon: a run that covers it ends (open to any, that
    -- dungeon counted as chosen), and can be listed again at once.
    lfgJoin.runEntered = function(dungeon)
        local purpose = lfgListing:IsActive() and lfgListing:Purpose() or nil
        if purpose == nil or purpose.kind ~= "run" or not lfgLister() or dungeon == nil then
            return false
        end
        local entered = addon.LfgRun.Entered(purpose.range, lfgJoin.dungeonCatalog(), dungeon.id)
        if entered == nil then
            return false
        end
        lfgListing:ChooseRun(entered)
        endListing()
        rosterController:Print("Your run is off the Guild LFG Board: you entered " .. entered.name ..
            ". Type " .. addon.Identity.slashCommand .. " lfg to list the next one.")
        return true
    end
    lfgJoin.decline = function(request)
        lfgJoin.answer(request, "declined")
    end
    -- Tidies the requests and returns those left: ones unanswered for two
    -- minutes are expired, and once a role (or the whole party) fills, the
    -- ones it no longer has room for are declined with "role filled".
    lfgJoin.sweep = function()
        local requests = lfgJoin.requests
        if requests:List()[1] == nil then
            return {}
        end
        local function tell(dropped, answer)
            local index
            for index = 1, #dropped do
                if not dropped[index].standIn then
                    comm:WhisperLfg(addon.LfgProtocol.Answer(answer), dropped[index].sender)
                end
            end
        end
        tell(requests:Expire(client:Timestamp()), "expired")
        local fields = lfgListing:Announcement(lfgMembers())
        if fields ~= nil then
            tell(requests:Filled(fields.k == "dungeon" and fields.r or nil, fields.s >= fields.x), "roleFilled")
        end
        return requests:List()
    end
    -- Dev build only: every look of the board without five people online.
    -- Stand-in listings go on this player's board alone, and a stand-in slot
    -- question and Ask to join request show on the button; nothing about
    -- them is ever sent.
    if addon.Identity.isDev then
        router:Register("lfgtest", "fill the Guild LFG Board with stand-in listings and available guildmates," ..
            " and show a stand-in slot question, Swap prompt, run's \"choose a dungeon?\" (WoW Forever)," ..
            " invite, held slot's \"is here \226\128\148 Invite?\", Ask to join request and, while you're available," ..
            " its \"still available?\" check; nothing is sent", function()
            local now = client:Timestamp() or 0
            local current, alts = lfgCharacters()
            local listings, why = addon.LfgStandIns.Listings({ level = current.level, alt = alts[1], alts = alts,
                dungeons = addon.DungeonCatalog.For(clientProfile.id, client:GetDungeonList()),
                runs = addon.LfgRun.Offered(clientProfile.id) })
            local index
            for index = 1, #listings do
                lfgBoard:OnListing(listings[index].message, listings[index].key, listings[index].sender, now)
            end
            lfgJoin.standInSlot = true
            lfgJoin.standInCandidates = true
            lfgJoin.requests:Add(addon.LfgStandIns.Request(), now)
            -- Guildmates who say they're available; and, while the player
            -- is, "still available?" now rather than in an hour.
            -- Listed for a dungeon: one more who named it, for Up for.
            local fields = lfgListing:IsActive() and lfgListing:Announcement(lfgMembers()) or nil
            local listed = fields ~= nil and fields.k == "dungeon" and lfgJoin.dungeonCatalog():Named(fields.p) or nil
            local available = addon.LfgStandIns.Availabilities(current.level, lfgJoin.dungeonCatalog(),
                listed and listed.id or nil)
            for index = 1, #available do
                lfgJoin.heardAvailable:OnPost(available[index].message, available[index].key, available[index].sender,
                    nil, now)
            end
            if lfgJoin.available:IsActive() then
                lfgJoin.availableState().checking = true
            end
            -- A stand-in Swap prompt: never kicks or invites anyone.
            lfgJoin.swap:StandIn({ key = addon.LfgStandIns.PREFIX .. "old", name = "Tankard" },
                { key = addon.LfgStandIns.PREFIX .. "new", name = "Tankardalt" })
            -- Where runs are offered, a stand-in run's "choose a dungeon?",
            -- after the Swap prompt: choosing changes nothing.
            if addon.LfgRun.Offered(clientProfile.id) then
                lfgJoin.standInRun = addon.LfgStandIns.RunPrompt(current.level, lfgJoin.dungeonCatalog())
            end
            -- A stand-in leader's AGF invite for this character: answering
            -- it tells nobody.
            local fullName = client:GetPlayerFullName()
            local inviteMessage, inviterKey, inviter = addon.LfgStandIns.Invite(current.level,
                lfgJoin.dungeonCatalog(), fullName and string.match(fullName, "^[^%-]+") or "you",
                current.roles and current.roles[1] or nil)
            lfgJoin.invites:OnInvite(inviteMessage, inviterKey, inviter .. "-StandIn", inviter, now).standIn = true
            -- A stand-in slot held for an alt that's just logged in: "<Alt>
            -- is here — Invite?" comes ARRIVAL_SECONDS later, after the
            -- invite. It's never announced or invited.
            local standInHold = lfgJoin.invites:AddHold(addon.LfgStandIns.Hold(), now)
            lfgJoin.invites:Arrived(standInHold.alt, now)
            client:After(addon.LfgInvite.ARRIVAL_SECONDS, lfgRefresh)
            rosterController:Print(#listings .. " stand-in listings are on your Guild LFG Board for " ..
                math.floor(addon.LfgBoard.STALE_SECONDS / 60) .. " minutes, with a stand-in slot question and" ..
                " Ask to join request." .. (why and (" Left out: " .. why .. ".") or ""))
            lfgRefresh()
            if lfgButton ~= nil and lfgButton:IsShowing() and not lfgButton:DrawerOpen() then
                lfgButton:OpenDrawer()
            end
        end)
    end
    -- The roles a party member's class plays, for LfgRoleChange.
    lfgJoin.rolesFor = function(classToken)
        return roleCatalog:RolesFor(classToken)
    end
    -- The quick start's choices: questing here (in the zone's range from
    -- the game or the table; else the listing takes the party's levels),
    -- and the dungeons that fit the player's level.
    lfgJoin.quickStart = function()
        local zone = client:GetZone()
        local levels = zone and lfgZoneLevels() or nil
        local range = levels ~= nil and levels.source ~= addon.ZoneLevels.FALLBACK and levels or nil
        return addon.LfgQuickStart.Choices({
            level = client:GetPlayerLevel(),
            zone = zone and { name = zone.name, minLevel = range and range.minLevel or nil,
                maxLevel = range and range.maxLevel or nil } or nil,
            dungeons = addon.DungeonCatalog.For(clientProfile.id, client:GetDungeonList()),
        })
    end
    -- Lists the party for a quick start purpose, Open to guild at once,
    -- keeping a listing's note.
    lfgJoin.quickList = function(purpose, shared)
        return saveListing(purpose, lfgListing:IsActive() and lfgListing:Note() or nil, shared)
    end
    -- The shared icon on the player's listing: { shared, guilds (the
    -- connected partner guilds, by name) } while they list it and we have
    -- a connected partner, else nil.
    lfgJoin.shareState = function()
        if not lfgListing:IsActive() or not lfgLister() then
            return nil
        end
        local state = lfgJoin.partnerState()
        if state == nil or not state.on or (state.connected or 0) < 1 then
            return nil
        end
        local guilds = {}
        local name
        for name in pairs((lfgJoin.partnerGuilds(state))) do
            table.insert(guilds, name)
        end
        table.sort(guilds)
        return { shared = lfgListing:Shared() == true, guilds = guilds }
    end
    -- Its click: shared or Fellowship only. Partners hear the listing, or
    -- its end, at once.
    lfgJoin.toggleShare = function()
        if lfgJoin.shareState() == nil then
            return
        end
        lfgListing:SetShared(lfgListing:Shared() ~= true)
        announceListing()
        lfgRefresh()
    end
    -- Whether the player may change party member `member`'s role: the
    -- lister anyone's, a member only their own.
    lfgJoin.canSetRole = function(member)
        return addon.LfgRoleChange.CanChange(member, lfgLister())
    end
    -- The role menu's choices for `member` (LfgRoleChange.Choices).
    lfgJoin.roleOptions = function(member)
        return addon.LfgRoleChange.Choices(lfgJoin.roleMembers(), member, lfgJoin.rolesFor)
    end
    -- The party's members as role changes count them: the lister's own
    -- (their choices included); a member's, the roles their lister's
    -- listing shows, where there is one and it names the player once (two
    -- of their name, from two realms, can't be told apart: the party's
    -- own then).
    lfgJoin.roleMembers = function()
        local listing = not lfgLister() and lfgJoin.partyListing() or nil
        if listing == nil or listing.members == nil then
            return lfgMembers()
        end
        local fullName = client:GetPlayerFullName()
        local name = fullName and string.match(fullName, "^[^%-]+") or fullName
        local members = {}
        local mine = 0
        local index
        for index = 1, #listing.members do
            local member = listing.members[index]
            local isPlayer = member.name == name
            if isPlayer then
                mine = mine + 1
            end
            members[index] = { name = member.name, role = member.role, classToken = member.classToken,
                isPlayer = isPlayer or nil }
        end
        if mine ~= 1 then
            return lfgMembers()
        end
        return members
    end
    -- In someone else's listed party: true and the player's role as its
    -- listing shows it; false with no such listing.
    lfgJoin.listedRole = function()
        local listing = lfgJoin.partyListing()
        if listing == nil then
            return false, nil
        end
        local fullName = client:GetPlayerFullName()
        local name = fullName and string.match(fullName, "^[^%-]+") or fullName
        local listed
        local index
        for index = 1, #(listing.members or {}) do
            if listing.members[index].name == name then
                listed = listing.members[index].role
            end
        end
        return true, listed
    end
    -- The player's choice shows until the listing has it; after that the
    -- listing's role does (the lister may change it). Checked whenever
    -- anything's heard, board open or not.
    lfgJoin.settleMyRole = function()
        if lfgJoin.myRole == nil then
            return
        end
        local found, listed = lfgJoin.listedRole()
        if found and listed == lfgJoin.myRole then
            lfgJoin.myRole = nil
        end
    end
    -- Sets `member`'s role, when LfgRoleChange allows it: the lister's
    -- listing republishes; a member's own choice goes to the lister.
    lfgJoin.setRole = function(member, role)
        local changed, reason = addon.LfgRoleChange.Change(lfgJoin.roleMembers(), member, role, lfgLister(),
            lfgJoin.rolesFor)
        if changed == nil then
            rosterController:Print("Can't change the role: " .. reason .. ".")
            return false
        end
        if lfgLister() then
            -- The player's own choice goes under their key in the
            -- party (My role may have been opened before they
            -- became the lister).
            local key = member.key
            if member.isPlayer then
                local members = lfgMembers()
                local index
                for index = 1, #members do
                    if members[index].isPlayer then
                        key = members[index].key
                    end
                end
            end
            lfgJoin.roleChoices[key] = role
            if lfgListing:IsActive() then
                announceListing()
            end
        else
            -- The lister's listing shows it once they hear it.
            local listing = lfgJoin.partyListing()
            lfgJoin.myRole = role
            lfgJoin.roleRequest = lfgJoin.roleRequest + 1
            if listing ~= nil then
                comm:WhisperLfg(addon.LfgProtocol.Role(role, false, lfgJoin.roleRequest), listing.sender)
            end
        end
        lfgRefresh()
        return true
    end
    drawLfgBoard = function(content, ui)
        lfgPage = addon.LfgBoardPage.Create(content, ui, {
            listing = lfgListing,
            members = lfgMembers,
            level = function()
                return client:GetPlayerLevel()
            end,
            zone = function()
                local zone = client:GetZone()
                return zone and zone.name or nil
            end,
            catalog = function()
                return addon.DungeonCatalog.For(clientProfile.id, client:GetDungeonList())
            end,
            -- Run listings, on WoW Forever only: whether the client offers
            -- them, and the client, for the editor's range and XP labels.
            runs = function()
                return addon.LfgRun.Offered(clientProfile.id) and { client = clientProfile.id } or nil
            end,
            zones = function()
                return lfgJoin.zones()
            end,
            groups = function()
                local current, alts = lfgCharacters()
                return lfgBoard:Groups(client:Timestamp(), current, alts)
            end,
            headings = lfgJoin.linked,
            guildTag = lfgJoin.guildTag,
            nearby = lfgNearby,
            classColor = function(classToken)
                return client:GetClassColor(classToken)
            end,
            friendTier = function(name)
                local key = keyOfSender(name)
                return key and lfgFriendTier(key) or nil
            end,
            -- History: the player's own parties, as GroupHistory keeps them.
            history = function()
                local guild, partition = rosterController:QuietContext()
                return guild and partition:GetGroupHistory() or {}
            end,
            historyMember = function(key)
                local guild, partition = rosterController:QuietContext()
                local character = guild and partition:GetCharacter(key)
                if not character then
                    return nil
                end
                local name = character.name or key
                return { name = string.match(name, "^[^%-]+") or name, whisper = name, classToken = character.class }
            end,
            keyTier = function(key)
                return lfgFriendTier(key)
            end,
            formatDate = function(at)
                return client:FormatDate(at)
            end,
            dungeonIcon = function(name)
                return lfgJoin.dungeonIcon(name)
            end,
            onWhisper = function(name)
                client:OpenWhisper(name)
            end,
            requestOf = function(id)
                return lfgBoard:Request(id, client:Timestamp())
            end,
            askRoles = function(listing)
                return lfgJoin.askRoles(listing)
            end,
            askDungeons = function(listing)
                return lfgJoin.askDungeons(listing)
            end,
            onAsk = function(listing, role, dungeon)
                lfgJoin.ask(listing, role, dungeon)
            end,
            party = function()
                if not client:IsInGroup() then
                    return { inParty = false, isLeader = true }
                end
                -- The contact for a party led from outside the guild edits
                -- its listing as a leader would.
                local isLeader = lfgLister()
                local listing
                if not isLeader then
                    listing = lfgJoin.partyListing()
                end
                return { inParty = true, isLeader = isLeader, listing = listing }
            end,
            partyRoles = function()
                local members = lfgMembers()
                local rows = {}
                local index
                for index = 1, #members do
                    local member = members[index]
                    rows[index] = {
                        key = member.key,
                        name = member.name,
                        classToken = member.classToken,
                        role = member.role,
                        isPlayer = member.isPlayer,
                        -- Whom the name menu's Whisper whispers (never the
                        -- player).
                        whisper = not member.isPlayer and (member.fullName or member.name) or nil,
                    }
                end
                return rows
            end,
            -- The roles still open that their class plays, and their own.
            roleChoices = function(member)
                local roles = {}
                local choices = lfgJoin.roleOptions(member)
                local index
                for index = 1, #choices do
                    roles[index] = choices[index].role
                end
                return roles
            end,
            -- The lister sets anyone's role; a member only their own.
            canSetRole = function(member)
                return lfgJoin.canSetRole(member)
            end,
            onSetRole = function(member, role)
                lfgJoin.setRole(member, role)
            end,
            -- In someone else's party: the player's role as its listing shows
            -- it (or as they just chose it).
            myRole = function()
                local found, listed = lfgJoin.listedRole()
                if not found then
                    return nil
                end
                lfgJoin.settleMyRole()
                return { role = lfgJoin.myRole or listed, classToken = client:GetPlayerClass() }
            end,
            onSave = saveListing,
            sharing = function()
                return lfgJoin.sharing()
            end,
            shareState = function()
                return lfgJoin.shareState()
            end,
            onToggleShare = function()
                lfgJoin.toggleShare()
            end,
            onHideGuild = function(guild)
                lfgJoin.hideGuild(guild, true)
            end,
            onAskInGuild = function(line)
                client:OpenGuildChat(line)
            end,
            fillCandidates = function()
                return lfgJoin.fillCandidates()
            end,
            onUpForInvite = function(character, entry)
                lfgJoin.upForInvite(character, entry)
            end,
            demand = function()
                return lfgJoin.demand()
            end,
            -- A stand-in is never invited.
            onInvite = function(row)
                if row.standIn then
                    rosterController:Print(row.name .. " is a stand-in; no invite was sent.")
                else
                    client:InviteToParty(row.whisper)
                end
            end,
            onLogOver = function(row)
                if row.standIn then
                    rosterController:Print(row.onlineName .. " is a stand-in; no whisper was opened.")
                else
                    client:OpenWhisper(row.whisper, row.message)
                end
            end,
            onNotLooking = function()
                lfgTrigger:NotLooking()
                endListing()
            end,
        })
        -- Drawn on the window's first open; specs reach it here.
        addon.lfgPage = lfgPage
    end
    -- Guildmates' listings and their ends; the player's own echo is
    -- ignored.
    -- `route` is the prefix it came under, or LfgReach.ROUTE_CHANNEL for the
    -- Fellowship's channel.
    onLfgMessage = function(message, sender, route)
        -- Each message comes under the board's prefix, again under the sync
        -- prefix for older add-ons, and, while linked, over the
        -- Fellowship's channel: the copies by another route are dropped.
        -- The same message heard again by the same route is sent again
        -- (listed again, asked again), and counts.
        -- Only a copy that passes the checks below counts as heard for
        -- that: one refused (a guildmate's naming our guild on the Greater
        -- channel) never drops a good copy by another route. The stats
        -- count each refused copy, and each message taken once.
        local now = client:Timestamp() or 0
        lfgJoin.copies = lfgJoin.copies or addon.LfgReach.Copies(addon.LfgProtocol.COPY_SECONDS)
        local senderKey = keyOfSender(sender)
        local stats = lfgJoin.stats
        local function heard()
            stats.heard = stats.heard + 1
            stats.heardFrom, stats.heardAt, stats.heardType = sender, client:Timestamp(), message and message.t
        end
        local view = addon.fellowship.links()
        local greater = route == addon.LfgReach.ROUTE_GREATER
        local scope, guild = addon.LfgReach.Classify(message, route, {
            ours = view ~= nil and view.ours or nil,
            linked = view ~= nil and (greater or view.linkedCount >= 2) and view.linked or nil,
            partners = greater and (lfgJoin.partnerGuilds(lfgJoin.partnerState())) or nil,
            hidden = greater and lfgJoin.hiddenGuilds() or nil,
        })
        local problem = addon.LfgProtocol.Problem(message)
            or senderKey == nil and "no guild or sender name"
            or senderKey == rosterController:SelfKey() and "your own"
            or scope == nil and (greater and "not a partner, or full" or "not a linked guild")
            or nil
        if problem ~= nil then
            heard()
            stats.ignored[problem] = (stats.ignored[problem] or 0) + 1
            return
        end
        if not lfgJoin.copies:Heard(tostring(sender) .. "|" .. addon.LfgProtocol.Fingerprint(message), route, now) then
            return
        end
        heard()
        if message.t == addon.LfgProtocol.TYPE_LISTING then
            -- One that takes a party's ID from it is dropped quietly (the
            -- probe counts it): claimed by someone the game's party, or the
            -- party's listing, doesn't show in it.
            local refused = lfgJoin.partyContradicts(message, senderKey, now)
            if refused == nil and message.pi ~= nil and not lfgBoard:MayList(message.pi, senderKey, sender, now) then
                refused = "not in the party it names"
            end
            if refused ~= nil then
                stats.ignored[refused] = (stats.ignored[refused] or 0) + 1
                return
            end
            lfgBoard:OnListing(message, senderKey, sender, client:Timestamp() or 0, scope, guild)
            lfgJoin.heardListing(message, senderKey, sender, now)
        elseif message.t == addon.LfgProtocol.TYPE_LEAD then
            lfgJoin.onLead(message, senderKey)
        elseif message.t == addon.LfgProtocol.TYPE_PARTY then
            lfgBoard:OnParty(message, senderKey, sender, client:Timestamp() or 0, scope, guild)
        elseif message.t == addon.LfgProtocol.TYPE_CONTACT or message.t == addon.LfgProtocol.TYPE_SLOT then
            -- Only a claim or an answer from a guildmate in the player's
            -- party counts.
            local inParty = false
            local members = client:IsInGroup() and lfgMembers() or {}
            local index
            for index = 1, #members do
                if not members[index].isPlayer and lfgKeyOf(members[index]) == senderKey then
                    inParty = true
                end
            end
            -- The party's leader has no contact to choose: a claim that came
            -- over the Fellowship's channel from a guild we're linked with
            -- isn't about its own listing.
            if not inParty or message.t == addon.LfgProtocol.TYPE_CONTACT and client:IsGroupLeader() then
                return
            end
            if message.t == addon.LfgProtocol.TYPE_SLOT then
                if lfgTrigger:SlotAnswered(message.y) and message.y then
                    lfgJoin.postSlot()
                end
            elseif lfgTrigger:Claimed(senderKey, rosterController:SelfKey()) then
                endListing()
            end
        elseif message.t == addon.LfgProtocol.TYPE_ASK then
            -- Only a listing that takes asks hears them: the player's own
            -- (solo, leading, or its contact: the same rule that lets them
            -- announce it, lfgLister), with the LFG button shown, and asked
            -- by a guildmate, a linked guild's player, or, while it's shared,
            -- a connected partner's (LfgReach.Asker; the toast names a
            -- partner's guild). A new one opens the drawer. A contact who
            -- can't invite is told so by lfgJoin.invite, and the request
            -- stays.
            local _, partition = rosterController:QuietContext()
            if not lfgListing:IsActive() or not lfgLister()
                or partition == nil or settings:Get("lfgButton") ~= true
            then
                -- The lead was passed on: the asker is told where the party
                -- went (only ours, or a linked guild's player: a stray ask).
                local moved = lfgJoin.leadHandoff:Moved(now)
                if moved ~= nil and moved.key ~= senderKey and partition ~= nil
                    and (partition:IsInGuild(senderKey) or lfgJoin.linkedMember(senderKey))
                then
                    comm:WhisperLfg(addon.LfgProtocol.Answer(addon.LfgProtocol.MOVED, moved.sender), sender)
                end
                return
            end
            local inGuild = partition:IsInGuild(senderKey)
            local partnerState = not inGuild and lfgJoin.partnerState() or nil
            -- Partners are asked in only while it's shared as they see it:
            -- open with room (a group that filled was ended to them).
            local own = partnerState ~= nil and lfgListing:Announcement(lfgMembers(), true) or nil
            local room = own ~= nil and type(own.s) == "number" and type(own.x) == "number" and own.s < own.x
            local allowed, askerGuild = addon.LfgReach.Asker({
                inGuild = inGuild,
                guild = message.g,
                ours = view ~= nil and view.ours or nil,
                -- A linked guild's player only when their guild's membership
                -- cards hold them: a whisper's claimed guild alone isn't enough.
                linked = not inGuild and view ~= nil and view.linkedCount >= 2 and lfgJoin.linkedMember(senderKey)
                    and view.linked or nil,
                partners = partnerState ~= nil and (lfgJoin.partnerGuilds(partnerState)) or nil,
                shared = lfgListing:Shared() == true and room,
            })
            if not allowed then
                return
            end
            -- Do Not Disturb declines them without a word to the player.
            if settings:Get("dnd") == true then
                comm:WhisperLfg(addon.LfgProtocol.Answer("declined"), sender)
                return
            end
            local added = lfgJoin.requests:Add({ key = senderKey, sender = sender,
                name = string.match(sender, "^[^%-]+") or sender, classToken = message.c, level = message.l,
                role = message.r, guild = askerGuild,
                dungeon = lfgJoin.askedRunDungeon(message.d) }, client:Timestamp() or 0)
            -- Looked at again when it would expire.
            client:After(addon.LfgRequests.EXPIRE_SECONDS, lfgRefresh)
            lfgRefresh()
            -- A new request (not one asked again) is heard, unless the
            -- player turned the sound off.
            if added and settings:Get("lfgAskSound") ~= false then
                client:PlayReadyCheckSound()
            end
            if added and lfgButton ~= nil and lfgButton:IsShowing() and not lfgButton:DrawerOpen() then
                lfgButton:OpenDrawer()
            end
            return
        elseif message.t == addon.LfgProtocol.TYPE_REPLY then
            -- A guildmate the player's listing nudged is busy, or ignored
            -- it: Who might join shows it, for this listing only (a reply
            -- to one the player has since ended is dropped).
            if lfgListing:IsActive() and senderKey ~= nil and message.li == lfgListing:Instance() then
                lfgJoin.listingState().replies[senderKey] = message.a
                lfgRefresh()
            end
        elseif message.t == addon.LfgProtocol.TYPE_INVITE then
            -- A leader's AGF invite, heard only while the player is
            -- available: the drawer asks. Do Not Disturb declines it
            -- without a word to the player.
            if not lfgJoin.available:IsActive() then
                return
            end
            if settings:Get("dnd") == true then
                comm:WhisperLfg(addon.LfgProtocol.InviteAnswer("declined", message.n, message.i), sender)
                return
            end
            lfgJoin.invites:OnInvite(message, senderKey, sender, string.match(sender, "^[^%-]+") or sender, now)
            client:After(addon.LfgInvite.EXPIRE_SECONDS, lfgRefresh)
            lfgRefresh()
            if settings:Get("lfgAskSound") ~= false then
                client:PlayReadyCheckSound()
            end
            if lfgButton ~= nil and lfgButton:IsShowing() and not lfgButton:DrawerOpen() then
                lfgButton:OpenDrawer()
            end
        elseif message.t == addon.LfgProtocol.TYPE_INVITE_ANSWER then
            -- The answer to the player's AGF invite: yes puts it with the
            -- requests, for their own click on Invite; no is a polite note.
            local invite = lfgJoin.invites:OnAnswer(senderKey, message, now)
            if invite == nil then
                return
            end
            if invite.state == addon.LfgInvite.DECLINED then
                rosterController:Print(addon.LfgInvite.DeclinedText(invite.name, invite.dungeon))
                return
            end
            lfgJoin.requests:Add({ key = senderKey, sender = invite.whisper or sender, name = invite.name,
                classToken = invite.class, level = invite.level, role = invite.role, accepted = true }, now)
            client:After(addon.LfgRequests.EXPIRE_SECONDS, lfgRefresh)
            lfgRefresh()
            if settings:Get("lfgAskSound") ~= false then
                client:PlayReadyCheckSound()
            end
            if lfgButton ~= nil and lfgButton:IsShowing() and not lfgButton:DrawerOpen() then
                lfgButton:OpenDrawer()
            end
        elseif message.t == addon.LfgProtocol.TYPE_HOLD then
            -- Accept on an alt: the slot is held for the alt, whispered by
            -- its full name (on the sender's realm) once it's here.
            local hold = lfgJoin.invites:OnHold(senderKey, message, now)
            if hold == nil then
                return
            end
            local realm = string.match(sender, "%-(.+)$")
            hold.altWhisper = realm and (message.a .. "-" .. realm) or message.a
            lfgJoin.holdSlot(hold)
        elseif message.t == addon.LfgProtocol.TYPE_RELEASE then
            -- The leader reopened the slot held for this character.
            rosterController:Print((string.match(sender, "^[^%-]+") or sender) .. " reopened the slot held for " ..
                message.a .. ".")
        elseif message.t == addon.LfgProtocol.TYPE_ROLE and message.rf == true then
            -- The lister refused the player's latest role request: the
            -- listing's role shows again, and the player hears why unless
            -- the listing has that role after all.
            local listing = lfgJoin.partyListing()
            if message.q == lfgJoin.roleRequest and listing ~= nil and listing.id == senderKey then
                if lfgJoin.myRole == message.r then
                    lfgJoin.myRole = nil
                end
                local _, listed = lfgJoin.listedRole()
                if listed ~= message.r then
                    rosterController:Print("Your role change to " .. (addon.Widgets.ROLE_LABELS[message.r]
                        or message.r) .. " didn't go through: that role isn't open.")
                end
            end
        elseif message.t == addon.LfgProtocol.TYPE_ROLE then
            -- A member of the player's listed party chose their own role.
            if not lfgListing:IsActive() or not lfgLister() then
                return
            end
            local members = lfgMembers()
            local index
            for index = 1, #members do
                local member = members[index]
                if not member.isPlayer and lfgKeyOf(member) == senderKey then
                    -- Their own role, still open and one their class plays.
                    local choices = addon.LfgRoleChange.Choices(members, member, lfgJoin.rolesFor)
                    local allowed = false
                    local position
                    for position = 1, #choices do
                        allowed = allowed or choices[position].role == message.r
                    end
                    if allowed then
                        lfgJoin.roleChoices[member.key] = message.r
                        announceListing()
                    else
                        -- Not open: the member hears it was refused.
                        comm:WhisperLfg(addon.LfgProtocol.Role(message.r, true, message.q), sender)
                    end
                end
            end
        elseif message.t == addon.LfgProtocol.TYPE_ANSWER and message.a == addon.LfgProtocol.MOVED then
            lfgJoin.onMoved(message, senderKey)
        elseif message.t == addon.LfgProtocol.TYPE_ANSWER then
            lfgBoard:OnAnswer(senderKey, message.a)
        elseif message.t == addon.LfgProtocol.TYPE_AVAILABLE then
            -- One a player: their other characters' go.
            local _, partition = rosterController:QuietContext()
            local character = partition ~= nil and partition:GetCharacter(senderKey) or nil
            lfgJoin.heardAvailable:OnPost(message, senderKey, sender, character and character.player or nil, now,
                scope, guild)
        elseif message.t == addon.LfgProtocol.TYPE_AVAILABLE_END then
            lfgJoin.heardAvailable:OnEnd(senderKey)
        else
            lfgBoard:OnEnd(senderKey, message.lf == true, message.pi)
        end
        refreshLfg()
    end
    -- Group history: the guildmates in the party or raid now (this player's own
    -- characters left out), and the dungeon when known: the party's Guild LFG
    -- Board listing's, else the instance the player is in.
    local groupHistory
    recordParty = function()
        local guild, partition = rosterController:QuietContext()
        local now = client:Timestamp()
        if guild == nil or now == nil then
            return
        end
        if groupHistory == nil or groupHistory.partition.key ~= partition.key then
            groupHistory = addon.GroupHistory.Create(partition)
        end
        groupHistory.partition = partition
        local selfKey = rosterController:SelfKey()
        local own = selfKey and partition:GetCharacter(selfKey)
        local keys = {}
        if client:IsInGroup() then
            -- The whole raid, every subgroup, not just the player's own.
            local members = client:GetGroupMembers()
            local index
            for index = 1, #members do
                local key = not members[index].isPlayer
                    and rosterController:RosterKeyFor(members[index].name, members[index].guid)
                local character = key and partition:GetCharacter(key)
                if character and partition:IsInGuild(key) and not (own and character.player == own.player) then
                    table.insert(keys, key)
                end
            end
        end
        local purpose = lfgListing:IsActive() and lfgListing:Purpose() or nil
        local listing = client:IsInGroup() and lfgJoin.partyListing() or nil
        local name = purpose and purpose.kind == "dungeon" and purpose.dungeon.name
            or listing and listing.kind == "dungeon" and listing.purpose or nil
        if name == nil and client:IsInInstance() then
            local zone = client:GetZone()
            name = zone and zone.name or nil
        end
        groupHistory:OnParty(keys, now, name)
        rosterController:Invalidate()
    end
    router:Register("dnd", "turn Do Not Disturb on or off", function()
        local enabled, reason = settings:Toggle("dnd")
        if enabled == nil then
            rosterController:Print("Do Not Disturb can't be changed: " .. tostring(reason) .. ".")
        elseif enabled then
            rosterController:Print("Do Not Disturb on: you won't get Ask to join requests, on any character.")
        else
            rosterController:Print("Do Not Disturb off.")
        end
    end)
    -- Opens your own player on the Roster, in the new window: what My
    -- Profile used to show.
    router:Register("profile", "open your own player on the Roster", function()
        if agfWindow == nil or not agfWindow:OpenProfile() then
            rosterController:Print("Your profile can't open yet: the roster doesn't know this character.")
        end
    end)
    router:SetDefault("roster")
    -- Guild sync: officers are ranks that can view officer notes, judged
    -- from the stored roster (current members only).
    officerAuthority = addon.OfficerAuthority.Create({
        -- Only our own guild's ranks are judged by our guild's rank flags;
        -- another linked guild's characters by their guild's word.
        rankOf = function(key, context)
            local guild, partition
            if context ~= nil then
                guild, partition = context.guild, context.partition
            else
                guild, partition = rosterController:QuietContext()
            end
            if guild == nil or not partition:IsInGuild(key) or partition:GuildOf(key) ~= guild.name then
                return nil
            end
            return partition:GetCharacter(key).rank
        end,
        rankFlags = function(rank)
            return comm:RankFlags(rank)
        end,
        elsewhere = function(key)
            return addon.fellowship.network ~= nil and addon.fellowship.network:IsOfficerElsewhere(key)
        end,
    })
    -- The officers' guild log (see GuildLog): only an officer's add-on
    -- records or stores it. It's read from the game's guild event log
    -- (asked for again at most every LOG_REQUEST_SECONDS, as the roster
    -- updates) and from joins and leaves seen live. A client without the
    -- event log keeps only the live events.
    -- The character's own rank is read live, so a promotion or demotion
    -- counts at once, not after the next full scan.
    local function selfIsOfficer()
        local rank = client:GetPlayerGuildRankIndex()
        if rank == nil then
            return officerAuthority:IsOfficer(rosterController:SelfKey())
        end
        return officerAuthority:IsOfficerRank(rank)
    end
    -- Membership dates: every add-on works them out from its own roster
    -- scans; an officer's add-on also from the guild log, and shares those
    -- (and dates set by hand) with the guild as officer facts.
    local function datesOf(partition)
        return addon.MembershipDates.Create(partition:GetMembershipDates(), {
            isOfficer = function(key)
                return officerAuthority:IsOfficer(key)
            end,
        })
    end
    -- As officer cards, all of them in one batch.
    local function shareDates(facts)
        local roster = rosterCardsOf()
        if facts == nil or facts[1] == nil or roster == nil or not selfIsOfficer() then
            return
        end
        local cards = {}
        local index
        for index = 1, #facts do
            local card = facts[index] ~= nil and addon.MembershipDates.CardFor(facts[index]) or nil
            if card ~= nil and roster.store:Merge(card) then
                table.insert(cards, card)
            end
        end
        cardSync:Share(cards)
    end
    -- Date cards heard from guildmates: each date settles by its kind's own
    -- rule. Their author was judged an officer when they arrived.
    dateCards = function(cards)
        local guild, partition = rosterController:QuietContext()
        if guild == nil then
            return
        end
        local roster = rosterCardsOf()
        local touched = {}
        local any = false
        local index
        for index = 1, #cards do
            if cards[index].k == addon.MembershipDates.CARD_KIND then
                local _, date = addon.MembershipDates.FactOfCard(cards[index])
                if date ~= nil then
                    touched[date], any = true, true
                end
            end
        end
        if not any or roster == nil then
            return
        end
        -- Every officer's card for each date those cards are about.
        local dates = datesOf(partition)
        local changed = false
        local date
        for date in pairs(touched) do
            if dates:Settled(addon.MembershipDates.Settle(addon.MembershipDates.FactsFor(roster.store, date))) then
                changed = true
            end
        end
        if changed then
            promotions.changed()
        end
    end
    -- The officers' dates this add-on held before guild sync v2, as its own
    -- copy of their cards, so catching up compares and carries them.
    datesToCards = function()
        local guild, partition, normalizer = rosterController:QuietContext()
        local roster = rosterCardsOf()
        if guild == nil or roster == nil then
            return
        end
        local dates = datesOf(partition)
        -- Only officers' dates go: a rank change can change whose those are.
        rosterController:LiveMembers(normalizer)
        if not promotions.sourceChanged(roster.store, "dates", dates.saved, dates:Revision(),
            rosterController:RosterVersion())
        then
            return
        end
        local facts = dates:Facts()
        local index
        for index = 1, #facts do
            roster.store:Merge(addon.MembershipDates.CardFor(facts[index]))
        end
    end
    -- Dates from guild log entries this officer's add-on just recorded.
    local function datesFromLog(entries)
        local guild, partition = rosterController:QuietContext()
        local now = client:Timestamp()
        if guild == nil or now == nil or not selfIsOfficer() then
            return
        end
        shareDates(datesOf(partition):FromLog(entries, rosterController:SelfKey(), now))
    end
    observeMembership = function()
        local guild, partition = rosterController:QuietContext()
        local now = client:Timestamp()
        if guild == nil or now == nil then
            return
        end
        local present = {}
        partition:EachCharacter(function(key, character)
            if partition:IsInGuild(key) then
                present[key] = character.rank or false
            end
        end)
        local dates = datesOf(partition)
        if dates:ObserveScan(present, now) and selfIsOfficer() then
            shareDates({ dates:StampTracking(rosterController:SelfKey(), now) })
        end
    end
    -- Every add-on message heard proves its sender has the add-on. Writes
    -- are throttled per character, so busy sync costs a table lookup. An
    -- officer's add-on notes who it heard and, every few minutes, makes
    -- and shares their last-heard facts together, not one message per
    -- character; until then its digest is unchanged.
    local HEARD_THROTTLE_SECONDS = 60
    local HEARD_FLUSH_SECONDS = 300
    local lastHeard = {}
    -- Every character heard since loading, kept even before a scan has
    -- stored them (Guild Greet counts add-on users online by it).
    local heardThisSession = {}
    -- Who might join marks who has the add-on by it.
    lfgJoin.heardAddon = heardThisSession
    local heardKeys, heardFlushing = {}, false
    local function flushHeard()
        heardFlushing = false
        local keys = heardKeys
        heardKeys = {}
        local guild, partition = rosterController:QuietContext()
        local author, now = rosterController:SelfKey(), client:Timestamp()
        if guild == nil or author == nil or now == nil or not selfIsOfficer() then
            return
        end
        local dates = datesOf(partition)
        local sorted = {}
        local key
        for key in pairs(keys) do
            table.insert(sorted, key)
        end
        table.sort(sorted)
        local facts = {}
        local index
        for index = 1, #sorted do
            local fact = dates:ShareHeard(sorted[index], author, now)
            if fact ~= nil then
                table.insert(facts, fact)
            end
        end
        shareDates(facts)
    end
    heardFrom = function(sender)
        local now = client:Timestamp()
        local guild, partition, normalizer = rosterController:QuietContext()
        local key = guild and normalizer:Key(sender)
        if key ~= nil then
            heardThisSession[key] = true
        end
        if key == nil or now == nil or (lastHeard[key] ~= nil and now - lastHeard[key] < HEARD_THROTTLE_SECONDS)
            or partition:GetCharacter(key) == nil
        then
            return
        end
        lastHeard[key] = now
        datesOf(partition):Heard(key, now)
        if selfIsOfficer() then
            heardKeys[key] = true
            if not heardFlushing then
                heardFlushing = true
                if not client:After(HEARD_FLUSH_SECONDS, flushHeard) then
                    flushHeard()
                end
            end
        end
    end
    -- The player panel's dates, for officers only: the player's earliest
    -- current join (its header), and each character's join and time at its
    -- rank (its Log).
    local function inGuildKeys(partition, keys)
        local current = {}
        local index
        for index = 1, #keys do
            if partition:IsInGuild(keys[index]) then
                table.insert(current, keys[index])
            end
        end
        return current
    end
    local function formatDate(timestamp)
        return client:FormatDate(timestamp)
    end
    earliestJoin = function(keys)
        local guild, partition = rosterController:QuietContext()
        if guild == nil or not selfIsOfficer() then
            return nil
        end
        return datesOf(partition):EarliestJoin(inGuildKeys(partition, keys))
    end
    membershipLines = function(keys)
        local guild, partition, normalizer = rosterController:QuietContext()
        if guild == nil or not selfIsOfficer() then
            return nil
        end
        local dates = datesOf(partition)
        local current = inGuildKeys(partition, keys)
        local lines = {}
        local index
        for index = 1, #current do
            local character = partition:GetCharacter(current[index])
            table.insert(lines, (normalizer:Display(character.name) or current[index]) .. ": joined " ..
                addon.MembershipDates.Describe(dates:Joined(current[index]), formatDate) .. ", at this rank since " ..
                addon.MembershipDates.Describe(dates:RankSince(current[index], character.rank), formatDate))
        end
        return lines
    end
    router:Register("setdate",
        "set a character's join or rank date (officers): setdate join|rank <character> <YYYY-MM-DD>",
        function(arguments)
            local which, name, text = string.match(arguments or "", "^%s*(%S+)%s+(.-)%s+(%S+)%s*$")
            local kind = which and ({ join = addon.MembershipDates.KIND_JOINED,
                rank = addon.MembershipDates.KIND_RANK_SINCE })[string.lower(which)]
            local time = addon.MembershipDates.ParseDate(text)
            if kind == nil or name == nil or name == "" or time == nil then
                rosterController:Print("Use " .. addon.Identity.slashCommand ..
                    " setdate join|rank <character> <YYYY-MM-DD>.")
                return
            end
            local guild, partition, normalizer = rosterController:QuietContext()
            local key = guild and normalizer:Key(name)
            local character = key and partition:GetCharacter(key)
            if character == nil then
                rosterController:Print("No character named " .. name .. " in the roster.")
                return
            end
            local author = rosterController:SelfKey()
            if not selfIsOfficer() or author == nil then
                rosterController:Print("Only officers can set dates.")
                return
            end
            local fact, reason = datesOf(partition):SetByOfficer(key, kind, time, character.rank, author,
                client:Timestamp())
            if fact == nil then
                rosterController:Print("Date not set: " .. tostring(reason) .. ".")
                return
            end
            shareDates({ fact })
            rosterController:Print("Set " .. (normalizer:Display(character.name) or key) ..
                (kind == addon.MembershipDates.KIND_JOINED and "'s join date" or "'s rank date") ..
                " to " .. client:FormatDate(time) .. ".")
            rosterController:Invalidate()
        end)
    local guildLogs = {}
    guildLogOf = function()
        local guild, partition, normalizer = rosterController:QuietContext()
        if guild == nil or not selfIsOfficer() then
            return nil
        end
        -- Linked guilds share a partition: each keeps its own log.
        local logKey = partition.key .. "|" .. guild.name
        local log = guildLogs[logKey]
        if log == nil then
            log = addon.GuildLog.Create(partition:GetGuildLog())
            guildLogs[logKey] = log
        end
        return log, normalizer
    end
    -- Linked guilds: Rank management works on one guild at a time, picked
    -- with its Guild picker (`promotions.picked`, nil for ours). The
    -- guild it works on: its name, whether it's ours, and whether 2+
    -- guilds are linked; nil without a guild. `page` false: always ours
    -- (the game's guild roster's markers and the Roster's player panel).
    promotions.guildOf = function(page)
        local guild = rosterController:QuietContext()
        if guild == nil then
            return nil
        end
        local fellowship = addon.fellowship.roster()
        if fellowship == nil then
            return guild.name, true, false
        end
        local index
        for index = 1, #fellowship.guilds do
            if page and fellowship.guilds[index] == promotions.picked then
                return promotions.picked, promotions.picked == guild.name, true
            end
        end
        return guild.name, true, true
    end
    -- Promotion requirements: officers edit them in Rank management; every
    -- add-on keeps them, and they travel as guild sync v2 cards (see
    -- promotions.shareRequirements). Each linked guild has its own:
    -- `name`'s (default: ours), named on the records made while linked.
    local function requirementsOf(name)
        local guild, partition = rosterController:QuietContext()
        if guild == nil then
            return nil
        end
        local _, _, linked = promotions.guildOf(false)
        return addon.RankRequirements.Create(partition:GetRankRequirements(name or guild.name), {
            isOfficer = function(key)
                return officerAuthority:IsOfficer(key)
            end,
            guild = linked and (name or guild.name) or nil,
        })
    end
    -- Officers' ticks: shared the same way, over our guild's officer
    -- channel, so another linked guild's are only those this add-on saw.
    local function checksOf(name)
        local guild, partition = rosterController:QuietContext()
        if guild == nil then
            return nil
        end
        name = name or guild.name
        local dates = datesOf(partition)
        return addon.PromotionChecks.Create(partition:GetPromotionChecks(name), {
            isOfficer = function(key)
                return officerAuthority:IsOfficer(key)
            end,
            rankOf = function(key)
                local character = partition:GetCharacter(key)
                if character == nil or not partition:IsInGuild(key) or partition:GuildOf(key) ~= name then
                    return nil
                end
                return character.rank
            end,
            -- When the character's current stint at its rank began, from
            -- the guild log (or an officer's date), less the log's doubt and
            -- SAME_JOIN_SECONDS: ticks made before it are from an earlier
            -- stint (promoted, then demoted back). A roster scan's date
            -- only says the change happened by then, so it decides nothing.
            stintStart = function(key)
                local character = partition:GetCharacter(key)
                local since = character and dates:RankSince(key, character.rank)
                if since == nil or (since.source ~= addon.MembershipDates.LOG
                    and since.source ~= addon.MembershipDates.OFFICER)
                then
                    return nil
                end
                return since.time - math.max(since.tolerance or 0, addon.MembershipDates.SAME_JOIN_SECONDS)
            end,
        })
    end
    -- Requirements and ticks travel as cards (see shareRequirements and
    -- shareTicks): nothing is asked for.
    promotions.askOnce = function() end
    promotions.checks = checksOf
    -- Tick and snooze `records` (just made here) as officer-only cards.
    promotions.shareTicks = function(records)
        local roster = rosterCardsOf()
        if roster == nil then
            return
        end
        local cards = {}
        local index
        for index = 1, #records do
            local card = addon.PromotionChecks.CardFor(records[index])
            if roster.store:Merge(card) then
                table.insert(cards, card)
            end
        end
        cardSync:Send(cards)
    end
    -- Sends requirement `records` (just made here) as officer cards.
    promotions.shareRequirements = function(records)
        local roster = rosterCardsOf()
        if roster == nil then
            return
        end
        local cards = {}
        local index
        for index = 1, #records do
            local card = addon.RankRequirements.CardFor(records[index])
            if roster.store:Merge(card) then
                table.insert(cards, card)
            end
        end
        cardSync:Send(cards)
    end
    -- Requirement cards heard from guildmates (or the Fellowship): their
    -- author was judged an officer when they arrived. Each goes to the
    -- guild it names, ours when none, and only a linked guild's are kept.
    promotions.requirementCards = function(cards)
        local guild = rosterController:QuietContext()
        if guild == nil then
            return
        end
        local fellowship = addon.fellowship.roster()
        local linked = { [guild.name] = true }
        local index
        for index = 1, #(fellowship and fellowship.guilds or {}) do
            linked[fellowship.guilds[index]] = true
        end
        local changed = false
        local held = {}
        for index = 1, #cards do
            local record = cards[index].k == addon.RankRequirements.CARD_KIND
                and addon.RankRequirements.RecordOf(cards[index]) or nil
            local name = record and (record.guild or guild.name)
            if record ~= nil and linked[name] then
                held[name] = held[name] or requirementsOf(name)
                if held[name]:Apply(record, true) then
                    changed = true
                end
            end
        end
        if changed then
            promotions.changed()
        end
    end
    -- The requirements this add-on held before guild sync v2, as its own
    -- copy of their cards, so catching up compares and carries them.
    promotions.requirementsToCards = function()
        local roster, requirements = rosterCardsOf(), requirementsOf()
        if roster == nil or requirements == nil then
            return
        end
        -- Linked, those from before (naming no guild) also go out naming
        -- ours, with the same IDs and stamps, so the other guilds see them.
        local guild = rosterController:QuietContext()
        local _, _, linked = promotions.guildOf(false)
        if not promotions.sourceChanged(roster.store, "requirements", requirements.saved, requirements:Revision(),
            guild and guild.name, linked)
        then
            return
        end
        local records = requirements:Snapshot()
        local index
        for index = 1, #records do
            roster.store:Merge(addon.RankRequirements.CardFor(records[index]))
            if linked and guild ~= nil and records[index].guild == nil then
                local qualified = {}
                local field, value
                for field, value in pairs(records[index]) do
                    qualified[field] = value
                end
                qualified.guild = guild.name
                roster.store:Merge(addon.RankRequirements.CardFor(qualified))
            end
        end
    end
    promotions.prune = function()
        local checks = checksOf()
        if checks ~= nil then
            checks:Prune()
        end
    end
    -- Requirements or ticks changed: redraw the Ready arrows on the game's
    -- guild roster, the Guild Roster and Rank management.
    promotions.changed = function()
        if guildNoteOverlay ~= nil then
            guildNoteOverlay:Refresh()
        end
        -- The Guild Roster's player panel shows the Rank tab's checklist.
        if agfWindow ~= nil and agfWindow:IsOpen() and agfWindow:Page() == "roster" and friendsUi.roster ~= nil then
            friendsUi.roster:Update()
        end
        friendsUi.followRank()
    end
    -- Guild `name`'s rank names, the guild master's first: the game's for
    -- ours, another linked guild's from its membership cards.
    promotions.rankNamesOf = function(name, ours)
        if ours then
            return client:GetGuildRankNames() or {}
        end
        local roster = rosterCardsOf()
        return roster and addon.MembershipCards.RanksOf(roster.store, name) or {}
    end
    -- What the rules engine reads, or nil before the guild is known: for
    -- Rank management's picked guild when `page`, else ours. With 2+
    -- guilds linked it sees only that guild's characters, so requirements
    -- are checked on the player's highest character there.
    local function promotionInputs(page)
        local guild, partition = rosterController:QuietContext()
        local name, ours, linked = promotions.guildOf(page)
        local requirements, checks = requirementsOf(name), checksOf(name)
        if guild == nil or requirements == nil or checks == nil then
            return nil
        end
        return {
            partition = linked and partition:ForGuild(name) or partition,
            requirements = requirements,
            checks = checks,
            dates = datesOf(partition),
            now = client:Timestamp(),
            rankNames = promotions.rankNamesOf(name, ours),
            discord = discordVerification(),
            guild = name,
            ours = ours,
            rankNamesIn = function(other)
                return promotions.rankNamesOf(other, other == guild.name)
            end,
        }
    end
    promotions.inputs = promotionInputs
    -- The live roster of `inputs`' guild: the game's for ours, the
    -- membership cards' for another linked guild.
    promotions.membersOf = function(inputs, normalizer)
        if inputs.ours then
            return rosterController:LiveMembers(normalizer)
        end
        return addon.fellowship.network:Members()
    end
    -- Ticks and snoozes are made in the guild they're for: another linked
    -- guild's officers can't hear them over ours. Why not, or nil.
    promotions.elsewhere = function(inputs)
        if inputs.ours then
            return nil
        end
        return "log in to a character in " .. inputs.guild .. " to tick or snooze its promotions"
    end
    -- Rank management's row menu: player `playerId`'s online character
    -- (the main first) to whisper or invite, their main's name, and how
    -- long a snooze lasts at the rank of `key`, their profile character.
    promotions.reach = function(playerId, key)
        local guild, _, normalizer = rosterController:QuietContext()
        local inputs = promotionInputs(true)
        if guild == nil or inputs == nil or playerId == nil then
            return {}
        end
        local partition = inputs.partition
        local members = promotions.membersOf(inputs, normalizer)
        local player = partition:GetPlayer(playerId) or {}
        local mainCharacter = player.main and partition:GetCharacter(player.main) or nil
        local online
        local keys = partition:CharactersOf(playerId)
        local index
        for index = 1, #keys do
            local member = members[keys[index]]
            if member ~= nil and member.online and partition:IsInGuild(keys[index])
                and (online == nil or keys[index] == player.main)
            then
                online = member.name
            end
        end
        local character = key and partition:GetCharacter(key) or nil
        local requirements = inputs.requirements
        local days = character ~= nil and type(character.rank) == "number"
            and requirements:SnoozeDays(character.rank) or nil
        return { online = online, main = mainCharacter and mainCharacter.name or nil, snoozeDays = days }
    end
    -- Officers' promotion checks (the Ready and Promote-to-match sets, the
    -- Due list) are worked out once per change to what they read, under
    -- `what` (the check and its arguments): saved data and the roster's
    -- notes, ranks and levels (AuditStamp), the requirements, ticks and
    -- dates, the guild worked on and its rank names, and the minute, as
    -- time requirements count days. Logins and logouts change none of it.
    -- Each linked guild Rank management works on keeps its own.
    promotions.cache = {}
    promotions.cached = function(inputs, what, compute)
        local _, partition, normalizer = rosterController:QuietContext()
        -- Read first, so a roster update that changed notes, ranks or
        -- levels is counted (see AuditStamp).
        rosterController:LiveMembers(normalizer)
        local stamp = table.concat({ rosterController:AuditStamp(partition), inputs.requirements:Revision(),
            inputs.checks:Revision(), inputs.dates:Revision(), table.concat(inputs.rankNames, "\31"),
            math.floor((inputs.now or 0) / 60) }, "#")
        local held = promotions.cache[inputs.guild]
        if held == nil or held.stamp ~= stamp then
            held = { stamp = stamp }
            promotions.cache[inputs.guild] = held
        end
        if held[what] == nil then
            held[what] = compute()
        end
        return held[what]
    end
    -- The Rank management page's Due list (RankUpViewModel.Due) for what's
    -- typed in its search, the rank picked to promote to (nil for any) and
    -- the Missing choice picked (nil for none), or nil for a member or
    -- without a guild. Callers mustn't change it (see promotions.cached).
    promotions.due = function(search, rank, missing, sortBy, sortAscending)
        local inputs = promotionInputs(true)
        if inputs == nil or not selfIsOfficer() then
            return nil
        end
        -- Each choice keyed so that none (nil) never matches the text "nil",
        -- and a Missing choice (a table) by what it picks, not by where it
        -- lives: a new choice can be made where a dropped one was.
        local function part(value)
            if value == nil then
                return ""
            end
            if type(value) == "table" then
                return table.concat({ "table", tostring(value.rank), tostring(value.id), tostring(value.label),
                    tostring(value.text) }, ":")
            end
            return type(value) .. ":" .. tostring(value)
        end
        local what = table.concat({ "due", part(search), part(rank), part(missing), part(sortBy),
            part(sortAscending) }, "\31")
        return promotions.cached(inputs, what, function()
            local _, _, normalizer = rosterController:QuietContext()
            inputs.normalizer = normalizer
            inputs.members = promotions.membersOf(inputs, normalizer)
            inputs.search = search
            inputs.rank = rank
            inputs.missing = missing
            inputs.sortBy = sortBy
            inputs.sortAscending = sortAscending
            return addon.RankUpViewModel.Due(inputs)
        end)
    end
    -- The Rank management page's All players list (RankUpViewModel.All) for
    -- what's typed in its search and the status filter, or nil for a member
    -- or without a guild.
    promotions.players = function(search, filter)
        local inputs = promotionInputs(true)
        if inputs == nil or not selfIsOfficer() then
            return nil
        end
        local _, _, normalizer = rosterController:QuietContext()
        inputs.normalizer = normalizer
        inputs.members = promotions.membersOf(inputs, normalizer)
        inputs.search = search
        inputs.filter = filter
        inputs.dateText = function(time)
            return client:FormatDate(time)
        end
        return addon.RankUpViewModel.All(inputs)
    end
    -- The characters ready for promotion, as a set, for the Ready arrow on
    -- the game's guild roster: officers only. Read-only (see
    -- promotions.cached).
    promotions.readyKeys = function()
        local inputs = promotionInputs()
        if inputs == nil or not selfIsOfficer() then
            return nil
        end
        return promotions.cached(inputs, "ready", function()
            return addon.PromotionPolicy.ReadySet(inputs)
        end)
    end
    -- The characters to promote to match their player, as key -> target
    -- rank, for the roster's marker: officers only. Read-only.
    promotions.matchKeys = function()
        local inputs = promotionInputs()
        if inputs == nil or not selfIsOfficer() then
            return nil
        end
        return promotions.cached(inputs, "match", function()
            return addon.PromotionPolicy.MatchSet(inputs)
        end)
    end
    -- Why the character named `name` (in the game's guild roster) should be
    -- promoted to match its player: { rankName, highestName,
    -- highestRankName }, the rank to promote it to and the player's
    -- highest character and its rank; nil when it needn't be, or for a
    -- member.
    promotions.matchFor = function(name)
        local inputs = promotionInputs()
        if inputs == nil or not selfIsOfficer() then
            return nil
        end
        local _, _, normalizer = rosterController:QuietContext()
        local key = normalizer and normalizer:Key(name)
        local character = key and inputs.partition:GetCharacter(key)
        local target = character and addon.PromotionPolicy.MatchTarget(inputs, key)
        if target == nil then
            return nil
        end
        local highestKey, highest = addon.PromotionPolicy.HighestCharacter(inputs.partition, character.player)
        local highestCharacter = highestKey and inputs.partition:GetCharacter(highestKey)
        if highestCharacter == nil then
            return nil
        end
        local function rankName(rank)
            return inputs.rankNames[rank + 1] or ("Rank " .. rank)
        end
        return {
            rankName = rankName(target),
            highestName = normalizer:Display(highestCharacter.name) or highestKey,
            highestRankName = rankName(highest),
        }
    end
    -- Calls `fn(...)` for Rank management, so the checklist, ticks and
    -- snoozes are for its picked guild.
    promotions.onRankPage = function(fn, ...)
        promotions.onPage = true
        local results = { pcall(fn, ...) }
        promotions.onPage = false
        if not results[1] then
            error(results[2], 0)
        end
        return unpack(results, 2, table.maxn(results))
    end
    -- The game's name for rank index `rank`.
    promotions.rankName = function(rank)
        return (client:GetGuildRankNames() or {})[rank + 1] or ("Rank " .. rank)
    end
    promotions.tick = function(key, itemId, ticked, note)
        local inputs = promotionInputs(promotions.onPage)
        local author = rosterController:SelfKey()
        local now = client:Timestamp()
        if inputs == nil or author == nil or now == nil then
            return false, "saved data is unavailable"
        end
        if not selfIsOfficer() then
            return false, "only officers can tick promotion requirements"
        end
        if promotions.elsewhere(inputs) ~= nil then
            return false, promotions.elsewhere(inputs)
        end
        local requirements, checks = inputs.requirements, inputs.checks
        local item = requirements:Item(itemId)
        if item == nil then
            return false, "that requirement no longer exists"
        end
        local records, reason = checks:Set(key, item, ticked, note, author, now)
        if records == nil then
            return false, reason
        end
        promotions.shareTicks(records)
        promotions.changed()
        return true
    end
    -- The player panel's Rank tab for `playerId` (RankUpViewModel
    -- .Checklist), editable for an officer; a member sees only their own
    -- player's, read-only. Nil when the user may not see it, or without a
    -- guild.
    promotions.checklist = function(playerId)
        local inputs = promotionInputs(promotions.onPage)
        if inputs == nil then
            return nil
        end
        local officer = selfIsOfficer()
        if not officer then
            local selfKey = rosterController:SelfKey()
            local own = selfKey and inputs.partition:GetCharacter(selfKey) or nil
            if own == nil or own.player ~= playerId then
                return nil
            end
        end
        local _, _, normalizer = rosterController:QuietContext()
        inputs.normalizer = normalizer
        inputs.members = promotions.membersOf(inputs, normalizer)
        inputs.dateText = function(time)
            return client:FormatDate(time)
        end
        local checklist = addon.RankUpViewModel.Checklist(inputs, playerId)
        if checklist ~= nil then
            -- Another guild's ticks are made from a character in it.
            checklist.editable = officer and inputs.ours == true
        end
        return checklist
    end
    -- Not ready: snoozes `key`'s timer marker for its rank's snooze length,
    -- from now. Returns true, or false and why.
    promotions.snooze = function(key)
        local inputs = promotionInputs(promotions.onPage)
        local author = rosterController:SelfKey()
        if inputs == nil or author == nil or inputs.now == nil then
            return false, "saved data is unavailable"
        end
        if not selfIsOfficer() then
            return false, "only officers can snooze a promotion check"
        end
        if promotions.elsewhere(inputs) ~= nil then
            return false, promotions.elsewhere(inputs)
        end
        local character = inputs.partition:GetCharacter(key)
        if character == nil or type(character.rank) ~= "number" then
            return false, "that character isn't in the guild"
        end
        local days = inputs.requirements:SnoozeDays(character.rank)
        local records, reason = inputs.checks:Snooze(key, character.rank,
            inputs.now + days * addon.PromotionPolicy.DAY, author, inputs.now)
        if records == nil then
            return false, reason
        end
        promotions.shareTicks(records)
        promotions.changed()
        return true
    end
    -- The picked guild's rank names.
    local function rankNames()
        local name, ours = promotions.guildOf(true)
        return name and promotions.rankNamesOf(name, ours) or {}
    end
    -- Rank management's Requirements tab, for the picked guild: the ranks
    -- (PromotionsViewModel.RankList), and rank `rank`'s editor
    -- (PromotionsViewModel.Editor).
    promotions.rankList = function()
        local requirements = requirementsOf(promotions.guildOf(true))
        return requirements and addon.PromotionsViewModel.RankList(requirements, rankNames()) or nil
    end
    promotions.editor = function(rank)
        local name, _, linked = promotions.guildOf(true)
        local requirements = requirementsOf(name)
        if requirements == nil then
            return nil
        end
        local guild = rosterController:QuietContext()
        local fellowship = linked and addon.fellowship.links() or nil
        return addon.PromotionsViewModel.Editor({ requirements = requirements, rank = rank, rankNames = rankNames(),
            guild = linked and name or nil,
            guilds = linked and addon.fellowship.roster().guilds or nil,
            home = fellowship and fellowship.home or nil,
            rankNamesIn = function(other)
                return promotions.rankNamesOf(other, other == guild.name)
            end })
    end
    -- Rank `rank` when it can have requirements, or nil.
    local function editableRank(rank)
        local ranks = addon.PromotionsViewModel.EditableRanks(rankNames())
        local index
        for index = 1, #ranks do
            if ranks[index] == rank then
                return rank
            end
        end
        return nil
    end
    -- Makes an edit with `change(requirements, author, now)` -> records, or
    -- nil and why, shares it, and redraws. Returns true, or false and why.
    local function editRequirements(change)
        local requirements = requirementsOf(promotions.guildOf(true))
        local author = rosterController:SelfKey()
        local now = client:Timestamp()
        if requirements == nil or author == nil or now == nil then
            return false, "saved data is unavailable"
        end
        if not selfIsOfficer() then
            return false, "only officers can change promotion requirements"
        end
        local records, reason = change(requirements, author, now)
        if records == nil then
            return false, reason
        end
        -- Officer cards: they reach every add-on, live and through
        -- catch-up, and outlive the officer who set them.
        promotions.shareRequirements(records)
        promotions.changed()
        return true
    end
    -- Adds a custom requirement to `rank`: a checkbox, needing a note when
    -- `needsNote`. (Automated checks are turned on with promotions.automated.)
    promotions.add = function(rank, label, needsNote)
        return editRequirements(function(requirements, author, now)
            local names = rankNames()
            rank = editableRank(rank)
            if rank == nil then
                return nil, "the guild's ranks aren't known yet"
            end
            local kind = needsNote and addon.RankRequirements.KIND_CHECK_NOTE or addon.RankRequirements.KIND_CHECK
            return requirements:Add(rank, label, kind, names[rank + 1], author, now)
        end)
    end
    -- Renames checkbox item `id`, and sets whether it needs a note when
    -- `needsNote` is given (true or false).
    promotions.rename = function(id, label, needsNote)
        return editRequirements(function(requirements, author, now)
            local item = requirements:Item(id)
            if item == nil then
                return nil, "that item no longer exists"
            end
            local records = {}
            if label ~= nil and string.gsub(label, "^%s*(.-)%s*$", "%1") ~= item.label then
                local renamed, reason = requirements:Rename(id, label, author, now)
                if renamed == nil then
                    return nil, reason
                end
                records = renamed
            end
            if needsNote ~= nil then
                local changed, reason = requirements:SetNeedsNote(id, needsNote == true, author, now)
                if changed == nil then
                    return nil, reason
                end
                local index
                for index = 1, #changed do
                    table.insert(records, changed[index])
                end
            end
            return records
        end)
    end
    -- Turns automated check `kind` on (with its number `n`, as typed) or
    -- off for `rank`. The guild rank check names guild `inGuild` too, a
    -- linked one, and `n` nil is its lowest rank.
    promotions.automated = function(rank, kind, enabled, n, inGuild)
        return editRequirements(function(requirements, author, now)
            local names = rankNames()
            rank = editableRank(rank)
            if rank == nil then
                return nil, "the guild's ranks aren't known yet"
            end
            local label
            n = tonumber(n)
            if kind == addon.RankRequirements.KIND_GUILD_RANK and enabled then
                local guild = rosterController:QuietContext()
                local fellowship = addon.fellowship.roster()
                local linked = false
                local index
                for index = 1, #(fellowship and fellowship.guilds or {}) do
                    linked = linked or fellowship.guilds[index] == inGuild
                end
                if not linked then
                    return nil, "that guild isn't linked"
                end
                local there = promotions.rankNamesOf(inGuild, inGuild == guild.name)
                if there[1] == nil then
                    return nil, inGuild .. "'s ranks aren't known yet"
                end
                n = n or math.min(#there, addon.RankRequirements.MAX_RANK + 1) - 1
                label = addon.PromotionsViewModel.GuildRankLabel(there, n, inGuild)
            end
            return requirements:SetAutomated(rank, kind, enabled == true, n, names[rank + 1], author, now, inGuild,
                label)
        end)
    end
    -- Linked guilds' placement (PlacementPolicy): what it reads, or nil
    -- while only one guild is linked. Flags are worked out when asked,
    -- never stored.
    promotions.placementInputs = function()
        local guild, partition, normalizer = rosterController:QuietContext()
        local fellowship = guild and addon.fellowship.roster() or nil
        local view = fellowship and addon.fellowship.links() or nil
        local now = client:Timestamp()
        if fellowship == nil or view == nil or now == nil then
            return nil
        end
        local members = rosterController:LiveMembers(normalizer)
        local network = addon.fellowship.network
        local rules = {}
        return {
            partition = partition,
            guilds = fellowship.guilds,
            tags = fellowship.tags,
            home = view.home,
            mainInHome = view.mainInHome,
            rulesOf = function(name)
                rules[name] = rules[name] or requirementsOf(name):Placement()
                return rules[name]
            end,
            rankNamesIn = function(name)
                return promotions.rankNamesOf(name, name == guild.name)
            end,
            -- Ours from the game's roster, the others' from their
            -- membership cards.
            offlineDays = function(key)
                local member = members[key]
                if member ~= nil then
                    if member.online then
                        return 0
                    end
                    local last = member.lastOnline
                    return type(last) == "table"
                        and (last.years or 0) * 365 + (last.months or 0) * 30 + (last.days or 0) or nil
                end
                local facts = network:FactsOf(key)
                if facts == nil or facts.left ~= nil then
                    return nil
                end
                if facts.online then
                    return 0
                end
                return type(facts.seen) == "number"
                    and math.max(0, addon.MembershipCards.Day(now) - facts.seen) or nil
            end,
            nameOf = function(key)
                local live = members[key] or network:Members()[key]
                local raw = (live and live.name) or (partition:GetCharacter(key) or {}).name or key
                return normalizer:Display(raw) or raw
            end,
            online = function(key)
                local live = members[key] or network:Members()[key]
                return live ~= nil and live.online == true
            end,
        }
    end
    -- What an officer sees of who breaks a placement rule while browsing
    -- (the Roster's mark and the player panel's line): playerId -> the
    -- player's flags, or nil for a member or a single guild. Worked out
    -- whenever asked, so it follows rules and membership as they change.
    promotions.placementByPlayer = function()
        local inputs = selfIsOfficer() and promotions.placementInputs() or nil
        if inputs == nil then
            return nil
        end
        local byPlayer = {}
        local flags = addon.PlacementPolicy.Flags(inputs)
        local index
        for index = 1, #flags do
            local playerId = flags[index].playerId
            byPlayer[playerId] = byPlayer[playerId] or {}
            table.insert(byPlayer[playerId], flags[index])
        end
        return byPlayer
    end
    -- The Placement tab's Breaking a rule list for what's typed in its
    -- search and guild `name` (nil for All guilds): { rows, count (the
    -- players) }, or nil.
    promotions.placement = function(search, name)
        local inputs = promotions.placementInputs()
        if inputs == nil or not selfIsOfficer() then
            return nil
        end
        local partition = inputs.partition
        local flags = addon.PlacementPolicy.Flags(inputs)
        local needle = string.lower(search or "")
        local rows, players = {}, {}
        local count = 0
        local index
        for index = 1, #flags do
            local flagged = flags[index]
            local player = partition:GetPlayer(flagged.playerId) or {}
            local keys = partition:CharactersOf(flagged.playerId)
            local names = {}
            local whisper
            local keyIndex
            for keyIndex = 1, #keys do
                names[keyIndex] = inputs.nameOf(keys[keyIndex])
                if whisper == nil and inputs.online(keys[keyIndex]) then
                    whisper = names[keyIndex]
                end
            end
            local mainName = player.main and inputs.nameOf(player.main) or names[1]
            local alias = type(player.alias) == "string" and player.alias ~= "" and player.alias or nil
            local haystack = string.lower((alias or "") .. " " .. table.concat(names, " "))
            if (name == nil or flagged.guild == name)
                and (needle == "" or string.find(haystack, needle, 1, true) ~= nil)
            then
                if not players[flagged.playerId] then
                    players[flagged.playerId] = true
                    count = count + 1
                end
                table.insert(rows, {
                    playerId = flagged.playerId,
                    name = alias or mainName,
                    sub = tostring(mainName) .. " · " .. #keys .. (#keys == 1 and " character" or " characters"),
                    tag = inputs.tags[flagged.guild] or flagged.guild,
                    rankText = flagged.rankName,
                    reason = flagged.reason,
                    charactersText = flagged.charactersText,
                    whisper = whisper or mainName,
                })
            end
        end
        return { rows = rows, count = count }
    end
    -- The Placement tab's Rules, for the picked guild: { guild, ranks
    -- ({ { rank, text, alts, altDays, mainDays } }), home, mainInHome }.
    promotions.placementRules = function()
        local name, ours = promotions.guildOf(true)
        local requirements = requirementsOf(name)
        if name == nil or requirements == nil then
            return nil
        end
        local view = addon.fellowship.links() or {}
        local rules = requirements:Placement()
        local ranks = {}
        local names = promotions.rankNamesOf(name, ours)
        local index
        for index = 1, math.min(#names, addon.RankRequirements.MAX_RANK + 1) do
            local rule = rules[index - 1] or {}
            table.insert(ranks, { rank = index - 1, text = names[index], alts = rule.alts, altDays = rule.altDays,
                mainDays = rule.mainDays })
        end
        return { guild = name, ranks = ranks, home = view.home, mainInHome = view.mainInHome }
    end
    -- Sets the picked guild's placement rule `field` at `rank` to `value`
    -- (nil for no limit), shared like requirements.
    promotions.setPlacement = function(rank, field, value)
        return editRequirements(function(requirements, author, now)
            return requirements:SetPlacement(rank, field, value, author, now)
        end)
    end
    -- Sets whether alts are matched to `rank`.
    promotions.matchAlts = function(rank, on)
        return editRequirements(function(requirements, author, now)
            rank = editableRank(rank)
            if rank == nil then
                return nil, "the guild's ranks aren't known yet"
            end
            return requirements:SetMatchesAlts(rank, on == true, author, now)
        end)
    end
    -- Sets how many days a snooze lasts at `rank` (`days` as typed).
    promotions.snoozeDays = function(rank, days)
        return editRequirements(function(requirements, author, now)
            rank = editableRank(rank)
            if rank == nil then
                return nil, "the guild's ranks aren't known yet"
            end
            return requirements:SetSnoozeDays(rank, tonumber(days), author, now)
        end)
    end
    promotions.move = function(id, step)
        return editRequirements(function(requirements, author, now)
            return requirements:Move(id, step, author, now)
        end)
    end
    promotions.delete = function(id)
        return editRequirements(function(requirements, author, now)
            return requirements:Delete(id, author, now)
        end)
    end
    local LOG_REQUEST_SECONDS = 10 * 60
    local logRequestedAt
    requestGuildLog = function()
        local now = client:Timestamp()
        if guildLogOf() == nil or now == nil
            or (logRequestedAt ~= nil and now - logRequestedAt < LOG_REQUEST_SECONDS)
        then
            return
        end
        logRequestedAt = now
        client:RequestGuildEventLog()
    end
    readGuildLog = function()
        local log, normalizer = guildLogOf()
        local raw = log ~= nil and client:ReadGuildEventLog() or nil
        if raw == nil then
            return
        end
        local rankNames = client:GetGuildRankNames() or {}
        local events = addon.GuildLog.FromGameEntries(raw, client:Timestamp(), function(name)
            return normalizer:Key(name)
        end, function(rank)
            local index
            for index = 1, #rankNames do
                if rankNames[index] == rank then
                    return index - 1
                end
            end
            return nil
        end)
        local _, changed = log:RecordBatch(events)
        if changed[1] ~= nil then
            rosterController:RefreshGuildLog()
            shareLogEntries(changed)
            datesFromLog(changed)
        end
    end
    recordLiveMembership = function(kind, name)
        local log, normalizer = guildLogOf()
        local key = log ~= nil and normalizer:Key(name) or nil
        local now = client:Timestamp()
        if key == nil or now == nil then
            return
        end
        local eventType = kind == "join" and addon.GuildLog.JOIN or addon.GuildLog.LEAVE
        local _, changed = log:RecordLive(eventType, key, now, name)
        if changed[1] ~= nil then
            rosterController:RefreshGuildLog()
            shareLogEntries(changed)
            datesFromLog(changed)
        end
    end
    -- The other officers online: { key, name, rank }, as the live roster
    -- reports them.
    local function onlineOfficers()
        local guild, _, normalizer = rosterController:QuietContext()
        local officers = {}
        if guild == nil then
            return officers
        end
        local selfKey = rosterController:SelfKey()
        local key, member
        for key, member in pairs(rosterController:LiveMembers(normalizer)) do
            if member.online and key ~= selfKey and officerAuthority:IsOfficer(key) then
                table.insert(officers, { key = key, name = member.name, rank = member.rankIndex })
            end
        end
        -- In a steady order, whatever order the roster copy keeps.
        table.sort(officers, function(first, second)
            return first.key < second.key
        end)
        return officers
    end
    -- Officer-only messages go to the add-on officer channel and nowhere
    -- else, never whispered (whispering every officer was a flood, and a
    -- rank that can't listen isn't an officer now). A character whose rank
    -- can't speak in officer chat sends none; it still receives. `live`
    -- sends them live, as the probe's answers are.
    local function sendToOfficers(message, live)
        local canSpeak = comm:RankHasFlag(client:GetPlayerGuildRankIndex(), addon.Comm.OFFICER_CHAT_SPEAK_FLAG)
        if canSpeak ~= false then
            comm:SendOfficers(message, live)
        end
    end
    -- Guild Log entries this officer's add-on just recorded, as
    -- officer-only cards: they reach the other officers' add-ons alone.
    shareLogEntries = function(entries)
        local roster, author, now = rosterCardsOf(), rosterController:SelfKey(), client:Timestamp()
        if roster == nil or author == nil or now == nil then
            return
        end
        local cards = {}
        local index
        for index = 1, #entries do
            local card = addon.GuildLog.CardFor(entries[index], author, now)
            if not addon.GuildLog.Compacted(roster.store, card) and roster.store:Merge(card) then
                table.insert(cards, card)
                addon.GuildLog.Compact(roster.store, entries[index].character)
            end
        end
        cardSync:Send(cards)
    end
    -- Officer-only cards heard from other officers: log entries merge into
    -- this officer's log, ticks and snoozes into the checklists (stale ones
    -- are ignored there).
    officerCards = function(cards)
        local entries, ticked = {}, false
        local checks = promotions.checks()
        local index
        for index = 1, #cards do
            local card = cards[index]
            if card.k == addon.GuildLog.CARD_KIND then
                table.insert(entries, addon.GuildLog.EntryOf(card))
            elseif card.k == addon.PromotionChecks.CARD_KIND and checks ~= nil then
                local record = addon.PromotionChecks.RecordOf(card)
                if record ~= nil and checks:Apply(record, true) then
                    ticked = true
                end
            end
        end
        local log = guildLogOf()
        local roster = entries[1] ~= nil and rosterCardsOf() or nil
        if roster ~= nil then
            -- A better card heard may hold everything an older one does.
            local compacted = {}
            for index = 1, #entries do
                local character = entries[index] and entries[index].character
                if character ~= nil and not compacted[character] then
                    compacted[character] = true
                    addon.GuildLog.Compact(roster.store, character)
                end
            end
        end
        if entries[1] ~= nil and log ~= nil then
            local _, changed = log:Merge(entries)
            if changed ~= nil and changed[1] ~= nil then
                rosterController:RefreshGuildLog()
                datesFromLog(changed)
            end
        end
        if ticked then
            promotions.changed()
        end
    end
    -- This officer's log and ticks from before guild sync v2, as its own
    -- copy of their cards, so the officers' catch-up compares and carries
    -- them.
    officerToCards = function()
        local roster, author, now = rosterCardsOf(), rosterController:SelfKey(), client:Timestamp()
        local log = guildLogOf()
        if roster == nil or log == nil or author == nil or now == nil then
            return
        end
        local index
        if promotions.sourceChanged(roster.store, "log", log.entries, log:Revision(), author) then
            local entries = log:Entries()
            for index = 1, #entries do
                -- Only an entry no card holds yet is made one.
                if roster.store:Value(addon.GuildLog.CARD_KIND, addon.GuildLog.SubjectFor(entries[index])) == nil
                then
                    local card = addon.GuildLog.CardFor(entries[index], author, now)
                    if not addon.GuildLog.Compacted(roster.store, card) then
                        roster.store:Merge(card)
                    end
                end
            end
        end
        -- Copies held from before v1.3.1; heard cards are compacted as they
        -- arrive.
        addon.GuildLog.CompactOnce(roster.store)
        local checks = promotions.checks()
        if checks == nil then
            return
        end
        -- Only current ticks go: a rank change, or a date that starts a new
        -- stint at a rank, can change which those are.
        local _, partition, normalizer = rosterController:QuietContext()
        rosterController:LiveMembers(normalizer)
        if not promotions.sourceChanged(roster.store, "ticks", checks.saved, checks:Revision(),
            datesOf(partition):Revision(), rosterController:RosterVersion())
        then
            return
        end
        local records = checks:Snapshot()
        for index = 1, #records do
            roster.store:Merge(addon.PromotionChecks.CardFor(records[index]))
        end
    end
    -- Pings the officer channel only, so the officers it misses show.
    local function probeOfficerChannel()
        if guildLogOf() == nil then
            rosterController:Print("Only officers can probe the officer channel.")
            return
        end
        local id, sent = guildLogSync:Ping()
        if not sent then
            rosterController:Print("The officer channel couldn't be sent from here: this rank can't speak in" ..
                " officer chat, so officer-only data isn't sent (and never whispered).")
            return
        end
        rosterController:Print("Pinged the officer channel; answers in a few seconds.")
        local function report()
            local _, normalizer = guildLogOf()
            local lines = addon.GuildLogSync.ProbeLines(guildLogSync:Answers(id), onlineOfficers(), function(name)
                return normalizer and normalizer:Key(name)
            end)
            local index
            for index = 1, #lines do
                rosterController:Print(lines[index])
            end
        end
        if not client:After(addon.GuildLogSync.PROBE_SECONDS, report) then
            report()
        end
    end
    -- Whether the Ready flags reach the game's guild roster: how many
    -- characters are ready, whether the roster's rows are followed, and how
    -- many show a flag now. Changes nothing.
    local function probeReady()
        if not selfIsOfficer() then
            rosterController:Print("Only officers can probe the Ready flags.")
            return
        end
        local ready = promotions.readyKeys() or {}
        local count = 0
        local key
        for key in pairs(ready) do
            count = count + 1
        end
        rosterController:Print("Ready flag probe:")
        client:Print("  Ready for promotion: " .. count)
        -- The alts to promote to match, by name, A to Z.
        local match = promotions.matchKeys() or {}
        local _, partition, normalizer = rosterController:QuietContext()
        local matched = {}
        local rank
        for key, rank in pairs(match) do
            local character = partition and partition:GetCharacter(key)
            local name = character and normalizer:Display(character.name) or key
            table.insert(matched, name .. " to " .. promotions.rankName(rank))
        end
        table.sort(matched)
        client:Print("  Promote to match: " .. #matched)
        local matchIndex
        for matchIndex = 1, #matched do
            client:Print("    " .. matched[matchIndex])
        end
        local lines = guildNoteOverlay ~= nil and guildNoteOverlay:ReadyProbeLines() or { "No guild roster overlay" }
        local index
        for index = 1, #lines do
            client:Print("  " .. lines[index])
        end
    end
    -- /agf probe discord: every argument of the next five guild chat lines,
    -- discordInfo expanded, to check the Discord bridge's lines against
    -- DiscordBridge. Guild chat is watched from the first probe on.
    local discordProbe = addon.DiscordBridge.CreateProbe()
    local discordProbeWatching = false
    local function probeDiscord()
        if not discordProbeWatching then
            discordProbeWatching = client:ObserveGuildChatArguments(function(arguments)
                local lines = discordProbe:Take(arguments, function(value)
                    return client:IsSecretValue(value)
                end)
                local index
                for index = 1, #(lines or {}) do
                    client:Print("  " .. lines[index])
                end
            end)
        end
        if not discordProbeWatching then
            rosterController:Print("Discord probe: this client can't watch guild chat.")
            return
        end
        discordProbe:Start()
        rosterController:Print("Discord probe: printing every argument of the next "
            .. addon.DiscordBridge.PROBE_LINES .. " guild chat lines. Post one from Discord, then one in game.")
    end
    router:Register("probe",
        "check what the game reports to the add-on (probe: when the roster was last scanned and how many" ..
        " notes changed; probe sync:" ..
        " guild sync v2's cards per tier, their digest, the official roster's origin, and waiting" ..
        " requests; probe channel: how many messages the linked guilds' Fellowship channel takes;" ..
        " probe greater: how many the Greater Fellowship's public channel takes;" ..
        " probe log: the" ..
        " guild event log; probe officer: the officer channel; probe whispers: what the add-on whispered, held back and hid since login; probe ranks: each rank's officer flags and who counts as an officer; probe ready: the Ready flags on the game's" ..
        " guild roster; officers; probe player <name or" ..
        " alias>: a player's alias, links and Discord, with who" ..
        " set each and when, and its logged changes; probe greet: your greet weight and how long it holds your" ..
        " prompts back, who came online lately and why each got a prompt or not, and the Greetings card; probe realm: the realm or region your guild's data is kept under; probe lfg: the Guild" ..
        " LFG Board's zone levels and listings; probe menu: which of the game's right-click menus have Open in" ..
        " Guild Fellowship; probe discord: every argument of the next five guild chat lines, discordInfo" ..
        " expanded)",
        function(arguments)
            local what = string.match(arguments or "", "^%s*(%S*)")
            what = string.lower(what or "")
            if what == "" or what == "scan" then
                rosterController:Print("Roster scan probe:")
                local lines = rosterController:ScanProbeLines()
                local index
                for index = 1, #lines do
                    client:Print("  " .. lines[index])
                end
                if what == "" then
                    client:Print("  Also: " .. addon.Identity.slashCommand ..
                        " probe sync, probe channel, probe greater, probe log," ..
                        " probe officer, probe ranks, probe whispers, probe ready, probe player <name>, probe greet, probe realm," ..
                        " probe lfg, probe menu or probe discord.")
                end
                return
            end
            if what == "player" then
                local _, partition, normalizer = rosterController:QuietContext()
                if partition == nil then
                    rosterController:Print("Not in a guild.")
                    return
                end
                local query = string.match(arguments or "", "^%s*%S+%s+(.-)%s*$")
                local ids = addon.PlayerAudit.FindPlayers(partition, query, function(name)
                    return normalizer:Key(name)
                end)
                if ids[1] == nil then
                    rosterController:Print("Use " .. addon.Identity.slashCommand ..
                        " probe player <character name or alias>; no player matches " ..
                        (query and query ~= "" and ('"' .. query .. '"') or "nothing") .. ".")
                    return
                end
                rosterController:Print("Player probe:")
                local function nameOf(key)
                    local character = type(key) == "string" and partition:GetCharacter(key) or nil
                    return normalizer:Display((character and character.name) or key) or tostring(key)
                end
                local index, lineIndex
                for index = 1, #ids do
                    local lines = addon.PlayerAudit.ProbeLines(partition, ids[index], {
                        name = nameOf,
                        formatTime = function(timestamp)
                            return client:FormatDateTime(timestamp)
                        end,
                    })
                    for lineIndex = 1, #lines do
                        client:Print("  " .. lines[lineIndex])
                    end
                end
                return
            end
            if what == "channel" then
                rosterController:Print("Fellowship channel probe: listening for " ..
                    addon.FellowshipNetwork.PROBE_SECONDS .. " seconds.")
                addon.fellowship.network:Probe(function(lines)
                    local index
                    for index = 1, #lines do
                        client:Print("  " .. lines[index])
                    end
                end)
                return
            end
            if what == "greater" then
                rosterController:Print("Greater Fellowship channel probe: listening for " ..
                    addon.GreaterFellowshipNetwork.PROBE_SECONDS .. " seconds.")
                addon.fellowship.greaterNetwork:Probe(function(lines)
                    local index
                    for index = 1, #lines do
                        client:Print("  " .. lines[index])
                    end
                end)
                return
            end
            if what == "sync" then
                rosterController:Print("Guild sync v2 probe:")
                local lines = cardSync:ProbeLines(function(timestamp)
                    return client:FormatDateTime(timestamp)
                end)
                local index
                for index = 1, #lines do
                    client:Print("  " .. lines[index])
                end
                return
            end
            if what == "officer" then
                probeOfficerChannel()
                return
            end
            if what == "whispers" then
                rosterController:Print("Whisper probe:")
                local lines = comm:WhisperProbeLines()
                local index
                for index = 1, #lines do
                    client:Print("  " .. lines[index])
                end
                return
            end
            if what == "ranks" then
                local online = {}
                local guild, _, normalizer = rosterController:QuietContext()
                if guild ~= nil then
                    local selfKey = rosterController:SelfKey()
                    local key, member
                    for key, member in pairs(rosterController:LiveMembers(normalizer)) do
                        if member.online and key ~= selfKey then
                            table.insert(online, { name = member.name, rank = member.rankIndex })
                        end
                    end
                end
                rosterController:Print("Officer ranks probe:")
                local lines = addon.OfficerAuthority.ProbeLines(officerAuthority, {
                    selfRank = client:GetPlayerGuildRankIndex(),
                    rankNames = client:GetGuildRankNames() or {},
                    online = online,
                    lastScan = {
                        flagReads = addon.PerfCounters.Get("rankFlagReads") - addon.scanTail.last.baseReads,
                        steps = addon.PerfCounters.Get("orphanSteps") - addon.scanTail.last.baseSteps,
                        longestMs = addon.scanTail.last.longestMs,
                        held = addon.scanTail.held,
                    },
                })
                local index
                for index = 1, #lines do
                    client:Print("  " .. lines[index])
                end
                return
            end
            if what == "ready" then
                probeReady()
                return
            end
            if what == "realm" then
                rosterController:Print("Realm probe:")
                local guild = client:GetGuildIdentity()
                if client:RealmIsRegion() then
                    client:Print("  This client hides realm names, so the region stands in for the realm: " ..
                        tostring(client:GetRegionName() or "none reported") .. ".")
                end
                client:Print("  Guild: " .. (guild and (guild.name .. ", realm " .. guild.realm) or "unknown") .. ".")
                local current, partition = rosterController:QuietContext()
                client:Print("  Saved data: " .. (current and partition.key or tostring(partition)) .. ".")
                local moved, kept = persistence:HomeRealmMoves()
                if moved > 0 then
                    client:Print("  Moved to the region this session: " .. moved .. " guild(s).")
                end
                if kept[1] ~= nil then
                    client:Print("  Left under the old realm, because the region's key was taken: " ..
                        table.concat(kept, ", ") .. ".")
                end
                return
            end
            if what == "lfg" then
                probeLfg()
                return
            end
            if what == "menu" then
                rosterController:Print("Right-click menu probe:")
                local lines = friendsUi.menu:ProbeLines()
                local index
                for index = 1, #lines do
                    client:Print("  " .. lines[index])
                end
                return
            end
            if what == "discord" then
                probeDiscord()
                return
            end
            if what == "greet" then
                rosterController:Print("Greet weight probe:")
                local lines = guildGreet:WeightProbeLines(client:Timestamp())
                local index
                for index = 1, #lines do
                    client:Print("  " .. lines[index])
                end
                -- Whether guildmates who came online got a prompt, and the
                -- Greetings card's state.
                rosterController:Print("Greet prompts probe:")
                lines = guildGreet:ArrivalProbeLines(client:Timestamp())
                for index = 1, #lines do
                    client:Print("  " .. lines[index])
                end
                lines = greetPrompts:ProbeLines()
                for index = 1, #lines do
                    client:Print("  " .. lines[index])
                end
                return
            end
            if what ~= "log" then
                rosterController:Print("Use " .. addon.Identity.slashCommand .. " probe sync, " ..
                    addon.Identity.slashCommand .. " probe channel, " ..
                    addon.Identity.slashCommand .. " probe greater, " ..
                    addon.Identity.slashCommand .. " probe log, " ..
                    addon.Identity.slashCommand .. " probe officer, " .. addon.Identity.slashCommand ..
                    " probe ranks, " .. addon.Identity.slashCommand .. " probe whispers, " .. addon.Identity.slashCommand ..
                    " probe ready, " ..
                    addon.Identity.slashCommand .. " probe player <name>, " ..
                    addon.Identity.slashCommand .. " probe greet, " ..
                    addon.Identity.slashCommand .. " probe lfg, " ..
                    addon.Identity.slashCommand .. " probe menu or " ..
                    addon.Identity.slashCommand .. " probe discord.")
                return
            end
            if guildLogOf() == nil then
                rosterController:Print("Only officers can probe the guild event log.")
                return
            end
            client:RequestGuildEventLog()
            local function report()
                local present = client:GuildEventLogCalls()
                local calls = {}
                local index
                for index = 1, #addon.Compatibility.EVENT_LOG_CALLS do
                    local name = addon.Compatibility.EVENT_LOG_CALLS[index]
                    table.insert(calls, { name = name, present = present[name] })
                end
                rosterController:Print("Guild event log probe:")
                local lines = addon.GuildLog.ProbeLines(calls, client:ReadGuildEventLog(), 5)
                for index = 1, #lines do
                    client:Print("  " .. lines[index])
                end
            end
            -- The log the game sends back takes a moment to arrive.
            if not client:After(2, report) then
                report()
            end
        end, { hidden = true })
    -- Guild sync v2: a card's author is judged once, as the roster stands
    -- when it arrives.
    local cardRules = addon.CardRules.Create({
        -- An officer of any linked guild (OfficerAuthority).
        isOfficer = function(key)
            return officerAuthority:IsOfficer(key)
        end,
        now = function()
            return client:Timestamp()
        end,
        origin = function()
            local roster = rosterCardsOf()
            return roster and roster.store:Get(addon.CardRules.KIND_ORIGIN, addon.CardRules.ORIGIN_SUBJECT)
        end,
        -- A character of ours that hasn't left (another linked guild's
        -- aren't).
        isMember = function(key)
            local guild, partition = rosterController:QuietContext()
            local character = guild ~= nil and partition:GetCharacter(key) or nil
            return character ~= nil and character.departed == nil and partition:GuildOf(key) == guild.name
        end,
        ourGuild = function()
            local guild = rosterController:QuietContext()
            return guild and guild.name or nil
        end,
        -- Both characters' mates cards list each other (AccountMates).
        sameAccount = function(a, b)
            local roster = rosterCardsOf()
            return roster ~= nil and addon.RequestEngine.SameAccount(roster.store, a, b)
        end,
        compacted = function(card, alongside)
            local roster = rosterCardsOf()
            return roster ~= nil and addon.GuildLog.Compacted(roster.store, card, alongside)
        end,
    })
    -- Every member's guild note, from the live roster: key -> text.
    liveNotes = function()
        local guild, _, normalizer = rosterController:QuietContext()
        local notes = {}
        if guild == nil then
            return notes
        end
        local key, member
        for key, member in pairs(rosterController:LiveMembers(normalizer)) do
            if type(member.note) == "string" and member.note ~= "" then
                notes[key] = member.note
            end
        end
        return notes
    end
    -- Guild notes as requests: names in them are exact character names.
    noteInboxOf = function(roster)
        local _, _, normalizer = rosterController:QuietContext()
        return addon.NoteInbox.Create(roster, {
            keyOf = function(name)
                local key = normalizer and normalizer:Key(name)
                return key ~= nil and roster.partition:GetCharacter(key) ~= nil and key or nil
            end,
            twoPartNames = clientProfile.nameRules.twoPartNames == true,
        })
    end
    local function migrationOf(roster)
        return addon.Migration.Create(roster, {
            isOfficer = function(key)
                return officerAuthority:IsOfficer(key)
            end,
            now = function()
                return client:Timestamp()
            end,
            notes = liveNotes,
            inbox = noteInboxOf(roster),
        })
    end
    -- An officer's add-on re-signs the cards of officers who were demoted or
    -- left, so new installs still accept them: at once while the guild's
    -- officers' data is alive, else (its only officers are gone) after
    -- asking this new officer once.
    local adoptPrompt = addon.AdoptPrompt.Create(client)
    addon.adoptPrompt = adoptPrompt
    -- Adoption and note handling wait out combat and instances (a scan
    -- tail in the middle of a dungeon run was costly): held back, they are
    -- marked pending and run once, when combat ends or the player leaves
    -- the instance.
    do
    local function scanTailBlock()
        if comm:IsBusy() then
            return "combat"
        elseif client:IsInInstance() then
            return "instance"
        end
        return nil
    end
    local function holdScanTail()
        local why = scanTailBlock()
        if why == nil then
            return false
        end
        if addon.scanTail.held == nil then
            addon.PerfCounters.Bump("tailsDeferred")
        end
        addon.scanTail.held = why
        addon.scanTail.last.held = why
        return true
    end
    addon.scanTail.hold = holdScanTail
    -- What the last finished scan's tail cost, for `/agf probe ranks`.
    local function trackedPerf()
        return {
            Bump = addon.PerfCounters.Bump,
            Max = function(name, value)
                addon.PerfCounters.Max(name, value)
                if name == "longestStepMs" and type(value) == "number" and value > addon.scanTail.last.longestMs then
                    addon.scanTail.last.longestMs = value
                end
            end,
        }
    end
    -- One pass over the held cards: the guild's context worked out once,
    -- stepped inside the sync worker's frame budget.
    -- `skipRoster`: before the guild's official roster exists, only cards
    -- that don't change the roster are adopted; the others wait for it.
    local function adoptionPass(skipRoster)
        local guild, partition = rosterController:QuietContext()
        local context = guild ~= nil and { guild = guild, partition = partition } or nil
        return {
            skipRoster = skipRoster == true,
            isOfficer = function(key)
                return officerAuthority:IsOfficer(key, context)
            end,
            checkpoint = cardSync:checkpointer(),
            nowMs = function()
                return client:PreciseMilliseconds()
            end,
            perf = trackedPerf(),
        }
    end
    local adoptQueued = false
    adoptOrphans = function()
        if holdScanTail() then
            return
        end
        local roster = rosterCardsOf()
        local selfKey, now = rosterController:SelfKey(), client:Timestamp()
        if roster == nil or not cardSync.caughtUp or selfKey == nil or now == nil
            or not officerAuthority:IsOfficer(selfKey) or adoptQueued
        then
            return
        end
        adoptQueued = true
        -- Both checks run as background steps; adoption starts after both.
        cardSync:Queue(function()
            adoptQueued = false
            -- Combat or an instance began while it waited its turn: held
            -- again, to run once the player is out.
            if holdScanTail() then
                return
            end
            local current = rosterCardsOf()
            if current == nil then
                return
            end
            local skipRoster = not current:Active()
            local orphans = cardRules:Orphans(current.store, adoptionPass(skipRoster))
            if orphans[1] == nil then
                return
            end
            local live = cardRules:HasLiveOfficerCards(current.store, adoptionPass())
            local function adopt()
                local latest = rosterCardsOf()
                local at = client:Timestamp()
                if latest == nil or at == nil then
                    return
                end
                local cards = cardRules:Adopt(latest.store, selfKey, at, adoptionPass(not latest:Active()))
                if cards[1] ~= nil then
                    cardSync:Publish(cards)
                    if latest:Active() then
                        latest:Restore()
                    end
                    rosterController:Invalidate()
                    rosterController:Print("Adopted " .. #cards .. " guild sync card" .. (#cards == 1 and "" or "s")
                        .. " from former officers.")
                end
            end
            if live then
                adopt()
            elseif not current.partition:AdoptionAsked(selfKey) and adoptPrompt:Ask(#orphans, adopt) then
                -- Asked once: only when the question could show.
                current.partition:MarkAdoptionAsked(selfKey)
            end
        end)
    end
    addon.scanTail.run = function()
        addon.scanTail.last.held = nil
        adoptOrphans()
        handleNotes()
    end
    -- Combat ended, or an instance was left: the held run goes, once.
    addon.scanTail.resume = function()
        if addon.scanTail.held == nil then
            return
        end
        local why = scanTailBlock()
        if why ~= nil then
            addon.scanTail.held = why
            addon.scanTail.last.held = why
            return
        end
        addon.scanTail.held = nil
        addon.scanTail.last.held = nil
        adoptOrphans()
        handleNotes()
    end
    end
    -- An officer's add-on makes every new request in the guild's notes
    -- official, as for add-on requests: after catching up, on cards.
    handleNotes = function()
        if addon.scanTail.hold() then
            return
        end
        local roster = rosterCardsOf()
        local selfKey, now = rosterController:SelfKey(), client:Timestamp()
        if roster == nil or not cardSync.caughtUp or selfKey == nil or now == nil
            or not officerAuthority:IsOfficer(selfKey) or not roster:Active()
        then
            return
        end
        local cards = noteInboxOf(roster):Handle(liveNotes(), selfKey, now, addon.fellowship.notes())
        if cards[1] ~= nil then
            noteVersion = noteVersion + 1
            cardSync:Publish(cards)
            roster:Rebuild(selfKey, now, "local")
            rosterController:Invalidate()
        end
    end
    rosterCardsOf = function()
        local guild, partition = rosterController:QuietContext()
        if guild == nil then
            return nil
        end
        return addon.RosterCards.Create(partition, addon.CardStore.Create(partition:GetCards()),
            rosterController:SelfKey())
    end
    -- A member takes back `character`'s request of kind `what` (naming
    -- `target`, for a link or split) before any officer's add-on applies it.
    withdrawRequest = function(character, what, target)
        local roster, now = rosterCardsOf(), client:Timestamp()
        local card = roster and now and addon.Requests.Create(roster):Withdraw(character, what, now, target)
        if card == nil then
            return false
        end
        cardSync:Send({ card })
        if roster:Active() then
            roster:Restore()
        end
        rosterController:Invalidate()
        return true
    end
    -- A member's Set alias… or Declare as my main, made on their own side:
    -- sent as a request any officer's add-on makes official.
    local REQUESTS = {
        SetAlias = addon.RequestEngine.WHAT_ALIAS,
        SetDeclared = addon.RequestEngine.WHAT_DECLARED,
        -- Link as alt of… and Split off as own player, proven by account
        -- mates (AccountMates).
        SetMainPlayer = addon.RequestEngine.WHAT_LINK,
        Detach = addon.RequestEngine.WHAT_SPLIT,
    }
    askFor = function(roster, operation, key, argument, author, now)
        local what = REQUESTS[operation]
        if what == nil then
            return
        end
        local text = ""
        if what == addon.RequestEngine.WHAT_ALIAS then
            local character = roster.partition:GetCharacter(key)
            local player = character and roster.partition:GetPlayer(character.player)
            text = player and player.alias or ""
        elseif what == addon.RequestEngine.WHAT_DECLARED then
            text = argument == true and key or ""
        elseif what == addon.RequestEngine.WHAT_LINK then
            -- The player joined, named by its main.
            local player = roster.partition:GetPlayer(argument)
            if player == nil then
                return
            end
            text = player.main
        end
        local card = addon.Requests.Create(roster):Ask(author, what, key, text, now)
        if card ~= nil then
            cardSync:Send({ card })
        end
        if roster:Active() then
            roster:Restore()
        end
    end
    -- An officer's add-on applies every waiting request, once it has
    -- caught up with the guild and the guild has an official roster.
    local function handleRequests(roster)
        local selfKey, now = rosterController:SelfKey(), client:Timestamp()
        if not cardSync.caughtUp or selfKey == nil or now == nil or not officerAuthority:IsOfficer(selfKey)
            or not roster:Active()
        then
            return
        end
        local cards, changes = addon.Requests.Create(roster):Handle(selfKey, now)
        if cards[1] ~= nil then
            cardSync:Publish(cards)
            roster:Rebuild(selfKey, now, "local")
            rosterController:Invalidate()
        end
        -- A Discord ID the bridge replaced, or an alt it linked, goes in the
        -- Guild Log.
        local log = guildLogOf()
        if log ~= nil and changes[1] ~= nil then
            local events = {}
            local index
            for index = 1, #changes do
                local change = changes[index]
                local character = roster.partition:GetCharacter(change.character)
                local event = { character = change.character, name = character and character.name or nil,
                    at = now, tolerance = addon.GuildLog.LIVE_TOLERANCE, source = addon.GuildLog.SOURCE_LIVE }
                if change.type == "link" then
                    local into = roster.partition:GetCharacter(change.into)
                    event.type, event.actor, event.actorName = addon.GuildLog.DISCORD_LINK, change.into,
                        into and into.name or nil
                    event.to = change.discordId
                else
                    -- No actor: any officer's add-on may record the bridge's
                    -- change, and every record of it is the same entry.
                    event.type, event.from, event.to = addon.GuildLog.DISCORD, change.from, change.to
                end
                table.insert(events, event)
            end
            local _, changed = log:RecordBatch(events)
            if changed[1] ~= nil then
                rosterController:RefreshGuildLog()
                shareLogEntries(changed)
            end
        end
        -- A character two accounts claim needs a person.
        local index
        for index = 1, #cards do
            local card = cards[index]
            local _, reason, value = addon.RequestEngine.ParseReceipt(card.k == addon.CardRules.KIND_RECEIPT
                and card.v or nil)
            if reason == addon.RequestEngine.REASON_CLAIMED_TWICE then
                local target, anchor = addon.RequestEngine.ParseValue(value)
                rosterController:Print("A request needs an officer: " .. tostring(target) ..
                    (anchor ~= "" and (" as an alt of " .. tostring(anchor)) or " as its own player") ..
                    " wasn't applied, because two WoW accounts list that character. Set it by hand if it's right.")
            end
        end
    end
    discordVerification = function()
        local roster = rosterCardsOf()
        if roster == nil then
            return nil
        end
        local sightings = addon.DiscordSightings.Create(roster)
        return function(playerId)
            return sightings:Verification(playerId)
        end
    end
    discordReviews = function()
        local roster, selfKey = rosterCardsOf(), rosterController:SelfKey()
        local _, _, normalizer = rosterController:QuietContext()
        if roster == nil or normalizer == nil or selfKey == nil or not officerAuthority:IsOfficer(selfKey) then
            return {}
        end
        local sightings = addon.DiscordSightings.Create(roster)
        local function name(key)
            local character = roster.partition:GetCharacter(key)
            local raw = character and character.name or key
            return normalizer:Display(raw) or raw
        end
        local offers = sightings:Offers()
        local index
        for index = 1, #offers do
            local text = sightings:OfferText(offers[index], name, function(at)
                return client:FormatDateTime(at)
            end)
            local field, value
            for field, value in pairs(text) do
                offers[index][field] = value
            end
        end
        return offers
    end
    -- A guild chat line the Discord bridge posted: a sighting of its player
    -- (DiscordSightings), sent at once; an officer's add-on applies the
    -- bridge request it may make right away.
    observeDiscordLine = function(message, sender, discordInfo)
        local roster, selfKey, now = rosterCardsOf(), rosterController:SelfKey(), client:Timestamp()
        local _, _, normalizer = rosterController:QuietContext()
        if roster == nil or selfKey == nil or now == nil or normalizer == nil then
            return
        end
        local bridged = addon.DiscordBridge.Classify(message, sender, discordInfo, {
            isSecret = function(value)
                return client:IsSecretValue(value)
            end,
        })
        if bridged == nil then
            return
        end
        local cards = addon.DiscordSightings.Create(roster, { normalizer = normalizer }):Observe(bridged, selfKey, now)
        if cards[1] ~= nil then
            cardSync:Send(cards)
            handleRequests(roster)
            rosterController:Invalidate()
        end
    end
    -- Tells the member how their requests went, once each, even when an
    -- officer's add-on handled them while they were offline.
    local function tellOutcomes(roster)
        local selfKey = rosterController:SelfKey()
        if selfKey == nil then
            return
        end
        local outcomes = addon.Requests.Create(roster):Outcomes(selfKey)
        local _, _, normalizer = rosterController:QuietContext()
        local function name(key)
            local character = roster.partition:GetCharacter(key)
            local raw = character and character.name or key
            return normalizer and normalizer:Display(raw) or raw
        end
        local index
        for index = 1, #outcomes do
            local outcome = outcomes[index]
            local text = addon.RequestEngine.Describe(outcome.request, name)
            if outcome.status == addon.RequestEngine.STATUS_APPLIED then
                rosterController:Print("Saved to the guild: " .. text .. ".")
            else
                rosterController:Print("Not saved to the guild: " .. text .. " ("
                    .. tostring(addon.RequestEngine.REASONS[outcome.reason] or outcome.reason) .. ").")
            end
        end
    end
    -- Setting and welcomed cards heard from guildmates: their author was
    -- judged an officer when they arrived.
    settingCards = function(cards)
        local selfKey = rosterController:SelfKey()
        local recruitChanged, welcomeChanged = false, false
        local index
        for index = 1, #cards do
            local card = cards[index]
            if card.k == addon.RecruitConfig.CARD_KIND then
                local scope, name, entry = addon.RecruitConfig.EntryOf(card)
                if scope == "recruit" and guildRecruit:Config():Apply(name, entry, true) then
                    recruitChanged = true
                elseif scope == "welcome" then
                    local config = guildWelcome:Config()
                    if config ~= nil and config:Apply(name, entry, true) then
                        welcomeChanged = true
                    end
                elseif scope == addon.SlowModeConfig.SCOPE then
                    slowModeConfig:Apply(name, entry)
                end
            elseif card.k == addon.GuildWelcome.CARD_KIND then
                local key, record = addon.GuildWelcome.RecordOf(card)
                if key ~= nil and not guildWelcome:IsWelcomed(key) and guildWelcome:MarkWelcomed(key, record.at,
                    record.by) and record.by ~= selfKey
                then
                    guildMail:OnWelcomedElsewhere(key, record.main)
                end
            end
        end
        if recruitChanged then
            guildRecruit:Refresh()
        end
        if welcomeChanged then
            guildMail:OnWelcomeChanged()
        end
    end
    -- The Fellowship (FellowshipLinks): our guild's officers' cards, plus
    -- those of any other guild on this realm the account has saved. Its
    -- settings (channel, home, tags) are only those our Fellowship's
    -- guilds hold, never another Fellowship's on the same account.
    -- Worked out again only when a fellowship card changed: the Greater
    -- Fellowship asks for every message heard. Read-only for callers.
    addon.fellowship.links = function()
        local guild = rosterController:QuietContext()
        local store = rosterController:Store()
        if guild == nil or store == nil then
            return nil
        end
        return addon.FellowshipLinks.RealmView(store, guild)
    end
    -- The Greater Fellowship (PartnerLinks): the Join switch, our partners
    -- and their state, from our Fellowship's cards and the presences heard
    -- on the public channel. Nil outside a guild.
    addon.fellowship.partners = function()
        local view = addon.fellowship.links()
        if view == nil then
            return nil
        end
        local network = addon.fellowship.greaterNetwork
        return addon.PartnerLinks.Resolve(view, view.cards, network ~= nil and network:Presences() or {})
    end
    -- The Greater Fellowship page's view.
    addon.fellowship.greaterView = function()
        return addon.GreaterFellowshipViewModel.Build({
            state = addon.fellowship.partners(),
            canEdit = selfIsOfficer(),
            formatDate = function(at)
                return client:FormatDate(at)
            end,
            hidden = lfgJoin.hiddenGuilds(),
            nameOf = function(key)
                local _, partition = rosterController:QuietContext()
                local character = partition and partition:GetCharacter(key) or nil
                return character and character.name or string.match(key, "^[^%-]+") or key
            end,
        })
    end
    addon.fellowship.greaterSwitch = function(on)
        local done, reason = addon.fellowship.write(function(_, author, now)
            return addon.PartnerLinks.GreaterCard(on, author, now)
        end)
        if not done then
            addon.fellowship.tell("Couldn't change the Greater Fellowship: " .. tostring(reason) .. ".")
        end
        return done
    end
    addon.fellowship.addPartner = function(typed)
        local name = addon.FellowshipLinks.Tidy(typed)
        if name == nil then
            addon.fellowship.tell("Type the guild's name exactly as it shows in game.")
            return false
        end
        local view = addon.fellowship.links()
        if view ~= nil and view.linked[name] then
            addon.fellowship.tell(name .. " is in your Fellowship already.")
            return false
        end
        if addon.fellowship.partnersFull(name) then
            return false
        end
        local done, reason = addon.fellowship.write(function(_, author, now)
            return addon.PartnerLinks.PartnerCard(name, true, author, now)
        end)
        if not done then
            addon.fellowship.tell("Couldn't add " .. name .. ": " .. tostring(reason) .. ".")
        end
        return done
    end
    -- True (and says so) when listing `name` would pass the most partner
    -- guilds a presence can name, which partners would refuse.
    addon.fellowship.partnersFull = function(name)
        local state = addon.fellowship.partners()
        local listed = state ~= nil and state.listed or {}
        local index
        for index = 1, #listed do
            if listed[index] == name then
                return false
            end
        end
        if #listed < addon.GreaterFellowshipNetwork.MAX_GUILDS then
            return false
        end
        addon.fellowship.tell("Your Fellowship lists " .. addon.GreaterFellowshipNetwork.MAX_GUILDS
            .. " partner guilds, the most it can. Remove one first.")
        return true
    end
    -- Accepts `name`'s request (or an ignored one): lists it as a partner,
    -- and stops ignoring it.
    addon.fellowship.acceptPartner = function(name)
        if addon.fellowship.partnersFull(name) then
            return false
        end
        local state = addon.fellowship.partners()
        local done, reason = addon.fellowship.write(function(_, author, now)
            return addon.PartnerLinks.PartnerCard(name, true, author, now)
        end)
        if not done then
            addon.fellowship.tell("Couldn't accept " .. tostring(name) .. ": " .. tostring(reason) .. ".")
            return false
        end
        local index
        for index = 1, #((state and state.ignored) or {}) do
            if state.ignored[index].name == name then
                addon.fellowship.write(function(_, author, now)
                    return addon.PartnerLinks.IgnoredCard(name, false, author, now)
                end)
            end
        end
        return true
    end
    -- Ignores `name`'s request, for every officer in the Fellowship.
    addon.fellowship.ignorePartner = function(name)
        local done, reason = addon.fellowship.write(function(_, author, now)
            return addon.PartnerLinks.IgnoredCard(name, true, author, now)
        end)
        if not done then
            addon.fellowship.tell("Couldn't ignore " .. tostring(name) .. ": " .. tostring(reason) .. ".")
        end
        return done
    end
    -- Stops listing partner `name`, and every other guild of its
    -- Fellowship we list.
    addon.fellowship.removePartner = function(name)
        local state = addon.fellowship.partners()
        if state == nil then
            return false
        end
        local listed = {}
        local index
        for index = 1, #state.listed do
            listed[state.listed[index]] = true
        end
        local names = { name }
        for index = 1, #state.partners do
            local row = state.partners[index]
            if row.name == name then
                names = row.guilds
            end
        end
        local done = false
        for index = 1, #names do
            if listed[names[index]] then
                local removed, reason = addon.fellowship.write(function(_, author, now)
                    return addon.PartnerLinks.PartnerCard(names[index], false, author, now)
                end)
                if not removed then
                    addon.fellowship.tell("Couldn't remove " .. names[index] .. ": " .. tostring(reason) .. ".")
                end
                done = done or removed
            end
        end
        return done
    end
    -- The other linked guilds' public notes (from their membership cards),
    -- key -> text: their `Confirm:`s count here.
    addon.fellowship.notes = function()
        local notes = {}
        local key, member
        for key, member in pairs(addon.fellowship.network:Members()) do
            if type(member.note) == "string" and member.note ~= "" then
                notes[key] = member.note
            end
        end
        return notes
    end
    -- What the Roster and player panel show of linked guilds: { guilds (the
    -- linked guilds' names, ours first), tags (name -> tag) }, or nil
    -- while only one guild is linked.
    addon.fellowship.roster = function()
        local view = addon.fellowship.links()
        if view == nil or view.linkedCount < 2 then
            return nil
        end
        local guilds, tags = { view.ours }, {}
        local index
        for index = 1, #view.guilds do
            local guild = view.guilds[index]
            tags[guild.name] = guild.tag
            if guild.status == addon.FellowshipLinks.STATUS_LINKED then
                table.insert(guilds, guild.name)
            end
        end
        return { guilds = guilds, tags = tags }
    end
    -- ... and for the Settings tab, who may edit it and how many players
    -- this guild has.
    addon.fellowship.view = function()
        local links = addon.fellowship.links()
        if links == nil then
            return nil
        end
        -- A copy: the links view is shared.
        local view = {}
        local name, value
        for name, value in pairs(links) do
            view[name] = value
        end
        local _, partition = rosterController:QuietContext()
        view.canEdit = selfIsOfficer()
        local players = {}
        local count = 0
        -- Only this guild's: a Fellowship's partition holds the others'.
        partition:EachCharacter(function(key, character)
            if not players[character.player] and character.departed == nil and partition:GuildOf(key) == view.ours
            then
                players[character.player] = true
                count = count + 1
            end
        end)
        view.players = count > 0 and count or nil
        return view
    end
    -- Writes and sends a fellowship card made by `make(guildName, author,
    -- now)`. False and why not when it can't be.
    addon.fellowship.write = function(make)
        local guild = rosterController:QuietContext()
        local roster, author, now = rosterCardsOf(), rosterController:SelfKey(), client:Timestamp()
        if guild == nil or roster == nil or author == nil or now == nil then
            return false, "the roster isn't ready yet"
        end
        if not selfIsOfficer() then
            return false, "only officers can change the Fellowship"
        end
        local card = make(guild.name, author, now)
        -- A second edit in the same second still replaces the first.
        local held = card and roster.store:Get(card.k, card.s)
        if held ~= nil and held.v ~= card.v and held.t >= card.t then
            card.t = held.t + 1
            card.g = card.t
        end
        if card == nil or not roster.store:Merge(card) then
            return false, "nothing changed"
        end
        -- Sent first, over the channel too while it's joined, so an unlink
        -- reaches the other guilds; then it takes effect here (our own
        -- echo is never heard).
        cardSync:Send({ card })
        addon.fellowship.refresh()
        return true
    end
    addon.fellowship.tell = function(text)
        client:Print(addon.Identity.chatPrefix .. " " .. text)
    end
    addon.fellowship.add = function(typed)
        local name = addon.FellowshipLinks.Tidy(typed)
        if name == nil then
            addon.fellowship.tell("Type the guild's name exactly as it shows in game.")
            return false
        end
        local view = addon.fellowship.view()
        if view ~= nil and name == view.ours then
            addon.fellowship.tell("That's this guild.")
            return false
        end
        local done, reason = addon.fellowship.write(function(ours, author, now)
            return addon.FellowshipLinks.ListCard(ours, name, true, author, now)
        end)
        if not done then
            addon.fellowship.tell("Couldn't add " .. name .. ": " .. tostring(reason) .. ".")
        end
        return done
    end
    addon.fellowship.list = function(name, listed)
        local done, reason = addon.fellowship.write(function(ours, author, now)
            return addon.FellowshipLinks.ListCard(ours, name, listed, author, now)
        end)
        if not done then
            addon.fellowship.tell("Couldn't change " .. tostring(name) .. ": " .. tostring(reason) .. ".")
        end
        return done
    end
    addon.fellowship.home = function(name)
        return addon.fellowship.write(function(_, author, now)
            return addon.FellowshipLinks.HomeCard(name, author, now)
        end)
    end
    addon.fellowship.tag = function(name, typed)
        local tag = string.gsub(string.gsub(typed or "", "^%s+", ""), "%s+$", "")
        if tag == "" then
            tag = addon.FellowshipLinks.DefaultTag(name)
        end
        if not addon.FellowshipLinks.IsTag(tag) then
            addon.fellowship.tell("A tag is 1 to " .. addon.FellowshipLinks.MAX_TAG .. " letters.")
            return false
        end
        return addon.fellowship.write(function(_, author, now)
            return addon.FellowshipLinks.TagCard(name, tag, author, now)
        end)
    end
    addon.fellowship.mainInHome = function(on)
        return addon.fellowship.write(function(_, author, now)
            return addon.FellowshipLinks.MainInHomeCard(on, author, now)
        end)
    end
    -- Fellowship cards heard from guildmates: the tab shows them, and the
    -- channel follows. Membership cards: the other guilds' members change.
    -- Returns how many characters the membership apply added or changed.
    addon.fellowship.cards = function(cards)
        local index
        for index = 1, #cards do
            if cards[index].k == addon.FellowshipLinks.KIND then
                if addon.fellowship.tab ~= nil then
                    addon.fellowship.tab:Refresh()
                end
                return addon.fellowship.refresh()
            end
        end
        local watched = false
        for index = 1, #cards do
            if cards[index].k == addon.MembershipCards.KIND then
                local changed = addon.fellowship.network:ApplyCards(cards)
                -- A `Confirm:` in another guild's note may complete a
                -- request here.
                handleNotes()
                return changed
            end
            watched = watched or cards[index].k == addon.MembershipCards.KIND_RANKS
        end
        -- A rank list alone: someone's watching that guild again, so its
        -- members show online once more.
        if watched then
            return addon.fellowship.network:Apply()
        end
        return 0
    end
    -- Merges `cards` this add-on wrote and sends them: a handful live, many
    -- (a guild's membership) in chunks.
    addon.fellowship.writeCards = function(cards)
        local roster = rosterCardsOf()
        if roster == nil then
            return
        end
        local written = {}
        local index
        for index = 1, #cards do
            if roster.store:Merge(cards[index]) then
                table.insert(written, cards[index])
            end
        end
        if #written > addon.CardSync.CHUNK then
            cardSync:Publish(written)
        else
            cardSync:Send(written)
        end
        addon.fellowship.cards(written)
    end
    -- The Fellowship's cards that linked guilds' partitions on this account
    -- hold (an officer with a character in each) become ours too, so they
    -- reach this guild over guild chat. Then the channel follows.
    addon.fellowship.refresh = function()
        local view = addon.fellowship.links()
        local roster = rosterCardsOf()
        local guild = rosterController:QuietContext()
        if view ~= nil and roster ~= nil and view.linkedCount >= 2 then
            local absorbed = {}
            rosterController:Store():EachRealmCard(guild, addon.FellowshipLinks.KIND, function(card, from)
                if from ~= view.ours and view.linked[from] and roster.store:Merge(card) then
                    table.insert(absorbed, card)
                end
            end)
            if absorbed[1] ~= nil then
                cardSync:Send(absorbed)
            end
        end
        local changed = addon.fellowship.network:Refresh()
        addon.fellowship.greaterNetwork:Refresh()
        if addon.fellowship.greaterPage ~= nil then
            addon.fellowship.greaterPage:Refresh()
        end
        return changed
    end
    -- The guild ad and Welcome mail settings, and who was welcomed, that
    -- this add-on held before guild sync v2, as its own copy of their
    -- cards, so catching up compares and carries them.
    settingsToCards = function()
        local roster = rosterCardsOf()
        local guild, partition = rosterController:QuietContext()
        if roster == nil or guild == nil then
            return
        end
        local scopes = { recruit = guildRecruit:Config(), welcome = guildWelcome:Config(),
            [addon.SlowModeConfig.SCOPE] = slowModeConfig:Config() }
        local welcomed = partition:GetWelcomeLedger().welcomed
        local recruit, welcome, slow = scopes.recruit, scopes.welcome, scopes[addon.SlowModeConfig.SCOPE]
        if not promotions.sourceChanged(roster.store, "settings", recruit and recruit.settings,
            recruit and recruit:Revision(), welcome and welcome.settings, welcome and welcome:Revision(),
            slow and slow.settings, slow and slow:Revision(), welcomed, addon.GuildWelcome.WelcomedRevision(welcomed))
        then
            return
        end
        local scope, config, name, entry
        for scope, config in pairs(scopes) do
            for name, entry in pairs(config and config:Changes() or {}) do
                roster.store:Merge(addon.RecruitConfig.CardFor(scope, name, entry))
            end
        end
        local key, record
        for key, record in pairs(welcomed) do
            if type(record) == "table" and type(record.at) == "number" and type(record.by) == "string"
                and type(record.main) == "string"
            then
                roster.store:Merge(addon.GuildWelcome.CardFor(key, record))
            end
        end
    end
    shareOfficerCard = function(card)
        local roster = rosterCardsOf()
        if roster ~= nil and roster.store:Merge(card) then
            cardSync:Send({ card })
        end
    end
    -- `key`'s player's (the user's own with nil) profile `kind` set to
    -- `value`: in the logged-in character's name for their own player, an
    -- officer's on a guildmate's main. Sent at once.
    writeProfileCard = function(kind, key, value)
        local roster, author, now = rosterCardsOf(), rosterController:SelfKey(), client:Timestamp()
        if roster == nil or author == nil or now == nil then
            return
        end
        local partition = roster.partition
        local character = partition:GetCharacter(key or author)
        local before = character and kind ~= "roles" and partition:PlayerProfileText(character.player, kind) or ""
        local card = roster:ProfileEdit(kind, key, value, author, now, function(other)
            return officerAuthority:IsOfficer(other)
        end)
        if card == nil then
            return nil
        end
        cardSync:Send({ card })
        -- Shown here at once: from the cards once the guild is on them,
        -- else straight into the stored profile.
        if roster:Active() then
            roster:Restore()
        elseif kind == addon.CardRules.KIND_ROLES then
            partition:SetRoles(card.s, addon.CardRules.RolesOf(card.v) or {}, card.t, card.a)
        else
            partition:SetProfileText(card.s, kind, card.v, card.t, card.a)
        end
        if kind ~= "roles" and character ~= nil and value ~= before then
            partition:LogChange(character.player, { kind = kind, from = before, to = value, at = now, by = author,
                via = "local" })
        end
        return card
    end
    -- This user's own roster edits, logged to each player they changed:
    -- `keys` (a set) had the mains in `before` and now have their players'
    -- mains.
    logLocalLinks = function(keys, before)
        local guild, partition = rosterController:QuietContext()
        local author, now = rosterController:SelfKey(), client:Timestamp()
        if guild == nil or author == nil or now == nil then
            return
        end
        local key
        for key in pairs(keys) do
            local character = partition:GetCharacter(key)
            local player = character and partition:GetPlayer(character.player)
            if player ~= nil and before[key] ~= nil and before[key] ~= player.main then
                partition:LogChange(character.player, { kind = "link", character = key, from = before[key],
                    to = player.main, at = now, by = author, via = "local" })
            end
        end
    end
    logLocalAlias = function(key, before)
        local guild, partition = rosterController:QuietContext()
        local author, now = rosterController:SelfKey(), client:Timestamp()
        local character = guild and partition:GetCharacter(key)
        local player = character and partition:GetPlayer(character.player)
        if player == nil or author == nil or now == nil or (player.alias or "") == (before or "") then
            return
        end
        partition:LogChange(character.player, { kind = "alias", from = before or "", to = player.alias or "",
            at = now, by = author, via = "local" })
    end
    cardSync = addon.CardSync.Create({
        comm = comm,
        -- In a Fellowship, the Fellowship-wide cards go over its channel too.
        onSend = function(cards, published)
            if addon.fellowship.network:Channel() ~= nil then
                if published then
                    addon.fellowship.sync:Publish(cards)
                else
                    addon.fellowship.sync:Send(cards)
                end
            end
        end,
        -- The officers' eyes-only cards and catch-up.
        sendOfficers = function(message, live)
            sendToOfficers(message, live)
        end,
        selfIsOfficer = function()
            return selfIsOfficer()
        end,
        busy = function()
            return comm:IsBusy()
        end,
        after = function(seconds, callback)
            return client:After(seconds, callback)
        end,
        context = function()
            local roster = rosterCardsOf()
            if roster == nil then
                return nil
            end
            return roster.store, cardRules
        end,
        onMerged = function(cards, sender)
            local roster = rosterCardsOf()
            if roster == nil then
                noteVersion = noteVersion + 1
                return
            end
            -- Linked guilds' membership alone: saved data changed only
            -- if the apply added or changed characters.
            local membershipOnly = true
            local index
            for index = 1, #cards do
                local kind = cards[index].k
                if kind ~= addon.MembershipCards.KIND and kind ~= addon.MembershipCards.KIND_RANKS then
                    membershipOnly = false
                    break
                end
            end
            if not membershipOnly then
                noteVersion = noteVersion + 1
            end
            promotions.requirementCards(cards)
            settingCards(cards)
            -- Characters the linked guilds' membership added or changed
            -- need placing on their players.
            local changed = addon.fellowship.cards(cards) or 0
            local rebuild = changed > 0
            dateCards(cards)
            officerCards(cards)
            for index = 1, #cards do
                -- A (better) official roster: only its own converted cards
                -- count, and the guild is asked for them.
                if cards[index].k == addon.CardRules.KIND_ORIGIN then
                    migrationOf(roster):OnOrigin()
                    cardSync:Announce(1)
                    break
                end
            end
            for index = 1, #cards do
                rebuild = rebuild or addon.CardRules.AffectsRoster(cards[index].k)
            end
            -- At once, per batch: a scan, a local edit or an officer
            -- handling requests next must see the cards applied.
            if roster:Active() then
                if rebuild then
                    roster:Rebuild(nil, client:Timestamp(), "sync", sender)
                else
                    addon.PerfCounters.Bump("rebuildsSkipped")
                end
            end
            rosterController:Invalidate(membershipOnly and changed == 0)
            for index = 1, #cards do
                if cards[index].k == addon.CardRules.KIND_REQUEST then
                    handleRequests(roster)
                    break
                end
            end
            for index = 1, #cards do
                if cards[index].k == addon.CardRules.KIND_RECEIPT then
                    tellOutcomes(roster)
                    break
                end
            end
        end,
        -- Officer settings, dates and the Guild Log held from before guild
        -- sync v2 become this add-on's cards before it compares.
        prepare = function()
            if rosterCardsOf() == nil then
                return
            end
            promotions.requirementsToCards()
            settingsToCards()
            datesToCards()
            officerToCards()
        end,
        -- The first officer's add-on to find no official roster publishes
        -- its own; every add-on converts its own profile once.
        onCaughtUp = function()
            local roster = rosterCardsOf()
            if roster == nil then
                return
            end
            promotions.requirementsToCards()
            settingsToCards()
            datesToCards()
            officerToCards()
            local cards = migrationOf(roster):OnCaughtUp(rosterController:SelfKey())
            if cards[1] ~= nil then
                cardSync:Publish(cards)
                rosterController:Invalidate()
            end
            -- This character vouches for the guild characters on its
            -- account, keeping every one the guild's card already lists.
            local mates = addon.AccountMates.Publish(roster.partition, roster.store, rosterController:SelfKey(),
                client:Timestamp())
            if mates ~= nil then
                cardSync:Send({ mates })
            end
            adoptOrphans()
            handleRequests(roster)
            handleNotes()
            tellOutcomes(roster)
        end,
        waitingRequests = function()
            local roster, selfKey = rosterCardsOf(), rosterController:SelfKey()
            if roster == nil or selfKey == nil then
                return 0
            end
            return #addon.Requests.Create(roster):Waiting(selfKey)
        end,
        -- Catching up waits for the first scan, so ranks are known.
        ready = function()
            local guild, partition = rosterController:QuietContext()
            return guild ~= nil and partition:HasBeenScanned()
        end,
        selfKey = function()
            return rosterController:SelfKey()
        end,
        keyOf = function(name)
            local guild, _, normalizer = rosterController:QuietContext()
            return guild ~= nil and normalizer:Key(name) or nil
        end,
        isOfficer = function(key)
            return officerAuthority:IsOfficer(key)
        end,
        now = function()
            return client:Timestamp()
        end,
        random = function(low, high)
            return client:Random(low, high)
        end,
        preciseMs = function()
            return client:PreciseMilliseconds()
        end,
        onSynced = function()
            local guild, partition = rosterController:QuietContext()
            local now = client:Timestamp()
            if guild ~= nil and now ~= nil then
                partition:MarkSynced(now)
            end
        end,
        onError = function(problem)
            rosterController:Print("Guild sync failed: " .. tostring(problem))
        end,
    })
    -- Linked guilds: the Fellowship-wide cards' own conversation, over the
    -- Fellowship's channel, merging into the same cards as guild sync.
    addon.fellowship.sync = addon.CardSync.Create({
        comm = {
            Broadcast = function(_, message, priority)
                return comm:BroadcastChannel(message, priority)
            end,
        },
        kinds = addon.CardRules.FellowshipKinds(),
        carriesCard = addon.CardRules.CrossesFellowship,
        -- Each time on the channel: our requirements from before linking
        -- are among what's compared.
        prepare = function()
            if rosterCardsOf() ~= nil then
                promotions.requirementsToCards()
            end
        end,
        context = cardSync.context,
        ready = cardSync.ready,
        selfKey = cardSync.selfKey,
        keyOf = cardSync.keyOf,
        isOfficer = cardSync.isOfficer,
        now = cardSync.now,
        onMerged = cardSync.onMerged,
        onSynced = cardSync.onSynced,
        busy = cardSync.busy,
        after = cardSync.after,
        random = cardSync.random,
        preciseMs = cardSync.preciseMs,
        onError = cardSync.onError,
        selfIsOfficer = cardSync.selfIsOfficer,
    })
    addon.fellowship.network = addon.FellowshipNetwork.Create({
        comm = comm,
        sync = addon.fellowship.sync,
        join = function(name, password)
            return client:JoinHiddenChannel(name, password)
        end,
        leave = function(name)
            client:LeaveChannel(name)
        end,
        view = function()
            return addon.fellowship.links()
        end,
        store = function()
            local roster = rosterCardsOf()
            return roster and roster.store or nil
        end,
        partition = function()
            local guild, partition = rosterController:QuietContext()
            return guild ~= nil and partition or nil
        end,
        liveMembers = function()
            local guild, _, normalizer = rosterController:QuietContext()
            return guild ~= nil and rosterController:LiveMembers(normalizer) or nil
        end,
        rankNames = function()
            return client:GetGuildRankNames()
        end,
        isOfficer = function(key)
            return officerAuthority:IsOfficer(key)
        end,
        selfIsOfficer = function()
            return selfIsOfficer()
        end,
        selfKey = function()
            return rosterController:SelfKey()
        end,
        now = function()
            return client:Timestamp()
        end,
        random = function(low, high)
            return client:Random(low, high)
        end,
        preciseMs = function()
            return client:PreciseMilliseconds()
        end,
        after = function(seconds, callback)
            return client:After(seconds, callback)
        end,
        write = function(cards)
            addon.fellowship.writeCards(cards)
        end,
        -- Only who's online: the views redraw, but nothing worked out from
        -- saved data (chat tags, notes) is redone.
        onChanged = function(saved)
            rosterController:Invalidate(not saved)
        end,
    })
    rosterController.fellowshipMembers = function()
        return addon.fellowship.network:Members()
    end
    -- The Greater Fellowship's public channel: joined while the Join switch
    -- is on; our presence goes out from officers' add-ons.
    addon.fellowship.greaterNetwork = addon.GreaterFellowshipNetwork.Create({
        comm = comm,
        channel = addon.Identity.greaterChannel,
        join = function(name)
            return client:JoinHiddenChannel(name)
        end,
        leave = function(name)
            client:LeaveChannel(name)
        end,
        links = function()
            return addon.fellowship.links()
        end,
        partners = function()
            return addon.fellowship.partners()
        end,
        selfIsOfficer = function()
            return selfIsOfficer()
        end,
        now = function()
            return client:Timestamp()
        end,
        random = function(low, high)
            return client:Random(low, high)
        end,
        preciseMs = function()
            return client:PreciseMilliseconds()
        end,
        after = function(seconds, callback)
            return client:After(seconds, callback)
        end,
        onChanged = function()
            if addon.fellowship.greaterPage ~= nil then
                addon.fellowship.greaterPage:Refresh()
            end
            if lfgJoin.keepPartners ~= nil and lfgJoin.keepPartners() then
                lfgRefresh()
            end
            if lfgJoin.askPartners ~= nil then
                lfgJoin.askPartners()
            end
        end,
    })
    -- `/agf probe officer`'s ping and pong (the log's entries travel as
    -- officer-only cards).
    onOfficerLogMessage = function(message, sender)
        guildLogSync:Receive(message, sender)
    end
    guildLogSync = addon.GuildLogSync.Create({
        -- The probe and its answers go out live, so a sync backlog doesn't
        -- read as a missed officer.
        probe = function(message)
            return comm:SendOfficers(message, true)
        end,
        answer = function(message)
            sendToOfficers(message, true)
        end,
        log = function()
            return guildLogOf()
        end,
        selfKey = function()
            return rosterController:SelfKey()
        end,
        isOfficer = function(key)
            return officerAuthority:IsOfficer(key)
        end,
        -- Within guild sync's frame budget, and never while busy.
        worker = cardSync,
    })
    router:Register("channels", "show the chat channels Guild Recruit sees here", function()
        local lines = client:ChannelReport()
        local index
        for index = 1, #lines do
            rosterController:Print(lines[index])
        end
    end)
    router:Register("advertise", "post the guild ad to General here now (advertise trade: to Trade)", function(arguments)
        local channel = string.lower(arguments or "") == "trade" and addon.RecruitPolicy.TRADE
            or addon.RecruitPolicy.GENERAL
        local sent, reason = guildRecruit:Advertise(channel)
        if sent == nil then
            rosterController:Print("Not advertised: " .. tostring(reason) .. ".")
        end
    end)
    router:Register("perf", "show the add-on's memory and CPU use, and counts of its costly work since login",
        function()
            rosterController:Print("Performance:")
            local lines = addon.PerfCounters.Lines(client:AddOnUsage())
            local index
            for index = 1, #lines do
                client:Print("  " .. lines[index])
            end
        end)
    router:Register("sync", "show guild sync status", function()
        local guild, partition = rosterController:QuietContext()
        local status = guild and {
            on = cardSync.started == true,
            paused = comm:IsBusy(),
            lastSync = partition:GetLastSync(),
        } or nil
        local lines = addon.RosterViewModel.SyncStatusLines(status, client:Timestamp(), cardSync:Status())
        local index
        for index = 1, #lines do
            rosterController:Print(lines[index])
        end
    end)
    -- Guild Mail: officers mail the ranks they tick (to each player's main,
    -- their most recently online character, or every character), sent from
    -- a mailbox one at a time.
    guildMailWindow = addon.GuildMailWindow.Create(client, {
        onRank = function(index, checked)
            guildMail:SetRank(index, checked)
        end,
        onMode = function(mode)
            if not guildMail:SetMode(mode) then
                -- Puts the radio buttons back when nothing changed.
                guildMail:Refresh()
            end
        end,
        onSkipDiscord = function(checked)
            if not guildMail:SetSkipDiscord(checked) then
                guildMail:Refresh()
            end
        end,
        onActiveOnly = function(checked)
            if not guildMail:SetActiveOnly(checked) then
                guildMail:Refresh()
            end
        end,
        onStop = function()
            guildMail:Stop()
        end,
        onEnd = function()
            guildMail:End()
        end,
        onRecipient = function(key, checked)
            if not guildMail:SetRecipient(key, checked) then
                guildMail:Refresh()
            end
        end,
        onRecipientFilter = function(text)
            guildMail:SetRecipientFilter(text)
        end,
        onCheckAll = function()
            guildMail:SetAllRecipients(true)
        end,
        onUncheckAll = function()
            guildMail:SetAllRecipients(false)
        end,
        onReuseEntry = function(position)
            guildMail:RequestReuseEntry(position)
        end,
        onSubject = function(text)
            guildMail:SetSubject(text)
        end,
        onBody = function(text)
            guildMail:SetBody(text)
        end,
        onSend = function()
            guildMail:RequestSend()
        end,
        onConfirm = function()
            guildMail:Confirm()
        end,
        onCancel = function()
            guildMail:Cancel()
        end,
        -- A sent mail's page (View in the mailbox's Guild Mail tab).
        onBack = function()
            guildMail:CloseEntry()
        end,
        onResumeEntry = function(position)
            if not guildMail:ResumeEntry(position) then
                guildMail:Refresh()
            end
        end,
        onCancelEntry = function(position)
            guildMail:RequestCancelEntry(position)
        end,
        onRemoveEntry = function(position)
            guildMail:RequestRemoveEntry(position)
        end,
        onSettle = function(index, send)
            if not guildMail:Settle(index, send) then
                guildMail:Refresh()
            end
        end,
        onConfirmAction = function()
            guildMail:ConfirmAction()
        end,
        onDismissAction = function()
            guildMail:DismissAction()
        end,
        onWelcomeSubject = function(text)
            guildMail:SetWelcomeSubject(text)
        end,
        onWelcomeBody = function(text)
            guildMail:SetWelcomeBody(text)
        end,
        onWelcomeSave = function()
            local saved, reason = guildMail:SaveWelcome()
            if not saved and reason ~= nil then
                rosterController:Print("Welcome mail wasn't saved: " .. reason .. ".")
            end
        end,
        onWelcomeOn = function(checked)
            local saved, reason = guildMail:SetWelcomeOn(checked)
            if not saved and reason ~= nil then
                rosterController:Print("Welcome mail wasn't changed: " .. reason .. ".")
            end
        end,
        onWelcomeBack = function()
            guildMail:CloseWelcome()
        end,
    })
    -- Officers' Guild Mail tab on the mailbox: the guild mails, to continue
    -- or manage; Edit, New and View open the Guild Mail window.
    mailboxTab = addon.MailboxTab.Create(client, {
        onNew = function()
            guildMail:RequestNew()
        end,
        onEdit = function()
            guildMail:EditDraft()
        end,
        onView = function(position)
            guildMail:ViewEntry(position)
        end,
        onResume = function(position)
            if not guildMail:ResumeEntry(position) then
                guildMail:Refresh()
            end
        end,
        onCancel = function(position)
            guildMail:RequestCancelEntry(position)
        end,
        onRemove = function(position)
            guildMail:RequestRemoveEntry(position)
        end,
        onConfirm = function()
            guildMail:ConfirmAction()
        end,
        onDismiss = function()
            guildMail:DismissAction()
        end,
        onShown = function()
            guildMail:Refresh()
        end,
        onEditWelcome = function()
            guildMail:OpenWelcome()
        end,
        onReuse = function(position)
            guildMail:RequestReuseEntry(position)
        end,
        onSendWelcomes = function()
            if not guildMail:SendWelcomes() then
                guildMail:Refresh()
            end
        end,
    })
    -- Guild Greet's Slow mode: an officer setting shared with every add-on
    -- user over guild sync.
    slowModeConfig = addon.SlowModeConfig.Create({
        partition = function()
            local guild, partition = rosterController:QuietContext()
            return guild and partition or nil
        end,
        selfKey = function()
            return rosterController:SelfKey()
        end,
        isOfficer = function(key)
            return officerAuthority:IsOfficer(key)
        end,
        now = function()
            return client:Timestamp()
        end,
        -- Shared as an officer card.
        shareSetting = function(name, entry)
            shareOfficerCard(addon.RecruitConfig.CardFor(addon.SlowModeConfig.SCOPE, name, entry))
        end,
        onChange = function()
            -- The prompts' Slow mode notice follows the new value.
            guildGreet:Refresh()
        end,
    })
    -- The guild's welcome mail: officer settings shared over guild sync.
    guildWelcome = addon.GuildWelcome.Create({
        partition = function()
            local guild, partition = rosterController:QuietContext()
            return guild and partition or nil
        end,
        keyOf = function(rawName)
            local guild, _, normalizer = rosterController:QuietContext()
            return guild and normalizer:Key(rawName) or nil
        end,
        selfKey = function()
            return rosterController:SelfKey()
        end,
        isOfficer = function(key)
            return officerAuthority:IsOfficer(key)
        end,
        now = function()
            return client:Timestamp()
        end,
        onChange = function()
            guildMail:OnWelcomeChanged()
        end,
        -- The welcome mail and who was welcomed travel as officer cards.
        shareSetting = function(name, entry)
            shareOfficerCard(addon.RecruitConfig.CardFor("welcome", name, entry))
        end,
        shareWelcomed = function(key, record)
            shareOfficerCard(addon.GuildWelcome.CardFor(key, record))
        end,
    })
    guildMail = addon.GuildMail.Create({
        className = function(classToken)
            return client:GetClassName(classToken)
        end,
        -- Linked guilds: only our guild's characters, by our ranks.
        context = function()
            local guild, partition, normalizer = rosterController:QuietContext()
            if guild == nil then
                return nil
            end
            local _, _, linked = promotions.guildOf(false)
            return linked and partition:ForGuild(guild.name) or partition, normalizer
        end,
        selfKey = function()
            return rosterController:SelfKey()
        end,
        isOfficer = function()
            return officerAuthority:IsOfficer(rosterController:SelfKey())
        end,
        rankNames = function()
            return client:GetGuildRankNames()
        end,
        -- Who is online, and when the others last were, for "most
        -- recently online" and the recipient list.
        live = function()
            local guild, _, normalizer = rosterController:QuietContext()
            return guild and rosterController:LiveMembers(normalizer) or nil
        end,
        -- The Discord skip also leaves out players the bridge verified.
        isVerified = function(playerId)
            local verification = discordVerification()
            return verification ~= nil and verification(playerId).verified == true
        end,
        send = function(to, subject, body)
            return client:SendMail(to, subject, body)
        end,
        after = function(seconds, callback)
            return client:After(seconds, callback)
        end,
        -- The cap on unique recipients pauses sending; the client's own
        -- text for it when it has one.
        capMessage = client:GetMailCapMessage(),
        -- Postage: the game's own price at a mailbox; away from one Guild
        -- Mail estimates the standard text-mail price.
        price = function()
            return client:GetSendMailPrice()
        end,
        money = function()
            return client:GetMoney()
        end,
        formatMoney = function(copper)
            return client:FormatMoney(copper)
        end,
        -- The draft and filter choices, kept account-wide between sessions.
        loadDraft = function()
            local store = rosterController:Store()
            return store and store:GuildMailDraft() or nil
        end,
        saveDraft = function(draft)
            local store = rosterController:Store()
            if store then
                store:SetGuildMailDraft(draft)
            end
        end,
        -- Sends are saved as they go, so they survive a reload and can be
        -- resumed from any character on the account.
        outbox = function()
            local store = rosterController:Store()
            return store and store:GuildMailOutbox() or nil
        end,
        now = function()
            return client:Timestamp()
        end,
        view = guildMailWindow,
        tab = mailboxTab,
        welcome = guildWelcome,
    })
    router:Register("mail", "open Guild Mail, to mail guild ranks (officers)", function()
        if client:IsMailboxOpen() then
            guildMail:OnMailboxOpened()
        end
        local opened, reason = guildMail:Open(client:IsMailboxOpen())
        if not opened then
            rosterController:Print(reason)
        end
    end)
    -- Prompts stack from a place the user can move; it's saved account-wide.
    greetPrompts = addon.GreetPrompts.Create(client, {
        loadAnchor = function()
            local store = rosterController:Store()
            return store and store:GreetAnchor()
        end,
        saveAnchor = function(anchor)
            local store = rosterController:Store()
            if store ~= nil then
                store:SetGreetAnchor(anchor)
            end
        end,
        slowModeMinutes = function()
            return slowModeConfig and slowModeConfig:Minutes() or 0
        end,
    })
    -- Guild Greet reads the same guild context as the roster.
    -- How many guildmates with the add-on are online, counting the user: the
    -- players online whose add-on this add-on heard since it loaded (their
    -- login announcement, location updates or any other add-on message),
    -- unless their location last said they're inside an instance, where
    -- they get no greet prompts by default. Nil without a guild.
    local function addonOnline()
        local guild, partition, normalizer = rosterController:QuietContext()
        if guild == nil then
            return nil
        end
        local selfCharacter = partition:GetCharacter(rosterController:SelfKey() or "")
        local selfPlayer = selfCharacter and selfCharacter.player
        local counted = {}
        local count = 1
        local key, member
        for key, member in pairs(rosterController:LiveMembers(normalizer)) do
            local character = member.online and partition:GetCharacter(key)
            local player = character and character.player or key
            if character and player ~= selfPlayer and not counted[player]
                and not (locationBoard ~= nil and locationBoard:Inside(key))
            then
                local keys = character.player and partition:CharactersOf(character.player) or { key }
                local index
                for index = 1, #keys do
                    if heardThisSession[keys[index]] then
                        counted[player] = true
                        count = count + 1
                        break
                    end
                end
            end
        end
        return count
    end
    -- The user's group friends in the current guild, from their own party
    -- history. Worked out again when the history changes or saved data does
    -- (a scan linking an alt to its main changes who counts as whom).
    local groupFriends
    -- Whether officers count as Friends, and whether player `playerId` is
    -- an officer: any of their characters in the guild in an officer rank.
    local function officersCount()
        return settings:Get("friendsOfficers") == true
    end
    local function isOfficerPlayer(playerId)
        local guild, partition = rosterController:QuietContext()
        if guild == nil or officerAuthority == nil then
            return false
        end
        local keys = partition:CharactersOf(playerId)
        local index
        for index = 1, #keys do
            if officerAuthority:IsOfficer(keys[index]) then
                return true
            end
        end
        return false
    end
    local function currentFriends()
        local guild, partition = rosterController:QuietContext()
        if guild == nil then
            return nil
        end
        if groupFriends == nil or groupFriends.partition.key ~= partition.key then
            groupFriends = addon.GroupFriends.Create({
                partition = partition,
                playerOf = function(characterKey)
                    local character = groupFriends.partition:GetCharacter(characterKey)
                    return character and character.player or nil
                end,
                version = function()
                    return rosterController.dataRevision
                end,
                friends = function()
                    return groupFriends.partition:GetFriends()
                end,
                officersOn = officersCount,
                isOfficer = isOfficerPlayer,
            })
        end
        groupFriends.partition = partition
        return groupFriends
    end
    -- What the Friends and Roster pages build from: the partition, its
    -- Friends, the live roster and the class lookups, plus `extra`. Nil
    -- without a guild.
    friendsUi.inputs = function(extra)
        local guild, partition, normalizer = rosterController:QuietContext()
        if guild == nil then
            return nil
        end
        -- The placement flags by player (promotions.placementByPlayer),
        -- worked out at most once per redraw, when first asked.
        local placement
        local function placementOf()
            if placement == nil then
                placement = promotions.placementByPlayer() or false
            end
            return placement or nil
        end
        local fields = {
            partition = partition,
            friendKeys = partition:GetFriends(),
            -- Linked guilds: the other guilds' members too, and their tags.
            members = rosterController:FellowshipMembers(normalizer),
            fellowship = addon.fellowship.roster(),
            -- Officers: the placement rules a player breaks, for the
            -- Roster's mark and the player panel's line.
            placementFlag = function(playerId)
                return addon.PlacementPolicy.FlagText(placementOf(), playerId)
            end,
            placementLine = function(playerId)
                return addon.PlacementPolicy.PanelLine(placementOf(), playerId)
            end,
            normalizer = normalizer,
            classColor = function(classToken)
                return client:GetClassColor(classToken)
            end,
            className = function(classToken)
                return client:GetClassName(classToken)
            end,
        }
        local name, value
        for name, value in pairs(extra) do
            fields[name] = value
        end
        return fields, partition
    end
    -- Runs partition method `operation` (AddFriend and the like): its
    -- answer, or false and why without a guild.
    friendsUi.change = function(operation, ...)
        local guild, partition = rosterController:QuietContext()
        if guild == nil then
            return false, "you're not in a guild"
        end
        return partition[operation](partition, ...)
    end
    -- A character to pin for `key`'s player: `key` itself while it's in the
    -- guild, else one of their characters that is. Nil and why when the
    -- player has none left.
    friendsUi.pinnable = function(key)
        local guild, partition = rosterController:QuietContext()
        if guild == nil then
            return nil, "you're not in a guild"
        end
        if partition:IsInGuild(key) then
            return key
        end
        local character = partition:GetCharacter(key)
        local keys = character and partition:CharactersOf(character.player) or {}
        local index
        for index = 1, #keys do
            if partition:IsInGuild(keys[index]) then
                return keys[index]
            end
        end
        return nil, "they've left the guild"
    end
    -- The player panel's star, on any page: pins the player in an open
    -- Friend slot, or unpins them.
    friendsUi.toggleFriend = function(view)
        if view.header.isFriend then
            return friendsUi.change("RemoveFriend", view.playerId)
        end
        local pinned, why = friendsUi.pinnable(view.header.key)
        if pinned == nil then
            return false, why
        end
        return friendsUi.change("AddFriend", pinned)
    end
    -- Player `playerId` as the shared player detail panel shows them
    -- (PlayerDetailViewModel), with `groupedShown` Grouped parties, or nil.
    -- A Grouped party's right-click menu: renaming or deleting one of the
    -- player's own parties (local only, like the history itself).
    friendsUi.renameParty = function(entry, name)
        local guild, partition = rosterController:QuietContext()
        if guild == nil or not partition:RenameGroupHistory(entry, name) then
            rosterController:Print("That party couldn't be renamed.")
        end
    end
    friendsUi.deleteParty = function(entry)
        local guild, partition = rosterController:QuietContext()
        if guild == nil or not partition:RemoveGroupHistory(entry) then
            rosterController:Print("That party couldn't be deleted.")
        end
    end
    friendsUi.detail = function(playerId, groupedShown)
        local friends = currentFriends()
        local fields = friendsUi.inputs({
            playerId = playerId,
            groupedShown = groupedShown,
            selfKey = rosterController:SelfKey(),
            roleCatalog = roleCatalog,
            -- The user's requests still waiting for an officer's add-on.
            waiting = rosterCardsOf() and addon.Requests.Create(rosterCardsOf()):Waiting(rosterController:SelfKey())
                or {},
            rolesOf = function(key)
                local roles = rolesOf(key)
                return roles and addon.RoleCatalog.Describe(roles) or nil
            end,
            adStats = function(keys)
                return guildRecruit:StatsLine(keys)
            end,
            membership = function(keys)
                return membershipLines(keys)
            end,
            history = function()
                local _, partition = rosterController:QuietContext()
                return partition:GetGroupHistory()
            end,
            historyMember = function(key)
                local _, partition, normalizer = rosterController:QuietContext()
                local character = partition:GetCharacter(key)
                if not character then
                    return nil
                end
                local name = character.name or key
                return { name = normalizer:Display(name) or name, whisper = name,
                    classToken = character.class }
            end,
            tierOf = function(key)
                return lfgFriendTier(key)
            end,
            mostGrouped = friends and friends:MostGrouped() or {},
            formatDate = function(timestamp)
                return client:FormatDate(timestamp)
            end,
            now = client:Timestamp(),
            grouped = function(keys)
                local _, partition = rosterController:QuietContext()
                return addon.GroupHistory.Create(partition):Stats(keys)
            end,
            joined = function(keys)
                return earliestJoin(keys)
            end,
            -- Whether the Discord bridge verified the player, and its lock.
            discord = function(id)
                local roster = rosterCardsOf()
                return roster and addon.DiscordSightings.Create(roster):Verification(id) or nil
            end,
            rankChecklist = function(id)
                return promotions.checklist(id)
            end,
            -- Officers see the player's Guild Log entries on the Log tab.
            guildLog = function(id)
                return rosterController:PlayerGuildLog(id)
            end,
        })
        -- Officers see what happened to each of the player's notes'
        -- requests, and what each note should now read.
        local view = fields and noteView()
        if view ~= nil then
            local lines = {}
            local keys = fields.partition:CharactersOf(fields.playerId)
            local index, lineIndex
            for index = 1, #keys do
                local described = view.byKey[keys[index]]
                if described ~= nil then
                    for lineIndex = 1, #described.lines do
                        table.insert(lines, view.name(keys[index]) .. "'s note: " .. described.lines[lineIndex])
                    end
                    if described.clear then
                        table.insert(lines, addon.NoteInbox.SHOULD_READ .. addon.NoteInbox.Shown(described))
                    end
                end
            end
            fields.noteLines = lines[1] ~= nil and lines or nil
        end
        return fields and addon.PlayerDetailViewModel.Build(fields) or nil
    end
    -- The Friends page: the Friend slots and the picker, built from saved
    -- data and the live roster each time it's shown.
    friendsUi.draw = function(content, ui)
        local inputs, change, pinnable = friendsUi.inputs, friendsUi.change, friendsUi.pinnable
        friendsUi.page = addon.FriendsPage.Create(content, ui, {
            onRenameParty = function(entry, name)
                friendsUi.renameParty(entry, name)
            end,
            onDeleteParty = function(entry)
                friendsUi.deleteParty(entry)
            end,
            onRankTick = function(key, item, ticked, note)
                return promotions.tick(key, item, ticked, note)
            end,
            onSnooze = function(key)
                return promotions.snooze(key)
            end,
            model = function(selected)
                local friends = currentFriends()
                local fields = inputs({ selected = selected, mostGrouped = friends and friends:MostGrouped() or {},
                    officersOn = officersCount(), isOfficer = isOfficerPlayer,
                    selfKey = rosterController:SelfKey() })
                return fields and addon.FriendsViewModel.Build(fields) or nil
            end,
            picker = function(query)
                local friends = currentFriends()
                local fields = inputs({
                    query = query,
                    selfKey = rosterController:SelfKey(),
                    statsOf = function(key)
                        return friends and friends:StatsOf(key) or 0
                    end,
                })
                return fields and addon.FriendsViewModel.Picker(fields) or {}
            end,
            onAdd = function(key)
                local pinned, why = pinnable(key)
                if pinned == nil then
                    return false, why
                end
                return change("AddFriend", pinned)
            end,
            onRemove = function(playerId)
                return change("RemoveFriend", playerId)
            end,
            onReplace = function(playerId, key)
                local pinned, why = pinnable(key)
                if pinned == nil then
                    return false, why
                end
                return change("ReplaceFriend", playerId, pinned)
            end,
            onError = function(text)
                rosterController:Print(text)
            end,
            detail = friendsUi.detail,
            formatDate = function(at)
                return client:FormatDate(at)
            end,
            onWhisper = function(target)
                client:OpenWhisper(target)
            end,
            onInvite = function(target)
                client:InviteToParty(target)
            end,
        })
        -- Drawn on the window's first open; specs reach it here.
        addon.friendsPage = friendsUi.page
    end
    -- The Roster page: a card per player and the selected one in the player
    -- panel, built from saved data and the live roster when it's shown and
    -- whenever the roster changes while it is.
    friendsUi.drawRoster = function(content, ui)
        -- Runs RosterController method `method` for the current guild; nil
        -- without a guild.
        local function organize(method, ...)
            if not rosterController:UseCurrentGuild() then
                return nil
            end
            return rosterController[method](rosterController, ...)
        end
        friendsUi.roster = addon.RosterPage.Create(content, ui, {
            onRenameParty = function(entry, name)
                friendsUi.renameParty(entry, name)
            end,
            onDeleteParty = function(entry)
                friendsUi.deleteParty(entry)
            end,
            onRankTick = function(key, item, ticked, note)
                return promotions.tick(key, item, ticked, note)
            end,
            onSnooze = function(key)
                return promotions.snooze(key)
            end,
            model = function(selected, filters)
                local friends = currentFriends()
                local fields, partition = friendsUi.inputs({ selected = selected, now = client:Timestamp(),
                    search = filters.search, sort = filters.sort, rank = filters.rank,
                    guild = filters.guild, former = filters.former,
                    formatDate = function(at)
                        return client:FormatDate(at)
                    end,
                    onlineOnly = filters.onlineOnly, selfKey = rosterController:SelfKey(),
                    groupedOf = function(key)
                        return friends and friends:StatsOf(key) or 0
                    end })
                if fields == nil then
                    return nil
                end
                fields.lastSync = partition:GetLastSync()
                fields.cardSync = cardSync:Status()
                fields.guildCount = addon.fellowship.network:GuildCount()
                return addon.RosterListModel.Build(fields)
            end,
            detail = friendsUi.detail,
            formatDate = function(at)
                return client:FormatDate(at)
            end,
            onWhisper = function(target)
                client:OpenWhisper(target)
            end,
            onInvite = function(target)
                client:InviteToParty(target)
            end,
            onToggleFriend = function(view)
                return friendsUi.toggleFriend(view)
            end,
            onRescan = function()
                rosterController:Rescan()
            end,
            countsTooltip = function()
                local guild, partition, normalizer = rosterController:QuietContext()
                if guild == nil then
                    return nil
                end
                local counts = addon.RosterViewModel.Counts(partition,
                    rosterController:FellowshipMembers(normalizer))
                return addon.RosterViewModel.CountsTooltip(counts)
            end,
            onError = function(text)
                rosterController:Print(text)
            end,
            -- The officers' tabs.
            isOfficer = function()
                return rosterController:IsOfficerUser()
            end,
            departed = function()
                local fields = friendsUi.inputs({ now = client:Timestamp() })
                return fields and addon.RosterListModel.Departed(fields) or {}
            end,
            onPurge = function(key)
                organize("Purge", key)
            end,
            onPurgeAll = function()
                organize("PurgeAllDeparted")
            end,
            -- The Review tab: the Discord bridge's merge offers.
            reviews = function()
                return discordReviews()
            end,
            onMergeOffer = function(review)
                local _, partition = rosterController:QuietContext()
                local from = partition and partition:GetPlayer(review.from)
                if from ~= nil then
                    organize("MergeInto", from.main, review.into)
                end
            end,
            onSeparate = function(review)
                local roster, author, now = rosterCardsOf(), rosterController:SelfKey(), client:Timestamp()
                if roster == nil or author == nil or now == nil or not officerAuthority:IsOfficer(author) then
                    return
                end
                cardSync:Send({ addon.DiscordSightings.Create(roster):Separate(review, author, now) })
                rosterController:Invalidate()
            end,
            -- The old roster's organizing actions and permission rules.
            menuFor = function(target)
                return organize("MenuFor", target) or {}
            end,
            canEdit = function(key)
                return organize("CanEditPlayer", key) == true
            end,
            playerOf = function(key)
                local _, partition = rosterController:QuietContext()
                local character = partition and partition:GetCharacter(key)
                return character and character.player or nil
            end,
            aliasOf = function(key)
                return organize("AliasOf", key)
            end,
            searchPlayers = function(key, query)
                return organize("SearchPlayers", key, query) or {}
            end,
            altCandidates = function(playerId, query)
                return organize("AltCandidates", playerId, query) or {}
            end,
            -- Waiting for an officer: Undo takes the request back.
            onUndoRequest = function(item)
                if not withdrawRequest(item.character, item.what, item.target) then
                    rosterController:Print("That request couldn't be taken back.")
                end
            end,
            -- The Log tab's Open in Guild Log: the Guild Log page, searched
            -- for the player.
            onOpenGuildLog = function(search)
                agfWindow:Open("guildlog", search)
            end,
            -- Your other characters on this computer: Dismiss stops one
            -- being suggested, for good (local only).
            onDismissOwn = function(key)
                local guild, partition = rosterController:QuietContext()
                if guild ~= nil then
                    partition:DismissOwnCharacter(key)
                end
            end,
            -- A role toggle on the logged-in character's card: the role
            -- setting, saved and synced at once. On another character of
            -- this WoW account: its roles card, written here in its name.
            onRoleToggle = function(role, on, key)
                local changed, reason
                if key ~= nil and key ~= rosterController:SelfKey() then
                    changed, reason = addon.setCharacterRole(key, role, on == true)
                else
                    changed, reason = settings:Set("role_" .. role, on == true)
                end
                if not changed then
                    rosterController:Print("That role wasn't changed: " .. tostring(reason) .. ".")
                end
            end,
            onSetAlias = function(key, text)
                organize("SetAlias", key, text)
            end,
            -- Declare as main: official at once for an officer, a request
            -- for a member, like the other identity edits.
            onDeclare = function(key)
                organize("SetDeclared", key, true)
            end,
            onSetDiscord = function(key, text)
                organize("SetDiscord", key, text)
            end,
            discordOwner = function(key, text)
                return organize("DiscordOwner", key, text)
            end,
            onMergeInto = function(key, playerId)
                organize("MergeInto", key, playerId)
            end,
            onSetMain = function(key, playerId)
                organize("SetMainPlayer", key, playerId)
            end,
            onMakeMain = function(key)
                organize("MakeMain", key)
            end,
            -- After the split question (see discordSplit), the side
            -- keeping the Discord identity: its cards follow the split.
            -- False, splitting nothing, when the player isn't the one
            -- `asked` was about any more.
            onDetach = function(key, keep, asked)
                local roster, author = rosterCardsOf(), rosterController:SelfKey()
                local sightings = roster and addon.DiscordSightings.Create(roster)
                local choice = keep ~= nil and sightings and sightings:SplitChoice(key) or nil
                if asked ~= nil and (choice == nil or choice.memberId ~= asked.memberId
                    or table.concat(choice.playerSide, ",") ~= asked.sides)
                then
                    return false
                end
                -- No longer an officer: the bridge-tied split isn't made,
                -- and asking again tells them to ask an officer.
                if choice ~= nil and (author == nil or not officerAuthority:IsOfficer(author)) then
                    return false
                end
                organize("Detach", key)
                local now = client:Timestamp()
                if choice == nil or author == nil or now == nil then
                    return
                end
                local cards = sightings:Split(choice, keep, author, now)
                if cards[1] ~= nil then
                    cardSync:Send(cards)
                    roster:Rebuild(author, now, "local")
                    rosterController:Invalidate()
                end
            end,
            -- Splitting off a character of a player the Discord bridge
            -- anchored asks which side keeps the Discord identity: officers
            -- only (a member gets { officersOnly }).
            discordSplit = function(key)
                local roster, selfKey = rosterCardsOf(), rosterController:SelfKey()
                local _, _, normalizer = rosterController:QuietContext()
                if roster == nil or normalizer == nil or selfKey == nil then
                    return nil
                end
                local choice = addon.DiscordSightings.Create(roster):SplitChoice(key)
                if choice == nil then
                    return nil
                end
                if not officerAuthority:IsOfficer(selfKey) then
                    return { officersOnly = true, discordId = choice.discordId }
                end
                local partition = roster.partition
                local function name(character)
                    local record = partition:GetCharacter(character)
                    local raw = record and record.name or character
                    return normalizer:Display(raw) or raw
                end
                local names = {}
                local index
                for index = 1, #choice.playerSide do
                    names[index] = name(choice.playerSide[index])
                end
                local player = partition:GetPlayer(partition:GetCharacter(key).player)
                return { discordId = choice.discordId, playerName = player and player.alias or names[1],
                    playerSub = table.concat(names, ", ") .. " (stays as is)",
                    memberId = choice.memberId, sides = table.concat(choice.playerSide, ",") }
            end,
            onSetProfileText = function(key, field, text)
                organize("SetProfileText", key, field, text)
            end,
        })
        -- Drawn on the window's first open; specs reach it here.
        addon.rosterPage = friendsUi.roster
    end
    -- Open in Guild Fellowship, on the game's right-click menus for a
    -- guildmate: the new window on the Guild Roster, showing their player.
    friendsUi.menu = addon.GameMenu.Create(client.environment, {
        resolve = function(name)
            local guild, partition, normalizer = rosterController:QuietContext()
            local key = guild and normalizer:Key(name) or nil
            if key == nil or partition:GetCharacter(key) == nil or not partition:IsInGuild(key) then
                return nil
            end
            return key
        end,
        -- Checked again on the click: they may have left since the menu
        -- opened.
        onOpen = function(key)
            local guild, partition = rosterController:QuietContext()
            local character = guild and partition:GetCharacter(key)
            if character == nil or not partition:IsInGuild(key) then
                return
            end
            local opened, failure = agfWindow:Open("roster", character.player)
            if not opened then
                rosterController:Print("Couldn't open the window: " .. tostring(failure))
            end
        end,
    })
    friendsUi.menu:Install()
    addon.gameMenu = friendsUi.menu
    local function friendTier(key)
        local friends = currentFriends()
        return friends and friends:TierOf(key) or nil
    end
    lfgFriendTier = friendTier
    guildGreet = addon.GuildGreet.Create({
        className = function(classToken)
            return client:GetClassName(classToken)
        end,
        context = function()
            local guild, partition, normalizer = rosterController:QuietContext()
            if guild == nil then
                return nil
            end
            return partition, normalizer
        end,
        selfKey = function()
            return rosterController:SelfKey()
        end,
        store = function()
            return rosterController:Store()
        end,
        now = function()
            return client:Timestamp()
        end,
        after = function(seconds, callback)
            return client:After(seconds, callback)
        end,
        random = function(low, high)
            return client:Random(low, high)
        end,
        send = function(text)
            return client:SendGuildMessage(text)
        end,
        inInstance = function()
            return client:IsInInstance()
        end,
        inParty = function()
            return client:IsInGroup()
        end,
        -- The Snooze setting's button follows a Snooze pressed on the card.
        onSnoozeChanged = function()
            settings:Changed("greetSnooze")
        end,
        -- Older versions' "greeted" message (GuildGreet.LEGACY_GREETED),
        -- heard within seconds, however much sync traffic is waiting.
        announce = function(message)
            return comm:BroadcastLive(message)
        end,
        addonOnline = addonOnline,
        slowModeMinutes = function()
            return slowModeConfig and slowModeConfig:Minutes() or 0
        end,
        friendTier = friendTier,
        view = greetPrompts,
    })
    -- Dev build only: a test prompt in each group friend tier's look (and
    -- one never grouped with), since waiting for a friend to log in can take
    -- days. Each tier shows a guildmate really in it when the party history
    -- has one, else another guildmate drawn in that tier's look. Greet on
    -- them posts nothing.
    if addon.Identity.isDev then
        local PREVIEW_HOLD_SECONDS = 30
        local TIERS = {
            { tier = nil, name = "Not grouped" },
            { tier = addon.GroupFriends.GROUPED, name = "Grouped" },
            { tier = addon.GroupFriends.FREQUENT, name = "Frequent" },
            { tier = addon.GroupFriends.TOP, name = "Top 5" },
            { tier = addon.GroupFriends.FRIEND, name = "Friend" },
        }
        router:Register("greettest",
            "show a test greet prompt in each group friend tier's look; Greet on them posts nothing" ..
            " (greettest hold: Frequent and Top 5 shown as held in Slow mode for " .. PREVIEW_HOLD_SECONDS ..
            " seconds)",
            function(arguments)
                local friends = currentFriends()
                local _, partition = rosterController:QuietContext()
                if friends == nil or partition == nil then
                    rosterController:Print("Greet test needs a guild.")
                    return
                end
                local function usable(key)
                    local character = partition:GetCharacter(key)
                    return character ~= nil and character.departed == nil and partition:IsInGuild(key)
                        and not guildGreet:IsOwn(key)
                end
                local samples = friends:Samples(usable)
                -- One prompt per player, so each tier needs its own.
                local usedPlayers = {}
                local function claim(key)
                    usedPlayers[guildGreet.policy:PlayerOf(key)] = true
                    return key
                end
                local index
                for index = 1, #TIERS do
                    if TIERS[index].tier ~= nil and samples[TIERS[index].tier] ~= nil then
                        claim(samples[TIERS[index].tier])
                    end
                end
                -- Stand-ins: guildmates never grouped with first, so a
                -- stand-in's real tier doesn't confuse, then anyone.
                local others, grouped = {}, {}
                partition:EachCharacter(function(key)
                    if usable(key) then
                        table.insert(friends:TierOf(key) == nil and others or grouped, key)
                    end
                end)
                table.sort(others)
                table.sort(grouped)
                for index = 1, #grouped do
                    table.insert(others, grouped[index])
                end
                local function standIn()
                    local otherIndex
                    for otherIndex = 1, #others do
                        if not usedPlayers[guildGreet.policy:PlayerOf(others[otherIndex])] then
                            return claim(others[otherIndex])
                        end
                    end
                    return nil
                end
                local entries, shown = {}, {}
                for index = 1, #TIERS do
                    local key = TIERS[index].tier and samples[TIERS[index].tier] or nil
                    local real = key ~= nil
                    key = key or standIn()
                    if key ~= nil then
                        table.insert(entries, { key = key, tier = TIERS[index].tier })
                        local rawName = partition:GetCharacter(key).name or key
                        table.insert(shown, TIERS[index].name .. " (" .. guildGreet:Names(key, rawName).name ..
                            ((real or TIERS[index].tier == nil) and "" or ", stand-in") .. ")")
                    end
                end
                local hold = string.lower(string.match(arguments or "", "^%s*(%S*)") or "") == "hold"
                    and PREVIEW_HOLD_SECONDS or nil
                if guildGreet:Preview(entries, hold) == 0 then
                    rosterController:Print("Greet test: no guildmates to show.")
                    return
                end
                rosterController:Print("Greet test prompts: " .. table.concat(shown, ", ") ..
                    ". Greet on them posts nothing.")
                if not guildGreet:HighlightsFriends() then
                    rosterController:Print("Highlight group friends is off, so they show without marks.")
                end
            end)
    end
    -- The Guild Recruit window stays where it's dragged; the place is saved
    -- account-wide.
    recruitPrompts = addon.RecruitPrompts.Create(client, {
        loadAnchor = function()
            local store = rosterController:Store()
            return store and store:RecruitAnchor()
        end,
        saveAnchor = function(anchor)
            local store = rosterController:Store()
            if store ~= nil then
                store:SetRecruitAnchor(anchor)
            end
        end,
    })
    local function recruitLocation()
        local zone = client:GetZone()
        if zone == nil then
            return nil
        end
        -- Arriving somewhere, the client can put the player in the new
        -- zone's General a moment before it reports the new zone. Until
        -- the two agree there's no General here, so an ad is never sent
        -- to one zone and counted for another.
        local general = client:GetGeneralChannel()
        if general ~= nil and not client:IsChannelOfZone(general, zone.name) then
            general = nil
        end
        return {
            key = zone.key,
            name = zone.name,
            general = general,
            trade = client:GetTradeChannel(),
        }
    end
    -- Guild Recruit keeps its ad times with the current guild.
    guildRecruit = addon.GuildRecruit.Create({
        partition = function()
            local guild, partition = rosterController:QuietContext()
            return guild and partition or nil
        end,
        -- The guild ad's officer settings travel as officer cards.
        shareSetting = function(name, entry)
            shareOfficerCard(addon.RecruitConfig.CardFor("recruit", name, entry))
        end,
        selfKey = function()
            return rosterController:SelfKey()
        end,
        store = function()
            return rosterController:Store()
        end,
        now = function()
            return client:Timestamp()
        end,
        canInvite = function()
            return client:CanGuildInvite()
        end,
        location = recruitLocation,
        -- Advertising on demand also works where the client can't place the
        -- player on a map (the Deeprun Tram): the zone is the one General
        -- is named for.
        here = function()
            local location = recruitLocation()
            if location ~= nil then
                return location
            end
            local general = client:GetGeneralChannel()
            local name = general and client:ChannelZoneName(general)
            if name == nil then
                return nil
            end
            return { key = "zone:" .. name, name = name, general = general, trade = client:GetTradeChannel() }
        end,
        after = function(seconds, callback)
            return client:After(seconds, callback)
        end,
        send = function(text, channelNumber)
            return client:SendChannelMessage(text, channelNumber)
        end,
        inInstance = function()
            return client:IsInInstance()
        end,
        random = function(low, high)
            return client:Random(low, high)
        end,
        -- Heard within seconds, so others' prompts close quickly, however
        -- much sync traffic is waiting.
        announce = function(message)
            return comm:BroadcastLive(message)
        end,
        isOfficer = function(key)
            return officerAuthority:IsOfficer(key)
        end,
        senderIsOfficer = function(sender)
            local guild, _, normalizer = rosterController:QuietContext()
            local key = guild and normalizer:Key(sender)
            return key ~= nil and officerAuthority:IsOfficer(key)
        end,
        keyOf = function(sender)
            local guild, _, normalizer = rosterController:QuietContext()
            return guild and normalizer:Key(sender) or nil
        end,
        isOwnKey = function(key)
            return guildGreet:IsOwn(key)
        end,
        mapName = function(mapID)
            return client:GetMapName(mapID)
        end,
        -- The open leaderboard, recent ads, and the user's own count show
        -- new counts and ad times at once.
        onStatsChanged = function()
            if friendsUi.recruitmentPage ~= nil and agfWindow:IsOpen() and agfWindow:Page() == "recruitment" then
                friendsUi.recruitmentPage:Refresh()
            end
        end,
        isOwn = function(sender)
            local guild, _, normalizer = rosterController:QuietContext()
            local key = guild and normalizer:Key(sender)
            if key == nil then
                return nil
            end
            return guildGreet:IsOwn(key)
        end,
        rosterLoaded = function()
            local count = client:GetGuildRosterCount()
            return count ~= nil and count > 0
        end,
        view = recruitPrompts,
    })
    -- Dev build only: the Advertised Zones tab with stand-in ads and a
    -- stand-in zone turned off, for a guild that isn't advertising. They show
    -- on this player's screen alone until a reload; nothing is saved or sent.
    if addon.Identity.isDev then
        router:Register("adstest", "fill the Recruitment window's Advertised Zones tab with stand-in ads" ..
            " until you reload; nothing is saved or sent", function()
            local guild, partition = rosterController:QuietContext()
            if guild == nil then
                rosterController:Print("Ads test needs a guild.")
                return
            end
            -- Up to three guildmates as who posted, the same ones each time.
            local keys = {}
            partition:EachCharacter(function(key, character)
                if character.departed == nil and partition:IsInGuild(key) then
                    table.insert(keys, key)
                end
            end)
            table.sort(keys)
            local posters = {}
            local index
            for index = 1, math.min(3, #keys) do
                table.insert(posters, { k = keys[index], n = partition:GetCharacter(keys[index]).name })
            end
            local now = client:Timestamp() or 0
            recruitStandIns = { started = now, posters = posters, zones = addon.RecruitStandIns.OffZones(now) }
            rosterController:Print("Stand-in ads are on the Recruitment window's Advertised Zones tab until you" ..
                " reload.")
            agfWindow:Open("recruitment")
            if friendsUi.recruitmentPage ~= nil then
                friendsUi.recruitmentPage:ShowTab(addon.RecruitmentPage.RECENT)
            end
        end)
    end
    settings:OnChange(function(id, value)
        local entry = settings:Entry(id)
        if id == "recruitOptIn" or id == "recruitAd" or id == "recruitUseOfficerAd" or id == "recruitUseOwnAd"
            or id == "recruitMyGeneralGap" or id == "recruitMyTradeGap"
        then
            guildRecruit:Refresh()
        elseif id == "guildGreet" or id == "greetCharacter" then
            guildGreet:OnEnabledChanged(guildGreet:IsEnabled())
        elseif id == "greetInInstances" or id == "greetSnoozeInParty" or id == "greetFriendsWhileSnoozed"
            or id == "greetSnooze"
        then
            guildGreet:OnSnoozeChanged()
        elseif id == "greetHighlightFriends" or id == "greetFor" then
            guildGreet:Refresh()
        elseif id == "friendsOfficers" then
            -- Officers join or leave Friends greetings, and the page's
            -- Officers section shows or goes.
            guildGreet:Refresh()
            if friendsUi.page ~= nil and agfWindow:IsOpen() and agfWindow:Page() == "friends" then
                friendsUi.page:Refresh()
            end
        elseif entry ~= nil and entry.category ~= nil then
            guildGreet:OnCategoryChanged(entry.category, value)
        end
        -- The Greetings page shows these; changed elsewhere, it follows.
        if greetingsUi.page ~= nil and (id == "guildGreet" or id == "welcomeBackMinutes" or id == "greetCharacter"
            or (entry ~= nil and entry.category ~= nil))
        then
            greetingsUi.page:Refresh()
        end
        if greetingsUi.page ~= nil and (id == "welcomeBackMinutes" or id == "greetCap" or id == "welcomeCap"
            or id == "greetSlowMode")
        then
            greetingsUi.page:RefreshSettings()
        end
    end)
    -- What follows a roster update, run once per burst of them (see below).
    local function afterRosterUpdates()
        addon.PerfCounters.Bump("rosterRefreshes")
        recordOwnCharacter()
        -- An officer's add-on keeps the guild log up to date.
        requestGuildLog()
        -- The roster's zones count on the world map, and guildmates it shows
        -- offline or gone leave the board.
        if mapPins ~= nil then
            dropOfflineLocations()
            mapPins:Refresh()
        end
        -- The first loaded roster runs Guild Recruit's login check; a rank
        -- change later can grant or take away invite permission.
        guildRecruit:OnRosterUpdate()
    end
    -- Roster updates come in bursts (logins, the game's own guild window,
    -- other add-ons asking). The scan and the roster window hear each at
    -- once (the scan coalesces them itself). The rest runs at once for the
    -- first update after a quiet second, then at most once a second while
    -- more keep coming, once more after the last of them.
    local ROSTER_BURST_SECONDS = 1
    -- The first loaded roster tells Guild Greet who was already online and
    -- how long everyone else has been away. Tried on every update, burst or
    -- not, until it takes, so nobody coming online meanwhile is missed.
    local function seedGreet()
        guildGreet:OnRosterUpdate(function()
            local guild, _, normalizer = rosterController:QuietContext()
            if guild == nil then
                return nil
            end
            local members = {}
            local _, member
            for _, member in pairs(rosterController:LiveMembers(normalizer)) do
                table.insert(members, member)
            end
            if members[1] == nil then
                return nil
            end
            return members
        end)
    end
    local rosterBurst = { open = false, more = false }
    local function endRosterBurst()
        if rosterBurst.more then
            rosterBurst.more = false
            afterRosterUpdates()
            rosterBurst.open = client:After(ROSTER_BURST_SECONDS, endRosterBurst)
        else
            rosterBurst.open = false
        end
    end
    -- A rank's permissions changed: ask the rank flags again.
    client:ObserveGuildRanks(function()
        officerAuthority:Reset()
    end)
    client:ObserveGuildRoster(function()
        addon.PerfCounters.Bump("rosterUpdates")
        -- Ranks may have changed: ask the rank flags again.
        officerAuthority:Reset()
        rosterController:OnRosterUpdate()
        seedGreet()
        -- Online changes reach the other linked guilds.
        addon.fellowship.network:Publish(false)
        if rosterBurst.open then
            rosterBurst.more = true
            return
        end
        afterRosterUpdates()
        -- Without a timer, every update runs at once.
        rosterBurst.open = client:After(ROSTER_BURST_SECONDS, endRosterBurst)
    end)
    -- Chat tags read the same guild context as the roster.
    chatAnnotator = addon.ChatAnnotator.Create({
        context = function()
            local guild, partition, normalizer = rosterController:QuietContext()
            if guild == nil then
                return nil
            end
            return partition, normalizer
        end,
        isSecret = function(value)
            return client:IsSecretValue(value)
        end,
        enabled = function()
            local store = rosterController:Store()
            return store == nil or store:ChatTagsEnabled()
        end,
        colorFor = function(kind)
            local store = rosterController:Store()
            return store and store:ChatTagColor(kind)
        end,
        anchorOf = function(memberId)
            local roster = rosterCardsOf()
            return roster and addon.DiscordSightings.Create(roster):AnchoredPlayer(memberId) or nil
        end,
        -- Tags follow local edits, scans and guild sync.
        revision = function()
            local guild, partition = rosterController:QuietContext()
            return (guild and partition.key or "") .. "#" .. rosterController:DataRevision()
        end,
    })
    -- Officers see out-of-date guild notes in the game's guild roster. The
    -- audit is cached until the roster's data changes.
    -- Guild notes as requests, for officers once the guild is on cards:
    -- each note's read requests and what to show for it, worked out again
    -- when the roster or the cards change.
    local noteCache
    noteView = function()
        local guild, partition, normalizer = rosterController:QuietContext()
        local roster = rosterCardsOf and rosterCardsOf()
        if guild == nil or roster == nil or not roster:Active()
            or not officerAuthority:IsOfficer(rosterController:SelfKey())
        then
            return nil
        end
        -- Another guild's notes count too (their `Confirm:`s).
        local stamp = rosterController:AuditStamp(partition) .. "#"
            .. (addon.fellowship.network and addon.fellowship.network:NotesRevision() or 0)
        if noteCache == nil or noteCache.stamp ~= stamp or noteCache.version ~= noteVersion then
            local read = noteInboxOf(roster):Read(liveNotes(), addon.fellowship.notes())
            local function name(key)
                local character = partition:GetCharacter(key)
                return normalizer:Display((character and character.name) or key) or key
            end
            local byKey = {}
            local key, entry
            for key, entry in pairs(read) do
                byKey[key] = addon.NoteInbox.Describe(entry, name)
            end
            noteCache = { stamp = stamp, version = noteVersion, read = read, byKey = byKey, name = name,
                normalizer = normalizer }
        end
        return noteCache
    end
    local auditCache
    local function noteAudit()
        local guild, partition, normalizer = rosterController:QuietContext()
        if guild == nil then
            return nil
        end
        local members = rosterController:LiveMembers(normalizer)
        local stamp = rosterController:AuditStamp(partition)
        if auditCache == nil or auditCache.stamp ~= stamp then
            local rows = addon.NoteAudit.Build({
                partition = partition,
                members = members,
                normalizer = normalizer,
                rules = clientProfile.nameRules,
            })
            local byKey = {}
            local index
            for index = 1, #rows do
                byKey[rows[index].key] = rows[index]
            end
            auditCache = { stamp = stamp, byKey = byKey, normalizer = normalizer }
        end
        return auditCache
    end
    guildNoteOverlay = addon.GuildNoteOverlay.Create({
        client = client,
        isOfficer = function()
            return officerAuthority:IsOfficer(rosterController:SelfKey())
        end,
        rowFor = function(name)
            -- On cards, notes are requests: what happened to them, and
            -- what each should read once cleared. No out-of-date notes.
            local view = noteView()
            if view ~= nil then
                local key = view.normalizer:Key(name)
                local described = key and view.byKey[key]
                if described == nil then
                    return nil
                end
                return {
                    key = key,
                    label = addon.NoteInbox.SHOULD_READ,
                    suggested = addon.NoteInbox.Shown(described),
                    problems = described.lines,
                    noIgnore = true,
                    -- A waiting Alt: has its line, and no marker.
                    noMarker = not described.clear,
                }
            end
            local guild, partition = rosterController:QuietContext()
            if guild ~= nil and partition:IsOnCards() then
                return nil
            end
            local audit = noteAudit()
            local key = audit and audit.normalizer:Key(name)
            return key and audit.byKey[key] or nil
        end,
        ignore = function(row)
            local guild, partition = rosterController:QuietContext()
            if guild ~= nil and partition:IgnoreNote(row.key, row.fingerprint, row.suggested) then
                auditCache = nil
            end
        end,
        -- Selecting a member there opens the player panel for their
        -- player, for anyone.
        showPlayer = function(name)
            return friendsUi.followGuildRoster(name)
        end,
        -- Officers see why a selected alt should be promoted to match.
        matchFor = function(name)
            return promotions.matchFor(name)
        end,
        -- Officers see which members are ready for promotion, and which
        -- alts to promote to match their player (that flag wins): worked
        -- out once per redraw of the rows.
        readyCheck = function()
            local ready = promotions.readyKeys()
            local match = promotions.matchKeys()
            local guild, _, normalizer = rosterController:QuietContext()
            if ready == nil or guild == nil then
                return nil
            end
            match = match or {}
            return function(name)
                local key = normalizer:Key(name)
                if key == nil then
                    return nil
                end
                if match[key] ~= nil then
                    return "match", promotions.rankName(match[key])
                end
                return ready[key] == true and "ready" or nil
            end
        end,
    })
    -- Guildmates on the map: add-on users share where they are with the
    -- guild, and each other's dots are drawn on the zone map and minimap.
    local function isOwnCharacter(key)
        local guild, partition = rosterController:QuietContext()
        if guild == nil then
            return false
        end
        local selfKey = rosterController:SelfKey()
        if key == selfKey then
            return true
        end
        local own = selfKey and partition:GetCharacter(selfKey)
        local character = partition:GetCharacter(key)
        if own ~= nil and character ~= nil and own.player == character.player then
            return true
        end
        local owned = partition:OwnCharacters()
        local index
        for index = 1, #owned do
            if owned[index] == key then
                return true
            end
        end
        return false
    end
    locationBoard = addon.LocationBoard.Create({ isOwn = isOwnCharacter })
    locationScheduler = addon.LocationScheduler.Create()
    -- Guildmates the roster (or, for a linked guild's, its add-ons) shows
    -- offline, or no longer lists, leave the board (and so stop getting whispers). Nothing is dropped while the
    -- roster hasn't loaded.
    dropOfflineLocations = function()
        local guild, _, normalizer = rosterController:QuietContext()
        if guild == nil then
            return
        end
        local members = rosterController:LiveMembers(normalizer)
        if next(members) == nil then
            return
        end
        -- Linked guilds' members, as their add-ons report them, too.
        local network = addon.fellowship.network
        local others = network ~= nil and network:Members() or {}
        locationBoard:Keep(function(key)
            local member = members[key] or others[key]
            return member ~= nil and member.online == true
        end)
    end
    -- A guildmate the game reports offline, gone from the guild, or not
    -- playing (a whisper to them failed) leaves the board at once, without
    -- waiting for the roster, so they get no more whispers.
    dropLocationOf = function(name)
        local guild, _, normalizer = rosterController:QuietContext()
        local key = guild and normalizer:Key(name) or nil
        if key ~= nil and locationBoard:Drop(key) then
            mapPins:Refresh()
        end
    end
    -- The roster keys of everyone in the player's party or raid, or nil
    -- outside a group. Forever gives group members only their first name,
    -- so the roster decides, as for the group history. Looked up again when
    -- the group or the roster's size changes, or while a guildmate in it
    -- can't be placed.
    local groupCache = { signature = nil, keys = nil }
    local function groupKeys()
        if not client:IsInGroup() then
            return nil
        end
        local members = client:GetGroupMembers()
        local parts = {}
        local index
        for index = 1, #members do
            parts[index] = tostring(members[index].name) .. "/" .. tostring(members[index].guid)
        end
        -- A roster still loading may not name everyone yet.
        local signature = tostring(client:GetGuildRosterCount()) .. "|" .. table.concat(parts, ";")
        if groupCache.signature == signature then
            return groupCache.keys
        end
        local keys = {}
        local complete = true
        for index = 1, #members do
            local key = rosterController:RosterKeyFor(members[index].name, members[index].guid)
            if key ~= nil then
                keys[key] = true
            elseif members[index].inGuild then
                -- A guildmate the roster can't place yet: looked up again
                -- next time.
                complete = false
            end
        end
        groupCache.signature = complete and signature or nil
        groupCache.keys = keys
        return keys
    end
    -- A board entry as the map shows it: with the character's name and its
    -- chat tag (alias or main), dimmed while the player is in a group it
    -- isn't in, and marked `grouped` when it's in the player's group.
    local function describeLocations(entries)
        local guild, partition, normalizer = rosterController:QuietContext()
        if guild == nil then
            return {}
        end
        local group = groupKeys()
        local people = addon.PlayerService.Create(partition, { normalizer = normalizer })
        local described = {}
        local index
        for index = 1, #entries do
            local entry = entries[index]
            local tag = people:ChatTag(entry.key)
            table.insert(described, {
                key = entry.key,
                mapId = entry.mapId,
                x = entry.x,
                y = entry.y,
                class = entry.class,
                level = entry.level,
                name = people:CharacterName(entry.key) or entry.key,
                label = tag and tag.text or nil,
                fromRoster = entry.fromRoster,
                dimmed = group ~= nil and not group[entry.key] or nil,
                grouped = group ~= nil and group[entry.key] or nil,
            })
        end
        return described
    end
    -- The continent and world map each zone map sits in, looked up once.
    local mapParents = {}
    local function parentsOf(mapId)
        if mapParents[mapId] == nil then
            mapParents[mapId] = client:GetMapParents(mapId)
        end
        return mapParents[mapId]
    end
    -- Zone maps by name, looked up once the client's maps give any.
    local zoneMaps
    -- Online guildmates whose roster zone is a zone on the map, for the
    -- world map markers (the board leaves out those it has a position for).
    local function rosterLocations()
        local guild, _, normalizer = rosterController:QuietContext()
        if guild == nil then
            return {}
        end
        if zoneMaps == nil or next(zoneMaps) == nil then
            zoneMaps = client:GetZoneMapIds()
        end
        local found = {}
        local key, member
        for key, member in pairs(rosterController:LiveMembers(normalizer)) do
            local mapId = member.online and member.zone ~= nil and zoneMaps[member.zone] or nil
            if mapId ~= nil then
                table.insert(found, { key = key, mapId = mapId, class = member.classToken, level = member.level })
            end
        end
        return found
    end
    -- Map markers: per zone on its continent's map, and per continent on
    -- the world map, counting guildmates the roster places in a zone.
    local function locationMarkers()
        local markers = {}
        local function add(grouped, shownOn)
            local index
            for index = 1, #grouped do
                local marker = grouped[index]
                local mapId = shownOn(marker.area)
                if mapId ~= nil then
                    marker.mapId = mapId
                    marker.people = describeLocations(marker.people)
                    table.insert(markers, marker)
                end
            end
        end
        local roster = rosterLocations()
        add(locationBoard:Markers(function(mapId)
            return mapId
        end, roster), function(zone)
            return parentsOf(zone).continent
        end)
        add(locationBoard:Markers(function(mapId)
            return parentsOf(mapId).continent
        end, roster), function(continent)
            return parentsOf(continent).world
        end)
        return markers
    end
    -- Guildmates only the roster places, as dots at their zone's center on
    -- the zone map: the roster names nothing closer.
    local function rosterDots()
        local zones = locationBoard:Markers(function(mapId)
            return mapId
        end, rosterLocations())
        local found = {}
        local index, each
        for index = 1, #zones do
            for each = 1, #zones[index].people do
                local person = zones[index].people[each]
                if person.fromRoster then
                    person.x, person.y = 0.5, 0.5
                    table.insert(found, person)
                end
            end
        end
        return found
    end
    mapPins = addon.MapPins.Create({
        client = client,
        -- Groupmates get no zone map or minimap dot: the game marks them
        -- already. They still count in the markers.
        dots = function()
            local dots = {}
            local described = describeLocations(locationBoard:All())
            local fromRoster = describeLocations(rosterDots())
            local index
            for index = 1, #fromRoster do
                table.insert(described, fromRoster[index])
            end
            for index = 1, #described do
                if not described[index].grouped then
                    table.insert(dots, described[index])
                end
            end
            return dots
        end,
        markers = locationMarkers,
        -- The minimap only needs the guildmates heard in the player's zone.
        nearby = function(zone)
            local entries = locationBoard:All()
            local inZone = {}
            local index
            for index = 1, #entries do
                if entries[index].mapId == zone then
                    table.insert(inZone, entries[index])
                end
            end
            local dots = {}
            local described = describeLocations(inZone)
            for index = 1, #described do
                if not described[index].grouped then
                    table.insert(dots, described[index])
                end
            end
            return dots
        end,
        zone = function()
            local spot = client:GetPlayerPosition()
            return spot and spot.mapId or nil
        end,
        shown = function()
            local store = rosterController:Store()
            return store == nil or store:GuildMapEnabled("show")
        end,
    })
    -- A location from a guildmate: only from a character in the guild (a
    -- linked guild's counts), about itself. Over the Fellowship's channel
    -- (`route` LfgReach.ROUTE_CHANNEL), only where a linked guild's member
    -- is, or that it's off the map: our guildmates' are heard over the
    -- guild, in order, while the channel's copy may come late.
    onLocationMessage = function(message, sender, route)
        if not addon.LocationProtocol.IsValid(message) then
            return
        end
        local guild, partition, normalizer = rosterController:QuietContext()
        local senderKey = guild and normalizer:Key(sender) or nil
        if senderKey == nil or not partition:IsInGuild(senderKey) then
            return
        end
        if route == addon.LfgReach.ROUTE_CHANNEL and (addon.LocationProtocol.FELLOWSHIP_TYPES[message.t] ~= true
            or rosterController:LiveMembers(normalizer)[senderKey] ~= nil)
        then
            return
        end
        local changed
        if message.t == addon.LocationProtocol.TYPE_HIDE then
            changed = locationBoard:OnHide(message, senderKey)
        else
            changed = locationBoard:OnLocation(message, senderKey, client:Timestamp() or 0, sender)
        end
        if changed then
            mapPins:Refresh()
        end
    end
    -- Sends the player's location when it's due, and asks again every few
    -- seconds.
    local function shareLocation()
        -- Nothing goes out in combat, a boss encounter or a keystone run.
        if comm:IsBusy() then
            return
        end
        local store = rosterController:Store()
        local sharing = store == nil or store:GuildMapEnabled("share")
        local inInstance = client:IsInInstance()
        local spot
        if sharing and not inInstance then
            spot = client:GetPlayerPosition()
            if spot == nil then
                return
            end
            spot.class = client:GetPlayerClass()
            spot.level = client:GetPlayerLevel()
            if spot.class == nil or spot.level == nil then
                return
            end
        end
        local character = rosterController:SelfKey()
        local now = client:Timestamp()
        local message = locationScheduler:Tick({ now = now, character = character, spot = spot, sharing = sharing,
            inInstance = inInstance })
        if message ~= nil then
            comm:Broadcast(message)
            -- Linked guilds' members hear it over the Fellowship's channel.
            if lfgJoin.linked() and addon.LocationProtocol.FELLOWSHIP_TYPES[message.t] then
                comm:BroadcastChannel(message)
            end
        end
        if not sharing or inInstance then
            return
        end
        -- Guildmates in the same zone hear more often: by whisper when
        -- there are few, in one guild message when there are many.
        local near, targets, toGuild = locationScheduler:Near({ now = now, character = character, spot = spot,
            guildmates = locationBoard:All() })
        if toGuild then
            comm:Broadcast(near)
            return
        end
        local index
        for index = 1, #(targets or {}) do
            -- Someone known to be offline is skipped; only a whisper that
            -- couldn't be sent counts as a failure.
            local sent, why = comm:Whisper(near, targets[index], false, { feature = "near location" })
            if not sent and why ~= "offline" then
                locationScheduler:WhisperFailed()
                return
            end
        end
    end
    shareLocationNow = shareLocation
    local sharing = false
    startLocations = function()
        mapPins:Start()
        if sharing then
            return
        end
        local function tick()
            -- Guildmates who went quiet drop off the map.
            if locationBoard:Expire(client:Timestamp()) then
                mapPins:Refresh()
            end
            shareLocation()
            local scheduler = addon.LocationScheduler
            sharing = client:After(scheduler.NEAR_ENABLED and scheduler.NEAR_TICK_SECONDS or scheduler.TICK_SECONDS,
                tick)
        end
        tick()
        -- A new zone goes out promptly (within the scheduler's minimum gap:
        -- asked again once it has passed), and the minimap shows the new
        -- zone's guildmates.
        client:ObserveZone(function()
            shareLocation()
            client:After(addon.LocationScheduler.MIN_GAP_SECONDS, shareLocation)
            mapPins:Refresh()
        end)
    end
    entryPoints = addon.EntryPoints.Create({
        client = client,
        toggle = function()
            friendsUi.showRoster(true)
        end,
        minimapState = function()
            local store = rosterController:Store()
            return store and store:GetMinimapState()
        end,
    })
else
    -- Never touch saved data on a client we cannot identify.
    client:Print(addon.Identity.chatPrefix .. " This game client is not supported (" ..
        clientProfile.reason .. "). Supported clients are WoW Forever and WoW Retail. " ..
        "Saved data was left unchanged.")
end

local lifecycle = addon.Lifecycle.Create(client, router, persistence, rosterController and function()
    -- In case the region wasn't known yet when saved data loaded.
    persistence:MoveToHomeRealm()
    rosterController:OnSavedDataReady()
    -- Long absence is gone: its saved greetings and switch go too.
    local store = rosterController:Store()
    if store ~= nil then
        addon.GreetingLibrary.RemoveLongAbsence(store:GetGreetState())
    end
    if lfgButton ~= nil then
        lfgButton:Refresh()
    end
    -- The board drops listings gone quiet, and the button follows, even
    -- with nothing else happening.
    local function tickLfg()
        if lfgJoin.keepPartners ~= nil then
            lfgJoin.keepPartners()
        end
        lfgRefresh()
        -- Once on the Greater channel, ask for the partner groups
        -- guildmates hold.
        if lfgJoin.askPartners ~= nil then
            lfgJoin.askPartners()
        end
        client:After(addon.LfgBoard.REFRESH_SECONDS, tickLfg)
    end
    tickLfg()
    -- Without the comm libraries, sync simply stays off, and Guild Greet and
    -- Guild Recruit work uncoordinated.
    -- A guildmate on a newer release flags this one "Out of date".
    comm:OnHeard(function(sender, heardVersion)
        heardFrom(sender)
        if addon.versionWatcher:Heard(heardVersion, sender) and agfWindow ~= nil then
            agfWindow:SetNewerVersion((addon.versionWatcher:Newer()))
        end
    end)
    if comm:Start(function(message, sender, prefix)
        if message.t == addon.GuildGreet.TYPE_GREETED then
            guildGreet:OnGreeted(message, sender)
        elseif addon.GuildRecruit.TYPES[message.t] ~= nil then
            guildRecruit:OnMessage(message, sender)
        elseif message.t == addon.LfgProtocol.TYPE_PARTNERS_ASK or message.t == addon.LfgProtocol.TYPE_PARTNERS_TAKEN then
            lfgJoin.onHandoff(message, sender)
        elseif addon.LfgProtocol.TYPES[message.t] ~= nil and message.t ~= addon.LfgProtocol.TYPE_ASK
            and message.t ~= addon.LfgProtocol.TYPE_ANSWER and message.t ~= addon.LfgProtocol.TYPE_ROLE
            and message.t ~= addon.LfgProtocol.TYPE_REPLY and message.t ~= addon.LfgProtocol.TYPE_PARTNERS
            and message.t ~= addon.LfgProtocol.TYPE_INVITE and message.t ~= addon.LfgProtocol.TYPE_INVITE_ANSWER
            and message.t ~= addon.LfgProtocol.TYPE_HOLD and message.t ~= addon.LfgProtocol.TYPE_RELEASE
            and message.t ~= addon.LfgProtocol.TYPE_LEAD
        then
            -- Asks, answers, roles, replies, invites, lead hand-offs and
            -- handed-over partner groups are only ever whispered.
            onLfgMessage(message, sender, prefix)
        elseif addon.LocationProtocol.TYPES[message.t] ~= nil then
            onLocationMessage(message, sender)
        elseif addon.CardSync.IsMessage(message) then
            cardSync:Receive(message, sender)
        end
    end, function(message, sender, prefix)
        -- Only guild map updates, Guild LFG
        -- Board asks and answers, invites, and, to officers who miss the officer
        -- channel, guild log messages are whispered.
        if addon.LocationProtocol.TYPES[message.t] ~= nil then
            onLocationMessage(message, sender)
        elseif message.t == addon.LfgProtocol.TYPE_ASK or message.t == addon.LfgProtocol.TYPE_ANSWER
            or message.t == addon.LfgProtocol.TYPE_ROLE or message.t == addon.LfgProtocol.TYPE_REPLY
            or message.t == addon.LfgProtocol.TYPE_INVITE or message.t == addon.LfgProtocol.TYPE_INVITE_ANSWER
            or message.t == addon.LfgProtocol.TYPE_HOLD or message.t == addon.LfgProtocol.TYPE_RELEASE
            or message.t == addon.LfgProtocol.TYPE_LEAD
        then
            onLfgMessage(message, sender, prefix)
        elseif message.t == addon.LfgProtocol.TYPE_PARTNERS then
            lfgJoin.onHandoff(message, sender)
        elseif addon.CardSync.IsMessage(message) then
            -- Officer-tier cards count only from an officer to an officer
            -- (both by the officer rule): v1.4.0 officers whose rank can't
            -- speak whisper them. From anyone else they're refused.
            local senderKey = cardSync.keyOf(sender)
            cardSync:Receive(message, sender, senderKey ~= nil and officerAuthority:IsOfficer(senderKey)
                and cardSync.selfIsOfficer())
        elseif addon.GuildLogSync.TYPES[message.t] ~= nil then
            onOfficerLogMessage(message, sender)
        end
    end, function(message, sender)
        -- Only guild log messages go to the officer channel.
        if addon.CardSync.IsMessage(message) then
            cardSync:Receive(message, sender, true)
        elseif addon.GuildLogSync.TYPES[message.t] ~= nil then
            onOfficerLogMessage(message, sender)
        end
    end, function(message, sender, _, verdict, facts)
        -- The Fellowship's channel: its cards, linked guilds' LFG listings,
        -- their ends and Playing parties, their members' locations, and the
        -- channel probe. Nothing while we aren't in one: anything heard
        -- then came from another channel (the Greater Fellowship's public
        -- one, where only the Greater prefix counts).
        if addon.fellowship.network:Channel() == nil then
            return
        end
        if addon.CardSync.IsMessage(message) then
            addon.fellowship.sync:Receive(message, sender)
        elseif addon.LfgReach.CarriesGuild(message.t) then
            onLfgMessage(message, sender, addon.LfgReach.ROUTE_CHANNEL)
        elseif message.t == addon.LfgProtocol.TYPE_PARTNERS_ASK or message.t == addon.LfgProtocol.TYPE_PARTNERS_TAKEN then
            lfgJoin.onHandoff(message, sender)
        elseif addon.LocationProtocol.TYPES[message.t] ~= nil then
            onLocationMessage(message, sender, addon.LfgReach.ROUTE_CHANNEL)
        elseif message.t == addon.FellowshipNetwork.TYPE_PROBE then
            addon.fellowship.network:Heard(message, addon.fellowship.sync.keyOf(sender), verdict, facts)
        end
    end, function(message, sender, channelFacts)
        -- The Greater Fellowship's public channel: partners' shared
        -- listings and their ends, and other Fellowships' presences (and
        -- our own).
        if addon.LfgReach.IsGreater(message.t) then
            onLfgMessage(message, sender, addon.LfgReach.ROUTE_GREATER)
        else
            addon.fellowship.greaterNetwork:Heard(message, nil, channelFacts)
        end
    end, function(message, sender, _, verdict, facts)
        -- Refused as not from the Fellowship's channel: only the probe
        -- reports it.
        if message.t == addon.FellowshipNetwork.TYPE_PROBE then
            addon.fellowship.network:Refused(message, addon.fellowship.sync.keyOf(sender), verdict, facts)
        end
    end) then
        cardSync:Start()
        startLocations()
    end
    -- The minimap button needs saved data for its position.
    entryPoints:Start()
    guildNoteOverlay:Start()
    -- The AddOns options' page with its Open Guild Fellowship button.
    addonOptions:Register()
    -- Without the system message event, Guild Greet simply never prompts.
    client:ObserveGuildEventLog(function()
        readGuildLog()
    end)
    -- A guild chat line naming someone with a greet prompt counts as a
    -- greeting for them, whoever typed it.
    client:ObserveGuildChat(function(message, sender, discordInfo)
        guildGreet:OnGuildChat(message, sender)
        observeDiscordLine(message, sender, discordInfo)
    end)
    client:ObservePresence(function(kind, name)
        -- Whispers wait for or skip whoever the game says isn't playing.
        if kind == "notFound" then
            comm:NotFound(name)
        elseif kind == "offline" then
            comm:MarkOffline(name)
        elseif kind == "online" then
            comm:MarkOnline(name)
        end
        if kind == "join" or kind == "leave" then
            recordLiveMembership(kind, name)
        end
        if dropLocationOf ~= nil and (kind == "offline" or kind == "leave" or kind == "removed"
            or kind == "notFound")
        then
            dropLocationOf(name)
        end
        if kind == "offline" then
            -- A group member's logout first, before the party is looked at
            -- again.
            lfgJoin.swapOffline(name)
            lfgOnOffline(name)
            -- A held slot's alt that logs out waits again for its next login.
            lfgJoin.invites:Left(string.match(name, "^[^%-]+") or name)
        elseif kind == "online" then
            lfgJoin.swapOnline(name)
            lfgJoin.holdOnline(name)
        end
        if kind == "notFound" then
            return
        end
        guildGreet:OnPresence(kind, name)
        if kind == "join" then
            guildWelcome:OnJoined(name)
        end
    end)
    -- Prompts wait out combat and boss encounters.
    local busy = client:ObserveCombat(function(inCombat)
        guildGreet:OnCombatChanged(inCombat)
        guildRecruit:OnCombatChanged(inCombat)
        -- The LFG button's glow waits out combat.
        lfgRefresh()
        -- A location held back by combat goes out once it ends.
        if not inCombat and shareLocationNow ~= nil then
            client:After(1, shareLocationNow)
        end
        -- So does a scan's adoption and note handling.
        if not inCombat then
            addon.scanTail.resume()
        end
    end)
    if busy then
        guildGreet:OnCombatChanged(true)
        guildRecruit:OnCombatChanged(true)
    end
    -- Advertise prompts follow the player from zone to zone, and greet
    -- prompts close on entering an instance where greetings snooze.
    client:ObserveZone(function()
        addon.scanTail.resume()
        guildRecruit:Refresh()
        guildGreet:OnSnoozeChanged()
        -- A guessed purpose follows the party into a dungeon; relevance and
        -- Nearby follow the zone; no glow in instances.
        lfgOnZone()
    end)
    guildRecruit:Refresh()
    -- Every party with guildmates goes into the local group history.
    client:ObserveParty(function()
        -- The listing follows the party, and the drawer shows it; no glow
        -- while in one. A listing taken over first, so history has its
        -- dungeon. A held slot's alt that joined uses up its hold.
        lfgJoin.syncHolds()
        lfgOnParty()
        recordParty()
        -- Joining a group snoozes greetings while that's on.
        guildGreet:OnSnoozeChanged()
        -- Groupmates leave the maps' dots, and those outside the group
        -- are dimmed.
        if mapPins ~= nil then
            mapPins:Refresh()
        end
    end)
    -- Guild Mail follows the mailbox, and sends its next mail when the game
    -- answers the last. Officers get its tab on the mailbox.
    client:ObserveMail(function(kind, blockedAddon, blockedCall)
        if kind == "error" then
            -- The text follows an error number; older clients pass only the
            -- text.
            local message = type(blockedCall) == "string" and blockedCall or blockedAddon
            guildMail:OnError(message)
            return
        end
        if kind == "blocked" then
            -- Only this add-on's blocked SendMail matters here; the event
            -- fires for every add-on.
            if blockedAddon ~= addonName or not string.find(tostring(blockedCall), "SendMail", 1, true) then
                return
            end
            if guildMail:OnBlocked() then
                rosterController:Print("The game blocked Guild Mail's send. Press Send next for each mail.")
            end
            return
        end
        if kind == "open" then
            -- The tab first, so its title shows the welcomes waiting.
            pcall(mailboxTab.Install, mailboxTab, guildMail:ShowsMailboxTab())
            guildMail:OnMailboxOpened()
        elseif kind == "close" then
            guildMail:OnMailboxClosed()
        elseif kind == "sent" then
            guildMail:OnSent()
        elseif kind == "failed" then
            guildMail:OnFailed(nil)
        elseif kind == "money" then
            -- The money line, and whether the postage is affordable.
            guildMail:Refresh()
        end
        -- Errors, money and blocked calls only matter while mailing.
        client:SetMailListening(guildMail:WantsGameEvents())
    end)
    -- Without a chat filter API, chat is simply left untagged.
    client:AddChatMessageFilter(addon.ChatAnnotator.EVENTS, function(event, message, sender, lineId, discordInfo)
        return chatAnnotator:Annotate(event, message, sender, lineId, discordInfo)
    end)
    -- The game answers a whisper to someone who just logged off with "No
    -- player named ... is currently playing."; when the add-on sent that
    -- whisper, the line is hidden.
    client:HidePlayerNotFound(function(name)
        return comm:WhisperedRecently(name)
    end, function()
        return comm:WhisperedAnyRecently()
    end)
end)

addon.client = client
addon.clientProfile = clientProfile
addon.libraryCheck = libraryCheck
addon.lifecycle = lifecycle
addon.persistence = persistence
addon.rosterController = rosterController
addon.entryPoints = entryPoints
addon.guildNoteOverlay = guildNoteOverlay
addon.locationBoard = locationBoard
addon.mapPins = mapPins
addon.chatAnnotator = chatAnnotator
addon.comm = comm
addon.settings = settings
addon.agfWindow = agfWindow
addon.lfgButton = lfgButton
addon.addonOptions = addonOptions
addon.guildGreet = guildGreet
addon.guildRecruit = guildRecruit
addon.guildWelcome = guildWelcome
addon.promotions = promotions
addon.lfgListing = lfgListing
addon.lfgBoard = lfgBoard
addon.lfgTrigger = lfgTrigger
addon.lfgAvailable = lfgJoin.available
addon.lfgHeardAvailable = lfgJoin.heardAvailable
addon.cardSync = cardSync
addon.officerAuthority = officerAuthority
addon.router = router
addon.version = version

lifecycle:Start()
