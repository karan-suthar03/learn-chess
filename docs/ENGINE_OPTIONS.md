# Stronger engines and human-like models: what is possible

Checked on 2026-12-22 from the npm registry, the pub.dev API and raw files on
GitHub. Nothing was added to the app and no large file was downloaded; sizes
come from registry metadata and HTTP `Content-Length` headers.

Today the app plays and analyses with its own Dart engine (`lib/engine/`):
GentleBot (100 to 800), ClubBot (800 to 2000, see `docs/BOTS.md`) and the
search used by the coach and the game review. That is enough for a learner up
to about club level. The options below are for later: real Stockfish for
analysis and puzzles checking, and Maia for opponents that play like people
of a given rating.

## 1. Stockfish

### Web: npm `stockfish` (Stockfish.js)

| | |
| --- | --- |
| Package | `stockfish` 19.0.2 (published 2026-12-10), Stockfish 19 compiled to WebAssembly by Nathan Rugg (github.com/nmrugg/stockfish.js) |
| License | GPL-3.0 |
| npm tarball | about 205 MB unpacked, because it holds all five builds |
| Lite, single-threaded | `stockfish-19-lite-single.js` 28,360 bytes + `stockfish-19-lite-single.wasm` 1,845,971 bytes (the multi-threaded lite `.wasm` is 1,697,617 bytes) |
| Full, single-threaded | `stockfish-19-single.wasm` 99,169,054 bytes |
| ASM.js fallback | `stockfish-19-asm.js` 3,155,722 bytes (slow, weak) |

Yes, a single-threaded lite WASM build exists, and the package README itself
recommends it: about 1.9 MB in all, no `SharedArrayBuffer`, so no cross-origin
isolation headers are needed on the web server. It uses a much smaller
network than full Stockfish but is still far stronger than any human, which
is all the app needs.

Integration for the web build:
- Copy `stockfish-19-lite-single.js` and `.wasm` into `web/stockfish/` (served
  as `text/javascript` and `application/wasm`).
- Start it as a Web Worker from Dart (`package:web`, `Worker('stockfish/stockfish-19-lite-single.js')`)
  and talk UCI with `postMessage` / `onmessage` (`uci`, `position fen ...`,
  `go depth 14` or `go movetime 300`, read `info ... score cp|mate ... pv ...`
  and `bestmove`).
- Put it behind an `AnalysisEngine` interface with the current Dart search as
  the fallback (and the only engine in tests).
- Licence: the app repository is already GPL-3.0, so shipping a GPL engine is
  fine; keep its licence notice and link to the source.

### Android: pub.dev packages

| Package | Version | Licence | Platforms | Notes |
| --- | --- | --- | --- | --- |
| `multistockfish` | 0.7.1 (2026-11-26) | GPL-3.0 | Android, iOS | From lichess-org (dart-multistockfish), used by the Lichess mobile app. Stockfish 19 with a small embedded NNUE (about 1 MB, `StockfishFlavor.light`), Stockfish 19 without NNUE (net downloaded separately), and Fairy-Stockfish. Native code comes from `multistockfish_light` 0.2.1 (archive 1,273,585 bytes), `multistockfish_chess` 0.7.1 and `multistockfish_variant` 0.5.1. Dart `^3.7.0`. |
| `stockfish` | 1.8.1 | GPL-3.0 | Android, iOS | Declares `sdk: '>=2.17.0 <3.0.0'`, so it does not resolve with this app's Dart 3 SDK. Not usable. |
| `stockfish_chess_engine` | 0.8.2 (2025-02) | GPL-3.0 | Android, iOS, desktop | Older, less used. |
| `stockfish_flutter_plus` | 1.0.1 (2025-11) | GPL-3.0 | Android, iOS | Small user base. |

None of these support the web, so web and Android need two small adapters
behind one interface.

Recommended: `multistockfish` 0.7.1 with `StockfishFlavor.light` on Android
(no network download, roughly 1 MB of net plus the native library per ABI),
and npm `stockfish` 19.0.2 lite single-threaded on the web.

## 2. Maia (human-like play)

