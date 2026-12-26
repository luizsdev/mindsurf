import Testing
@testable import JarvisCore

@Test func theFrontIsOnlyGivenBackWhenNobodyIsUsingMindsurf() {
    #expect(FrontApp.mayReturn(selfInFront: true, typing: false, confirming: false, usingOwnWindow: false))
    #expect(!FrontApp.mayReturn(selfInFront: false, typing: false, confirming: false, usingOwnWindow: false))
    #expect(!FrontApp.mayReturn(selfInFront: true, typing: true, confirming: false, usingOwnWindow: false))
    #expect(!FrontApp.mayReturn(selfInFront: true, typing: false, confirming: true, usingOwnWindow: false))
    #expect(!FrontApp.mayReturn(selfInFront: true, typing: false, confirming: false, usingOwnWindow: true))
}
