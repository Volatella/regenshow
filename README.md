# RegenShow

A small World of Warcraft addon that shows how fast your **health** and **mana** are regenerating right now, as a percent of your max (the default) or as raw points. It sits in a small frame with icons that you can drag anywhere on screen.

Built for **WoW Forever** (interface 16001, `RegenShow_Forever.toc`); the plain `RegenShow.toc` also lists Classic Era (11509).

## Install

Copy the `RegenShow` folder into `World of Warcraft/_forever_/Interface/AddOns/` and restart the game. If it still shows as incompatible, run `/run print(select(4, GetBuildInfo()))` in game and put that number on the `## Interface:` line of `RegenShow_Forever.toc`.

## Use

- **Left-drag** to move it.
- **Shift + mouse wheel** to resize it.
- **Right-click** to switch between percent and raw.
- Shows `full` when that resource is already at max.

| Command | What it does |
|---|---|
| `/regen lock` / `unlock` | Lock or unlock the frame (no dragging or resizing while locked) |
| `/regen percent` / `raw` | Show % of max per second (default) or points per second |
| `/regen per 1\|2\|5` | Rate per second, per 2s regen tick, or per 5s (like "mp5") |
| `/regen scale 0.3-4` | Overall size |
| `/regen icon 8-64` | Icon size in pixels |
| `/regen window 2-60` | How many seconds of ticks to look at (default 6) |
| `/regen hp` / `mp` | Turn the health or mana row on or off |
| `/regen bg` | Turn the background on or off |
| `/regen boost` | Turn the gold highlight for boosted regen on or off |
| `/regen show` / `hide` | Show or hide the display |
| `/regen reset` | Restore default position and settings |
| `/regen debug` | Print which health/mana values the game lets the addon read |

## How it works

It reads your health and mana every 0.1s and records every increase. The rate is the gain per regen tick divided by the time between ticks, over the last few seconds, so it settles on a steady number instead of wobbling. Because it measures what you actually gain, every regen effect is included automatically: Spirit, Spirit Tap (including its regen while casting), talents, buffs, food and drink. Damage and mana spent are ignored. Heals and potions you receive also count while they are inside the window.

When regen stops (for example the five-second rule after a cast), the number fades to 0, and it comes back at the next tick.

**Gold text** means regen is at least 35% above your normal rate over roughly the last minute. That is usually a proc like Spirit Tap after a kill. Turn it off with `/regen boost`.

On WoW Forever the game hides exact health and mana numbers from addons. RegenShow then tries, in order: the game's health/mana percent functions; an invisible off-screen bar that the hidden value is fed into, reading how full it is; and for mana, the game's own mana regen stat (`GetManaRegen`, using the casting rate for 5 seconds after a cast). In combat Forever hides even more. Then:

- **Health** shows `combat`. Health doesn't regenerate in combat anyway.
- **Mana** shows the last regen value read out of combat, in grey with a `*`. It still switches to the casting rate for 5 seconds after each cast. In raw mode (`/regen raw`) it shows the live hidden number instead, which the game formats itself.

If a row still shows `?`, run `/regen debug` (in and out of combat) and share the output.
