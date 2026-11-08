import Foundation

/// How fast the game clock runs relative to the real one.
public enum PlaybackSpeed: String, CaseIterable, Sendable, Codable {
    /// Real time: one game minute per real minute.
    case actual
    /// Game speed: four game minutes per real second.
    case normal
    /// Fast forward: an hour of game time per real second.
    case fast

    /// Game minutes that pass per real second.
    public var minutesPerSecond: Double {
        switch self {
        case .actual: return 1.0 / 60.0
        case .normal: return 4
        case .fast: return 60
        }
    }

    /// How many times faster than real life this runs.
    public var multiplier: Double { minutesPerSecond * 60 }
}

/// All state and rules of one Orange Robot Trader run.
///
/// Pure logic, no UI: drive it with `advance(seconds:)` from a display link or
/// timer and read the properties to render.
public struct GameSession {
    // Rules (identical to the web game)
    public static let fee = 0.0026
    public static let startCash = 100_000.0
    public static let winTarget = 1_000_000.0
    public static let sleepGameMinutes = 480.0
    public static let sleepRealSeconds = 3.0
    /// How finely a day skip checks resting orders as it passes through the day.
    public static let skipStepMinutes = 10.0

    public let engine: PriceEngine
    public private(set) var absMinute: Double
    public private(set) var cash: Double
    /// Negative while short.
    public private(set) var btc: Double = 0
    public private(set) var lastPrice: Double
    public private(set) var bestEquity: Double
    public private(set) var trades = 0
    /// Average entry price of the open position (long or short); nil when flat.
    public private(set) var averageEntry: Double?
    /// Profit locked in by closing (part of) positions, before fees.
    public private(set) var realizedPL: Double = 0
    public private(set) var feesPaid: Double = 0
    /// Newest first.
    public private(set) var fills: [Fill] = []
    public private(set) var pendingOrders: [PendingOrder] = []
    public private(set) var outcome: GameOutcome?
    public private(set) var isPaused = false
    public var speed: PlaybackSpeed = .normal
    /// True when the start date was drawn at random. A run that starts at a
    /// date the player chose is a *practice* run: nothing stops them picking a
    /// known rally, so it does not count for the leaderboard or virtual sats.
    public let isRandomStart: Bool

    private var nextOrderID = 1
    private var nextFillID = 1
    private var sleep: (startMinute: Double, elapsed: Double, gameMinutes: Double, realSeconds: Double)?

    public var isSleeping: Bool { sleep != nil }

    /// Where the real daily history ends. Past this moment the clock runs in real time on the live price.
    public var dataEndMinute: Double { Double(engine.history.count - engine.startDay) * 1440 }
    public var isLive: Bool { absMinute >= dataEndMinute }
    /// Real-time prices received so far, in order (they drive the chart after the data ends).
    public private(set) var liveTape: [LiveSample] = []

    var sleepTargetMinute: Double? { sleep.map { $0.startMinute + $0.gameMinutes } }
    var nextOrderIDValue: Int { nextOrderID }
    var nextFillIDValue: Int { nextFillID }

    mutating func restore(from s: SessionSnapshot) {
        cash = s.cash; btc = s.btc; bestEquity = s.bestEquity; trades = s.trades
        averageEntry = s.averageEntry; realizedPL = s.realizedPL; feesPaid = s.feesPaid
        fills = s.fills; pendingOrders = s.pendingOrders; speed = s.speed
        nextOrderID = s.nextOrderID; nextFillID = s.nextFillID
        liveTape = s.liveTape ?? []
        lastPrice = priceAt(absMinute)
        isPaused = true // come back paused so the player can get their bearings
    }
    public var isRunning: Bool { outcome == nil }

    // MARK: Lifecycle

    public init(engine: PriceEngine, startMinute: Double, isRandomStart: Bool = true) {
        self.isRandomStart = isRandomStart
        self.engine = engine
        self.absMinute = startMinute
        self.cash = Self.startCash
        self.bestEquity = Self.startCash
        self.lastPrice = engine.price(atMinute: startMinute)
    }

