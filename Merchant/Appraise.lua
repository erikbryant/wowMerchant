-- Appraise asks the WoW client for the vendor price of each item in UnknownItems, and
-- records the answers. The client writes the answers to disk at logout or /reload. The 'wow'
-- app reads them from there the next time it runs, and keeps its own copy.

local BATCH_SIZE = 200     -- Number of items to look up at a time
local BATCH_DELAY = 0.1    -- Seconds between batches, so the UI does not freeze
local GIVE_UP_AFTER = 15   -- Seconds without any new answers
local PROGRESS_EVERY = 10000 -- Number of answers between progress messages

local Running = false
local Done = 0
local NoAnswer = 0

-- Record saves what the client says about an item
local function Record(itemString)
    local sellPrice = select(11, C_Item.GetItemInfo(itemString))
    local itemLevel = C_Item.GetDetailedItemLevelInfo(itemString)

    if sellPrice == nil or itemLevel == nil then
        MerchantAppraisals[itemString] = "no answer"
        NoAnswer = NoAnswer + 1
    else
        MerchantAppraisals[itemString] = string.format("%d,%d", sellPrice, itemLevel)
    end

    Done = Done + 1
    if Done % PROGRESS_EVERY == 0 and Done < #UnknownItems then
        MerchUtil.PrettyPrint("  ...", Done, "of", #UnknownItems)
    end
end

-- LookUp starts the lookup of an item. The client might have to ask the server for it.
local function LookUp(itemString)
    local itemID = tonumber(string.match(itemString, "^item:(%d+)"))
    local item = Item:CreateFromItemID(itemID)
    item:ContinueOnItemLoad(function() Record(itemString) end)
end

-- LookUpBatch looks up a few items, then schedules the next batch
local function LookUpBatch(first)
    local last = math.min(first + BATCH_SIZE - 1, #UnknownItems)
    for i = first, last do
        LookUp(UnknownItems[i])
    end

    if last < #UnknownItems then
        C_Timer.After(BATCH_DELAY, function() LookUpBatch(last + 1) end)
    end
end

-- Finish reports the results
local function Finish()
    Running = false
    MerchUtil.PrettyPrint("Appraised", Done - NoAnswer, "of", #UnknownItems, "items.", "No answer:", NoAnswer, " Timed out:", #UnknownItems - Done)
    MerchUtil.PrettyPrint("Type /reload (or log out) to save the results, then run 'wow'.")
end

-- WaitUntilDone checks once per second for the last answer. Some items might never load.
local function WaitUntilDone(previousDone, idleSeconds)
    if Done >= #UnknownItems or idleSeconds >= GIVE_UP_AFTER then
        Finish()
        return
    end

    if Done ~= previousDone then
        idleSeconds = 0
    end
    local done = Done
    C_Timer.After(1, function() WaitUntilDone(done, idleSeconds + 1) end)
end

-- Run appraises every unknown item
local function Run()
    if Running then
        MerchUtil.PrettyPrint("Already appraising:", Done, "of", #UnknownItems)
        return
    end

    if UnknownItems == nil or #UnknownItems == 0 then
        MerchUtil.PrettyPrint("There are no unknown items to appraise")
        return
    end

    -- Start over each time. The 'wow' app already has any earlier answers, and the client
    -- cannot load a table that grows without limit.
    MerchantAppraisals = {}

    Running = true
    Done = 0
    NoAnswer = 0

    MerchUtil.PrettyPrint("Appraising", #UnknownItems, "items...")
    LookUpBatch(1)
    WaitUntilDone(0, 0)
end

Appraise = {
    Run = Run,
}
