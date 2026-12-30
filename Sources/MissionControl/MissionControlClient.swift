import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Coding

public enum MissionControlCoding {
    private static func formatter(fractional: Bool) -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = fractional ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return f
    }
    public static func iso(_ date: Date) -> String { formatter(fractional: false).string(from: date) }

    /// Accepts ISO-8601 with or without fractional seconds (Postgres/Neon emits both), or epoch seconds/millis.
    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            if let n = try? c.decode(Double.self) {
                return Date(timeIntervalSince1970: n > 10_000_000_000 ? n / 1000 : n)
            }
            let s = try c.decode(String.self)
            if let d = formatter(fractional: true).date(from: s) ?? formatter(fractional: false).date(from: s) { return d }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unrecognised date: \(s)")
        }
        return d
    }

    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .custom { date, enc in
            var c = enc.singleValueContainer(); try c.encode(iso(date))
        }
        return e
    }
}

// MARK: - Service

public enum MissionControlError: Error, Equatable, LocalizedError {
    case invalidEndpoint
    case insecureEndpoint
    case missingAPIKey
    case unauthorized
    case http(Int)
    case decoding(String)
    case transport(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint: return "The Mission Control URL is not valid."
        case .insecureEndpoint: return "Mission Control needs an https:// URL."
        case .missingAPIKey: return "Add your API key in Settings."
        case .unauthorized: return "The server rejected the API key (401/403)."
        case .http(let c): return "The server answered HTTP \(c)" + (MissionControlClient.isTransient(status: c) ? " (temporary; showing last data)." : ".")
        case .decoding(let m): return "Could not read the server's answer: \(m)"
        case .transport(let m): return m
        }
    }
}

public protocol MissionControlService: Sendable {
    func heartbeats() async throws -> [MachineHeartbeat]
    func market() async throws -> [MarketIndicators]
    func positions() async throws -> [PositionMonitor]
    func shadow() async throws -> [ShadowStrategy]
    func catalysts() async throws -> [NewsHeadline]
    func packets() async throws -> [EventPacket]
    func sendTestAlert() async throws -> AlertTestResult
    /// GET /api/portfolio. Services without a portfolio feed report `.unsynced` (never placeholder numbers).
    func portfolio() async throws -> PortfolioHub
    /// GET /api/focus. Services without a focus feed report an empty board.
    func focus() async throws -> FocusFeed
    func registerDevice(token: String, environment: APNsEnvironment, label: String?) async throws -> DeviceRegistrationResult
    /// GET /api/watchlist. Optional: older servers without it are tolerated by the store.
    func watchlist() async throws -> WatchlistResponse
    /// POST /api/watchlist { "symbol": ... }
    func addWatchlistSymbol(_ symbol: String) async throws -> WatchlistResponse
    /// DELETE /api/watchlist?symbol=...
    func removeWatchlistSymbol(_ symbol: String) async throws -> WatchlistResponse
    /// GET /api/market/bars?symbol=&range=
    func marketBars(symbol: String, range: ChartRange) async throws -> MarketBarsResponse
    /// GET /api/portfolio/history?range=
    func portfolioHistory(range: EquityRange) async throws -> PortfolioHistoryResponse
    /// GET /api/decisions?symbol=&action=&limit=
    func decisions(symbol: String?, action: DecisionAction?, limit: Int) async throws -> DecisionsResponse
    /// GET /api/strategies/scorecard (Round 2). Older servers 404; the store then computes it locally.
    func fetchStrategyScorecard() async throws -> StrategyScorecardResponse
    /// GET /api/ticker/<SYMBOL> (Round 3)
    func fetchTickerDetail(symbol: String) async throws -> TickerDetailResponse
    /// GET /api/briefs?limit= (Round 3)
    func fetchBriefs(limit: Int) async throws -> BriefsResponse
    /// GET /api/control[?date=] (Round 3)
    func fetchDailyControl(date: String?) async throws -> DailyControlState
    /// POST /api/control with a partial body (Round 3)
    func updateDailyControl(_ update: DailyControlUpdate) async throws -> DailyControlState
    /// GET /api/portfolio/calendar?month=YYYY-MM (Round 4)
    func fetchPortfolioCalendar(month: String?) async throws -> PortfolioCalendarResponse
    /// GET /api/calendar?days=&type=all (Round 4)
    func fetchCatalystCalendar(days: Int) async throws -> CatalystCalendarResponse
    /// GET /api/market/internals (Round 4)
    func fetchMarketInternals() async throws -> MarketInternalsResponse
    /// GET /api/price-alerts[?symbol=] (Round 4)
    func fetchPriceAlerts(symbol: String?) async throws -> PriceAlertsResponse
    /// POST /api/price-alerts (Round 4)
    func createPriceAlert(symbol: String, targetPrice: Double, direction: String, label: String?, note: String?) async throws -> PriceAlert
    /// DELETE /api/price-alerts?id= (Round 4)
    func deletePriceAlert(id: String) async throws -> String
    /// GET /api/analytics/breakdown (Round 5)
    func fetchAnalyticsBreakdown() async throws -> AnalyticsBreakdownResponse
    /// GET /api/news/accuracy (Round 5)
    func fetchNewsAccuracy() async throws -> NewsAccuracyResponse
    /// GET /api/feedback?unread=&target_type=&target_id= (Round 5)
    func fetchFeedback(unreadOnly: Bool, targetType: FeedbackTargetType?, targetID: String?) async throws -> FeedbackListResponse
    /// POST /api/feedback (Round 5)
    func submitFeedback(targetType: FeedbackTargetType, targetID: String, symbol: String?, reaction: String?, note: String) async throws -> TradeFeedbackItem
    /// GET /api/options/chain?symbol=&expiry= (Round 5)
    func fetchOptionsChain(symbol: String, expiry: String?) async throws -> OptionsChainResponse
    /// GET /api/history?limit=100 (Round 6)
    func fetchHistory(limit: Int) async throws -> TickerHistoryResponse
    /// POST /api/history { symbol, event_type, source } (Round 6)
    func recordHistory(symbol: String, eventType: String, source: String) async throws
    /// GET /api/market/sparklines?symbols=A,B,C (Round 7). One batched call for every visible row.
    func fetchSparklines(symbols: [String]) async throws -> SparklinesResponse
    /// GET /api/ai-fleet (Round 8)
    func aiFleet() async throws -> AiFleetResponse
    /// POST /api/ai-fleet/sync (Round 8). A 429 cooldown answers `ok: false` with `cooldownRemainingSec`.
    func triggerAiFleetSync() async throws -> AiFleetSyncResult
    /// POST /api/ai-fleet/reauth { account_id } (Round 8)
    func startAiFleetReauth(accountId: String) async throws -> AiFleetReauthResult
    /// GET /api/health-summary (Round 8). Older servers 404; the store computes it locally.
    func healthSummary() async throws -> SystemHealthSummary
    /// GET /api/portfolio/cashflows (Round 9)
    func fetchCashflows() async throws -> CashflowsResponse
    /// POST /api/portfolio/cashflows (Round 9)
    func createCashflow(_ request: CashflowCreateRequest) async throws -> CashflowMutationResult
    /// DELETE /api/portfolio/cashflows?id= (Round 9)
    func deleteCashflow(id: String) async throws -> CashflowMutationResult
    /// GET /api/blotter?category=&limit= (Round 9)
    func fetchBlotter(category: BlotterCategory, limit: Int) async throws -> BlotterResponse
    /// GET /api/scorecard/weekly?week= (Round 9)
    func fetchWeeklyScorecard(week: String?) async throws -> WeeklyScorecard
    /// POST /api/scorecard/weekly { week } (Round 9)
    func generateWeeklyScorecard(week: String?) async throws -> WeeklyScorecard
}

