import Foundation

/// Shared credential storage and validation for native API-key providers.
/// Keys live in the local credential vault under the provider id and never in
/// `balances.json`.
enum APIKeyVault {
    static func normalize(_ raw: String, providerName: String, maxLength: Int = 512) throws -> String {
        var key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = key.lowercased()
        for prefix in ["bearer ", "key "] where lower.hasPrefix(prefix) {
            key = String(key.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        guard !key.isEmpty else {
            throw ConnectorError.message("Enter an API key for \(providerName).")
        }
        guard key.count <= maxLength, key.unicodeScalars.allSatisfy({ $0.value > 32 && $0.value != 127 }) else {
            throw ConnectorError.message("\(providerName) API keys cannot contain spaces or line breaks.")
        }
        return key
    }

    static func save(_ raw: String, account: String, providerName: String, interactive: Bool = true) throws {
        let key = try normalize(raw, providerName: providerName)
        try KeychainVault.save(Data(key.utf8), account: account, interactive: interactive)
    }

    static func stored(account: String, providerName: String) -> String? {
        guard let data = try? KeychainVault.load(account),
              let raw = String(data: data, encoding: .utf8) else { return nil }
        return try? normalize(raw, providerName: providerName)
    }

    static func clear(account: String) {
        KeychainVault.clear(account)
    }
}

/// Prepaid-credit baseline rules shared by API-key providers:
/// - A balance increase after an existing balance is a top-up; raise the
///   cycle baseline from the observed delta rather than lifetime purchases.
/// - On first load, use the server's lifetime purchased total when supplied.
/// - After that, ignore the lifetime total so spending does not reset the
///   gauge to a smaller percentage on every refresh.
enum APIKeyBaseline {
    static func updated(current: Double, oldRemaining: Double, remaining: Double, serverReference: Double?) -> Double {
        // An uninitialised baseline is a first load, not a top-up: seed from the
        // server's lifetime total (or the inferred tier) even when the account
        // already holds credit.
        if current <= 0 {
            let reference = serverReference ?? PaymentReference.inferTier(for: remaining)
            return max(reference, remaining)
        }
        // Once initialised, any increase is a top-up — including from an exact
        // zero balance, which is common when a prepaid account runs out.
        if remaining > oldRemaining {
            let delta = remaining - oldRemaining
            let paidAmount = PaymentReference.inferTier(for: delta)
            return max(oldRemaining + paidAmount, remaining)
        }
        return max(current, remaining)
    }
}

extension Balance {
    /// A saved custom provider always carries its own endpoint, even when its
    /// id matches a built-in provider added in a later app version.
    var isCustomDynamicProvider: Bool { dynamicEndpoint != nil }

    /// Native API-key providers own their endpoint. A legacy custom provider
    /// reusing the same id must keep using its custom endpoint and auth header.
    var isNativeAPIKeyProvider: Bool {
        !isCustomDynamicProvider && APIKeyProviderRegistry.isAPIKeyProvider(id)
    }
}

struct APIKeyProviderInfo {
    let id: String
    let displayName: String
    let defaultAccount: String
    let keyPlaceholder: String
    let settingsHelp: String
    let dashboardURL: String
    let keysURL: String
    var workspaceIDLabel: String? = nil
    var workspaceIDPlaceholder: String? = nil
    var workspaceIDHelp: String? = nil
}

/// Central registry for providers whose credential is an API key rather than
/// a browser session. Keeps credential handling, endpoint allow-listing,
/// balance validation, and app integration in one place.
enum APIKeyProviderRegistry {
    static let supportedIDs: Set<String> = ["openrouter", "deepseek", "xai", "fal", "moonshot", "siliconflow"]

    static func info(for id: String) -> APIKeyProviderInfo? {
        if id == OpenRouterProvider.providerID {
            return APIKeyProviderInfo(
                id: id,
                displayName: "OpenRouter",
                defaultAccount: OpenRouterProvider.defaultAccount,
                keyPlaceholder: "sk-or-v1-…",
                settingsHelp: "Personal accounts can use a regular API key. Organization accounts need a Management API key or an organization admin/owner key from openrouter.ai/settings/keys.",
                dashboardURL: OpenRouterProvider.dashboardURL,
                keysURL: OpenRouterProvider.keysURL
            )
        }
        if id == DeepSeekProvider.providerID {
            return APIKeyProviderInfo(
                id: id,
                displayName: "DeepSeek",
                defaultAccount: DeepSeekProvider.defaultAccount,
                keyPlaceholder: "sk-…",
                settingsHelp: "Create an API key at platform.deepseek.com/api_keys. It is stored in Keychain and only sent to api.deepseek.com.",
                dashboardURL: DeepSeekProvider.dashboardURL,
                keysURL: DeepSeekProvider.keysURL
            )
        }
        if id == XAIProvider.providerID {
            return APIKeyProviderInfo(
                id: id,
                displayName: "xAI",
                defaultAccount: XAIProvider.defaultAccount,
                keyPlaceholder: "xai-token-…",
                settingsHelp: "Create a Management API key in console.x.ai under Settings → Management Keys. Inference API keys are not accepted.",
                dashboardURL: XAIProvider.dashboardURL,
                keysURL: XAIProvider.keysURL,
                workspaceIDLabel: "Team ID",
                workspaceIDPlaceholder: "Paste Team ID from console.x.ai/team/…",
                workspaceIDHelp: "Find the Team ID after /team/ in the xAI Console URL. It is saved separately from the API key."
            )
        }
        if id == FALProvider.providerID {
            return APIKeyProviderInfo(
                id: id,
                displayName: "fal",
                defaultAccount: FALProvider.defaultAccount,
                keyPlaceholder: "key-id:key-secret",
                settingsHelp: "Create a key at fal.ai/dashboard/keys with the billing:usage:read permission (BILLING, READONLY, or FULL preset). It is stored in Keychain and only sent to api.fal.ai.",
                dashboardURL: FALProvider.dashboardURL,
                keysURL: FALProvider.keysURL
            )
        }
        if id == MoonshotProvider.providerID {
            return APIKeyProviderInfo(
                id: id,
                displayName: "Kimi / Moonshot",
                defaultAccount: MoonshotProvider.defaultAccount,
                keyPlaceholder: "sk-…",
                settingsHelp: "Create an API key at platform.kimi.ai/console/api-keys. It is stored in Keychain and only sent to api.moonshot.ai.",
                dashboardURL: MoonshotProvider.dashboardURL,
                keysURL: MoonshotProvider.keysURL
            )
        }
        if id == SiliconFlowProvider.providerID {
            return APIKeyProviderInfo(
                id: id,
                displayName: "SiliconFlow",
                defaultAccount: SiliconFlowProvider.defaultAccount,
                keyPlaceholder: "sk-…",
                settingsHelp: "Create an international API key at cloud.siliconflow.com/account/ak. It is stored in Keychain and only sent to api.siliconflow.com. If SiliconFlow's balance endpoint is unavailable, check the balance in the console.",
                dashboardURL: SiliconFlowProvider.dashboardURL,
                keysURL: SiliconFlowProvider.keysURL
            )
        }
        return nil
    }

    static func isAPIKeyProvider(_ id: String) -> Bool {
        supportedIDs.contains(id) && info(for: id) != nil
    }

    static func displayName(_ id: String) -> String {
        info(for: id)?.displayName ?? id
    }

    static func normalizeAPIKey(_ raw: String, for id: String) throws -> String {
        guard let info = info(for: id) else {
            throw ConnectorError.message("Unsupported API-key provider.")
        }
        return try APIKeyVault.normalize(raw, providerName: info.displayName)
    }

    static func saveAPIKey(_ raw: String, for id: String, interactive: Bool = true) throws {
        guard let info = info(for: id) else {
            throw ConnectorError.message("Unsupported API-key provider.")
        }
        try APIKeyVault.save(raw, account: id, providerName: info.displayName, interactive: interactive)
    }

    static func storedAPIKey(for id: String) -> String? {
        guard let info = info(for: id) else { return nil }
        return APIKeyVault.stored(account: id, providerName: info.displayName)
    }

    static func clearAPIKey(for id: String) {
        APIKeyVault.clear(account: id)
    }

    static func dashboardURL(for id: String) -> String? {
        info(for: id)?.dashboardURL
    }

    static func fetchBalance(provider: String, http: SessionHTTP, apiKey: String, account: String) async throws -> Reading {
        switch provider {
        case OpenRouterProvider.providerID:
            return try await OpenRouterProvider(http: http, apiKey: apiKey, account: account).fetchBalance()
        case DeepSeekProvider.providerID:
            return try await DeepSeekProvider(http: http, apiKey: apiKey, account: account).fetchBalance()
        case XAIProvider.providerID:
            return try await XAIProvider(http: http, apiKey: apiKey, teamID: account).fetchBalance()
        case FALProvider.providerID:
            return try await FALProvider(http: http, apiKey: apiKey, account: account).fetchBalance()
        case MoonshotProvider.providerID:
            return try await MoonshotProvider(http: http, apiKey: apiKey, account: account).fetchBalance()
        case SiliconFlowProvider.providerID:
            return try await SiliconFlowProvider(http: http, apiKey: apiKey, account: account).fetchBalance()
        default:
            throw ConnectorError.message("Unsupported API-key provider.")
        }
    }

    static func allowsRequest(provider: String, url: URL, body: Data?) -> Bool {
        guard body == nil, url.scheme == "https" else { return false }
        let host = url.host ?? ""
        switch provider {
        case OpenRouterProvider.providerID:
            return url.query == nil && host == OpenRouterProvider.host && url.path == "/api/v1/credits"
        case DeepSeekProvider.providerID:
            return url.query == nil && host == DeepSeekProvider.host && url.path == "/user/balance"
        case XAIProvider.providerID:
            return url.query == nil && host == XAIProvider.host && XAIProvider.isValidBalancePath(url.path)
        case FALProvider.providerID:
            return host == FALProvider.host && url.path == "/v1/account/billing" && url.query == "expand=credits"
        case MoonshotProvider.providerID:
            return url.query == nil && host == MoonshotProvider.host && url.path == "/v1/users/me/balance"
        case SiliconFlowProvider.providerID:
            return url.query == nil && host == SiliconFlowProvider.host && url.path == "/v1/user/info"
        default:
            return false
        }
    }

    static func validate(reading r: Reading, balance: Balance) -> Bool {
        guard let url = URL(string: r.url),
              allowsRequest(provider: r.provider, url: url, body: nil),
              (balance.account.isEmpty || balance.account.hasSuffix(" Account") || r.account == balance.account)
        else { return false }
        switch r.provider {
        case OpenRouterProvider.providerID, DeepSeekProvider.providerID:
            return true
        case XAIProvider.providerID:
            guard let team = XAIProvider.teamID(fromBalancePath: url.path) else { return false }
            return XAIProvider.isValidTeamID(r.account) && team == r.account
        case FALProvider.providerID:
            return FALProvider.isValidAccount(r.account)
        case MoonshotProvider.providerID, SiliconFlowProvider.providerID:
            return true
        default:
            return false
        }
    }

    static func updatedBaseline(current: Double, oldRemaining: Double, remaining: Double, serverReference: Double?) -> Double {
        APIKeyBaseline.updated(current: current, oldRemaining: oldRemaining, remaining: remaining, serverReference: serverReference)
    }
}
