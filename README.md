# 88 Streams Android

Official Android app for [88streams.st](https://88streams.st).

## Run locally

```bash
flutter pub get
flutter run
```

## Release build

```bash
flutter build apk --release --target-platform android-arm64 --split-per-abi
```

Pushing to `main` also runs GitHub Actions, which publishes the arm64 APK as a GitHub Release and bumps the in-app update prompt via `version.json`.

## Notes

- The website sits behind BasedFlare bot protection. The app solves that proof-of-work on startup and attaches the `_basedflare_pow` cookie to API, image, and same-host media requests.
- Live HLS playback uses `hls*.88streams.st`, which is not behind that gate.
- Live chat and DMs use a custom SignalR JSON transport over `dart:io` with the BasedFlare cookie (the stock `signalr_netcore` HTTP client could not negotiate through the bot check).
- Sending chat requires a real login session: the hub authenticates with the same cookies the website uses, plus `Authorization: Bearer` on negotiate/WebSocket. If chat send fails after an older install, log out and log in once so session cookies are stored.

