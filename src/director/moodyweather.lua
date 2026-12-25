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
--     a load continues the weather the director had at that save instead of starting from "unknown".
--
--   * Drizzle: light rain through the engine's rain override on grey profiles without rain (DRIZZLE).
--   * MENU_RAIN (holding the rain over the player menu) is off: its UI element listeners ran on the
--     render thread and crashed the game's Lua (findings §28).
--
-- Console: mw_status, mw_set <profile> [blend_h], mw_next, mw_regime <id>, mw_lock [0|1], mw_off, mw_on,
--          mw_drizzle [on|off|now], mw_shine [on|off].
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
	{ id = "overcast", level = 4, hold = { 2, 4 },     profiles = { { "summer_overcast", 0.2, 2 }, { "summer_overcast_B", 0.2, 2 }, { "summer_overcast_C", 0.1, 2 } } },
	{ id = "showers",  level = 5, hold = { 1.5, 3.5 }, profiles = { { "cloudy_frequent_showers", 0.5, 1.5 }, { "cloudy_frequent_showers_B", 0.5, 1.5 } } },
	{ id = "brewing",  level = 5, hold = { 1, 2 },     profiles = { { "foggy_storm_no_rain", 1, 1 } } },
	{ id = "storm",    level = 6, hold = { 2, 4 },     profiles = { { "foggy_storm", 0.3, 1 }, { "foggy_storm_B", 0.2, 1 } } },
	-- a storm passing: the same dark, windy sky as `brewing`, but it only leads away from the storm.
	-- The rain trails the sky (findings §9), so it fades out under the dark sky on its own.
	{ id = "passing",  level = 5, hold = { 0.5, 1 },   profiles = { { "foggy_storm_no_rain", 1, 1 } } },
	-- a grey fog day (inversion): q_M48_foggy_no_rain has full day curves, fog 7, clouds 0.7, a dim sun
	-- (1500 at noon vs ~20000 overcast) and no rain; foggy_drizzly is the brighter, hazier variant.
	{ id = "fogday",   level = 3, hold = { 3, 6 },     regime = "inversion",
	  profiles = { { "q_M48_foggy_no_rain", 0.7, 2 }, { "foggy_drizzly", 0.3, 2 } } },
}

