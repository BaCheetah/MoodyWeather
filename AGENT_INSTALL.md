# Moody mods: install guide for AI assistants

This file is written for an AI assistant (agent) that installs, updates or removes the Moody mods for
*Kingdom Come: Deliverance II* (KCD2) on a user's Windows PC. The same file sits in the repos of MoodyRain,
MoodyClouds, MoodyWeather, MoodyLUT and MoodyLight and covers all five mods.

If you are a person: you do not need this file. Each mod's zip has a README.txt with the same steps for you.

## The mods

| Mod | What it does | Type | Nexus page |
|-----|--------------|------|------------|
| MoodyRain | procedural rain drops | engine pak | https://www.nexusmods.com/kingdomcomedeliverance2/mods/4064 |
| MoodyClouds | volumetric clouds | engine pak | https://www.nexusmods.com/kingdomcomedeliverance2/mods/4106 |
| MoodyWeather | weather director (changes, drizzle) | `Mods` folder mod | https://www.nexusmods.com/kingdomcomedeliverance2/mods/4108 |
| MoodyLUT | calm colours, deep nights on HDR displays | `Mods` folder mod | https://www.nexusmods.com/kingdomcomedeliverance2/mods/4188 |
| MoodyLight | light in dark rooms, no daylight through walls | both in one zip | linked at the top of https://github.com/BaCheetah/MoodyLight (no link there: not released yet) |

All five work on their own and together. With MoodyWeather, use MoodyRain 1.2.0 or newer: it draws the
drizzle as fine rain, and its rain slant follows the weather.
Source code: https://github.com/BaCheetah/MoodyRain, https://github.com/BaCheetah/MoodyClouds,
https://github.com/BaCheetah/MoodyWeather, https://github.com/BaCheetah/MoodyLUT,
https://github.com/BaCheetah/MoodyLight.

## Rules

