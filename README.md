# Tidebound

Roblox source for *Tidebound: Relics of the Shattered Sea*. The design doc is the source of truth for rules and numbers.

## Setup

1. Install [Rokit](https://github.com/rojo-rbx/rokit), then run `rokit install` (Rojo, Selene, StyLua).
2. Run `rojo serve` and connect the Rojo plugin in Studio.

## Play-test

Open an empty place, run `rojo serve`, connect, and press Play. If the place has no islands, the server builds them. Fruit cycles run every 30–60 s in Studio, and you get 10 Fate Shards.

- **Destiny** button: the first roll, rerolls and presets. Presets load only at the shrine next to Driftwood Cove's watch-light.
- **C** or the **Compass** button: points to the nearest fruit in range.
- **F** or the **Fruits** button: storage, and eating a fruit.
- **Sailing:** walk to the lantern at the end of any pier and hold E to summon a Skiff. You start at the helm. W/S: sails, A/D: rudder, R: row, Jump: leave the helm. The bottom bar shows speed, heading and wind.
- Odds check from the command bar: `require(game.ServerScriptService.Server.Dev.RollSimulation)(100000)`

For saved data, add `ProfileStore.luau` to `src/server/Vendor/`. Without it, data lasts only for the session.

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
| `src/shared/Rolls` | Pure roll logic (Destiny Roll, Relic Fruit) |
| `src/shared/Ocean` | The shared wave function (visuals and buoyancy) |
| `src/shared/Ships` | Sailing step shared by the helmsman's client and the server |
| `src/shared/Util` | Seeded weighted random |
| `src/shared/Net.luau` | Remotes and rate limiting |
| `src/server/Services` | Data, announcements, Destiny, fruit spawns, ships and wind, overboard safety |
| `src/server/World` | Island and ship builders, island specs (shoreline gap: `SHORE_GAP`) |
| `src/client` | Endless ocean, steering, Destiny and fruit UI |
| `src/server/Dev` | Studio helpers |
