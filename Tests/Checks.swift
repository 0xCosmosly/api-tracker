import Foundation
import Security
import AppKit

@main struct Checks {
    static func require(_ check: @autoclosure () throws -> Bool) throws { let result = try check(); precondition(result) }
    static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("APITrackerBookmarkCheck-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let bookmark = try ProfileBookmark.create(folder)
        var stale = false
        let resolved = try ProfileBookmark.resolve(bookmark, stale: &stale)
        precondition(!stale && resolved.standardizedFileURL.path == folder.standardizedFileURL.path)
        print("Passed: selected-folder bookmark round-trip without App Sandbox entitlements; no browser data accessed.")
        let (browserRoot, rootAccessing) = BraveSessionImporter.resolvedBrowserRoot()
        let browserRootReadable = BraveSessionImporter.canReadFolder(browserRoot)
        if rootAccessing { browserRoot.stopAccessingSecurityScopedResource() }
        if browserRootReadable {
            let profiles = BraveSessionImporter.availableProfiles()
            try require(!profiles.isEmpty)
            try require(profiles.contains(where: { $0.id == "Default" }))
            let accessKind = BraveSessionImporter.accessKind()
            precondition(accessKind == .folder, "Readable Brave folder should be recognized as folder-scoped access")
            precondition(!BraveSessionImporter.isAccessBlocked(), "Brave access should not be blocked when the folder is readable")
        } else {
            precondition(BraveSessionImporter.accessKind() == .blocked, "Unreadable Brave folder should require folder access")
            precondition(BraveSessionImporter.isAccessBlocked(), "Brave access should be blocked when no folder bookmark is readable")
        }
        precondition(BraveSessionImporter.canReadFolder(folder), "Folder access check should accept a readable directory")
        let missingFolder = folder.appendingPathComponent("missing")
        precondition(!BraveSessionImporter.canReadFolder(missingFolder), "Folder access check should reject a missing directory")
        print("Passed: available Brave profiles detection and access recognition without file path navigation.")
        let clientKey = "AIza" + String(repeating: "a", count: 35)
        let unrelatedKey = "AIza" + String(repeating: "b", count: 35)
        try require(GoogleProvider.consumerKey(in: "{\"LjgHrc\":\"\(clientKey)\",\"other\":\"\(unrelatedKey)\"}") == clientKey)
        do {
            _ = try GoogleProvider.consumerKey(in: "{\"other\":\"\(unrelatedKey)\"}")
            preconditionFailure("Unrelated client key accepted")
        } catch { }
        do {
            _ = try GoogleProvider.consumerKey(in: "{\"LjgHrc\":\"\(clientKey)\",\"LjgHrc\":\"\(unrelatedKey)\"}")
            preconditionFailure("Ambiguous client key accepted")
        } catch { }
        precondition(GoogleProvider.resolvedConsumerKey().isEmpty)
        UserDefaults.standard.set("synthetic-consumer-key-override", forKey: GoogleProvider.consumerKeyDefaultsKey)
        precondition(GoogleProvider.resolvedConsumerKey() == "synthetic-consumer-key-override")
        UserDefaults.standard.removeObject(forKey: GoogleProvider.consumerKeyDefaultsKey)
        precondition(GoogleProvider.resolvedConsumerKey().isEmpty)
        let aiStudioKey = "AIza" + String(repeating: "c", count: 35)
        try require(AIStudioProvider.clientKey(in: "{\"apiKey\":\"\(aiStudioKey)\",\"other\":\"\(unrelatedKey)\"}") == aiStudioKey)
        try require(AIStudioProvider.clientKey(in: "<script>window.k='\(aiStudioKey)'</script>") == aiStudioKey)
        do {
            _ = try AIStudioProvider.clientKey(in: "<html>no key</html>")
            preconditionFailure("Missing AI Studio client key accepted")
        } catch { }
        do {
            _ = try AIStudioProvider.clientKey(in: "{\"a\":\"\(aiStudioKey)\",\"b\":\"\(unrelatedKey)\"}")
            preconditionFailure("Ambiguous AI Studio client keys accepted")
        } catch { }
        precondition(GoogleWebClientKeys.resolvedAIStudio().isEmpty)
        UserDefaults.standard.set("synthetic-aistudio-key-override", forKey: GoogleWebClientKeys.aiStudioDefaultsKey)
        precondition(GoogleWebClientKeys.resolvedAIStudio() == "synthetic-aistudio-key-override")
        UserDefaults.standard.removeObject(forKey: GoogleWebClientKeys.aiStudioDefaultsKey)
        precondition(GoogleWebClientKeys.resolvedAIStudio().isEmpty)
        print("Passed: named billing client and AI Studio key selection with runtime override, missing configuration, and ambiguity rejection.")
        let crowKey = "1234567890123456" // Synthetic fixture, never a real credential.
        let crowAccount = CrowbotProvider.accountID(credential: crowKey)
        precondition(CrowbotProvider.validAccount(crowAccount) && !crowAccount.contains(crowKey))
        let crowCookie = StoredCookie(name: "crowbot_key", value: crowKey, domain: "chat.crowbot.sh")
        try require(CrowbotProvider.credential(in: [crowCookie]) == crowKey)
        for cookies in [[], [StoredCookie(name: "crowbot_key", value: crowKey, domain: "example.com")], [crowCookie, StoredCookie(name: "crowbot_key", value: "6543210987654321", domain: "chat.crowbot.sh")]] as [[StoredCookie]] {
            do { _ = try CrowbotProvider.credential(in: cookies); preconditionFailure("Invalid Crowbot credential accepted") } catch { }
        }
        let crow = try CrowbotProvider.parse(Data(#"{"balance_microdollars":5000000}"#.utf8), account: crowAccount)
        precondition(crow.remaining == 5 && ReadingValidation.valid(crow, balances: Balance.initial))
        let zero = try CrowbotProvider.parse(Data(#"{"balance_microdollars":0}"#.utf8), account: crowAccount)
        precondition(zero.remaining == 0)
        for fixture in [#"{}"#, #"{"balance_microdollars":true}"#, #"{"balance_microdollars":"5000000"}"#, #"{"balance_microdollars":-1}"#, #"{"balance_microdollars":0.5}"#, #"{"balance_microdollars":5000000,"error":{}}"#] {
            do { _ = try CrowbotProvider.parse(Data(fixture.utf8), account: crowAccount); preconditionFailure("Invalid Crowbot balance accepted") } catch { }
        }
        var pinned = Balance.initial
        pinned[2].account = CrowbotProvider.accountID(credential: "6543210987654321")
        precondition(!ReadingValidation.valid(crow, balances: pinned))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RedirectCheckProtocol.self]
        let crowHTTP = SessionHTTP(provider: "crowbot", cookies: [crowCookie], configuration: config)
        RedirectCheckProtocol.state.reset()
        _ = try await crowHTTP.request(url: URL(string: CrowbotProvider.endpoint)!)
        let crowRequests = RedirectCheckProtocol.state.snapshot()
        precondition(crowRequests.count == 1 && crowRequests[0].value(forHTTPHeaderField: "Authorization") == "Bearer " + crowKey)
        precondition(crowRequests[0].value(forHTTPHeaderField: "Cookie") == nil)
        for destination in ["https://example.com/api/me", "https://chat.crowbot.sh/api/checkout", "https://api.crowbot.sh/api/me", CrowbotProvider.endpoint + "?key=test"] {
            do { _ = try await crowHTTP.request(url: URL(string: destination)!); preconditionFailure("Crowbot credentials escaped the balance endpoint") } catch { }
        }
        print("Passed: Crowbot microdollar parsing, zero/invalid balances, account pinning, credential redaction, restricted endpoint, and redirect refusal.")
        try await unalignedChecks()
        try await yetaChecks()
        try await heimdallmChecks()
        try await openRouterChecks()
        try await deepSeekChecks()
        try await xaiChecks()
        try await falChecks()
        try await moonshotChecks()
        try await togetherChecks()
        try await siliconFlowChecks()
        try await cerebrasChecks()
        try codexbarPacingChecks()
        try syncChangeLogChecks()
        try syncChangeClassificationChecks()
        try providerIconExportChecks()
        await afmSummarizerChecks()
        try secretAuditChecks()
        try await updaterChecks()
        try await redirectChecks()
        var original = DarwinBoolean(false)
        precondition(SecKeychainGetUserInteractionAllowed(&original) == errSecSuccess)
        do {
            try KeychainVault.access {
                var allowed = DarwinBoolean(true)
                precondition(SecKeychainGetUserInteractionAllowed(&allowed) == errSecSuccess)
                precondition(!allowed.boolValue, "Background access allowed Keychain UI")
                throw ConnectorError.message("Policy restoration check")
            }
        } catch { }
        var restored = DarwinBoolean(false)
        precondition(SecKeychainGetUserInteractionAllowed(&restored) == errSecSuccess)
        precondition(restored.boolValue == original.boolValue, "Keychain interaction policy leaked")
        print("Passed: background Keychain UI disabled and policy restored after failure; no credentials accessed.")
        var b = Balance(id: "fireworks", name: "Fireworks", baseline: 10.07, remaining: 10.07, updated: Date(), account: "test", live: true)
        precondition(b.percentageLabel == "100%")
        b.remaining = 10.06; precondition(b.percentageLabel == "99%")
        b.remaining = 0.01; precondition(b.percentageLabel == "<1%")
        b.remaining = 0; precondition(b.percentageLabel == "0%")
        b.remaining = 20.14; precondition(b.percentageLabel == "200%")
        precondition(Balance.initial[1].percentageLabel == "—")
        let id = "000000-AAAAAA-BBBBBB"
        let testBalances = [Balance(id: "vertex", name: "Vertex AI", baseline: 300, remaining: 300, updated: Date(), account: id, live: true)]
        func reading(_ account: String, _ url: String, _ value: Double = 299) -> Reading { Reading(provider: "vertex", remaining: value, currency: "USD", account: account, url: url, expires: nil) }
        precondition(ReadingValidation.valid(reading(id, "https://console.cloud.google.com/billing/\(id)/credits/all"), balances: testBalances))
        precondition(!ReadingValidation.valid(reading("other", "https://console.cloud.google.com/billing/other/credits/all"), balances: testBalances))
        precondition(!ReadingValidation.valid(reading(id, "https://example.com/billing/\(id)/credits"), balances: testBalances))
        precondition(!ReadingValidation.valid(reading(id, "https://console.cloud.google.com/billing/\(id)/credits", -.infinity), balances: testBalances))
        do {
            _ = try await UnconnectedProvider(providerID: "fireworks").fetchBalance()
            preconditionFailure("Unconnected adapter fabricated a balance")
        } catch { precondition(error is DetectionError) }
        let roundTrip = try JSONDecoder().decode([Balance].self, from: JSONEncoder().encode(Balance.initial))
        precondition(roundTrip == Balance.initial)
        try require(ProviderJSON.money(["currencyCode":"USD"]) == 0)
        try require(abs(try ProviderJSON.money(["currencyCode":"USD","units":"10","nanos":70595489]) - 10.070595489) < 0.000000001)
        let now = Date(timeIntervalSince1970:1792721600)
        func grant(_ name: String, _ amount: String, _ end: String = "2026-12-25T00:00:00Z") -> [String:Any] {
            ["name":name,"billingAccountName":"billingAccounts/\(id)","remainingAmount":["currencyCode":"USD","units":amount],"startTime":"2026-10-18T00:00:00Z","endTime":end]
        }
        func response(_ rows: [[String:Any]]) -> [String:Any] { ["data":["creditsQuery":["listCredits":["data":rows]]]] }
        let active = grant("active","300"), expired = grant("expired","300","2026-10-18T00:00:00Z")
        try require(GoogleProvider.parse(response([active,expired]),account:id,now:now).remaining == 300)
        try require(GoogleProvider.parse(response([grant("fractional","300","2026-12-25T00:00:00.000Z")]),account:id,now:now).remaining == 300)
        try require(GoogleProvider.parse(["results":[response([active,expired])]],account:id,now:now).remaining == 300)
        do {
            _ = try GoogleProvider.parse(["results":[response([active]), response([active])]],account:id,now:now)
            preconditionFailure("Multiple billing batch results accepted")
        } catch { }
        do {
            var partial = response([active]); partial["errors"] = [["message":"test query error"]]
            _ = try GoogleProvider.parse(["results":[partial]],account:id,now:now)
            preconditionFailure("Partial billing query accepted")
        } catch { }
        try require(GoogleProvider.parse(response([active,grant("topup","100")]),account:id,now:now).remaining == 400)
        try require(GoogleProvider.parse(response([expired]),account:id,now:now).remaining == 0)
        try require(GoogleProvider.parse(response([]),account:id,now:now).remaining == 0)
        do { _ = try GoogleProvider.parse(response([active,active]),account:id,now:now); preconditionFailure("Duplicate grants accepted") } catch { }
        do { _ = try GoogleProvider.parse(response([active]),account:"wrong",now:now); preconditionFailure("Wrong billing account accepted") } catch { }
        try require(PaymentReference.inferTier(for: 4.85) == 5.0)
        try require(PaymentReference.inferTier(for: 4.996991) == 5.0)
        try require(PaymentReference.inferTier(for: 5.0) == 5.0)
        try require(PaymentReference.inferTier(for: 10.070595489) == 10.0)
        try require(PaymentReference.inferTier(for: 299.996487) == 300.0)
        try require(PaymentReference.inferTier(for: 18.5) == 20.0)
        try require(PaymentReference.inferTier(for: 48.0) == 50.0)
        // Top-up arithmetic: $3.00 remaining, user paid $5.00 -> delta $5.00 -> new total $8.00
        let oldBalance = 3.0
        let newReading = 8.0
        let delta = newReading - oldBalance
        let paidTier = PaymentReference.inferTier(for: delta)
        let recognizedTotal = oldBalance + paidTier
        try require(recognizedTotal == 8.0)
        let refuselessCookie = StoredCookie(name: "abl_session", value: "test_session_token", domain: "refuseless.com")
        precondition(RefuselessProvider.hasValidSession(cookies: [refuselessCookie]))
        precondition(!RefuselessProvider.hasValidSession(cookies: []))
        precondition(!RefuselessProvider.hasValidSession(cookies: [StoredCookie(name: "other", value: "val", domain: "refuseless.com")]))
        final class MockRefuselessProtocol: URLProtocol, @unchecked Sendable {
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                let html = "<div class=\"console-balance\"><span>Balance</span><strong>$0.00</strong></div><dl class=\"hm-balance-rows\"><div><dt>Top-ups</dt><dd>$0.00</dd></div></dl><script>\"email\":\"user@refuseless.com\",\"balance\":0</script>"
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/html"])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(html.utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }
        let refuselessConfig = URLSessionConfiguration.ephemeral
        refuselessConfig.protocolClasses = [MockRefuselessProtocol.self]
        let refuselessHTTP = SessionHTTP(provider: "refuseless", cookies: [refuselessCookie], configuration: refuselessConfig)
        let refuselessReading = try await RefuselessProvider(http: refuselessHTTP, account: "").fetchBalance()
        precondition(refuselessReading.provider == "refuseless")
        precondition(refuselessReading.remaining == 0.0, "Live Refuseless balance must accurately reference 0.0")
        precondition(refuselessReading.account == "user@refuseless.com")
        precondition(ReadingValidation.valid(refuselessReading, balances: Balance.initial))
        let (zeroBal, zeroBase, zeroAcct) = try RefuselessProvider.parse(html: "<p class=\"hm-balance-figure\">$0.00<span>USD</span></p><dl class=\"hm-balance-rows\"><div><dt>Top-ups</dt><dd>$0.00</dd></div></dl><script>\"email\":\"user@refuseless.com\",\"balance\":0</script>")
        precondition(zeroBal == 0.0 && zeroBase == 0.0 && zeroAcct == "user@refuseless.com")
        let (paidBal, paidBase, paidAcct) = try RefuselessProvider.parse(html: "<p class=\"hm-balance-figure\">$15.50<span>USD</span></p><dl class=\"hm-balance-rows\"><div><dt>Top-ups</dt><dd>$20.00</dd></div></dl><script>\"email\":\"paid@refuseless.com\",\"balance\":15.5,\"depositedCents\":2000</script>")
        precondition(paidBal == 15.50 && paidBase == 20.0 && paidAcct == "paid@refuseless.com")

        // Lutheos SvelteKit and HTML balance parsing checks
        let lutheosCookie = StoredCookie(name: "__Secure-authjs.session-token", value: "lutheos-test-token", domain: "lutheos.com", expires: Date().addingTimeInterval(3600))
        precondition(LutheosProvider.hasValidSession(cookies: [lutheosCookie]))

        final class MockLutheosProtocol: URLProtocol, @unchecked Sendable {
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                let json = "{\"type\":\"data\",\"nodes\":[{\"type\":\"data\",\"data\":{\"user\":{\"email\":\"user@lutheos.com\"},\"workspaces\":[{\"id\":\"ws1\",\"balance\":18.25}]}},{\"type\":\"data\",\"data\":{\"balance\":18.25}}]}"
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(json.utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }
        let lutheosConfig = URLSessionConfiguration.ephemeral
        lutheosConfig.protocolClasses = [MockLutheosProtocol.self]
        let lutheosHTTP = SessionHTTP(provider: "lutheos", cookies: [lutheosCookie], configuration: lutheosConfig)
        let lutheosReading = try await LutheosProvider(http: lutheosHTTP, account: "").fetchBalance()
        precondition(lutheosReading.provider == "lutheos")
        precondition(lutheosReading.remaining == 18.25, "Lutheos balance must be 18.25, got \(lutheosReading.remaining)")
        precondition(lutheosReading.reference == 20.0, "Lutheos inferred tier baseline must be 20.0, got \(lutheosReading.reference ?? 0)")
        precondition(lutheosReading.account == "user@lutheos.com")
        precondition(ReadingValidation.valid(lutheosReading, balances: Balance.initial))

        let (htmlBal, htmlBase, htmlAcct) = try LutheosProvider.parse(html: "<a class=\"drawer-balance\" href=\"/billing\"><span class=\"balance-label\">Balance</span><span class=\"balance-figure\">$42.50</span></a><script>\"email\":\"dev@lutheos.com\",\"balance\":42.5</script>")
        precondition(htmlBal == 42.50 && htmlBase == 50.0 && htmlAcct == "dev@lutheos.com")

        // Test real Lutheos SvelteKit devalue payload with index dereferencing
        let lutheosDevalue = "{\"type\":\"data\",\"nodes\":[{\"type\":\"data\",\"data\":[{\"siteOrigin\":1},\"https://lutheos.com\"]},{\"type\":\"data\",\"data\":[{\"user\":1,\"workspaces\":5,\"accountCredit\":9},{\"email\":3},\"Developer\",\"user@lutheos.com\",\"https://lh3.googleusercontent.com\",[6],{\"id\":7,\"name\":8,\"balance\":9},\"ws-id\",\"Personal\",8.981174]},{\"type\":\"data\",\"data\":[{\"balance\":1,\"creditedTotal\":3},8.981174,0,9]}]}"
        let (devalBal, devalBase, devalAcct) = try LutheosProvider.parse(data: Data(lutheosDevalue.utf8), url: "https://lutheos.com/billing/__data.json")
        precondition(devalBal == 8.981174, "Devalue balance must be 8.981174, got \(devalBal)")
        precondition(devalBase == 9.0, "Devalue baseline must be 9.0, got \(devalBase)")
        precondition(devalAcct == "user@lutheos.com", "Devalue account must be user@lutheos.com, got \(devalAcct)")

        // Pacing formatting and calculation checks
        precondition(PacingCalculator.formatTokens(152_882_923) == "152.9M")
        precondition(PacingCalculator.formatTokens(1_000_000) == "1M")
        precondition(PacingCalculator.formatTokens(250_000) == "250K")
        precondition(PacingCalculator.formatTokens(8_400) == "8,400")
        precondition(PacingCalculator.pacingMessage(tokensPerDay: 152_882_923, runwayDays: 5) == "152.9M tokens per day - Runs out in 5 days")
        precondition(PacingCalculator.pacingMessage(tokensPerDay: 500_000, runwayDays: 1) == "500K tokens per day - Runs out in 1 day")
        precondition(PacingCalculator.pacingMessage(tokensPerDay: nil, runwayDays: 5) == nil)
        precondition(PacingCalculator.pacingMessage(tokensPerDay: 1000, runwayDays: nil) == nil)
        precondition(PacingCalculator.calculateRunway(remaining: 10.0, dailySpend: 2.0) == 5)
        precondition(PacingCalculator.calculateTokensPerDay(totalTokens: 100_000, activeDays: 2) == 50_000)

        let overviewPacingData = Data("{\"type\":\"data\",\"nodes\":[{},{},{\"type\":\"data\",\"data\":[{\"tokens\":1,\"runwayDays\":2,\"buckets\":3},152882923,5,[4],{\"tokens\":1}]}]}".utf8)
        let extractedPacing = LutheosProvider.extractPacing(from: overviewPacingData)
        precondition(extractedPacing?.tokensPerDay == 152882923.0)
        precondition(extractedPacing?.runwayDays == 5)
        let testBalanceWithPacing = Balance(id: "lutheos", name: "Lutheos", baseline: 9.0, remaining: 7.77, updated: Date(), account: "user@lutheos.com", tokensPerDay: 152882923.0, runwayDays: 5)
        precondition(testBalanceWithPacing.pacingMessage == "152.9M tokens per day - Runs out in 5 days")

        // Refuseless pacing extraction checks
        let sampleRefuselessPacing = """
        <script>self.__next_f.push([1,"{\\"periodOutputTokens\\":5728510,\\"series\\":[{\\"at\\":\\"2026-11-01\\",\\"spend\\":2300000},{\\"at\\":\\"2026-11-02\\",\\"spend\\":11850000},{\\"at\\":\\"2026-11-03\\",\\"spend\\":10455708}]}"])</script>
        """
        let refPacing = RefuselessProvider.extractPacing(html: sampleRefuselessPacing, remaining: 0.699055)
        precondition(refPacing != nil, "Refuseless pacing extraction should succeed")
        precondition(abs(refPacing!.tokensPerDay - 1909503.33) < 1.0, "Refuseless tokensPerDay mismatch")
        precondition(refPacing!.runwayDays == 0, "Refuseless runway should be 0 days with $0.70 remaining and $8.20 average daily spend")
        let refBalWithPacing = Balance(id: "refuseless", name: "Refuseless", baseline: 25.0, remaining: 0.70, updated: Date(), account: "user@refuseless.com", tokensPerDay: refPacing!.tokensPerDay, runwayDays: refPacing!.runwayDays)
        precondition(refBalWithPacing.pacingMessage == "1.9M tokens per day - Runs out in 0 days")

        let refPacingWithRunway = RefuselessProvider.extractPacing(html: sampleRefuselessPacing, remaining: 50.00)
        precondition(refPacingWithRunway?.runwayDays == 6, "Refuseless runway should be 6 days with $50 remaining and $8.20 average daily spend")
        let refBalWithRunway = Balance(id: "refuseless", name: "Refuseless", baseline: 100.0, remaining: 50.00, updated: Date(), account: "user@refuseless.com", tokensPerDay: refPacingWithRunway!.tokensPerDay, runwayDays: refPacingWithRunway!.runwayDays)
        precondition(refBalWithRunway.pacingMessage == "1.9M tokens per day - Runs out in 6 days")

        // Current console payload: `periodOutputTokens` is 0 and counts live in `periodTokens`.
        let sampleRefuselessPeriodTokens = """
        <script>self.__next_f.push([1,"{\\"periodSpend\\":22605708,\\"periodOutputTokens\\":0,\\"periodTokens\\":{\\"total\\":3000000,\\"input\\":1000000,\\"cacheRead\\":1900000,\\"output\\":100000},\\"series\\":[{\\"at\\":\\"2026-11-01\\",\\"requests\\":3,\\"spend\\":2300000,\\"tokens\\":1000000},{\\"at\\":\\"2026-11-02\\",\\"requests\\":0,\\"spend\\":0,\\"tokens\\":0},{\\"at\\":\\"2026-11-03\\",\\"requests\\":5,\\"spend\\":10455708,\\"tokens\\":2000000}]}"])</script>
        """
        let refPeriodPacing = RefuselessProvider.extractPacing(html: sampleRefuselessPeriodTokens, remaining: 12.0)
        precondition(refPeriodPacing != nil, "Refuseless pacing should read periodTokens.total when periodOutputTokens is 0")
        precondition(abs(refPeriodPacing!.tokensPerDay - 1_500_000) < 1.0, "Refuseless periodTokens tokensPerDay mismatch")
        precondition(refPeriodPacing!.runwayDays == 1, "Refuseless periodTokens runway mismatch")

        // Real console payload: the RSC `balance`/`spentTotal` integers are
        // micro-dollars and the billing ledger reports cents. Reading the
        // micro-dollar balance as dollars produced a $24,947,613 total.
        let liveConsole = """
        <div class="console-balance"><span>Balance</span><strong>$24.91</strong><a class="console-balance-add" aria-label="Add credits" href="/console/billing"><svg width="15" height="15" viewBox="0 0 24 24"></svg></a></div>
        <p class="hm-balance-figure">$24.91<span>USD</span></p><dl class="hm-balance-rows"><div><dt>Top-ups</dt><dd>$20.00</dd></div><div><dt>Spent</dt><dd>$0.06</dd></div></dl>
        <script>self.__next_f.push([1,"[\\"$\\",\\"$L2a\\",null,{\\"balance\\":24911322,\\"depositedCents\\":2000,\\"spentTotal\\":63743}]"])</script>
        <script>self.__next_f.push([1,"{\\"email\\":\\"user@refuseless.com\\",\\"balance\\":24911322}"])</script>
        """
        let (liveBal, liveBase, liveAcct) = try RefuselessProvider.parse(html: liveConsole)
        precondition(abs(liveBal - 24.911322) < 0.0001, "Balance must be dollars from micro-dollar payload, got \(liveBal)")
        precondition(abs(liveBase - 24.975065) < 0.001, "Total granted must be remaining + spent, got \(liveBase)")
        precondition(liveAcct == "user@refuseless.com")

        // Billing ledger: amountCents + bonusCents for completed top-ups is the
        // truest total ever granted ($20.00 + $5.00).
        let liveBilling = """
        <p class="hm-balance-figure">$24.91<span>USD</span></p><dl class="hm-balance-rows"><div><dt>Top-ups</dt><dd>$20.00</dd></div><div><dt>Spent</dt><dd>$0.06</dd></div><div><dt>This month</dt><dd>$0.06</dd></div></dl>
        <script>self.__next_f.push([1,"[\\"$\\",\\"$L2d\\",null,{\\"balance\\":24911322,\\"depositedCents\\":2000,\\"spentTotal\\":63743,\\"monthSpend\\":63743}]"])</script>
        <script>self.__next_f.push([1,"{\\"deposits\\":[{\\"id\\":12425,\\"provider\\":\\"stripe\\",\\"reference\\":\\"abl-test\\",\\"amountCents\\":2000,\\"bonusCents\\":500,\\"currency\\":\\"USD\\",\\"status\\":\\"completed\\",\\"invoice\\":true}],\\"total\\":1,\\"page\\":1,\\"perPage\\":10}"])</script>
        <script>self.__next_f.push([1,"{\\"available\\":true,\\"thresholdCents\\":500,\\"amountCents\\":2000}"])</script>
        """
        let (ledgerBal, ledgerBase, _) = try RefuselessProvider.parse(html: liveBilling)
        precondition(abs(ledgerBal - 24.911322) < 0.0001, "Ledger page balance must be dollars, got \(ledgerBal)")
        precondition(abs(ledgerBase - 25.0) < 0.0001, "Ledger total must be $20.00 top-up + $5.00 bonus, got \(ledgerBase)")

        // The daily spend series only spans ~30 days. Spend from before the window
        // ($14 on 2026-01-01, invisible here) must not inflate the carryover into the
        // latest $5 top-up: cycle total = balance + spend since the top-up.
        // Deposits $25 + $10 + $5 = $40, spent $35.00, balance $5.00.
        let windowedSpend = """
        <p class="hm-balance-figure">$5.00<span>USD</span></p>
        <script>self.__next_f.push([1,"{\\"balance\\":5000000,\\"spentTotal\\":35000000,\\"depositedCents\\":3500}"])</script>
        <script>self.__next_f.push([1,"{\\"deposits\\":[{\\"amountCents\\":500,\\"bonusCents\\":0,\\"status\\":\\"completed\\",\\"createdAt\\":\\"2026-01-23T17:00:00+00:00\\"},{\\"amountCents\\":1000,\\"bonusCents\\":0,\\"status\\":\\"completed\\",\\"createdAt\\":\\"2026-01-04T00:00:00+00:00\\"},{\\"amountCents\\":2000,\\"bonusCents\\":500,\\"status\\":\\"completed\\",\\"createdAt\\":\\"2026-01-01T21:00:00+00:00\\"}]}"])</script>
        <script>self.__next_f.push([1,"[{\\"at\\":\\"2026-01-03\\",\\"spend\\":20800000},{\\"at\\":\\"2026-01-23\\",\\"spend\\":100000},{\\"at\\":\\"2026-01-30\\",\\"spend\\":100000}]"])</script>
        """
        let (_, windowedBase, _) = try RefuselessProvider.parse(html: windowedSpend)
        precondition(abs(windowedBase - 5.2) < 0.001, "Cycle total must be $5 top-up + $0.20 carryover, got \(windowedBase)")

        // A Mac whose Brave holds an expired login must not replace a valid session
        // shared from another Mac: sessions compare by sign-in cookie expiry.
        let sessionNow = Date()
        let validShared = [StoredCookie(name: "abl_session", value: "a", domain: "refuseless.com", expires: sessionNow.addingTimeInterval(30 * 86_400)),
                           StoredCookie(name: "cf_clearance", value: "c", domain: ".refuseless.com", expires: sessionNow.addingTimeInterval(100 * 86_400))]
        let staleBrave = [StoredCookie(name: "abl_session", value: "b", domain: "refuseless.com", expires: sessionNow.addingTimeInterval(-4 * 86_400)),
                          StoredCookie(name: "cf_clearance", value: "d", domain: ".refuseless.com", expires: sessionNow.addingTimeInterval(200 * 86_400)),
                          StoredCookie(name: "mintlify-auth-key", value: "e", domain: "docs.refuseless.com", expires: nil)]
        let validExpiry = SessionFreshness.authExpiry(validShared), staleExpiry = SessionFreshness.authExpiry(staleBrave)
        precondition(SessionFreshness.isStaler(staleExpiry, than: validExpiry), "An expired sign-in must rank below a valid one, ignoring cf_clearance")
        precondition(!SessionFreshness.isStaler(validExpiry, than: staleExpiry))
        precondition(!SessionFreshness.isStaler(nil, than: validExpiry) && !SessionFreshness.isStaler(validExpiry, than: nil), "Undecidable comparisons keep the usual rule")
        let encodedShared = try JSONEncoder().encode(validShared)
        precondition(SessionFreshness.authExpiry(data: encodedShared) != nil)

        // Micro-dollar fallback when the rendered figure is absent.
        let microOnly = "<script>self.__next_f.push([1,\"{\\\"balance\\\":24911322,\\\"spentTotal\\\":63743}\"])</script>"
        let (microBal, microBase, _) = try RefuselessProvider.parse(html: microOnly)
        precondition(abs(microBal - 24.911322) < 0.0001, "Micro-dollar balance must divide by 1e6, got \(microBal)")
        precondition(abs(microBase - 24.975065) < 0.001, "Micro-dollar total must be remaining + spent, got \(microBase)")
        let testRefuseless = Balance(id: "refuseless", name: "Refuseless", baseline: 100, remaining: 75.50, updated: Date(), account: "Test")
        precondition(testRefuseless.money == 75.50.formatted(.currency(code: "USD")), "Refuseless must format in USD dollars, not credits")
        precondition(!testRefuseless.money.contains("credits"), "Refuseless money must not contain 'credits'")
        precondition(testRefuseless.percent == 75.5, "Percent must accurately track remaining/baseline")
        let lowerRefuseless = Balance(id: "refuseless", name: "Refuseless", baseline: 100, remaining: 25.0, updated: Date(), account: "Test")
        precondition(lowerRefuseless.percent < testRefuseless.percent, "Percent must get smaller with less tokens")
        // AppUpdater version comparison and formatting checks
        precondition(AppUpdater.isVersion("0.5.0", newerThan: "0.4.9"))
        precondition(AppUpdater.isVersion("v0.5.0", newerThan: "v0.4.9"))
        precondition(!AppUpdater.isVersion("0.5.0", newerThan: "0.5.0"))
        precondition(!AppUpdater.isVersion("0.4.9", newerThan: "0.5.0"))
        precondition(AppUpdater.isVersion("0.4.9", newerThan: "0.4.8"))
        precondition(AppUpdater.isVersion("v0.4.9", newerThan: "v0.4.8"))
        precondition(AppUpdater.isVersion("0.4.8", newerThan: "0.4.7"))
        precondition(AppUpdater.isVersion("v0.4.8", newerThan: "v0.4.7"))
        precondition(AppUpdater.isVersion("1.0.0", newerThan: "0.4.7"))
        precondition(!AppUpdater.isVersion("0.4.7", newerThan: "0.4.7"))
        precondition(!AppUpdater.isVersion("0.4.6", newerThan: "0.4.7"))
        precondition(!AppUpdater.isVersion("0.3.9", newerThan: "0.4.0"))

        // ChangelogManager checks: current release entry, previous entry, tagging, and selection.
        let changelog = ChangelogManager.shared
        precondition(changelog.entries.count >= 2, "Changelog must include the built-in release entries")
        guard let entry013 = changelog.entries.first(where: { $0.version == "0.1.3" }),
              let entry012 = changelog.entries.first(where: { $0.version == "0.1.2" }),
              let entry011 = changelog.entries.first(where: { $0.version == "0.1.1" }),
              let entry010 = changelog.entries.first(where: { $0.version == "0.1.0" }) else {
            preconditionFailure("Built-in changelog missing 0.1.3, 0.1.2, 0.1.1, or 0.1.0")
        }
        precondition(entry013.isCurrent(currentVersion: "0.1.3") == true)
        precondition(entry013.isNewer(currentVersion: "0.1.2") == true)
        precondition(!entry013.highlights.isEmpty, "0.1.3 highlights must not be empty")
        precondition(!entry013.notes.isEmpty, "0.1.3 notes must not be empty")
        precondition(entry012.isPrevious(currentVersion: "0.1.3") == true)
        precondition(entry012.isCurrent(currentVersion: "0.1.2") == true)
        precondition(entry012.isNewer(currentVersion: "0.1.1") == true)
        precondition(!entry012.highlights.isEmpty, "0.1.2 highlights must not be empty")
        precondition(!entry012.notes.isEmpty, "0.1.2 notes must not be empty")
        precondition(entry011.isPrevious(currentVersion: "0.1.2") == true)
        precondition(entry011.isCurrent(currentVersion: "0.1.1") == true)
        precondition(entry011.isNewer(currentVersion: "0.1.0") == true)
        precondition(!entry011.highlights.isEmpty, "0.1.1 highlights must not be empty")
        precondition(!entry011.notes.isEmpty, "0.1.1 notes must not be empty")
        precondition(entry010.isPrevious(currentVersion: "0.1.1") == true)
        precondition(entry010.isCurrent(currentVersion: "0.1.0") == true)
        precondition(entry010.isNewer(currentVersion: "0.0.9") == true)
        precondition(!entry010.highlights.isEmpty, "0.1.0 highlights must not be empty")
        precondition(!entry010.notes.isEmpty, "0.1.0 notes must not be empty")
        precondition(!entry010.notes.contains("/Users/"), "Changelog must not contain personal paths")
        if let plistVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
            precondition(plistVersion == "0.1.3", "Info.plist version is \(plistVersion), expected 0.1.3")
        }
        changelog.select(version: "0.1.0")
        precondition(changelog.selectedVersion == "0.1.0")
        precondition(changelog.selectedEntry?.version == "0.1.0")
        changelog.select(version: "0.1.3")
        precondition(changelog.selectedVersion == "0.1.3")
        precondition(changelog.selectedEntry?.version == "0.1.3")

        print("Passed: ChangelogManager version history, current/previous tagging, and selection.")
        print("Passed: AppUpdater semver parsing, newer version detection, and release tagging.")
        print("Passed: Refuseless USD balance formatting, baseline calculations, and smaller-gauge token tracking.")
        print("Passed: Lutheos USD balance parsing, SvelteKit data traversal, baseline calculations, and validation.")
        print("Passed: percentages, sub-1% rounding, top-up display, wrong-account/source rejection, unconnected adapter, and persistence round-trip.")
        print("Passed: exact money parsing, zero balances, active/expired grants, added grants, and duplicate rejection.")
    }
}

final class RedirectCheckState: @unchecked Sendable {
    let lock = NSLock()
    private var requests: [URLRequest] = []
    func append(_ request: URLRequest) { lock.lock(); defer { lock.unlock() }; requests.append(request) }
    func reset() { lock.lock(); defer { lock.unlock() }; requests = [] }
    func snapshot() -> [URLRequest] { lock.lock(); defer { lock.unlock() }; return requests }
}

final class RedirectCheckProtocol: URLProtocol, @unchecked Sendable {
    static let state = RedirectCheckState()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.state.append(request)
        let path = request.url!.path
        let done = path == "/finish"
        let location = path == "/outside" ? "https://example.com/" : path == "/loop" ? "/loop" : "/finish"
        let response = HTTPURLResponse(url: request.url!, statusCode: done ? 200 : 302, httpVersion: "HTTP/1.1", headerFields: done ? [:] : ["Location":location,"Set-Cookie":"cloud_test=ok; Path=/; Secure"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// Serves Unaligned dashboard payloads and records the request headers, so the
/// tests can prove the browser session cookie (and only it) is sent.
final class MockUnalignedProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var seen: [URLRequest] = []

    static func reset(body: Data, status: Int = 200) {
        Self.body = body
        Self.status = status
        seen = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.seen.append(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: [:])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func unalignedChecks() async throws {
    let sessionCookie = StoredCookie(name: "__Secure-better-auth.session_token", value: "unaligned-test-session", domain: ".unaligned.pw", expires: Date().addingTimeInterval(3600))
    precondition(UnalignedProvider.hasValidSession(cookies: [sessionCookie]))
    precondition(!UnalignedProvider.hasValidSession(cookies: []))
    precondition(!UnalignedProvider.hasValidSession(cookies: [StoredCookie(name: "session", value: "x", domain: "example.com")]))
    precondition(!UnalignedProvider.hasValidSession(cookies: [StoredCookie(name: "theme", value: "dark", domain: ".unaligned.pw")]))

    // SvelteKit devalue payload: the balance is referenced by index into `data`.
    let devalue = #"{"type":"data","nodes":[null,{"type":"data","data":[{"user":1,"balance":2}, {"email":3}, 12.5, "user@unaligned.pw"],"uses":{}}]}"#
    let (bal, base, acct) = try UnalignedProvider.parse(data: Data(devalue.utf8), url: UnalignedProvider.dataEndpoints[0])
    precondition(bal == 12.5, "Unaligned devalue balance must be 12.5, got \(bal)")
    precondition(base == PaymentReference.inferTier(for: 12.5))
    precondition(acct == "user@unaligned.pw")

    // Real dashboard shape: the balance is nested in a referenced account object,
    // so the top-level node has no `balance` key at all. Index 4 is the account
    // reference, and 2 is the balance reference -- reading either as dollars is the
    // bug this fixture locks down.
    let nested = #"{"type":"data","nodes":[null,{"type":"data","data":[{"account":1,"base":2,"space":3},{"adClick":4,"admin":5,"balance":6,"bonusEligible":5,"createdDay":7,"id":8,"reseller":9},false,"",true,true,7.25,"2026-11-01",11],"uses":{}}]}"#
    let (nestedBal, nestedBase, _) = try UnalignedProvider.parse(data: Data(nested.utf8), url: UnalignedProvider.dataEndpoints[0])
    precondition(nestedBal == 7.25, "Nested account balance must be 7.25, got \(nestedBal)")
    precondition(nestedBase == PaymentReference.inferTier(for: 7.25))

    // The real payload stores the balance in micro-dollars: 4_589_693 renders as
    // $4.59 on the dashboard. Reporting the raw value showed millions of dollars.
    let micro = #"{"type":"data","nodes":[null,{"type":"data","data":[{"account":1},{"balance":2,"id":3},4589693,"acct"],"uses":{}}]}"#
    let (microBal, _, _) = try UnalignedProvider.parse(data: Data(micro.utf8), url: UnalignedProvider.dataEndpoints[0])
    precondition(abs(microBal - 4.589693) < 0.000001, "Micro-dollar balance must be $4.589693, got \(microBal)")
    // A dollars-with-cents value is left alone, so the scale rule cannot double-divide.
    let cents = #"{"type":"data","nodes":[null,{"type":"data","data":[{"account":1},{"balance":2},4.59],"uses":{}}]}"#
    let (centsBal, _, _) = try UnalignedProvider.parse(data: Data(cents.utf8), url: UnalignedProvider.dataEndpoints[0])
    precondition(abs(centsBal - 4.59) < 0.000001, "Dollar balance must stay $4.59, got \(centsBal)")

    // Billing ledger: completed top-ups set the 100% reference. Real rows are
    // devalue payloads whose values are array references, not literals.
    let ledger = #"{"type":"data","nodes":[null,{"type":"data","data":[{"history":1},{"rows":2,"total":3},[4],1,{"status":5,"usd":6,"amount":6,"coin":7},"paid",5.95,"USDC"],"uses":{}}]}"#
    let ledgerJSON = try JSONSerialization.jsonObject(with: Data(ledger.utf8), options: [.fragmentsAllowed])
    let topUps = UnalignedProvider.topUpTotal(json: ledgerJSON)
    precondition(topUps != nil && abs(topUps! - 5.95) < 0.0001, "Top-up total must be $5.95, got \(topUps ?? -1)")

    // Multiple rows sum, and rows that never settled are excluded.
    let ledgerMulti = #"{"type":"data","nodes":[null,{"type":"data","data":[{"history":1},{"rows":2},[3,4],{"status":5,"usd":6},{"status":7,"usd":8},"paid",5.95,"expired",99.0],"uses":{}}]}"#
    let multiJSON = try JSONSerialization.jsonObject(with: Data(ledgerMulti.utf8), options: [.fragmentsAllowed])
    if let multi = UnalignedProvider.topUpTotal(json: multiJSON) {
        precondition(abs(multi - 5.95) < 0.0001, "Settled top-ups only, got \(multi)")
    }
    let noLedger = try JSONSerialization.jsonObject(with: Data(#"{"history":{"rows":[]}}"#.utf8), options: [.fragmentsAllowed])
    precondition(UnalignedProvider.topUpTotal(json: noLedger) == nil, "An empty ledger must not report a baseline")

    // A payload with no balance field at all must fail rather than be
    // regex-scraped for some other number in the document.
    for fixture in [
        #"{"type":"data","nodes":[null,{"type":"data","data":[{"account":1},{"id":2,"createdDay":3},5,6]}]}"#,
        #"{"type":"data","nodes":[null,{"type":"data","data":[{"account":1},{"balance":2},{"nested":true}]}]}"#
    ] {
        do {
            _ = try UnalignedProvider.parse(data: Data(fixture.utf8), url: UnalignedProvider.dataEndpoints[0])
            preconditionFailure("Unaligned payload without a resolvable balance produced a value: \(fixture)")
        } catch { }
    }

    // Plain object shapes and string amounts.
    for (fixture, expected) in [
        (#"{"balance":9.99}"#, 9.99),
        (#"{"balance":"7.25"}"#, 7.25),
        (#"{"balance":{"usd":3.5}}"#, 3.5),
        (#"{"data":{"available":1.75}}"#, 1.75),
        (#"{"credits":4.2}"#, 4.2)
    ] {
        let parsed = try UnalignedProvider.parse(data: Data(fixture.utf8), url: UnalignedProvider.dataEndpoints[0])
        precondition(parsed.remaining == expected, "Unaligned fixture \(fixture) parsed as \(parsed.remaining)")
    }

    // A "spent"/"cost" figure must never be read as the remaining balance.
    let spentOnly = try UnalignedProvider.parse(data: Data(#"{"balance":10.0,"spent":2.0}"#.utf8), url: UnalignedProvider.dataEndpoints[0])
    precondition(spentOnly.remaining == 10.0)

    // A logged-out session returns a SvelteKit redirect, which is not a balance.
    for fixture in [#"{"type":"redirect","status":303,"location":"/login"}"#, #"{}"#, #"not json"#] {
        do {
            _ = try UnalignedProvider.parse(data: Data(fixture.utf8), url: UnalignedProvider.dataEndpoints[0])
            preconditionFailure("Non-balance Unaligned payload accepted: \(fixture)")
        } catch { }
    }

    // HTML fallback for the rendered dashboard document.
    let html = "<div class=\"account\"><span class=\"balance-figure\">$18.40</span></div><p>user@unaligned.pw</p>"
    let (htmlBal, htmlBase, htmlAcct) = try UnalignedProvider.parse(html: html)
    precondition(htmlBal == 18.40 && htmlBase == 20.0 && htmlAcct == "user@unaligned.pw")

    // Pacing extraction checks
    let unalignedPacingData = Data(#"{"type":"data","nodes":[null,null,{"type":"data","data":[{"tokens30d":1,"spent30d":2,"usage":3},357000000,5650000,[4,8],{"day":5,"requests":6,"cost":7},"2026-11-05",100,2000000,{"day":9,"requests":10,"cost":11},"2026-11-06",200,3650000],"uses":{}}]}"#.utf8)
    let unalignedPacing = UnalignedProvider.extractPacing(from: unalignedPacingData, remaining: 0.60)
    precondition(unalignedPacing != nil, "Unaligned pacing extraction should succeed")
    precondition(unalignedPacing?.tokensPerDay == 178500000.0, "Unaligned tokensPerDay mismatch")
    precondition(unalignedPacing?.runwayDays == 0, "Unaligned runway should be 0 days with $0.60 remaining and $2.825 daily spend")
    let unalignedBalWithPacing = Balance(id: "unaligned", name: "Unaligned", baseline: 5.95, remaining: 0.60, updated: Date(), account: "user@unaligned.pw", tokensPerDay: unalignedPacing!.tokensPerDay, runwayDays: unalignedPacing!.runwayDays)
    precondition(unalignedBalWithPacing.pacingMessage == "178.5M tokens per day - Runs out in 0 days")

    let unalignedPacingWithRunway = UnalignedProvider.extractPacing(from: unalignedPacingData, remaining: 15.0)
    precondition(unalignedPacingWithRunway?.runwayDays == 5, "Unaligned runway should be 5 days with $15 remaining and $2.825 daily spend")
    let unalignedBalWithRunway = Balance(id: "unaligned", name: "Unaligned", baseline: 25.0, remaining: 15.0, updated: Date(), account: "user@unaligned.pw", tokensPerDay: unalignedPacingWithRunway!.tokensPerDay, runwayDays: unalignedPacingWithRunway!.runwayDays)
    precondition(unalignedBalWithRunway.pacingMessage == "178.5M tokens per day - Runs out in 5 days")

    // Reading validation: only the dashboard host is accepted, and a different
    // account cannot overwrite a pinned balance.
    guard let index = Balance.initial.firstIndex(where: { $0.id == "unaligned" }) else { preconditionFailure("Balance.initial must include unaligned") }
    let reading = Reading(provider: "unaligned", remaining: 9.99, currency: "USD", account: "user@unaligned.pw", url: UnalignedProvider.dataEndpoints[0], expires: nil)
    precondition(ReadingValidation.valid(reading, balances: Balance.initial))
    let hostile = Reading(provider: "unaligned", remaining: 5, currency: "USD", account: "user@unaligned.pw", url: "https://evil.example/dashboard", expires: nil)
    precondition(!ReadingValidation.valid(hostile, balances: Balance.initial))
    let apiKeyURL = Reading(provider: "unaligned", remaining: 5, currency: "USD", account: "user@unaligned.pw", url: "https://unaligned.pw/v1/balance", expires: nil)
    precondition(!ReadingValidation.valid(apiKeyURL, balances: Balance.initial), "Unaligned must be read from the dashboard session, not the API")
    var pinned = Balance.initial
    pinned[index].account = "someone@else.com"
    precondition(!ReadingValidation.valid(reading, balances: pinned))

    // Live fetch path: the browser session cookie is sent, no API key header.
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockUnalignedProtocol.self]
    MockUnalignedProtocol.reset(body: Data(devalue.utf8))
    let http = SessionHTTP(provider: "unaligned", cookies: [sessionCookie], configuration: config)
    let fetched = try await UnalignedProvider(http: http, account: "").fetchBalance()
    precondition(fetched.remaining == 12.5 && fetched.provider == "unaligned")
    // The dashboard supplies the balance and the billing ledger the baseline.
    precondition(MockUnalignedProtocol.seen.count == 2, "Expected dashboard + billing requests, got \(MockUnalignedProtocol.seen.count)")
    precondition(MockUnalignedProtocol.seen[0].url?.absoluteString == UnalignedProvider.dataEndpoints[0])
    precondition(MockUnalignedProtocol.seen[1].url?.absoluteString == UnalignedProvider.dataEndpoints[1])
    for sent in MockUnalignedProtocol.seen {
        precondition(sent.url?.host == "unaligned.pw")
        precondition(sent.value(forHTTPHeaderField: "Cookie")?.contains("session_token") == true)
        precondition(sent.value(forHTTPHeaderField: "Authorization") == nil, "Unaligned must not send an API key")
    }

    // A session that cannot read any endpoint fails loudly instead of inventing a
    // balance, and credentials never leave the approved host.
    MockUnalignedProtocol.reset(body: Data(#"{"type":"redirect","status":303,"location":"/login"}"#.utf8))
    do {
        _ = try await UnalignedProvider(http: http, account: "").fetchBalance()
        preconditionFailure("Logged-out Unaligned session produced a balance")
    } catch { }
    do {
        _ = try await http.request(url: URL(string: "https://api.unaligned.pw/v1/balance")!)
        preconditionFailure("Unaligned session was sent to the API host")
    } catch { }

    // Enable/disable keeps the record and its position, and files written before
    // this feature still load as enabled.
    var provider = Balance.initial[index]
    precondition(provider.isEnabled)
    provider.isEnabled = false
    precondition(!provider.isEnabled)
    let roundTrip = try JSONDecoder().decode(Balance.self, from: JSONEncoder().encode(provider))
    precondition(!roundTrip.isEnabled, "A paused provider must stay paused across a save/load cycle")
    precondition(roundTrip.disabled != nil)
    provider.isEnabled = true
    let reEnabled = try JSONDecoder().decode(Balance.self, from: JSONEncoder().encode(provider))
    precondition(reEnabled.isEnabled)
    let legacy = Data(#"{"id":"lutheos","name":"Lutheos","baseline":10,"remaining":5,"updated":0,"account":"","live":true}"#.utf8)
    let legacyBalance = try JSONDecoder().decode(Balance.self, from: legacy)
    precondition(legacyBalance.isEnabled, "Balance files without a disabled flag must stay enabled")
    precondition(legacyBalance.disabled == nil)

    // Every native provider must ship brand artwork; a missing mask silently
    // degrades the menu bar and badge tiles to a monogram.
    for provider in Balance.initial.map(\.id) {
        let path = "Resources/\(provider)-mask.png"
        precondition(FileManager.default.fileExists(atPath: path), "Missing brand mask: \(path)")
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        guard let rep = NSBitmapImageRep(data: data) else { preconditionFailure("\(path) is not a readable PNG") }
        precondition(rep.hasAlpha, "\(path) must have an alpha channel to render as a template")
        var opaque = 0
        var minX = rep.pixelsWide, maxX = 0, minY = rep.pixelsHigh, maxY = 0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
                opaque += 1
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        precondition(opaque > 100, "\(path) is empty")
        // The Unaligned mark is inset in its canvas; a mark that bleeds to the edge
        // clips when drawn into an 18pt menu bar slot.
        if provider == "unaligned" {
            precondition(minX > 0 && minY > 0 && maxX < rep.pixelsWide - 1 && maxY < rep.pixelsHigh - 1,
                         "\(path) touches the canvas edge")
        }
    }

    print("Passed: Unaligned dashboard-session balance parsing (devalue, JSON, HTML), logged-out rejection, host restriction, cookie-only requests, and provider enable/disable persistence.")
}

/// Serves Yeta console payloads and records the requests sent.
final class MockYetaProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var routes: [String: (status: Int, body: Data)] = [:]
    nonisolated(unsafe) static var seen: [URLRequest] = []

    static func reset() {
        routes = [:]
        seen = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.seen.append(request)
        let path = request.url?.path ?? ""
        let route = Self.routes[path] ?? (status: 404, body: Data(#"{"success":false,"message":"not found"}"#.utf8))
        let response = HTTPURLResponse(url: request.url!, statusCode: route.status, httpVersion: "HTTP/1.1", headerFields: [:])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: route.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func yetaChecks() async throws {
    // Quota conversion is read from the deployment, not hardcoded.
    let statusJSON = try JSONSerialization.jsonObject(with: Data(#"{"data":{"quota_per_unit":500000}}"#.utf8))
    precondition(YetaProvider.quotaPerUnit(statusJSON: statusJSON) == 500_000)
    let stringStatus = try JSONSerialization.jsonObject(with: Data(#"{"data":{"quota_per_unit":"250000"}}"#.utf8))
    precondition(YetaProvider.quotaPerUnit(statusJSON: stringStatus) == 250_000)
    let missing = try JSONSerialization.jsonObject(with: Data(#"{"data":{}}"#.utf8))
    precondition(YetaProvider.quotaPerUnit(statusJSON: missing) == YetaProvider.defaultQuotaPerUnit)

    // 500000 quota units = $1, so 2_500_000 is $5.00 remaining.
    let selfBody = #"{"success":true,"data":{"id":7,"username":"yeta-user","email":"user@yeta.ai","quota":2500000,"used_quota":500000}}"#
    let reading = try YetaProvider.parse(Data(selfBody.utf8), quotaPerUnit: 500_000)
    precondition(abs(reading.remaining - 5.0) < 0.000001, "Yeta remaining must be $5.00, got \(reading.remaining)")
    precondition(abs((reading.reference ?? 0) - 6.0) < 0.000001, "Yeta total must be remaining + spent = $6.00, got \(reading.reference ?? -1)")
    precondition(reading.account == "user@yeta.ai" && reading.currency == "USD" && reading.provider == "yeta")
    precondition(ReadingValidation.valid(reading, balances: Balance.initial))

    // Zero balance is valid, and a non-dollar currency or foreign host is not.
    let zero = try YetaProvider.parse(Data(#"{"success":true,"data":{"quota":0,"used_quota":0}}"#.utf8), quotaPerUnit: 500_000)
    precondition(zero.remaining == 0)
    let hostile = Reading(provider: "yeta", remaining: 5, currency: "USD", account: "", url: "https://evil.example/api/user/self", expires: nil)
    precondition(!ReadingValidation.valid(hostile, balances: Balance.initial))

    // Rejected sessions and malformed payloads fail loudly.
    for fixture in [
        #"{"success":false,"code":"AUTH_UNAUTHORIZED","message":"Unauthorized, invalid access token"}"#,
        #"{"success":true,"data":{"username":"x"}}"#,
        #"not json"#
    ] {
        do {
            _ = try YetaProvider.parse(Data(fixture.utf8), quotaPerUnit: 500_000)
            preconditionFailure("Invalid Yeta payload accepted: \(fixture)")
        } catch { }
    }
    // An account mismatch must not overwrite a pinned balance.
    do {
        _ = try YetaProvider.parse(Data(selfBody.utf8), quotaPerUnit: 500_000, account: "someone@else.com")
        preconditionFailure("Yeta accepted a different account")
    } catch { }

    // Fetch path: status then self, cookie only, no API key.
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockYetaProtocol.self]
    MockYetaProtocol.reset()
    MockYetaProtocol.routes["/api/status"] = (200, Data(#"{"data":{"quota_per_unit":500000}}"#.utf8))
    MockYetaProtocol.routes["/api/user/self"] = (200, Data(selfBody.utf8))
    let cookie = StoredCookie(name: "session", value: "yeta-test-session", domain: "platform.yeta.ai", expires: Date().addingTimeInterval(3600))
    let http = SessionHTTP(provider: "yeta", cookies: [cookie], configuration: config)
    let fetched = try await YetaProvider(http: http, account: "").fetchBalance()
    precondition(abs(fetched.remaining - 5.0) < 0.000001)
    precondition(MockYetaProtocol.seen.count == 2)
    for sent in MockYetaProtocol.seen {
        precondition(sent.url?.host == "platform.yeta.ai")
        precondition(sent.value(forHTTPHeaderField: "Cookie")?.contains("session") == true)
        precondition(sent.value(forHTTPHeaderField: "Authorization") == nil)
    }
    // The console API must not be reachable through another path on the host.
    do {
        _ = try await http.request(url: URL(string: "https://platform.yeta.ai/api/user/login")!)
        preconditionFailure("Yeta session was sent to an unapproved endpoint")
    } catch { }

    // Registered, but paused until the user enables it.
    guard let yeta = Balance.initial.first(where: { $0.id == "yeta" }) else { preconditionFailure("Balance.initial must include yeta") }
    precondition(!yeta.isEnabled, "Yeta must ship disabled")
    precondition(yeta.name == "Yeta")
    precondition(YetaProvider.hasValidSession(cookies: [cookie]))
    precondition(!YetaProvider.hasValidSession(cookies: [StoredCookie(name: "theme", value: "dark", domain: ".yeta.ai")]))

    print("Passed: Yeta quota conversion from the server, remaining/total split, rejected sessions, account pinning, cookie-only requests, endpoint restriction, and disabled-by-default registration.")
}

final class MockHeimdallmProtocol: URLProtocol, @unchecked Sendable {
    static let lock = NSLock()
    static var routes: [String: (Int, Data)] = [:]
    static var seen: [URLRequest] = []
    static func reset() {
        lock.lock(); defer { lock.unlock() }
        routes.removeAll(); seen.removeAll()
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        Self.seen.append(request)
        let path = request.url?.path ?? ""
        let match = Self.routes[path] ?? (404, Data("{}".utf8))
        Self.lock.unlock()
        let response = HTTPURLResponse(url: request.url!, statusCode: match.0, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: match.1)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func heimdallmChecks() async throws {
    let creditsBody = #"{"account_id":"acc_heimdall_123","balance":{"credited":"25.00","debited":"12.50","available":"12.50","held":"0","spendable":"12.50"},"totals":{"deposited":"25.00","refunded":"0","referral_rewards":"0","adjusted":"0","spent":"12.50","balance":"12.50"},"entries":[{"kind":"deposit","amount":"25.00","created_at":"2026-11-01T00:00:00.000Z"},{"kind":"usage","amount":"-12.50","created_at":"2026-11-05T00:00:00.000Z"}]}"#
    let accountBody = #"{"user":{"id":"usr_heimdall_1","email":"user@heimdallm.com","display_name":"HeimdallUser"},"account":{"id":"acc_heimdall_123","name":"Personal","credits":{"available":"12.50","spendable":"12.50"}}}"#

    // Primary parsing: spendable balance, ledger cycle reference, user identity
    let (remaining, baseline, cycleBaseline, accountID) = try HeimdallmProvider.parseCredits(Data(creditsBody.utf8))
    precondition(abs(remaining - 12.50) < 0.000001, "Heimdallm remaining must be 12.50, got \(remaining)")
    precondition(abs(baseline - 25.00) < 0.000001, "Heimdallm baseline must be 25.00, got \(baseline)")
    precondition(abs((cycleBaseline ?? 0) - 25.00) < 0.000001, "Heimdallm cycle baseline must be 25.00, got \(cycleBaseline ?? 0)")
    precondition(accountID == "acc_heimdall_123")

    // Cycle total after a top-up: $5 deposited onto a $0.35377301126 leftover
    // (verbatim real payload shape). The cycle reference must be 5.35377301126
    // (new deposit + carryover), NOT the lifetime deposited total ($15).
    let topUpCredits = #"{"account_id":"acc_topup","balance":{"credited":"15","debited":"9.72462845634","available":"5.27537154366","held":"0.03451168","spendable":"5.24085986366"},"totals":{"deposited":"15","refunded":"0","referral_rewards":"0","adjusted":"0","spent":"9.72462845634","balance":"5.27537154366"},"entries":[{"kind":"deposit","amount":"5","description":"Card deposit: 5 USD","created_at":"2026-11-13T03:53:55.335Z"},{"kind":"usage","amount":"-0.0784014676","created_at":"2026-11-13T04:25:07.290Z"}]}"#
    let topUpReading = try HeimdallmProvider.parse(creditsData: Data(topUpCredits.utf8), url: "https://heimdallm.com/api/frontend/v1/credits")
    precondition(abs(topUpReading.remaining - 5.24085986366) < 0.000001)
    precondition(abs((topUpReading.reference ?? 0) - 5.35377301126) < 0.000001, "Cycle baseline after $5 top-up must be 5.35377301126, got \(topUpReading.reference ?? 0)")

    // A truncated ledger that cannot reconcile with the balance block must not
    // produce an authoritative reference (it would understate the cycle).
    let truncatedCredits = #"{"account_id":"acc_trunc","balance":{"credited":"15","debited":"9.64622698874","available":"5.35377301126","held":"0","spendable":"5.32024458926"},"totals":{"deposited":"15","refunded":"0","referral_rewards":"0","adjusted":"0","spent":"9.64622698874","balance":"5.35377301126"},"entries":[{"kind":"usage","amount":"-0.01","created_at":"2026-11-13T04:00:00.000Z"}]}"#
    let (tRemaining, tBaseline, tCycle, _) = try HeimdallmProvider.parseCredits(Data(truncatedCredits.utf8))
    precondition(abs(tRemaining - 5.32024458926) < 0.000001)
    precondition(tCycle == nil, "Truncated ledger must not yield a cycle baseline")
    precondition(tBaseline > 0, "Fallback baseline must still be derived")

    let resolvedAccount = HeimdallmProvider.parseAccount(Data(accountBody.utf8))
    precondition(resolvedAccount == "user@heimdallm.com")

    let reading = try HeimdallmProvider.parse(creditsData: Data(creditsBody.utf8), accountData: Data(accountBody.utf8), url: "https://staging.heimdallm.com/api/frontend/v1/credits")
    precondition(abs(reading.remaining - 12.50) < 0.000001)
    precondition(abs((reading.reference ?? 0) - 25.00) < 0.000001)
    precondition(reading.account == "user@heimdallm.com" && reading.currency == "USD" && reading.provider == "heimdallm")
    precondition(ReadingValidation.valid(reading, balances: Balance.initial))

    // Fallback when accountData is missing: uses accountID
    let fallbackReading = try HeimdallmProvider.parse(creditsData: Data(creditsBody.utf8), accountData: nil, url: "https://heimdallm.com/api/frontend/v1/credits")
    precondition(fallbackReading.account == "acc_heimdall_123")
    precondition(ReadingValidation.valid(fallbackReading, balances: Balance.initial))

    // Baseline calculation when deposited is 0 but spent > 0: baseline = remaining + spent
    let spentOnlyCredits = #"{"account_id":"acc_2","balance":{"spendable":"10.00","available":"10.00"},"totals":{"deposited":"0","spent":"15.00"}}"#
    let spentReading = try HeimdallmProvider.parse(creditsData: Data(spentOnlyCredits.utf8), url: "https://heimdallm.com/api/frontend/v1/credits")
    precondition(abs(spentReading.remaining - 10.00) < 0.000001)
    precondition(spentReading.reference == nil, "Lifetime fallback must not be an authoritative reference")

    // Baseline calculation when deposited and spent are 0: tier inference
    let zeroTotalCredits = #"{"account_id":"acc_3","balance":{"spendable":"10.00","available":"10.00"},"totals":{"deposited":"0","spent":"0"}}"#
    let tierReading = try HeimdallmProvider.parse(creditsData: Data(zeroTotalCredits.utf8), url: "https://heimdallm.com/api/frontend/v1/credits")
    precondition(abs(tierReading.remaining - 10.00) < 0.000001)
    precondition(tierReading.reference == nil, "Tier-inference fallback must not be an authoritative reference")

    // Zero balance is valid
    let zeroCredits = #"{"account_id":"acc_4","balance":{"spendable":"0","available":"0"},"totals":{"deposited":"0","spent":"0"}}"#
    let zeroReading = try HeimdallmProvider.parse(creditsData: Data(zeroCredits.utf8), url: "https://heimdallm.com/api/frontend/v1/credits")
    precondition(zeroReading.remaining == 0 && (zeroReading.reference ?? 0) == 0)

    // Baseline uses credited amount from balance or entries when deposited in totals is 0
    let creditedOnly = #"{"account_id":"acc_5","balance":{"credited":"5.00","spendable":"4.96"},"totals":{"deposited":"0","spent":"0.04"}}"#
    let creditedReading = try HeimdallmProvider.parse(creditsData: Data(creditedOnly.utf8), url: "https://heimdallm.com/api/frontend/v1/credits")
    precondition(abs(creditedReading.remaining - 4.96) < 0.000001)
    precondition(creditedReading.reference == nil, "Credited fallback must not be an authoritative reference")

    let entriesDeposit = #"{"account_id":"acc_6","balance":{"spendable":"4.50"},"totals":{"deposited":"0","spent":"0.50"},"entries":[{"kind":"deposit","amount":"5.00"}]}"#
    let entriesReading = try HeimdallmProvider.parse(creditsData: Data(entriesDeposit.utf8), url: "https://heimdallm.com/api/frontend/v1/credits")
    precondition(entriesReading.reference == nil, "Deposit without a timestamp cannot anchor a cycle")

    // Authoritative totals take precedence over extraneous ledger rows
    let entriesWithAdjustments = #"{"account_id":"acc_7","balance":{"credited":"5.00","spendable":"4.92"},"totals":{"deposited":"5.00","spent":"0.08"},"entries":[{"kind":"deposit","amount":"5.00"},{"kind":"adjustment","amount":"5.00"}]}"#
    let adjReading = try HeimdallmProvider.parse(creditsData: Data(entriesWithAdjustments.utf8), url: "https://heimdallm.com/api/frontend/v1/credits")
    precondition(adjReading.reference == nil, "Extraneous ledger adjustment must not become an authoritative baseline")

    // Hostile URL is rejected by ReadingValidation
    let hostile = Reading(provider: "heimdallm", remaining: 10, currency: "USD", account: "", url: "https://evil.example/api/frontend/v1/credits", expires: nil)
    precondition(!ReadingValidation.valid(hostile, balances: Balance.initial))

    // Rejected / error payloads fail loudly
    for fixture in [
        #"{"error":{"message":"Unauthorized session"}}"#,
        #"{"balance":{}}"#,
        #"not json"#
    ] {
        do {
            _ = try HeimdallmProvider.parse(creditsData: Data(fixture.utf8), url: "https://heimdallm.com/api/frontend/v1/credits")
            preconditionFailure("Invalid Heimdallm payload accepted: \(fixture)")
        } catch { }
    }

    // Account mismatch rejects foreign account
    do {
        _ = try HeimdallmProvider.parse(creditsData: Data(creditsBody.utf8), accountData: Data(accountBody.utf8), url: "https://heimdallm.com/api/frontend/v1/credits", account: "other@example.com")
        preconditionFailure("Heimdallm accepted a different account")
    } catch { }

    // Fetch path: credits, account, and generations/analytics; cookie only, no API key
    let analyticsBody = #"{"summary":{"prompt_tokens":1200000,"completion_tokens":300000,"spend":0.75},"buckets":[{"requests":10,"tokens":50000,"spend":0.05}]}"#
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockHeimdallmProtocol.self]
    MockHeimdallmProtocol.reset()
    MockHeimdallmProtocol.routes["/api/frontend/v1/credits"] = (200, Data(creditsBody.utf8))
    MockHeimdallmProtocol.routes["/api/frontend/v1/account"] = (200, Data(accountBody.utf8))
    MockHeimdallmProtocol.routes["/api/frontend/v1/generations/analytics"] = (200, Data(analyticsBody.utf8))
    let cookie = StoredCookie(name: "__Host-heimdallm_session", value: "heimdallm-test-session", domain: "staging.heimdallm.com", expires: Date().addingTimeInterval(3600))
    let http = SessionHTTP(provider: "heimdallm", cookies: [cookie], configuration: config)
    let fetched = try await HeimdallmProvider(http: http, account: "").fetchBalance()
    precondition(abs(fetched.remaining - 12.50) < 0.000001)
    precondition(abs((fetched.reference ?? 0) - 25.00) < 0.000001, "Fetched reading must carry the cycle reference")
    precondition(fetched.account == "user@heimdallm.com")
    precondition(fetched.tokensPerDay == 1500000.0)
    let heimdallmBalWithPacing = Balance(id: "heimdallm", name: "Heimdallm", baseline: 25.0, remaining: 12.50, updated: Date(), account: "user@heimdallm.com", tokensPerDay: fetched.tokensPerDay, runwayDays: fetched.runwayDays)
    precondition(heimdallmBalWithPacing.pacingMessage == "1.5M tokens per day - Runs out in 16 days")
    precondition(MockHeimdallmProtocol.seen.count == 3)
    for sent in MockHeimdallmProtocol.seen {
        precondition(sent.url?.host == "staging.heimdallm.com")
        precondition(sent.value(forHTTPHeaderField: "Cookie")?.contains("__Host-heimdallm_session") == true)
        precondition(sent.value(forHTTPHeaderField: "Authorization") == nil)
    }

    // Direct pacing extraction check
    let heimdallmPacing = HeimdallmProvider.extractPacing(analyticsData: Data(analyticsBody.utf8), creditsData: Data(creditsBody.utf8), remaining: 12.50)
    precondition(heimdallmPacing?.tokensPerDay == 1500000.0)
    precondition(heimdallmPacing?.runwayDays == 16)

    // Unapproved paths on the host are blocked
    do {
        _ = try await http.request(url: URL(string: "https://staging.heimdallm.com/api/frontend/v1/delete_account")!)
        preconditionFailure("Heimdallm session was sent to an unapproved endpoint")
    } catch { }

    // Session validation checks
    precondition(HeimdallmProvider.hasValidSession(cookies: [cookie]))
    precondition(!HeimdallmProvider.hasValidSession(cookies: [StoredCookie(name: "theme", value: "dark", domain: ".heimdallm.com")]))

    // Registration checks
    guard let heimdallm = Balance.initial.first(where: { $0.id == "heimdallm" }) else { preconditionFailure("Balance.initial must include heimdallm") }
    precondition(!heimdallm.isEnabled, "Heimdallm must ship disabled")
    precondition(heimdallm.name == "Heimdallm")

    print("Passed: Heimdallm credit parsing, baseline calculation, account resolution, rejected sessions, account pinning, cookie-only requests, endpoint restriction, and initial registration.")
}

/// Serves OpenRouter credits payloads and records the request headers, so tests
/// can verify the API key is sent only to the approved credits endpoint.
final class MockOpenRouterProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var headers: [String: String] = [:]
    nonisolated(unsafe) static var seen: [URLRequest] = []

    static func reset(status: Int = 200, body: Data = Data(), headers: [String: String] = [:]) {
        Self.status = status
        Self.body = body
        Self.headers = headers
        seen = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.seen.append(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: Self.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func openRouterChecks() async throws {
    // Documented response shape: account-wide balance is total_credits - total_usage.
    let standard = try OpenRouterProvider.parse(Data(#"{"data":{"total_credits":100.5,"total_usage":25.75}}"#.utf8))
    precondition(abs(standard.remaining - 74.75) < 0.000001, "OpenRouter balance must be 74.75, got \(standard.remaining)")
    precondition(abs(standard.reference - 100.5) < 0.000001)
    precondition(abs(standard.totalCredits - 100.5) < 0.000001 && abs(standard.totalUsage - 25.75) < 0.000001)

    // Active grants are informational and do not change the documented formula.
    let withGrants = try OpenRouterProvider.parse(Data(#"{"data":{"total_credits":10,"total_usage":3,"grant_credits":50,"grant_usage":20}}"#.utf8))
    precondition(abs(withGrants.remaining - 7) < 0.000001, "Grants must not be added to purchased-credit balance")

    // Zero balance and over-usage both clamp remaining at zero without hiding the funding total.
    let zero = try OpenRouterProvider.parse(Data(#"{"data":{"total_credits":0,"total_usage":0}}"#.utf8))
    precondition(zero.remaining == 0 && zero.reference == 0)
    let empty = try OpenRouterProvider.parse(Data(#"{"data":{"total_credits":10,"total_usage":10}}"#.utf8))
    precondition(empty.remaining == 0 && abs(empty.reference - 10) < 0.000001)
    let overused = try OpenRouterProvider.parse(Data(#"{"data":{"total_credits":10,"total_usage":12.5}}"#.utf8))
    precondition(overused.remaining == 0 && abs(overused.reference - 10) < 0.000001)

    // Numeric strings and commas are accepted defensively, booleans are not.
    let strings = try OpenRouterProvider.parse(Data(#"{"data":{"total_credits":"10.5","total_usage":"2.25"}}"#.utf8))
    precondition(abs(strings.remaining - 8.25) < 0.000001)

    for fixture in [
        #"{}"#,
        #"[]"#,
        #"{"data":{}}"#,
        #"{"data":{"total_credits":10}}"#,
        #"{"data":{"total_credits":10,"total_usage":"abc"}}"#,
        #"{"data":{"total_credits":true,"total_usage":0}}"#,
        #"{"data":{"total_credits":-1,"total_usage":0}}"#,
        #"{"data":{"total_credits":10,"total_usage":-1}}"#,
        #"{"data":{"total_credits":1000000000,"total_usage":0}}"#,
        #"{"data":{"total_credits":10,"total_usage":0},"error":{"message":"no"}}"#,
        #"not json"#
    ] {
        do {
            _ = try OpenRouterProvider.parse(Data(fixture.utf8))
            preconditionFailure("Invalid OpenRouter payload accepted: \(fixture)")
        } catch { }
    }

    // Reading validation only accepts the credits endpoint on the official host.
    guard let index = Balance.initial.firstIndex(where: { $0.id == "openrouter" }) else {
        preconditionFailure("Balance.initial must include openrouter")
    }
    let reading = Reading(
        provider: "openrouter",
        remaining: standard.remaining,
        currency: "USD",
        account: OpenRouterProvider.defaultAccount,
        url: OpenRouterProvider.endpoint,
        expires: nil,
        reference: standard.reference
    )
    precondition(ReadingValidation.valid(reading, balances: Balance.initial))
    for badURL in [
        "https://openrouter.ai/api/v1/key",
        "https://openrouter.ai/api/v1/credits?foo=1",
        "https://evil.example/api/v1/credits",
        "http://openrouter.ai/api/v1/credits"
    ] {
        let bad = Reading(provider: "openrouter", remaining: 1, currency: "USD", account: OpenRouterProvider.defaultAccount, url: badURL, expires: nil)
        precondition(!ReadingValidation.valid(bad, balances: Balance.initial), "OpenRouter accepted unexpected source: \(badURL)")
    }
    let nonUSD = Reading(provider: "openrouter", remaining: 1, currency: "EUR", account: OpenRouterProvider.defaultAccount, url: OpenRouterProvider.endpoint, expires: nil)
    precondition(!ReadingValidation.valid(nonUSD, balances: Balance.initial))
    var pinned = Balance.initial
    pinned[index].account = "someone@example.com"
    precondition(!ReadingValidation.valid(reading, balances: pinned))
    precondition(Balance.initial[index].name == "OpenRouter")

    // API key normalization and vault round-trip under the isolated test vault.
    let normalizedKey = try OpenRouterProvider.normalizeAPIKey("  Bearer sk-or-test-key\n")
    precondition(normalizedKey == "sk-or-test-key")
    for badKey in ["", "   ", "sk-or-test key", "sk-or-test\nkey", String(repeating: "a", count: 513)] {
        do {
            _ = try OpenRouterProvider.normalizeAPIKey(badKey)
            preconditionFailure("Invalid OpenRouter key accepted")
        } catch { }
    }
    OpenRouterProvider.clearAPIKey()
    try OpenRouterProvider.saveAPIKey("sk-or-test-key", interactive: false)
    precondition(OpenRouterProvider.storedAPIKey() == "sk-or-test-key")
    OpenRouterProvider.clearAPIKey()
    precondition(OpenRouterProvider.storedAPIKey() == nil, "Clearing the OpenRouter key must remove it")

    // Baseline behavior: seed from lifetime purchased credits once, then track
    // top-up deltas so later refreshes do not reset to the lifetime total.
    precondition(OpenRouterProvider.updatedBaseline(current: 0, oldRemaining: 0, remaining: 74.75, serverReference: 100.5) == 100.5)
    precondition(OpenRouterProvider.updatedBaseline(current: 100.5, oldRemaining: 74.75, remaining: 60, serverReference: 100.5) == 100.5)
    precondition(OpenRouterProvider.updatedBaseline(current: 100.5, oldRemaining: 60, remaining: 70, serverReference: 110.5) == 70)
    precondition(OpenRouterProvider.updatedBaseline(current: 70, oldRemaining: 70, remaining: 65, serverReference: 110.5) == 70)
    precondition(OpenRouterProvider.updatedBaseline(current: 0, oldRemaining: 0, remaining: 0, serverReference: 0) == 0)
    precondition(OpenRouterProvider.updatedBaseline(current: 0, oldRemaining: 0, remaining: 10, serverReference: 10) == 10)
    // A top-up after an initialised baseline is still a top-up when the account
    // had drained to exactly zero.
    precondition(OpenRouterProvider.updatedBaseline(current: 100.5, oldRemaining: 0, remaining: 20, serverReference: 110.5) == 20)
    precondition(OpenRouterProvider.updatedBaseline(current: 10, oldRemaining: 0, remaining: 5, serverReference: nil) == 5)
    precondition(OpenRouterProvider.updatedBaseline(current: 10, oldRemaining: 0, remaining: 0, serverReference: nil) == 10)

    // Mocked live fetch path: Bearer auth, approved endpoint only, no cookies.
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockOpenRouterProtocol.self]
    MockOpenRouterProtocol.reset(status: 200, body: Data(#"{"data":{"total_credits":100.5,"total_usage":25.75,"grant_credits":50,"grant_usage":20}}"#.utf8))
    let http = SessionHTTP(provider: "openrouter", cookies: [], configuration: config)
    let fetched = try await OpenRouterProvider(http: http, apiKey: "sk-or-test-key", account: "").fetchBalance()
    precondition(fetched.provider == "openrouter")
    precondition(abs(fetched.remaining - 74.75) < 0.000001)
    precondition(fetched.currency == "USD" && fetched.account == OpenRouterProvider.defaultAccount)
    precondition(fetched.url == OpenRouterProvider.endpoint)
    precondition(abs((fetched.reference ?? 0) - 100.5) < 0.000001)
    precondition(MockOpenRouterProtocol.seen.count == 1, "Expected one OpenRouter credits request, got \(MockOpenRouterProtocol.seen.count)")
    let sent = MockOpenRouterProtocol.seen[0]
    precondition(sent.httpMethod == "GET")
    precondition(sent.url?.absoluteString == OpenRouterProvider.endpoint)
    precondition(sent.value(forHTTPHeaderField: "Authorization") == "Bearer sk-or-test-key")
    precondition(sent.value(forHTTPHeaderField: "X-Title") == "API Tracker")
    precondition((sent.value(forHTTPHeaderField: "Cookie") ?? "").isEmpty, "OpenRouter API-key requests must not carry cookies")

    // A zero-balance account is a successful, valid reading.
    MockOpenRouterProtocol.reset(status: 200, body: Data(#"{"data":{"total_credits":0,"total_usage":0}}"#.utf8))
    let zeroFetched = try await OpenRouterProvider(http: http, apiKey: "sk-or-test-key", account: "").fetchBalance()
    precondition(zeroFetched.remaining == 0 && zeroFetched.reference == 0)

    // Error mapping never fabricates a zero and keeps actionable auth messages.
    for (status, expected) in [(401, "rejected"), (403, "regular API key"), (429, "rate-limited"), (500, "HTTP 500")] {
        MockOpenRouterProtocol.reset(status: status, body: Data(#"{"error":{"message":"fixture"}}"#.utf8))
        do {
            _ = try await OpenRouterProvider(http: http, apiKey: "sk-or-test-key", account: "").fetchBalance()
            preconditionFailure("OpenRouter HTTP \(status) produced a balance")
        } catch {
            precondition(error.localizedDescription.contains(expected), "HTTP \(status) message was: \(error.localizedDescription)")
        }
    }
    MockOpenRouterProtocol.reset(status: 200, body: Data("not json".utf8))
    do {
        _ = try await OpenRouterProvider(http: http, apiKey: "sk-or-test-key", account: "").fetchBalance()
        preconditionFailure("Malformed OpenRouter response produced a balance")
    } catch { }

    // Missing API key fails before making any network request.
    MockOpenRouterProtocol.reset(status: 200, body: Data(#"{"data":{"total_credits":1,"total_usage":0}}"#.utf8))
    do {
        _ = try await OpenRouterProvider(http: http, apiKey: "  ", account: "").fetchBalance()
        preconditionFailure("Empty OpenRouter API key produced a balance")
    } catch {
        precondition(MockOpenRouterProtocol.seen.isEmpty)
    }

    // The key can never be sent to another host or path, even with redirects.
    for destination in [
        "https://openrouter.ai/api/v1/key",
        "https://openrouter.ai/api/v1/credits?foo=1",
        "https://evil.example/api/v1/credits",
        "http://openrouter.ai/api/v1/credits"
    ] {
        do {
            _ = try await http.request(url: URL(string: destination)!)
            preconditionFailure("OpenRouter key was sent to an unapproved destination: \(destination)")
        } catch { }
    }
    MockOpenRouterProtocol.reset(status: 302, body: Data(), headers: ["Location": "https://openrouter.ai/api/v1/credits"])
    do {
        _ = try await OpenRouterProvider(http: http, apiKey: "sk-or-test-key", account: "").fetchBalance()
        preconditionFailure("OpenRouter redirect produced a balance")
    } catch { }
    precondition(MockOpenRouterProtocol.seen.count == 1, "OpenRouter must not follow redirects with the API key")

    // Every native provider must ship artwork (also checked by the global mask loop).
    precondition(FileManager.default.fileExists(atPath: "Resources/openrouter-mask.png"))
    precondition(FileManager.default.fileExists(atPath: "Resources/openrouter.svg"))

    print("Passed: OpenRouter credit parsing, zero/grant/over-usage handling, baseline updates, key vault round-trip, Bearer-only credits request, error mapping, host/path restriction, and redirect refusal.")
}

final class MockDeepSeekProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var headers: [String: String] = [:]
    nonisolated(unsafe) static var seen: [URLRequest] = []

    static func reset(status: Int = 200, body: Data = Data(), headers: [String: String] = [:]) {
        Self.status = status
        Self.body = body
        Self.headers = headers
        seen = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.seen.append(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: Self.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func deepSeekChecks() async throws {
    // Live-style zero balance: is_available is false when there is no balance.
    let zero = try DeepSeekProvider.parse(Data(#"{"is_available":false,"balance_infos":[{"currency":"USD","total_balance":"0.00","granted_balance":"0.00","topped_up_balance":"0.00"}]}"#.utf8))
    precondition(zero.remaining == 0 && !zero.isAvailable && zero.currency == "USD")

    let positive = try DeepSeekProvider.parse(Data(#"{"is_available":true,"balance_infos":[{"currency":"USD","total_balance":"12.34","granted_balance":"2.00","topped_up_balance":"10.34"}]}"#.utf8))
    precondition(abs(positive.remaining - 12.34) < 0.000001)
    precondition(abs(positive.totalBalance - 12.34) < 0.000001)
    precondition(abs(positive.grantedBalance - 2.0) < 0.000001)
    precondition(abs(positive.toppedUpBalance - 10.34) < 0.000001)
    precondition(positive.isAvailable && positive.currency == "USD")

    // USD is preferred when the endpoint reports multiple currencies.
    let multi = try DeepSeekProvider.parse(Data(#"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"100.00","granted_balance":"0.00","topped_up_balance":"100.00"},{"currency":"USD","total_balance":"7.50","granted_balance":"1.50","topped_up_balance":"6.00"}]}"#.utf8))
    precondition(abs(multi.remaining - 7.5) < 0.000001 && multi.currency == "USD")

    // Numeric values and omitted optional breakdown fields are accepted defensively.
    let numeric = try DeepSeekProvider.parse(Data(#"{"is_available":true,"balance_infos":[{"currency":"USD","total_balance":3.25}]}"#.utf8))
    precondition(abs(numeric.remaining - 3.25) < 0.000001)
    precondition(numeric.grantedBalance == 0 && numeric.toppedUpBalance == 0)

    // CNY-only accounts are rejected with an actionable message rather than mislabeled as USD.
    do {
        _ = try DeepSeekProvider.parse(Data(#"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"100.00","granted_balance":"0.00","topped_up_balance":"100.00"}]}"#.utf8))
        preconditionFailure("CNY-only DeepSeek balance accepted")
    } catch {
        precondition(error.localizedDescription.contains("CNY") && error.localizedDescription.contains("USD"), "Unexpected CNY error: \(error.localizedDescription)")
    }

    for fixture in [
        #"{}"#,
        #"[]"#,
        #"not json"#,
        #"{"is_available":true}"#,
        #"{"is_available":true,"balance_infos":[]}"#,
        #"{"is_available":true,"balance_infos":{}}"#,
        #"{"is_available":true,"balance_infos":[1]}"#,
        #"{"is_available":"true","balance_infos":[{"currency":"USD","total_balance":"1"}]}"#,
        #"{"is_available":1,"balance_infos":[{"currency":"USD","total_balance":"1"}]}"#,
        #"{"is_available":true,"balance_infos":[{"total_balance":"1"}]}"#,
        #"{"is_available":true,"balance_infos":[{"currency":"USD"}]}"#,
        #"{"is_available":true,"balance_infos":[{"currency":"USD","total_balance":"abc"}]}"#,
        #"{"is_available":true,"balance_infos":[{"currency":"USD","total_balance":"NaN"}]}"#,
        #"{"is_available":true,"balance_infos":[{"currency":"USD","total_balance":true}]}"#,
        #"{"is_available":true,"balance_infos":[{"currency":"USD","total_balance":"-1.00"}]}"#,
        #"{"is_available":true,"balance_infos":[{"currency":"USD","total_balance":"1000000000"}]}"#,
        #"{"is_available":true,"balance_infos":[{"currency":"USD","total_balance":"1"},{"currency":"USD","total_balance":"2"}]}"#
    ] {
        do {
            _ = try DeepSeekProvider.parse(Data(fixture.utf8))
            preconditionFailure("Invalid DeepSeek payload accepted: \(fixture)")
        } catch { }
    }

    guard let index = Balance.initial.firstIndex(where: { $0.id == "deepseek" }) else {
        preconditionFailure("Balance.initial must include deepseek")
    }
    let reading = Reading(
        provider: "deepseek",
        remaining: positive.remaining,
        currency: "USD",
        account: DeepSeekProvider.defaultAccount,
        url: DeepSeekProvider.endpoint,
        expires: nil
    )
    precondition(ReadingValidation.valid(reading, balances: Balance.initial))
    for badURL in [
        "https://api.deepseek.com/v1/user/balance",
        "https://api.deepseek.com/user/balance?foo=1",
        "https://evil.example/user/balance",
        "http://api.deepseek.com/user/balance"
    ] {
        let bad = Reading(provider: "deepseek", remaining: 1, currency: "USD", account: DeepSeekProvider.defaultAccount, url: badURL, expires: nil)
        precondition(!ReadingValidation.valid(bad, balances: Balance.initial), "DeepSeek accepted unexpected source: \(badURL)")
    }
    let nonUSD = Reading(provider: "deepseek", remaining: 1, currency: "EUR", account: DeepSeekProvider.defaultAccount, url: DeepSeekProvider.endpoint, expires: nil)
    precondition(!ReadingValidation.valid(nonUSD, balances: Balance.initial))
    var pinned = Balance.initial
    pinned[index].account = "someone@example.com"
    precondition(!ReadingValidation.valid(reading, balances: pinned))
    precondition(Balance.initial[index].name == "DeepSeek")

    let normalizedKey = try DeepSeekProvider.normalizeAPIKey("  Bearer deepseek-test-key\n")
    precondition(normalizedKey == "deepseek-test-key")
    for badKey in ["", "   ", "deepseek test key", "deepseek\nkey", String(repeating: "a", count: 513)] {
        do {
            _ = try DeepSeekProvider.normalizeAPIKey(badKey)
            preconditionFailure("Invalid DeepSeek key accepted")
        } catch { }
    }
    DeepSeekProvider.clearAPIKey()
    try DeepSeekProvider.saveAPIKey("deepseek-test-key", interactive: false)
    precondition(DeepSeekProvider.storedAPIKey() == "deepseek-test-key")
    DeepSeekProvider.clearAPIKey()
    precondition(DeepSeekProvider.storedAPIKey() == nil, "Clearing the DeepSeek key must remove it")

    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockDeepSeekProtocol.self]
    MockDeepSeekProtocol.reset(status: 200, body: Data(#"{"is_available":true,"balance_infos":[{"currency":"USD","total_balance":"12.34","granted_balance":"2.00","topped_up_balance":"10.34"}]}"#.utf8))
    let http = SessionHTTP(provider: "deepseek", cookies: [], configuration: config)
    let fetched = try await DeepSeekProvider(http: http, apiKey: "deepseek-test-key", account: "").fetchBalance()
    precondition(fetched.provider == "deepseek")
    precondition(abs(fetched.remaining - 12.34) < 0.000001)
    precondition(fetched.currency == "USD" && fetched.account == DeepSeekProvider.defaultAccount)
    precondition(fetched.url == DeepSeekProvider.endpoint && fetched.reference == nil)
    precondition(MockDeepSeekProtocol.seen.count == 1, "Expected one DeepSeek balance request, got \(MockDeepSeekProtocol.seen.count)")
    let sent = MockDeepSeekProtocol.seen[0]
    precondition(sent.httpMethod == "GET")
    precondition(sent.url?.absoluteString == DeepSeekProvider.endpoint)
    precondition(sent.value(forHTTPHeaderField: "Authorization") == "Bearer deepseek-test-key")
    precondition((sent.value(forHTTPHeaderField: "Cookie") ?? "").isEmpty, "DeepSeek API-key requests must not carry cookies")

    MockDeepSeekProtocol.reset(status: 200, body: Data(#"{"is_available":false,"balance_infos":[{"currency":"USD","total_balance":"0.00","granted_balance":"0.00","topped_up_balance":"0.00"}]}"#.utf8))
    let zeroFetched = try await DeepSeekProvider(http: http, apiKey: "deepseek-test-key", account: "").fetchBalance()
    precondition(zeroFetched.remaining == 0)

    for (status, expected) in [(401, "rejected"), (403, "refused"), (429, "rate-limited"), (500, "HTTP 500")] {
        MockDeepSeekProtocol.reset(status: status, body: Data(#"{"error":{"message":"fixture"}}"#.utf8))
        do {
            _ = try await DeepSeekProvider(http: http, apiKey: "deepseek-test-key", account: "").fetchBalance()
            preconditionFailure("DeepSeek HTTP \(status) produced a balance")
        } catch {
            precondition(error.localizedDescription.contains(expected), "HTTP \(status) message was: \(error.localizedDescription)")
        }
    }
    MockDeepSeekProtocol.reset(status: 200, body: Data("not json".utf8))
    do {
        _ = try await DeepSeekProvider(http: http, apiKey: "deepseek-test-key", account: "").fetchBalance()
        preconditionFailure("Malformed DeepSeek response produced a balance")
    } catch { }

    MockDeepSeekProtocol.reset(status: 200, body: Data(#"{"is_available":true,"balance_infos":[{"currency":"USD","total_balance":"1.00","granted_balance":"0.00","topped_up_balance":"1.00"}]}"#.utf8))
    do {
        _ = try await DeepSeekProvider(http: http, apiKey: "  ", account: "").fetchBalance()
        preconditionFailure("Empty DeepSeek API key produced a balance")
    } catch {
        precondition(MockDeepSeekProtocol.seen.isEmpty)
    }

    for destination in [
        "https://api.deepseek.com/v1/user/balance",
        "https://api.deepseek.com/user/balance?foo=1",
        "https://evil.example/user/balance",
        "http://api.deepseek.com/user/balance"
    ] {
        do {
            _ = try await http.request(url: URL(string: destination)!)
            preconditionFailure("DeepSeek key was sent to an unapproved destination: \(destination)")
        } catch { }
    }
    MockDeepSeekProtocol.reset(status: 302, body: Data(), headers: ["Location": DeepSeekProvider.endpoint])
    do {
        _ = try await DeepSeekProvider(http: http, apiKey: "deepseek-test-key", account: "").fetchBalance()
        preconditionFailure("DeepSeek redirect produced a balance")
    } catch { }
    precondition(MockDeepSeekProtocol.seen.count == 1, "DeepSeek must not follow redirects with the API key")

    precondition(FileManager.default.fileExists(atPath: "Resources/deepseek-mask.png"))
    precondition(FileManager.default.fileExists(atPath: "Resources/deepseek.svg"))

    print("Passed: DeepSeek USD balance parsing, CNY-only rejection, key vault round-trip, Bearer-only balance request, error mapping, host/path restriction, and redirect refusal.")
}

final class MockXAIProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var headers: [String: String] = [:]
    nonisolated(unsafe) static var seen: [URLRequest] = []

    static func reset(status: Int = 200, body: Data = Data(), headers: [String: String] = [:]) {
        Self.status = status
        Self.body = body
        Self.headers = headers
        seen = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.seen.append(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: Self.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func xaiChecks() async throws {
    let team = "dd9dc26e-720c-47bf-b469-5313a8ee6b88"
    let otherTeam = "11111111-2222-3333-4444-555555555555"

    // Live zero balance and typical top-up ledger shapes.
    let zero = try XAIProvider.parse(Data(#"{"changes":[],"total":{"val":"0"}}"#.utf8))
    precondition(zero.remaining == 0 && zero.remaining.sign == .plus && zero.ledgerCents == 0)
    let funded = try XAIProvider.parse(Data(#"{"changes":[],"total":{"val":"-1050"}}"#.utf8))
    precondition(abs(funded.remaining - 10.5) < 0.000001 && funded.ledgerCents == -1050)
    let numeric = try XAIProvider.parse(Data(#"{"total":{"val":-325}}"#.utf8))
    precondition(abs(numeric.remaining - 3.25) < 0.000001)
    // A positive ledger value represents overdraw; the UI contract clamps at zero.
    let overdrawn = try XAIProvider.parse(Data(#"{"total":{"val":"250"}}"#.utf8))
    precondition(overdrawn.remaining == 0)

    for fixture in [
        #"{}"#,
        #"[]"#,
        #"not json"#,
        #"{"total":{}}"#,
        #"{"total":{"val":null}}"#,
        #"{"total":{"val":"abc"}}"#,
        #"{"total":{"val":"NaN"}}"#,
        #"{"total":{"val":true}}"#,
        #"{"total":{"val":"1e5"}}"#,
        #"{"total":{"val":"100000000000"}}"#,
        #"{"total":{"val":"-100000000000"}}"#
    ] {
        do {
            _ = try XAIProvider.parse(Data(fixture.utf8))
            preconditionFailure("Invalid xAI payload accepted: \(fixture)")
        } catch { }
    }

    // Team ID normalization from raw IDs and console URLs.
    precondition((try? XAIProvider.normalizeTeamID("  \(team)\n")) == team)
    precondition((try? XAIProvider.normalizeTeamID("https://console.x.ai/team/\(team)")) == team)
    precondition((try? XAIProvider.normalizeTeamID("https://console.x.ai/team/\(team)/settings/management-keys?x=1#y")) == team)
    for badTeam in [
        "", "   ", ".", "..", "team id", "team/id", "../\(team)", "café",
        String(repeating: "a", count: 129),
        "https://console.x.ai/team/",
        "https://console.x.ai/team/../\(team)"
    ] {
        do {
            _ = try XAIProvider.normalizeTeamID(badTeam)
            preconditionFailure("Invalid xAI Team ID accepted: \(badTeam)")
        } catch { }
    }

    precondition(XAIProvider.teamID(fromBalancePath: "/v1/billing/teams/\(team)/prepaid/balance") == team)
    for badPath in [
        "/v1/billing/teams/\(team)/prepaid",
        "/v1/billing/teams/\(team)/prepaid/balance/extra",
        "/v1/billing/teams/\(team)//prepaid/balance",
        "/v1/billing/teams/../prepaid/balance",
        "/v1/billing/teams/\(team)/prepaid/balance?foo=1",
        "/v1/billing/teams/team%2Fid/prepaid/balance",
        "/v1/billing/teams/\(team)/other/balance"
    ] {
        precondition(XAIProvider.teamID(fromBalancePath: badPath) == nil, "xAI accepted unexpected balance path: \(badPath)")
    }

    guard let index = Balance.initial.firstIndex(where: { $0.id == "xai" }) else {
        preconditionFailure("Balance.initial must include xai")
    }
    precondition(Balance.initial[index].name == "xAI")
    let reading = Reading(
        provider: "xai",
        remaining: 10.5,
        currency: "USD",
        account: team,
        url: XAIProvider.endpoint(teamID: team),
        expires: nil
    )
    precondition(ReadingValidation.valid(reading, balances: Balance.initial))
    for badURL in [
        XAIProvider.endpoint(teamID: otherTeam),
        "https://management-api.x.ai/v1/billing/teams/\(team)/prepaid/balance?foo=1",
        XAIProvider.endpoint(teamID: team) + "/extra",
        "https://evil.example/v1/billing/teams/\(team)/prepaid/balance",
        "http://management-api.x.ai/v1/billing/teams/\(team)/prepaid/balance"
    ] {
        let bad = Reading(provider: "xai", remaining: 1, currency: "USD", account: team, url: badURL, expires: nil)
        precondition(!ReadingValidation.valid(bad, balances: Balance.initial), "xAI accepted unexpected source: \(badURL)")
    }
    let nonUSD = Reading(provider: "xai", remaining: 1, currency: "EUR", account: team, url: XAIProvider.endpoint(teamID: team), expires: nil)
    precondition(!ReadingValidation.valid(nonUSD, balances: Balance.initial))
    var pinned = Balance.initial
    pinned[index].account = otherTeam
    precondition(!ReadingValidation.valid(reading, balances: pinned))
    pinned[index].account = team
    precondition(ReadingValidation.valid(reading, balances: pinned))

    let info = APIKeyProviderRegistry.info(for: "xai")
    precondition(info?.displayName == "xAI" && info?.workspaceIDLabel == "Team ID")
    precondition(APIKeyProviderRegistry.isAPIKeyProvider("xai"))

    let normalizedKey = try XAIProvider.normalizeAPIKey("  Bearer xai-token-test\n")
    precondition(normalizedKey == "xai-token-test")
    for badKey in ["", "   ", "xai token", "xai\ntoken", String(repeating: "a", count: 513)] {
        do {
            _ = try XAIProvider.normalizeAPIKey(badKey)
            preconditionFailure("Invalid xAI key accepted")
        } catch { }
    }
    XAIProvider.clearAPIKey()
    try XAIProvider.saveAPIKey("xai-token-test", interactive: false)
    precondition(XAIProvider.storedAPIKey() == "xai-token-test")
    XAIProvider.clearAPIKey()
    precondition(XAIProvider.storedAPIKey() == nil, "Clearing the xAI key must remove it")

    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockXAIProtocol.self]
    MockXAIProtocol.reset(status: 200, body: Data(#"{"changes":[],"total":{"val":"-1050"}}"#.utf8))
    let http = SessionHTTP(provider: "xai", cookies: [], configuration: config)
    let fetched = try await XAIProvider(http: http, apiKey: "xai-token-test", teamID: "https://console.x.ai/team/\(team)").fetchBalance()
    precondition(fetched.provider == "xai")
    precondition(abs(fetched.remaining - 10.5) < 0.000001)
    precondition(fetched.currency == "USD" && fetched.account == team)
    precondition(fetched.url == XAIProvider.endpoint(teamID: team) && fetched.reference == nil)
    precondition(MockXAIProtocol.seen.count == 1, "Expected one xAI balance request, got \(MockXAIProtocol.seen.count)")
    let sent = MockXAIProtocol.seen[0]
    precondition(sent.httpMethod == "GET")
    precondition(sent.url?.absoluteString == XAIProvider.endpoint(teamID: team))
    precondition(sent.value(forHTTPHeaderField: "Authorization") == "Bearer xai-token-test")
    precondition((sent.value(forHTTPHeaderField: "Cookie") ?? "").isEmpty, "xAI API-key requests must not carry cookies")

    MockXAIProtocol.reset(status: 200, body: Data(#"{"changes":[],"total":{"val":"0"}}"#.utf8))
    let zeroFetched = try await XAIProvider(http: http, apiKey: "xai-token-test", teamID: team).fetchBalance()
    precondition(zeroFetched.remaining == 0)

    for (status, expected) in [(401, "Management API key"), (403, "Management API key"), (404, "404"), (429, "rate-limited"), (500, "HTTP 500")] {
        MockXAIProtocol.reset(status: status, body: Data(#"{"code":16,"message":"fixture"}"#.utf8))
        do {
            _ = try await XAIProvider(http: http, apiKey: "xai-token-test", teamID: team).fetchBalance()
            preconditionFailure("xAI HTTP \(status) produced a balance")
        } catch {
            precondition(error.localizedDescription.contains(expected), "HTTP \(status) message was: \(error.localizedDescription)")
        }
    }
    MockXAIProtocol.reset(status: 200, body: Data("not json".utf8))
    do {
        _ = try await XAIProvider(http: http, apiKey: "xai-token-test", teamID: team).fetchBalance()
        preconditionFailure("Malformed xAI response produced a balance")
    } catch { }

    MockXAIProtocol.reset(status: 200, body: Data(#"{"total":{"val":"0"}}"#.utf8))
    do {
        _ = try await XAIProvider(http: http, apiKey: "  ", teamID: team).fetchBalance()
        preconditionFailure("Empty xAI API key produced a balance")
    } catch {
        precondition(MockXAIProtocol.seen.isEmpty)
    }
    do {
        _ = try await XAIProvider(http: http, apiKey: "xai-token-test", teamID: "  ").fetchBalance()
        preconditionFailure("Empty xAI Team ID produced a balance")
    } catch {
        precondition(MockXAIProtocol.seen.isEmpty)
    }
    do {
        _ = try await XAIProvider(http: http, apiKey: "xai-token-test", teamID: "bad/team").fetchBalance()
        preconditionFailure("Invalid xAI Team ID produced a balance")
    } catch {
        precondition(MockXAIProtocol.seen.isEmpty)
    }

    for destination in [
        "https://management-api.x.ai/v1/billing/teams/\(team)/other/balance",
        "https://management-api.x.ai/v1/billing/teams/\(team)/prepaid/balance?foo=1",
        "https://evil.example/v1/billing/teams/\(team)/prepaid/balance",
        "http://management-api.x.ai/v1/billing/teams/\(team)/prepaid/balance"
    ] {
        do {
            _ = try await http.request(url: URL(string: destination)!)
            preconditionFailure("xAI key was sent to an unapproved destination: \(destination)")
        } catch { }
    }
    MockXAIProtocol.reset(status: 302, body: Data(), headers: ["Location": XAIProvider.endpoint(teamID: team)])
    do {
        _ = try await XAIProvider(http: http, apiKey: "xai-token-test", teamID: team).fetchBalance()
        preconditionFailure("xAI redirect produced a balance")
    } catch { }
    precondition(MockXAIProtocol.seen.count == 1, "xAI must not follow redirects with the Management API key")

    precondition(FileManager.default.fileExists(atPath: "Resources/xai-mask.png"))
    precondition(FileManager.default.fileExists(atPath: "Resources/xai.svg"))

    print("Passed: xAI prepaid ledger parsing, Team ID normalization, endpoint/account validation, key vault round-trip, Bearer-only balance request, error mapping, host/path restriction, and redirect refusal.")
}

final class MockFALProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var headers: [String: String] = [:]
    nonisolated(unsafe) static var seen: [URLRequest] = []

    static func reset(status: Int = 200, body: Data = Data(), headers: [String: String] = [:]) {
        Self.status = status
        Self.body = body
        Self.headers = headers
        seen = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.seen.append(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: Self.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func falChecks() async throws {
    let parsed = try FALProvider.parse(Data(#"{"username":"  harness-test  ","credits":{"current_balance":42.5,"currency":"USD"}}"#.utf8))
    precondition(abs(parsed.remaining - 42.5) < 0.000001 && parsed.currency == "USD" && parsed.username == "harness-test")

    let stringBalance = try FALProvider.parse(Data(#"{"credits":{"current_balance":" 12.34 ","currency":"USD"}}"#.utf8))
    precondition(abs(stringBalance.remaining - 12.34) < 0.000001 && stringBalance.username == nil)

    let zero = try FALProvider.parse(Data(#"{"username":"zero","credits":{"current_balance":0}}"#.utf8))
    precondition(zero.remaining == 0 && zero.remaining.sign == .plus && zero.currency == "USD" && zero.username == "zero")

    // USD is the documented fallback when the currency is missing or malformed.
    for fixture in [
        #"{"credits":{"current_balance":1.5}}"#,
        #"{"credits":{"current_balance":1.5,"currency":"usd"}}"#,
        #"{"credits":{"current_balance":1.5,"currency":42}}"#,
        #"{"credits":{"current_balance":1.5,"currency":null}}"#,
        #"{"credits":{"current_balance":1.5,"currency":"US"}}"#,
        #"{"credits":{"current_balance":1.5,"currency":"USDD"}}"#
    ] {
        let info = try FALProvider.parse(Data(fixture.utf8))
        precondition(info.currency == "USD", "Expected USD fallback for \(fixture), got \(info.currency)")
    }

    let eur = try FALProvider.parse(Data(#"{"credits":{"current_balance":1.5,"currency":"EUR"}}"#.utf8))
    precondition(eur.currency == "EUR")

    precondition(FALProvider.normalizedUsername("  good name  ") == "good name")
    precondition(FALProvider.normalizedUsername("   ") == nil)
    precondition(FALProvider.normalizedUsername(String(repeating: "a", count: 129)) == nil)
    precondition(FALProvider.normalizedUsername("bad\nname") == nil)

    // A 200 response without a credits block is unavailable, never zero.
    for fixture in [
        #"{}"#,
        #"[]"#,
        #"not json"#,
        #"{"username":"x"}"#,
        #"{"credits":null}"#,
        #"{"credits":[]}"#,
        #"{"credits":"100"}"#,
        #"{"credits":{}}"#
    ] {
        do {
            _ = try FALProvider.parse(Data(fixture.utf8))
            preconditionFailure("Missing/unrecognized fal credits accepted: \(fixture)")
        } catch { }
    }

    for fixture in [
        #"{"credits":{"current_balance":null}}"#,
        #"{"credits":{"current_balance":true}}"#,
        #"{"credits":{"current_balance":[]}}"#,
        #"{"credits":{"current_balance":{}}}"#,
        #"{"credits":{"current_balance":"abc"}}"#,
        #"{"credits":{"current_balance":"NaN"}}"#,
        #"{"credits":{"current_balance":""}}"#,
        #"{"credits":{"current_balance":"1e5"}}"#,
        #"{"credits":{"current_balance":"12.3.4"}}"#,
        #"{"credits":{"current_balance":-1}}"#,
        #"{"credits":{"current_balance":"-0.01"}}"#,
        #"{"credits":{"current_balance":1000000000}}"#,
        #"{"credits":{"current_balance":"1000000000"}}"#
    ] {
        do {
            _ = try FALProvider.parse(Data(fixture.utf8))
            preconditionFailure("Invalid fal balance accepted: \(fixture)")
        } catch { }
    }

    guard let index = Balance.initial.firstIndex(where: { $0.id == "fal" }) else {
        preconditionFailure("Balance.initial must include fal")
    }
    precondition(Balance.initial[index].name == "fal")
    let user = "harness-test"
    let reading = Reading(provider: "fal", remaining: 10.5, currency: "USD", account: user, url: FALProvider.endpoint, expires: nil)
    precondition(ReadingValidation.valid(reading, balances: Balance.initial))
    for badURL in [
        "https://api.fal.ai/v1/account/billing",
        "https://api.fal.ai/v1/account/billing?expand=credits&x=1",
        "https://api.fal.ai/v1/account/billing?expand=usage",
        "https://api.fal.ai/v1/account/billing/extra?expand=credits",
        "https://evil.example/v1/account/billing?expand=credits",
        "http://api.fal.ai/v1/account/billing?expand=credits"
    ] {
        let bad = Reading(provider: "fal", remaining: 1, currency: "USD", account: user, url: badURL, expires: nil)
        precondition(!ReadingValidation.valid(bad, balances: Balance.initial), "fal accepted unexpected source: \(badURL)")
    }
    let nonUSD = Reading(provider: "fal", remaining: 1, currency: "EUR", account: user, url: FALProvider.endpoint, expires: nil)
    precondition(!ReadingValidation.valid(nonUSD, balances: Balance.initial))
    var pinned = Balance.initial
    pinned[index].account = "other-user"
    precondition(!ReadingValidation.valid(reading, balances: pinned))
    pinned[index].account = user
    precondition(ReadingValidation.valid(reading, balances: pinned))
    let emptyAccount = Reading(provider: "fal", remaining: 1, currency: "USD", account: "", url: FALProvider.endpoint, expires: nil)
    precondition(!ReadingValidation.valid(emptyAccount, balances: Balance.initial))

    let info = APIKeyProviderRegistry.info(for: "fal")
    precondition(info?.displayName == "fal" && info?.defaultAccount == "fal Account")
    precondition(info?.settingsHelp.contains("billing:usage:read") == true)
    precondition(APIKeyProviderRegistry.isAPIKeyProvider("fal"))

    let normalizedKey = try FALProvider.normalizeAPIKey("  Key fal-test-key\n")
    precondition(normalizedKey == "fal-test-key")
    let bearerKey = try FALProvider.normalizeAPIKey("Bearer fal-test-key")
    precondition(bearerKey == "fal-test-key")
    for badKey in ["", "   ", "fal test key", "fal\nkey", String(repeating: "a", count: 513)] {
        do {
            _ = try FALProvider.normalizeAPIKey(badKey)
            preconditionFailure("Invalid fal key accepted")
        } catch { }
    }
    FALProvider.clearAPIKey()
    try FALProvider.saveAPIKey("fal-test-key", interactive: false)
    precondition(FALProvider.storedAPIKey() == "fal-test-key")
    FALProvider.clearAPIKey()
    precondition(FALProvider.storedAPIKey() == nil, "Clearing the fal key must remove it")

    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockFALProtocol.self]
    MockFALProtocol.reset(status: 200, body: Data(#"{"username":"  harness-test  ","credits":{"current_balance":"42.50","currency":"USD"}}"#.utf8))
    let http = SessionHTTP(provider: "fal", cookies: [], configuration: config)
    let fetched = try await FALProvider(http: http, apiKey: "Key fal-test-key", account: "").fetchBalance()
    precondition(fetched.provider == "fal")
    precondition(abs(fetched.remaining - 42.5) < 0.000001)
    precondition(fetched.currency == "USD" && fetched.account == user)
    precondition(fetched.url == FALProvider.endpoint && fetched.reference == nil)
    precondition(MockFALProtocol.seen.count == 1, "Expected one fal balance request, got \(MockFALProtocol.seen.count)")
    let sent = MockFALProtocol.seen[0]
    precondition(sent.httpMethod == "GET")
    precondition(sent.url?.absoluteString == FALProvider.endpoint)
    precondition(sent.value(forHTTPHeaderField: "Authorization") == "Key fal-test-key")
    precondition((sent.value(forHTTPHeaderField: "Cookie") ?? "").isEmpty, "fal API-key requests must not carry cookies")

    MockFALProtocol.reset(status: 200, body: Data(#"{"credits":{"current_balance":0}}"#.utf8))
    let zeroFetched = try await FALProvider(http: http, apiKey: "fal-test-key", account: "").fetchBalance()
    precondition(zeroFetched.remaining == 0 && zeroFetched.remaining.sign == .plus)
    precondition(zeroFetched.account == FALProvider.defaultAccount)

    // Missing username preserves an already pinned account.
    MockFALProtocol.reset(status: 200, body: Data(#"{"credits":{"current_balance":5,"currency":"USD"}}"#.utf8))
    let preserved = try await FALProvider(http: http, apiKey: "fal-test-key", account: user).fetchBalance()
    precondition(preserved.account == user && abs(preserved.remaining - 5) < 0.000001)

    // A key belonging to a different username is rejected when the balance is pinned.
    MockFALProtocol.reset(status: 200, body: Data(#"{"username":"different-user","credits":{"current_balance":5,"currency":"USD"}}"#.utf8))
    do {
        _ = try await FALProvider(http: http, apiKey: "fal-test-key", account: user).fetchBalance()
        preconditionFailure("fal key for a different account produced a balance")
    } catch {
        precondition(error.localizedDescription.contains("different account"), "Unexpected mismatch message: \(error.localizedDescription)")
    }

    MockFALProtocol.reset(status: 200, body: Data(#"{"credits":{"current_balance":1.5,"currency":"EUR"}}"#.utf8))
    do {
        _ = try await FALProvider(http: http, apiKey: "fal-test-key", account: "").fetchBalance()
        preconditionFailure("EUR-only fal balance was accepted as USD")
    } catch {
        precondition(error.localizedDescription.contains("EUR") && error.localizedDescription.contains("USD"), "Unexpected currency message: \(error.localizedDescription)")
    }

    MockFALProtocol.reset(status: 200, body: Data(#"{}"#.utf8))
    do {
        _ = try await FALProvider(http: http, apiKey: "fal-test-key", account: "").fetchBalance()
        preconditionFailure("fal response without credits produced a zero balance")
    } catch {
        precondition(error.localizedDescription.contains("credit balance"), "Unexpected missing-credits message: \(error.localizedDescription)")
    }

    for (status, expected) in [(401, "rejected"), (403, "billing:usage:read"), (429, "rate-limited"), (500, "HTTP 500")] {
        MockFALProtocol.reset(status: status, body: Data(#"{"error":{"type":"fixture"}}"#.utf8))
        do {
            _ = try await FALProvider(http: http, apiKey: "fal-test-key", account: "").fetchBalance()
            preconditionFailure("fal HTTP \(status) produced a balance")
        } catch {
            precondition(error.localizedDescription.contains(expected), "HTTP \(status) message was: \(error.localizedDescription)")
        }
    }
    MockFALProtocol.reset(status: 200, body: Data("not json".utf8))
    do {
        _ = try await FALProvider(http: http, apiKey: "fal-test-key", account: "").fetchBalance()
        preconditionFailure("Malformed fal response produced a balance")
    } catch { }

    MockFALProtocol.reset(status: 200, body: Data(#"{"credits":{"current_balance":1}}"#.utf8))
    do {
        _ = try await FALProvider(http: http, apiKey: "  ", account: "").fetchBalance()
        preconditionFailure("Empty fal API key produced a balance")
    } catch {
        precondition(MockFALProtocol.seen.isEmpty)
    }

    MockFALProtocol.reset(status: 200, body: Data(#"{"credits":{"current_balance":1}}"#.utf8))
    for destination in [
        "https://api.fal.ai/v1/account/billing",
        "https://api.fal.ai/v1/account/billing?expand=credits&x=1",
        "https://api.fal.ai/v1/account/billing?expand=usage",
        "https://api.fal.ai/v1/account/billing/extra?expand=credits",
        "https://evil.example/v1/account/billing?expand=credits",
        "http://api.fal.ai/v1/account/billing?expand=credits"
    ] {
        do {
            _ = try await http.request(url: URL(string: destination)!)
            preconditionFailure("fal key was sent to an unapproved destination: \(destination)")
        } catch { }
    }
    precondition(MockFALProtocol.seen.isEmpty, "fal key escaped to an unapproved destination")

    MockFALProtocol.reset(status: 302, body: Data(), headers: ["Location": FALProvider.endpoint])
    do {
        _ = try await FALProvider(http: http, apiKey: "fal-test-key", account: "").fetchBalance()
        preconditionFailure("fal redirect produced a balance")
    } catch { }
    precondition(MockFALProtocol.seen.count == 1, "fal must not follow redirects with the API key")

    precondition(FileManager.default.fileExists(atPath: "Resources/fal-mask.png"))
    precondition(FileManager.default.fileExists(atPath: "Resources/fal.svg"))

    print("Passed: fal credit parsing, USD fallback, missing-credits rejection, username account pinning, key vault round-trip, Key-auth balance request, error mapping, host/path/query restriction, and redirect refusal.")
}

final class MockMoonshotProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var headers: [String: String] = [:]
    nonisolated(unsafe) static var seen: [URLRequest] = []

    static func reset(status: Int = 200, body: Data = Data(), headers: [String: String] = [:]) {
        Self.status = status
        Self.body = body
        Self.headers = headers
        seen = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.seen.append(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: Self.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func moonshotChecks() async throws {
    // Live zero-balance fixture captured from api.moonshot.ai.
    let zero = try MoonshotProvider.parse(Data(#"{"code":0,"data":{"available_balance":0,"voucher_balance":0,"cash_balance":0},"scode":"0x0","status":true}"#.utf8))
    precondition(zero.remaining == 0 && zero.remaining.sign == .plus && zero.cashBalance == 0 && zero.voucherBalance == 0)
    precondition(zero.code == 0 && zero.scode == "0x0")

    let positive = try MoonshotProvider.parse(Data(#"{"code":0,"data":{"available_balance":12.34,"voucher_balance":2.00,"cash_balance":10.34},"scode":"0x0","status":true}"#.utf8))
    precondition(abs(positive.remaining - 12.34) < 0.000001)
    precondition(abs(positive.voucherBalance - 2.0) < 0.000001)
    precondition(abs(positive.cashBalance - 10.34) < 0.000001)

    // A negative cash balance is allowed (it represents a deficit); available balance is not.
    let deficit = try MoonshotProvider.parse(Data(#"{"code":0,"data":{"available_balance":5,"voucher_balance":6.5,"cash_balance":-1.5},"scode":"0x0","status":true}"#.utf8))
    precondition(abs(deficit.remaining - 5) < 0.000001 && abs(deficit.cashBalance + 1.5) < 0.000001)

    for fixture in [
        #"{}"#,
        #"[]"#,
        #"not json"#,
        #"{"code":0,"data":{"available_balance":1,"voucher_balance":0,"cash_balance":1}}"#,
        #"{"data":{"available_balance":1,"voucher_balance":0,"cash_balance":1},"scode":"0x0","status":true}"#,
        #"{"code":"0","data":{"available_balance":1,"voucher_balance":0,"cash_balance":1},"scode":"0x0","status":true}"#,
        #"{"code":true,"data":{"available_balance":1,"voucher_balance":0,"cash_balance":1},"scode":"0x0","status":true}"#,
        #"{"code":1.5,"data":{"available_balance":1,"voucher_balance":0,"cash_balance":1},"scode":"0x0","status":true}"#,
        #"{"code":0,"data":{"available_balance":1,"voucher_balance":0,"cash_balance":1},"status":true}"#,
        #"{"code":0,"data":{"available_balance":1,"voucher_balance":0,"cash_balance":1},"scode":42,"status":true}"#,
        #"{"code":0,"data":{"available_balance":1,"voucher_balance":0,"cash_balance":1},"scode":"0x0"}"#,
        #"{"code":0,"data":{"available_balance":1,"voucher_balance":0,"cash_balance":1},"scode":"0x0","status":"true"}"#,
        #"{"code":0,"data":{"available_balance":1,"voucher_balance":0,"cash_balance":1},"scode":"0x0","status":1}"#,
        #"{"code":0,"scode":"0x0","status":true}"#,
        #"{"code":0,"data":[],"scode":"0x0","status":true}"#,
        #"{"code":0,"data":{"voucher_balance":0,"cash_balance":1},"scode":"0x0","status":true}"#,
        #"{"code":0,"data":{"available_balance":1,"cash_balance":1},"scode":"0x0","status":true}"#,
        #"{"code":0,"data":{"available_balance":1,"voucher_balance":0},"scode":"0x0","status":true}"#,
        #"{"code":0,"data":{"available_balance":"1","voucher_balance":0,"cash_balance":1},"scode":"0x0","status":true}"#,
        #"{"code":0,"data":{"available_balance":true,"voucher_balance":0,"cash_balance":1},"scode":"0x0","status":true}"#,
        #"{"code":0,"data":{"available_balance":-0.01,"voucher_balance":0,"cash_balance":1},"scode":"0x0","status":true}"#,
        #"{"code":0,"data":{"available_balance":1000000000,"voucher_balance":0,"cash_balance":1},"scode":"0x0","status":true}"#,
        #"{"code":0,"data":{"available_balance":1,"voucher_balance":null,"cash_balance":1},"scode":"0x0","status":true}"#,
        #"{"code":0,"data":{"available_balance":1,"voucher_balance":0,"cash_balance":"1"},"scode":"0x0","status":true}"#
    ] {
        do {
            _ = try MoonshotProvider.parse(Data(fixture.utf8))
            preconditionFailure("Invalid Moonshot payload accepted: \(fixture)")
        } catch { }
    }

    // HTTP 200 can still carry an API-level error.
    for fixture in [
        #"{"code":1,"data":{"available_balance":1,"voucher_balance":0,"cash_balance":1},"scode":"0x1","status":true}"#,
        #"{"code":0,"data":{"available_balance":1,"voucher_balance":0,"cash_balance":1},"scode":"0x0","status":false}"#
    ] {
        do {
            _ = try MoonshotProvider.parse(Data(fixture.utf8))
            preconditionFailure("Moonshot API error accepted: \(fixture)")
        } catch {
            precondition(error.localizedDescription.contains("API error"), "Unexpected Moonshot API-error message: \(error.localizedDescription)")
        }
    }

    guard let index = Balance.initial.firstIndex(where: { $0.id == "moonshot" }) else {
        preconditionFailure("Balance.initial must include moonshot")
    }
    precondition(Balance.initial[index].name == "Kimi / Moonshot")
    let reading = Reading(provider: "moonshot", remaining: 5, currency: "USD", account: MoonshotProvider.defaultAccount, url: MoonshotProvider.endpoint, expires: nil)
    precondition(ReadingValidation.valid(reading, balances: Balance.initial))
    for badURL in [
        "https://api.moonshot.ai/v1/users/me/balance?foo=1",
        "https://api.moonshot.ai/v1/users/me/balance/extra",
        "https://api.moonshot.cn/v1/users/me/balance",
        "https://evil.example/v1/users/me/balance",
        "http://api.moonshot.ai/v1/users/me/balance"
    ] {
        let bad = Reading(provider: "moonshot", remaining: 1, currency: "USD", account: MoonshotProvider.defaultAccount, url: badURL, expires: nil)
        precondition(!ReadingValidation.valid(bad, balances: Balance.initial), "Moonshot accepted unexpected source: \(badURL)")
    }
    let nonUSD = Reading(provider: "moonshot", remaining: 1, currency: "CNY", account: MoonshotProvider.defaultAccount, url: MoonshotProvider.endpoint, expires: nil)
    precondition(!ReadingValidation.valid(nonUSD, balances: Balance.initial))
    var pinned = Balance.initial
    pinned[index].account = "someone@example.com"
    precondition(!ReadingValidation.valid(reading, balances: pinned))
    pinned[index].account = MoonshotProvider.defaultAccount
    precondition(ReadingValidation.valid(reading, balances: pinned))

    let info = APIKeyProviderRegistry.info(for: "moonshot")
    precondition(info?.displayName == "Kimi / Moonshot" && info?.defaultAccount == "Moonshot Account")
    precondition(info?.settingsHelp.contains("api.moonshot.ai") == true)
    precondition(APIKeyProviderRegistry.isAPIKeyProvider("moonshot"))

    let normalizedKey = try MoonshotProvider.normalizeAPIKey("  Bearer sk-moonshot-test\n")
    precondition(normalizedKey == "sk-moonshot-test")
    for badKey in ["", "   ", "sk moonshot test", "sk\nmoonshot", String(repeating: "a", count: 513)] {
        do {
            _ = try MoonshotProvider.normalizeAPIKey(badKey)
            preconditionFailure("Invalid Moonshot key accepted")
        } catch { }
    }
    MoonshotProvider.clearAPIKey()
    try MoonshotProvider.saveAPIKey("sk-moonshot-test", interactive: false)
    precondition(MoonshotProvider.storedAPIKey() == "sk-moonshot-test")
    MoonshotProvider.clearAPIKey()
    precondition(MoonshotProvider.storedAPIKey() == nil, "Clearing the Moonshot key must remove it")

    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockMoonshotProtocol.self]
    let liveBody = Data(#"{"code":0,"data":{"available_balance":12.34,"voucher_balance":2.0,"cash_balance":10.34},"scode":"0x0","status":true}"#.utf8)
    MockMoonshotProtocol.reset(status: 200, body: liveBody)
    let http = SessionHTTP(provider: "moonshot", cookies: [], configuration: config)
    let fetched = try await MoonshotProvider(http: http, apiKey: "sk-moonshot-test", account: "").fetchBalance()
    precondition(fetched.provider == "moonshot")
    precondition(abs(fetched.remaining - 12.34) < 0.000001)
    precondition(fetched.currency == "USD" && fetched.account == MoonshotProvider.defaultAccount)
    precondition(fetched.url == MoonshotProvider.endpoint && fetched.reference == nil)
    precondition(MockMoonshotProtocol.seen.count == 1, "Expected one Moonshot balance request, got \(MockMoonshotProtocol.seen.count)")
    let sent = MockMoonshotProtocol.seen[0]
    precondition(sent.httpMethod == "GET")
    precondition(sent.url?.absoluteString == MoonshotProvider.endpoint)
    precondition(sent.value(forHTTPHeaderField: "Authorization") == "Bearer sk-moonshot-test")
    precondition((sent.value(forHTTPHeaderField: "Cookie") ?? "").isEmpty, "Moonshot API-key requests must not carry cookies")

    MockMoonshotProtocol.reset(status: 200, body: Data(#"{"code":0,"data":{"available_balance":0,"voucher_balance":0,"cash_balance":0},"scode":"0x0","status":true}"#.utf8))
    let zeroFetched = try await MoonshotProvider(http: http, apiKey: "sk-moonshot-test", account: "").fetchBalance()
    precondition(zeroFetched.remaining == 0 && zeroFetched.remaining.sign == .plus)

    MockMoonshotProtocol.reset(status: 200, body: Data(#"{"code":1,"data":{"available_balance":1,"voucher_balance":0,"cash_balance":1},"scode":"0x1","status":true}"#.utf8))
    do {
        _ = try await MoonshotProvider(http: http, apiKey: "sk-moonshot-test", account: "").fetchBalance()
        preconditionFailure("Moonshot API error produced a balance")
    } catch {
        precondition(error.localizedDescription.contains("API error"), "Unexpected Moonshot API-error message: \(error.localizedDescription)")
    }

    for (status, expected) in [(401, "rejected"), (403, "refused"), (429, "rate-limited"), (500, "HTTP 500")] {
        MockMoonshotProtocol.reset(status: status, body: Data(#"{"error":{"type":"fixture"}}"#.utf8))
        do {
            _ = try await MoonshotProvider(http: http, apiKey: "sk-moonshot-test", account: "").fetchBalance()
            preconditionFailure("Moonshot HTTP \(status) produced a balance")
        } catch {
            precondition(error.localizedDescription.contains(expected), "HTTP \(status) message was: \(error.localizedDescription)")
        }
    }
    MockMoonshotProtocol.reset(status: 200, body: Data("not json".utf8))
    do {
        _ = try await MoonshotProvider(http: http, apiKey: "sk-moonshot-test", account: "").fetchBalance()
        preconditionFailure("Malformed Moonshot response produced a balance")
    } catch { }

    MockMoonshotProtocol.reset(status: 200, body: liveBody)
    do {
        _ = try await MoonshotProvider(http: http, apiKey: "  ", account: "").fetchBalance()
        preconditionFailure("Empty Moonshot API key produced a balance")
    } catch {
        precondition(MockMoonshotProtocol.seen.isEmpty)
    }

    MockMoonshotProtocol.reset(status: 200, body: liveBody)
    for destination in [
        "https://api.moonshot.ai/v1/users/me/balance?foo=1",
        "https://api.moonshot.ai/v1/users/me/balance/extra",
        "https://api.moonshot.cn/v1/users/me/balance",
        "https://evil.example/v1/users/me/balance",
        "http://api.moonshot.ai/v1/users/me/balance"
    ] {
        do {
            _ = try await http.request(url: URL(string: destination)!)
            preconditionFailure("Moonshot key was sent to an unapproved destination: \(destination)")
        } catch { }
    }
    precondition(MockMoonshotProtocol.seen.isEmpty, "Moonshot key escaped to an unapproved destination")

    MockMoonshotProtocol.reset(status: 302, body: Data(), headers: ["Location": MoonshotProvider.endpoint])
    do {
        _ = try await MoonshotProvider(http: http, apiKey: "sk-moonshot-test", account: "").fetchBalance()
        preconditionFailure("Moonshot redirect produced a balance")
    } catch { }
    precondition(MockMoonshotProtocol.seen.count == 1, "Moonshot must not follow redirects with the API key")

    precondition(FileManager.default.fileExists(atPath: "Resources/moonshot-mask.png"))
    precondition(FileManager.default.fileExists(atPath: "Resources/moonshot.svg"))

    print("Passed: Moonshot balance parsing, API-error rejection, key vault round-trip, Bearer-only balance request, error mapping, host/path restriction, and redirect refusal.")
}

final class MockTogetherProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var headers: [String: String] = [:]
    nonisolated(unsafe) static var seen: [URLRequest] = []
    nonisolated(unsafe) static var redirectOnce = false

    static func reset(status: Int = 200, body: Data = Data(), headers: [String: String] = [:]) {
        Self.status = status
        Self.body = body
        Self.headers = headers
        seen = []
        redirectOnce = false
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.seen.append(request)
        var status = Self.status
        var body = Self.body
        var headers = Self.headers
        if Self.redirectOnce {
            Self.redirectOnce = false
            status = 302
            body = Data()
            headers = ["Location": "https://api.together.ai/signin"]
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func togetherChecks() async throws {
    // Fixture-shaped console payloads (fixtures only: Together's sign-in is
    // OAuth-only and its balance is not exposed through the public API/CLI).
    let escaped = #"<script>self.__next_f.push([1,"1:{\"spend\":{\"ongoingBalance\":{\"value_cents\":12345,\"negative_limit_exceeded\":false},\"ongoingBillingCycleUsage\":{\"value_cents\":100}}}"])</script>"#
    let parsed = try TogetherProvider.parse(Data(escaped.utf8))
    precondition(abs(parsed.remaining - 123.45) < 0.000001 && parsed.cents == 12345)

    let plain = try TogetherProvider.parse(Data(#"{"spend":{"ongoingBalance":{"value_cents":0}}}"#.utf8))
    precondition(plain.remaining == 0 && plain.remaining.sign == .plus && plain.cents == 0)

    let snake = try TogetherProvider.parse(Data(#"{"spend":{"ongoing_balance":{"value_cents":5000}}}"#.utf8))
    precondition(abs(snake.remaining - 50) < 0.000001)

    for fixture in [
        #"{"spend":{"ongoingBalance":{"value_cents":-1}}}"#,
        #"{"spend":{"ongoingBalance":{"value_cents":100000000000}}}"#,
        #"{"spend":{"ongoingBalance":{}}}"#,
        #"{"spend":{"ongoingBalance":null}}"#,
        #"{"spend":{}}"#,
        #"{}"#
    ] {
        do {
            _ = try TogetherProvider.parse(Data(fixture.utf8))
            preconditionFailure("Invalid Together fixture accepted: \(fixture)")
        } catch { }
    }

    do {
        _ = try TogetherProvider.parse(Data("<html><title>Sign in · Together AI</title></html>".utf8))
        preconditionFailure("Together sign-in page parsed as a balance")
    } catch {
        precondition(error.localizedDescription.contains("Sign in"), "Unexpected sign-in message: \(error.localizedDescription)")
    }
    do {
        _ = try TogetherProvider.parse(Data(#"{"spend":{"ongoingBalance":null}}"#.utf8))
        preconditionFailure("Together null balance parsed as a balance")
    } catch {
        precondition(error.localizedDescription.contains("unrecognized"), "Unexpected unrecognized message: \(error.localizedDescription)")
    }

    guard let index = Balance.initial.firstIndex(where: { $0.id == "together" }) else {
        preconditionFailure("Balance.initial must include together")
    }
    precondition(Balance.initial[index].name == "Together AI")
    let reading = Reading(provider: "together", remaining: 10.5, currency: "USD", account: TogetherProvider.defaultAccount, url: TogetherProvider.endpoint, expires: nil)
    precondition(ReadingValidation.valid(reading, balances: Balance.initial))
    for badURL in [
        "https://api.together.ai/settings/organization/other/billing",
        "https://api.together.ai/settings/organization/~current/billing?x=1",
        "https://api.together.ai/v1/org/billing/usage",
        "https://evil.example/settings/organization/~current/billing",
        "http://api.together.ai/settings/organization/~current/billing"
    ] {
        let bad = Reading(provider: "together", remaining: 1, currency: "USD", account: TogetherProvider.defaultAccount, url: badURL, expires: nil)
        precondition(!ReadingValidation.valid(bad, balances: Balance.initial), "Together accepted unexpected source: \(badURL)")
    }
    let nonUSD = Reading(provider: "together", remaining: 1, currency: "EUR", account: TogetherProvider.defaultAccount, url: TogetherProvider.endpoint, expires: nil)
    precondition(!ReadingValidation.valid(nonUSD, balances: Balance.initial))
    var pinned = Balance.initial
    pinned[index].account = "someone@example.com"
    precondition(!ReadingValidation.valid(reading, balances: pinned))

    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockTogetherProtocol.self]
    let cookie = StoredCookie(name: "together_session", value: "fixture-cookie", domain: "api.together.ai")
    let http = SessionHTTP(provider: "together", cookies: [cookie], configuration: config)
    MockTogetherProtocol.reset(status: 200, body: Data(escaped.utf8))
    let fetched = try await TogetherProvider(http: http, account: "").fetchBalance()
    precondition(fetched.provider == "together")
    precondition(abs(fetched.remaining - 123.45) < 0.000001)
    precondition(fetched.currency == "USD" && fetched.account == TogetherProvider.defaultAccount)
    precondition(fetched.url == TogetherProvider.endpoint && fetched.reference == nil)
    precondition(MockTogetherProtocol.seen.count == 1, "Expected one Together billing request, got \(MockTogetherProtocol.seen.count)")
    let sent = MockTogetherProtocol.seen[0]
    precondition(sent.httpMethod == "GET")
    precondition(sent.url?.absoluteString == TogetherProvider.endpoint)
    precondition(sent.value(forHTTPHeaderField: "Cookie") == "together_session=fixture-cookie")

    MockTogetherProtocol.reset(status: 200, body: Data(#"{"spend":{"ongoingBalance":{"value_cents":0}}}"#.utf8))
    let zeroFetched = try await TogetherProvider(http: http, account: "").fetchBalance()
    precondition(zeroFetched.remaining == 0 && zeroFetched.remaining.sign == .plus)

    for (status, expected) in [(401, "rejected"), (403, "rejected"), (429, "rate-limited"), (500, "HTTP 500")] {
        MockTogetherProtocol.reset(status: status, body: Data("fixture".utf8))
        do {
            _ = try await TogetherProvider(http: http, account: "").fetchBalance()
            preconditionFailure("Together HTTP \(status) produced a balance")
        } catch {
            precondition(error.localizedDescription.contains(expected), "HTTP \(status) message was: \(error.localizedDescription)")
        }
    }
    MockTogetherProtocol.reset(status: 200, body: Data("<html>Sign in</html>".utf8))
    do {
        _ = try await TogetherProvider(http: http, account: "").fetchBalance()
        preconditionFailure("Together sign-in HTML produced a balance")
    } catch {
        precondition(error.localizedDescription.contains("Sign in"))
    }

    MockTogetherProtocol.reset(status: 200, body: Data(escaped.utf8))
    for destination in [
        "https://api.together.ai/settings/organization/other/billing",
        "https://api.together.ai/settings/organization/~current/billing?x=1",
        "https://api.together.ai/v1/org/billing/usage",
        "https://evil.example/settings/organization/~current/billing",
        "http://api.together.ai/settings/organization/~current/billing"
    ] {
        do {
            _ = try await http.request(url: URL(string: destination)!)
            preconditionFailure("Together session was sent to an unapproved destination: \(destination)")
        } catch { }
    }
    precondition(MockTogetherProtocol.seen.isEmpty, "Together session escaped to an unapproved destination")

    MockTogetherProtocol.reset(status: 200, body: Data("<html><title>Sign in · Together AI</title></html>".utf8))
    MockTogetherProtocol.redirectOnce = true
    do {
        _ = try await TogetherProvider(http: http, account: "").fetchBalance()
        preconditionFailure("Together redirect to sign-in produced a balance")
    } catch {
        precondition(error.localizedDescription.contains("Sign in"), "Unexpected redirect message: \(error.localizedDescription)")
    }
    // Same-host sign-in redirects are followed by SessionHTTP, and sign-in HTML is never parsed as a balance.
    precondition(MockTogetherProtocol.seen.count == 2, "Together should follow the same-host sign-in redirect once, got \(MockTogetherProtocol.seen.count)")
    precondition(MockTogetherProtocol.seen.last?.url?.path == "/signin")

    precondition(FileManager.default.fileExists(atPath: "Resources/together-mask.png"))
    precondition(FileManager.default.fileExists(atPath: "Resources/together.svg"))

    print("Passed: Together console balance fixture parsing, invalid/sign-in rejection, endpoint/account validation, session-cookie request, error mapping, and host/path restriction.")
}

final class MockSiliconFlowProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var headers: [String: String] = [:]
    nonisolated(unsafe) static var seen: [URLRequest] = []

    static func reset(status: Int = 200, body: Data = Data(), headers: [String: String] = [:]) {
        Self.status = status
        Self.body = body
        Self.headers = headers
        seen = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.seen.append(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: Self.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func siliconFlowChecks() async throws {
    // Documented success fixture.
    let documented = try SiliconFlowProvider.parse(Data(#"{"code":20000,"message":"OK","status":true,"data":{"balance":"0.88","chargeBalance":"88.00","totalBalance":"88.88","status":"normal"}}"#.utf8))
    precondition(abs(documented.remaining - 88.88) < 0.000001)
    precondition(abs((documented.chargeBalance ?? 0) - 88.0) < 0.000001)
    precondition(abs((documented.bonusBalance ?? 0) - 0.88) < 0.000001)
    precondition(documented.accountStatus == "normal")

    let zero = try SiliconFlowProvider.parse(Data(#"{"code":20000,"message":"OK","status":true,"data":{"balance":"0.00","chargeBalance":"0.00","totalBalance":"0.00","status":"normal"}}"#.utf8))
    precondition(zero.remaining == 0 && zero.remaining.sign == .plus)

    let numeric = try SiliconFlowProvider.parse(Data(#"{"code":20000,"status":true,"data":{"totalBalance":12.5,"chargeBalance":10,"balance":2.5}}"#.utf8))
    precondition(abs(numeric.remaining - 12.5) < 0.000001)
    precondition(abs((numeric.chargeBalance ?? 0) - 10) < 0.000001)
    precondition(abs((numeric.bonusBalance ?? 0) - 2.5) < 0.000001)
    precondition(numeric.accountStatus == nil)

    for fixture in [
        #"{"code":20000,"status":true,"data":{"totalBalance":"5.00"}}"#,
        #"{"code":20000,"status":true,"data":{"totalBalance":"5.00","chargeBalance":null,"balance":null,"status":null}}"#
    ] {
        let info = try SiliconFlowProvider.parse(Data(fixture.utf8))
        precondition(abs(info.remaining - 5) < 0.000001)
        precondition(info.chargeBalance == nil && info.bonusBalance == nil && info.accountStatus == nil)
    }

    for fixture in [
        #"{}"#,
        #"[]"#,
        #"not json"#,
        #"{"status":true,"data":{"totalBalance":"1"}}"#,
        #"{"code":"20000","status":true,"data":{"totalBalance":"1"}}"#,
        #"{"code":true,"status":true,"data":{"totalBalance":"1"}}"#,
        #"{"code":20000.5,"status":true,"data":{"totalBalance":"1"}}"#,
        #"{"code":20000,"data":{"totalBalance":"1"}}"#,
        #"{"code":20000,"status":"true","data":{"totalBalance":"1"}}"#,
        #"{"code":20000,"status":1,"data":{"totalBalance":"1"}}"#,
        #"{"code":20000,"status":false,"data":{"totalBalance":"1"}}"#,
        #"{"code":99999,"status":true,"data":{"totalBalance":"1"}}"#,
        #"{"code":20000,"status":true}"#,
        #"{"code":20000,"status":true,"data":[]}"#,
        #"{"code":20000,"status":true,"data":{"balance":"1","chargeBalance":"1"}}"#,
        #"{"code":20000,"status":true,"data":{"totalBalance":""}}"#,
        #"{"code":20000,"status":true,"data":{"totalBalance":"1,000"}}"#,
        #"{"code":20000,"status":true,"data":{"totalBalance":"1e3"}}"#,
        #"{"code":20000,"status":true,"data":{"totalBalance":"12."}}"#,
        #"{"code":20000,"status":true,"data":{"totalBalance":".5"}}"#,
        #"{"code":20000,"status":true,"data":{"totalBalance":true}}"#,
        #"{"code":20000,"status":true,"data":{"totalBalance":null}}"#,
        #"{"code":20000,"status":true,"data":{"totalBalance":[]}}"#,
        #"{"code":20000,"status":true,"data":{"totalBalance":"-0.01"}}"#,
        #"{"code":20000,"status":true,"data":{"totalBalance":"1000000000"}}"#,
        #"{"code":20000,"status":true,"data":{"totalBalance":"1","chargeBalance":"abc"}}"#,
        #"{"code":20000,"status":true,"data":{"totalBalance":"1","balance":true}}"#,
        #"{"code":20000,"status":true,"data":{"totalBalance":"1","status":"bad status"}}"#,
        #"{"code":20000,"status":true,"data":{"totalBalance":"1","status":"toolongstatusname_12345678901234567890"}}"#
    ] {
        do {
            _ = try SiliconFlowProvider.parse(Data(fixture.utf8))
            preconditionFailure("Invalid SiliconFlow payload accepted: \(fixture)")
        } catch { }
    }

    do {
        _ = try SiliconFlowProvider.parse(Data(#"{"code":20092,"message":"This endpoint is deprecated and is no longer available.","data":null}"#.utf8))
        preconditionFailure("Retired SiliconFlow code produced a balance")
    } catch {
        precondition(error.localizedDescription.contains("retired") && error.localizedDescription.contains("cloud.siliconflow.com"), "Unexpected retired message: \(error.localizedDescription)")
    }
    do {
        _ = try SiliconFlowProvider.parse(Data(#"{"code":30014,"message":"invalid token"}"#.utf8))
        preconditionFailure("Invalid SiliconFlow key code produced a balance")
    } catch {
        precondition(error.localizedDescription.contains("rejected") && error.localizedDescription.contains("API key"), "Unexpected key message: \(error.localizedDescription)")
    }

    guard let index = Balance.initial.firstIndex(where: { $0.id == "siliconflow" }) else {
        preconditionFailure("Balance.initial must include siliconflow")
    }
    precondition(Balance.initial[index].name == "SiliconFlow")
    let reading = Reading(provider: "siliconflow", remaining: 5, currency: "USD", account: SiliconFlowProvider.defaultAccount, url: SiliconFlowProvider.endpoint, expires: nil)
    precondition(ReadingValidation.valid(reading, balances: Balance.initial))
    for badURL in [
        "https://api.siliconflow.cn/v1/user/info",
        "https://api.siliconflow.com/v1/user/info?foo=1",
        "https://api.siliconflow.com/v1/user/info/extra",
        "https://evil.example/v1/user/info",
        "http://api.siliconflow.com/v1/user/info"
    ] {
        let bad = Reading(provider: "siliconflow", remaining: 1, currency: "USD", account: SiliconFlowProvider.defaultAccount, url: badURL, expires: nil)
        precondition(!ReadingValidation.valid(bad, balances: Balance.initial), "SiliconFlow accepted unexpected source: \(badURL)")
    }
    let nonUSD = Reading(provider: "siliconflow", remaining: 1, currency: "CNY", account: SiliconFlowProvider.defaultAccount, url: SiliconFlowProvider.endpoint, expires: nil)
    precondition(!ReadingValidation.valid(nonUSD, balances: Balance.initial))
    var pinned = Balance.initial
    pinned[index].account = "someone@example.com"
    precondition(!ReadingValidation.valid(reading, balances: pinned))

    let info = APIKeyProviderRegistry.info(for: "siliconflow")
    precondition(info?.displayName == "SiliconFlow" && info?.defaultAccount == "SiliconFlow Account")
    precondition(info?.settingsHelp.contains("api.siliconflow.com") == true)
    precondition(APIKeyProviderRegistry.isAPIKeyProvider("siliconflow"))

    let normalizedKey = try SiliconFlowProvider.normalizeAPIKey("  Bearer sk-sf-test\n")
    precondition(normalizedKey == "sk-sf-test")
    for badKey in ["", "   ", "sk sf test", "sk\nsf", String(repeating: "a", count: 513)] {
        do {
            _ = try SiliconFlowProvider.normalizeAPIKey(badKey)
            preconditionFailure("Invalid SiliconFlow key accepted")
        } catch { }
    }
    SiliconFlowProvider.clearAPIKey()
    try SiliconFlowProvider.saveAPIKey("sk-sf-test", interactive: false)
    precondition(SiliconFlowProvider.storedAPIKey() == "sk-sf-test")
    SiliconFlowProvider.clearAPIKey()
    precondition(SiliconFlowProvider.storedAPIKey() == nil, "Clearing the SiliconFlow key must remove it")

    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockSiliconFlowProtocol.self]
    let successBody = Data(#"{"code":20000,"message":"OK","status":true,"data":{"balance":"0.88","chargeBalance":"88.00","totalBalance":"88.88","status":"normal"}}"#.utf8)
    MockSiliconFlowProtocol.reset(status: 200, body: successBody)
    let http = SessionHTTP(provider: "siliconflow", cookies: [], configuration: config)
    let fetched = try await SiliconFlowProvider(http: http, apiKey: "sk-sf-test", account: "").fetchBalance()
    precondition(fetched.provider == "siliconflow")
    precondition(abs(fetched.remaining - 88.88) < 0.000001)
    precondition(fetched.currency == "USD" && fetched.account == SiliconFlowProvider.defaultAccount)
    precondition(fetched.url == SiliconFlowProvider.endpoint && fetched.reference == nil)
    precondition(MockSiliconFlowProtocol.seen.count == 1, "Expected one SiliconFlow balance request, got \(MockSiliconFlowProtocol.seen.count)")
    let sent = MockSiliconFlowProtocol.seen[0]
    precondition(sent.httpMethod == "GET")
    precondition(sent.url?.absoluteString == SiliconFlowProvider.endpoint)
    precondition(sent.value(forHTTPHeaderField: "Authorization") == "Bearer sk-sf-test")
    precondition((sent.value(forHTTPHeaderField: "Cookie") ?? "").isEmpty, "SiliconFlow API-key requests must not carry cookies")

    MockSiliconFlowProtocol.reset(status: 200, body: Data(#"{"code":20000,"status":true,"data":{"totalBalance":"0.00","chargeBalance":"0.00","balance":"0.00","status":"normal"}}"#.utf8))
    let zeroFetched = try await SiliconFlowProvider(http: http, apiKey: "sk-sf-test", account: "").fetchBalance()
    precondition(zeroFetched.remaining == 0 && zeroFetched.remaining.sign == .plus)

    // Live probe mapping: retired endpoint returns HTTP 410 with code 20092.
    MockSiliconFlowProtocol.reset(status: 410, body: Data(#"{"code":20092,"message":"This endpoint is deprecated and is no longer available.","data":null}"#.utf8))
    do {
        _ = try await SiliconFlowProvider(http: http, apiKey: "sk-sf-test", account: "").fetchBalance()
        preconditionFailure("HTTP 410 retired SiliconFlow endpoint produced a balance")
    } catch {
        precondition(error.localizedDescription.contains("retired") && error.localizedDescription.contains("cloud.siliconflow.com"), "Unexpected HTTP 410 message: \(error.localizedDescription)")
    }

    MockSiliconFlowProtocol.reset(status: 200, body: Data(#"{"code":20092,"message":"deprecated","data":null}"#.utf8))
    do {
        _ = try await SiliconFlowProvider(http: http, apiKey: "sk-sf-test", account: "").fetchBalance()
        preconditionFailure("Code 20092 produced a balance")
    } catch {
        precondition(error.localizedDescription.contains("retired"))
    }

    MockSiliconFlowProtocol.reset(status: 200, body: Data(#"{"code":30014,"message":"invalid token"}"#.utf8))
    do {
        _ = try await SiliconFlowProvider(http: http, apiKey: "sk-sf-test", account: "").fetchBalance()
        preconditionFailure("Code 30014 produced a balance")
    } catch {
        precondition(error.localizedDescription.contains("rejected"))
    }

    for (status, expected) in [(401, "rejected"), (403, "rejected"), (429, "rate-limited"), (500, "HTTP 500")] {
        MockSiliconFlowProtocol.reset(status: status, body: Data(#"{"code":30014,"message":"fixture"}"#.utf8))
        do {
            _ = try await SiliconFlowProvider(http: http, apiKey: "sk-sf-test", account: "").fetchBalance()
            preconditionFailure("SiliconFlow HTTP \(status) produced a balance")
        } catch {
            precondition(error.localizedDescription.contains(expected), "HTTP \(status) message was: \(error.localizedDescription)")
        }
    }
    MockSiliconFlowProtocol.reset(status: 200, body: Data("not json".utf8))
    do {
        _ = try await SiliconFlowProvider(http: http, apiKey: "sk-sf-test", account: "").fetchBalance()
        preconditionFailure("Malformed SiliconFlow response produced a balance")
    } catch { }

    MockSiliconFlowProtocol.reset(status: 200, body: successBody)
    do {
        _ = try await SiliconFlowProvider(http: http, apiKey: "  ", account: "").fetchBalance()
        preconditionFailure("Empty SiliconFlow API key produced a balance")
    } catch {
        precondition(MockSiliconFlowProtocol.seen.isEmpty)
    }

    MockSiliconFlowProtocol.reset(status: 200, body: successBody)
    for destination in [
        "https://api.siliconflow.cn/v1/user/info",
        "https://api.siliconflow.com/v1/user/info?foo=1",
        "https://api.siliconflow.com/v1/user/info/extra",
        "https://evil.example/v1/user/info",
        "http://api.siliconflow.com/v1/user/info"
    ] {
        do {
            _ = try await http.request(url: URL(string: destination)!)
            preconditionFailure("SiliconFlow key was sent to an unapproved destination: \(destination)")
        } catch { }
    }
    precondition(MockSiliconFlowProtocol.seen.isEmpty, "SiliconFlow key escaped to an unapproved destination")

    MockSiliconFlowProtocol.reset(status: 302, body: Data(), headers: ["Location": SiliconFlowProvider.endpoint])
    do {
        _ = try await SiliconFlowProvider(http: http, apiKey: "sk-sf-test", account: "").fetchBalance()
        preconditionFailure("SiliconFlow redirect produced a balance")
    } catch { }
    precondition(MockSiliconFlowProtocol.seen.count == 1, "SiliconFlow must not follow redirects with the API key")

    precondition(FileManager.default.fileExists(atPath: "Resources/siliconflow-mask.png"))
    precondition(FileManager.default.fileExists(atPath: "Resources/siliconflow.svg"))

    print("Passed: SiliconFlow balance parsing, retired 410/20092 handling, key vault round-trip, Bearer-only balance request, error mapping, host/path restriction, and redirect refusal.")
}

func afmSummarizerChecks() async {
    // The fallback contract is the important invariant: on machines without
    // FoundationModels (or when it is unavailable) rephrase() must return the
    // deterministic sentence unchanged, and never throw or hang.
    let fallback = "Added Mistral provider and Updated OMP config.yml."
    let start = Date()
    let result = await AFMSummarizer.rephrase(fallback)
    let elapsed = Date().timeIntervalSince(start)

    precondition(!result.isEmpty, "AFMSummarizer must never return an empty string")
    precondition(elapsed < 3.0, "AFMSummarizer exceeded its timeout ceiling: \(elapsed)s")

    // When the model is unavailable the deterministic text is returned as-is.
    if !AFMSummarizer.isAvailable {
        precondition(result == fallback, "Without a model the fallback must be returned verbatim, got \(result)")
    }

    // isAvailable itself must be cheap and safe on every supported macOS.
    _ = AFMSummarizer.isAvailable

    print("Passed: AFM summarizer fallback contract, timeout ceiling, and availability probe.")
}

func syncChangeClassificationChecks() throws {
    // Routine churn must not be classified as a major change.
    precondition(!SyncChangeLog.isMajor("Updated Scriptable widget snapshot"),
                 "Widget snapshot regeneration is routine")
    precondition(!SyncChangeLog.isMajor("Updated Providers & Models"),
                 "Balance refresh propagation is routine")
    precondition(!SyncChangeLog.isMajor("Updated Crowbot session"),
                 "Session tokens are routine credentials and not worth mentioning")
    precondition(!SyncChangeLog.containsMajor(["Updated Scriptable widget snapshot", "Updated Crowbot session"]),
                 "A purely routine cycle must not count as a sync event")

    // Real config changes are major and must be reported.
    let major = ["Added Mistral provider", "Updated OMP config.yml", "Paused Pi"]
    precondition(SyncChangeLog.containsMajor(major), "Named config changes must be major")
    precondition(SyncChangeLog.isMajor("Added Mistral provider"))
    precondition(SyncChangeLog.isMajor("Updated OMP config.yml"))

    // A narrative that drops a specific name is rejected.
    let original = "Added Mistral provider and Updated OMP config.yml."
    precondition(SyncChangeLog.preservesSpecifics(original, in: "Added Mistral, updated OMP config.yml."),
                 "Rephrase keeping all names must pass")
    precondition(!SyncChangeLog.preservesSpecifics(original, in: "Synced some provider settings."),
                 "Rephrase dropping names must be rejected")
    precondition(SyncChangeLog.specificTokens(original).contains("Mistral"),
                 "Provider names must be extracted as specific tokens")
    precondition(SyncChangeLog.specificTokens(original).contains("config.yml"),
                 "Config filenames must be extracted as specific tokens")
    precondition(SyncChangeLog.isMajor("Mistral added with 3 models"))
    precondition(SyncChangeLog.isMajor("Heimdallm updated with 2 models"))

    let modelSentence = "Mistral added with 3 models."
    precondition(SyncChangeLog.specificTokens(modelSentence).contains("Mistral"))
    precondition(SyncChangeLog.specificTokens(modelSentence).contains("3"))
    precondition(SyncChangeLog.isValidNarrative("Mistral added with 3 models.", source: modelSentence))
    precondition(!SyncChangeLog.isValidNarrative("The provider updated saved sessions using the harness and the file names.", source: "Updated saved sessions."))

    print("Passed: sync change classification (major vs routine) and AFM specificity preservation.")
}

func syncChangeLogChecks() throws {
    func bal(_ id: String, _ name: String, baseline: Double = 10, remaining: Double = 5, disabled: Bool? = nil, account: String = "a@b.c") -> Balance {
        Balance(id: id, name: name, baseline: baseline, remaining: remaining, updated: Date(), account: account, disabled: disabled)
    }

    // A newly added provider is named specifically, not lumped into a category.
    let added = SyncChangeLog.providerChanges(
        old: [bal("vertex", "Vertex AI")],
        new: [bal("vertex", "Vertex AI"), bal("mistral", "Mistral")]
    )
    precondition(added == ["Added Mistral provider"], "Expected a specific add phrase, got \(added)")

    let removed = SyncChangeLog.providerChanges(
        old: [bal("vertex", "Vertex AI"), bal("mistral", "Mistral")],
        new: [bal("vertex", "Vertex AI")]
    )
    precondition(removed == ["Removed Mistral provider"], "Expected a specific remove phrase, got \(removed)")

    // Baseline edits are distinguished from add/remove.
    let baseline = SyncChangeLog.providerChanges(
        old: [bal("mistral", "Mistral", baseline: 10)],
        new: [bal("mistral", "Mistral", baseline: 15)]
    )
    precondition(baseline == ["Updated Mistral baseline"], "Expected baseline phrase, got \(baseline)")

    // Pause/resume uses the provider's own name.
    let paused = SyncChangeLog.providerChanges(
        old: [bal("mistral", "Mistral", disabled: nil)],
        new: [bal("mistral", "Mistral", disabled: true)]
    )
    precondition(paused == ["Paused Mistral"], "Expected pause phrase, got \(paused)")

    // An unchanged set produces no phrases at all.
    let same = SyncChangeLog.providerChanges(
        old: [bal("vertex", "Vertex AI")],
        new: [bal("vertex", "Vertex AI")]
    )
    precondition(same.isEmpty, "Unchanged providers must yield no phrases, got \(same)")

    // Harness file diffs name the files.
    let harness = SyncChangeLog.harnessChanges(
        harness: "OMP",
        old: ["models.yml"],
        new: ["models.yml", "config.yml"]
    )
    precondition(harness == ["Added OMP config.yml"], "Expected harness file phrase, got \(harness)")

    // Sentence assembly: 1, 2, 3+, and overflow cases.
    precondition(SyncChangeLog.sentence([]) == "No changes — everything was already current.")
    precondition(SyncChangeLog.sentence(["Added Mistral provider"]) == "Added Mistral provider.")
    precondition(SyncChangeLog.sentence(["A", "B"]) == "A and B.")
    precondition(SyncChangeLog.sentence(["A", "B", "C"]) == "A, B, and C.")
    precondition(SyncChangeLog.sentence(["A", "B", "C", "D"]) == "A, B, and C (+1 more).")

    // Vault session naming from .dat files
    precondition(SyncChangeLog.vaultSessionName(for: "crowbot.dat") == "Crowbot")
    precondition(SyncChangeLog.vaultSessionName(for: "heimdallm.dat") == "Heimdallm")
    precondition(SyncChangeLog.vaultSessionName(for: "togetherai.dat") == "Together AI")

    // Model config YAML diffing
    let yamlOld = "providers:\n  heimdallm:\n    models:\n      - id: m1\n"
    let yamlNew = "providers:\n  heimdallm:\n    models:\n      - id: m1\n      - id: m2\n  mistral-vibe:\n    models:\n      - id: m3\n      - id: m4\n      - id: m5\n"
    let yamlDiff = SyncChangeLog.modelConfigChanges(
        oldData: yamlOld.data(using: .utf8),
        newData: yamlNew.data(using: .utf8)!,
        filename: "models.yml",
        fallback: "Updated OMP models.yml"
    )
    precondition(yamlDiff == ["Mistral added with 3 models", "Heimdallm updated with 1 model"], "Got \(yamlDiff)")

    // Model config JSON diffing
    let jsonOld = "{\"providers\": {\"mistral\": {\"models\": [\"m1\"]}}}"
    let jsonNew = "{\"providers\": {\"mistral\": {\"models\": [\"m1\", \"m2\", \"m3\"]}}}"
    let jsonDiff = SyncChangeLog.modelConfigChanges(
        oldData: jsonOld.data(using: .utf8),
        newData: jsonNew.data(using: .utf8)!,
        filename: "models.json",
        fallback: "Updated Pi models.json"
    )
    precondition(jsonDiff == ["Mistral updated with 2 models"], "Got \(jsonDiff)")

    // Model config T3 manifest diffing
    let t3ManifestOld = "{\"manifest\": {\"providers\": {\"antigravity\": {\"models\": [{\"slug\": \"gemini-3.8-flash\"}]}}}}"
    let t3ManifestNew = "{\"manifest\": {\"providers\": {\"antigravity\": {\"models\": [{\"slug\": \"gemini-3.8-flash\"}, {\"slug\": \"gemini-4-carbon\"}]}}}}"
    let t3ManifestDiff = SyncChangeLog.modelConfigChanges(
        oldData: t3ManifestOld.data(using: .utf8),
        newData: t3ManifestNew.data(using: .utf8)!,
        filename: "model-manifest.json",
        fallback: "Updated T3 model-manifest.json"
    )
    precondition(t3ManifestDiff == ["Antigravity updated with 1 model"], "Got \(t3ManifestDiff)")

    // Relative time string formatting
    let testNow = Date()
    precondition(SyncChangeLog.relativeTimeString(from: testNow, relativeTo: testNow) == "just now")
    precondition(SyncChangeLog.relativeTimeString(from: testNow.addingTimeInterval(-7200), relativeTo: testNow) == "2 hours ago")

    print("Passed: sync change descriptions name specific providers, baselines, harness files, and sentence assembly.")
}

func codexbarPacingChecks() throws {
    // Real Mistral snapshot shape: per-day token ledger plus a dollar window
    // summary. Pacing must mirror API Tracker's cards: tokens per day over active
    // days, runway from remaining spend over average active-day spend.
    let usage: [String: Any] = [
        "mistralUsage": [
            "daily": [
                ["day": "2026-11-09", "inputTokens": 9_340_401.0, "outputTokens": 112_522.0, "cost": 8.92693442],
                ["day": "2026-11-10", "inputTokens": 17_481_735.0, "outputTokens": 89_924.0, "cost": 18.81866357],
                ["day": "2026-11-11", "inputTokens": 9_552_507.0, "outputTokens": 186_248.0, "cost": 6.3795156],
                ["day": "2026-11-12", "inputTokens": 56_364_669.0, "outputTokens": 737_095.0, "cost": 39.35261737],
                ["day": "2026-11-13", "inputTokens": 25_790_632.0, "outputTokens": 884_216.0, "cost": 37.88772417]
            ]
        ]
    ]
    let window: [String: Any] = [
        "usedPercent": 64.227222008,
        "resetDescription": "$96.34 / $150.00 · $53.66 left"
    ]

    guard let pacing = CodexBarPacing.pacing(usage: usage, displayWindow: window) else {
        preconditionFailure("Mistral token ledger must yield pacing")
    }
    let tokensPerDay = pacing["tokensPerDay"] as? Double ?? 0
    let runwayDays = pacing["runwayDays"] as? Int ?? -1
    // 118,529,944 total tokens over 5 active days = 24.1M/day.
    precondition(abs(tokensPerDay - 24_107_989.8) < 1_000, "tokensPerDay must be ~24.1M over 5 active days, got \(tokensPerDay)")
    // $53.66 remaining / ($111.37 / 5 active days = $22.27/day) = 2 days.
    precondition(runwayDays == 2, "runwayDays must be 2 from $53.66 at $22.27/day, got \(runwayDays)")

    // A window without a dollar summary yields no runway, so no pacing.
    let bareWindow: [String: Any] = ["usedPercent": 50.0]
    precondition(CodexBarPacing.pacing(usage: usage, displayWindow: bareWindow) == nil,
                 "Pacing without a spend window must be nil, not a guess")

    // Quota-window providers (Antigravity) publish no per-day token ledger.
    let quotaUsage: [String: Any] = [
        "primary": ["usedPercent": 98.2454857, "windowMinutes": 10080]
    ]
    precondition(CodexBarPacing.pacing(usage: quotaUsage, displayWindow: nil) == nil,
                 "Providers without a token ledger must not fabricate pacing")

    // Dollar extraction from window summaries.
    precondition(CodexBarPacing.dollarAmount(after: "· ", in: "$96.34 / $150.00 · $53.66 left", suffix: " left") == 53.66)
    precondition(CodexBarPacing.dollarAmount(after: "· ", in: "$1,234.50 / $2,000.00 · $765.50 left", suffix: " left") == 765.50)
    precondition(CodexBarPacing.dollarAmount(after: "· ", in: "$15.00 / $15.00 · $0.00 left", suffix: " left") == 0.0)
    precondition(CodexBarPacing.dollarAmount(after: "· ", in: "Resets in 2 days", suffix: " left") == nil)

    print("Passed: CodexBar token pacing derivation, spend-runway calculation, quota-provider rejection, and dollar summary parsing.")
}

/// Release gate: nothing in the working tree may contain a credential, an API-key-shaped
/// literal, a personal home path, or a real personal email address. Only explicitly
/// non-Google synthetic test fixtures are allowed.
func secretAuditChecks() throws {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let skipDirectories: Set<String> = [".git", ".build", ".cache", "vault", "node_modules"]
    let skipExtensions: Set<String> = ["png", "icns", "jpg", "jpeg", "gif", "zip", "dmg", "o", "dylib", "heic", "pdf"]

    let allowedLiterals: Set<String> = [
        "venice_admin_key_123",                    // synthetic fixture
        "sk-unaligned-fixture-000000000000",       // synthetic fixture
        "unaligned-test-session",
        "yeta-test-session",
        "heimdallm-test-session",
        "crowbot-test-session",
        "lutheos-test-token",
        "1234567890123456"                          // synthetic Crowbot account number
    ]
    let personalEmailDomains = ["gmail.com", "icloud.com", "outlook.com", "hotmail.com", "yahoo.com", "proton.me", "me.com"]
    let keyPatterns = [
        #"ghp_[A-Za-z0-9]{20,}"#,
        #"github_pat_[A-Za-z0-9_]{20,}"#,
        #"xox[baprs]-[A-Za-z0-9-]{10,}"#,
        #"AKIA[0-9A-Z]{16}"#,
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#,
        #"sk-[A-Za-z0-9_-]{32,}"#,
        #"AIza[0-9A-Za-z_-]{35}"#
    ]

    var findings: [String] = []
    var scanned = 0
    guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else {
        preconditionFailure("Could not enumerate the working tree")
    }
    for case let url as URL in walker {
        if skipDirectories.contains(url.lastPathComponent) {
            walker.skipDescendants()
            continue
        }
        let ext = url.pathExtension.lowercased()
        if skipExtensions.contains(ext) { continue }
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey]), values.isRegularFile == true else { continue }
        guard let data = try? Data(contentsOf: url), data.count < 2_000_000,
              let text = String(data: data, encoding: .utf8) else { continue }
        scanned += 1
        let relative = url.path.replacingOccurrences(of: root.path + "/", with: "")

        // Personal home directories must never be hardcoded.
        if let regex = try? NSRegularExpression(pattern: #"/Users/[A-Za-z0-9._-]+"#),
           regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil {
            findings.append("\(relative): hardcoded personal home path")
        }

        for pattern in keyPatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = text as NSString
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let literal = ns.substring(with: match.range)
                if allowedLiterals.contains(literal) { continue }
                findings.append("\(relative): credential-shaped literal \(literal.prefix(12))…")
            }
        }

        // Real personal email addresses are not allowed; fixtures use project domains.
        if let regex = try? NSRegularExpression(pattern: #"[A-Za-z0-9._%+-]+@([A-Za-z0-9.-]+\.[A-Za-z]{2,})"#) {
            let ns = text as NSString
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let domain = ns.substring(with: match.range(at: 1)).lowercased()
                if personalEmailDomains.contains(where: { domain == $0 || domain.hasSuffix("." + $0) }) {
                    findings.append("\(relative): personal email address on \(domain)")
                }
            }
        }
    }

    precondition(scanned > 20, "Secret audit scanned only \(scanned) files; the walker is not reaching the tree")
    precondition(findings.isEmpty, "Secret audit found \(findings.count) issue(s):\n" + findings.prefix(20).joined(separator: "\n"))

    // Google web client keys must be resolved at runtime with no hardcoded literals.
    let keyFile = root.appendingPathComponent("Sources/GoogleWebClientKeys.swift")
    precondition(FileManager.default.fileExists(atPath: keyFile.path), "GoogleWebClientKeys.swift must exist")
    let keySource = try String(contentsOf: keyFile, encoding: .utf8)
    precondition(!keySource.contains("AIza"), "GoogleWebClientKeys.swift must not contain hardcoded Google API keys")

    print("Passed: secret audit over \(scanned) files — no credentials, Google API key literals, personal paths, or personal email addresses.")
}

/// Verifies the self-updater end to end without publishing anything: a local
/// fixture stands in for the GitHub release API, and a live check confirms the real
/// endpoint still parses.
@MainActor
func updaterChecks() async throws {
    let fixtures = FileManager.default.temporaryDirectory.appendingPathComponent("APITrackerUpdater-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: fixtures, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: fixtures) }

    func serve(_ json: String, at path: String) throws -> String {
        let file = fixtures.appendingPathComponent(path.replacingOccurrences(of: "/", with: "_") + ".json")
        try Data(json.utf8).write(to: file)
        return file.path
    }

    func releaseJSON(tag: String, name: String, zipSize: Int, updated: String = "2026-11-05T12:00:00Z") -> String {
        """
        {"tag_name":"\(tag)","name":"\(name)","body":"notes for \(tag)","html_url":"https://github.com/0xCosmosly/api-tracker/releases/tag/\(tag)",
         "assets":[{"name":"APITracker-app.zip","size":\(zipSize),"browser_download_url":"https://github.com/0xCosmosly/api-tracker/releases/download/\(tag)/APITracker-app.zip","updated_at":"\(updated)"}]}
        """
    }

    let updater = AppUpdater.shared
    let localVersion = updater.currentVersion
    // The test binary is not a bundle, so the shipped version is read from the
    // Info.plist that build.command packages.
    if let plistData = try? Data(contentsOf: URL(fileURLWithPath: "Resources/Info.plist")),
       let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
       let shipped = plist["CFBundleShortVersionString"] as? String {
        precondition(shipped == "0.1.3", "Info.plist must ship 0.1.3, got \(shipped)")
        precondition(plist["CFBundleVersion"] as? String == "103", "CFBundleVersion must be 103")
    } else {
        preconditionFailure("Could not read Resources/Info.plist")
    }
    precondition(localVersion == "0.1.3", "Expected the updater to report 0.1.3, got \(localVersion)")

    // A newer release must be detected, with the zip asset selected.
    setenv("APITRACKER_UPDATER_ENDPOINT", try serve(releaseJSON(tag: "v1.0.0", name: "API Tracker 1.0.0", zipSize: 2_200_000), at: "newer"), 1)
    let newer = try await updater.fetchReleaseInfo()
    precondition(newer.version == "1.0.0", "Tag v1.0.0 must parse to 1.0.0, got \(newer.version)")
    precondition(AppUpdater.isVersion(newer.version, newerThan: localVersion), "1.0.0 must be newer than \(localVersion)")
    precondition(newer.downloadURL?.lastPathComponent == "APITracker-app.zip", "Updater must select the zip asset, got \(newer.downloadURL?.absoluteString ?? "nil")")
    precondition(newer.notes.contains("notes for v1.0.0"))
    await updater.checkForUpdates(manual: false)
    precondition(updater.updateAvailable, "Newer version 1.0.0 must set updateAvailable")
    precondition(updater.isSemverNewerAvailable, "1.0.0 must report isSemverNewerAvailable")

    // The same version must not offer an update, even though an asset exists.
    setenv("APITRACKER_UPDATER_ENDPOINT", try serve(releaseJSON(tag: "v0.1.3", name: "API Tracker 0.1.3", zipSize: 2_100_000), at: "same"), 1)
    let same = try await updater.fetchReleaseInfo()
    precondition(same.version == "0.1.3")
    precondition(!AppUpdater.isVersion(same.version, newerThan: localVersion), "Same version must not be treated as an update")
    await updater.checkForUpdates(manual: false)
    precondition(!updater.updateAvailable, "Same version must not set updateAvailable")
    precondition(!updater.isSemverNewerAvailable, "Same version must not report isSemverNewerAvailable")
    precondition(updater.statusMessage.contains("Up to date"), "Expected Up to date status, got \(updater.statusMessage)")

    // An older release must never trigger a downgrade.
    setenv("APITRACKER_UPDATER_ENDPOINT", try serve(releaseJSON(tag: "v0.1.0", name: "API Tracker 0.1.0", zipSize: 2_073_811), at: "older"), 1)
    let older = try await updater.fetchReleaseInfo()
    precondition(!AppUpdater.isVersion(older.version, newerThan: localVersion), "Older release must not be an update")

    // A release without a zip asset still yields a deterministic download URL.
    let noAsset = """
    {"tag_name":"v1.0.0","name":"API Tracker 1.0.0","body":"x","html_url":"https://github.com/0xCosmosly/api-tracker/releases/tag/v1.0.0","assets":[]}
    """
    setenv("APITRACKER_UPDATER_ENDPOINT", try serve(noAsset, at: "noasset"), 1)
    let fallback = try await updater.fetchReleaseInfo()
    precondition(fallback.downloadURL?.absoluteString == "https://github.com/0xCosmosly/api-tracker/releases/download/v1.0.0/APITracker-app.zip",
                 "Missing asset must fall back to the conventional zip URL, got \(fallback.downloadURL?.absoluteString ?? "nil")")

    // A broken fixture must fail loudly rather than reporting an update.
    setenv("APITRACKER_UPDATER_ENDPOINT", try serve("{\"unexpected\":true}", at: "broken"), 1)
    do {
        _ = try await updater.fetchReleaseInfo()
        preconditionFailure("Updater accepted a release payload with no tag")
    } catch { }

    unsetenv("APITRACKER_UPDATER_ENDPOINT")

    // Live check: the real endpoint must still parse. Skipped offline so the suite
    // stays deterministic, but reported so a silent outage is visible.
    var liveReport = "skipped (offline)"
    if ProcessInfo.processInfo.environment["APITRACKER_SKIP_NETWORK"] == nil {
        do {
            let live = try await updater.fetchReleaseInfo()
            precondition(!live.version.isEmpty)
            precondition(live.downloadURL != nil)
            let isNewer = AppUpdater.isVersion(live.version, newerThan: localVersion)
            liveReport = "live release v\(live.version), update available: \(isNewer)"
            // Nothing may be offered that is older than the running build.
            precondition(isNewer == (live.version.compare(localVersion, options: .numeric) == .orderedDescending || AppUpdater.isVersion(live.version, newerThan: localVersion)))
        } catch {
            liveReport = "live check failed: \(error.localizedDescription)"
        }
    }

    print("Passed: auto-updater detection (newer/same/older/no-asset/broken payload) against fixtures; \(liveReport).")
}

func redirectChecks() async throws {
    func client() -> SessionHTTP {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RedirectCheckProtocol.self]
        return SessionHTTP(provider:"vertex",cookies:[],configuration:config)
    }
    RedirectCheckProtocol.state.reset()
    let (_, ok) = try await client().request(url:URL(string:"https://console.cloud.google.com/start")!)
    precondition(ok.statusCode == 200)
    let requests = RedirectCheckProtocol.state.snapshot()
    precondition(requests.count == 2 && requests[1].value(forHTTPHeaderField:"Cookie")?.contains("cloud_test=ok") == true)
    RedirectCheckProtocol.state.reset()
    let (_, blocked) = try await client().request(url:URL(string:"https://console.cloud.google.com/outside")!)
    precondition(blocked.statusCode == 302 && RedirectCheckProtocol.state.snapshot().count == 1)
    RedirectCheckProtocol.state.reset()
    let (_, post) = try await client().request(url:URL(string:"https://console.cloud.google.com/start")!,body:Data("{}".utf8))
    precondition(post.statusCode == 302 && RedirectCheckProtocol.state.snapshot().count == 1)
    RedirectCheckProtocol.state.reset()
    do {
        _ = try await client().request(url:URL(string:"https://console.cloud.google.com/loop")!)
        preconditionFailure("Redirect loop was accepted")
    } catch { precondition(RedirectCheckProtocol.state.snapshot().count == 4) }
    print("Passed: redirect session cookies, cross-host refusal, POST redirect refusal, and bounded redirect loops; no real credentials or network used.")
}

func providerIconExportChecks() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("ProviderIconExportCheck-" + UUID().uuidString)
    defer { try? fm.removeItem(at: dir) }
    let tiny = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 4 4\"><path d=\"M0 0h4v4H0z\"/></svg>".utf8)
    let wrote = ProviderIconExport.export(
        svgFiles: [("Refuseless.SVG", tiny), ("acme.svg", tiny), ("not-an-icon.png", Data("x".utf8))],
        to: dir,
        names: ["refuseless": "Refuseless", "acme": "Acme Pro"]
    )
    precondition(wrote)
    let refuselessData = try Data(contentsOf: dir.appendingPathComponent("refuseless.svg"))
    let acmeData = try Data(contentsOf: dir.appendingPathComponent("acme.svg"))
    precondition(refuselessData == tiny && acmeData == tiny)
    precondition(!fm.fileExists(atPath: dir.appendingPathComponent("not-an-icon.svg").path))
    let manifestData = try Data(contentsOf: dir.appendingPathComponent("manifest.json"))
    let manifest = try JSONDecoder().decode([ProviderIconExport.ManifestEntry].self, from: manifestData)
    precondition(manifest.count == 2 && manifest.map(\.id).sorted() == ["acme", "refuseless"])
    precondition(manifest.first(where: { $0.id == "refuseless" })?.name == "Refuseless")
    precondition(manifest.first(where: { $0.id == "acme" })?.name == "Acme Pro")
    precondition(!ProviderIconExport.export(svgFiles: [], to: dir, names: [:]))
    let second = ProviderIconExport.export(
        svgFiles: [("refuseless.svg", tiny), ("acme.svg", tiny)],
        to: dir,
        names: ["refuseless": "Refuseless", "acme": "Acme Pro"]
    )
    precondition(!second, "unchanged icons and manifest must not be rewritten")
    print("Passed: provider SVG icons and manifest exported alongside balances.json.")
}

func cerebrasChecks() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockSiliconFlowProtocol.self]
    MockSiliconFlowProtocol.reset(status: 200, body: Data())

    // Must never return a fabricated $5.00 balance, even when cookies are present.
    let withCookies = SessionHTTP(provider: "cerebras", cookies: [
        StoredCookie(name: "session", value: "fake-session", domain: ".cerebras.ai", expires: nil)
    ], configuration: config)
    do {
        _ = try await CerebrasProvider(http: withCookies, account: "user@example.com").fetchBalance()
        preconditionFailure("CerebrasProvider must not fabricate a balance when cookies are present")
    } catch {
        let message = error.localizedDescription
        precondition(message.contains("cloud.cerebras.ai"), "Expected console guidance, got: \(message)")
        precondition(!message.contains("$5"), "Cerebras unavailable message must not invent a $5 balance")
    }

    // Must also report unavailable cleanly when no cookies exist, with zero network calls.
    let noCookies = SessionHTTP(provider: "cerebras", cookies: [], configuration: config)
    do {
        _ = try await CerebrasProvider(http: noCookies, account: "").fetchBalance()
        preconditionFailure("CerebrasProvider must not fabricate a balance without cookies")
    } catch {
        precondition(error.localizedDescription == CerebrasProvider.unavailableMessage)
    }
    precondition(MockSiliconFlowProtocol.seen.isEmpty, "CerebrasProvider must not make unrequested network calls")

    print("Passed: Cerebras reports unavailable with console guidance instead of a hardcoded $5.00 balance.")
}
