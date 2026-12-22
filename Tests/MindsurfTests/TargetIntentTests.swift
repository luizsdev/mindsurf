import ApplicationServices
import Foundation
import Security
import Testing
@testable import JarvisCore

struct TargetIntentTests {
    @Test func verifiedSendIsDistinctFromPlanning() {
        let clock = StageTimingRecorder()
        clock.beginTurn(source: "live", wordCount: 3)
        clock.mark(.dispatch)
        clock.mark(.firstAction)
        clock.recordArrival()
        let blocked = clock.finishTurn()
        #expect(blocked?.firstClickMs == nil)
        #expect(blocked?.verifiedMs == nil)
        clock.beginTurn(source: "live", wordCount: 3)
        clock.mark(.dispatch)
        clock.recordClick()
        clock.recordArrival()
        let sent = clock.finishTurn()
        #expect(sent?.clickCount == 1)
        #expect(sent?.firstClickMs != nil)
        #expect(sent?.verifiedMs != nil)
        #expect(AccessibilityEngine.canRetryPress(.actionUnsupported))
        #expect(!AccessibilityEngine.canRetryPress(.cannotComplete))
        #expect(!AccessibilityEngine.canRetryPress(.invalidUIElement))
        #expect(!AccessibilityEngine.canRetryPress(.success))
    }

    @Test func ipvSpeechAndRedirectBoundaries() throws {
        #expect(TargetIntent.parse("Click IPV for special purpose") == TargetIntent.parse("Click IPv4 special purpose"))
        let source = try #require(URL(string:"https://www.iana.org/domains/example"))
        for other in ["https://iana.org:8443/help/example-domains","https://iana.org/help/example-domains?other","https://user@iana.org/help/example-domains"] {
            let url = try #require(URL(string:other))
            #expect(!TargetIntent.arrived(expected:source,actual:url))
        }
    }

    func item(_ role:String, _ title:String, _ url:String? = nil, y:Int = 12) -> TargetIntent.Candidate {
        .init(node: AXNodeSnapshot(id:y, role:role, title:title, value:nil, x:10, y:y, w:29, h:11), url:url)
    }

    @Test func registersNeedsExactIanaDestination() {
        let intent = TargetIntent.parse("Click registers")
        let real = item("Link","Registries","https://www.iana.org/numbers/registries")
        #expect(intent?.choose([real])?.url == real.url)
        #expect(intent?.choose([real,item("Link","Registers")]) == nil)
        #expect(intent?.choose([item("Link","Registries","https://example.org/numbers/registries")]) == nil)
    }

    @Test func menuAndLogo() {
        let logo = item("AXImage","Numbers")
        let home = item("AXLink","Numbers","https://www.iana.org/")
        let menu = item("AXLink","Numbers","https://www.iana.org/numbers")
        let intent = TargetIntent.parse("Click Numbers")
        #expect(intent?.choose([home,logo,menu])?.url == menu.url)
        #expect(intent?.choose([home,logo]) == nil)
        #expect(intent?.choose([menu,menu]) == nil)
        for title in ["Learn more","IP Addresses and AS Numbers","Registries"] {
            let link = item("AXLink",title,"https://example.org/resource")
            #expect(TargetIntent.parse("click "+title)?.choose([link])?.node.title == title)
        }
        #expect(TargetIntent.parse("click CPU")?.choose([item("AXRadioButton/AXTabButton","CPU")]) != nil)
        #expect(TargetIntent.parse("click CPU")?.choose([item("AXStaticText","CPU"),item("AXRadioButton","CPU")])?.node.role == "AXRadioButton")
    }

    @Test func postsAndConstraints() {
        let a = item("AXLink","27.4 update","https://www.reddit.com/r/MacOSBeta/comments/abc/update/",y:200)
        let b = item("AXLink","Other","https://www.reddit.com/comments/def/other/",y:300)
        let list = [item("AXButton","Create Post"), b, a, a]
        #expect(TargetIntent.parse("Mm-hmm. Now you're good. Um open this first post")?.choose(list)?.url == a.url)
        #expect(TargetIntent.parse("Can you just click on the title of the first post?")?.choose(list)?.url == a.url)
        #expect(TargetIntent.parse("Can you open the first post there like with the title being on 27.4?")?.choose(list)?.url == a.url)
        #expect(TargetIntent.parse("open the second post")?.choose(list)?.url == b.url)
        #expect(TargetIntent.parse("open the first post titled Other")?.choose(list) == nil)
        #expect(TargetIntent.postID("https://reddit.com.example.org/comments/abc") == nil)
        #expect(TargetIntent.incompatible("open first post",label:"Create Post"))
        #expect(!TargetIntent.arrived(expected:URL(string:a.url!)!,actual:URL(string:b.url!)!))
        #expect(TargetIntent.arrived(expected:URL(string:a.url!)!,actual:URL(string:"https://reddit.com/comments/abc/")!))
    }

}

extension TargetIntentTests {
    @Test func capturedBrowserRolesAndDestinations() throws {
        let window = CGRect(x:0,y:0,width:1400,height:850)
        for (cmd,label,path) in [
            ("Click the Learn more link","Learn more","/domains/example"),
            ("Click the purple Learn more link","Learn more","/domains/example"),
            ("No, click Numbers in the top navigation","Numbers","/numbers"),
            ("Click Registries in the left menu","Registries","/numbers/registries"),
            ("Click IPv4 special purpose","IPv4 Special-Purpose Address Space","/assignments/iana-ipv4-special-registry")
        ] {
            let intent = try #require(TargetIntent.parse(cmd))
            let real = item("Link",label,"https://www.iana.org"+path)
            #expect(TargetIntent.eligible(real.node.role))
            #expect(intent.choose([item("StaticText",label),real],window:window)?.url == real.url)
        }
        #expect(TargetIntent.control("cpu").choose([item("RadioButton/TabButton","CPU")]) != nil)
        #expect(TargetIntent.parse("Click the purple Learn more link")?.choose([item("Link","Learn more"),item("Link","Learn more")]) == nil)
        #expect(TargetIntent.arrived(expected: URL(string:"https://www.iana.org/domains/example")!,
                                    actual: URL(string:"https://www.iana.org/help/example-domains")!))
    }
}
