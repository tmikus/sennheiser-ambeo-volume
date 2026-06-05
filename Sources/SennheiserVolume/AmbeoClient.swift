import Foundation

/// Talks to the Sennheiser Ambeo soundbar's local HTTP RPC API.
///
/// Verified endpoints (plain GET, no auth):
///   getData?path=player:volume&roles=value            -> [{"type":"i32_","i32_":N}]
///   setData?path=player:volume&roles=value&value=...   -> true
///   getData?path=settings:/mediaPlayer/mute&roles=value
///   setData?path=settings:/mediaPlayer/mute&roles=value&value=...
struct AmbeoClient {
    enum ClientError: Error {
        case badURL
        case badResponse
        case decode
    }

    private let session: URLSession
    private let host: String

    /// Transient failures (timeouts, dropped connections, the occasional
    /// malformed body) are retried a few times with a short linear backoff.
    private let maxAttempts = 3
    private let baseRetryDelay: Duration = .milliseconds(200)

    /// `host` is captured at construction; the controller recreates the client
    /// when the user changes it in settings.
    init(host: String) {
        self.host = host
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2.0
        config.timeoutIntervalForResource = 4.0
        config.waitsForConnectivity = false
        // The bar resets volume aggressively; never serve a stale cached value.
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        self.session = URLSession(configuration: config)
    }

    private func baseURL() -> URL? {
        URL(string: "http://\(host)")
    }

    // MARK: - Volume

    func getVolume() async throws -> Int {
        let items = try await getData(path: "player:volume")
        guard let v = items.first?.i32 else { throw ClientError.decode }
        return clampPercent(v)
    }

    /// Set the soundbar volume. The caller is responsible for clamping to the
    /// safety cap; this sends exactly what it is given (still clamped 0...100).
    @discardableResult
    func setVolume(_ value: Int) async throws -> Bool {
        try await setData(path: "player:volume",
                          type: "i32_",
                          jsonValue: "\(clampPercent(value))")
    }

    // MARK: - Mute

    func getMute() async throws -> Bool {
        let items = try await getData(path: "settings:/mediaPlayer/mute")
        guard let b = items.first?.bool else { throw ClientError.decode }
        return b
    }

    @discardableResult
    func setMute(_ muted: Bool) async throws -> Bool {
        try await setData(path: "settings:/mediaPlayer/mute",
                          type: "bool_",
                          jsonValue: muted ? "true" : "false")
    }

    // MARK: - RPC primitives

    private func getData(path: String) async throws -> [TypedValue] {
        guard let base = baseURL() else { throw ClientError.badURL }
        var comps = URLComponents(url: base.appendingPathComponent("api/getData"),
                                  resolvingAgainstBaseURL: false)
        comps?.queryItems = [
            URLQueryItem(name: "path", value: path),
            URLQueryItem(name: "roles", value: "value"),
        ]
        guard let url = comps?.url else { throw ClientError.badURL }
        return try await withRetry {
            let (data, response) = try await self.session.data(from: url)
            try Self.checkOK(response)
            do {
                return try JSONDecoder().decode([TypedValue].self, from: data)
            } catch {
                throw ClientError.decode
            }
        }
    }

    /// `setData` requires the `value` query parameter to be a *precisely*
    /// percent-encoded JSON object, e.g. {"type":"i32_","i32_":9}. The braces,
    /// quotes, colon and comma must all be escaped or the device silently
    /// no-ops, so we build the URL manually rather than via URLComponents
    /// (which leaves some of these characters unescaped in query values).
    @discardableResult
    private func setData(path: String, type: String, jsonValue: String) async throws -> Bool {
        guard let base = baseURL() else { throw ClientError.badURL }
        let json = "{\"type\":\"\(type)\",\"\(type)\":\(jsonValue)}"
        guard let encPath = path.addingPercentEncoding(withAllowedCharacters: .ambeoQuery),
              let encValue = json.addingPercentEncoding(withAllowedCharacters: .ambeoQuery)
        else { throw ClientError.badURL }
        let urlString = "\(base.absoluteString)/api/setData?path=\(encPath)&roles=value&value=\(encValue)"
        guard let url = URL(string: urlString) else { throw ClientError.badURL }
        return try await withRetry {
            let (data, response) = try await self.session.data(from: url)
            try Self.checkOK(response)
            // Success body is literally `true`.
            let body = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return body == "true"
        }
    }

    private static func checkOK(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ClientError.badResponse
        }
    }

    // MARK: - Retry

    /// Run `operation`, retrying transient failures up to `maxAttempts` with a
    /// short linear backoff. Non-transient errors (bad URL, HTTP 4xx) fail fast.
    private func withRetry<T>(_ operation: () async throws -> T) async throws -> T {
        var lastError: Error = ClientError.badResponse
        for attempt in 1...maxAttempts {
            do {
                return try await operation()
            } catch {
                lastError = error
                guard Self.isTransient(error), attempt < maxAttempts else { throw error }
                try? await Task.sleep(for: baseRetryDelay * attempt)
            }
        }
        throw lastError
    }

    /// Errors worth retrying: network-level failures and the device's
    /// occasional empty/malformed 200 body. A bad URL or HTTP error status
    /// won't fix itself, so those propagate immediately.
    private static func isTransient(_ error: Error) -> Bool {
        if error is URLError { return true }
        if case ClientError.decode = error { return true }
        return false
    }
}

/// One element of the device's typed-value response array. Only the fields we
/// use are decoded; the device tags the payload with a `type` string and a
/// matching value key (`i32_`, `bool_`, ...).
private struct TypedValue: Decodable {
    let i32: Int?
    let bool: Bool?

    private enum CodingKeys: String, CodingKey {
        case i32 = "i32_"
        case bool = "bool_"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.i32 = try c.decodeIfPresent(Int.self, forKey: .i32)
        self.bool = try c.decodeIfPresent(Bool.self, forKey: .bool)
    }
}

private extension CharacterSet {
    /// Strict set: only unreserved characters pass through unescaped, so all of
    /// `{ } : " , /` in paths and JSON values get percent-encoded.
    static let ambeoQuery: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()
}
