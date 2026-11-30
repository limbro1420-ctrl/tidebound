# Tidebound

Roblox source for *Tidebound: Relics of the Shattered Sea*. The design doc is the source of truth for rules and numbers.

## Setup

1. Install [Rokit](https://github.com/rojo-rbx/rokit), then run `rokit install` (Rojo, Selene, StyLua).
2. Run `rojo serve` and connect the Rojo plugin in Studio.

## Islands

All islands share one art style, defined in `src/shared/Config/IslandStyle.luau` (see the comment at the top) and in the design doc under "Island art style". In the Studio command bar:

```lua
require(game.ServerScriptService.Server.Dev.BuildIslands)("KeshAmmar")
```

To add an island, add a spec to `src/server/World/Islands.luau`. Give it a new seed and its own landmark in `IslandBuilder.luau`.

## Layout

| Path | What |
| --- | --- |
| `src/shared/Config` | Rarity odds, Destiny pools, fruit roster, island style |
| `src/shared/Rolls` | Pure roll logic (Destiny Roll) |
| `src/shared/Util` | Seeded weighted random |
| `src/shared/Net.luau` | Remotes and rate limiting |
| `src/server/World` | Island builder and specs |
| `src/server/Dev` | Studio helpers |
