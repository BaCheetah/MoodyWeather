-- MoodyWeather dev prototype (night 14 X2): the rain arrives with the storm sky, not 40 game minutes later.
-- Never released in this form; loaded by MoodyBot's hotload next to the installed director, nothing is saved.
-- Why (FINDINGS §31): in a blend into a storm the engine's rain reaches 0.1 only ~40 game min after the start and
-- full ~1.5 h later, while the sky is dark much earlier. Here, during the director's own blend into the `storm`
-- group, the rain override leads: 0 until 15 % of the blend, then a smooth ramp to PEAK at 50 %, held until the
-- engine has caught up (blend end + CATCHUP_H, measured 0.95-1.0 by then), then handed back (-1).
-- Hands off at once when the override is not ours any more (quest scene), when the director backs off or changes
-- group, and does nothing while the player menu is open (the game owns the override there).
-- Console: mwr_status. Log tag [MoodyWeather].

MoodyRainLead = MoodyRainLead or {}
local L = MoodyRainLead
local CVAR = "wh_env_RainIntensityOverride"
local POLL_MS = 5000
local START_F, FULL_F = 0.15, 0.5
local PEAK = 1.0                -- foggy_storm and foggy_storm_B both reach 1.0 (FINDINGS §31)
local CATCHUP_H = 0.6

local function log(fmt, ...)
	local ok, msg = pcall(string.format, fmt, ...)
	System.LogAlways("[MoodyWeather] " .. (ok and msg or tostring(fmt)))
end

local function now()
	local ok, h = pcall(Calendar.GetWorldHourOfDay)
	local okD, d = pcall(Calendar.GetWorldDay)
	if not ok or not okD then return nil end
	return d * 24 + h
end

local function override()
	local ok, v = pcall(System.GetCVar, CVAR)
	return ok and tonumber(v) or nil
end

local function release(why)
	if L.last and math.abs((override() or -1) - L.last) <= 0.0005 then
		pcall(System.SetCVar, CVAR, -1)
		log("rain lead: released (%s)", why)
	elseif L.last then
		log("rain lead: override %s is not ours any more, left alone (%s)", tostring(override()), why)
	end
	if L.blend then L.done = L.blend.a end   -- this blend is finished for us: never pick it up again
	L.last, L.blend = nil, nil
end

function L.Step()
	local M = MoodyWeather
	local s = M and M.s
	if not s then return end
	if s.menu and next(s.menu) then return end
	-- the player menu writes 0 and restores the value it found when it closes (FINDINGS §20; MENU_RAIN is off
	-- since 1.1.1, so s.menu stays empty): 0 while we hold a value = wait, do not hand off
	if L.last and override() == 0 then return end
	local t = now()
	if not t then return end
	-- someone else wrote the override (a quest): hand off
	if L.last and math.abs((override() or -1) - L.last) > 0.0005 then
		log("rain lead: override %s set by the game, hand off", tostring(override()))
		L.last, L.blend = nil, nil
		return
	end
	local inStorm = s.enabled and s.group == "storm"
	if inStorm and s.blendStartAt and s.blendEndsAt and not L.blend and s.blendStartAt ~= L.done then
		if (override() or -1) >= 0 then return end          -- drizzle or a quest holds it
		L.blend = { a = s.blendStartAt, b = s.blendEndsAt }
		log("rain lead: storm blend %.2f-%.2f h, rain from %.0f %% of it", L.blend.a % 24, L.blend.b % 24, START_F * 100)
	end
	if not L.blend then return end
	if not inStorm or (s.blendStartAt and math.abs(s.blendStartAt - L.blend.a) > 1e-3) then
		return release("group changed or a new blend")
	end
	local f = (t - L.blend.a) / math.max(L.blend.b - L.blend.a, 0.01)
	if t > L.blend.b + CATCHUP_H then return release("the engine has caught up") end
	local x = math.min(1, math.max(0, (f - START_F) / (FULL_F - START_F)))
	local v = PEAK * x * x * (3 - 2 * x)
	if v < 0.001 then return end
	if not L.last or math.abs(v - L.last) >= 0.005 then
		if pcall(System.SetCVar, CVAR, v) then L.last = v end
	end
end

function L.Tick()
	L.timer = nil
	local ok, err = pcall(L.Step)
	if not ok then log("rain lead error: %s", tostring(err)) end
	L.timer = Script.SetTimer(POLL_MS, L.Tick)
end

function L.Status()
	log("rain lead: %s, override %s, ours %s", L.blend and "in a storm blend" or "idle", tostring(override()), tostring(L.last))
end

System.AddCCommand("mwr_status", "MoodyRainLead.Status()", "MoodyWeather rain lead prototype: state")
if not L.timer then L.Tick() end
log("rain lead prototype loaded")
