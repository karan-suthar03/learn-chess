# Playing online

Learning stays the heart of the app. Online play is one more way to practise
what the course teaches, so it sits in the **Play** tab, below the computer
players, and opens once the learner has finished stage 1 (their first full
game). Before that the card says what it is and when it opens.

There are two ways to play people:

- **People on Learn Chess** (needs a Learn Chess account): quick pairing by
  rating, challenges to friends by username or link, daily games (a few days
  a move, for learners who want to play slowly), a friends list, online
  ratings, game history and review with the app's own coach.
- **Lichess** (needs a Lichess account, no Learn Chess account needed): sign
  in with Lichess, find a game in Lichess's pool, challenge a Lichess user,
  answer challenges, and import recent Lichess games for review.

Both kinds of game use the same game screen (`lib/online/game_screen.dart`)
through one interface, `LiveGame` (`lib/online/live_game.dart`).

## Learn Chess server (server/online)

The server is the referee: it checks every move, runs the clocks and decides
the result. The app only sends what the player did.

### Collections

All are read with the normal PocketBase records API and realtime; none can be
written through the records API. Every change goes through the routes below.

| Collection | What | Who can read |
|---|---|---|
| `players` | `user` (account, unique), `username` (3 to 20 letters, digits, `_` or `-`, unique ignoring case), `uname` (lower case), `ratings` (JSON: `{"blitz": {"r":1500,"rd":350,"v":0.06,"n":0}, ...}` for `bullet`, `blitz`, `rapid`, `classical`, `correspondence`), `seenAt` (date) | any logged-in account |
| `games` | `white`, `black` (players), `whiteUser`, `blackUser` (accounts), `initialMs`, `incrementMs` (both 0 in a daily game), `daysPerMove` (1, 2, 3, 5, 7 or 14 for a daily game, 0 for a live one), `speed` (`bullet`, `blitz`, `rapid`, `classical`, `correspondence`), `rated`, `status` (`active`, `finished`, `aborted`), `result` (`1-0`, `0-1`, `1/2-1/2` or empty), `termination` (`checkmate`, `resign`, `timeout`, `stalemate`, `agreement`, `repetition`, `fifty`, `insufficient`, `abandoned`, `aborted`), `moves` (JSON list of UCI strings), `fen`, `whiteMs`, `blackMs` (time left when the current turn started; 0 in a daily game), `turnStartedAt` (ms since epoch, server clock), `startedAt` (ms, server clock: when the game began), `deadlineAt` (ms, server clock: when the side to move runs out of time, see Rules; 0 once the game is over), `drawOffer` (`white`, `black` or empty), `ratingChange` (JSON `{"white": 12, "black": -12, "whiteBefore": 1500, "blackBefore": 1500}` or null), `chat` (JSON list of `{"side":"white","key":"gl","at":ms}`), `rematch` (challenge id or empty) | list: its two players; view: any logged-in account (watching) |
| `challenges` | `from`, `to` (players; `to` empty for an open link, filled in by whoever accepts it), `fromUser`, `toUser`, `initialMs`, `incrementMs` (0 for a daily game), `daysPerMove` (0 for a live game), `rated`, `color` (`white`, `black`, `random`: the challenger's colour), `status` (`open`, `accepted`, `declined`, `canceled`, `expired`), `game`, `rematchOf`, `expiresAt` (ms since epoch, server clock: 10 minutes after it was sent, 7 days for a daily game) | list: sender and receiver; view: any logged-in account (so a link works) |
| `friends` | `a`, `b` (players; `a` is the one with the smaller id, so a pair has one record), `aUser`, `bUser`, `requestedBy` (account), `status` (`pending`, `accepted`) | the two people |

Deleting an account deletes its player and with it its games, challenges and
friends (for the other person too).

### Routes

All take and return JSON, need `Authorization: <token>`, and every answer
carries `serverNow` (ms) so the app can line its clock up with the server's.
Errors are PocketBase's usual `{"status":400,"message":"..."}` with a message
a learner can read.

| Route | Body | Answer |
|---|---|---|
| `GET /api/online/me` | | `{player: Player or null}` |
| `POST /api/online/profile` | `{username}` | `{player}` (creates the player, or renames it) |
| `POST /api/online/ping` | | `{}` (marks the player as online; the app pings every 20 s while online screens are open) |
| `GET /api/online/players?q=` | | `{players: [Player + online bool]}` (username prefix, 20 at most) |
| `GET /api/online/leaderboard?speed=` | | `{players: [...]}` (top 50, settled ratings only; `speed` is `bullet`, `blitz` (the default), `rapid`, `classical` or `correspondence`) |
| `POST /api/online/seek` | `{initialMs, incrementMs, rated}` | `{status: "waiting"}` or `{status: "matched", game}`. Sending it again keeps the seek alive; a seek not renewed for 30 s ends. Live games only: a non-zero `daysPerMove` answers 400. |
| `GET /api/online/seek` | | the same, without renewing |
| `DELETE /api/online/seek` | | `{}` |
| `GET /api/online/games?status=&before=` | | `{games: [Game + myTurn bool]}`: the player's own games, newest first, 30 at most (see below) |
| `POST /api/online/games/{id}/move` | `{uci, ply}` (`ply` = moves played before this one) | `{game}` |
| `POST /api/online/games/{id}/resign` | | `{game}` |
| `POST /api/online/games/{id}/draw` | `{accept: true or false}` | `{game}` (true offers, or accepts an offer; false declines or takes back) |
| `POST /api/online/games/{id}/abort` | | `{game}` (only while a player hasn't made a first move) |
| `POST /api/online/games/{id}/claim` | | `{game}` (win when the opponent has been gone 30 s on their move; live games only) |
| `POST /api/online/games/{id}/chat` | `{key}` (one of `hi`, `gl`, `gg`, `thanks`, `wp`, `oops`) | `{game}` |
| `POST /api/online/games/{id}/rematch` | | `{challenge}` (or `{game}` when the opponent already asked) |
| `POST /api/online/challenges` | `{to (username, optional), initialMs, incrementMs, rated, color, daysPerMove (optional)}` | `{challenge}`. With `daysPerMove` (1, 2, 3, 5, 7 or 14; 0 or missing = live) it is a daily game and `initialMs`/`incrementMs` are ignored (stored as 0). |
| `POST /api/online/challenges/{id}/accept` | | `{game}` |
| `POST /api/online/challenges/{id}/decline` | | `{challenge}` |
| `POST /api/online/challenges/{id}/cancel` | | `{challenge}` |
| `POST /api/online/friends` | `{username}` | `{friend}` (asks, or accepts if they already asked) |
| `POST /api/online/friends/{id}/accept` | | `{friend}` |
| `DELETE /api/online/friends/{id}` | | `{}` |

`Player` is `{id, username, ratings, seenAt, online}`. `seenAt` is a date
string like the records API gives (`2026-12-23 12:00:00.000Z`, empty if never
seen); `online` means seen in the last 60 s.

`game`, `challenge` and `friend` in answers are the record as the records API
gives it, with the two players under `expand` (`white`/`black`,
`from`/`to`, `a`/`b`).

More on the answers:

- Most routes need a player first (`POST /api/online/profile`); without one
  they answer 400 "Pick a username to play online first." `ping` answers `{}`
  either way.
- `GET /api/online/seek` answers `{status: "none"}` when the player isn't
  seeking and no game was found for them. A seek is refused while the player
  has an active game. After a match, `GET` and `POST` keep answering
  `matched` with that game while it is active (up to 2 minutes);
  `DELETE` forgets it.
- A move (or claim) that arrives after the mover's clock ran out, or after a
  first move came too late, doesn't count: the game ends on time (or is
  aborted) and the answer is that finished game, with status 200.
- A stale `ply` (the game moved on, or a repeated request) answers 409.
- A move turns down the opponent's draw offer; your own offer stays until
  they answer or you take it back.
- `rematch` works on a finished or aborted game; asking twice returns the
  same challenge. It keeps the time control, `daysPerMove` included.
- `GET /api/online/games`: `status` is `active`, `finished` (finished and
  aborted games) or missing for both; anything else answers 400. Games are
  ordered by `startedAt`, newest first (ties by id), 30 a page. For the next
  page send `before` = the `startedAt` of the last game on this one (only
  games with `startedAt` below it come back). Each game is the record with
  `expand` (`white`, `black`) like the other answers, plus `myTurn`: true
  when the game is active and it's this player's move. It answers 400 without
  a player, like the other routes.

### Rules

- **Time controls (live games):** 1 to 60 minutes plus 0 to 60 seconds a move. Speed from
  `initial + 40 × increment` seconds: under 180 bullet, under 480 blitz, under
  1500 rapid, else classical (as Lichess).
- **First moves (live games):** the clock doesn't run until each side has moved once (and
  those first moves get no increment). A side that doesn't make its first
  move within 30 s (white from the start, black from white's first move)
  aborts the game (no rating change). Either player can abort until both
  have moved.
- **Clocks:** time is taken from the side to move when its move arrives, then
  the increment is added. The server flags a side whose time runs out (checked
  twice a second); if the other side has only a king, it's a draw.
- **Draws** are automatic on stalemate, insufficient material, threefold
  repetition and the fifty-move rule (gentler for beginners than claiming).
- **Daily games** (`daysPerMove` > 0, speed `correspondence`), sent as a
  challenge to a friend or as a link:
  - No clocks: the side to move has `daysPerMove` days from the start of its
    turn (`turnStartedAt`) to move. `deadlineAt` is that moment; once it
    comes, the background check (or a late move) ends the game on time
    (`timeout`, with the same bare-king draw rule as live games), or aborts
    it if that side hasn't made its first move yet. First moves get the same
    `daysPerMove` limit, not 30 s.
  - Claim (opponent gone) doesn't apply. Draw offers, resign, abort (until
    both have moved), chat and rematch work as in live games.
  - The challenge stays open 7 days. Quick pairing is live only.
  - A daily game in progress doesn't stop a player seeking a live game; an
    active live game does.
