package menu

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/stretchr/testify/require"

	"github.com/fascari/payments-manager/internal/locale"
	"github.com/fascari/payments-manager/internal/payout"
	"github.com/fascari/payments-manager/internal/payout/provider"
)

const (
	testHiglobeID    = "higlobe"
	testCurrencyUSDC = "USDC"
	testProviderID   = "sample"
)

func TestPlugin_ShouldOmitChangeWithoutMarketQuote(t *testing.T) {
	var rate string
	source := provider.Source{
		Details: provider.Details{ID: testHiglobeID, Currency: testCurrencyUSDC},
		Fetch: func(context.Context) (string, error) {
			if rate == "" {
				return "", errors.New("offline")
			}
			return rate, nil
		},
	}
	plugin := testPlugin(t)
	plugin.Providers = []provider.Source{source}
	plugin.Handle(t.Context(), SetDisplay, testHiglobeID)
	service := plugin.service(source)

	steps := []struct {
		rate string
		want string
	}{
		{
			rate: "5",
			want: "**** · 5.0000/USDC",
		},
		{
			rate: "5.5",
			want: "**** · 5.5000/USDC",
		},
		{
			rate: "",
			want: "**** · 5.5000/USDC ⚠",
		},
	}
	for _, step := range steps {
		rate = step.rate
		service.RefreshRate(t.Context())
		rendered := Render(View{Language: locale.English, Providers: plugin.Views()})
		bar, _, _ := strings.Cut(rendered, "\n")
		label, _, _ := strings.Cut(bar, " | ")
		require.Equal(t, step.want, label)
	}
}

func TestPlugin_ShouldPersistDisplayPreference(t *testing.T) {
	r := testPlugin(t)
	r.Providers = []provider.Source{{
		Details: provider.Details{ID: testHiglobeID, Currency: testCurrencyUSDC},
	}}
	r.Handle(t.Context(), SetDisplay, testHiglobeID)

	require.Equal(t, Display(testHiglobeID), r.Views()[0].Display)
	require.True(t, r.Views()[0].Active())
}

func TestPlugin_ShouldDefaultDisplayToUSD(t *testing.T) {
	r := testPlugin(t)
	r.Providers = []provider.Source{{
		Details: provider.Details{ID: testHiglobeID, Currency: testCurrencyUSDC},
	}}

	require.Equal(t, DisplayUSD, r.Views()[0].Display)
}

func TestPlugin_ShouldShowMonthlyTotalOnlyWhenEnabled(t *testing.T) {
	source := provider.Source{
		Details: provider.Details{ID: testProviderID, Currency: testCurrencyUSDC},
		Fetch: func(context.Context) (string, error) {
			return "1.5", nil
		},
		TrackMonthly: true,
	}
	r := testPlugin(t)
	r.Providers = []provider.Source{source}
	service := r.service(source)
	require.False(t, service.RefreshRate(t.Context()).Failed)
	for range 2 {
		_, err := service.EditPayment(payout.PaymentEdit{Amount: "0.01"})
		require.NoError(t, err)
	}

	r.Handle(t.Context(), SetDisplay, testProviderID)
	view := r.Views()[0]
	require.False(t, view.HasTotal)
	require.NotContains(t, Render(View{Providers: r.Views()}), "Estimated monthly total:")

	r.Handle(t.Context(), SetTotal, string(TotalShown))
	view = r.Views()[0]
	require.True(t, view.HasTotal)
	require.EqualValues(t, 4, view.Total)
	require.Equal(t, 2, view.Payments)
	require.Contains(t, Render(View{Providers: r.Views()}), "≈ R$ 0.04 · 1.5000/USDC")
	require.Contains(t, Render(View{Providers: r.Views()}), "Estimated monthly total: R$ 0.04")

	snapshot, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.NoError(t, service.ChangeMonth(payout.MonthlyChange{
		Token: snapshot.Month.Token, Payment: snapshot.Payments[0],
		Withdrawal: payout.Withdrawal{USD: 1, BRL: new(int64(19))},
	}))
	require.Contains(t, Render(View{Providers: r.Views()}), "≈ R$ 0.02 · 1.5000/USDC")

	r.Handle(t.Context(), SetTotal, string(TotalHidden))
	require.False(t, r.Views()[0].HasTotal)
	hidden := Render(View{Providers: r.Views()})
	require.True(t, strings.HasPrefix(hidden, "**** · 1.5000/USDC\n---\nShow total in menu bar |"))
	require.NotContains(t, hidden, "Estimated monthly total:")
	require.NotContains(t, hidden, "Enter a positive amount")
}

func testPlugin(t *testing.T) Plugin {
	t.Helper()
	return Plugin{
		ConfigDir: t.TempDir(),
		CacheDir:  t.TempDir(),
		Now:       func() time.Time { return time.Unix(100, 0) },
	}
}
