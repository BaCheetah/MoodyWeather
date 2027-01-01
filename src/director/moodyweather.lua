-- MoodyWeather: weather director for Kingdom Come: Deliverance II.
-- Replaces vanilla's independent random weather with a chain that develops
-- (clear -> fair -> cloudy -> overcast -> showers -> storm -> passing storm and back) with a daily rhythm
-- (night fog that burns off in the morning, afternoon storms that build up, rare flash storms),
-- blends every change softly and backs off whenever a quest holds the scene.
--
-- How it works (measured facts: docs/FINDINGS.md):
--   * EnvironmentModule.BlendTimeOfDay(profile, blendGameSeconds, false), no RebuildClouds:
--     soft change, clouds drift in (§1b). The cloud field is rebuilt later, once the player is
--     indoors and cannot see the jump (§10).
--   * Vanilla changes the profile when the profile's own hold timer runs out (§1e).
--     Re-applying our profile every game hour resets that timer and holds it (§1f).
--   * Quest scenes pause world time (Calendar.IsWorldTimePaused), cutscenes jump it (§1d).
--     Then we touch nothing and wait a while afterwards. Dialogues pause it too, but only for
--     seconds: a pause up to SHORT_PAUSE_S keeps our profile and schedule.
--   * Timers die when a save is loaded (§1d): re-armed on every OnGameplayStarted.
--   * The state (profile, situation, schedule) rides along in the save as game script globals (§23, SAVE):
--     a load continues the weather the director had at that save instead of starting from "unknown". So do the dice (§45):
--     the weather to come belongs to the save too, the same save loaded twice brings the same storm.
--
--   * Drizzle: light rain through the engine's rain override on grey profiles without rain (DRIZZLE).
--   * Never listen for UI elements (UIAction.RegisterElementListener): the listeners run on the render
--     thread and crashed the game's Lua (findings §28).
--
-- Console: mw_status, mw_set <profile> [blend_h], mw_next, mw_regime <id>, mw_lock [0|1], mw_off, mw_on,
--          mw_drizzle [on|off|now], mw_shine [on|off], mw_pace [auto|off|1-15].
-- Log tag in kcd.log: [MoodyWeather].

MoodyWeather = MoodyWeather or {}
local M = MoodyWeather

----------------------------------------------------------------------------------------------
-- Tuning (everything that shapes the weather lives here)
----------------------------------------------------------------------------------------------

-- Weather groups. `level`: 1 clear .. 6 storm, a change of 2+ levels blends longer.
-- `profiles`: vanilla profile name, weight, blend (vanilla BlendTime, game hours).
-- `hold`: how long the group stays, game hours (min, max).
-- `holdUntil`: instead of a duration, the group ends at a clock time (random between the two hours);
--   used for night fog: the burn-off starts at 04:30-05:00, so with the 1.5 h blend and the ~1 h
--   the fog trails it, the mist visibly thins around 06:00 and is gone around 07:00.
-- `regime`: the group is only chosen inside this weather situation (REGIMES).
local GROUPS = {
	{ id = "clear",    level = 1, hold = { 3, 6 },     profiles = { { "cloudless_sunny", 0.2, 1.5 }, { "cloudless_sunny_B", 0.4, 1.5 } } },
	{ id = "fair",     level = 2, hold = { 3, 7 },     profiles = { { "semicloudy_clear", 0.5, 1.5 }, { "semicloudy_clear_B", 0.6, 1.5 } } },
	{ id = "mist",     level = 2, hold = { 0.5, 1 },   holdUntil = { 4.5, 5 }, profiles = { { "foggy_drizzly_B", 0.85, 1.5 }, { "foggy_drizzly", 0.15, 1.5 } } },
	{ id = "cloudy",   level = 3, hold = { 2, 5 },     profiles = { { "cloudy_no_rain", 0.5, 1.5 }, { "cloudy_no_rain_B", 0.6, 1.5 }, { "cloudy_no_rain_C", 0.2, 1 } } },
	-- summer_overcast_B_no_rain: vanilla never picks it (priority 0); dark, closed and dry, the sky for our drizzle (findings §41)
	{ id = "overcast", level = 4, hold = { 2, 4 },     profiles = { { "summer_overcast", 0.2, 2 }, { "summer_overcast_B", 0.2, 2 }, { "summer_overcast_C", 0.1, 2 },
	                                                               { "summer_overcast_B_no_rain", 0.2, 1.5 } } },
	{ id = "showers",  level = 5, hold = { 1.5, 3.5 }, profiles = { { "cloudy_frequent_showers", 0.5, 1.5 }, { "cloudy_frequent_showers_B", 0.5, 1.5 } } },
	{ id = "brewing",  level = 5, hold = { 1, 2 },     profiles = { { "foggy_storm_no_rain", 1, 1 } } },
	{ id = "storm",    level = 6, hold = { 2, 4 },     profiles = { { "foggy_storm", 0.3, 1 }, { "foggy_storm_B", 0.2, 1 } } },
	-- a storm passing: the same dark, windy sky as `brewing`, but it only leads away from the storm.
	-- The rain trails the sky (findings §9), so it fades out under the dark sky on its own.
	{ id = "passing",  level = 5, hold = { 0.5, 1 },   profiles = { { "foggy_storm_no_rain", 1, 1 } } },
	-- showers clearing up: a dark, dry overcast in which the rain runs out before the sun comes. Straight from showers to fair
	-- it still rained at 0.27 under blue sky, with the sun on the ground (findings §41).
	{ id = "clearing", level = 4, hold = { 0.3, 0.8 }, profiles = { { "summer_overcast_B_no_rain", 1, 1.5 } } },
	-- a grey fog day (inversion): q_M48_foggy_no_rain has full day curves, fog 7, clouds 0.7, a dim sun
	-- (1500 at noon vs ~20000 overcast) and no rain; foggy_drizzly is the brighter, hazier variant.
	{ id = "fogday",   level = 3, hold = { 3, 6 },     regime = "inversion",
	  profiles = { { "q_M48_foggy_no_rain", 0.7, 2 }, { "foggy_drizzly", 0.3, 2 } } },
}

-- Transition weights between groups (Markov chain), before the time-of-day moods below.
-- Mostly one step, rarely two, never from clear straight into rain. Staying in a group picks
-- another variant. Storms mostly build up through `brewing` (dark sky and wind, no rain yet).
-- Rain never goes straight into clear, fair or cloudy: it runs out in `passing` or `clearing` first.
-- Check the long-run result with: python -I tools/weather_sim.py
-- `mist` is not in here: it only comes from the night fog roll (NIGHT_FOG below).
local NEXT = {
	clear    = { clear = 2, fair = 5, cloudy = 2, fogday = 1 },
	fair     = { clear = 3, fair = 2, cloudy = 5, overcast = 1, fogday = 1 },
	mist     = { clear = 2, fair = 5, cloudy = 3, fogday = 6 },
	cloudy   = { fair = 3, cloudy = 1.5, overcast = 3, showers = 1.2, brewing = 0.4, fogday = 2 },
	overcast = { cloudy = 3, overcast = 1, showers = 1.5, brewing = 2, fogday = 2 },
	showers  = { clearing = 4, overcast = 1, showers = 0.7, brewing = 0.7, storm = 0.7 },
	brewing  = { storm = 6, showers = 2, overcast = 1 },
	storm    = { passing = 12, clearing = 1, overcast = 1, showers = 2 },
	passing  = { fair = 0.5, cloudy = 3, overcast = 1.5, showers = 2 },
	clearing = { fair = 1.5, cloudy = 2.5 },
	fogday   = { fogday = 2, overcast = 2, cloudy = 1.5, fair = 0.5 },
}

-- Time-of-day moods: multipliers on the transition weights (by target group) and on the hold.
-- The window is taken at the hour a change happens. Windows wrap around midnight.
local MOODS = {
	{ name = "night",        from = 22, to = 1,  hold = 1.2, mult = { brewing = 0.4, storm = 0.5 } },
	{ name = "before dawn",  from = 1,  to = 5,  hold = 1,   mult = { clear = 1.5, brewing = 0.3, storm = 0.5 } },
	{ name = "morning",      from = 5,  to = 9,  hold = 1,   mult = { brewing = 0.3, storm = 0.5 } },
	{ name = "late morning", from = 9,  to = 12, hold = 1,   mult = { cloudy = 1.5, overcast = 1.3, brewing = 1.5 } },
	{ name = "afternoon",    from = 12, to = 18, hold = 0.8, mult = { clear = 0.5, cloudy = 1.3, overcast = 1.5, brewing = 5, storm = 2, showers = 1.3 } },
	{ name = "evening",      from = 18, to = 22, hold = 1,   mult = { clear = 1.5, fair = 1.2, brewing = 0.5, storm = 1.5 } },
}
local MAX_HOLD_H = 6            -- no hold (after the mood factor) is longer than this

-- Night fog: once per night, at a random clock time in `at`, the weather may turn to mist,
-- even in the middle of a hold (radiation fog forms on clear, calm nights). `chance` by the
-- current group; `unknown` = after a load, only if it is dry. Mist burns off at its holdUntil.
-- The roll comes early enough that the mist is fully in before its burn-off at holdUntil.
local NIGHT_FOG = { at = { 1, 3 }, chance = { clear = 0.75, fair = 0.5, cloudy = 0.2, unknown = 0.3 } }

-- Flash storm: a rare afternoon squall. When a change happens inside the window from one of the
-- `from` groups, with `chance` the director runs these steps instead of the chain:
-- { group, blend h, hold h (min, max) }. Afterwards the chain continues from the last step.
local FLASH = {
	window = { 13, 18 }, from = { fair = true, cloudy = true }, chance = 0.12,
	steps = { { "brewing", 0.5, { 0.4, 0.6 } }, { "storm", 0.75, { 1, 1.5 } }, { "passing", 0.5, { 0.3, 0.6 } }, { "fair", 1, { 2, 4 } } },
}