- **Deadlines:** every game record has `deadlineAt`, kept up to date on each
  save, so the records API and realtime show it: for a live game the end of
  the mover's clock (`turnStartedAt` + its time left), before each side's
  first move `turnStartedAt` + 30 s, for a daily game `turnStartedAt` +
  `daysPerMove` days, and 0 when the game is over. The background check reads
  only active games whose `deadlineAt` has come.
- **Ratings:** Glicko-2 per speed (`bullet`, `blitz`, `rapid`, `classical`
  and `correspondence` for daily games), starting at 1500 with deviation 350,
  only for rated games. The leaderboard takes `speed=correspondence` too. A
  rating with deviation over 110 shows with a `?`. This rating is separate
  from the hidden learning rating the course uses.
- **Pairing:** same time control and rated choice; the rating window starts
  at ±150 and widens by 50 every 2 s; never yourself.
  Pairing is checked on every seek and twice a second; the earliest seek
  goes first; colours are random.
- **Abandoned games:** with the opponent gone 30 s on their move (no ping or
  move), once both sides have moved, the player can claim the win
  (termination `abandoned`, rated like any other result).
- **Ratings in games:** `ratingChange` holds whole-point changes; the
  ratings stored on players keep full precision, and `n` counts rated games
  at that speed. Ratings update in the same transaction that ends the game.
