import Foundation
import Testing
@testable import JarvisCore

struct SensitiveSiteTests {
    @Test(arguments: [
        "  ONLINE.Chase.COM.:443/accounts  ", "https://www.bankofamerica.com/",
        "https://app.nubank.com.br/", "https://internetbanking.caixa.gov.br/",
        "http://secure.halifax.co.uk/login", "https://my.1password.eu/",
        "https://vault.bitwarden.com/#/vault", "https://passwords.google.com/search",
        "https://pass.proton.me", "https://checkout.paypal.com", "https://pro.kraken.com"
    ])
    func protectedDestinationsCannotBeApproved(_ address: String) throws {
        let url = try #require(SafetyGate.tryNormalizeHTTPURL(address))
        let host = try #require(url.host)
        for op in ["open_url", "fetch_url"] {
            for tainted in [true, false] {
                let risk = try #require(SafetyGate.evaluateRisk(
                    for: ActionStep(op: op, url: address), webTainted: tainted, allowedWebHosts: [host],
                    privacyShieldEnabled: false,
                    outbound: SafetyOutboundContext(searchResultURLs: [SafetyGate.canonicalURLKey(url)])
                ))
                #expect(risk.hardBlocked)
                #expect(!risk.allowSessionRemember)
                #expect(risk.preview.isEmpty)
                #expect(risk.fullPayload == nil)
                #expect(!risk.reason.contains(host))
            }
        }
        #expect(!WebSearchEngine.isAllowedRedirectTarget(url, allowedHosts: [host], checkDNS: false))
    }

    @Test(arguments: [
        "https://notchase.com", "https://chase.com.example.org", "https://mail.proton.me/",
        "https://www.google.com/search?q=passwords.google.com", "https://example.org/paypal.com#chase.com"
    ])
    func referencesAndUnrelatedHostsAreAllowed(_ address: String) throws {
        let url = try #require(URL(string: address))
        #expect(WebSearchEngine.isAllowedRedirectTarget(url, checkDNS: false))
        for op in ["open_url", "fetch_url"] {
            #expect(SafetyGate.evaluateRisk(for: ActionStep(op: op, target: address)) == nil)
        }
    }

    @Test func browserInputAndKnownPageContext() {
        let context = SafetyOutboundContext(pageURL: "https://bank.chase.com/account")
        let click = ActionStep(op: "click", x: 10, y: 10)
        #expect(SafetyGate.evaluateRisk(for: click, frontmostApp: "Safari", outbound: context)?.hardBlocked == true)
        #expect(SafetyGate.evaluateRisk(for: click, frontmostApp: "TextEdit", outbound: context) == nil)
        #expect(SafetyGate.evaluateRisk(for: ActionStep(op: "open_url", url: "example.org"),
                                        frontmostApp: "Safari", outbound: context) == nil)
        let address = ActionStep(op: "type_text", text: "vault.bitwarden.eu")
        #expect(SafetyGate.evaluateRisk(for: address, frontmostApp: "Google Chrome")?.hardBlocked == true)
        #expect(SafetyGate.evaluateRisk(for: address, frontmostApp: "TextEdit") == nil)
        for text in ["Compare chase.com and other banks", "support@chase.com"] {
            #expect(SafetyGate.evaluateRisk(for: ActionStep(op: "type_text", text: text), frontmostApp: "Safari") == nil)
        }
    }

    @Test func protectedTabIsNeitherExposedNorReplacedByAnotherTarget() {
        let address = "https://passwords.google.com/search?q=private"
        #expect(SystemToolsEngine.sanitizedTabURL(address).isEmpty)
        #expect(!SystemToolsEngine.isDisposableBrowserTabURL(address))
        #expect(!SystemToolsEngine.tabURLMatchesHost(address, targetHost: "passwords.google.com"))
        let tabs: [SystemToolsEngine.CDPTab] = [
            .init(id: "1", title: "Private", url: address, type: "page", webSocketDebuggerUrl: "ws://127.0.0.1:9222/devtools/page/1"),
            .init(id: "2", title: "Public", url: "https://example.org", type: "page", webSocketDebuggerUrl: "ws://127.0.0.1:9222/devtools/page/2")
        ]
        #expect(SystemToolsEngine.selectBestCDPTab(from: tabs, expectedPort: 9222, preferredTitle: "Private") == nil)
        #expect(SystemToolsEngine.selectBestCDPTab(from: tabs, expectedPort: 9222, preferredTitle: "Public")?.id == "2")
    }
}
