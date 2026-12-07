# Current state (snapshot)

Last verified: **2026-12-07** (Asia/Taipei) by Claude Code with Codex, Antigravity,
Grok, and Muse. Inventory: 2026-12-07, standard user, PASS with 4 expected access
warnings.

This file is the short current truth. **Overwrite it; never append a log.** Keep
it at 150 lines or fewer (the safety preflight enforces this). Dated detail,
verification, and rollback steps live in [`docs/history/2026.md`](docs/history/2026.md).
Confirm this snapshot against the live PC with `scripts/Get-PCStatus.ps1`. When
they disagree, the live result wins: record the drift here and fix nothing
without approval.

## System

- Lenovo IdeaPad Slim 5 16IMH9 (83DC), BIOS N7CN35WW, Core Ultra 7 155H, 16 GB,
  Intel Arc iGPU, 1 TB NVMe SSD (Healthy). C: has about 763 GB free of 952 GB.
- **Windows 11 Home 26H2, build 26300.10075.** 26H2 is GA and serviced. Do not
  propose 25H2 and do not roll back. Older notes that call 26300 an Insider build
  are wrong. Re-fetch Microsoft release information before quoting servicing dates.
- Secure Boot is on, TPM 2.0 is ready, and the firewall is on for all 3
  profiles. UAC is on, but its secure-desktop prompt is off. That is a known
  hardening gap: propose changing it, never flip it silently.

## Intentional posture: do not undo

Each item was a deliberate user decision. Change one only if the user reopens it.

- **Microsoft Defender Antivirus is removed** (2026-08-12) and no antivirus is
  registered. Its orphan `MDCoreSvc` stays disabled or absent. Do not run DISM `/RestoreHealth` or SFC unless the user accepts
  that Defender files may return.
- **BitLocker is off on C:** (2026-08-13). It stays off until a recovery-key plan
  exists.
- **System Restore, File History, and legacy Windows Backup are disabled**
  (2026-08-26). Windows RE and the OEM recovery partition are kept. Recovery is
  done by exporting the named object first; see
  `.agents/skills/windows-pc-helper/references/non-destructive-change.md`.
  Point-in-time restore is a separate feature. Do not disable it to "match".
- **Optional vendor services are disabled** (2026-08-26): `lfsvc`,
  `logi_lamparray_service`, `AISpeechService`, `SenaryAudioApp.Svc`,
  `UDCService`. Their driver packages were deliberately kept. `UDCService` was
  found re-enabled (Running/Automatic) and disabled again on 2026-12-07. The
  Lenovo UDC driver update (26.10.0.6, 2026-10-14) probably reset it, and a
  future driver update may do so again. `Get-PCStatus.ps1` flags that drift.
  Rollback backup: `inventory/udcservice-disable-20261207/`.
- **Edge Secure DNS** is enforced through Cloudflare by machine policy
  `HKLM\SOFTWARE\Policies\Microsoft\Edge` (`DnsOverHttpsMode=secure`), for Edge
  only (2026-10-15).
- **Startup apps are disabled** (2026-11-18): Edge auto-launch, Figma Agent,
  Telegram, and Whatup. Keep ChineseInputSwitcher and Keyguard autostart
  enabled.
- **Standalone Python is 3.15 only** (`C:\Python315`; 2026-11-11). Keep Hermes's
  private embedded Python and the uv-managed 3.11/3.12 runtimes.
- Removed apps stay removed: CaskaydiaCove Nerd Fonts, TeamAgentX, xinmeng.

## Drift and known issues (observed 2026-12-07)

- **The `PC Helper App Updates` task returned 0x1 on 2026-12-07 10:00.** Root
  cause from `work/app-updates.log`: the Bitwarden CLI step found no single
  official archive with a SHA-256 digest. Bitwarden was removed from the updater
  later that day, so the next run (2026-12-14) should not repeat it. The same run
  also logged "Failed in attempting to update the source: winget". It was
  report-only and has not been diagnosed.
- Hermes: the `nvidia-builder` model `deepseek-ai/deepseek-v4.1-flash` was
  retired 2026-11-16 (HTTP 410). The `gemini-agy` one-shot probe hung. Both are
  unchanged.
- OpenViking extraction and recall were never verified end to end: the Gemini
  free-tier quota returned HTTP 429 (2026-11-05).
- Windows Home has no supported permanent per-device exclusion for Intel GPU
  drivers from Windows Update (2026-10-27).

## Active automation

