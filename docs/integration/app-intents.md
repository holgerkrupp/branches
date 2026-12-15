# App Intents and Shortcuts

[agentic.md](../../agentic.md) owns reusable architecture, entity modeling,
authorization, execution safety, app skills, and validation. Read it before
implementing or reviewing this integration; avoid duplicating its checklist here.

## Apply to the project

Before adding an integration, inventory useful external workflows and existing
domain commands, entities, queries, and routes. Add only capabilities justified
by product scope and verified target/OS/SDK availability.

In the generated app's documentation, record each workflow's status (implemented,
planned, or unsupported), source locations, enabled targets/capabilities, owning
implementation issue where applicable, and verification evidence. Distinguish
code from configuration and real-device validation. A proposed intent or skills
bundle is not evidence of Siri delivery or background execution.

For actions referring to current onscreen or session content, resolve and verify
stable context before mutation. If context is missing or stale, clarify or use a
product-approved recoverable fallback and report the result truthfully. Never
silently attach a mutation to an unrelated object.

Use the shared domain layer and [deep-link routes](deep-linking.md); review
[privacy](../privacy.md) and [Spotlight](spotlight.md) where relevant.