    /// A fresh run in a random window of real history, starting mid-morning.
    public static func random<G: RandomNumberGenerator>(
        history: PriceHistory = .current, microMoves: Bool = false, using rng: inout G
    ) -> GameSession {
        let startDay = Int.random(in: 0..<PriceEngine.maxStartDay(for: history), using: &rng)
        let minute = Double(480 + Int.random(in: 0..<120, using: &rng))
        return GameSession(engine: PriceEngine(history: history, startDay: startDay, microMoves: microMoves),
                           startMinute: minute)
    }

    public static func random(history: PriceHistory = .current, microMoves: Bool = false) -> GameSession {
        var rng = SystemRandomNumberGenerator()
        return random(history: history, microMoves: microMoves, using: &rng)
    }

    /// A practice run at a player-chosen moment (UTC calendar date and time of day).
    /// The date is clamped to the playable history.
    public static func starting(at moment: Date, history: PriceHistory = .current,
                                microMoves: Bool = false) -> GameSession {
        let cal = utcCalendar
        let first = cal.startOfDay(for: history.startDate)
        let day = cal.dateComponents([.day], from: first, to: cal.startOfDay(for: moment)).day ?? 0
        let clamped = min(max(0, day), latestChosenStartDay(for: history))
        let hm = cal.dateComponents([.hour, .minute], from: moment)
        let minute = Double((hm.hour ?? 0) * 60 + (hm.minute ?? 0))
        return GameSession(engine: PriceEngine(history: history, startDay: clamped, microMoves: microMoves),
                           startMinute: minute, isRandomStart: false)
    }

    /// A chosen start may be as late as the newest day of data: the run plays through
    /// what history there is, then carries on in real time on the live price.
    /// (Random starts keep `PriceEngine.maxStartDay`'s 30 days of runway.)
    public static func latestChosenStartDay(for history: PriceHistory) -> Int { history.count - 1 }

    /// Earliest and latest moments a player may choose to start from.
    public static func startDateRange(history: PriceHistory = .current) -> ClosedRange<Date> {
        let cal = utcCalendar
        let first = cal.startOfDay(for: history.startDate)
        let lastDay = cal.date(byAdding: .day, value: latestChosenStartDay(for: history), to: first)!
        return first...cal.date(byAdding: .minute, value: 1439, to: lastDay)!
    }

    private static let utcCalendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    // MARK: Derived

    public var equity: Double { cash + btc * lastPrice }
    public var profitLoss: Double { equity - Self.startCash }
    /// Paper profit on the open position at the current price.
    public var unrealizedPL: Double {
        guard let avg = averageEntry, btc != 0 else { return 0 }
        return btc * (lastPrice - avg)
    }
    /// Unrealized profit as a percent of what the position cost to open.
    public var unrealizedPercent: Double {
        guard let avg = averageEntry, avg > 0, btc != 0 else { return 0 }
        return (lastPrice - avg) / avg * 100 * (btc > 0 ? 1 : -1)
    }
    public var hasPosition: Bool { abs(btc) * lastPrice >= 1 }
    public var goalProgress: Double { min(max(equity / Self.winTarget, 0), 1) }
    public var daysPlayed: Int { Int(floor(absMinute / 1440)) }
    public var currentDate: Date { engine.date(forDayOffset: daysPlayed) }
    public var minuteOfDay: Int { Int(((absMinute.truncatingRemainder(dividingBy: 1440)) + 1440)
                                        .truncatingRemainder(dividingBy: 1440)) }
    /// Change since today's real open, in percent.
    public var changeToday: Double {
        let open = engine.dayOpen(atMinute: absMinute)
        return open == 0 ? 0 : (lastPrice - open) / open * 100
    }

    /// 1 sat per dollar of profit above the starting stake.
    public var satsEarned: Int { max(0, Int((equity - Self.startCash).rounded())) }

    public func candles(timeframeMinutes: Int, count: Int) -> [Candle] {
        engine.candles(timeframeMinutes: timeframeMinutes, count: count, atMinute: absMinute)
    }

    // MARK: Time