-- Weather situations (Wetterlagen): a hidden large-scale state above the chain, like the
-- pressure systems that drive real weather in central Europe. Each lasts `len` game hours
-- (min, max), then moves on by `next` (weights). Its effects on every change:
--   mult   multipliers on the target groups (on top of the time-of-day moods)
--   up     multiplier for targets above the current level (a rising trend: weather builds up)
--   down   multiplier for targets below the current level (a falling trend: weather clears)
--   hold   factor on holds (slow fronts change less often)
--   fog    factor on the night fog chance, flash = factor on the flash storm chance
--   kick   on entry, the next change comes within this many game hours (a front arrives)
-- Typical cycle: high (fair, fog nights, afternoon heat storms) -> warm front (clouds thicken
-- slowly into steady rain) -> cold front (fast, short, stormy) -> rear side (showers, then
-- clearing, clear air) -> high again; sometimes the next front follows right away.
-- A calm high can also turn into an inversion: cold, still air under a lid of fog or low grey cloud,
-- grey fog days where the morning fog does not burn off; a front ends it.
local REGIMES = {
	{ id = "high", len = { 18, 48 }, next = { warm = 4, high = 1, inversion = 1.5 },
	  mult = { clear = 1.2, fair = 1.1, overcast = 0.8, showers = 0.4, brewing = 0.7, storm = 0.5 },
	  up = 0.8, down = 1.3, hold = 1.1, fog = 1.2, flash = 1.5 },
	{ id = "warm", len = { 10, 20 }, next = { cold = 4, high = 1 },
	  mult = { clear = 0.2, fair = 0.4, overcast = 2.5, showers = 2, brewing = 0.3, storm = 0.3 },
	  up = 2.5, down = 0.3, hold = 1.2, fog = 0.6, flash = 0 },
	{ id = "cold", len = { 4, 10 }, next = { rear = 1 },
	  mult = { clear = 0.2, fair = 0.4, brewing = 2.5, storm = 3, showers = 1.5 },
	  up = 2.5, down = 0.5, hold = 0.7, fog = 0.3, flash = 0, kick = { 0.3, 1.5 } },
	{ id = "rear", len = { 12, 30 }, next = { high = 3, warm = 1 },
	  mult = { clear = 1, fair = 1.2, cloudy = 1.4, overcast = 0.8, brewing = 0.3, storm = 0.2 },
	  up = 0.5, down = 2, hold = 0.9, fog = 0.8, flash = 0.5 },
	{ id = "inversion", len = { 24, 48 }, next = { warm = 3, high = 1 },
	  mult = { clear = 0.2, fair = 0.3, cloudy = 0.8, fogday = 6, showers = 0.1, brewing = 0, storm = 0 },
	  up = 1, down = 1, hold = 1.3, fog = 2.5, flash = 0, kick = { 1, 3 } },
}
-- Situation after a load (unknown), by whether it rains right now.
local REGIME_START_DRY = { high = 3, warm = 1.5, rear = 1.5, inversion = 0.5 }
local REGIME_START_WET = { warm = 2, cold = 1, rear = 1 }

