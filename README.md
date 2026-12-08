# RegenShow

A small World of Warcraft addon that shows how fast your **health** and **mana** are regenerating right now, as raw points or as a percent of your max. It sits in a small frame with icons that you can drag anywhere on screen.

Built for **WoW Forever** (interface 16001, `RegenShow_Forever.toc`); the plain `RegenShow.toc` also lists Classic Era (11509).

## Install

Copy the `RegenShow` folder into `World of Warcraft/_forever_/Interface/AddOns/` and restart the game. If it still shows as incompatible, run `/run print(select(4, GetBuildInfo()))` in game and put that number on the `## Interface:` line of `RegenShow_Forever.toc`.

## Use

- **Left-drag** to move it.
- **Shift + mouse wheel** to resize it.
- **Right-click** to switch between raw and percent.
- Shows `full` when that resource is already at max.

| Command | What it does |
|---|---|
| `/regen lock` / `unlock` | Lock or unlock the frame (no dragging or resizing while locked) |
| `/regen raw` / `percent` | Show points per second or % of max per second |
| `/regen per 1\|2\|5` | Rate per second, per 2s regen tick, or per 5s (like "mp5") |
| `/regen scale 0.3-4` | Overall size |
| `/regen icon 8-64` | Icon size in pixels |
| `/regen window 2-60` | How many seconds to average over (default 10) |
| `/regen hp` / `mp` | Turn the health or mana row on or off |
| `/regen bg` | Turn the background on or off |
| `/regen show` / `hide` | Show or hide the display |
| `/regen reset` | Restore default position and settings |

## How it works

It reads your health and mana every 0.1s, adds up every increase over the last few seconds (the window), and divides by that time. Damage and mana spending are ignored, but heals and potions you receive also count as regen while they are inside the window.
