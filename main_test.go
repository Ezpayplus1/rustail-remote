package main

import (
	"net/http"
	"net/http/httptest"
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
	j.start(Options{Action: "setup"})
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
