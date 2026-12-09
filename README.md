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
