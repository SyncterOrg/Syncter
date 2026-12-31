# Changelog

Changes that people notice. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and version numbers follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html). Longer articles are on the
[website](https://syncter.com/changelog/).

There is no public release yet.

## [Unreleased]

### Added

- **Layouts for tablets, foldables and split windows.** Every main screen fits these sizes, with its back arrow and actions in view. Typed text, the scroll position and the open folder stay when a phone folds, a tablet turns or a window changes size.
- **Report and block in Shares.** The … beside a file somebody sent you reports the file or blocks its sender. A pasted link can be reported too. Each share now names who sent it, so the person you share with sees your email address.
- **[Terms of use](https://syncter.com/terms/).** Sign-up links to them, and Syncter shows the rules once before your first share. In the CLI, the first `syncter share create` needs `--agree-terms`.
- Settings, **About & help**, opens the terms of use and lists the licences of the software Syncter is made with.
- **For people who run a server:** `ABUSE_EMAIL` gets reports about shared files, and `syncter-server stop-sharing <email>` turns off the sharing of an account.
- **Passkeys on phones.** Android and iPhone ask their own passkey prompt to add a passkey, to confirm a sign-in and to open your keys. It works after the server's domain names the app.
- **Invite links open the app on phones.** A link to a workspace on api.syncter.com opens Syncter instead of the browser, when Syncter is installed.
- **Delete your account without the app.** [syncter.com/delete-account](https://syncter.com/delete-account/) says how, and what is deleted.
- Settings, **About & help**, opens the privacy policy. It replaces the short text that was there.
- **The Mac app is signed and notarized.** macOS opens a downloaded Syncter without a warning.
- **Long jobs go on when you leave the app on Android.** A backup, a restore or a transfer keeps running while you use other apps, with its progress in a notification. An iPhone keeps its screen on while a job runs.
- Settings on Android says when the phone would stop the backups of an app that nobody opens, and opens the page to turn that off.
- **[Syncter as a drive on your computer](https://syncter.com/changelog/2026-12-22-desktop-drive/).** Open Syncter's connections, folder pairs and backups in Finder, Windows Explorer or a Linux file manager.
- **[Workspaces for teams](https://syncter.com/changelog/2026-12-22-workspaces/).** A workspace has its own backups, storage, members and policies, with roles, restore approval, company sign-in and an audit log.
- **[Files browser: versions, pins and search](https://syncter.com/changelog/2026-12-22-files-browser/).** Browse versions on a time strip, find every version of a file, keep files on this device, search names, and see sync pairs and refused files.
- **[Accounts, two-step sign-in and passkeys](https://syncter.com/changelog/2026-12-22-accounts/).** Create an account or use Syncter without one, sign in with a second step, and manage your devices, password and recovery key.
- **[The syncter CLI signs in to accounts](https://syncter.com/changelog/2026-12-22-cli-accounts/).** New commands for accounts, backups from other devices, Files and workspaces. The local vault opens with this computer's device key.
- **[Pause, resume and cancel](https://syncter.com/changelog/2026-12-14-pause-resume-cancel/).** Backups, restores and downloads can now be paused, resumed or cancelled. A cancelled backup keeps its uploaded data for the next run.
- **[Retention, battery rules and file-change triggers](https://syncter.com/changelog/2026-12-14-retention-rules/).** Retention now runs as part of maintenance, backups honour battery and Wi-Fi rules, and the daemon can start a backup when files change.
- **[The syncter CLI shares the app's vault](https://syncter.com/changelog/2026-12-13-cli-vault/).** Desktop bundles now include the syncter CLI. It reads the app's data directory and encrypted vault, and adds daemon, folder sync and maintenance commands.
- **[A guided first backup](https://syncter.com/changelog/2026-11-29-guided-first-backup/).** The first-run flow now walks through the first backup, and the Backup tab is simpler. This is still pre-release software.
- **[Encrypted file sharing, end to end](https://syncter.com/changelog/2026-11-14-encrypted-sharing/).** Share files through the Syncter relay. Files are encrypted on the device before upload, and recipients decrypt them locally.
- **[Folder sync gets schedules and conflict review](https://syncter.com/changelog/2026-11-10-folder-sync/).** Folder sync pairs support copy, mirror, move and two-way modes, on-change or timed schedules, conflict review and safe trash retention.
- **[Repository check, repair and prune](https://syncter.com/changelog/2026-11-10-repository-maintenance/).** Repository maintenance covers deep checks, index rebuilds, snapshot repair, prune dry runs and lock removal from the app or CLI.
- **[Recover a file from any version, safely](https://syncter.com/changelog/2026-11-09-recover-safely/).** Pick a version, inspect the files, choose a destination. Restore now has an explicit overwrite rule, a dry run and guarded delete options.
- **[Native apps, standalone web and embedded web](https://syncter.com/changelog/2026-08-16-web-runtimes/).** The same engine runs on desktop, mobile and the browser through Wasm. Standalone and embedded web both handle remote repositories.

### Changed

- The sign-in screen shows Google, Apple, Microsoft and GitHub as a row of logos. On a phone, it and the page for a new account open without the keyboard, so the row can be seen.
- On an iPhone, signing in with a provider or to a storage opens a sheet over Syncter instead of the browser.
- Emails from the server (codes, invites and security alerts) show the Syncter logo and have a clear layout in light and dark. They load nothing from other servers and still carry a plain text version.
- Deleting your account, a workspace or a file on a storage without a trash, and **Recover and delete**, now need a press and hold. A single tap no longer does it, because none of them has an Undo.
- On a phone you can drag through a backup's versions. Before, each older version took one tap.
- **Columns** works on a phone when you look inside a backup. The folders beside the open one are tabs: tap one, or swipe the list sideways. A tap on a file shows it first, and it downloads only when you choose **Open**. There you can also recover that one file.
- **Files** has **Columns** on a phone too, with the same tabs.
- Every field for a new password shows how strong the password is while you type.
- **[Screen tone: a calmer, sharper interface](https://syncter.com/changelog/2026-12-15-screen-tone/).** Every screen, dialog and toast moves to one quieter visual system, with clearer hierarchy and the same halftone language as the website.
- **[Repositories use the standard restic layout](https://syncter.com/changelog/2026-11-18-restic-standard-layout/).** Repositories use restic's standard on-disk layout and shared operations, so existing restic tools can inspect them with a password key.
- **[A Files-first three-tab shell](https://syncter.com/changelog/2026-11-18-files-first-shell/).** The app moves to a Files, Backup and Settings shell with per-tab navigation, refreshed repository indexing and browser sync through the platform bridge.

### Fixed

- On a phone, a folder in **Files** and **Transfers** keep their margin at the top. Before, the title touched the edge of the screen.
- Passkeys and security keys work in the web app. Before, the browser refused every request, and an unlock lacked the values that the server sends for each passkey.
- A transfer that ended while Syncter's database could not be written is saved a moment later. Before, it was shown as running until the next start.
- On phones and computers, a storage sign-in for OneDrive, Google Drive or Dropbox can be finished only by the app that started it.
- A folder sync that moves files, and Replace in Files, refuse to run when both sides are the same folder. Before, the file could be deleted.
- Names that end in a space are backed up and restored as they are. Before, the file or folder of the same name without the space was used.
- An excluded folder whose name ends in a space stays out of the backup. Before, the folder of the same name without the space was left out.
- A folder that holds only files of Finder or Windows, such as `.DS_Store`, counts as empty: a mirror or two-way sync asks before it removes the files on the other side.
- A `.stignore` list that takes only some folders now takes what is inside them.
- Repair and cleanup stop when a file of the backup cannot be read. Before, they could take it for a missing one and remove versions.
- Sign-out, the app lock and workspace storage logins are more reliable.
- Turning the drive on or off in the app also reaches the Syncter daemon.
- A public link says when it ends. Google Drive links have no end date, so the app no longer asks for one.
- Storage sign-in without an account uses the server you chose, else `https://api.syncter.com`.
- Scheduled backups, folder syncs and cleanups run in the app on computers. Before, only the Syncter daemon ran them.
- Android phones and iPhones run scheduled backups and folder syncs, also while Syncter is closed and the phone allows it.
- A scheduled backup that fails is named in a notification, at most once a day, and in the menu of the tray icon until it works again.
- Release builds for Android show their notifications.
- A backup starts for changed files in more cases: new folders, folders behind a link, and folders that the system cannot watch, which are now read every hour.
- A backup that runs when files change is tried again after it was given up, without a new change. Before, the last changes could stay without a backup.
- A folder sync stops at files that are only in iCloud, on macOS 13 and iOS 16 or older. Before, they looked deleted.
- The browser keeps cloud sign-ins valid during long work.
- **Rewrite** of a backup version says what it does: it makes a copy without the chosen paths, and the original stays until you delete it. A path that is not in the version is named, and no copy is made.
- An action that fails after you left its page still tells you: restores and other actions in Files, deleted versions, revoked shares, a deleted account, company sign-in and Undo in **Never back up**.
- Closing **Fetching** no longer empties the app window.
- The **New sign-in** sheet closes when another device has answered, and has a **Close** button.
- Leaving a sign-in page while Syncter signs in no longer blocks the next sign-in.
- **Forgot PIN**: a new installation without any keys starts without the old lock, and signing out turns the app lock off.
- The app lock says when a change could not be saved, and keeps the old PIN or password.
- Deleting a local file on Windows moves it to the Recycle Bin. Before, the delete failed or the app could stop. An item that the Recycle Bin cannot take, such as a file on a network share, is not deleted.
- On Windows, `syncter ls`, `syncter dump`, `syncter rewrite` and `syncter restore --include` find a path such as `C:\Users\me` in a backup.
- On Windows, a transfer or backup tries again later when the storage cannot be reached, and the app says so. Before, it failed.
- On Windows, `syncter daemon` no longer stops when many files change at once, and Syncter's own temporary files no longer start a backup.
- Syncter reads the free disk space on Windows too: the warning for low space shows, and a restore that does not fit is refused before it starts.
- One account can have up to 200 active shares with one other person.
- While a workspace requires company sign-in, only the Owner can remove one of its email domains.
- After "This wasn't me", the page for the new password can be opened again if you leave it by accident.
- In the browser, what you chose to leave out also applies to the files of a folder you pick, and names keep their spaces and backslashes in a backup.
- Versions that another device made can be compared, and the storage statistics count the newest backup.
- A backup version that cannot be read at the moment is no longer called damaged, and one that was saved before **Cancel** counts as done.
- A change to a backup or folder pair on one device is no longer undone by a device whose clock is ahead.
- An encrypted folder pair whose key is not on this device stops and asks you to sign in. Before, it could make a new key.
- **Replace** in Files keeps the old item until the new one is there, also on a storage without a trash.
- Two Syncter programs that start at the same moment no longer disturb each other's data.
- `syncter daemon --headless --once` ends with exit code 1 when a backup, health check, cleanup or folder sync failed, and an `--interval` below one second is refused.
- A restore of chosen files names the ones that the version does not hold, and restores the rest. Before, it said nothing about them.
- On Windows, a restore names files from a Mac or Linux whose names contain a colon. Before, their content went to a place where nobody would find it.
- A backup of a folder that is only a link says so and names the folder to choose instead.
- `syncter pair add` and `pair edit` refuse `--max-delete` for a pair that is not a mirror. The other modes never used the limit.
- After **Rewrite**, a sheet offers to delete the original version.
- A list of versions no longer shows deleted ones, and another message no longer ends the time to undo a delete.
- A restore uses the options you confirmed. **Pause** also holds the restores that wait behind the one that runs.
- **Restore** says when the version you came from no longer exists. Before, it chose the newest one.
- Opening or sharing a file waits while a download runs.
- A new sign-in for a storage replaces the stored one only after it opened the backup. The form keeps the vendor of a WebDAV storage, the domain of an SMB one and the key file of SFTP.
- After "This wasn't me", leaving the page for a new password asks first.
- Signing out without a connection says that it reached this device only, and the app shows **Personal** again.
- Settings of a newer version of the app stay when an older one syncs, and "Sync complete." shows only when the folder pairs synced too.
- On iPhone, a backup of several folders can read each of them. On a Mac, a folder on a network share that is off no longer blocks the app at its start.
- **Files** says why a folder cannot be opened in Columns, why an item stays on this device, and when the conflicts of a folder pair cannot be shown.
- **Retry** shows only for a failed backup, and a backup that cannot be created is told also after **Cancel**.
- Windows and Linux show notifications for finished and failed work, and the notice when you close the window for the first time.
- The menu of the tray icon offers **Pause** only while a backup runs. **Pause backups** did nothing at other times.
- A copied recovery key or recovery code leaves the clipboard after one minute. On Android, it leaves when you come back to Syncter after that minute; in the browser, it stays.
- When a chosen folder is only a link, the app names the folder to choose instead.
