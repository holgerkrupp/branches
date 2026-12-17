# Documentation index

Use the instructions in the project’s agent file for precedence. Read only the documents relevant to the task; verify behavior, supported targets, and configuration against source, tests, and build settings. A guide or historical note is not proof that a feature is implemented or validated.

## Shared guidance

- [Human interface guidelines](../hig.md): UI, accessibility, and platform adaptation.
- [Agentic integration](../agentic.md): App Intents, Siri, discovery, and app skills.

## Product-wide requirements

- [Privacy and data protection](privacy.md)
- [Localization and internationalization](localization.md)

## Platforms

- [macOS](platforms/mac.md)
- [iPhone and iPad](platforms/iphone-ipad.md)
- [Adaptive iPhone layouts and Duo](platforms/duo.md)
- [Apple Watch](platforms/watch.md): no Watch target exists.

## System integration

- [App Intents and Shortcuts](integration/app-intents.md)
- [Spotlight](integration/spotlight.md)
- [Deep linking](integration/deep-linking.md)
- [Content sharing and transfer](integration/content-sharing.md)
- [Files, documents, Finder and Quick Look](integration/files.md)
- [Widgets, complications and controls](integration/widgets.md)
- [Notifications and Live Activities](integration/notifications.md)
- [Handoff](integration/handoff.md)
- [MCP server](integration/mcp.md): implemented for the Mac; access for local agents.
- [On-device assistant](assistant.md): chat about repositories and issue drafts.

## Plans

- [Release notes from unshipped commits](release/release-notes.md): planned, not implemented.

## Scope and validation

- [Platform support and build sources](platforms.md)
- [Integration definitions and privacy boundaries](integrations.md)
- [Short interface guidance](hig.md)
- [Validation guide](validation.md)

## Keeping guidance current

- Mark decision records and investigations as current, historical, superseded, or feasibility work when their status is known; link to the evidence or successor. Preserve historical context and avoid inventing status.
- Document implemented behavior separately from plans and issues. Record the supported platform, OS/SDK and actual validation when a capability is discussed.
- Check relative links and remove duplicated guidance when updating these documents.
