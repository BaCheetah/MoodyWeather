"""The director's loop, its state in the save and what it leaves to a quest: the real Lua in LuaJIT against a small fake game.

  python -I tests/test_director.py [path of a moodyweather.lua]      needs lupa (pip install lupa)

1.1.1 fails every test here but the last one (docs/FINDINGS.md section 37).
"""
import os
import sys

from lupa import luajit21

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LUA = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, 'src', 'director', 'moodyweather.lua')
FAKE = r'''
cv = { wh_env_RainIntensityOverride = -1, wh_e_CloudMapSpeed = 56, wh_r_VolumetricCloudsMapOverride = 0,
	r_SSReflEnvBRDFPowWH = 2, wh_env_RainWindStrength = 30 }
logs, cmds, timers, globals, listeners, blends, ids, kills = {}, {}, {}, {}, {}, 0, 0, 0
NOW, T, paused = 0, 100 * 24 + 14, false
System = { LogAlways = function(s) logs[#logs + 1] = s end, GetCVar = function(n) return cv[n] end,
	SetCVar = function(n, v) cv[n] = v end, AddCCommand = function(n, f) cmds[n] = f end,
	GetWind = function() return { x = 3, y = 0, z = 0 } end }
Script = { SetTimer = function(ms, f) ids = ids + 1; timers[ids] = { at = NOW + ms, f = f }; return ids end,
	KillTimer = function(i) kills = kills + 1; timers[i] = nil end }
Calendar = { GetWorldDay = function() return math.floor(T / 24) end, GetWorldHourOfDay = function() return T % 24 end,
	IsWorldTimePaused = function() return paused end, GetWorldTimeRatio = function() return 15 end }
EnvironmentModule = { BlendTimeOfDay = function() blends = blends + 1 end, RebuildClouds = function() end, GetRainIntensity = function()
	return cv.wh_env_RainIntensityOverride >= 0 and cv.wh_env_RainIntensityOverride or 0 end }
Variables = { SetGlobal = function(n, v) globals[n] = v end, GetGlobal = function(n) return globals[n] or 0 end }
UIAction = { RegisterEventSystemListener = function(t, _, _, fn) listeners[#listeners + 1] = function() t[fn](t) end end }
function run(seconds, still)       -- real time in steps of 0.1 s, world time with it (still: it stands, as in a quest scene)
	for _ = 1, seconds * 10 do
		NOW = NOW + 100
		if not still then T = T + 0.1 / 3600 * 15 end
		local due = {}
		for i, t in pairs(timers) do if t.at <= NOW then due[#due + 1] = i end end
		table.sort(due)
		for _, i in ipairs(due) do local t = timers[i]; if t then timers[i] = nil; t.f() end end
	end
end
function load(t) timers, ids, T = {}, 0, t or T; for _, l in ipairs(listeners) do l() end end
function cmd(name, line) assert(loadstring((cmds[name]:gsub("%%line", function() return '"' .. (line or "") .. '"' end))))() end
ticks = 0                          -- the director asks the clock once per tick
local paused_ = Calendar.IsWorldTimePaused
Calendar.IsWorldTimePaused = function() ticks = ticks + 1; return paused_() end
'''


def new(saved=None):
    rt = luajit21.LuaRuntime()
    rt.execute(FAKE)
    with open(LUA, encoding='utf-8') as f:
        rt.execute(f.read())
    g = rt.globals()
    for k, v in (saved or {}).items():
        g.globals[k] = v
    return rt, g


def ticks_in(g, seconds=50):
    g.ticks = 0
    g.run(seconds)
    return g.ticks


def test_one_loop_after_two_loads():
    rt, g = new()
    for _ in range(3):
        g.load()
        g.run(7)
    assert g.kills == 0, 'KillTimer was called: after a load the id can be the timer of another mod'
    n = ticks_in(g)
    assert 9 <= n <= 11, '%d ticks in 50 s, wanted 10' % n


def test_one_loop_without_a_load():
    rt, g = new()
    g.load()
    g.run(12)
    rt.execute('for _, l in ipairs(listeners) do l() end')        # OnGameplayStarted again, no timer died (hotload)
    g.cmd('mw_on')
    g.cmd('mw_off')
    g.cmd('mw_on')
    n = ticks_in(g)
    assert 9 <= n <= 11 and g.kills == 0, '%d ticks in 50 s, %d kills' % (n, g.kills)


def test_loop_comes_back():
    for alone in (True, False):
        rt, g = new()
        g.load()
        g.run(1)
        rt.execute('timers[1] = nil' if alone else 'timers[1], timers[2] = nil, nil')       # another mod kills its old ids
        g.run(20)
        n = ticks_in(g)
        assert 9 <= n <= 11, '%d ticks in 50 s after the timer was taken away' % n


def test_quest_keeps_its_clouds():
    rt, g = new()
    g.load()
    g.run(6)
    g.cmd('mw_set', 'cloudy_no_rain 1.5')
    g.run(100)
    g.paused = True
    g.run(70, True)
    g.paused = False
    top = 0
    for _ in range(120):
        g.run(5)
        top = max(top, g.cv['wh_e_CloudMapSpeed'])
    assert top == 56, 'cloud map speed %s while the weather is the quest\'s' % top


def test_no_storm_slant_from_the_save_before():
    rt, g = new()
    g.load()
    g.run(6)
    g.cmd('mw_set', 'foggy_storm 0')
    g.run(12)
    assert g.cv['wh_env_RainWindStrength'] < 20, 'the storm leans the rain'
    rt.execute('globals = {}')                                    # a save without the director's state
    g.load(50 * 24 + 12)
    g.run(12)
    assert abs(g.cv['wh_env_RainWindStrength'] - 30) < 0.01, g.cv['wh_env_RainWindStrength']


def test_save_made_after_a_load_while_off():
    clear = dict(mw_v=1, mw_prof=1, mw_grp=1, mw_next=90 * 24 + 13.0)
    for on in (True, False):
        rt, g = new()
        g.load()
        g.run(6)
        g.cmd('mw_set', 'foggy_storm 0')
        g.run(6)
        g.cmd('mw_off')
        for k, v in clear.items():                                # another save, made in clear weather
            g.globals[k] = v
        g.load(90 * 24 + 10)
        if on:
            g.cmd('mw_on')
        assert g.globals['mw_prof'] == 0, 'the globals still hold the profile of the loaded save (on: %s)' % on
        rt2, g2 = new({k: g.globals[k] for k in g.globals})
        g2.load(g['T'])
        assert g2.MoodyWeather.s.profile is None, g2.MoodyWeather.s.profile


def test_state_comes_back():
    rt, g = new()
    g.load()
    g.run(6)
    g.cmd('mw_set', 'cloudy_no_rain 0')
    g.run(6)
    rt2, g2 = new({k: g.globals[k] for k in g.globals})
    g2.load(g['T'])
    assert g2.MoodyWeather.s.profile == 'cloudy_no_rain'


if __name__ == '__main__':
    failed = 0
    for name, fn in list(globals().items()):
        if name.startswith('test_'):
            try:
                fn()
                print('ok   ' + name)
            except AssertionError as e:
                failed += 1
                print('FAIL %s %s' % (name, e))
    sys.exit(failed and 1)
