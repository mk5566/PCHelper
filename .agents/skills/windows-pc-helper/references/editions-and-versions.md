# Editions and versions

Load only when identifying the OS or advising a feature update. Re-fetch [release information](https://learn.microsoft.com/en-us/windows/release-health/windows11-release-information) before stating a build, KB, or end-of-update date. Do not quote numbers from this file as current.

## Build families

Checked 2026-12-07 against Learn. These are families, not a servicing bulletin:

| Build family | Version | Notes |
|---|---|---|
| 26100 | 24H2 | Home/Pro updates have ended. |
| 26200 | 25H2 | Enablement on 24H2. |
| 26300 | 26H2 | GA. Enablement for eligible 24H2 and 25H2 devices. |
| 28000 | 26H1 | New-silicon devices only. Not an in-place update from 24H2, 25H2, or 26H2. |
| 22631 | 23H2 | Home/Pro past end of updates. Re-fetch the Enterprise/Education date. |

Last confirmed on this PC (2026-12-07, registry): Windows 11 Home, DisplayVersion 26H2, build 26300.10075. Trust `../../../../inventory/PC_PROFILE.md` when it is newer. `../../../../inventory/BASELINE_ASSESSMENT.md` is historical and optional; if its build disagrees with the profile, do not quote it.

Identify:

```powershell
Get-ComputerInfo | Select-Object WindowsProductName, WindowsVersion, OsBuildNumber, OsArchitecture, CsPCSystemType
Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' |
  Select-Object DisplayVersion, CurrentBuild, UBR
```

## Edition capabilities (do not invent others)

- **Home:** Settings and built-in tools. No Client Hyper-V, BitLocker To Go, gpedit, or RDP *host*. OOBE needs internet + Microsoft account. S mode exists only here; leaving it is one-way and needs internet.
- **Pro / Pro Education / Pro for Workstations:** Group Policy, Hyper-V (SLAT), BitLocker To Go, RDP host.
- **Enterprise / Education:** 36-month feature-update support. Re-fetch before stating hotpatch eligibility.
- **SE:** last supported feature version is 24H2.
- **Enterprise LTSC 2024:** 24H2 only; no 25H2 enablement path.

## Feature-update rules

- This PC is on 26H2. Do not propose 25H2. Do not roll 26H2 back because an older note called 26300 an Insider build.
- Do not install 26H1 on this PC.
- Prefer Settings > Windows Update, not a full ISO. Re-fetch release information before naming the offered package.
- Do not use labconfig, `AllowUpgradesWithUnsupportedTPMOrCPU`, or Rufus TPM bypass.
- Pause only from Settings (max five weeks). Do not hide KBs without a named regression.