    /// Move the clock forward by `seconds` of real time.
    public mutating func advance(seconds dt: Double) {
        guard isRunning, !isPaused else { return }
        let dt = min(dt, 0.05) // clamp like the web game so a stall can't skip the market
        if var s = sleep {
            s.elapsed += dt
            let t = min(max(s.elapsed / s.realSeconds, 0), 1)
            absMinute = s.startMinute + s.gameMinutes * t
            sleep = t >= 1 ? nil : s
        } else {
            absMinute += (isLive ? PlaybackSpeed.actual : speed).minutesPerSecond * dt
        }
        lastPrice = priceAt(absMinute)
        // Orders keep working while you sleep (the web version skipped them).
        checkPendingOrders()
        bestEquity = max(bestEquity, equity)
        checkEndConditions()
    }

    /// Freeze the clock. Prices, sleep and resting orders all stop; the player
    /// can still look around and place orders at the frozen price.
    public mutating func pause() { if isRunning { isPaused = true } }
    public mutating func resume() { isPaused = false }

    /// Skip 8 game-hours. Prices keep moving and resting orders still fill.
    @discardableResult
    public mutating func startSleep() -> Bool {
        guard isRunning, !isSleeping, !isPaused, !isLive else { return false }
        sleep = (absMinute, 0, Self.sleepGameMinutes, Self.sleepRealSeconds)
        return true
    }

    /// A real-time price from the feed. Only accepted once the clock is past the real data.
    @discardableResult
    public mutating func recordLivePrice(_ price: Double) -> Bool {
        guard isLive, price.isFinite, price > 0 else { return false }
        liveTape.append(LiveSample(minute: absMinute, price: price))
        if liveTape.count > 50_000 { liveTape.removeFirst(liveTape.count - 50_000) }
        lastPrice = price
        checkPendingOrders()
        bestEquity = max(bestEquity, equity)
        checkEndConditions()
        return true
    }

    /// The price at a game minute: the real path until the data ends, then the live tape.
    private func priceAt(_ minute: Double) -> Double {
        if minute < dataEndMinute { return engine.price(atMinute: minute) }
        return liveTape.last?.price ?? engine.price(atMinute: dataEndMinute - 0.01)
    }

    /// Chart candles ending at `end`. Before the data ends they come from the real path;
    /// after, from the live tape, carrying the last price across quiet stretches.
    public func candles(timeframeMinutes tf: Int, count: Int, atMinute end: Double) -> [Candle] {
        guard end >= dataEndMinute else { return engine.candles(timeframeMinutes: tf, count: count, atMinute: end) }
        let tfD = Double(tf)
        let lastB = Int(floor(end / tfD))
        let firstB = lastB - count + 1
        let liveB = Int(floor(dataEndMinute / tfD))
        var out: [Candle] = []
        if liveB > firstB {
            out = engine.candles(timeframeMinutes: tf, count: liveB - firstB, atMinute: dataEndMinute - 0.01)
        }
        var carry = out.last?.close ?? engine.price(atMinute: dataEndMinute - 0.01)
        for b in max(firstB, liveB)...lastB {
            let ticks = liveTape.filter { Int(floor($0.minute / tfD)) == b }.map(\.price)
            let o = ticks.first ?? carry
            let c = ticks.last ?? carry
            let h = max(ticks.max() ?? carry, o, c), l = min(ticks.min() ?? carry, o, c)
            out.append(Candle(open: o, high: h, low: l, close: c))
            carry = c
        }
        return out
    }

    /// Jump ahead by whole days instantly. Every step through the skipped time is checked
    /// against resting orders, so a limit or stop that would have triggered still fills at
    /// its own level. Stops early if the run ends. Returns false when the jump isn't allowed.
    @discardableResult
    public mutating func skipDays(_ days: Int = 1) -> Bool {
        guard isRunning, !isSleeping, !isPaused, !isLive, days > 0 else { return false }
        let steps = Int((Double(days) * 1440 / Self.skipStepMinutes).rounded())
        for _ in 0..<steps {
            if absMinute >= dataEndMinute { break }   // stop at the newest data; real time takes over
            absMinute += Self.skipStepMinutes
            lastPrice = priceAt(absMinute)
            checkPendingOrders()
            bestEquity = max(bestEquity, equity)
            checkEndConditions()
            if !isRunning { break }
        }
        return true
    }

    public mutating func cashOut() {
        guard isRunning, !isSleeping else { return }
        outcome = .cashout
    }

