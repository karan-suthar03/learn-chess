package main

// Tests for daily (correspondence) games, deadlines and the games list.

import (
	"fmt"
	"testing"
	"time"
)

const day = 24 * time.Hour

// daily has white challenge black to a daily game (white plays white) and
// black accept.
func (env *testEnv) daily(white, black person, days int, rated bool) string {
	env.t.Helper()
	out := env.do("POST", "/api/online/challenges", white.token, map[string]any{
		"to": black.name, "daysPerMove": days, "rated": rated, "color": "white",
	}, 200)
	id := out["challenge"].(map[string]any)["id"].(string)
	g := gameOf(env.do("POST", "/api/online/challenges/"+id+"/accept", black.token, nil, 200))
	if g["whiteUser"] != white.user || g["status"] != "active" || num(g["daysPerMove"]) != days {
		env.t.Fatalf("new daily game: %v", g)
	}
	return g["id"].(string)
}

func (env *testEnv) nowMs() int { return int(env.clock.Now().UnixMilli()) }

func (env *testEnv) challengeRecord(p person, id string) map[string]any {
	env.t.Helper()
	return env.do("GET", "/api/collections/challenges/records/"+id, p.token, nil, 200)
}

func TestOnlineDailyChallenges(t *testing.T) {
	env := startOnline(t)
	ann, bob := env.person("ann"), env.person("bob")

	for _, d := range []int{4, -1, 30, 21} {
		env.do("POST", "/api/online/challenges", ann.token,
			map[string]any{"to": "bob", "daysPerMove": d}, 400)
	}
	// With daysPerMove the clock fields are ignored, even ones a live game
	// would refuse.
	c := env.do("POST", "/api/online/challenges", ann.token, map[string]any{
		"to": "bob", "daysPerMove": 3, "initialMs": 5, "incrementMs": 999999, "rated": true,
	}, 200)["challenge"].(map[string]any)
	id := c["id"].(string)
	if num(c["daysPerMove"]) != 3 || num(c["initialMs"]) != 0 || num(c["incrementMs"]) != 0 ||
		c["rated"] != true || num(c["expiresAt"]) != env.nowMs()+int(7*day/time.Millisecond) {
		t.Fatalf("daily challenge: %v", c)
	}
	// Live challenges carry 0.
	live := env.do("POST", "/api/online/challenges", ann.token, map[string]any{
		"to": "bob", "initialMs": 300000, "incrementMs": 0, "daysPerMove": 0,
	}, 200)["challenge"].(map[string]any)
	if num(live["daysPerMove"]) != 0 || num(live["initialMs"]) != 300000 {
		t.Fatalf("live challenge: %v", live)
	}

	// A daily challenge stays open for 7 days, not 10 minutes.
	env.clock.Advance(11 * time.Minute)
	env.tick()
	if c = env.challengeRecord(bob, id); c["status"] != "open" {
		t.Fatalf("daily challenge expired after 11 minutes: %v", c)
	}
	if c = env.challengeRecord(bob, live["id"].(string)); c["status"] != "expired" {
		t.Fatalf("live challenge still open after 11 minutes: %v", c)
	}
	env.clock.Advance(7*day - 11*time.Minute - time.Millisecond)
	env.tick()
	if c = env.challengeRecord(bob, id); c["status"] != "open" {
		t.Fatalf("daily challenge expired early: %v", c)
	}
	env.clock.Advance(time.Millisecond)
	code, out := env.s.call("POST", "/api/online/challenges/"+id+"/accept", bob.token, nil)
	expect(t, "accepting after 7 days", code, 400)
	if out["message"] != "This challenge has expired." {
		t.Fatalf("message: %v", out["message"])
	}
	env.tick()
	if c = env.challengeRecord(bob, id); c["status"] != "expired" {
		t.Fatalf("daily challenge after 7 days: %v", c)
	}

	// Accepting starts a daily game.
	c = env.do("POST", "/api/online/challenges", ann.token, map[string]any{
		"to": "bob", "daysPerMove": 14, "rated": true, "color": "white",
	}, 200)["challenge"].(map[string]any)
	env.clock.Advance(3 * day)
	g := gameOf(env.do("POST", "/api/online/challenges/"+c["id"].(string)+"/accept", bob.token, nil, 200))
	if g["speed"] != "correspondence" || num(g["daysPerMove"]) != 14 || num(g["initialMs"]) != 0 ||
		num(g["incrementMs"]) != 0 || num(g["whiteMs"]) != 0 || num(g["blackMs"]) != 0 ||
		g["rated"] != true || num(g["startedAt"]) != env.nowMs() ||
		num(g["deadlineAt"]) != env.nowMs()+int(14*day/time.Millisecond) {
		t.Fatalf("daily game: %v", g)
	}
	if g["expand"].(map[string]any)["white"].(map[string]any)["username"] != "ann" {
		t.Fatalf("daily game expand: %v", g["expand"])
	}

	// Quick pairing is live only, and a daily game doesn't stop a live seek.
	env.do("POST", "/api/online/seek", ann.token,
		map[string]any{"initialMs": 180000, "incrementMs": 0, "daysPerMove": 3}, 400)
	out = env.do("POST", "/api/online/seek", ann.token, map[string]any{"initialMs": 180000, "incrementMs": 0}, 200)
	if out["status"] != "waiting" {
		t.Fatalf("seek during a daily game: %v", out)
	}
	env.do("DELETE", "/api/online/seek", ann.token, nil, 200)
}