public extension MissionControlService {
    func portfolio() async throws -> PortfolioHub { .unsynced }
    func focus() async throws -> FocusFeed { .empty }
    func watchlist() async throws -> WatchlistResponse { throw MissionControlError.http(404) }
    func addWatchlistSymbol(_ symbol: String) async throws -> WatchlistResponse { throw MissionControlError.http(404) }
    func removeWatchlistSymbol(_ symbol: String) async throws -> WatchlistResponse { throw MissionControlError.http(404) }
    func marketBars(symbol: String, range: ChartRange) async throws -> MarketBarsResponse { throw MissionControlError.http(404) }
    func portfolioHistory(range: EquityRange) async throws -> PortfolioHistoryResponse { throw MissionControlError.http(404) }
    func decisions(symbol: String?, action: DecisionAction?, limit: Int) async throws -> DecisionsResponse { throw MissionControlError.http(404) }
    func fetchStrategyScorecard() async throws -> StrategyScorecardResponse { throw MissionControlError.http(404) }
    func fetchTickerDetail(symbol: String) async throws -> TickerDetailResponse { throw MissionControlError.http(404) }
    func fetchBriefs(limit: Int) async throws -> BriefsResponse { throw MissionControlError.http(404) }
    func fetchDailyControl(date: String?) async throws -> DailyControlState { throw MissionControlError.http(404) }
    func updateDailyControl(_ update: DailyControlUpdate) async throws -> DailyControlState { throw MissionControlError.http(404) }
    func fetchPortfolioCalendar(month: String?) async throws -> PortfolioCalendarResponse { throw MissionControlError.http(404) }
    func fetchCatalystCalendar(days: Int) async throws -> CatalystCalendarResponse { throw MissionControlError.http(404) }
    func fetchMarketInternals() async throws -> MarketInternalsResponse { throw MissionControlError.http(404) }
    func fetchPriceAlerts(symbol: String?) async throws -> PriceAlertsResponse { throw MissionControlError.http(404) }
    func createPriceAlert(symbol: String, targetPrice: Double, direction: String, label: String?, note: String?) async throws -> PriceAlert { throw MissionControlError.http(404) }
    func deletePriceAlert(id: String) async throws -> String { throw MissionControlError.http(404) }
    func fetchAnalyticsBreakdown() async throws -> AnalyticsBreakdownResponse { throw MissionControlError.http(404) }
    func fetchNewsAccuracy() async throws -> NewsAccuracyResponse { throw MissionControlError.http(404) }
    func fetchFeedback(unreadOnly: Bool, targetType: FeedbackTargetType?, targetID: String?) async throws -> FeedbackListResponse { throw MissionControlError.http(404) }
    func submitFeedback(targetType: FeedbackTargetType, targetID: String, symbol: String?, reaction: String?, note: String) async throws -> TradeFeedbackItem { throw MissionControlError.http(404) }
    func fetchOptionsChain(symbol: String, expiry: String?) async throws -> OptionsChainResponse { throw MissionControlError.http(404) }
    func fetchHistory(limit: Int) async throws -> TickerHistoryResponse { throw MissionControlError.http(404) }
    func recordHistory(symbol: String, eventType: String, source: String) async throws { throw MissionControlError.http(404) }
    func fetchSparklines(symbols: [String]) async throws -> SparklinesResponse { throw MissionControlError.http(404) }
    func aiFleet() async throws -> AiFleetResponse { throw MissionControlError.http(404) }
    func triggerAiFleetSync() async throws -> AiFleetSyncResult { throw MissionControlError.http(404) }
    func startAiFleetReauth(accountId: String) async throws -> AiFleetReauthResult { throw MissionControlError.http(404) }
    func healthSummary() async throws -> SystemHealthSummary { throw MissionControlError.http(404) }
    func fetchCashflows() async throws -> CashflowsResponse { throw MissionControlError.http(404) }
    func createCashflow(_ request: CashflowCreateRequest) async throws -> CashflowMutationResult { throw MissionControlError.http(404) }
    func deleteCashflow(id: String) async throws -> CashflowMutationResult { throw MissionControlError.http(404) }
    func fetchBlotter(category: BlotterCategory, limit: Int) async throws -> BlotterResponse { throw MissionControlError.http(404) }
    func fetchWeeklyScorecard(week: String?) async throws -> WeeklyScorecard { throw MissionControlError.http(404) }
    func generateWeeklyScorecard(week: String?) async throws -> WeeklyScorecard { throw MissionControlError.http(404) }

