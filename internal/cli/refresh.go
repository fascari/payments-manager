package cli

import (
	"context"
	"fmt"

	"github.com/fascari/payments-manager/internal/alert"
	"github.com/fascari/payments-manager/internal/locale"
	"github.com/fascari/payments-manager/internal/menu"
)

func (r Runner) tick(ctx context.Context) menu.View {
	view, fired := r.refreshView(ctx)
	r.notify(ctx, view, fired)
	view.Providers = r.providers().RefreshViews(ctx)
	return view
}

func (r Runner) refreshView(ctx context.Context) (menu.View, []alert.Alert) {
	language := r.language()
	result := r.refresher().Tick(ctx, language)
	return menu.View{
		Quote:    result.Quote,
		Reason:   result.Reason,
		Warning:  result.Warning,
		LastOK:   result.LastOK,
		Now:      result.Now,
		Location: r.cfg.Location,
		Language: language,
		Alerts:   result.Alerts,
		Interval: r.settings.Interval(),
	}, result.Fired
}

func (r Runner) notify(ctx context.Context, view menu.View, fired []alert.Alert) {
	s := locale.For(view.Language)
	for _, a := range fired {
		target := s.Number(a.Value)
		message := fmt.Sprintf(s.Text(locale.KeyAlertHit), target)
		if current := s.Number(view.Quote.Price); current != target {
			message += fmt.Sprintf(s.Text(locale.KeyAlertNow), current)
		}
		_ = r.dep.Notifier.Notify(ctx, message)
	}
}
