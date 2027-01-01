"""Drizzle against the player menu and quests: runs the real director in LuaJIT against a small fake game.

  python -I tests/test_drizzle.py [path of a moodyweather.lua]      needs lupa (pip install lupa)

While the player menu is open the game holds the rain override at 0 and puts the value it found back when it closes
(docs/FINDINGS.md section 20). A drizzle must survive that, and none of its values may stay behind.
It must also never fall in the sun, and real rain has to end before the sun comes (section 41): 1.2.0 fails the last four tests.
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
-- blends as the game does them (section 42): one asked for while another runs waits for its end; with force it starts at once,
-- but from the end of the running one (a hard cut, unless that is a re-apply of the same profile)
sky, waiting, cuts = { from = "?", to = "?", t0 = 0, t1 = 0 }, {}, 0
function sky_now() while #waiting > 0 and T >= sky.t1 do local w = table.remove(waiting, 1)
	sky = { from = sky.to, to = w[1], t0 = sky.t1, t1 = sky.t1 + w[2] } end end
function blend(p, s, force) sky_now()
	if not force and T < sky.t1 then waiting[#waiting + 1] = { p, s / 3600 } return end
	if s > 0 and T < sky.t1 and sky.from ~= sky.to then cuts = cuts + 1 end
	waiting, sky = {}, { from = sky.to, to = p, t0 = T, t1 = T + s / 3600 } end
EnvironmentModule = { BlendTimeOfDay = blend, RebuildClouds = function() end, GetRainIntensity = function()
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

    def __init__(self, seed=1, ticks=4, sky='summer_overcast'):
        rt = luajit21.LuaRuntime()
        rt.execute(FAKE)
        with open(LUA, encoding='utf-8') as f:
            rt.execute(f.read())
        rt.execute('math.randomseed(%d)' % seed)
        self.g, self.s = rt.globals(), rt.globals().MoodyWeather.s
        self.g.load()
        self.run(1)
        self.g.run('mw_set', sky + ' 0')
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

    def load_dry(g):                                    # a save in which it does not drizzle
        for k in list(g.g['globals'].keys()):
            g.g['globals'][k] = None
        g.g.load()
    for name, inside in (('mw_off', lambda g: g.g.run('mw_off')), ('fast travel', jump), ('load', load_dry),
                         ('mw_drizzle off', lambda g: g.g.run('mw_drizzle', 'off'))):
        g = Game()
        g.menu(2, lambda: inside(g))
        assert g.rain == -1 and g.s.dzBack is None, name
    g = Game()                                          # a save in which it does (section 45): it goes on, and ends
    g.menu(2, lambda: g.g.load())
    assert 0.01 < g.rain < 0.031 and g.s.dzBack is None, g.rain
    g.until_over()
    assert g.rain == -1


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


SUNNY = ('cloudy_no_rain', 'cloudy_no_rain_B', 'cloudy_no_rain_C')     # the sun between the clouds by day


def test_never_in_the_sun():
    wet = {}
    for seed in range(4):
        g = Game(seed, ticks=0)
        g.g.run('mw_drizzle', 'on')
        for _ in range(100 * 24 * 5):                   # 100 game days in steps of 12 game minutes
            g.g.step(0.2)
            now = g.g['T']
            g.g.sky_now()
            s = g.g.sky
            if g.rain > 0:                              # the sky as the game shows it; an early change ramps the drizzle down in 0.3 h
                day = 5.7 < now % 24 < 20.5             # one step after the sun is up at the most
                for name in {s['to'], s['from']} if s['t0'] + 0.5 < now < s['t1'] else {s['from'] if now < s['t1'] else s['to']}:
                    wet[(name, day)] = wet.get((name, day), 0) + 1
    for name in SUNNY:
        assert (name, True) not in wet, '%s: %.1f h of drizzle in the sun' % (name, wet[(name, True)] * 0.2)
        assert wet.get((name, False)), name + ': no drizzle at night any more'
    for name in ('summer_overcast', 'summer_overcast_B_no_rain'):
        assert wet.get((name, True)), name + ': no drizzle by day'


def test_the_sky_follows_the_plan():
    """once the director takes a blend for finished the game shows that profile, and no change is a hard cut"""
    for seed in range(4):
        g, late = Game(seed, ticks=0), 0
        for _ in range(100 * 24 * 5):
            g.g.step(0.2)
            g.g.sky_now()
            now, s = g.g['T'], g.g.sky
            if g.s.profile and now >= g.s.blendEndsAt + 0.01 and (s['to'] != g.s.profile or (now < s['t1'] and s['from'] != s['to'])):
                late += 1
        assert g.g.cuts == 0, '%d hard cuts' % g.g.cuts
        assert late == 0, '%.0f h in 100 days under another sky than planned' % (late * 0.2)


def test_rain_ends_before_the_sun():
    """showers and storms leave through a dry, dark sky, never straight into a bright one"""
    left = {}
    for seed in range(4):
        g, group = Game(seed, ticks=0), None
        for _ in range(100 * 24 * 5):
            g.g.step(0.2)
            if group in ('showers', 'storm') and g.s.group != group:
                left[(group, g.s.group)] = left.get((group, g.s.group), 0) + 1
            group = g.s.group
    assert not [k for k in left if k[1] in ('clear', 'fair', 'cloudy')], left
    assert left.get(('showers', 'clearing')) and left.get(('storm', 'passing')), left


def test_now_takes_a_grey_sky():
    for seed in range(20):
        g = Game(seed, ticks=4, sky='cloudy_no_rain')   # asks for one in the sun at 14:00
        assert g.s.profile not in SUNNY and g.rain == -1, 'rain before the sky is grey'
        g.run(12)
        assert g.rain > 0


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