| Task | Runs | What |
| --- | --- | --- |
| PC Helper App Updates | Mon 10:00, user | Runs repo `scripts/Update-PCApps.ps1` directly; logs to `work/app-updates.log`. **Applies** updates for: Grok, agy, Codex, OpenCode, Claude Code, Herdr, cswap; portable Notepad++/HandBrake/MPC-BE; **all** WinGet-matched Microsoft Store apps; and Git through WinGet, but only if the machine task did not handle Git. **Report-only** for WinGet desktop packages, Chocolatey, and Android Platform-Tools. |
| PC Helper Machine App Updates | Mon 10:00, elevated | Runs a **protected copy** in `%ProgramFiles%\PC Helper App Updater\`. Repo `scripts/Update-PCMachineApps.ps1` is the source; run its `-Register` (admin) to deploy a change. Updates Chocolatey, Python 3.15, Node.js 26.x, and Git. |
| Hermes OpenViking SSH Tunnel | Logon, then every 5 min | `127.0.0.1:21933` to OpenViking on server `mk`. A last result of 0x800710E0 while the task is Running is normal: `IgnoreNew` skipped a duplicate start. |
| Hermes_Gateway | Logon + 30 s | Hermes gateway. Served profiles: `default`, `gemini-agy`, `gpt-work-a`, `nvidia-builder`, `work-director`. |

## Open decisions (user)

1. Delete the `%LOCALAPPDATA%\hermes-cleanup-quarantine-20261207\` quarantine?
   Keep it until the Edge automation profiles are confirmed expendable.
2. Deploy the hardened machine updater with an elevated
   `scripts/Update-PCMachineApps.ps1 -Register -WhatIf`, then `-Register`?
   Until then the protected copy runs the pre-hardening script.
3. Choose the replacement model for Hermes `nvidia-builder`.
4. Remove the leftover Python 3.14 machine registry and package-cache entries
   (elevated)? The retired helper is in `work/retired-scripts/`.
5. Uninstall the unused portable BleachBit and Bitwarden CLI folders?
6. BitLocker: only if a recovery-key storage plan is made.

## Local rollback material (ignored; never commit)

- `inventory/edge-dns-policy-change/`, `inventory/node-update-20261016/`,
  `inventory/hermes-opt-20261118/`, and other dated folders under `inventory/`.
- `%LOCALAPPDATA%\HermesOpenVikingTunnel\task-before-repetition-20261201.xml`
- `%LOCALAPPDATA%\hermes-cleanup-quarantine-20261207\` (with `manifest.csv`).
- Hermes ZIP backups from 2026-11-05 contain secrets. Keep them local only.
- `work/CONTINUE_HERE.full-before-20261207.md`: the full pre-restructure
  handoff, unsanitized.
- `work/retired-scripts/` holds the completed one-off scripts (Nerd Fonts, vendor
  services, backup/restore removal, Python 3.14 remnants).
  `work/local-scripts/Apply-AntigravityHarmonyFont.ps1` reapplies the Antigravity
  font patch. It targets 2.8.1 and needs PowerShell 7.

## Repository

- Remote `origin` = `git@github.com:mk5566/PCHelper.git`, branch `main`. Push
  only with user approval. Never force-push.
- 2026-12-07 restructure:
  - `AGENTS.md` is now the single rule file; it absorbed `COLLABORATION.md` and
    `PROJECT_STATUS.md`.
  - This file is now the snapshot, and history moved to `docs/history/`.
  - Added `scripts/Get-PCStatus.ps1`.
  - The safety preflight now scans staged content.
  - The skills were corrected for 26H2 GA and Point-in-time restore.
- 2026-12-07 updater hardening (separate reviewed change):
  - Both updaters support `-Check`/`-WhatIf` and share the lock
    `Global\PCHelperAppUpdates`; a scheduled run waits up to 90 min for it.
  - Portable swaps keep the previous generation, roll back automatically, and
    never delete user config.
  - `Update-PCMachineApps.ps1 -Register` stages the copy atomically and restores
    the old copy and task if registration fails.
  - The user script is live from the next run, 2026-12-14. The machine side is
    **not deployed** until an approved elevated `-Register`.

## Next action

The next Monday run is 2026-12-14. Afterward, run `scripts/Get-PCStatus.ps1` and
confirm that the App Updates task result is 0x0, that `work/app-updates.log`
shows the new lock and verification lines, and that `UDCService` is still
Disabled. Then ask about open decision 2 (deploying the machine updater).