    private mutating func checkEndConditions() {
        guard outcome == nil else { return }
        if equity >= Self.winTarget { outcome = .win }
        else if equity <= 0 { outcome = .bust }
    }

    // MARK: Sizing

    /// Largest order (USD) allowed on `side`. Exact, not rounded: "100%" really
    /// means the whole balance or position. The UI can snap to $100 steps if it
    /// wants (the web game rounded here and left up to $99 of dust behind).
    public func maxAmount(for side: Side) -> Double {
        switch side {
        case .buy:
            return max(0, cash)
        case .sell:
            if btc > 0 { return btc * lastPrice }
            // Opening or adding to a short: notional capped at 1x equity.
            return max(0, equity)
        }
    }

    // MARK: Orders

    /// Place an order. `level` is the limit/stop price, or trail percent.
    @discardableResult
    public mutating func place(side: Side, type: OrderType, amountUSD: Double,
                               level: Double? = nil) throws -> PendingOrder? {
        guard isRunning else { throw OrderError.sessionOver }
        guard !isSleeping else { throw OrderError.sleeping }
        guard amountUSD >= 1 else { throw OrderError.amountTooSmall }

        if type == .market {
            let ok = side == .buy ? executeBuy(amountUSD, at: lastPrice, via: .market)
                                  : executeSell(amountUSD, at: lastPrice, via: .market)
            if !ok { throw OrderError.amountTooSmall }
            bestEquity = max(bestEquity, equity)
            checkEndConditions()
            return nil
        }

        guard let level, level.isFinite, level > 0 else { throw OrderError.invalidPrice }
        try checkStopSide(side: side, type: type, level: level)
        let maxNow = maxAmount(for: side)
        let fraction = maxNow > 0 ? min(max(amountUSD / maxNow, 0), 1) : 0
        let order = PendingOrder(id: nextOrderID, type: type, side: side,
                                 amountFraction: fraction, createdAtPrice: lastPrice,
                                 level: level, extreme: lastPrice)
        nextOrderID += 1
        pendingOrders.append(order)
        return order
    }

    public mutating func cancelOrder(id: Int) {
        pendingOrders.removeAll { $0.id == id }
    }

    public mutating func cancelAllOrders() { pendingOrders.removeAll() }

    /// Change a resting order's price level (or trail %) and/or its size.
    /// The order keeps its id and, for trailing orders, its best-price memory.
    public mutating func modifyOrder(id: Int, level: Double? = nil,
                                     amountFraction: Double? = nil) throws {
        guard isRunning else { throw OrderError.sessionOver }
        guard !isSleeping else { throw OrderError.sleeping }
        guard let i = pendingOrders.firstIndex(where: { $0.id == id }) else { throw OrderError.orderNotFound }
        if let level {
            guard level.isFinite, level > 0 else { throw OrderError.invalidPrice }
            try checkStopSide(side: pendingOrders[i].side, type: pendingOrders[i].type, level: level)
            pendingOrders[i].level = level
        }
        if let amountFraction {
            guard amountFraction.isFinite, amountFraction > 0 else { throw OrderError.amountTooSmall }
            pendingOrders[i].amountFraction = min(amountFraction, 1)
        }
    }

    /// A stop that is already past its trigger would fire the moment it is placed, which is
    /// never what the player meant (usually they wanted a limit order). Refuse it instead.
    private func checkStopSide(side: Side, type: OrderType, level: Double) throws {
        guard type == .stop else { return }
        if (side == .sell && level >= lastPrice) || (side == .buy && level <= lastPrice) {
            throw OrderError.stopOnWrongSide(side: side)
        }
    }

    /// The price at which an order will trigger right now (trailing orders move).
    public func triggerPrice(for o: PendingOrder) -> Double {
        switch o.type {
        case .market, .limit, .stop: return o.level
        case .trailing:
            return o.side == .sell ? o.extreme * (1 - o.level / 100) : o.extreme * (1 + o.level / 100)
        }
    }

    /// Market order that closes the whole position. Returns false if flat.
    @discardableResult
    public mutating func closePosition() -> Bool {
        guard isRunning, !isSleeping, hasPosition else { return false }
        let side: Side = btc > 0 ? .sell : .buy
        // Buying back a short must also cover the fee out of the notional.
        let amount = btc > 0 ? btc * lastPrice : -btc * lastPrice / (1 - Self.fee)
        do {
            try place(side: side, type: .market, amountUSD: amount)
            return true
        } catch {
            return false
        }
    }

