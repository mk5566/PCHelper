# Authoritative sources

Re-fetch before stating servicing dates, known issues, builds, KBs, or processor lists as current. Prefer Microsoft Learn, Microsoft Support, Windows Hardware Compatibility Program, and the PC/CPU/GPU/NIC/storage vendor. Do not quote those numbers from this file.

Do not invent hardware requirements, hidden switches, or unsupported configurations. If it is not on this page or a live re-fetch of these URLs, do not state it as a requirement or as a supported workaround.

## Servicing and editions

Family map and the rule for this PC: `editions-and-versions.md`. Current posture: `../../../../CONTINUE_HERE.md`. Dated history: `../../../../docs/history/2026.md`.

| Claim | Source |
|---|---|
| Annual feature update; Home/Pro 24 months, Enterprise/Education 36 months; monthly cumulative B releases. Re-fetch before quoting a date or build | [Windows 11 release information](https://learn.microsoft.com/en-us/windows/release-health/windows11-release-information) |
| 26H2 (family 26300) is GA and is the enablement update for eligible 24H2 and 25H2 devices. 26H1 (family 28000) is new silicon only, not an in-place update for this PC | [What's new in Windows 11, version 26H2](https://learn.microsoft.com/en-us/windows/whats-new/whats-new-windows-11-version-26h2) and release information |
| Prefer `Get-CimInstance` and Settings for inventory. Do not write new `wmic` steps | Microsoft WMIC deprecation |

Confirm DisplayVersion, `CurrentBuild`, and `UBR` with the identify commands in `editions-and-versions.md` before advising a feature update.

## Platform requirements

| Claim | Source | Date on page |
|---|---|---|
| 64-bit compatible CPU (2+ cores, 1 GHz+), 4 GB RAM, 64 GB storage, DirectX 12 + WDDM 2.0, UEFI Secure Boot capable, TPM 2.0, 720p 9"+ | [Windows 11 requirements](https://learn.microsoft.com/en-us/windows/whats-new/windows-11-requirements) | 2026-07-14 |
| Home OOBE requires internet + Microsoft account | Same | 2026-07-14 |
| Feature extras: BitLocker To Go and Client Hyper-V are Pro and above; DirectStorage needs NVMe + DX12 SM 6.0; Wi-Fi 6E needs IHV hardware + AP | Same | 2026-07-14 |
| VMs: Gen 2, vTPM, Secure Boot, 4 GB, 2 vCPU; host CPU generally must be on the supported list | Same | 2026-07-14 |
| TPM 2.0 not supported in Legacy/CSM BIOS; Native UEFI only | [TPM recommendations](https://learn.microsoft.com/en-us/windows/security/hardware-security/tpm/tpm-recommendations) | 2025-08-15 |
| Supported processor list (do not guess) | [Windows processor requirements](https://learn.microsoft.com/en-us/windows-hardware/design/minimum/windows-processor-requirements) | re-fetch |

## Integrity, storage, power, graphics, hardware

| Claim | Source |
|---|---|
| DISM `/ScanHealth` scans; `/CheckHealth` reports healthy / repairable / non-repairable; `/RestoreHealth` repairs, optional `/Source` and `/LimitAccess` | [Repair a Windows Image](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/repair-a-windows-image?view=windows-11) |
| `sfc /scannow` scans protected files and replaces incorrect Microsoft versions | [System File Checker](https://learn.microsoft.com/en-us/troubleshoot/windows-server/installing-updates-features-roles/system-file-checker) |
| Storage Sense: Settings > System > Storage; temp files, user-content cleanup, cloud dehydration; cadence daily/weekly/monthly/low space | [Configure Storage Sense](https://learn.microsoft.com/en-us/windows/configuration/storage/storage-sense) |
| Power mode: Best power efficiency / Balanced / Best performance under Settings > System > Power & battery; Energy saver is separate | [Change the power mode](https://support.microsoft.com/windows/change-the-power-mode-for-your-windows-pc-c2aff038-22c9-f46d-5ca0-78696fdf2de8) |
| VBS and HVCI (Memory Integrity) on by default on capable new Windows 11 installs | [Silicon-assisted security](https://learn.microsoft.com/en-us/windows/security/book/hardware-security-silicon-assisted-security) |
| Third-party hypervisors conflict with Hyper-V, Memory Integrity, Credential Guard | [KB3204980](https://learn.microsoft.com/en-us/troubleshoot/windows-client/application-management/virtualization-apps-not-work-with-hyper-v) |
| WHCP: systems and drivers tested with HLK; look up certified products rather than unsigned packs | [WHCP](https://learn.microsoft.com/en-us/windows-hardware/design/compatibility/) |
| Windows Update installs recommended drivers and exposes optional drivers; if Windows Update cannot find one, check the hardware manufacturer | [Automatically get recommended and updated hardware drivers](https://support.microsoft.com/windows/hardware/drivers/automatically-get-recommended-and-updated-hardware-drivers) |
| HAGS UI appears when supporting GPU hardware and a WDDM 2.7+ driver expose the feature | [Hardware Accelerated GPU Scheduling](https://devblogs.microsoft.com/directx/hardware-accelerated-gpu-scheduling/) |
| `hypervisorlaunchtype Off` controls hypervisor launch for a BCD boot entry; restart and verify rather than infer policy overrides | [BCDEdit /set](https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/bcdedit--set) |
| Manual `/StartComponentCleanup` immediately deletes superseded component versions; `/ResetBase` makes current update packages non-uninstallable | [Clean Up the WinSxS Folder](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/clean-up-the-winsxs-folder?view=windows-11) |

## Recovery

| Claim | Source |
|---|---|
| System Restore: monitored Windows files and registry, not firmware. Intentionally off on this PC — do not re-enable | [Restoring the system](https://learn.microsoft.com/en-us/windows/win32/sr/restoring-the-system) |
| Point-in-time restore is a different VSS feature (local files included, about 72 hours, started from WinRE). Read the live Recovery page. Do not delete its snapshots to enforce the System Restore decision | [Point-in-time restore](https://learn.microsoft.com/en-us/windows/configuration/point-in-time-restore) |
| Reset this PC lives at Settings > System > Recovery; it is a reinstall, not a tweak rollback | [Reset your PC](https://support.microsoft.com/windows/reset-your-pc) |

## Discarded as sources

Forum tweak lists, TenForums/ElevenForum registry packs (unless they only cite a Microsoft doc), YouTube “FPS boost”, OEM-blog copies of those lists, and any page that does not name a primary Microsoft or hardware-vendor document.
