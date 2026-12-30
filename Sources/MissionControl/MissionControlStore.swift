import Foundation
#if canImport(Combine)
import Combine
#endif

public enum DataMode: String, Codable, Sendable, CaseIterable { case live, demo }

public struct MissionControlSettings: Codable, Sendable, Equatable {
    public var endpoint: String
    public var refreshSeconds: Double
    public var mode: DataMode

    public static let refreshChoices: [Double] = [5, 10, 15, 30, 60]
    public static let `default` = MissionControlSettings(endpoint: "https://alena-mission-control-asif-alf-heim.vercel.app", refreshSeconds: 15, mode: .demo)

    public init(endpoint: String, refreshSeconds: Double, mode: DataMode) {
        self.endpoint = endpoint; self.refreshSeconds = refreshSeconds; self.mode = mode
    }

    /// Live only when asked for AND a URL is set; otherwise the demo data keeps every screen working.
    public var usesLive: Bool { mode == .live && !endpoint.trimmingCharacters(in: .whitespaces).isEmpty }
}

@MainActor
public final class MissionControlStore: ObservableObject {
    public typealias ServiceFactory = @Sendable (MissionControlSettings, String) throws -> MissionControlService

    @Published public private(set) var snapshot: MissionControlSnapshot = .empty
    /// Robinhood MCP hub. `.unsynced` until synced. Only transient errors retain the last successful hub.
    @Published public private(set) var portfolio: PortfolioHub = .unsynced
    @Published public private(set) var lastError: String?
    @Published public private(set) var isRefreshing = false
    @Published public private(set) var alertStatus: String?
    @Published public private(set) var isSendingAlert = false
    @Published public private(set) var pushState: PushRegistrationState = .unknown
    @Published public private(set) var deviceToken: String?
    /// When the last successful refresh landed (nil until one succeeds in the current mode).
    @Published public private(set) var lastSuccessAt: Date?
    /// Server watchlist (core first). Empty until /api/watchlist answers; older servers simply leave it empty.
    @Published public private(set) var watchlist: [String] = []
    /// Non-removable symbols.
    @Published public private(set) var coreSymbols: Set<String> = Set(WatchlistResponse.defaultCore)
    @Published public private(set) var watchlistBusy = false
    @Published public var settings: MissionControlSettings {
        didSet {
            persistSettings()
            guard oldValue != settings else { return }
            if oldValue.mode != settings.mode || oldValue.endpoint != settings.endpoint { modeDidChange() }
            restartPolling()
        }
    }
    // MARK: Round 1 state
    @Published public private(set) var marketBars: [String: MarketBarsResponse] = [:]
    @Published public private(set) var barErrors: [String: String] = [:]
    private var barTasks: [String: Task<Bool, Never>] = [:]
    @Published public private(set) var portfolioError: String?
    @Published public private(set) var portfolioDenied = false
    @Published public private(set) var historyError: String?
    @Published public private(set) var calendarError: String?
    @Published public private(set) var historyLoading = false
    @Published public private(set) var calendarLoading = false
    private var historyRequest = 0
    private var calendarRequest = 0
    private var requestedMonth: String?
    @Published public private(set) var portfolioHistory: PortfolioHistoryResponse = .empty
    @Published public private(set) var decisions: DecisionsResponse = .empty
    /// Non-fatal error for chart/history/decision feeds (cancellations never land here).
    @Published public private(set) var chartError: String?
    // MARK: Round 2 state
    /// Live vs. shadow scorecard: server answer, or computed locally from portfolio + shadow when unavailable.
    @Published public private(set) var strategyScorecard: StrategyScorecardResponse = .empty
    // MARK: Round 3 state
    /// Daily briefs; `.empty` until /api/briefs answers (views show "Waiting for ..." states, never fake text).
    @Published public var briefs: BriefsResponse = .empty
    @Published public var dailyControl: DailyControlState = .defaultToday
    @Published public var tickerDetails: [String: TickerDetailResponse] = [:]
    @Published public var isUpdatingControl: Bool = false
    /// Last control-panel failure (cancellations never land here).
    @Published public private(set) var controlError: String?
    // MARK: Round 4 state
    @Published public private(set) var portfolioCalendar: PortfolioCalendarResponse = .empty
    @Published public private(set) var catalystCalendar: CatalystCalendarResponse = .empty
    @Published public private(set) var marketInternals: MarketInternalsResponse = .empty
    @Published public private(set) var priceAlerts: [PriceAlert] = []
    @Published public private(set) var priceAlertError: String?
    // MARK: Round 5 state
    @Published public private(set) var analyticsBreakdown: AnalyticsBreakdownResponse = .empty
    @Published public private(set) var newsAccuracy: NewsAccuracyResponse = .empty
    @Published public private(set) var feedback: [TradeFeedbackItem] = []
    @Published public private(set) var feedbackUnreadCount: Int = 0
    @Published public private(set) var feedbackError: String?
    /// Round 6: Watchlist > Recent History (last 100).
    @Published public private(set) var tickerHistory: [TickerHistoryEntry] = []
    @Published public private(set) var optionsChains: [String: OptionsChainResponse] = [:]
    private var latestExpiry: [String: String] = [:]
    /// Round 7: batched sparklines keyed by base symbol (never fetched per row).
    @Published public private(set) var sparklines: [String: SparklinePointSet] = [:]
    @Published public private(set) var sparklineRequests = 0
    /// Round 7: density, dashboard section order/visibility and trade chimes (persisted in UserDefaults).
    @Published public var displayPreferences: AlenaDisplayPreferences = .default {
        didSet { displayPreferences.save(defaults) }
    }
    @Published public private(set) var lastTradeTransitions: [TradeTransition] = []
    private var chimeEngine = TradeChimeEngine()
    // MARK: Round 8 state (AI fleet + system health)
    @Published public var aiFleet: AiFleetResponse?
    @Published public var healthSummary: SystemHealthSummary?
    @Published public var fleetSegment: FleetSegment = .aiFleet
    @Published public var syncCooldownRemaining: Int = 0
    @Published public var activeReauth: AiReauthSession?
    @Published public var aiFleetError: String?
    // Round 9
    private var ledgerRequest = 0
    @Published public private(set) var cashflowsLoaded = false
    @Published public private(set) var cashflows: CashflowsResponse = .empty
    @Published public private(set) var blotter: BlotterResponse = .empty
    @Published public var blotterCategory: BlotterCategory = .all
    @Published public private(set) var weeklyScorecard: WeeklyScorecard = .empty
    @Published public private(set) var cashflowError: String?
    /// Optional Lock Screen / Dynamic Island Live Activity. Strictly OFF by default.
    @Published public var liveActivityEnabled: Bool = false {
        didSet { defaults.set(liveActivityEnabled, forKey: LiveActivityPreference.key) }
    }
    public var exposure: PortfolioExposure {
        PortfolioExposure(monitors: portfolioDenied ? [] : snapshot.positions, hub: portfolio, now: clock(),
                          delayed: portfolioError != nil || lastError != nil)
    }