func TestOnlineDailyMovesAndDeadline(t *testing.T) {
	env := startOnline(t)
	ann, bob := env.person("ann"), env.person("bob")
	game := env.daily(ann, bob, 3, true)
	days3 := int(3 * day / time.Millisecond)

	// No 30 s first-move limit.
	env.clock.Advance(time.Minute)
	env.tick()
	if g := env.view(ann, game); g["status"] != "active" {
		t.Fatalf("daily game aborted after a minute: %v", g)
	}

	// No clocks: each move gives the other side 3 days.
	env.clock.Advance(2 * day)
	g := env.move(ann, game, "e2e4", 0, 200)
	if num(g["whiteMs"]) != 0 || num(g["turnStartedAt"]) != env.nowMs() || num(g["deadlineAt"]) != env.nowMs()+days3 {
		t.Fatalf("after 1.e4: %v", g)
	}
	env.clock.Advance(3*day - time.Millisecond)
	env.tick()
	g = env.move(bob, game, "e7e5", 1, 200)
	if num(g["blackMs"]) != 0 || num(g["deadlineAt"]) != env.nowMs()+days3 {
		t.Fatalf("after 1...e5: %v", g)
	}
	env.clock.Advance(2 * day)
	g = env.move(ann, game, "g1f3", 2, 200)
	if num(g["whiteMs"]) != 0 || num(g["deadlineAt"]) != env.nowMs()+days3 {
		t.Fatalf("after 2.Nf3: %v", g)
	}
	env.clock.Advance(day)
	g = env.move(bob, game, "b8c6", 3, 200)
	if g["status"] != "active" || num(g["deadlineAt"]) != env.nowMs()+days3 {
		t.Fatalf("after 2...Nc6: %v", g)
	}
	// The stored record carries the deadline too (realtime sends it).
	if v := env.view(bob, game); num(v["deadlineAt"]) != env.nowMs()+days3 {
		t.Fatalf("stored deadline: %v", v["deadlineAt"])
	}

	// Claim doesn't apply; chat and draw offers work.
	code, out := env.s.call("POST", "/api/online/games/"+game+"/claim", bob.token, nil)
	expect(t, "claim in a daily game", code, 400)
	if out["message"] != "Daily games have nothing to claim: the game ends by itself when the time to move runs out." {
		t.Fatalf("claim message: %v", out["message"])
	}
	env.do("POST", "/api/online/games/"+game+"/chat", ann.token, map[string]any{"key": "gl"}, 200)
	draw := "/api/online/games/" + game + "/draw"
	if g = gameOf(env.do("POST", draw, bob.token, map[string]any{"accept": true}, 200)); g["drawOffer"] != "black" {
		t.Fatalf("draw offer: %v", g)
	}
	if g = gameOf(env.do("POST", draw, ann.token, map[string]any{"accept": false}, 200)); g["drawOffer"] != "" {
		t.Fatalf("draw declined: %v", g)
	}
	env.do("POST", "/api/online/games/"+game+"/abort", ann.token, nil, 400) // both have moved

	// White's 3 days run out: black wins on time.
	env.clock.Advance(3*day - time.Millisecond)
	env.tick()
	if g = env.view(ann, game); g["status"] != "active" {
		t.Fatalf("ended early: %v", g)
	}
	env.clock.Advance(time.Millisecond)
	env.tick()
	g = env.view(ann, game)
	wantGame(t, g, "finished", "0-1", "timeout")
	if num(g["deadlineAt"]) != 0 || num(g["whiteMs"]) != 0 || g["ratingChange"] == nil {
		t.Fatalf("after the deadline: %v", g)
	}

	// Rated at the correspondence speed only.
	a, b := ratingsOf(env.playerRecord(ann.player)), ratingsOf(env.playerRecord(bob.player))
	if a["correspondence"].N != 1 || a["correspondence"].R >= 1500 || b["correspondence"].R <= 1500 ||
		a["blitz"].N != 0 || a["classical"].N != 0 {
		t.Fatalf("ratings: ann %+v bob %+v", a, b)
	}
	me := env.do("GET", "/api/online/me", ann.token, nil, 200)["player"].(map[string]any)
	if r := me["ratings"].(map[string]any)["correspondence"].(map[string]any); num(r["n"]) != 1 {
		t.Fatalf("me: %v", me)
	}
	list := env.do("GET", "/api/online/leaderboard?speed=correspondence", ann.token, nil, 200)["players"].([]any)
	if len(list) != 0 {
		t.Fatalf("unsettled correspondence leaderboard: %v", list)
	}
	rec := env.playerRecord(bob.player)
	r := ratingsOf(rec)
	r["correspondence"] = glicko{R: 1700, RD: 60, V: 0.06, N: 40}
	rec.Set("ratings", r)
	if err := env.app.Save(rec); err != nil {
		t.Fatal(err)
	}
	list = env.do("GET", "/api/online/leaderboard?speed=correspondence", ann.token, nil, 200)["players"].([]any)
	if len(list) != 1 || list[0].(map[string]any)["username"] != "bob" {
		t.Fatalf("correspondence leaderboard: %v", list)
	}

	// A rematch keeps the days a move.
	c := env.do("POST", "/api/online/games/"+game+"/rematch", ann.token, nil, 200)["challenge"].(map[string]any)
	if num(c["daysPerMove"]) != 3 || num(c["initialMs"]) != 0 || c["color"] != "black" ||
		num(c["expiresAt"]) != env.nowMs()+int(7*day/time.Millisecond) {
		t.Fatalf("daily rematch challenge: %v", c)
	}
	env.clock.Advance(time.Hour) // a daily rematch is still open after an hour
	rg := gameOf(env.do("POST", "/api/online/games/"+game+"/rematch", bob.token, nil, 200))
	if rg["whiteUser"] != bob.user || num(rg["daysPerMove"]) != 3 || rg["speed"] != "correspondence" {
		t.Fatalf("daily rematch game: %v", rg)
	}

	// A move after the deadline doesn't count: the game ends on time.
	rematch := rg["id"].(string)
	env.play(bob, ann, rematch, "e2e4", "e7e5")
	env.clock.Advance(3 * day)
	g = env.move(bob, rematch, "g1f3", 2, 200)
	wantGame(t, g, "finished", "0-1", "timeout")
	if len(g["moves"].([]any)) != 2 {
		t.Fatalf("late move counted: %v", g["moves"])
	}
}

