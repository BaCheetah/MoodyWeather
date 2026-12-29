# MoodyWeather on the Steam Workshop

Prepared 2026-12-28, **public since 2026-12-29 with 1.2.1**: [item 3865950281](https://steamcommunity.com/sharedfiles/filedetails/?id=3865950281). How the game treats Workshop mods, the uploader and its traps: MoodyLUT
[docs/FINDINGS.md](https://github.com/BaCheetah/MoodyLUT/blob/main/docs/FINDINGS.md) §32 and its `docs/WORKSHOP.md`
(tested there with two items; nothing in it is special to MoodyLUT).

## Upload folder
`python -I pages/workshop.py MoodyWeather` in MoodySuite writes `dist/workshop/` (git-ignored) from `dist/MoodyWeather-<VERSION>.zip`:

| Folder | Content |
|---|---|
| `MoodyWeather/mod/` | manifest + pak of the release zip, byte for byte |
| `MoodyWeather/cover.jpg`, `description.txt` | square cover, page text (from the same source as the Nexus page) |
| `pictures/` | seven pictures without the HDR gain map for the gallery |

Tags: *Visuals and Graphics*, *Gameplay*. Several pictures show MoodyClouds and MoodyRain too. Steam has no captions, so the text says it.

## Upload
From MoodySuite, Steam running, game closed; each step shows a preview first:
1. `moody steam create MoodyWeather`: new item with files, cover, text, tags and the seven pictures, hidden.
2. `moody steam publish MoodyWeather`: hidden to public.
3. Put the link into `page` of the item in `pages/workshop.py` and into the family links of the other pages, build again.

By hand it works too, with `<KCD2Mod>\Tools\SteamWorkshopUploader\SteamWorkshopUploader.exe` (traps: MoodyLUT `docs/WORKSHOP.md`).

## Tests
Not run for this mod. The files online have the size of the release zip's; that a Workshop copy of a Lua mod loads was tested with MoodyLUT.
Game closed between the steps. Save `Mods\mod_order.txt` and the folder `Mods\moodyweather` first.

| # | Setup | Expected | Result |
|---|---|---|---|
| T1 | subscribed, item hidden | files in `steamapps/workshop/content/1771300/<item>/`, same SHA-256 as in the release zip | |
| T2 | `Mods\moodyweather` moved away, its line still in `mod_order.txt`; load a save | `kcd.log` names the Workshop folder, `[MoodyWeather] loaded`, `mw_status` answers, one weather change by `mw_next` | |
| T3 | a save made with the Nexus version, loaded with the Workshop version | the weather plan goes on (`mw_status` before and after) | |
| T4 | unsubscribe, put everything back | Workshop folder gone, `mod_order.txt` and `Mods\moodyweather` as saved | |

`mod_order.txt` itself needs no test again, it was tested with MoodyLUT.
