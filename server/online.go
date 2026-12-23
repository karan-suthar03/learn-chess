package main

// Live online chess between Learn Chess accounts. The server is the referee:
// it checks every move, runs the clocks and decides results. The app only
// sends what the player did. See docs/ONLINE.md ("Learn Chess server").

import (
	"database/sql"
	"errors"
	"math/rand/v2"
	"net/http"
	"regexp"
	"strings"
	"sync"
	"time"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/router"
)

const (
	tickEvery        = 500 * time.Millisecond
	firstMoveTimeout = 30 * time.Second
	claimAfter       = 30 * time.Second
	onlineFor        = 60 * time.Second // seen this recently = online
	seekTimeout      = 30 * time.Second
	matchedKeep      = 2 * time.Minute
	challengeLife    = 10 * time.Minute
	minInitialMs     = 60_000
	maxInitialMs     = 3_600_000
	maxIncrementMs   = 60_000
	maxChat          = 200
)

// speeds are the rating speeds: the four live ones and daily games.
var speeds = []string{"bullet", "blitz", "rapid", "classical", "correspondence"}

var chatKeys = map[string]bool{"hi": true, "gl": true, "gg": true, "thanks": true, "wp": true, "oops": true}

var usernameRe = regexp.MustCompile(`^[A-Za-z0-9_-]{3,20}$`)

// onlineConfig lets tests control time. Zero values mean the real clock and
// a real 500 ms ticker.
type onlineConfig struct {
	now        func() time.Time
	newTicker  func() (<-chan time.Time, func())
	randIntN   func(n int) int
	afterSweep func() // called after each background check (tests)
}

// Online holds the pairing pool and the background ticker.
type Online struct {
	app        core.App
	now        func() time.Time
	newTicker  func() (<-chan time.Time, func())
	randIntN   func(n int) int
	afterSweep func()

	mu      sync.Mutex
	pool    map[string]*seekEntry  // player id -> seek
	matched map[string]matchedGame // player id -> game found for them

	loopMu sync.Mutex
	stopCh chan struct{}
	doneCh chan struct{}
}

type seekEntry struct {
	player, user string
	initialMs    int64
	incrementMs  int64
	rated        bool
	rating       float64
	since        time.Time
	renewed      time.Time
}

type matchedGame struct {
	game string
	at   time.Time
}

// registerOnline adds the /api/online routes and the background ticker.
func registerOnline(app core.App, cfg onlineConfig) *Online {
	o := &Online{
		app:        app,
		now:        cfg.now,
		newTicker:  cfg.newTicker,
		randIntN:   cfg.randIntN,
		afterSweep: cfg.afterSweep,
		pool:       map[string]*seekEntry{},
		matched:    map[string]matchedGame{},
	}
	if o.now == nil {
		o.now = time.Now
	}
	if o.newTicker == nil {
		o.newTicker = func() (<-chan time.Time, func()) {
			t := time.NewTicker(tickEvery)
			return t.C, t.Stop
		}
	}
	if o.randIntN == nil {
		o.randIntN = rand.IntN
	}
	bindDeadline(app)
	app.OnServe().BindFunc(func(se *core.ServeEvent) error {
		o.routes(se.Router)
		o.start()
		return se.Next()
	})
	app.OnTerminate().BindFunc(func(e *core.TerminateEvent) error {
		o.stop()
		return e.Next()
	})
	return o
}

