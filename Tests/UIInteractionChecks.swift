import AppKit
import SwiftUI

/// Serves a legacy custom provider's endpoint so the test can prove a custom
/// balance keeps using its own host even when its id matches a built-in provider.
final class ShadowDynamicProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var seen: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "legacy.example" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.seen.append(request)
        let body = Data(#"{"balance":4.25}"#.utf8)
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct UIInteractionChecks {
    /// These checks deliberately rewrite configs, vault files, and balances. They
    /// must never touch the live home directory when someone runs the binary
    /// directly instead of through `check.command`.
    private static func requireIsolatedTestEnvironment() {
        let env = ProcessInfo.processInfo.environment
        let keys = [
            "APITRACKER_VAULT_DIR",
            "APITRACKER_DATA_DIR",
            "APITRACKER_ICLOUD_DIR",
            "APITRACKER_SCRIPTABLE_DIR",
        ]
        let tempRoots = ["/tmp", "/private/tmp", "/var/folders", "/private/var/folders"]
        for key in keys {
            guard let path = env[key], !path.isEmpty else {
                FileHandle.standardError.write(Data("Refusing to run destructive UI checks: \(key) is not set. Run ./check.command so the tests use a temporary sandbox.\n".utf8))
                exit(2)
            }
            let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
            guard tempRoots.contains(where: { resolved == $0 || resolved.hasPrefix($0 + "/") }) else {
                FileHandle.standardError.write(Data("Refusing to run destructive UI checks: \(key)=\(path) is outside a temporary directory. Run ./check.command.\n".utf8))
                exit(2)
            }
        }
    }

    @MainActor static func main() async throws {
        requireIsolatedTestEnvironment()
        _ = NSApplication.shared
        let app = APITrackerApp()
        app.setSortMode(.manual)
        // Start from a known sync state: an earlier aborted run can leave the
        // toggle persisted as on, which would insert the Sync tab and shift
        // every positional assertion below.
        app.setICloudSyncEnabled(false)
        app.balances = Balance.initial

        // Billing/dashboard links for native providers must use their curated
        // destinations, not AFM's synthesized https://<name>.ai fallback.
        for (id, expected) in [
            ("openrouter", OpenRouterProvider.dashboardURL),
            ("deepseek", DeepSeekProvider.dashboardURL),
            ("xai", XAIProvider.dashboardURL),
            ("fal", FALProvider.dashboardURL),
            ("moonshot", MoonshotProvider.dashboardURL),
            ("siliconflow", SiliconFlowProvider.dashboardURL),
            ("together", TogetherProvider.dashboardURL),
            ("yeta", YetaProvider.dashboardURL),
            ("unaligned", UnalignedProvider.dashboardURL)
        ] {
            guard let balance = Balance.initial.first(where: { $0.id == id }) else {
                preconditionFailure("Balance.initial missing \(id)")
            }
            let actual = app.billingURL(balance).absoluteString
            precondition(actual == expected, "\(id) dashboard URL was \(actual), expected \(expected)")
        }
        let dashboardMeta = AFMProviderExtractor.resolveProvider(named: "DeepSeek")
        precondition(dashboardMeta.dashboardURL != DeepSeekProvider.dashboardURL,
                     "Fixture precondition: AFM should synthesize the wrong dashboard for DeepSeek")

        // Settings shows every section together, provider picker popularity order, and custom-provider URL entry.
        let popularityOrder = Balance.sortedByPopularity(Balance.initial).map(\.id)
        precondition(popularityOrder.count == Balance.initial.count)
        precondition(Set(popularityOrder) == Set(Balance.initial.map(\.id)))
        precondition(popularityOrder.first == "openrouter", "Select Providers must put the most popular provider first")
        let pickerSheet = ManageProvidersSheet(app: app)
        precondition(pickerSheet.filteredProviders.map(\.id) == popularityOrder,
                     "Select Providers to Add must list providers in popularity order")
        let onboardingPicker = OnboardingView(app: app, onFinish: {})
        precondition(onboardingPicker.filteredProviders.map(\.id) == popularityOrder,
                     "Select Providers to Monitor must list providers in popularity order")
        let selectedDeepSeek = OnboardingView.prioritizeSelected(
            Balance.sortedByPopularity(Balance.initial),
            selectedIDs: ["deepseek"],
            selectionOrder: ["deepseek"]
        )
        precondition(selectedDeepSeek.first?.id == "deepseek",
                     "Selecting a provider in onboarding must move it to the top of the list")
        let recentSelections = OnboardingView.prioritizeSelected(
            Balance.sortedByPopularity(Balance.initial),
            selectedIDs: ["deepseek", "fal"],
            selectionOrder: ["fal", "deepseek"]
        )
        precondition(Array(recentSelections.prefix(2).map(\.id)) == ["fal", "deepseek"],
                     "Onboarding selections must stay pinned at the top, newest first")
        precondition(AFMProviderExtractor.normalizedProviderURL("venice.ai/settings/api")?.absoluteString == "https://venice.ai/settings/api")
        precondition(AFMProviderExtractor.normalizedProviderURL("https://venice.ai/settings/api")?.absoluteString == "https://venice.ai/settings/api")
        precondition(AFMProviderExtractor.normalizedProviderURL("") == nil)
        precondition(AFMProviderExtractor.normalizedProviderURL("https://") == nil)
        precondition(AFMProviderExtractor.normalizedProviderURL("file:///tmp/provider") == nil)

        let view = MergedMenuView(app: app)
        app.mergedMenuView = view
        view.updateProviders(app.balances)
        let tabs = view.tabs
        precondition(tabs.acceptsFirstMouse(for: nil))
        for _ in 0..<100 {
            for (index, button) in tabs.buttons.enumerated() {
                // Text, icon, and empty tab padding all belong to the same hit target.
                for point in [NSPoint(x: button.frame.midX, y: button.frame.midY), NSPoint(x: button.frame.minX + 1, y: button.frame.minY + 1), NSPoint(x: button.frame.maxX - 1, y: button.frame.maxY - 1)] {
                    tabs.press(at: point); tabs.release(at: point)
                    precondition(app.mergedProvider == tabs.items[index].id)
                    precondition(tabs.buttons[index].state == .on)
                }
                let selected = app.mergedProvider
                // A drag released elsewhere must not activate a different provider.
                tabs.press(at: NSPoint(x: button.frame.midX, y: button.frame.midY))
                tabs.release(at: NSPoint(x: -10, y: -10))
                precondition(app.mergedProvider == selected)
                tabs.release(at: NSPoint(x: button.frame.midX, y: button.frame.midY))
                precondition(app.mergedProvider == selected)
            }
        }
        tabs.buttons[0].performClick(nil)
        precondition(app.mergedProvider == "overview")
        tabs.buttons[1].performClick(nil)
        precondition(app.mergedProvider == "vertex")
        if let mergedBtn = app.items.first(where: { $0.autosaveName == "merged" })?.button {
            precondition(mergedBtn.title == (app.activeBalances.first(where: { $0.id == "vertex" })?.percentageLabel ?? "—"))
        }
        tabs.buttons[2].performClick(nil)
        precondition(app.mergedProvider == "fireworks")
        if let mergedBtn = app.items.first(where: { $0.autosaveName == "merged" })?.button {
            precondition(mergedBtn.title == (app.activeBalances.first(where: { $0.id == "fireworks" })?.percentageLabel ?? "—"))
        }
        precondition(view.tabs === tabs, "Provider switch replaced the live click target")

        // The Sync tab exists only while iCloud sync is on, and sits immediately
        // right of Overview so it never displaces a provider tab's position.
        let syncOffIDs = tabs.items.map(\.id)
        precondition(!syncOffIDs.contains("sync"), "Sync tab must be absent while sync is off")
        app.setICloudSyncEnabled(true)
        view.refresh()
        let syncOnIDs = view.tabs.items.map(\.id)
        precondition(syncOnIDs.count == syncOffIDs.count + 1, "Enabling sync must add exactly one tab")
        precondition(syncOnIDs.prefix(2) == ["overview", "sync"], "Sync tab must sit immediately right of Overview, got \(syncOnIDs.prefix(3))")
        precondition(Array(syncOnIDs.dropFirst(2)) == Array(syncOffIDs.dropFirst()), "Enabling sync must not reorder provider tabs")
        app.selectMergedProvider("sync")
        precondition(app.mergedProvider == "sync")
        precondition(view.tabs.selectedID == "sync")
        // Turning sync off while the Sync tab is selected must fall back to Overview.
        app.setICloudSyncEnabled(false)
        view.refresh()
        precondition(app.mergedProvider == "overview", "Disabling sync must fall back to Overview, got \(app.mergedProvider)")
        precondition(!view.tabs.items.map(\.id).contains("sync"), "Sync tab must disappear when sync is disabled")

        // Restore the provider selection this flow had before the Sync-tab test,
        // so the card-height guard below measures the same card as before.
        app.selectMergedProvider("fireworks")
        view.refresh()

        let reps = BrandMark.image().representations.compactMap { $0 as? NSBitmapImageRep }
        precondition(reps.map(\.pixelsWide) == [18, 36, 54] && BrandMark.image().isTemplate)
        // The brand mark must stay a clean symmetric arch: guard against stray
        // one-sided pixels at the open ends (e.g. the old right-side tick).
        if let retinaMark = reps.last {
            var asymmetricPixels = 0
            for y in 0..<retinaMark.pixelsHigh {
                for x in 0..<retinaMark.pixelsWide / 2 {
                    let left = retinaMark.colorAt(x: x, y: y)!.alphaComponent
                    let right = retinaMark.colorAt(x: retinaMark.pixelsWide - 1 - x, y: y)!.alphaComponent
                    if abs(left - right) > 0.25 { asymmetricPixels += 1 }
                }
            }
            precondition(asymmetricPixels == 0, "Brand mark must stay a symmetric arch, found \(asymmetricPixels) asymmetric pixel pairs")
        }
        for (provider, rep) in [("mark", reps[0])] + ["overview", "vertex", "fireworks", "crowbot", "aistudio", "cerebras", "refuseless", "lutheos"].flatMap({ id in ProviderIcon.image(id).representations.compactMap { rep in (id, rep as! NSBitmapImageRep) } }) {
            var xs: [Int] = [], ys: [Int] = []
            for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide {
                if rep.colorAt(x: x, y: y)!.alphaComponent > 0.4 { xs.append(x); ys.append(y) }
            }}
            precondition(!xs.isEmpty && xs.max()! - xs.min()! > rep.pixelsWide * 7 / 10)
            let minH = (provider == "fireworks" || provider == "refuseless" || provider == "lutheos") ? rep.pixelsHigh * 35 / 100 : rep.pixelsHigh * 6 / 10
            precondition(!ys.isEmpty && ys.max()! - ys.min()! > minH, "Retina brand clipped by a mixed AppKit/CoreGraphics transform")
        }
        precondition(view.frame.height <= tabs.frame.height + 200, "Merged menu retained the empty credits footer: view \(view.frame.height) vs tabs \(tabs.frame.height)")

        // Test removeProvider and addProvider
        let initialCount = app.balances.count
        app.selectMergedProvider("refuseless")
        precondition(app.mergedProvider == "refuseless")
        app.removeProvider(id: "refuseless")
        precondition(app.balances.count == initialCount - 1)
        precondition(!app.balances.contains(where: { $0.id == "refuseless" }))
        precondition(app.mergedProvider == "overview", "Removed active provider did not reset to overview")
        precondition(UserDefaults.standard.stringArray(forKey: "RemovedProviders")?.contains("refuseless") == true)

        let refuselessInitial = Balance.initial.first(where: { $0.id == "refuseless" })!
        app.addProvider(refuselessInitial)
        precondition(app.balances.count == initialCount)
        precondition(app.balances.contains(where: { $0.id == "refuseless" }))
        precondition(UserDefaults.standard.stringArray(forKey: "RemovedProviders")?.contains("refuseless") == false)

        // Manual reordering must move the row and persist the new order.
        app.setSortMode(.manual)
        app.balances = [
            Balance(id: "alpha", name: "Alpha", baseline: 0, remaining: 0, updated: .distantPast, account: ""),
            Balance(id: "beta", name: "Beta", baseline: 0, remaining: 0, updated: .distantPast, account: ""),
            Balance(id: "gamma", name: "Gamma", baseline: 0, remaining: 0, updated: .distantPast, account: "")
        ]
        app.moveProvider(from: 2, to: 0)
        precondition(app.balances.map(\.id) == ["gamma", "alpha", "beta"], "moveProvider up produced \(app.balances.map(\.id))")
        app.moveProvider(from: 0, to: 2)
        precondition(app.balances.map(\.id) == ["alpha", "beta", "gamma"], "moveProvider down produced \(app.balances.map(\.id))")
        app.moveProviderUp(index: 2)
        precondition(app.balances.map(\.id) == ["alpha", "gamma", "beta"])
        app.moveProviderDown(index: 0)
        precondition(app.balances.map(\.id) == ["gamma", "alpha", "beta"])
        // The saved file must keep the manual order rather than a computed one.
        if let saved = try? JSONDecoder().decode([Balance].self, from: Data(contentsOf: app.dataURL)) {
            precondition(saved.map(\.id) == ["gamma", "alpha", "beta"], "Saved order was \(saved.map(\.id))")
        }
        app.balances = Balance.initial
        app.setSortMode(.manual)
        view.updateProviders(app.balances)

        // A provider whose mask PNG is missing must still render its real mark from
        // vector geometry. This is what an older build shows when a newer provider
        // list arrives over iCloud, and it must never degrade to a letter monogram.
        for provider in ["unaligned", "yeta", "heimdallm"] {
            precondition(ProviderMarkGeometry.mark(for: provider) != nil, "\(provider) must have vector geometry")
            let vector = ProviderMarkGeometry.image(for: provider, pixels: 54)
            precondition(vector != nil, "\(provider) vector mask failed to render")
            guard let cg = vector else { continue }
            precondition(cg.width == 54 && cg.height == 54)
            // The drawn mark must be inset from the edges and actually cover pixels.
            guard let rep = NSBitmapImageRep(cgImage: cg) as NSBitmapImageRep? else { continue }
            var opaque = 0
            var minX = cg.width, maxX = 0, minY = cg.height, maxY = 0
            for y in 0..<cg.height {
                for x in 0..<cg.width where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
                    opaque += 1
                    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                }
            }
            precondition(opaque > 100, "\(provider) vector mask is empty")
            precondition(minX > 0 && minY > 0 && maxX < cg.width - 1 && maxY < cg.height - 1,
                         "\(provider) vector mask touches the canvas edge")
            // And the icon pipeline must accept it as a real mask, not a monogram.
            precondition(ProviderIcon.hasMask(for: provider), "\(provider) must resolve to a mask")
        }
        // Providers without geometry still fall back to a monogram rather than crashing.
        precondition(ProviderMarkGeometry.mark(for: "definitely-not-a-provider") == nil)

        // Status items must be stable handles. Thaw/Bartender/Ice anchor their own
        // layout to each item, so a reorder must reuse the existing items instead of
        // recreating them, and titles must follow identity rather than array index.
        app.setMergeIcons(false)
        app.balances = [
            Balance(id: "alpha", name: "Alpha", baseline: 100, remaining: 90, updated: Date(), account: ""),
            Balance(id: "beta", name: "Beta", baseline: 100, remaining: 50, updated: Date(), account: ""),
            Balance(id: "gamma", name: "Gamma", baseline: 100, remaining: 10, updated: Date(), account: "")
        ]
        app.configureStatusItems()
        let before = app.items
        precondition(before.compactMap { $0.autosaveName } == ["alpha", "beta", "gamma"], "Status items were \(before.compactMap { $0.autosaveName })")
        let titlesBefore = Dictionary(uniqueKeysWithValues: before.map { ($0.autosaveName ?? "", $0.button?.title ?? "") })
        precondition(titlesBefore["alpha"] == "90%" && titlesBefore["beta"] == "50%" && titlesBefore["gamma"] == "10%", "Titles were \(titlesBefore)")

        app.moveProvider(from: 2, to: 0)   // gamma, alpha, beta
        let after = app.items
        precondition(after.count == before.count)
        precondition(zip(after, before).allSatisfy { $0 === $1 }, "Reorder recreated the status items, which breaks menu bar managers")
        let titlesAfter = Dictionary(uniqueKeysWithValues: after.map { ($0.autosaveName ?? "", $0.button?.title ?? "") })
        precondition(titlesAfter == titlesBefore, "Titles no longer match their provider after a reorder: \(titlesAfter)")

        // Even if the item array is in a different order than the provider list,
        // each button keeps its own provider's percentage.
        app.items = Array(after.reversed())
        app.balances[0].remaining = 1   // gamma now 1%
        app.updateTitles()
        let titlesShuffled = Dictionary(uniqueKeysWithValues: app.items.map { ($0.autosaveName ?? "", $0.button?.title ?? "") })
        precondition(titlesShuffled["gamma"] == "1%", "Gamma title was \(titlesShuffled["gamma"] ?? "nil")")
        precondition(titlesShuffled["alpha"] == "90%" && titlesShuffled["beta"] == "50%", "Shuffled titles were \(titlesShuffled)")
        app.items = after
        app.setMergeIcons(true)

        app.balances = Balance.initial
        app.setSortMode(.manual)
        view.updateProviders(app.balances)

        // Test provider tab gauge tracking and shrinking with less tokens
        let fwIndex = tabs.items.firstIndex(where: { $0.id == "fireworks" })!
        if let fwIdxInBalances = app.balances.firstIndex(where: { $0.id == "fireworks" }) {
            app.balances[fwIdxInBalances].baseline = 100
            app.balances[fwIdxInBalances].remaining = 42.0
            view.updateProviders(app.balances)
            let updatedFwPercent = tabs.items[fwIndex].percent
            precondition(updatedFwPercent == 42.0, "Provider tab bar percent did not update with remaining tokens")
            let fwButton = tabs.buttons[fwIndex] as! ProviderTabButton
            precondition(fwButton.tabItem.percent == 42.0, "Provider tab button did not receive updated percent")

            // Lower tokens even further
            app.balances[fwIdxInBalances].remaining = 5.0
            view.updateProviders(app.balances)
            precondition(tabs.items[fwIndex].percent == 5.0, "Provider tab percent did not shrink with less tokens")
            precondition(fwButton.tabItem.percent == 5.0)
        }

        // Test OverviewCardContent totalUsdRemaining calculation includes Refuseless as dollars
        if let rIdx = app.balances.firstIndex(where: { $0.id == "refuseless" }) {
            app.balances[rIdx].baseline = 100
            app.balances[rIdx].remaining = 50.0
            let overviewContent = OverviewCardContent(app: app)
            precondition(!overviewContent.totalSummaryText.contains("credits"), "Overview total must not count credits")
            precondition(overviewContent.totalUsdRemaining >= 50.0, "Overview total USD must include Refuseless dollar amount")

            // Test 1-account overview percentage matching provider percentageLabel
            let savedBalances = app.balances
            let singleBal = Balance(id: "refuseless", name: "Refuseless", baseline: 25.0, remaining: 0.73313, updated: Date(), account: "user@example.com", live: true)
            app.balances = [singleBal]
            let singleOverview = OverviewCardContent(app: app)
            precondition(singleOverview.aggregatePercentText == singleBal.percentageLabel, "Single account aggregate percent (\(singleOverview.aggregatePercentText)) must match provider percentageLabel (\(singleBal.percentageLabel))")
            precondition(singleOverview.aggregatePercentText == "2%", "Expected 2% for 0.73/25, got \(singleOverview.aggregatePercentText)")
            app.balances = savedBalances
        }

        // Test menu item ordering and titles in merged menu
        let mergedMenu = NSMenu()
        mergedMenu.identifier = NSUserInterfaceItemIdentifier("merged")
        app.menuWillOpen(mergedMenu)
        let mergedTitles = mergedMenu.items.map(\.title)
        guard let mDashIdx = mergedTitles.firstIndex(of: "Dashboard…"),
              let mRefIdx = mergedTitles.firstIndex(of: "Refresh"),
              let mRefAllIdx = mergedTitles.firstIndex(of: "Refresh All"),
              let mLoginIdx = mergedTitles.firstIndex(of: "Start at Login"),
              let mSettingsIdx = mergedTitles.firstIndex(of: "Settings…") else {
            preconditionFailure("Merged menu missing expected items: \(mergedTitles)")
        }
        precondition(mDashIdx < mRefIdx, "Dashboard must be above Refresh in merged menu")
        precondition(mRefIdx < mRefAllIdx, "Refresh must be above Refresh All in merged menu")
        precondition(mRefAllIdx < mLoginIdx, "Refresh All must be above Start at Login in merged menu")
        precondition(mLoginIdx < mSettingsIdx, "Start at Login must be above Settings in merged menu")

        // Test menu item ordering and details in separated menu
        let sepMenu = NSMenu()
        sepMenu.identifier = NSUserInterfaceItemIdentifier("vertex")
        app.menuWillOpen(sepMenu)
        let sepTitles = sepMenu.items.map(\.title)
        guard let sDashIdx = sepTitles.firstIndex(of: "Dashboard…"),
              let sRefIdx = sepTitles.firstIndex(of: "Refresh"),
              let sRefAllIdx = sepTitles.firstIndex(of: "Refresh All"),
              let sLoginIdx = sepTitles.firstIndex(of: "Start at Login"),
              let sSettingsIdx = sepTitles.firstIndex(of: "Settings…") else {
            preconditionFailure("Separated menu missing expected items: \(sepTitles)")
        }
        precondition(sDashIdx < sRefIdx, "Dashboard must be above Refresh in separated menu")
        precondition(sRefIdx < sRefAllIdx, "Refresh must be above Refresh All in separated menu")
        precondition(sRefAllIdx < sLoginIdx, "Refresh All must be above Start at Login in separated menu")
        precondition(sLoginIdx < sSettingsIdx, "Start at Login must be above Settings in separated menu")
        precondition(!sepTitles.contains("Usage Details"), "Usage Details menu item must be removed")

        // Test AFM on-device provider extraction
        let curlSample = "curl 'https://api.groq.com/openai/v1/models' -H 'Authorization: Bearer gsk_test'"
        let draftFromCurl = try AFMProviderExtractor.extract(from: curlSample)
        precondition(draftFromCurl.name == "Groq", "AFM did not extract Groq name from cURL")
        precondition(draftFromCurl.cookieDomain == "groq.com", "AFM did not extract groq.com domain")
        precondition(draftFromCurl.authHeader == "Bearer gsk_test", "AFM did not extract Bearer token")

        let jsonSample = """
        {
            "object": "billing_info",
            "data": {
                "remaining_credits": 14.50
            },
            "currency": "USD"
        }
        """
        let draftFromJson = try AFMProviderExtractor.extract(from: jsonSample)
        precondition(draftFromJson.jsonPath == "data.remaining_credits", "AFM did not locate data.remaining_credits")
        precondition(draftFromJson.detectedBalance == 14.50, "AFM did not extract 14.50 balance")
        precondition(draftFromJson.baseline == 15.0, "AFM did not infer $15 tier for $14.50")

        // Test dynamic custom provider registration
        let customCountBefore = app.balances.count
        app.addCustomProvider(draftFromCurl)
        precondition(app.balances.count == customCountBefore + 1)
        guard let addedCustom = app.balances.first(where: { $0.id == "groq" }) else {
            preconditionFailure("Custom provider 'groq' was not added")
        }
        precondition(addedCustom.name == "Groq")
        precondition(addedCustom.dynamicEndpoint == draftFromCurl.endpoint)
        precondition(addedCustom.dynamicAuthHeader == "Bearer gsk_test")
        precondition(app.isConnected("groq") == true)

        // Test monogram icon generation for custom provider
        let customIcon = ProviderIcon.image("groq")
        precondition(customIcon.representations.count >= 1, "Custom provider monogram icon has no representations")
        precondition(customIcon.isTemplate, "Custom provider menu bar icon must be a template so macOS can tint and dim it with the title")

        // Clean up custom provider
        app.removeProvider(id: "groq")
        precondition(app.balances.count == customCountBefore)

        // A legacy custom provider whose id later collided with a built-in
        // provider must keep using its own endpoint, auth header, and validation.
        let legacySnapshot = app.balances
        let legacyCustom = Balance(
            id: "openrouter",
            name: "Legacy OpenRouter",
            baseline: 10,
            remaining: 4.25,
            updated: Date(),
            account: "legacy.example",
            live: true,
            dynamicEndpoint: "https://legacy.example/balance",
            dynamicJsonPath: "balance",
            dynamicAuthHeader: "Bearer legacy-custom-token"
        )
        app.balances = [legacyCustom]
        precondition(legacyCustom.isCustomDynamicProvider && !legacyCustom.isNativeAPIKeyProvider)
        let legacyReading = Reading(provider: "openrouter", remaining: 4.25, currency: "USD", account: "legacy.example",
                                    url: "https://legacy.example/balance", expires: nil)
        precondition(ReadingValidation.valid(legacyReading, balances: [legacyCustom]),
                     "Custom provider sharing a built-in id must validate against its own endpoint")
        let builtInSourceReading = Reading(provider: "openrouter", remaining: 4.25, currency: "USD",
                                           account: OpenRouterProvider.defaultAccount, url: OpenRouterProvider.endpoint, expires: nil)
        precondition(!ReadingValidation.valid(builtInSourceReading, balances: [legacyCustom]),
                     "Custom provider sharing a built-in id must not accept the built-in source")
        ShadowDynamicProtocol.seen = []
        let legacyConfig = URLSessionConfiguration.ephemeral
        legacyConfig.protocolClasses = [ShadowDynamicProtocol.self]
        let legacyHTTP = SessionHTTP(provider: "openrouter", cookies: [], dynamicHost: "legacy.example", configuration: legacyConfig)
        let legacyFetched = try await app.fetch("openrouter", client: legacyHTTP)
        precondition(legacyFetched.provider == "openrouter" && abs(legacyFetched.remaining - 4.25) < 0.000001)
        precondition(ShadowDynamicProtocol.seen.count == 1 && ShadowDynamicProtocol.seen[0].url?.host == "legacy.example")
        precondition(ShadowDynamicProtocol.seen[0].value(forHTTPHeaderField: "Authorization") == "Bearer legacy-custom-token")
        do {
            _ = try await legacyHTTP.request(url: URL(string: OpenRouterProvider.endpoint)!)
            preconditionFailure("Custom provider client accepted a built-in provider endpoint")
        } catch { }
        precondition(ShadowDynamicProtocol.seen.count == 1)
        app.balances = legacySnapshot

        // Test Venice AI extraction and registration
        let veniceURLSample = "https://venice.ai/settings/api"
        let draftVenice = try AFMProviderExtractor.extract(from: veniceURLSample)
        precondition(draftVenice.name == "Venice AI", "Venice AI name not detected")
        precondition(draftVenice.endpoint == "https://api.venice.ai/api/v1/billing/balance", "Venice endpoint not detected")
        precondition(draftVenice.jsonPath == "balances.usd", "Venice balances.usd path not detected")
        precondition(draftVenice.cookieDomain == "venice.ai", "Venice cookie domain not detected")
        precondition(draftVenice.detectedBalance == 0.0, "Venice draft balance from URL should default to 0.0, got \(draftVenice.detectedBalance)")

        let veniceJSONSample = """
        {
            "canConsume": true,
            "consumptionCurrency": "USD",
            "balances": {
                "usd": 3.50,
                "diem": 100.0,
                "bundledCredits": 0.0,
                "earnedCredits": 0.0
            },
            "diemEpochAllocation": 100.0
        }
        """
        let draftVeniceJSON = try AFMProviderExtractor.extract(from: "curl 'https://api.venice.ai/api/v1/billing/balance' -H 'Authorization: Bearer venice_admin_key_123'\n" + veniceJSONSample)
        precondition(draftVeniceJSON.name == "Venice AI")
        precondition(draftVeniceJSON.detectedBalance == 3.50, "Venice USD balance 3.50 not extracted, got \(draftVeniceJSON.detectedBalance)")
        precondition(draftVeniceJSON.jsonPath == "balances.usd", "Venice JSON path not balances.usd")
        precondition(draftVeniceJSON.baseline == 5.0, "Venice baseline 5.0 not inferred, got \(draftVeniceJSON.baseline)")
        precondition(draftVeniceJSON.authHeader == "Bearer venice_admin_key_123", "Venice Bearer token not extracted")

        // Test Venice AI with DIEM consumption
        let veniceDiemJSONSample = """
        {
            "canConsume": true,
            "consumptionCurrency": "DIEM",
            "balances": {
                "usd": 0.0,
                "diem": 75.0,
                "bundledCredits": 0.0,
                "earnedCredits": 0.0
            },
            "diemEpochAllocation": 100.0
        }
        """
        let draftVeniceDiem = try AFMProviderExtractor.extract(from: veniceDiemJSONSample)
        precondition(draftVeniceDiem.name == "Venice AI")
        precondition(draftVeniceDiem.detectedBalance == 75.0, "Venice DIEM balance 75.0 not extracted, got \(draftVeniceDiem.detectedBalance)")
        precondition(draftVeniceDiem.jsonPath == "balances.diem", "Venice JSON path not balances.diem")
        precondition(draftVeniceDiem.baseline == 100.0, "Venice epoch baseline 100.0 not extracted, got \(draftVeniceDiem.baseline)")

        // Test Venice AI with $0 USD balance
        let veniceZeroJSONSample = """
        {
            "canConsume": true,
            "consumptionCurrency": "USD",
            "balances": {
                "usd": 0.0,
                "diem": 100.0,
                "bundledCredits": 0.0,
                "earnedCredits": 0.0
            },
            "diemEpochAllocation": 100.0
        }
        """
        let draftVeniceZero = try AFMProviderExtractor.extract(from: veniceZeroJSONSample)
        precondition(draftVeniceZero.name == "Venice AI")
        precondition(draftVeniceZero.detectedBalance == 0.0, "Venice $0 balance should be 0.0, got \(draftVeniceZero.detectedBalance)")
        precondition(draftVeniceZero.jsonPath == "balances.usd", "Venice $0 balance path should be balances.usd")
        precondition(draftVeniceZero.baseline == 0.0, "Venice baseline for $0 balance should be 0.0, got \(draftVeniceZero.baseline)")

        app.addCustomProvider(draftVeniceZero)
        guard let veniceZeroBal = app.balances.first(where: { $0.id == "venice" }) else {
            preconditionFailure("Venice AI $0 balance was not added")
        }
        precondition(veniceZeroBal.remaining == 0.0)
        precondition(veniceZeroBal.baseline == 0.0)
        app.removeProvider(id: "venice")

        app.addCustomProvider(draftVeniceJSON)
        guard let veniceBalance = app.balances.first(where: { $0.id == "venice" }) else {
            preconditionFailure("Venice AI was not added to balances")
        }
        precondition(veniceBalance.name == "Venice AI")
        precondition(veniceBalance.remaining == 3.50)
        precondition(veniceBalance.baseline == 5.0)
        precondition(veniceBalance.dynamicAuthHeader == "Bearer venice_admin_key_123")
        precondition(veniceBalance.live == true)
        precondition(app.isConnected("venice") == true)
        let veniceIcon = ProviderIcon.image("venice")
        precondition(veniceIcon.representations.count >= 1)
        precondition(veniceIcon.isTemplate)
        app.removeProvider(id: "venice")

        // Test autoAddProvider by provider name
        let (autoVeniceDraft, autoVeniceURL, _) = await AFMProviderExtractor.autoAddProvider(named: "Venice", openBrowser: false)
        precondition(autoVeniceDraft.name == "Venice AI", "autoAddProvider failed to resolve Venice AI")
        precondition(autoVeniceDraft.endpoint == "https://api.venice.ai/api/v1/billing/balance")
        precondition(autoVeniceDraft.jsonPath == "balances.usd")
        precondition(autoVeniceDraft.detectedBalance == 0.0, "autoVeniceDraft balance should be 0.0")
        precondition(autoVeniceDraft.baseline == 0.0, "autoVeniceDraft baseline should be 0.0")
        precondition(autoVeniceURL == "https://venice.ai/settings/api")

        let (autoGroqDraft, autoGroqURL, _) = await AFMProviderExtractor.autoAddProvider(named: "Groq", openBrowser: false)
        precondition(autoGroqDraft.name == "Groq")
        precondition(autoGroqURL == "https://console.groq.com/keys")

        let (autoOpenRouterDraft, autoOpenRouterURL, _) = await AFMProviderExtractor.autoAddProvider(named: "openrouter", openBrowser: false)
        precondition(autoOpenRouterDraft.name == "OpenRouter")
        precondition(autoOpenRouterURL == "https://openrouter.ai/credits")

        let (autoHeimdallmDraft, autoHeimdallmURL, _) = await AFMProviderExtractor.autoAddProvider(named: "Heimdallm", openBrowser: false)
        precondition(autoHeimdallmDraft.name == "Heimdallm")
        precondition(autoHeimdallmDraft.endpoint == "https://heimdallm.com/api/frontend/v1/credits")
        precondition(autoHeimdallmDraft.jsonPath == "balance.spendable")
        precondition(autoHeimdallmURL == "https://heimdallm.com/account?tab=credits")

        // Test URL-based custom-provider entry (the field replaced provider name).
        let (urlVeniceDraft, urlVeniceDashboard, _) = await AFMProviderExtractor.autoAddProvider(url: "https://venice.ai/settings/api", openBrowser: false)
        precondition(urlVeniceDraft.id == "venice" && urlVeniceDraft.name == "Venice AI")
        precondition(urlVeniceDraft.endpoint == "https://api.venice.ai/api/v1/billing/balance")
        precondition(urlVeniceDashboard == "https://venice.ai/settings/api")
        let (urlGroqDraft, urlGroqDashboard, _) = await AFMProviderExtractor.autoAddProvider(url: "console.groq.com/keys", openBrowser: false)
        precondition(urlGroqDraft.id == "groq" && urlGroqDraft.name == "Groq")
        precondition(urlGroqDashboard == "https://console.groq.com/keys")
        let (urlCustomDraft, urlCustomDashboard, _) = await AFMProviderExtractor.autoAddProvider(url: "https://billing.example.com/account", openBrowser: false)
        precondition(urlCustomDraft.id == "example" && urlCustomDraft.name == "Example")
        precondition(urlCustomDraft.cookieDomain == "example.com")
        precondition(urlCustomDraft.endpoint == "https://billing.example.com/account")
        precondition(urlCustomDashboard == "https://billing.example.com/account")


        // Test Heimdallm cycle-reference baseline handling:
        // A top-up with a server-derived cycle reference (new deposit + carryover)
        // sets the baseline exactly, even when a stale higher baseline exists.
        let hmTestBal = Balance(id: "heimdallm", name: "Heimdallm", baseline: 5.788, remaining: 0.354, updated: Date(), account: "user@heimdallm.com", live: true)
        let origBalances = app.balances
        app.balances = [hmTestBal]
        // Real-world shape: $5 deposited onto $0.35377301126 leftover; server
        // reports remaining 5.35377301126 and cycle reference 5.35377301126.
        // The stale 5.788 baseline (previous cycle) must be healed down to it.
        let hmTopUpReading = Reading(provider: "heimdallm", remaining: 5.35377301126, currency: "USD", account: "user@heimdallm.com", url: "https://heimdallm.com/api/frontend/v1/credits", expires: nil, reference: 5.35377301126)
        app.apply(hmTopUpReading)
        precondition(abs(app.balances[0].baseline - 5.35377301126) < 0.000001, "Heimdallm baseline must adopt the server cycle reference 5.35377301126, got \(app.balances[0].baseline)")
        precondition(abs((app.balances[0].cycleBaseline ?? 0) - 5.35377301126) < 0.000001, "Heimdallm must remember the cycle total after the ledger window scrolls past the deposit")
        precondition(app.balances[0].percentageLabel == "100%", "Heimdallm must be 100% right after top-up, got \(app.balances[0].percentageLabel)")

        // Spend-down refresh without a ledger-backed reference must preserve the
        // cycle baseline (5.35377301126), never revert to lifetime deposits.
        let hmSpendReading = Reading(provider: "heimdallm", remaining: 5.10, currency: "USD", account: "user@heimdallm.com", url: "https://heimdallm.com/api/frontend/v1/credits", expires: nil)
        app.apply(hmSpendReading)
        precondition(abs(app.balances[0].baseline - 5.35377301126) < 0.000001, "Heimdallm baseline must stay at 5.35377301126 during spend-down, got \(app.balances[0].baseline)")
        precondition(app.balances[0].percentageLabel == "95%", "Heimdallm must show 95% remaining for 5.10/5.35377301126, got \(app.balances[0].percentageLabel)")

        // Spend-down below the deposit amount must continue preserving the cycle baseline.
        let hmSub5Reading = Reading(provider: "heimdallm", remaining: 4.20, currency: "USD", account: "user@heimdallm.com", url: "https://heimdallm.com/api/frontend/v1/credits", expires: nil)
        app.apply(hmSub5Reading)
        precondition(abs(app.balances[0].baseline - 5.35377301126) < 0.000001, "Heimdallm baseline must stay static at 5.35377301126 even when balance drops <= 5.0, got \(app.balances[0].baseline)")
        precondition(app.balances[0].percentageLabel == "78%", "Heimdallm must show 78% remaining for 4.20/5.35377301126, got \(app.balances[0].percentageLabel)")

        // Credit hold release / micro-adjustment of +$0.02 must NOT trigger a phantom reload.
        let hmMicroReading = Reading(provider: "heimdallm", remaining: 4.225, currency: "USD", account: "user@heimdallm.com", url: "https://heimdallm.com/api/frontend/v1/credits", expires: nil)
        app.apply(hmMicroReading)
        precondition(abs(app.balances[0].baseline - 5.35377301126) < 0.000001, "Heimdallm baseline must stay static at 5.35377301126 on micro-adjustment, got \(app.balances[0].baseline)")
        precondition(app.balances[0].percentageLabel == "78%", "Heimdallm must show 78% remaining for 4.225/5.35377301126, got \(app.balances[0].percentageLabel)")

        // A fresh top-up with a new cycle reference must move the baseline again.
        let hmSecondTopUp = Reading(provider: "heimdallm", remaining: 9.20, currency: "USD", account: "user@heimdallm.com", url: "https://heimdallm.com/api/frontend/v1/credits", expires: nil, reference: 9.20)
        app.apply(hmSecondTopUp)
        precondition(abs(app.balances[0].baseline - 9.20) < 0.000001, "Heimdallm baseline must adopt the new cycle reference 9.20, got \(app.balances[0].baseline)")
        precondition(abs((app.balances[0].cycleBaseline ?? 0) - 9.20) < 0.000001, "Heimdallm must remember the new cycle total")
        precondition(app.balances[0].percentageLabel == "100%")

        // After the deposit scrolls out of the ledger window (reference nil),
        // the remembered cycle total keeps the gauge on the current cycle.
        let hmWindowScrolled = Reading(provider: "heimdallm", remaining: 8.90, currency: "USD", account: "user@heimdallm.com", url: "https://heimdallm.com/api/frontend/v1/credits", expires: nil)
        app.apply(hmWindowScrolled)
        precondition(abs(app.balances[0].baseline - 9.20) < 0.000001, "Remembered cycle baseline must survive the ledger window scrolling past the deposit, got \(app.balances[0].baseline)")
        precondition(app.balances[0].percentageLabel == "96%", "Heimdallm must show 96% remaining for 8.90/9.20, got \(app.balances[0].percentageLabel)")

        // No reference and no baseline: tier inference seeds the baseline once.
        app.balances = [Balance(id: "heimdallm", name: "Heimdallm", baseline: 0, remaining: 0, updated: .distantPast, account: "user@heimdallm.com", live: true)]
        app.apply(Reading(provider: "heimdallm", remaining: 4.96, currency: "USD", account: "user@heimdallm.com", url: "https://heimdallm.com/api/frontend/v1/credits", expires: nil))
        precondition(app.balances[0].baseline >= 4.96, "Uninitialised Heimdallm baseline must be seeded at or above remaining")
        app.balances = origBalances

        // Widget rows: every CodexBar provider with each of its limits. The newest
        // reading per provider wins across Macs, week-old readings are dropped,
        // and a named window that repeats the primary one is merged into it.
        let fleetNow = 1_000_000.0
        let fleet: [String: [String: Any]] = [
            "snap-claude-macA": ["provider": "claude", "fetchedAt": fleetNow - 600,
                                 "usage": ["primary": ["usedPercent": 23.0, "windowMinutes": 300, "resetsAt": fleetNow + 3600],
                                           "secondary": ["usedPercent": 10.0, "windowMinutes": 10080, "resetsAt": fleetNow + 86_400]]],
            "snap-claude-macB": ["provider": "claude", "fetchedAt": fleetNow - 7200,
                                 "usage": ["primary": ["usedPercent": 90.0, "windowMinutes": 300]]],
            "snap-antigravity-macA": ["provider": "antigravity", "fetchedAt": fleetNow - 60,
                                      "usage": ["primary": ["usedPercent": 0.0, "windowMinutes": 300, "resetsAt": fleetNow + 100],
                                                "extraRateWindows": [
                                                    ["title": "Gemini 5-hour", "window": ["usedPercent": 0.0, "windowMinutes": 300, "resetsAt": fleetNow + 100]],
                                                    ["title": "Gemini weekly", "window": ["usedPercent": 40.0, "windowMinutes": 10080, "resetsAt": fleetNow + 9000]]]]],
            "snap-codex-old": ["provider": "codex", "fetchedAt": fleetNow - 8 * 86_400,
                               "usage": ["primary": ["usedPercent": 5.0, "windowMinutes": 300]]]
        ]
        let rows = ICloudSync.codexBarProviderEntries(fleet: fleet, showUsed: false, now: fleetNow)
        precondition(rows.map { $0["provider"] as? String } == ["claude", "antigravity"], "Expected Claude then Antigravity, stale Codex dropped, got \(rows.map { $0["provider"] ?? "" })")
        let claudeLimits = rows[0]["limits"] as? [[String: Any]] ?? []
        precondition(claudeLimits.map { $0["label"] as? String } == ["5h", "Week"], "Claude limits must be 5h and Week")
        precondition(claudeLimits.first?["remainingPercent"] as? Double == 77.0, "Newest Claude reading (23% used) must win")
        let agLimits = rows[1]["limits"] as? [[String: Any]] ?? []
        precondition(agLimits.map { $0["label"] as? String } == ["5h", "Week"], "Repeated window must merge under its named title, got \(agLimits.map { $0["label"] ?? "" })")

        // When a provider puts its tightest window (Week) in `primary` or returns
        // slots out of order, limits must still render shortest-to-longest (5h · Week · Month).
        let reversedFleet: [String: [String: Any]] = [
            "snap-antigravity-week-first": ["provider": "antigravity", "fetchedAt": fleetNow,
                                            "usage": ["primary": ["usedPercent": 92.7, "windowMinutes": 10080, "resetsAt": fleetNow + 9000],
                                                      "extraRateWindows": [
                                                          ["title": "Gemini 5-hour", "window": ["usedPercent": 0.0, "windowMinutes": 300, "resetsAt": fleetNow + 100]],
                                                          ["title": "Gemini weekly", "window": ["usedPercent": 92.7, "windowMinutes": 10080, "resetsAt": fleetNow + 9000]]]]],
            "snap-custom-order": ["provider": "customsub", "displayLabel": "Custom Sub", "fetchedAt": fleetNow,
                                  "usage": ["primary": ["usedPercent": 36.0, "windowMinutes": 43200, "resetsAt": fleetNow + 3000],
                                            "secondary": ["usedPercent": 1.0, "windowMinutes": 300, "resetsAt": fleetNow + 1000],
                                            "tertiary": ["usedPercent": 72.0, "windowMinutes": 10080, "resetsAt": fleetNow + 2000]]]
        ]
        let reversedRows = ICloudSync.codexBarProviderEntries(fleet: reversedFleet, showUsed: false, now: fleetNow)
        let agOrdered = (reversedRows.first(where: { $0["provider"] as? String == "antigravity" })?["limits"] as? [[String: Any]] ?? [])
            .compactMap { $0["label"] as? String }
        precondition(agOrdered == ["5h", "Week"], "Antigravity must order 5h before Week even when Week is primary, got \(agOrdered)")
        let customOrdered = (reversedRows.first(where: { $0["provider"] as? String == "customsub" })?["limits"] as? [[String: Any]] ?? [])
            .compactMap { $0["label"] as? String }
        precondition(customOrdered == ["5h", "Week", "Month"], "All subscriptions must order 5h, Week, Month, got \(customOrdered)")

        // Providers added by newer CodexBar releases must appear automatically with
        // CodexBar's own display label and every quota window, without a API Tracker update.
        let newProviderFleet: [String: [String: Any]] = [
            "snap-opencodego": ["provider": "opencodego", "displayLabel": "OpenCode Go", "fetchedAt": fleetNow,
                                "usage": ["primary": ["usedPercent": 10.0, "windowMinutes": 300, "resetsAt": fleetNow + 1000],
                                          "secondary": ["usedPercent": 22.0, "windowMinutes": 10080, "resetsAt": fleetNow + 2000],
                                          "tertiary": ["usedPercent": 11.0, "windowMinutes": 43200, "resetsAt": fleetNow + 3000]]]
        ]
        let newRows = ICloudSync.codexBarProviderEntries(fleet: newProviderFleet, showUsed: false, now: fleetNow)
        precondition(newRows.count == 1 && newRows[0]["provider"] as? String == "opencodego", "New CodexBar provider was dropped")
        precondition(newRows[0]["name"] as? String == "OpenCode Go", "Must use CodexBar's displayLabel, got \(newRows[0]["name"] ?? "")")
        let newLimits = newRows[0]["limits"] as? [[String: Any]] ?? []
        precondition(newLimits.map { $0["label"] as? String } == ["5h", "Week", "Month"], "New provider limits missing: \(newLimits)")
        let fallbackMeta = ICloudSync.codexBarProviderMeta(for: "opencodego", displayLabel: nil)
        precondition(fallbackMeta.0 == "OpenCode Go", "Fallback name for OpenCode Go regressed: \(fallbackMeta.0)")
        precondition(ICloudSync.codexBarProviderMeta(for: "claude", displayLabel: "user@example.com").0 == "Claude",
                     "Account email displayLabel must never replace the provider title")
        let accountFleet: [String: [String: Any]] = [
            "snap-claude-default": ["provider": "claude", "accountKey": "default", "displayLabel": "Claude", "fetchedAt": fleetNow - 600,
                                    "usage": ["primary": ["usedPercent": 30.0, "windowMinutes": 300]]],
            "snap-claude-account": ["provider": "claude", "accountKey": "abc123", "displayLabel": "user@example.com", "fetchedAt": fleetNow - 60,
                                    "usage": ["primary": ["usedPercent": 70.0, "windowMinutes": 300]]]
        ]
        let accountRows = ICloudSync.codexBarProviderEntries(fleet: accountFleet, showUsed: false, now: fleetNow)
        precondition(accountRows.first?["name"] as? String == "Claude", "Default-account provider title must win over account email")

        // Disabled CodexBar providers keep old fleet snapshots for history, but
        // must not appear in the widget; enabled providers still do.
        let enabledOnly = ICloudSync.codexBarProviderEntries(fleet: fleet, showUsed: false, now: fleetNow,
                                                             enabledProviders: ["antigravity", "opencodego"])
        precondition(enabledOnly.map { $0["provider"] as? String } == ["antigravity"],
                     "Disabled Claude row must be filtered from widget rows, got \(enabledOnly.map { $0["provider"] ?? "" })")
        let disabledConfigDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("codexbar-config-\(UUID().uuidString)")
        let olderConfigDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("codexbar-old-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: disabledConfigDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: olderConfigDir, withIntermediateDirectories: true)
        let disabledConfig = disabledConfigDir.appendingPathComponent("config.json")
        let olderConfig = olderConfigDir.appendingPathComponent("config.json")
        try #"{"providers":[{"id":"antigravity","enabled":true},{"id":"opencodego","enabled":true},{"id":"claude","enabled":false}]}"#
            .write(to: disabledConfig, atomically: true, encoding: .utf8)
        try #"{"providers":[{"id":"claude","enabled":true}]}"#
            .write(to: olderConfig, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: olderConfig.path)
        let configured = ICloudSync.codexBarEnabledProviderIDs(configURLs: [olderConfig, disabledConfig])
        precondition(configured == ["antigravity", "opencodego"],
                     "Must read enabled providers from newest config, got \(configured ?? [])")
        try? FileManager.default.removeItem(at: disabledConfigDir)
        try? FileManager.default.removeItem(at: olderConfigDir)

        // Widget provider rows: an explicit empty list is authoritative, not a
        // reason to revive cached rows from a stale snapshot or old config.
        let widgetNow = Date().timeIntervalSinceReferenceDate
        let previousProviderRows: [[String: Any]] = [
            ["provider": "claude", "updatedAt": widgetNow - 60],
            ["provider": "codex", "updatedAt": widgetNow - 60]
        ]
        let authoritativeEmpty = ICloudSync.codexBarWidgetProviders(current: [], previous: previousProviderRows, now: widgetNow, isEnabled: { _ in true })
        precondition(authoritativeEmpty.isEmpty, "Running with every CodexBar provider disabled must clear stale widget rows")
        let filteredPrevious = ICloudSync.codexBarWidgetProviders(current: nil, previous: previousProviderRows, now: widgetNow, isEnabled: { ($0["provider"] as? String) == "codex" })
        precondition(filteredPrevious.count == 1 && filteredPrevious[0]["provider"] as? String == "codex",
                     "Missing current CodexBar data should reuse only still-enabled previous rows")
        let disabledPrevious = ICloudSync.codexBarWidgetProviders(current: nil, previous: previousProviderRows, now: widgetNow, isEnabled: { _ in false })
        precondition(disabledPrevious.isEmpty, "Disabled CodexBar rows must not be revived from previous snapshots")
        let stalePrevious = ICloudSync.codexBarWidgetProviders(current: nil, previous: previousProviderRows, now: widgetNow + 7 * 3600, isEnabled: { _ in true })
        precondition(stalePrevious.isEmpty, "Previous CodexBar rows older than six hours must not be revived")
        let noPrevious = ICloudSync.codexBarWidgetProviders(current: nil, previous: nil, now: widgetNow, isEnabled: { _ in true })
        precondition(noPrevious.isEmpty)
        let widgetScript = ScriptableWidgetTemplate.scriptSource
        precondition(widgetScript.contains("if (codexbarProviders === null)"),
                     "Widget must distinguish an explicit empty provider list from missing data")
        precondition(widgetScript.contains("return withCache(\"codexbar_providers\", list, v => Array.isArray(v))"),
                     "Widget provider cache must keep an explicit empty list")
        precondition(widgetScript.contains("barWidth: rowWidth - 16"),
                     "Large widget bars must match card inner width")
        precondition(!widgetScript.contains("barWidth: rowWidth - (dense ? 12 : 16)"),
                     "Dense large widget bars must not overflow card padding")
        precondition(widgetScript.contains("const DEFAULT_FEED_URL = \"\""),
                     "Widget without a configured feed must leave the baked feed URL blank")
        precondition(widgetScript.contains("widget.refreshAfterDate = nextRefresh"),
                     "Widget must ask iOS to refresh periodically on its own")
        precondition(widgetScript.contains("top.setAction(\"Refresh\", { id: \"refresh\" })"),
                     "Widget must offer a compact in-place refresh control so a tap updates it without opening Scriptable")
        precondition(!widgetScript.contains("addRefreshButton"),
                     "Widget must not use the oversized native refresh button")
        precondition(widgetScript.contains("if (!balances || balances.length === 0)"),
                     "Widget must fall back to balances.json when a snapshot arrives with an empty balances array")
        precondition(widgetScript.contains("const feedHasBalances = !!(feed && !Array.isArray(feed) && Array.isArray(feed.balances) && feed.balances.length > 0)"),
                     "Widget must still consult iCloud snapshots if the feed snapshot has no balances")
        let fedWidgetScript = ScriptableWidgetTemplate.scriptSource(feedURL: " https://example.test/apitracker ")
        precondition(fedWidgetScript.contains("const DEFAULT_FEED_URL = \"https://example.test/apitracker\""),
                     "Widget source must bake in the Mac's configured snapshot feed URL")
        precondition(!fedWidgetScript.contains(ScriptableWidgetTemplate.feedURLPlaceholder),
                     "Widget source must replace the feed URL placeholder")
        let invalidFeedScript = ScriptableWidgetTemplate.scriptSource(feedURL: "javascript:alert(1)")
        precondition(invalidFeedScript.contains("const DEFAULT_FEED_URL = \"\""),
                     "Widget source must reject non-HTTP feed URLs")
        let quotedFeedScript = ScriptableWidgetTemplate.scriptSource(feedURL: "https://example.test/a\"b")
        precondition(quotedFeedScript.contains("const DEFAULT_FEED_URL = \"https://example.test/a\\\"b\""),
                     "Widget source must JSON-escape the baked feed URL")
        precondition(widgetScript.contains("const DEFAULT_PUBLIC_FEED_URL = \"\""),
                     "Widget without a configured public fallback feed must leave the placeholder blank")
        let publicFedWidgetScript = ScriptableWidgetTemplate.scriptSource(
            feedURL: "https://example.test/apitracker",
            publicFeedURL: " https://public.example.test:10000/w/abc "
        )
        precondition(publicFedWidgetScript.contains("const DEFAULT_PUBLIC_FEED_URL = \"https://public.example.test:10000/w/abc\""),
                     "Widget source must bake in the configured public fallback feed URL")
        precondition(!publicFedWidgetScript.contains(ScriptableWidgetTemplate.publicFeedURLPlaceholder),
                     "Widget source must replace the public feed URL placeholder")
        let invalidPublicFeedScript = ScriptableWidgetTemplate.scriptSource(publicFeedURL: "javascript:alert(1)")
        precondition(invalidPublicFeedScript.contains("const DEFAULT_PUBLIC_FEED_URL = \"\""),
                     "Widget source must reject non-HTTP public feed URLs")
        precondition(widgetScript.contains("req.timeoutInterval = entry.kind === \"public\" ? 8 : 5"),
                     "Widget must use a 5-second timeout for private feed fetches")

        // Test public widget feed secret validation, exact path matching, and allow-list sanitization
        let validSecret = WidgetFeed.generateSecret()
        precondition(WidgetFeed.isValidSecret(validSecret), "Generated widget feed secret must be 64 lowercase hex chars")
        precondition(!WidgetFeed.isValidSecret("short"), "Short secret must be rejected")
        precondition(WidgetFeed.isPublicRequestAllowed(request: "GET /w/\(validSecret) HTTP/1.1\r\nHost: localhost\r\n\r\n", secret: validSecret),
                     "Exact GET /w/<secret> must be allowed")
        precondition(!WidgetFeed.isPublicRequestAllowed(request: "GET /w/\(validSecret)?x=1 HTTP/1.1\r\n\r\n", secret: validSecret),
                     "Query string on public widget feed path must be rejected")
        precondition(!WidgetFeed.isPublicRequestAllowed(request: "GET /w/wrong HTTP/1.1\r\n\r\n", secret: validSecret),
                     "Wrong secret path must be rejected")
        precondition(!WidgetFeed.isPublicRequestAllowed(request: "POST /w/\(validSecret) HTTP/1.1\r\n\r\n", secret: validSecret),
                     "Non-GET method on public widget feed must be rejected")
        precondition(!WidgetFeed.isPublicRequestAllowed(request: "GET / HTTP/1.1\r\n\r\n", secret: validSecret),
                     "Root path on public widget feed must be rejected")

        let dirtySnapshot: [String: Any] = [
            "balances": [[
                "id": "heimdallm",
                "name": "Heimdallm",
                "account": "user@example.com",
                "email": "hidden@example.com",
                "remaining": 1.25,
                "baseline": 5.0,
                "live": true,
                "runwayDays": 2,
                "runwayHours": 50.5,
                "tokensPerDay": 1000000.0,
                "iconBase64": "aWNvbg==",
                "badge": "user@example.com",
                "deviceId": "DEV-123"
            ]],
            "balancesUpdatedAt": 820000000,
            "feedURL": "https://private.example.test/apitracker",
            "codexbar": [
                "provider": "antigravity",
                "sourceDevice": "DEV-999",
                "userActiveAt": 820000000
            ],
            "codexbarProviders": [[
                "provider": "antigravity",
                "name": "Antigravity",
                "badge": "🌌",
                "displayMode": "remaining",
                "iconBase64": "Y2I=",
                "updatedAt": 820000001.5,
                "sourceDevice": "DEV-999",
                "userActiveAt": 820000000,
                "limits": [[
                    "label": "5h",
                    "usedPercent": 16.0,
                    "remainingPercent": 84.0,
                    "resetDescription": "Resets soon for user@example.com",
                    "resetsAt": 820009000
                ]]
            ]]
        ]
        let dirtyData = try JSONSerialization.data(withJSONObject: dirtySnapshot)
        let sanitizedData = WidgetFeed.sanitizePublicSnapshot(dirtyData)!
        let sanitizedText = String(data: sanitizedData, encoding: .utf8)!
        precondition(!sanitizedText.contains("@"), "Public widget snapshot must never contain '@' anywhere")
        precondition(!sanitizedText.contains("account"), "Public widget snapshot must strip account")
        precondition(!sanitizedText.contains("sourceDevice"), "Public widget snapshot must strip sourceDevice")
        precondition(!sanitizedText.contains("userActiveAt"), "Public widget snapshot must strip userActiveAt")
        precondition(!sanitizedText.contains("feedURL"), "Public widget snapshot must strip feedURL")
        precondition(!sanitizedText.contains("deviceId"), "Public widget snapshot must strip deviceId")
        precondition(!sanitizedText.contains("\"codexbar\""), "Public widget snapshot must strip legacy codexbar object")
        let sanitizedJSON = try JSONSerialization.jsonObject(with: sanitizedData) as! [String: Any]
        let sanitizedBalances = sanitizedJSON["balances"] as! [[String: Any]]
        precondition(sanitizedBalances.first?["id"] as? String == "heimdallm", "Sanitized snapshot must keep balance id")
        precondition(sanitizedBalances.first?["badge"] == nil, "String containing '@' must be dropped even on allow-listed fields")
        let sanitizedCB = sanitizedJSON["codexbarProviders"] as! [[String: Any]]
        let sanitizedLimits = sanitizedCB.first?["limits"] as! [[String: Any]]
        precondition(sanitizedLimits.first?["remainingPercent"] as? Double == 84.0, "Sanitized snapshot must keep limit percent")
        precondition(sanitizedLimits.first?["resetDescription"] == nil, "resetDescription containing '@' must be dropped")

        // Test iCloud Sync: availability, push, pull & merge, session vault sync, status badges
        var cleanedRemoved = UserDefaults.standard.stringArray(forKey: "RemovedProviders") ?? []
        cleanedRemoved.removeAll(where: { $0 == "togetherai" })
        UserDefaults.standard.set(cleanedRemoved, forKey: "RemovedProviders")
        ICloudSync.shared.isEnabled = false
        UserDefaults.standard.set(false, forKey: ICloudSync.enabledKey)
        ICloudSync.shared.attach(app: app)
        precondition(ICloudSync.shared.isAvailable == true, "iCloud should be available in test environment with APITRACKER_ICLOUD_DIR")
        // Folder usability checks must never create probe files in the monitored
        // iCloud folder; doing that tripped the file monitor and spun at 100% CPU.
        let usableFolder = FileManager.default.temporaryDirectory.appendingPathComponent("APITrackerUsable-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: usableFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: usableFolder) }
        let beforeUsable = try FileManager.default.contentsOfDirectory(atPath: usableFolder.path)
        precondition(ICloudSync.directoryIsUsable(usableFolder), "Writable folder should be usable for iCloud sync")
        let afterUsable = try FileManager.default.contentsOfDirectory(atPath: usableFolder.path)
        precondition(afterUsable == beforeUsable,
                     "iCloud usability check must not write probe files into the monitored folder")
        let missingSyncFolder = usableFolder.appendingPathComponent("API Tracker", isDirectory: true)
        precondition(ICloudSync.directoryIsUsable(missingSyncFolder), "Writable parent should allow creating the sync folder")
        let afterMissing = try FileManager.default.contentsOfDirectory(atPath: usableFolder.path)
        precondition(afterMissing == beforeUsable,
                     "iCloud usability check must not create the sync folder")
        let readOnlyFolder = FileManager.default.temporaryDirectory.appendingPathComponent("APITrackerReadOnly-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: readOnlyFolder, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnlyFolder.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnlyFolder.path)
            try? FileManager.default.removeItem(at: readOnlyFolder)
        }
        precondition(!ICloudSync.directoryIsUsable(readOnlyFolder), "Read-only folder must not be treated as usable for iCloud sync")
        // Flip the engine flag directly so the test controls push/pull steps
        // instead of racing the async sync task started by setEnabled(true).
        ICloudSync.shared.isEnabled = true
        UserDefaults.standard.set(true, forKey: ICloudSync.enabledKey)
        precondition(ICloudSync.shared.isEnabled == true)
        precondition(app.iCloudSyncEnabled == true)

        // Native API-key vault files are local-only secrets: push must never
        // upload them, and must remove copies older builds left in iCloud.
        let cloudVault = ICloudSync.shared.vaultDirectoryURL!
        try FileManager.default.createDirectory(at: cloudVault, withIntermediateDirectories: true)
        try APIKeyProviderRegistry.saveAPIKey("sk-or-local-fixture", for: "openrouter", interactive: false)
        let localAPIKeyFile = KeychainVault.vaultDir.appendingPathComponent("openrouter.dat")
        precondition(FileManager.default.fileExists(atPath: localAPIKeyFile.path))
        try Data("sk-or-stale-cloud-fixture".utf8).write(to: cloudVault.appendingPathComponent("openrouter.dat"), options: .atomic)
        try Data("sk-deepseek-stale-cloud-fixture".utf8).write(to: cloudVault.appendingPathComponent("deepseek.dat"), options: .atomic)

        let pushedSuccess = await ICloudSync.shared.pushLocalState()
        precondition(pushedSuccess == true, "pushLocalState failed")
        guard let balancesFile = ICloudSync.shared.balancesURL,
              let settingsFile = ICloudSync.shared.settingsURL,
              let manifestFile = ICloudSync.shared.manifestURL else {
            preconditionFailure("iCloud URLs not resolved")
        }
        precondition(FileManager.default.fileExists(atPath: balancesFile.path), "balances.json missing in iCloud")
        precondition(FileManager.default.fileExists(atPath: settingsFile.path), "settings.json missing in iCloud")
        precondition(FileManager.default.fileExists(atPath: manifestFile.path), "manifest.json missing in iCloud")
        precondition(FileManager.default.fileExists(atPath: localAPIKeyFile.path), "Local API key must stay in the local vault")
        precondition(APIKeyProviderRegistry.storedAPIKey(for: "openrouter") == "sk-or-local-fixture")
        precondition(!FileManager.default.fileExists(atPath: cloudVault.appendingPathComponent("openrouter.dat").path),
                     "API key must never be uploaded to iCloud")
        precondition(!FileManager.default.fileExists(atPath: cloudVault.appendingPathComponent("deepseek.dat").path),
                     "Stale API key copy in iCloud must be removed")

        let balancesData = try Data(contentsOf: balancesFile)
        let pushedBalances = try JSONDecoder().decode([Balance].self, from: balancesData)
        precondition(pushedBalances.count == app.balances.count, "Pushed balances count mismatch")
        let settingsData = try Data(contentsOf: settingsFile)
        let pushedSettings = try JSONDecoder().decode(ICloudSettings.self, from: settingsData)
        precondition(pushedSettings.sortMode == app.sortMode.rawValue)
        precondition(pushedSettings.mergeIcons == app.mergeIcons)
        precondition(pushedSettings.scriptableSyncEnabled != nil)

        // Simulate remote changes from Device B
        var remoteBalances = pushedBalances
        if let fwIdx = remoteBalances.firstIndex(where: { $0.id == "fireworks" }) {
            remoteBalances[fwIdx].baseline = 150.0
            remoteBalances[fwIdx].updated = Date()
        }
        // Set local Heimdallm to the current cycle baseline refreshed just now;
        // Device B still has the previous cycle's baseline and no remembered cycle total.
        if let hmLocalIdx = app.balances.firstIndex(where: { $0.id == "heimdallm" }) {
            app.balances[hmLocalIdx].baseline = 5.35377301126
            app.balances[hmLocalIdx].remaining = 5.32024458926
            app.balances[hmLocalIdx].live = true
            app.balances[hmLocalIdx].updated = Date()
            app.balances[hmLocalIdx].cycleBaseline = 5.35377301126
            app.providerStatus["heimdallm"] = "Connected · refreshes every 5 min"
        }
        if let hmIdx = remoteBalances.firstIndex(where: { $0.id == "heimdallm" }) {
            remoteBalances[hmIdx].baseline = 5.78833452416
            remoteBalances[hmIdx].remaining = 5.32024458926
            remoteBalances[hmIdx].updated = Date().addingTimeInterval(-60)
        }
        let remoteCustom = Balance(
            id: "togetherai",
            name: "Together AI",
            baseline: 25.0,
            remaining: 24.50,
            updated: Date(),
            account: "together.xyz",
            live: true,
            dynamicEndpoint: "https://api.together.xyz/v1/balance",
            dynamicAuthHeader: "Bearer test_together_key"
        )
        remoteBalances.append(remoteCustom)
        try JSONEncoder().encode(remoteBalances).write(to: balancesFile, options: .atomic)

        let remoteManifest = ICloudManifest(
            version: 1,
            lastModified: Date(),
            deviceId: "mac-b-device-id",
            deviceName: "MacBook Pro",
            providerCount: remoteBalances.count
        )
        try JSONEncoder().encode(remoteManifest).write(to: manifestFile, options: .atomic)

        let remoteVaultDir = ICloudSync.shared.vaultDirectoryURL!
        try FileManager.default.createDirectory(at: remoteVaultDir, withIntermediateDirectories: true)
        let mockSession = [StoredCookie(name: "session_token", value: "tok_12345", domain: ".together.xyz", expires: nil)]
        try JSONEncoder().encode(mockSession).write(to: remoteVaultDir.appendingPathComponent("togetherai.dat"), options: .atomic)
        // A remote API key file must never be imported into the local vault.
        try Data("sk-deepseek-remote-fixture".utf8).write(to: remoteVaultDir.appendingPathComponent("deepseek.dat"), options: .atomic)

        let didMerge = await ICloudSync.shared.pullAndMerge()
        precondition(didMerge == true, "pullAndMerge did not report merge changes")
        guard let mergedFw = app.balances.first(where: { $0.id == "fireworks" }) else {
            preconditionFailure("Fireworks not found after merge")
        }
        precondition(mergedFw.baseline == 150.0, "Fireworks baseline did not update from iCloud: got \(mergedFw.baseline)")
        if let mergedHm = app.balances.first(where: { $0.id == "heimdallm" }) {
            precondition(abs(mergedHm.baseline - 5.35377301126) < 0.000001, "Stale remote Heimdallm baseline must not clobber the fresher local cycle baseline")
        }
        guard let mergedTogether = app.balances.first(where: { $0.id == "togetherai" }) else {
            preconditionFailure("Together AI was not merged from iCloud")
        }
        precondition(mergedTogether.dynamicEndpoint == "https://api.together.xyz/v1/balance")
        precondition(mergedTogether.dynamicAuthHeader == "Bearer test_together_key")
        precondition(FileManager.default.fileExists(atPath: KeychainVault.vaultDir.appendingPathComponent("togetherai.dat").path), "togetherai session file was not transferred from iCloud to local vault")
        precondition(!FileManager.default.fileExists(atPath: KeychainVault.vaultDir.appendingPathComponent("deepseek.dat").path),
                     "Pull must not import a native API key from iCloud")
        precondition(APIKeyProviderRegistry.storedAPIKey(for: "deepseek") == nil)

        // Disconnecting an API-key provider must stay cleared even while a
        // stale cloud copy exists and another pull runs.
        APIKeyProviderRegistry.clearAPIKey(for: "openrouter")
        precondition(!FileManager.default.fileExists(atPath: localAPIKeyFile.path))
        let staleCloudKey = remoteVaultDir.appendingPathComponent("openrouter.dat")
        try Data("sk-or-stale-cloud-fixture".utf8).write(to: staleCloudKey, options: .atomic)
        _ = await ICloudSync.shared.pullAndMerge()
        precondition(!FileManager.default.fileExists(atPath: localAPIKeyFile.path),
                     "Pull must not resurrect a disconnected API key from iCloud")
        precondition(APIKeyProviderRegistry.storedAPIKey(for: "openrouter") == nil)
        try? FileManager.default.removeItem(at: staleCloudKey)

        // Local settings changes push back to the other Mac.
        app.setSortMode(.manual)
        let pushedSettingsAgain = await ICloudSync.shared.pushLocalState()
        precondition(pushedSettingsAgain == true, "pushLocalState failed after sort change")
        let reshapedSettings = try JSONDecoder().decode(ICloudSettings.self, from: Data(contentsOf: settingsFile))
        precondition(reshapedSettings.sortMode == "manual")

        // Volatile view state must not change the config fingerprint: switching
        // tabs or the passage of time must never count as a sync event.
        let base = ICloudSettings(sortMode: "balance", mergeIcons: true, scriptableSyncEnabled: true)
        let later = ICloudSettings(sortMode: "balance", mergeIcons: true,
                                    mergedProvider: "sync", scriptableSyncEnabled: true,
                                    lastModified: Date().addingTimeInterval(999),
                                    deviceName: "Another Mac")
        precondition(base.configFingerprint == later.configFingerprint,
                     "mergedProvider/lastModified/deviceName are view state, not config")
        let changed = ICloudSettings(sortMode: "manual", mergeIcons: true, scriptableSyncEnabled: true)
        precondition(base.configFingerprint != changed.configFingerprint,
                     "A real sort-mode change must alter the fingerprint")
        let widgetOff = ICloudSettings(sortMode: "balance", mergeIcons: true, scriptableSyncEnabled: false)
        precondition(base.configFingerprint != widgetOff.configFingerprint,
                     "A widget toggle change must alter the fingerprint")
        precondition(ICloudSync.shared.statusBadge == "Active" || ICloudSync.shared.statusBadge == "Synced")
        precondition(app.iCloudStatusMessage.contains("Synced") || app.iCloudStatusMessage.contains("ago") || app.iCloudStatusMessage.contains("just now"))

        app.setICloudSyncEnabled(false)
        precondition(ICloudSync.shared.isEnabled == false)
        precondition(app.iCloudSyncEnabled == false)
        precondition(ICloudSync.shared.statusBadge == "Off")
        app.removeProvider(id: "togetherai")

        // Test SettingsPane single-page layout initialization without presenting a window locally.
        let settingsView = SettingsPane(app: app)
        let settingsHostingView = NSHostingView(rootView: settingsView)
        settingsHostingView.frame = NSRect(x: 0, y: 0, width: 660, height: 720)
        settingsHostingView.layoutSubtreeIfNeeded()
        precondition(settingsHostingView.fittingSize.width > 0 && settingsHostingView.fittingSize.height > 0)

        // Test ChangelogView initialization, window presentation, and version switching
        let changelogView = ChangelogView()
        let hostingView = NSHostingView(rootView: changelogView)
        hostingView.frame = NSRect(x: 0, y: 0, width: 720, height: 560)
        hostingView.layoutSubtreeIfNeeded()

        app.showChangelog()
        precondition(app.changelogWindow != nil, "app.changelogWindow must be non-nil after showChangelog()")
        precondition(app.changelogWindow?.title == "API Tracker Changelog")
        app.changelogWindow?.close()
        precondition(app.changelogWindow == nil, "app.changelogWindow must be nil after close()")

        // OpenRouter API-key provider: server-seeded baseline, then top-up deltas.
        app.setSortMode(.manual)
        let openRouterInitial = Balance.initial.first(where: { $0.id == "openrouter" })!
        app.addProvider(openRouterInitial)
        func openRouterReading(_ remaining: Double, _ reference: Double) -> Reading {
            Reading(provider: "openrouter", remaining: remaining, currency: "USD", account: "OpenRouter Account", url: OpenRouterProvider.endpoint, expires: nil, reference: reference)
        }
        func openRouterBalance() -> Balance {
            app.balances.first(where: { $0.id == "openrouter" })!
        }
        app.apply(openRouterReading(74.75, 100.5))
        precondition(abs(openRouterBalance().baseline - 100.5) < 0.000001, "OpenRouter first fetch must seed baseline from total credits")
        precondition(openRouterBalance().account == "OpenRouter Account")
        precondition(openRouterBalance().live)
        app.apply(openRouterReading(60, 100.5))
        precondition(abs(openRouterBalance().baseline - 100.5) < 0.000001, "OpenRouter spending must not reset the baseline")
        app.apply(openRouterReading(70, 110.5))
        precondition(abs(openRouterBalance().baseline - 70) < 0.000001, "OpenRouter top-up must set the new cycle baseline")
        app.apply(openRouterReading(65, 110.5))
        precondition(abs(openRouterBalance().baseline - 70) < 0.000001, "OpenRouter lifetime total must not overwrite the cycle baseline")
        app.apply(openRouterReading(0, 110.5))
        precondition(abs(openRouterBalance().baseline - 70) < 0.000001, "Spending to exactly zero must preserve the cycle baseline")
        app.apply(openRouterReading(20, 130.5))
        precondition(abs(openRouterBalance().baseline - 20) < 0.000001, "A top-up from an exact zero balance must set the new cycle baseline")
        app.removeProvider(id: "openrouter")

        // DeepSeek API-key provider: inferred prepaid baseline and top-up deltas.
        let deepSeekInitial = Balance.initial.first(where: { $0.id == "deepseek" })!
        app.addProvider(deepSeekInitial)
        func deepSeekReading(_ remaining: Double) -> Reading {
            Reading(provider: "deepseek", remaining: remaining, currency: "USD", account: DeepSeekProvider.defaultAccount, url: DeepSeekProvider.endpoint, expires: nil)
        }
        func deepSeekBalance() -> Balance {
            app.balances.first(where: { $0.id == "deepseek" })!
        }
        precondition(APIKeyProviderRegistry.isAPIKeyProvider("deepseek"))
        precondition(!APIKeyProviderRegistry.isAPIKeyProvider("not-a-real-provider"))
        app.apply(deepSeekReading(12.5))
        precondition(abs(deepSeekBalance().baseline - 15) < 0.000001, "DeepSeek first fetch must infer the paid baseline tier")
        precondition(deepSeekBalance().account == DeepSeekProvider.defaultAccount)
        precondition(deepSeekBalance().live)
        app.apply(deepSeekReading(10))
        precondition(abs(deepSeekBalance().baseline - 15) < 0.000001, "DeepSeek spending must not lower the baseline")
        app.apply(deepSeekReading(18))
        precondition(abs(deepSeekBalance().baseline - 20) < 0.000001, "DeepSeek top-up delta must raise the baseline")
        app.apply(deepSeekReading(15))
        precondition(abs(deepSeekBalance().baseline - 20) < 0.000001, "DeepSeek later spending must preserve the top-up baseline")
        app.removeProvider(id: "deepseek")

        // xAI API-key provider: Team ID normalization, account pinning, and inferred prepaid baseline.
        APIKeyProviderRegistry.clearAPIKey(for: "xai")
        let xaiInitial = Balance.initial.first(where: { $0.id == "xai" })!
        app.addProvider(xaiInitial)
        let xaiTeam = "dd9dc26e-720c-47bf-b469-5313a8ee6b88"
        let xaiOtherTeam = "11111111-2222-3333-4444-555555555555"
        func xaiReading(_ remaining: Double, team: String = xaiTeam) -> Reading {
            Reading(provider: "xai", remaining: remaining, currency: "USD", account: team, url: XAIProvider.endpoint(teamID: team), expires: nil)
        }
        func xaiBalance() -> Balance {
            app.balances.first(where: { $0.id == "xai" })!
        }
        precondition(APIKeyProviderRegistry.isAPIKeyProvider("xai"))
        precondition(APIKeyProviderRegistry.info(for: "xai")?.workspaceIDLabel == "Team ID")
        precondition(app.setProviderWorkspaceID("https://console.x.ai/team/\(xaiTeam)/settings/management-keys", for: "xai"))
        precondition(xaiBalance().account == xaiTeam, "xAI Team ID must normalize from the console URL")
        app.apply(xaiReading(12.5))
        precondition(abs(xaiBalance().baseline - 15) < 0.000001, "xAI first fetch must infer the paid baseline tier")
        precondition(xaiBalance().account == xaiTeam && xaiBalance().live)
        app.apply(xaiReading(999, team: xaiOtherTeam))
        precondition(abs(xaiBalance().remaining - 12.5) < 0.000001, "xAI must reject a balance from a different team")
        app.apply(xaiReading(10))
        precondition(abs(xaiBalance().baseline - 15) < 0.000001, "xAI spending must not lower the baseline")
        app.apply(xaiReading(18))
        precondition(abs(xaiBalance().baseline - 20) < 0.000001, "xAI top-up delta must raise the baseline")
        app.apply(xaiReading(15))
        precondition(abs(xaiBalance().baseline - 20) < 0.000001, "xAI later spending must preserve the top-up baseline")
        app.removeProvider(id: "xai")

        // fal API-key provider: username account pinning and inferred prepaid baseline.
        APIKeyProviderRegistry.clearAPIKey(for: "fal")
        let falInitial = Balance.initial.first(where: { $0.id == "fal" })!
        app.addProvider(falInitial)
        func falReading(_ remaining: Double, account: String = "harness-user") -> Reading {
            Reading(provider: "fal", remaining: remaining, currency: "USD", account: account, url: FALProvider.endpoint, expires: nil)
        }
        func falBalance() -> Balance {
            app.balances.first(where: { $0.id == "fal" })!
        }
        precondition(APIKeyProviderRegistry.isAPIKeyProvider("fal"))
        precondition(APIKeyProviderRegistry.info(for: "fal")?.displayName == "fal")
        app.apply(falReading(12.5))
        precondition(abs(falBalance().baseline - 15) < 0.000001, "fal first fetch must infer the paid baseline tier")
        precondition(falBalance().account == "harness-user" && falBalance().live)
        app.apply(falReading(999, account: "other-user"))
        precondition(abs(falBalance().remaining - 12.5) < 0.000001, "fal must reject a balance from a different account")
        app.apply(falReading(10))
        precondition(abs(falBalance().baseline - 15) < 0.000001, "fal spending must not lower the baseline")
        app.apply(falReading(18))
        precondition(abs(falBalance().baseline - 20) < 0.000001, "fal top-up delta must raise the baseline")
        app.apply(falReading(15))
        precondition(abs(falBalance().baseline - 20) < 0.000001, "fal later spending must preserve the top-up baseline")
        app.removeProvider(id: "fal")

        // Kimi / Moonshot API-key provider: inferred prepaid baseline and account pinning.
        APIKeyProviderRegistry.clearAPIKey(for: "moonshot")
        let moonshotInitial = Balance.initial.first(where: { $0.id == "moonshot" })!
        app.addProvider(moonshotInitial)
        func moonshotReading(_ remaining: Double, account: String = MoonshotProvider.defaultAccount) -> Reading {
            Reading(provider: "moonshot", remaining: remaining, currency: "USD", account: account, url: MoonshotProvider.endpoint, expires: nil)
        }
        func moonshotBalance() -> Balance {
            app.balances.first(where: { $0.id == "moonshot" })!
        }
        precondition(APIKeyProviderRegistry.isAPIKeyProvider("moonshot"))
        precondition(APIKeyProviderRegistry.info(for: "moonshot")?.displayName == "Kimi / Moonshot")
        app.apply(moonshotReading(12.5))
        precondition(abs(moonshotBalance().baseline - 15) < 0.000001, "Moonshot first fetch must infer the paid baseline tier")
        precondition(moonshotBalance().account == MoonshotProvider.defaultAccount && moonshotBalance().live)
        app.apply(moonshotReading(10))
        precondition(abs(moonshotBalance().baseline - 15) < 0.000001, "Moonshot spending must not lower the baseline")
        app.apply(moonshotReading(18))
        precondition(abs(moonshotBalance().baseline - 20) < 0.000001, "Moonshot top-up delta must raise the baseline")
        app.apply(moonshotReading(15))
        precondition(abs(moonshotBalance().baseline - 20) < 0.000001, "Moonshot later spending must preserve the top-up baseline")
        app.removeProvider(id: "moonshot")

        // Together AI console-session provider: inferred prepaid baseline.
        let togetherInitial = Balance.initial.first(where: { $0.id == "together" })!
        app.addProvider(togetherInitial)
        func togetherReading(_ remaining: Double) -> Reading {
            Reading(provider: "together", remaining: remaining, currency: "USD", account: TogetherProvider.defaultAccount, url: TogetherProvider.endpoint, expires: nil)
        }
        func togetherBalance() -> Balance {
            app.balances.first(where: { $0.id == "together" })!
        }
        app.apply(togetherReading(12.5))
        precondition(abs(togetherBalance().baseline - 15) < 0.000001, "Together first fetch must infer the paid baseline tier")
        precondition(togetherBalance().account == TogetherProvider.defaultAccount && togetherBalance().live)
        app.apply(togetherReading(10))
        precondition(abs(togetherBalance().baseline - 15) < 0.000001, "Together spending must not lower the baseline")
        app.apply(togetherReading(18))
        precondition(abs(togetherBalance().baseline - 20) < 0.000001, "Together top-up delta must raise the baseline")
        app.apply(togetherReading(15))
        precondition(abs(togetherBalance().baseline - 20) < 0.000001, "Together later spending must preserve the top-up baseline")
        app.removeProvider(id: "together")

        // SiliconFlow international API-key provider: inferred prepaid baseline.
        APIKeyProviderRegistry.clearAPIKey(for: "siliconflow")
        let siliconFlowInitial = Balance.initial.first(where: { $0.id == "siliconflow" })!
        app.addProvider(siliconFlowInitial)
        func siliconFlowReading(_ remaining: Double) -> Reading {
            Reading(provider: "siliconflow", remaining: remaining, currency: "USD", account: SiliconFlowProvider.defaultAccount, url: SiliconFlowProvider.endpoint, expires: nil)
        }
        func siliconFlowBalance() -> Balance {
            app.balances.first(where: { $0.id == "siliconflow" })!
        }
        precondition(APIKeyProviderRegistry.isAPIKeyProvider("siliconflow"))
        precondition(APIKeyProviderRegistry.info(for: "siliconflow")?.displayName == "SiliconFlow")
        app.apply(siliconFlowReading(12.5))
        precondition(abs(siliconFlowBalance().baseline - 15) < 0.000001, "SiliconFlow first fetch must infer the paid baseline tier")
        precondition(siliconFlowBalance().account == SiliconFlowProvider.defaultAccount && siliconFlowBalance().live)
        app.apply(siliconFlowReading(10))
        precondition(abs(siliconFlowBalance().baseline - 15) < 0.000001, "SiliconFlow spending must not lower the baseline")
        app.apply(siliconFlowReading(18))
        precondition(abs(siliconFlowBalance().baseline - 20) < 0.000001, "SiliconFlow top-up delta must raise the baseline")
        app.apply(siliconFlowReading(15))
        precondition(abs(siliconFlowBalance().baseline - 20) < 0.000001, "SiliconFlow later spending must preserve the top-up baseline")
        app.removeProvider(id: "siliconflow")

        // Test Explicit State Machines & AX Telemetry
        // 1. ProviderConnectionState
        let testProviderID = "statetest"
        let testBalance = Balance(id: testProviderID, name: "State Test", baseline: 100, remaining: 50, updated: Date(), account: "test", expires: nil, live: true)
        app.addProvider(testBalance)
        precondition(app.providerConnectionStates[testProviderID] != nil, "providerConnectionStates should record added provider")

        app.setConnectionState(for: testProviderID, to: .connecting(isInitial: true))
        precondition(app.providerConnectionStates[testProviderID]?.isRefreshing == true)
        precondition(app.providerStatus[testProviderID] == "Connecting…")

        app.setConnectionState(for: testProviderID, to: .connected(detail: "Connected · refreshes every 5 min", lastChecked: Date()))
        precondition(app.providerConnectionStates[testProviderID]?.isOnline == true)
        precondition(app.isConnected(testProviderID) == true)

        app.setConnectionState(for: testProviderID, to: .degraded(error: "Rate limit 429", canRetry: true))
        precondition(app.providerConnectionStates[testProviderID]?.isOnline == true)
        precondition(app.providerStatus[testProviderID]?.contains("Rate limit") == true)

        app.setConnectionState(for: testProviderID, to: .disconnected(reason: .sessionExpired, message: "Session expired"))
        precondition(app.providerConnectionStates[testProviderID]?.isOnline == false)
        precondition(app.isConnected(testProviderID) == false)

        app.setProviderEnabled(false, id: testProviderID)
        precondition(app.providerConnectionStates[testProviderID] == .paused)
        precondition(app.providerStatus[testProviderID] == "Paused")
        app.removeProvider(id: testProviderID)
        precondition(app.providerConnectionStates[testProviderID] == nil)

        // 2. AppUpdater State Transitions
        let updater = AppUpdater.shared
        updater.transition(to: .idle(lastChecked: nil))
        precondition(updater.state == .idle(lastChecked: nil))
        precondition(!updater.isChecking && !updater.isInstalling)

        updater.transition(to: .checking(manual: true))
        precondition(updater.isChecking == true)
        precondition(updater.statusMessage == "Checking for updates…")

        updater.transition(to: .available(version: "1.0.0", title: "API Tracker 1.0.0", notes: "Big update", releaseURL: nil, downloadURL: nil, assetUpdatedAt: nil, isRebuild: false))
        precondition(updater.updateAvailable == true)
        precondition(updater.latestVersion == "1.0.0")

        updater.transition(to: .installing(stage: .downloading))
        precondition(updater.isInstalling == true)
        precondition(updater.installStatusText == "Downloading update from GitHub…")

        updater.transition(to: .upToDate(version: updater.currentVersion, checkedAt: Date()))
        precondition(!updater.updateAvailable && !updater.isInstalling && !updater.isChecking)

        // 3. ICloudSync State Transitions
        let sync = ICloudSync.shared
        sync.transition(to: .disabled)
        precondition(sync.state == .disabled)
        precondition(sync.statusBadge == "Off")

        sync.transition(to: .syncing(phase: .full))
        precondition(sync.isSyncing == true)
        precondition(sync.statusBadge == "Syncing…")

        let syncDate = Date()
        sync.transition(to: .idle(lastSync: syncDate))
        precondition(sync.statusBadge == "Active")
        precondition(sync.lastSyncDate == syncDate)

        sync.transition(to: .unavailable(reason: "No iCloud Drive"))
        precondition(sync.statusBadge == "Unavailable")
        precondition(sync.statusMessage == "No iCloud Drive")

        // 4. MenuBarPresentationMode
        precondition(app.menuBarPresentationMode != .empty || app.activeBalances.isEmpty)
        let originalMerge = app.mergeIcons
        app.setMergeIcons(true)
        precondition(app.menuBarPresentationMode.description.contains("merged") || app.activeBalances.isEmpty)
        app.setMergeIcons(originalMerge)

        // 5. runtime.json AX Telemetry
        app.writeDiagnostics()
        let defaultDiagURL = app.dataURL.deletingLastPathComponent().appendingPathComponent("runtime.json")
        if let data = try? Data(contentsOf: defaultDiagURL),
           let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            guard let sm = json["stateMachines"] as? [String: Any] else {
                preconditionFailure("runtime.json missing stateMachines object")
            }
            precondition(sm["updater"] is [String: Any], "stateMachines missing updater")
            precondition(sm["cloudSync"] is [String: Any], "stateMachines missing cloudSync")
            precondition(sm["presentation"] is [String: Any], "stateMachines missing presentation")
            precondition(sm["browserAccess"] is [String: Any], "stateMachines missing browserAccess")
            precondition(sm["providers"] is [String: Any], "stateMachines missing providers")
        }

        print("Passed: explicit state machines for ProviderConnectionState, AppUpdater, ICloudSync, MenuBarPresentationMode, BrowserAccessState, and runtime.json AX telemetry.")
        print("Passed: Changelog window instantiation, version list presentation, and dismissal.")
        print("Passed: 900 tab clicks across icons/text/padding, canceled drags, accessibility actions, persistent selector, and Retina brand representations.")
        print("Passed: removeProvider, addProvider, menu order Dashboard -> Refresh -> Refresh All -> Start at Login -> Settings, relative checked time, and harnesses line removed.")
        print("Passed: AFM on-device extraction from cURL/JSON, dynamic provider registration, monogram rendering, legacy custom-provider id isolation, and cleanup.")
        print("Passed: Venice AI consumptionCurrency-aware single-digit balance extraction (USD & DIEM), Bearer auth, custom registration, and monogram verification.")
        print("Passed: AFM auto-add by provider name with automated usage dashboard URL resolution and credential probe.")
        print("Passed: iCloud sync availability, atomic push, multi-device pull & merge, session vault transfer, and status badges.")
    }
}
