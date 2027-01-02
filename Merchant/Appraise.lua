-- Appraise asks the WoW client for the vendor price of each item in UnknownItems, and
-- records the answers. It does this each time the player logs in. The client writes the
-- answers to disk at logout or /reload. The 'wow' app reads them from there the next time it
-- runs, and keeps its own copy.
--
-- Lua cannot load a table that has more than 262,143 distinct values. So that there is no limit
-- on the number of items, both lists combine many items into each value, separated by ';'.

local BATCH_SIZE = 200     -- Number of items to look up at a time
local BATCH_DELAY = 0.1    -- Seconds between batches, so the UI does not freeze
local GIVE_UP_AFTER = 15   -- Seconds without any new answers
local PROGRESS_EVERY = 10000 -- Number of answers between progress messages

local ANSWERS_PER_LINE = 500 -- Number of answers to combine into each saved value

local LOGIN_DELAY = 5        -- Seconds to wait after login, so as not to slow it down

local Items = {}   -- Each item to look up
local Answers = {} -- Answers that are not in MerchantAppraisals yet
local Running = false
local Done = 0
local NoAnswer = 0

-- SaveAnswers moves the answers to where the client will write them to disk
local function SaveAnswers()
    if #Answers > 0 then
        table.insert(MerchantAppraisals, table.concat(Answers, ";"))
        Answers = {}
    end
end

-- Record saves what the client says about an item
local function Record(itemString)
    local sellPrice = select(11, C_Item.GetItemInfo(itemString))
    local itemLevel = C_Item.GetDetailedItemLevelInfo(itemString)

    if sellPrice == nil or itemLevel == nil then
        table.insert(Answers, itemString.."=no answer")
        NoAnswer = NoAnswer + 1
    else
        table.insert(Answers, string.format("%s=%d,%d", itemString, sellPrice, itemLevel))
    end

    if #Answers >= ANSWERS_PER_LINE then
        SaveAnswers()
    end

    Done = Done + 1
    if Done % PROGRESS_EVERY == 0 and Done < #Items then
        MerchUtil.PrettyPrint("  ...", Done, "of", #Items)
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
    local last = math.min(first + BATCH_SIZE - 1, #Items)
    for i = first, last do
        LookUp(Items[i])
    end

    if last < #Items then
        C_Timer.After(BATCH_DELAY, function() LookUpBatch(last + 1) end)
    end
end

-- Finish reports the results
local function Finish()
    SaveAnswers()
    Running = false
    MerchUtil.PrettyPrint("Appraised", Done - NoAnswer, "of", #Items, "items.", "No answer:", NoAnswer, " Timed out:", #Items - Done)
    MerchUtil.PrettyPrint("Type /reload (or log out) to save the results, then run 'wow'.")
end

-- WaitUntilDone checks once per second for the last answer. Some items might never load.
local function WaitUntilDone(previousDone, idleSeconds)
    if Done >= #Items or idleSeconds >= GIVE_UP_AFTER then
        Finish()
        return
    end

    if Done ~= previousDone then
        idleSeconds = 0
    end
    local done = Done
    C_Timer.After(1, function() WaitUntilDone(done, idleSeconds + 1) end)
end

-- SavedAnswers returns the answers from earlier logins, by item string
local function SavedAnswers()
    local saved = {}
    for _, line in ipairs(MerchantAppraisals or {}) do
        for itemString, answer in string.gmatch(line, "([^;=]+)=([^;]+)") do
            if answer ~= "no answer" then
                saved[itemString] = answer
            end
        end
    end
    return saved
end

-- Run appraises every unknown item that does not have an answer yet
local function Run()
    if Running then
        MerchUtil.PrettyPrint("Already appraising:", Done, "of", #Items)
        return
    end

    if UnknownItems == nil or #UnknownItems == 0 then
        MerchUtil.PrettyPrint("There are no unknown items to appraise")
        return
    end

    -- Keep the answers that the 'wow' app does not have yet. Drop the rest, since it does.
    local saved = SavedAnswers()
    MerchantAppraisals = {}
    Answers = {}
    Items = {}
    for _, line in ipairs(UnknownItems) do
        for itemString in string.gmatch(line, "[^;]+") do
            if saved[itemString] == nil then
                table.insert(Items, itemString)
            else
                table.insert(Answers, itemString.."="..saved[itemString])
                if #Answers >= ANSWERS_PER_LINE then
                    SaveAnswers()
                end
            end
        end
    end
    SaveAnswers()

    if #Items == 0 then
        MerchUtil.PrettyPrint("All unknown items are appraised. Log out (or /reload) to save them, then run 'wow'.")
        return
    end

    Running = true
    Done = 0
    NoAnswer = 0

    MerchUtil.PrettyPrint("Appraising", #Items, "items...")
    LookUpBatch(1)
    WaitUntilDone(0, 0)
end

-- OnLogin appraises without being asked, but only if there is something new
local function OnLogin()
    C_Timer.After(LOGIN_DELAY, function()
        if UnknownItems ~= nil and #UnknownItems > 0 then
            Run()
        end
    end)
end

local AppraiseFrame = CreateFrame("Frame", "Appraise", UIParent)
AppraiseFrame:Hide()
AppraiseFrame:SetScript("OnEvent", OnLogin)
AppraiseFrame:RegisterEvent("PLAYER_LOGIN")

Appraise = {
    Run = Run,
}