    public var currentRisk: PortfolioRiskMeters? {
        guard portfolioError == nil, lastError == nil else { return nil }
        return portfolio.currentRisk(at: clock())
    }

    public var preservationLadder: PreservationLadderState? {
        guard let currentRisk else { return nil }
        var hub = portfolio
        hub.risk = currentRisk
        return PreservationLadderState.from(hub: hub)
    }
    /// Live price for a symbol from the market feed (nil when not reporting).
    /// Test hook: inject a decoded portfolio hub.
    public func applyPortfolioForTesting(_ hub: PortfolioHub) { portfolio = hub }

    public func livePrice(_ symbol: String) -> Double? {
        let sym = symbol.uppercased()
        if let mark = bestMark(sym) { return mark.price }
        for p in snapshot.positions where p.options.isOption {
            let u = (p.options.underlying ?? p.symbol).uppercased()
            if u == sym, let px = p.options.underlyingPrice, px > 0 { return px }
        }
        for p in portfolio.openPositions where p.details.isOption {
            let u = (p.details.underlying ?? p.symbol).uppercased()
            if u == sym, let px = p.details.underlyingPrice, px > 0 { return px }
        }
        return nil
    }

    private func bestMark(_ sym: String) -> (price: Double, time: Date?)? {
        let now = clock()
        let detail = tickerDetails[sym]?.snapshot
        var candidates: [(Double?, Date?)] = snapshot.indicators.compactMap {
            $0.symbol.uppercased() == sym ? ($0.price, $0.asOf) : nil
        }
        candidates.append((portfolio.underlyingQuotes[sym], portfolio.underlyingQuoteDates[sym]))
        candidates.append((detail?.price, detail?.updatedAt))
        var best: (price: Double, time: Date?)?
        for (price, date) in candidates {
            guard let price, price > 0, price.isFinite else { continue }
            let time = date.flatMap { $0 > .distantPast && $0 <= now ? $0 : nil }
            if best == nil || (time ?? .distantPast) > (best?.time ?? .distantPast) { best = (price, time) }
        }
        return best
    }

    /// Underlyings of every open option position (positions + portfolio), so quotes are fetched even when not on the watchlist.
    public var openPositionUnderlyings: [String] {
        guard !portfolioDenied else { return [] }
        var out: [String] = []
        for p in snapshot.positions where p.options.isOption {
            let u = (p.options.underlying ?? p.symbol).uppercased()
            if !u.isEmpty, !out.contains(u) { out.append(u) }
        }
        for p in portfolio.openPositions where p.details.isOption {
            let u = (p.details.underlying ?? p.symbol).uppercased()
            if !u.isEmpty, !out.contains(u) { out.append(u) }
        }
        return out
    }

    /// Fetches /api/ticker/<SYM> (live Yahoo fallback server-side) for open-position underlyings that still have no spot price.
    public func refreshOpenPositionQuotes() async {
        for sym in openPositionUnderlyings {
            if let time = markTime(sym), (0..<60).contains(clock().timeIntervalSince(time)), livePrice(sym) != nil { continue }
            _ = await loadTickerDetail(symbol: sym)
        }
    }

    public static func barsKey(_ symbol: String, _ range: ChartRange) -> String { "\(symbol.uppercased())|\(range.rawValue)" }
    public func bars(for symbol: String, range: ChartRange) -> MarketBarsResponse? { marketBars[Self.barsKey(symbol, range)] }

    /// Bumped on every mode/endpoint/key change so a response from the previous service can never land.
    @Published public private(set) var generation = 0
    private var refreshTask: Task<Void, Never>?
    /// True when an error is showing over previously loaded data (offline/stale banner, not a blank screen).
    /// Focus board, ordered Brokerage Manager -> SPY/QQQ -> newest.
    public var focus: FocusFeed { snapshot.focus }
    /// Market data with SPY, QQQ first.
    public var marketOrdered: [MarketIndicators] { MarketSymbols.ordered(snapshot.indicators) }
    /// Shadow leaderboard, SPY/QQQ strategies only.
    public var shadowStrategies: [ShadowStrategy] { ShadowLeaderboard.ranked(ShadowLeaderboard.spyQqqOnly(snapshot.shadow)) }
    public var isShowingStaleData: Bool { lastError != nil && !snapshot.heartbeats.isEmpty }

    private let defaults: UserDefaults
    private let secrets: SecretStore
    private let makeService: ServiceFactory
    private let clock: @Sendable () -> Date
    private var pollTask: Task<Void, Never>?
    private static let settingsKey = "alena.missioncontrol.settings"
    private static let deviceTokenKey = "alena.apns.deviceToken"
    private static let deviceEnvKey = "alena.apns.environment"
    private static let deviceLabelKey = "alena.apns.label"
    private var deviceEnvironment: APNsEnvironment = .production
    private var deviceLabel: String?

    public init(defaults: UserDefaults = .standard, secrets: SecretStore = KeychainSecretStore(),
                clock: @escaping @Sendable () -> Date = { Date() },
                makeService: @escaping ServiceFactory = MissionControlStore.defaultFactory) {
        self.defaults = defaults; self.secrets = secrets; self.makeService = makeService; self.clock = clock
        if let d = defaults.data(forKey: Self.settingsKey),
           let s = try? JSONDecoder().decode(MissionControlSettings.self, from: d) { settings = s } else { settings = .default }
        self.deviceToken = defaults.string(forKey: Self.deviceTokenKey)
        if let rawEnv = defaults.string(forKey: Self.deviceEnvKey), let env = APNsEnvironment(rawValue: rawEnv) {
            self.deviceEnvironment = env
        }
        self.deviceLabel = defaults.string(forKey: Self.deviceLabelKey)
        self.liveActivityEnabled = LiveActivityPreference.isEnabled(defaults)
        self.displayPreferences = AlenaDisplayPreferences.load(defaults)
    }

    private nonisolated static let sharedDemoService = DemoMissionControlService()
    public nonisolated static let defaultFactory: ServiceFactory = { settings, key in
        settings.usesLive ? try MissionControlClient(endpoint: settings.endpoint, apiKey: key) : sharedDemoService
    }

    public var apiKey: String { secrets.read() ?? "" }
    public func setAPIKey(_ key: String) {
        guard apiKey != key else { return }
        do { try secrets.write(key.isEmpty ? nil : key); modeDidChange() }
        catch { lastError = error.localizedDescription }
        restartPolling()
    }

