# Orange Robot Lab: ideas for future releases

Parked on 2026-11-08 so the 1.0 launch can ship. Nothing here is built yet.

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
