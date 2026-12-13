local _, addon = ...

-- The Greater Fellowship page's rows (boards P4, P5). Everyone sees the
-- partner guilds we share the LFG Board with; officers also get the Join
-- switch, requests from Fellowships that added us (Accept, Ignore), every
-- partner we list with its status, Add partner and Remove, and the
-- Ignored requests, each with Accept. Everyone sees the partner guilds they
-- hid on their own account, each with Show again.
-- Pure: PartnerLinks' state and the formatters are handed in.
local GreaterFellowshipViewModel = {
    SWITCH_LABEL = "Join the Greater Fellowship",
    SWITCH_INFO = "Share the LFG Board with partner guilds. Members only listen until you have a partner.",
    MEMBER_INTRO = "Your guild shares the LFG Board with these partner guilds. Their open groups show under"
        .. " Partners.",
    MEMBER_OFF = "Your guild hasn't joined the Greater Fellowship. Officers can turn it on here.",
    HEADING = "Partner guilds",
    REQUESTS_HEADING = "Requests",
    IGNORED = "Ignored requests",
    HIDDEN_HEADING = "Hidden on your account",
    HIDDEN_LEGEND = "Right-click a partner group to hide its guild.",
    OFFICER_LEGEND = "Two Fellowships connect once each adds the other.",
    MEMBER_LEGEND = "Officers manage partners.",
    OFFICER_EMPTY = "No partner guilds yet. Add one by its exact name.",
    MEMBER_EMPTY = "No partner guilds yet.",
    STATUS = {
        connected = "Connected",
        waiting = "Waiting for them to add you",
    },
    DOTS = {
        connected = "green",
        waiting = "gold",
    },
}
addon.GreaterFellowshipViewModel = GreaterFellowshipViewModel

-- The partner's other linked guilds, as "With A, B", or nil.
local function withText(row)
    local others = {}
    local index
    for index = 1, #(row.guilds or {}) do
        if row.guilds[index] ~= row.name then
            table.insert(others, row.guilds[index])
        end
    end
    return others[1] ~= nil and ("With " .. table.concat(others, ", ")) or nil
end

-- inputs:
--   state       PartnerLinks.Resolve's result, or nil outside a guild
--   canEdit     whether the user is an officer
--   formatDate  function(time) -> "Dec 10"
--   nameOf      function(key) -> a character's name to show
--   hidden      the guilds the player hid, { [guild] = when }, or nil
-- Returns nil outside a guild, else { canEdit, on, intro?, heading, legend,
-- partners = { { name, sub, status, statusText, dot, canRemove } }, empty
-- (text while there are no rows, else nil), requests = { { name, title,
-- sub, dot } } and ignored = { { name, sub } } (officers only, else empty),
-- ignoredLabel ("Ignored requests (n)", or nil with none), hidden = { {
-- name, sub } } by name, hiddenHeading, hiddenLegend }.
function GreaterFellowshipViewModel.Build(inputs)
    local state = inputs.state
    if state == nil then
        return nil
    end
    local canEdit = inputs.canEdit == true
    local function date(time)
        return inputs.formatDate and inputs.formatDate(time) or tostring(time)
    end
    local rows = {}
    local index
    for index = 1, #(state.partners or {}) do
        local partner = state.partners[index]
        local connected = partner.status == addon.PartnerLinks.STATUS_CONNECTED
        if canEdit or connected then
            local with = withText(partner)
            local sub
            if canEdit then
                local by = partner.listedBy and (inputs.nameOf and inputs.nameOf(partner.listedBy) or partner.listedBy)
                local added = partner.listedAt and (date(partner.listedAt) .. (by and (" by " .. by) or "")) or nil
                if with ~= nil then
                    sub = with .. (added and (" \194\183 added " .. added) or "")
                else
                    sub = added and ("Added " .. added) or ""
                end
            else
                local since = partner.listedAt and date(partner.listedAt) or nil
                if with ~= nil then
                    sub = with .. (since and (" \194\183 partner since " .. since) or "")
                else
                    sub = since and ("Partner since " .. since) or ""
                end
            end
            table.insert(rows, {
                name = partner.name,
                sub = sub,
                status = partner.status,
                statusText = GreaterFellowshipViewModel.STATUS[partner.status],
                dot = GreaterFellowshipViewModel.DOTS[partner.status],
                canRemove = canEdit,
            })
        end
    end
    local requests, ignored = {}, {}
    if canEdit then
        for index = 1, #(state.incoming or {}) do
            local request = state.incoming[index]
            local with = withText(request)
            local heard = request.heard and date(request.heard) or nil
            local sub = with
            if heard ~= nil then
                sub = with and (with .. " \194\183 " .. heard) or heard
            end
            table.insert(requests, { name = request.name, title = request.name .. " added you as a partner",
                sub = sub or "", dot = "gold" })
        end
        for index = 1, #(state.ignored or {}) do
            local guild = state.ignored[index]
            local with = withText(guild)
            local at = guild.ignoredAt and ("ignored " .. date(guild.ignoredAt)) or nil
            local sub = with
            if at ~= nil then
                sub = with and (with .. " \194\183 " .. at) or ("Ignored " .. date(guild.ignoredAt))
            end
            table.insert(ignored, { name = guild.name, sub = sub or "" })
        end
    end
    local hidden = {}
    local name, at
    for name, at in pairs(inputs.hidden or {}) do
        table.insert(hidden, { name = name, sub = "Hidden " .. date(at) .. " \194\183 their groups don't show for you" })
    end
    table.sort(hidden, function(a, b)
        return a.name < b.name
    end)
    local intro
    if not canEdit then
        intro = state.on and GreaterFellowshipViewModel.MEMBER_INTRO or GreaterFellowshipViewModel.MEMBER_OFF
    end
    return {
        canEdit = canEdit,
        on = state.on == true,
        intro = intro,
        heading = GreaterFellowshipViewModel.HEADING,
        legend = canEdit and GreaterFellowshipViewModel.OFFICER_LEGEND or GreaterFellowshipViewModel.MEMBER_LEGEND,
        partners = rows,
        requests = requests,
        ignored = ignored,
        hidden = hidden,
        hiddenHeading = GreaterFellowshipViewModel.HIDDEN_HEADING,
        hiddenLegend = GreaterFellowshipViewModel.HIDDEN_LEGEND,
        ignoredLabel = ignored[1] ~= nil and (GreaterFellowshipViewModel.IGNORED .. " (" .. #ignored .. ")") or nil,
        empty = rows[1] == nil and (canEdit and GreaterFellowshipViewModel.OFFICER_EMPTY
            or GreaterFellowshipViewModel.MEMBER_EMPTY) or nil,
    }
end
