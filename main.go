// Rustail Remote: a small local web page for setting up this computer and opening the others.
// It listens on 127.0.0.1 only, runs as the normal user, and asks for admin rights per action.
package main

import (
	"bufio"
	"context"
	"crypto/rand"
	"crypto/subtle"
	_ "embed"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"math/big"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

//go:embed index.html
var page []byte

var (
	token   string
	host    string // 127.0.0.1:port
	pageURL string
	viewers atomic.Int32
	job     Job

	// An address goes to RustDesk and Moonlight as an argument, so it must never start with "-".
	addrRE   = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9.:-]{0,252}$`)
	resultRE = regexp.MustCompile(`^\s+(Address|ID|Password):\s+(\S+)\s*$`)
	loginRE  = regexp.MustCompile(`https://login\.tailscale\.com/a/\S+`)
	actions  = []string{"setup", "reinstall", "remove", "wipe", "ssh-on", "ssh-off"}
)

type Machine struct {
	Name string `json:"name"`
	Addr string `json:"addr"`           // RustDesk ID or address
	Game string `json:"game,omitempty"` // Moonlight address, if it streams games
}

type Peer struct {
	Machine
	Online bool `json:"online"`
}

type Status struct {
	Host      string    `json:"host"`
	User      string    `json:"user"`
	OS        string    `json:"os"`
	Installed bool      `json:"installed"`
	Hosting   bool      `json:"hosting"` // set up to accept connections
	VPN       bool      `json:"vpn"`
	ID        string    `json:"id"`
	SSH       bool      `json:"ssh"`
	Sunshine  bool      `json:"sunshine"`
	Game      string    `json:"game"`      // address to enter in Moonlight for this gaming PC
	Tailscale string    `json:"tailscale"` // this computer's Tailscale address, empty when not connected
	Machines  []Machine `json:"machines"`
	Problem   string    `json:"problem"` // why the saved computers cannot be read
	Peers     []Peer    `json:"peers"`
}

// Options are the setup choices, in the same values the install scripts use.
type Options struct {
	Action string `json:"action"`
	Mode   string `json:"mode"`
	VPN    string `json:"vpn"`
	SSH    string `json:"ssh"`
}

func (o Options) valid() bool {
	if !slices.Contains(actions, o.Action) {
		return false
	}
	if o.Action != "setup" && o.Action != "reinstall" {
		return o.Mode == "" && o.VPN == "" && o.SSH == ""
	}
	return slices.Contains(modes, o.Mode) && (o.VPN == "1" || o.VPN == "2") && (o.SSH == "y" || o.SSH == "n")
}

// Job is the one install action that can run at a time, with its output.
type Job struct {
	sync.Mutex
	Seq      int               `json:"seq"`
	Running  bool              `json:"running"`
	Error    string            `json:"error"`
	Login    string            `json:"login"` // Tailscale login link to open
	Result   map[string]string `json:"result"`
	Lines    []string          `json:"lines"`
	revision int
}

func (j *Job) start() bool {
	j.Lock()
	defer j.Unlock()
	if j.Running {
		return false
	}
	j.Seq, j.revision = j.Seq+1, j.revision+1
	j.Running, j.Error, j.Login = true, "", ""
	j.Result, j.Lines = map[string]string{}, []string{}
	return true
}

// read collects output until EOF. It keeps the password out of the log.
func (j *Job) read(r io.Reader) {
	in := bufio.NewReader(r)
	for {
		line, err := in.ReadString('\n')
		line = strings.TrimRight(line, "\r\n")
		line = line[strings.LastIndex(line, "\r")+1:] // progress bars redraw one line
		if line != "" {
			j.add(line)
		}
		if err != nil {
			return
		}
	}
}

func (j *Job) add(line string) {
	j.Lock()
	defer j.Unlock()
	j.revision++
	if m := resultRE.FindStringSubmatch(line); m != nil {
		j.Result[strings.ToLower(m[1])] = m[2]
		return
	}
	if url := loginRE.FindString(line); url != "" && j.Login == "" {
		j.Login = url
		if openLogin {
			go openURL(url)
		}
	}
	j.Lines = append(j.Lines, line)
}

