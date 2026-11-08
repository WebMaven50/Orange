#!/usr/bin/env python3
"""Adds Bitcoin's daily market cap and MVRV ratio to OrangeRobotKit's bundled btc_daily.json.

Source: Coin Metrics Community API (free, no key), metrics CapMrktCurUSD and CapMVRVCur,
daily from 2010-07-18. The app turns these into the MVRV Z-Score:
    realized cap = market cap / MVRV
    Z = (market cap - realized cap) / standard deviation of market cap so far
using only the days up to each day, so backtests never see the future.

Also adds the total supply of dollar stablecoins ("dry powder"), in USD millions:
  * DefiLlama (stablecoins.llama.fi/stablecoincharts/all, free, no key) from 2020-07-01. The app's
    daily sync uses the same source.
  * Before that DefiLlama is missing early Tether, so the sum of the major coins on Coin Metrics
    (USDT, USDC, DAI, BUSD, TUSD, USDP, GUSD) is used, scaled to DefiLlama's level (median ratio
    over Jul-Dec 2020) so there is no step at the seam. Starts 2017-01-01.

Adds three arrays, one entry per day of the bundled history (null where unknown):
    "marketCap": USD millions,  "mvrv": ratio,  "stablecoins": USD millions.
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

# ---- Stablecoin supply ----
import statistics
def get(url):
    return json.load(urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "orange-robot-data"}), timeout=60))

ll = {}
for r in get("https://stablecoins.llama.fi/stablecoincharts/all"):
    v = (r.get("totalCirculatingUSD") or {}).get("peggedUSD")
    if v:
        ll[dt.datetime.fromtimestamp(int(r["date"]), dt.timezone.utc).date()] = float(v)

cm, url = {}, ("https://community-api.coinmetrics.io/v4/timeseries/asset-metrics"
               "?assets=usdt,usdc,dai,busd,tusd,pax,gusd&metrics=SplyCur&frequency=1d&page_size=10000")
while url:
    page = get(url)
    for r in page["data"]:
        if r.get("SplyCur"):
            day = dt.date.fromisoformat(r["time"][:10])
            cm[day] = cm.get(day, 0) + float(r["SplyCur"])
    url = page.get("next_page_url")

SEAM, STABLE_FROM = dt.date(2020, 7, 1), dt.date(2017, 1, 1)
ratios = [ll[x] / cm[x] for x in ll if SEAM <= x <= dt.date(2020, 12, 31) and cm.get(x)]
if len(ratios) < 100:
    sys.exit("not enough overlap to scale the Coin Metrics stablecoin total")
scale = statistics.median(ratios)
stable, smissing = [], 0
for i in range(n):
    day = start + dt.timedelta(days=i)
    v = None
    if day >= SEAM:
        v = ll.get(day)
    elif day >= STABLE_FROM and day in cm:
        v = cm[day] * scale
    if day >= STABLE_FROM and v is None:
        smissing += 1
    stable.append(None if v is None else round(v / 1e6, 2))
if smissing > 10:
    sys.exit(f"{smissing} days missing stablecoin supply; not writing")

d["marketCap"], d["mvrv"], d["stablecoins"] = mcap, mvrv, stable
PATH.write_text(json.dumps(d))
print(f"wrote market cap and MVRV for {n - missing}/{n} days ({start} on)")
print(f"stablecoins: Coin Metrics x{scale:.3f} before {SEAM}, DefiLlama after; {smissing} days missing since {STABLE_FROM}")
