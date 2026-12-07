package menu

import (
	"testing"

	"github.com/stretchr/testify/require"

	"github.com/fascari/payments-manager/internal/payout/provider"
)

func TestBuildModel_ShouldHighlightValues(t *testing.T) {
	market := BuildModel(higlobeMarketView()).Items
	portuguese := BuildModel(higlobePortugueseView()).Items

	require.Equal(t, Item{
		Text:           "Day high: R$ 5.65",
		Highlight:      "R$ 5.65",
		HighlightStyle: StyleDown,
	}, findText(market, "Day high: R$ 5.65"))
	require.Equal(t, StyleDown, findText(market, "Day low: R$ 5.45").HighlightStyle)
	require.Equal(t, Item{
		Text:           "VET: R$ 5,5189/USDC",
		Highlight:      "R$ 5,5189/USDC",
		HighlightStyle: StyleRate,
	}, findText(portuguese, "VET: R$ 5,5189/USDC"))
	require.Equal(t, "R$ 8.278,41", findText(portuguese, "Total mensal est.: R$ 8.278,41").Highlight)
}

func TestBuildModel_ShouldOfferOnePaymentsManagerItem(t *testing.T) {
	view := higlobePortugueseView()
	view.Providers = append(view.Providers, ProviderView{
		Provider: provider.Details{ID: testSecondID, Name: "Second", Currency: "USD"},
		Display:  testSecondID,
		Rate:     testRate,
	})
	opens := func(v View) []Item {
		var found []Item
		for _, action := range actionsOf(v) {
			if action == string(OpenPaymentsManager)+" "+testSecondID || action == string(OpenPaymentsManager)+" "+testHiglobeID {
				item, _ := find(BuildModel(v).Items, func(i Item) bool { return i.Action == OpenPaymentsManager })
				found = append(found, item)
			}
		}
		return found
	}

	view.Providers[0].Display = testSecondID
	require.Equal(t, []Item{
		{
			Text:   "Payments Manager…",
			Symbol: symbolOpen,
			Action: OpenPaymentsManager,
			Args:   []string{testSecondID},
		},
	}, opens(view), "the provider on the bar is the one the window opens")

	view.Providers[0].Display = DisplayUSD
	view.Providers[1].Display = DisplayUSD
	require.Equal(t, []string{testHiglobeID}, opens(view)[0].Args, "without a provider on the bar the first one opens")
}
