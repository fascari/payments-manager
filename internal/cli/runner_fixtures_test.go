package cli

import (
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/stretchr/testify/mock"
	"github.com/stretchr/testify/require"

	"github.com/fascari/payments-manager/internal/alert"
	"github.com/fascari/payments-manager/internal/cli/mocks"
	"github.com/fascari/payments-manager/internal/quote"
	refreshmocks "github.com/fascari/payments-manager/internal/refresh/mocks"
)

const (
	yahooURL   = "https://query1.finance.yahoo.com"
	awesomeURL = "https://economia.awesomeapi.com.br"
)

func reachedAlertRunner(t *testing.T) Runner {
	t.Helper()
	cfg := config(t)
	writeState(t, filepath.Join(cfg.ConfigDir, alert.File), "above 5.7\n")
	sources := refreshmocks.NewSources(t)
	sources.EXPECT().Fetch(mock.Anything, quote.Yahoo, yahooURL).
		Return(rate(cfg.Now()), nil).Once()
	notifier := mocks.NewNotifier(t)
	notifier.EXPECT().Notify(mock.Anything, "USD/BRL reached R$ 5.70 (now R$ 5.74)").Return(nil).Once()
	return New(cfg, Dependencies{Sources: sources, Notifier: notifier})
}

func config(t *testing.T) Config {
	t.Helper()
	dir := t.TempDir()
	return Config{
		CacheDir:   filepath.Join(dir, "cache"),
		ConfigDir:  filepath.Join(dir, "config"),
		YahooURL:   yahooURL,
		AwesomeURL: awesomeURL,
		Now: func() time.Time {
			return time.Date(2026, 11, 26, 15, 0, 0, 0, time.UTC)
		},
		Location: time.UTC,
	}
}

func writeState(t *testing.T, path, content string) {
	t.Helper()
	require.NoError(t, os.MkdirAll(filepath.Dir(path), 0o700))
	require.NoError(t, os.WriteFile(path, []byte(content), 0o600))
}

func readState(t *testing.T, path string) string {
	t.Helper()
	content, err := os.ReadFile(path)
	require.NoError(t, err)
	return string(content)
}

func rate(at time.Time) quote.Quote {
	return quote.Quote{
		Source:    quote.Yahoo,
		Price:     5.7351,
		ChangePct: -1.62,
		High:      5.83,
		Low:       5.61,
		Time:      at,
	}
}
