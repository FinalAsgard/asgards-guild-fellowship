local _, addon = ...

-- The Dev build's /agfdev adstest: stand-in rows for the Recruitment
-- window's Advertised Zones tab, so it can be checked without anyone in the
-- guild advertising. Stand-in ads are shaped like GuildRecruit's KnownAds,
-- and stand-in zones like its OffZones; zone keys start with PREFIX, so
-- Turn back on can tell them apart. Pure: the start time, the time now, the
-- posters and the officer settings are handed in.
local RecruitStandIns = {
    PREFIX = "adstest:",
}
addon.RecruitStandIns = RecruitStandIns

-- Each stand-in ad: its channel key, how many minutes before the start it
-- was posted, and which poster posted it (none: who posted isn't known).
local ADS = {
    { key = "trade", minutes = 3, poster = 1 },
    { key = "general:zone:Stranglethorn Vale", minutes = 12, poster = 2 },
    { key = "general:zone:Tanaris", minutes = 47, poster = 3 },
    { key = "general:zone:Arathi Highlands", minutes = 130 },
}

-- Whether `key` is a stand-in zone's.
function RecruitStandIns.IsStandIn(key)
    return type(key) == "string" and string.sub(key, 1, #RecruitStandIns.PREFIX) == RecruitStandIns.PREFIX
end

-- The stand-in ads as KnownAds rows, newest first, aged from `started` to
-- `now`. `posters` is a list of { k, n } (guild characters to show as who
-- posted); an ad whose poster isn't in it has none. `config` is the guild's
-- RecruitConfig, for when the next ad is welcome.
function RecruitStandIns.Ads(started, now, posters, config)
    local GuildRecruit = addon.GuildRecruit
    local ads = {}
    local index
    for index = 1, #ADS do
        local ad = ADS[index]
        local at = started - ad.minutes * 60
        local minutes = math.max(0, math.floor((now - at) / 60))
        table.insert(ads, {
            key = ad.key,
            label = ad.key == "trade" and "Trade" or (string.match(ad.key, "^general:zone:(.+)$") .. " General"),
            at = at,
            ago = minutes == 0 and "just now" or (GuildRecruit.FormatMinutes(minutes) .. " ago"),
            next = GuildRecruit.NextAd(ad.key, at, now, config),
            poster = ad.poster and posters and posters[ad.poster] or nil,
        })
    end
    return ads
end

-- The stand-in zones turned off with Off here, as OffZones rows, turned off
-- a day before `started`.
function RecruitStandIns.OffZones(started)
    return {
        { key = RecruitStandIns.PREFIX .. "zone:Desolace", name = "Desolace", at = started - 24 * 60 * 60 },
    }
end
