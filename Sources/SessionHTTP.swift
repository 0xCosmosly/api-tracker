import Foundation
import CryptoKit

final class ProviderRedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        // The actor follows same-host redirects itself so it can apply the
        // response's cookies before the next request. Never let URLSession
        // forward credentials automatically.
        completionHandler(nil)
    }
}

actor SessionHTTP {
    let provider: String
    var cookies: [StoredCookie]
    let session: URLSession
    var allowCredentialUI: Bool
    let dynamicHost: String?
    init(provider: String, cookies: [StoredCookie], interactive: Bool = false, dynamicHost: String? = nil, configuration: URLSessionConfiguration? = nil) {
        self.provider = provider; self.cookies = cookies
        self.allowCredentialUI = interactive
        self.dynamicHost = dynamicHost
        let config = configuration ?? URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 25; config.timeoutIntervalForResource = 40
        session = URLSession(configuration: config, delegate: ProviderRedirectGuard(), delegateQueue: nil)
    }
    static func load(provider: String, dynamicHost: String? = nil, cookieDomain: String? = nil) throws -> SessionHTTP {
        if let data = try? KeychainVault.load(provider), let cookies = try? JSONDecoder().decode([StoredCookie].self,from:data), !cookies.isEmpty {
            return SessionHTTP(provider:provider,cookies:cookies,dynamicHost:dynamicHost)
        }
        if BraveSessionImporter.accessKind() != .blocked,
           let client = try? SessionHTTP.connect(provider: provider, cookieDomain: cookieDomain, dynamicHost: dynamicHost, interactive: false) {
            return client
        }
        let provName = provider == "crowbot" ? "Crowbot" : provider == "fireworks" ? "Fireworks" : provider == "aistudio" ? "Google AI Studio" : provider == "cerebras" ? "Cerebras" : provider == "refuseless" ? "Refuseless" : provider == "lutheos" ? "Lutheos" : provider == "unaligned" ? "Unaligned" : provider == "yeta" ? "Yeta" : provider == "heimdallm" ? "Heimdallm" : provider == "together" ? "Together AI" : "Google Cloud"
        throw ConnectorError.message("Connect \(provName) in Settings first.")
    }
    static func connect(provider: String, cookieDomain: String? = nil, dynamicHost: String? = nil, interactive: Bool = false) throws -> SessionHTTP {
        let cookies = try BraveSessionImporter.read(provider:provider,cookieDomain:cookieDomain,interactive:interactive)
        // Persist only after the provider validates the session.
        return SessionHTTP(provider:provider,cookies:cookies,interactive:interactive,dynamicHost:dynamicHost)
    }
    func reloadCookiesFromBrave(interactive: Bool = false) throws {
        let fresh = try BraveSessionImporter.read(provider: provider, interactive: interactive)
        // Brave can hold an older, expired login than the session already saved
        // (for example one shared from another Mac). Keep the longer-lived one.
        if SessionFreshness.isStaler(SessionFreshness.authExpiry(fresh), than: SessionFreshness.authExpiry(cookies)) {
            return
        }
        self.cookies = fresh
        try persist()
    }
    func persist() throws {
        try KeychainVault.save(JSONEncoder().encode(cookies), account:provider,interactive:allowCredentialUI)
        allowCredentialUI = false
    }
    func cookie(_ name: String) -> String? {
        if let valid = cookies.first(where: { $0.name == name && ($0.expires == nil || $0.expires! > Date()) }) {
            return valid.value
        }
        return cookies.first(where: { $0.name == name })?.value
    }
    func acceptFireworksRefresh(_ data: Data, account: String) throws {
        let json = try ProviderJSON.object(data)
        if json["session"] == nil || json["session"] is NSNull {
            throw ConnectorError.message("Fireworks session expired. Sign in at app.fireworks.ai in Brave, then reconnect.")
        }
        guard let session = json["session"] as? [String:Any],
              (account.isEmpty || session["accountID"] as? String == account),
              session["hasAccount"] as? Bool == true else { throw ConnectorError.message("Fireworks returned a different or unknown account. The balance was not accepted.") }
        let mapping = ["accessToken":"auth_v2_access_token","idToken":"auth_v2_id_token","refreshToken":"auth_v2_refresh_token"]
        for (key,name) in mapping {
            guard let value = session[key] as? String, !value.isEmpty else { throw ConnectorError.message("Fireworks did not return a complete renewed session.") }
            var expiry: Date?
            let parts = value.split(separator:".")
            if parts.count == 3 {
                var encoded = String(parts[1]).replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
                encoded += String(repeating:"=",count:(4-encoded.count%4)%4)
                if let bytes = Data(base64Encoded:encoded), let claims = try? JSONSerialization.jsonObject(with:bytes) as? [String:Any], let exp = claims["exp"] as? Double { expiry = Date(timeIntervalSince1970:exp) }
            }
            cookies.removeAll(where:{$0.name == name})
            cookies.append(StoredCookie(name:name,value:value,domain:"app.fireworks.ai",expires:expiry))
        }
    }
    func isFireworksTokenExpired() -> Bool {
        guard let c = cookies.first(where: { $0.name == "auth_v2_access_token" }) else { return true }
        if let expires = c.expires {
            return expires <= Date().addingTimeInterval(60)
        }
        return false
    }
    static func isAllowedCognitoHost(_ host: String) -> Bool {
        let lowered = host.lowercased()
        return lowered.range(of: #"^cognito-idp\.[a-z0-9-]+\.amazonaws\.com$"#, options: .regularExpression) != nil
    }
    func refreshFireworksCognito() async throws -> Bool {
        guard let refreshToken = cookie("auth_v2_refresh_token") ?? cookies.first(where: { $0.name == "auth_v2_refresh_token" })?.value else {
            return false
        }
        var clientID = "sueas7prsfrdp16nantbeqcjv"
        var endpoint = "https://cognito-idp.us-west-2.amazonaws.com/"
        for tokenName in ["auth_v2_access_token", "auth_v2_id_token"] {
            if let token = cookies.first(where: { $0.name == tokenName })?.value {
                let parts = token.split(separator: ".")
                if parts.count == 3 {
                    var enc = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
                    enc += String(repeating: "=", count: (4 - enc.count % 4) % 4)
                    if let d = Data(base64Encoded: enc), let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                        if let cid = (json["client_id"] as? String) ?? (json["aud"] as? String) {
                            clientID = cid
                        }
                        if let iss = json["iss"] as? String, let issURL = URL(string: iss), let host = issURL.host, Self.isAllowedCognitoHost(host) {
                            endpoint = "https://\(host)/"
                        }
                        break
                    }
                }
            }
        }
        guard let url = URL(string: endpoint) else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-amz-json-1.1", forHTTPHeaderField: "Content-Type")
        req.setValue("AWSCognitoIdentityProviderService.InitiateAuth", forHTTPHeaderField: "X-Amz-Target")
        req.setValue("APITracker/0.2 (macOS)", forHTTPHeaderField: "User-Agent")

        let payload: [String: Any] = [
            "AuthFlow": "REFRESH_TOKEN_AUTH",
            "ClientId": clientID,
            "AuthParameters": [
                "REFRESH_TOKEN": refreshToken
            ]
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        let (data, resp) = try await session.data(for: req)
        guard let httpResp = resp as? HTTPURLResponse, httpResp.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = json["AuthenticationResult"] as? [String: Any],
              let newAccess = result["AccessToken"] as? String else {
            return false
        }
        let newId = result["IdToken"] as? String
        let expiresIn = (result["ExpiresIn"] as? Double) ?? 3600
        let expiry = Date().addingTimeInterval(expiresIn)

        cookies.removeAll(where: { $0.name == "auth_v2_access_token" })
        cookies.append(StoredCookie(name: "auth_v2_access_token", value: newAccess, domain: "app.fireworks.ai", expires: expiry))
        if let newId {
            cookies.removeAll(where: { $0.name == "auth_v2_id_token" })
            cookies.append(StoredCookie(name: "auth_v2_id_token", value: newId, domain: "app.fireworks.ai", expires: expiry))
        }
        try persist()
        return true
    }
    func request(url: URL, body: Data? = nil, headers: [String:String] = [:]) async throws -> (Data,HTTPURLResponse) {
        let host = url.host ?? ""
        let allowed: Bool
        switch provider {
        case "crowbot": allowed = host == "chat.crowbot.sh" && url.path == "/api/me" && body == nil && url.query == nil
        case "fireworks": allowed = host == "app.fireworks.ai" || Self.isAllowedCognitoHost(host)
        case "vertex": allowed = ["cloudconsole-pa.clients6.google.com","console.cloud.google.com"].contains(host)
        case "aistudio": allowed = ["aistudio.google.com", "alkalimakersuite-pa.clients6.google.com", "appsgenaiserver-pa.clients6.google.com", "generativelanguage.googleapis.com"].contains(host)
        case "cerebras": allowed = ["cloud.cerebras.ai", "api.cerebras.ai"].contains(host)
        case "refuseless": allowed = ["refuseless.com", "api.refuseless.com", "console.refuseless.com"].contains(host)
        case "lutheos": allowed = ["lutheos.com", "api.lutheos.com"].contains(host)
        case "unaligned": allowed = host == UnalignedProvider.host && url.path.hasPrefix("/dashboard")
        case "yeta":
            // Only the balance reads. The console also exposes login, top-up, and
            // key-minting endpoints on this host, which must never see the session.
            allowed = host == YetaProvider.host && ["/api/user/self", "/api/status"].contains(url.path) && url.query == nil
        case "heimdallm":
            allowed = HeimdallmProvider.allowedHosts.contains(host) && ["/api/frontend/v1/credits", "/api/frontend/v1/account", "/api/frontend/v1/generations/analytics"].contains(url.path) && body == nil && url.query == nil
        case "together":
            allowed = host == TogetherProvider.host && url.path == "/settings/organization/~current/billing" && body == nil && url.query == nil
        case let id where dynamicHost == nil && APIKeyProviderRegistry.isAPIKeyProvider(id):
            // The API key is supplied by the provider in the Authorization header.
            // Only that provider's balance endpoint may ever receive it.
            allowed = APIKeyProviderRegistry.allowsRequest(provider: id, url: url, body: body)
        default: allowed = (dynamicHost != nil && host == dynamicHost)
        }
        guard url.scheme == "https", allowed else { throw ConnectorError.message("Refused to send the saved session to an unexpected host.") }
        var req = URLRequest(url:url)
        req.httpMethod = body == nil ? "GET" : "POST"; req.httpBody = body
        req.setValue("application/json",forHTTPHeaderField:"Accept")
        req.setValue("APITracker/0.2 (macOS)",forHTTPHeaderField:"User-Agent")
        if body != nil { req.setValue("application/json",forHTTPHeaderField:"Content-Type") }
        for (key,value) in headers { req.setValue(value,forHTTPHeaderField:key) }
        if provider == "crowbot" {
            req.setValue("Bearer " + (try CrowbotProvider.credential(in: cookies)), forHTTPHeaderField: "Authorization")
        }
        var received = 0
        for redirect in 0...3 {
        req.setValue(cookies.filter { cookie in
            let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
            return (cookie.domain.hasPrefix(".") ? (host == domain || host.hasSuffix("."+domain)) : host == domain)
                && (provider == "fireworks" || cookie.expires.map({ $0 > Date() }) != false)
        }.map { "\($0.name)=\($0.value)" }.joined(separator:"; "),forHTTPHeaderField:"Cookie")
        if provider == "crowbot" { req.setValue(nil, forHTTPHeaderField: "Cookie") }
        guard let reqURL = req.url else { throw ConnectorError.message("Invalid provider request URL.") }
        let (data,response) = try await session.data(for:req)
        received += data.count
        guard received <= 5_000_000 else { throw ConnectorError.message("The provider response was unexpectedly large; the previous balance was retained.") }
        guard let http = response as? HTTPURLResponse, http.url?.host == host else { throw ConnectorError.message("The provider redirected to sign-in. Reconnect in Settings.") }
        // Save only authentication cookies set by the same approved provider host.
        let fields = http.allHeaderFields.reduce(into:[String:String]()) { dict,pair in if let k = pair.key as? String { dict[k] = String(describing:pair.value) } }
        let accepted: Set<String> = ["auth_v2_access_token","auth_v2_id_token","auth_v2_refresh_token","auth_v2_user_context"]
        for c in HTTPCookie.cookies(withResponseHeaderFields:fields,for:reqURL) where provider != "crowbot" && (provider != "fireworks" || accepted.contains(c.name)) {
            let domain = c.domain.hasPrefix(".") ? String(c.domain.dropFirst()) : c.domain
            guard host == domain || host.hasSuffix("."+domain) else { continue }
            cookies.removeAll(where:{$0.name == c.name && $0.domain == c.domain})
            if c.expiresDate.map({ $0 > Date() }) != false { cookies.append(StoredCookie(name:c.name,value:c.value,domain:c.domain,expires:c.expiresDate)) }
        }
        if provider != "crowbot",
           !(dynamicHost == nil && APIKeyProviderRegistry.isAPIKeyProvider(provider)),
           body == nil, [301,302,303,307,308].contains(http.statusCode),
           let location = http.value(forHTTPHeaderField: "Location"),
           let next = URL(string: location, relativeTo: req.url)?.absoluteURL {
            guard next.scheme == "https", next.host == host else { return (data,http) }
            guard redirect < 3 else { throw ConnectorError.message("Google Cloud's sign-in redirects did not finish. Open its billing page in Brave, then reconnect.") }
            req.url = next
            continue
        }
        return (data,http)
        }
        throw ConnectorError.message("The provider's redirects did not finish.")
    }
}

enum ProviderJSON {
    static func money(_ object: Any?) throws -> Double {
        guard let m = object as? [String:Any], m["currencyCode"] as? String == "USD" else { throw ConnectorError.message("The provider returned an unsupported or missing USD amount.") }
        let unitsString = m["units"] == nil ? "0" : m["units"] as? String
        guard let unitsString,
              unitsString.range(of: #"^-?[0-9]+$"#, options: .regularExpression) != nil,
              let units = Double(unitsString), units.isFinite, units.rounded() == units else {
            throw ConnectorError.message("The provider returned an invalid monetary unit value.")
        }
        if let rawNanos = m["nanos"] {
            guard let n = rawNanos as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else {
                throw ConnectorError.message("The provider returned an invalid fractional amount.")
            }
        }
        let nanos = (m["nanos"] as? NSNumber)?.doubleValue ?? 0
        guard nanos.isFinite, nanos.rounded() == nanos, abs(nanos) < 1_000_000_000,
              !(units > 0 && nanos < 0), !(units < 0 && nanos > 0) else {
            throw ConnectorError.message("The provider returned an invalid balance.")
        }
        let value = units + nanos / 1_000_000_000
        guard value.isFinite, value >= 0 else { throw ConnectorError.message("The provider returned an invalid balance.") }
        return value
    }
    static func object(_ data: Data) throws -> [String:Any] {
        let parsed = try JSONSerialization.jsonObject(with:data)
        if let json = parsed as? [String:Any] { return json }
        if let batch = parsed as? [[String:Any]], batch.count == 1 { return batch[0] }
        throw ConnectorError.message("The provider did not return a balance response.")
    }
    /// Schema-only diagnostics; excludes all values, credentials, emails, and identifiers.
    static func shape(_ value: Any, prefix: String = "") -> [String] {
        guard let dict = value as? [String:Any] else { return [] }
        return dict.keys.sorted().flatMap { key in
            let path = prefix.isEmpty ? key : prefix+"."+key
            return [path] + (prefix.split(separator:".").count < 3 ? shape(dict[key]!,prefix:path) : [])
        }
    }
}

struct FireworksProvider: BalanceProvider {
    let providerID = "fireworks"
    let http: SessionHTTP
    let account: String

    func discoverAccount() async -> String {
        if !account.isEmpty { return account }
        for tokenName in ["auth_v2_id_token", "auth_v2_access_token"] {
            if let token = await http.cookie(tokenName) {
                let parts = token.split(separator: ".")
                if parts.count == 3 {
                    var enc = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
                    enc += String(repeating: "=", count: (4 - enc.count % 4) % 4)
                    if let d = Data(base64Encoded: enc), let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                        if let user = (json["cognito:username"] as? String) ?? (json["username"] as? String) ?? (json["email"] as? String) {
                            return user
                        }
                    }
                }
            }
        }
        return ""
    }

    private func tryRefresh() async throws -> (Data, HTTPURLResponse, Bool) {
        let activeAccount = account.isEmpty ? await discoverAccount() : account
        var components = URLComponents(string: "https://app.fireworks.ai/api/v2/auth/refresh")!
        if !activeAccount.isEmpty {
            components.queryItems = [URLQueryItem(name: "targetAccountId", value: activeAccount)]
        }
        guard let refreshURL = components.url else {
            throw ConnectorError.message("Could not build Fireworks refresh URL.")
        }
        let (data, res) = try await http.request(url: refreshURL)
        guard res.statusCode == 200 else { return (data, res, false) }
        do {
            try await http.acceptFireworksRefresh(data, account: activeAccount)
            return (data, res, true)
        } catch {
            return (data, res, false)
        }
    }

    func fetchBalance() async throws -> Reading {
        if await http.isFireworksTokenExpired() {
            _ = try? await http.refreshFireworksCognito()
        }
        var (data, response) = try await http.request(url: URL(string: "https://app.fireworks.ai/api/billing/balance")!)
        if response.statusCode != 200 {
            let cognitoRefreshed = (try? await http.refreshFireworksCognito()) ?? false
            if cognitoRefreshed {
                (data, response) = try await http.request(url: URL(string: "https://app.fireworks.ai/api/billing/balance")!)
            }
        }
        if response.statusCode != 200 {
            if (try? await http.reloadCookiesFromBrave(interactive: false)) != nil {
                let cognitoRefreshed = (try? await http.refreshFireworksCognito()) ?? false
                if cognitoRefreshed {
                    (data, response) = try await http.request(url: URL(string: "https://app.fireworks.ai/api/billing/balance")!)
                }
            }
        }
        if response.statusCode != 200 {
            let (_, _, accepted) = try await tryRefresh()
            if accepted {
                (data, response) = try await http.request(url: URL(string: "https://app.fireworks.ai/api/billing/balance")!)
            }
        }
        guard response.statusCode == 200 else { throw ConnectorError.message("Fireworks balance request failed (HTTP \(response.statusCode)).") }
        let json = try ProviderJSON.object(data)
        let balance = try ProviderJSON.money(json["balance"])
        try await http.persist()
        let reference = PaymentReference.inferTier(for: balance)
        let discovered = await discoverAccount()
        let activeAccount = account.isEmpty ? discovered : account
        return Reading(provider:providerID,remaining:balance,currency:"USD",account:activeAccount,url:"https://app.fireworks.ai/api/billing/balance",expires:nil,reference:reference)
    }
}

struct AIStudioProvider: BalanceProvider {
    let providerID = "aistudio"
    let http: SessionHTTP
    let account: String

    func fetchBalance() async throws -> Reading {
        var cookies = await http.cookies
        if cookies.isEmpty {
            _ = try? await http.reloadCookiesFromBrave(interactive: false)
            cookies = await http.cookies
        }
        guard !cookies.isEmpty else { throw ConnectorError.message("No signed-in Google AI Studio session was found in Brave.") }

        var apiKey = GoogleWebClientKeys.resolvedAIStudio()
        if apiKey.isEmpty {
            apiKey = try await Self.discoverClientKey(http: http)
        }

        // 1. Check Google AI Studio loaded credits / benefits (GetGdpProfileAndBenefits)
        let gdpEndpoint = URL(string: "https://alkalimakersuite-pa.clients6.google.com/$rpc/google.internal.alkali.applications.makersuite.v1.MakerSuiteService/GetGdpProfileAndBenefits")!
        if let (gdpData, gdpResponse) = try? await Self.requestRefreshingGoogleSession(
            http: http, url: gdpEndpoint, body: Data("[]".utf8), cookies: cookies, apiKey: &apiKey
        ), gdpResponse.statusCode == 200,
           let gdpPayload = try? JSONSerialization.jsonObject(with: gdpData) as? [Any],
           gdpPayload.count > 2, let grants = gdpPayload[2] as? [[Any]], !grants.isEmpty {
            
            var totalRemaining = 0.0
            var totalGrant = 0.0
            var grantCurrency = "USD"
            var activeGrantCount = 0
            var latestExpiry: String? = nil
            let nowEpoch = Date().timeIntervalSince1970
            
            for grant in grants {
                let totalValue = grant.indices.contains(3) ? Self.money(grant[3]) : nil
                let remainingValue = grant.indices.contains(7) ? Self.money(grant[7]) : nil
                
                // Expiry timestamp check in grant[4]
                var isExpired = false
                if grant.indices.contains(4), let expArr = grant[4] as? [Any], let expSecStr = expArr.first as? String, let expSec = Double(expSecStr) {
                    if expSec <= nowEpoch { isExpired = true }
                    else {
                        let expDate = Date(timeIntervalSince1970: expSec)
                        latestExpiry = expDate.formatted(date: .abbreviated, time: .omitted)
                    }
                }
                
                if !isExpired, let rem = remainingValue {
                    totalRemaining += rem.amount
                    grantCurrency = rem.currency
                    activeGrantCount += 1
                    if let tot = totalValue {
                        totalGrant += tot.amount
                    }
                }
            }
            
            if activeGrantCount > 0 {
                try? await http.persist()
                let referenceAmount = totalGrant > 0 ? totalGrant : PaymentReference.inferTier(for: totalRemaining)
                let acctName = account.isEmpty ? "AI Studio Credits" : account
                return Reading(
                    provider: providerID,
                    remaining: totalRemaining,
                    currency: grantCurrency,
                    account: acctName,
                    url: "https://aistudio.google.com/app/plan_and_billing",
                    expires: latestExpiry,
                    reference: referenceAmount
                )
            }
        }

        // 2. Fall back to project usage limits / spend cap
        let discoveredProject = BraveSessionImporter.discoverGoogleAIStudioProjectID()
        var candidateProjects: [String] = []
        if let discoveredProject, !discoveredProject.isEmpty {
            if discoveredProject.hasPrefix("projects/") {
                candidateProjects.append(discoveredProject)
            } else {
                candidateProjects.append("projects/\(discoveredProject)")
            }
        }
        
        let importedEndpoint = URL(string: "https://alkalimakersuite-pa.clients6.google.com/$rpc/google.internal.alkali.applications.makersuite.v1.MakerSuiteService/ListImportedProjects")!
        let (importedData, importedResponse) = try await Self.requestRefreshingGoogleSession(
            http: http, url: importedEndpoint, body: Data("[]".utf8), cookies: cookies, apiKey: &apiKey
        )
        if importedResponse.statusCode == 200,
           let importedPayload = try? JSONSerialization.jsonObject(with: importedData) as? [Any],
           importedPayload.count > 4, let list = importedPayload[4] as? [[Any]] {
            for item in list {
                if let p = item.first as? String, !candidateProjects.contains(p) {
                    candidateProjects.append(p)
                }
            }
        }
        
        let listEndpoint = URL(string: "https://alkalimakersuite-pa.clients6.google.com/$rpc/google.internal.alkali.applications.makersuite.v1.MakerSuiteService/ListCloudProjects")!
        let listBody = try JSONSerialization.data(withJSONObject: [NSNull(), NSNull(), NSNull(), 1, NSNull(), NSNull()])
        let (projectsData, projectsResponse) = try await Self.requestRefreshingGoogleSession(
            http: http, url: listEndpoint, body: listBody, cookies: cookies, apiKey: &apiKey
        )
        if projectsResponse.statusCode == 200,
           let projectsPayload = try? JSONSerialization.jsonObject(with: projectsData) as? [Any],
           let firstGroup = projectsPayload.first as? [[Any]] {
            for projRecord in firstGroup {
                if let p = projRecord.first as? String, !candidateProjects.contains(p) {
                    candidateProjects.append(p)
                }
            }
        }
        
        guard !candidateProjects.isEmpty else {
            throw ConnectorError.message("No Google AI Studio projects were found on this account.")
        }
        
        var selectedReading: Reading? = nil
        let endpoint = URL(string: "https://alkalimakersuite-pa.clients6.google.com/$rpc/google.internal.alkali.applications.makersuite.v1.MakerSuiteService/GetProjectUsageLimit")!
        
        for proj in candidateProjects {
            let body = try JSONSerialization.data(withJSONObject: [proj])
            let (spendData, spendResponse) = try await Self.requestRefreshingGoogleSession(
                http: http, url: endpoint, body: body, cookies: cookies, apiKey: &apiKey
            )
            guard spendResponse.statusCode == 200,
                  let record = try? JSONSerialization.jsonObject(with: spendData) as? [Any],
                  record.count >= 2,
                  let resourceName = record.first as? String, resourceName == proj else {
                continue
            }
            
            let capValue = record.indices.contains(1) ? Self.money(record[1]) : nil
            let spentValue = record.indices.contains(2) ? Self.money(record[2]) : nil
            let tierValue = record.indices.contains(3) ? Self.money(record[3]) : nil
            
            let totalValue = capValue ?? tierValue
            let totalAmount = totalValue?.amount ?? (spentValue?.amount != nil ? max(5.0, spentValue!.amount) : 5.0)
            let spentAmount = spentValue?.amount ?? 0.0
            let remaining = max(0, totalAmount - spentAmount)
            let currency = totalValue?.currency ?? spentValue?.currency ?? "USD"
            
            let projNumber = proj.hasPrefix("projects/") ? String(proj.dropFirst("projects/".count)) : proj
            let reading = Reading(
                provider: providerID,
                remaining: remaining,
                currency: currency,
                account: account.isEmpty ? "Spend: $\(String(format: "%.2f", spentAmount)) / $\(String(format: "%.2f", totalAmount))" : account,
                url: "https://aistudio.google.com/spend?project=\(projNumber)",
                expires: nil,
                reference: totalAmount
            )
            
            if selectedReading == nil || spentAmount > 0 {
                selectedReading = reading
                if spentAmount > 0 {
                    break
                }
            }
        }
        
        guard let finalReading = selectedReading else {
            throw ConnectorError.message("Google AI Studio spend data could not be read for any available project.")
        }
        
        try? await http.persist()
        return finalReading
    }

    static func clientKey(in html: String) throws -> String {
        let range = NSRange(html.startIndex..., in: html)
        // Prefer explicitly labeled API key fields from AI Studio's bootstrap payload.
        let named = try NSRegularExpression(pattern: #"["'](?:apiKey|API_KEY|api_key)["']\s*:\s*["'](AIza[0-9A-Za-z_-]{35})["']"#)
        let namedKeys = Set(named.matches(in: html, range: range).compactMap {
            Range($0.range(at: 1), in: html).map { String(html[$0]) }
        })
        if namedKeys.count == 1, let key = namedKeys.first {
            return key
        }
        // Fallback only when the page exposes a single unambiguous client key.
        let generic = try NSRegularExpression(pattern: #"AIza[0-9A-Za-z_-]{35}"#)
        let genericKeys = Set(generic.matches(in: html, range: range).compactMap {
            Range($0.range, in: html).map { String(html[$0]) }
        })
        guard genericKeys.count == 1, let key = genericKeys.first else {
            throw ConnectorError.message("Google AI Studio's web client key could not be resolved safely. Sign in to AI Studio in your browser and reconnect, or set \(GoogleWebClientKeys.aiStudioDefaultsKey) in defaults.")
        }
        return key
    }

    static func discoverClientKey(http: SessionHTTP) async throws -> String {
        guard let page = URL(string: "https://aistudio.google.com/") else {
            throw ConnectorError.message("Could not build Google AI Studio URL to resolve its web client key.")
        }
        let (htmlData, pageResponse) = try await http.request(url: page, headers: ["Accept": "text/html,application/xhtml+xml"])
        guard pageResponse.statusCode == 200,
              let html = String(data: htmlData, encoding: .utf8) else {
            throw ConnectorError.message("Could not load Google AI Studio (HTTP \(pageResponse.statusCode)) to resolve its web client key. Sign in to AI Studio in your browser and reconnect.")
        }
        let key = try clientKey(in: html)
        GoogleWebClientKeys.saveAIStudio(key)
        return key
    }

    /// Google session cookies can remain present after the browser has rotated
    /// or expired them. Retry one unauthorized RPC with a fresh Brave snapshot,
    /// and rediscover the web client key once if Google rejects it.
    private static func requestRefreshingGoogleSession(
        http: SessionHTTP,
        url: URL,
        body: Data,
        cookies: [StoredCookie],
        apiKey: inout String
    ) async throws -> (Data, HTTPURLResponse) {
        var activeCookies = cookies
        var headers = rpcHeaders(cookies: activeCookies, apiKey: apiKey)
        var (data, response) = try await http.request(url: url, body: body, headers: headers)
        if response.statusCode == 400, let discovered = try? await discoverClientKey(http: http), discovered != apiKey {
            apiKey = discovered
            headers = rpcHeaders(cookies: activeCookies, apiKey: apiKey)
            (data, response) = try await http.request(url: url, body: body, headers: headers)
        }
        guard response.statusCode == 401 || response.statusCode == 403 else { return (data, response) }

        try? await http.reloadCookiesFromBrave(interactive: false)
        activeCookies = await http.cookies
        guard !activeCookies.isEmpty else { return (data, response) }
        headers = rpcHeaders(cookies: activeCookies, apiKey: apiKey)
        (data, response) = try await http.request(url: url, body: body, headers: headers)
        return (data, response)
    }

    private static func rpcHeaders(cookies: [StoredCookie], apiKey: String) -> [String:String] {
        var headers: [String: String] = [
            "Accept": "application/json",
            "Content-Type": "application/json+protobuf",
            "X-Origin": "https://aistudio.google.com",
            "X-Goog-Api-Key": apiKey,
            "X-Goog-AuthUser": "0",
            "X-User-Agent": "grpc-web-javascript/0.1"
        ]
        let auth = sapisidAuthorization(cookies: cookies)
        if !auth.isEmpty {
            headers["Authorization"] = auth
        }
        return headers
    }

    private static func projectNumber(in value: Any, matching projectID: String) -> String? {
        if let fields = value as? [Any] {
            let strings = fields.compactMap { $0 as? String }
            if !projectID.isEmpty && strings.contains(projectID),
               let resource = strings.first(where: { $0.range(of: #"^projects/[0-9]+$"#, options: .regularExpression) != nil }) {
                let number = String(resource.dropFirst("projects/".count))
                if !number.isEmpty { return number }
            }
            if projectID.isEmpty, let resource = strings.first(where: { $0.range(of: #"^projects/[0-9]+$"#, options: .regularExpression) != nil }) {
                let number = String(resource.dropFirst("projects/".count))
                if !number.isEmpty { return number }
            }
            for field in fields {
                if let number = projectNumber(in: field, matching: projectID) { return number }
            }
        } else if let object = value as? [String:Any] {
            for field in object.values {
                if let number = projectNumber(in: field, matching: projectID) { return number }
            }
        }
        return nil
    }

    private static func sapisidAuthorization(cookies: [StoredCookie]) -> String {
        let seconds = String(Int(Date().timeIntervalSince1970))
        let origin = "https://aistudio.google.com"
        let cookieMap = Dictionary(cookies.map { ($0.name, $0.value) }, uniquingKeysWith: { first, _ in first })
        guard let secret = cookieMap["SAPISID"] ?? cookieMap["__Secure-3PAPISID"] ?? cookieMap["__Secure-1PAPISID"], !secret.isEmpty else { return "" }
        let message = Data("\(seconds) \(secret) \(origin)".utf8)
        let digest = Insecure.SHA1.hash(data: message)
        let signature = digest.map { String(format: "%02x", $0) }.joined()
        return "SAPISIDHASH \(seconds)_\(signature)"
    }

    static func money(_ raw: Any) -> (currency: String, amount: Double)? {
        func parseIntegerField(_ field: Any) -> Double? {
            if field is NSNull { return 0 }
            if let value = field as? String {
                guard value.range(of: #"^-?[0-9]+$"#, options: .regularExpression) != nil,
                      let parsed = Double(value), parsed.isFinite, parsed.rounded() == parsed else { return nil }
                return parsed
            }
            if let value = field as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() {
                let parsed = value.doubleValue
                guard parsed.isFinite, parsed.rounded() == parsed else { return nil }
                return parsed
            }
            return nil
        }
        guard let fields = raw as? [Any], let currency = fields.first as? String, !currency.isEmpty else { return nil }
        let units: Double
        if fields.count > 1 {
            guard let parsedUnits = parseIntegerField(fields[1]) else { return nil }
            units = parsedUnits
        } else {
            units = 0
        }
        let nanosRaw: Double
        if fields.count > 2 {
            guard let parsedNanos = parseIntegerField(fields[2]) else { return nil }
            nanosRaw = parsedNanos
        } else {
            nanosRaw = 0
        }
        guard abs(nanosRaw) < 1_000_000_000,
              !(units > 0 && nanosRaw < 0), !(units < 0 && nanosRaw > 0) else { return nil }
        let amount = units + nanosRaw / 1_000_000_000
        guard amount.isFinite, amount >= 0 else { return nil }
        return (currency, amount)
    }
}

struct CerebrasProvider: BalanceProvider {
    let providerID = "cerebras"
    let http: SessionHTTP
    let account: String

    static let dashboardURL = "https://cloud.cerebras.ai/platform/"
    static let unavailableMessage = "Cerebras does not expose a credit balance or spend API. Check your balance in the Cerebras Cloud Console at cloud.cerebras.ai (Billing → Overview)."

    func fetchBalance() async throws -> Reading {
        throw ConnectorError.message(Self.unavailableMessage)
    }
}

struct RefuselessProvider: BalanceProvider {
    let providerID = "refuseless"
    let http: SessionHTTP
    let account: String

    static func hasValidSession(cookies: [StoredCookie]) -> Bool {
        return !cookies.isEmpty && cookies.contains(where: {
            $0.name == "abl_session" || $0.name.lowercased().contains("session") || $0.name.lowercased().contains("token") || $0.name.lowercased().contains("auth")
        })
    }

    /// Refuseless exposes money in three different units on its console pages:
    ///   1. Rendered dollars (`$24.91`) in `hm-balance-figure` / `console-balance`.
    ///   2. RSC payload integers (`"balance":24911322`, `"spentTotal":63743`)
    ///      which are micro-dollars (1e-6 USD), not dollars.
    ///   3. Cents in the billing ledger (`"amountCents":2000`, `"bonusCents":500`).
    /// Reading (2) as dollars produced absurd totals such as $24,947,613, so the
    /// rendered figures are preferred and micro-dollars are converted explicitly.
    static func parse(html: String) throws -> (remaining: Double, baseline: Double, account: String) {
        // 1. Available balance. The RSC payload is micro-dollars and exact; the
        // rendered figure is rounded to cents. Use the payload when both agree
        // within a cent, otherwise the units changed and the rendered value wins.
        let renderedBalance = Self.dollarAmount(html, pattern: #"class=["']hm-balance-figure["']>\s*\$?([0-9][0-9,]*(?:\.[0-9]+)?)"#)
            ?? Self.dollarAmount(html, pattern: #"(?s)class=["']console-balance["'].*?<strong>\s*\$?([0-9][0-9,]*(?:\.[0-9]+)?)"#)
        let payloadBalance = Self.integerValue(html, key: "balance").map { $0 / 1_000_000 }

        var balance = renderedBalance
        if let payloadBalance {
            if let renderedBalance {
                balance = abs(renderedBalance - payloadBalance) <= 0.01 ? payloadBalance : renderedBalance
            } else {
                balance = payloadBalance
            }
        }

        guard let finalBalance = balance else {
            throw ConnectorError.message("Could not parse Refuseless balance from console page.")
        }

        // Spend follows the same rule: micro-dollars in the payload, dollars rendered.
        let renderedSpent = Self.dollarAmount(html, pattern: #"<dt>\s*Spent\s*</dt>\s*<dd>\s*\$?([0-9][0-9,]*(?:\.[0-9]+)?)"#)
        let payloadSpent = Self.integerValue(html, key: "spentTotal").map { $0 / 1_000_000 }
        var spent = renderedSpent ?? 0
        if let payloadSpent {
            if let renderedSpent {
                spent = abs(renderedSpent - payloadSpent) <= 0.01 ? payloadSpent : renderedSpent
            } else {
                spent = payloadSpent
            }
        }

        // Top-ups: rendered dollars, or cents in the payload.
        var deposited = Self.dollarAmount(html, pattern: #"<dt>\s*Top-ups\s*</dt>\s*<dd>\s*\$?([0-9][0-9,]*(?:\.[0-9]+)?)"#) ?? 0
        if deposited == 0, let cents = Self.integerValue(html, key: "depositedCents") {
            deposited = cents / 100
        }

        // The billing ledger itemises every completed top-up plus its bonus.
        // The first entry is the most recent top-up.
        let (latestDeposit, latestDate, totalBefore, ledgerTotal) = Self.depositLedgerInfo(html)
        let spend = Self.dailySpend(html: html, since: latestDate)

        let baseline: Double
        if latestDeposit > 0 {
            // The cycle budget is the latest top-up plus whatever was left before it.
            // The daily spend history only covers ~30 days, so summing spend *before*
            // the top-up misses older days and overstates the carryover. When the
            // top-up falls inside the window, the carryover is exact instead:
            // balance + spend since the top-up - top-up. It stays static as tokens burn.
            let unspentBefore: Double
            if let windowStart = spend.windowStart, !latestDate.isEmpty, latestDate >= windowStart {
                unspentBefore = max(0, finalBalance + spend.since - latestDeposit)
            } else if spent > 0 {
                // Top-up predates the window: lifetime spend minus visible post-top-up spend.
                unspentBefore = max(0, totalBefore - max(0, spent - spend.since))
            } else {
                unspentBefore = max(0, totalBefore - spend.before)
            }
            let rawBaseline = latestDeposit + unspentBefore
            let rounded = (rawBaseline * 100).rounded() / 100.0
            baseline = min(ledgerTotal, max(latestDeposit, max(rounded, finalBalance)))
        } else if ledgerTotal > 0 {
            baseline = max(ledgerTotal, finalBalance)
        } else if finalBalance > 0 {
            // Total granted = what remains plus what has been consumed.
            baseline = max(finalBalance + spent, deposited)
        } else {
            baseline = 0
        }

        var emailAccount = ""
        if let match = html.range(of: #"["\\]+email["\\]+\s*:\s*["\\]+([^"\\]+@[^"\\]+)["\\]+"#, options: .regularExpression) {
            let substr = String(html[match])
            if let atIdx = substr.firstIndex(of: "@") {
                let prefix = substr[..<atIdx]
                let startIdx = prefix.lastIndex(where: { $0 == "\"" || $0 == "\\" || $0 == ":" || $0 == " " }) ?? prefix.startIndex
                let actualStart = substr.index(after: startIdx)
                let suffix = substr[atIdx...]
                let endIdx = suffix.firstIndex(where: { $0 == "\"" || $0 == "\\" || $0 == " " || $0 == "," }) ?? suffix.endIndex
                emailAccount = String(substr[actualStart..<endIdx])
            }
        }

        return (remaining: finalBalance, baseline: baseline, account: emailAccount)
    }

    /// Extracts a rendered dollar figure using capture group 1, so surrounding
    /// markup digits (`width="15"`, `viewBox="0 0 24 24"`) cannot be mistaken
    /// for the amount.
    private static func dollarAmount(_ html: String, pattern: String) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound else { return nil }
        let raw = ns.substring(with: match.range(at: 1)).replacingOccurrences(of: ",", with: "")
        guard let value = Double(raw), value.isFinite, value >= 0 else { return nil }
        return value
    }

    /// Reads an integer field from the RSC payload, tolerating the JSON escapes
    /// React Server Components emits (`\"balance\":24911322`).
    /// Reads `total` from the console's `periodTokens` object (30-day token count).
    private static func periodTokensTotal(_ html: String) -> Double? {
        let pattern = #"["\\]+periodTokens["\\]+\s*:\s*\{[^{}]*?["\\]+total["\\]+\s*:\s*([0-9]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound else { return nil }
        return Double(ns.substring(with: match.range(at: 1)))
    }

    private static func integerValue(_ html: String, key: String) -> Double? {
        let pattern = #"["\\]+"# + NSRegularExpression.escapedPattern(for: key) + #"["\\]+\s*:\s*([0-9]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound else { return nil }
        return Double(ns.substring(with: match.range(at: 1)))
    }

    /// Sums `amountCents` + `bonusCents` for completed entries in the billing
    /// deposit ledger. Returns the latest single top-up, its createdAt date, total before latest, and cumulative total.
    private static func depositLedgerInfo(_ html: String) -> (latest: Double, date: String, totalBefore: Double, total: Double) {
        guard let start = html.range(of: #"["\\]+deposits["\\]+\s*:\s*\["#, options: .regularExpression),
              let end = html.range(of: "]", range: start.upperBound..<html.endIndex) else { return (0, "", 0, 0) }
        let block = String(html[start.upperBound..<end.lowerBound])
        var total = 0.0
        struct DepositItem {
            let amount: Double
            let date: String
        }
        var items: [DepositItem] = []
        for chunk in block.components(separatedBy: "{") where !chunk.isEmpty {
            let lower = chunk.lowercased()
            if lower.contains("status"), !lower.contains("completed") { continue }
            let amount = Self.integerValue(chunk, key: "amountCents") ?? 0
            let bonus = Self.integerValue(chunk, key: "bonusCents") ?? 0
            let dep = (amount + bonus) / 100.0
            if dep > 0 {
                total += dep
                var dt = ""
                if let r = chunk.range(of: #"createdAt["\\]*\s*:\s*["\\]*(\d{4}-\d{2}-\d{2})"#, options: .regularExpression) {
                    let m = String(chunk[r])
                    let digits = m.components(separatedBy: "\"").last ?? ""
                    if let dtRange = digits.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) {
                        dt = String(digits[dtRange])
                    }
                }
                items.append(DepositItem(amount: dep, date: dt))
            }
        }
        guard !items.isEmpty else { return (0, "", 0, 0) }
        items.sort { $0.date > $1.date }
        let latest = items[0].amount
        let latestDate = items[0].date
        let totalBefore = items.dropFirst().reduce(0.0) { $0 + $1.amount }
        return (latest, latestDate, totalBefore, total)
    }

    /// Sums the console's daily micro-dollar spend history (about 30 days) into USD
    /// spent strictly before `date` (YYYY-MM-DD) and on/after it, plus the earliest day shown.
    private static func dailySpend(html: String, since date: String) -> (before: Double, since: Double, windowStart: String?) {
        let pattern = #"\{[^{}]*["\\]+at["\\]+\s*:\s*["\\]+(\d{4}-\d{2}-\d{2})["\\]+[^}]*["\\]+spend["\\]+\s*:\s*(\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return (0, 0, nil) }
        let ns = html as NSString
        var byDay: [String: Double] = [:]
        for m in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) where m.numberOfRanges >= 3 {
            // Billing and console pages may both carry the series; count each day once.
            byDay[ns.substring(with: m.range(at: 1))] = Double(ns.substring(with: m.range(at: 2))) ?? 0
        }
        var before = 0.0, after = 0.0
        for (day, micro) in byDay {
            if !date.isEmpty && day < date { before += micro } else { after += micro }
        }
        return (before / 1_000_000.0, after / 1_000_000.0, byDay.keys.min())
    }

    /// Extracts 30-day token pacing and runway metrics from the Refuseless console RSC payload.
    /// Returns tokens per day and remaining runway days, or nil if metrics cannot be calculated.
    static func extractPacing(html: String, remaining: Double) -> (tokensPerDay: Double, runwayDays: Int, runwayHours: Double?)? {
        // The console used to report `periodOutputTokens`; it now sends 0 there and carries the
        // counts in a `periodTokens: {total, input, cacheRead, output}` object instead.
        let legacyOutput = Self.integerValue(html, key: "periodOutputTokens") ?? 0
        let periodTotal = Self.periodTokensTotal(html) ?? 0
        let outputTokens = legacyOutput > 0 ? legacyOutput : periodTotal
        guard outputTokens > 0 else {
            return nil
        }

        var activeDays = 0
        var totalSpend: Double = 0

        let seriesPattern = #"["\\]+spend["\\]+\s*:\s*([0-9]+)"#
        if let regex = try? NSRegularExpression(pattern: seriesPattern) {
            let ns = html as NSString
            let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
            for match in matches where match.numberOfRanges > 1 {
                let valStr = ns.substring(with: match.range(at: 1))
                if let val = Double(valStr), val > 0 {
                    // Refuseless spend in RSC payload is in micro-dollars (1e-6 USD)
                    let spendUSD = val / 1_000_000.0
                    activeDays += 1
                    totalSpend += spendUSD
                }
            }
        }

        var dailySpend = activeDays > 0 ? (totalSpend / Double(activeDays)) : 0
        if dailySpend == 0, let periodSpend = Self.integerValue(html, key: "periodSpend"), periodSpend > 0 {
            let days = Self.integerValue(html, key: "days") ?? 30.0
            dailySpend = (periodSpend / 1_000_000.0) / max(1.0, days)
            if activeDays == 0 {
                activeDays = Int(days)
            }
        }

        let tokensPerDay = activeDays > 0 ? (outputTokens / Double(activeDays)) : outputTokens
        let runwayDays = dailySpend > 0 ? max(0, Int(floor(remaining / dailySpend))) : nil
        let runwayHours = dailySpend > 0 ? max(0, remaining / dailySpend * 24) : nil

        if let runway = runwayDays {
            return (tokensPerDay: tokensPerDay, runwayDays: runway, runwayHours: runwayHours)
        }
        return nil
    }

    func fetchBalance() async throws -> Reading {
        var cookies = await http.cookies
        if cookies.isEmpty {
            _ = try? await http.reloadCookiesFromBrave(interactive: false)
            cookies = await http.cookies
        }
        guard Self.hasValidSession(cookies: cookies) else {
            throw ConnectorError.message("No signed-in Refuseless session was found in Brave. Sign in there, then connect again.")
        }
        try? await http.persist()

        var latestParsed: (remaining: Double, baseline: Double, account: String)? = nil
        var pacing: (tokensPerDay: Double, runwayDays: Int, runwayHours: Double?)? = nil

        var billingHtml = ""
        var consoleHtml = ""

        // The billing page carries the deposit ledger (top-up + bonus), while the console
        // carries real-time spend records and 30-day token pacing. We fetch both and parse
        // their combined data so the cycle budget accurately reflects top-up + remaining.
        for path in ["https://refuseless.com/console/billing", "https://refuseless.com/console"] {
            guard let url = URL(string: path) else { continue }
            if let (data, response) = try? await http.request(url: url, headers: ["Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"]),
               response.statusCode == 200,
               let html = String(data: data, encoding: .utf8) {
                if path.contains("billing") { billingHtml = html }
                else { consoleHtml = html }
            }
        }

        let combinedHtml = (billingHtml + "\n" + consoleHtml).trimmingCharacters(in: .whitespacesAndNewlines)
        if !combinedHtml.isEmpty, let parsed = try? Self.parse(html: combinedHtml) {
            latestParsed = parsed
            pacing = Self.extractPacing(html: combinedHtml, remaining: parsed.remaining)
        }

        if latestParsed == nil {
            guard let url = URL(string: "https://refuseless.com/console") else {
                throw ConnectorError.message("Invalid Refuseless console URL.")
            }
            let (data, response) = try await http.request(url: url, headers: ["Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"])
            guard response.statusCode == 200 else {
                throw ConnectorError.message("Refuseless console returned HTTP \(response.statusCode). Please sign in again in Brave.")
            }
            guard let html = String(data: data, encoding: .utf8) else {
                throw ConnectorError.message("Refuseless returned invalid HTML encoding.")
            }
            latestParsed = try Self.parse(html: html)
            pacing = Self.extractPacing(html: html, remaining: latestParsed?.remaining ?? 0)
        }

        guard let parsed = latestParsed else {
            throw ConnectorError.message("Could not parse Refuseless balance from website.")
        }

        let resolvedAccount = (!account.isEmpty && !account.hasSuffix(" Account")) ? account : (!parsed.account.isEmpty ? parsed.account : "Refuseless Account")

        // Only send reference if we successfully fetched the billing ledger.
        // If billing failed and only console was parsed, do not send an unverified baseline.
        let hasLedger = billingHtml.contains("\"deposits\"") || billingHtml.contains("\\\"deposits\\\"")
        let verifiedRef: Double? = (hasLedger && parsed.baseline > 0) ? parsed.baseline : nil

        return Reading(
            provider: providerID,
            remaining: parsed.remaining,
            currency: "USD",
            account: resolvedAccount,
            url: "https://refuseless.com/console",
            expires: nil,
            reference: verifiedRef,
            tokensPerDay: pacing?.tokensPerDay,
            runwayDays: pacing?.runwayDays,
            runwayHours: pacing?.runwayHours
        )
    }
}

struct LutheosProvider: BalanceProvider {
    let providerID = "lutheos"
    let http: SessionHTTP
    let account: String

    static func hasValidSession(cookies: [StoredCookie]) -> Bool {
        return !cookies.isEmpty && cookies.contains(where: {
            let n = $0.name.lowercased()
            return n.contains("session") || n.contains("token") || n.contains("auth") || n.contains("lr_")
        })
    }

    static func parse(data: Data, url: String) throws -> (remaining: Double, baseline: Double, account: String) {
        if let json = try? JSONSerialization.jsonObject(with: data) {
            if let parsed = parse(json: json, url: url) {
                return parsed
            }
        }
        if let html = String(data: data, encoding: .utf8) {
            return try parse(html: html)
        }
        throw ConnectorError.message("Could not parse Lutheos balance from response.")
    }

    static func parse(json: Any, url: String = "") -> (remaining: Double, baseline: Double, account: String)? {
        guard let root = json as? [String: Any] else { return nil }

        var email = ""
        var remaining: Double? = nil
        var baseline: Double? = nil

        func findEmail(in obj: Any) {
            if let dict = obj as? [String: Any] {
                if let u = dict["user"] as? [String: Any], let e = u["email"] as? String, !e.isEmpty {
                    email = e
                    return
                }
                if let e = dict["email"] as? String, e.contains("@") {
                    email = e
                    return
                }
                for v in dict.values { findEmail(in: v) }
            } else if let arr = obj as? [Any] {
                for v in arr { findEmail(in: v) }
            }
        }

        func findBalance(in obj: Any) -> Double? {
            if let dict = obj as? [String: Any] {
                for k in ["accountCredit", "balance_usd", "credit_balance", "balance"] {
                    if let val = dict[k] {
                        if let d = val as? Double { return d }
                        if let i = val as? Int { return Double(i) }
                        if let s = val as? String, let d = Double(s) { return d }
                    }
                }
                if let wallet = dict["wallet"] as? [String: Any] {
                    if let b = wallet["balance_usd"] as? Double { return b }
                    if let b = wallet["balance"] as? Double { return b }
                    if let b = wallet["balance_usd"] as? Int { return Double(b) }
                }
                if let workspaces = dict["workspaces"] as? [[String: Any]], let first = workspaces.first {
                    if let b = first["balance"] as? Double { return b }
                    if let b = first["balance_usd"] as? Double { return b }
                    if let b = first["balance_usd"] as? Int { return Double(b) }
                }
                for v in dict.values {
                    if let b = findBalance(in: v) { return b }
                }
            } else if let arr = obj as? [Any] {
                for item in arr {
                    if let b = findBalance(in: item) { return b }
                }
            }
            return nil
        }

        func findBaseline(in obj: Any) -> Double? {
            if let dict = obj as? [String: Any] {
                for k in ["creditedTotal", "credited_total", "total_credited", "deposited_usd", "topup_total"] {
                    if let val = dict[k] {
                        if let d = val as? Double, d > 0 { return d }
                        if let i = val as? Int, i > 0 { return Double(i) }
                        if let s = val as? String, let d = Double(s), d > 0 { return d }
                    }
                }
                for v in dict.values {
                    if let b = findBaseline(in: v) { return b }
                }
            } else if let arr = obj as? [Any] {
                for item in arr {
                    if let b = findBaseline(in: item) { return b }
                }
            }
            return nil
        }

        // Strategy A: SvelteKit devalue node array dereferencing
        if let nodes = root["nodes"] as? [[String: Any]] {
            func deref(_ val: Any, in data: [Any]) -> Any {
                if let idx = val as? Int, idx >= 0 && idx < data.count {
                    return data[idx]
                }
                return val
            }

            for node in nodes {
                if let dataArr = node["data"] as? [Any], !dataArr.isEmpty {
                    let rootObj = dataArr[0]
                    if let dict = rootObj as? [String: Any] {
                        if let uRef = dict["user"], let uDict = deref(uRef, in: dataArr) as? [String: Any] {
                            if let eRef = uDict["email"], let e = deref(eRef, in: dataArr) as? String, e.contains("@") {
                                email = e
                            }
                        }
                        if let credRef = dict["accountCredit"] {
                            let credVal = deref(credRef, in: dataArr)
                            if let d = credVal as? Double { remaining = d }
                            else if let i = credVal as? Int { remaining = Double(i) }
                        }
                        if let wsRef = dict["workspaces"], let wsArr = deref(wsRef, in: dataArr) as? [Any] {
                            for wsItem in wsArr {
                                let wsObj = deref(wsItem, in: dataArr)
                                if let wsDict = wsObj as? [String: Any], let balRef = wsDict["balance"] {
                                    let balVal = deref(balRef, in: dataArr)
                                    if let d = balVal as? Double { remaining = d }
                                    else if let i = balVal as? Int { remaining = Double(i) }
                                }
                            }
                        }
                        if let balRef = dict["balance"] {
                            let balVal = deref(balRef, in: dataArr)
                            if let d = balVal as? Double { remaining = d }
                            else if let i = balVal as? Int { remaining = Double(i) }
                        }
                        if let credRef = dict["creditedTotal"] {
                            let credVal = deref(credRef, in: dataArr)
                            if let d = credVal as? Double, d > 0 { baseline = d }
                            else if let i = credVal as? Int, i > 0 { baseline = Double(i) }
                            else if let s = credVal as? String, let d = Double(s), d > 0 { baseline = d }
                        }
                    }
                } else if let dict = node["data"] as? [String: Any] {
                    findEmail(in: dict)
                    if let b = findBalance(in: dict) { remaining = b }
                    if let base = findBaseline(in: dict) { baseline = base }
                }
            }
        }

        // Strategy B: General object inspection
        if remaining == nil {
            findEmail(in: root)
            remaining = findBalance(in: root)
            baseline = findBaseline(in: root)
        }

        if let balance = remaining {
            let base = baseline ?? (url.contains("overview") ? 0.0 : PaymentReference.inferTier(for: balance))
            return (remaining: balance, baseline: base > 0 ? max(base, balance) : 0.0, account: email)
        }
        return nil
    }

    static func parse(html: String) throws -> (remaining: Double, baseline: Double, account: String) {
        let nsHtml = html as NSString
        let range = NSRange(location: 0, length: nsHtml.length)

        var balance: Double? = nil
        var baseline: Double? = nil

        // Pattern 1: <span class="sr ...">$8.98</span>
        let srRegex = try? NSRegularExpression(pattern: #"<span class="sr[^"]*">\s*\$?([0-9][0-9,]*(?:\.[0-9]+)?)\s*</span>"#)
        if let match = srRegex?.firstMatch(in: html, range: range), match.numberOfRanges > 1 {
            let rawStr = nsHtml.substring(with: match.range(at: 1)).replacingOccurrences(of: ",", with: "")
            if let val = Double(rawStr) { balance = val }
        }

        // Pattern 2: embedded SvelteKit serialized JSON accountCredit:8.98 or "balance":8.98
        if balance == nil {
            let jsonBalanceRegex = try? NSRegularExpression(pattern: #"(?:accountCredit|balance(?:_usd)?)"?\s*[:=]\s*([0-9]+(?:\.[0-9]+)?)"#)
            if let match = jsonBalanceRegex?.firstMatch(in: html, range: range), match.numberOfRanges > 1 {
                let rawStr = nsHtml.substring(with: match.range(at: 1))
                if let val = Double(rawStr) { balance = val }
            }
        }

        // Pattern 3: balance-figure in drawer or billing card
        if balance == nil {
            let balanceFigureRegex = try? NSRegularExpression(pattern: #"class=["'][^"']*balance-figure[^"']*["']>\s*\$?([0-9][0-9,]*(?:\.[0-9]+)?)"#)
            if let match = balanceFigureRegex?.firstMatch(in: html, range: range), match.numberOfRanges > 1 {
                let rawStr = nsHtml.substring(with: match.range(at: 1)).replacingOccurrences(of: ",", with: "")
                if let val = Double(rawStr) { balance = val }
            }
        }

        // Baseline Pattern 1: creditedTotal:9 or "creditedTotal":9
        let credRegex = try? NSRegularExpression(pattern: #"creditedTotal"?\s*[:=]\s*([0-9]+(?:\.[0-9]+)?)"#)
        if let match = credRegex?.firstMatch(in: html, range: range), match.numberOfRanges > 1 {
            let rawStr = nsHtml.substring(with: match.range(at: 1))
            if let val = Double(rawStr), val > 0 { baseline = val }
        }

        // Baseline Pattern 2: tone-credited amount
        if baseline == nil {
            let topupRegex = try? NSRegularExpression(pattern: #"tone-credited[^"']*">\s*\+\$([0-9][0-9,]*(?:\.[0-9]+)?)"#)
            if let match = topupRegex?.firstMatch(in: html, range: range), match.numberOfRanges > 1 {
                let rawStr = nsHtml.substring(with: match.range(at: 1)).replacingOccurrences(of: ",", with: "")
                if let val = Double(rawStr), val > 0 { baseline = val }
            }
        }

        if let bal = balance {
            let base = baseline ?? PaymentReference.inferTier(for: bal)
            return (remaining: bal, baseline: max(base, bal), account: extractEmail(from: html))
        }

        throw ConnectorError.message("Could not parse Lutheos balance from website.")
    }

    private static func extractEmail(from html: String) -> String {
        let regex = try? NSRegularExpression(pattern: #"[a-zA-Z0-9_.+-]+@[a-zA-Z0-9-]+\.[a-zA-Z0-9-.]+"#)
        let nsHtml = html as NSString
        if let matches = regex?.matches(in: html, range: NSRange(location: 0, length: nsHtml.length)) {
            for match in matches {
                let candidate = nsHtml.substring(with: match.range)
                if !candidate.hasPrefix("support@") && !candidate.hasPrefix("help@") && !candidate.hasPrefix("sales@") && !candidate.contains("example.com") {
                    return candidate
                }
            }
        }
        return ""
    }

    static func extractPacing(from data: Data) -> (tokensPerDay: Double, runwayDays: Int, runwayHours: Double?)? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let nodes = json["nodes"] as? [[String: Any]] else { return nil }

        func deref(_ val: Any, in dataArr: [Any]) -> Any {
            if let idx = val as? Int, idx >= 0 && idx < dataArr.count {
                return dataArr[idx]
            }
            return val
        }

        var runwayDays: Int? = nil
        var runwayHours: Double? = nil
        var tokensPerDay: Double? = nil

        for node in nodes {
            guard let dataArr = node["data"] as? [Any], !dataArr.isEmpty,
                  let rootObj = dataArr[0] as? [String: Any] else { continue }

            if let rRef = rootObj["runwayDays"] {
                let rVal = deref(rRef, in: dataArr)
                if let i = rVal as? Int, i >= 0 { runwayDays = i }
                else if let d = rVal as? Double, d >= 0 {
                    runwayDays = Int(d)
                    // Fractional days from the server give a sub-day reading.
                    if d != d.rounded() { runwayHours = d * 24 }
                }
            }

            if let bRef = rootObj["buckets"], let bArr = deref(bRef, in: dataArr) as? [Any] {
                var totalTokens = 0.0
                var activeDays = 0
                for item in bArr {
                    let bObj = deref(item, in: dataArr)
                    if let bDict = bObj as? [String: Any] {
                        let tokRef = bDict["tokens"] ?? 0
                        let tokVal = deref(tokRef, in: dataArr)
                        let tok = (tokVal as? Double) ?? (tokVal as? Int).map(Double.init) ?? 0
                        if tok > 0 {
                            totalTokens += tok
                            activeDays += 1
                        }
                    }
                }
                if activeDays > 0 {
                    tokensPerDay = totalTokens / Double(activeDays)
                }
            }

            if tokensPerDay == nil, let tRef = rootObj["tokens"] {
                let tVal = deref(tRef, in: dataArr)
                if let d = tVal as? Double, d > 0 { tokensPerDay = d }
                else if let i = tVal as? Int, i > 0 { tokensPerDay = Double(i) }
            }
        }

        if let t = tokensPerDay, let r = runwayDays {
            return (tokensPerDay: t, runwayDays: r, runwayHours: runwayHours)
        }
        return nil
    }

    func fetchBalance() async throws -> Reading {
        var latestParsed: (remaining: Double, baseline: Double, account: String)? = nil
        var pacing: (tokensPerDay: Double, runwayDays: Int, runwayHours: Double?)? = nil

        // Try Strategy 1: Billing SvelteKit data endpoint (source of truth for credited total and balance)
        if let billingURL = URL(string: "https://lutheos.com/billing/__data.json") {
            if let (billData, billResp) = try? await http.request(url: billingURL, headers: [
                "Accept": "application/json",
                "x-sveltekit-invalidated": "100"
            ]), billResp.statusCode == 200, !billData.isEmpty {
                if let json = try? JSONSerialization.jsonObject(with: billData) as? [String: Any],
                   let type = json["type"] as? String, type == "redirect" {
                    throw ConnectorError.message("Lutheos session expired. Reconnect in Settings.")
                }
                latestParsed = try? Self.parse(data: billData, url: billingURL.absoluteString)
            }
        }

        // Fetch Overview SvelteKit data endpoint for pacing & runway metrics (and fallback balance if billing failed)
        if let overviewURL = URL(string: "https://lutheos.com/overview/__data.json") {
            if let (data, response) = try? await http.request(url: overviewURL, headers: [
                "Accept": "application/json",
                "x-sveltekit-invalidated": "100"
            ]), response.statusCode == 200, !data.isEmpty {
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let type = json["type"] as? String, type == "redirect" {
                    if latestParsed == nil {
                        throw ConnectorError.message("Lutheos session expired. Reconnect in Settings.")
                    }
                } else {
                    if latestParsed == nil {
                        latestParsed = try? Self.parse(data: data, url: overviewURL.absoluteString)
                    }
                    pacing = Self.extractPacing(from: data)
                }
            }
        }

        // Try Strategy 3: Rendered Billing HTML
        if latestParsed == nil, let pageURL = URL(string: "https://lutheos.com/billing") {
            let (htmlData, htmlResp) = try await http.request(url: pageURL, headers: [
                "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
            ])
            guard htmlResp.statusCode == 200 else {
                if htmlResp.statusCode == 303 || htmlResp.statusCode == 401 {
                    throw ConnectorError.message("Lutheos session expired. Reconnect in Settings.")
                }
                throw ConnectorError.message("Lutheos returned HTTP \(htmlResp.statusCode).")
            }
            guard let html = String(data: htmlData, encoding: .utf8) else {
                throw ConnectorError.message("Lutheos returned invalid HTML encoding.")
            }
            latestParsed = try Self.parse(html: html)
        }

        guard let parsed = latestParsed else {
            throw ConnectorError.message("Could not parse Lutheos balance from website.")
        }

        try? await http.persist()
        let resolvedAccount = (!account.isEmpty && !account.hasSuffix(" Account")) ? account : (!parsed.account.isEmpty ? parsed.account : "Lutheos Account")

        return Reading(
            provider: providerID,
            remaining: parsed.remaining,
            currency: "USD",
            account: resolvedAccount,
            url: "https://lutheos.com/billing",
            expires: nil,
            reference: parsed.baseline > 0 ? parsed.baseline : nil,
            tokensPerDay: pacing?.tokensPerDay,
            runwayDays: pacing?.runwayDays,
            runwayHours: pacing?.runwayHours
        )
    }
}
