package settings

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/stretchr/testify/require"

	"github.com/fascari/payments-manager/internal/locale"
)

func TestStore_ShouldDefaultWhenFilesAreMissing(t *testing.T) {
	store := Store{Dir: t.TempDir()}

	require.Equal(t, locale.Code(""), store.Language())
	require.Equal(t, DefaultInterval, store.Interval())
	require.Empty(t, store.Display())
	require.Equal(t, TotalVisibility(""), store.TotalVisibility())
}

func TestStore_ShouldKeepExistingFileFormats(t *testing.T) {
	dir := t.TempDir()
	store := Store{Dir: dir}

	require.NoError(t, store.SetLanguage("pt"))
	require.NoError(t, store.SetInterval("5m"))
	require.NoError(t, store.SetDisplay("higlobe"))
	require.NoError(t, store.SetTotalVisibility(TotalShown))

	got := map[string]string{}
	for _, name := range []string{"lang", "interval", "display", "total-visibility"} {
		data, err := os.ReadFile(filepath.Join(dir, name))
		require.NoError(t, err)
		got[name] = string(data)
	}
	require.Equal(t, map[string]string{
		"lang":             "pt\n",
		"interval":         "5m\n",
		"display":          "higlobe",
		"total-visibility": "show",
	}, got)
	require.Equal(t, locale.Portuguese, store.Language())
	require.Equal(t, "5m", store.Interval())
	require.Equal(t, "higlobe", store.Display())
	require.Equal(t, TotalShown, store.TotalVisibility())
}

func TestStore_ShouldReadLanguageWrittenByEarlierVersions(t *testing.T) {
	dir := t.TempDir()
	require.NoError(t, os.WriteFile(filepath.Join(dir, "lang"), []byte("pt\n"), 0o600))

	require.Equal(t, locale.Portuguese, Store{Dir: dir}.Language())
}

func TestStore_ShouldRejectInvalidValues(t *testing.T) {
	tests := []struct {
		name string
		set  func(Store) error
	}{
		{
			name: "should reject an unsupported language",
			set: func(s Store) error {
				return s.SetLanguage("fr")
			},
		},
		{
			name: "should reject an unknown interval",
			set: func(s Store) error {
				return s.SetInterval("7m")
			},
		},
		{
			name: "should reject an empty interval",
			set: func(s Store) error {
				return s.SetInterval("")
			},
		},
		{
			name: "should reject an unknown total visibility",
			set: func(s Store) error {
				return s.SetTotalVisibility("maybe")
			},
		},
		{
			name: "should reject an empty display",
			set: func(s Store) error {
				return s.SetDisplay("")
			},
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			dir := t.TempDir()

			err := tt.set(Store{Dir: dir})

			require.ErrorIs(t, err, ErrInvalid)
			entries, readErr := os.ReadDir(dir)
			require.NoError(t, readErr)
			require.Empty(t, entries)
		})
	}
}

func TestStore_ShouldFallBackToDefaultIntervalWhenFileIsInvalid(t *testing.T) {
	dir := t.TempDir()
	require.NoError(t, os.WriteFile(filepath.Join(dir, "interval"), []byte("42x\n"), 0o600))

	require.Equal(t, DefaultInterval, Store{Dir: dir}.Interval())
}

func TestIntervals_ShouldListSupportedValuesInOrder(t *testing.T) {
	require.Equal(t, []string{"30s", "1m", "5m", "15m", "30m"}, Intervals())
	require.True(t, ValidInterval("15m"))
	require.False(t, ValidInterval("1h"))
}