func (j *Job) finish(err error) {
	j.Lock()
	defer j.Unlock()
	j.revision++
	j.Running, j.Login = false, ""
	if err != nil {
		j.Error = err.Error()
		for _, l := range j.Lines { // the scripts explain what went wrong
			if msg, ok := strings.CutPrefix(l, "[Error] "); ok {
				j.Error = msg
			}
		}
	}
}

func output(name string, args ...string) string {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, name, args...)
	hideWindow(cmd)
	cmd.WaitDelay = time.Second
	out, _ := cmd.Output()
	return strings.TrimSpace(string(out))
}

func exists(path string) bool { _, err := os.Stat(path); return path != "" && err == nil }

func listening(addr string, timeout time.Duration) bool {
	c, err := net.DialTimeout("tcp", addr, timeout)
	if err == nil {
		c.Close()
	}
	return err == nil
}

// parseTailscale reads `tailscale status --json`: this computer's address and the other computers.
func parseTailscale(data []byte) (string, []Peer) {
	type node struct {
		HostName, DNSName, OS string
		TailscaleIPs          []string
		Online                bool
	}
	var s struct {
		BackendState string
		Self         *node
		Peer         map[string]node
	}
	peers := []Peer{}
	if json.Unmarshal(data, &s) != nil || s.BackendState != "Running" || s.Self == nil || len(s.Self.TailscaleIPs) == 0 {
		return "", peers
	}
	for _, n := range s.Peer {
		// phones cannot be controlled, and Mullvad exit nodes are not the user's computers
		if len(n.TailscaleIPs) == 0 || !slices.Contains([]string{"windows", "macOS", "linux"}, n.OS) || strings.Contains(n.DNSName, ".mullvad.ts.net") {
			continue
		}
		name, _, _ := strings.Cut(n.DNSName, ".")
		if name == "" {
			name = n.HostName
		}
		p := Peer{Machine{Name: name, Addr: n.TailscaleIPs[0]}, n.Online}
		if n.OS == "windows" {
			p.Game = p.Addr
		}
		peers = append(peers, p)
	}
	slices.SortFunc(peers, func(a, b Peer) int {
		if a.Online != b.Online {
			if a.Online {
				return -1
			}
			return 1
		}
		return strings.Compare(a.Name, b.Name)
	})
	return s.Self.TailscaleIPs[0], peers
}

// parseSetup tells if this computer accepts connections, and if it does so over Tailscale. It prefers the
// scripts' own note. Computers set up before that existed only have RustDesk's settings.
func parseSetup(note, conf string) (hosting, vpn bool) {
	if f := strings.Fields(note); len(f) == 2 {
		return f[0] != "3", f[1] == "1"
	}
	return strings.Contains(conf, "verification-method = 'use-permanent-password'") && !strings.Contains(conf, "stop-service = 'Y'"),
		strings.Contains(conf, "direct-server = 'Y'")
}

// lanAddress is the address this computer uses towards the internet. Dialing UDP sends nothing.
func lanAddress() string {
	c, err := net.Dial("udp", "192.0.2.1:9")
	if err != nil {
		return ""
	}
	defer c.Close()
	return c.LocalAddr().(*net.UDPAddr).IP.String()
}

func status() Status {
	s := Status{OS: osName, User: userName(), Peers: []Peer{}}
	var err error
	if s.Machines, err = loadMachines(); err != nil {
		s.Problem = err.Error()
	}
	s.Host, _ = os.Hostname()
	s.Installed = exists(rustdesk())
	s.Sunshine = exists(sunshine)
	s.SSH = listening("127.0.0.1:22", time.Second)
	var wg sync.WaitGroup
	wg.Add(1)
	go func() {
		defer wg.Done()
		s.Tailscale, s.Peers = parseTailscale([]byte(output(tailscale, "status", "--json")))
	}()
	if s.Installed {
		if id := output(rustdesk(), "--get-id"); regexp.MustCompile(`^\d+$`).MatchString(id) {
			s.ID = id
		}
		note, _ := os.ReadFile(setupFile)
		conf, _ := os.ReadFile(filepath.Join(rustdeskSettings(), rustdeskConf))
		s.Hosting, s.VPN = parseSetup(string(note), string(conf))
	}
	wg.Wait()
	if s.Hosting && s.Sunshine {
		if s.Game = s.Tailscale; !s.VPN {
			s.Game = lanAddress()
		}
	}
	for i := range s.Peers { // offer games only where Sunshine answers
		if p := &s.Peers[i]; p.Game != "" {
			wg.Add(1)
			go func() {
				defer wg.Done()
				if !p.Online || !listening(net.JoinHostPort(p.Game, "47989"), 1500*time.Millisecond) {
					p.Game = ""
				}
			}()
		}
	}
	wg.Wait()
	return s
}

