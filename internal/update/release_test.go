package update

import (
	"crypto/sha256"
	"fmt"
	"io"
	"net/http"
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
	client := new(http.Client{
		Transport: releaseTransport(func(req *http.Request) (*http.Response, error) {
			var body string
			switch req.URL.String() {
			case latestURL:
				body = metadata
			case downloads + "v2.10.0/install.sh":
				body = installerBody
			default:
				return nil, fmt.Errorf("unexpected URL: %s", req.URL)
			}
			return new(http.Response{
				StatusCode: http.StatusOK,
				Body:       io.NopCloser(strings.NewReader(body)),
			}), nil
		}),
	})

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
	require.False(t, legacyRelease.Supports("arm64"))
}
