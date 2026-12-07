package refresh

import (
	"context"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/stretchr/testify/mock"
	"github.com/stretchr/testify/require"

	"github.com/fascari/payments-manager/internal/alert"
	"github.com/fascari/payments-manager/internal/locale"
	"github.com/fascari/payments-manager/internal/quote"
	"github.com/fascari/payments-manager/internal/refresh/mocks"
	"github.com/fascari/payments-manager/pkg/filelock"
)

const (
	yahooURL   = "https://query1.finance.yahoo.com"
	awesomeURL = "https://economia.awesomeapi.com.br"
)

func TestTick_ShouldFallBackToAwesomeAPI(t *testing.T) {
	now := time.Date(2026, 11, 26, 15, 0, 0, 0, time.UTC)
	sources := mocks.NewSources(t)
	sources.EXPECT().Fetch(mock.Anything, quote.Yahoo, yahooURL).
		Return(quote.Quote{}, quote.FetchError{Kind: quote.NoConnection}).Once()
	sources.EXPECT().Fetch(mock.Anything, quote.Awesome, awesomeURL).
		Return(rate(quote.Awesome, now), nil).Once()
	service := newService(t, sources, &now)

	got := service.Tick(t.Context(), locale.English)

	require.Equal(t, Result{
		Quote:   new(rate(quote.Awesome, now)),
		Warning: "Yahoo Finance unavailable (no connection or timeout), using AwesomeAPI",
		LastOK:  now,
		Now:     now,
	}, got)
	require.Equal(t, "no connection or timeout\n", readFile(t, filepath.Join(service.CacheDir, pauseFile)))
}

func TestTick_ShouldSkipPausedYahoo(t *testing.T) {
	now := time.Date(2026, 11, 26, 15, 0, 0, 0, time.UTC)
	sources := mocks.NewSources(t)
	sources.EXPECT().Fetch(mock.Anything, quote.Awesome, awesomeURL).
		Return(rate(quote.Awesome, now), nil).Once()
	service := newService(t, sources, &now)
	pause := filepath.Join(service.CacheDir, pauseFile)
	writeFile(t, pause, "no connection or timeout\n")
	pausedAt := now.Add(-time.Minute)
	require.NoError(t, os.Chtimes(pause, pausedAt, pausedAt))

	got := service.Tick(t.Context(), locale.English)

	require.Equal(t, Result{
		Quote:   new(rate(quote.Awesome, now)),
		Warning: "Yahoo Finance paused after a recent failure (no connection or timeout), using AwesomeAPI",
		LastOK:  now,
		Now:     now,
	}, got)
}

func TestTick_ShouldKeepNewerCache(t *testing.T) {
	now := time.Date(2026, 11, 26, 15, 0, 0, 0, time.UTC)
	checkedAt := now.Add(3 * time.Second)
	newer := rate(quote.Yahoo, now)
	older := rate(quote.Yahoo, now.Add(-time.Minute))
	older.Price = 5.63
	sources := mocks.NewSources(t)
	sources.EXPECT().Fetch(mock.Anything, quote.Yahoo, yahooURL).
		Run(func(_ context.Context, _ quote.Source, _ string) {
			now = checkedAt
		}).Return(older, nil).Once()
	service := newService(t, sources, &now)
	cache := filepath.Join(service.CacheDir, CacheFile)
	writeFile(t, cache, newer.Line()+"\n")
	lastCheck := now.Add(-time.Hour)
	require.NoError(t, os.Chtimes(cache, lastCheck, lastCheck))

	got := service.Tick(t.Context(), locale.English)

	require.Equal(t, Result{
		Quote:  new(newer),
		LastOK: checkedAt,
		Now:    checkedAt,
	}, got)
	require.Equal(t, newer.Line()+"\n", readFile(t, cache))
	info, err := os.Stat(cache)
	require.NoError(t, err)
	require.True(t, checkedAt.Equal(info.ModTime()))
}

func TestTick_ShouldFireReachedAlerts(t *testing.T) {
	now := time.Date(2026, 11, 26, 15, 0, 0, 0, time.UTC)
	sources := mocks.NewSources(t)
	sources.EXPECT().Fetch(mock.Anything, quote.Yahoo, yahooURL).
		Return(rate(quote.Yahoo, now), nil).Once()
	service := newService(t, sources, &now)
	writeFile(t, filepath.Join(service.Alerts.Dir, alert.File), "above 5.74\nbelow 5.73\nbroken\n")

	got := service.Tick(t.Context(), locale.English)

	require.Equal(t, Result{
		Quote:  new(rate(quote.Yahoo, now)),
		LastOK: now,
		Now:    now,
		Fired: []alert.Alert{
			{
				Direction: alert.Above,
				Target:    "5.74",
				Value:     5.74,
			},
		},
		Alerts: []alert.Alert{
			{
				Direction: alert.Below,
				Target:    "5.73",
				Value:     5.73,
			},
		},
	}, got)
	require.Equal(t, "below 5.73\n", readFile(t, filepath.Join(service.Alerts.Dir, alert.File)))
}