func (o *Online) routes(r *router.Router[*core.RequestEvent]) {
	g := r.Group("/api/online")
	g.Bind(apis.RequireAuth("users"))

	g.GET("/me", o.handleMe)
	g.POST("/profile", o.handleProfile)
	g.POST("/ping", o.handlePing)
	g.GET("/players", o.handlePlayers)
	g.GET("/leaderboard", o.handleLeaderboard)

	g.POST("/seek", o.handleSeek)
	g.GET("/seek", o.handleSeekStatus)
	g.DELETE("/seek", o.handleSeekCancel)

	g.GET("/games", o.handleGames)
	g.POST("/games/{id}/move", o.handleMove)
	g.POST("/games/{id}/resign", o.handleResign)
	g.POST("/games/{id}/draw", o.handleDraw)
	g.POST("/games/{id}/abort", o.handleAbort)
	g.POST("/games/{id}/claim", o.handleClaim)
	g.POST("/games/{id}/chat", o.handleChat)
	g.POST("/games/{id}/rematch", o.handleRematch)

	g.POST("/challenges", o.handleChallenge)
	g.POST("/challenges/{id}/accept", o.handleChallengeAccept)
	g.POST("/challenges/{id}/decline", o.handleChallengeDecline)
	g.POST("/challenges/{id}/cancel", o.handleChallengeCancel)

	g.POST("/friends", o.handleFriend)
	g.POST("/friends/{id}/accept", o.handleFriendAccept)
	g.DELETE("/friends/{id}", o.handleFriendRemove)
}

// ---------------------------------------------------------------------------
// Background ticker

func (o *Online) start() {
	o.loopMu.Lock()
	defer o.loopMu.Unlock()
	if o.stopCh != nil {
		return
	}
	tick, stopTicker := o.newTicker()
	o.stopCh = make(chan struct{})
	o.doneCh = make(chan struct{})
	go func(stop, done chan struct{}) {
		defer close(done)
		defer stopTicker()
		for {
			select {
			case <-stop:
				return
			case <-tick:
				o.sweep()
				if o.afterSweep != nil {
					o.afterSweep()
				}
			}
		}
	}(o.stopCh, o.doneCh)
}

func (o *Online) stop() {
	o.loopMu.Lock()
	defer o.loopMu.Unlock()
	if o.stopCh == nil {
		return
	}
	close(o.stopCh)
	<-o.doneCh
	o.stopCh, o.doneCh = nil, nil
}

// sweep flags clocks that ran out, aborts games whose first move never came,
// ends daily games whose deadline passed, expires old challenges and pairs
// waiting seeks. Only games whose deadlineAt has come are read.
func (o *Online) sweep() {
	now := o.now()
	games, err := o.app.FindRecordsByFilter("games", "status = 'active' && deadlineAt <= {:now}", "", 0, 0,
		dbx.Params{"now": ms(now)})
	if err != nil {
		o.app.Logger().Error("online: list active games", "error", err)
	}
	for _, g := range games {
		if gameDue(g, now) == "" {
			continue
		}
		err := o.app.RunInTransaction(func(tx core.App) error {
			g, err := tx.FindRecordById("games", g.Id)
			if err != nil {
				return err
			}
			return o.settleDue(tx, g, now)
		})
		if err != nil {
			o.app.Logger().Error("online: settle game", "game", g.Id, "error", err)
		}
	}

	open, err := o.app.FindRecordsByFilter("challenges",
		"status = 'open' && expiresAt <= {:now}", "", 0, 0, dbx.Params{"now": ms(now)})
	if err != nil {
		o.app.Logger().Error("online: list challenges", "error", err)
	}
	for _, c := range open {
		err := o.app.RunInTransaction(func(tx core.App) error {
			c, err := tx.FindRecordById("challenges", c.Id)
			if err != nil {
				return err
			}
			if c.GetString("status") != "open" || c.GetInt("expiresAt") > int(ms(now)) {
				return nil
			}
			c.Set("status", "expired")
			return tx.Save(c)
		})
		if err != nil {
			o.app.Logger().Error("online: expire challenge", "challenge", c.Id, "error", err)
		}
	}

	o.mu.Lock()
	o.matchLocked(now)
	for p, m := range o.matched {
		if now.Sub(m.at) > matchedKeep {
			delete(o.matched, p)
		}
	}
	o.mu.Unlock()
}

// ---------------------------------------------------------------------------
// Helpers

