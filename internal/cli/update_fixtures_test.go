package cli

import (
	"crypto/sha256"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"testing"
)

const (
	latestReleaseURL = "https://api.github.com/repos/fascari/payments-manager/releases/latest"
	installerURL     = "https://github.com/fascari/payments-manager/releases/download/v3.0.0/install.sh"
	installerScript  = "#!/bin/bash\nexit 0\n"
	releaseTag       = "v3.0.0"
)

type roundTripper func(*http.Request) (*http.Response, error)

func (f roundTripper) RoundTrip(req *http.Request) (*http.Response, error) {
	return f(req)
}

func releaseClient(t *testing.T, served string) *http.Client {
	t.Helper()
	digest := fmt.Sprintf("sha256:%x", sha256.Sum256([]byte(installerScript)))
	metadata := fmt.Sprintf(
		`{"tag_name":"v3.0.0","assets":[{"name":"install.sh","digest":%q},`+
			`{"name":"paymentsmanager-darwin-arm64","digest":%q},{"name":"paymentsmanager-darwin-amd64","digest":%q}]}`,
		digest, digest, digest,
	)
	return new(http.Client{
		Transport: roundTripper(func(req *http.Request) (*http.Response, error) {
			switch req.URL.String() {
			case latestReleaseURL:
				return response(metadata), nil
			case installerURL:
				return response(served), nil
			default:
				t.Errorf("unexpected request: %s", req.URL)
				return nil, errors.New("unexpected request")
			}
		}),
	})
}

func offlineClient() *http.Client {
	return new(http.Client{
		Transport: roundTripper(func(*http.Request) (*http.Response, error) {
			return nil, errors.New("offline")
		}),
	})
}

func response(body string) *http.Response {
	return &http.Response{
		StatusCode: http.StatusOK,
		Body:       io.NopCloser(strings.NewReader(body)),
		Header:     http.Header{},
	}
}
