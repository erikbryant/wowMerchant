local AHOpen = false
local FavoritesCreated = {}
local ItemIDs = {}
local ItemIDsIndex = 1
local Scanning = false
local Tries = 0 -- Number of times we have searched for the current item

local MAX_TRIES = 50 -- Skip an item if the AH does not reply to this many searches

local BrowseSentAt = nil     -- When we sent the browse we are waiting on, or nil if none
local BrowseMissed = false   -- The AH has already replied once without the current item

local BROWSE_TIMEOUT = 2     -- Seconds to wait for a reply before browsing again

-- Display the favorites dialog
local function ShowFavorites()
    local sorts = {
        {sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false},
        {sortOrder = Enum.AuctionHouseSortOrder.Name, reverseSort = true},
    }
    C_AuctionHouse.SearchForFavorites(sorts)
end

-- RemoveFavorites removes all of the favorites that were created this login session
local function RemoveFavorites()
    MerchUtil.RemoveFavorites(FavoritesCreated)
    FavoritesCreated = {}
end

-- Plain returns the items to look for on this realm whose vendor price does not vary
local function Plain()
    return ArbitrageCache.ItemIDs[GetRealmName()] or {}
end

-- Gear returns the weapons, armor, and gems to look for on this realm
local function Gear()
    return ArbitrageCache.Gear[GetRealmName()] or {}
end

-- Defaults returns everything to scan for: {item ID, item level}. Gear also has the vendor
-- price and name, which mean that we have to browse for it. See Browse.
local function Defaults()
    local itemIDs = {}
    for _, item in ipairs(Plain()) do
        table.insert(itemIDs, item)
    end
    for _, item in ipairs(Gear()) do
        table.insert(itemIDs, item)
    end
    return itemIDs
end

-- VendorPrice returns what a vendor will pay for an item, or 0 if not known
local function VendorPrice(itemKey)
    for _, item in ipairs(Gear()) do
        if item[1] == itemKey.itemID and item[2] == itemKey.itemLevel then
            return item[3]
        end
    end

    return PriceCache.VendorSellPrice(itemKey.itemID)
end

-- Return the next list of itemIDs to scan for
local function DefaultsOrFavorites()
    ItemIDsIndex = 1

    if #ItemIDs == 0 then
        return Defaults()
    end

    if #FavoritesCreated == 0 then
        return Defaults()
    end

    local itemIDs = {}
    for i=1, #FavoritesCreated do
        itemIDs[i] = {FavoritesCreated[i].itemID, FavoritesCreated[i].itemLevel, suffix = FavoritesCreated[i].itemSuffix}
    end

    return itemIDs
end

-- Send a search query to the AH
local function Send(itemID)
    local itemKey = C_AuctionHouse.MakeItemKey(itemID[1])
    local sorts = {
        {sortOrder=Enum.AuctionHouseSortOrder.Buyout, reverseSort=false},
    }
    if itemID[2] ~= 0 then
        -- We need a specific iLevel for this item
        itemKey.itemLevel = itemID[2]
    end
    if itemID.suffix ~= nil then
        itemKey.itemSuffix = itemID.suffix
    end
    C_AuctionHouse.SendSearchQuery(itemKey, sorts, false)
end

-- NextItem moves on to the next item to scan for
local function NextItem()
    ItemIDsIndex = ItemIDsIndex + 1
    Tries = 0
    BrowseSentAt = nil
    BrowseMissed = false
end

-- MustBrowse returns true if we do not know which suffixes the item is for sale with
local function MustBrowse(item)
    return item[4] ~= nil
end

-- Browse searches for gear by name. Gear can have a suffix, like "of the Aurora", and the AH
-- lists each one separately. A search by item ID finds only the gear that has no suffix.
-- Browse returns false if the AH is too busy to be asked.
local function Browse(item)
    if BrowseSentAt ~= nil and GetTime() - BrowseSentAt < BROWSE_TIMEOUT then
        -- Still waiting for the reply
        return true
    end

    if not C_AuctionHouse.IsThrottledMessageSystemReady() then
        return false
    end

    BrowseSentAt = GetTime()
    C_AuctionHouse.SendBrowseQuery({
        searchString = item[4],
        sorts = {
            {sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false},
            {sortOrder = Enum.AuctionHouseSortOrder.Name, reverseSort = false},
        },
        -- The AH finds nothing unless there is at least one filter
        filters = {
            Enum.AuctionHouseFilter.PoorQuality,
            Enum.AuctionHouseFilter.CommonQuality,
            Enum.AuctionHouseFilter.UncommonQuality,
            Enum.AuctionHouseFilter.RareQuality,
            Enum.AuctionHouseFilter.EpicQuality,
        },
    })
    return true
end

