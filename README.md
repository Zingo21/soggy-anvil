# The Soggy Anvil
Murlock Bath Water's guild crafting directory. Mrglglgl!

Share which profession recipes you know with your guild, and look up who can craft what.

## Install
1. Unzip `SoggyAnvil.zip` into your WoW Forever AddOns folder so you end up with
   `World of Warcraft\_forever_\Interface\AddOns\SoggyAnvil\SoggyAnvil.toc`
2. If you had the old "Guild Profs" version, delete the `GuildProfs` folder there.
3. Restart the game.
4. **Everyone in the guild who wants to share or see recipes needs the addon.**

## Use
- **Share your recipes:** open each of your profession windows once (on every character). That's it - it saves and sends them to the guild automatically. Open them again after learning new recipes.
- **Look things up:** click the anvil button on the minimap (or type `/anvil`; `/soggy` and `/gp` work too). Right-click it to sync, drag it to move it.
  - Type in the search box: a recipe name, a person, or a profession.
  - Sidebar: switch between Recipes and Members, or pick a profession.
  - Hover a recipe to see everyone who can craft it.
  - Click a recipe to whisper an online crafter; Shift-click to link it in chat.
- **Item tooltips:** hover any item (in your bags, the auction house, a chat link) and the tooltip lists guildmates who can craft it, online people first. Turn it off with `/anvil tooltip`.
  Guildmates show up here once they've opened their profession windows with version 1.1 or newer.

## Commands
- `/anvil` - open/close the window
- `/anvil search <text>` - open and search
- `/anvil sync` - ask guildmates for fresh data
- `/anvil clear` - forget all guildmates' data (keeps yours)
- `/anvil minimap` - show/hide the minimap button
- `/anvil tooltip` - show/hide guild crafters on item tooltips
- `/anvil status` - show what's saved and syncing (handy if something seems off)
- `/anvil who` - show which guildmates run the addon this session, and their version

## If you don't see your guildmates
1. Make sure everyone has the same, newest version. Version 1.0 has a bug that floods the guild with "roll calls", which can keep recipe lists from ever getting through. `/anvil who` shows who runs which version.
2. Each person has to open their profession windows once with the addon installed. Until they do, there is nothing to share.
3. Type `/anvil sync`, wait a minute, then look again.
4. Type `/anvil status`. If "failed" keeps going up, or the addon says it can't send to the guild, the game is blocking addon messages for you. That can happen inside instances during boss fights, and on some account types.

## How it works
Data is saved in your SavedVariables, so you can see guildmates' recipes even when they're offline.
When someone logs in, the addon asks everyone online what they have, and only fetches lists that are new or changed.
Guildmates also pass on what they've saved for people who are offline, so you get someone's recipes even if you're never online at the same time as them.
If part of a transfer gets lost, the addon asks again by itself.
It sends quietly in the background (about one message per second) and pauses in combat.

## For developers
Want to add something? Go for it - it's MIT licensed.

```
SoggyAnvil/
  SoggyAnvil.toc   addon info + file load order (## Interface: 16001 = WoW Forever)
  Core.lua         saving your recipes, guild sync over the hidden addon channel, slash commands
  UI.lua           the main window (sidebar, search, list, tooltips)
  Minimap.lua      the minimap button
  Tooltip.lua      guild crafters on item tooltips
```

- **Testing:** copy the `SoggyAnvil` folder into `World of Warcraft\_forever_\Interface\AddOns\`, then `/reload` in game after each change. `/anvil status` shows what's saved and syncing.
- **Sync tests without the game:** `tests/` has simulations that fake the game API and the guild channel and play out logins, logouts and lost messages. Run them from the repo root with Lua 5.1: `lua5.1 tests/sync_sim.lua` and `lua5.1 tests/classic_sim.lua`.
- **Sync protocol:** described at the top of `Core.lua`. Adding a new message type or an extra field at the end of a message is fine, since older versions ignore both. If you change what existing fields mean, also change `PREFIX` in `Core.lua`, so old and new versions don't mix their data.
- **Release zip:** zip the `SoggyAnvil` folder itself (so the zip contains `SoggyAnvil\SoggyAnvil.toc`).

Idea list: reagents in tooltips, a button on the profession window, an "online crafter" alert, crafting request board.
