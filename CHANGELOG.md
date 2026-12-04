# Changelog

## Unreleased
- **Weather kept in the save**: a save now holds the director's weather plan (weather, weather situation, next change), so loading it continues the same weather instead of starting over with a fresh situation. Saves made during a weather change finish that change after loading. Older saves start as before.
- Rain and its sound are back at once after the map, inventory or journal instead of rebuilding over several seconds (the game clears the rain while the menu is open).
- A drizzle running while the menu is open no longer gets stuck after it.
- Clouds follow a weather change at once: while the director runs the weather, the game's local cloud map takes on the current weather everywhere. This also removes the ribbed cloud "walls" with stepped tops that the map could leave near the horizon, most of all in time-lapses. Quests and `mw_off` get the game's own behaviour back. (The cloud map speed boost during blends stays as a fallback.)
- Drizzle stops as soon as a quest scene holds the time longer than a dialogue.
- If the game refuses a weather change, the director tries again half a game hour later instead of every few seconds.

## 1.0.0
First public release.
- **Weather That Develops**:
  - Replaces vanilla's independent random weather rolls with a chain over the game's own weather profiles: clear → fair → cloudy → overcast → showers → storm and back, mostly one step at a time, never from a clear sky straight into a storm.
  - Every change blends softly over one to two game hours; clouds drift in instead of popping.
  - Storms build up under a dark, windy sky before the rain starts and leave through a passing storm sky while the rain dies out.
- **Weather Situations**:
  - A hidden large-scale weather situation steers the chain for half a day to two days, like the pressure systems of central Europe: a fair **high**, a slow **warm front** that thickens into steady rain, a short stormy **cold front**, a showery **rear side** that clears up, and calm **grey fog days** (inversion) where the morning fog does not burn off.
- **Daily Rhythm**:
  - Fog on clear, calm nights that burns off in the morning; afternoon thunderstorms; quieter nights and evenings that clear up.
  - Rare afternoon flash storms: a short squall out of a fair sky.
- **Drizzle on Grey Days**:
  - Light rain under grey skies that have no rain of their own, mostly in warm fronts and on the rear side. It ramps in and out softly and never overlaps the game's own rain.
  - [MoodyRain](https://github.com/BaCheetah/MoodyRain) 1.1.0 or newer draws it as fine, sparse rain.
- **Sister Mods**: best together with [MoodyRain](https://github.com/BaCheetah/MoodyRain) 1.1.0+ and [MoodyClouds](https://github.com/BaCheetah/MoodyClouds); all three work on their own.
- **Quest Weather Wins**:
  - The director backs off in quest scenes, cutscenes and fast travel and never touches weather a quest has set (including the quest's own rain).
- **Clean & Light**:
  - No `-devmode`, no helper mods, no graphics or quality settings touched, no save data. It checks the weather every few real seconds, works in game hours, and holds its weather by re-applying it once per game hour.
  - Clouds are rebuilt to match the weather only while you are indoors, where the jump cannot be seen.
- **Console Commands**: `mw_status`, `mw_set`, `mw_next`, `mw_regime`, `mw_lock`, `mw_drizzle`, `mw_off`, `mw_on`.
