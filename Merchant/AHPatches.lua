-- The buy quantify field goes blank after a purchase. Default it to 1.
local function SetMinBuy()
    -- This is OK to do even if the frame is not visible
    local quantityInput = AuctionHouseFrame.CommoditiesBuyFrame.BuyDisplay.QuantityInput
    if quantityInput:GetQuantity() == 0 then
        quantityInput:SetQuantity(1)
        quantityInput.InputBox:inputChangedCallback()
    end
end

-- When the commodities buy frame opens, if this is a favorite unfavorite it
-- This removes one manual step, speeding up the bulk buying process
local function Unfavorite()
    local itemDisplay = AuctionHouseFrame.CommoditiesBuyFrame.BuyDisplay.ItemDisplay
    if itemDisplay:IsVisible() then
        local favoriteButton = itemDisplay.FavoriteButton
        if favoriteButton:IsFavorite() then
            C_AuctionHouse.SetFavoriteItem(favoriteButton.itemKey, false)
            favoriteButton:UpdateFavoriteState()
        end
    end
end

local VendorPriceText = nil

-- When the item buy frame opens, show what a vendor will pay for the item. There might be
-- several for sale, and only some of them a bargain.
local function ShowVendorPrice()
    if VendorPriceText ~= nil then
        -- Already set up
        return
    end

    local buyFrame = AuctionHouseFrame.ItemBuyFrame
    VendorPriceText = buyFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    VendorPriceText:SetPoint("LEFT", buyFrame.BackButton, "RIGHT", 20, 0)

    hooksecurefunc(buyFrame, "SetItemKey", function(_, itemKey)
        local vendorPrice = itemKey and AHQuery.VendorPrice(itemKey) or 0
        if vendorPrice > 0 then
            VendorPriceText:SetText("Vendor pays "..GetMoneyString(vendorPrice))
        else
            VendorPriceText:SetText("")
        end
    end)
end

AHPatches = {
    SetMinBuy = SetMinBuy,
    ShowVendorPrice = ShowVendorPrice,
    Unfavorite = Unfavorite,
}
