ADDON=Merchant
WOW=/Applications/World\ of\ Warcraft/_retail_/Interface/AddOns
CACHE=../wow/exports/
CACHE_PRICE=PriceCache.lua
CACHE_ARBITRAGE=ArbitrageCache.lua
CACHE_UNKNOWN=UnknownItems.lua

# The first target is what runs if you type 'make' without a target
install: uninstall
	cp -R $(ADDON) $(WOW)

uninstall:
	rm -rf $(WOW)/$(ADDON)

$(ADDON)/$(CACHE_PRICE): $(CACHE)/$(CACHE_PRICE)
	cp $(CACHE)/$(CACHE_PRICE) $(ADDON)
	git --no-pager diff $@

$(ADDON)/$(CACHE_ARBITRAGE): $(CACHE)/$(CACHE_ARBITRAGE)
	cp $(CACHE)/$(CACHE_ARBITRAGE) $(ADDON)
	git --no-pager diff $@

# This changes completely on each run, so do not show the differences
$(ADDON)/$(CACHE_UNKNOWN): $(CACHE)/$(CACHE_UNKNOWN)
	cp $(CACHE)/$(CACHE_UNKNOWN) $(ADDON)

cache: $(ADDON)/$(CACHE_PRICE) $(ADDON)/$(CACHE_ARBITRAGE) $(ADDON)/$(CACHE_UNKNOWN) install

# Targets that do not represent actual files
.PHONY: uninstall install cache
