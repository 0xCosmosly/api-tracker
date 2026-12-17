import Foundation

/// fal (fal.ai) exposes prepaid account credits through its Platform API
/// billing endpoint. The API key needs billing read access: the BILLING,
/// READONLY, or FULL key presets include `billing:usage:read`.
struct FALProvider: BalanceProvider {
    let providerID = "fal"
    let http: SessionHTTP
    let apiKey: String
    let account: String

    static let providerID = "fal"
    static let host = "api.fal.ai"
    static let endpoint = "https://api.fal.ai/v1/account/billing?expand=credits"
    static let dashboardURL = "https://fal.ai/dashboard/billing"
    static let keysURL = "https://fal.ai/dashboard/keys"
    static let vaultAccount = "fal"
    static let defaultAccount = "fal Account"

    // MARK: - Credential

    static func normalizeAPIKey(_ raw: String) throws -> String {
        try APIKeyVault.normalize(raw, providerName: "fal")
    }

    static func saveAPIKey(_ raw: String, interactive: Bool = true) throws {
        try APIKeyVault.save(raw, account: vaultAccount, providerName: "fal", interactive: interactive)
    }

    static func storedAPIKey() -> String? {
        APIKeyVault.stored(account: vaultAccount, providerName: "fal")
    }

    static func clearAPIKey() {
        APIKeyVault.clear(account: vaultAccount)
    }

    // MARK: - Account

    static func isValidAccount(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value == raw && !value.isEmpty && value.count <= 128 &&
            value.unicodeScalars.allSatisfy { $0.value >= 32 && $0.value != 127 }
    }

    static func normalizedUsername(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return isValidAccount(trimmed) ? trimmed : nil
    }

    // MARK: - Parsing

    struct BalanceInfo: Equatable {
        let remaining: Double
        let currency: String
        let username: String?
    }

    private static let invalidBalanceMessage = "fal returned an unrecognized credit balance. The previous balance was retained."

    private static func number(_ value: Any?) throws -> Double {
        if let number = value as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else {
                throw ConnectorError.message(invalidBalanceMessage)
            }
            let parsed = number.doubleValue
            guard parsed.isFinite else {
                throw ConnectorError.message(invalidBalanceMessage)
            }
            return parsed
        }
        if let string = value as? String,
           string.range(of: #"^\s*-?\d+(?:\.\d+)?\s*$"#, options: .regularExpression) != nil {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsed = Double(trimmed), parsed.isFinite else {
                throw ConnectorError.message(invalidBalanceMessage)
            }
            return parsed
        }
        throw ConnectorError.message(invalidBalanceMessage)
    }

    /// Documented response shape:
    /// `{"username":"...","credits":{"current_balance":123.45,"currency":"USD"}}`
    /// A 200 response may omit the `credits` block; that is treated as
    /// unavailable and never as a zero balance.
    static func parse(_ data: Data) throws -> BalanceInfo {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw ConnectorError.message("fal returned a non-JSON billing response. The previous balance was retained.")
        }
        guard let root = object as? [String: Any] else {
            throw ConnectorError.message("fal returned an unrecognized billing response. The previous balance was retained.")
        }
        guard let credits = root["credits"] as? [String: Any] else {
            throw ConnectorError.message("fal did not return the credit balance this time. Try Refresh in a moment.")
        }
        guard let rawBalance = credits["current_balance"] else {
            throw ConnectorError.message(invalidBalanceMessage)
        }
        let remaining = try number(rawBalance)
        guard remaining.isFinite, remaining >= 0, remaining < 1_000_000_000 else {
            throw ConnectorError.message("fal returned an invalid credit balance. The previous balance was retained.")
        }
        var currency = "USD"
        if let code = credits["currency"] as? String,
           code.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil {
            currency = code
        }
        let username = normalizedUsername(root["username"] as? String)
        return BalanceInfo(remaining: remaining, currency: currency, username: username)
    }

    // MARK: - Fetch

    func fetchBalance() async throws -> Reading {
        let key: String
        do {
            key = try Self.normalizeAPIKey(apiKey)
        } catch {
            throw ConnectorError.message("Paste your fal API key in Settings.")
        }
        guard let url = URL(string: Self.endpoint) else {
            throw ConnectorError.message("fal endpoint is unavailable.")
        }
        let (data, response) = try await http.request(url: url, headers: [
            "Authorization": "Key \(key)"
        ])
        switch response.statusCode {
        case 200:
            break
        case 401:
            throw ConnectorError.message("fal rejected the saved API key. Update it in Settings.")
        case 403:
            throw ConnectorError.message("fal rejected the key: billing needs the billing:usage:read permission (BILLING, READONLY, or FULL preset).")
        case 429:
            throw ConnectorError.message("fal rate-limited the balance request (HTTP 429). The previous balance was retained.")
        default:
            throw ConnectorError.message("fal returned HTTP \(response.statusCode). The previous balance was retained.")
        }
        let parsed = try Self.parse(data)
        if parsed.currency != "USD" {
            throw ConnectorError.message("fal returned a \(parsed.currency) balance. API Tracker currently supports fal USD accounts.")
        }
        let pinned = !account.isEmpty && !account.hasSuffix(" Account") && account != Self.defaultAccount
        if pinned, let username = parsed.username, username != account {
            throw ConnectorError.message("This fal key belongs to a different account. The previous balance was retained.")
        }
        let resolvedAccount: String
        if let username = parsed.username {
            resolvedAccount = username
        } else if pinned {
            resolvedAccount = account
        } else {
            resolvedAccount = Self.defaultAccount
        }
        return Reading(
            provider: Self.providerID,
            remaining: parsed.remaining,
            currency: "USD",
            account: resolvedAccount,
            url: Self.endpoint,
            expires: nil
        )
    }
}
