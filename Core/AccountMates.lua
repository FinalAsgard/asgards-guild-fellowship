local _, addon = ...

-- The guild characters this WoW account has logged in on with the add-on
-- (from account-wide saved data, FellowshipStore's OwnCharacters), published
-- as the logged-in character's own "mates" card (CardRules), so links and
-- splits of a player's own characters prove themselves (RequestEngine).
--
-- Only characters in this guild are listed, so characters elsewhere stay
-- private. A card the guild already holds keeps every character it listed
-- (a reinstall, or a second computer, knows fewer), so mates vouched for
-- once stay vouched for; a character newly met here needs one login.
--
-- Pure: the guild's partition and cards are passed in.
local AccountMates = {}
addon.AccountMates = AccountMates

-- The account mates `selfKey` should list: every in-guild character this
-- account logged in on, itself included, plus every one its held card
-- already lists that's still in the guild. A sorted list of keys.
function AccountMates.ListFor(partition, store, selfKey)
    local mates = addon.RequestEngine.MatesOf(store, selfKey)
    mates[selfKey] = true
    local own = partition:OwnCharacters()
    local index
    for index = 1, #own do
        if partition:IsInGuild(own[index]) then
            mates[own[index]] = true
        end
    end
    local keys = {}
    local key
    for key in pairs(mates) do
        -- A character that has left the guild isn't listed any more.
        if key == selfKey or partition:IsInGuild(key) then
            table.insert(keys, key)
        end
    end
    table.sort(keys)
    return keys
end

-- Writes `selfKey`'s mates card at `now` when what it should list differs
-- from what the guild holds. Returns the card, or nil when nothing changed.
function AccountMates.Publish(partition, store, selfKey, now)
    if selfKey == nil or now == nil or partition:GetCharacter(selfKey) == nil then
        return nil
    end
    local value = table.concat(AccountMates.ListFor(partition, store, selfKey), ",")
    if store:Value(addon.CardRules.KIND_MATES, selfKey) == value then
        return nil
    end
    return store:Write(addon.CardRules.KIND_MATES, selfKey, value, selfKey, now)
end