-- OnBrowseResults adds each suffix that might be a bargain to the end of the scan. That scan
-- checks the buyout price.
local function OnBrowseResults()
    if not Scanning or BrowseSentAt == nil or ItemIDsIndex > #ItemIDs then
        -- This is not a reply to us
        return
    end

    local item = ItemIDs[ItemIDsIndex]
    local results = C_AuctionHouse.GetBrowseResults()

    -- Results are sorted by price (lowest first), so stop once they cost too much
    local last = results[#results]
    if last ~= nil and last.minPrice < item[3] and not C_AuctionHouse.HasFullBrowseResults() then
        BrowseSentAt = GetTime()
        Tries = 0
        C_AuctionHouse.RequestMoreBrowseResults()
        return
    end

    local found = false
    for _, result in ipairs(results) do
        local itemKey = result.itemKey
        if itemKey.itemID == item[1] and itemKey.itemLevel == item[2] then
            found = true
            if result.minPrice < item[3] then
                table.insert(ItemIDs, {itemKey.itemID, itemKey.itemLevel, suffix = itemKey.itemSuffix})
                -- The AH ignores searches for items that are not loaded, so start loading this one
                C_AuctionHouse.GetItemKeyInfo(itemKey)
            end
        end
    end

    if not found and not BrowseMissed then
        -- Replies do not say what they are for. This might be for the search that the AH
        -- window does when it opens, so ask once more before deciding that the item is gone.
        BrowseMissed = true
        BrowseSentAt = nil
        return
    end

    NextItem()
end

-- Find arbitrages in the AH
local function ArbitrageHelper()
    if not AHOpen then
        MerchUtil.PrettyPrint("AH is closed")
        return
    end

    if ItemIDsIndex > #ItemIDs then
        MerchUtil.PrettyPrint("...done scanning for item arbitrages")
        Scanning = false
        ItemIDs = DefaultsOrFavorites()
        ShowFavorites()
        return
    end

    Tries = Tries + 1
    if Tries > MAX_TRIES then
        MerchUtil.PrettyPrint("  no reply for:", ItemIDs[ItemIDsIndex][1])
        NextItem()
        C_Timer.After(0.1, ArbitrageHelper)
        return
    end

    local itemID = ItemIDs[ItemIDsIndex]
    MerchUtil.PrettyPrint("  scan:", itemID[1]..":"..itemID[2], "("..ItemIDsIndex.."/"..#ItemIDs..")")
    if not MustBrowse(itemID) then
        Send(itemID)
    elseif not Browse(itemID) then
        Tries = Tries - 1
    end

    C_Timer.After(0.1, ArbitrageHelper)
end

-- Start a new run of arbitrage finding
local function Arbitrage()
    if not AHOpen then
        MerchUtil.PrettyPrint("AH is closed")
        return
    end

    MerchUtil.PrettyPrint("Scanning for item arbitrages...")
    ItemIDsIndex = 0
    NextItem()
    if Scanning then
        -- The previous scan did not finish, so its list is incomplete
        ItemIDs = {}
    end
    if #ItemIDs == 0 then
        ItemIDs = Defaults()
    end
    RemoveFavorites()
    Scanning = true
    ArbitrageHelper()
end

-- Dispatch an incoming event
local function OnEvent(self, event, item)
    if event == "AUCTION_HOUSE_SHOW" then
        AHOpen = true
        Arbitrage()
    elseif event == "AUCTION_HOUSE_CLOSED" then
        AHOpen = false
        RemoveFavorites()
    elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
        OnBrowseResults()
    elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
        if not Scanning or ItemIDsIndex > #ItemIDs then
            -- We are done scanning
            return
        end
        if MustBrowse(ItemIDs[ItemIDsIndex]) then
            -- This is a late reply to an earlier search
            return
        end
        if item.itemID ~= ItemIDs[ItemIDsIndex][1] then
            -- This is not the itemID we are looking for
            return
        end
        if ItemIDs[ItemIDsIndex][2] ~= 0 and item.itemLevel ~= ItemIDs[ItemIDsIndex][2] then
            -- This is not the iLevel we are looking for
            return
        end
        if ItemIDs[ItemIDsIndex].suffix ~= nil and item.itemSuffix ~= ItemIDs[ItemIDsIndex].suffix then
            -- This is not the suffix we are looking for
            return
        end
        NextItem()

        -- Results are sorted by price (lowest first) so we only need to check the first result
        local result = C_AuctionHouse.GetItemSearchResultInfo(item, 1)
--         if result ~= nil then
--             MerchUtil.PrettyPrint(item.itemID, item.itemLevel)
--         end
        if result ~= nil and result.buyoutAmount ~= nil and result.buyoutAmount > 0 and result.buyoutAmount < VendorPrice(item) then
            C_AuctionHouse.SetFavoriteItem(item, true)
            table.insert(FavoritesCreated, item)
        end
    end
end

-- Dump state
local function Status()
    MerchUtil.PrettyPrint("AHQuery")
    MerchUtil.PrettyPrint("  AHOpen: ", AHOpen)
    MerchUtil.PrettyPrint("  Scanning: ", Scanning)
    MerchUtil.PrettyPrint("  #Plain: ", #Plain(), " #Gear: ", #Gear())
    MerchUtil.PrettyPrint("  ItemIDsIndex: ", ItemIDsIndex, "/", #ItemIDs)
    MerchUtil.PrettyPrint("  #FavoritesCreated: ", #FavoritesCreated)
end

local AHQueryFrame = CreateFrame("Frame", "AHQuery", UIParent)
AHQueryFrame:Hide()
AHQueryFrame:SetScript("OnEvent", OnEvent)
AHQueryFrame:RegisterEvent("AUCTION_HOUSE_SHOW")
AHQueryFrame:RegisterEvent("AUCTION_HOUSE_CLOSED")
AHQueryFrame:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
AHQueryFrame:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
AHQueryFrame:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")

AHQuery = {
    Arbitrage = Arbitrage,
    Send = Send,
    Status = Status,
    VendorPrice = VendorPrice,
}
