local _, addon = ...

-- The operations that organize players, used by the right-click menu and
-- the player panel, plus lookups for other features. Pure: it works on a FellowshipStore partition and never touches
-- the game, and it never writes guild notes.
--
-- Operations the player performs by hand mark what they change as manual,
-- and every one leaves the acting-main invariant intact: a player with any
-- in-guild character has an in-guild main.
local PlayerService = {}
addon.PlayerService = PlayerService

local Service = {}
Service.__index = Service

PlayerService.MAX_ALIAS_LENGTH = 48

-- Whether `key` is its player's main and the player has other characters:
-- such a main can't be linked into another player (its alts would stay
-- behind).
function PlayerService.HasAlts(partition, key)
    local character = partition:GetCharacter(key)
    local player = character and partition:GetPlayer(character.player)
    return player ~= nil and player.main == key and partition:CharactersOf(character.player)[2] ~= nil
end

-- options.now: function() -> timestamp, used for history dates.
-- options.normalizer: a NameNormalizer, for display names in lookups.
function PlayerService.Create(partition, options)
    options = options or {}
    return setmetatable({
        partition = partition,
        normalizer = options.normalizer,
        now = options.now or function()
            return 0
        end,
    }, Service)
end

-- Restores the acting-main invariant after a manual change.
function Service:KeepActingMains()
    addon.ReconcileEngine.EnsureActingMains(self.partition, {}, self.now())
end

-- Records in `playerId`'s history that `key` left it ("detached", "moved
-- to …"), so the player panel shows former characters. Nothing is recorded
-- when the old player is gone (it had no other characters).
function Service:RecordLeaving(playerId, key, wasMain, reason)
    local character = self.partition:GetCharacter(key)
    if character == nil or self.partition:GetPlayer(playerId) == nil then
        return
    end
    self.partition:AddHistory(playerId, {
        name = character.name or key,
        character = key,
        role = wasMain and "main" or "alt",
        ["until"] = self.now(),
        reason = reason,
    })
end

-- The player `key` belongs to, and whether it is that player's main.
function Service:Membership(key)
    local character = self.partition:GetCharacter(key)
    local player = character and self.partition:GetPlayer(character.player)
    return character and character.player, player ~= nil and player.main == key
end

-- Makes `key` its player's main ("Make this the main"; also how an automatic
-- promotion is reassigned). The character must be in the guild, so the
-- acting main always is.
function Service:MakeMain(key)
    local character = self.partition:GetCharacter(key)
    if character == nil then
        return false, "that character is not known"
    end
    if not self.partition:IsInGuild(key) then
        return false, "only a character in the guild can be the main"
    end
    local playerId = character.player
    local player = self.partition:GetPlayer(playerId)
    local former = player.main
    if former == key then
        return true
    end
    self.partition:SetMain(playerId, key)
    character.source = addon.FellowshipStore.SOURCE_MANUAL
    return true
end

-- Removes one departed character for good, keeping its history entry.
function Service:Purge(key)
    if not self.partition:Purge(key) then
        return false, "only characters who left the guild can be purged"
    end
    return true
end

-- Removes every departed character. Returns how many were purged.
function Service:PurgeAllDeparted()
    local departed = {}
    self.partition:EachCharacter(function(key, character)
        if character.departed ~= nil then
            table.insert(departed, key)
        end
    end)
    local purged = 0
    local index
    for index = 1, #departed do
        if self.partition:Purge(departed[index]) then
            purged = purged + 1
        end
    end
    return purged
end

-- Manual organizing (the right-click menu) ---------------------------------

-- "Link as alt of…": links `key` as an alt of `playerId`.
function Service:SetMainPlayer(key, playerId)
    local character = self.partition:GetCharacter(key)
    local player = self.partition:GetPlayer(playerId)
    if character == nil then
        return false, "that character is not known"
    end
    if player == nil then
        return false, "that player is not known"
    end
    if character.player == playerId then
        return true
    end
    -- A main with alts stays with them: its alts move or split off first.
    if PlayerService.HasAlts(self.partition, key) then
        return false, "a main with alts can't join another player; move or split off its alts first"
    end
    local formerPlayer, wasMain = self:Membership(key)
    if not self.partition:JoinPlayerOf(key, player.main, addon.FellowshipStore.SOURCE_MANUAL) then
        return false, "the character could not be moved"
    end
    self:KeepActingMains()
    self:RecordLeaving(formerPlayer, key, wasMain, "moved to " .. tostring(self:PlayerName(playerId)))
    return true
