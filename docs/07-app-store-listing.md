# Sortbot — App Store listing (en-US)

Keep this in step with App Store Connect.

## Keywords

organize,files,folder,sorter,clutter,downloads,desktop,rules,screenshots,undo,tidy,cleanup,preview

## Description

```
Your Downloads folder doesn't have to be a mess. Drop a folder on Sortbot and it shows you exactly where every file would go. Nothing moves until you approve the plan.

• See every move first
Read the plan as a list, by destination, or as before and after. Untick what you want to keep where it is, accept a suggestion for a better folder, and settle name clashes by comparing the two files.

• Sort with confidence
One click files everything into clear subfolders, such as Images, PDFs, Installers and Screenshots. Every sort is written down before anything moves, so you can undo it from History, even weeks later and after a restart.

• Rules that read like sentences
Start with rules for common kinds of files, then build your own from simple menus. "Move PDFs whose name contains invoice to Finance/Invoices." Choose which rules each folder uses, and keep files you never want moved out of the plan.

• Keeps an eye on the folders you choose
Sortbot can watch a folder from the menu bar and tell you when files are ready, or remind you to sort it on the day you choose. It never moves anything on its own.

• Works where your files are
Sort folders on your Mac, in iCloud Drive and other cloud folders, and on external and network drives. Sortbot stays out of system folders and other places where moving files would cause harm.

• On-device suggestions
With Apple Intelligence, Sortbot can suggest a better home for some files, and turn a sentence you type into a rule for you to check. This runs on your Mac.

• Private by design
No account and no analytics. Sortbot has no permission to use the internet, and it sends nothing to us.

• Try it free
Your first five sorts are free. A one-time purchase unlocks unlimited sorting, with no subscription. Previews, undo and History stay free, always.

Suggestions and describing a rule need a Mac with Apple Intelligence, in a supported language.
```

## App Review notes

Sortbot uses com.apple.security.files.user-selected.executable to keep scripts, tools and apps working after the user sorts them. Without it, macOS marks every file the app moves as quarantined, so a moved script or app stops working until the user clears the flag outside the app.

The entitlement is used only for moves the user has approved, in folders the user has granted. Sortbot does not remove quarantine flags: files that already have one are copied rather than renamed, so they keep it.

## Other languages

`docs/app-store-listing/<locale>.json` holds each language's subtitle, promotional text, description, keywords and unlock text, as uploaded. They have not had a native read. Example folder names stay in English, because folders on disk are not translated.
