-- MoodyWeather: weather director for Kingdom Come: Deliverance II.
-- Replaces vanilla's independent random weather with a chain that develops
-- (clear -> fair -> cloudy -> overcast -> showers -> storm and back) with a daily rhythm
-- (morning mist that burns off, afternoon storms that build up, quiet nights),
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

-- Weather groups. `level`: 1 clear .. 6 storm, a change of 2+ levels blends longer.
-- `profiles`: vanilla profile name, weight, blend (vanilla BlendTime, game hours).
-- `hold`: how long the group stays, game hours (min, max).
-- `holdUntil`: instead of a duration, the group ends at a clock time (random between the two hours);
--   used for morning mist that burns off by mid-morning.
local GROUPS = {
	{ id = "clear",    level = 1, hold = { 4, 9 },     profiles = { { "cloudless_sunny", 0.2, 1.5 }, { "cloudless_sunny_B", 0.4, 1.5 } } },
	{ id = "fair",     level = 2, hold = { 3, 7 },     profiles = { { "semicloudy_clear", 0.5, 1.5 }, { "semicloudy_clear_B", 0.6, 1.5 } } },
	{ id = "mist",     level = 2, hold = { 0.5, 1 },   holdUntil = { 8.5, 10.5 }, profiles = { { "foggy_drizzly_B", 0.85, 1.5 }, { "foggy_drizzly", 0.15, 1.5 } } },
	{ id = "cloudy",   level = 3, hold = { 2, 5 },     profiles = { { "cloudy_no_rain", 0.5, 1.5 }, { "cloudy_no_rain_B", 0.6, 1.5 }, { "cloudy_no_rain_C", 0.2, 1 } } },
	{ id = "overcast", level = 4, hold = { 2, 4 },     profiles = { { "summer_overcast", 0.2, 2 }, { "summer_overcast_B", 0.2, 2 }, { "summer_overcast_C", 0.1, 2 } } },
	{ id = "showers",  level = 5, hold = { 1.5, 3.5 }, profiles = { { "cloudy_frequent_showers", 0.5, 1.5 }, { "cloudy_frequent_showers_B", 0.5, 1.5 } } },
	{ id = "brewing",  level = 5, hold = { 1, 2 },     profiles = { { "foggy_storm_no_rain", 1, 1 } } },
	{ id = "storm",    level = 6, hold = { 2, 4 },     profiles = { { "foggy_storm", 0.3, 1 }, { "foggy_storm_B", 0.2, 1 } } },
}

-- Transition weights between groups (Markov chain), before the time-of-day moods below.
-- Mostly one step, rarely two, never from clear straight into rain. Staying in a group picks
-- another variant. Storms mostly build up through `brewing` (dark sky and wind, no rain yet).
-- Check the long-run result with: python -I tools/weather_sim.py
local NEXT = {
	clear    = { clear = 3, fair = 5, cloudy = 1, mist = 1 },
	fair     = { clear = 3, fair = 2, cloudy = 4, overcast = 1, mist = 1 },
	mist     = { clear = 2, fair = 5, cloudy = 2 },
	cloudy   = { fair = 3, cloudy = 1, overcast = 3, showers = 2, brewing = 0.5, mist = 1 },
	overcast = { cloudy = 2, overcast = 1, showers = 2, brewing = 3, mist = 1 },
	showers  = { fair = 1, cloudy = 2, overcast = 1, showers = 1, brewing = 1, storm = 1 },
	brewing  = { storm = 6, showers = 2, overcast = 1 },
	storm    = { cloudy = 1, overcast = 2, showers = 4 },
}

-- Time-of-day moods: multipliers on the transition weights (by target group) and on the hold.
-- The window is taken at the hour a change happens. Windows wrap around midnight.
local MOODS = {
	{ name = "night",        from = 22, to = 1,  hold = 1.5, mult = { mist = 0, brewing = 0.4, storm = 0.5 } },
	{ name = "before dawn",  from = 1,  to = 5,  hold = 1,   mult = { mist = 10, brewing = 0.3, storm = 0.5 } },
	{ name = "morning",      from = 5,  to = 9,  hold = 1,   mult = { mist = 5, brewing = 0.3, storm = 0.5 } },
	{ name = "late morning", from = 9,  to = 12, hold = 1,   mult = { mist = 0, cloudy = 1.5, overcast = 1.3, brewing = 1.5 } },
	{ name = "afternoon",    from = 12, to = 18, hold = 0.8, mult = { mist = 0, clear = 0.6, cloudy = 1.3, overcast = 1.5, brewing = 5, storm = 2, showers = 1.3 } },
	{ name = "evening",      from = 18, to = 22, hold = 1,   mult = { mist = 0, clear = 1.5, fair = 1.2, brewing = 0.5, storm = 1.5 } },
}

-- Where to start when the current weather is unknown (after a load or a quest scene).
local START_DRY = { fair = 3, cloudy = 3, overcast = 1, mist = 1 }
local START_WET = { overcast = 1, showers = 3, brewing = 1 }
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

local GROUP_BY_ID, PROFILE = {}, {}
for _, g in ipairs(GROUPS) do
	GROUP_BY_ID[g.id] = g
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

local function hourOf(t) return t - math.floor(t / 24) * 24 end

local function moodAt(t)
	local h = hourOf(t)
	for _, m in ipairs(MOODS) do
		if (m.from <= m.to and h >= m.from and h < m.to) or (m.from > m.to and (h >= m.from or h < m.to)) then
			return m
		end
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

-- Hold time for a group starting at `startAt`: a random duration shaped by the mood, or,
-- for `holdUntil` groups, until the next occurrence of a random clock time.
local function holdFor(g, startAt)
	if g.holdUntil then
		local untilH = rand(g.holdUntil[1], g.holdUntil[2])
		local wait = untilH - hourOf(startAt)
		if wait < 0 then wait = wait + 24 end
		if wait <= 12 then return math.max(wait, g.hold[1]) end
	end
	return rand(g.hold[1], g.hold[2]) * moodAt(startAt).hold
end

-- Apply a profile now and schedule the next change after its blend + a hold.
local function apply(name, blendH, reason, now)
	local info = PROFILE[name]
	local g = GROUP_BY_ID[info.group]
	local hold = holdFor(g, now + blendH)
	if not blendTo(name, blendH) then return end
	local from = S.profile or "unknown"
	S.profile = name
	S.lastApplyAt = now
	S.blendEndsAt = now + blendH
	S.nextChangeAt = S.blendEndsAt + hold
	S.backoff = nil
	log("%s  %s -> %s (%s, %s, blend %.1f h, hold %.1f h, next %s)",
		clock(now), from, name, reason, moodAt(now).name, blendH, hold, clock(S.nextChangeAt))
end

local function change(now, reason)
	local fromGroup = S.profile and PROFILE[S.profile].group
	local mood = moodAt(now)
	local base = fromGroup and NEXT[fromGroup] or (rain() > WET_RAIN and START_WET or START_DRY)
	local toGroup = weighted(moodWeights(base, mood))
	local name = pickProfile(toGroup, S.profile)
	local blendH = PROFILE[name].blend
	if fromGroup and math.abs(GROUP_BY_ID[toGroup].level - GROUP_BY_ID[fromGroup].level) >= 2 then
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
