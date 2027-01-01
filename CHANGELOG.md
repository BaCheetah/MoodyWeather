# Changelog

## 1.2.2
- **Your save remembers the weather to come**: load it again and the same storm comes, at the same time. Until now every load rolled the weather anew, so a storm you had seen coming could be gone. A drizzle and a flash storm now go on after a load, too. A quest scene that runs differently can still change the plan, and saves made before 1.2.2 roll once more on their first load. For other weather after a load type `mw_next`.
- **Asleep or awake, the same weather**: changes are planned from the hour they were due, not from the moment the mod noticed them while the time wheel was turning.
- **Weather for a slowed clock**: mods that slow down time slow the weather down too, so in real time the same weather could last for days of play. `mw_pace auto` in the console makes it change as often as without such a mod, `mw_pace 1-15` sets the speed by hand. It is off unless you switch it on, and your saves remember it.
- **A very fast clock is no quest**: a mod that runs the game's clock more than 720 times as fast, for example while you sleep, looked like a quest's time jump, and the weather paused for some game hours. It now simply goes on. The game's own time wheel was never affected.
- **After a quest scene** the weather waits just as long in real time on a slowed clock as on the normal one.
- `mw_status` shows how fast the clock runs.

## 1.2.1
- **No more drizzle in sunshine**: the drizzle also fell in three of the game's cloudy weathers that let a lot of sun through by day. By day it now only falls under grey skies; in those three it keeps to the night.
- **Showers end before the sun comes out**: heavy showers could clear straight into a blue sky while it was still raining. They now run out under a dark, dry overcast first, as storms already did.
- **Weather changes on time**: the game let most changes wait, for up to a game hour, so the drizzle could start before the sky had turned grey. Changes now begin when they are planned, just as softly as before.
- **One more grey sky**: that overcast comes with the game but vanilla never picks it on its own. It is also part of the normal weather now, often with drizzle.

## 1.2.0
- **Wet Streets Shine**: puddles and wet paving mirror more of the sky, in the rain and while the ground dries. Dry ground looks as before. `mw_shine off` gives the game's look back.
- **Rain fix**: opening the map or the inventory during a drizzle could leave the rain stuck at a drizzle, even in a storm. The drizzle now waits while the menu is open and goes on afterwards.
- **Clouds in quest scenes**: when a quest took over during a weather change, the clouds could reshape at several times their normal speed for a while. They now keep the game's own pace.
- **Rain slant after loading**: loading an older save after a storm could keep the storm's slant for the rain there. The slant now starts from the game's own.
- **Other Lua mods**: after loading a save the mod could stop a timer of another mod. It no longer does, and it starts itself again if another mod stops its own.

## 1.1.1
- **Crash fix**: the game could crash with "PANIC: unprotected error during Lua-API call", mostly around the inventory, trading or the map. MoodyWeather's rain-over-the-menu feature listened to the game's menus, and the game calls such listeners from its render thread, next to all other Lua. That feature is removed: after closing a menu the rain builds up again over a few seconds, as in the vanilla game.

## 1.1.0
- **Rain Slant Follows the Weather**: the angle of the rain now follows the weather instead of the wind the game rolled at the last weather change: storms lean the rain more, overcast and fog let it fall steeper, and the angle changes smoothly with every weather blend. With MoodyRain the whole slant follows, without it the game's own tilt.
- **Links**: the readme points to the Nexus pages of MoodyRain, MoodyClouds and MoodyWeather, and credits [KCD2 - Native DLSS Frame Generation](https://www.nexusmods.com/kingdomcomedeliverance2/mods/3942) by chronicallybored, which the Moody mods are developed and tested with.
- **Install with an AI assistant**: [AGENT_INSTALL.md](AGENT_INSTALL.md) guides an AI assistant through installing, updating and removing MoodyRain, MoodyClouds and MoodyWeather from the Nexus zips; the readme gives the sentence to hand it.

## 1.0.0
First public release.
- **Weather That Develops**:
  - Replaces vanilla's independent random weather rolls with a chain over the game's own weather profiles: clear → fair → cloudy → overcast → showers → storm and back, mostly one step at a time, never from a clear sky straight into a storm.
  - Every change blends softly over one to two game hours; clouds drift in instead of popping.
  - Storms build up under a dark, windy sky before the rain starts and leave through a passing storm sky while the rain dies out.
  - Clouds follow a change at once: while the director runs the weather, the game's local cloud map takes on the current weather everywhere. This also removes the ribbed cloud "walls" with stepped tops that the map can leave near the horizon, most of all in time-lapses. Quests and `mw_off` get the game's own behaviour back.
- **Weather Situations**:
  - A hidden large-scale weather situation steers the chain for half a day to two days, like the pressure systems of central Europe: a fair **high**, a slow **warm front** that thickens into steady rain, a short stormy **cold front**, a showery **rear side** that clears up, and calm **grey fog days** (inversion) where the morning fog does not burn off.
- **Daily Rhythm**:
  - Fog on clear, calm nights that burns off in the morning; afternoon thunderstorms; quieter nights and evenings that clear up.
  - Rare afternoon flash storms: a short squall out of a fair sky.
- **Drizzle on Grey Days**:
  - Light rain under grey skies that have no rain of their own, mostly in warm fronts and on the rear side. It ramps in and out softly and never overlaps the game's own rain, and stops as soon as a quest scene holds the time longer than a dialogue.
  - [MoodyRain](https://github.com/BaCheetah/MoodyRain) 1.1.0 or newer draws it as fine, sparse rain.
- **Sister Mods**: best together with [MoodyRain](https://github.com/BaCheetah/MoodyRain) 1.1.0+ and [MoodyClouds](https://github.com/BaCheetah/MoodyClouds); all three work on their own.
- **Quest Weather Wins**:
  - The director backs off in quest scenes, cutscenes and fast travel and never touches weather a quest has set (including the quest's own rain). If the game refuses a weather change, the director tries again half a game hour later.
- **Picks Up Where It Left Off**:
  - A save holds the director's weather plan (weather, weather situation, next change) as a few numbers, so loading it continues the same weather. A save made during a weather change finishes that change after loading. Saves made without MoodyWeather start with a fresh weather situation.
- **Rain Through the Menus**:
  - Rain, drizzle and their sound are back at once after the map, inventory or journal (the game clears the rain while the menu is open).
- **Clean & Light**:
  - No `-devmode`, no helper mods, no graphics or quality settings touched. It checks the weather every few real seconds, works in game hours, and holds its weather by re-applying it once per game hour.
  - Clouds are rebuilt to match the weather only while you are indoors, where the jump cannot be seen.
- **Console Commands**: `mw_status`, `mw_set`, `mw_next`, `mw_regime`, `mw_lock`, `mw_drizzle`, `mw_off`, `mw_on`.
- **Tidy Install**: everything, readme and changelog included, sits in `Mods\moodyweather\`; deleting that folder removes every file.