-- Transition weights between groups (Markov chain), before the time-of-day moods below.
-- Mostly one step, rarely two, never from clear straight into rain. Staying in a group picks
-- another variant. Storms mostly build up through `brewing` (dark sky and wind, no rain yet).
-- Check the long-run result with: python -I tools/weather_sim.py
-- `mist` is not in here: it only comes from the night fog roll (NIGHT_FOG below).
local NEXT = {
	clear    = { clear = 2, fair = 5, cloudy = 2, fogday = 1 },
	fair     = { clear = 3, fair = 2, cloudy = 5, overcast = 1, fogday = 1 },
	mist     = { clear = 2, fair = 5, cloudy = 3, fogday = 6 },
	cloudy   = { fair = 3, cloudy = 1.5, overcast = 3, showers = 1.2, brewing = 0.4, fogday = 2 },
	overcast = { cloudy = 3, overcast = 1, showers = 1.5, brewing = 2, fogday = 2 },
	showers  = { fair = 1.5, cloudy = 2.5, overcast = 1, showers = 0.7, brewing = 0.7, storm = 0.7 },
	brewing  = { storm = 6, showers = 2, overcast = 1 },
	storm    = { passing = 12, cloudy = 1, overcast = 1, showers = 2 },
	passing  = { fair = 0.5, cloudy = 3, overcast = 1.5, showers = 2 },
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
-- `profiles` (rain probability 0) is applied, with `chance` by weather situation. Then: wait
-- `delay` h after the blend, start at `floor` and ramp up to a peak in `level` over `rampIn` h (the
-- engine has no fade-in), hold `plateau` h, ramp down to `floor` over `rampOut` h, then -1 (the
-- engine fades the rest in seconds). Everything has to end before the next change; a shorter plateau
-- than `minPlateau` = no drizzle. An early change (front, fog roll, mw_set) ramps it down at once.
-- `floor` sits at the visible threshold: NPCs comment on rain as soon as the intensity is above 0,
-- even where the engine draws no rain yet (0.01 and below, findings §17), so the override never
-- stays in that invisible band. Sound from ~0.011, puddles at 0.03 after a few minutes; MoodyRain
-- sees p1.y = 8 x intensity.
local DRIZZLE = {
	profiles = { "cloudy_no_rain", "cloudy_no_rain_B", "cloudy_no_rain_C", "summer_overcast" },
	chance = { high = 0.04, warm = 0.45, cold = 0.15, rear = 0.3, inversion = 0.1 },
	level = { 0.015, 0.03 }, delay = { 0, 1 }, rampIn = { 0.3, 0.5 }, plateau = { 0.5, 2 },
	rampOut = { 0.2, 0.3 }, floor = 0.012, minPlateau = 0.3,
}
local RAIN_CVAR = "wh_env_RainIntensityOverride"
local DRIZZLE_NOW_BLEND = 0.25  -- mw_drizzle now on another profile: blend to a drizzle profile this fast (game h)

-- Rain over the player menu (map, inventory, character, journal; findings §20). While the menu is open
-- the game sets the rain override to 0 and restores the previous value when it closes. With vanilla's -1
-- the rain then rebuilds from 0 through the engine's rain filter: picture and sound take 5-15 s to come
-- back. So when the menu opens and the override is -1, the current rain is written as override; the game
-- restores that value, and `releaseMs` real ms after the menu closed it goes back to -1 (the filter carries
-- on from there). A drizzle or quest value needs nothing: the game restores it as it is. `elements`: the
-- menu's UI elements (any of them open = menu open). false = never.
local MENU_RAIN = {
	elements = { "ApseCharacter", "ApseCodexList", "ApseCraftingContent", "ApseCraftingList", "ApseInventoryInfo",
		"ApseInventoryList", "ApseMap", "ApseMapLegendList", "ApsePlayerInfo", "ApsePlayerList", "ApseQuestLogDiary",
		"ApseQuestLogList" },
	releaseMs = 1500,
}
-- Off (1.1.1): UIAction element listeners are called on the game's RenderThread, beside the Lua of the
-- main thread and the job workers; the race crashed the game with "PANIC: unprotected error during
-- Lua-API call" (findings §28). Never turn this back on through element listeners.
MENU_RAIN = false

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

-- Wet shine: wet paving, mud and puddles mirror the sky (findings §35). The curve of the game's own screen space reflections;
-- 1 is neutral, the game starts with 2. Dry ground does not change, so it stays on in every weather. nil = off.
local WET_SHINE = { cvar = "r_SSReflEnvBRDFPowWH", value = 1, base = 2 }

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
	         storm = 6, passing = 4.5, fogday = 0.5 },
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
-- mw_rain (world hours, 0 = none). A save without them (older version, mod newly installed) reads 0 = unknown.
-- false = never write or read them.
local SAVE = {
	version = 1,
	profiles = { "cloudless_sunny", "cloudless_sunny_B", "semicloudy_clear", "semicloudy_clear_B", "foggy_drizzly",
		"foggy_drizzly_B", "cloudy_no_rain", "cloudy_no_rain_B", "cloudy_no_rain_C", "summer_overcast",
		"summer_overcast_B", "summer_overcast_C", "cloudy_frequent_showers", "cloudy_frequent_showers_B",
		"foggy_storm_no_rain", "foggy_storm", "foggy_storm_B", "q_M48_foggy_no_rain" },
	groups = { "clear", "fair", "mist", "cloudy", "overcast", "showers", "brewing", "storm", "passing", "fogday" },
	regimes = { "high", "warm", "cold", "rear", "inversion" },
}

local TICK_MS = 5000            -- real-time poll; all decisions are in game hours
local REAPPLY_H = 1             -- re-apply the active profile this often (findings §1f)
local MAX_BLEND_H = 2           -- cap, stays below the shortest vanilla blend+hold (2.5 h)
local FAR_STEP_BLEND = 1.5      -- blend factor for a two-step change
local JUMP_H = 1                -- more game time than this between two ticks = time jump
local AFTER_LOAD_H = { 0.5, 2 } -- first change after a load
local AFTER_QUEST_H = { 2, 4 }  -- wait after a quest scene / time jump before changing
local SHORT_PAUSE_S = 60        -- shorter world time pauses (dialogues) keep profile and schedule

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

