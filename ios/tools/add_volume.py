#!/usr/bin/env python3
"""Adds a daily trading-volume series (in BTC) to OrangeRobotKit's bundled btc_daily.json.

Sources (public, no key):
  * Coinbase BTC-USD daily candles from 2015-07-21 on. This is the same feed the app's
    daily sync and tools/extend_history.py use, so new days continue the same series.
  * Bitstamp BTC/USD daily candles for 2011-08-18 .. 2015-07-20, before Coinbase existed.
    Bitstamp volume is scaled to Coinbase's level (median ratio over Aug 2015 - Jan 2016,
    when both exist), so the series has no step at the seam. The Lab's volume conditions
    compare volume with its own recent average, so a constant scale does not change them.
  * Days before 2011-08-18 have no volume (null); volume conditions are simply never true there.

Safe to re-run: it rebuilds the "volume" array from scratch for every day in the file.
Run:  python3 ios/tools/add_volume.py
"""
import json, urllib.request, datetime as dt, pathlib, statistics, sys, time

PATH = pathlib.Path(__file__).resolve().parents[1] / "OrangeRobotKit/Sources/OrangeRobotKit/Resources/btc_daily.json"
UA = {"User-Agent": "orange-robot-data"}
d = json.loads(PATH.read_text())
start = dt.date.fromisoformat(d["startDate"])
n = d["days"]
last = start + dt.timedelta(days=n - 1)

COINBASE_FROM = dt.date(2015, 7, 21)          # first full Coinbase day
BITSTAMP_FROM = dt.date(2011, 8, 18)
OVERLAP = (dt.date(2015, 8, 1), dt.date(2016, 1, 31))

def get(url):
    for attempt in range(4):
        try:
            return json.load(urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=30))
        except Exception as e:  # noqa: BLE001 - retry any network hiccup
            if attempt == 3:
                raise
            time.sleep(2 + attempt * 2)

def ts(day):
    return int(dt.datetime(day.year, day.month, day.day, tzinfo=dt.timezone.utc).timestamp())

def coinbase(a, b):
    out = {}
    cur = a
    while cur <= b:
        end = min(cur + dt.timedelta(days=250), b)
        rows = get("https://api.exchange.coinbase.com/products/BTC-USD/candles?granularity=86400"
                   f"&start={cur}T00:00:00Z&end={end + dt.timedelta(days=1)}T00:00:00Z")
        for t, low, high, op, close, vol in rows:
            day = dt.datetime.fromtimestamp(t, dt.timezone.utc).date()
            if a <= day <= b:
                out[day] = float(vol)
        cur = end + dt.timedelta(days=1)
        time.sleep(0.35)
    return out

def bitstamp(a, b):
    out = {}
    cur = a
    while cur <= b:
        rows = get(f"https://www.bitstamp.net/api/v2/ohlc/btcusd/?step=86400&limit=1000&start={ts(cur)}")["data"]["ohlc"]
        if not rows:
            break
        for r in rows:
            day = dt.datetime.fromtimestamp(int(r["timestamp"]), dt.timezone.utc).date()
            if a <= day <= b:
                out[day] = float(r["volume"])
        nxt = dt.datetime.fromtimestamp(int(rows[-1]["timestamp"]), dt.timezone.utc).date() + dt.timedelta(days=1)
        if nxt <= cur:
            break
        cur = nxt
        time.sleep(0.35)
    return out

print(f"bundled history: {start} .. {last} ({n} days)")
cb = coinbase(COINBASE_FROM, last)
bs = bitstamp(BITSTAMP_FROM, OVERLAP[1])
print(f"coinbase days: {len(cb)}, bitstamp days: {len(bs)}")

ratios = [cb[x] / bs[x] for x in cb if OVERLAP[0] <= x <= OVERLAP[1] and x in bs and bs[x] > 0 and cb[x] > 0]
if len(ratios) < 100:
    sys.exit(f"not enough overlap to scale Bitstamp ({len(ratios)} days)")
scale = statistics.median(ratios)
print(f"Bitstamp -> Coinbase scale: x{scale:.3f} (median of {len(ratios)} overlapping days)")

volume, missing = [], []
for i in range(n):
    day = start + dt.timedelta(days=i)
    v = None
    if day >= COINBASE_FROM:
        v = cb.get(day)
    elif day >= BITSTAMP_FROM and day in bs:
        v = bs[day] * scale
    if day >= BITSTAMP_FROM and v is None:
        missing.append(day)
    volume.append(None if v is None else round(v, 2))

if len(missing) > 10:
    sys.exit(f"{len(missing)} days with no volume after {BITSTAMP_FROM} (first: {missing[:5]}); not writing")
d["volume"] = volume
PATH.write_text(json.dumps(d))
have = sum(v is not None for v in volume)
print(f"wrote volume for {have}/{n} days; missing after {BITSTAMP_FROM}: {[str(m) for m in missing]}")
