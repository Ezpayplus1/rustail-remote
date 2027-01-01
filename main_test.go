package main

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestRequestsNeedHostAndToken(t *testing.T) {
	host, token = "127.0.0.1:5000", "secret"
	for _, c := range []struct {
		host, token string
		want        int
	}{
		{"127.0.0.1:5000", "secret", http.StatusBadRequest}, // let in, then rejected for its options
		{"127.0.0.1:5000", "", http.StatusForbidden},
		{"127.0.0.1:5000", "wrong", http.StatusForbidden},
		{"evil.example:5000", "secret", http.StatusForbidden},
	} {
		r := httptest.NewRequest("POST", "/api/run", strings.NewReader(`{"action":"rm -rf"}`))
		r.Host = c.host
		r.Header.Set("X-Token", c.token)
		w := httptest.NewRecorder()
		handler().ServeHTTP(w, r)
		if w.Code != c.want {
			t.Errorf("%+v: got %d", c, w.Code)
		}
	}
}

func TestAddressCannotBeAnOption(t *testing.T) {
	for addr, want := range map[string]bool{
		"123456789": true, "100.64.0.2": true, "my-pc": true, "fd7a::1": true,
		"": false, "--password": false, "-x": false, "a b": false, "a;b": false, "a/b": false, "a\n": false,
	} {
		if addrRE.MatchString(addr) != want {
			t.Errorf("%q: want %v", addr, want)
		}
	}
}

func TestJobReadsResultAndHidesPassword(t *testing.T) {
	var j Job
	j.start()
	j.read(strings.NewReader("==> Setting up\n 10%\r 100%\n  ID:        123\n  Password:  abc\r\n[Error] No network\n"))
	j.finish(http.ErrAbortHandler)
	if j.Result["id"] != "123" || j.Result["password"] != "abc" || strings.Contains(strings.Join(j.Lines, ""), "abc") {
		t.Errorf("%+v %q", j.Result, j.Lines)
	}
	if j.Lines[1] != " 100%" || j.Error != "No network" {
		t.Errorf("%q %q", j.Lines, j.Error)
	}
}

func TestParseTailscale(t *testing.T) {
	self, peers := parseTailscale([]byte(`{"BackendState":"Running","Self":{"TailscaleIPs":["100.64.0.1"]},"Peer":{
		"a":{"HostName":"OLD","DNSName":"old-pc.x.ts.net.","OS":"linux","TailscaleIPs":["100.64.0.3"],"Online":false},
		"b":{"HostName":"GAME","DNSName":"game-pc.x.ts.net.","OS":"windows","TailscaleIPs":["100.64.0.2"],"Online":true},
		"c":{"HostName":"phone","OS":"iOS","TailscaleIPs":["100.64.0.4"],"Online":true}}}`))
	if self != "100.64.0.1" || len(peers) != 2 || peers[0].Name != "game-pc" || peers[0].Game != "100.64.0.2" || peers[1].Game != "" {
		t.Errorf("%s %+v", self, peers)
	}
	if self, peers := parseTailscale([]byte(`{"BackendState":"NeedsLogin"}`)); self != "" || peers == nil {
		t.Error("not logged in")
	}
}

// These values end up in a script that runs as admin.
func TestOptions(t *testing.T) {
	for o, want := range map[Options]bool{
		{"setup", "1", "1", "y"}: true, {"reinstall", "3", "2", "n"}: true, {"remove", "", "", ""}: true,
		{"", "1", "1", "y"}: false, {"setup", "", "", ""}: false, {"setup", "4", "1", "y"}: false,
		{"setup", "1; id", "1", "y"}: false, {"setup", "1", "3", "y"}: false, {"setup", "1", "1", "Y"}: false,
		{"remove", "1", "1", "y"}: false, {"ssh-on", "", "", "; id"}: false,
	} {
		if o.valid() != want {
			t.Errorf("%+v: want %v", o, want)
		}
	}
}

func TestParseSetup(t *testing.T) {
	open := "verification-method = 'use-permanent-password'\ndirect-server = 'Y'\n"
	for _, c := range []struct {
		note, conf   string
		hosting, vpn bool
	}{
		{"1 1\n", "", true, true}, {"2 2", open, true, false}, {"3 1", open, false, true}, // the note wins over old settings
		{"", open, true, true}, {"", open + "stop-service = 'Y'\n", false, true}, {"", "", false, false},
	} {
		if h, v := parseSetup(c.note, c.conf); h != c.hosting || v != c.vpn {
			t.Errorf("%+v: got %v %v", c, h, v)
		}
	}
}

func TestBrokenListIsNotReplaced(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("XDG_CONFIG_HOME", dir)
	t.Setenv("AppData", dir)
	pc := []Machine{{Name: "PC", Addr: "123 456 789"}}
	if err := saveMachines(pc); err != nil {
		t.Fatal(err)
	}
	if list, err := loadMachines(); err != nil || len(list) != 1 || list[0].Addr != "123456789" {
		t.Fatalf("%+v %v", list, err)
	}
	file := filepath.Join(dir, "rustail-remote", "machines.json")
	os.WriteFile(file, []byte("[{broken"), 0o600)
	if saveMachines(pc) == nil {
		t.Error("saved over a list that could not be read")
	}
	if data, _ := os.ReadFile(file); string(data) != "[{broken" {
		t.Errorf("file changed: %s", data)
	}
}
