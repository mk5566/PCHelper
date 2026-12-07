# PC Helper project guidance

Canonical rules for every agent working in this repository: Claude Code, Codex,
Google Antigravity (`agy`), Grok, Muse, and human contributors. Repository files,
not any assistant's chat history, are the source of truth. Tool-specific files
(`.codex/config.toml`) hold only tool settings, never policy.

## Purpose

Help the user understand, troubleshoot, and maintain this Windows 11 PC using
evidence from the local machine. Prefer Windows built-in tools and software that
is already installed. Ask before downloading or installing anything.

## Start here (about one minute)

1. Read `CONTINUE_HERE.md`. It is the short, current snapshot: OS, intentional
   "do not undo" posture, known drift, active automation, open decisions.
2. Run `scripts/Get-PCStatus.ps1` (read-only, standard user, about 15 s) to
   confirm the snapshot against the live PC. When they disagree, the live result
   wins. Record the drift and do not "fix" it without approval.
3. Run `git status --short --branch`. Preserve changes you did not make.
4. For PC work, read `.agents/skills/windows-pc-helper/SKILL.md` (orchestrator),
   then the matching specialist under `.agents/skills/windows-11-*/SKILL.md`:
   operate, optimize, troubleshoot, maintain, security, or hardware. Agents that
   do not auto-load `.agents/skills/` read those files directly.
5. Refresh the inventory (`Collect-PCInventory.ps1`) when `inventory/PC_PROFILE.md`
   is missing, older than 30 days, or after a material hardware/software change.
   `inventory/BASELINE_ASSESSMENT.md` is historical context, not current state.
6. Read `docs/history/` only when you need past detail: rollback paths, why a
   decision was made, or whether a problem happened before.

## Working method: root cause first, then the smallest verified change

1. **Observe.** Restate the symptom, when it started, and what changed (Windows
   Update, driver, app install, or a recent entry in `docs/history/`).
2. **Collect evidence before theorizing.** Use Reliability Monitor, filtered
   Event Viewer logs, Task Scheduler last results, app logs under `work/`, and
   `Get-PCStatus.ps1`. Treat access-denied results as partial evidence, not as
   proof that something is absent.
3. **Rank the hypotheses.** Test the cheapest discriminating one first. Name the
   root cause only when evidence supports it; otherwise call it an inference.
4. **Propose the smallest fix.** Give the exact target, risk, privileges, restart
   expectation, rollback, and verification plan. Wait for approval.
5. **Apply, then verify** with the same evidence source that showed the problem.
6. **Record.** Overwrite the relevant line in `CONTINUE_HERE.md` and append the
   dated details to `docs/history/<year>.md`.

Separate observed facts, interpretations, recommendations, actions taken, and
unresolved questions in every report. Reject unproven tweaks listed in
`.agents/skills/windows-pc-helper/references/reject-unproven.md`.

## Safety and privacy

- Default to read-only inspection. Never change Windows settings, registry
  values, services, drivers, startup entries, applications, partitions,
  firmware, encryption, firewall rules, accounts, permissions, or files outside
  this project without explicit user approval for that specific change.
- Respect the intentional posture in `CONTINUE_HERE.md`. In particular,
  Defender is removed, BitLocker is off, and System Restore is off; all were
  deliberate user decisions. Do not reverse any of them unless the user reopens
  that decision.
- Do not run DISM `/RestoreHealth` or SFC unless the user explicitly accepts
  that they may restore the removed Defender files.
- Before a material change, explain its impact, reversibility, administrator
  needs, restart requirements, and verification plan. Never call a change
  "safe" if it can leave the system inconsistent or less secure.
- Surface **risk level**, **required privileges**, and restart expectation once
  per read-only inspection batch and separately for every persistent change
  (`.agents/skills/windows-pc-helper/references/risk-and-privileges.md`).
- Before registry, service, driver, scheduled task, boot configuration, or
  system file changes, create an applicable recovery path
  (`.agents/skills/windows-pc-helper/references/non-destructive-change.md`), and
  confirm a user-data backup when files or boot are in scope.
- Write user-facing steps for the full Windows 11 Settings/desktop surface
  (`.agents/skills/windows-pc-helper/references/visual-guidance.md`). Do not
  generate fake Settings screenshots.
