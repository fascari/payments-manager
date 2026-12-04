package update

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"

	"github.com/fascari/payments-manager/pkg/boundedio"
)

const (
	repository    = "fascari/payments-manager"
	latestURL     = "https://api.github.com/repos/" + repository + "/releases/latest"
	downloads     = "https://github.com/" + repository + "/releases/download/"
	installerName = "install.sh"
)

var (
	versionPattern = regexp.MustCompile(`^v(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$`)
	digestPattern  = regexp.MustCompile(`^sha256:[a-f0-9]{64}$`)
)

type Release struct {
	Tag    string `json:"tag_name"`
	Assets []struct {
		Name   string `json:"name"`
		Digest string `json:"digest"`
	} `json:"assets"`
}

func ValidVersion(version string) bool {
	return versionPattern.MatchString(version)
}

func (r Release) NewerThan(version string) bool {
	if !ValidVersion(r.Tag) {
		return false
	}
	if !ValidVersion(version) {
		return version == "dev"
	}
	return slices.Compare(versionParts(r.Tag), versionParts(version)) > 0
}

func versionParts(version string) []int {
	parts := strings.Split(strings.TrimPrefix(version, "v"), ".")
	numbers := make([]int, len(parts))
	for i, part := range parts {
		numbers[i], _ = strconv.Atoi(part)
	}
	return numbers
}

func Latest(ctx context.Context, client *http.Client) (Release, error) {
	body, err := download(ctx, client, latestURL)
	if err != nil {
		return Release{}, fmt.Errorf("fetching latest release: %w", err)
	}
	var release Release
	if err := json.Unmarshal(body, &release); err != nil {
		return Release{}, fmt.Errorf("decoding latest release: %w", err)
	}
	if !ValidVersion(release.Tag) {
		return Release{}, errors.New("invalid release tag")
	}
	return release, nil
}

func (r Release) Supports(arch string) bool {
	hasPlugin := r.digest("paymentsmanager-darwin-"+arch) != "" ||
		r.digest("usdbrl-darwin-"+arch) != ""
	return hasPlugin && r.digest(installerName) != ""
}

func (r Release) digest(name string) string {
	for _, asset := range r.Assets {
		if asset.Name == name && digestPattern.MatchString(asset.Digest) {
			return strings.TrimPrefix(asset.Digest, "sha256:")
		}
	}
	return ""
}

func (r Release) Install(ctx context.Context, client *http.Client) error {
	script, err := r.installer(ctx, client)
	if err != nil {
		return err
	}
	dir, err := os.MkdirTemp("", "usdbrl-update-")
	if err != nil {
		return fmt.Errorf("creating update directory: %w", err)
	}
	defer func() {
		_ = os.RemoveAll(dir)
	}()
	path := filepath.Join(dir, installerName)
	if err := os.WriteFile(path, script, 0o600); err != nil {
		return fmt.Errorf("saving verified installer: %w", err)
	}
	return exec.CommandContext(ctx, "/bin/bash", path).Run()
}

func (r Release) installer(ctx context.Context, client *http.Client) ([]byte, error) {
	digest := r.digest(installerName)
	if !ValidVersion(r.Tag) || digest == "" {
		return nil, errors.New("missing verified installer")
	}
	body, err := download(ctx, client, downloads+r.Tag+"/"+installerName)
	if err != nil {
		return nil, fmt.Errorf("downloading installer: %w", err)
	}
	sum := sha256.Sum256(body)
	if hex.EncodeToString(sum[:]) != digest {
		return nil, errors.New("installer checksum mismatch")
	}
	return body, nil
}

func download(ctx context.Context, client *http.Client, url string) ([]byte, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return nil, err
	}
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer func() {
		_ = resp.Body.Close()
	}()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("unexpected HTTP status %d", resp.StatusCode)
	}
	return boundedio.ReadAll(resp.Body, 256<<10)
}
