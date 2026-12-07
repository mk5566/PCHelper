# Non-destructive system modification

Applies before any change that touches the **registry, services, drivers, scheduled tasks, boot configuration (BCD), or system files**. Settings toggles that Windows exposes in the Settings app still need approval and a stated rollback, but they do not automatically require a restore point. Choose a recovery method that can actually reverse or contain the named change.

Never call a change **“safe”** if it can leave the system inconsistent, less secure, or harder to boot. Label every step with risk and privileges (`risk-and-privileges.md`).

## Before the change (required)

1. **State the exact scope.** Name the object (service, driver, value, task, BCD entry, file), the machine vs user hive, whether other apps share it, and whether security or hardware can break.
2. **Prefer the Settings or MMC surface** that changes only that object. Do not ship a `.reg` or service-disabling script that also touches unrelated keys.
3. **Create or confirm an applicable recovery path.** On **this PC**, classic System Protection / System Restore was **deliberately disabled** (2026-08-26). Do **not** re-enable it or run `Checkpoint-Computer` unless the user reopens that decision.
   - **Point-in-time restore** (Settings > System > Recovery, and WinRE Troubleshoot) is a different VSS feature. It includes local files and keeps points for about 72 hours. Read the live page. Do not assume it is on or off. Do not turn it off, and do not delete its snapshots, to enforce the System Restore decision. It is not the rollback for one registry value.
   - Export the named object to an ignored path under `inventory/` before the edit: `reg export` of the exact key, `Get-ItemProperty` of the value, `sc.exe qc` for a service, `Export-ScheduledTask`, or `bcdedit /export`. Stop High-risk work if that export failed.
   - Device Manager **Roll Back Driver**, or the previous official package, for a single-driver change.
   - Confirm a user-data backup if the change can affect files or boot (disk repair, feature update, firmware, reset).
   - Windows RE for unbootable Windows. Re-check `reagentc /info` before relying on it. The last confirmation is from 2026-08-26.
   - Firmware uses the OEM BIOS/UEFI recovery procedure. Neither System Restore nor Point-in-time restore reverts firmware.
4. **Write the rollback** in the same message: UI path or command, and what “success” looks like after rollback.
5. Wait for explicit approval.

System Restore reverts monitored Windows files and registry state, not firmware or user documents ([Restoring the system](https://learn.microsoft.com/en-us/windows/win32/sr/restoring-the-system)). Point-in-time restore is a separate feature ([Point-in-time restore](https://learn.microsoft.com/en-us/windows/configuration/point-in-time-restore)). Do not enable System Protection as a prerequisite for an ordinary change.

## Roll back (this PC)

- Named object: restore the exported registry value, service or task config, or BCD entry.
- Driver-only: Device Manager → device → Properties → **Driver** → **Roll Back Driver**. If greyed out, reinstall the last known-good OEM/IHV package.
- Windows still boots: hold Shift and choose Restart, or Settings > System > Recovery > Advanced startup > **Restart now**. Then Troubleshoot > Advanced options.
- Windows does not boot: use the automatic WinRE screen, then Troubleshoot > Advanced options. Use Startup Repair, or Point-in-time restore when that entry is present. Do not offer classic System Restore. Do not start from Settings.
- Do not offer **Reset this PC** as the rollback for a registry, service, or driver change. Reset is a reinstall path.
- Firmware: follow only the PC manufacturer's documented recovery or rollback for the exact model and installed firmware.

For High-risk work, stop if no adequate recovery path exists (export + WinRE + user-data backup). Do not re-enable System Restore to cover the gap.

## After the change

Verify the stated success check. If the system is worse, roll back immediately using the written path. Record what was done; do not leave a half-applied script.
