package cli

import (
	"context"
	"io"
	"net/http"
	"time"

	"github.com/fascari/payments-manager/internal/alert"
	"github.com/fascari/payments-manager/internal/locale"
	"github.com/fascari/payments-manager/internal/menu"
	"github.com/fascari/payments-manager/internal/payout/desktop"
	"github.com/fascari/payments-manager/internal/payout/provider"
	"github.com/fascari/payments-manager/internal/refresh"
	"github.com/fascari/payments-manager/internal/settings"
)

//go:generate mockery --all --case=snake --disable-version-string --with-expecter

type (
	Notifier interface {
		Notify(ctx context.Context, message string) error
	}

	Dependencies struct {
		Sources   refresh.Sources
		Notifier  Notifier
		Updates   *http.Client
		providers []provider.Source
	}

	Runner struct {
		cfg      Config
		dep      Dependencies
		settings settings.Store
		alerts   alert.Store
	}
)

func New(cfg Config, dep Dependencies) Runner {
	return Runner{
		cfg:      cfg,
		dep:      dep,
		settings: settings.Store{Dir: cfg.ConfigDir},
		alerts:   alert.Store{Dir: cfg.ConfigDir},
	}
}

func (r Runner) Run(ctx context.Context, args []string, stdin io.Reader) string {
	if len(args) == 0 {
		return ""
	}
	switch args[0] {
	case appFlag:
		return r.appJSON(ctx, stdin)
	case desktop.Flag:
		return r.desktop(ctx, stdin)
	default:
		return ""
	}
}

func (r Runner) providers() menu.Providers {
	return menu.Providers{
		ConfigDir: r.cfg.ConfigDir, CacheDir: r.cfg.CacheDir, Now: r.now, Sources: r.dep.providers,
	}
}

func (r Runner) language() locale.Code {
	return r.settings.Language()
}

func (r Runner) now() time.Time {
	return r.cfg.Now().Truncate(time.Second)
}

func (r Runner) refresher() refresh.Service {
	return refresh.Service{
		Sources:    r.dep.Sources,
		YahooURL:   r.cfg.YahooURL,
		AwesomeURL: r.cfg.AwesomeURL,
		CacheDir:   r.cfg.CacheDir,
		Alerts:     r.alerts,
		Now:        r.cfg.Now,
	}
}
