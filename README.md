# WaddonSync

WaddonSync is a Windows desktop app for backing up and restoring World of Warcraft addons and settings.

It is for players who want a simple way to save their addon setup, keep local backups, and optionally store backups in Google Drive.

## What it does

- Back up your WoW WTF and Interface folders, locally or to Google Drive.
- Finds World of Warcraft on every drive: game versions can live on different drives (Retail on D:, Classic on C:). Any other WoW folder can be added by hand.
- Pick which game versions to back up and restore (Retail, Classic, Classic Era, Anniversary, PTRs, and any other `_version_` folder).
- Include or exclude SavedVariables, keybindings, Config.wtf and addons.
- Backups and restores run in one window with steps and a progress bar; a Google Drive backup only reports success once the file has been read back from Drive and matches (size and MD5).
- Save slots on Google Drive: add a new save or overwrite one.

## Download and install

Download `WaddonSync-Setup.exe` from the [latest release](https://github.com/Yukisando/WaddonSync/releases/latest) and run it. It installs for your Windows user only (`%LOCALAPPDATA%\Programs\WaddonSync`), with no admin prompt.

WaddonSync checks for updates at start, every day and when Settings opens, and installs them from Settings > Advanced settings > Updates (the download is checked against GitHub's SHA-256 digest). Uninstall from Settings > Advanced settings > Uninstall, or from Windows' Installed apps.

Copies older than 1.2.0 were installed in Program Files; the first update moves WaddonSync to your user folder and removes that copy (Windows asks once).

## Safety and trust

Things users should know before using WaddonSync:

- Releases are published on this GitHub repository.
- Each release contains one file, `WaddonSync-Setup.exe`.
- WaddonSync does not require a WaddonSync account, subscription, or paid service.
- Google Drive support is optional.
- If you connect Google Drive, the app only works with the Google account you authorize.

## First-time setup

1. WaddonSync looks for World of Warcraft on every drive. If a version is missing, press **Add a WoW folder** and pick the folder that holds `_retail_`, `_classic_`, etc.
2. Tick the game versions and choose what to include.
3. Press **Back up to Google Drive** (signs in the first time) or **Back up on this PC**.

## Google Drive support

Google Drive is optional.

When you connect Google Drive, WaddonSync uses Google OAuth to request access to files created or opened by this app. It does not need broad access to everything in your Drive for normal use.

## Data and privacy

WaddonSync works with files on your machine and can optionally upload backup archives to your own Google Drive account.

Things users should know:

- Local settings and logs are stored on the local machine.
- The Google sign-in is stored locally, encrypted with Windows DPAPI for your Windows user.
- Backups uploaded to Google Drive go to the Google account the user authorizes.
- The app does not require a separate WaddonSync account.
- Other users cannot use this repository to access your Google Drive account.

If you share logs when reporting a bug, review them first in case they include file paths or other local machine details.

## Running from source

Google Drive needs the OAuth client passed at build time:
`flutter build windows --dart-define=GOOGLE_CLIENT_ID=... --dart-define=GOOGLE_CLIENT_SECRET=...` (without them the app runs with Drive disabled).

## Releasing

Bump `version:` in `pubspec.yaml`, write `release-notes/vX.Y.Z.md`, commit, then push a tag `vX.Y.Z`. The workflow tests, builds, packs `WaddonSync-Setup.exe` with Inno Setup and publishes the release. Pushing to `main` alone ships nothing.

## Notes and limitations

- Windows only.
- World of Warcraft folder detection is best-effort. You can always choose the folder manually.
- Unsigned builds may trigger SmartScreen or antivirus reputation warnings more often than signed builds.

## Reporting issues

If something breaks, open an issue with:

- what you were trying to do
- what happened instead
- app version
- relevant log lines if available
