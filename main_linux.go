package main

import (
	"errors"
	"io"
	"os"
	"os/exec"
	"os/user"
	"path/filepath"
)

const (
	osName    = "linux"
	openLogin = true
	setupFile = "/etc/rustail-remote"

	rustdeskConf = "RustDesk2.toml"
	tailscale    = "tailscale"
	sunshine     = "" // the setup only installs Sunshine on Windows
	script       = "/usr/lib/rustail-remote/install.sh"
)

var modes = []string{"1", "3"}

func hideWindow(*exec.Cmd) {}
func openURL(url string)   { launch("xdg-open", url) }
func rustdesk() string     { return "/usr/bin/rustdesk" }

func moonlight() string {
	home, _ := os.UserHomeDir()
	// install.sh puts it in the home folder when it runs from a terminal
	if own := filepath.Join(home, ".local/bin/Moonlight.AppImage"); exists(own) {
		return own
	}
	return "/usr/local/bin/Moonlight.AppImage"
}

func rustdeskSettings() string { return filepath.Join(configDir(), "rustdesk") }

func userName() string {
	u, err := user.Current()
	if err != nil {
		return ""
	}
	return u.Username
}

// runElevated runs the root-owned script with pkexec, which shows the system's own password window.
func runElevated(o Options) error {
	args := []string{script, o.Action}
	if o.Mode != "" {
		args = append(args, o.Mode, o.VPN, o.SSH)
	}
	cmd := exec.Command("pkexec", args...)
	out, in := io.Pipe()
	cmd.Stdout, cmd.Stderr = in, in
	done := make(chan struct{})
	go func() { job.read(out); close(done) }()
	err := cmd.Run()
	in.Close()
	<-done
	var exit *exec.ExitError
	if errors.As(err, &exit) {
		if exit.ExitCode() == 126 {
			return errors.New("Cancelled. Nothing was changed")
		}
		return errors.New("It did not finish. See the details below")
	}
	return err
}

func childOutput(io.Reader) {}
func runChild([]string)     { os.Exit(2) }
