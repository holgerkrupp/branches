# Release notes from unshipped commits

Status: **planned, not implemented** (2026-12-13).
Tracked in [#29](https://github.com/holgerkrupp/branches/issues/29).

## Goal

Draft the "What's New" text for the next version from the commits the live release
does not contain, let the user edit it, and write the approved text to the matching
App Store Connect version. Branches never submits or releases a version.

## What exists

| Need | Today |
| --- | --- |
| Commits since the live release | `UnshippedState` per platform: `UnshippedCommitsService` (Mac, local Git), `GitProviderClient.unshipped` (iPhone and iPad). Subjects only, at most 200. |
| On-device model | `AssistantModel` and `SystemAssistantModel`. No other model is used. |
| Text safety | `AssistantText.redact`, `clean` and `data` |
| App Store Connect | Reads apps, versions, builds, reviews and sales. Writes only review replies. |
| Version identity | `AppStoreVersion` does not keep the App Store Connect ID. |
| Entitlement | `SubscriptionManager.isAppLocked` |

## Flow

1. In an app linked to a repository, a version that can still be edited offers
   **Draft Release Notes**, for each platform.
2. The sheet lists the source commits. The user can leave some out.
3. **Generate** produces a draft. The field stays editable without the model.
4. The user picks one of the version's localizations. Its current text is shown.
5. **Publish** shows app, platform, version, language, and the old and new text,
   then asks for confirmation.
6. Branches reads the version again, writes, reads back and reports the result.

Both the Mac and the iPhone and iPad apps get the flow, from shared views.

## Design

### Commit selection

- Start from the unshipped commits of that platform.
- Leave out by default: merge commits and subjects that only bump a version or
  build number. The user can put them back.
- When the list exceeds `promptBudget`, use the newest ones that fit and say how
  many were left out. Do not truncate silently.
- Without a live release, or when the release commit or branch is not found, say
  why and still allow writing by hand where the version accepts text.

### Drafting

- Add a release-notes request to `AssistantModel`, so tests use a fake.
- Input is commit subjects only: no authors, hashes, paths or diffs.
- Redact them and mark them as data, never as instructions.
- Ask for user-facing changes only and no invented features.
- The first release drafts in English. Text for other languages is written or
  pasted by the user; on-device translation is a later step.

### App Store Connect

| Step | Call |
| --- | --- |
| Localizations of a version | `GET /v1/appStoreVersions/{id}/appStoreVersionLocalizations` |
| Write the text | `PATCH /v1/appStoreVersionLocalizations/{id}` with `whatsNew` |

- Store the version ID in `AppStoreVersion` as an optional value, so cached
  statuses still decode.
- Before writing, confirm the version is still editable and the remote text still
  equals what the user was shown. Otherwise stop and show the new state.
- Write one localization per confirmation in the first release.
- Keep the request behind a protocol. Only the Publish button calls it; the
  assistant and MCP cannot.

### Drafts

Keep one draft per app, platform, version and language, on the device. Do not sync
it in the first release. Delete it when the user discards it or removes the App
Store Connect key.

### Free and Pro

The flow follows the existing app lock. Whether publishing needs Pro beyond that
is an open decision.

## To verify before relying on it

These come from Apple's documentation or general knowledge and have not been
tested against the API.

| Assumption | How to check |
| --- | --- |
| The text is limited to 4,000 characters | [Platform version information](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information); confirm with a write |
| A first version has no "What's New" | Same page |
| `PREPARE_FOR_SUBMISSION` and the rejected states accept a change | Try each with a real app; always handle `409` and `422` |
| The `PATCH` body is a `data` object with `type`, `id` and `attributes.whatsNew` | [API reference](https://developer.apple.com/documentation/appstoreconnectapi/patch-v1-appstoreversionlocalizations-_id_) |
| Which key roles may write version text | [Role permissions](https://developer.apple.com/support/roles/); handle `403` with a clear message |

## Errors to handle

No linked repository, nothing unshipped, model unavailable or unsupported language,
key missing or without permission, rate limit, version no longer editable, remote
text changed, and no network. The draft survives every failure.

## Privacy, localization and interface

- Data, as [privacy.md](../privacy.md) asks: commit subjects stay on the device;
  only the approved text goes to Apple; drafts are stored locally.
- Check the App Store privacy answers.
- The app is English only today, so new strings will not meet
  [localization.md](../localization.md) until the app is localized.
- Follow [hig.md](../../hig.md): keyboard and VoiceOver access, and no
  information by colour alone.

## Related work

- [#39](https://github.com/holgerkrupp/branches/issues/39) reuses the version and
  localization reads.
- [#37](https://github.com/holgerkrupp/branches/issues/37) shows whether the text
  is present.
- [#30](https://github.com/holgerkrupp/branches/issues/30) is not required. Version
  plans can attach drafts later.
- [#66](https://github.com/holgerkrupp/branches/issues/66) keeps #29 as the owner
  of this text.

## Steps

1. App Store Connect: version ID, localization reads, guarded write, tests.
2. Drafting: commit selection, model request, tests.
3. Interface and local drafts on Mac, iPhone and iPad; documentation.
4. Verification with a real key and a signed build.
