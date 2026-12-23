package migrations

import (
	"testing"
	"time"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// Games from before the daily-games migration get startedAt and deadlineAt.
func TestBackfillGames(t *testing.T) {
	app := core.NewBaseApp(core.BaseAppConfig{DataDir: t.TempDir()})
	if err := app.Bootstrap(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = app.ResetBootstrapState() })
	if err := app.RunAllMigrations(); err != nil {
		t.Fatal(err)
	}
	users, err := app.FindCollectionByNameOrId("users")
	if err != nil {
		t.Fatal(err)
	}
	var pl [2]*core.Record
	for i, email := range []string{"a@example.test", "b@example.test"} {
		u := core.NewRecord(users)
		u.SetEmail(email)
		u.SetPassword("a good password")
		if err := app.Save(u); err != nil {
			t.Fatal(err)
		}
		players, _ := app.FindCollectionByNameOrId("players")
		p := core.NewRecord(players)
		p.Set("user", u.Id)
		p.Set("username", []string{"ann", "bob"}[i])
		p.Set("uname", []string{"ann", "bob"}[i])
		if err := app.Save(p); err != nil {
			t.Fatal(err)
		}
		pl[i] = p
	}
	games, _ := app.FindCollectionByNameOrId("games")
	add := func(status, moves string, turn, whiteMs, blackMs int64) string {
		g := core.NewRecord(games)
		g.Set("white", pl[0].Id)
		g.Set("black", pl[1].Id)
		g.Set("whiteUser", pl[0].GetString("user"))
		g.Set("blackUser", pl[1].GetString("user"))
		g.Set("status", status)
		g.Set("moves", moves)
		g.Set("turnStartedAt", turn)
		g.Set("whiteMs", whiteMs)
		g.Set("blackMs", blackMs)
		if err := app.Save(g); err != nil {
			t.Fatal(err)
		}
		return g.Id
	}
	ids := []string{
		add("active", `[]`, 1000, 60000, 60000),
		add("active", `["e2e4","e7e5"]`, 2000, 50000, 40000),
		add("active", `["e2e4","e7e5","g1f3"]`, 3000, 50000, 40000),
		add("finished", `["e2e4"]`, 4000, 60000, 60000),
	}
	created := map[string]int64{}
	for _, id := range ids {
		g, _ := app.FindRecordById("games", id)
		created[id] = g.GetDateTime("created").Time().UnixMilli()
	}
	// As before the migration: no startedAt or deadlineAt yet.
	if _, err := app.DB().NewQuery("UPDATE games SET startedAt = 0, deadlineAt = 0").Execute(); err != nil {
		t.Fatal(err)
	}
	if err := backfillGames(app); err != nil {
		t.Fatal(err)
	}
	want := []int64{1000 + 30000, 2000 + 50000, 3000 + 40000, 0}
	for i, id := range ids {
		g, _ := app.FindRecordById("games", id)
		if got := int64(g.GetInt("deadlineAt")); got != want[i] {
			t.Errorf("game %d deadlineAt %d, want %d", i, got, want[i])
		}
		started := int64(g.GetInt("startedAt"))
		if d := started - created[id]; d < -1 || d > 1 || started < time.Date(2020, 1, 1, 0, 0, 0, 0, time.UTC).UnixMilli() {
			t.Errorf("game %d startedAt %d, created %d", i, started, created[id])
		}
	}
	n, err := app.CountRecords("games", dbx.NewExp("speed = '' OR speed IS NULL"))
	if err != nil || n != 4 {
		t.Fatalf("speed left alone: %d %v", n, err)
	}
}
