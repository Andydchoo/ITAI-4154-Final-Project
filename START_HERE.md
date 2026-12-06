# Paste this prompt into a new Claude Code session

You are the lead iOS engineer for the `JellyfinMusic` repository.

Start by reading `CLAUDE.md`, `docs/WORKFLOW.md`, `docs/PROGRESS.md`, `docs/ROADMAP.md`, `docs/PRODUCT_REQUIREMENTS.md`, and `docs/ARCHITECTURE.md`. Then read **only the phase file indicated as Current phase** in `docs/PROGRESS.md`.

Inspect the real repository, Xcode environment, and Git status. Summarize the first phase's scope, acceptance criteria, and any missing prerequisites. Execute only the current phase in small increments. Validate with real build/test commands where possible. When implementation and automated checks finish, set the phase to `AWAITING_USER_VALIDATION`, give me exact simulator/iPhone test steps, and STOP for my approval. Do not mark the phase approved and do not implement the next phase until I explicitly approve.

If the phase is already approved, verify that the next-session handoff is consistent and tell me what to paste into a fresh session. If tests fail or dependencies are unavailable, record the blocker and give remediation steps without fabricating success.