local function rand(lo, hi) return lo + math.random() * (hi - lo) end

local function weighted(map)
	local total = 0
	for _, w in pairs(map) do total = total + w end
	local r = math.random() * total
	local last
	for k, w in pairs(map) do
		last = k
		r = r - w
		if r <= 0 then return k end
	end
	return last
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

local function blendTo(name, blendH)
	local ok, err = call(EnvironmentModule and EnvironmentModule.BlendTimeOfDay, name, blendH * 3600, false)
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
-- S.menu         set of open player menu elements (MENU_RAIN)
-- S.menuHold     rain value we wrote to RAIN_CVAR for the menu (nil = none)
-- S.menuSeq      counter that cancels a pending menu release
-- S.menuStale    ticks with the menu taken as open but without the menu's override 0
-- S.saved        values last written to the save globals (SAVE), reset on every load

if S.enabled == nil then S.enabled = true end
if S.drizzleOn == nil then S.drizzleOn = true end
S.menu = S.menu or {}

local REGIME_BY_ID = {}
for _, r in ipairs(REGIMES) do REGIME_BY_ID[r.id] = r end

local function regime() return REGIME_BY_ID[S.regime] or REGIME_BY_ID.high end

----------------------------------------------------------------------------------------------
-- Drizzle (rain override)
----------------------------------------------------------------------------------------------

local DRIZZLE_PROFILE = {}
for _, n in ipairs(DRIZZLE.profiles) do DRIZZLE_PROFILE[n] = true end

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

-- Drizzle off at once (back-off, mw_off, lock, load): -1, but only if the value is still ours.
local function dzClear(now, why)
	if S.dzLast ~= nil then
		local cur = overrideNow()
		if cur ~= nil and math.abs(cur - S.dzLast) <= 0.0005 then
			pcall(System.SetCVar, RAIN_CVAR, -1)
			log("%s  drizzle off (%s)", clock(now), why)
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
	d.outFrom = S.dzLast or DRIZZLE.floor
	d.inEnd, d.holdEnd = now, now
	d.outEnd = now + rand(DRIZZLE.rampOut[1], DRIZZLE.rampOut[2])
	log("%s  drizzle ramps down (%s), off %s", clock(now), why, clock(d.outEnd))
end

-- Plan drizzle for a profile applied at `now` whose blend ends at `blendEnd` and that holds
-- until `changeAt`. `force` = mw_drizzle now: start now, no roll, push the next change if needed.
local function dzPlan(now, name, blendEnd, changeAt, force)
	if not S.drizzleOn or S.locked or S.dz or not DRIZZLE_PROFILE[name] then return false end
	if not force then
		local c = DRIZZLE.chance[S.regime or "high"] or 0
		if math.random() >= c then return false end
	end
	local startAt = force and now or (blendEnd + rand(DRIZZLE.delay[1], DRIZZLE.delay[2]))
	local rampIn = rand(DRIZZLE.rampIn[1], DRIZZLE.rampIn[2])
	local rampOut = rand(DRIZZLE.rampOut[1], DRIZZLE.rampOut[2])
	local plateau = rand(DRIZZLE.plateau[1], DRIZZLE.plateau[2])
	local room = changeAt - 0.1 - startAt - rampIn - rampOut
	if force and room < plateau then
		S.nextChangeAt = startAt + rampIn + plateau + rampOut + 0.1
		log("%s  drizzle (forced): next change moved to %s", clock(now), clock(S.nextChangeAt))
	elseif room < plateau then
		plateau = room
	end
	if plateau < DRIZZLE.minPlateau then
		log("%s  drizzle rolled but the hold is too short, skipped", clock(now))
		return false
	end
	local d = { startAt = startAt, peak = rand(DRIZZLE.level[1], DRIZZLE.level[2]) }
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
	local v
	if now >= d.outEnd then
		if S.dzLast ~= nil and dzWrite(-1, now) then log("%s  drizzle ended", clock(now)) end
		S.dz, S.dzLast = nil, nil
		return
	elseif now < d.inEnd then
		v = DRIZZLE.floor + (d.peak - DRIZZLE.floor) * (now - d.startAt) / math.max(d.inEnd - d.startAt, 0.01)
	elseif now < d.holdEnd then
		v = d.peak
	else
		local from = d.outFrom or d.peak
		v = from + (DRIZZLE.floor - from) * (now - d.holdEnd) / math.max(d.outEnd - d.holdEnd, 0.01)
	end
	if S.dzLast == nil and not d.started then
		d.started = true
		log("%s  drizzle starts (peak %.3f)", clock(now), d.peak)
	end
	if S.dzLast == nil or math.abs(v - S.dzLast) >= 0.0005 then dzWrite(v, now) end
