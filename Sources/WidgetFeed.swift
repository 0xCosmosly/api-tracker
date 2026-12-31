import Foundation
import Network
import os

/// Serves the widget snapshot over plain HTTP on this Mac's loopback address,
/// so a private tunnel (for example `tailscale serve`) can hand it to the
/// phone. The Scriptable widget runs in the background, where iOS often will
/// not give it fresh iCloud files; a network fetch always gets current data.
///
/// Off unless `APITrackerWidgetFeedPort` is set (`defaults write
/// app.apitracker.APITracker APITrackerWidgetFeedPort -int 8766`). The address the
/// phone should use is read from `APITrackerWidgetFeedURL` and passed to the
/// widget inside the snapshot, so it never has to be typed on the phone.
final class WidgetFeed {
    static let portKey = "APITrackerWidgetFeedPort"
    static let urlKey = "APITrackerWidgetFeedURL"

    static var publicURL: String? {
        let raw = UserDefaults.standard.string(forKey: urlKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return raw
    }

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "APITracker.WidgetFeed")
    /// Snapshot files to serve; the most recently modified one wins.
    private let files: () -> [URL]

    init(files: @escaping () -> [URL]) {
        self.files = files
    }

    func start() {
        let port = UserDefaults.standard.integer(forKey: Self.portKey)
        guard listener == nil, port > 0, port < 65536, let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else { return }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: nwPort)
        params.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: params) else { return }
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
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

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, _, _ in
            guard let self else { connection.cancel(); return }
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let lines = request.split(separator: "\r\n", omittingEmptySubsequences: false).map(String.init)
            let agent = lines.first { $0.lowercased().hasPrefix("user-agent:") } ?? ""
            os_log("APITracker widget feed: %{private}@ %{private}@", lines.first ?? "", agent)
            let response: Data
            if Self.isAllowedRequest(lines.first ?? ""), let body = self.newestSnapshot() {
                response = Self.httpResponse(status: "200 OK", body: body)
            } else {
                response = Self.httpResponse(status: "404 Not Found", body: Data("{}".utf8))
            }
            connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    static func isAllowedRequest(_ requestLine: String) -> Bool {
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2, parts[0] == "GET" else { return false }
        let path = parts[1].split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        return path == "/" || path == "/snapshot" || path == "/snapshot.json"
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
