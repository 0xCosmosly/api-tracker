import Foundation

/// API Tracker owns the provider catalogue and its artwork. This exports the
/// ready-to-use SVG marks and a small manifest next to `balances.json` so
/// integrations such as Paseo's `api-tracker-usage` plugin can consume them
/// without depending on the app bundle layout or decoding PNG masks.
enum ProviderIconExport {
    struct ManifestEntry: Codable, Equatable {
        let id: String
        let name: String
        let icon: String
    }

    /// Providers whose display name differs from `Balance.initial`, or that are
    /// added dynamically through the custom-provider flow.
    private static let extraProviderNames: [String: String] = [
        "venice": "Venice AI"
    ]

    static func dataDirectoryURL(env: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let custom = env["APITRACKER_DATA_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport.appendingPathComponent("APITracker", isDirectory: true)
    }

    static func iconsDirectoryURL(env: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        dataDirectoryURL(env: env).appendingPathComponent("icons", isDirectory: true)
    }

    static func providerNames() -> [String: String] {
        var names: [String: String] = [:]
        for balance in Balance.initial {
            names[balance.id.lowercased()] = balance.name
        }
        for (id, name) in extraProviderNames {
            names[id] = name
        }
        return names
    }

    static func isValidProviderID(_ id: String) -> Bool {
        guard let first = id.first, first.isASCII, first.isLetter else { return false }
        return id.count <= 64 && id.allSatisfy { character in
            character.isASCII && (character.isLetter || character.isNumber || character == "." || character == "_" || character == "-")
        }
    }

    private static func displayName(for id: String, explicit: [String: String]) -> String {
        if let name = explicit[id], !name.isEmpty { return name }
        let words = id.split(whereSeparator: { "-_.".contains($0) })
        return words
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    @discardableResult
    static func export(
        bundle: Bundle = .main,
        dataDirectory: URL? = nil,
        names: [String: String]? = nil
    ) -> Bool {
        let resourceURLs = bundle.urls(forResourcesWithExtension: "svg", subdirectory: nil) ?? []
        var files: [(name: String, data: Data)] = []
        for url in resourceURLs {
            guard let data = try? Data(contentsOf: url) else { continue }
            files.append((url.lastPathComponent, data))
        }
        guard !files.isEmpty else { return false }
        let directory = (dataDirectory ?? dataDirectoryURL()).appendingPathComponent("icons", isDirectory: true)
        return export(svgFiles: files, to: directory, names: names ?? providerNames())
    }

    /// Writes only changed files and returns true when anything was written.
    @discardableResult
    static func export(
        svgFiles: [(name: String, data: Data)],
        to iconsDirectory: URL,
        names: [String: String]
    ) -> Bool {
        let fm = FileManager.default
        var exported: [String: Data] = [:]
        for file in svgFiles {
            let lowerName = file.name.lowercased()
            guard lowerName.hasSuffix(".svg") else { continue }
            let id = String(lowerName.dropLast(4))
            guard isValidProviderID(id), !file.data.isEmpty else { continue }
            exported[id] = file.data
        }
        guard !exported.isEmpty else { return false }

        do {
            try fm.createDirectory(at: iconsDirectory, withIntermediateDirectories: true)
        } catch {
            return false
        }

        var wrote = false
        for (id, data) in exported.sorted(by: { $0.key < $1.key }) {
            let destination = iconsDirectory.appendingPathComponent("\(id).svg")
            if (try? Data(contentsOf: destination)) != data {
                if (try? data.write(to: destination, options: .atomic)) != nil {
                    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
                    wrote = true
                }
            }
        }

        // Keep the manifest stable: the native provider order first, then any
        // extra exported icons alphabetically.
        var orderedIDs: [String] = []
        var seen = Set<String>()
        for balance in Balance.initial {
            let id = balance.id.lowercased()
            if exported[id] != nil, seen.insert(id).inserted { orderedIDs.append(id) }
        }
        for id in exported.keys.sorted() where seen.insert(id).inserted {
            orderedIDs.append(id)
        }

        let manifest = orderedIDs.map { id in
            ManifestEntry(id: id, name: displayName(for: id, explicit: names), icon: "\(id).svg")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let manifestData = try? encoder.encode(manifest) {
            let manifestURL = iconsDirectory.appendingPathComponent("manifest.json")
            if (try? Data(contentsOf: manifestURL)) != manifestData {
                if (try? manifestData.write(to: manifestURL, options: .atomic)) != nil {
                    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: manifestURL.path)
                    wrote = true
                }
            }
        }
        return wrote
    }
}