func TestTick_ShouldFireTheSameAlertOnceWhenTicksOverlap(t *testing.T) {
	now := time.Date(2026, 11, 26, 15, 0, 0, 0, time.UTC)
	sources := mocks.NewSources(t)
	sources.EXPECT().Fetch(mock.Anything, quote.Yahoo, yahooURL).
		Return(rate(quote.Yahoo, now), nil)
	service := newService(t, sources, &now)
	writeFile(t, filepath.Join(service.Alerts.Dir, alert.File), "above 5.74\n")
	const ticks = 4
	fired := make([]int, ticks)
	var group sync.WaitGroup
	for i := range ticks {
		group.Go(func() {
			fired[i] = len(service.Tick(t.Context(), locale.English).Fired)
		})
	}
	group.Wait()

	total := 0
	for _, count := range fired {
		total += count
	}
	require.Equal(t, 1, total)
}

func TestTick_ShouldNotHoldTheRefreshLockWhileFetching(t *testing.T) {
	now := time.Date(2026, 11, 26, 15, 0, 0, 0, time.UTC)
	sources := mocks.NewSources(t)
	service := newService(t, sources, &now)
	sources.EXPECT().Fetch(mock.Anything, quote.Yahoo, yahooURL).
		RunAndReturn(func(ctx context.Context, _ quote.Source, _ string) (quote.Quote, error) {
			wait, cancel := context.WithTimeout(ctx, time.Second)
			defer cancel()
			lock, err := filelock.LockContext(wait, filepath.Join(service.CacheDir, lockFile))
			require.NoError(t, err, "the refresh lock must be free while a source is slow")
			require.NoError(t, lock.Close())
			return rate(quote.Yahoo, now), nil
		}).Once()

	got := service.Tick(t.Context(), locale.English)

	require.Equal(t, new(rate(quote.Yahoo, now)), got.Quote)
}

func TestTick_ShouldAnswerWithoutWritingWhenAnotherProcessHoldsTheLock(t *testing.T) {
	now := time.Date(2026, 11, 26, 15, 0, 0, 0, time.UTC)
	sources := mocks.NewSources(t)
	sources.EXPECT().Fetch(mock.Anything, quote.Yahoo, yahooURL).
		Return(rate(quote.Yahoo, now), nil).Once()
	service := newService(t, sources, &now)
	service.LockWait = 50 * time.Millisecond
	held, err := filelock.LockContext(t.Context(), filepath.Join(service.CacheDir, lockFile))
	require.NoError(t, err)
	t.Cleanup(func() {
		require.NoError(t, held.Close())
	})

	got := service.Tick(t.Context(), locale.English)

	require.Equal(t, new(rate(quote.Yahoo, now)), got.Quote)
	require.NoFileExists(t, filepath.Join(service.CacheDir, CacheFile))
}

func TestTick_ShouldReportReasonWhenEverySourceFails(t *testing.T) {
	now := time.Date(2026, 11, 26, 15, 0, 0, 0, time.UTC)
	failure := quote.FetchError{Kind: quote.NoConnection}
	sources := mocks.NewSources(t)
	sources.EXPECT().Fetch(mock.Anything, quote.Yahoo, yahooURL).Return(quote.Quote{}, failure).Once()
	sources.EXPECT().Fetch(mock.Anything, quote.Awesome, awesomeURL).Return(quote.Quote{}, failure).Once()
	service := newService(t, sources, &now)
	cached := rate(quote.Yahoo, now.Add(-time.Hour))
	cache := filepath.Join(service.CacheDir, CacheFile)
	writeFile(t, cache, cached.Line()+"\n")
	lastCheck := now.Add(-30 * time.Minute)
	require.NoError(t, os.Chtimes(cache, lastCheck, lastCheck))

	got := service.Tick(t.Context(), locale.English)

	require.Equal(t, new(cached), got.Quote)
	require.Contains(t, got.Reason, "no connection or timeout")
	require.True(t, lastCheck.Equal(got.LastOK))
	require.Empty(t, got.Fired)
}

func TestCached_ShouldReturnNothingWithoutStoredQuote(t *testing.T) {
	now := time.Date(2026, 11, 26, 15, 0, 0, 0, time.UTC)
	service := newService(t, mocks.NewSources(t), &now)

	got, modified := service.Cached()

	require.Nil(t, got)
	require.True(t, modified.IsZero())
}

func newService(t *testing.T, sources Sources, now *time.Time) Service {
	t.Helper()
	dir := t.TempDir()
	return Service{
		Sources:    sources,
		YahooURL:   yahooURL,
		AwesomeURL: awesomeURL,
		CacheDir:   filepath.Join(dir, "cache"),
		Alerts: alert.Store{
			Dir: filepath.Join(dir, "config"),
		},
		Now: func() time.Time {
			return *now
		},
	}
}

func writeFile(t *testing.T, path, content string) {
	t.Helper()
	require.NoError(t, os.MkdirAll(filepath.Dir(path), 0o700))
	require.NoError(t, os.WriteFile(path, []byte(content), 0o600))
}

func readFile(t *testing.T, path string) string {
	t.Helper()
	content, err := os.ReadFile(path)
	require.NoError(t, err)
	return string(content)
}
