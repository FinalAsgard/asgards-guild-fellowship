local _, addon = ...

-- The add-on's page in the game's AddOns options (Esc -> Options ->
-- AddOns). It draws no settings: every setting lives in the AGF window, so
-- the page shows the add-on's name, its version, a line saying so, and an
-- "Open Guild Fellowship" button that opens the window on Settings. Clients with the
-- newer Settings API get a canvas category; older ones get an Interface
-- Options panel. Like the other adapters, everything is optional and
-- protected: a client with neither API, or a frame call that fails, just
-- leaves the page out without an error.
local AddonOptions = {
    LEFT = 16,
    TOP = -16,
    BUTTON_WIDTH = 180,
    BUTTON_HEIGHT = 26,
    TEXT_WIDTH = 520,
    NOTE = "Every setting lives in the Guild Fellowship window: Settings, Greetings, Recruitment and the rest, "
        .. "all in one place.",
    BUTTON = "Open Guild Fellowship",
    HINT = "Also from the minimap button, or type /agf.",
}
addon.AddonOptions = AddonOptions

local Options = {}
Options.__index = Options

-- `client` is the WoW adapter. options:
--   version  the add-on's version text
--   open     function() that opens the AGF window on Settings
function AddonOptions.Create(client, options)
    return setmetatable({
        client = client,
        environment = client.environment,
        version = options.version,
        open = options.open,
    }, Options)
end

-- Builds the page. Returns the frame, or nil.
function Options:Build()
    if type(self.environment.CreateFrame) ~= "function" then
        return nil
    end
    local ok, frame = pcall(function()
        local createFrame = self.environment.CreateFrame
        local panel = createFrame("Frame")
        panel.name = addon.Identity.displayName
        local heading = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
        heading:SetPoint("TOPLEFT", AddonOptions.LEFT, AddonOptions.TOP)
        heading:SetText(addon.Identity.displayName)
        local version = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        version:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -8)
        version:SetText("Version " .. tostring(self.version or "unknown"))
        local note = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        note:SetPoint("TOPLEFT", version, "BOTTOMLEFT", 0, -16)
        note:SetWidth(AddonOptions.TEXT_WIDTH)
        note:SetJustifyH("LEFT")
        note:SetText(AddonOptions.NOTE)
        local button = createFrame("Button", nil, panel, "UIPanelButtonTemplate")
        button:SetPoint("TOPLEFT", note, "BOTTOMLEFT", 0, -12)
        button:SetSize(AddonOptions.BUTTON_WIDTH, AddonOptions.BUTTON_HEIGHT)
        button:SetText(AddonOptions.BUTTON)
        button:SetScript("OnClick", function()
            pcall(self.open)
        end)
        local hint = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
        hint:SetPoint("TOPLEFT", button, "BOTTOMLEFT", 0, -8)
        hint:SetText(AddonOptions.HINT)
        self.button = button
        return panel
    end)
    if not ok then
        return nil
    end
    return frame
end

-- Adds the page to the AddOns options. Returns true when it was added.
function Options:Register()
    if self.registered then
        return true
    end
    local settings = self.environment.Settings
    local modern = type(settings) == "table" and type(settings.RegisterCanvasLayoutCategory) == "function"
        and type(settings.RegisterAddOnCategory) == "function"
    local legacy = type(self.environment.InterfaceOptions_AddCategory) == "function"
    if not modern and not legacy then
        return false
    end
    local frame = self:Build()
    if frame == nil then
        return false
    end
    local ok
    if modern then
        ok = pcall(function()
            local category = settings.RegisterCanvasLayoutCategory(frame, addon.Identity.displayName)
            settings.RegisterAddOnCategory(category)
            self.category = category
        end)
    else
        ok = pcall(self.environment.InterfaceOptions_AddCategory, frame)
    end
    if not ok then
        return false
    end
    self.frame = frame
    self.registered = true
    return true
end
