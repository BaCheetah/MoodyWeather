"""Long-run weather shares of the director's chain, read straight from the Lua tuning tables.

Usage: python -I tools/chain_stats.py [path/to/moodyweather.lua]

Computes the stationary distribution of the NEXT transition table and weights each group
by its mean time on screen (mean hold + mean blend of its profiles). Use it after every
tuning change instead of waiting in game for rare weather.
"""
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT = os.path.join(REPO, 'src', 'director', 'moodyweather.lua')


def parse(src):
    groups = {}
    order = []
    for m in re.finditer(r'\{\s*id\s*=\s*"(\w+)",\s*hold\s*=\s*\{\s*([\d.]+),\s*([\d.]+)\s*\},\s*profiles\s*=\s*\{(.*?)\}\s*\},', src):
        gid, lo, hi, body = m.group(1), float(m.group(2)), float(m.group(3)), m.group(4)
        blends = [float(b) for b in re.findall(r'\{\s*"\w+",\s*[\d.]+,\s*([\d.]+)\s*\}', body)]
        groups[gid] = {'hold': (lo + hi) / 2, 'blend': sum(blends) / len(blends)}
        order.append(gid)
    nxt_body = re.search(r'local NEXT = \{(.*?)\n\}', src, re.S).group(1)
    nxt = {}
    for m in re.finditer(r'(\w+)\s*=\s*\{([^}]*)\}', nxt_body):
        nxt[m.group(1)] = {k: float(v) for k, v in re.findall(r'(\w+)\s*=\s*([\d.]+)', m.group(2))}
    return order, groups, nxt


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else DEFAULT
    order, groups, nxt = parse(open(path, encoding='utf-8').read())
    p = {g: 1 / len(order) for g in order}
    for _ in range(2000):
        q = {g: 0.0 for g in order}
        for a, row in nxt.items():
            total = sum(row.values())
            for b, w in row.items():
                q[b] += p[a] * w / total
        p = q
    time = {g: p[g] * (groups[g]['hold'] + groups[g]['blend']) for g in order}
    cycle = sum(time.values())
    print('share of game time:')
    for g in order:
        print('  %-9s %5.1f %%' % (g, 100 * time[g] / cycle))
    print('a change every %.1f game h' % cycle)
    if 'storm' in p:
        per_day = 24 / cycle * p['storm']
        print('a storm every %.1f game days' % (1 / per_day if per_day else float('inf')))


if __name__ == '__main__':
    main()
