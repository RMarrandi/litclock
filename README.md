# Literary Clock for Kobo (KFMon edition)

Turn an old Kobo eReader into a **literary clock**: every minute the eInk screen shows a real
book quote that mentions the current time, with the time phrase highlighted.

It runs **on-board** — no SD card, no SSH, no boot hooks. You tap an icon on the home screen and
[KFMon](https://github.com/NiLuJe/kfmon) launches the clock; one press of the power button reboots
cleanly back to the normal Kobo UI.

> Inspired by [colechang/Literary-Clock](https://github.com/colechang/Literary-Clock) (the SD-card /
> SSH ancestor of this project). This edition trades that setup for a single tappable icon and adds
> automatic per-model screen-size handling.

---

## Requirements

This repository is an **overlay** — it contains only the literary-clock files. It expects a Kobo
that already has a recent **One-Click Package** installed, specifically a build that bundles
**KFMon** and **KOReader**, e.g. `OCP-Plato-0.9.45_KOReader-v2026.03`. From that install the clock
uses, at runtime:

- `/.adds/koreader/fbink` — NiLuJe's [FBInk](https://github.com/NiLuJe/FBInk), to write the eInk framebuffer
- `/.adds/koreader/fonts/noto/NotoSerif-*.ttf` — the display fonts
- the **KFMon** daemon — to launch the clock when you tap its icon

If you don't have it yet, grep the MobileRead "Kobo / One-Click Packages" thread for the current
OCP and install that first. Then drop this overlay on top.

---

## Install

1. Download the **release zip** (`litclock-kobo.zip`) from the
   [Releases](../../releases) page — *not* the green "Code → Download ZIP" button, which wraps
   everything in an extra folder.
2. Connect the Kobo over USB and let it mount as a drive.
3. Unzip the release **into the root of the Kobo drive**. It merges these into your existing install:

   ```
   litclock.png                       -> /mnt/onboard/litclock.png
   .adds/litclock/*                   -> /mnt/onboard/.adds/litclock/
   .adds/kfmon/config/litclock.ini    -> /mnt/onboard/.adds/kfmon/config/
   ```
4. **Safely Eject**, then **reboot** the Kobo (so KFMon registers the new icon and Nickel imports it).
5. Open the **litclock** icon from your home screen / library. The clock takes over the screen.

> **Line endings matter.** The scripts are POSIX `sh` and the CSVs are parsed field-by-field; a
> stray `\r` from a CRLF save breaks them. The repo's `.gitattributes` forces LF on checkout, and
> `litclock.sh` self-re-execs a CR-free copy as a safety net — but if you hand-edit a file on
> Windows, keep it LF.

---

## Repository layout

| Path (in repo = on device) | What it is |
|----------------------------|------------|
| `litclock.png` | KFMon trigger icon (`/mnt/onboard/litclock.png`) |
| `.adds/litclock/litclock.sh` | Main clock loop (launched by KFMon) |
| `.adds/litclock/litclock-smoke.sh` | Stage-0 test: KFMon → sh → fbink → log (no takeover) |
| `.adds/litclock/quotes.csv` | Time-tagged literary quotes |
| `.adds/litclock/litclock.conf` | User settings (city / weather / NTP) |
| `.adds/litclock/screensizes.csv` | Model → screen-size lookup table |
| `.adds/kfmon/config/litclock.ini` | KFMon watch definition |
| `package.sh` | Builds the release zip with the correct on-device root |

The runtime log is written to `/mnt/onboard/.adds/litclock/litclock.log` (a `set -x` trace plus
each FBInk return code) — the first place to look if something doesn't draw.

---

## How it launches (KFMon)

KFMon watches `litclock.png`. When tapped, it runs the `action` from
[`.adds/kfmon/config/litclock.ini`](.adds/kfmon/config/litclock.ini):

```ini
action=/mnt/onboard/.adds/litclock/litclock.sh
```

> **Critical:** KFMon `execvp()`s the **entire `action` string as a single command path** — it does
> **not** split it into command + arguments. So `action=` must be one executable path. A
> `/bin/sh /mnt/.../litclock.sh` form makes KFMon look for a binary whose name literally contains a
> space → `ENOENT` → the child exits with status 2 instantly. `litclock.sh` runs via its
> `#!/bin/sh` shebang instead (same as `koreader.sh`).

---

## Configuration

Edit `.adds/litclock/litclock.conf` (sourced by the script; keep it `KEY=value`, LF endings):

```sh
WEATHER_ENABLED=1   # 1 = show the wttr.in weather strip at the top, 0 = off
CITY=Tartu          # wttr.in location (city name, "lat,lon", or airport code)
NTP_ENABLED=1       # 1 = best-effort time sync over WiFi at startup, 0 = off
```

Missing file or missing keys → the built-in defaults above are used.

---

## Screen-size handling

Different Kobo models have different panels, and absolute pixel positions don't transfer between
them. At startup the script:

1. reads the **model number** from `/mnt/onboard/.kobo/version` (field 6, leading `0`/`-` stripped —
   the same id Plato uses, e.g. `…000330` → `330`),
2. looks it up in `screensizes.csv` to get the landscape `width|height`,
3. derives every margin, strip position and font size from that size (the constants reproduce the
   original Kobo Glo layout exactly at 1024×758 and scale from there).

If the model isn't listed, it falls back to FBInk's reported geometry, so it still runs.

**Add or fix a model:** find its number (it's logged as `model=… screen=…x…` in `litclock.log`, or
read field 6 of `.kobo/version`) and add a row to `screensizes.csv`:

```
# model|width|height|name   (landscape WxH)
371|1448|1072|Kobo Glo HD
```

---

## quotes.csv format

`|`-separated, five columns:

```
HH:MM|time phrase|full quote text|Book Title|Author Name
```

Example:

```
13:00|one o'clock|Czarina Catherine reported entering Galatz at one o'clock today.|Dracula|Bram Stoker
```

The time phrase is highlighted (bold) inside the quote. When several quotes share a minute, one is
picked at random. Quotes longer than the screen budget are truncated with an ellipsis so they
always fit. Quotes are based on [Jaap Meijers's dataset](https://github.com/JohannesNE/literature-clock).

---

## How it works

1. Best-effort NTP time sync if enabled and WiFi is up.
2. **Takeover:** stops `nickel` and the `hindenburg` watchdog (killing hindenburg is what prevents
   the ~1-minute watchdog reboot) and sets landscape rotation.
3. Resolves the screen size (model lookup, FBInk fallback) and a power-button exit watcher.
4. Splash, then every minute: match `HH:MM` in `quotes.csv`, render the quote (adaptive size +
   truncation to fit), draw the weather strip and attribution, and full-flash every 5 minutes to
   clear eInk ghosting.

---

## Exiting / returning to the normal Kobo UI

**Press the power button once.** A watcher reads the power key off the input layer and does a clean
`sync` + `reboot`; the device comes back to a normal, correctly-rotated Nickel.

> **Why a watcher and not "hold power"?** Once the clock stops Nickel, nothing else handles the
> power key, so a short press would do nothing and only a long hold would force a hardware
> power-off — an unclean shutdown that can corrupt the FAT userstore. The watcher turns a single
> short press into a clean reboot. (If `od` is missing on your device, the watcher logs a warning
> and you must reboot manually.)

> **Why not relaunch Nickel in place?** Doing so after the takeover left the framebuffer in
> landscape with the watchdog dead, producing box-glyph "tofu" and a crash that needed a hard
> reset. A clean reboot re-runs the correct boot init and avoids that.

---

## Warnings & gotchas

- **Avoid forcing a power-off** (long power hold) while the clock runs — use the single-press exit.
- **Use "Safely Eject"** before unplugging USB so FAT writes are flushed.
- The Kobo Glo has **no Home button** — only power (top) and frontlight. The clock owns the screen
  until you exit; that's expected for a dedicated clock.
- **Rotation is per-model.** The script forces landscape with `echo 0 > …/fb0/rotate`, tuned for the
  Glo. On other models the robust path is FBInk's `FBINK_FORCE_ROTA`; adjust if your panel comes up
  rotated. `screensizes.csv` values assume the script's landscape mode.

---

## Uninstall

Delete `litclock.png`, `.adds/litclock/`, and `.adds/kfmon/config/litclock.ini` from the Kobo, then
reboot. Nothing else is touched.

---

## Packaging (maintainers)

`./package.sh` builds `litclock-kobo.zip` whose internal root is the on-device overlay (so it
unzips straight onto `/mnt/onboard`). Attach that zip to a GitHub Release. On Windows without
`zip`, the equivalent is:

```powershell
Compress-Archive -Path litclock.png, .adds -DestinationPath litclock-kobo.zip -Force
```

---

## Credits

- **FBInk** & **KFMon** by [NiLuJe](https://github.com/NiLuJe) — eInk framebuffer writing and the icon-tap launcher.
- **KOReader** — the bundled FBInk binary and NotoSerif fonts this overlay relies on.
- **Quotes** based on Jaap Meijers's literature-clock dataset.
- **[colechang/Literary-Clock](https://github.com/colechang/Literary-Clock)** — the SSH/SD-card project that inspired this one.

## License

MIT — see [LICENSE](LICENSE). The quote dataset and the bundled third-party tools keep their own licenses.
