# Mindsurf command permissions

The confirmation card inside Mindsurf evaluates a proposed action. A macOS
Automation alert controls whether one application can send Apple events to
another. Approving one does not approve the other.

- **Terminal & AppleScript Commands** controls model-proposed scripts. Turning
  it off blocks those actions before a confirmation card appears.
- **Instant App & Tab Shortcuts** controls optional browser automation. Opening
  a URL can reuse an existing tab when permission already exists. Otherwise
  Mindsurf hands the URL to the browser. Finder selection reads also require
  prior permission. Explicit automation can still require macOS consent.
- Requests to open Claude Code use a fixed, blank Code session in Claude
  Desktop. No command, prompt, folder or page text is passed.

If a prompt looks unrelated to your request, cancel it. To report a problem,
include the build number, intended action and a redacted transcript. Never send
keys, private screen content or complete command logs.

See [the launch and search threat model](docs/security/threat-model.md).