    public var fleet: FleetStatus { FailoverResolver.resolve(snapshot.heartbeats, now: clock()) }
    public var isDemo: Bool { !settings.usesLive }

    private func persistSettings() {
        if let d = try? JSONEncoder().encode(settings) { defaults.set(d, forKey: Self.settingsKey) }
    }

    // MARK: Refresh + polling

    private func modeDidChange() {
        generation += 1
        refreshTask?.cancel(); refreshTask = nil
        isRefreshing = false
        // Errors belong to the old mode; never carry a live failure into demo or vice versa.
        lastError = nil; alertStatus = nil; lastSuccessAt = nil
        snapshot = .empty; portfolio = .unsynced; portfolioError = nil; portfolioDenied = false
        tickerHistory = []; watchlistBusy = false; isSendingAlert = false
        historyError = nil; calendarError = nil; requestedMonth = nil
        historyLoading = false; calendarLoading = false
        watchlist = []; coreSymbols = Set(WatchlistResponse.defaultCore)
        barTasks.values.forEach { $0.cancel() }
        barTasks = [:]; barErrors = [:]
        marketBars = [:]; portfolioHistory = .empty; decisions = .empty; strategyScorecard = .empty; chartError = nil
        briefs = .empty; dailyControl = .defaultToday; tickerDetails = [:]; controlError = nil; isUpdatingControl = false
        portfolioCalendar = .empty; catalystCalendar = .empty; marketInternals = .empty; priceAlerts = []; priceAlertError = nil
        analyticsBreakdown = .empty; newsAccuracy = .empty; feedback = []; feedbackUnreadCount = 0; feedbackError = nil; optionsChains = [:]; latestExpiry = [:]
        sparklines = [:]; chimeEngine = TradeChimeEngine(); lastTradeTransitions = []
        aiFleet = nil; healthSummary = nil; syncCooldownRemaining = 0; activeReauth = nil; aiFleetError = nil
        cashflowsLoaded = false; cashflows = .empty; blotter = .empty; blotterCategory = .all; weeklyScorecard = .empty; cashflowError = nil
    }

    /// Runs a Round 1 fetch; ignores CancellationError / URLError.cancelled and stale generations.
    private func fetchExtra<T>(_ op: (MissionControlService) async throws -> T, apply: (T) -> Void) async -> Bool {
        guard !Task.isCancelled else { return false }
        let gen = generation
        do {
            let v = try await op(try makeService(settings, apiKey))
            guard gen == generation, !Task.isCancelled else { return false }
            apply(v); chartError = nil
            return true
        } catch {
            if isCancellationError(error) || Task.isCancelled { return false }
            guard gen == generation else { return false }
            chartError = error.localizedDescription
            return false
        }
    }

    @discardableResult
    public func loadMarketBars(symbol: String, range: ChartRange) async -> Bool {
        guard !Task.isCancelled else { return false }
        let key = Self.barsKey(symbol, range)
        if let existing = barTasks[key] { return await existing.value }
        let gen = generation
        let task = Task { @MainActor in
            defer { if gen == generation { barTasks[key] = nil } }
            do {
                let value = try await makeService(settings, apiKey).marketBars(symbol: symbol, range: range)
                guard gen == generation, !Task.isCancelled else { return false }
                guard value.symbol.uppercased() == symbol.uppercased(), value.range == range else {
                    barErrors[key] = "Unexpected chart symbol or range."
                    return false
                }
                if let issue = value.loadIssue {
                    barErrors[key] = issue
                    return false
                }
                if let prior = marketBars[key]?.observedAt, let incoming = value.observedAt, incoming < prior {
                    barErrors[key] = "Delayed bars · showing last available chart"
                    return false
                }
                marketBars[key] = value
                barErrors[key] = nil
                return true
            } catch {
                if gen == generation && !isCancellationError(error) { barErrors[key] = "Chart refresh failed." }
                return false
            }
        }
        barTasks[key] = task
        return await task.value
    }

    @discardableResult
    public func loadPortfolioHistory(range: EquityRange) async -> Bool {
        guard !portfolioDenied else { return false }
        historyRequest += 1
        let request = historyRequest, gen = generation
        historyLoading = true
        historyError = nil
        portfolioHistory = .empty
        let result = try? await makeService(settings, apiKey).portfolioHistory(range: range)
        guard gen == generation, request == historyRequest else { return false }
        historyLoading = false
        guard !Task.isCancelled else { return false }
        guard let result, result.range == range else {
            historyError = "Equity history unavailable for this range."
            return false
        }
        // A conflicting mask proves a mismatch. Matching masks alone cannot establish identity.
        if let expected = portfolio.account?.accountMask, !expected.isEmpty,
           let actual = result.accountMask, !actual.isEmpty, actual != expected {
            historyError = "History belongs to a different account."
            return false
        }
        portfolioHistory = result
        return true
    }

    @discardableResult
    public func loadDecisions(symbol: String? = nil, action: DecisionAction? = nil, limit: Int = 50) async -> Bool {
        await fetchExtra({ try await $0.decisions(symbol: symbol, action: action, limit: limit) }) { self.decisions = $0 }
    }

    /// Loads /api/strategies/scorecard; falls back to a local computation (never an error banner for a 404).
    @discardableResult
    public func loadStrategyScorecard() async -> Bool {
        let gen = generation
        let server: StrategyScorecardResponse?
        do { server = try await makeService(settings, apiKey).fetchStrategyScorecard() }
        catch {
            if isCancellationError(error) || Task.isCancelled { return false }
            server = nil
        }
        guard gen == generation else { return false }
        strategyScorecard = StrategyScorecard.resolve(server: server, hub: portfolio, shadow: shadowStrategies)
        return server != nil
    }

    /// Coalesces: a refresh while one is in flight for the same mode awaits it instead of starting another.
    public func refresh() async {
        if let running = refreshTask { await running.value; return }
        let gen = generation
        let task = Task<Void, Never> { [weak self] in await self?.performRefresh(generation: gen) }
        refreshTask = task
        isRefreshing = true
        await task.value
        if generation == gen { refreshTask = nil; isRefreshing = false }
    }