end

----------------------------------------------------------------------------------------------
-- Rain over the player menu (MENU_RAIN)
----------------------------------------------------------------------------------------------

local function menuOpen() return next(S.menu) ~= nil end

-- Back to -1, but only if the value is still ours (a quest may have written its own meanwhile).
local function menuRelease(why)
	local hold = S.menuHold
	S.menuHold = nil
	if not hold then return end
	local cur = overrideNow()
	if cur ~= nil and math.abs(cur - hold) <= 0.0005 then
		pcall(System.SetCVar, RAIN_CVAR, -1)
		log("menu: rain %.3f held over the menu, released (%s)", hold, why)
	else
		log("menu: rain override now %s, set by the game, left alone (%s)", tostring(cur), why)
	end
end

local function menuShow(name)
	local first = not menuOpen()
	S.menu[name] = true
	if not first then return end
	S.menuSeq, S.menuStale = (S.menuSeq or 0) + 1, 0 -- reopened before the release: keep holding
	if S.menuHold or not S.enabled then return end
	local cur = overrideNow()
	if cur == nil or cur >= 0 then return end -- drizzle or quest value: the game restores it as it is
	local v = rain()
	if v <= 0 then return end
	local ok = pcall(System.SetCVar, RAIN_CVAR, v)
	if ok then S.menuHold = v end
end

local function menuHide(name)
	S.menu[name] = nil
	if menuOpen() or not S.menuHold then return end
	S.menuSeq = (S.menuSeq or 0) + 1
	local seq = S.menuSeq
	Script.SetTimer(MENU_RAIN.releaseMs, function()
		if seq == S.menuSeq and not menuOpen() then menuRelease("menu closed") end
	end)
end

