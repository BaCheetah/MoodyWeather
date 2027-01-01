MoodyWeather
============
Vanilla rolls dice. This weather has a plan.


INSTALL
-------
  1. Extract the zip into your game folder, the one that contains Bin, Data and Mods.
     Everything lands in Mods\moodyweather.
  2. Only if you have a file mod_order.txt in the folder Mods: open it in Notepad, add this
     line and save. No such file? Skip this step and do not create one, or the game stops
     loading your other mods.

         moodyweather

  3. Start the game and load a save. The first weather change comes within 0.5 to 2 game
     hours.
  Not sure it runs? Open the console with ~ and type mw_status. Other mods gone since you
  installed this one? An older version of this page told you to create mod_order.txt. The
  game then loads only the mods listed in it. If you have the file only because of that,
  delete it.

GOOD TO KNOW
------------
  - Only one mod can run the weather. Does not work together with mods that switch or hold
    weather, set the rain strength or the rain wind.
  - Give it a moment. The first change comes within 0.5 to 2 game hours, not the second you
    load.
  - Drizzle has no sound of its own. The game plays single big drops at that strength; a
    script mod cannot change that.
  - Nothing to fear for your settings or saves. No graphics option is touched, and you can
    add or remove it at any time.
  - Works with mods that change how weather looks (rain, clouds, sky) and with regular Mods
    folder mods. Playing with a mod that slows down time? The weather follows the game's
    clock, so it slows down too: in real time one weather can last for hours. Type mw_pace
    auto once in the console and it changes as often as usual.

UNINSTALL
---------
  Delete the folder Mods\moodyweather and, if you have a mod_order.txt, its line in there
  (nothing left in the file? Delete it). Vanilla weather takes over at its next change. The
  few numbers MoodyWeather keeps in your saves are ignored by the game.

UPDATE
------
  - Updating: extract the new zip over the old one, nothing else to do.

CONSOLE (optional, open it with ~)
----------------------------------
  mw_status                                  what the weather is doing and what comes next
  mw_next                                    change to the next weather now
  mw_set <profile> [hours]                   blend to a weather; mw_set alone lists them
  mw_regime <high|warm|cold|rear|inversion>  set the large-scale weather situation
  mw_lock [0|1]                              hold the current weather
  mw_drizzle [on|off|now]                    drizzle on, off, or right now under a grey sky
  mw_shine [on|off]                          wet streets that mirror the sky, or the game's
                                             own look
  mw_pace [auto|off|1-15]                    faster weather for mods that slow down time;
                                             auto = as often as without such a mod
  mw_off / mw_on                             hand the weather back to vanilla / take it over
                                             again
  mw_pace is kept in your saves, the other switches last until you quit the game. Every
  decision is logged to kcd.log with the tag [MoodyWeather].

LINKS
-----
  MoodyWeather  https://www.nexusmods.com/kingdomcomedeliverance2/mods/4108
  Source        https://github.com/BaCheetah/MoodyWeather
  MoodyRain     https://www.nexusmods.com/kingdomcomedeliverance2/mods/4064
  MoodyClouds   https://www.nexusmods.com/kingdomcomedeliverance2/mods/4106
  MoodyLUT      https://www.nexusmods.com/kingdomcomedeliverance2/mods/4188
  MoodyLight    https://www.nexusmods.com/kingdomcomedeliverance2/mods/4319
