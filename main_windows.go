package main

import (
	_ "embed"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
)

const (
	osName    = "windows"
	openLogin = false // the script opens it

	rustdeskConf = `config\RustDesk2.toml`
)

var (
	//go:embed install-windows.cmd
	script string

	modes     = []string{"1", "2", "3"}
	programs  = os.Getenv("ProgramFiles")
	tailscale = filepath.Join(programs, `Tailscale\tailscale.exe`)
	sunshine  = filepath.Join(programs, `Sunshine\sunshine.exe`)
	setupFile = filepath.Join(os.Getenv("ProgramData"), "rustail-remote.txt")
	exitCode  = make(chan string, 1)
)

func hideWindow(c *exec.Cmd) {
	c.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: 0x08000000} // CREATE_NO_WINDOW
}

func openURL(url string) { launch("rundll32", "url.dll,FileProtocolHandler", url) }
func rustdesk() string   { return filepath.Join(programs, `RustDesk\rustdesk.exe`) }
func moonlight() string  { return filepath.Join(programs, `Moonlight Game Streaming\Moonlight.exe`) }
func userName() string   { return os.Getenv("USERNAME") }

func rustdeskSettings() string { return filepath.Join(configDir(), "RustDesk") }

// runElevated starts a second copy of this program as admin (the UAC window), which sends its output back to us.
func runElevated(o Options) error {
	self, err := os.Executable()
	if err != nil {
		return err
	}
	select {
	case <-exitCode:
	default:
	}
	cmd := exec.Command("powershell", "-NoProfile", "-Command",
		"$ErrorActionPreference = 'Stop'; Start-Process -Verb RunAs -Wait -FilePath $env:RS_SELF -ArgumentList $env:RS_ARGS")
	cmd.Env = append(os.Environ(), "RS_SELF="+self,
		"RS_ARGS="+strings.Join([]string{"run", host, token, o.Action, "m" + o.Mode, "v" + o.VPN, "s" + o.SSH}, " "))
	hideWindow(cmd)
	done := make(chan error, 1)
	go func() { done <- cmd.Run() }()
	code := ""
	select {
	case code = <-exitCode: // do not wait for programs the script left running
	case err := <-done:
		if err != nil {
			return errors.New("Cancelled. Nothing was changed")
		}
		select {
		case code = <-exitCode:
		default:
		}
	}
	if code == "" {
		return errors.New("It did not start. Try again, and click Yes when Windows asks")
	}
	if code != "0" {
		return errors.New("It did not finish. See the details below")
	}
	if o.Action == "wipe" { // here and not in the admin copy, which may belong to another account
		return os.RemoveAll(rustdeskSettings())
	}
	return nil
}

const exitMark = "@@exit "

func childOutput(body io.Reader) {
	job.read(body)
	job.Lock()
	defer job.Unlock()
	if n := len(job.Lines) - 1; n >= 0 {
		if code, ok := strings.CutPrefix(job.Lines[n], exitMark); ok {
			job.Lines = job.Lines[:n]
			exitCode <- code
		}
	}
}

// runChild is the admin copy: host, token, action, mode, vpn, ssh.
func runChild(a []string) {
	if len(a) != 6 {
		os.Exit(2)
	}
	o := Options{a[2], a[3][1:], a[4][1:], a[5][1:]}
	if !o.valid() {
		os.Exit(2)
	}
	out, in := io.Pipe()
	req, err := http.NewRequest("POST", "http://"+a[0]+"/api/output", out)
	if err != nil {
		os.Exit(2)
	}
	req.Header.Set("X-Token", a[1])
	go func() {
		// The script travels in the environment, so no other program can swap a file before it runs as admin.
		cmd := exec.Command("powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command",
			"[Console]::OutputEncoding = [Text.Encoding]::UTF8; Invoke-Expression $env:RS_SCRIPT")
		cmd.Env = append(os.Environ(), "RS_SCRIPT="+script, "RS_ACTION="+o.Action, "RS_MODE="+o.Mode, "RS_VPN="+o.VPN, "RS_SSH="+o.SSH)
		cmd.Stdout, cmd.Stderr = in, in
		hideWindow(cmd)
		code := 0
		if err := cmd.Run(); err != nil {
			code = 1
			var exit *exec.ExitError
			if !errors.As(err, &exit) {
				fmt.Fprintf(in, "\n[Error] %v\n", err)
			}
		}
		fmt.Fprintf(in, "\n%s%d\n", exitMark, code)
		in.Close()
	}()
	if _, err := http.DefaultClient.Do(req); err != nil {
		os.Exit(1)
	}
}
