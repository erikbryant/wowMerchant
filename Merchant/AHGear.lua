-- AHGear adds gear to the AH favorites if it costs less than a vendor will pay for it.
--
-- The vendor price of gear depends on its item level, and the AH also groups gear by the suffix
-- in its name, like "of the Quickblade". The 'wow' app knows the item level, but not the suffix.
-- So, search by name. The results have every level and suffix, each with its lowest price.

local TICK = 0.1          -- Seconds between checks for whether the AH is ready
local GIVE_UP_AFTER = 100 -- Number of ticks to wait for the results of a search

local FavoritesCreated = {} -- By item level, etc. so that there is only one of each
local MaxPrices = {}        -- The most to pay, by item ID and level
local Names = {}            -- Each name to search for
local NamesIndex = 1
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
    MaxPrices = {}
    Names = {}
    NamesIndex = 1
    NoReply = 0
    Waiting = false

    local gear = ArbitrageCache.Gear and ArbitrageCache.Gear[GetRealmName()] or {}
    local seen = {}
    for _, item in ipairs(gear) do
        local itemID, itemLevel, maxPrice, name = unpack(item)
        MaxPrices[Key(itemID, itemLevel)] = maxPrice
        if not seen[name] then
            seen[name] = true
            table.insert(Names, name)
        end
    end
end

-- Send searches the AH for a name
local function Send(name)
    C_AuctionHouse.SendBrowseQuery({
        searchString = name,
        sorts = {
            {sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false},
            {sortOrder = Enum.AuctionHouseSortOrder.Name, reverseSort = false},
        },
        -- There are no results at all unless there is a filter
        filters = {
            Enum.AuctionHouseFilter.PoorQuality,
            Enum.AuctionHouseFilter.CommonQuality,
            Enum.AuctionHouseFilter.UncommonQuality,
            Enum.AuctionHouseFilter.RareQuality,
            Enum.AuctionHouseFilter.EpicQuality,
        },
    })
end

-- CheckResults adds each bargain in the search results to the favorites
local function CheckResults()
    for _, result in ipairs(C_AuctionHouse.GetBrowseResults()) do
        local itemKey = result.itemKey
        local key = Key(itemKey.itemID, itemKey.itemLevel)
        local maxPrice = MaxPrices[key]
        if maxPrice ~= nil and result.minPrice > 0 and result.minPrice <= maxPrice then
            C_AuctionHouse.SetFavoriteItem(itemKey, true)
            FavoritesCreated[key..":"..itemKey.itemSuffix] = itemKey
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
    elseif NamesIndex > #Names then
        Finish()
        return
    elseif C_AuctionHouse.IsThrottledMessageSystemReady() then
        Waiting = true
        WaitingTicks = 0
        NamesIndex = NamesIndex + 1
        Send(Names[NamesIndex - 1])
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

    if #Names == 0 then
        MerchUtil.PrettyPrint("No gear to look for on", GetRealmName())
        Scan = nil
        onDone()
        return
    end

    MerchUtil.PrettyPrint("Scanning for gear:", #Names, "names...")
    Scan = {onDone = onDone}
    Next(Scan)
end

-- Dispatch an incoming event
local function OnEvent(self, event)
    if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
        if Scan ~= nil then
            CheckResults()
            Waiting = false
        end
    elseif event == "AUCTION_HOUSE_CLOSED" then
        Scan = nil
        RemoveFavorites()
    end
end

-- Status displays debug information
local function Status()
    MerchUtil.PrettyPrint("AHGear")
    MerchUtil.PrettyPrint("  Scanning: ", Scan ~= nil)
    MerchUtil.PrettyPrint("  Names searched: ", NamesIndex - 1, "/", #Names)
    MerchUtil.PrettyPrint("  No reply: ", NoReply)
end

local AHGearFrame = CreateFrame("Frame", "AHGear", UIParent)
AHGearFrame:Hide()
AHGearFrame:SetScript("OnEvent", OnEvent)
AHGearFrame:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
AHGearFrame:RegisterEvent("AUCTION_HOUSE_CLOSED")

AHGear = {
    Start = Start,
    Status = Status,
}
