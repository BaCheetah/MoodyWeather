MoodyWeather - weather that feels alive, for Kingdom Come: Deliverance II
Nexus:  https://www.nexusmods.com/kingdomcomedeliverance2/mods/4108
Source: https://github.com/BaCheetah/MoodyWeather

Best together with its sister mods MoodyRain 1.2.0 or newer (rain drops; draws MoodyWeather's
drizzle as fine, sparse rain, and its rain slant follows the weather) and MoodyClouds
(volumetric clouds):
MoodyRain:   https://www.nexusmods.com/kingdomcomedeliverance2/mods/4064
MoodyClouds: https://www.nexusmods.com/kingdomcomedeliverance2/mods/4106
All three work on their own.

INSTALL
  1. Extract this zip into your KCD2 game folder (the folder that contains Bin, Data and Mods),
     e.g. ...\steamapps\common\KingdomComeDeliverance2
     -> everything lands in Mods\moodyweather\ (mod.manifest, Data\moodyweather.pak, this README.txt
        and CHANGELOG.md). Nothing is added to the game folder itself.
  2. Open Mods\mod_order.txt with Notepad (create it if it does not exist) and add this line:
         moodyweather
  3. Start the game and load a save. The first weather change comes within 0.5-2 game hours.
     A save made with MoodyWeather keeps the weather plan and continues it.

UNINSTALL
  Delete the folder Mods\moodyweather (that removes every file of the mod) and remove its line
  from Mods\mod_order.txt.
  MoodyWeather changes no settings: vanilla weather simply takes over again at its next change.
  The few numbers it keeps in your saves (its weather plan) are ignored by the game.
  Safe to add or remove in the middle of a playthrough.

CONSOLE (optional, open with ~)
  mw_status                 what the director is doing (weather, situation, next change, drizzle,
                            rain slant)
  mw_set <profile> [hours]  blend to a weather profile now (mw_set alone lists the profiles)
  mw_next                   change to the next weather now
  mw_regime <id>            set the weather situation: high, warm, cold, rear, inversion
  mw_lock [0|1]             hold the current weather
  mw_drizzle [on|off|now]   switch drizzle on or off, or start one now on a grey sky
  mw_off / mw_on            hand the weather back to vanilla / take it over again
  The settings are not saved: mw_off, mw_lock and mw_drizzle off last until you quit the game.
  Every decision is logged to kcd.log in the game folder with the tag [MoodyWeather].

NOTES
  - Quest weather always wins: in quest scenes and after cutscenes or fast travel the director
    waits and does not touch the weather.
  - The rain sound of drizzle is the game's own: at very low intensity it plays single big drops,
    there is no separate drizzle sound.
  - Do not combine with other mods that run the weather (switch or hold weather profiles, set the
    rain intensity override or the rain wind strength): only one director can hold the weather.
  - Works with mods that only change how weather looks (rain, cloud and sky shaders).
  - Developed and tested with "KCD2 - Native DLSS Frame Generation" by chronicallybored
    (recommended for FPS headroom):
    https://www.nexusmods.com/kingdomcomedeliverance2/mods/3942