    private func performRefresh(generation gen: Int) async {
        do {
            let svc = try makeService(settings, apiKey)
            async let hub = Self.loadPortfolio(svc)
            async let wl = try? svc.watchlist()
            var snap = try await svc.snapshot(now: clock())
            let p = await hub
            let w = await wl
            guard gen == generation, !Task.isCancelled else { return }
            // A delayed poll must not roll a symbol back to an older (or undated) quote.
            let now = clock()
            let prior = Dictionary(snapshot.indicators.map { ($0.symbol.uppercased(), $0) },
                                   uniquingKeysWith: { $0.asOf > $1.asOf ? $0 : $1 })
            snap.indicators = snap.indicators.map { row in
                guard let old = prior[row.symbol.uppercased()], old.asOf <= now, old.price > 0,
                      old.asOf > row.asOf || row.asOf > now else { return row }
                return old
            }
            snapshot = snap.fillingPositionPrices()
            observeTrades(snap.positions)
            switch p {
            case .success(let hub):
                acceptPortfolio(hub, now: now)
            case .failure(let error):
                if Self.denied(error) { denyPortfolio() }
                else if !portfolioDenied { portfolioError = "Portfolio refresh failed · data may be stale" }
            }
            if let w { applyWatchlist(w) }
            lastError = nil
            lastSuccessAt = clock()
            // Independent feeds can progress together. Each group still serializes its own requests.
            async let briefs: Void = refreshRound3()
            async let calendars: Void = refreshRound4()
            async let analytics: Void = refreshRound5()
            async let health: Void = refreshRound8()
            async let ledger: Void = refreshRound9()
            async let quotes: Void = refreshOpenPositionQuotes()
            _ = await (briefs, calendars, analytics, health, ledger, quotes)
        } catch {
            // Pull-to-refresh cancels its task when the gesture ends; that is not an error. Keep data, no banner.
            if isCancellationError(error) || Task.isCancelled { return }
            guard gen == generation else { return }
            if Self.denied(error) {
                snapshot = .empty
                lastSuccessAt = nil
                denyPortfolio()
            }
            lastError = error.localizedDescription
        }
    }

    private func acceptPortfolio(_ incoming: PortfolioHub, now: Date) {
        portfolioDenied = false
        portfolioError = nil
        if portfolio.isLive && (!incoming.isLive || portfolio.account?.accountMask != incoming.account?.accountMask) {
            clearPortfolioHistory()
        }
        guard incoming.isLive else { portfolio = .unsynced; return }
        var hub = incoming
        if portfolio.isLive, portfolio.account?.accountMask == incoming.account?.accountMask {
            if let previous = portfolio.account?.updatedAt, previous <= now,
               let stamp = incoming.account?.updatedAt, stamp < previous {
                portfolioError = "Delayed portfolio snapshot · showing last known holdings"
                return
            }
            // A new account snapshot can include older quotes. Never carry removed symbols forward.
            for symbol in incoming.underlyingQuotes.keys {
                guard let previous = portfolio.underlyingQuoteDates[symbol], previous <= now,
                      let price = portfolio.underlyingQuotes[symbol], price > 0 else { continue }
                let stamp = incoming.underlyingQuoteDates[symbol] ?? .distantPast
                if stamp < previous || stamp > now {
                    hub.underlyingQuotes[symbol] = price
                    hub.underlyingQuoteDates[symbol] = previous
                }
            }
        }
        portfolio = hub
    }

    private static func denied(_ error: Error) -> Bool {
        guard let failure = error as? MissionControlError else { return false }
        return [.unauthorized, .missingAPIKey, .http(401), .http(403)].contains(failure)
    }

    private func denyPortfolio() {
        portfolioDenied = true
        portfolioError = "Portfolio access denied · reconnect in Settings"
        portfolio = .unsynced
        snapshot.positions = []
        clearPortfolioHistory()
    }

    private func clearPortfolioHistory() {
        for symbol in tickerDetails.keys { tickerDetails[symbol]?.positions = [] }
        historyRequest += 1
        ledgerRequest += 1
        historyError = nil
        calendarError = nil
        analyticsBreakdown = .empty
        weeklyScorecard = .empty
        blotter = .empty
        calendarRequest += 1
        historyLoading = false
        calendarLoading = false
        portfolioHistory = .empty
        portfolioCalendar = .empty
        cashflows = .empty
        cashflowsLoaded = false
    }

    nonisolated static func loadPortfolio(_ svc: MissionControlService) async -> Result<PortfolioHub, Error> {
        do { return .success(try await svc.portfolio()) }
        catch { return .failure(error) }
    }

    // MARK: Round 8: AI fleet + system health

    /// Soft-fail: older servers 404 these; trading tabs are never affected and health is computed locally.
    public func refreshRound8() async {
        let gen = generation
        let ok = await fetchQuiet({ try await $0.aiFleet() }) { f in
            self.aiFleet = f
            self.syncCooldownRemaining = max(self.syncCooldownRemaining, f.sync.cooldownRemainingSec)
            if let a = self.activeReauth, let s = f.account(a.accountId)?.reauth, s.id == a.id { self.activeReauth = s }
        }
        guard gen == generation, !Task.isCancelled else { return }
        if ok { aiFleetError = nil }
        let server = await fetchQuiet({ try await $0.healthSummary() }) { self.healthSummary = $0 }
        if !server && gen == generation && !Task.isCancelled { healthSummary = localHealth() }
    }

    // MARK: Round 9: cashflows, blotter, weekly scorecard

    /// Soft-fail like Round 8: older servers 404 these and the cards fall back to local math / empty states.
    public func refreshRound9() async {
        guard !portfolioDenied else { return }
        _ = await loadCashflows()
        _ = await loadBlotter(category: blotterCategory)
        _ = await loadWeeklyScorecard(week: weeklyScorecard.isEmpty ? nil : weeklyScorecard.weekStart)
    }

    /// Daily 1σ expected move for SPY/QQQ: ATM straddle → ATM IV (loaded chain) → VIX → realized vol of loaded closes.
    public func expectedMove(for symbol: String, reference: Double? = nil) -> ExpectedMove? {
        let sym = symbol.uppercased()
        guard ExpectedMoveEngine.supported.contains(sym) else { return nil }
        let bars = (marketBars[Self.barsKey(sym, .oneMonth)] ?? marketBars[Self.barsKey(sym, .oneDay)])?.bars ?? []
        guard let ref = reference ?? livePrice(sym) ?? bars.last?.close, ref > 0 else { return nil }
        var iv: Double?, straddle: Double?
        if let chain = optionsChain(sym) {
            let atmCall = chain.calls.min { abs($0.strike - ref) < abs($1.strike - ref) }
            let atmPut = chain.puts.min { abs($0.strike - ref) < abs($1.strike - ref) }
            iv = atmCall?.iv ?? atmPut?.iv
            if chain.expiry == R9Format.day(clock()), let c = atmCall?.mid, let p = atmPut?.mid, c > 0, p > 0 { straddle = c + p }
        }
        let vix = snapshot.indicators.first { $0.symbol.uppercased() == "VIX" }?.price
        return ExpectedMoveEngine.compute(symbol: sym, reference: ref, atmIV: iv, straddle: straddle, vix: vix, closes: bars.map(\.close))
    }

