import Testing
@testable import JarvisCore

@Test func nobodyVotesUnlessAsked() {
    for label in ["Upvote", "Downvote", "Upvoted", "Voto positivo"] {
        #expect(LiveGuard.disallowed(label, command: "Can you expand the comment there?"), "\(label)")
    }
    #expect(LiveGuard.disallowed("Upvote", command: "Don't upvote it"))
    #expect(LiveGuard.disallowed("Downvote", command: "Upvote the second post"))
    #expect(!LiveGuard.disallowed("Upvote", command: "Click the upvote button on the second post"))
    #expect(!LiveGuard.disallowed("Upvote", command: "Upvote this"))
    #expect(!LiveGuard.disallowed("Most upvoted posts", command: "Open the first post"))
}
