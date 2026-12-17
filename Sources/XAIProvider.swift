import Foundation

/// xAI's developer platform exposes prepaid team balances through the
/// Management API. Management API keys and the team ID are both required;
/// inference API keys are not accepted by the Management API.
struct XAIProvider: BalanceProvider {
    let providerID = "xai"
    let http: SessionHTTP
    let apiKey: String
    let teamID: String

    static let providerID = "xai"
    static let host = "management-api.x.ai"
    static let dashboardURL = "https://console.x.ai/"
    static let keysURL = "https://console.x.ai/"
    static let vaultAccount = "xai"
    static let defaultAccount = "xAI Account"

    static func endpoint(teamID: String) -> String {
        "https://\(host)/v1/billing/teams/\(teamID)/prepaid/balance"
    }

    // MARK: - Team ID

    static func isValidTeamID(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 128, value != ".", value != ".." else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57) ||
            (scalar.value >= 65 && scalar.value <= 90) ||
            (scalar.value >= 97 && scalar.value <= 122) ||
            scalar.value == 45 || scalar.value == 95
        }
    }

    /// Accepts a raw team ID or a console URL containing `/team/<id>` and
    /// reduces it to the URL-safe identifier used by the Management API.
    static func normalizeTeamID(_ raw: String) throws -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = value.range(of: "console.x.ai/team/", options: .caseInsensitive) {
            let rest = value[range.upperBound...]
            value = String(rest.split(whereSeparator: { $0 == "/" || $0 == "?" || $0 == "#" }).first ?? "")
        }
        guard isValidTeamID(value) else {
            throw ConnectorError.message("Enter a valid xAI Team ID (copy it from the console URL after /team/).")
        }
        return value
    }

    static func teamID(fromBalancePath path: String) -> String? {
        guard !path.contains("//"), path.hasPrefix("/v1/billing/teams/") else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard parts.count == 6,
              parts[0] == "v1", parts[1] == "billing", parts[2] == "teams",
              isValidTeamID(parts[3]), parts[4] == "prepaid", parts[5] == "balance"
        else { return nil }
        return parts[3]
    }

    static func isValidBalancePath(_ path: String) -> Bool {
        teamID(fromBalancePath: path) != nil
    }

    // MARK: - Credential

    static func normalizeAPIKey(_ raw: String) throws -> String {
        try APIKeyVault.normalize(raw, providerName: "xAI")
    }

    static func saveAPIKey(_ raw: String, interactive: Bool = true) throws {
        try APIKeyVault.save(raw, account: vaultAccount, providerName: "xAI", interactive: interactive)
    }

    static func storedAPIKey() -> String? {
        APIKeyVault.stored(account: vaultAccount, providerName: "xAI")
    }

    static func clearAPIKey() {
        APIKeyVault.clear(account: vaultAccount)
    }

    // MARK: - Parsing

    struct BalanceInfo: Equatable {
        let remaining: Double
        let ledgerCents: Double
    }

    private static func number(_ value: Any?) throws -> Double {
        if let number = value as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else {
                throw ConnectorError.message("xAI returned an invalid balance. The previous balance was retained.")
            }
            let parsed = number.doubleValue
            guard parsed.isFinite else {
                throw ConnectorError.message("xAI returned an invalid balance. The previous balance was retained.")
            }
            return parsed
        }
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  trimmed.range(of: #"^-?\d+(?:\.\d+)?$"#, options: .regularExpression) != nil,
                  let parsed = Double(trimmed), parsed.isFinite else {
                throw ConnectorError.message("xAI did not return a credit balance. The previous balance was retained.")
            }
            return parsed
        }
        throw ConnectorError.message("xAI did not return a credit balance. The previous balance was retained.")
    }

    /// xAI's prepaid ledger is reported as inverted USD cents in `total.val`:
    /// a $10 top-up appears as `"-1000"`. The remaining balance is the negated
    /// cent value, clamped at zero for the UI's non-negative prepaid contract.
    static func parse(_ data: Data) throws -> BalanceInfo {
        guard let root = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any] else {
            throw ConnectorError.message("xAI returned a response that was not JSON. The previous balance was retained.")
        }
        guard let total = root["total"] as? [String: Any], let rawValue = total["val"] else {
            throw ConnectorError.message("xAI did not return a credit balance. The previous balance was retained.")
        }
        let ledgerCents = try number(rawValue)
        guard ledgerCents.isFinite, abs(ledgerCents) < 100_000_000_000 else {
            throw ConnectorError.message("xAI returned an invalid balance. The previous balance was retained.")
        }
        let rawBalance = ledgerCents == 0 ? 0.0 : -ledgerCents / 100
        guard rawBalance.isFinite, rawBalance < 1_000_000_000 else {
            throw ConnectorError.message("xAI returned an invalid balance. The previous balance was retained.")
        }
        return BalanceInfo(remaining: rawBalance > 0 ? rawBalance : 0.0, ledgerCents: ledgerCents)
    }

    // MARK: - Fetch

    func fetchBalance() async throws -> Reading {
        let key: String
        do {
            key = try Self.normalizeAPIKey(apiKey)
        } catch {
            throw ConnectorError.message("Paste your xAI Management API key in Settings.")
        }
        let team: String
        if teamID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ConnectorError.message("Enter your xAI Team ID in Settings.")
        }
        do {
            team = try Self.normalizeTeamID(teamID)
        } catch {
            throw error
        }
        let endpoint = Self.endpoint(teamID: team)
        guard let url = URL(string: endpoint) else {
            throw ConnectorError.message("xAI endpoint is unavailable.")
        }
        let (data, response) = try await http.request(url: url, headers: [
            "Authorization": "Bearer \(key)"
        ])
        switch response.statusCode {
        case 200:
            break
        case 401, 403:
            throw ConnectorError.message("xAI rejected the Management API key. Create one in the console under Settings → Management Keys; inference API keys are not accepted.")
        case 404:
            throw ConnectorError.message("xAI returned 404 for this team. Check the Team ID and that the Management key belongs to the same team.")
        case 429:
            throw ConnectorError.message("xAI Management API rate-limited the balance request (HTTP 429). The previous balance was retained.")
        default:
            throw ConnectorError.message("xAI returned HTTP \(response.statusCode). The previous balance was retained.")
        }
        let parsed = try Self.parse(data)
        return Reading(
            provider: Self.providerID,
            remaining: parsed.remaining,
            currency: "USD",
            account: team,
            url: endpoint,
            expires: nil
        )
    }
}
