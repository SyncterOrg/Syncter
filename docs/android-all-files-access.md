# Android All files access

Syncter asks for **All files access** (`MANAGE_EXTERNAL_STORAGE`) on Android 11
and later because it is a backup and restore app. People pick folders on the
phone, such as Camera, Pictures and Downloads, and Syncter reads those folders
to back them up. It also writes to folders people pick when they restore or
export files. Android hides shared storage from apps without this permission,
so a backup without it would contain no user files. On Android 10 and older,
Syncter uses the `READ_EXTERNAL_STORAGE` and `WRITE_EXTERNAL_STORAGE` runtime
permissions instead.

Syncter does not need All files access for `Android/data` or `Android/obb`,
and Android does not allow apps to read those folders even when access is
granted. Syncter checks picked paths and tells people that those folders cannot
be backed up.

Outside Google Play, no declaration is needed.

## Google Play declaration

Google Play allows `MANAGE_EXTERNAL_STORAGE` when file access is core to a
backup and restore app. The release must declare the permission in Play Console
before it is reviewed. In the **All files access permission** declaration,
explain the use in plain words, for example:

> Syncter is a backup and restore app. It needs All files access to back up
> folders the user chooses on the device, such as Camera, Pictures and
> Downloads, and to restore or export files to a folder the user chooses.
> Syncter reads and writes only the folders the user selects for a backup,
> restore or folder sync. It does not access `Android/data` or `Android/obb`.
> Without this permission Android hides shared storage and backups of phone
> folders are empty.

Also provide a link to the short demonstration video described below. The
declaration, the permission and the video must match what the app actually
does. Submit the declaration before the release that contains the permission.

## Demonstration video shot list

Record a short, unedited screen capture on a device or emulator with a clean
install of Syncter. Keep the text readable and show the full flow in one take.
The declaration of the `dataSync` service can use the same video:

1. **Open Syncter.** Launch the app and show the start screen.
2. **Add a phone folder.** Go to "What should we back up?" and tap "Add a
   folder" (or a suggested folder such as Camera). Show the folder picker and
   choose a folder inside shared storage.
3. **Show the notice.** Point out the notice on the page: "Allow access to your
   files" with "Android hides your folders until you allow it." and the ALLOW
   button.
4. **Tap ALLOW.** Show the app opening Android's "All files access" page for
   Syncter.
5. **Grant access on the system page.** Turn on "Allow access to all files" for
   Syncter, then return to the app. Show that the notice disappears and the
   chosen folder is listed.
6. **Back up.** Start the backup with a tap, not from a schedule. Leave the app
   while it runs and show the notification with its progress. Go back and let it
   finish. Show the result and a version with the backed-up files from the chosen
   folder.

The same flow must work from Settings if access is turned off later: the
"File access is still off" notice offers Settings and returning to Syncter
re-checks access automatically.