func TestOnlineDailyFirstMoves(t *testing.T) {
	env := startOnline(t)
	ann, bob := env.person("ann"), env.person("bob")

	// White has the days a move for its first move, from the start.
	game := env.daily(ann, bob, 1, true)
	env.clock.Advance(day - time.Millisecond)
	env.tick()
	if g := env.view(ann, game); g["status"] != "active" {
		t.Fatalf("aborted early: %v", g)
	}
	env.clock.Advance(time.Millisecond)
	env.tick()
	g := env.view(ann, game)
	wantGame(t, g, "aborted", "", "aborted")
	if g["ratingChange"] != nil || num(g["deadlineAt"]) != 0 {
		t.Fatalf("aborted daily game: %v", g)
	}

	// Black, from white's first move.
	game = env.daily(ann, bob, 2, true)
	env.clock.Advance(day)
	env.move(ann, game, "d2d4", 0, 200)
	env.clock.Advance(2*day - time.Millisecond)
	env.tick()
	if g := env.view(ann, game); g["status"] != "active" {
		t.Fatalf("aborted early: %v", g)
	}
	env.clock.Advance(time.Millisecond)
	env.tick()
	wantGame(t, env.view(ann, game), "aborted", "", "aborted")
	if r := ratingsOf(env.playerRecord(ann.player))["correspondence"]; r.N != 0 || r.R != 1500 {
		t.Fatalf("aborted daily games rated: %+v", r)
	}

	// Either player can abort until both have moved.
	game = env.daily(ann, bob, 7, false)
	env.move(ann, game, "e2e4", 0, 200)
	g = gameOf(env.do("POST", "/api/online/games/"+game+"/abort", bob.token, nil, 200))
	wantGame(t, g, "aborted", "", "aborted")

	// Resign works as in live games.
	game = env.daily(ann, bob, 5, false)
	g = gameOf(env.do("POST", "/api/online/games/"+game+"/resign", ann.token, nil, 200))
	wantGame(t, g, "finished", "0-1", "resign")
}

