package menu

import (
	"strings"
	"testing"
	"time"

	"github.com/stretchr/testify/require"

	"github.com/fascari/payments-manager/internal/locale"
	"github.com/fascari/payments-manager/internal/payout/provider"
)

func TestMenu_ShouldShowOnlyProviderRateWithoutPayments(t *testing.T) {
	got := plainText(View{
		Language: locale.English,
		Providers: []ProviderView{{
			Provider:  provider.Details{ID: testHiglobeID, Currency: testCurrencyUSDC},
			Display:   testHiglobeID,
			Rate:      "5.53890",
			ShowTotal: true,
		}},
	})

	bar, _, _ := strings.Cut(got, "\n")
	require.Equal(t, "R$ 5.5389/USDC", bar)
}

func TestMenu_ShouldUseSelectedProvidersRate(t *testing.T) {
	const selectedID = "sample-usdc"
	now := time.Date(2026, 11, 27, 16, 17, 0, 0, time.UTC)
	view := View{
		Location: time.UTC, Language: locale.Portuguese,
		Providers: []ProviderView{
			{
				Provider: provider.Details{ID: "sample-usd", Name: "Example USD", Currency: "USD"},
				Display:  selectedID,
				Rate:     "5.41",
				Checked:  now,
			},
			{
				Provider: provider.Details{
					ID: selectedID, Name: "Example USDC", Currency: testCurrencyUSDC, Link: "https://example.com",
				},
				Display:   selectedID,
				Icon:      []byte{1},
				Rate:      "5.51894",
				Checked:   now,
				Total:     827841,
				HasTotal:  true,
				ShowTotal: true,
				Payments:  2,
			},
		},
	}
	got := plainText(view)
	require.Contains(t, got, "≈ R$ 8.278,41 · 5,5189/USDC\n")
	require.NotContains(t, got, "Provedores")
	require.Contains(t, got, "\nExample USD\n")
	require.Contains(t, got, "\nExample USDC\n")
	require.Contains(t, actionsOf(view), "--open-paymentsmanager sample-usdc")
	require.Contains(t, got, "VET: R$ 5,5189/USDC")
	require.Contains(t, got, "Consultada em 27/11/2026 16:17:00")
	require.Contains(t, got, "--Site\n")
	require.NotContains(t, got, "R$ 5.518,94")
}

func TestMenu_ShouldShowFirstFailedAttempt(t *testing.T) {
	attempted := time.Date(2026, 11, 27, 16, 17, 0, 0, time.UTC)
	got := plainText(View{
		Location: time.UTC,
		Providers: []ProviderView{
			{
				Provider:  provider.Details{ID: testProviderID},
				Display:   testProviderID,
				Attempted: attempted,
				Stale:     true,
				Failed:    true,
				Payments:  1,
			},
		},
	})
	require.Contains(t, got, "\n--Last attempt failed at 2026-11-27 16:17:00")
}

func TestMenu_ShouldKeepStaleRateWarning(t *testing.T) {
	got := plainText(View{
		Language: locale.Portuguese,
		Providers: []ProviderView{{
			Provider: provider.Details{ID: testProviderID, Name: "Example", Currency: testCurrencyUSDC},
			Rate:     testRate,
			Stale:    true,
		}},
	})

	require.Contains(t, got, "Cotação desatualizada")
}
