# Playing online

Learning stays the heart of the app. Online play is one more way to practise
what the course teaches, so it sits in the **Play** tab, below the computer
players, and opens once the learner has finished stage 1 (their first full
game). Before that the card says what it is and when it opens.

There are two ways to play people:

- **People on Learn Chess** (needs a Learn Chess account): quick pairing by
  rating, challenges to friends by username or link, a friends list, online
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
| `players` | `user` (account, unique), `username` (3 to 20 letters, digits, `_` or `-`, unique ignoring case), `uname` (lower case), `ratings` (JSON: `{"blitz": {"r":1500,"rd":350,"v":0.06,"n":0}, ...}` for `bullet`, `blitz`, `rapid`, `classical`), `seenAt` (date) | any logged-in account |
| `games` | `white`, `black` (players), `whiteUser`, `blackUser` (accounts), `initialMs`, `incrementMs`, `speed`, `rated`, `status` (`active`, `finished`, `aborted`), `result` (`1-0`, `0-1`, `1/2-1/2` or empty), `termination` (`checkmate`, `resign`, `timeout`, `stalemate`, `agreement`, `repetition`, `fifty`, `insufficient`, `abandoned`, `aborted`), `moves` (JSON list of UCI strings), `fen`, `whiteMs`, `blackMs` (time left when the current turn started), `turnStartedAt` (ms since epoch, server clock), `drawOffer` (`white`, `black` or empty), `ratingChange` (JSON `{"white": 12, "black": -12, "whiteBefore": 1500, "blackBefore": 1500}` or null), `chat` (JSON list of `{"side":"white","key":"gl","at":ms}`), `rematch` (challenge id or empty) | list: its two players; view: any logged-in account (watching) |
| `challenges` | `from`, `to` (players; `to` empty for an open link), `fromUser`, `toUser`, `initialMs`, `incrementMs`, `rated`, `color` (`white`, `black`, `random`: the challenger's colour), `status` (`open`, `accepted`, `declined`, `canceled`, `expired`), `game`, `rematchOf` | list: sender and receiver; view: any logged-in account (so a link works) |
| `friends` | `a`, `b` (players), `aUser`, `bUser`, `requestedBy` (account), `status` (`pending`, `accepted`) | the two people |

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
| `GET /api/online/leaderboard?speed=` | | `{players: [...]}` (top 50, settled ratings only) |
| `POST /api/online/seek` | `{initialMs, incrementMs, rated}` | `{status: "waiting"}` or `{status: "matched", game}`. Sending it again keeps the seek alive; a seek not renewed for 30 s ends. |
| `GET /api/online/seek` | | the same, without renewing |
| `DELETE /api/online/seek` | | `{}` |
| `POST /api/online/games/{id}/move` | `{uci, ply}` (`ply` = moves played before this one) | `{game}` |
| `POST /api/online/games/{id}/resign` | | `{game}` |
| `POST /api/online/games/{id}/draw` | `{accept: true or false}` | `{game}` (true offers, or accepts an offer; false declines or takes back) |
| `POST /api/online/games/{id}/abort` | | `{game}` (only while a player hasn't made a first move) |
| `POST /api/online/games/{id}/claim` | | `{game}` (win when the opponent has been gone 30 s on their move) |
| `POST /api/online/games/{id}/chat` | `{key}` (one of `hi`, `gl`, `gg`, `thanks`, `wp`, `oops`) | `{game}` |
| `POST /api/online/games/{id}/rematch` | | `{challenge}` (or `{game}` when the opponent already asked) |
| `POST /api/online/challenges` | `{to (username, optional), initialMs, incrementMs, rated, color}` | `{challenge}` |
| `POST /api/online/challenges/{id}/accept` | | `{game}` |
| `POST /api/online/challenges/{id}/decline` | | `{challenge}` |
| `POST /api/online/challenges/{id}/cancel` | | `{challenge}` |
| `POST /api/online/friends` | `{username}` | `{friend}` (asks, or accepts if they already asked) |
| `POST /api/online/friends/{id}/accept` | | `{friend}` |
| `DELETE /api/online/friends/{id}` | | `{}` |

`Player` is `{id, username, ratings, seenAt, online}`.

### Rules

- **Time controls:** 1 to 60 minutes plus 0 to 60 seconds a move. Speed from
  `initial + 40 × increment` seconds: under 180 bullet, under 480 blitz, under
  1500 rapid, else classical (as Lichess).
- **First moves:** the clock doesn't run until each side has moved once. A
  side that doesn't make its first move within 30 s aborts the game (no
  rating change).
- **Clocks:** time is taken from the side to move when its move arrives, then
  the increment is added. The server flags a side whose time runs out (checked
  twice a second); if the other side has only a king, it's a draw.
- **Draws** are automatic on stalemate, insufficient material, threefold
  repetition and the fifty-move rule (gentler for beginners than claiming).
- **Ratings:** Glicko-2 per speed, starting at 1500 with deviation 350, only
  for rated games. A rating with deviation over 110 shows with a `?`. This
  rating is separate from the hidden learning rating the course uses.
- **Pairing:** same time control and rated choice; the rating window starts
  at ±150 and widens by 50 every 2 s; never yourself.
- **Abandoned games:** with the opponent gone 30 s on their move (no ping),
  the player can claim the win.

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