func TestOnlineLiveDeadline(t *testing.T) {
	env := startOnline(t)
	ann, bob := env.person("ann"), env.person("bob")
	start := env.nowMs()
	game := env.startGame(ann, bob, 60000, 2000, false)

	g := env.view(ann, game)
	if num(g["startedAt"]) != start || num(g["daysPerMove"]) != 0 || num(g["deadlineAt"]) != start+30000 {
		t.Fatalf("new live game: %v", g)
	}
	env.clock.Advance(10 * time.Second)
	if g = env.move(ann, game, "e2e4", 0, 200); num(g["deadlineAt"]) != env.nowMs()+30000 {
		t.Fatalf("black's first-move deadline: %v", g["deadlineAt"])
	}
	env.clock.Advance(5 * time.Second)
	if g = env.move(bob, game, "e7e5", 1, 200); num(g["deadlineAt"]) != env.nowMs()+60000 {
		t.Fatalf("white's clock deadline: %v", g["deadlineAt"])
	}
	env.clock.Advance(5 * time.Second)
	g = env.move(ann, game, "g1f3", 2, 200)
	if num(g["whiteMs"]) != 57000 || num(g["deadlineAt"]) != env.nowMs()+60000 {
		t.Fatalf("black's clock deadline: %v", g)
	}
	env.clock.Advance(7 * time.Second)
	g = env.move(bob, game, "b8c6", 3, 200)
	if num(g["blackMs"]) != 55000 || num(g["deadlineAt"]) != env.nowMs()+57000 {
		t.Fatalf("white's deadline after 2...Nc6: %v", g)
	}
	if v := env.view(bob, game); v["deadlineAt"] != g["deadlineAt"] {
		t.Fatalf("stored deadline %v, answer %v", v["deadlineAt"], g["deadlineAt"])
	}
	g = gameOf(env.do("POST", "/api/online/games/"+game+"/resign", bob.token, nil, 200))
	if num(g["deadlineAt"]) != 0 {
		t.Fatalf("deadline after the game: %v", g["deadlineAt"])
	}
}

