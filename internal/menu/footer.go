package menu

import (
	"fmt"

	"github.com/fascari/payments-manager/internal/alert"
	"github.com/fascari/payments-manager/internal/locale"
	"github.com/fascari/payments-manager/internal/settings"
)

var languages = [...]struct {
	code locale.Code
	name string
}{
	{
		code: locale.English,
		name: "English",
	},
	{
		code: locale.Portuguese,
		name: "Português",
	},
}

func (r renderer) withFooter(items []Item) []Item {
	menu := list(items)
	if _, onBar := r.paymentsManagerBar(); !onBar && len(r.v.Providers) > 0 {
		menu.separator()
	}
	menu = append(menu, r.providerMenus()...)
	menu.separator()
	menu.add(r.s.Text(locale.KeyRefresh), withSymbol(symbolRefresh), withAction(ActionRefreshNow))
	if open, ok := r.openPaymentsManager(); ok {
		menu.append(open)
	}
	menu.separator()
	menu.append(r.alerts())
	menu.append(r.settings())
	menu.separator()
	menu.add(r.s.Text(locale.KeyAbout), withAction(About), withSymbol(symbolAbout))
	menu.add(r.s.Text(locale.KeyQuit), withAction(ActionQuit))
	return menu
}

func (r renderer) alerts() Item {
	var children list
	for _, a := range r.v.Alerts {
		sign := "≤"
		if a.Direction == alert.Above {
			sign = "≥"
		}
		children.add(fmt.Sprintf("%s R$ %s", sign, r.s.Number(a.Value)), withAction(ActionRemoveAlert, string(a.Direction), a.Target))
	}
	children.add(r.s.Text(locale.KeyAddAlert), withAction(ActionAddAlert))
	if len(r.v.Alerts) > 0 {
		children.add(r.s.Text(locale.KeyClearAlerts), withAction(ActionClearAlerts))
		children.add(r.s.Text(locale.KeyAlertHint), withSize(sizeHint))
	}
	return Item{
		Text:     r.s.Text(locale.KeyAlerts),
		Symbol:   symbolAlerts,
		Children: children,
	}
}

func (r renderer) settings() Item {
	var children list
	if len(r.v.Providers) > 0 {
		children.append(r.displayMenu())
	}
	if selected := r.selectedProvider(); selected.Active() {
		children.append(r.totalVisibility(selected.ShowTotal))
	}
	children.append(r.intervals())
	children.append(r.languages())
	children.add(r.s.Text(locale.KeyLaunchAtLogin), withAction(ActionLaunchAtLogin))
	return Item{
		Text:     r.s.Text(locale.KeySettings),
		Symbol:   symbolSettings,
		Children: children,
	}
}

func (r renderer) intervals() Item {
	var options list
	for _, interval := range settings.Intervals() {
		options.add(intervalLabel(interval), withAction(ActionSetInterval, interval), withChecked(interval == r.v.Interval))
	}
	return Item{
		Text:     r.s.Text(locale.KeyInterval),
		Children: options,
	}
}

func (r renderer) languages() Item {
	var options list
	current := locale.Resolve(r.v.Language)
	for _, language := range languages {
		options.add(language.name, withAction(ActionSetLanguage, string(language.code)), withChecked(language.code == current))
	}
	return Item{
		Text:     r.s.Text(locale.KeyLanguage),
		Children: options,
	}
}
