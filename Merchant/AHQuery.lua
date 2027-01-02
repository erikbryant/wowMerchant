local AHOpen = false
local FavoritesCreated = {}
local ItemIDs = {}
local ItemIDsIndex = 1
local Scanning = false
local Tries = 0 -- Number of times we have searched for the current item

local MAX_TRIES = 50 -- Skip an item if the AH does not reply to this many searches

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

-- Defaults returns everything to scan for: {item ID, item level}, and maybe the most to pay
local function Defaults()
    local itemIDs = {}
    for _, item in ipairs(Plain()) do
        table.insert(itemIDs, item)
    end
    for _, item in ipairs(Gear()) do
        table.insert(itemIDs, item)
        -- The AH ignores searches for items that are not loaded, so start loading this one
        C_AuctionHouse.GetItemKeyInfo(C_AuctionHouse.MakeItemKey(item[1]))
    end
    return itemIDs
end

-- MaxPrice returns the most to pay for an item and still make a profit, or nil if not known
local function MaxPrice(itemKey)
    for _, item in ipairs(Gear()) do
        if item[1] == itemKey.itemID and item[2] == itemKey.itemLevel then
            return item[3]
        end
    end

    local vendorSellPrice = PriceCache.VendorSellPrice(itemKey.itemID)
    if vendorSellPrice > 0 then
        return vendorSellPrice - 1
    end

    return nil
end

-- IsBargain returns true if a vendor will pay more than this for the item
local function IsBargain(itemKey, buyout)
    local maxPrice = MaxPrice(itemKey)
    return maxPrice ~= nil and buyout <= maxPrice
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
        itemIDs[i] = {FavoritesCreated[i].itemID, FavoritesCreated[i].itemLevel}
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
    C_AuctionHouse.SendSearchQuery(itemKey, sorts, false)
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
        ItemIDsIndex = ItemIDsIndex + 1
        Tries = 0
        C_Timer.After(0.1, ArbitrageHelper)
        return
    end

    local itemID = ItemIDs[ItemIDsIndex]
    MerchUtil.PrettyPrint("  scan:", itemID[1]..":"..itemID[2], "("..ItemIDsIndex.."/"..#ItemIDs..")")
    Send(itemID)

    C_Timer.After(0.1, ArbitrageHelper)
end

-- Start a new run of arbitrage finding
local function Arbitrage()
    if not AHOpen then
        MerchUtil.PrettyPrint("AH is closed")
        return
    end

    MerchUtil.PrettyPrint("Scanning for item arbitrages...")
    ItemIDsIndex = 1
    Tries = 0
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
        Scanning = false
        Arbitrage()
    elseif event == "AUCTION_HOUSE_CLOSED" then
        AHOpen = false
        Scanning = false
        RemoveFavorites()
    elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
        if not Scanning or ItemIDsIndex > #ItemIDs then
            -- We are done scanning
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
        ItemIDsIndex = ItemIDsIndex + 1
        Tries = 0

        -- Results are sorted by price (lowest first) so we only need to check the first result
        local result = C_AuctionHouse.GetItemSearchResultInfo(item, 1)
--         if result ~= nil then
--             MerchUtil.PrettyPrint(item.itemID, item.itemLevel)
--         end
        if result ~= nil and result.buyoutAmount ~= nil and result.buyoutAmount > 0 and IsBargain(item, result.buyoutAmount) then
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
AHQueryFrame:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")

AHQuery = {
    Arbitrage = Arbitrage,
    MaxPrice = MaxPrice,
    Send = Send,
    Status = Status,
}