func TestOnlineGamesList(t *testing.T) {
	env := startOnline(t)
	ann, bob, carol := env.person("ann"), env.person("bob"), env.person("carol")
	path := func(q string) string { return "/api/online/games" + q }
	ids := func(out map[string]any) []string {
		var list []string
		for _, g := range out["games"].([]any) {
			list = append(list, g.(map[string]any)["id"].(string))
		}
		return list
	}

	env.do("GET", path(""), "", nil, 401)
	token, _ := env.account("nobody@example.test")
	env.do("GET", path(""), token, nil, 400)
	env.do("GET", path("?status=playing"), ann.token, nil, 400)
	env.do("GET", path("?before=soon"), ann.token, nil, 400)
	env.do("GET", path("?before=-5"), ann.token, nil, 400)
	if out := env.do("GET", path("?status=active"), ann.token, nil, 200); len(out["games"].([]any)) != 0 {
		t.Fatalf("games before any: %v", out)
	}

	// g1: ann is white and has moved (bob's turn). g2: bob is white and has
	// moved (ann's turn). g3: a finished live game. g4: not ann's.
	g1 := env.daily(ann, bob, 3, false)
	env.move(ann, g1, "e2e4", 0, 200)
	env.clock.Advance(time.Second)
	g2 := env.daily(bob, ann, 3, false)
	env.move(bob, g2, "d2d4", 0, 200)
	env.clock.Advance(time.Second)
	g3 := env.startGame(ann, carol, 300000, 0, false)
	env.do("POST", "/api/online/games/"+g3+"/resign", carol.token, nil, 200)
	env.clock.Advance(time.Second)
	env.startGame(bob, carol, 300000, 0, false)

	out := env.do("GET", path("?status=active"), ann.token, nil, 200)
	if got := fmt.Sprint(ids(out)); got != fmt.Sprint([]string{g2, g1}) {
		t.Fatalf("ann's active games: %v", got)
	}
	list := out["games"].([]any)
	first, second := list[0].(map[string]any), list[1].(map[string]any)
	if first["myTurn"] != true || second["myTurn"] != false {
		t.Fatalf("myTurn: %v %v", first["myTurn"], second["myTurn"])
	}
	exp := first["expand"].(map[string]any)
	if exp["white"].(map[string]any)["username"] != "bob" || exp["black"].(map[string]any)["username"] != "ann" ||
		num(first["deadlineAt"]) == 0 || first["speed"] != "correspondence" {
		t.Fatalf("list item: %v", first)
	}
	out = env.do("GET", path("?status=active"), bob.token, nil, 200)
	if got := ids(out); len(got) != 3 {
		t.Fatalf("bob's active games: %v", got)
	}
	for _, g := range out["games"].([]any) {
		g := g.(map[string]any)
		if want := g["id"] != g2; g["myTurn"] != want {
			t.Fatalf("bob's myTurn on %v: %v", g["id"], g["myTurn"])
		}
	}
	out = env.do("GET", path("?status=finished"), ann.token, nil, 200)
	if got := fmt.Sprint(ids(out)); got != fmt.Sprint([]string{g3}) {
		t.Fatalf("ann's finished games: %v", got)
	}
	if g := out["games"].([]any)[0].(map[string]any); g["myTurn"] != false || g["result"] != "1-0" {
		t.Fatalf("finished item: %v", g)
	}
	if got := fmt.Sprint(ids(env.do("GET", path(""), ann.token, nil, 200))); got != fmt.Sprint([]string{g3, g2, g1}) {
		t.Fatalf("all of ann's games: %v", got)
	}

	// Pages of 30, newest first; before = startedAt of the last one.
	for i := 0; i < 32; i++ {
		env.clock.Advance(time.Second)
		g := env.startGame(carol, ann, 60000, 0, false)
		env.do("POST", "/api/online/games/"+g+"/abort", ann.token, nil, 200)
	}
	out = env.do("GET", path("?status=finished"), ann.token, nil, 200)
	page1 := out["games"].([]any)
	if len(page1) != 30 {
		t.Fatalf("first page: %d games", len(page1))
	}
	last := num(page1[29].(map[string]any)["startedAt"])
	page2 := env.do("GET", path(fmt.Sprintf("?status=finished&before=%d", last)), ann.token, nil, 200)["games"].([]any)
	if len(page2) != 3 || page2[2].(map[string]any)["id"] != g3 {
		t.Fatalf("second page: %v", page2)
	}
	seen := map[any]bool{}
	prev := 1 << 62
	for _, g := range append(page1, page2...) {
		g := g.(map[string]any)
		if seen[g["id"]] || num(g["startedAt"]) >= prev {
			t.Fatalf("pages out of order at %v", g["id"])
		}
		seen[g["id"]], prev = true, num(g["startedAt"])
		if g["status"] != "finished" && g["status"] != "aborted" {
			t.Fatalf("active game in the finished list: %v", g)
		}
	}
	if got := len(env.do("GET", path("?status=finished"), carol.token, nil, 200)["games"].([]any)); got != 30 {
		t.Fatalf("carol's first page: %d", got)
	}
}