func ms(t time.Time) int64 { return t.UnixMilli() }

func (o *Online) ok(e *core.RequestEvent, data map[string]any) error {
	data["serverNow"] = ms(o.now())
	return e.JSON(http.StatusOK, data)
}

func errBad(msg string) error      { return router.NewBadRequestError(msg, nil) }
func errNotFound(msg string) error { return router.NewNotFoundError(msg, nil) }
func errForbidden(msg string) error {
	return router.NewForbiddenError(msg, nil)
}
func errConflict(msg string) error { return router.NewApiError(http.StatusConflict, msg, nil) }

var errNeedPlayer = errBad("Pick a username to play online first.")

// findPlayer returns the account's player, or nil when it has none yet.
func findPlayer(app core.App, userID string) (*core.Record, error) {
	p, err := app.FindFirstRecordByFilter("players", "user = {:u}", dbx.Params{"u": userID})
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	return p, err
}

func (o *Online) requirePlayer(app core.App, e *core.RequestEvent) (*core.Record, error) {
	p, err := findPlayer(app, e.Auth.Id)
	if err != nil {
		return nil, err
	}
	if p == nil {
		return nil, errNeedPlayer
	}
	return p, nil
}

func findPlayerByName(app core.App, name string) (*core.Record, error) {
	p, err := app.FindFirstRecordByFilter("players", "uname = {:u}",
		dbx.Params{"u": strings.ToLower(strings.TrimSpace(name))})
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	return p, err
}

func ratingsOf(p *core.Record) map[string]glicko {
	out := map[string]glicko{}
	_ = p.UnmarshalJSONField("ratings", &out)
	for _, s := range speeds {
		if _, ok := out[s]; !ok {
			out[s] = newGlicko()
		}
	}
	return out
}

func defaultRatings() map[string]glicko {
	out := map[string]glicko{}
	for _, s := range speeds {
		out[s] = newGlicko()
	}
	return out
}

func (o *Online) isOnline(p *core.Record) bool {
	seen := p.GetDateTime("seenAt")
	return !seen.IsZero() && o.now().Sub(seen.Time()) < onlineFor
}

// playerJSON is the Player shape the routes answer with.
func (o *Online) playerJSON(p *core.Record) map[string]any {
	seen := ""
	if dt := p.GetDateTime("seenAt"); !dt.IsZero() {
		seen = dt.String()
	}
	return map[string]any{
		"id":       p.Id,
		"username": p.GetString("username"),
		"ratings":  ratingsOf(p),
		"seenAt":   seen,
		"online":   o.isOnline(p),
	}
}

// withPlayers adds the two players under expand (white, black or a, b).
func withPlayers(app core.App, rec *core.Record, fields ...string) *core.Record {
	exp := map[string]any{}
	for _, f := range fields {
		if id := rec.GetString(f); id != "" {
			if p, err := app.FindRecordById("players", id); err == nil {
				exp[f] = p
			}
		}
	}
	rec.SetExpand(exp)
	return rec
}

// speedOf follows Lichess: initial + 40 × increment seconds.
func speedOf(initialMs, incrementMs int64) string {
	secs := (initialMs + 40*incrementMs) / 1000
	switch {
	case secs < 180:
		return "bullet"
	case secs < 480:
		return "blitz"
	case secs < 1500:
		return "rapid"
	default:
		return "classical"
	}
}

func checkTimeControl(initialMs, incrementMs int64) error {
	if initialMs < minInitialMs || initialMs > maxInitialMs || incrementMs < 0 || incrementMs > maxIncrementMs {
		return errBad("Pick a time between 1 and 60 minutes, plus 0 to 60 seconds a move.")
	}
	return nil
}

// ---------------------------------------------------------------------------
// Profile, presence, search

