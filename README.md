# win-test

Windows smoke tests for an accounting program's installers (install, upgrade over an older version, data location,
database guard, save/backup/restore, sub-device). Runs on free GitHub-hosted Windows runners with fake data only.

* `installers.enc` is AES-256 encrypted; the key lives only in this repo's Actions secret.
* The workflow runs manually or on a push, never for pull requests, and uploads only text results.
* No source code, activation keys or real data are in this repository.
