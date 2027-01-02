-- AHGear adds gear to the AH favorites if it costs less than a vendor will pay for it.
--
-- The vendor price of gear depends on its item level, and the AH also groups gear by the suffix
-- in its name, like "of the Quickblade". The 'wow' app knows the item level, but not the suffix.
-- So, use the search that the AH 'Sell' tab uses. It finds every level and suffix of an item.
-- Unlike a search by name, it does not change what the player sees in the AH window.
--
-- The client ignores a search for an item that it has not loaded yet, and sometimes a search is
-- lost. So, load each item before searching for it, and repeat any search that has no reply.

local TICK = 0.1          -- Seconds between checks for whether there is something to do
local RESEND_AFTER = 3    -- Number of ticks to wait for a reply before repeating a search
local MORE_AFTER = 20     -- Number of ticks to wait for more results before repeating a search
local GIVE_UP_AFTER = 100 -- Number of ticks to spend on an item

local FavoritesCreated = {} -- By item level, etc. so that there is only one of each
local ItemIDs = {}          -- Each item to search for
local ItemIDsIndex = 1      -- The item we are searching for
local MaxPrices = {}        -- The most to pay, by item ID and level
local MaxPricesAny = {}     -- The most to pay for any level, by item ID
local NoReply = 0           -- Number of searches that the AH did not reply to
local Scan = nil            -- The current scan, or nil if there is none
local Ticks = 0             -- Number of ticks spent on this item
local Wait = 0              -- Number of ticks until it is time to send a search

-- Statistics, to explain why a scan is slow
local NotLoaded = 0         -- Number of ticks that the item was not loaded
local NotReady = 0          -- Number of searches sent when the AH said it was not ready
local Searches = 0          -- Number of searches sent
local StartTime = 0

-- Key returns what the 'wow' app and the AH both know about an item
local function Key(itemID, itemLevel)
    return itemID..":"..itemLevel
end

-- Load gets the list of gear to look for on this realm
local function Load()
    ItemIDs = {}
    ItemIDsIndex = 1
    MaxPrices = {}
    MaxPricesAny = {}
    NoReply = 0
    Ticks = 0
    Wait = 0
    NotLoaded = 0
    NotReady = 0
    Searches = 0
    StartTime = GetTime()

    local gear = ArbitrageCache.Gear and ArbitrageCache.Gear[GetRealmName()] or {}
    local seen = {}
    for _, item in ipairs(gear) do
        local itemID, itemLevel, maxPrice = unpack(item)
        MaxPrices[Key(itemID, itemLevel)] = maxPrice
        MaxPricesAny[itemID] = math.max(MaxPricesAny[itemID] or 0, maxPrice)
        if not seen[itemID] then
            seen[itemID] = true
            table.insert(ItemIDs, itemID)
            -- Start loading the item, so that it is ready when we get to it
            C_AuctionHouse.GetItemKeyInfo(C_AuctionHouse.MakeItemKey(itemID))
        end
    end
end

-- Send searches the AH for every version of an item
local function Send(itemKey)
    Searches = Searches + 1
    if not C_AuctionHouse.IsThrottledMessageSystemReady() then
        NotReady = NotReady + 1
    end

    local sorts = {
        {sortOrder = Enum.AuctionHouseSortOrder.Buyout, reverseSort = false},
    }
    C_AuctionHouse.SendSellSearchQuery(itemKey, sorts, false)
end

-- NextItem moves on to the next item
local function NextItem()
    ItemIDsIndex = ItemIDsIndex + 1
    Ticks = 0
    Wait = 0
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

    MerchUtil.PrettyPrint("  Seconds:", math.floor(GetTime() - StartTime), " Searches:", Searches, " Not ready:", NotReady, " Not loaded:", NotLoaded)

    local onDone = Scan.onDone
    Scan = nil
    onDone()
end

-- Next does whatever can be done now to search for the current item, then schedules itself again
local function Next(scan)
    if scan ~= Scan then
        -- The AH closed, or there is a newer scan
        return
    end

    if ItemIDsIndex > #ItemIDs then
        Finish()
        return
    end

    local itemKey = C_AuctionHouse.MakeItemKey(ItemIDs[ItemIDsIndex])
    local isLoaded = C_AuctionHouse.GetItemKeyInfo(itemKey) ~= nil

    Ticks = Ticks + 1
    if Ticks > GIVE_UP_AFTER then
        NoReply = NoReply + 1
        NextItem()
    elseif not isLoaded then
        NotLoaded = NotLoaded + 1
    elseif Wait > 0 then
        Wait = Wait - 1
    else
        Wait = RESEND_AFTER - 1
        Send(itemKey)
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

-- NeedMore returns true if results that are not here yet might have a bargain
local function NeedMore(itemKey, count)
    if C_AuctionHouse.HasFullItemSearchResults(itemKey) then
        return false
    end

    -- Lowest price first, so if the last one costs too much then so do the rest
    local last = C_AuctionHouse.GetItemSearchResultInfo(itemKey, count)
    return last == nil or last.buyoutAmount == nil or last.buyoutAmount <= MaxPricesAny[itemKey.itemID]
end

-- OnResults handles the reply to a search
local function OnResults(itemKey)
    if Scan == nil or itemKey.itemID ~= ItemIDs[ItemIDsIndex] then
        -- This is not the reply we are waiting for
        return
    end

    local count = C_AuctionHouse.GetNumItemSearchResults(itemKey)
    local isFull = C_AuctionHouse.HasFullItemSearchResults(itemKey)
    if not C_AuctionHouse.HasSearchResults(itemKey) or (count == 0 and not isFull) then
        -- The client does not really have the results. Repeat the search right away.
        Wait = 0
        return
    end

    CheckResults(itemKey)

    if NeedMore(itemKey, count) then
        Wait = MORE_AFTER
        C_AuctionHouse.RequestMoreItemSearchResults(itemKey)
    else
        NextItem()
    end
end

-- Dispatch an incoming event
local function OnEvent(self, event, ...)
    if event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED" then
        OnResults(...)
    elseif event == "AUCTION_HOUSE_CLOSED" then
        Scan = nil
        RemoveFavorites()
    end
end

-- Status displays debug information
local function Status()
    MerchUtil.PrettyPrint("AHGear")
    MerchUtil.PrettyPrint("  Scanning: ", Scan ~= nil)
    MerchUtil.PrettyPrint("  Items searched: ", ItemIDsIndex - 1, "/", #ItemIDs)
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