- **Races:** every change reads the game again inside a database
  transaction and checks it (status still `active`, `ply` equal to the
  number of moves), so two requests can't both win.

### How the app side is built (lib/online)

- `online_api.dart`: `OnlineApi`, the client for the `/api/online` routes
  and the records API reads (a game with `expand=white,black`, a challenge,
  open challenges, friends, a player). It takes the account's session token
  from the sync service and uses the same `ApiException` kinds as
  `lib/sync/api.dart`, with the server's own message when it has one. Every
  answer's `serverNow` lines up a clock offset (the fastest answer of the
  last minute wins), so clocks show the server's time.
- `realtime.dart`: PocketBase realtime over SSE (`GET /api/realtime`, then
  `POST /api/realtime` with the clientId and topics). Screens `watch` a topic
  with a way to read it again: `games/{id}`, `games`, `challenges` and
  `friends` (with `?options={"query":{"expand":...}}`), and `players/{id}`
  for the opponent's `seenAt`. A dropped stream reconnects after 1, 2, 4 ...
  up to 30 s and subscribes again; until then each watch is polled (a game
  every 1.5 s, lists every 10 s). While the stream is up, a slow safety poll
  still runs in case the connection died quietly.
- `server_game.dart`: `ServerGame`, the `LiveGame` for a game on the server.
  Moves show at once and are taken back when refused (a 409 reads the game
  again); clocks count down from `whiteMs`/`blackMs` and `turnStartedAt`;
  `moveDeadline` shows the first-move limit and a daily game's days left
  (from `deadlineAt`); the opponent counts as away 30 s after their last
  `seenAt`, and the win can be claimed then (live games, both sides moved,
  their move). It pings every 20 s. Rematch asks, then waits for the
  challenge to be accepted.
