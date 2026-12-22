# Learn Chess

A calm chess course for Android and the web that takes you from your very first
move toward master level. Short lessons on small boards, a coach that talks you
through your games, human-like opponents, and spaced review so you never forget
what you learned.

Built with Flutter.

## Status

Stage 1 (from zero to your first full game) is in progress.

## Running

```sh
flutter pub get
flutter run -d chrome     # web
flutter run               # Android device or emulator
flutter test              # unit tests, including move-generation (perft) checks
```

## License

GPL-3.0. See [LICENSE](LICENSE).

## Credits

- Chess piece images: "cburnett" set by Colin M.L. Burnett, as distributed by
  Lichess (GPL-compatible license).
- Spaced repetition: [FSRS](https://github.com/open-spaced-repetition) (MIT).
- Sound effects: synthesised for this project by `tool/make_sounds.py`
  (no third-party audio; covered by the project's own license).
