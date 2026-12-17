import Foundation

/// Kimi / Moonshot Open Platform exposes the account balance to API keys on
/// the international host. `GET /v1/users/me/balance` returns available,
/// voucher, and cash balances in USD for international accounts.
struct MoonshotProvider: BalanceProvider {
    let providerID = "moonshot"
    let http: SessionHTTP
    let apiKey: String
    let account: String

    static let providerID = "moonshot"
    static let host = "api.moonshot.ai"
    static let endpoint = "https://api.moonshot.ai/v1/users/me/balance"
    static let dashboardURL = "https://platform.kimi.ai/console/account"
    static let keysURL = "https://platform.kimi.ai/console/api-keys"
    static let vaultAccount = "moonshot"
    static let defaultAccount = "Moonshot Account"

    // MARK: - Credential

    static func normalizeAPIKey(_ raw: String) throws -> String {
        try APIKeyVault.normalize(raw, providerName: "Moonshot")
    }

    static func saveAPIKey(_ raw: String, interactive: Bool = true) throws {
        try APIKeyVault.save(raw, account: vaultAccount, providerName: "Moonshot", interactive: interactive)
    }

    static func storedAPIKey() -> String? {
        APIKeyVault.stored(account: vaultAccount, providerName: "Moonshot")
    }

    static func clearAPIKey() {
        APIKeyVault.clear(account: vaultAccount)
    }

    // MARK: - Parsing

    struct BalanceInfo: Equatable {
        let remaining: Double
        let cashBalance: Double
        let voucherBalance: Double
        let code: Int64
        let scode: String
    }

    private static let invalidResponseMessage = "Moonshot did not return a credit balance. The previous balance was retained."

    private static func number(_ value: Any?) throws -> Double {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else {
            throw ConnectorError.message(invalidResponseMessage)
        }
        let parsed = number.doubleValue
        guard parsed.isFinite else {
            throw ConnectorError.message(invalidResponseMessage)
        }
        return parsed
    }

    /// Documented response shape:
    /// `{"code":0,"data":{"available_balance":0,"voucher_balance":0,"cash_balance":0},"scode":"0x0","status":true}`
    static func parse(_ data: Data) throws -> BalanceInfo {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw ConnectorError.message("Moonshot returned a response that was not JSON. The previous balance was retained.")
        }
        guard let root = object as? [String: Any] else {
            throw ConnectorError.message("Moonshot returned an unrecognized balance response. The previous balance was retained.")
        }
        guard let codeNumber = root["code"] as? NSNumber,
              CFGetTypeID(codeNumber) != CFBooleanGetTypeID(),
              codeNumber.doubleValue.isFinite,
              codeNumber.doubleValue.rounded() == codeNumber.doubleValue,
              abs(codeNumber.doubleValue) < 1_000_000_000_000 else {
            throw ConnectorError.message(invalidResponseMessage)
        }
        let code = codeNumber.int64Value
        guard let scode = root["scode"] as? String else {
            throw ConnectorError.message(invalidResponseMessage)
        }
        guard let statusNumber = root["status"] as? NSNumber,
              CFGetTypeID(statusNumber) == CFBooleanGetTypeID() else {
            throw ConnectorError.message(invalidResponseMessage)
        }
        let status = statusNumber.boolValue
        guard let payload = root["data"] as? [String: Any] else {
            throw ConnectorError.message(invalidResponseMessage)
        }
        let available = try number(payload["available_balance"])
        let cash = try number(payload["cash_balance"])
        let voucher = try number(payload["voucher_balance"])
        if code != 0 || !status {
            throw ConnectorError.message("Moonshot returned API error \(code) (\(scode)). The previous balance was retained.")
        }
        guard available >= 0, available < 1_000_000_000 else {
            throw ConnectorError.message(invalidResponseMessage)
        }
        return BalanceInfo(remaining: available, cashBalance: cash, voucherBalance: voucher, code: code, scode: scode)
    }

    // MARK: - Fetch

    func fetchBalance() async throws -> Reading {
        let key: String
        do {
            key = try Self.normalizeAPIKey(apiKey)
        } catch {
            throw ConnectorError.message("Paste your Moonshot API key in Settings.")
        }
        guard let url = URL(string: Self.endpoint) else {
            throw ConnectorError.message("Moonshot endpoint is unavailable.")
        }
        let (data, response) = try await http.request(url: url, headers: [
            "Authorization": "Bearer \(key)"
        ])
        switch response.statusCode {
        case 200:
            break
        case 401:
            throw ConnectorError.message("Moonshot rejected the saved API key. Update it in Settings.")
        case 403:
            throw ConnectorError.message("Moonshot refused access to the balance endpoint. Update the API key in Settings.")
        case 429:
            throw ConnectorError.message("Moonshot rate-limited the balance request (HTTP 429). The previous balance was retained.")
        default:
            throw ConnectorError.message("Moonshot returned HTTP \(response.statusCode). The previous balance was retained.")
        }
        let parsed = try Self.parse(data)
        if !account.isEmpty, !account.hasSuffix(" Account"), account != Self.defaultAccount {
            throw ConnectorError.message("This Moonshot key belongs to a different account. The previous balance was retained.")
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
