package main

import (
	"net/http"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/router"
)

// progressCollection holds one record per account with the app's saved data.
const progressCollection = "progress"

// errStale is returned when a save was based on an older copy of the record.
// The app then downloads the newer copy, merges again and retries.
var errStale = router.NewApiError(http.StatusConflict,
	"Your progress changed on another device. Merge and try again.", nil)

// registerHooks adds the server rules that PocketBase's API rules can't say.
func registerHooks(app core.App) {
	// Every save must say which version it replaces: rev has to be exactly
	// one more than the stored rev. The check runs inside the write
	// transaction, so two devices saving at once can't both win.
	app.OnRecordUpdate(progressCollection).BindFunc(func(e *core.RecordEvent) error {
		var stored int
		err := e.App.DB().
			Select("rev").
			From(progressCollection).
			Where(dbx.HashExp{"id": e.Record.Id}).
			Row(&stored)
		if err != nil {
			return err
		}
		if e.Record.GetInt("rev") != stored+1 {
			return errStale
		}
		return e.Next()
	})

	// A new record always starts at rev 1.
	app.OnRecordCreate(progressCollection).BindFunc(func(e *core.RecordEvent) error {
		if e.Record.GetInt("rev") != 1 {
			return errStale
		}
		return e.Next()
	})
}
