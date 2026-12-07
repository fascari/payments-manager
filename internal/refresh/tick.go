package refresh

import (
	"cmp"
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/fascari/payments-manager/internal/alert"
	"github.com/fascari/payments-manager/internal/locale"
	"github.com/fascari/payments-manager/internal/quote"
	"github.com/fascari/payments-manager/pkg/atomicfile"
	"github.com/fascari/payments-manager/pkg/filelock"
	"github.com/fascari/payments-manager/pkg/utf8text"
)

const (
	// CacheFile keeps the v1.1.1 name so upgrades and downgrades can share it.
	CacheFile = "last.tsv"

	pauseFile       = "yahoo.paused"
	lockFile        = ".refresh.lock"
	yahooPause      = 5 * time.Minute
	defaultLockWait = 5 * time.Second
)

//go:generate mockery --all --case=snake --disable-version-string --with-expecter

type (
	Sources interface {
		Fetch(ctx context.Context, source quote.Source, url string) (quote.Quote, error)
	}

	Service struct {
		Sources    Sources
		YahooURL   string
		AwesomeURL string
		CacheDir   string
		Alerts     alert.Store
		Now        func() time.Time
		LockWait   time.Duration
	}

	fetchOutcome struct {
		quote   quote.Quote
		warning string
		yahoo   yahooAttempt
		err     error
	}

	yahooAttempt struct {
		tried  bool
		reason string
	}

	Result struct {
		// Quote is nil only when no valid quote exists.
		Quote   *quote.Quote
		LastOK  time.Time
		Now     time.Time
		Warning string
		Reason  string
		Alerts  []alert.Alert
		// Fired alerts are already removed from Alerts.
		Fired []alert.Alert
	}
)

// Tick holds the refresh lock only while it writes, so a slow source never
// blocks another refresh.
func (s Service) Tick(ctx context.Context, lang locale.Code) Result {
	text := locale.For(lang)
	outcome := s.fetch(ctx, text)
	lock := s.lockCache(ctx)
	if lock != nil {
		defer func() {
			_ = lock.Close()
		}()
	}

	cached, lastOK := s.Cached()
	result := Result{
		Quote:  cached,
		LastOK: lastOK,
		Now:    s.now(),
	}
	if lock != nil && outcome.yahoo.tried {
		s.updateYahooPause(outcome.yahoo.reason)
	}
	if outcome.err != nil {
		result.Reason = fmt.Sprintf(text.Text(locale.KeyAllDown), fetchReason(text, outcome.err))
		result.Alerts = s.Alerts.List()
		return result
	}

	result.LastOK = result.Now
	result.Warning = outcome.warning
	keepCached := cached != nil && cached.Time.After(outcome.quote.Time)
	if !keepCached {
		result.Quote = new(outcome.quote)
	}
	if lock != nil {
		s.writeCache(outcome.quote, keepCached, result.Now)
	}
	result.Fired, result.Alerts = s.collectAlerts(ctx, result.Quote.Price)
	return result
}

func (s Service) lockCache(ctx context.Context) *os.File {
	wait, cancel := context.WithTimeout(ctx, cmp.Or(s.LockWait, defaultLockWait))
	defer cancel()
	lock, err := filelock.LockContext(wait, filepath.Join(s.CacheDir, lockFile))
	if err != nil {
		return nil
	}
	return lock
}

func (s Service) writeCache(fresh quote.Quote, keepCached bool, checkedAt time.Time) {
	path := filepath.Join(s.CacheDir, CacheFile)
	if keepCached {
		_ = os.Chtimes(path, checkedAt, checkedAt)
		return
	}
	_ = atomicfile.Write(path, fresh.Line()+"\n")
}

// Cached reports the cache file mtime as when the quote was last confirmed.
func (s Service) Cached() (*quote.Quote, time.Time) {
	file, err := os.Open(filepath.Join(s.CacheDir, CacheFile))
	if err != nil {
		return nil, time.Time{}
	}
	defer func() {
		_ = file.Close()
	}()
	info, err := file.Stat()
	if err != nil {
		return nil, time.Time{}
	}
	data, err := io.ReadAll(file)
	if err != nil {
		return nil, time.Time{}
	}
	q, err := quote.ParseLine(string(data))
	if err != nil {
		return nil, time.Time{}
	}
	return new(q), info.ModTime()
}

func (s Service) now() time.Time {
	return s.Now().Truncate(time.Second)
}

func (s Service) fetch(ctx context.Context, text locale.Language) fetchOutcome {
	if warning, paused := s.pausedWarning(text); paused {
		return s.fetchFallback(ctx, warning, yahooAttempt{})
	}
	q, err := s.Sources.Fetch(ctx, quote.Yahoo, s.YahooURL)
	if err == nil {
		return fetchOutcome{quote: q, yahoo: yahooAttempt{tried: true}}
	}
	reason := fetchReason(text, err)
	return s.fetchFallback(ctx, fmt.Sprintf(text.Text(locale.KeyYahooDown), reason), yahooAttempt{tried: true, reason: reason})
}

func (s Service) fetchFallback(ctx context.Context, warning string, yahoo yahooAttempt) fetchOutcome {
	q, err := s.Sources.Fetch(ctx, quote.Awesome, s.AwesomeURL)
	return fetchOutcome{quote: q, warning: warning, yahoo: yahoo, err: err}
}

func (s Service) pausedWarning(text locale.Language) (string, bool) {
	path := filepath.Join(s.CacheDir, pauseFile)
	info, err := os.Stat(path)
	if err != nil || s.now().Sub(info.ModTime()) >= yahooPause {
		return "", false
	}
	data, _ := os.ReadFile(path)
	reason := strings.NewReplacer("|", "", "\n", "", "\r", "").Replace(utf8text.Prefix(string(data), 120))
	return fmt.Sprintf(text.Text(locale.KeyYahooPaused), cmp.Or(reason, "?")), true
}

func (s Service) updateYahooPause(reason string) {
	path := filepath.Join(s.CacheDir, pauseFile)
	if reason == "" {
		_ = os.Remove(path)
		return
	}
	failedAt := s.now()
	if err := atomicfile.Write(path, reason+"\n"); err == nil {
		_ = os.Chtimes(path, failedAt, failedAt)
	}
}

func fetchReason(text locale.Language, err error) string {
	fetch, _ := errors.AsType[quote.FetchError](err)
	switch fetch.Kind {
	case quote.HTTPError:
		return text.Text(locale.KeyRequestHTTP)
	case quote.NoConnection:
		return text.Text(locale.KeyRequestConnection)
	case quote.TLS:
		return text.Text(locale.KeyRequestTLS)
	case quote.Invalid:
		return fmt.Sprintf(text.Text(locale.KeyRequestInvalid), fetch.Status)
	default:
		return text.Text(locale.KeyRequestFailed)
	}
}

func (s Service) collectAlerts(ctx context.Context, price float64) (fired, remaining []alert.Alert) {
	err := s.Alerts.Edit(ctx, func(current []alert.Alert) error {
		remaining = current
		reached, pending := alert.Check(current, price)
		if len(reached) == 0 {
			return nil
		}
		// Persist the removal before notifying, so overlapping refreshes cannot fire twice.
		if err := s.Alerts.Save(pending); err != nil {
			return err
		}
		fired, remaining = reached, pending
		return nil
	})
	if err != nil {
		return nil, s.Alerts.List()
	}
	return fired, remaining
}
