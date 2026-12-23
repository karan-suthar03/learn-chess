package main

// End-to-end tests: build the real server, start it on a free port with an
// empty data folder and talk to it over HTTP like the app does.

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
	"time"
)

type server struct {
	t   *testing.T
	url string
}

func startServer(t *testing.T) *server {
	t.Helper()
	dir := t.TempDir()
	bin := filepath.Join(dir, "learn-chess-server")
	build := exec.Command("go", "build", "-o", bin, ".")
	build.Stderr = os.Stderr
	if err := build.Run(); err != nil {
		t.Fatalf("build: %v", err)
	}
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	addr := l.Addr().String()
	l.Close()
	cmd := exec.Command(bin, "serve", "--http", addr, "--dir", filepath.Join(dir, "data"))
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = cmd.Process.Kill(); _ = cmd.Wait() })
	s := &server{t: t, url: "http://" + addr}
	for i := 0; i < 100; i++ {
		if res, err := http.Get(s.url + "/api/health"); err == nil {
			res.Body.Close()
			if res.StatusCode == 200 {
				return s
			}
		}
		time.Sleep(100 * time.Millisecond)
	}
	t.Fatal("server did not start")
	return nil
}

// call sends a JSON request and decodes the JSON answer.
func (s *server) call(method, path, token string, body any) (int, map[string]any) {
	s.t.Helper()
	var r *bytes.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		r = bytes.NewReader(b)
	} else {
		r = bytes.NewReader(nil)
	}
	req, _ := http.NewRequest(method, s.url+path, r)
	req.Header.Set("Content-Type", "application/json")
	if token != "" {
		req.Header.Set("Authorization", token)
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		s.t.Fatal(err)
	}
	defer res.Body.Close()
	out := map[string]any{}
	_ = json.NewDecoder(res.Body).Decode(&out)
	return res.StatusCode, out
}

// signUp makes an account and logs in. Logins are rate limited (2 per 3 s),
// so it waits a little before each one.
func (s *server) signUp(email string) (token, id string) {
	s.t.Helper()
	pass := "a good password"
	code, out := s.call("POST", "/api/collections/users/records", "",
		map[string]any{"email": email, "password": pass, "passwordConfirm": pass})
	if code != 200 {
		s.t.Fatalf("sign up %s: %d %v", email, code, out)
	}
	time.Sleep(1600 * time.Millisecond)
	code, out = s.call("POST", "/api/collections/users/auth-with-password", "",
		map[string]any{"identity": email, "password": pass})
	if code != 200 {
		s.t.Fatalf("log in %s: %d %v", email, code, out)
	}
	return out["token"].(string), out["record"].(map[string]any)["id"].(string)
}

func expect(t *testing.T, what string, got, want int) {
	t.Helper()
	if got != want {
		t.Fatalf("%s: got status %d, want %d", what, got, want)
	}
}

func TestAccountsAndProgress(t *testing.T) {
	s := startServer(t)

	code, out := s.call("POST", "/api/collections/users/records", "",
		map[string]any{"email": "short@example.test", "password": "1234567", "passwordConfirm": "1234567"})
	expect(t, "password under 8 characters", code, 400)
	_ = out

	ann, annID := s.signUp("ann@example.test")
	bob, bobID := s.signUp("bob@example.test")

	// Ann's first save.
	code, out = s.call("POST", "/api/collections/progress/records", ann,
		map[string]any{"user": annID, "rev": 1, "data": map[string]any{"lessons": 3}})
	expect(t, "first save", code, 200)
	rec := out["id"].(string)

	code, _ = s.call("POST", "/api/collections/progress/records", ann,
		map[string]any{"user": annID, "rev": 1, "data": map[string]any{}})
	expect(t, "a second record for the same account", code, 400)

	code, _ = s.call("POST", "/api/collections/progress/records", "",
		map[string]any{"user": annID, "rev": 1, "data": map[string]any{}})
	expect(t, "saving while logged out", code, 400)

	code, _ = s.call("POST", "/api/collections/progress/records", bob,
		map[string]any{"user": annID, "rev": 1, "data": map[string]any{}})
	expect(t, "saving into someone else's account", code, 400)

	// Versions: rev must be exactly one more than the stored rev.
	code, _ = s.call("PATCH", "/api/collections/progress/records/"+rec, ann,
		map[string]any{"rev": 1, "data": map[string]any{"lessons": 4}})
	expect(t, "save based on the current copy but rev not raised", code, 409)
	code, _ = s.call("PATCH", "/api/collections/progress/records/"+rec, ann,
		map[string]any{"rev": 3, "data": map[string]any{"lessons": 4}})
	expect(t, "save that skips a version", code, 409)
	code, out = s.call("PATCH", "/api/collections/progress/records/"+rec, ann,
		map[string]any{"rev": 2, "data": map[string]any{"lessons": 4}})
	expect(t, "save based on the current copy", code, 200)
	if out["rev"].(float64) != 2 {
		t.Fatalf("rev after save: %v", out["rev"])
	}
	code, _ = s.call("PATCH", "/api/collections/progress/records/"+rec, ann,
		map[string]any{"rev": 2, "data": map[string]any{"lessons": 1}})
	expect(t, "a stale save from a second device", code, 409)
	code, _ = s.call("PATCH", "/api/collections/progress/records/"+rec, ann,
		map[string]any{"rev": 3, "user": bobID})
	expect(t, "giving the record to another account", code, 404)

	// Other accounts can't see or change it.
	code, out = s.call("GET", "/api/collections/progress/records", bob, nil)
	expect(t, "Bob lists records", code, 200)
	if n := out["totalItems"].(float64); n != 0 {
		t.Fatalf("Bob sees %v records", n)
	}
	code, _ = s.call("GET", "/api/collections/progress/records/"+rec, bob, nil)
	expect(t, "Bob opens Ann's record", code, 404)
	code, _ = s.call("PATCH", "/api/collections/progress/records/"+rec, bob,
		map[string]any{"rev": 3, "data": map[string]any{}})
	expect(t, "Bob changes Ann's record", code, 404)
	code, _ = s.call("GET", "/api/collections/progress/records", "", nil)
	expect(t, "listing while logged out", code, 200)

	code, out = s.call("GET",
		fmt.Sprintf("/api/collections/progress/records?filter=%s", "user%3D%27"+annID+"%27"), ann, nil)
	expect(t, "Ann lists her record", code, 200)
	items := out["items"].([]any)
	if len(items) != 1 || items[0].(map[string]any)["data"].(map[string]any)["lessons"].(float64) != 4 {
		t.Fatalf("Ann's record: %v", out)
	}

	// Deleting the account deletes its progress.
	code, _ = s.call("DELETE", "/api/collections/users/records/"+annID, bob, nil)
	expect(t, "Bob deletes Ann's account", code, 404)
	code, _ = s.call("DELETE", "/api/collections/users/records/"+annID, ann, nil)
	expect(t, "Ann deletes her account", code, 204)
	code, out = s.call("GET", "/api/collections/progress/records", bob, nil)
	expect(t, "list after delete", code, 200)
	_ = out
	time.Sleep(1600 * time.Millisecond)
	code, _ = s.call("POST", "/api/collections/users/auth-with-password", "",
		map[string]any{"identity": "ann@example.test", "password": "a good password"})
	expect(t, "logging in to a deleted account", code, 400)
}
