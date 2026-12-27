import Foundation
import Network
import Security
import os

/// Serves the widget snapshot over plain HTTP on this Mac's loopback address,
/// so a private tunnel (for example `tailscale serve`) can hand it to the
/// phone. The Scriptable widget runs in the background, where iOS often will
/// not give it fresh iCloud files; a network fetch always gets current data.
///
/// Private feed: off unless `APITrackerWidgetFeedPort` is set (`defaults write
/// app.apitracker.APITracker APITrackerWidgetFeedPort -int 8766`). The address the
/// phone should use is read from `APITrackerWidgetFeedURL` and passed to the
/// widget inside the snapshot, so it never has to be typed on the phone.
///
/// Public fallback feed: off unless `APITrackerWidgetPublicFeedPort` and a
/// 64-hex-character `APITrackerWidgetPublicFeedSecret` are set. Answers only
/// `GET /w/<secret>` with a strictly allow-listed, anonymized subset of the
/// snapshot (no account, email, device ID, or feed URL).
final class WidgetFeed {
    static let portKey = "APITrackerWidgetFeedPort"
    static let urlKey = "APITrackerWidgetFeedURL"
    static let publicFeedPortKey = "APITrackerWidgetPublicFeedPort"
    static let publicFeedURLKey = "APITrackerWidgetPublicFeedURL"
    static let publicFeedSecretKey = "APITrackerWidgetPublicFeedSecret"

    static var publicURL: String? {
        validatedHTTPURL(UserDefaults.standard.string(forKey: urlKey))
    }

    static var publicFeedURL: String? {
        validatedHTTPURL(UserDefaults.standard.string(forKey: publicFeedURLKey))
    }

