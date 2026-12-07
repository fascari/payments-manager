package cli

import (
	"context"
	"io"
	"strconv"

	"github.com/fascari/payments-manager/internal/locale"
	"github.com/fascari/payments-manager/internal/payout/desktop"
)

func (r Runner) desktop(ctx context.Context, input io.Reader) string {
	var market string
	if cached, _ := r.refresher().Cached(); cached != nil {
		market = strconv.FormatFloat(cached.Price, 'f', -1, 64)
	}
	providers := r.providers()
	handler := desktop.Handler{
		Language: string(locale.Resolve(r.language())),
		Now:      r.now,
		Market:   market,
		Resolve: func(id string) (desktop.Provider, bool) {
			source, ok := providers.Lookup(id)
			if !ok {
				return desktop.Provider{}, false
			}
			return desktop.Provider{
				Name: source.Name, Currency: source.Currency, Service: providers.Service(source),
			}, true
		},
	}
	return handler.Run(ctx, input)
}