    /// Cashflow-adjusted trading P&L / TWR / HWM over the loaded equity history window.
    public var cashflowAdjusted: CashflowAdjustedSummary {
        CashflowMath.summary(points: portfolioHistory.points, cashflows: cashflows.cashflows)
    }
    public var tradingSeries: [TradingReturnPoint] {
        CashflowMath.tradingSeries(points: portfolioHistory.points, cashflows: cashflows.cashflows)
    }

    @discardableResult
    public func loadCashflows() async -> Bool {
        guard !portfolioDenied else { return false }
        let gen = generation
        ledgerRequest += 1
        let request = ledgerRequest
        let result = try? await makeService(settings, apiKey).fetchCashflows()
        guard gen == generation, request == ledgerRequest, !portfolioDenied, !Task.isCancelled else { return false }
        cashflowsLoaded = result != nil
        if let result { cashflows = result }
        return cashflowsLoaded
    }

    // The legacy GET caps the latest entries at 500. At that boundary only a window
    // starting after the oldest returned entry is known to be fully covered.
    public var canAdjustHistory: Bool {
        guard cashflowsLoaded, cashflows.summary.count == cashflows.cashflows.count,
              let start = portfolioHistory.points.first?.recordedAt else { return false }
        return cashflows.cashflows.count < 500 || (cashflows.cashflows.last?.occurredAt ?? .distantFuture) <= start
    }

    @discardableResult
    public func addCashflow(amount: Double, type: CashflowType, occurredAt: Date? = nil, note: String = "") async -> Bool {
        guard amount > 0, amount.isFinite else { cashflowError = "Enter an amount above $0"; return false }
        let gen = generation
        do {
            let r = try await makeService(settings, apiKey).createCashflow(CashflowCreateRequest(amount: amount, flowType: type, occurredAt: occurredAt, note: note))
            guard gen == generation else { return false }
            var list = cashflows.cashflows
            if let cf = r.cashflow { list.append(cf) }
            ledgerRequest += 1
            cashflows = CashflowsResponse(cashflows: list, summary: r.summary); cashflowError = nil
            return true
        } catch {
            if isCancellationError(error) { return false }
            cashflowError = error.localizedDescription; return false
        }
    }

    @discardableResult
    public func deleteCashflow(id: String) async -> Bool {
        let gen = generation
        do {
            let r = try await makeService(settings, apiKey).deleteCashflow(id: id)
            guard gen == generation else { return false }
            ledgerRequest += 1
            cashflows = CashflowsResponse(cashflows: cashflows.cashflows.filter { $0.id != id }, summary: r.summary); cashflowError = nil
            return true
        } catch {
            if isCancellationError(error) { return false }
            cashflowError = error.localizedDescription; return false
        }
    }

    @discardableResult
    public func loadBlotter(category: BlotterCategory, limit: Int = 60) async -> Bool {
        blotterCategory = category
        return await fetchQuiet({ try await $0.fetchBlotter(category: category, limit: limit) }) { self.blotter = $0 }
    }

    @discardableResult
    public func loadWeeklyScorecard(week: String? = nil) async -> Bool {
        await fetchQuiet({ try await $0.fetchWeeklyScorecard(week: week) }) { self.weeklyScorecard = $0 }
    }

    @discardableResult
    public func generateWeeklyScorecard(week: String? = nil) async -> Bool {
        await fetchQuiet({ try await $0.generateWeeklyScorecard(week: week) }) { self.weeklyScorecard = $0 }
    }

    public func localHealth() -> SystemHealthSummary {
        AiFleetLogic.computeLocalHealth(heartbeats: snapshot.heartbeats, portfolioSyncedAt: portfolio.isLive ? portfolio.account?.updatedAt : nil,
                                        aiFleet: aiFleet, now: clock())
    }

    /// Metadata-only sync request (60s cooldown, enforced client + server side).
    public func triggerAiFleetSync() async {
        guard syncCooldownRemaining <= 0 else { return }
        let gen = generation
        do {
            let r = try await makeService(settings, apiKey).triggerAiFleetSync()
            guard gen == generation else { return }
            syncCooldownRemaining = r.cooldownRemainingSec > 0 ? r.cooldownRemainingSec : (r.ok ? AiFleetLogic.syncCooldownSeconds : 0)
            aiFleetError = r.ok ? nil : (r.error ?? "Sync failed")
            if r.ok { await refreshRound8() }
        } catch {
            if isCancellationError(error) { return }
            aiFleetError = error.localizedDescription
        }
    }

    public func startReauth(for accountId: String) async {
        let gen = generation
        do {
            let r = try await makeService(settings, apiKey).startAiFleetReauth(accountId: accountId)
            guard gen == generation else { return }
            if let s = r.session { activeReauth = s; aiFleetError = nil } else { aiFleetError = r.error ?? "Re-auth unavailable" }
        } catch {
            if isCancellationError(error) { return }
            aiFleetError = error.localizedDescription
        }
    }

    public func dismissReauth() { activeReauth = nil }

    /// Called once per second by the UI timer while cooling down.
    public func tickSyncCooldown() { if syncCooldownRemaining > 0 { syncCooldownRemaining -= 1 } }

    // MARK: Round 3: briefs, daily control, ticker detail

    /// Optional feeds: failures/cancellations never block the main refresh or raise the main banner.
    private func refreshRound3() async {
        _ = await fetchQuiet({ try await $0.fetchBriefs(limit: 14) }) { self.briefs = $0 }
        if !isUpdatingControl {
            _ = await fetchQuiet({ try await $0.fetchDailyControl(date: nil) }) { self.dailyControl = $0 }
        }
    }

    @discardableResult
    public func loadBriefs(limit: Int = 14) async -> Bool {
        await fetchExtra({ try await $0.fetchBriefs(limit: limit) }) { self.briefs = $0 }
    }

    @discardableResult
    public func loadDailyControl(date: String? = nil) async -> Bool {
        await fetchExtra({ try await $0.fetchDailyControl(date: date) }) { self.dailyControl = $0 }
    }

    // MARK: Round 4: P&L calendar, catalysts, internals, price alerts

    /// Optional feeds; older servers 404 them silently.
    private func refreshRound4() async {
        _ = await fetchQuiet({ try await $0.fetchMarketInternals() }) { self.marketInternals = $0 }
        _ = await fetchQuiet({ try await $0.fetchCatalystCalendar(days: 30) }) { self.catalystCalendar = $0 }
        if !calendarLoading { _ = await fetchPortfolioCalendar(month: requestedMonth) }
        _ = await fetchQuiet({ try await $0.fetchPriceAlerts(symbol: nil) }) { self.priceAlerts = $0.alerts }
    }

