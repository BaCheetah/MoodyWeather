-- MoodyWeather: weather director for Kingdom Come: Deliverance II.
-- Replaces vanilla's independent random weather with a chain that develops
-- (clear -> fair -> cloudy -> overcast -> showers -> drizzle -> storm and back),
-- blends every change softly and backs off whenever a quest holds the scene.
--
-- How it works (measured facts: docs/findings-phase0.md):
--   * EnvironmentModule.BlendTimeOfDay(profile, blendGameSeconds, false), no RebuildClouds:
--     soft change, clouds drift in (§1b).
--   * Vanilla changes the profile when the profile's own hold timer runs out (§1e).
--     Re-applying our profile every game hour resets that timer and holds it (§1f).
--   * Quest scenes pause world time (Calendar.IsWorldTimePaused), cutscenes jump it (§1d).
--     Then we touch nothing and wait a while afterwards.
--   * Timers die when a save is loaded (§1d): re-armed on every OnGameplayStarted.
--
-- Console: mw_status, mw_set <profile> [blend_h], mw_next, mw_lock [0|1], mw_off, mw_on.
-- Log tag in kcd.log: [MoodyWeather].

MoodyWeather = MoodyWeather or {}
local M = MoodyWeather

----------------------------------------------------------------------------------------------
-- Tuning (everything that shapes the weather lives here)
----------------------------------------------------------------------------------------------

-- Groups from clear to stormy. `profiles`: vanilla profile name, weight (vanilla Priority),
-- blend (vanilla BlendTime, game hours). `hold`: how long the group stays, game hours (min, max).
local GROUPS = {
	{ id = "clear",    hold = { 4, 9 },   profiles = { { "cloudless_sunny", 0.2, 1.5 }, { "cloudless_sunny_B", 0.4, 1.5 } } },
	{ id = "fair",     hold = { 3, 7 },   profiles = { { "semicloudy_clear", 0.5, 1.5 }, { "semicloudy_clear_B", 0.6, 1.5 } } },
	{ id = "cloudy",   hold = { 2, 5 },   profiles = { { "cloudy_no_rain", 0.5, 1.5 }, { "cloudy_no_rain_B", 0.6, 1.5 }, { "cloudy_no_rain_C", 0.2, 1 } } },
	{ id = "overcast", hold = { 2, 4 },   profiles = { { "summer_overcast", 0.2, 2 }, { "summer_overcast_B", 0.2, 2 }, { "summer_overcast_C", 0.1, 2 } } },
	{ id = "showers",  hold = { 1.5, 3.5 }, profiles = { { "cloudy_frequent_showers", 0.5, 1.5 }, { "cloudy_frequent_showers_B", 0.5, 1.5 } } },
	{ id = "drizzle",  hold = { 1.5, 3.5 }, profiles = { { "foggy_drizzly", 0.1, 1.5 } } },
	{ id = "storm",    hold = { 1.5, 3 }, profiles = { { "foggy_storm", 0.3, 1 }, { "foggy_storm_B", 0.2, 1 } } },
}

-- Transition weights between groups (Markov chain). Mostly one step, rarely two,
-- never from clear straight into rain. Staying in a group picks another variant.
-- Long-run share of game time with these weights and holds (python -I tools/chain_stats.py):
--   clear 17 %, fair 23 %, cloudy 19 %, overcast 16 %, showers 13 %, drizzle 6 %, storm 7 %
--   -> a change every ~5 game hours, a storm every ~2 game days.
-- Vanilla priorities for comparison: storm ~10 %, clear ~12 % of rolls.
local NEXT = {
	clear    = { clear = 3, fair = 5, cloudy = 1 },
	fair     = { clear = 4, fair = 2, cloudy = 3, overcast = 1 },
	cloudy   = { fair = 3, cloudy = 1, overcast = 3, showers = 2 },
	overcast = { cloudy = 2, overcast = 1, showers = 2, drizzle = 1, storm = 2 },
	showers  = { fair = 1, cloudy = 2, overcast = 1, showers = 1, drizzle = 1, storm = 3 },
	drizzle  = { cloudy = 2, overcast = 2, showers = 2, drizzle = 1, storm = 1 },
	storm    = { cloudy = 1, overcast = 2, showers = 3, drizzle = 2 },
}

