package update

import (
	"crypto/sha256"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
)

type releaseTransport func(*http.Request) (*http.Response, error)

func TestRepositoryURLs_ShouldUsePaymentsManager(t *testing.T) {
	require.Equal(
		t,
		"https://api.github.com/repos/fascari/payments-manager/releases/latest",
		latestURL,
	)
	require.Equal(
		t,
		"https://github.com/fascari/payments-manager/releases/download/",
		downloads,
	)
}

func (f releaseTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	return f(req)
}

func TestLatest_ShouldVerifyInstallerForCompatibleRelease(t *testing.T) {
	const script = "#!/bin/bash\nexit 0\n"
	digest := fmt.Sprintf("sha256:%x", sha256.Sum256([]byte(script)))
	metadata := fmt.Sprintf(`{"tag_name":"v2.10.0","assets":[{"name":"install.sh","digest":%q},{"name":"paymentsmanager-darwin-arm64","digest":%q}]}`, digest, digest)
	installerBody := script
	client := releaseClient(&metadata, &installerBody)

	release, err := Latest(t.Context(), client)
	require.NoError(t, err)
	require.True(t, release.NewerThan("v2.9.0"))
	require.True(t, release.NewerThan("dev"))
	require.False(t, release.NewerThan(""))
	require.False(t, release.NewerThan("v3.0.0-beta.1"))
	require.False(t, release.NewerThan("invalid"))
	require.False(t, release.NewerThan("v2.10.0"))
	require.False(t, release.NewerThan("v3.0.0"))
	require.True(t, release.Supports("arm64"))
	require.False(t, release.Supports("amd64"))

	verified, err := release.installer(t.Context(), client)
	require.NoError(t, err)
	require.Equal(t, script, string(verified))

	installerBody += "# changed"
	_, err = release.installer(t.Context(), client)
	require.ErrorContains(t, err, "checksum mismatch")

	metadata = strings.Replace(metadata, "paymentsmanager-darwin-arm64", "usdbrl-darwin-arm64", 1)
	legacyRelease, err := Latest(t.Context(), client)
	require.NoError(t, err)
	require.True(t, legacyRelease.Supports("arm64"))
}

func TestPrepareInstaller_ShouldStoreVerifiedScript(t *testing.T) {
	const script = "#!/bin/bash\nexit 0\n"
	release, client := verifiedRelease(t, script, script)
	dir := filepath.Join(t.TempDir(), ".update")

	prepared, err := release.PrepareInstaller(t.Context(), client, dir)

	require.NoError(t, err)
	require.Equal(t, Prepared{
		Path:   filepath.Join(dir, installerName),
		SHA256: fmt.Sprintf("%x", sha256.Sum256([]byte(script))),
	}, prepared)
	stored, err := os.ReadFile(prepared.Path)
	require.NoError(t, err)
	require.Equal(t, script, string(stored))
	info, err := os.Stat(prepared.Path)
	require.NoError(t, err)
	require.Equal(t, os.FileMode(0o600), info.Mode().Perm())
}

func TestPrepareInstaller_ShouldStoreNothingWhenChecksumDiffers(t *testing.T) {
	release, client := verifiedRelease(t, "#!/bin/bash\nexit 0\n", "#!/bin/bash\nexit 1\n")
	dir := filepath.Join(t.TempDir(), ".update")

	_, err := release.PrepareInstaller(t.Context(), client, dir)

	require.ErrorContains(t, err, "checksum mismatch")
	require.NoFileExists(t, filepath.Join(dir, installerName))
}

func TestPrepareInstaller_ShouldRemoveAnOlderInstallerWhenVerificationFails(t *testing.T) {
	release, client := verifiedRelease(t, "#!/bin/bash\nexit 0\n", "#!/bin/bash\nexit 1\n")
	dir := filepath.Join(t.TempDir(), ".update")
	require.NoError(t, os.MkdirAll(dir, 0o700))
	older := filepath.Join(dir, installerName)
	require.NoError(t, os.WriteFile(older, []byte("#!/bin/bash\nexit 2\n"), 0o600))

	_, err := release.PrepareInstaller(t.Context(), client, dir)

	require.Error(t, err)
	require.NoFileExists(t, older)
}

func verifiedRelease(t *testing.T, signed, served string) (Release, *http.Client) {
	t.Helper()
	digest := fmt.Sprintf("sha256:%x", sha256.Sum256([]byte(signed)))
	metadata := fmt.Sprintf(`{"tag_name":"v2.10.0","assets":[{"name":"install.sh","digest":%q},{"name":"paymentsmanager-darwin-arm64","digest":%q}]}`, digest, digest)
	client := releaseClient(&metadata, &served)
	release, err := Latest(t.Context(), client)
	require.NoError(t, err)
	return release, client
}

func releaseClient(metadata, installer *string) *http.Client {
	return new(http.Client{
		Transport: releaseTransport(func(req *http.Request) (*http.Response, error) {
			var body string
			switch req.URL.String() {
			case latestURL:
				body = *metadata
			case downloads + "v2.10.0/install.sh":
				body = *installer
			default:
				return nil, fmt.Errorf("unexpected URL: %s", req.URL)
			}
			return new(http.Response{
				StatusCode: http.StatusOK,
				Body:       io.NopCloser(strings.NewReader(body)),
			}), nil
		}),
	})
}
