# Sortbot — checks before each release

Things no automated test here can prove. Run them on a Release build unless it
says TestFlight, after `tccutil reset All com.codeitltd.sortbot`.

## Permissions

- [ ] Add a folder in Downloads, a USB drive and a network share. Read every macOS alert: none blank, each in the app's language.
- [ ] Answer Don't Allow to a folder alert. The window should say Sortbot isn't allowed to read the folder, and where to allow it. Then allow it in System Settings and open the folder again.
- [ ] Add your home folder. It is refused, with no alerts.
- [ ] Turn off notifications for Sortbot in System Settings with a reminder set. Open the folder's settings: it says how to turn them on. Turn them back on: the reminder returns without editing it.
- [ ] Run "Sort Folder (with confirmation)" from Shortcuts for a remembered folder, after a relaunch. It shows the plan, and nothing moves until it is approved.

## Apple Intelligence

- [ ] Turn Apple Intelligence off. A plan shows no suggestions and no error, and the rule editor explains itself, with Fill In disabled and the menus working.
- [ ] Set the Mac to a language the model does not support, such as Polish if that is still so. Same result, with the message naming the language.
- [ ] Turn it back on and open a new plan. Suggestions return without a restart.

## Quarantine

- [ ] Download an app you have never opened, sort it, then open it. macOS still shows its first-launch warning.
- [ ] Sort a script and an app that are not quarantined, on the same drive and across drives. Both still run, also after undo.
- [ ] Sort a remembered folder after a relaunch and check flags with `xattr -l`: a flagged file keeps its flag, a clean one gains none.
- [ ] Replace a flagged file, then undo. Check whether it comes back from the Trash, and with its flag.
- [ ] Sort a flagged cloud file that has not downloaded. It stays where it is and is reported, or is downloaded first.
- [ ] Repeat the first two on a TestFlight build, which is the first time the real signature is used.

## Drives

- [ ] Sort the top level of a test USB drive and undo it. Hidden system folders are left alone.
- [ ] A bootable clone's top level: its system folders are left alone.
- [ ] A mounted DMG is refused as read-only, with a clear message.
- [ ] Replace on a network share. If it has no Trash, the old file stays, the new one stays where it was, and the receipt says so.
- [ ] Unplug a watched drive: the folder shows as out of reach, and returns when plugged in.
- [ ] Watch a folder on a network share: the note about late changes shows.

## Build and upload

- [ ] A Release archive has no `get-task-allow`, and has exactly the four sandbox and file entitlements in `project.yml`.
- [ ] App Store Connect raises no privacy manifest warning on upload. The app's manifest declares UserDefaults and file timestamps for itself and for its statically linked packages, which ship none of their own.
- [ ] Open the app in German and Japanese and look for cut-off text, especially the menu bar popup and rule sentences.

## App Store Connect

- [ ] App Privacy answers say Data Not Collected, as the website does.
- [ ] Age rating and content rights are done.
- [ ] Review notes include the entitlement note in docs/07, and how to reach the unlock after five sorts.
- [ ] Screenshots match the build, including its icon.
- [ ] Listing text in other languages, if wanted.
