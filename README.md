# Windows PC Helper

A multi-agent workspace for understanding, troubleshooting, and maintaining one
Windows 11 PC with Windows-native tools and privacy-filtered local evidence.
It works with Claude Code, Codex, Google Antigravity, Grok, Muse, and humans.

- **Rules for every agent:** [`AGENTS.md`](AGENTS.md)
- **Current PC state (read first):** [`CONTINUE_HERE.md`](CONTINUE_HERE.md)
- **Change history:** [`docs/history/`](docs/history/)
- **Skills:** `.agents/skills/windows-pc-helper` (orchestrator) and
  `windows-11-{operate,optimize,troubleshoot,maintain,security,hardware}`
- **Secret policy:** [`SECURITY.md`](SECURITY.md)

Machine inventory, logs, and backups stay local in the ignored `inventory/`,
`work/`, and `.tmp/` folders. The collector excludes secrets, user content,
account lists, network addresses, Wi-Fi details, serial numbers, browser data,
product keys, and recovery keys.

## Useful requests

- "What is the current state of this PC?"
- "Why is this PC slow? Diagnose it without changing anything."
- "Find the root cause of this error, using Windows tools first."
- "Check storage health and tell me the safest cleanup options."
- "Check Windows security, update, firmware, and driver posture."

## Commands

```powershell
# Fast live status (read-only, standard user)
& '.\scripts\Get-PCStatus.ps1'

# Full inventory refresh and validation (read-only; writes only to inventory/)
& '.\.agents\skills\windows-pc-helper\scripts\Collect-PCInventory.ps1'
& '.\.agents\skills\windows-pc-helper\scripts\Test-PCInventory.ps1'

# Administrator inventory, from a normal PowerShell window
$adminScript = Join-Path $PWD '.agents\skills\windows-pc-helper\scripts\Run-AdminInventory.ps1'
$p = Start-Process powershell.exe -Verb RunAs -Wait -PassThru -ArgumentList ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}"' -f $adminScript)
"Admin inventory exit code: $($p.ExitCode)"

# Before every commit (scans staged content, validates skills)
& '.\scripts\Test-RepositorySafety.ps1'
```

If the execution policy blocks a script, run it for that process only:
`powershell -NoProfile -ExecutionPolicy Bypass -File <script>`.
