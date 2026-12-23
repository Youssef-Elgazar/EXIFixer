# EXIFixer

Fix the dates on your photos and videos, in bulk, on your phone. No cloud, no account, no subscription.

I made this because my gallery was a mess. Friends send me pictures on WhatsApp the next day, and my gallery files them under the day they *arrived*, not the day they were *taken*. Every EXIF app I tried was missing something, broken or paid. So I built the one I wanted.

<!-- Add a couple of screenshots here: the group list, a group, the date picker -->

## What it does

- **Groups photos by the day they arrived.** Open a group, tick the ones from the same event, enter the real date and a time range, done. The photos get spread evenly across that range.
- **Reads dates from file names** like `IMG_20261219_183045.jpg` when the name really is the time the photo was taken.
- **Doesn't trust WhatsApp, Telegram or Signal names.** Those hold the day a file was *received*, so the app never fixes them on its own. It always asks you.
- **Drag to reorder.** Drag one photo, or select a few and drag them together, so the order inside an event is right. In the Fixed list, reordering swaps the times around straight away.
- **Photos and videos.** JPG, PNG and WEBP get their EXIF dates rewritten. MP4, MOV, M4V and 3GP get the date inside the file rewritten, with no re-encoding.
- **Change your mind any time.** Fixed items stay in a list so you can redo them.
- **Sort the groups** by date (oldest or newest first) or by how many photos they hold.
- **Discard** hides stuff you don't care about inside the app (nothing gets touched on your phone, and you can restore it). **Delete** removes files for real, after asking.
- **Works offline.** There's no networking code in it at all.

## Get it

Grab the latest APK from the [Releases page](../../releases), copy it to your phone and open it. Android will ask you to allow installs from that app (your browser or file manager). That's normal for apps that don't come from the Play Store. Play Protect may also grumble about an unrecognised app. It's safe to continue; the whole source is right here.

You need **Android 11 or newer**.

On first launch it asks for "All files access". It needs that to read and write the media folders of other apps (that's the whole point). This permission is restricted on Google Play, which is why this app lives on GitHub instead.

## Using it

1. Open the app, allow file access, and pick the folders to scan. There are presets for Camera and WhatsApp, and you can add any folder with the folder picker.
2. Open a group under **To fix**.
3. Tick the photos from one event (or leave everything ticked), optionally drag them into order, and hit **Set date & time**.
4. Pick the date and a From time, plus a To time if you want the photos spread out. There's a "−1 day" button for the classic next-day WhatsApp case.
5. Your fixed copies appear under **Fixed**, and in your gallery in the right place.

## What happens to my files?

Your originals are never edited. Fixing a photo makes a copy in `DCIM/PhotoFix/` with the new date inside it, and your gallery picks that up. When you're happy, use **Delete → Originals** in the Fixed list to get rid of the old ones. Or keep both, I'm not your boss.

Delete is permanent. There's no recycle bin, so back up before you delete in bulk.

## File names it understands

| Looks like | Example | Treated as |
|---|---|---|
| Camera | `IMG_20261219_183045.jpg`, `20261219_183045.jpg` | Date taken (offered as a suggestion) |
| Pixel | `PXL_20261219_163045123.jpg` | Date taken (UTC, converted to local time) |
| Screenshot | `Screenshot_20261219-183045.png` | Date taken |
| WhatsApp | `IMG-20261220-WA0003.jpg` | Date **received**, you confirm |
| WhatsApp Desktop | `WhatsApp Image 2026-12-20 at 2.05.11 PM.jpeg` | Date received |
| Telegram | `photo_12@20-12-2026_14-05-11.jpg` | Date received |
| Signal | `signal-2026-12-20-14-05-11.jpg` | Date received |

If a file's embedded date is already on or before the date in its name, it's left alone. Got a format that's missing? Add a line to the pattern list in `lib/logic.dart`, plus a test, and send a pull request.

## Heads up

- This is an early, hobby-grade app. It works great on my phone. I haven't tried it on a lot of devices or on gigantic galleries, so test on a small folder first (there's a "Test folder" preset for `DCIM/DateTest`).
- HEIC/HEIF photos aren't supported yet.
- Some gallery apps cache dates. If something looks stale, restart the gallery app.
- iPhone `.mov` files can carry a second date that I don't touch yet.
- The times you type in are estimates. The app can't know when a photo was *really* taken, it just keeps your event together and in order.

## Build it yourself

You need the Flutter SDK, the Android SDK with command-line tools, and a phone with USB debugging.

```
flutter pub get
flutter test
flutter run --release
```

Make sure `android/app/src/main/AndroidManifest.xml` has:

```xml
<uses-permission android:name="android.permission.MANAGE_EXTERNAL_STORAGE"/>
```

To build an APK: `flutter build apk --release`. The file lands in `build/app/outputs/flutter-apk/`.

### Where things live

```
lib/logic.dart          file name rules, grouping, time spreading (pure Dart, tested)
lib/library.dart        scanning folders, writing fixed copies, video dates
lib/main.dart           home screen, folders, sorting
lib/group_screen.dart   a group: select, reorder, set date, discard, delete
android/.../MainActivity.kt   EXIF, thumbnails, permissions, gallery scanning
test/logic_test.dart    tests
```

## Contributing

Bug reports, file name formats, HEIC support, nicer screens, testing on other phones: all very welcome. Please run `flutter test` before opening a pull request.


## Support
If you want to support me, you can't because Egypt sucks <3


## License

MIT. Do what you like with it, just keep the copyright notice. See [LICENSE](LICENSE).
