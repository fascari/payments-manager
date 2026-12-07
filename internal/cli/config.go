package cli

import (
	"cmp"
	"os"
	"path/filepath"
	"time"

	"github.com/fascari/payments-manager/internal/payout/provider"
	"github.com/fascari/payments-manager/internal/quote"
)

const (
	defaultYahooURL   = "https://query1.finance.yahoo.com/v8/finance/chart/USDBRL=X?range=1d&interval=1d"
	defaultAwesomeURL = "https://economia.awesomeapi.com.br/json/last/USD-BRL"

	// Version 2 used "usdbrl-swiftbar". The installer renames it on update.
	dataDirectoryName = "PaymentsManager"
)

type Config struct {
	Version        string
	DisplayVersion string
	CacheDir       string
	ConfigDir      string
	YahooURL       string
	AwesomeURL     string
	Now            func() time.Time
	Location       *time.Location
}

func ConfigFromEnvironment() (Config, error) {
	cfg := Config{
		DisplayVersion: os.Getenv("USDBRL_DISPLAY_VERSION"),
		CacheDir:       os.Getenv("USDBRL_CACHE_DIR"),
		ConfigDir:      os.Getenv("USDBRL_CONFIG_DIR"),
		YahooURL:       cmp.Or(os.Getenv("USDBRL_YAHOO_URL"), defaultYahooURL),
		AwesomeURL:     cmp.Or(os.Getenv("USDBRL_AWESOME_URL"), defaultAwesomeURL),
		Now:            time.Now,
		Location:       time.Local,
	}
	if cfg.CacheDir != "" && cfg.ConfigDir != "" {
		return cfg, nil
	}

	home, err := os.UserHomeDir()
	if err != nil {
		return Config{}, err
	}
	cfg.CacheDir = cmp.Or(cfg.CacheDir, filepath.Join(home, "Library", "Caches", dataDirectoryName))
	cfg.ConfigDir = cmp.Or(cfg.ConfigDir, filepath.Join(home, "Library", "Application Support", dataDirectoryName))
	return cfg, nil
}

func DependenciesFromEnvironment() Dependencies {
	var notifier Notifier = systemNotifier{}
	if path := os.Getenv("USDBRL_NOTIFY_LOG"); path != "" {
		notifier = logNotifier{path: path}
	}
	return Dependencies{
		Sources:  quote.NewClient(nil),
		Notifier: notifier,
		Updates:  updateClient(),
		providers: []provider.Source{provider.HiglobeClient{
			URL: cmp.Or(os.Getenv("USDBRL_HIGLOBE_URL"), provider.HiglobeURL),
			Now: time.Now,
		}.Source()},
	}
}