    /// Dollar size an order would fill at right now.
    public func liveAmount(for order: PendingOrder) -> Double {
        max(0, maxAmount(for: order.side) * order.amountFraction)
    }

    private mutating func checkPendingOrders() {
        guard !pendingOrders.isEmpty else { return }
        let price = lastPrice
        var remaining: [PendingOrder] = []
        for var o in pendingOrders {
            var filled = false
            switch o.type {
            case .market:
                break
            case .limit:
                if o.side == .buy, price <= o.level {
                    // A limit never fills worse than its level, and a marketable one gets the market.
                    executeBuy(liveAmount(for: o), at: min(o.level, price), via: o.type); filled = true
                } else if o.side == .sell, price >= o.level {
                    executeSell(liveAmount(for: o), at: max(o.level, price), via: o.type); filled = true
                }
            case .stop:
                if o.side == .buy, price >= o.level {
                    executeBuy(liveAmount(for: o), at: price, via: o.type); filled = true
                } else if o.side == .sell, price <= o.level {
                    executeSell(liveAmount(for: o), at: price, via: o.type); filled = true
                }
            case .trailing:
                if o.side == .sell {
                    o.extreme = max(o.extreme, price)
                    if price <= o.extreme * (1 - o.level / 100) {
                        executeSell(liveAmount(for: o), at: price, via: o.type); filled = true
                    }
                } else {
                    o.extreme = min(o.extreme, price)
                    if price >= o.extreme * (1 + o.level / 100) {
                        executeBuy(liveAmount(for: o), at: price, via: o.type); filled = true
                    }
                }
            }
            if !filled { remaining.append(o) }
        }
        pendingOrders = remaining
    }

    // MARK: Execution

    @discardableResult
    private mutating func executeBuy(_ amountUSD: Double, at price: Double, via: OrderType) -> Bool {
        let spend = min(amountUSD, max(cash, 0))
        guard spend >= 1, price > 0 else { return false }
        let qty = spend * (1 - Self.fee) / price
        applyToPosition(signedQty: qty, at: price)
        btc += qty
        cash -= spend
        record(side: .buy, via: via, price: price, quantity: qty, notional: spend, fee: spend * Self.fee)
        return true
    }

    @discardableResult
    private mutating func executeSell(_ amountUSD: Double, at price: Double, via: OrderType) -> Bool {
        guard amountUSD >= 1, price > 0 else { return false }
        let qty = amountUSD / price
        applyToPosition(signedQty: -qty, at: price)
        btc -= qty
        cash += qty * price * (1 - Self.fee)
        record(side: .sell, via: via, price: price, quantity: qty, notional: amountUSD, fee: amountUSD * Self.fee)
        return true
    }

    /// Average-cost bookkeeping. `signedQty` > 0 buys, < 0 sells.
    private mutating func applyToPosition(signedQty q: Double, at price: Double) {
        let held = btc
        if held == 0 || held.sign == q.sign {
            // opening or adding in the same direction: blend the entry price
            let old = averageEntry ?? price
            averageEntry = (abs(held) * old + abs(q) * price) / (abs(held) + abs(q))
        } else {
            // reducing, closing, or flipping
            let closed = min(abs(q), abs(held))
            if let avg = averageEntry {
                realizedPL += held > 0 ? closed * (price - avg) : closed * (avg - price)
            }
            let remainder = abs(q) - closed
            if remainder > 1e-12 {
                averageEntry = price           // flipped: the leftover opens a new position
            } else if abs(held) - closed < 1e-9 {
                averageEntry = nil             // flat
            }
        }
    }

    private mutating func record(side: Side, via: OrderType, price: Double,
                                 quantity: Double, notional: Double, fee: Double) {
        trades += 1
        feesPaid += fee
        fills.insert(Fill(id: nextFillID, absMinute: absMinute, side: side, via: via,
                          price: price, quantity: quantity, notional: notional, fee: fee), at: 0)
        nextFillID += 1
        if fills.count > 100 { fills.removeLast() }
    }
}