    func registerDevice(token: String, environment: APNsEnvironment, label: String?) async throws -> DeviceRegistrationResult {
        DeviceRegistrationResult(ok: true, registered: false, environment: environment.rawValue, tokenPrefix: String(token.prefix(8)))
    }

    /// Fetches every endpoint concurrently. Throws the first failure so the caller keeps its previous data.
    func snapshot(now: Date = Date()) async throws -> MissionControlSnapshot {
        async let h = heartbeats(), m = market(), p = positions(), s = shadow(), c = catalysts(), k = packets()
        // Focus is optional: a missing/failed /api/focus never blocks the rest of the refresh.
        async let f = try? focus()
        var snap = try await MissionControlSnapshot(heartbeats: h, indicators: m, positions: p, shadow: s,
                                                    headlines: c, packets: k, fetchedAt: now)
        snap.focus = await f ?? .empty
        return snap.normalized().fillingPositionPrices()
    }
}

public extension MissionControlSnapshot {
    /// Contract guarantees on the client side too: SPY, QQQ first in market data; shadow is SPY/QQQ only (no VIX).
    func normalized() -> MissionControlSnapshot {
        var out = self
        out.indicators = MarketSymbols.ordered(indicators)
        out.shadow = ShadowLeaderboard.spyQqqOnly(shadow)
        return out
    }

    /// Live position rows carry no last price; use the latest market snapshot for the same symbol.
    func fillingPositionPrices() -> MissionControlSnapshot {
        var out = self
        let prices = Dictionary(indicators.map { ($0.symbol.uppercased(), $0) }, uniquingKeysWith: { $0.asOf > $1.asOf ? $0 : $1 })
        out.positions = positions.map { p in
            guard !p.isOption, let quote = prices[p.symbol.uppercased()], quote.price > 0,
                  !p.lastIsLive || quote.asOf > (p.markAt ?? .distantPast) else { return p }
            var q = p; q.last = quote.price; q.lastIsLive = true
            q.markAt = quote.asOf == .distantPast ? nil : quote.asOf
            return q
        }
        return out
    }
}

