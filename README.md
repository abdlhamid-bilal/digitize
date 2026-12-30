<img src="docs/icon.png" width="88" alt="">

# Digitize

**Photograph a stack of letters in any order. AI works out which pages belong together, names each document and files it as a PDF in the right Google Drive folder.**

[**Download the Android app**](https://github.com/abdlhamid-bilal/digitize/releases/latest) · English and German · bring your own AI key

<p>
  <img src="docs/home.png" width="240" alt="Home screen with filed documents">
  <img src="docs/result.png" width="240" alt="A finished PDF">
  <img src="docs/settings.png" width="240" alt="Settings with a choice of AI provider">
</p>

## How it works

1. **Scan.** Take a photo, tap OK, take the next one. Up to 50 pages, from as many letters as you like.
2. **Sort.** The AI groups pages by sender, date, reference number and sentences that continue on the next page, then puts them in reading order.
3. **File.** For each document it picks the best matching folder in your Drive (or creates one), follows the naming pattern already used there, and says how to crop, rotate and brighten each page.
4. **Ask.** If something is unclear, such as a letter that fits two people, the app asks instead of guessing.

The app never deletes anything in your Drive.

## Technical highlights

- **Four interchangeable AI back ends** (Claude, Gemini, OpenAI, your own server) behind one interface, all returning JSON that matches a schema.
- **AI decides, the phone executes.** The model only returns corners, rotation and brightness. Perspective correction and shadow removal run on the device with OpenCV.
- **Survives interruptions.** Every step is saved to disk with atomic writes. Drive file IDs are reserved before the upload, so a retry never creates a duplicate.
- **AI output is not trusted.** No page can be lost or used twice, whatever the model answers, and text inside a scanned letter is treated as content, not as instructions.
- **Keys stay in secure storage** on the phone and go only to the provider you chose.

## Install

1. Download the APK from the [latest release](https://github.com/abdlhamid-bilal/digitize/releases/latest) (64-bit ARM, which is almost every current phone) and open it.
2. In the settings, sign in with Google and choose the main folder.
3. Choose an AI and enter your own API key, or set up [your own server](server/README.md).

For automatic updates, add this repository to [Obtainium](https://github.com/ImranR98/Obtainium).

> **Google sign-in:** Digitize needs full Drive access to see your existing folders. Google has not verified the app, so sign-in can show a warning or be limited to invited test users. If it does not work for you, build the app with your own Google client ID as described below.

## Privacy

Page images go to the AI provider you choose, along with the folder names in your main folder and a few file names as examples. PDFs go straight from the phone to your Drive. There is no analytics and no server of mine in between. Copies on the phone are deleted after 24 hours.

## Build it yourself

You need Flutter and the Android SDK.

```bash
cp config.example.json config.json   # add your Google client ID
tool/build.sh                        # APK in build/app/outputs/flutter-apk/
tool/test.sh                         # needs an emulator or a phone
flutter run -t tool/demo_main.dart   # demo without a Google account
```

In the Google Cloud Console:

1. Enable the Drive API and add the scope `…/auth/drive` to the consent screen.
2. Create an OAuth client of type **Android** with the package name and the SHA-1 of your signing key.
3. Create an OAuth client of type **Web application**. Its ID is `GOOGLE_SERVER_CLIENT_ID`.

Tests with real AI run only if `test-ai.json` contains `AI_URL` and `AI_CODE` of your own server.

| Path | Purpose |
|---|---|
| `lib/screens/` | home, camera, review before sending, settings |
| `lib/queue.dart` | processes documents one by one, state on disk |
| `lib/ai.dart` | instructions for the AI and the providers |
| `lib/imaging.dart` | crop, brighten, rotate, build the PDF |
| `lib/storage.dart`, `lib/drive.dart` | storage interface and its Google Drive implementation |
| `server/` | optional AI server based on Claude Code |

## Status

Android only. The iOS project exists but is not finished. All letters in the tests and screenshots are made up.

## License

Free to use, and the source is open to read. Redistribution and reuse of the code need permission, see [LICENSE](LICENSE).