end

-- The player other than `key`'s own whose Discord ID is `text` (ignoring
-- case and spaces at either end), or nil when none is, or `text` is blank.
-- A Discord ID belongs to one player; aliases may be shared, so they never
-- count here.
function Service:DiscordOwner(key, text)
    local character = self.partition:GetCharacter(key)
    return self:PlayerWithDiscordId(text, character and character.player)
end

-- The player whose Discord ID is `text` (ignoring case and spaces at
-- either end), other than player `except` when given, or nil when none is,
-- or `text` is blank.
function Service:PlayerWithDiscordId(text, except)
    local wanted = type(text) == "string" and string.lower(string.match(text, "^%s*(.-)%s*$")) or ""
    if wanted == "" then
        return nil
    end
    local found
    self.partition:EachPlayer(function(id)
        if found == nil and id ~= except then
            local discord = self.partition:PlayerProfileText(id, "discord")
            if discord ~= nil and string.lower(string.match(discord, "^%s*(.-)%s*$")) == wanted then
                found = id
            end
        end
    end)
    return found
end

-- "Set alias…": sets the player's alias, or clears it when `alias` is
-- empty. Multi-word aliases are allowed here (notes only take one word).
function Service:SetAlias(key, alias)
    local character = self.partition:GetCharacter(key)
    if character == nil then
        return false, "that character is not known"
    end
    local playerId = character.player
    local trimmed = type(alias) == "string" and string.gsub(alias, "^%s*(.-)%s*$", "%1") or ""
    trimmed = string.gsub(trimmed, "%s+", " ")
    if #trimmed > PlayerService.MAX_ALIAS_LENGTH then
        return false, "aliases can be at most " .. PlayerService.MAX_ALIAS_LENGTH .. " characters"
    end
    if trimmed == "" then
        self.partition:ClearAlias(playerId, addon.FellowshipStore.SOURCE_MANUAL)
    else
        self.partition:SetAlias(playerId, trimmed, addon.FellowshipStore.SOURCE_MANUAL)
    end
    return true
end

-- "Declare as my main": says `key`, its player's main, is that player's main
-- on purpose (or, with `declared` false, takes that back). Works for a
-- player with no alts too.
function Service:SetDeclared(key, declared)
    local character = self.partition:GetCharacter(key)
    local player = character and self.partition:GetPlayer(character.player)
    if player == nil then
        return false, "that character is not known"
    end
    if player.main ~= key then
        return false, "only a player's main can be declared; make it the main first"
    end
    -- Marked as set by hand, so a note never overrides it, even before (or
    -- without) guild sync stamping it.
    self.partition:SetDeclared(key, declared == true, addon.FellowshipStore.SOURCE_MANUAL)
    return true
end

-- "Split off as own player": moves `key` into a new single-character player.
function Service:Detach(key)
    local character = self.partition:GetCharacter(key)
    if character == nil then
        return false, "that character is not known"
    end
    if self.partition:CharactersOf(character.player)[2] == nil then
        return false, "it is already its own player"
    end
    local formerPlayer, wasMain = self:Membership(key)
    if self.partition:MoveToNewPlayer(key, addon.FellowshipStore.SOURCE_MANUAL) == nil then
        return false, "the character could not be moved"
    end
    self:KeepActingMains()
    self:RecordLeaving(formerPlayer, key, wasMain, "detached")
    return true
end

-- Lookups --------------------------------------------------------------------

-- The player id and record of a character's player, or nil.
function Service:PlayerOf(key)
    local character = self.partition:GetCharacter(key)
    if character == nil then
        return nil
    end
    return character.player, self.partition:GetPlayer(character.player)
end

-- Character keys of a player, main first.
function Service:CharactersOf(playerId)
    return self.partition:CharactersOf(playerId)
end

-- How a character is shown: its name as the roster spells it.
function Service:CharacterName(key)
    local character = self.partition:GetCharacter(key)
    if character == nil then
        return nil
    end
    if self.normalizer ~= nil then
        return self.normalizer:Display(character.name) or key
    end
    return character.name or key
end

-- How a player is shown: "Alias (Main)", or the main's name.
function Service:PlayerName(playerId)
    local player = self.partition:GetPlayer(playerId)
    if player == nil then
        return nil
    end
    local mainName = self:CharacterName(player.main) or player.main
    if player.alias ~= nil then
        return player.alias .. " (" .. mainName .. ")"
    end
    return mainName
end

