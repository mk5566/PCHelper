---
name: windows-11-operate
description: Operate Windows 11 correctly across Home, Pro, Pro Education, Pro for Workstations, Enterprise, Education, SE, and LTSC. Covers Settings vs Control Panel, everyday tasks, privacy toggles, feature updates (26H2 GA enablement, 26H1 new-silicon only), accounts, and display. Use when the user asks how to use Windows 11, which edition they have, whether this PC is already on 26H2, privacy settings, or runs /windows-11-operate.
---

# Windows 11 operate

Load `windows-pc-helper` first. For build/edition/feature-update facts, open `../windows-pc-helper/references/editions-and-versions.md` and `../windows-pc-helper/references/sources.md` — do not restate those tables. Click-paths: `../windows-pc-helper/references/visual-guidance.md`. Risk reporting: `../windows-pc-helper/references/risk-and-privileges.md`.

## Identify, then advise

Run the identify commands in `../windows-pc-helper/references/editions-and-versions.md`. Last confirmed 2026-12-07: Home, 26H2, build 26300.10075. Re-fetch release information before quoting that build. Do not recommend 25H2 for this PC.

## Feature updates

Follow `../windows-pc-helper/references/editions-and-versions.md`. UI: Settings > **Windows Update** (`ms-settings:windowsupdate`) — status sentence, **Check for updates**, the feature update row if Windows Update shows one, **Pause for 1 week**. Update history is a subpage.

This PC is on 26H2. Do not install 26H1 here. Do not roll 26H2 back. Re-fetch before naming a KB or an end-of-update date.

`Risk: Low` (offered quality update) or `Medium` (feature update) · `Privilege: Standard` (UAC if the package requires it) · `Restart: Yes` for a feature update.

## Everyday Settings

Open **Start > Settings**. Left nav stays visible. Prefer a named path. Whole-pane layouts live in `../windows-pc-helper/references/visual-guidance.md` (Display, About, Accounts, Default apps, Optional features, Privacy & security).

- Change one named control. Undo is the same toggle.
- Privacy: Settings > **Privacy & security**. Change one app permission the user named. No privacy-pack `.reg`. Optional diagnostic data can be reduced; required diagnostics cannot be turned off on Home.
- Optional features: do not remove Print to PDF, WCF, .NET 4 Advanced Services, or Windows Search here without naming the lost function. `Risk: Medium` · `Privilege: Admin`.
- WSL is not installed. `wsl --install` only after approval. `Risk: Medium` · `Privilege: Admin` · `Restart: likely`.

## Configuration changes

Change ladder in `windows-pc-helper`. Prefer a Settings toggle. Registry/service/optional-feature edits require `../windows-pc-helper/references/non-destructive-change.md`.