func configDir() string {
	dir, err := os.UserConfigDir()
	if err != nil {
		log.Fatal(err)
	}
	return dir
}

func machinesFile() string { return filepath.Join(configDir(), "rustail-remote", "machines.json") }

func loadMachines() ([]Machine, error) {
	list := []Machine{}
	data, err := os.ReadFile(machinesFile())
	if errors.Is(err, os.ErrNotExist) {
		return list, nil
	}
	if err == nil {
		err = json.Unmarshal(data, &list)
	}
	if err != nil {
		return []Machine{}, fmt.Errorf("Your saved computers cannot be read. Fix or delete %s (%v)", machinesFile(), err)
	}
	return list, nil
}

func saveMachines(list []Machine) error {
	if _, err := loadMachines(); err != nil { // never replace a list we could not show
		return err
	}
	for i := range list {
		m := &list[i]
		m.Name, m.Addr, m.Game = strings.TrimSpace(m.Name), strings.ReplaceAll(m.Addr, " ", ""), strings.TrimSpace(m.Game)
		if m.Name == "" || len(m.Name) > 100 {
			return errors.New("Enter a name")
		}
		if !addrRE.MatchString(m.Addr) {
			return errors.New("That ID or address does not look right")
		}
		if m.Game != "" && !addrRE.MatchString(m.Game) {
			return errors.New("That game address does not look right")
		}
	}
	data, _ := json.MarshalIndent(list, "", "  ")
	file := machinesFile()
	if err := os.MkdirAll(filepath.Dir(file), 0o700); err != nil {
		return err
	}
	if err := os.WriteFile(file+".new", data, 0o600); err != nil { // a crash must not lose the list
		return err
	}
	return os.Rename(file+".new", file)
}

// launch starts another program and leaves it running. It reports one that fails right away.
func launch(name string, args ...string) error {
	cmd := exec.Command(name, args...)
	if err := cmd.Start(); err != nil {
		return err
	}
	failed := make(chan error, 1)
	go func() { failed <- cmd.Wait() }()
	select {
	case err := <-failed:
		if err != nil {
			return fmt.Errorf("%s could not open (%v)", filepath.Base(name), err)
		}
	case <-time.After(1500 * time.Millisecond):
	}
	return nil
}

func open(kind, addr string) (map[string]string, error) {
	if !addrRE.MatchString(addr) {
		return nil, errors.New("That address does not look right")
	}
	if kind == "connect" {
		if !exists(rustdesk()) {
			return nil, errors.New("RustDesk is not installed here yet. Set up this computer first")
		}
		return nil, launch(rustdesk(), "--connect", addr)
	}
	if !exists(moonlight()) {
		return nil, errors.New("Moonlight is not installed here yet. Set up this computer to control others first")
	}
	switch kind {
	case "play":
		return nil, launch(moonlight(), "stream", addr, "Desktop")
	case "pair":
		n, _ := rand.Int(rand.Reader, big.NewInt(10000))
		pin := fmt.Sprintf("%04d", n)
		if err := launch(moonlight(), "pair", addr, "--pin", pin); err != nil {
			return nil, err
		}
		url := "https://" + addr + ":47990/pin"
		go openURL(url)
		return map[string]string{"pin": pin, "url": url}, nil
	}
	return nil, errors.New("unknown action")
}