-- Enter a weather situation now. A front with `kick` pulls the next change closer.
local function setRegime(id, now, why)
	local r = REGIME_BY_ID[id]
	S.regime, S.regimeEndsAt = id, now + rand(r.len[1], r.len[2])
	-- no kick when the weather already belongs to the new situation (fog day at an inversion's start)
	local already = S.profile and S.group and GROUP_BY_ID[S.group].regime == id
	if r.kick and S.nextChangeAt and not S.locked and not S.backoff and not already then
		S.nextChangeAt = math.min(S.nextChangeAt, now + rand(r.kick[1], r.kick[2]))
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
		if wait <= 12 then return math.max(wait, g.hold[1]) end
	end
	return math.min(rand(g.hold[1], g.hold[2]) * moodAt(startAt).hold * regime().hold, MAX_HOLD_H)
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
	if not RAIN_WIND or not S.group or not RAIN_WIND.wind[S.group] then return rwRelease() end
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
-- (`holdH` given = fixed hold, otherwise from the group and mood).
local function apply(name, blendH, reason, now, holdH, groupId)
	local info = PROFILE[name]
	local g = GROUP_BY_ID[groupId or info.group]
	local hold = holdH or holdFor(g, now + blendH)
	-- a running drizzle ramps down first: the new profile may rain itself (no overlap, PLAN step 1)
	dzEnd(now, "weather change")
	if not blendTo(name, blendH) then
		-- try again later, not on every tick (the error would fill the log every few seconds)
		S.queue = nil
		S.nextChangeAt = now + 0.5
		log("%s  next try %s", clock(now), clock(S.nextChangeAt))
		return
	end
	local from = S.profile or "unknown"
	S.profile, S.group = name, g.id
	S.lastApplyAt = now
	S.blendEndsAt = now + blendH
	S.blendStartAt = blendH > 0 and now or nil
	S.nextChangeAt = S.blendEndsAt + hold
	S.backoff = nil
	S.rebuildDue = REBUILD_INDOORS
	log("%s  %s -> %s (%s, %s, %s, blend %.1f h, hold %.1f h, next %s)",
		clock(now), from, name, reason, S.regime or "-", moodAt(now).name, blendH, hold, clock(S.nextChangeAt))
	dzPlan(now, name, S.blendEndsAt, S.nextChangeAt)
end

local function farBlend(name, fromGroup, toGroup)
	local blendH = PROFILE[name].blend
	if fromGroup and math.abs(GROUP_BY_ID[toGroup].level - GROUP_BY_ID[fromGroup].level) >= 2 then
		blendH = blendH * FAR_STEP_BLEND
	end
	return math.min(blendH, MAX_BLEND_H)
end

-- Next step of a running flash storm.
local function flashStep(now, reason)
	local step = table.remove(S.queue, 1)
	if #S.queue == 0 then S.queue = nil end
	local name = pickProfile(step[1], S.profile)
	apply(name, step[2], reason or ("flash storm: " .. step[1]), now, rand(step[3][1], step[3][2]), step[1])
end

local function change(now, reason)
	if S.queue then return flashStep(now, reason) end
	local fromGroup = S.profile and S.group
	local r = regime()
	if fromGroup and FLASH.from[fromGroup] and inWindow(hourOf(now), FLASH.window[1], FLASH.window[2])
		and math.random() < FLASH.chance * r.flash then
		S.queue = {}
		for i, st in ipairs(FLASH.steps) do S.queue[i] = st end
		return flashStep(now, reason)
	end
	local mood = moodAt(now)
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
	apply(name, farBlend(name, fromGroup, toGroup), reason or ((fromGroup or "unknown") .. "->" .. toGroup), now, nil, toGroup)
end

-- Once per night: maybe turn to mist. Missed rolls (load, time jump) are skipped, never late.
local function fogRoll(now)
	local due = S.fogRollAt
	-- next night, not later the same night: the random time can land after `now` again
	S.fogRollAt = nextFogRoll(now)
	if S.fogRollAt - due < 12 then S.fogRollAt = S.fogRollAt + 24 end
	if now - due > 0.5 or S.locked or S.backoff then return end
	local fromGroup = S.profile and S.group
	if fromGroup == "mist" or (not fromGroup and engineRain() > WET_RAIN) then return end
	local wet = S.lastRainAt and now - S.lastRainAt <= WET_GROUND_H
	local chance = math.min(1, (NIGHT_FOG.chance[fromGroup or "unknown"] or 0) * regime().fog * (wet and WET_GROUND_FOG or 1))
	if math.random() >= chance then
		log("%s  night fog roll: no fog (%s, %s%s, chance %.0f%%)", clock(now), fromGroup or "unknown",
			S.regime or "-", wet and ", wet ground" or "", chance * 100)
		return
	end
	S.queue = nil
	local name = pickProfile("mist", S.profile)
	apply(name, farBlend(name, fromGroup, "mist"),
		string.format("night fog%s, chance %.0f%%", wet and " on wet ground" or "", chance * 100), now)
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
	local cur = {
		mw_v = SAVE.version,
		mw_prof = S.profile and SAVE_IX.profiles[S.profile] or 0,
		mw_grp = S.profile and SAVE_IX.groups[S.group] or 0,
		mw_reg = S.regime and SAVE_IX.regimes[S.regime] or 0,
		mw_regend = S.regime and S.regimeEndsAt or 0,
		mw_next = S.nextChangeAt or 0,
		mw_blend = S.blendEndsAt or 0,
		mw_rain = S.lastRainAt or 0,
	}
	S.saved = S.saved or {}
	for k, v in pairs(cur) do
		if S.saved[k] == nil or math.abs(S.saved[k] - v) > 0.001 then
			local ok = call(Variables and Variables.SetGlobal, k, v)
			if ok then S.saved[k] = v end
		end
	end
end

-- Read the state the loaded save holds. The situation comes back whenever it is there; the profile only
-- when its schedule fits the save's clock (a save made right after a time jump, before the director saw it,
-- holds a stale schedule). Returns a short text for the log, nil = nothing usable (state stays unknown).
local function restore(now)
	S.saved = {} -- the globals now hold the save's values, not our last writes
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
	local name, grp = SAVE.profiles[getGlobal("mw_prof")], SAVE.groups[getGlobal("mw_grp")]
	local nextAt, blendEnd = getGlobal("mw_next"), getGlobal("mw_blend")
	if name and PROFILE[name] and grp and GROUP_BY_ID[grp]
		and nextAt >= now - JUMP_H and nextAt - now <= MAX_HOLD_H + MAX_BLEND_H + 1 then
		S.profile, S.group, S.nextChangeAt = name, grp, nextAt
		S.blendEndsAt = blendEnd > 0 and math.min(blendEnd, now + MAX_BLEND_H) or now
		if now < S.blendEndsAt and not timePaused() then
			-- saved during a blend: blend on to the same profile for the rest of it
			blendTo(name, S.blendEndsAt - now)
			S.blendStartAt, S.lastApplyAt = now, now
		else
			-- re-apply on the first tick: resets vanilla's hold timer and makes sure the profile is ours
			S.lastApplyAt = now - REAPPLY_H
		end
		got[#got + 1] = string.format("%s (%s)", name, grp)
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

-- Let go of our profile and wait: the weather now belongs to a quest (or vanilla).
local function backOff(now, why, waitRange)
	dzClear(now, "back off")
	muRelease()
	rwRelease()
	S.profile, S.queue = nil, nil
	S.fogRollAt = nextFogRoll(now)
	S.nextChangeAt = now + rand(waitRange[1], waitRange[2])
	S.backoff = why
	log("%s  back off: %s, next change %s", clock(now), why, clock(S.nextChangeAt))
end

----------------------------------------------------------------------------------------------
-- Loop
----------------------------------------------------------------------------------------------

local function tick()
	S.timer = nil
	local ok, err = pcall(function()
		local now = worldHours()
		if not now or not S.enabled then return end

		-- player menu open: it owns the rain override (writes 0, restores it on close), so drizzle and
		-- back-off must not touch it; time keeps running, so no time jump is seen afterwards
		if menuOpen() then
			-- the open menu always shows override 0; two ticks without it = a missed OnHide
			S.menuStale = overrideNow() == 0 and 0 or (S.menuStale or 0) + 1
			if S.menuStale < 2 then
				S.lastTick = now
				return
			end
			log("%s  menu: no menu rain override seen, menu taken as closed", clock(now))
			S.menu, S.menuStale = {}, 0
			menuRelease("menu state lost")
		end

		if timePaused() then
			if not S.wasPaused then
				log("%s  world time paused (dialogue or quest scene), hands off", clock(now))
				S.pausedTicks = 0
			end
			S.wasPaused, S.lastTick = true, now
			S.pausedTicks = (S.pausedTicks or 0) + 1
			-- longer than a dialogue = a quest scene: our drizzle must not rain into it (the scene's weather wins)
			if (S.dz or S.dzLast ~= nil) and S.pausedTicks * TICK_MS / 1000 > SHORT_PAUSE_S then
				dzClear(now, "quest scene")
			end
			if S.pausedTicks * TICK_MS / 1000 > SHORT_PAUSE_S then muRelease(); rwRelease() end
			return
		end
		local jumped = S.lastTick and (now - S.lastTick > JUMP_H or now < S.lastTick)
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
		S.lastTick = now
		if not S.nextChangeAt then S.nextChangeAt = now + rand(AFTER_LOAD_H[1], AFTER_LOAD_H[2]) end
		if not S.fogRollAt then S.fogRollAt = nextFogRoll(now) end
		if engineRain() > RAIN_SEEN then S.lastRainAt = now end
		if not S.regime then
			setRegime(weighted(engineRain() > WET_RAIN and REGIME_START_WET or REGIME_START_DRY), now, "start")
		elseif now >= S.regimeEndsAt then
			setRegime(weighted(regime().next), now, "after " .. S.regime)
		end

		if now >= S.fogRollAt then
			fogRoll(now)
		elseif now >= S.nextChangeAt and not S.locked then
			change(now)
		elseif S.rebuildDue and S.profile and now >= (S.blendEndsAt or 0) and indoors() then
			S.rebuildDue = false
			local okR, errR = call(EnvironmentModule and EnvironmentModule.RebuildClouds)
			log("%s  indoors: clouds rebuilt for %s%s", clock(now), S.profile, okR and "" or (" (ERROR " .. tostring(errR) .. ")"))
		elseif S.profile and now >= (S.blendEndsAt or 0) and now - (S.lastApplyAt or 0) >= REAPPLY_H then
			-- hold: reset vanilla's hold timer; same profile, so nothing visible happens
			if blendTo(S.profile, 1) then S.lastApplyAt = now end
		end
		-- until its release the override holds our menu value: drizzle would take it for a quest's and hand off
		if not S.menuHold then dzTick(now) end
		if S.backoff then muRelease() else muHold() end
		if S.backoff then rwRelease() else rwTick(now) end
		cmTick(now)
		persist()
	end)
	if not ok then log("ERROR in tick: %s", tostring(err)) end
	S.timer = Script.SetTimer(TICK_MS, tick)
end

local function startTimer()
	if S.timer then pcall(Script.KillTimer, S.timer) end
	S.timer = Script.SetTimer(TICK_MS, tick)
end

-- Called on every game start and every save load (timers do not survive a load).
function M:OnGameplayStarted()
	local now = worldHours()
	-- a load from the menu: maybe no OnHide, and the release timer is gone
	S.menu, S.menuSeq, S.menuStale = {}, (S.menuSeq or 0) + 1, 0
	menuRelease("save loaded")
	dzClear(now, "save loaded")
	cmReset()
	S.blendStartAt = nil
	S.profile, S.lastTick, S.wasPaused, S.backoff, S.queue, S.rebuildDue = nil, nil, false, nil, nil, false
	S.regime, S.regimeEndsAt, S.lastRainAt, S.nextChangeAt, S.blendEndsAt = nil, nil, nil, nil, nil
	local restored = S.enabled and restore(now) or nil
	S.fogRollAt = now and nextFogRoll(now) or nil
	if not S.profile then S.nextChangeAt = now and (now + rand(AFTER_LOAD_H[1], AFTER_LOAD_H[2])) or nil end
	startTimer()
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
	apply(name, math.max(0, blendH or PROFILE[name].blend), "mw_set", now)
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
	S.nextChangeAt = now and (now + rand(AFTER_LOAD_H[1], AFTER_LOAD_H[2])) or nil
	if not S.timer then startTimer() end
	wsHold()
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
		if not S.profile or not DRIZZLE_PROFILE[S.profile] then
			-- drizzle needs a grey sky without rain of its own: blend there quickly first
			local name = DRIZZLE.profiles[math.random(#DRIZZLE.profiles)]
			apply(name, DRIZZLE_NOW_BLEND, "mw_drizzle now", now)
			if S.profile ~= name then return end -- the game refused the blend (apply logged it)
			S.dz = nil -- the roll apply may have made; the forced one below starts now
		end
		dzPlan(now, S.profile, now, S.nextChangeAt or now, true)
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
if MENU_RAIN then
	for _, e in ipairs(MENU_RAIN.elements) do
		M["MenuShow_" .. e] = function() menuShow(e) end
		M["MenuHide_" .. e] = function() menuHide(e) end
		local ok1 = pcall(UIAction.RegisterElementListener, M, e, -1, "OnShow", "MenuShow_" .. e)
		local ok2 = pcall(UIAction.RegisterElementListener, M, e, -1, "OnHide", "MenuHide_" .. e)
		if not (ok1 and ok2) then log("ERROR: cannot listen for menu element %s", e) end
	end
end
log("loaded: mw_status, mw_set, mw_next, mw_regime, mw_lock, mw_off, mw_on, mw_drizzle, mw_shine")