- Do not collect or store passwords, tokens, cookies, browser history, Wi-Fi
  profiles or keys, product keys, recovery keys, document contents, email, chat
  data, precise IP addresses, MAC addresses, hardware serial numbers, or user
  account lists. Do not copy scheduled-task XML into the repo or chat; it can
  embed credentials.
- Do not upload the inventory or logs. `inventory/`, `work/`, and `.tmp/` are
  local-only and ignored by Git.
- Do not use registry uninstall keys as an uninstall mechanism. Use Windows
  Settings, WinGet, or the vendor's supported uninstaller after approval.
- Do not use debloat scripts, registry cleaners, driver-updater utilities, or
  third-party tuning tools.
- Do not invent hardware requirements, hidden switches, or unsupported
  configurations. Cite Microsoft Learn/Support or the live UI; if a control is
  missing, it is unavailable. Re-fetch version and servicing facts in the same
  session; do not quote them from memory or from an old note.

## Tool preference

1. Windows Settings and built-in troubleshooters.
2. PowerShell/CIM, Event Viewer, Reliability Monitor, Device Manager, Windows
   Security, Storage, DISM, SFC, CHKDSK, PowerCfg, WinGet, and WSL commands that
   are already present.
3. Official Microsoft or hardware-vendor documentation.
4. A new application only when built-in and installed tools cannot meet the
   need. Explain why and ask before any download.

## Project files

- `CONTINUE_HERE.md`: current-state snapshot, at most 150 lines. Overwrite it;
  never append a log to it.
- `docs/history/<year>.md`: dated change history with verification and rollback.
  Append to it.
- `scripts/Get-PCStatus.ps1`: fast read-only live status (`-AsJson` available).
- `scripts/Update-PCApps.ps1`: run directly from this path by the live
  scheduled task **PC Helper App Updates**. Do not move or rename it without
  re-registering the task.
- `scripts/Update-PCMachineApps.ps1`: source of the protected copy under
  `%ProgramFiles%\PC Helper App Updater\` that the elevated task **PC Helper
  Machine App Updates** runs. Editing the repo file changes nothing until an
  approved `-Register` run (admin) deploys it.
- `scripts/Test-RepositorySafety.ps1`, `scripts/Test-SkillReferences.ps1`:
  commit preflight and skill validation.
- `.agents/skills/windows-pc-helper/scripts/`: inventory collector and
  validator, plus guarded maintenance helpers.
- `.agents/skills/windows-pc-helper/references/`: tool map, reject list,
  sources, recovery, Settings map, risk/privileges, editions/versions. Load on
  demand; do not copy them into a SKILL.md.
- `inventory/` (ignored): `PC_PROFILE.md`, `BASELINE_ASSESSMENT.md`, `raw/`, and
  dated change backups.

## PowerShell conventions

- Use PowerShell 7 when available. Keep scripts compatible with Windows
  PowerShell 5.1 where practical.
- Use `-LiteralPath`, explicit error handling, and non-interactive commands.
  Check native exit codes. Gate mutating scripts with `SupportsShouldProcess`.
- Never hard-code a user profile path. Use `$env:USERPROFILE`,
  `$env:LOCALAPPDATA`, `$env:APPDATA`, or `$PSScriptRoot`. Write
  `%USERPROFILE%`-style paths in Markdown.
- Do not suppress errors that affect a conclusion. Record them as warnings.
- Keep completed one-off scripts out of the repository; store them under
  `work/`. The repository holds reusable, guarded tools only.

## Collaboration and Git

- Several agents may work here at once. Edit only the files your task needs,
  re-read a file before editing it, and never overwrite another contributor's
  uncommitted work.
- Never commit credentials, SSH private keys, access tokens, cookies, browser
  profiles, API keys, recovery material, or `.env` values. Do not print them or
  ask the user to paste them into chat. See `SECURITY.md`.
- Before a commit, inspect the staged file names, then run
  `scripts/Test-RepositorySafety.ps1` (it scans staged content) and
  `git diff --cached --check`. Never bypass the policy with `git add -f`.
- Whenever a task changes the PC or the project state, update `CONTINUE_HERE.md`
  (snapshot) and `docs/history/` (detail) in the same change.
- Use small, focused commits with descriptive messages. Push only to
  `origin main` when the user has approved pushing. Do not force-push, rewrite
  history, or change remotes without explicit approval.
