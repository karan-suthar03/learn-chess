package main

// End-to-end tests for online play. The server runs in this process (so the
// test owns its clock and its background ticker) and is reached over HTTP
// like the app does.

import (
	"fmt"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
	"time"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

type fakeClock struct {
	mu sync.Mutex
	t  time.Time
}

func (c *fakeClock) Now() time.Time {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.t
}

func (c *fakeClock) Advance(d time.Duration) {
	c.mu.Lock()
	c.t = c.t.Add(d)
	c.mu.Unlock()
}

type testEnv struct {
	t      *testing.T
	s      *server
	app    *core.BaseApp
	online *Online
	clock  *fakeClock
	tickCh chan time.Time
	swept  chan struct{}
	n      int
}

type person struct {
	token, user, player, name string
}

func startOnline(t *testing.T) *testEnv {
	t.Helper()
	app := core.NewBaseApp(core.BaseAppConfig{DataDir: t.TempDir()})
	if err := app.Bootstrap(); err != nil {
		t.Fatal(err)
	}
	if err := app.RunAllMigrations(); err != nil {
		t.Fatal(err)
	}
	// Logins are rate limited in real use; the tests sign up many people.
	settings := app.Settings()
	settings.RateLimits.Enabled = false
	if err := app.Save(settings); err != nil {
		t.Fatal(err)
	}
	env := &testEnv{
		t:      t,
		app:    app,
		clock:  &fakeClock{t: time.Date(2026, 12, 23, 12, 0, 0, 0, time.UTC)},
		tickCh: make(chan time.Time),
		swept:  make(chan struct{}),
	}
	registerHooks(app)
	env.online = registerOnline(app, onlineConfig{
		now:        env.clock.Now,
		newTicker:  func() (<-chan time.Time, func()) { return env.tickCh, func() {} },
		randIntN:   func(int) int { return 0 },
		afterSweep: func() { env.swept <- struct{}{} },
	})
	r, err := apis.NewRouter(app)
	if err != nil {
		t.Fatal(err)
	}
	var handler http.Handler
	se := &core.ServeEvent{App: app, Router: r}
	err = app.OnServe().Trigger(se, func(e *core.ServeEvent) error {
		mux, err := e.Router.BuildMux()
		handler = mux
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(handler)
	env.s = &server{t: t, url: srv.URL}
	t.Cleanup(func() {
		srv.Close()
		_ = app.OnTerminate().Trigger(&core.TerminateEvent{App: app}, func(e *core.TerminateEvent) error { return nil })
		_ = app.ResetBootstrapState()
	})
	return env
}

// tick runs one background check, as the 500 ms ticker does.
func (env *testEnv) tick() {
	env.tickCh <- env.clock.Now()
	<-env.swept
}

func (env *testEnv) do(method, path, token string, body any, want int) map[string]any {
	env.t.Helper()
	code, out := env.s.call(method, path, token, body)
	if code != want {
		env.t.Fatalf("%s %s: got status %d, want %d: %v", method, path, code, want, out)
	}
	if code == 200 && len(path) > 11 && path[:11] == "/api/online" {
		if _, ok := out["serverNow"].(float64); !ok {
			env.t.Fatalf("%s %s: no serverNow in %v", method, path, out)
		}
	}
	return out
}

// account signs up and logs in, without a player.
func (env *testEnv) account(email string) (token, user string) {
	env.t.Helper()
	pass := "a good password"
	env.do("POST", "/api/collections/users/records", "",
		map[string]any{"email": email, "password": pass, "passwordConfirm": pass}, 200)
	out := env.do("POST", "/api/collections/users/auth-with-password", "",
		map[string]any{"identity": email, "password": pass}, 200)
	return out["token"].(string), out["record"].(map[string]any)["id"].(string)
}

// person signs up and picks a username.
func (env *testEnv) person(name string) person {
	env.t.Helper()
	token, user := env.account(name + "@example.test")
	out := env.do("POST", "/api/online/profile", token, map[string]any{"username": name}, 200)
	return person{token: token, user: user, player: out["player"].(map[string]any)["id"].(string), name: name}
}

func gameOf(out map[string]any) map[string]any {
	g, _ := out["game"].(map[string]any)
	return g
}

// startGame has white challenge black (white plays white) and black accept.
func (env *testEnv) startGame(white, black person, initialMs, incrementMs int, rated bool) string {
	env.t.Helper()
	out := env.do("POST", "/api/online/challenges", white.token, map[string]any{
		"to": black.name, "initialMs": initialMs, "incrementMs": incrementMs, "rated": rated, "color": "white",
	}, 200)
	id := out["challenge"].(map[string]any)["id"].(string)
	g := gameOf(env.do("POST", "/api/online/challenges/"+id+"/accept", black.token, nil, 200))
	if g["whiteUser"] != white.user || g["blackUser"] != black.user || g["status"] != "active" {
		env.t.Fatalf("new game: %v", g)
	}
	return g["id"].(string)
}

func (env *testEnv) move(p person, game, uci string, ply int, want int) map[string]any {
	env.t.Helper()
	return gameOf(env.do("POST", "/api/online/games/"+game+"/move", p.token,
		map[string]any{"uci": uci, "ply": ply}, want))
}

// play makes the moves in turn, starting at ply 0.
func (env *testEnv) play(white, black person, game string, moves ...string) map[string]any {
	env.t.Helper()
	var g map[string]any
	for i, m := range moves {
		p := white
		if i%2 == 1 {
			p = black
		}
		g = env.move(p, game, m, i, 200)
	}
	return g
}

func (env *testEnv) view(p person, game string) map[string]any {
	env.t.Helper()
	return env.do("GET", "/api/collections/games/records/"+game, p.token, nil, 200)
}

func (env *testEnv) playerRecord(id string) *core.Record {
	env.t.Helper()
	p, err := env.app.FindRecordById("players", id)
	if err != nil {
		env.t.Fatal(err)
	}
	return p
}

func num(v any) int {
	f, _ := v.(float64)
	return int(f)
}

func wantGame(t *testing.T, g map[string]any, status, result, termination string) {
	t.Helper()
	if g["status"] != status || g["result"] != result || g["termination"] != termination {
		t.Fatalf("game: want %s %q %s, got %v %q %v", status, result, termination,
			g["status"], g["result"], g["termination"])
	}
}

func TestOnlineProfiles(t *testing.T) {
	env := startOnline(t)
	token, _ := env.account("ann@example.test")

	env.do("GET", "/api/online/me", "", nil, 401)
	out := env.do("GET", "/api/online/me", token, nil, 200)
	if out["player"] != nil {
		t.Fatalf("player before a username: %v", out)
	}
	env.do("POST", "/api/online/seek", token, map[string]any{"initialMs": 180000, "incrementMs": 0}, 400)

	for _, bad := range []string{"ab", "has space", "way_too_long_a_username", "émile", ""} {
		env.do("POST", "/api/online/profile", token, map[string]any{"username": bad}, 400)
	}
	out = env.do("POST", "/api/online/profile", token, map[string]any{"username": "Ann_1"}, 200)
	p := out["player"].(map[string]any)
	blitz := p["ratings"].(map[string]any)["blitz"].(map[string]any)
	if p["username"] != "Ann_1" || blitz["r"].(float64) != 1500 || blitz["rd"].(float64) != 350 || p["online"] != true {
		t.Fatalf("new player: %v", p)
	}
	for _, s := range speeds {
		if _, ok := p["ratings"].(map[string]any)[s]; !ok {
			t.Fatalf("no %s rating: %v", s, p)
		}
	}

	bob := env.person("bob")
	code, out := env.s.call("POST", "/api/online/profile", bob.token, map[string]any{"username": "ANN_1"})
	expect(t, "username taken (any case)", code, 400)
	if out["message"] != "That username is taken. Try another one." {
		t.Fatalf("message: %v", out["message"])
	}
	out = env.do("POST", "/api/online/profile", token, map[string]any{"username": "ann"}, 200)
	if out["player"].(map[string]any)["id"] != p["id"] {
		t.Fatalf("rename made a new player: %v", out)
	}
	env.do("POST", "/api/online/profile", bob.token, map[string]any{"username": "Ann_1"}, 200) // free again

	// Online: seen in the last minute. Ping marks it.
	env.clock.Advance(2 * time.Minute)
	out = env.do("GET", "/api/online/me", token, nil, 200)
	if out["player"].(map[string]any)["online"] != false {
		t.Fatalf("online after 2 minutes: %v", out)
	}
	env.do("POST", "/api/online/ping", token, nil, 200)
	out = env.do("GET", "/api/online/me", token, nil, 200)
	if out["player"].(map[string]any)["online"] != true {
		t.Fatalf("online after ping: %v", out)
	}

	// Search by username prefix, ignoring case.
	env.person("annabel")
	env.person("carl")
	out = env.do("GET", "/api/online/players?q=ANN", token, nil, 200)
	list := out["players"].([]any)
	if len(list) != 3 || list[0].(map[string]any)["username"] != "ann" ||
		list[1].(map[string]any)["username"] != "Ann_1" || list[2].(map[string]any)["username"] != "annabel" {
		t.Fatalf("search ann: %v", list)
	}
	out = env.do("GET", "/api/online/players?q=anna", token, nil, 200)
	if list := out["players"].([]any); len(list) != 1 {
		t.Fatalf("search anna: %v", list)
	}
	if _, ok := list[0].(map[string]any)["online"]; !ok {
		t.Fatalf("search result without online: %v", list[0])
	}
	out = env.do("GET", "/api/online/players?q=%25", token, nil, 200)
	if n := len(out["players"].([]any)); n != 0 {
		t.Fatalf("search %% found %d", n)
	}
	out = env.do("GET", "/api/online/players?q=", token, nil, 200)
	if n := len(out["players"].([]any)); n != 0 {
		t.Fatalf("empty search found %d", n)
	}
}

func TestOnlineSeekAndMatch(t *testing.T) {
	env := startOnline(t)
	ann, bob, carol := env.person("ann"), env.person("bob"), env.person("carol")
	blitz := map[string]any{"initialMs": 180000, "incrementMs": 2000, "rated": true}

	env.do("POST", "/api/online/seek", ann.token, map[string]any{"initialMs": 30000, "incrementMs": 0}, 400)
	env.do("POST", "/api/online/seek", ann.token, map[string]any{"initialMs": 60000, "incrementMs": 61000}, 400)

	out := env.do("POST", "/api/online/seek", ann.token, blitz, 200)
	if out["status"] != "waiting" {
		t.Fatalf("first seek: %v", out)
	}
	// A different time control or rated choice doesn't pair.
	out = env.do("POST", "/api/online/seek", bob.token,
		map[string]any{"initialMs": 180000, "incrementMs": 2000, "rated": false}, 200)
	if out["status"] != "waiting" {
		t.Fatalf("unrated seek: %v", out)
	}
	out = env.do("POST", "/api/online/seek", carol.token, blitz, 200)
	if out["status"] != "matched" {
		t.Fatalf("matching seek: %v", out)
	}
	g := gameOf(out)
	pair := map[any]bool{g["whiteUser"]: true, g["blackUser"]: true}
	if !pair[ann.user] || !pair[carol.user] || g["speed"] != "blitz" ||
		g["rated"] != true || num(g["whiteMs"]) != 180000 {
		t.Fatalf("paired game: %v", g)
	}
	exp := g["expand"].(map[string]any)
	if exp["white"].(map[string]any)["id"] != g["white"] {
		t.Fatalf("expand: %v", exp)
	}
	out = env.do("GET", "/api/online/seek", ann.token, nil, 200)
	if out["status"] != "matched" || gameOf(out)["id"] != g["id"] {
		t.Fatalf("ann's seek after the match: %v", out)
	}
	out = env.do("POST", "/api/online/seek", ann.token, blitz, 200)
	if out["status"] != "matched" {
		t.Fatalf("renewing after the match: %v", out)
	}
	env.do("DELETE", "/api/online/seek", ann.token, nil, 200)
	env.do("POST", "/api/online/seek", ann.token, blitz, 400) // already in a game
	out = env.do("GET", "/api/online/seek", bob.token, nil, 200)
	if out["status"] != "waiting" {
		t.Fatalf("bob still waiting: %v", out)
	}
	env.do("DELETE", "/api/online/seek", bob.token, nil, 200)
	out = env.do("GET", "/api/online/seek", bob.token, nil, 200)
	if out["status"] != "none" {
		t.Fatalf("bob after cancel: %v", out)
	}

	// The rating window starts at ±150 and widens by 50 every 2 s.
	dave, eve := env.person("dave"), env.person("eve")
	rec := env.playerRecord(dave.player)
	r := ratingsOf(rec)
	r["blitz"] = glicko{R: 1800, RD: 100, V: 0.06, N: 20}
	rec.Set("ratings", r)
	if err := env.app.Save(rec); err != nil {
		t.Fatal(err)
	}
	env.do("POST", "/api/online/seek", dave.token, blitz, 200)
	out = env.do("POST", "/api/online/seek", eve.token, blitz, 200)
	if out["status"] != "waiting" {
		t.Fatalf("300 points apart at once: %v", out)
	}
	env.clock.Advance(4 * time.Second) // eve's window 250
	env.do("POST", "/api/online/seek", dave.token, blitz, 200)
	env.do("POST", "/api/online/seek", eve.token, blitz, 200)
	env.tick()
	if out = env.do("GET", "/api/online/seek", eve.token, nil, 200); out["status"] != "waiting" {
		t.Fatalf("after 4 s: %v", out)
	}
	env.clock.Advance(2 * time.Second) // windows 300
	env.tick()
	out = env.do("GET", "/api/online/seek", eve.token, nil, 200)
	if out["status"] != "matched" {
		t.Fatalf("after 6 s: %v", out)
	}

	// A seek not renewed for 30 s ends.
	fay := env.person("fay")
	env.do("POST", "/api/online/seek", fay.token, blitz, 200)
	env.clock.Advance(31 * time.Second)
	env.tick()
	if out = env.do("GET", "/api/online/seek", fay.token, nil, 200); out["status"] != "none" {
		t.Fatalf("stale seek: %v", out)
	}
}

func TestOnlineMovesAndClocks(t *testing.T) {
	env := startOnline(t)
	ann, bob, carol := env.person("ann"), env.person("bob"), env.person("carol")
	game := env.startGame(ann, bob, 60000, 2000, false)

	env.move(bob, game, "e7e5", 0, 400)  // not bob's turn
	env.move(ann, game, "e2e5", 0, 400)  // illegal
	env.move(ann, game, "e7e8q", 0, 400) // nonsense
	env.move(ann, game, "e2e4", 1, 409)  // stale ply
	env.move(carol, game, "e2e4", 0, 403)
	env.do("POST", "/api/online/games/nope/move", ann.token, map[string]any{"uci": "e2e4", "ply": 0}, 404)
	env.do("POST", "/api/online/games/"+game+"/move", ann.token, map[string]any{"uci": "e2e4"}, 400)

	// First moves: no clock.
	env.clock.Advance(10 * time.Second)
	g := env.move(ann, game, "E2E4", 0, 200)
	if num(g["whiteMs"]) != 60000 || g["moves"].([]any)[0] != "e2e4" ||
		g["fen"] != "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1" {
		t.Fatalf("after 1.e4: %v", g)
	}
	env.clock.Advance(10 * time.Second)
	g = env.move(bob, game, "e7e5", 1, 200)
	if num(g["blackMs"]) != 60000 || num(g["turnStartedAt"]) != int(env.clock.Now().UnixMilli()) {
		t.Fatalf("after 1...e5: %v", g)
	}
	env.move(ann, game, "g1f3", 1, 409) // replaying an old request

	// Now the clock runs: time used comes off, then the increment goes on.
	env.clock.Advance(5 * time.Second)
	g = env.move(ann, game, "g1f3", 2, 200)
	if num(g["whiteMs"]) != 60000-5000+2000 {
		t.Fatalf("white clock: %v", g["whiteMs"])
	}
	env.clock.Advance(1500 * time.Millisecond)
	g = env.move(bob, game, "b8c6", 3, 200)
	if num(g["blackMs"]) != 60000-1500+2000 {
		t.Fatalf("black clock: %v", g["blackMs"])
	}

	// The ticker flags a clock that runs out; nothing happens a moment before.
	env.clock.Advance(56999 * time.Millisecond)
	env.tick()
	if g = env.view(ann, game); g["status"] != "active" {
		t.Fatalf("flagged early: %v", g)
	}
	env.clock.Advance(1 * time.Millisecond)
	env.tick()
	g = env.view(ann, game)
	wantGame(t, g, "finished", "0-1", "timeout")
	if num(g["whiteMs"]) != 0 || g["ratingChange"] != nil {
		t.Fatalf("after the flag: %v", g)
	}
	env.move(ann, game, "f1c4", 4, 400) // game over

	// A move that arrives after the clock ran out ends the game too.
	game = env.startGame(ann, bob, 60000, 0, false)
	env.play(ann, bob, game, "e2e4", "e7e5")
	env.clock.Advance(61 * time.Second)
	g = env.move(ann, game, "g1f3", 2, 200)
	wantGame(t, g, "finished", "0-1", "timeout")
	if len(g["moves"].([]any)) != 2 {
		t.Fatalf("late move counted: %v", g["moves"])
	}
}

func TestOnlineTimeoutAgainstBareKing(t *testing.T) {
	env := startOnline(t)
	ann, bob := env.person("ann"), env.person("bob")
	game := env.startGame(ann, bob, 60000, 0, false)
	env.play(ann, bob, game, "e2e4", "e7e5")
	// Leave black with only a king by editing the stored position, then let
	// white's clock run out: a draw, since black can't win.
	rec, err := env.app.FindRecordById("games", game)
	if err != nil {
		t.Fatal(err)
	}
	rec.Set("fen", "4k3/8/8/8/8/8/8/4K2Q w - - 0 2")
	if err := env.app.Save(rec); err != nil {
		t.Fatal(err)
	}
	env.clock.Advance(61 * time.Second)
	env.tick()
	wantGame(t, env.view(ann, game), "finished", "1/2-1/2", "timeout")

	// The other way round, white with a queen still wins on black's time.
	game = env.startGame(ann, bob, 60000, 0, false)
	env.play(ann, bob, game, "e2e4", "e7e5", "g1f3")
	env.clock.Advance(61 * time.Second)
	env.tick()
	wantGame(t, env.view(ann, game), "finished", "1-0", "timeout")
}

func TestOnlineFirstMoveAbort(t *testing.T) {
	env := startOnline(t)
	ann, bob := env.person("ann"), env.person("bob")
	game := env.startGame(ann, bob, 180000, 0, true)
	env.clock.Advance(30 * time.Second)
	env.tick()
	if g := env.view(ann, game); g["status"] != "active" {
		t.Fatalf("aborted at 30 s: %v", g)
	}
	env.clock.Advance(1 * time.Second)
	env.tick()
	g := env.view(ann, game)
	wantGame(t, g, "aborted", "", "aborted")
	if g["ratingChange"] != nil {
		t.Fatalf("aborted game changed ratings: %v", g)
	}

	// Black gets 30 s from white's first move.
	game = env.startGame(ann, bob, 180000, 0, true)
	env.move(ann, game, "e2e4", 0, 200)
	env.clock.Advance(25 * time.Second)
	env.tick()
	env.move(bob, game, "e7e5", 1, 200)
	env.clock.Advance(40 * time.Second)
	env.tick()
	if g := env.view(ann, game); g["status"] != "active" || num(g["whiteMs"]) != 180000 {
		t.Fatalf("after both first moves: %v", g)
	}
	if r := ratingsOf(env.playerRecord(ann.player))["blitz"]; r.N != 0 || r.R != 1500 {
		t.Fatalf("aborted game rated: %v", r)
	}
}

func TestOnlineEndings(t *testing.T) {
	env := startOnline(t)
	ann, bob := env.person("ann"), env.person("bob")

	// Fool's mate.
	game := env.startGame(ann, bob, 300000, 0, false)
	g := env.play(ann, bob, game, "f2f3", "e7e5", "g2g4", "d8h4")
	wantGame(t, g, "finished", "0-1", "checkmate")

	// Sam Loyd's ten-move stalemate.
	game = env.startGame(ann, bob, 300000, 0, false)
	g = env.play(ann, bob, game, "e2e3", "a7a5", "d1h5", "a8a6", "h5a5", "h7h5", "h2h4", "a6h6",
		"a5c7", "f7f6", "c7d7", "e8f7", "d7b7", "d8d3", "b7b8", "d3h7", "b8c8", "f7g6", "c8e6")
	wantGame(t, g, "finished", "1/2-1/2", "stalemate")

	// Threefold repetition is drawn by itself.
	game = env.startGame(ann, bob, 300000, 0, false)
	g = env.play(ann, bob, game, "g1f3", "g8f6", "f3g1", "f6g8", "g1f3", "g8f6", "f3g1")
	if g["status"] != "active" {
		t.Fatalf("drawn before the third repetition: %v", g)
	}
	g = env.move(bob, game, "f6g8", 7, 200)
	wantGame(t, g, "finished", "1/2-1/2", "repetition")

	// Resign.
	game = env.startGame(ann, bob, 300000, 0, false)
	env.play(ann, bob, game, "e2e4")
	g = gameOf(env.do("POST", "/api/online/games/"+game+"/resign", bob.token, nil, 200))
	wantGame(t, g, "finished", "1-0", "resign")
	env.do("POST", "/api/online/games/"+game+"/resign", ann.token, nil, 400)
}

func TestOnlineDrawAbortClaim(t *testing.T) {
	env := startOnline(t)
	ann, bob, carol := env.person("ann"), env.person("bob"), env.person("carol")
	game := env.startGame(ann, bob, 300000, 0, false)
	draw := "/api/online/games/" + game + "/draw"

	env.do("POST", draw, ann.token, map[string]any{}, 400)
	g := gameOf(env.do("POST", draw, ann.token, map[string]any{"accept": true}, 200))
	if g["drawOffer"] != "white" {
		t.Fatalf("offer: %v", g)
	}
	g = gameOf(env.do("POST", draw, bob.token, map[string]any{"accept": false}, 200))
	if g["drawOffer"] != "" || g["status"] != "active" {
		t.Fatalf("declined: %v", g)
	}
	env.do("POST", draw, ann.token, map[string]any{"accept": true}, 200)
	g = gameOf(env.do("POST", draw, ann.token, map[string]any{"accept": false}, 200))
	if g["drawOffer"] != "" {
		t.Fatalf("taken back: %v", g)
	}
	// A move turns down the opponent's offer.
	env.do("POST", draw, bob.token, map[string]any{"accept": true}, 200)
	if g = env.move(ann, game, "e2e4", 0, 200); g["drawOffer"] != "" {
		t.Fatalf("offer after a move: %v", g)
	}
	env.do("POST", draw, carol.token, map[string]any{"accept": true}, 403)
	env.do("POST", draw, bob.token, map[string]any{"accept": true}, 200)
	g = gameOf(env.do("POST", draw, ann.token, map[string]any{"accept": true}, 200))
	wantGame(t, g, "finished", "1/2-1/2", "agreement")

	// Abort only before both sides have moved.
	game = env.startGame(ann, bob, 300000, 0, false)
	abort := "/api/online/games/" + game + "/abort"
	env.move(ann, game, "e2e4", 0, 200)
	g = gameOf(env.do("POST", abort, ann.token, nil, 200))
	wantGame(t, g, "aborted", "", "aborted")
	game = env.startGame(ann, bob, 300000, 0, false)
	env.play(ann, bob, game, "e2e4", "e7e5")
	env.do("POST", "/api/online/games/"+game+"/abort", bob.token, nil, 400)

	// Claim: only when the opponent has been gone 30 s on their move.
	claim := "/api/online/games/" + game + "/claim"
	env.do("POST", "/api/online/ping", ann.token, nil, 200)
	env.do("POST", "/api/online/ping", bob.token, nil, 200)
	env.do("POST", claim, bob.token, nil, 400) // ann is still here
	env.do("POST", claim, ann.token, nil, 400) // her own move
	env.clock.Advance(31 * time.Second)
	env.do("POST", "/api/online/ping", bob.token, nil, 200)
	env.do("POST", claim, carol.token, nil, 403)
	g = gameOf(env.do("POST", claim, bob.token, nil, 200))
	wantGame(t, g, "finished", "0-1", "abandoned")
}

func TestOnlineChatAndRematch(t *testing.T) {
	env := startOnline(t)
	ann, bob, carol := env.person("ann"), env.person("bob"), env.person("carol")
	game := env.startGame(ann, bob, 300000, 3000, true)
	chat := "/api/online/games/" + game + "/chat"

	env.do("POST", chat, ann.token, map[string]any{"key": "gl"}, 200)
	g := gameOf(env.do("POST", chat, bob.token, map[string]any{"key": "hi"}, 200))
	lines := g["chat"].([]any)
	if len(lines) != 2 || lines[0].(map[string]any)["side"] != "white" || lines[1].(map[string]any)["key"] != "hi" {
		t.Fatalf("chat: %v", lines)
	}
	env.do("POST", chat, ann.token, map[string]any{"key": "you are bad"}, 400)
	env.do("POST", chat, carol.token, map[string]any{"key": "gg"}, 403)

	rematch := "/api/online/games/" + game + "/rematch"
	env.do("POST", rematch, ann.token, nil, 400) // still playing
	env.do("POST", "/api/online/games/"+game+"/resign", ann.token, nil, 200)
	env.do("POST", chat, bob.token, map[string]any{"key": "gg"}, 200) // after the game is fine

	out := env.do("POST", rematch, ann.token, nil, 200)
	c := out["challenge"].(map[string]any)
	if c["color"] != "black" || c["toUser"] != bob.user || c["rematchOf"] != game || c["rated"] != true ||
		num(c["incrementMs"]) != 3000 || c["status"] != "open" {
		t.Fatalf("rematch challenge: %v", c)
	}
	if env.view(ann, game)["rematch"] != c["id"] {
		t.Fatal("game doesn't point at the rematch")
	}
	again := env.do("POST", rematch, ann.token, nil, 200)["challenge"].(map[string]any)
	if again["id"] != c["id"] {
		t.Fatalf("asking twice made a second challenge")
	}
	env.do("POST", rematch, carol.token, nil, 403)
	g = gameOf(env.do("POST", rematch, bob.token, nil, 200))
	if g["whiteUser"] != bob.user || g["blackUser"] != ann.user || g["status"] != "active" {
		t.Fatalf("rematch game: %v", g)
	}
	cc := env.do("GET", "/api/collections/challenges/records/"+c["id"].(string), ann.token, nil, 200)
	if cc["status"] != "accepted" || cc["game"] != g["id"] {
		t.Fatalf("rematch challenge after: %v", cc)
	}
}

func TestOnlineChallenges(t *testing.T) {
	env := startOnline(t)
	ann, bob, carol := env.person("ann"), env.person("bob"), env.person("carol")
	body := func(to string) map[string]any {
		return map[string]any{"to": to, "initialMs": 600000, "incrementMs": 0, "rated": true, "color": "random"}
	}

	env.do("POST", "/api/online/challenges", ann.token, body("ann"), 400)
	env.do("POST", "/api/online/challenges", ann.token, body("nobody"), 404)
	b := body("bob")
	b["color"] = "green"
	env.do("POST", "/api/online/challenges", ann.token, b, 400)
	b = body("bob")
	b["initialMs"] = 7200000
	env.do("POST", "/api/online/challenges", ann.token, b, 400)

	// Direct: only bob can answer; he declines.
	c := env.do("POST", "/api/online/challenges", ann.token, body("BOB"), 200)["challenge"].(map[string]any)
	id := c["id"].(string)
	if c["toUser"] != bob.user || c["status"] != "open" || c["color"] != "random" {
		t.Fatalf("challenge: %v", c)
	}
	list := env.do("GET", "/api/collections/challenges/records", bob.token, nil, 200)
	if num(list["totalItems"]) != 1 {
		t.Fatalf("bob's challenges: %v", list)
	}
	list = env.do("GET", "/api/collections/challenges/records", carol.token, nil, 200)
	if num(list["totalItems"]) != 0 {
		t.Fatalf("carol lists someone else's challenge: %v", list)
	}
	env.do("GET", "/api/collections/challenges/records/"+id, carol.token, nil, 200) // a link works
	env.do("POST", "/api/online/challenges/"+id+"/accept", carol.token, nil, 403)
	env.do("POST", "/api/online/challenges/"+id+"/accept", ann.token, nil, 400)
	env.do("POST", "/api/online/challenges/"+id+"/decline", ann.token, nil, 403)
	c = env.do("POST", "/api/online/challenges/"+id+"/decline", bob.token, nil, 200)["challenge"].(map[string]any)
	if c["status"] != "declined" {
		t.Fatalf("declined: %v", c)
	}
	env.do("POST", "/api/online/challenges/"+id+"/accept", bob.token, nil, 400)

	// Open link: anyone else can accept. Random colour: the test's coin
	// gives the challenger white.
	c = env.do("POST", "/api/online/challenges", ann.token, body(""), 200)["challenge"].(map[string]any)
	if c["to"] != "" {
		t.Fatalf("link challenge has a receiver: %v", c)
	}
	g := gameOf(env.do("POST", "/api/online/challenges/"+c["id"].(string)+"/accept", carol.token, nil, 200))
	if g["whiteUser"] != ann.user || g["blackUser"] != carol.user || g["speed"] != "rapid" || g["rated"] != true {
		t.Fatalf("game from a link: %v", g)
	}
	c = env.do("GET", "/api/collections/challenges/records/"+c["id"].(string), ann.token, nil, 200)
	if c["status"] != "accepted" || c["toUser"] != carol.user || c["game"] != g["id"] {
		t.Fatalf("link after accept: %v", c)
	}
	env.do("POST", "/api/online/challenges/"+c["id"].(string)+"/accept", bob.token, nil, 400)

	// Cancel: only the sender.
	c = env.do("POST", "/api/online/challenges", bob.token, body("ann"), 200)["challenge"].(map[string]any)
	env.do("POST", "/api/online/challenges/"+c["id"].(string)+"/cancel", ann.token, nil, 403)
	c = env.do("POST", "/api/online/challenges/"+c["id"].(string)+"/cancel", bob.token, nil, 200)["challenge"].(map[string]any)
	if c["status"] != "canceled" {
		t.Fatalf("canceled: %v", c)
	}

	// Black: the challenger plays black.
	b = body("ann")
	b["color"] = "black"
	c = env.do("POST", "/api/online/challenges", bob.token, b, 200)["challenge"].(map[string]any)
	g = gameOf(env.do("POST", "/api/online/challenges/"+c["id"].(string)+"/accept", ann.token, nil, 200))
	if g["whiteUser"] != ann.user || g["blackUser"] != bob.user {
		t.Fatalf("challenger as black: %v", g)
	}

	// Challenges expire after 10 minutes.
	c = env.do("POST", "/api/online/challenges", ann.token, body("bob"), 200)["challenge"].(map[string]any)
	id = c["id"].(string)
	env.clock.Advance(9 * time.Minute)
	env.tick()
	if c = env.do("GET", "/api/collections/challenges/records/"+id, bob.token, nil, 200); c["status"] != "open" {
		t.Fatalf("expired early: %v", c)
	}
	env.clock.Advance(61 * time.Second)
	code, out := env.s.call("POST", "/api/online/challenges/"+id+"/accept", bob.token, nil)
	expect(t, "accepting after 10 minutes", code, 400)
	if out["message"] != "This challenge has expired." {
		t.Fatalf("message: %v", out["message"])
	}
	env.tick()
	if c = env.do("GET", "/api/collections/challenges/records/"+id, bob.token, nil, 200); c["status"] != "expired" {
		t.Fatalf("not expired: %v", c)
	}
}

func TestOnlineFriends(t *testing.T) {
	env := startOnline(t)
	ann, bob, carol := env.person("ann"), env.person("bob"), env.person("carol")

	env.do("POST", "/api/online/friends", ann.token, map[string]any{"username": "ann"}, 400)
	env.do("POST", "/api/online/friends", ann.token, map[string]any{"username": "zed"}, 404)
	f := env.do("POST", "/api/online/friends", ann.token, map[string]any{"username": "bob"}, 200)["friend"].(map[string]any)
	if f["status"] != "pending" || f["requestedBy"] != ann.user {
		t.Fatalf("request: %v", f)
	}
	again := env.do("POST", "/api/online/friends", ann.token, map[string]any{"username": "Bob"}, 200)["friend"].(map[string]any)
	if again["id"] != f["id"] || again["status"] != "pending" {
		t.Fatalf("asking twice: %v", again)
	}
	f = env.do("POST", "/api/online/friends", bob.token, map[string]any{"username": "ann"}, 200)["friend"].(map[string]any)
	if f["id"] != again["id"] || f["status"] != "accepted" {
		t.Fatalf("asking back: %v", f)
	}

	f = env.do("POST", "/api/online/friends", carol.token, map[string]any{"username": "ann"}, 200)["friend"].(map[string]any)
	cid := f["id"].(string)
	env.do("POST", "/api/online/friends/"+cid+"/accept", carol.token, nil, 400)
	env.do("POST", "/api/online/friends/"+cid+"/accept", bob.token, nil, 404)
	f = env.do("POST", "/api/online/friends/"+cid+"/accept", ann.token, nil, 200)["friend"].(map[string]any)
	if f["status"] != "accepted" {
		t.Fatalf("accepted: %v", f)
	}

	list := env.do("GET", "/api/collections/friends/records", ann.token, nil, 200)
	if num(list["totalItems"]) != 2 {
		t.Fatalf("ann's friends: %v", list)
	}
	list = env.do("GET", "/api/collections/friends/records", bob.token, nil, 200)
	if num(list["totalItems"]) != 1 {
		t.Fatalf("bob's friends: %v", list)
	}
	env.do("GET", "/api/collections/friends/records/"+cid, bob.token, nil, 404)
	env.do("DELETE", "/api/online/friends/"+cid, bob.token, nil, 404)
	env.do("DELETE", "/api/online/friends/"+cid, carol.token, nil, 200)
	list = env.do("GET", "/api/collections/friends/records", ann.token, nil, 200)
	if num(list["totalItems"]) != 1 {
		t.Fatalf("after removing: %v", list)
	}
}

func TestOnlineRatings(t *testing.T) {
	env := startOnline(t)
	ann, bob := env.person("ann"), env.person("bob")

	// Rated: fool's mate, black wins.
	game := env.startGame(ann, bob, 300000, 0, true)
	g := env.play(ann, bob, game, "f2f3", "e7e5", "g2g4", "d8h4")
	rc := g["ratingChange"].(map[string]any)
	if num(rc["white"]) >= 0 || num(rc["black"]) <= 0 || num(rc["whiteBefore"]) != 1500 || num(rc["blackBefore"]) != 1500 {
		t.Fatalf("rating change: %v", rc)
	}
	a, b := ratingsOf(env.playerRecord(ann.player))["blitz"], ratingsOf(env.playerRecord(bob.player))["blitz"]
	if a.R >= 1500 || b.R <= 1500 || a.N != 1 || b.N != 1 || a.RD >= 350 || b.RD >= 350 {
		t.Fatalf("ratings after: ann %+v bob %+v", a, b)
	}
	if rr := ratingsOf(env.playerRecord(ann.player))["rapid"]; rr.R != 1500 || rr.N != 0 {
		t.Fatalf("another speed changed: %+v", rr)
	}
	out := env.do("GET", "/api/online/me", bob.token, nil, 200)
	if r := out["player"].(map[string]any)["ratings"].(map[string]any)["blitz"].(map[string]any); num(r["n"]) != 1 {
		t.Fatalf("me after a rated game: %v", r)
	}

	// Unrated: nothing changes.
	game = env.startGame(ann, bob, 300000, 0, false)
	env.play(ann, bob, game, "e2e4")
	g = gameOf(env.do("POST", "/api/online/games/"+game+"/resign", bob.token, nil, 200))
	if g["ratingChange"] != nil {
		t.Fatalf("unrated rating change: %v", g["ratingChange"])
	}
	if a2 := ratingsOf(env.playerRecord(ann.player))["blitz"]; a2 != a {
		t.Fatalf("unrated game changed ann: %+v -> %+v", a, a2)
	}
}

func TestOnlineRulesAndLeaderboard(t *testing.T) {
	env := startOnline(t)
	ann, bob, carol := env.person("ann"), env.person("bob"), env.person("carol")
	game := env.startGame(ann, bob, 300000, 0, false)

	// Watching: anyone logged in can open a game, only its players list it.
	env.view(carol, game)
	code, _ := env.s.call("GET", "/api/collections/games/records/"+game, "", nil)
	expect(t, "viewing a game logged out", code, 404)
	if list := env.do("GET", "/api/collections/games/records", carol.token, nil, 200); num(list["totalItems"]) != 0 {
		t.Fatalf("carol lists others' games: %v", list)
	}
	if list := env.do("GET", "/api/collections/games/records", ann.token, nil, 200); num(list["totalItems"]) != 1 {
		t.Fatalf("ann's games: %v", list)
	}
	if list := env.do("GET", "/api/collections/players/records", carol.token, nil, 200); num(list["totalItems"]) != 3 {
		t.Fatalf("players: %v", list)
	}

	// Nobody writes through the records API.
	writes := []struct{ method, path string }{
		{"POST", "/api/collections/games/records"},
		{"PATCH", "/api/collections/games/records/" + game},
		{"DELETE", "/api/collections/games/records/" + game},
		{"POST", "/api/collections/players/records"},
		{"PATCH", "/api/collections/players/records/" + ann.player},
		{"DELETE", "/api/collections/players/records/" + ann.player},
		{"POST", "/api/collections/challenges/records"},
		{"POST", "/api/collections/friends/records"},
	}
	for _, w := range writes {
		code, _ := env.s.call(w.method, w.path, ann.token, map[string]any{
			"status": "finished", "result": "1-0", "user": ann.user, "username": "zzz", "uname": "zzz",
		})
		if code < 400 {
			t.Fatalf("%s %s through the records API: %d", w.method, w.path, code)
		}
	}
	if g := env.view(ann, game); g["status"] != "active" {
		t.Fatalf("game changed: %v", g)
	}

	// Leaderboard: settled ratings only, best first.
	for i, p := range []person{ann, bob} {
		rec := env.playerRecord(p.player)
		r := ratingsOf(rec)
		r["blitz"] = glicko{R: float64(1600 + 100*i), RD: 80, V: 0.06, N: 30}
		rec.Set("ratings", r)
		if err := env.app.Save(rec); err != nil {
			t.Fatal(err)
		}
	}
	list := env.do("GET", "/api/online/leaderboard?speed=blitz", carol.token, nil, 200)["players"].([]any)
	if len(list) != 2 || list[0].(map[string]any)["username"] != "bob" || list[1].(map[string]any)["username"] != "ann" {
		t.Fatalf("leaderboard: %v", list)
	}
	if list := env.do("GET", "/api/online/leaderboard?speed=rapid", carol.token, nil, 200)["players"].([]any); len(list) != 0 {
		t.Fatalf("rapid leaderboard: %v", list)
	}
	env.do("GET", "/api/online/leaderboard?speed=fast", carol.token, nil, 400)

	// Deleting an account deletes its player, games, challenges and friends.
	env.do("POST", "/api/online/friends", ann.token, map[string]any{"username": "carol"}, 200)
	env.do("POST", "/api/online/challenges", ann.token,
		map[string]any{"to": "carol", "initialMs": 60000, "incrementMs": 0}, 200)
	env.do("DELETE", "/api/collections/users/records/"+ann.user, ann.token, nil, 204)
	for _, c := range []string{"players", "games", "challenges", "friends"} {
		n, err := env.app.CountRecords(c, dbx.NewExp("1=1"))
		if err != nil {
			t.Fatal(err)
		}
		want := map[string]int64{"players": 2, "games": 0, "challenges": 0, "friends": 0}[c]
		if n != want {
			t.Fatalf("%s after deleting ann: %d, want %d", c, n, want)
		}
	}
}

// Two requests with the same move at the same moment: exactly one counts.
func TestOnlineMoveRace(t *testing.T) {
	env := startOnline(t)
	ann, bob := env.person("ann"), env.person("bob")
	game := env.startGame(ann, bob, 300000, 0, false)
	var wg sync.WaitGroup
	codes := make([]int, 8)
	for i := range codes {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			uci := []string{"e2e4", "d2d4"}[i%2]
			codes[i], _ = env.s.call("POST", "/api/online/games/"+game+"/move", ann.token,
				map[string]any{"uci": uci, "ply": 0})
		}(i)
	}
	wg.Wait()
	ok := 0
	for _, c := range codes {
		switch c {
		case 200:
			ok++
		case 409:
		default:
			t.Fatalf("race answers: %v", codes)
		}
	}
	g := env.view(ann, game)
	if ok != 1 || len(g["moves"].([]any)) != 1 {
		t.Fatalf("race: %d succeeded, moves %v (%v)", ok, g["moves"], codes)
	}
}

func TestGlicko(t *testing.T) {
	a, b := newGlicko(), newGlicko()
	w, l := a.update(b, 1), b.update(a, 0)
	if w.R <= 1500 || l.R >= 1500 || fmt.Sprintf("%.6f", w.R-1500) != fmt.Sprintf("%.6f", 1500-l.R) {
		t.Fatalf("even game: %+v %+v", w, l)
	}
	if w.RD >= 350 || w.N != 1 || w.V <= 0.05 || w.V >= 0.07 {
		t.Fatalf("after one game: %+v", w)
	}
	d := a.update(b, 0.5)
	if d.R != 1500 {
		t.Fatalf("draw between equals: %+v", d)
	}
	// Glickman's worked example (glicko2.pdf): 1500/200 against three
	// players, played one after another here, ends near 1464.
	p := glicko{R: 1500, RD: 200, V: 0.06}
	strong := glicko{R: 1400, RD: 30}
	if e := p.expected(strong); e < 0.63 || e > 0.65 {
		t.Fatalf("expected score: %v", e)
	}
	beatWeaker := p.update(glicko{R: 1400, RD: 30, V: 0.06}, 1)
	if beatWeaker.R <= 1500 || beatWeaker.R-1500 > 100 {
		t.Fatalf("beating a weaker player: %+v", beatWeaker)
	}
	if !(glicko{RD: 109}).settled() || (glicko{RD: 110}).settled() {
		t.Fatal("settled")
	}
}
