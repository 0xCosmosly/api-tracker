import Foundation

/// DeepSeek (platform.deepseek.com) exposes its account balance to API keys.
/// International accounts return a USD balance; the endpoint may also return
/// CNY for accounts billed in yuan. API Tracker currently tracks USD balances.
struct DeepSeekProvider: BalanceProvider {
    let providerID = "deepseek"
    let http: SessionHTTP
    let apiKey: String
    let account: String

    static let providerID = "deepseek"
    static let host = "api.deepseek.com"
    static let endpoint = "https://api.deepseek.com/user/balance"
    static let dashboardURL = "https://platform.deepseek.com/usage"
    static let keysURL = "https://platform.deepseek.com/api_keys"
    static let vaultAccount = "deepseek"
    static let defaultAccount = "DeepSeek Account"

    // MARK: - Credential

    static func normalizeAPIKey(_ raw: String) throws -> String {
        try APIKeyVault.normalize(raw, providerName: "DeepSeek")
    }

    static func saveAPIKey(_ raw: String, interactive: Bool = true) throws {
        try APIKeyVault.save(raw, account: vaultAccount, providerName: "DeepSeek", interactive: interactive)
    }

    static func storedAPIKey() -> String? {
        APIKeyVault.stored(account: vaultAccount, providerName: "DeepSeek")
    }

    static func clearAPIKey() {
        APIKeyVault.clear(account: vaultAccount)
    }

    // MARK: - Parsing

    struct BalanceInfo: Equatable {
        let remaining: Double
        let isAvailable: Bool
        let currency: String
        let totalBalance: Double
        let grantedBalance: Double
        let toppedUpBalance: Double
    }

    private static func number(_ value: Any?) throws -> Double {
        if let number = value as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else {
                throw ConnectorError.message("DeepSeek returned an invalid balance. The previous balance was retained.")
            }
            let parsed = number.doubleValue
            guard parsed.isFinite else {
                throw ConnectorError.message("DeepSeek returned an invalid balance. The previous balance was retained.")
            }
            return parsed
        }
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let parsed = Double(trimmed), parsed.isFinite else {
                throw ConnectorError.message("DeepSeek returned an invalid balance. The previous balance was retained.")
            }
            return parsed
        }
        throw ConnectorError.message("DeepSeek did not return a credit balance. The previous balance was retained.")
    }

    /// Official response shape:
    /// `{"is_available": true, "balance_infos": [{"currency": "USD", "total_balance": "110.00", "granted_balance": "10.00", "topped_up_balance": "100.00"}]}`
    /// The array may contain more than one currency; the USD entry is used.
    static func parse(_ data: Data) throws -> BalanceInfo {
        guard let root = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any] else {
            throw ConnectorError.message("DeepSeek returned a response that was not JSON. The previous balance was retained.")
        }
        guard let availableNumber = root["is_available"] as? NSNumber,
              CFGetTypeID(availableNumber) == CFBooleanGetTypeID() else {
            throw ConnectorError.message("DeepSeek did not return a credit balance. The previous balance was retained.")
        }
        let isAvailable = availableNumber.boolValue
        guard let infos = root["balance_infos"] as? [[String: Any]], !infos.isEmpty else {
            throw ConnectorError.message("DeepSeek did not return a credit balance. The previous balance was retained.")
        }

        var usd: BalanceInfo?
        var otherCurrency: String?
        for info in infos {
            guard let currency = info["currency"] as? String else {
                throw ConnectorError.message("DeepSeek did not return a credit balance. The previous balance was retained.")
            }
            guard let totalRaw = info["total_balance"] else {
                throw ConnectorError.message("DeepSeek did not return a credit balance. The previous balance was retained.")
            }
            let total = try number(totalRaw)
            let granted: Double
            if let value = info["granted_balance"] {
                granted = try number(value)
            } else {
                granted = 0
            }
            let toppedUp: Double
            if let value = info["topped_up_balance"] {
                toppedUp = try number(value)
            } else {
                toppedUp = 0
            }
            guard total.isFinite, granted.isFinite, toppedUp.isFinite,
                  total >= 0, total < 1_000_000_000 else {
                throw ConnectorError.message("DeepSeek returned an invalid balance. The previous balance was retained.")
            }
            if currency == "USD" {
                guard usd == nil else {
                    throw ConnectorError.message("DeepSeek returned an ambiguous balance. The previous balance was retained.")
                }
                usd = BalanceInfo(
                    remaining: total,
                    isAvailable: isAvailable,
                    currency: currency,
                    totalBalance: total,
                    grantedBalance: granted,
                    toppedUpBalance: toppedUp
                )
            } else if otherCurrency == nil {
                otherCurrency = currency
            }
        }
        if let usd { return usd }
        if let otherCurrency {
            throw ConnectorError.message("DeepSeek returned a \(otherCurrency) balance. API Tracker currently supports DeepSeek USD accounts.")
        }
        throw ConnectorError.message("DeepSeek did not return a credit balance. The previous balance was retained.")
    }

    // MARK: - Fetch

    func fetchBalance() async throws -> Reading {
        let key: String
        do {
            key = try Self.normalizeAPIKey(apiKey)
        } catch {
            throw ConnectorError.message("Paste your DeepSeek API key in Settings.")
        }
        guard let url = URL(string: Self.endpoint) else {
            throw ConnectorError.message("DeepSeek endpoint is unavailable.")
        }
        let (data, response) = try await http.request(url: url, headers: [
            "Authorization": "Bearer \(key)"
        ])
        switch response.statusCode {
        case 200:
            break
        case 401:
            throw ConnectorError.message("DeepSeek rejected the saved API key. Update it in Settings.")
        case 403:
            throw ConnectorError.message("DeepSeek refused access to the balance endpoint. Update the API key in Settings.")
        case 429:
            throw ConnectorError.message("DeepSeek rate-limited the balance request (HTTP 429). The previous balance was retained.")
        default:
            throw ConnectorError.message("DeepSeek returned HTTP \(response.statusCode). The previous balance was retained.")
        }
        let parsed = try Self.parse(data)
        if !account.isEmpty, !account.hasSuffix(" Account"), account != Self.defaultAccount {
            throw ConnectorError.message("This DeepSeek key belongs to a different account. The previous balance was retained.")
        }
        return Reading(
            provider: Self.providerID,
            remaining: parsed.remaining,
            currency: "USD",
            account: Self.defaultAccount,
            url: Self.endpoint,
            expires: nil
        )
    }
}
