# Photo Sorter

Sorts RAW and JPG files into tidy folders, then helps you go through a shoot and keep the best photos before you edit.

One [Flutter](https://flutter.dev) app for macOS, Windows, Linux, iPhone, iPad and Android. It works on your own folders, without an account, uploads or any network access.

![Review: one photo with its exposure, the keep and skip buttons, and the shoot below](screenshots/review.jpg)

## Sort

![Sort: the plan for a folder, before anything is moved](screenshots/sort.png)

Choose a folder or drop it on the window, and see where every file will go before anything happens.

- RAW files go into `RAW/`, JPGs into `JPG/`. All other files stay where they are.
- **In this folder** moves the photos. **In another folder** copies them and leaves the originals alone.
- XMP edits stay next to their photos, and your keep and skip decisions stay with them too.
- Stop at any time and carry on later. **Undo** puts everything back where it was.

## Review

![The contact sheet](screenshots/contact_sheet.jpg)

- A RAW and its JPG count as one photo. Switch between the two with one key.
- RAW files show the preview that the camera stored in them, so they appear at once and need no conversion.
- Zoom to 100% to check the focus, and hold the zoom to compare the frames of a burst at the same spot.
- Look at one photo or at the whole contact sheet, and at all photos or only the ones you kept, skipped or still have to decide on.
- See shutter speed, aperture, ISO, focal length, camera and lens.
- Every decision is saved right away in `cull_session.json` in the folder of the photos. Close the app whenever you like and pick up where you left off.

**Export kept** copies the photos you kept to a folder of your choice, with or without their JPGs and XMP edits, for example to import them into Lightroom.

<p>
  <img src="screenshots/phone_review.jpg" alt="Review on a phone" width="260">
  &nbsp;&nbsp;
  <img src="screenshots/phone_contact_sheet.jpg" alt="The contact sheet on a phone" width="260">
</p>

On a phone or tablet, swipe to the next photo, pinch or double-tap to zoom, and decide with the two large buttons.

### Keys

| Key | One photo | Contact sheet |
| --- | --- | --- |
| `K` or `P` | Keep, and go on | Keep, and go on |
| `X` | Skip, and go on | Skip, and go on |
| `↑` `↓` | Keep, skip | Row above, row below |
| `←` `→` | Previous, next photo | Previous, next photo |
| `U` | Clear the decision | Clear the decision |
| `Z` or `Ctrl`/`Cmd` + `Z` | Undo the last decision | Undo the last decision |
| `Space` | Zoom to 100% and back | Open the photo |
| `L` | Hold the zoom for the next photos | |
| `R` | Show the JPG or the RAW | |
| `G` | Contact sheet | One photo |
| `I` | Show or hide the exposure | Show or hide the exposure |
| `Home` `End` | First, last photo | First, last photo |
| `?` | All keys | All keys |

## What happens to your files

The app moves the only copy of photos that nobody can take again, so this part is built and tested with the most care.

- **Nothing is ever overwritten.** When a different photo has the name already, the new one stays where it is or gets a number, whichever you choose.
- **"Already there" means the same down to the last byte**, not just the same name or size. To check a card before you empty it, copy it a second time.
- **A copy gets its name only when all of it is on the disk.** Whatever interrupts the work, a photo's name never stands for half a photo.
- **Moving is renaming**, which cannot damage a photo. Only when `RAW` or `JPG` is a link to another drive does a photo have to be copied. Its original goes after every byte of the copy was compared with it.
- **What could not be done is listed**, with the reason. One bad file does not stop the others.

Except on Linux, the computer or phone stays awake while photos are moved or copied. Even so, keep a backup of what matters to you.

## Supported files

- **RAW:** ARW, CR2, CR3, NEF, RAF, ORF, DNG, RW2, PEF, SRW
- **JPG:** JPG, JPEG
- **Edits:** XMP, as written by Lightroom, Capture One, darktable and others

The app shows RAW files, but does not develop them. A few cameras store only a small preview or none at all in some of their files. Such a photo looks soft, or the app says that it has no preview, and it can still be sorted and exported.

## Platforms

| | Needs | Good to know |
| --- | --- | --- |
| macOS | 10.15 or newer | The builds from GitHub are not notarized by Apple, so macOS refuses to open them at first. Then go to System Settings, Privacy & Security, and choose Open Anyway. |
| Windows | 10 or newer, 64-bit | The builds from GitHub are not signed, so Windows may ask before the first start. |
| Linux | GTK 3, 64-bit | Without a desktop portal there is no window to choose a folder. Drop the folder on the app instead. |
| iPhone, iPad | iOS 13 or newer | Works on folders in Files, also on a connected card or drive. |
| Android | | The app cannot see most photos yet, see below. |

Since version 10, Android hides the files of other apps from an app that has no permission to see them, and this app does not ask for that permission yet. So the folder of your camera can look empty there.

A folder of a cloud service that has no place on the device cannot be used. The app says so when you choose one.

## Build it yourself

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.44 or newer.

```bash
cd app
flutter pub get
flutter run              # on this computer or a connected device
flutter test
```

```bash
flutter build macos      # needs Xcode and CocoaPods
flutter build windows    # needs Visual Studio with C++
flutter build linux      # needs clang, cmake, ninja and the GTK 3 headers
flutter build ios        # needs Xcode, CocoaPods and your signing team
flutter build apk        # needs the Android SDK
```

GitHub does all of this for every pull request, and runs the tests for files on Windows and macOS as well, because each system has its own rules for them. The finished apps, except the one for iPhone, can be downloaded from the Actions tab for two weeks.

## How it is made

```
app/lib/
├── core/                    Everything about files, in plain Dart without Flutter
│   ├── scanner.dart           finds photos and pairs RAW with JPG
│   ├── sorter.dart            sorts a folder, undo_sort.dart takes it back
│   ├── exporter.dart          copies the kept photos
│   ├── photo_transfer.dart    brings photos into a folder without a clash of names
│   ├── file_transfer.dart     moves, copies and compares one file, safely
│   ├── rename_if_free.dart    renames in one step that can never replace a file
│   ├── cull_session.dart      reads and writes cull_session.json
│   ├── decision_keeper.dart   keeps decisions with their photos
│   ├── exif_reader.dart       reads the exposure
│   └── raw_preview/           finds the preview in each RAW format
├── state/                   Riverpod controllers for sorting, reviewing and exporting
├── ui/                      The Sort and Review screens
└── services/                Folder access, settings, the window, staying awake
app/test/                    Tests for all of it
```

The previews need no native library. The app reads the structure of each RAW file and takes out just the preview, which is a small part of a file of 20 MB and more.

One of the tests plays random stories: it sorts, copies, exports, undoes and deletes in any order on folders full of clashing names, and after each step it checks that no photo is missing. To play more of them:

```bash
flutter test --dart-define=stories=5000 test/core/no_photo_lost_test.dart
```

## The older Python scripts

The first version of this project is still here:

- `sort_photos.py` sorts from the command line: `python3 sort_photos.py /path/to/photos [output]`
- `photo_sorter_app.py` is the earlier desktop app. It needs `pip3 install customtkinter Pillow rawpy` and shares `cull_session.json` with the app above.

They do not have the safeguards described here. For example, `photo_sorter_app.py` replaces files with the same name when it copies the kept photos.

## Credits

The app uses the [Barlow](https://github.com/jpt/barlow) typeface under the SIL Open Font License.

The photos in the screenshots come from the wallpapers of [Ubuntu Budgie](https://github.com/UbuntuBudgie/budgie-wallpapers), under [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) or later, and so do the screenshots with them: kingfisher by Sudhir Reddy, foxglove by Gil Santos, coast trees by Jeena Paradies, boat by William Beckwith, pebbles by Gurjus Bhasin, sea by marxpresso, beach and fern by sigisagi, forest and ladybug by Gregor, daisies by Jacob, spider web by Juan Cabello.