func reply(w http.ResponseWriter, v any, err error) {
	w.Header().Set("Content-Type", "application/json")
	if err != nil {
		w.WriteHeader(http.StatusBadRequest)
		v = map[string]string{"error": err.Error()}
	}
	json.NewEncoder(w).Encode(v)
}

func events(w http.ResponseWriter, r *http.Request) {
	viewers.Add(1)
	defer viewers.Add(-1)
	w.Header().Set("Content-Type", "text/event-stream")
	for last := -1; r.Context().Err() == nil; time.Sleep(300 * time.Millisecond) {
		job.Lock()
		changed, data := job.revision != last, []byte(nil)
		if changed {
			last = job.revision
			data, _ = json.Marshal(&job)
		}
		job.Unlock()
		if changed {
			fmt.Fprintf(w, "data: %s\n\n", data)
			w.(http.Flusher).Flush()
		}
	}
}

func handler() http.Handler {
	api := http.NewServeMux()
	api.HandleFunc("GET /api/status", func(w http.ResponseWriter, r *http.Request) { reply(w, status(), nil) })
	api.HandleFunc("GET /api/events", events)
	api.HandleFunc("POST /api/run", func(w http.ResponseWriter, r *http.Request) {
		var o Options
		if json.NewDecoder(r.Body).Decode(&o) != nil || !o.valid() {
			reply(w, nil, errors.New("Those options do not work on this computer"))
		} else if !job.start() {
			reply(w, nil, errors.New("Something is already running"))
		} else {
			go func() {
				job.finish(runElevated(o))
				if viewers.Load() == 0 { // the page was closed: bring it back, or the new password is lost
					openPage()
				}
			}()
			reply(w, "ok", nil)
		}
	})
	api.HandleFunc("POST /api/output", func(w http.ResponseWriter, r *http.Request) { childOutput(r.Body) })
	api.HandleFunc("POST /api/machines", func(w http.ResponseWriter, r *http.Request) {
		var list []Machine
		err := json.NewDecoder(r.Body).Decode(&list)
		if err == nil {
			err = saveMachines(list)
		}
		reply(w, "ok", err)
	})
	api.HandleFunc("POST /api/open", func(w http.ResponseWriter, r *http.Request) {
		var q struct{ Kind, Addr string }
		err := json.NewDecoder(r.Body).Decode(&q)
		var out map[string]string
		if err == nil {
			out, err = open(q.Kind, q.Addr)
		}
		reply(w, out, err)
	})

	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Other websites can reach 127.0.0.1 too: the Host check stops DNS rebinding, the token stops the rest.
		if r.Host != host {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		if r.URL.Path == "/" {
			w.Header().Set("Content-Security-Policy", "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'")
			w.Header().Set("Referrer-Policy", "no-referrer")
			w.Header().Set("Content-Type", "text/html; charset=utf-8")
			w.Write(page)
			return
		}
		got := r.Header.Get("X-Token")
		if r.URL.Path == "/api/events" { // EventSource cannot send headers
			got = r.URL.Query().Get("t")
		}
		if subtle.ConstantTimeCompare([]byte(got), []byte(token)) != 1 {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		api.ServeHTTP(w, r)
	})
}

func openPage() {
	if os.Getenv("RUSTAIL_NO_BROWSER") != "" {
		fmt.Println(pageURL)
	} else {
		openURL(pageURL)
	}
}

func main() {
	if len(os.Args) > 1 && os.Args[1] == "run" {
		runChild(os.Args[2:])
		return
	}
	secret := make([]byte, 16)
	rand.Read(secret)
	token = hex.EncodeToString(secret)
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		log.Fatal(err)
	}
	host = l.Addr().String()
	go func() { log.Fatal(http.Serve(l, handler())) }()
	pageURL = "http://" + host + "/#" + token
	openPage()

	// Quit once the page has been closed for two minutes. A browser can be slow to open it.
	for idle := 0; idle < 120; time.Sleep(time.Second) {
		idle++
		job.Lock()
		busy := job.Running
		job.Unlock()
		if busy || viewers.Load() > 0 {
			idle = 0
		}
	}
}
