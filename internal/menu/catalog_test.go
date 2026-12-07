package menu

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/stretchr/testify/require"

	"github.com/fascari/payments-manager/internal/locale"
	"github.com/fascari/payments-manager/internal/payout"
	"github.com/fascari/payments-manager/internal/payout/provider"
	"github.com/fascari/payments-manager/internal/settings"
)

func TestProviders_ShouldMarkTheBarStaleWhenTheRateCannotBeRefreshed(t *testing.T) {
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
	providers := testProviders(t, source)
	selectDisplay(t, providers, testHiglobeID)
	service := providers.Service(source)

	steps := []struct {
		rate string
		want string
	}{
		{
			rate: "5",
			want: "**** · 5.0000/USDC",
		},
		{
			rate: testRate,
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
		bar, _, _ := strings.Cut(plainText(View{Language: locale.English, Providers: providers.Views()}), "\n")
		require.Equal(t, step.want, bar)
	}
}

func TestProviders_ShouldReportTheStoredDisplay(t *testing.T) {
	providers := testProviders(t, provider.Source{
		Details: provider.Details{ID: testHiglobeID, Currency: testCurrencyUSDC},
	})
	selectDisplay(t, providers, testHiglobeID)

	view := providers.Views()[0]

	require.Equal(t, Display(testHiglobeID), view.Display)
	require.True(t, view.Active())
}

func TestProviders_ShouldDefaultDisplayToUSD(t *testing.T) {
	providers := testProviders(t, provider.Source{
		Details: provider.Details{ID: testHiglobeID, Currency: testCurrencyUSDC},
	})

	require.Equal(t, DisplayUSD, providers.Views()[0].Display)
}

func TestProviders_ShouldFindASourceByID(t *testing.T) {
	providers := testProviders(t, provider.Source{
		Details: provider.Details{ID: testHiglobeID, Name: testHiglobeName},
	})

	source, found := providers.Lookup(testHiglobeID)
	_, missing := providers.Lookup("nomad")

	require.True(t, found)
	require.Equal(t, testHiglobeName, source.Name)
	require.False(t, missing)
}

func TestProviders_ShouldShowMonthlyTotalOnlyWhenEnabled(t *testing.T) {
	source := provider.Source{
		Details: provider.Details{ID: testProviderID, Currency: testCurrencyUSDC},
		Fetch: func(context.Context) (string, error) {
			return "1.5", nil
		},
		TrackMonthly: true,
	}
	providers := testProviders(t, source)
	service := providers.Service(source)
	require.False(t, service.RefreshRate(t.Context()).Failed)
	for range 2 {
		_, err := service.EditPayment(payout.PaymentEdit{Amount: "0.01"})
		require.NoError(t, err)
	}

	selectDisplay(t, providers, testProviderID)
	require.False(t, providers.Views()[0].HasTotal)
	require.NotContains(t, plainText(View{Providers: providers.Views()}), "Est. monthly total:")

	showTotal(t, providers, settings.TotalShown)
	view := providers.Views()[0]
	require.True(t, view.HasTotal)
	require.EqualValues(t, 4, view.Total)
	require.Equal(t, 2, view.Payments)
	require.Contains(t, plainText(View{Providers: providers.Views()}), "≈ R$ 0.04 · 1.5000/USDC")
	require.Contains(t, plainText(View{Providers: providers.Views()}), "Est. monthly total: R$ 0.04")

	snapshot, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.NoError(t, service.ChangeMonth(payout.MonthlyChange{
		Token: snapshot.Month.Token, Payment: snapshot.Payments[0],
		Withdrawal: payout.Withdrawal{USD: 1, BRL: new(int64(19))},
	}))
	require.Contains(t, plainText(View{Providers: providers.Views()}), "≈ R$ 0.02 · 1.5000/USDC")

	showTotal(t, providers, settings.TotalHidden)
	require.False(t, providers.Views()[0].HasTotal)
	hidden := plainText(View{Providers: providers.Views()})
	require.True(t, strings.HasPrefix(hidden, "**** · 1.5000/USDC\nMarket quote · USD/BRL\n"))
	require.Contains(t, hidden, "\n--Show total in menu bar\n")
	require.NotContains(t, hidden, "Est. monthly total:")
	require.NotContains(t, hidden, "Enter a positive amount")
}

func TestProviders_ShouldFlagPaymentsThatCannotBeRead(t *testing.T) {
	source := provider.Source{
		Details: provider.Details{ID: testProviderID, Currency: testCurrencyUSDC},
	}
	providers := testProviders(t, source)
	showTotal(t, providers, settings.TotalShown)
	path := filepath.Join(providers.ConfigDir, testProviderID, "payments.json")
	require.NoError(t, os.MkdirAll(filepath.Dir(path), 0o700))
	require.NoError(t, os.WriteFile(path, []byte("{broken"), 0o600))

	view := providers.Views()[0]

	require.False(t, view.HasTotal)
	require.Equal(t, 1, view.Payments)
}

func testProviders(t *testing.T, sources ...provider.Source) Providers {
	t.Helper()
	return Providers{
		ConfigDir: t.TempDir(),
		CacheDir:  t.TempDir(),
		Now: func() time.Time {
			return time.Unix(100, 0)
		},
		Sources: sources,
	}
}

func selectDisplay(t *testing.T, providers Providers, id string) {
	t.Helper()
	require.NoError(t, providers.settings().SetDisplay(id))
}

func showTotal(t *testing.T, providers Providers, value settings.TotalVisibility) {
	t.Helper()
	require.NoError(t, providers.settings().SetTotalVisibility(value))
}
