package menu

import (
	"strings"
	"time"

	"github.com/fascari/payments-manager/internal/alert"
	"github.com/fascari/payments-manager/internal/locale"
	"github.com/fascari/payments-manager/internal/payout/provider"
	"github.com/fascari/payments-manager/internal/quote"
)

const (
	testHiglobeID    = "higlobe"
	testCurrencyUSDC = "USDC"
	testProviderID   = "sample"
	testSecondID     = "second"
	testHiglobeName  = "Higlobe"
	testSeparator    = "---"
	testSettings     = "Settings"
	testRate         = "5.5"
)

func silenceView() View {
	now := time.Date(2026, 11, 26, 15, 0, 0, 0, time.UTC)
	return View{
		Quote: new(quote.Quote{
			Source: quote.Yahoo,
			Price:  5.735,
			High:   5.824,
			Low:    5.615,
			Time:   now.Add(-901 * time.Second),
		}),
		LastOK:   now.Add(-30 * time.Second),
		Now:      now,
		Location: time.UTC,
		Interval: "5m",
		Alerts: []alert.Alert{
			{
				Direction: alert.Above,
				Target:    "5.80",
				Value:     5.8,
			},
			{
				Direction: alert.Below,
				Target:    "5.6",
				Value:     5.6,
			},
		},
	}
}

func higlobePortugueseView() View {
	now := time.Date(2026, 11, 27, 16, 17, 0, 0, time.UTC)
	return View{
		Language: locale.Portuguese,
		Interval: "5m",
		Location: time.UTC,
		Providers: []ProviderView{
			{
				Provider: provider.Details{
					ID:       testHiglobeID,
					Name:     testHiglobeName,
					Currency: testCurrencyUSDC,
					Link:     "https://higlobe.com",
				},
				Display:   testHiglobeID,
				Icon:      []byte{1},
				Rate:      "5.51894",
				Checked:   now,
				Total:     827841,
				HasTotal:  true,
				Payments:  2,
				ShowTotal: true,
			},
		},
	}
}

func higlobeMarketView() View {
	now := time.Date(2026, 11, 27, 16, 17, 0, 0, time.UTC)
	return View{
		Quote: new(quote.Quote{
			Source:    quote.Yahoo,
			Price:     5.55,
			High:      5.65,
			Low:       5.45,
			ChangePct: -1.65,
			Time:      now,
		}),
		LastOK:   now,
		Now:      now,
		Location: time.UTC,
		Interval: "5m",
		Providers: []ProviderView{
			{
				Provider: provider.Details{ID: testHiglobeID, Name: testHiglobeName, Currency: testCurrencyUSDC},
				Display:  testHiglobeID,
				Rate:     "5.6",
				Checked:  now,
			},
		},
	}
}

func plainText(v View) string {
	model := BuildModel(v)
	var text strings.Builder
	text.WriteString(model.Title.Text + "\n")
	writeItems(&text, model.Items, 0)
	return text.String()
}

func writeItems(text *strings.Builder, items []Item, depth int) {
	for _, item := range items {
		text.WriteString(strings.Repeat("--", depth))
		if item.Separator {
			text.WriteString(testSeparator + "\n")
			continue
		}
		text.WriteString(item.Text + "\n")
		writeItems(text, item.Children, depth+1)
	}
}

func find(items []Item, match func(Item) bool) (Item, bool) {
	for _, item := range items {
		if match(item) {
			return item, true
		}
		if found, ok := find(item.Children, match); ok {
			return found, true
		}
	}
	return Item{}, false
}

func findText(items []Item, text string) Item {
	item, _ := find(items, func(i Item) bool { return i.Text == text })
	return item
}

func actionsOf(v View) []string {
	var actions []string
	var visit func(items []Item)
	visit = func(items []Item) {
		for _, item := range items {
			if item.Action != "" {
				actions = append(actions, strings.Join(append([]string{string(item.Action)}, item.Args...), " "))
			}
			visit(item.Children)
		}
	}
	visit(BuildModel(v).Items)
	return actions
}