-- Where to start when the current weather is unknown (after a load or a quest scene).
local START_DRY = { fair = 3, cloudy = 3, overcast = 1 }
local START_WET = { overcast = 1, showers = 3, drizzle = 1 }
local WET_RAIN = 0.3            -- rain intensity above which "unknown" counts as wet

local TICK_MS = 5000            -- real-time poll; all decisions are in game hours
local REAPPLY_H = 1             -- re-apply the active profile this often (findings §1f)
local MAX_BLEND_H = 2           -- cap, stays below the shortest vanilla blend+hold (2.5 h)
local FAR_STEP_BLEND = 1.5      -- blend factor for a two-step change
local JUMP_H = 1                -- more game time than this between two ticks = time jump
local AFTER_LOAD_H = { 0.5, 2 } -- first change after a load
local AFTER_QUEST_H = { 2, 4 }  -- wait after a quest scene / time jump before changing

----------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------

local function log(fmt, ...)
	local ok, msg = pcall(string.format, fmt, ...)
	System.LogAlways("[MoodyWeather] " .. (ok and msg or tostring(fmt)))
end

local GROUP_BY_ID, GROUP_INDEX, PROFILE = {}, {}, {}
for i, g in ipairs(GROUPS) do
	GROUP_BY_ID[g.id], GROUP_INDEX[g.id] = g, i
	for _, p in ipairs(g.profiles) do PROFILE[p[1]] = { group = g.id, weight = p[2], blend = p[3] } end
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

local function timePaused()
	local ok, p = call(Calendar and Calendar.IsWorldTimePaused)
	return ok and p == true
end

local function rain()
	local ok, r = call(EnvironmentModule and EnvironmentModule.GetRainIntensity)
	return ok and tonumber(r) or 0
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
-- S.backoff      text: why we are waiting (nil = not waiting)
-- S.locked       true = no changes, keep holding the current profile
-- S.enabled      false = hands off, vanilla runs the weather

if S.enabled == nil then S.enabled = true end

local function pickProfile(groupId, avoid)
	local g = GROUP_BY_ID[groupId]
	local choices = {}
	for _, p in ipairs(g.profiles) do
		if p[1] ~= avoid or #g.profiles == 1 then choices[p[1]] = p[2] end
	end
	return weighted(choices)
end

-- Apply a profile now and schedule the next change after its blend + a random hold.
local function apply(name, blendH, reason, now)
	local info = PROFILE[name]
	local g = GROUP_BY_ID[info.group]
	local hold = rand(g.hold[1], g.hold[2])
	if not blendTo(name, blendH) then return end
	local from = S.profile or "unknown"
	S.profile = name
	S.lastApplyAt = now
	S.blendEndsAt = now + blendH
	S.nextChangeAt = S.blendEndsAt + hold
	S.backoff = nil
	log("%s  %s -> %s (%s, blend %.1f h, hold %.1f h, next %s)",
		clock(now), from, name, reason, blendH, hold, clock(S.nextChangeAt))
end

local function change(now, reason)
	local fromGroup = S.profile and PROFILE[S.profile].group
	local toGroup
	if fromGroup then
		toGroup = weighted(NEXT[fromGroup])
	else
		toGroup = weighted(rain() > WET_RAIN and START_WET or START_DRY)
	end
	local name = pickProfile(toGroup, S.profile)
	local blendH = PROFILE[name].blend
	if fromGroup and math.abs(GROUP_INDEX[toGroup] - GROUP_INDEX[fromGroup]) >= 2 then
		blendH = blendH * FAR_STEP_BLEND
	end
	blendH = math.min(blendH, MAX_BLEND_H)
	apply(name, blendH, reason or ((fromGroup or "unknown") .. "->" .. toGroup), now)
end

