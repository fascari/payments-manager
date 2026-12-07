package cli

import (
	"path/filepath"
	"testing"

	"github.com/stretchr/testify/require"
)

func TestConfigFromEnvironment_ShouldDefaultToPaymentsManagerDirectories(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("USDBRL_CONFIG_DIR", "")
	t.Setenv("USDBRL_CACHE_DIR", "")

	cfg, err := ConfigFromEnvironment()

	require.NoError(t, err)
	require.Equal(t, filepath.Join(home, "Library", "Application Support", "PaymentsManager"), cfg.ConfigDir)
	require.Equal(t, filepath.Join(home, "Library", "Caches", "PaymentsManager"), cfg.CacheDir)
}

func TestConfigFromEnvironment_ShouldPreferExplicitDirectories(t *testing.T) {
	t.Setenv("USDBRL_CONFIG_DIR", "/tmp/config")
	t.Setenv("USDBRL_CACHE_DIR", "/tmp/cache")

	cfg, err := ConfigFromEnvironment()

	require.NoError(t, err)
	require.Equal(t, "/tmp/config", cfg.ConfigDir)
	require.Equal(t, "/tmp/cache", cfg.CacheDir)
}
