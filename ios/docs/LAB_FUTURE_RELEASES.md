# Orange Robot Lab: ideas for future releases

Parked on 2026-11-08. Nothing here is built yet.

## First: move the apps under the company (before the Lab launches)

Decided 2026-11-08: hold the Lab release until the apps are published by a company, not a person.

1. Form the company (LLC or corporation; ask an accountant/attorney which). Note its exact legal name and address.
2. Get a free D-U-N-S number for that exact name and address (Apple checks it).
3. Company website/email on a domain (theorangerobot.com works), for Apple's verification.
4. Ask Apple Developer Support to **convert the existing Individual account to an Organization**.
   Apps, bundle ids and reviews stay put; the App Store seller name becomes the company.
   (Alternative: new Organization account + App Transfer for each app. More work.)
5. App Store Connect: update Agreements, Tax and Banking to the company; set each app's
   Copyright field to the company name.
6. Website: privacy page footer and terms name the company. The Cloudflare Workers are
   reached at `victor-cb4.workers.dev` (visible in page source); move them to custom
   domains such as `api.theorangerobot.com` and update every page's CSP.

## More order types (Kraken-style), no margin

The robot has today: stop loss (market), take profit (limit), trailing stop, limit buy
(waits 3 days), max holding time and position size.

To add:
- **Stop-limit**: when the stop price is hit, place a limit sell instead of selling at any price.
  Needs a "limit offset" and a rule for what happens if the limit never fills.
- **Take-profit-limit**: take profit that rests as a limit at a chosen price.
- **Trailing-stop-limit**: trailing stop that places a limit order when triggered.
- **Buy-stop (stop entry)**: buy when the price breaks *above* a level.
- Possibly time-in-force choices (good-till-cancelled, good-for-N-days) for limit orders.

Where: `OrangeRobotKit/Strategy.swift` (new optional fields, keep old saved robots decoding),
`Backtester.swift` (fills on daily high/low, same fee and slippage model), the rule builder's
Risk & Orders card, the rule finder's search space, and tests for each new order.

## Export / import rules

Today the Notebook can share a result as text, but rules themselves can't be exported.
Idea: share a robot as a small file or link (JSON of `Strategy`, it is already `Codable`)
that another phone can open into the builder. Also a plain-English summary for pasting elsewhere.

## Real-time live-test alerts (for example 5-minute candles)

Live tests run on daily closes today. Alerts arrive once a day, and only when the app gets
to refresh (opened, or when iOS allows a background refresh). iOS will not run an app every
few minutes on its own, so real-time alerts need a server that sends pushes.

Head start: the game already has `ios/notify-worker` (Cloudflare Worker `orange-robot-notify`)
that runs every 5 minutes and sends Apple push notifications to registered phones.

What it would take:
1. **Engine on shorter candles**: let a live test pick 5-min / 15-min / 1-hour candles
   (Coinbase serves these). Indicators and "days" settings become "bars".
2. **Run the rules on the server**: the robot engine is Swift on the phone; the Worker is
   JavaScript, so the rule checks need porting to JS (with tests that match the Swift results).
3. **Register live tests**: the phone sends its device token plus the locked rules and starting
   cash; the Worker stores them in KV and removes them when the test ends or is deleted.
4. **Push**: each run, evaluate every active test on the newest closed candle and push
   "Dip buyer just simulated buying $2,500 of bitcoin at $61,234 (2:35 PM)".
5. **App Store**: the Lab's own bundle id/topic and push entitlement; update the privacy answers,
   because rules and a device token would leave the phone.

### Paying for it: "Real-time alerts" subscription

Daily-close alerts stay free. Real-time (5-min / 15-min / 1-hour) simulated alerts are paid.

- Suggested: **$4.99/month or $34.99/year, 7-day free trial.**
  Alternative launch price: $2.99/month or $24.99/year as an "early supporter" price that
  early subscribers keep, with new subscribers paying $4.99 later.
- With Apple's Small Business Program (15%), you keep about $4.24 per month at $4.99
  ($2.54 at $2.99). Server cost is small (Cloudflare Workers paid plan, about $5/month).
- Easier to run sales or lower the price later than to raise it on existing subscribers.
- Build: StoreKit 2 auto-renewing subscription, a paywall (price, length, terms and privacy
  links, Restore Purchases), and the server only pushes to devices with an active
  subscription (check the signed App Store transaction).
- Keep the word "simulated" in alerts, the paywall and the listing.
- Do this after the apps move to the company developer account, so subscription money,
  tax forms and the seller name are the company's.

## Market-flow conditions: stablecoin supply and ETF flows

Checked 2026-11-08.

- **Stablecoin supply growth** ("dry powder": is the total supply of dollar stablecoins rising or falling):
  DefiLlama `https://stablecoins.llama.fi/stablecoincharts/all`. Free, no key, daily history from
  Nov 2017 (about $292B today). Same shape as the MVRV data (built 2026-11-08 in `OnChain.swift`):
  add a series to the bundle and to `OnChainSync`, then "Stablecoin supply grew X% over N days" /
  "shrank" conditions. Useful history starts around 2019,
  when supply was large enough to matter.
- **Spot Bitcoin ETF net flows** (inflows minus outflows): only exist from 11 Jan 2024, published
  once a day after the US market closes, so never real time. Farside blocks automated requests;
  SoSoValue has a free API with a key; CoinGlass is paid. A rule using it can only be tested from
  2024 on, so the rule finder should skip it for older periods.
