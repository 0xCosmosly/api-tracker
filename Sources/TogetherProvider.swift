import Foundation

/// Together AI's prepaid credit balance is shown only in the signed-in
/// billing console; its public API and CLI do not return wallet balance.
/// This provider reads the balance embedded in the console billing page
/// (`spend.ongoingBalance.value_cents`) using the local browser session.
struct TogetherProvider: BalanceProvider {
    let providerID = "together"
    let http: SessionHTTP
    let account: String

    static let providerID = "together"
    static let host = "api.together.ai"
    static let endpoint = "https://api.together.ai/settings/organization/~current/billing"
    static let dashboardURL = endpoint
    static let defaultAccount = "Together AI Account"

    struct BalanceInfo: Equatable {
        let remaining: Double
        let cents: Int64
    }

    static func parse(_ data: Data) throws -> BalanceInfo {
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        let patterns = [
            #"ongoingBalance\\?"\s*:\s*\{\s*\\?"value_cents\\?"\s*:\s*(-?\d+)"#,
            #"ongoing_balance\\?"\s*:\s*\{\s*\\?"value_cents\\?"\s*:\s*(-?\d+)"#
        ]
        var matched: String?
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let result = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  result.numberOfRanges > 1,
                  let range = Range(result.range(at: 1), in: text) else { continue }
            matched = String(text[range])
            break
        }
        guard let matched else {
            if text.contains("ongoingBalance") || text.contains("ongoing_balance") {
                throw ConnectorError.message("Together AI returned an unrecognized credit balance. The previous balance was retained.")
            }
            if text.contains("/signin") || text.contains("Sign in") {
                throw ConnectorError.message("Sign in to Together AI at api.together.ai in your browser, then Connect again.")
            }
            throw ConnectorError.message("Together AI did not expose the credit balance on the billing page. The previous balance was retained.")
        }
        guard let cents = Int64(matched), cents >= 0, cents < 100_000_000_000 else {
            throw ConnectorError.message("Together AI returned an invalid credit balance. The previous balance was retained.")
        }
        let remaining = Double(cents) / 100.0
        guard remaining.isFinite, remaining < 1_000_000_000 else {
            throw ConnectorError.message("Together AI returned an invalid credit balance. The previous balance was retained.")
        }
        return BalanceInfo(remaining: remaining, cents: cents)
    }

    func fetchBalance() async throws -> Reading {
        guard let url = URL(string: Self.endpoint) else {
            throw ConnectorError.message("Together AI endpoint is unavailable.")
        }
        let (data, response) = try await http.request(url: url)
        switch response.statusCode {
        case 200:
            break
        case 401, 403:
            throw ConnectorError.message("Together AI rejected the saved browser session. Sign in at api.together.ai in your browser, then Connect again.")
        case 429:
            throw ConnectorError.message("Together AI rate-limited the billing page request (HTTP 429). The previous balance was retained.")
        default:
            throw ConnectorError.message("Together AI returned HTTP \(response.statusCode). The previous balance was retained.")
        }
        let parsed = try Self.parse(data)
        if !account.isEmpty, !account.hasSuffix(" Account"), account != Self.defaultAccount {
            throw ConnectorError.message("This Together AI session belongs to a different account. The previous balance was retained.")
        }
        try? await http.persist()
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
