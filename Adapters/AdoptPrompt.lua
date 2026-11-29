local _, addon = ...

-- The one-time question a new officer sees when every officer card the
-- guild holds was signed by officers who are gone: adopt them, in one
-- click, so new installs accept the roster again (CardRules' Adopt). A
-- small window centered near the top of the screen, made on first use;
-- like the other adapters, a failing frame call hides it rather than
-- raising an error.
local Theme = addon.Theme

local AdoptPrompt = {
    WIDTH = 420,
    HEIGHT = 128,
    BUTTON_WIDTH = 110,
    OFFSET = 180,
    STRATA = "DIALOG",
    TEXT = "Your guild's roster was made official by officers who aren't officers any more. Adopt their %d"
        .. " cards as yours, so guildmates who install the add-on get the roster too?",
    ADOPT = "Adopt",
    LATER = "Not now",
}
addon.AdoptPrompt = AdoptPrompt

local Prompt = {}
Prompt.__index = Prompt

function AdoptPrompt.Create(client)
    return setmetatable({ environment = client.environment }, Prompt)
end

function Prompt:window()
    if self.frame ~= nil then
        return self.frame
    end
    local ui = addon.Widgets.Create(self.environment)
    local frame = ui:Panel(self.environment.UIParent, { border = "gold" })
    frame:SetSize(AdoptPrompt.WIDTH, AdoptPrompt.HEIGHT)
    frame:SetPoint("TOP", self.environment.UIParent, "TOP", 0, -AdoptPrompt.OFFSET)
    frame:SetFrameStrata(AdoptPrompt.STRATA)
    frame.text = ui:Text(frame, "", "regular", "body", "text")
    frame.text:SetPoint("TOPLEFT", frame, "TOPLEFT", Theme.SPACING.l, -Theme.SPACING.l)
    frame.text:SetPoint("RIGHT", frame, "RIGHT", -Theme.SPACING.l, 0)
    frame.text:SetJustifyH("LEFT")
    local owner = self
    frame.adopt = ui:Button(frame, AdoptPrompt.ADOPT, "primary", function()
        owner:Answer(true)
    end)
    frame.adopt:SetWidth(AdoptPrompt.BUTTON_WIDTH)
    frame.adopt:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -Theme.SPACING.l, Theme.SPACING.l)
    frame.later = ui:Button(frame, AdoptPrompt.LATER, "secondary", function()
        owner:Answer(false)
    end)
    frame.later:SetWidth(AdoptPrompt.BUTTON_WIDTH)
    frame.later:SetPoint("RIGHT", frame.adopt, "LEFT", -Theme.SPACING.m, 0)
    self.frame = frame
    return frame
end

-- Asks about adopting `count` cards; `onAdopt()` runs on Adopt. Returns
-- false when it couldn't be shown.
function Prompt:Ask(count, onAdopt)
    if type(self.environment.CreateFrame) ~= "function" then
        return false
    end
    self.onAdopt = onAdopt
    local ok = pcall(function()
        local frame = self:window()
        frame.text:SetText(string.format(AdoptPrompt.TEXT, count))
        frame:Show()
    end)
    self.shown = ok
    return ok
end

-- Answers the question (Adopt with `adopt`, else Not now), closing it.
function Prompt:Answer(adopt)
    self.shown = false
    if self.frame ~= nil then
        pcall(self.frame.Hide, self.frame)
    end
    if adopt and self.onAdopt ~= nil then
        self.onAdopt()
    end
end

-- Whether the question shows now.
function Prompt:IsShown()
    return self.shown == true
end
