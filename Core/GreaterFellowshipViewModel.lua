local _, addon = ...

-- The Greater Fellowship page's rows (boards P4, P5). Everyone sees the
-- partner guilds we share the LFG Board with; officers also get the Join
-- switch, every partner we list with its status, Add partner and Remove.
-- Pure: PartnerLinks' state and the formatters are handed in.
local GreaterFellowshipViewModel = {
    SWITCH_LABEL = "Join the Greater Fellowship",
    SWITCH_INFO = "Share the LFG Board with partner guilds. Members only listen until you have a partner.",
    MEMBER_INTRO = "Your guild shares the LFG Board with these partner guilds. Their open groups show under"
        .. " Partners.",
    MEMBER_OFF = "Your guild hasn't joined the Greater Fellowship. Officers can turn it on here.",
    HEADING = "Partner guilds",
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
-- Returns nil outside a guild, else { canEdit, on, intro?, heading, legend,
-- partners = { { name, sub, status, statusText, dot, canRemove } }, empty
-- (text while there are no rows, else nil) }.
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
        empty = rows[1] == nil and (canEdit and GreaterFellowshipViewModel.OFFICER_EMPTY
            or GreaterFellowshipViewModel.MEMBER_EMPTY) or nil,
    }
end
