# Credential and secret policy

## Never commit

- API keys, tokens, passwords, SSH private keys, certificates, recovery codes,
  cookies, browser data, or credential exports.
- Real `.env` files, machine inventory, diagnostic output, logs, or backups.
- Scheduled-task XML exports. They can embed credentials; keep them under
  ignored `inventory/` or `%LOCALAPPDATA%` only.
- Literal user-profile paths or usernames. Write `%USERPROFILE%`,
  `%LOCALAPPDATA%`, or `%APPDATA%` instead.

## Safe local storage

Use Windows Credential Manager, the SSH key files under `%USERPROFILE%\.ssh`, an
ignored local `.env` file, or the connected tool's secret store. Share only
public keys, and only when setup needs them.

## Before every commit

1. Inspect `git status --short` and the staged file names.
2. Make sure no ignored local file was force-added.
3. Run `scripts/Test-RepositorySafety.ps1`. It scans staged and untracked
   content for secret markers and private paths. Then run
   `git diff --cached --check`.
4. Stop and remove any sensitive value before committing.

## If a secret is exposed

Treat it as compromised. Revoke or rotate it at the provider immediately, then
remove it from the working tree and publish a corrective commit. History
rewriting alone does not make a pushed secret safe. Do not paste the secret
into chat while investigating.
