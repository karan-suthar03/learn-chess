# Learn Chess

A calm chess course for Android and the web that takes you from your very first
move toward master level. Short lessons on small boards, a coach that talks you
through your games, human-like opponents, and spaced review so you never forget
what you learned.

Built with Flutter.

- **Web:** https://learn-chess.karansuthar.me
- **Android:** download the `.apk` from the
  [latest release](https://github.com/karan-suthar03/learn-chess/releases/latest)

## Status

Stage 1 (from zero to your first full game) is in progress.

## Running

```sh
flutter pub get
flutter run -d chrome     # web
flutter run               # Android device or emulator
flutter test              # unit tests, including move-generation (perft) checks
```

## Accounts

People can create an account on the web or Android and carry their progress
between devices; without one, everything stays on the device. The account
server lives in `server/`. How it works and how to set it up:
[docs/ACCOUNTS.md](docs/ACCOUNTS.md).

## Releasing

1. Raise `version` in `pubspec.yaml`, including the number after the `+`
   (for example `0.2.1+3`), and push it to `main`.
2. Tag that commit and push the tag: `git tag v0.2.1 && git push origin v0.2.1`.

GitHub Actions then runs the tests, attaches the signed APK and the account
server binaries to a GitHub release and deploys the web app.

## License

GPL-3.0. See [LICENSE](LICENSE).

## Credits

- Chess piece images: "cburnett" set by Colin M.L. Burnett, as distributed by
  Lichess (GPL-compatible license).
- Spaced repetition: [FSRS](https://github.com/open-spaced-repetition) (MIT).
- Sound effects: synthesised for this project by `tool/make_sounds.py`
  (no third-party audio; covered by the project's own license).
