# Schism

A sci-fi isometric strategy game with two factions that fight very differently.

- **The Unbound** rejected AI and every smart weapon. They fight with Vietnam-era arms, dig tunnels,
  and back it up with folk sorcery: healing crystals, elixirs, and curses that only work on the living.
- **The Concord** embraced AI. Androids, drone swarms, seismic sensors that expose tunnels, and orbital
  strikes, led by human commanders.

Different strengths, but meant to be an even match. Destroy the enemy HQ to win.

Made with Godot 4.8. This is a work in progress: it's playable against the computer, and balance is
still being tuned.

## Play

1. Install [Godot 4.8](https://godotengine.org/download).
2. Clone this repo and open `project.godot` in Godot. The first import takes a while.
3. Press F5, then pick a difficulty (Easy, Normal or Hard) and a side.

## Controls

| Input | Action |
|---|---|
| Left-click / drag | Select squads (Shift adds) |
| Right-click | Move, attack, enter a tunnel, set the rally point |
| WASD, arrows, screen edges | Pan |
| Mouse wheel | Zoom |
| H | Select your HQ (again: go there) |
| 1-8 | Train at the selected HQ or post |
| B / 0 / V | Build a command post / farm or datacenter / barricade |
| F / X / P | Attack-move / stop / hold fire |
| L | Convert land (worker) |
| T / Tab | Dig a tunnel / see the tunnels |
| Space, + / - | Pause, game speed |
| F1 | Full list of controls |

## How it plays

- **Squads, not single units.** You order the squad; each soldier in it acts for themselves.
- **Territory.** Workers convert land next to your own. Bases need your own land.
- **Economy.** Farms (Unbound) and datacenters (Concord) raise your supply per second.
- **Strongholds.** Three neutral ones pay supply and shoot at enemies for whoever holds them.
- **Tunnels.** A second, walkable level underground. Sensors reveal only what's inside their circle.
- **Terrain.** Height, foxholes and barricades matter. Bodies and wrecks stay for the whole match.

## Project layout

```
data/           units, buildings, abilities, rules, difficulty (JSON)
scripts/        core (rules), ai, units, world, underground, fx, art, ui, map
scenes/         main scene, unit and world test scenes
assets/         models, textures, effects
tools/blender/  Python scripts that generate the models, animations and effects
tools/checks/   scripted checks
addons/         Terrain3D, LimboAI, Aseprite Wizard
```

Run the mechanics checks with `tools/godot.sh -- --probe`. The human models need the
[MPFB2](https://static.makehumancommunity.org/mpfb.html) extension in Blender to regenerate.

## Credits

- Surface textures: [ambientCG](https://ambientcg.com) (CC0). See `assets/terrain/CREDITS.md`.
- Human base mesh, rig and skins: MPFB2 / MakeHuman (CC0). See `assets/units/CREDITS.md`.
- [Terrain3D](https://github.com/TokisanGames/Terrain3D),
  [LimboAI](https://github.com/limbonaut/limboai) and
  [Aseprite Wizard](https://github.com/viniciusgerevini/godot-aseprite-wizard), all MIT. The LimboAI logo
  is CC BY 4.0, © Aleksandra Snitsaruk. Their licences are in their `addons/` folders.

## License

GPL-3.0-or-later, except the third-party parts above, which keep their own licences. You're free to
use, change and share it. If you distribute a modified version, it must also be open source under the
GPL. See [LICENSE](LICENSE).