-- How a character's player is shown, from any of its characters.
function Service:PlayerNameOf(key)
    local playerId = self:PlayerOf(key)
    return playerId and self:PlayerName(playerId) or nil
end

-- The tag chat shows on a line bridged from Discord whose speaker is
-- player `playerId`: { text, kind }, its alias ("alias"), else its main's
-- name ("main"). Nil for an unknown player, or when the tag would repeat
-- `speaker` (the name the line came with).
function Service:BridgedTag(playerId, speaker)
    local player = playerId and self.partition:GetPlayer(playerId)
    if player == nil then
        return nil
    end
    local tag
    if player.alias ~= nil then
        tag = { text = player.alias, kind = "alias" }
    else
        tag = { text = self:CharacterName(player.main) or player.main, kind = "main" }
    end
    local fold = addon.NameNormalizer.Fold
    if type(speaker) == "string" and fold(tag.text) == fold(speaker) then
        return nil
    end
    return tag
end

-- The tag chat shows next to a character's name: { text, kind }, where kind
-- is "alias" (the player's alias) or "main" (the main's name, when speaking
-- from an alt). Nil when there's nothing new to show: the character is
-- unknown, is the main and has no alias, or the tag would repeat its own
-- name. Costs two record lookups, so it's cheap enough for every chat line.
function Service:ChatTag(key)
    local character = self.partition:GetCharacter(key)
    local player = character and self.partition:GetPlayer(character.player)
    if player == nil then
        return nil
    end
    local tag
    if player.alias ~= nil then
        tag = { text = player.alias, kind = "alias" }
    elseif player.main ~= key then
        tag = { text = self:CharacterName(player.main) or player.main, kind = "main" }
    else
        return nil
    end
    local fold = addon.NameNormalizer.Fold
    if fold(tag.text) == fold(self:CharacterName(key) or key) then
        return nil
    end
    return tag
end

-- Players matching `query` by alias, any in-guild character's name,
-- Discord alias or Discord ID, case-insensitively, for the "Link as alt
-- of…" and "Merge into player…" pickers. An empty query lists everyone.
-- Each result: { id, label, matched, alias, main, mainName, count,
-- aliasMatched, discord, discordMatched } where `matched` names the
-- character that matched, when it wasn't the alias, `alias` is the
-- player's alias, `main` its main's key and `mainName` its name, `count`
-- how many of its characters are in the guild, `aliasMatched` says a
-- search matched the alias, and `discordMatched` that it matched only the
-- player's Discord alias or ID (`discord`, the one that matched). Sorted by
-- label.
function Service:SearchPlayers(query, limit)
    local needle = string.lower(type(query) == "string" and query or "")
    needle = string.gsub(needle, "^%s*(.-)%s*$", "%1")
    local results = {}
    self.partition:EachPlayer(function(id, player)
        local keys = self.partition:CharactersOf(id)
        local inGuild, matched, count = false, nil, 0
        local aliasMatches = needle == ""
            or (player.alias ~= nil and string.find(string.lower(player.alias), needle, 1, true) ~= nil)
        local index
        for index = 1, #keys do
            if self.partition:IsInGuild(keys[index]) then
                inGuild = true
                count = count + 1
                local name = self:CharacterName(keys[index]) or keys[index]
                if not aliasMatches and matched == nil and string.find(string.lower(name), needle, 1, true) then
                    matched = name
                end
            end
        end
        local discord
        if not aliasMatches and matched == nil then
            local _, field
            for _, field in ipairs({ "discordAlias", "discord" }) do
                local text = self.partition:PlayerProfileText(id, field)
                if discord == nil and text ~= nil and string.find(string.lower(text), needle, 1, true) ~= nil then
                    discord = text
                end
            end
        end
        local discordMatched = discord ~= nil
        if inGuild and (aliasMatches or matched ~= nil or discordMatched) then
            table.insert(results, {
                id = id,
                label = self:PlayerName(id),
                matched = matched,
                alias = player.alias,
                main = player.main,
                mainName = self:CharacterName(player.main) or player.main,
                count = count,
                aliasMatched = needle ~= "" and matched == nil and not discordMatched,
                discord = discord,
                discordMatched = discordMatched,
            })
        end
    end)
    table.sort(results, function(first, second)
        local firstLabel, secondLabel = string.lower(first.label), string.lower(second.label)
        if firstLabel ~= secondLabel then
            return firstLabel < secondLabel
        end
        return first.id < second.id
    end)
    if limit ~= nil then
        while #results > limit do
            table.remove(results)
        end
    end
    return results
end
