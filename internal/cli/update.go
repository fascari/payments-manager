package cli

import (
	"cmp"
	"context"
	"errors"
	"fmt"
	"net/http"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"github.com/fascari/payments-manager/internal/locale"
	"github.com/fascari/payments-manager/internal/update"
	"github.com/fascari/payments-manager/pkg/filelock"
	"github.com/fascari/payments-manager/pkg/macosdialog"
)

const updateTitle = "USD/BRL"

func (r Runner) showAbout(ctx context.Context) {
	s := locale.For(r.language())
	check := s.Text("check_updates")
	version := cmp.Or(r.cfg.DisplayVersion, r.cfg.Version)
	selected, err := macosdialog.Show(ctx, macosdialog.Dialog{
		Title:   updateTitle,
		Message: fmt.Sprintf(s.Text("about_version"), version),
		Buttons: []string{s.Text("about_close"), check},
	})
	if err == nil && selected == check {
		r.checkUpdates(ctx)
	}
}

func (r Runner) checkUpdates(ctx context.Context) {
	s := locale.For(r.language())
	lock, err := filelock.Lock(filepath.Join(r.cfg.ConfigDir, ".update.lock"))
	if err != nil {
		showUpdateMessage(ctx, s.Text("update_check_failed"))
		return
	}
	defer func() {
		_ = lock.Close()
	}()
	client := new(http.Client{Timeout: 20 * time.Second, CheckRedirect: updateRedirect})
	release, err := update.Latest(ctx, client)
	if err != nil {
		showUpdateMessage(ctx, s.Text("update_check_failed"))
		return
	}
	message := r.confirmUpdate(ctx, s, release)
	if message != "" {
		showUpdateMessage(ctx, message)
		return
	}
	accept := s.Text("update_accept")
	prompt := s.Text("update_available")
	if r.cfg.Version == "dev" {
		prompt = s.Text("update_available_dev")
	}
	selected, err := macosdialog.Show(ctx, macosdialog.Dialog{
		Title:   updateTitle,
		Message: fmt.Sprintf(prompt, release.Tag),
		Buttons: []string{s.Text("update_cancel"), accept},
	})
	if err != nil || selected != accept {
		return
	}
	if err := release.Install(ctx, client); err != nil {
		showUpdateMessage(ctx, s.Text("update_install_failed"))
		return
	}
	showUpdateMessage(ctx, fmt.Sprintf(s.Text("update_installed"), release.Tag))
}

func (r Runner) confirmUpdate(ctx context.Context, s locale.Language, release update.Release) string {
	if r.cfg.Version != "dev" && !update.ValidVersion(r.cfg.Version) {
		return s.Text("update_unknown")
	}
	if !release.NewerThan(r.cfg.Version) {
		return s.Text("update_current")
	}
	if !release.Supports(updateArch(ctx)) {
		return fmt.Sprintf(s.Text("update_incompatible"), release.Tag)
	}
	return ""
}

func updateArch(ctx context.Context) string {
	out, _ := exec.CommandContext(ctx, "/usr/sbin/sysctl", "-n", "hw.optional.arm64").Output()
	if strings.TrimSpace(string(out)) == "1" {
		return "arm64"
	}
	return "amd64"
}

func showUpdateMessage(ctx context.Context, message string) {
	_, _ = macosdialog.Show(ctx, macosdialog.Dialog{Title: updateTitle, Message: message})
}

func updateRedirect(req *http.Request, via []*http.Request) error {
	host := req.URL.Hostname()
	trusted := host == "github.com" || host == "api.github.com" || strings.HasSuffix(host, ".githubusercontent.com")
	if len(via) >= 10 || req.URL.Scheme != "https" || !trusted {
		return errors.New("unexpected GitHub redirect")
	}
	return nil
}
