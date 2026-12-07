local _, addon = ...

-- Dev build only: demo mode's control panel, in the new UI's look. Titled
-- "Demo mode" (so it's never forgotten it's on), it holds one button per
-- scene, a switch to show the user as a plain member, and Turn off. It can
-- be dragged and closed; `/agfdev demo` opens it again. Made on first use.
local Theme = addon.Theme

local DemoPanel = {
    WIDTH = 230,
    PADDING = 12,
    HEADER_HEIGHT = 34,
    CLOSE_SIZE = 20,
    TITLE = "Demo mode",
    SUBTITLE = "The Fellowship of the Addon. Nothing is sent.",
    MEMBER = "Show me as a member",
    TURN_OFF = "Turn off",
    STRATA = "DIALOG",
    ANCHOR = { point = "RIGHT", x = -40, y = 0 },
}
addon.DemoPanel = DemoPanel

local Panel = {}
Panel.__index = Panel

-- options:
--   scenes     { { label, hint, run = function() } } in order
--   isMember   function() -> whether the user shows as a member
--   setMember  function(member)
--   turnOff    function()
function DemoPanel.Create(client, options)
    return setmetatable({ environment = client.environment, options = options }, Panel)
end

function Panel:build()
    if self.frame ~= nil then
        return self.frame
    end
    local ui = addon.Widgets.Create(self.environment)
    local options = self.options
    local parent = self.environment.UIParent
    local frame = ui:Panel(parent, { fill = "background", border = "gold" })
    frame:Hide()
    frame:SetFrameStrata(DemoPanel.STRATA)
    frame:SetWidth(DemoPanel.WIDTH)
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function()
        frame:StartMoving()
    end)
    frame:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
    end)
    frame:SetPoint(DemoPanel.ANCHOR.point, parent, DemoPanel.ANCHOR.point, DemoPanel.ANCHOR.x, DemoPanel.ANCHOR.y)

    local pad = DemoPanel.PADDING
    frame.title = ui:Text(frame, DemoPanel.TITLE, "semibold", "title", "gold")
    frame.title:SetPoint("TOPLEFT", frame, "TOPLEFT", pad, -pad)
    frame.close = ui:IconButton(frame, Theme.TEXTURES.close, DemoPanel.CLOSE_SIZE, function()
        frame:Hide()
    end)
    frame.close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -Theme.SPACING.s, -Theme.SPACING.s)
    ui:Hint(frame.close, "Close the panel. Demo mode stays on; /agfdev demo opens it again.")
    frame.subtitle = ui:Text(frame, DemoPanel.SUBTITLE, "regular", "small", "muted")
    frame.subtitle:SetPoint("TOPLEFT", frame, "TOPLEFT", pad, -DemoPanel.HEADER_HEIGHT)
    frame.subtitle:SetWidth(DemoPanel.WIDTH - 2 * pad)
    frame.subtitle:SetJustifyH("LEFT")

    local y = -DemoPanel.HEADER_HEIGHT - 22
    local step = addon.Widgets.BUTTON_HEIGHT + Theme.SPACING.xs
    frame.scenes = {}
    local index
    for index = 1, #options.scenes do
        local scene = options.scenes[index]
        local button = ui:Button(frame, scene.label, "secondary", function()
            pcall(scene.run)
        end)
        button:SetPoint("TOPLEFT", frame, "TOPLEFT", pad, y)
        button:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -pad, y)
        if scene.hint ~= nil then
            ui:Hint(button, scene.hint)
        end
        table.insert(frame.scenes, button)
        y = y - step
    end

    y = y - Theme.SPACING.s
    frame.memberLabel = ui:Text(frame, DemoPanel.MEMBER, "regular", "body", "text")
    frame.memberLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", pad, y - 4)
    frame.member = ui:Toggle(frame, function(wanted)
        pcall(options.setMember, wanted)
        frame.member:SetOn(options.isMember())
    end)
    frame.member:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -pad, y)
    ui:Hint(frame.member, "Off: you're the Guild Master, for the officer screens. On: a plain member.")
    y = y - addon.Widgets.BUTTON_HEIGHT - Theme.SPACING.s

    frame.turnOff = ui:Button(frame, DemoPanel.TURN_OFF, "danger", function()
        pcall(options.turnOff)
    end)
    frame.turnOff:SetPoint("TOPLEFT", frame, "TOPLEFT", pad, y)
    frame.turnOff:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -pad, y)
    ui:Hint(frame.turnOff, "Back to your real guild. A reload turns demo mode off too.")
    y = y - addon.Widgets.BUTTON_HEIGHT - pad
    frame:SetHeight(-y)

    self.frame = frame
    return frame
end

-- Shows the panel, made on first use. Returns false, and why, when it
-- couldn't be.
function Panel:Show()
    local ok, problem = pcall(function()
        local frame = self:build()
        frame.member:SetOn(self.options.isMember())
        frame:Show()
    end)
    if not ok and self.frame ~= nil then
        pcall(self.frame.Hide, self.frame)
        self.frame = nil
    end
    return ok, not ok and tostring(problem) or nil
end

function Panel:Hide()
    if self.frame ~= nil then
        pcall(self.frame.Hide, self.frame)
    end
end

function Panel:IsShown()
    return self.frame ~= nil and select(2, pcall(self.frame.IsShown, self.frame)) == true
end
