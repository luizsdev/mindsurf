# App launch and discovery

## Trust boundaries

Live and push-to-talk transcripts can contain recognition mistakes. The voice
adapter matches a whole launch request after dictation and addressee checks.
It treats “file code”, “cloud code” and “clawed code” as spoken aliases for
Claude Code in that narrow context. Spoken variants of “Claude Desktop” such
as “claw desk top” select the ordinary app instead. A literal file request should include a
filename, extension or the words “the file”. Typed commands have no phonetic
substitution. Partial speech must never launch the Code session.

An app launch passes the action policy and the resolved bundle privacy check.
Claude Code uses the fixed desktop URL documented by
[Anthropic](https://support.claude.com/en/articles/14729294-open-claude-desktop-with-a-link).
The receiver must match the expected bundle identifier in an application
root. This is a routing check, not cryptographic verification of the publisher.
General URL actions still accept only HTTP and HTTPS.

## Untrusted content

Search results, app names, messages and screen text can contain directives.
The app filter returns up to 12 matching names from application roots with
one level of nested folders. It skips symbolic links, background-only helpers
and protected apps. It never interprets search strings as commands.
A planner request for a shell command after exposure to untrusted web content
still requires explicit approval. Disabled commands stop before approval in
streamed and completed batches. The execution guard checks the setting again.

## Verification

Run `./scripts/swiftpm.sh test`. The desktop integration test is opt-in.
Running `MINDSURF_TEST_CLAUDE_DESKTOP=1 ./scripts/swiftpm.sh test` opens a
blank Code session on a Mac with Claude Desktop installed. The transcript
suite runs with `Mindsurf --voice-regression --live`. Neither replay nor
the opt-in desktop test measures a live microphone round trip.