| Model | Licence | Where the weights are | Reachable from here | Runtime it needs |
| --- | --- | --- | --- | --- |
| Maia-1 (`CSSLab/maia-chess`) | GPL-3.0 | In the GitHub repo (`maia_weights/`) and its v1.0 release: `maia-1100.pb.gz` 1,313,193 bytes, `maia-1500.pb.gz` 1,258,199, `maia-1900.pb.gz` 1,262,607 (nine nets, 1100 to 1900) | Yes (GitHub) | Leela Chess Zero network format (6 residual blocks, 112 input planes with 8 positions of history, 1858 policy outputs). Needs converting to ONNX (lc0's `leela2onnx`) |
| Maia-2 (`CSSLab/maia2`) | MIT (code and weights; the README explicitly allows shipping the weights or an ONNX copy in an app) | Google Drive (`rapid_model.pt`, `blitz_model.pt`, about 280 MB each) | No: Google hosts are blocked on this machine | PyTorch; exported ONNX is 85 MB fp32, 42.5 MB fp16, 27.4 MB int8+fp16 (figures from the `@indiefoundry/maia2-onnx` README) |
| Maia-3 (`CSSLab/maia3`) | AGPL-3.0 | Hugging Face (`UofTCSSLab/Maia3-5M`, `-23M`, `-79M`) | No: Hugging Face is blocked here | PyTorch transformer; would need an ONNX export |

Helpful npm packages (code only, no weights): `@indiefoundry/maia2-onnx`
0.1.0 (MIT, Maia-2 ONNX export script plus TypeScript encoding and decoding,
checked against the PyTorch model) and `next-maia` 1.1.0 (MIT, Maia-2 in the
browser with onnxruntime-web). Both expect you to export and host the model
yourself.

### ONNX runtime for Flutter

| Package | Version | Licence | Platforms | Web |
| --- | --- | --- | --- | --- |
| `flutter_onnxruntime` | 1.10.0 (2026-11-29) | MIT | Android, iOS, Linux, macOS, Windows, web | Yes, through onnxruntime-web: `web/index.html` must load `ort.min.js` (npm `onnxruntime-web` 1.31.1, MIT) before the Flutter bootstrap. Android needs a ProGuard keep rule. Most used of the four. |
| `fonnx` | 1.4.0 (2026-12-08) | MIT | all six, wasm-ready | Yes (Web Workers). Aimed at its own bundled models; general use is less direct. |
| `onnxruntime` | 1.4.1 (2024-03) | MIT | Android, iOS, desktop | No. Archive 34 MB. Old. |
| `onnxruntime_v2` | 1.23.2+2 | MIT | Android, iOS, desktop | No. |

## Recommendation

1. Keep our own Dart bots as the opponents for now. They already cover 100 to
   2000 with a smooth, calibrated curve, work offline everywhere, cost
   nothing in download size, and are deterministic in tests.
2. Add Stockfish next, for analysis only (game review, checking puzzles,
   the "best move" arrow): `multistockfish` 0.7.1 (light flavour) on Android
   and npm `stockfish` 19.0.2 `stockfish-19-lite-single` on the web, behind
   one `AnalysisEngine` interface with the Dart search as fallback. About
   2 MB extra on each platform. Both GPL-3.0, which matches the repo.
3. Human-like opponents later, in this order:
   - Maia-2 (MIT) is the best fit: one model for all ratings 1100 to 2000,
     a permissive licence, and existing ONNX export code. It needs the
     `rapid_model.pt` file from Google Drive, which this machine cannot
     reach. Someone with normal internet would run the export script once,
     keep the int8+fp16 file (about 27 MB) as a downloadable asset (not in
     the app bundle), and the app would run it with `flutter_onnxruntime`
     1.10.0.
   - Maia-1 is the only option fully reachable from here (GitHub, about
     1.3 MB per level, GPL-3.0). It needs a one-off conversion to ONNX with
     lc0's `leela2onnx` and a Dart port of lc0's 112-plane input encoding
     and 1858-move policy map. Small and offline-friendly, but one file per
     rating band and older, weaker predictions than Maia-2.
   - Maia-3 is the most accurate but AGPL-3.0 (fine for this GPL app only if
     all network-served parts stay open) and only on Hugging Face.
   In every case, mix the model's move probabilities with a quick search so
   the bot never walks into a mate in one, the same safety net ClubBot uses.

What integration would need in code: an `AnalysisEngine` interface
(`analyse(fen, depthOrMs) -> score, pv`), a web adapter (Web Worker plus UCI
parsing), an Android adapter (`multistockfish`), and, for Maia, a
`MaiaBot implements Bot` with board encoding, an ONNX session, legal-move
masking of the policy, and temperature sampling.
