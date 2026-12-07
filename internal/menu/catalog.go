package menu

import (
	"context"
	"path/filepath"
	"time"

	"github.com/fascari/payments-manager/internal/payout"
	"github.com/fascari/payments-manager/internal/payout/provider"
	"github.com/fascari/payments-manager/internal/settings"
)

type Providers struct {
	ConfigDir string
	CacheDir  string
	Now       func() time.Time
	Sources   []provider.Source
}

func (p Providers) Service(source provider.Source) payout.Service {
	return payout.Service{
		Store: payout.Store{
			ConfigDir: filepath.Join(p.ConfigDir, source.ID),
			CacheDir:  filepath.Join(p.CacheDir, source.ID),
		},
		Now:          p.Now,
		Fetch:        source.Fetch,
		TrackMonthly: source.TrackMonthly,
	}
}

func (p Providers) Lookup(id string) (provider.Source, bool) {
	for _, source := range p.Sources {
		if source.ID == id {
			return source, true
		}
	}
	return provider.Source{}, false
}

func (p Providers) Views() []ProviderView {
	return p.views(p.selected())
}

func (p Providers) RefreshViews(ctx context.Context) []ProviderView {
	selected := p.selected()
	if selected.ID != "" {
		p.Service(selected).RefreshRateOnTick(ctx)
	}
	return p.views(selected)
}

func (p Providers) selected() provider.Source {
	source, _ := p.Lookup(p.settings().Display())
	return source
}

func (p Providers) settings() settings.Store {
	return settings.Store{Dir: p.ConfigDir}
}

func (p Providers) views(selected provider.Source) []ProviderView {
	display := Display(selected.ID)
	if display == "" {
		display = DisplayUSD
	}
	views := make([]ProviderView, 0, len(p.Sources))
	for _, source := range p.Sources {
		views = append(views, p.view(source, display))
	}
	return views
}

func (p Providers) view(source provider.Source, display Display) ProviderView {
	service := p.Service(source)
	cache := service.Store.ReadRate()
	showTotal := p.settings().TotalVisibility() == settings.TotalShown
	view := ProviderView{
		Provider: source.Details, Icon: source.Icon, Display: display, Rate: cache.Rate, Checked: cache.Checked,
		Attempted: cache.Attempted, Stale: cache.Stale(p.Now()), Failed: cache.Failed,
		ShowTotal: showTotal,
	}
	if service.TrackMonthly {
		snapshot, err := service.MonthlySnapshot()
		if !showTotal {
			return view
		}
		return monthlyTotal(view, snapshot, err, cache.Rate)
	}
	if !showTotal {
		return view
	}
	return listTotal(view, service.Store, cache.Rate)
}

func monthlyTotal(view ProviderView, snapshot payout.MonthlySnapshot, err error, rate string) ProviderView {
	if err != nil {
		payments, _ := payout.UnavailablePayments(err)
		view.Payments = max(1, len(payments))
		return view
	}
	view.Payments = len(snapshot.Payments)
	if view.Payments > 0 {
		view.Total, err = snapshot.Estimate(rate)
		view.HasTotal = err == nil
	}
	return view
}

func listTotal(view ProviderView, store payout.Store, rate string) ProviderView {
	list, err := store.ReadPayments()
	if err != nil {
		view.Payments = 1
		return view
	}
	total, err := payout.EstimateTotal(list.Entries, rate)
	view.Total = total
	view.HasTotal = rate != "" && len(list.Entries) > 0 && err == nil
	view.Payments = len(list.Entries)
	return view
}