func (o *Online) handleMe(e *core.RequestEvent) error {
	p, err := findPlayer(o.app, e.Auth.Id)
	if err != nil {
		return err
	}
	var out any
	if p != nil {
		out = o.playerJSON(p)
	}
	return o.ok(e, map[string]any{"player": out})
}

func (o *Online) handleProfile(e *core.RequestEvent) error {
	var body struct {
		Username string `json:"username"`
	}
	if err := e.BindBody(&body); err != nil {
		return errBad("We couldn't read that request.")
	}
	name := strings.TrimSpace(body.Username)
	if !usernameRe.MatchString(name) {
		return errBad("A username has 3 to 20 letters, digits, _ or -.")
	}
	var out *core.Record
	err := o.app.RunInTransaction(func(tx core.App) error {
		p, err := findPlayer(tx, e.Auth.Id)
		if err != nil {
			return err
		}
		other, err := findPlayerByName(tx, name)
		if err != nil {
			return err
		}
		if other != nil && (p == nil || other.Id != p.Id) {
			return errBad("That username is taken. Try another one.")
		}
		if p == nil {
			col, err := tx.FindCachedCollectionByNameOrId("players")
			if err != nil {
				return err
			}
			p = core.NewRecord(col)
			p.Set("user", e.Auth.Id)
			p.Set("ratings", defaultRatings())
			p.Set("seenAt", o.now())
		}
		p.Set("username", name)
		p.Set("uname", strings.ToLower(name))
		if err := tx.Save(p); err != nil {
			return errBad("That username is taken. Try another one.")
		}
		out = p
		return nil
	})
	if err != nil {
		return err
	}
	return o.ok(e, map[string]any{"player": o.playerJSON(out)})
}

// touch marks the player as seen now. Call inside a transaction.
func (o *Online) touch(tx core.App, playerID string) error {
	p, err := tx.FindRecordById("players", playerID)
	if err != nil {
		return err
	}
	p.Set("seenAt", o.now())
	return tx.Save(p)
}

func (o *Online) handlePing(e *core.RequestEvent) error {
	err := o.app.RunInTransaction(func(tx core.App) error {
		p, err := findPlayer(tx, e.Auth.Id)
		if err != nil || p == nil {
			return err
		}
		return o.touch(tx, p.Id)
	})
	if err != nil {
		return err
	}
	return o.ok(e, map[string]any{})
}

func (o *Online) handlePlayers(e *core.RequestEvent) error {
	q := strings.ToLower(strings.TrimSpace(e.Request.URL.Query().Get("q")))
	list := []map[string]any{}
	if q != "" {
		var recs []*core.Record
		err := o.app.RecordQuery("players").
			AndWhere(dbx.Like("uname", q).Match(false, true)).
			OrderBy("uname ASC").
			Limit(20).
			All(&recs)
		if err != nil {
			return err
		}
		for _, p := range recs {
			list = append(list, o.playerJSON(p))
		}
	}
	return o.ok(e, map[string]any{"players": list})
}

func (o *Online) handleLeaderboard(e *core.RequestEvent) error {
	speed := e.Request.URL.Query().Get("speed")
	if speed == "" {
		speed = "blitz"
	}
	valid := false
	for _, s := range speeds {
		valid = valid || s == speed
	}
	if !valid {
		return errBad("Speed is one of bullet, blitz, rapid, classical or correspondence.")
	}
	var recs []*core.Record
	// speed is one of five fixed words, so it is safe in the JSON path.
	err := o.app.RecordQuery("players").
		AndWhere(dbx.NewExp("json_extract(players.ratings, '$."+speed+".rd') < {:rd}",
			dbx.Params{"rd": glickoSettledRD})).
		OrderBy("json_extract(players.ratings, '$." + speed + ".r') DESC").
		Limit(50).
		All(&recs)
	if err != nil {
		return err
	}
	list := []map[string]any{}
	for _, p := range recs {
		list = append(list, o.playerJSON(p))
	}
	return o.ok(e, map[string]any{"players": list})
}
