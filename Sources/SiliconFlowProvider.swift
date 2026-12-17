import Foundation

/// SiliconFlow (international, cloud.siliconflow.com) exposes account balance
/// through `GET https://api.siliconflow.com/v1/user/info`. SiliconFlow
/// retired this endpoint on 2026-08-14 (HTTP 410 / code 20092); the provider
/// keeps the documented parsing contract and reports an actionable console
/// message if the endpoint stays retired.
struct SiliconFlowProvider: BalanceProvider {
    let providerID = "siliconflow"
    let http: SessionHTTP
    let apiKey: String
    let account: String

    static let providerID = "siliconflow"
    static let host = "api.siliconflow.com"
    static let endpoint = "https://api.siliconflow.com/v1/user/info"
    static let dashboardURL = "https://cloud.siliconflow.com/"
    static let keysURL = "https://cloud.siliconflow.com/account/ak"
    static let vaultAccount = "siliconflow"
    static let defaultAccount = "SiliconFlow Account"

    // MARK: - Credential

    static func normalizeAPIKey(_ raw: String) throws -> String {
        try APIKeyVault.normalize(raw, providerName: "SiliconFlow")
    }

    static func saveAPIKey(_ raw: String, interactive: Bool = true) throws {
        try APIKeyVault.save(raw, account: vaultAccount, providerName: "SiliconFlow", interactive: interactive)
    }

    static func storedAPIKey() -> String? {
        APIKeyVault.stored(account: vaultAccount, providerName: "SiliconFlow")
    }

    static func clearAPIKey() {
        APIKeyVault.clear(account: vaultAccount)
    }

    // MARK: - Parsing

    struct BalanceInfo: Equatable {
        let remaining: Double
        let chargeBalance: Double?
        let bonusBalance: Double?
        let accountStatus: String?
    }

    static let invalidResponseMessage = "SiliconFlow returned an unrecognized response. The previous balance was retained."
    static let retiredMessage = "SiliconFlow retired its balance query (/v1/user/info). Check your balance in the SiliconFlow console at cloud.siliconflow.com."

    private static func money(_ value: Any?) throws -> Double {
        if let number = value as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else {
                throw ConnectorError.message(invalidResponseMessage)
            }
            let parsed = number.doubleValue
            guard parsed.isFinite else { throw ConnectorError.message(invalidResponseMessage) }
            return parsed
        }
        if let string = value as? String,
           string.range(of: #"^-?(?:\d+|\d+\.\d+)$"#, options: .regularExpression) != nil,
           let parsed = Double(string), parsed.isFinite {
            return parsed
        }
        throw ConnectorError.message(invalidResponseMessage)
    }

    /// Documented success body:
    /// `{"code":20000,"message":"OK","status":true,"data":{"balance":"0.88","chargeBalance":"88.00","totalBalance":"88.88","status":"normal"}}`
    static func parse(_ data: Data) throws -> BalanceInfo {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw ConnectorError.message(invalidResponseMessage)
        }
        guard let root = object as? [String: Any],
              let codeNumber = root["code"] as? NSNumber,
              CFGetTypeID(codeNumber) != CFBooleanGetTypeID(),
              codeNumber.doubleValue.isFinite,
              codeNumber.doubleValue.rounded() == codeNumber.doubleValue,
              abs(codeNumber.doubleValue) < 1_000_000_000_000 else {
            throw ConnectorError.message(invalidResponseMessage)
        }
        let code = codeNumber.int64Value
        if code == 20092 {
            throw ConnectorError.message(retiredMessage)
        }
        if code == 30014 {
            throw ConnectorError.message("SiliconFlow rejected the saved API key. Check your API key in Settings.")
        }
        guard code == 20000 else {
            throw ConnectorError.message(invalidResponseMessage)
        }
        guard let statusNumber = root["status"] as? NSNumber,
              CFGetTypeID(statusNumber) == CFBooleanGetTypeID(),
              statusNumber.boolValue else {
            throw ConnectorError.message(invalidResponseMessage)
        }
        guard let payload = root["data"] as? [String: Any] else {
            throw ConnectorError.message(invalidResponseMessage)
        }
        let total = try money(payload["totalBalance"])
        var charge: Double?
        if let raw = payload["chargeBalance"], !(raw is NSNull) {
            charge = try money(raw)
        }
        var bonus: Double?
        if let raw = payload["balance"], !(raw is NSNull) {
            bonus = try money(raw)
        }
        var accountStatus: String?
        if let raw = payload["status"], !(raw is NSNull) {
            guard let status = raw as? String,
                  status.range(of: #"^[A-Za-z0-9_-]{1,32}$"#, options: .regularExpression) != nil else {
                throw ConnectorError.message(invalidResponseMessage)
            }
            accountStatus = status
        }
        guard total.isFinite, total >= 0, total < 1_000_000_000 else {
            throw ConnectorError.message("SiliconFlow returned an invalid credit balance. The previous balance was retained.")
        }
        return BalanceInfo(remaining: total, chargeBalance: charge, bonusBalance: bonus, accountStatus: accountStatus)
    }

    // MARK: - Fetch

    func fetchBalance() async throws -> Reading {
        let key: String
        do {
            key = try Self.normalizeAPIKey(apiKey)
        } catch {
            throw ConnectorError.message("Paste your SiliconFlow API key in Settings.")
        }
        guard let url = URL(string: Self.endpoint) else {
            throw ConnectorError.message("SiliconFlow endpoint is unavailable.")
        }
        let (data, response) = try await http.request(url: url, headers: [
            "Authorization": "Bearer \(key)"
        ])
        switch response.statusCode {
        case 200:
            break
        case 410:
            throw ConnectorError.message(Self.retiredMessage)
        case 401, 403:
            throw ConnectorError.message("SiliconFlow rejected the saved API key. Check your API key in Settings.")
        case 429:
            throw ConnectorError.message("SiliconFlow rate-limited the balance request (HTTP 429). The previous balance was retained.")
        default:
            throw ConnectorError.message("SiliconFlow returned HTTP \(response.statusCode). The previous balance was retained.")
        }
        let parsed = try Self.parse(data)
        if !account.isEmpty, !account.hasSuffix(" Account"), account != Self.defaultAccount {
            throw ConnectorError.message("This SiliconFlow key belongs to a different account. The previous balance was retained.")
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
