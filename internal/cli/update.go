package cli

import (
	"context"
	"errors"
	"net/http"
	"os/exec"
	"strings"
	"time"

	"github.com/fascari/payments-manager/internal/update"
)

const (
	devVersion = "dev"

	updateTimeout = 20 * time.Second
	maxRedirects  = 10
	sysctlPath    = "/usr/sbin/sysctl"

	updateAvailable    updateStatus = "available"
	updateCurrent      updateStatus = "current"
	updateUnknown      updateStatus = "unknown"
	updateIncompatible updateStatus = "incompatible"
	updateFailed       updateStatus = "failed"
)

type updateStatus string

// A development build counts as older than any release.
func (r Runner) classify(release update.Release, arch string) updateStatus {
	if r.cfg.Version != devVersion && !update.ValidVersion(r.cfg.Version) {
		return updateUnknown
	}
	if !release.NewerThan(r.cfg.Version) {
		return updateCurrent
	}
	if !release.Supports(arch) {
		return updateIncompatible
	}
	return updateAvailable
}

func updateClient() *http.Client {
	return new(http.Client{Timeout: updateTimeout, CheckRedirect: updateRedirect})
}

func updateArch(ctx context.Context) string {
	out, _ := exec.CommandContext(ctx, sysctlPath, "-n", "hw.optional.arm64").Output()
	if strings.TrimSpace(string(out)) == "1" {
		return "arm64"
	}
	return "amd64"
}

func updateRedirect(req *http.Request, via []*http.Request) error {
	if len(via) >= maxRedirects || req.URL.Scheme != "https" || !trustedHost(req.URL.Hostname()) {
		return errors.New("unexpected GitHub redirect")
	}
	return nil
}

func trustedHost(host string) bool {
	return host == "github.com" || host == "api.github.com" || strings.HasSuffix(host, ".githubusercontent.com")
}
