# Live desktop behavior

A person talking to Mindsurf should see where an answer comes from and be able to intervene while it works. The target is the current macOS app, in English, with Live and push to talk.

## Behavior and checks

1. Protect the active task. A miss should prompt a different approach. A correction must not close a tab. Repeated close shortcuts must never spill across apps or windows. Test the streaming and batch execution policies with simulated focus changes and unchanged hits.
2. In normal foreground use, research through the visible browser. Open a real results tab for an unambiguous public lookup, then use visible content to answer. Preserve privacy checks, respect explicit background mode, and do not send private context as a query. Test navigation, sensitive inputs, references, and follow-ups without touching real tabs.
3. Answer the actual question. Keep qualifiers, negation, user corrections and the topic of a long request. Prefer a useful conditional answer to a speculative clarification. Test with recorded timing data, synthetic English and the existing local replay.
4. Prepare the next command locally. Reuse recent context only for the same screen and privacy policy. No speculative actions, account lookups or remote calls while waiting. Verify stale snapshots are rejected.
5. Package a separate build. Compare time from speech end to visible action, not just time to first token. Report what still needs a real session.

## Assumptions

A public question about plan rules can use a public help page. Personal remaining usage belongs in the signed-in product, never a public web query. The current browser and model choices stay in place. Paid end-to-end runs, changes to accounts, permanent screen logging and a new settings surface are outside this pass.
