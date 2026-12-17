import Foundation

/// OpenRouter (openrouter.ai) is a prepaid, account-wide inference gateway.
/// Its credits endpoint works with a regular API key on personal accounts;
/// organization accounts require a Management API key or an organization
/// admin/owner key. The key is stored in the local credential vault under
/// the provider id and is never written to `balances.json`.
struct OpenRouterProvider: BalanceProvider {
    let providerID = "openrouter"
    let http: SessionHTTP
    let apiKey: String
    let account: String

    static let providerID = "openrouter"
    static let host = "openrouter.ai"
    static let endpoint = "https://openrouter.ai/api/v1/credits"
    static let dashboardURL = "https://openrouter.ai/credits"
    static let keysURL = "https://openrouter.ai/settings/keys"
    static let vaultAccount = "openrouter"
    static let defaultAccount = "OpenRouter Account"

    /// Providers whose credential is an API key rather than a browser session.
    static func requiresAPIKey(_ provider: String) -> Bool {
        provider == providerID
    }

    // MARK: - Credential

    /// Accepts keys copied with surrounding whitespace or a "Bearer " prefix,
    /// while rejecting anything that could become a malformed auth header.
    static func normalizeAPIKey(_ raw: String) throws -> String {
        try APIKeyVault.normalize(raw, providerName: "OpenRouter")
    }

    static func saveAPIKey(_ raw: String, interactive: Bool = true) throws {
        try APIKeyVault.save(raw, account: vaultAccount, providerName: "OpenRouter", interactive: interactive)
    }

    static func storedAPIKey() -> String? {
        APIKeyVault.stored(account: vaultAccount, providerName: "OpenRouter")
    }

    static func clearAPIKey() {
        APIKeyVault.clear(account: vaultAccount)
    }

    // MARK: - Parsing

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            return number.doubleValue
        }
        if let string = value as? String {
            let cleaned = string
                .replacingOccurrences(of: "$", with: "")
                .replacingOccurrences(of: ",", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return Double(cleaned)
        }
        return nil
    }

    /// OpenRouter defines the account balance as `total_credits - total_usage`
    /// in USD. `grant_credits`/`grant_usage` are informational active-grant
    /// totals and are not part of that formula.
    ///
    /// `reference` is the lifetime purchased total (`total_credits`). The app
    /// only uses it to seed the 100% baseline on the first fetch; subsequent
    /// top-ups use the observed balance increase so a fresh top-up can reach
    /// 100% instead of being diluted by lifetime purchases.
    static func parse(_ data: Data) throws -> (remaining: Double, reference: Double, totalCredits: Double, totalUsage: Double) {
        guard let root = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any] else {
            throw ConnectorError.message("OpenRouter returned a response that was not JSON. The previous balance was retained.")
        }
        if let error = root["error"] as? [String: Any], let message = error["message"] as? String {
            throw ConnectorError.message("OpenRouter refused the request: \(message).")
        }
        guard let payload = root["data"] as? [String: Any] else {
            throw ConnectorError.message("OpenRouter did not return a credit balance. The previous balance was retained.")
        }
        guard let totalCredits = number(payload["total_credits"]),
              let totalUsage = number(payload["total_usage"]) else {
            throw ConnectorError.message("OpenRouter did not return a credit balance. The previous balance was retained.")
        }
        guard totalCredits.isFinite, totalUsage.isFinite,
              totalCredits >= 0, totalUsage >= 0,
              totalCredits < 1_000_000_000, totalUsage < 1_000_000_000 else {
            throw ConnectorError.message("OpenRouter returned an invalid balance. The previous balance was retained.")
        }
        let remaining = max(0, totalCredits - totalUsage)
        guard remaining.isFinite, remaining < 1_000_000_000 else {
            throw ConnectorError.message("OpenRouter returned an invalid balance. The previous balance was retained.")
        }
        let reference = totalCredits > 0 ? max(totalCredits, remaining) : 0
        return (remaining: remaining, reference: reference, totalCredits: totalCredits, totalUsage: totalUsage)
    }

    /// Baseline update rules for prepaid API-credit providers:
    /// - A balance increase after an existing balance is a top-up; raise the
    ///   cycle baseline from the observed delta rather than lifetime purchases.
    /// - On first load, use the server's lifetime purchased total as the seed.
    /// - After that, ignore the lifetime total so spending does not reset the
    ///   gauge to a smaller percentage on every refresh.
    static func updatedBaseline(current: Double, oldRemaining: Double, remaining: Double, serverReference: Double?) -> Double {
        APIKeyBaseline.updated(current: current, oldRemaining: oldRemaining, remaining: remaining, serverReference: serverReference)
    }

    // MARK: - Fetch

    func fetchBalance() async throws -> Reading {
        let key: String
        do {
            key = try Self.normalizeAPIKey(apiKey)
        } catch {
            throw ConnectorError.message("Paste your OpenRouter API key in Settings.")
        }
        guard let url = URL(string: Self.endpoint) else {
            throw ConnectorError.message("OpenRouter endpoint is unavailable.")
        }
        let (data, response) = try await http.request(url: url, headers: [
            "Authorization": "Bearer \(key)",
            "X-Title": "API Tracker"
        ])
        switch response.statusCode {
        case 200:
            break
        case 401:
            throw ConnectorError.message("OpenRouter rejected the saved API key. Update it in Settings.")
        case 403:
            throw ConnectorError.message("OpenRouter refused access to account credits. Personal accounts can use a regular API key; organization accounts need a Management API key or an organization admin key. Update the key in Settings.")
        case 429:
            throw ConnectorError.message("OpenRouter rate-limited the balance request (HTTP 429). The previous balance was retained.")
        default:
            throw ConnectorError.message("OpenRouter returned HTTP \(response.statusCode). The previous balance was retained.")
        }
        let parsed = try Self.parse(data)
        if !account.isEmpty, !account.hasSuffix(" Account"), account != Self.defaultAccount {
            throw ConnectorError.message("This OpenRouter key belongs to a different account. The previous balance was retained.")
        }
        return Reading(
            provider: Self.providerID,
            remaining: parsed.remaining,
            currency: "USD",
            account: Self.defaultAccount,
            url: Self.endpoint,
            expires: nil,
            reference: parsed.reference
        )
    }
}