    @discardableResult
    public func fetchPortfolioCalendar(month: String? = nil) async -> Bool {
        guard !portfolioDenied else { return false }
        calendarRequest += 1
        let request = calendarRequest, gen = generation
        if month != portfolioCalendar.month { portfolioCalendar = .empty }
        requestedMonth = month
        calendarLoading = true
        calendarError = nil
        let result = try? await makeService(settings, apiKey).fetchPortfolioCalendar(month: month)
        guard gen == generation, request == calendarRequest else { return false }
        calendarLoading = false
        guard !Task.isCancelled else { return false }
        guard let result, month == nil || result.month == month else {
            calendarError = "Portfolio calendar unavailable for this month."
            return false
        }
        portfolioCalendar = result
        return true
    }

    @discardableResult
    public func fetchCatalystCalendar(days: Int = 30) async -> Bool {
        await fetchQuiet({ try await $0.fetchCatalystCalendar(days: days) }) { self.catalystCalendar = $0 }
    }

    @discardableResult
    public func fetchMarketInternals() async -> Bool {
        await fetchQuiet({ try await $0.fetchMarketInternals() }) { self.marketInternals = $0 }
    }

    /// Loads alerts; a symbol filter merges into the cached list instead of replacing other symbols.
    @discardableResult
    public func fetchPriceAlerts(symbol: String? = nil) async -> Bool {
        await fetchQuiet({ try await $0.fetchPriceAlerts(symbol: symbol) }) { r in
            if let s = symbol?.uppercased(), !s.isEmpty {
                self.priceAlerts = self.priceAlerts.filter { $0.symbol != s } + r.alerts
            } else { self.priceAlerts = r.alerts }
        }
    }

    // MARK: Round 5: analytics, news accuracy, feedback, options chain

    private func refreshRound5() async {
        _ = await fetchQuiet({ try await $0.fetchAnalyticsBreakdown() }) { self.analyticsBreakdown = $0 }
        _ = await fetchQuiet({ try await $0.fetchNewsAccuracy() }) { self.newsAccuracy = $0 }
        _ = await fetchFeedback()
        _ = await fetchTickerHistory()
    }

    @discardableResult
    public func fetchTickerHistory() async -> Bool {
        await fetchQuiet({ try await $0.fetchHistory(limit: TickerHistoryResponse.limit) }) { r in
            // Keep locally recorded views that the server hasn't echoed yet.
            let ids = Set(r.items.map(\.id))
            let pending = self.tickerHistory.filter { p in p.id.hasPrefix("local-") && !ids.contains(p.id)
                && !r.items.contains(where: { s in s.symbol == p.symbol && s.eventType == p.eventType && abs(s.ts.timeIntervalSince(p.ts)) < 5 }) }
            self.tickerHistory = TickerHistoryResponse(items: pending + r.items).items
        }
    }

    /// Optimistically logs a "viewed" event and POSTs /api/history { symbol, event_type: "viewed", source: "ios" }.
    public func recordTickerViewed(_ symbol: String, assetClass: HistoryAssetClass? = nil, price: Double? = nil) async {
        let sym = symbol.uppercased()
        guard !sym.isEmpty else { return }
        let now = clock()
        let cls = assetClass ?? (["SPY", "QQQ", "IWM", "DIA"].contains(sym) ? .etf : (sym.hasSuffix("-USD") || sym == "BTC" || sym == "ETH" ? .crypto : .stock))
        let px = price ?? snapshot.indicators.first { $0.symbol.uppercased() == sym }?.price
        let entry = TickerHistoryEntry(id: "local-\(sym)-\(Int(now.timeIntervalSince1970 * 1000))", symbol: sym, eventType: "viewed",
                                       assetClass: cls, source: "ios", price: px, ts: now)
        tickerHistory = TickerHistoryResponse(items: [entry] + tickerHistory).items
        _ = await fetchQuiet({ try await $0.recordHistory(symbol: sym, eventType: "viewed", source: "ios") }) { _ in }
    }

    @discardableResult
    public func fetchAnalyticsBreakdown() async -> Bool {
        await fetchQuiet({ try await $0.fetchAnalyticsBreakdown() }) { self.analyticsBreakdown = $0 }
    }

    @discardableResult
    public func fetchNewsAccuracy() async -> Bool {
        await fetchQuiet({ try await $0.fetchNewsAccuracy() }) { self.newsAccuracy = $0 }
    }

    @discardableResult
    public func fetchFeedback(unreadOnly: Bool = false, targetType: FeedbackTargetType? = nil, targetID: String? = nil) async -> Bool {
        await fetchQuiet({ try await $0.fetchFeedback(unreadOnly: unreadOnly, targetType: targetType, targetID: targetID) }) { r in
            if targetType == nil && targetID == nil && !unreadOnly { self.feedback = r.feedback }
            else { let ids = Set(r.feedback.map(\.id)); self.feedback = self.feedback.filter { !ids.contains($0.id) } + r.feedback }
            self.feedbackUnreadCount = unreadOnly || (targetType == nil && targetID == nil) ? r.unreadCount : self.feedbackUnreadCount
        }
    }

    public func feedback(for type: FeedbackTargetType, id: String) -> [TradeFeedbackItem] {
        feedback.filter { $0.targetType == type && $0.targetID == id }
    }

    @discardableResult
    public func submitFeedback(targetType: FeedbackTargetType, targetID: String, symbol: String? = nil, reaction: FeedbackReaction? = nil, note: String) async -> TradeFeedbackItem? {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || reaction != nil else { return nil }
        let gen = generation
        do {
            let item = try await makeService(settings, apiKey).submitFeedback(targetType: targetType, targetID: targetID, symbol: symbol,
                                                                                  reaction: reaction?.rawValue, note: trimmed.isEmpty ? (reaction?.emojiFreeLabel ?? "") : trimmed)
            guard gen == generation else { return nil }
            feedback.removeAll { $0.id == item.id }; feedback.insert(item, at: 0); feedbackError = nil
            if item.unread { feedbackUnreadCount += 1 }
            return item
        } catch {
            if gen == generation { feedbackError = error.localizedDescription }
            return nil
        }
    }

    @discardableResult
    public func fetchOptionsChain(symbol: String, expiry: String? = nil) async -> Bool {
        let sym = symbol.uppercased()
        latestExpiry[sym] = expiry ?? "default"
        return await fetchQuiet({ try await $0.fetchOptionsChain(symbol: sym, expiry: expiry) }) {
            // Never file a response for a different expiry under the requested one.
            if let expiry, let got = $0.expiry, got != expiry { return }
            self.optionsChains[Self.chainKey(sym, expiry)] = $0
        }
    }

    public static func chainKey(_ symbol: String, _ expiry: String?) -> String { "\(symbol.uppercased())|\(expiry ?? "default")" }

