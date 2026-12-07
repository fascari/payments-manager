package menu

import (
	"encoding/json"
	"flag"
	"os"
	"path/filepath"
	"testing"

	"github.com/stretchr/testify/require"

	"github.com/fascari/payments-manager/internal/locale"
)

var update = flag.Bool("update", false, "rewrite the golden files in testdata")

func TestBuildModel_ShouldDescribeQuoteMenu(t *testing.T) {
	requireGolden(t, "model-silence.json", modelJSON(t, silenceView()))
}

func TestBuildModel_ShouldDescribeHiglobeMenu(t *testing.T) {
	requireGolden(t, "model-higlobe.json", modelJSON(t, higlobePortugueseView()))
}

func TestBuildModel_ShouldNestMarketQuoteUnderProvider(t *testing.T) {
	requireGolden(t, "model-market.json", modelJSON(t, higlobeMarketView()))
}

func TestBuildModel_ShouldCarryDialogTextsInMenuLanguage(t *testing.T) {
	portuguese := BuildModel(higlobePortugueseView())
	english := BuildModel(silenceView())

	require.Equal(t, "Avisar quando o USD/BRL chegar a (R$, ex.: 5,80):", portuguese.Texts["alert_prompt"])
	require.Equal(t, "Fechar", portuguese.Texts["about_close"])
	require.Equal(t, "Close", english.Texts["about_close"])
}

func TestBuildModel_ShouldHaveATextForEveryDialogKey(t *testing.T) {
	for _, code := range []locale.Code{locale.English, locale.Portuguese} {
		for _, key := range dialogTextKeys {
			require.NotEqual(t, key, locale.For(code).Text(key), "no %s text for %q", code, key)
		}
	}
}

func titles(items []Item) []string {
	var list []string
	for _, item := range items {
		if item.Separator {
			list = append(list, testSeparator)
			continue
		}
		list = append(list, item.Text)
	}
	return list
}

func TestBuildModel_ShouldGroupSettingsAndEndWithAbout(t *testing.T) {
	model := BuildModel(higlobeMarketView())

	require.Equal(t, []string{
		"Market quote · USD/BRL",
		testHiglobeName,
		testSeparator,
		"Refresh now",
		"Payments Manager…",
		testSeparator,
		"Alerts",
		testSettings,
		testSeparator,
		"About",
		"Quit",
	}, titles(model.Items))
	settings := findText(model.Items, testSettings)
	require.Equal(t, []string{
		"Show in menu bar",
		"Show total in menu bar",
		"Refresh interval",
		"Language",
		"Launch at login",
	}, titles(settings.Children))
	require.Equal(t, ActionLaunchAtLogin, settings.Children[4].Action)
	require.Equal(t, ActionQuit, model.Items[len(model.Items)-1].Action)
}

func TestBuildModel_ShouldKeepQuoteLinesInlineInUSDMode(t *testing.T) {
	model := BuildModel(silenceView())

	list := titles(model.Items)
	require.Equal(t, []string{"Refresh now", testSeparator, "Alerts", testSettings, testSeparator, "About", "Quit"}, list[len(list)-7:])
	require.Contains(t, list, "Day high: R$ 5.82")
}

func TestBuildModel_ShouldCheckConfiguredInterval(t *testing.T) {
	view := silenceView()
	view.Interval = "30s"

	model := BuildModel(view)

	var checked []string
	for _, option := range findText(model.Items, "Refresh interval").Children {
		if option.Checked {
			checked = append(checked, option.Args[0])
		}
	}
	require.Equal(t, []string{"30s"}, checked)
}

func modelJSON(t *testing.T, view View) string {
	t.Helper()
	data, err := json.MarshalIndent(BuildModel(view), "", "  ")
	require.NoError(t, err)
	return string(data) + "\n"
}

func requireGolden(t *testing.T, name, got string) {
	t.Helper()
	path := filepath.Join("testdata", name)
	if *update {
		require.NoError(t, os.WriteFile(path, []byte(got), 0o600))
	}
	want, err := os.ReadFile(path)
	require.NoError(t, err)
	require.Equal(t, string(want), got)
}