/// Public-HTTPS client for Alena's Vercel/Neon API. No Tailscale, no VPN: plain `https://` with an API key.
public struct MissionControlClient: MissionControlService {
    public let baseURL: URL
    private let apiKey: String
    private let session: URLSession

    /// Validates the endpoint (https only) and the key up front.
    public init(endpoint: String, apiKey: String, session: URLSession = .shared) throws {
        let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = try Self.normalizedBaseURL(trimmed)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw MissionControlError.missingAPIKey }
        self.baseURL = url; self.apiKey = key; self.session = session
    }

    /// Retries for transient failures (network errors, 408/429/5xx). Exponential backoff from `retryBaseDelay`.
    public var maxRetries: Int = 2
    public var retryBaseDelay: Double = 0.5

    /// Validates and normalises a base URL: https only, a host, no query/fragment, no trailing slash.
    public static func normalizedBaseURL(_ endpoint: String) throws -> URL {
        let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var comps = URLComponents(string: trimmed), let scheme = comps.scheme?.lowercased(),
              let host = comps.host, !host.isEmpty, !host.contains(" ") else {
            throw MissionControlError.invalidEndpoint
        }
        guard scheme == "https" else { throw MissionControlError.insecureEndpoint }
        guard comps.query == nil, comps.fragment == nil, comps.user == nil, comps.password == nil else {
            throw MissionControlError.invalidEndpoint
        }
        comps.scheme = "https"
        comps.host = host.lowercased()
        while comps.path.hasSuffix("/") { comps.path.removeLast() }
        guard let url = comps.url else { throw MissionControlError.invalidEndpoint }
        return url
    }

    static func isTransient(status: Int) -> Bool { status == 408 || status == 429 || (500...599).contains(status) }

    public func request(path: String, method: String = "GET", query: [URLQueryItem]? = nil) -> URLRequest {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        let base = comps.path.hasSuffix("/") ? String(comps.path.dropLast()) : comps.path
        comps.path = base + path
        if let query { comps.queryItems = query }
        var req = URLRequest(url: comps.url!, timeoutInterval: 15)
        req.httpMethod = method
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if method != "GET" { req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return req
    }

    private func send(_ req: URLRequest) async throws -> Data {
        // Only idempotent GETs are retried; a POST (test alert / device upsert) is sent once.
        let attempts = req.httpMethod == "GET" ? max(0, maxRetries) + 1 : 1
        var lastError: Error = MissionControlError.transport("No HTTP response.")
        for attempt in 0..<attempts {
            try Task.checkCancellation()
            if attempt > 0 {
                let delay = retryBaseDelay * pow(2, Double(attempt - 1))
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            do { return try await sendOnce(req) }
            catch let e as MissionControlError {
                lastError = e
                switch e {
                case .transport: continue
                case .http(let c) where Self.isTransient(status: c): continue
                default: throw e
                }
            }
        }
        throw lastError
    }

    /// Single attempt that returns the status + body for any HTTP answer (used where 4xx bodies carry meaning, e.g. 429 cooldown).
    private func sendRaw(_ req: URLRequest) async throws -> (Int, Data) {
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: req) }
        catch where isCancellationError(error) { throw CancellationError() }
        catch { throw MissionControlError.transport((error as NSError).localizedDescription) }
        guard let http = response as? HTTPURLResponse else { throw MissionControlError.transport("No HTTP response.") }
        if http.statusCode == 401 || http.statusCode == 403 { throw MissionControlError.unauthorized }
        return (http.statusCode, data)
    }

    private func sendOnce(_ req: URLRequest) async throws -> Data {
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: req) }
        catch where isCancellationError(error) { throw CancellationError() }
        catch { throw MissionControlError.transport((error as NSError).localizedDescription) }
        guard let http = response as? HTTPURLResponse else { throw MissionControlError.transport("No HTTP response.") }
        switch http.statusCode {
        case 200..<300: return data
        case 401, 403: throw MissionControlError.unauthorized
        default: throw MissionControlError.http(http.statusCode)
        }
    }

    /// Endpoints may return a bare array or `{ "<key>": [...] }`; both are accepted.
    private func list<T: Decodable>(_ path: String, keys: [String], as: T.Type) async throws -> [T] {
        let data = try await send(request(path: path))
        return try Self.decodeList(data, keys: keys)
    }

    static func decodeList<T: Decodable>(_ data: Data, key: String) throws -> [T] {
        try decodeList(data, keys: [key])
    }

    /// Accepts a bare array or an object wrapping the array under any of keys (the live API uses
    /// machines, snapshots, positions, leaderboard, catalysts, packets).
    static func decodeList<T: Decodable>(_ data: Data, keys: [String]) throws -> [T] {
        let dec = MissionControlCoding.decoder()
        do {
            let top = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            if top is [Any] {
                return try dec.decode([T].self, from: data)
            }
            guard let obj = top as? [String: Any] else {
                throw MissionControlError.decoding("expected an array or an object")
            }
            guard let key = keys.first(where: { obj[$0] != nil }) else {
                throw MissionControlError.decoding("missing list; expected one of: " + keys.joined(separator: ", "))
            }
            if obj[key] is NSNull { return [] }
            guard let inner = obj[key] as? [Any] else {
                throw MissionControlError.decoding("\"\(key)\" is not an array")
            }
            return try dec.decode([T].self, from: JSONSerialization.data(withJSONObject: inner))
        } catch let e as MissionControlError {
            throw e
        } catch {
            throw MissionControlError.decoding(describe(error))
        }
    }

    /// Human-readable DecodingError with its coding path.
    static func describe(_ error: Error) -> String {
        func path(_ ctx: DecodingError.Context) -> String {
            let p = ctx.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
            return p.isEmpty ? "" : " at \(p)"
        }
        switch error {
        case DecodingError.keyNotFound(let k, let ctx): return "Key '\(k.stringValue)' not found\(path(ctx))"
        case DecodingError.typeMismatch(_, let ctx): return "Type mismatch\(path(ctx)): \(ctx.debugDescription)"
        case DecodingError.valueNotFound(_, let ctx): return "Value missing\(path(ctx))"
        case DecodingError.dataCorrupted(let ctx): return "Bad value\(path(ctx)): \(ctx.debugDescription)"
        default: return String(String(describing: error).prefix(160))
        }
    }

    public func heartbeats() async throws -> [MachineHeartbeat] { try await list("/api/heartbeat", keys: ["machines", "heartbeats"], as: MachineHeartbeat.self) }
    public func market() async throws -> [MarketIndicators] { try await list("/api/market", keys: ["snapshots", "indicators", "market"], as: MarketIndicators.self) }
    public func positions() async throws -> [PositionMonitor] { try await list("/api/positions", keys: ["positions"], as: PositionMonitor.self) }
    public func shadow() async throws -> [ShadowStrategy] { try await list("/api/shadow", keys: ["leaderboard", "strategies"], as: ShadowStrategy.self) }
    public func catalysts() async throws -> [NewsHeadline] { try await list("/api/catalysts", keys: ["catalysts", "headlines"], as: NewsHeadline.self) }
    public func packets() async throws -> [EventPacket] { try await list("/api/packets", keys: ["packets"], as: EventPacket.self) }

    /// GET `/api/portfolio`: the Robinhood MCP account, risk meters, trade log, strategies and scorecard.
    public func portfolio() async throws -> PortfolioHub {
        let data = try await send(request(path: "/api/portfolio"))
        return try Self.decodePortfolio(data)
    }

    /// GET `/api/focus`: `{ items: [...], updated_at }`.
    public func focus() async throws -> FocusFeed {
        let data = try await send(request(path: "/api/focus"))
        return try Self.decodeFocus(data)
    }

    static func decodeFocus(_ data: Data) throws -> FocusFeed {
        do { return try MissionControlCoding.decoder().decode(FocusFeed.self, from: data) }
        catch { throw MissionControlError.decoding(describe(error)) }
    }

    static func decodePortfolio(_ data: Data) throws -> PortfolioHub {
        do { return try MissionControlCoding.decoder().decode(PortfolioHub.self, from: data) }
        catch { throw MissionControlError.decoding(describe(error)) }
    }

    /// POSTs `/api/alerts/test`: the server pushes a real webhook alert to the configured channel.
    public func sendTestAlert() async throws -> AlertTestResult {
        var req = request(path: "/api/alerts/test", method: "POST")
        req.httpBody = Data("{\"source\":\"alena-ios\"}".utf8)
        let data = try await send(req)
        if let r = try? MissionControlCoding.decoder().decode(AlertTestResult.self, from: data) { return r }
        // A 2xx with an unrecognised body still means the server accepted the request.
        return AlertTestResult(delivered: true, message: "Server accepted the test alert.", sentAt: Date())
    }

    // MARK: Watchlist

    public func watchlist() async throws -> WatchlistResponse {
        try Self.decodeWatchlist(try await send(request(path: "/api/watchlist")))
    }

    public func addWatchlistSymbol(_ symbol: String) async throws -> WatchlistResponse {
        var req = request(path: "/api/watchlist", method: "POST")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["symbol": symbol.uppercased()])
        return try Self.decodeWatchlist(try await send(req))
    }

    public func removeWatchlistSymbol(_ symbol: String) async throws -> WatchlistResponse {
        let req = request(path: "/api/watchlist", method: "DELETE", query: [URLQueryItem(name: "symbol", value: symbol.uppercased())])
        return try Self.decodeWatchlist(try await send(req))
    }

    static func decodeWatchlist(_ data: Data) throws -> WatchlistResponse {
        do { return try MissionControlCoding.decoder().decode(WatchlistResponse.self, from: data) }
        catch { throw MissionControlError.decoding(describe(error)) }
    }

    // MARK: Round 6: ticker history

    public func fetchHistory(limit: Int = TickerHistoryResponse.limit) async throws -> TickerHistoryResponse {
        let q = [URLQueryItem(name: "limit", value: String(min(max(1, limit), TickerHistoryResponse.limit)))]
        return try Self.decode(TickerHistoryResponse.self, try await send(request(path: "/api/history", query: q)))
    }

    public func recordHistory(symbol: String, eventType: String = "viewed", source: String = "ios") async throws {
        var req = request(path: "/api/history", method: "POST")
        req.httpBody = try Self.historyBody(symbol: symbol, eventType: eventType, source: source)
        _ = try await send(req)
    }

    static func historyBody(symbol: String, eventType: String, source: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["symbol": symbol.uppercased(), "event_type": eventType, "source": source],
                                   options: [.sortedKeys])
    }

    // MARK: Round 7: batched sparklines

    public func fetchSparklines(symbols: [String]) async throws -> SparklinesResponse {
        let syms = SparklinesResponse.batchSymbols(symbols)
        guard !syms.isEmpty else { return .empty }
        let q = [URLQueryItem(name: "symbols", value: syms.joined(separator: ","))]
        return try Self.decode(SparklinesResponse.self, try await send(request(path: "/api/market/sparklines", query: q)))
    }

    // MARK: Round 1: bars, equity history, decisions

    public func marketBars(symbol: String, range: ChartRange) async throws -> MarketBarsResponse {
        let q = [URLQueryItem(name: "symbol", value: symbol.uppercased()), URLQueryItem(name: "range", value: range.rawValue)]
        return try Self.decode(MarketBarsResponse.self, try await send(request(path: "/api/market/bars", query: q)))
    }

    public func portfolioHistory(range: EquityRange) async throws -> PortfolioHistoryResponse {
        let q = [URLQueryItem(name: "range", value: range.rawValue)]
        return try Self.decode(PortfolioHistoryResponse.self, try await send(request(path: "/api/portfolio/history", query: q)))
    }

    public func decisions(symbol: String? = nil, action: DecisionAction? = nil, limit: Int = 50) async throws -> DecisionsResponse {
        var q = [URLQueryItem(name: "limit", value: String(limit))]
        if let symbol, !symbol.isEmpty { q.append(URLQueryItem(name: "symbol", value: symbol.uppercased())) }
        if let action { q.append(URLQueryItem(name: "action", value: action.rawValue)) }
        return try Self.decode(DecisionsResponse.self, try await send(request(path: "/api/decisions", query: q)))
    }

    public func fetchStrategyScorecard() async throws -> StrategyScorecardResponse {
        try Self.decode(StrategyScorecardResponse.self, try await send(request(path: "/api/strategies/scorecard")))
    }

    // MARK: Round 3: ticker detail, briefs, daily control

    public func fetchTickerDetail(symbol: String) async throws -> TickerDetailResponse {
        let sym = symbol.uppercased().addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? symbol.uppercased()
        return try Self.decode(TickerDetailResponse.self, try await send(request(path: "/api/ticker/\(sym)")))
    }

    public func fetchBriefs(limit: Int = 14) async throws -> BriefsResponse {
        try Self.decode(BriefsResponse.self, try await send(request(path: "/api/briefs", query: [URLQueryItem(name: "limit", value: String(limit))])))
    }

    public func fetchDailyControl(date: String? = nil) async throws -> DailyControlState {
        let q = date.map { [URLQueryItem(name: "date", value: $0)] }
        return try Self.decodeControl(try await send(request(path: "/api/control", query: q)))
    }

    public func updateDailyControl(_ update: DailyControlUpdate) async throws -> DailyControlState {
        var req = request(path: "/api/control", method: "POST")
        req.httpBody = try JSONEncoder().encode(update)
        let r = try Self.decode(DailyControlPostResponse.self, try await send(req))
        guard r.ok else { throw MissionControlError.http(400) }
        return r.control
    }

    // MARK: Round 4: P&L calendar, catalyst calendar, market internals, price alerts

    public func fetchPortfolioCalendar(month: String? = nil) async throws -> PortfolioCalendarResponse {
        let q = month.map { [URLQueryItem(name: "month", value: $0)] }
        return try Self.decode(PortfolioCalendarResponse.self, try await send(request(path: "/api/portfolio/calendar", query: q)))
    }

    public func fetchCatalystCalendar(days: Int = 30) async throws -> CatalystCalendarResponse {
        let q = [URLQueryItem(name: "days", value: String(days)), URLQueryItem(name: "type", value: "all")]
        return try Self.decode(CatalystCalendarResponse.self, try await send(request(path: "/api/calendar", query: q)))
    }

    public func fetchMarketInternals() async throws -> MarketInternalsResponse {
        try Self.decode(MarketInternalsResponse.self, try await send(request(path: "/api/market/internals")))
    }

    public func fetchPriceAlerts(symbol: String? = nil) async throws -> PriceAlertsResponse {
        let q = symbol.flatMap { $0.isEmpty ? nil : [URLQueryItem(name: "symbol", value: $0.uppercased())] }
        return try Self.decode(PriceAlertsResponse.self, try await send(request(path: "/api/price-alerts", query: q)))
    }

    public func createPriceAlert(symbol: String, targetPrice: Double, direction: String, label: String? = nil, note: String? = nil) async throws -> PriceAlert {
        var req = request(path: "/api/price-alerts", method: "POST")
        req.httpBody = try JSONEncoder().encode(CreatePriceAlertRequest(symbol: symbol, targetPrice: targetPrice, direction: direction, label: label, note: note))
        let r = try Self.decode(PriceAlertMutationResponse.self, try await send(req))
        guard r.ok, let a = r.alert else { throw MissionControlError.http(400) }
        return a
    }

    public func deletePriceAlert(id: String) async throws -> String {
        let req = request(path: "/api/price-alerts", method: "DELETE", query: [URLQueryItem(name: "id", value: id)])
        let r = try Self.decode(PriceAlertDeleteResponse.self, try await send(req))
        guard r.ok else { throw MissionControlError.http(400) }
        return r.deleted ?? id
    }

    // MARK: Round 5: analytics, news accuracy, feedback, options chain

    public func fetchAnalyticsBreakdown() async throws -> AnalyticsBreakdownResponse {
        try Self.decode(AnalyticsBreakdownResponse.self, try await send(request(path: "/api/analytics/breakdown")))
    }

    public func fetchNewsAccuracy() async throws -> NewsAccuracyResponse {
        try Self.decode(NewsAccuracyResponse.self, try await send(request(path: "/api/news/accuracy")))
    }

    public func fetchFeedback(unreadOnly: Bool = false, targetType: FeedbackTargetType? = nil, targetID: String? = nil) async throws -> FeedbackListResponse {
        var q: [URLQueryItem] = []
        if unreadOnly { q.append(URLQueryItem(name: "unread", value: "true")) }
        if let targetType { q.append(URLQueryItem(name: "target_type", value: targetType.rawValue)) }
        if let targetID, !targetID.isEmpty { q.append(URLQueryItem(name: "target_id", value: targetID)) }
        return try Self.decode(FeedbackListResponse.self, try await send(request(path: "/api/feedback", query: q.isEmpty ? nil : q)))
    }

    public func submitFeedback(targetType: FeedbackTargetType, targetID: String, symbol: String? = nil, reaction: String? = nil, note: String) async throws -> TradeFeedbackItem {
        var req = request(path: "/api/feedback", method: "POST")
        req.httpBody = try JSONEncoder().encode(FeedbackSubmitRequest(targetType: targetType, targetID: targetID, symbol: symbol?.uppercased(), reaction: reaction, note: note))
        let r = try Self.decode(FeedbackMutationResponse.self, try await send(req))
        guard r.ok, let item = r.item else { throw MissionControlError.http(400) }
        return item
    }

    public func fetchOptionsChain(symbol: String, expiry: String? = nil) async throws -> OptionsChainResponse {
        var q = [URLQueryItem(name: "symbol", value: symbol.uppercased())]
        if let expiry, !expiry.isEmpty { q.append(URLQueryItem(name: "expiry", value: expiry)) }
        return try Self.decode(OptionsChainResponse.self, try await send(request(path: "/api/options/chain", query: q)))
    }

    /// GET may answer the bare state or `{ control: {...} }`.
    static func decodeControl(_ data: Data) throws -> DailyControlState {
        try decode(DailyControlPostResponse.self, data).control
    }

    static func decode<T: Decodable>(_ t: T.Type, _ data: Data) throws -> T {
        do { return try MissionControlCoding.decoder().decode(T.self, from: data) }
        catch { throw MissionControlError.decoding(describe(error)) }
    }

    // MARK: Round 8: AI fleet + system health

    public func aiFleet() async throws -> AiFleetResponse {
        try Self.decode(AiFleetResponse.self, try await send(request(path: "/api/ai-fleet")))
    }

    public func triggerAiFleetSync() async throws -> AiFleetSyncResult {
        var req = request(path: "/api/ai-fleet/sync", method: "POST")
        req.httpBody = Data("{}".utf8)
        let (status, data) = try await sendRaw(req)
        return try Self.decodeSyncResult(status: status, data: data)
    }

    /// 2xx -> decoded result; 429 -> `ok: false` with the server's cooldown (never thrown); anything else throws.
    static func decodeSyncResult(status: Int, data: Data) throws -> AiFleetSyncResult {
        if (200..<300).contains(status) { return try decode(AiFleetSyncResult.self, data) }
        if status == 429 {
            var r = (try? MissionControlCoding.decoder().decode(AiFleetSyncResult.self, from: data))
                ?? AiFleetSyncResult(ok: false, cooldownRemainingSec: AiFleetLogic.syncCooldownSeconds, error: "Sync cooldown active")
            r.ok = false
            if r.cooldownRemainingSec <= 0 { r.cooldownRemainingSec = AiFleetLogic.syncCooldownSeconds }
            if r.error == nil { r.error = "Sync cooldown active" }
            return r
        }
        throw MissionControlError.http(status)
    }

    public func startAiFleetReauth(accountId: String) async throws -> AiFleetReauthResult {
        var req = request(path: "/api/ai-fleet/reauth", method: "POST")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["account_id": accountId], options: [.sortedKeys])
        let (status, data) = try await sendRaw(req)
        if let r = try? MissionControlCoding.decoder().decode(AiFleetReauthResult.self, from: data), (200..<300).contains(status) || !r.ok {
            return r
        }
        throw MissionControlError.http(status)
    }

    public func healthSummary() async throws -> SystemHealthSummary {
        try Self.decode(SystemHealthSummary.self, try await send(request(path: "/api/health-summary")))
    }

    // MARK: Round 9: cashflows, blotter, weekly scorecard

    public func fetchCashflows() async throws -> CashflowsResponse {
        try Self.decode(CashflowsResponse.self, try await send(request(path: "/api/portfolio/cashflows")))
    }

    public func createCashflow(_ r: CashflowCreateRequest) async throws -> CashflowMutationResult {
        var req = request(path: "/api/portfolio/cashflows", method: "POST")
        req.httpBody = try MissionControlCoding.encoder().encode(r)
        let res = try Self.decode(CashflowMutationResult.self, try await send(req))
        guard res.ok else { throw MissionControlError.http(400) }
        return res
    }

    public func deleteCashflow(id: String) async throws -> CashflowMutationResult {
        var req = request(path: "/api/portfolio/cashflows", method: "DELETE", query: [URLQueryItem(name: "id", value: id)])
        req.httpBody = try JSONSerialization.data(withJSONObject: ["id": id], options: [.sortedKeys])
        let res = try Self.decode(CashflowMutationResult.self, try await send(req))
        guard res.ok else { throw MissionControlError.http(400) }
        return res
    }

    public func fetchBlotter(category: BlotterCategory = .all, limit: Int = 60) async throws -> BlotterResponse {
        let q = [URLQueryItem(name: "category", value: category.rawValue), URLQueryItem(name: "limit", value: String(limit))]
        return try Self.decode(BlotterResponse.self, try await send(request(path: "/api/blotter", query: q)))
    }

    public func fetchWeeklyScorecard(week: String? = nil) async throws -> WeeklyScorecard {
        let q = week.flatMap { $0.isEmpty ? nil : [URLQueryItem(name: "week", value: $0)] }
        return try Self.decode(WeeklyScorecard.self, try await send(request(path: "/api/scorecard/weekly", query: q)))
    }

    public func generateWeeklyScorecard(week: String? = nil) async throws -> WeeklyScorecard {
        var req = request(path: "/api/scorecard/weekly", method: "POST")
        req.httpBody = try JSONSerialization.data(withJSONObject: week.map { ["week": $0] } ?? [:], options: [.sortedKeys])
        let data = try await send(req)
        if let wrapped = try? MissionControlCoding.decoder().decode(WeeklyScorecardEnvelope.self, from: data), let s = wrapped.scorecard { return s }
        return try Self.decode(WeeklyScorecard.self, data)
    }

    /// POSTs `/api/devices` to upsert this device's APNs token on Mission Control.
    public func registerDevice(token: String, environment: APNsEnvironment = .production, label: String? = nil) async throws -> DeviceRegistrationResult {
        var req = request(path: "/api/devices", method: "POST")
        let payload = DeviceRegistrationPayload(deviceToken: token, environment: environment, label: label)
        req.httpBody = try MissionControlCoding.encoder().encode(payload)
        let data = try await send(req)
        if let r = try? MissionControlCoding.decoder().decode(DeviceRegistrationResult.self, from: data) { return r }
        return DeviceRegistrationResult(ok: true, registered: true, environment: environment.rawValue, tokenPrefix: String(token.prefix(8)))
    }
}