    /// Chain for exactly this expiry; with none given, the most recently requested one. nil until it has loaded.
    public func optionsChain(_ symbol: String, expiry: String? = nil) -> OptionsChainResponse? {
        let wanted = expiry ?? latestExpiry[symbol.uppercased()]
        if let hit = optionsChains[Self.chainKey(symbol, wanted)] { return hit }
        // Not loaded: keep the expiry list (so the user can switch or retry) but never show another expiry's strikes.
        let prefix = symbol.uppercased() + "|"
        guard var other = optionsChains.first(where: { $0.key.hasPrefix(prefix) })?.value else { return nil }
        other.expiry = wanted == "default" ? nil : wanted; other.calls = []; other.puts = []
        return other
    }

    public func priceAlerts(for symbol: String) -> [PriceAlert] { priceAlerts.filter { $0.symbol == symbol.uppercased() } }

    @discardableResult
    public func createPriceAlert(symbol: String, targetPrice: Double, direction: String, label: String? = nil, note: String? = nil) async -> PriceAlert? {
        let gen = generation
        do {
            let a = try await makeService(settings, apiKey).createPriceAlert(symbol: symbol.uppercased(), targetPrice: targetPrice,
                                                                             direction: direction, label: label, note: note)
            guard gen == generation else { return nil }
            priceAlerts.removeAll { $0.id == a.id }; priceAlerts.append(a); priceAlertError = nil
            return a
        } catch {
            if isCancellationError(error) || Task.isCancelled { return nil }
            if gen == generation { priceAlertError = error.localizedDescription }
            return nil
        }
    }

    /// Optimistic delete; restores the alert on a real failure.
    @discardableResult
    public func deletePriceAlert(id: String) async -> Bool {
        let gen = generation
        let previous = priceAlerts
        priceAlerts.removeAll { $0.id == id }
        do {
            _ = try await makeService(settings, apiKey).deletePriceAlert(id: id)
            if gen == generation { priceAlertError = nil }
            return true
        } catch {
            if isCancellationError(error) || Task.isCancelled { return false }
            if gen == generation { priceAlerts = previous; priceAlertError = error.localizedDescription }
            return false
        }
    }

    // MARK: Round 7: sparklines, live quotes for any ticker, trade chimes

    /// One batched `/api/market/sparklines` call for every unique base symbol. Non-fatal: on error or an empty answer it
    /// falls back to already-loaded 1D bars, so rows render a sparkline (or a flat line) and never an error.
    @discardableResult
    public func loadSparklines(for symbols: [String]) async -> Bool {
        let syms = SparklinesResponse.batchSymbols(symbols)
        guard !syms.isEmpty else { return false }
        sparklineRequests += 1
        let gen = generation
        let got = try? await makeService(settings, apiKey).fetchSparklines(symbols: syms)
        guard gen == generation, !Task.isCancelled else { return false }
        var merged = sparklines
        for s in syms {
            if let set = got?[s], set.points.count >= 2 { merged[s] = set; continue }
            if let bars = marketBars[Self.barsKey(s, .oneDay)], bars.bars.count >= 2 {
                merged[s] = SparklinePointSet(symbol: s, points: bars.bars.suffix(60).map(\.close))
            }
        }
        sparklines = merged
        return got.map { !$0.isEmpty } ?? false
    }
    public func sparkline(_ symbol: String) -> SparklinePointSet? { sparklines[SymbolSearchEngine.baseSymbol(symbol)] }

    /// Best available live price for any ticker: market feed, then latest 1D bar, then last sparkline point.
    public func quotePrice(_ symbol: String) -> Double? {
        let s = symbol.uppercased()
        if let p = livePrice(s) { return p }
        if let c = marketBars[Self.barsKey(s, .oneDay)]?.bars.last?.close { return c }
        return sparklines[s]?.points.last
    }

    /// Match the fallback order of quotePrice. A sparkline or an untimed spot has no known quote age.
    public func quoteTime(_ symbol: String) -> Date? {
        let s = symbol.uppercased()
        if livePrice(s) != nil { return markTime(s) }
        return marketBars[Self.barsKey(s, .oneDay)]?.bars.last?.ts
    }

    /// Price, change and timestamp must describe the same observation. A spot-only
    /// source cannot establish the previous close or any of the session statistics.
    public func quoteSnapshot(_ symbol: String) -> TickerSnapshot? {
        let sym = symbol.uppercased()
        guard let price = quotePrice(sym) else { return nil }
        let time = quoteTime(sym)
        if let row = tickerDetails[sym]?.snapshot, row.price == price, row.updatedAt == time {
            return row
        }
        guard let i = snapshot.indicators.first(where: {
            $0.symbol.uppercased() == sym && $0.price == price && $0.asOf == (time ?? .distantPast)
        }) else { return TickerSnapshot(symbol: sym, price: price, updatedAt: time) }
        let prev = i.dayChange.map { i.price - $0 }
        return TickerSnapshot(symbol: sym, price: i.price, prevClose: prev, dayChange: i.dayChange, dayChangePct: i.dayChangePct,
                              dayHigh: i.dayHigh, dayLow: i.dayLow, volume: i.volume.map(Double.init), rvol: i.rvolValue, atr: i.atrValue,
                              rsi14: i.rsi14, macd: i.macd?.line, macdSignal: i.macd?.signal, macdHist: i.macd?.histogram,
                              trendStrength: i.trendStrength, vwap: i.vwapValue, ema9: i.ema9Value, ema20: i.ema20Value, orbHigh: i.orbHighValue, orbLow: i.orbLowValue,
                              updatedAt: time)
    }

    /// The pulse describes the whole feed. A fresh transport or one fast symbol cannot hide stale data.
    public var lastQuoteAt: Date? {
        let now = clock()
        guard snapshot.indicators.allSatisfy({ $0.asOf != .distantPast && $0.asOf <= now }) else { return nil }
        return snapshot.indicators.map(\.asOf).min()
    }

    public func markTime(_ symbol: String) -> Date? { bestMark(symbol.uppercased())?.time }

    private func observeTrades(_ positions: [PositionMonitor]) {
        var q: [String: Double] = [:]
        for p in positions { q[p.id, default: 0] += abs(p.quantity) }
        let t = chimeEngine.observe(q)
        lastTradeTransitions = t
        if displayPreferences.tradeChimesEnabled, let first = t.first { TradeChimeEngine.play(first) }
    }

    /// Like fetchExtra but never touches chartError (older servers 404 these endpoints).
    private func fetchQuiet<T>(_ op: (MissionControlService) async throws -> T, apply: (T) -> Void) async -> Bool {
        guard !Task.isCancelled else { return false }
        let gen = generation
        do {
            let v = try await op(try makeService(settings, apiKey))
            guard gen == generation, !Task.isCancelled else { return false }
            apply(v); return true
        } catch { return false }
    }

