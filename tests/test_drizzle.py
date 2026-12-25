"""Drizzle against the player menu and quests: runs the real director in LuaJIT against a small fake game.

  python -I tests/test_drizzle.py [path of a moodyweather.lua]      needs lupa (pip install lupa)

While the player menu is open the game holds the rain override at 0 and puts the value it found back when it closes
(docs/FINDINGS.md section 20). A drizzle must survive that, and none of its values may stay behind.
"""
import os
import random
import sys

from lupa import luajit21

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LUA = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, 'src', 'director', 'moodyweather.lua')
CVAR = 'wh_env_RainIntensityOverride'
FAKE = r'''
cv = { wh_env_RainIntensityOverride = -1, wh_e_CloudMapSpeed = 56, wh_r_VolumetricCloudsMapOverride = 0,
	r_SSReflEnvBRDFPowWH = 2, wh_env_RainWindStrength = 30 }
logs, cmds, timers, globals, listeners, ids, T = {}, {}, {}, {}, {}, 0, 100 * 24 + 14
System = { LogAlways = function(s) logs[#logs + 1] = s end, GetCVar = function(n) return cv[n] end,
	SetCVar = function(n, v) cv[n] = v end, AddCCommand = function(n, f) cmds[n] = f end,
	GetWind = function() return { x = 3, y = 0, z = 0 } end }
Script = { SetTimer = function(ms, f) ids = ids + 1; timers[ids] = f; return ids end, KillTimer = function(i) timers[i] = nil end }
Calendar = { GetWorldDay = function() return math.floor(T / 24) end, GetWorldHourOfDay = function() return T % 24 end,
	IsWorldTimePaused = function() return false end, GetWorldTimeRatio = function() return 15 end }
EnvironmentModule = { BlendTimeOfDay = function() end, RebuildClouds = function() end, GetRainIntensity = function()
	return cv.wh_env_RainIntensityOverride >= 0 and cv.wh_env_RainIntensityOverride or 0 end }
Variables = { SetGlobal = function(n, v) globals[n] = v end, GetGlobal = function(n) return globals[n] or 0 end }
UIAction = { RegisterEventSystemListener = function(t, _, _, fn) listeners[#listeners + 1] = function() t[fn](t) end end }
function step(h) T = T + h; local t = timers; timers = {}; for _, f in pairs(t) do f() end end
function load() timers, ids = {}, 0; for _, l in ipairs(listeners) do l() end end
function run(name, line) assert(loadstring((cmds[name]:gsub("%%line", function() return '"' .. (line or "") .. '"' end))))() end
'''
TICK = 5 / 3600 * 15        # 5 s of real time in game hours


class Game:
    """The director with a drizzle that has just been started."""

    def __init__(self, seed=1, ticks=4):
        rt = luajit21.LuaRuntime()
        rt.execute(FAKE)
        with open(LUA, encoding='utf-8') as f:
            rt.execute(f.read())
        rt.execute('math.randomseed(%d)' % seed)
        self.g, self.s = rt.globals(), rt.globals().MoodyWeather.s
        self.g.load()
        self.run(1)
        self.g.run('mw_set', 'cloudy_no_rain 0')
        self.g.run('mw_drizzle', 'now')
        self.run(ticks)

    rain = property(lambda self: self.g.cv[CVAR], lambda self, v: self.g.cv.__setitem__(CVAR, v))

    def run(self, ticks):
        for _ in range(ticks):
            self.g.step(TICK)

    def log(self, text):
        return any(text in l for l in self.g.logs.values())

    def menu(self, ticks, inside=lambda: None):
        found, self.rain = self.rain, 0
        self.run(ticks)
        inside()
        self.run(1)
        assert self.rain == 0, 'the director wrote while the menu was open'
        self.rain = found
        self.run(2)

    def until_over(self):
        for _ in range(2000):
            if self.s.dz is None:
                return
            self.run(1)
        raise AssertionError('the drizzle never ends')


def test_goes_on_after_the_menu():
    g = Game()
    assert g.rain > 0
    g.menu(4)
    assert g.rain > 0 and g.s.dzLast is not None and not g.log('hands off')
    g.until_over()
    assert g.rain == -1 and g.log('drizzle ended')


def test_menu_over_the_start():
    g = Game(ticks=0)
    g.menu(4)
    assert g.rain > 0 and not g.log('hands off')


def test_menu_over_the_end():
    g = Game()
    g.menu(int((g.s.dz.outEnd - g.g['T']) / TICK) + 5)
    g.run(2)
    assert g.rain == -1 and g.s.dz is None


def test_let_go_in_the_menu():
    def jump(g):
        g.g['T'] += 3                                   # fast travel from the map
    for name, inside in (('mw_off', lambda g: g.g.run('mw_off')), ('fast travel', jump), ('load', lambda g: g.g.load()),
                         ('mw_drizzle off', lambda g: g.g.run('mw_drizzle', 'off'))):
        g = Game()
        g.menu(2, lambda: inside(g))
        assert g.rain == -1 and g.s.dzBack is None, name


def test_quest_value_is_left_alone():
    g = Game()
    g.rain = 0.7
    g.run(3)
    assert g.rain == 0.7 and g.log('hands off')
    g = Game()
    g.rain = 0
    g.run(2)
    g.g.run('mw_off')
    g.rain = 0.7                                        # not the menu: a quest's own value follows
    g.run(3)
    assert g.rain == 0.7


def test_menu_at_any_moment():
    for seed in range(40):
        g, r = Game(seed), random.Random(seed)
        g.run(r.randrange(1, int((g.s.dz.outEnd - g.g['T']) / TICK)))
        if g.s.dz is not None:
            g.menu(r.randrange(1, 40))
            if g.s.dz is not None:
                g.until_over()
        g.run(2)
        assert g.rain == -1 and not g.log('hands off'), 'seed %d: %s' % (seed, g.rain)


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