    static var publicFeedSecret: String? {
        let raw = UserDefaults.standard.string(forKey: publicFeedSecretKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return isValidSecret(raw) ? raw : nil
    }

    static func validatedHTTPURL(_ raw: String?) -> String? {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return trimmed
    }

    static func isValidSecret(_ secret: String) -> Bool {
        guard secret.count == 64 else { return false }
        return secret.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57) || // 0-9
            (scalar.value >= 97 && scalar.value <= 102)   // a-f
        }
    }

    static func generateSecret() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "Failed to generate random bytes for widget feed secret")
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private var listener: NWListener?
    private var publicListener: NWListener?
    private let queue = DispatchQueue(label: "APITracker.WidgetFeed")
    /// Snapshot files to serve; the most recently modified one wins.
    private let files: () -> [URL]

    init(files: @escaping () -> [URL]) {
        self.files = files
    }

    func start() {
        startPrivateListener()
        startPublicListener()
    }

    private func startPrivateListener() {
        let port = UserDefaults.standard.integer(forKey: Self.portKey)
        guard listener == nil, port > 0, port < 65536, let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else { return }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: nwPort)
        params.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: params) else { return }
        listener.newConnectionHandler = { [weak self] connection in
            self?.handlePrivate(connection)
        }
        listener.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                self?.listener?.cancel()
                self?.listener = nil
            }
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    private func startPublicListener() {
        let port = UserDefaults.standard.integer(forKey: Self.publicFeedPortKey)
        guard publicListener == nil,
              port > 0, port < 65536,
              let secret = Self.publicFeedSecret,
              let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else { return }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: nwPort)
        params.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: params) else { return }
        listener.newConnectionHandler = { [weak self] connection in
            self?.handlePublic(connection, secret: secret)
        }
        listener.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                self?.publicListener?.cancel()
                self?.publicListener = nil
            }
        }
        listener.start(queue: queue)
        self.publicListener = listener
    }

    func stop() {
        listener?.cancel()
        listener = nil
        publicListener?.cancel()
        publicListener = nil
    }

    private func handlePrivate(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, _, _ in
            guard let self else { connection.cancel(); return }
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let lines = request.split(separator: "\r\n", omittingEmptySubsequences: false).map(String.init)
            let agent = lines.first { $0.lowercased().hasPrefix("user-agent:") } ?? ""
            os_log("APITracker widget feed (private): %{public}@ %{public}@", lines.first ?? "", agent)
            let response: Data
            if request.hasPrefix("GET "), let body = self.newestSnapshot() {
                response = Self.httpResponse(status: "200 OK", body: body)
            } else {
                response = Self.httpResponse(status: "404 Not Found", body: Data("{}".utf8))
            }
            connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    private func handlePublic(_ connection: NWConnection, secret: String) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, _, _ in
            guard let self else { connection.cancel(); return }
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let lines = request.split(separator: "\r\n", omittingEmptySubsequences: false).map(String.init)
            let agent = lines.first { $0.lowercased().hasPrefix("user-agent:") } ?? ""
            let allowed = Self.isPublicRequestAllowed(request: request, secret: secret)
            // Never log the request line or path — it contains the secret.
            os_log("APITracker widget feed (public): %{public}@ %{public}@", allowed ? "200" : "404", agent)
            let response: Data
            if allowed,
               let raw = self.newestSnapshot(),
               let body = Self.sanitizePublicSnapshot(raw) {
                response = Self.httpResponse(status: "200 OK", body: body)
            } else {
                response = Self.httpResponse(status: "404 Not Found", body: Data("{}".utf8))
            }
            connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    static func isPublicRequestAllowed(request: String, secret: String) -> Bool {
        guard isValidSecret(secret),
              let firstLine = request.split(separator: "\r\n", maxSplits: 1, omittingEmptySubsequences: false).first else {
            return false
        }
        let parts = firstLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2, parts[0] == "GET" else { return false }
        return parts[1] == "/w/\(secret)"
    }

    /// Builds the public widget snapshot using a strict allow-list of only the
    /// fields the widget script reads to draw rows and the age stamp. Drops any
    /// string value containing "@" anywhere.
    static func sanitizePublicSnapshot(_ data: Data) -> Data? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        func cleanValue(_ value: Any) -> Any? {
            if let s = value as? String {
                return s.contains("@") ? nil : s
            }
            if let n = value as? NSNumber {
                return n
            }
            return nil
        }

        func pickAllowed(_ dict: [String: Any], keys: [String]) -> [String: Any] {
            var out: [String: Any] = [:]
            for key in keys {
                if let raw = dict[key], let clean = cleanValue(raw) {
                    out[key] = clean
                }
            }
            return out
        }

        let balanceKeys = [
            "id", "name", "remaining", "baseline", "live",
            "runwayDays", "runwayHours", "tokensPerDay", "iconBase64", "badge", "disabled"
        ]
        let providerKeys = [
            "provider", "name", "badge", "displayMode", "iconBase64", "updatedAt"
        ]
        let limitKeys = [
            "label", "usedPercent", "remainingPercent", "resetDescription", "resetsAt"
        ]

        var sanitized: [String: Any] = [:]

        if let balances = root["balances"] as? [[String: Any]] {
            sanitized["balances"] = balances.map { pickAllowed($0, keys: balanceKeys) }
        } else {
            sanitized["balances"] = [[String: Any]]()
        }

        if let updatedAt = root["balancesUpdatedAt"] as? NSNumber,
           CFGetTypeID(updatedAt) != CFBooleanGetTypeID() {
            sanitized["balancesUpdatedAt"] = updatedAt
        }

        if let providers = root["codexbarProviders"] as? [[String: Any]] {
            sanitized["codexbarProviders"] = providers.map { provider in
                var out = pickAllowed(provider, keys: providerKeys)
                if let limits = provider["limits"] as? [[String: Any]] {
                    out["limits"] = limits.map { pickAllowed($0, keys: limitKeys) }
                }
                return out
            }
        }

        return try? JSONSerialization.data(withJSONObject: sanitized, options: [.sortedKeys])
    }

    private func newestSnapshot() -> Data? {
        let fm = FileManager.default
        let ordered = files()
            .compactMap { url -> (URL, Date)? in
                guard let date = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { return nil }
                return (url, date)
            }
            .sorted { $0.1 > $1.1 }
        for (url, _) in ordered {
            if let data = try? Data(contentsOf: url),
               (try? JSONSerialization.jsonObject(with: data)) != nil {
                return data
            }
        }
        return nil
    }

    static func httpResponse(status: String, body: Data) -> Data {
        let head = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        return Data(head.utf8) + body
    }
}
