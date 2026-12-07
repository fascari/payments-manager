package cli

import (
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"net/http"
	"path/filepath"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"

	"github.com/fascari/payments-manager/internal/update"
)

func TestUpdateStatus_ShouldClassifyRelease(t *testing.T) {
	supported := releaseWith(t, releaseTag, "paymentsmanager-darwin-arm64", "install.sh")
	tests := []struct {
		name    string
		version string
		release update.Release
		want    updateStatus
	}{
		{
			name:    "should offer a newer supported release",
			version: "v2.6.3",
			release: supported,
			want:    updateAvailable,
		},
		{
			name:    "should offer a release to a development build",
			version: "dev",
			release: supported,
			want:    updateAvailable,
		},
		{
			name:    "should report the current version",
			version: "v3.0.0",
			release: supported,
			want:    updateCurrent,
		},
		{
			name:    "should report a version that cannot be compared",
			version: "v3.0.0-beta.1",
			release: releaseWith(t, "v3.1.0", "paymentsmanager-darwin-arm64", "install.sh"),
			want:    updateUnknown,
		},
		{
			name:    "should report a release without a plugin for this Mac",
			version: "v2.6.3",
			release: releaseWith(t, releaseTag, "install.sh"),
			want:    updateIncompatible,
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			r := Runner{cfg: Config{Version: tt.version}}

			require.Equal(t, tt.want, r.classify(tt.release, "arm64"))
		})
	}
}

func releaseWith(t *testing.T, tag string, assets ...string) update.Release {
	t.Helper()
	digest := "sha256:" + strings.Repeat("a", 64)
	list := make([]string, 0, len(assets))
	for _, name := range assets {
		list = append(list, fmt.Sprintf(`{"name":%q,"digest":%q}`, name, digest))
	}
	var release update.Release
	metadata := fmt.Sprintf(`{"tag_name":%q,"assets":[%s]}`, tag, strings.Join(list, ","))
	require.NoError(t, json.Unmarshal([]byte(metadata), &release))
	return release
}

func updateRunner(t *testing.T, version string, client *http.Client) Runner {
	t.Helper()
	cfg := config(t)
	cfg.Version = version
	return New(cfg, Dependencies{Updates: client})
}

func TestAppJSON_ShouldReportAvailableUpdate(t *testing.T) {
	runner := updateRunner(t, "v2.6.3", releaseClient(t, installerScript))

	got := runApp(t, runner, `{"version":1,"action":"update-check"}`)

	require.Equal(t, appResponse{
		Version: appVersion,
		Update: &appUpdate{
			Status: updateAvailable,
			Tag:    releaseTag,
		},
	}, got)
}

func TestAppJSON_ShouldReportFailedUpdateCheck(t *testing.T) {
	runner := updateRunner(t, "v2.6.3", offlineClient())

	got := runApp(t, runner, `{"version":1,"action":"update-check"}`)

	require.Equal(t, appResponse{
		Version: appVersion,
		Update: &appUpdate{
			Status: updateFailed,
		},
	}, got)
}

func TestAppJSON_ShouldStoreVerifiedInstaller(t *testing.T) {
	runner := updateRunner(t, "v2.6.3", releaseClient(t, installerScript))

	got := runApp(t, runner, `{"version":1,"action":"update-install"}`)

	path := filepath.Join(runner.cfg.ConfigDir, ".update", "install.sh")
	require.Equal(t, appResponse{
		Version: appVersion,
		Update: &appUpdate{
			Status: updateAvailable,
			Tag:    releaseTag,
		},
		Installer:       path,
		InstallerSHA256: fmt.Sprintf("%x", sha256.Sum256([]byte(installerScript))),
	}, got)
	require.Equal(t, installerScript, readState(t, path))
}

func TestAppJSON_ShouldRefuseInstallerWithWrongChecksum(t *testing.T) {
	runner := updateRunner(t, "v2.6.3", releaseClient(t, "#!/bin/bash\nexit 1\n"))

	got := runApp(t, runner, `{"version":1,"action":"update-install"}`)

	require.Equal(t, appResponse{
		Version: appVersion,
		Error:   appUpdateFailure,
	}, got)
	require.NoDirExists(t, filepath.Join(runner.cfg.ConfigDir, ".update"))
}

func TestAppJSON_ShouldNotInstallWhenAlreadyCurrent(t *testing.T) {
	runner := updateRunner(t, releaseTag, releaseClient(t, installerScript))

	got := runApp(t, runner, `{"version":1,"action":"update-install"}`)

	require.Equal(t, appResponse{
		Version: appVersion,
		Update: &appUpdate{
			Status: updateCurrent,
			Tag:    releaseTag,
		},
	}, got)
	require.NoDirExists(t, filepath.Join(runner.cfg.ConfigDir, ".update"))
}