- `game_screen.dart`: `OnlineGameScreen`, shared with Lichess. No coach
  hints, evaluations or engine help while playing a person. At the end:
  result, rating change, "Review with your coach" (the first review of a game
  saves its mistakes as practice, like games against the computer players),
  rematch and back. Leaving an active game asks first.
- `online_screen.dart`: the online page (quick game, play a friend by name,
  link or code, live or daily, challenges, friends, your games, ratings,
  leaderboard, and the way to Lichess). `online_entry.dart` opens it after a
  one-time age check; `play_people_card.dart` is the card in the Play tab.
- `online_local.dart`: kept on the device only, not synced: the age check
  answer (asked per device, since a family may share one), which online games
  were reviewed, and a challenge link the web app was opened with
  (`?challenge=<id>`), kept until the learner is past the welcome screen,
  online is open and they're logged in.

## Lichess (lib/lichess)

- Sign in with OAuth 2 PKCE at lichess.org. Lichess needs no app
  registration: the client id is `learn-chess`. Scopes `board:play`,
  `challenge:read`, `challenge:write`. Redirects: on the web
  `<app address>/lichess-auth.html`, on Android `learnchess://lichess-auth`.
  The token is kept on the device only.
- Board API: `GET /api/stream/event` for game starts and incoming
  challenges, `POST /api/board/seek` to find a game (Lichess allows rapid and
  classical seeks for the Board API), `GET /api/board/game/stream/{id}`,
  `POST /api/board/game/{id}/move/{uci}`, `resign`, `abort`, `draw/yes|no`,
  `chat`, `claim-victory`.
- Challenges: `POST /api/challenge/{username}`, `accept`, `decline`.
- Import: `GET /api/games/user/{username}` (ndjson, latest 20) opens in the
  app's review screen.
- Chat: only the app's preset lines are sent; lines from Lichess opponents
  are hidden unless the player turns them on.

### How the Lichess part is built

- `lib/lichess/lichess_api.dart`: the HTTP client (package:http; on the web
  its BrowserClient streams with fetch). Long answers are ndjson streams;
  cancelling a stream closes the request, which is also how a seek or a
  kept-alive challenge (`keepAliveStream=true`) is called off. A stream that
  sends nothing, not even a keep-alive line, for 45 s counts as lost.
- `lib/lichess/lichess_auth.dart`: PKCE sign-in through flutter_web_auth_2.
  The token and username are kept in shared preferences under `lichess.`,
  apart from the synced progress. Signing out revokes the token
  (`DELETE /api/token`).
- `lib/lichess/lichess_game.dart`: `LichessGame`, the `LiveGame` for a
  Lichess game. Clocks come from `wtime`/`btime` and count down locally from
  when the state arrived; they run once both sides have moved. A dropped
  stream reconnects after 1, 2, 4 ... up to 30 s. Rematches aren't offered
  (the Board API has no rematch call to rely on). The rating change comes
  from the event stream's `gameFinish` when it carries `ratingDiff`, else
  from the game export.
- `lib/lichess/lichess_screen.dart`: `LichessScreen` (sign in, find a game,
  challenge someone, answer challenges, games in progress, recent games).
  Seeks offer 10+0, 10+5, 15+10 and 30+0, casual unless the player turns
  rating on.
- Android: `CallbackActivity` for `learnchess://lichess-auth` in the
  manifest. Web: `web/lichess-auth.html` hands the redirect back to the app.