    @discardableResult
    public func loadTickerDetail(symbol: String) async -> Bool {
        let sym = symbol.uppercased()
        return await fetchExtra({ try await $0.fetchTickerDetail(symbol: sym) }) { response in
            guard response.symbol == sym else { return }
            var next = response
            if self.portfolioDenied { next.positions = [] }
            if let previous = self.tickerDetails[sym]?.snapshot, let at = previous.updatedAt, at <= self.clock(),
               (next.snapshot?.updatedAt ?? .distantPast) < at || (next.snapshot?.updatedAt ?? .distantPast) > self.clock() ||
                (next.snapshot?.price ?? 0) <= 0 {
                next.snapshot = previous
            }
            self.tickerDetails[sym] = next
        }
    }

    public func tickerDetail(_ symbol: String) -> TickerDetailResponse? { tickerDetails[symbol.uppercased()] }

    public func setPausedNewEntries(_ paused: Bool) async { await updateControl(DailyControlUpdate(pausedNewEntries: paused)) }
    public func setRiskPreference(_ pref: RiskPreference) async { await updateControl(DailyControlUpdate(riskPreference: pref)) }
    public func saveDailyNote(_ note: String) async {
        await updateControl(DailyControlUpdate(note: note.trimmingCharacters(in: .whitespacesAndNewlines)))
    }
    public func requestRerollPlan() async { await updateControl(DailyControlUpdate(rerollPlan: true)) }

    /// Optimistic update; reverts to the previous state on a real failure, keeps it on cancellation.
    private func updateControl(_ update: DailyControlUpdate) async {
        let gen = generation
        let previous = dailyControl
        if update.rerollPlan != true { dailyControl = update.applied(to: dailyControl, now: clock()) }
        isUpdatingControl = true
        defer { if gen == generation { isUpdatingControl = false } }
        do {
            let s = try await makeService(settings, apiKey).updateDailyControl(update)
            guard gen == generation else { return }
            dailyControl = s; controlError = nil
        } catch {
            if isCancellationError(error) || Task.isCancelled { return }
            guard gen == generation else { return }
            dailyControl = previous
            controlError = error.localizedDescription
        }
    }

    // MARK: Watchlist

    private func applyWatchlist(_ w: WatchlistResponse) {
        let core = w.coreSymbols.isEmpty ? WatchlistResponse.defaultCore : w.coreSymbols
        coreSymbols = Set(core.map { $0.uppercased() })
        var seen = Set<String>(); var list: [String] = []
        for s in core + w.symbols { let u = s.uppercased(); if seen.insert(u).inserted { list.append(u) } }
        watchlist = list
    }

    public func isCoreSymbol(_ symbol: String) -> Bool { coreSymbols.contains(symbol.uppercased()) }

    public func addWatchlistSymbol(_ symbol: String) async {
        guard let sym = WatchlistSymbol.normalize(symbol) else { lastError = "Enter a valid ticker symbol."; return }
        guard !watchlist.contains(sym) else { return }
        await mutateWatchlist { try await $0.addWatchlistSymbol(sym) }
    }

    public func removeWatchlistSymbol(_ symbol: String) async {
        let sym = symbol.uppercased()
        guard !isCoreSymbol(sym) else { return }   // SPY / QQQ / VIX are never removable.
        await mutateWatchlist { try await $0.removeWatchlistSymbol(sym) }
    }

    private func mutateWatchlist(_ op: (MissionControlService) async throws -> WatchlistResponse) async {
        let gen = generation
        watchlistBusy = true
        defer { watchlistBusy = false }
        do {
            let w = try await op(try makeService(settings, apiKey))
            guard gen == generation else { return }
            applyWatchlist(w)
            lastError = nil
        } catch {
            if isCancellationError(error) || Task.isCancelled { return }
            guard gen == generation else { return }
            lastError = error.localizedDescription
        }
    }

    public func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                let seconds = max(2, self.settings.refreshSeconds)
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
        }
    }

    public func stopPolling() {
        pollTask?.cancel(); pollTask = nil
        refreshTask?.cancel(); refreshTask = nil; isRefreshing = false
    }

    private func restartPolling() {
        guard pollTask != nil else { return }
        stopPolling(); startPolling()
    }

    // MARK: Test alert

    public func sendTestAlert() async {
        guard !isSendingAlert else { return }
        isSendingAlert = true; alertStatus = nil
        defer { isSendingAlert = false }
        do {
            let r = try await makeService(settings, apiKey).sendTestAlert()
            alertStatus = (r.delivered ? "Sent: " : "Not delivered: ") + r.message
        } catch {
            alertStatus = "Failed: \(error.localizedDescription)"
        }
    }

    // MARK: Native APNs push registration

    /// Maps a platform authorization status (UNAuthorizationStatus raw meaning) onto the push state.
    public func updatePushAuthorization(_ status: PushAuthorizationStatus) {
        switch status {
        case .authorized, .provisional, .ephemeral: updatePushAuthorization(granted: true, denied: false)
        case .denied: updatePushAuthorization(granted: false, denied: true)
        case .notDetermined: updatePushAuthorization(granted: false, denied: false)
        }
    }

    public func updatePushAuthorization(granted: Bool, denied: Bool) {
        if denied {
            pushState = .denied
        } else if !granted {
            pushState = .notAuthorized
        } else if let token = deviceToken, !token.isEmpty {
            if !pushState.isRegistered { pushState = .awaitingToken }
        } else {
            pushState = .awaitingToken
        }
    }

    public func handleDeviceToken(_ data: Data, environment: APNsEnvironment = .production, label: String? = nil) {
        let hex = APNsTokenEncoding.hexString(from: data)
        guard !hex.isEmpty else { return }
        deviceToken = hex
        deviceEnvironment = environment
        deviceLabel = label
        defaults.set(hex, forKey: Self.deviceTokenKey)
        defaults.set(environment.rawValue, forKey: Self.deviceEnvKey)
        if let label { defaults.set(label, forKey: Self.deviceLabelKey) }
        Task { [weak self] in await self?.syncDeviceRegistrationIfNeeded() }
    }

    public func handlePushRegistrationError(_ message: String) {
        pushState = .failed(message)
    }

    public func syncDeviceRegistrationIfNeeded() async {
        guard let token = deviceToken, !token.isEmpty else { return }
        guard settings.usesLive, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            // Demo mode or no key: the token is kept and synced once live settings exist.
            if !pushState.isRegistered { pushState = .awaitingToken }
            return
        }
        do {
            let svc = try makeService(settings, apiKey)
            let res = try await svc.registerDevice(token: token, environment: deviceEnvironment, label: deviceLabel)
            if res.ok && res.registered {
                pushState = .registered(tokenPrefix: res.tokenPrefix ?? String(token.prefix(8)))
            } else {
                pushState = .failed("Server did not confirm registration")
            }
        } catch where isCancellationError(error) {
            return
        } catch {
            pushState = .failed(error.localizedDescription)
        }
    }
}