-- Drizzle: light rain under a grey sky that has no rain of its own, through the engine's rain
-- override (wh_env_RainIntensityOverride, -1 = off; findings §12). Rolled once whenever one of
-- `profiles` (rain probability 0) is applied, with `chance` / `chanceDay` by weather situation. Then: wait
-- `delay` h after the blend, start at `floor` and ramp up to a peak in `level` over `rampIn` h (the
-- engine has no fade-in), hold `plateau` h, ramp down to `floor` over `rampOut` h, then -1 (the
-- engine fades the rest in seconds). Everything has to end before the next change; a shorter plateau
-- than `minPlateau` = no drizzle. An early change (front, fog roll, mw_set) ramps it down at once.
-- `floor` sits at the visible threshold: NPCs comment on rain as soon as the intensity is above 0,
-- even where the engine draws no rain yet (0.01 and below, findings §17), so the override never
-- stays in that invisible band. Sound from ~0.011, puddles at 0.03 after a few minutes; MoodyRain
-- sees p1.y = 8 x intensity.
-- `sunny` profiles are cloudy by name only: gaps of blue sky and the sun between the clouds, up to 73 % of the clear sun at noon
-- (the game's own rain weathers have 4 % at most). There it only drizzles within the clock hours `dark` (findings §41).
local DRIZZLE = {
	profiles = { "cloudy_no_rain", "cloudy_no_rain_B", "cloudy_no_rain_C", "summer_overcast", "summer_overcast_B_no_rain" },
	sunny = { "cloudy_no_rain", "cloudy_no_rain_B", "cloudy_no_rain_C" }, dark = { 20.5, 5.5 },
	chance = { high = 0.04, warm = 0.45, cold = 0.15, rear = 0.3, inversion = 0.1 },
	chanceDay = { high = 0.1, warm = 0.9, cold = 0.4, rear = 0.75, inversion = 0.25 }, -- outside `dark`: fewer skies fit
	level = { 0.015, 0.03 }, delay = { 0, 1 }, rampIn = { 0.3, 0.5 }, plateau = { 0.5, 2 },
	rampOut = { 0.2, 0.3 }, floor = 0.012, minPlateau = 0.3,
}
local RAIN_CVAR = "wh_env_RainIntensityOverride"
local DRIZZLE_NOW_BLEND = 0.25  -- mw_drizzle now on another profile: blend to a drizzle profile this fast (game h)

-- Wet ground: night fog is more likely when it rained within this many game hours.
local WET_GROUND_H = 12
local WET_GROUND_FOG = 1.5
local RAIN_SEEN = 0.1           -- rain intensity that counts as "it rained"

-- Clouds otherwise drift in slowly after a change. Rebuilding them (RebuildClouds) makes the cloud
-- field match the profile at once, but it is a visible jump outdoors, even at night (findings §10).
-- So it waits until the player is indoors (area label "interior", the check vanilla uses for stashes)
-- after the blend has ended (a new change first waits for its own blend). false = never.
local REBUILD_INDOORS = true

-- Cloud map speed during blends. Without a rebuild the cloud field reshapes toward the new profile only at
-- the engine's cloud map speed (wh_e_CloudMapSpeed, vanilla 56): at 56 a fair -> cloudy blend still looked
-- fair half an hour after it ended, at 400 it reached the rebuilt look by the end of the blend. The cvar sets
-- how fast the field reshapes, not how fast clouds visibly travel (docs/FINDINGS.md section 19).
-- So it is raised from the start of each of our blends (ramp over `rampIn` of the blend) and eased back over
-- `tailH` game hours after the blend ends, to the value the cvar had before our first write (read from the game,
-- so a user's or another mod's value wins; `base` = vanilla, only used if it cannot be read). Never lowered below
-- that value. false = never touch the cvar.
local CLOUD_MAP = { cvar = "wh_e_CloudMapSpeed", base = 56, boost = 300, rampIn = 0.15, holdH = 0.4, tailH = 0.5 }

-- Uniform local cloud map. The engine keeps a map of local cloud values (cloudiness, edge, turbulence, base) that
-- takes on new values only at its rim and scrolls them inward at the cloud map speed, not with the clouds. Its
-- edges show as ribbed cloud "walls" with stepped tops, strongest at high time ratios (MoodyClouds findings §9).
-- wh_r_VolumetricCloudsMapOverride 1 makes the whole map follow the current weather every frame: the walls are
-- gone, and the field follows our blends at once (no frame cost; the CLOUD_MAP boost then has nothing to do).
-- Held while the director runs its own weather; on back-off, quest scenes and mw_off it goes back to the value
-- read before. false = never touch the cvar.
-- `base` (vanilla) is restored when the cvar already read 1 before we held it (a bot run that set it).
local MAP_UNIFORM = { cvar = "wh_r_VolumetricCloudsMapOverride", value = 1, base = 0 }

-- Wet shine: puddles and wet paving mirror more of the sky (findings §35, §39). The curve of the game's own screen space reflections:
-- 2 = the game, 1 = neutral, too bright on all wet ground (user 2026-12-26). Dry ground does not change, so it stays on. nil = off.
local WET_SHINE = { cvar = "r_SSReflEnvBRDFPowWH", value = 1.5, base = 2 }

-- Rain slant per weather. The engine leans the rain by tan = wind / wh_env_RainWindStrength (vanilla 30) and draws
-- a new wind only when a profile is set hard: during a blend the wind stays as it was, so a storm blending into
-- overcast kept the storm's slant (MoodyRain docs/FINDINGS.md sections 1 and 6). While the director runs the
-- weather it sets the cvar so the rain leans as if the wind were `wind` of the group (m/s), with a `real` share of
-- the game's wind kept for variety, and eases from the old group's value to the new one over our blend. MoodyRain
-- reads its own extra slant from the engine tilt, so the whole slant follows. The cvar is a look value: set as a
-- factor (`min` .. `max`) of the value read before our first write, back to it on back-off, quest scenes and mw_off.
-- false = never touch the cvar.
local RAIN_WIND = {
	cvar = "wh_env_RainWindStrength", base = 30, real = 0.3, min = 0.1, max = 8,
	wind = { clear = 2, fair = 2, mist = 0.5, cloudy = 2.5, overcast = 1.5, showers = 4, brewing = 5,
	         storm = 6, passing = 4.5, clearing = 3, fogday = 0.5 },
}

-- Where to start when the current weather is unknown (after a load or a quest scene).
local START_DRY = { fair = 3, cloudy = 4, overcast = 1.5 }
local START_WET = { overcast = 1, showers = 3, brewing = 1 }
local WET_RAIN = 0.3            -- rain intensity above which "unknown" counts as wet

-- Director state kept in the save (findings §23). The engine restores the active weather profile on a load
-- by itself, but not what the director knows about it. Game script globals (Variables.SetGlobal) with our own
-- names are saved in the .whs and hold numbers only, so names are stored as an index into these lists.
-- APPEND ONLY: a save holds the index, so never reorder or remove an entry (a new profile goes at the end).
-- Globals: mw_v (format), mw_prof, mw_grp, mw_reg (index, 0 = none), mw_regend, mw_next, mw_blend,
-- mw_rain (world hours, 0 = none), mw_pace (setting: 0 = off, -1 = auto, else the factor), mw_pacef (the factor the
-- schedule was made with), mw_dice1-3 (the dice), mw_fog (next fog roll), mw_wait (1 = backed off), mw_flash (flash storm
-- steps left), mw_dz1-6 (drizzle: startAt, inEnd, holdEnd, outEnd, peak, outFrom; 0 = none), mw_plan (end of the blend by the
-- plan: earlier than mw_blend when the blend had to wait for another one).
-- A save without them (older version, mod newly installed) reads 0 = unknown / off.
-- false = never write or read them.
local SAVE = {
	version = 1,
	profiles = { "cloudless_sunny", "cloudless_sunny_B", "semicloudy_clear", "semicloudy_clear_B", "foggy_drizzly",
		"foggy_drizzly_B", "cloudy_no_rain", "cloudy_no_rain_B", "cloudy_no_rain_C", "summer_overcast",
		"summer_overcast_B", "summer_overcast_C", "cloudy_frequent_showers", "cloudy_frequent_showers_B",
		"foggy_storm_no_rain", "foggy_storm", "foggy_storm_B", "q_M48_foggy_no_rain", "summer_overcast_B_no_rain" },
	groups = { "clear", "fair", "mist", "cloudy", "overcast", "showers", "brewing", "storm", "passing", "fogday", "clearing" },
	regimes = { "high", "warm", "cold", "rear", "inversion" },
}

local TICK_MS = 5000            -- real-time poll; all decisions are in game hours
local REAPPLY_H = 1             -- re-apply the active profile this often (findings §1f)
local MAX_BLEND_H = 2           -- cap, stays below the shortest vanilla blend+hold (2.5 h)
local FAR_STEP_BLEND = 1.5      -- blend factor for a two-step change
local JUMP_H = 1                -- more game time than this between two ticks = time jump
local AFTER_LOAD_H = { 0.5, 2 } -- first change after a load of a save without a schedule
local AFTER_QUEST_H = { 2, 4 }  -- wait after a quest scene / time jump before changing
local SHORT_PAUSE_S = 60        -- shorter world time pauses (dialogues) keep profile and schedule

-- The clock. The game runs 15 game seconds per real second; mods slow it, down to 1 = real time (findings §44). All lengths in
-- here are game hours, so the weather then lasts longer in real time, as the days do. That stays the default; mw_pace makes it
-- change faster: every length (holds, blends, situations, drizzle) is divided by S.pace. Clock times (night fog and its
-- burn-off, moods, drizzle in the dark) stay clock times. "auto" = as often in real time as with the game's own clock.
local GAME_CLOCK = 15
local MAX_PACE = 15

----------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------

-- Every line also lands in the in-game console, which cuts long lines off instead of wrapping (about 123
-- characters at 2560x1440, fewer at lower resolutions; findings §21). So lines longer than CONSOLE_COLS
-- (tag included) are wrapped at a space; continuation lines are indented two more than the first.
local CONSOLE_COLS = 80
local TAG = "[MoodyWeather] "

local function emit(text)
	for raw in (tostring(text) .. "\n"):gmatch("(.-)\n") do
		local line = raw
		local indent = line:match("^ *"):sub(1, 8)
		local width = CONSOLE_COLS - #TAG
		while #line > width do
			local cut
			for i = width + 1, math.max(math.floor(width / 2), #indent + 3), -1 do
				if line:sub(i, i) == " " then cut = i; break end
			end
			cut = cut or width
			System.LogAlways(TAG .. (line:sub(1, cut):gsub(" +$", "")))
			line = indent .. "  " .. (line:sub(cut + 1):gsub("^ +", ""))
		end
		System.LogAlways(TAG .. line)
	end
end

local function log(fmt, ...)
	local ok, msg = pcall(string.format, fmt, ...)
	emit(ok and msg or tostring(fmt))
end

local GROUP_BY_ID, PROFILE = {}, {}
for _, g in ipairs(GROUPS) do
	GROUP_BY_ID[g.id] = g
	-- a profile can sit in two groups (brewing / passing): the first group is its home for mw_set
	for _, p in ipairs(g.profiles) do
		if not PROFILE[p[1]] then PROFILE[p[1]] = { group = g.id, weight = p[2], blend = p[3] } end
	end
end

pcall(function() math.randomseed(os.time()) end)

-- The dice: three small numbers that go into the save, so loading it again brings the same weather (findings §45). Wichmann-Hill:
-- every product stays below 2^24, exact in the game's single-precision numbers. Every draw of the director goes through here.
local DICE = { { 171, 30269 }, { 172, 30307 }, { 170, 30323 } }

local function dice()
	local d = M.s.dice
	if not d then
		d = { math.random(30000), math.random(30000), math.random(30000) }
		M.s.dice = d
	end
	local r = 0
	for i, g in ipairs(DICE) do
		d[i] = (d[i] * g[1]) % g[2]
		r = r + d[i] / g[2]
	end
	return r % 1
end

local function rand(lo, hi) return lo + dice() * (hi - lo) end

-- In a fixed order: pairs() may have another one after a restart, and the same dice would mean another weather.
local function weighted(map)
	local keys, total = {}, 0
	for k, w in pairs(map) do keys[#keys + 1], total = k, total + w end
	table.sort(keys)
	local r = dice() * total
	for _, k in ipairs(keys) do
		r = r - map[k]
		if r <= 0 then return k end
	end
	return keys[#keys]
end

local function call(fn, ...)
	if type(fn) ~= "function" then return false, "missing" end
	return pcall(fn, ...)
end

local function worldHours()
	local C = Calendar
	local okD, d = call(C and C.GetWorldDay)
	local okH, h = call(C and C.GetWorldHourOfDay)
	d, h = okD and tonumber(d), okH and tonumber(h)
	if not d or not h then return nil end
	return d * 24 + h
end

local function clock(t)
	if not t then return "?" end
	local d = math.floor(t / 24)
	local h = t - d * 24
	return string.format("day %d %02d:%02d", d, math.floor(h), math.floor((h % 1) * 60))
end

local function hourOf(t) return t - math.floor(t / 24) * 24 end

local function inWindow(h, a, b)
	if a <= b then return h >= a and h < b end
	return h >= a or h < b
end

local function moodAt(t)
	local h = hourOf(t)
	for _, m in ipairs(MOODS) do
		if inWindow(h, m.from, m.to) then return m end
	end
	return { name = "-", hold = 1, mult = {} }
end

-- Transition weights shaped by the time-of-day mood.
local function moodWeights(base, mood)
	local out, any = {}, false
	for g, w in pairs(base) do
		local f = mood.mult[g]
		if f == nil then f = 1 end
		if w * f > 0 then out[g], any = w * f, true end
	end
	return any and out or base
end

local function timePaused()
	local ok, p = call(Calendar and Calendar.IsWorldTimePaused)
	return ok and p == true
end

local function rain()
	local ok, r = call(EnvironmentModule and EnvironmentModule.GetRainIntensity)
	return ok and tonumber(r) or 0
end

-- Game seconds per real second right now (the time wheel runs it up), nil = unknown or standing still.
local function clockRate()
	local ok, r = call(Calendar and Calendar.GetWorldTimeRatio)
	r = ok and tonumber(r) or 0
	return r > 0 and r or nil
end

-- Player inside a building (an area with the label "interior").
local function indoors()
	local p = player
	local X = XGenAIModule
	if not p or not X or type(X.IsPointInAreaWithLabel) ~= "function" then return false end
	local okP, pos = pcall(p.GetPos, p)
	if not okP or not pos then return false end
	local ok, r = pcall(X.IsPointInAreaWithLabel, pos, "interior")
	return ok and (r == true or r == 1)
end

-- The game queues blends: one asked for while another runs starts only when that one is over, and our own hourly re-apply is a
-- blend of an hour. `force` starts it at once, but first jumps to the end of the running blend: invisible over a re-apply (same
-- profile), a hard cut in the middle of a real change (findings §42).
local function blendTo(name, blendH, force)
	local ok, err = call(EnvironmentModule and EnvironmentModule.BlendTimeOfDay, name, blendH * 3600, force or false)
	if not ok then log("ERROR BlendTimeOfDay('%s'): %s", name, tostring(err)) end
	return ok
end

----------------------------------------------------------------------------------------------
-- State
----------------------------------------------------------------------------------------------

M.s = M.s or {}
local S = M.s
-- S.profile      active profile set by us, nil = unknown (vanilla or quest weather)
-- S.nextChangeAt world hours of the next change
-- S.blendEndsAt  world hours when our current blend is done
-- S.planEndsAt   the same by the plan, without the lag of a look that came late (asleep), see dueAt
-- S.busyUntil    world hours until when a real blend may run: a change before that waits for its end
-- S.lastApplyAt  world hours of the last (re-)apply
-- S.lastTick     world hours at the previous tick
-- S.wasPaused    world time was paused at the previous tick
-- S.pausedTicks  ticks the current pause has lasted (real time = ticks * TICK_MS)
-- S.backoff      text: why we are waiting (nil = not waiting)
-- S.locked       true = no changes, keep holding the current profile
-- S.enabled      false = hands off, vanilla runs the weather
-- S.fogRollAt    world hours of the next night fog roll
-- S.queue        remaining flash storm steps (nil = none)
-- S.group        group of S.profile (a profile can sit in two groups)
-- S.rebuildDue   rebuild the clouds once the player is indoors after the current blend
-- S.regime       id of the current weather situation (REGIMES)
-- S.regimeEndsAt world hours when the situation moves on
-- S.lastRainAt   world hours when it last rained (wet ground for night fog)
-- S.dz           running drizzle: { startAt, inEnd, holdEnd, outEnd, peak, outFrom } (nil = none)
-- S.dzLast       last value we wrote to RAIN_CVAR (nil = the cvar is not ours)
-- S.drizzleOn    false = never drizzle (mw_drizzle off)
-- S.blendStartAt world hours when our current blend started (cloud map boost)
-- S.cmLast       last value we wrote to CLOUD_MAP.cvar (nil = untouched / back at base)
-- S.cmBase       value of CLOUD_MAP.cvar before our first write (nil = not read yet)
-- S.muBase       value of MAP_UNIFORM.cvar before we set it (nil = the map is not held by us)
-- S.wsBase       value of WET_SHINE.cvar before we set it (nil = not held by us); S.wsOff: switched off by mw_shine
-- S.rwBase       value of RAIN_WIND.cvar before our first write (nil = the slant is not ours)
-- S.rwNow        slant wind we ease towards the group's (m/s), S.rwAt when it was last moved
-- S.rwLast       last value we wrote to RAIN_WIND.cvar
-- S.dzBack       drizzle value we let go while the player menu held the override at 0 (nil = none), see dzBack
-- S.dice         the three numbers of the dice (nil = not rolled yet), see dice
-- S.saved        values last written to the save globals (SAVE), reset on every load
-- S.paceSet      mw_pace: 0 = off, -1 = auto, else the factor; S.paceTyped: set in this session, wins over the save's
-- S.pace         factor in use: our lengths are divided by it (nil = 1)
-- S.slow         how much slower than the game's own clock the clock runs in normal play (nil = 1)
-- S.lastRate     clock rate at the previous tick, S.lastReal os.clock() then

if S.enabled == nil then S.enabled = true end
if S.drizzleOn == nil then S.drizzleOn = true end

local REGIME_BY_ID = {}
for _, r in ipairs(REGIMES) do REGIME_BY_ID[r.id] = r end

local function regime() return REGIME_BY_ID[S.regime] or REGIME_BY_ID.high end

local function paced(h) return h / (S.pace or 1) end

-- The hour something due at `t` is planned from: that hour, not the one of the look that found it. Asleep the looks are up to half an hour
-- apart; planned from them the same save would bring another weather asleep than awake (findings §45). Long overdue (lock, off) = now.
local function dueAt(t, now) return t and t <= now and now - t <= JUMP_H and t or now end

local function paceGoal()
	local p = S.paceSet or 0
	if p < 0 then p = S.slow or 1 end
	return math.max(1, math.min(MAX_PACE, p))
end

-- Take over a new factor: what is left of the hold and the situation shrinks or grows with it. A running blend is the game's
-- and keeps its length, mist keeps its clock time.
local function repace(now)
	local new, old = paceGoal(), S.pace or 1
	S.pace = new
	if math.abs(new - old) < 0.001 then return end
	local function scale(t) return t and t > now and now + (t - now) * old / new or t end
	S.regimeEndsAt = scale(S.regimeEndsAt)
	if not (S.profile and GROUP_BY_ID[S.group].holdUntil) then
		S.nextChangeAt = scale(S.nextChangeAt)
		if S.nextChangeAt and S.profile then S.nextChangeAt = math.max(S.nextChangeAt, S.blendEndsAt or now) end
	end
	log("%s  pace x%.3g (was x%.3g), next change %s", clock(now), new, old, clock(S.nextChangeAt))
end

-- Once per tick: how slow is the clock? Only a rate seen twice in a row counts, a mod may set its own a moment after a load.
-- Above the game's own rate the time wheel is turning: no news about normal play.
local function clockTick(now)
	local r = clockRate()
	if r and r <= GAME_CLOCK and r == S.lastRate then S.slow = GAME_CLOCK / r end
	repace(now)
end

----------------------------------------------------------------------------------------------
-- Drizzle (rain override)
----------------------------------------------------------------------------------------------

local DRIZZLE_PROFILE, DRIZZLE_GREY = {}, {}
for _, n in ipairs(DRIZZLE.profiles) do DRIZZLE_PROFILE[n] = "grey" end
for _, n in ipairs(DRIZZLE.sunny) do DRIZZLE_PROFILE[n] = "sunny" end
for _, n in ipairs(DRIZZLE.profiles) do
	if DRIZZLE_PROFILE[n] == "grey" then DRIZZLE_GREY[#DRIZZLE_GREY + 1] = n end
end

local function overrideNow()
	local ok, v = pcall(System.GetCVar, RAIN_CVAR)
	return ok and tonumber(v) or nil
end

-- Engine rain without our own drizzle: while the override is ours, GetRainIntensity() reports it
-- (findings §12a), and drizzle only runs on profiles without rain, so the engine rain is 0.
local function engineRain()
	if S.dzLast ~= nil then return 0 end
	return rain()
end

-- Write the override, unless the game (a quest scene) has taken it over: quests write this cvar
-- too (findings §15), so any value that is not our last write is theirs and we let go.
local function dzWrite(v, now)
	local cur = overrideNow()
	local foreign = (S.dzLast ~= nil and cur ~= nil and math.abs(cur - S.dzLast) > 0.0005)
		or (S.dzLast == nil and cur ~= nil and cur >= 0)
	if foreign then
		log("%s  rain override is %s, set by the game: drizzle hands off", clock(now), tostring(cur))
		S.dz, S.dzLast = nil, nil
		return false
	end
	local ok, err = pcall(System.SetCVar, RAIN_CVAR, v)
	if not ok then log("ERROR SetCVar(%s): %s", RAIN_CVAR, tostring(err)); return false end
	S.dzLast = v >= 0 and v or nil
	return true
end

-- The player menu (map, inventory, character, journal) sets the override to 0 while it is open and puts the value it
-- found back when it closes (findings §20). So 0 is not a quest's value: our drizzle waits (dzTick), and a drizzle that
-- has to end meanwhile (fast travel from the map, mw_off) leaves its value here, to be cleared once the menu put it back.
local function dzBack(now)
	if S.dzBack == nil then return end
	local cur = overrideNow()
	if cur == nil or cur == 0 then return end
	if math.abs(cur - S.dzBack) <= 0.0005 then
		pcall(System.SetCVar, RAIN_CVAR, -1)
		log("%s  drizzle value put back by the menu, cleared", clock(now))
	end
	S.dzBack = nil
end

-- Drizzle off at once (back-off, mw_off, lock, load): -1, but only if the value is still ours.
local function dzClear(now, why)
	if S.dzLast ~= nil then
		local cur = overrideNow()
		if cur ~= nil and math.abs(cur - S.dzLast) <= 0.0005 then
			pcall(System.SetCVar, RAIN_CVAR, -1)
			log("%s  drizzle off (%s)", clock(now), why)
		elseif cur == 0 then
			S.dzBack = S.dzLast
			log("%s  drizzle off (%s), cleared when the menu closes", clock(now), why)
		else
			log("%s  drizzle: override now %s, set by the game, left alone (%s)", clock(now), tostring(cur), why)
		end
	elseif S.dz then
		log("%s  drizzle cancelled (%s)", clock(now), why)
	end
	S.dz, S.dzLast = nil, nil
end

-- Soft end before a change: ramp down from the current value (or cancel if it has not started).
local function dzEnd(now, why)
	local d = S.dz
	if not d then return end
	if now < d.startAt then
		S.dz = nil
		log("%s  drizzle cancelled (%s)", clock(now), why)
		return
	end
	if now >= d.holdEnd then return end -- already ramping down
	local ramp = d.outEnd - d.holdEnd -- its own: no dice here, whether it still falls depends on the look
	d.outFrom = S.dzLast or DRIZZLE.floor
	d.inEnd, d.holdEnd = now, now
	d.outEnd = now + ramp
	log("%s  drizzle ramps down (%s), off %s", clock(now), why, clock(d.outEnd))
end

-- Plan drizzle for a profile applied at `now` whose blend ends at `blendEnd` and that holds
-- until `changeAt`. `planEnd` = the blend's end by the plan; nil = mw_drizzle now: start at `blendEnd`, no roll, push the
-- next change if needed. All dice are rolled first: the weather after this must not depend on what comes of the drizzle.
local function dzPlan(now, name, blendEnd, changeAt, planEnd)
	if not DRIZZLE_PROFILE[name] then return false end
	local force = not planEnd
	local delay, roll = paced(rand(DRIZZLE.delay[1], DRIZZLE.delay[2])), dice()
	local rampIn = paced(rand(DRIZZLE.rampIn[1], DRIZZLE.rampIn[2]))
	local rampOut = paced(rand(DRIZZLE.rampOut[1], DRIZZLE.rampOut[2]))
	local plateau = paced(rand(DRIZZLE.plateau[1], DRIZZLE.plateau[2]))
	local peak = rand(DRIZZLE.level[1], DRIZZLE.level[2])
	if not S.drizzleOn or S.locked or S.dz then return false end
	local startAt = math.max(blendEnd, force and now or planEnd + delay)
	local dark = inWindow(hourOf(startAt), DRIZZLE.dark[1], DRIZZLE.dark[2])
	if DRIZZLE_PROFILE[name] == "sunny" then
		if not dark then return false end
		changeAt = math.min(changeAt, startAt + (DRIZZLE.dark[2] - hourOf(startAt)) % 24) -- over before the sun is up
	end
	if not force then
		local c = (dark and DRIZZLE.chance or DRIZZLE.chanceDay)[S.regime or "high"] or 0
		if roll >= c then return false end
	end
	local room = changeAt - paced(0.1) - startAt - rampIn - rampOut
	if force and room < plateau then
		S.nextChangeAt = startAt + rampIn + plateau + rampOut + paced(0.1)
		log("%s  drizzle (forced): next change moved to %s", clock(now), clock(S.nextChangeAt))
	elseif room < plateau then
		plateau = room
	end
	if plateau < paced(DRIZZLE.minPlateau) then
		log("%s  drizzle rolled but the hold is too short, skipped", clock(now))
		return false
	end
	local d = { startAt = startAt, peak = peak }
	d.inEnd = startAt + rampIn
	d.holdEnd = d.inEnd + plateau
	d.outEnd = d.holdEnd + rampOut
	S.dz = d
	log("%s  drizzle planned on %s (%s): %s, peak %.3f, rain %.1f h, off %s", clock(now), name,
		S.regime or "-", clock(d.startAt), d.peak, d.outEnd - d.startAt, clock(d.outEnd))
	return true
end

local function dzTick(now)
	local d = S.dz
	if not d or now < d.startAt then return end
	-- the player menu holds the override at 0: wait until it puts our value back (a drizzle that has not started by its
	-- end is dropped below)
	if overrideNow() == 0 and (S.dzLast ~= nil or now < d.outEnd) then return end
	local v
	if now >= d.outEnd then
		if S.dzLast ~= nil and dzWrite(-1, now) then log("%s  drizzle ended", clock(now)) end
		S.dz, S.dzLast = nil, nil
		return
	elseif now < d.inEnd then
		v = DRIZZLE.floor + (d.peak - DRIZZLE.floor) * (now - d.startAt) / math.max(d.inEnd - d.startAt, 0.001)
	elseif now < d.holdEnd then
		v = d.peak
	else
		local from = d.outFrom or d.peak
		v = from + (DRIZZLE.floor - from) * (now - d.holdEnd) / math.max(d.outEnd - d.holdEnd, 0.001)
	end
	if S.dzLast == nil and not d.started then
		d.started = true
		log("%s  drizzle starts (peak %.3f)", clock(now), d.peak)
	end
	if S.dzLast == nil or math.abs(v - S.dzLast) >= 0.0005 then dzWrite(v, now) end
end

-- Enter a weather situation now (planned from `at`, dueAt). A front with `kick` pulls the next change closer.
local function setRegime(id, now, why, at)
	local r = REGIME_BY_ID[id]
	at = at or now
	S.regime, S.regimeEndsAt = id, at + paced(rand(r.len[1], r.len[2]))
	-- no kick when the weather already belongs to the new situation (fog day at an inversion's start)
	local already = S.profile and S.group and GROUP_BY_ID[S.group].regime == id
	if r.kick and S.nextChangeAt and not S.locked and not S.backoff and not already then
		S.nextChangeAt = math.min(S.nextChangeAt, at + paced(rand(r.kick[1], r.kick[2])))
	end
	log("%s  weather situation: %s (%s, until %s)", clock(now), id, why, clock(S.regimeEndsAt))
end

local function pickProfile(groupId, avoid)
	local g = GROUP_BY_ID[groupId]
	local choices = {}
	for _, p in ipairs(g.profiles) do
		if p[1] ~= avoid or #g.profiles == 1 then choices[p[1]] = p[2] end
	end
	return weighted(choices)
end

-- Hold time for a group starting at `startAt`: a random duration shaped by the mood, or,
-- for `holdUntil` groups, until the next occurrence of a random clock time.
local function holdFor(g, startAt)
	if g.holdUntil then
		local untilH = rand(g.holdUntil[1], g.holdUntil[2])
		local wait = untilH - hourOf(startAt)
		if wait < 0 then wait = wait + 24 end
		if wait <= 12 then return math.max(wait, paced(g.hold[1])) end
	end
	return paced(math.min(rand(g.hold[1], g.hold[2]) * moodAt(startAt).hold * regime().hold, MAX_HOLD_H))
end

-- Next night fog roll after `now`: a random clock time inside NIGHT_FOG.at.
local function nextFogRoll(now)
	local day = math.floor(now / 24)
	local t = day * 24 + rand(NIGHT_FOG.at[1], NIGHT_FOG.at[2])
	if t <= now then t = t + 24 end
	return t
end

-- Cloud map speed: boost while a blend of ours runs, ease back to the value from before afterwards.
-- The base is read while the cvar is not ours (S.cmLast == nil), i.e. before the first write of each boost.
local function cmBase()
	if not S.cmBase then
		local ok, v = pcall(System.GetCVar, CLOUD_MAP.cvar)
		S.cmBase = ok and tonumber(v) or CLOUD_MAP.base
	end
	return S.cmBase
end

local function cmWrite(v)
	if S.cmLast and math.abs(S.cmLast - v) < 5 then return end
	local ok = pcall(System.SetCVar, CLOUD_MAP.cvar, v)
	if ok then S.cmLast = v end
end

-- Back to the base and let go: the next boost reads the base again.
local function cmReset()
	if CLOUD_MAP and S.cmLast then
		pcall(System.SetCVar, CLOUD_MAP.cvar, cmBase())
		S.cmLast = nil
	end
	S.cmBase = nil
end

-- Uniform cloud map: hold it while the director runs its own weather.
local function muHold()
	if not MAP_UNIFORM or S.muBase ~= nil then return end
	local ok, v = pcall(System.GetCVar, MAP_UNIFORM.cvar)
	if not ok or tonumber(v) == nil then return end
	local base = tonumber(v) == MAP_UNIFORM.value and MAP_UNIFORM.base or tonumber(v)
	if pcall(System.SetCVar, MAP_UNIFORM.cvar, MAP_UNIFORM.value) then
		S.muBase = base
		log("cloud map uniform (was %s)", tostring(v))
	end
end

-- Back to the value from before, but only if the cvar still holds ours (another tool may have taken it over).
local function muRelease()
	if S.muBase == nil then return end
	local ok, v = pcall(System.GetCVar, MAP_UNIFORM.cvar)
	if ok and tonumber(v) == MAP_UNIFORM.value then pcall(System.SetCVar, MAP_UNIFORM.cvar, S.muBase) end
	log("cloud map back to %s", tostring(S.muBase))
	S.muBase = nil
end

-- Wet shine: only over the game's own value; another one belongs to another mod or the player.
local function wsHold()
	if not WET_SHINE or S.wsOff or not S.enabled then return end
	local ok, v = pcall(System.GetCVar, WET_SHINE.cvar)
	v = ok and tonumber(v) or nil
	if not v or v == WET_SHINE.value then return end
	if S.wsBase == nil and math.abs(v - WET_SHINE.base) > 0.001 then
		log("wet shine: %s is %s, left alone", WET_SHINE.cvar, tostring(v))
		return
	end
	if pcall(System.SetCVar, WET_SHINE.cvar, WET_SHINE.value) then S.wsBase = v end
end

-- Back to the value from before, but only if the cvar still holds ours.
local function wsRelease()
	if S.wsBase == nil then return end
	local ok, v = pcall(System.GetCVar, WET_SHINE.cvar)
	if ok and tonumber(v) == WET_SHINE.value then pcall(System.SetCVar, WET_SHINE.cvar, S.wsBase) end
	S.wsBase = nil
end

-- Rain slant: the game's wind speed (m/s), nil if it cannot be read.
local function gameWind()
	local ok, w = pcall(System.GetWind)
	if not ok or type(w) ~= "table" then return nil end
	return math.sqrt((w.x or 0) ^ 2 + (w.y or 0) ^ 2)
end

-- Back to the value from before, but only if the cvar still holds ours.
local function rwRelease()
	if S.rwBase == nil then return end
	local ok, v = pcall(System.GetCVar, RAIN_WIND.cvar)
	if ok and S.rwLast and math.abs((tonumber(v) or 0) - S.rwLast) < 0.01 then
		pcall(System.SetCVar, RAIN_WIND.cvar, S.rwBase)
	end
	log("rain slant back to %s", tostring(S.rwBase))
	S.rwBase, S.rwLast, S.rwNow, S.rwAt = nil, nil, nil, nil
end

-- Ease the slant wind towards the group's value (arriving at the end of our blend) and write the cvar on change.
local function rwTick(now)
	if not RAIN_WIND or not S.profile or not RAIN_WIND.wind[S.group] then return rwRelease() end
	local real = gameWind()
	if not real then return end
	if S.rwBase == nil then
		local ok, v = pcall(System.GetCVar, RAIN_WIND.cvar)
		S.rwBase = ok and tonumber(v) or RAIN_WIND.base
		if S.rwBase <= 0 then S.rwBase = RAIN_WIND.base end
	end
	-- the slant the rain had before we took over: the real wind at the base value
	local goal = RAIN_WIND.wind[S.group] * (1 - RAIN_WIND.real) + real * RAIN_WIND.real
	S.rwNow = S.rwNow or real * RAIN_WIND.base / S.rwBase
	local left = (S.blendEndsAt or now) - now
	if left > 0 and S.rwAt then
		S.rwNow = S.rwNow + (goal - S.rwNow) * math.min(1, (now - S.rwAt) / left)
	elseif left <= 0 then
		S.rwNow = goal
	end
	S.rwAt = now
	-- tan = real / cvar should be rwNow / base (the slant of a wind rwNow at the vanilla value)
	local f = math.max(RAIN_WIND.min, math.min(RAIN_WIND.max, real / math.max(S.rwNow, 0.05)))
	local v = S.rwBase * f
	if S.rwLast and math.abs(S.rwLast - v) < 0.02 * S.rwLast then return end
	if pcall(System.SetCVar, RAIN_WIND.cvar, v) then S.rwLast = v end
end

local function cmTick(now)
	if not CLOUD_MAP or not S.blendStartAt or not S.blendEndsAt then return end
	if S.muBase ~= nil then
		-- the uniform map already follows the blend: no boost needed
		cmReset()
		return
	end
	local base = cmBase()
	local f
	if now < S.blendEndsAt then
		-- starts at 0 on the tick the blend starts: that is the ramp, not the end of the boost
		local ramp = math.max(0.05, (S.blendEndsAt - S.blendStartAt) * CLOUD_MAP.rampIn)
		f = math.min(1, math.max(0, (now - S.blendStartAt) / ramp))
	elseif now < S.blendEndsAt + CLOUD_MAP.holdH then
		f = 1 -- the cloud field lags the blend: keep the boost a while after it (docs/FINDINGS.md section 19)
	else
		f = 1 - (now - S.blendEndsAt - CLOUD_MAP.holdH) / CLOUD_MAP.tailH
		if f <= 0 then
			cmReset()
			S.blendStartAt = nil
			return
		end
	end
	cmWrite(base + (math.max(CLOUD_MAP.boost, base) - base) * f)
end

-- Apply a profile now and schedule the next change after its blend + a hold
-- (`holdH` given = fixed hold, otherwise from the group and mood). `at` = the hour this was due (dueAt), nil = now.
local function apply(name, blendH, reason, now, holdH, groupId, at)
	local info = PROFILE[name]
	local g = GROUP_BY_ID[groupId or info.group]
	-- when the game starts this blend: at once, or after the running one. From an unknown weather vanilla may be blending: never forced
	local known = S.profile ~= nil
	local start = known and blendH > 0 and math.max(now, S.busyUntil or 0) or now
	local planEnd = (known and blendH > 0 and math.max(at or now, S.planEndsAt or 0) or at or now) + blendH
	local hold = holdH or holdFor(g, planEnd)
	-- a running drizzle ramps down first: the new profile may rain itself (no overlap, PLAN step 1)
	dzEnd(now, "weather change")
	if not blendTo(name, blendH, blendH == 0 or (known and start == now)) then
		-- try again later, not on every tick (the error would fill the log every few seconds)
		S.queue = nil
		S.nextChangeAt = now + paced(0.5)
		log("%s  next try %s", clock(now), clock(S.nextChangeAt))
		return
	end
	local from = S.profile or "unknown"
	S.profile, S.group = name, g.id
	S.lastApplyAt = now
	S.blendEndsAt, S.planEndsAt = start + blendH, planEnd
	S.busyUntil = S.blendEndsAt
	S.blendStartAt = blendH > 0 and start or nil
	S.nextChangeAt = planEnd + hold
	S.backoff = nil
	S.rebuildDue = REBUILD_INDOORS
	log("%s  %s -> %s (%s, %s, %s, blend %.1f h, hold %.1f h, next %s)",
		clock(now), from, name, reason, S.regime or "-", moodAt(at or now).name, blendH, hold, clock(S.nextChangeAt))
	if start > now then log("%s  waits for the running blend, starts %s", clock(now), clock(start)) end
	-- from an unknown weather nobody knows when the new sky is there: no drizzle, it could fall in the sun
	if known then dzPlan(now, name, S.blendEndsAt, S.nextChangeAt, planEnd) end
end

local function farBlend(name, fromGroup, toGroup)
	local blendH = PROFILE[name].blend
	if fromGroup and math.abs(GROUP_BY_ID[toGroup].level - GROUP_BY_ID[fromGroup].level) >= 2 then
		blendH = blendH * FAR_STEP_BLEND
	end
	return paced(math.min(blendH, MAX_BLEND_H))
end

-- Next step of a running flash storm.
local function flashStep(now, reason, at)
	local step = table.remove(S.queue, 1)
	if #S.queue == 0 then S.queue = nil end
	local name = pickProfile(step[1], S.profile)
	apply(name, paced(step[2]), reason or ("flash storm: " .. step[1]), now, paced(rand(step[3][1], step[3][2])), step[1], at)
end

local function change(now, reason, at)
	at = at or now
	if S.queue then return flashStep(now, reason, at) end
	local fromGroup = S.profile and S.group
	local r = regime()
	if fromGroup and FLASH.from[fromGroup] and inWindow(hourOf(at), FLASH.window[1], FLASH.window[2])
		and dice() < FLASH.chance * r.flash then
		S.queue = {}
		for i, st in ipairs(FLASH.steps) do S.queue[i] = st end
		return flashStep(now, reason, at)
	end
	local mood = moodAt(at)
	local base = fromGroup and NEXT[fromGroup] or (engineRain() > WET_RAIN and START_WET or START_DRY)
	local weights = moodWeights(moodWeights(base, mood), r)
	if fromGroup then
		-- the trend of the situation: building up or clearing
		local lvl = GROUP_BY_ID[fromGroup].level
		for g, w in pairs(weights) do
			local d = GROUP_BY_ID[g].level - lvl
			if d > 0 then weights[g] = w * r.up elseif d < 0 then weights[g] = w * r.down end
		end
	end
	-- groups that belong to another weather situation (fog days) are left out
	local allowed, any = {}, false
	for g, w in pairs(weights) do
		local only = GROUP_BY_ID[g].regime
		if only == nil or only == S.regime then allowed[g], any = w, true end
	end
	local toGroup = weighted(any and allowed or weights)
	local name = pickProfile(toGroup, S.profile)
	apply(name, farBlend(name, fromGroup, toGroup), reason or ((fromGroup or "unknown") .. "->" .. toGroup), now, nil, toGroup, at)
end

-- Once per night: maybe turn to mist. Missed rolls (load, time jump) are skipped, never late.
local function fogRoll(now)
	local due = S.fogRollAt
	-- next night, not later the same night: the random time can land after `now` again
	S.fogRollAt = nextFogRoll(now)
	if S.fogRollAt - due < 12 then S.fogRollAt = S.fogRollAt + 24 end
	local roll = dice() -- always: what comes after must not depend on whether this one counts
	if now - due > JUMP_H or S.locked or S.backoff then return end
	local fromGroup = S.profile and S.group
	if fromGroup == "mist" or (not fromGroup and engineRain() > WET_RAIN) then return end
	local wet = S.lastRainAt and now - S.lastRainAt <= WET_GROUND_H
	local chance = math.min(1, (NIGHT_FOG.chance[fromGroup or "unknown"] or 0) * regime().fog * (wet and WET_GROUND_FOG or 1))
	if roll >= chance then
		log("%s  night fog roll: no fog (%s, %s%s, chance %.0f%%)", clock(now), fromGroup or "unknown",
			S.regime or "-", wet and ", wet ground" or "", chance * 100)
		return
	end
	S.queue = nil
	local name = pickProfile("mist", S.profile)
	apply(name, farBlend(name, fromGroup, "mist"),
		string.format("night fog%s, chance %.0f%%", wet and " on wet ground" or "", chance * 100), now, nil, nil, due)
end

----------------------------------------------------------------------------------------------
-- State in the save (SAVE)
----------------------------------------------------------------------------------------------

local SAVE_IX = {}
if SAVE then
	for _, list in ipairs({ "profiles", "groups", "regimes" }) do
		SAVE_IX[list] = {}
		for i, n in ipairs(SAVE[list]) do SAVE_IX[list][n] = i end
	end
end

local function getGlobal(name)
	local ok, v = call(Variables and Variables.GetGlobal, name)
	return ok and tonumber(v) or 0
end

-- Write the state to the game's script globals, only the values that changed since the last write.
-- Called after every decision: a save made at any moment holds the state of that moment.
local function persist()
	if not SAVE then return end
	local d, z = S.dice or {}, S.dz or {}
	local cur = {
		mw_v = SAVE.version,
		mw_prof = S.profile and SAVE_IX.profiles[S.profile] or 0,
		mw_grp = S.profile and SAVE_IX.groups[S.group] or 0,
		mw_reg = S.regime and SAVE_IX.regimes[S.regime] or 0,
		mw_regend = S.regime and S.regimeEndsAt or 0,
		mw_next = S.enabled and S.nextChangeAt or 0,
		mw_blend = S.blendEndsAt or 0,
		mw_plan = S.planEndsAt or 0,
		mw_rain = S.lastRainAt or 0,
		mw_pace = S.paceSet or 0,
		mw_pacef = S.pace or 1,
		mw_dice1 = d[1] or 0, mw_dice2 = d[2] or 0, mw_dice3 = d[3] or 0,
		mw_fog = S.enabled and S.fogRollAt or 0,
		mw_wait = S.backoff and 1 or 0,
		mw_flash = S.queue and #S.queue or 0,
		mw_dz1 = z.startAt or 0, mw_dz2 = z.inEnd or 0, mw_dz3 = z.holdEnd or 0, mw_dz4 = z.outEnd or 0,
		mw_dz5 = z.peak or 0, mw_dz6 = z.outFrom or 0,
	}
	S.saved = S.saved or {}
	for k, v in pairs(cur) do
		if S.saved[k] ~= v then
			local ok = call(Variables and Variables.SetGlobal, k, v)
			if ok then S.saved[k] = v end
		end
	end
end

-- Read the state the loaded save holds. The situation comes back whenever it is there; the next change and the profile only
-- when the schedule fits the save's clock (a save made right after a time jump, before the director saw it,
-- holds a stale schedule). Without a profile (saved before the first change after a load or a quest scene) the next change
-- still comes when it was due (findings §45). Returns a short text for the log, nil = nothing usable (state stays unknown).
local function restore(now)
	if not SAVE or not now or getGlobal("mw_v") ~= SAVE.version then return nil end
	local got = {}
	local reg, regEnd = SAVE.regimes[getGlobal("mw_reg")], getGlobal("mw_regend")
	if reg and REGIME_BY_ID[reg] and regEnd > 0 then
		-- an end already passed: the first tick moves the situation on as usual
		S.regime, S.regimeEndsAt = reg, regEnd
		got[#got + 1] = "situation " .. reg
	end
	local lastRain = getGlobal("mw_rain")
	if lastRain > 0 and lastRain <= now then S.lastRainAt = lastRain end
	-- a roll that was missed meanwhile is skipped by fogRoll itself
	local fog = getGlobal("mw_fog")
	if fog > 0 and math.abs(fog - now) <= 48 then S.fogRollAt = fog end
	local name, grp = SAVE.profiles[getGlobal("mw_prof")], SAVE.groups[getGlobal("mw_grp")]
	local nextAt, blendEnd = getGlobal("mw_next"), getGlobal("mw_blend")
	local fits = nextAt > 0 and nextAt >= now - JUMP_H and nextAt - now <= MAX_HOLD_H + 2 * MAX_BLEND_H + 1
	if fits then S.nextChangeAt = nextAt end
	if fits and name and PROFILE[name] and grp and GROUP_BY_ID[grp] then
		S.profile, S.group = name, grp
		S.blendEndsAt = blendEnd > 0 and math.min(blendEnd, now + MAX_BLEND_H) or now
		if now < S.blendEndsAt and not timePaused() then
			-- saved during a blend: blend on to the same profile for the rest of it
			blendTo(name, S.blendEndsAt - now)
			S.blendStartAt, S.lastApplyAt = now, now
			S.busyUntil = S.blendEndsAt
		else
			-- re-apply on the first tick: resets vanilla's hold timer and makes sure the profile is ours
			S.lastApplyAt = now - REAPPLY_H
			S.busyUntil = now + paced(REAPPLY_H) -- if it was not ours, this one is a real blend
		end
		-- what comes next is planned from here (findings §46); a save without it: the end of the blend itself
		local plan = getGlobal("mw_plan")
		S.planEndsAt = plan > 0 and math.min(plan, S.blendEndsAt) or S.blendEndsAt
		got[#got + 1] = string.format("%s (%s)", name, grp)
		-- a flash storm goes on with the steps it has left; the step before them must be the weather of the save
		local left = getGlobal("mw_flash")
		local done = FLASH.steps[#FLASH.steps - left]
		if left > 0 and done and done[1] == grp then
			S.queue = {}
			for i = #FLASH.steps - left + 1, #FLASH.steps do S.queue[#S.queue + 1] = FLASH.steps[i] end
			got[#got + 1] = "flash storm"
		end
		-- so does a drizzle, planned or falling
		local startAt, outEnd, outFrom = getGlobal("mw_dz1"), getGlobal("mw_dz4"), getGlobal("mw_dz6")
		if S.drizzleOn and not S.locked and startAt > 0 and now < outEnd and startAt - now <= MAX_HOLD_H + 2 * MAX_BLEND_H + 1 then
			S.dz = { startAt = startAt, inEnd = getGlobal("mw_dz2"), holdEnd = getGlobal("mw_dz3"), outEnd = outEnd,
				peak = getGlobal("mw_dz5"), outFrom = outFrom > 0 and outFrom or nil, started = now >= startAt }
			got[#got + 1] = "drizzle until " .. clock(outEnd)
		end
	elseif fits and getGlobal("mw_wait") == 1 then
		S.backoff = "quest scene before the save"
		got[#got + 1] = "waiting after a quest scene"
	end
	if #got == 0 then return nil end
	return table.concat(got, ", ")
end

if SAVE then
	for n in pairs(PROFILE) do
		if not SAVE_IX.profiles[n] then log("ERROR: profile %s missing in SAVE.profiles", n) end
	end
	for id in pairs(GROUP_BY_ID) do
		if not SAVE_IX.groups[id] then log("ERROR: group %s missing in SAVE.groups", id) end
	end
	for id in pairs(REGIME_BY_ID) do
		if not SAVE_IX.regimes[id] then log("ERROR: situation %s missing in SAVE.regimes", id) end
	end
end

-- Let go of our profile and wait: the weather now belongs to a quest (or vanilla). The wait is meant for the scene, so on a slow
-- clock it is as long in real time as on the game's own.
local function backOff(now, why, waitRange)
	dzClear(now, "back off")
	muRelease()
	rwRelease()
	cmReset() -- the blend is not ours any more: no cloud map boost
	S.blendStartAt = nil
	S.profile, S.queue = nil, nil
	S.fogRollAt = nextFogRoll(now)
	S.nextChangeAt = now + rand(waitRange[1], waitRange[2]) / math.max(S.pace or 1, S.slow or 1)
	S.backoff = why
	log("%s  back off: %s, next change %s", clock(now), why, clock(S.nextChangeAt))
end

----------------------------------------------------------------------------------------------
-- Loop
----------------------------------------------------------------------------------------------

local function tick()
	S.ticks = (S.ticks or 0) + 1
	local ok, err = pcall(function()
		local now = worldHours()
		if not now then return end
		dzBack(now) -- also while off: mw_off with the menu open
		if not S.enabled then return end

		if timePaused() then
			if not S.wasPaused then
				log("%s  world time paused (dialogue or quest scene), hands off", clock(now))
				S.pausedTicks = 0
			end
			S.wasPaused, S.lastTick, S.lastRate, S.lastReal = true, now, clockRate(), os.clock()
			S.pausedTicks = (S.pausedTicks or 0) + 1
			-- longer than a dialogue = a quest scene: our drizzle must not rain into it (the scene's weather wins)
			if (S.dz or S.dzLast ~= nil) and S.pausedTicks * TICK_MS / 1000 > SHORT_PAUSE_S then
				dzClear(now, "quest scene")
				persist() -- a save made in the scene holds no drizzle
			end
			if S.pausedTicks * TICK_MS / 1000 > SHORT_PAUSE_S then muRelease(); rwRelease() end
			return
		end
		-- Time the clock itself has run since the last tick is no jump, however fast: mods speed up the time wheel, and above 720
		-- game seconds per second every skip looked like a quest's jump (findings §44). A late tick counts, a pause menu does not.
		local rate, tickS = clockRate(), TICK_MS / 1000
		local tookS = math.max(tickS, math.min(3 * tickS, os.clock() - (S.lastReal or os.clock())))
		local ranH = math.max(rate or 0, S.lastRate or 0) * tookS / 3600
		local jumped = S.lastTick and (now - S.lastTick > JUMP_H + ranH or now < S.lastTick)
		if S.wasPaused then
			S.wasPaused = false
			local pausedS = (S.pausedTicks or 0) * TICK_MS / 1000
			if jumped then
				backOff(now, string.format("time jump %+.1f h after a pause", now - S.lastTick), AFTER_QUEST_H)
			elseif pausedS > SHORT_PAUSE_S then
				backOff(now, string.format("quest scene ended (paused ~%d s)", pausedS), AFTER_QUEST_H)
			else
				-- a dialogue: quests rarely change the weather in one, and re-rolling the schedule on
				-- every dialogue kept the weather standing still in talky stretches
				log("%s  short pause (~%d s), schedule kept, next change %s", clock(now), pausedS,
					clock(S.nextChangeAt or now))
			end
		elseif jumped then
			backOff(now, string.format("time jump %+.1f h", now - S.lastTick), AFTER_QUEST_H)
		end
		clockTick(now)
		S.lastTick, S.lastRate, S.lastReal = now, rate, os.clock()
		if not S.nextChangeAt then S.nextChangeAt = now + paced(rand(AFTER_LOAD_H[1], AFTER_LOAD_H[2])) end
		if not S.fogRollAt then S.fogRollAt = nextFogRoll(now) end
		if engineRain() > RAIN_SEEN then S.lastRainAt = now end
		if not S.regime then
			setRegime(weighted(engineRain() > WET_RAIN and REGIME_START_WET or REGIME_START_DRY), now, "start")
		end

		-- In the order things were due: asleep the looks are far apart and two can be due at once. One new weather per look.
		local done = false
		for _ = 1, 4 do
			local nextAt = S.locked and math.huge or S.nextChangeAt
			if now < math.min(S.regimeEndsAt, S.fogRollAt, nextAt) then break end
			if S.regimeEndsAt <= S.fogRollAt and S.regimeEndsAt <= nextAt then
				setRegime(weighted(regime().next), now, "after " .. S.regime, dueAt(S.regimeEndsAt, now))
			elseif S.fogRollAt <= nextAt then
				fogRoll(now)
				done = true
			else
				change(now, nil, dueAt(nextAt, now))
				done = true
			end
			if S.lastApplyAt == now then break end
		end
		if done then
			-- the weather has just been decided
		elseif S.rebuildDue and S.profile and now >= (S.blendEndsAt or 0) and indoors() then
			S.rebuildDue = false
			local okR, errR = call(EnvironmentModule and EnvironmentModule.RebuildClouds)
			log("%s  indoors: clouds rebuilt for %s%s", clock(now), S.profile, okR and "" or (" (ERROR " .. tostring(errR) .. ")"))
		elseif S.profile and now >= (S.blendEndsAt or 0) and now - (S.lastApplyAt or 0) >= REAPPLY_H then
			-- hold: reset vanilla's hold timer; same profile, so nothing visible happens
			if blendTo(S.profile, paced(1)) then S.lastApplyAt = now end
		end
		dzTick(now)
		if S.backoff then muRelease() else muHold() end
		if S.backoff then rwRelease() else rwTick(now) end
		cmTick(now)
		persist()
	end)
	if not ok then log("ERROR in tick: %s", tostring(err)) end
end

-- A timer belongs to one start of the loop (S.gen) and does nothing once that is over. It is never killed: timer ids start
-- again at 1 on a load, so an old id can be the new timer of another mod (findings §34).
local function later(ms, fn)
	local gen = S.gen
	Script.SetTimer(ms, function() if gen == S.gen then fn() end end)
end

local function loop()
	later(TICK_MS, function()
		tick()
		loop()
	end)
end

-- Exactly one loop: a new start ends the one before. Another mod may have killed our new timer by its number, so two
-- looks later start the loop again when it does not run.
local function startLoop()
	S.gen, S.ticks = (S.gen or 0) + 1, 0
	loop()
	for _, ms in ipairs({ 8000, 13000 }) do
		later(ms, function()
			if S.ticks > 0 then return end
			log("timer lost, started again")
			S.gen = S.gen + 1
			loop()
		end)
	end
end

-- Called on every game start and every save load (timers do not survive a load).
function M:OnGameplayStarted()
	local now = worldHours()
	dzClear(now, "save loaded")
	cmReset()
	S.blendStartAt = nil
	S.profile, S.lastTick, S.wasPaused, S.backoff, S.queue, S.rebuildDue = nil, nil, false, nil, nil, false
	S.regime, S.regimeEndsAt, S.lastRainAt, S.nextChangeAt, S.blendEndsAt, S.fogRollAt = nil, nil, nil, nil, nil, nil
	S.saved = {} -- the globals now hold the save's values, not our last writes (also while off: mw_on writes them all)
	S.lastRate, S.lastReal = nil, nil
	-- the save's schedule was made with the save's factor; a setting typed in this session comes in at the first tick
	if SAVE then
		if not S.paceTyped then S.paceSet = getGlobal("mw_pace") end
		S.pace = math.max(1, getGlobal("mw_pacef"))
		-- a fresh start of the game has not seen the clock yet: "auto" stays at the save's factor until it has
		if S.paceSet < 0 and not S.slow then S.slow = S.pace end
		-- the save's dice: the same save, the same weather to come. A save without them goes on with ours
		local d = { getGlobal("mw_dice1"), getGlobal("mw_dice2"), getGlobal("mw_dice3") }
		if d[1] > 0 and d[2] > 0 and d[3] > 0 then S.dice = d end
	end
	local restored = S.enabled and restore(now) or nil
	if not S.fogRollAt then S.fogRollAt = now and nextFogRoll(now) or nil end
	if not S.nextChangeAt then S.nextChangeAt = now and (now + paced(rand(AFTER_LOAD_H[1], AFTER_LOAD_H[2]))) or nil end
	if not S.enabled then persist() end -- as in mw_off: a save made while off holds no profile of ours
	startLoop()
	wsHold()
	log("gameplay started (%s), director %s", clock(now), S.enabled and "on" or "off")
	if restored then log("  from the save: %s", restored) end
	log("  next change %s", clock(S.nextChangeAt))
end

----------------------------------------------------------------------------------------------
-- Console
----------------------------------------------------------------------------------------------

local function words(line)
	local out = {}
	-- the console hands %line over wrapped in double quotes
	for w in tostring(line or ""):gsub('"', ""):gmatch("[^%s]+") do
		if not w:match("^%%") then out[#out + 1] = w end
	end
	return out
end

local function paceText()
	local p = S.paceSet or 0
	return p == 0 and "pace off" or string.format("pace %s = x%.3g", p < 0 and "auto" or "fixed", paceGoal())
end

function M.Status()
	local now = worldHours()
	local state
	if not S.enabled then state = "off (vanilla weather)"
	elseif timePaused() then state = "hands off (world time paused)"
	elseif S.backoff then state = "waiting (" .. S.backoff .. ")"
	elseif S.locked then state = "locked"
	else state = "running" end
	-- one short line each, so the console shows everything without cutting it off
	log("status: %s, now %s", state, clock(now))
	log("  situation %s until %s", S.regime or "-", clock(S.regimeEndsAt))
	log("  profile %s (%s)", S.profile or "unknown", S.profile and S.group or "-")
	log("  next change %s, last apply %s", clock(S.nextChangeAt), clock(S.lastApplyAt))
	log("  fog roll %s, flash steps left %d", clock(S.fogRollAt), S.queue and #S.queue or 0)
	log("  rain %.3f (engine %.3f), last rain %s", rain(), engineRain(), clock(S.lastRainAt))
	log("  clock x%.3g (game x%d), %s", clockRate() or 0, GAME_CLOCK, paceText())
	local d = S.dz
	log("  drizzle %s%s", S.drizzleOn and "on" or "off", d and string.format(": %s to %s, peak %.3f, now %s",
		clock(d.startAt), clock(d.outEnd), d.peak, S.dzLast and string.format("%.3f", S.dzLast) or "-") or ", none planned")
	log("  indoors %s, cloud rebuild %s", indoors() and "yes" or "no", S.rebuildDue and "pending" or "-")
	log("  cloud map %s, speed %s", S.muBase ~= nil and "uniform" or "standard",
		S.cmLast and string.format("%.0f", S.cmLast) or "base")
	log("  rain slant %s", S.rwLast and string.format("as wind %.1f m/s (real %.1f), cvar %.1f",
		S.rwNow or 0, gameWind() or 0, S.rwLast) or "vanilla")
	log("  wet shine %s", S.wsBase ~= nil and "on" or "off")
end

function M.SetLine(line)
	local a = words(line)
	local name, blendH = a[1], tonumber(a[2])
	if not name or not PROFILE[name] then
		local names = {}
		for n in pairs(PROFILE) do names[#names + 1] = n end
		table.sort(names)
		log("usage: mw_set <profile> [blend_h]\n  profiles: %s", table.concat(names, ", "))
		return
	end
	local now = worldHours()
	if not now then log("mw_set: no game time yet"); return end
	apply(name, math.max(0, blendH or paced(PROFILE[name].blend)), "mw_set", now)
	persist()
end

function M.Next()
	local now = worldHours()
	if not now then return end
	change(now, "mw_next")
	persist()
end

function M.Regime(line)
	local id = words(line)[1]
	local now = worldHours()
	if not id or not REGIME_BY_ID[id] or not now then
		log("usage: mw_regime <high|warm|cold|rear|inversion>\n  now %s until %s", S.regime or "-", clock(S.regimeEndsAt))
		return
	end
	setRegime(id, now, "mw_regime")
	persist()
end

function M.Lock(line)
	local v = words(line)[1]
	if v == nil then S.locked = not S.locked else S.locked = not (v == "0" or v == "off") end
	if S.locked then dzClear(worldHours(), "lock") end
	log("lock %s", S.locked and "on: current weather is held" or "off")
end

function M.Off()
	dzClear(worldHours(), "mw_off")
	cmReset()
	muRelease()
	rwRelease()
	wsRelease()
	S.blendStartAt = nil
	S.enabled, S.profile, S.backoff, S.queue = false, nil, nil, nil
	persist() -- a save made while off holds no profile of ours
	log("off: vanilla runs the weather again (it changes at its next hold timeout)")
end

function M.On()
	S.enabled = true
	local now = worldHours()
	S.profile, S.lastTick, S.wasPaused, S.queue = nil, now, false, nil
	S.fogRollAt = now and nextFogRoll(now) or nil
	S.nextChangeAt = now and (now + paced(rand(AFTER_LOAD_H[1], AFTER_LOAD_H[2]))) or nil
	startLoop()
	wsHold()
	persist()
	log("on: first change %s", clock(S.nextChangeAt))
end

-- mw_drizzle [on|off|now]: switch drizzle on or off, or start one now on the current profile
function M.Drizzle(line)
	local v = words(line)[1]
	local now = worldHours()
	if v == "off" or v == "0" then
		S.drizzleOn = false
		dzClear(now, "mw_drizzle off")
	elseif v == "on" or v == "1" then
		S.drizzleOn = true
	elseif v == "now" then
		if not now then log("mw_drizzle now: no game time yet"); return end
		if not S.enabled then log("mw_drizzle now: the director is off (mw_on)"); return end
		if S.locked then log("mw_drizzle now: the weather is locked (mw_lock 0)"); return end
		S.drizzleOn = true
		dzClear(now, "mw_drizzle now")
		local skyAt = now
		if not S.profile or DRIZZLE_PROFILE[S.profile] ~= "grey" then
			-- drizzle needs a grey sky without rain of its own: blend there quickly first
			local name = DRIZZLE_GREY[1 + math.floor(dice() * #DRIZZLE_GREY)]
			apply(name, paced(DRIZZLE_NOW_BLEND), "mw_drizzle now", now)
			if S.profile ~= name then return end -- the game refused the blend (apply logged it)
			S.dz = nil -- the roll apply may have made; the forced one below starts as soon as the sky is grey
			skyAt = S.blendEndsAt
		end
		dzPlan(now, S.profile, skyAt, S.nextChangeAt or now)
		return
	end
	log("drizzle %s (mw_drizzle on|off|now)", S.drizzleOn and "on" or "off")
end

-- mw_shine [on|off]: wet ground mirrors the sky
function M.Shine(line)
	local v = words(line)[1]
	if v == "off" or v == "0" then S.wsOff = true; wsRelease()
	elseif v == "on" or v == "1" then S.wsOff = false; wsHold() end
	log("wet shine %s (mw_shine on|off)", S.wsBase ~= nil and "on" or "off")
end

-- mw_pace [auto|off|1-15]: faster weather for a slow clock (time mods). Kept in the saves made from now on.
function M.Pace(line)
	local v = words(line)[1]
	local set = v == "auto" and -1 or v == "off" and 0 or tonumber(v)
	if set then
		S.paceSet, S.paceTyped = set > 0 and math.max(1, math.min(MAX_PACE, set)) or set < 0 and -1 or 0, true
		local r, now = clockRate(), worldHours()
		if r and r <= GAME_CLOCK then S.slow = GAME_CLOCK / r end
		if now then
			repace(now)
			persist()
		end
	end
	log("%s, the clock runs x%.3g (game x%d)", paceText(), clockRate() or 0, GAME_CLOCK)
	if set == nil then
		log("  mw_pace auto: weather as often as without a time mod")
		log("  mw_pace 1-%d: that many times faster, off: with the clock", MAX_PACE)
	end
end

System.AddCCommand("mw_pace", "MoodyWeather.Pace('%line')", "MoodyWeather: [auto|off|1-15] faster weather for a slow clock")
System.AddCCommand("mw_shine", "MoodyWeather.Shine('%line')", "MoodyWeather: [on|off] wet ground mirrors the sky")
System.AddCCommand("mw_drizzle", "MoodyWeather.Drizzle('%line')", "MoodyWeather: [on|off|now] drizzle on the grey, dry profiles")
System.AddCCommand("mw_status","MoodyWeather.Status()", "MoodyWeather: show director state")
System.AddCCommand("mw_set", "MoodyWeather.SetLine('%line')", "MoodyWeather: <profile> [blend_h] set weather now")
System.AddCCommand("mw_next", "MoodyWeather.Next()", "MoodyWeather: change to the next weather now")
System.AddCCommand("mw_regime", "MoodyWeather.Regime('%line')", "MoodyWeather: <high|warm|cold|rear|inversion> set the weather situation now")
System.AddCCommand("mw_lock", "MoodyWeather.Lock('%line')", "MoodyWeather: [0|1] hold the current weather")
System.AddCCommand("mw_off", "MoodyWeather.Off()", "MoodyWeather: hand weather back to vanilla")
System.AddCCommand("mw_on", "MoodyWeather.On()", "MoodyWeather: take weather over again")

local okL, errL = pcall(UIAction.RegisterEventSystemListener, M, "System", "OnGameplayStarted", "OnGameplayStarted")
if not okL then log("ERROR: cannot listen for OnGameplayStarted: %s", tostring(errL)) end
log("loaded: mw_status, mw_set, mw_next, mw_regime, mw_lock, mw_off, mw_on, mw_drizzle, mw_shine, mw_pace")
