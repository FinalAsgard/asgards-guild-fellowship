local _, addon = ...

-- Guild Greet's Slow mode officer setting: the minutes each greeter waits
-- after a greeting before getting greet prompts again, 0 for off. Officers
-- change it; it's kept per guild as an officer setting in Guild Recruit's
-- way (RecruitConfig: { value, at, by }, newest change wins, only officers'
-- changes accepted), so it lasts across reloads. Every add-on user's add-on
-- follows it, so it travels to all of them as a guild sync officer card
-- (RecruitConfig's "setting", scope "slowmode"): `shareSetting` sends a
-- change, and Apply takes in one heard.
--
-- Pure: the saved data and the clock are handed in.
--   partition()   -> the current guild's partition, or nil
--   selfKey()     -> the logged-in character's key, or nil
--   isOfficer(key) -> true when that character is an officer
--   now()         -> wall-clock seconds, or nil
--   shareSetting(name, entry) shares a change just made here
--   onChange()    called when the setting changed
local SlowModeConfig = {
    -- The setting's scope among officer setting cards.
    SCOPE = "slowmode",
}
addon.SlowModeConfig = SlowModeConfig

-- The officer setting: whole minutes from 0 (off) to 15.
SlowModeConfig.SETTINGS = {
    slowModeMinutes = {
        default = 0,
        min = 0,
        max = 15,
        valid = function(value)
            return type(value) == "number" and value == math.floor(value) and value >= 0 and value <= 15
        end,
    },
}
addon.RecruitConfig.SCOPES[SlowModeConfig.SCOPE] = SlowModeConfig.SETTINGS

local Config = {}
Config.__index = Config

function SlowModeConfig.Create(options)
    options = options or {}
    local function option(name, fallback)
        return type(options[name]) == "function" and options[name] or fallback
    end
    local function none()
        return nil
    end
    return setmetatable({
        partition = option("partition", none),
        selfKey = option("selfKey", none),
        isOfficer = option("isOfficer", function()
            return false
        end),
        now = option("now", none),
        shareSetting = option("shareSetting", function() end),
        onChange = option("onChange", function() end),
    }, Config)
end

local function ask(callback, ...)
    local ok, value = pcall(callback, ...)
    if ok then
        return value
    end
    return nil
end

-- The current guild's setting, or nil outside a guild.
function Config:Config()
    local partition = ask(self.partition)
    if partition == nil then
        return nil
    end
    return addon.RecruitConfig.Create(partition:GetSlowModeConfig(), {
        settings = SlowModeConfig.SETTINGS,
        isOfficer = self.isOfficer,
    })
end

-- The minutes between each greeter's greetings, 0 when Slow mode is off.
-- The default when nothing usable is saved or outside a guild.
function Config:Minutes()
    local partition = ask(self.partition)
    local saved = partition and partition:PeekSlowModeConfig()
    if saved == nil then
        return SlowModeConfig.SETTINGS.slowModeMinutes.default
    end
    return addon.RecruitConfig.Create(saved, {
        settings = SlowModeConfig.SETTINGS,
        isOfficer = self.isOfficer,
    }):Get("slowModeMinutes")
end

function Config:IsOfficer()
    local selfKey = ask(self.selfKey)
    return selfKey ~= nil and ask(self.isOfficer, selfKey) == true
end

-- An officer changes the minutes: saved stamped with now and the officer,
-- and shared with the guild. Returns true, or nil and a reason a player can
-- read.
function Config:SetMinutes(value)
    local setting = SlowModeConfig.SETTINGS.slowModeMinutes
    if not self:IsOfficer() then
        return nil, "only officers can change it"
    end
    if not setting.valid(value) then
        return nil, "it must be a whole number from " .. setting.min .. " to " .. setting.max
    end
    local config, now = self:Config(), ask(self.now)
    if config == nil or type(now) ~= "number" then
        return nil, "saved data is unavailable"
    end
    if config:Get("slowModeMinutes") == value then
        return true
    end
    local entry = config:Set("slowModeMinutes", value, now, ask(self.selfKey))
    if entry == nil then
        return nil, "saved data is unavailable"
    end
    pcall(self.shareSetting, "slowModeMinutes", entry)
    pcall(self.onChange)
    return true
end

-- A change heard from a guildmate (an officer card, whose author was judged
-- an officer when it arrived): applied when newer. Returns true when the
-- value changed.
function Config:Apply(name, entry)
    local config = self:Config()
    if config == nil or not config:Apply(name, entry, true) then
        return false
    end
    pcall(self.onChange)
    return true
end
