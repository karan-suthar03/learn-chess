// Command learn-chess-server is the account and sync server for Learn Chess.
//
// It is PocketBase (https://pocketbase.io) with this app's collection and
// rules built in: people sign up with an email and a password, and each
// account keeps one "progress" record that the app merges and saves.
//
//	learn-chess-server serve --http 127.0.0.1:8090 --dir /var/lib/learn-chess
package main

import (
	"log"
	"os"

	"github.com/pocketbase/pocketbase"
	"github.com/pocketbase/pocketbase/core"

	_ "github.com/karan-suthar03/learn-chess/server/migrations"
)

func main() {
	app := pocketbase.New()
	registerHooks(app)
	registerOnline(app, onlineConfig{})

	// PUBLIC_URL is the address people reach the server at; links in emails
	// (like a password reset) point there.
	if url := os.Getenv("PUBLIC_URL"); url != "" {
		app.OnBootstrap().BindFunc(func(e *core.BootstrapEvent) error {
			if err := e.Next(); err != nil {
				return err
			}
			if e.App.Settings().Meta.AppURL == url {
				return nil
			}
			e.App.Settings().Meta.AppURL = url
			return e.App.Save(e.App.Settings())
		})
	}
	if err := app.Start(); err != nil {
		log.Fatal(err)
	}
}
