# Tapeshelf

Save short sounds, trim them, and play them as playlists. It runs in the browser and works offline once it's on your home screen.

**Open it:** https://jonaswedam-dotcom.github.io/tapeshelf/
On iPhone, open the link in Safari, tap Share, then **Add to Home Screen**.

Your sounds and playlists stay on your device. Nothing is uploaded.

## Working on it

- `index.html` is the only source file for the app.
- `node tools/build.mjs` builds the installable app into `docs/`, which GitHub Pages serves.
- `node tools/make-icons.mjs` redraws the app icons in `docs/icons/`.

After changing `index.html`, run the build, then commit and push. Installed copies update the next time they're opened online.

## iPhone app

The `ios/` folder wraps the same web app in a native app (Capacitor 8) and adds a share extension, so you can tap **Share → Tapeshelf** in TikTok. Sounds shared that way land in a shared App Group folder and are added to the library when the app opens. **Import → paste a link** does the same from inside the app.

Build and install (Xcode 27, iPhone connected with Developer Mode on):

```bash
node tools/build.mjs
cd ios && xcodegen
xcodebuild -project Tapeshelf.xcodeproj -scheme Tapeshelf -destination 'generic/platform=iOS' -derivedDataPath build -allowProvisioningUpdates build
xcrun devicectl device install app --device <iphone-id> build/Build/Products/Debug-iphoneos/Tapeshelf.app
```

With a free Apple ID, the installed app stops opening after 7 days; reinstalling fixes it and keeps your sounds. Link import reads TikTok's video page, so it may need updating when TikTok changes its site (`ios/Shared/LinkFetcher.swift`). Only save sounds you have the right to use.
