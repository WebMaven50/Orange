#!/usr/bin/env python3
"""Adds Bitcoin's daily market cap and MVRV ratio to OrangeRobotKit's bundled btc_daily.json.

Source: Coin Metrics Community API (free, no key), metrics CapMrktCurUSD and CapMVRVCur,
daily from 2010-07-18. The app turns these into the MVRV Z-Score:
    realized cap = market cap / MVRV
    Z = (market cap - realized cap) / standard deviation of market cap so far
using only the days up to each day, so backtests never see the future.

Adds two arrays, one entry per day of the bundled history (null where unknown):
    "marketCap": USD millions,  "mvrv": ratio.
The app downloads newer days itself (OnChainSync). Re-run after tools/extend_history.py
to cover the new days in the bundle.  Run:  python3 ios/tools/add_onchain.py
"""
import json, urllib.request, datetime as dt, pathlib, sys

PATH = pathlib.Path(__file__).resolve().parents[1] / "OrangeRobotKit/Sources/OrangeRobotKit/Resources/btc_daily.json"
URL = ("https://community-api.coinmetrics.io/v4/timeseries/asset-metrics"
       "?assets=btc&metrics=CapMVRVCur,CapMrktCurUSD&frequency=1d&page_size=10000")

d = json.loads(PATH.read_text())
start = dt.date.fromisoformat(d["startDate"])
n = d["days"]

rows, url = [], URL
while url:
    req = urllib.request.Request(url, headers={"User-Agent": "orange-robot-data"})
    page = json.load(urllib.request.urlopen(req, timeout=60))
    rows += page["data"]
    url = page.get("next_page_url")

by_day = {}
for r in rows:
    try:
        day = dt.date.fromisoformat(r["time"][:10])
        mc, mv = float(r["CapMrktCurUSD"]), float(r["CapMVRVCur"])
    except (KeyError, TypeError, ValueError):
        continue
    if mc > 0 and mv > 0:
        by_day[day] = (round(mc / 1e6, 2), round(mv, 4))

mcap, mvrv, missing = [], [], 0
for i in range(n):
    v = by_day.get(start + dt.timedelta(days=i))
    missing += v is None
    mcap.append(v[0] if v else None)
    mvrv.append(v[1] if v else None)

if missing > 10:
    sys.exit(f"{missing} days missing from Coin Metrics; not writing")
d["marketCap"], d["mvrv"] = mcap, mvrv
PATH.write_text(json.dumps(d))
print(f"wrote market cap and MVRV for {n - missing}/{n} days ({start} on)")
