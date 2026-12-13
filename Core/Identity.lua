local addonName, addon = ...

-- The only place production and development names differ. Every other module
-- reads the current build's names from `addon.Identity`.
local VARIANTS = {
    AsgardsGuildFellowship = {
        commPrefix = "AGFSync",
        liveCommPrefix = "AGFLive",
        lfgCommPrefix = "AGFLfg",
        greaterCommPrefix = "AGFGreater",
        greaterChannel = "AGFGreater",
        displayName = "Asgard's Guild Fellowship",
        shortName = "Guild Fellowship",
        slashAlias = "/asgardsfellowship",
        slashCommand = "/agf",
    },
    AsgardsGuildFellowshipDev = {
        commPrefix = "AGFSyncDev",
        liveCommPrefix = "AGFLiveDev",
        lfgCommPrefix = "AGFLfgDev",
        greaterCommPrefix = "AGFGreaterDev",
        greaterChannel = "AGFGreaterDev",
        displayName = "Asgard's Guild Fellowship (Dev)",
        shortName = "Guild Fellowship (Dev)",
        slashAlias = "/asgardsfellowshipdev",
        slashCommand = "/agfdev",
        isDev = true,
    },
}

local variant = VARIANTS[addonName]
if variant == nil then
    error("unsupported Asgard's Guild Fellowship add-on identity: " .. tostring(addonName))
end

addon.Identity = {
    addonName = addonName,
    -- The add-on message prefix for guild sync (at most 16 characters), so
    -- production and development builds never exchange data.
    commPrefix = variant.commPrefix,
    -- The prefix for messages others must hear within seconds, kept apart
    -- from sync's traffic (see Adapters/Comm.lua).
    liveCommPrefix = variant.liveCommPrefix,
    -- The Guild LFG Board's own prefix, so listings never wait behind sync
    -- or the live messages.
    lfgCommPrefix = variant.lfgCommPrefix,
    -- The Greater Fellowship's prefix and the public channel it uses
    -- (GreaterFellowshipNetwork), kept apart from the Fellowship's.
    greaterCommPrefix = variant.greaterCommPrefix,
    greaterChannel = variant.greaterChannel,
    databaseName = addonName .. "DB",
    displayName = variant.displayName,
    shortName = variant.shortName,
    -- Starts every chat message: the short name in the add-on's gold.
    chatPrefix = "|cffd4af37[" .. variant.shortName .. "]|r",
    slashAlias = variant.slashAlias,
    slashCommand = variant.slashCommand,
    slashKey = string.upper(string.sub(variant.slashCommand, 2)),
    -- The development build, which alone has the testing commands.
    isDev = variant.isDev == true,
}
