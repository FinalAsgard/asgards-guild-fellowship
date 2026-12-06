local _, addon = ...

-- Which release of the add-on guildmates run. Every add-on message carries
-- its sender's release version, so an add-on that hears a newer one than
-- its own can say it's out of date.
--
-- Versions are read as the packager stamps them: "v1.0.0", or
-- "v1.0.0-3-gabc1234" for a build between releases (read as 1.0.0). Any
-- other text (the Dev build's "dev", an unreplaced "@project-version@") is
-- no release: it's never advertised and never compared, so it never
-- warns. A guildmate's version is only ever shown, so a wrong or forged
-- one can at worst show the warning.
--
-- Pure: versions are passed in as text.
local AddonVersion = {}
addon.AddonVersion = AddonVersion

-- The release `text` names, as { major, minor, patch }, or nil.
function AddonVersion.Parse(text)
    if type(text) ~= "string" then
        return nil
    end
    local major, minor, patch = string.match(text, "^v?(%d+)%.(%d+)%.(%d+)")
    if major == nil then
        return nil
    end
    return { tonumber(major), tonumber(minor), tonumber(patch) }
end

-- Whether release `text` is newer than release `than`: false when either
-- isn't a release.
function AddonVersion.IsNewer(text, than)
    local version, other = AddonVersion.Parse(text), AddonVersion.Parse(than)
    if version == nil or other == nil then
        return false
    end
    local index
    for index = 1, 3 do
        if version[index] ~= other[index] then
            return version[index] > other[index]
        end
    end
    return false
end

-- The version to put on this add-on's messages: `own` when it's a
-- release, else nil.
function AddonVersion.Advertised(own)
    if AddonVersion.Parse(own) == nil then
        return nil
    end
    return own
end

local Watcher = {}
Watcher.__index = Watcher

-- Watches the versions guildmates' messages carry against `own`, this
-- add-on's version.
function AddonVersion.Create(own)
    return setmetatable({ own = own }, Watcher)
end

-- A message from `sender` carried `text`. Returns true when it's the newest
-- release heard yet and newer than this add-on's.
function Watcher:Heard(text, sender)
    if not AddonVersion.IsNewer(text, self.own) then
        return false
    end
    if self.newest ~= nil and not AddonVersion.IsNewer(text, self.newest) then
        return false
    end
    self.newest, self.sender = text, sender
    return true
end

-- The newest release heard that's newer than this add-on's, and who had
-- it, or nil while there's none.
function Watcher:Newer()
    return self.newest, self.sender
end
