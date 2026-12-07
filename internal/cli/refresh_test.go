package cli

import (
	"context"
	"testing"
	"time"

	"github.com/stretchr/testify/mock"
	"github.com/stretchr/testify/require"

	"github.com/fascari/payments-manager/internal/menu"
	"github.com/fascari/payments-manager/internal/payout/provider"
	"github.com/fascari/payments-manager/internal/quote"
	refreshmocks "github.com/fascari/payments-manager/internal/refresh/mocks"
)

func TestRefresh_ShouldFetchProviderRateOncePerInterval(t *testing.T) {
	cfg := config(t)
	now := cfg.Now()
	cfg.Now = func() time.Time {
		return now
	}
	sources := refreshmocks.NewSources(t)
	sources.EXPECT().Fetch(mock.Anything, quote.Yahoo, yahooURL).
		Return(rate(now), nil).Times(4)
	const providerID = "higlobe"
	var fetched int
	source := provider.Source{
		Details: provider.Details{ID: providerID, Currency: "USDC"},
		Fetch: func(context.Context) (string, error) {
			fetched++
			if fetched == 1 {
				return "5", nil
			}
			return "5.5", nil
		},
	}
	runner := New(cfg, Dependencies{Sources: sources, providers: []provider.Source{source}})
	const refreshRequest = `{"version":1,"action":"refresh"}`
	runApp(t, runner, refreshRequest)
	require.Zero(t, fetched)
	require.NoError(t, runner.applyCommand(t.Context(), menu.SetDisplay, []string{providerID}))

	require.Equal(t, menu.Item{
		Text:  "**** · 5.0000/USDC",
		Trend: menu.TrendDown,
	}, runApp(t, runner, refreshRequest).Model.Title)
	runApp(t, runner, refreshRequest)
	require.Equal(t, 1, fetched)
	now = now.Add(time.Minute)
	require.Equal(t, menu.Item{
		Text:  "**** · 5.5000/USDC",
		Trend: menu.TrendDown,
	}, runApp(t, runner, refreshRequest).Model.Title)
	require.Equal(t, 2, fetched)
}
