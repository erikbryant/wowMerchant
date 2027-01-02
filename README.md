# World of Warcraft Merchant

Functions for selling items.

## Development links, tips

https://warcraft.wiki.gg/wiki/World_of_Warcraft_API

Slash commands usable in the chat window
* /console scriptErrors 1
* /reload - reload the UI
* /dump - general debugging
* /etrace - showing events
* /fstack - debugging visible UI elements
* /tableinspect - interactive table inspection

## PriceCache.lua

This holds precomputed information about items of interest. Any items that would not make an arbitrage have been filtered away. If an item is in the list then it is a definite candidate.

It also holds a list of cosmetic items. This is for the auto-selling function. Do not auto-sell cosmetics!


## ArbitrageCache.lua

This lists what the 'wow' app found in its most recent scan. When the auction house opens, the addon checks whether each item is still a bargain and adds the ones that are to the favorites. Closing the auction house removes them.

Both lists are by realm. The addon looks for only what was for sale on the current realm.

* `ItemIDs` has the items whose vendor price does not depend on the version.
* `Gear` has the weapons, armor, and gems.

## UnknownItems.lua

This lists the exact versions of weapons and armor for which the 'wow' app needs to know the vendor price. This is how they get looked up:

1. Log in. The addon looks up each item. (To do that at any other time, type `/merch appraise`)
2. Log out (or type `/reload`) so that the WoW client saves the answers to disk
3. Run `wow`, which learns the prices. It then writes a new list of whatever is still unknown.

To see the answers, run `wowctl appraisals`.

## Single Threaded

The WoW UI is single threaded. We can create callbacks and have those
run whenever, but they still block the main UI thread. Keep the time spent in any
given callback very short.

You can see this effect by watching the UI freeze while the callback is running
if the callback takes any moderate length of time.

## Lua Script Debugging

`C_CVar.SetCVar("scriptErrors", 1)`

`DevTools_Dump(itemKey)`

Get latest UI version number:

```shell
/run print((select(4, GetBuildInfo())))
```