1. **Only the zips the user downloaded from Nexus.** Never download a Moody mod from anywhere else and never
   build one from source for the user. If there is no zip, ask the user to download it from the Nexus page
   above (Nexus needs the user's own login) and tell you where it is, usually the Downloads folder.
2. **Check the zip before extracting** (see "Zip contents"). If it holds anything else, especially `.exe`,
   `.bat`, `.cmd`, `.ps1`, `.dll` or other scripts, stop and tell the user. Never run a file from a zip.
3. **The zip's README.txt wins.** If it says something different from this file (a newer version), follow
   the README.txt and tell the user. **One exception:** the README.txt of older zips (MoodyWeather and
   MoodyLUT, both up to 1.2.0) says to create `Mods\mod_order.txt` if it does not exist. Never do that, see
   "The file mod_order.txt".
4. **The game must be closed.** KCD2 locks its paks while it runs. If `KingdomCome.exe` is running, ask the
   user to quit the game first.
5. **Touch only these files**: the mod's own files listed below, `Data\pak.cfg` and `Mods\mod_order.txt`.
   Never change `user.cfg`, `system.cfg`, graphics settings, Windows display settings, saves, other mods'
   files or launch options. The Moody mods need no `-devmode` and no helper mods.
6. **Back up before editing.** Copy `Data\pak.cfg` (and `Mods\mod_order.txt`, if it exists) next to the
   zip before the first change, for example `pak.cfg.backup` in the Downloads folder. Do not leave backups
   in the game folder.
7. **Keep the file format.** `pak.cfg` and `mod_order.txt` are plain text with Windows line endings (CRLF).
   Keep the existing encoding and line endings, do not add a byte order mark, change only the lines named
   here. (In Windows PowerShell 5.1 `Out-File` and `>` write UTF-16; do not use them for these files.)
8. **Ask before removing anything that is not a Moody file**, for example another mod that conflicts.
9. **No admin rights on your own.** If writing to the game folder fails with "access denied", tell the user
   instead of elevating.

## Find the game folder

The game folder contains `Bin`, `Data`, `Engine` and usually `Mods`; the game runs from
`Bin\Win64MasterMasterSteamPGO\KingdomCome.exe` (Steam) or a similar `Bin\Win64...` folder.

- **Steam** (app id 1771300): read `C:\Program Files (x86)\Steam\steamapps\libraryfolders.vdf`. The library
  that lists `1771300` holds the game in `<library>\steamapps\common\KingdomComeDeliverance2`.
- **Other stores**: ask the user, or look for the folder above on their drives.

Confirm the folder with the user if you are not sure. Below, paths are relative to the game folder.

## Zip contents

Nexus renames downloads (for example `MoodyRain-4064-1-1-0-1733300000.zip`); the name starts with the mod
name. A zip holds exactly these files, with these paths:

| Mod | Files in the zip |
|-----|------------------|
| MoodyRain | `Engine/MoodyRain.pak`, `Engine/MoodyRain_README.txt`, `Engine/MoodyRain_CHANGELOG.md` |
| MoodyClouds | `Engine/MoodyClouds.pak`, `Engine/MoodyClouds_README.txt`, `Engine/MoodyClouds_CHANGELOG.md` |
| MoodyWeather | `Mods/moodyweather/mod.manifest`, `Mods/moodyweather/Data/moodyweather.pak`, `Mods/moodyweather/README.txt`, `Mods/moodyweather/CHANGELOG.md` |
| MoodyLUT | `Mods/moodylut/mod.manifest`, `Mods/moodylut/Data/moodylut.pak`, `Mods/moodylut/README.txt`, `Mods/moodylut/CHANGELOG.md` |
| MoodyLight | `Engine/MoodyLight.pak`, `Mods/moodylight/mod.manifest`, `Mods/moodylight/Data/moodylight.pak`, `Mods/moodylight/README.txt`, `Mods/moodylight/CHANGELOG.md` |

**Some mods have more than one main file on Nexus** (for example MoodyLUT and MoodyLUT Green). They hold the
same paths, so only one of them can be installed. If the user has several zips of one mod, ask which one they
want.

Extract the zip into the game folder, keeping these paths and overwriting older versions of the same files.
Nothing goes into the game folder itself. If there is no `Mods` folder yet, extracting creates it.

## Engine paks: MoodyRain, MoodyClouds, MoodyLight

They override engine files, so Vortex and the in-game mod list cannot load them. Each needs one line in
`Data\pak.cfg`.

1. Extract the zip (see above).
2. In `Data\pak.cfg`, find the line `engine\shadersbin.pak`. Add `engine\MoodyRain.pak`,
   `engine\MoodyClouds.pak` or `engine\MoodyLight.pak` on its own line below it: directly after
   `engine\shadersbin.pak` and any `engine\...` lines that follow it, before the next empty line. Lines
   starting with `-` are comments. If the line is already there, do not add it twice; if it is there but
   commented out (starts with `-`), remove the comment prefix.
3. The line must come after `engine\shadersbin.pak`, otherwise the vanilla shader wins.
4. **MoodyLight has a second half** in the `Mods` folder: do the steps of the next section for it too.

Example of the block with all three:

```
!engine\shaders.pak
engine\shadersbin.pak
engine\MoodyRain.pak
engine\MoodyClouds.pak
engine\MoodyLight.pak
```

### Updating MoodyRain from 1.0.x

The `pak.cfg` line stays; extracting the new zip overwrites `Engine\MoodyRain.pak`. Older versions put
files into the game folder itself. List the ones that exist and delete them after the user agrees:

- `MoodyRain_README.txt`, `MoodyRain_CHANGELOG.md` (from 1.0.2)
- `README.txt`, `CHANGELOG.md`, but only if their first line starts with "MoodyRain" (from 1.0.0 / 1.0.1)
- `Install MoodyRain.bat`, `Uninstall MoodyRain.bat`, `Data\pak.cfg.moodyrain_backup` (from 1.0.0 / 1.0.1)

## `Mods` folder mods: MoodyWeather, MoodyLUT, MoodyLight

1. Extract the zip (see above). Everything lands in `Mods\moodyweather\`, `Mods\moodylut\` or
   `Mods\moodylight\`.
2. **Only if `Mods\mod_order.txt` exists**: add the mod's line at the end, unless it is already there. Keep all
   other lines as they are. The lines are `moodyweather`, `moodylut` and `moodylight`.

### The file mod_order.txt

- **If the file does not exist, do not create it.** With the file the game loads only the mods listed in it
  (Steam Workshop mods too), without it every mod. Creating it with one line switches off all other mods.
- Older versions of the Moody install steps said to create it. If the file lists only Moody mods but `Mods\`
  holds other mods too, or the user says that other mods stopped working, this may be the reason. Tell the
  user, and delete the file after they agree (backup first).
- Never leave the file behind empty: then no mod loads. If the last line goes, delete the file.

## Conflicts

Look for these before you install. If you find one, ask the user which mod to keep.

- **MoodyClouds and Bohemian Skies** (`engine\shaders_bohemianskies.pak` or similar in `pak.cfg`) replace the
  same cloud shader; only one can run. To turn Bohemian Skies off, put `- ` in front of its line (a comment)
  instead of deleting it, so the user can switch back.
- **MoodyClouds** also conflicts with other mods that replace `Clouds.cfx` or
  `EngineAssets\Textures\noise3d.dds`.
- **MoodyRain** conflicts with other mods that replace the rain shader or `PostEffectsGame`
  (for example "Better Rain").
- **MoodyLight** conflicts with other mods that replace `Total_Illumination.cfx` or `HDRPostProcess.cfx`.
  Mods that set bounced light values (for example "Enhanced Global Illumination") can stay: MoodyLight leaves
  a value alone that is already set. Tell the user that this mix is untested.
- **MoodyWeather** conflicts with other mods that run the weather (switch or hold weather profiles, set the
  rain intensity override or the rain wind). Mods that only change how weather looks (rain, cloud, sky
  shaders) are fine.
- **MoodyLUT** conflicts with other colour mods that replace the game's weather colour charts
  (`Textures/colorcharts/lut_01_cch.dds`, `lut_02_cch.dds`, `lut_03_cch.dds`) or set its HDR tone curve.

## Check the install

- `Data\pak.cfg` has the `engine\Moody...` line(s) right after the `engine\shadersbin.pak` block, each once.
- The mod files are where the "Zip contents" table says.
- If `Mods\mod_order.txt` exists, it has the line of every installed Moody mod from the `Mods` folder, each once,
  and all lines it had before.
- After the user starts the game, `kcd.log` in the game folder contains a line starting with
  `[MoodyWeather] loaded:`, `[MoodyLUT] loaded:` or `[MoodyLight] loaded:`. No such line: the game did not load
  the mod, look at `mod_order.txt` first.
- MoodyWeather: the first weather change comes within 0.5-2 game hours after loading a save.
- MoodyLUT: the deep nights need HDR, switched on in Windows and in the game. On SDR it changes the colours only.
  Tell the user, do not change these settings yourself.
- MoodyRain, MoodyClouds and the engine half of MoodyLight write no log line. The first start after installing
  them compiles the new shaders once (a short hitch at most). The user sees them in game.

## Uninstall

- **MoodyRain / MoodyClouds**: remove the line `engine\MoodyRain.pak` / `engine\MoodyClouds.pak` from
  `Data\pak.cfg` and delete `Engine\<Mod>.pak`, `Engine\<Mod>_README.txt` and `Engine\<Mod>_CHANGELOG.md`.
  If Bohemian Skies was commented out for MoodyClouds, ask the user whether to turn it back on.
- **MoodyWeather / MoodyLUT**: delete the folder `Mods\moodyweather` / `Mods\moodylut` and, if
  `Mods\mod_order.txt` exists, remove the mod's line there (see "The file mod_order.txt").
- **MoodyLight**: both: remove the line `engine\MoodyLight.pak` from `Data\pak.cfg` and delete
  `Engine\MoodyLight.pak`; delete the folder `Mods\moodylight` and, if `Mods\mod_order.txt` exists, remove the
  line `moodylight` there.

All five change no settings and are safe to remove mid-playthrough. MoodyWeather and MoodyLUT keep a few numbers
in the save, which the game ignores without them. Uninstalling restores vanilla; the game rebuilds its own
shaders on the next start.

## After a game update

Steam may restore `Data\pak.cfg`. If the `engine\Moody...` lines are gone, add them again as above.
If a game patch changes a shader a Moody mod patches, that mod may stop working or look off until it is
updated; uninstalling always restores vanilla.

## Report to the user

Tell the user what you did: which zips, which files you added or deleted, the lines you changed in
`pak.cfg` / `mod_order.txt`, where the backups are, and any conflict you found and how it was decided.

## Good to know

- MoodyWeather, MoodyLUT and MoodyLight have optional console commands (open the console with `~`, then
  `mw_status`, `ml` or `mi_status`); their README.txt lists them.