-- Let go of our profile and wait: the weather now belongs to a quest (or vanilla).
local function backOff(now, why, waitRange)
	S.profile = nil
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

		if timePaused() then
			if not S.wasPaused then log("%s  world time paused (quest scene), hands off", clock(now)) end
			S.wasPaused, S.lastTick = true, now
			return
		end
		if S.wasPaused then
			S.wasPaused = false
			backOff(now, "quest scene ended", AFTER_QUEST_H)
		elseif S.lastTick and (now - S.lastTick > JUMP_H or now < S.lastTick) then
			backOff(now, string.format("time jump %+.1f h", now - S.lastTick), AFTER_QUEST_H)
		end
		S.lastTick = now
		if not S.nextChangeAt then S.nextChangeAt = now + rand(AFTER_LOAD_H[1], AFTER_LOAD_H[2]) end

		if now >= S.nextChangeAt and not S.locked then
			change(now)
		elseif S.profile and now >= (S.blendEndsAt or 0) and now - (S.lastApplyAt or 0) >= REAPPLY_H then
			-- hold: reset vanilla's hold timer; same profile, so nothing visible happens
			if blendTo(S.profile, 1) then S.lastApplyAt = now end
		end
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
	S.profile, S.lastTick, S.wasPaused, S.backoff = nil, nil, false, nil
	S.nextChangeAt = now and (now + rand(AFTER_LOAD_H[1], AFTER_LOAD_H[2])) or nil
	startTimer()
	log("gameplay started (%s), director %s, first change %s",
		clock(now), S.enabled and "on" or "off", clock(S.nextChangeAt))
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
	log("status: %s | now %s | profile %s (%s) | next change %s | last apply %s | rain %.2f",
		state, clock(now), S.profile or "unknown", S.profile and PROFILE[S.profile].group or "-",
		clock(S.nextChangeAt), clock(S.lastApplyAt), rain())
end

function M.SetLine(line)
	local a = words(line)
	local name, blendH = a[1], tonumber(a[2])
	if not name or not PROFILE[name] then
		local names = {}
		for n in pairs(PROFILE) do names[#names + 1] = n end
		table.sort(names)
		log("usage: mw_set <profile> [blend_h]; profiles: %s", table.concat(names, ", "))
		return
	end
	local now = worldHours()
	if not now then log("mw_set: no game time yet"); return end
	apply(name, math.max(0, blendH or PROFILE[name].blend), "mw_set", now)
end

function M.Next()
	local now = worldHours()
	if not now then return end
	change(now, "mw_next")
end

function M.Lock(line)
	local v = words(line)[1]
	if v == nil then S.locked = not S.locked else S.locked = not (v == "0" or v == "off") end
	log("lock %s", S.locked and "on: current weather is held" or "off")
end

function M.Off()
	S.enabled, S.profile, S.backoff = false, nil, nil
	log("off: vanilla runs the weather again (it changes at its next hold timeout)")
end

function M.On()
	S.enabled = true
	local now = worldHours()
	S.profile, S.lastTick, S.wasPaused = nil, now, false
	S.nextChangeAt = now and (now + rand(AFTER_LOAD_H[1], AFTER_LOAD_H[2])) or nil
	if not S.timer then startTimer() end
	log("on: first change %s", clock(S.nextChangeAt))
end

System.AddCCommand("mw_status", "MoodyWeather.Status()", "MoodyWeather: show director state")
System.AddCCommand("mw_set", "MoodyWeather.SetLine('%line')", "MoodyWeather: <profile> [blend_h] set weather now")
System.AddCCommand("mw_next", "MoodyWeather.Next()", "MoodyWeather: change to the next weather now")
System.AddCCommand("mw_lock", "MoodyWeather.Lock('%line')", "MoodyWeather: [0|1] hold the current weather")
System.AddCCommand("mw_off", "MoodyWeather.Off()", "MoodyWeather: hand weather back to vanilla")
System.AddCCommand("mw_on", "MoodyWeather.On()", "MoodyWeather: take weather over again")

local okL, errL = pcall(UIAction.RegisterEventSystemListener, M, "System", "OnGameplayStarted", "OnGameplayStarted")
if not okL then log("ERROR: cannot listen for OnGameplayStarted: %s", tostring(errL)) end
log("loaded: mw_status, mw_set, mw_next, mw_lock, mw_off, mw_on")
