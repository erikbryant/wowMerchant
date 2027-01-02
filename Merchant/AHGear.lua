-- AHGear adds gear to the AH favorites if it costs less than a vendor will pay for it.
--
-- The vendor price of gear depends on its item level, and the AH also groups gear by the suffix
-- in its name, like "of the Quickblade". The 'wow' app knows the item level, but not the suffix.
-- So, use the search that the AH 'Sell' tab uses. It finds every level and suffix of an item.
-- Unlike a search by name, it does not change what the player sees in the AH window.

local TICK = 0.1          -- Seconds between checks for whether the AH is ready
local GIVE_UP_AFTER = 100 -- Number of ticks to wait for the results of a search

local FavoritesCreated = {} -- By item level, etc. so that there is only one of each
local ItemIDs = {}          -- Each item to search for
local ItemIDsIndex = 0      -- The item we most recently searched for
local MaxPrices = {}        -- The most to pay, by item ID and level
local NoReply = 0           -- Number of searches that the AH did not reply to
local Scan = nil            -- The current scan, or nil if there is none
local Waiting = false       -- True if a search has been sent, but there are no results yet
local WaitingTicks = 0

-- Key returns what the 'wow' app and the AH both know about an item
local function Key(itemID, itemLevel)
    return itemID..":"..itemLevel
end

-- Load gets the list of gear to look for on this realm
local function Load()
    ItemIDs = {}
    ItemIDsIndex = 0
    MaxPrices = {}
    NoReply = 0
    Waiting = false

    local gear = ArbitrageCache.Gear and ArbitrageCache.Gear[GetRealmName()] or {}
    local seen = {}
    for _, item in ipairs(gear) do
        local itemID, itemLevel, maxPrice = unpack(item)
        MaxPrices[Key(itemID, itemLevel)] = maxPrice
        if not seen[itemID] then
            seen[itemID] = true
            table.insert(ItemIDs, itemID)
        end
    end
end

-- Send searches the AH for every version of an item
local function Send(itemID)
    local sorts = {
        {sortOrder = Enum.AuctionHouseSortOrder.Buyout, reverseSort = false},
    }
    C_AuctionHouse.SendSellSearchQuery(C_AuctionHouse.MakeItemKey(itemID), sorts, false)
end

-- CheckResults adds each bargain in the search results to the favorites
local function CheckResults(searchKey)
    for i = 1, C_AuctionHouse.GetNumItemSearchResults(searchKey) do
        local result = C_AuctionHouse.GetItemSearchResultInfo(searchKey, i)
        -- There is no buyout amount if the auction only takes bids
        if result ~= nil and result.buyoutAmount ~= nil and result.buyoutAmount > 0 then
            local itemKey = result.itemKey
            local key = Key(itemKey.itemID, itemKey.itemLevel)
            local maxPrice = MaxPrices[key]
            if maxPrice ~= nil and result.buyoutAmount <= maxPrice then
                C_AuctionHouse.SetFavoriteItem(itemKey, true)
                FavoritesCreated[key..":"..itemKey.itemSuffix] = itemKey
            end
        end
    end
end

-- Finish reports the results
local function Finish()
    local found = 0
    for _ in pairs(FavoritesCreated) do
        found = found + 1
    end
    MerchUtil.PrettyPrint("...done scanning for gear. Favorites added:", found, " No reply:", NoReply)

    local onDone = Scan.onDone
    Scan = nil
    onDone()
end

-- Next waits for the previous search to be done, then sends the next one
local function Next(scan)
    if scan ~= Scan then
        -- The AH closed, or there is a newer scan
        return
    end

    if Waiting then
        WaitingTicks = WaitingTicks + 1
        if WaitingTicks >= GIVE_UP_AFTER then
            NoReply = NoReply + 1
            Waiting = false
        end
    elseif ItemIDsIndex >= #ItemIDs then
        Finish()
        return
    elseif C_AuctionHouse.IsThrottledMessageSystemReady() then
        Waiting = true
        WaitingTicks = 0
        ItemIDsIndex = ItemIDsIndex + 1
        Send(ItemIDs[ItemIDsIndex])
    end

    C_Timer.After(TICK, function() Next(scan) end)
end

-- RemoveFavorites removes the favorites that Start created
local function RemoveFavorites()
    MerchUtil.RemoveFavorites(FavoritesCreated)
    FavoritesCreated = {}
end

-- Start looks for gear bargains on this realm, then calls onDone
local function Start(onDone)
    RemoveFavorites()
    Load()

    if #ItemIDs == 0 then
        MerchUtil.PrettyPrint("No gear to look for on", GetRealmName())
        Scan = nil
        onDone()
        return
    end

    MerchUtil.PrettyPrint("Scanning for gear:", #ItemIDs, "items...")
    Scan = {onDone = onDone}
    Next(Scan)
end

-- Dispatch an incoming event
local function OnEvent(self, event, itemKey)
    if event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED" then
        if Scan == nil or not Waiting or itemKey.itemID ~= ItemIDs[ItemIDsIndex] then
            -- These are not the results we are waiting for
            return
        end
        CheckResults(itemKey)
        WaitingTicks = 0
        -- If there are more results then wait for those, too
        Waiting = not C_AuctionHouse.HasFullItemSearchResults(itemKey) and not C_AuctionHouse.RequestMoreItemSearchResults(itemKey)
    elseif event == "AUCTION_HOUSE_CLOSED" then
        Scan = nil
        RemoveFavorites()
    end
end

-- Status displays debug information
local function Status()
    MerchUtil.PrettyPrint("AHGear")
    MerchUtil.PrettyPrint("  Scanning: ", Scan ~= nil)
    MerchUtil.PrettyPrint("  Items searched: ", ItemIDsIndex, "/", #ItemIDs)
    MerchUtil.PrettyPrint("  No reply: ", NoReply)
end

local AHGearFrame = CreateFrame("Frame", "AHGear", UIParent)
AHGearFrame:Hide()
AHGearFrame:SetScript("OnEvent", OnEvent)
AHGearFrame:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")
AHGearFrame:RegisterEvent("ITEM_SEARCH_RESULTS_ADDED")
AHGearFrame:RegisterEvent("AUCTION_HOUSE_CLOSED")

AHGear = {
    Start = Start,
    Status = Status,
}
