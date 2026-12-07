package menu

import (
	"cmp"
	"fmt"
	"math"
	"strconv"
	"time"

	"github.com/fascari/payments-manager/internal/locale"
	"github.com/fascari/payments-manager/internal/payout/provider"
	"github.com/fascari/payments-manager/internal/settings"
)

type ProviderView struct {
	Provider  provider.Details
	Icon      []byte
	Display   Display
	Rate      string
	Checked   time.Time
	Attempted time.Time
	Stale     bool
	Failed    bool
	Total     int64
	HasTotal  bool
	ShowTotal bool
	Payments  int
}

func (v ProviderView) Active() bool {
	return v.Provider.ID != "" && string(v.Display) == v.Provider.ID
}

func (r renderer) paymentsManagerBar() (Item, bool) {
	v := r.selectedProvider()
	if !v.Active() {
		return Item{}, false
	}
	text := "R$ —"
	switch {
	case !v.ShowTotal:
		text = "****"
	case v.HasTotal:
		text = "≈ R$ " + r.s.Cents(v.Total)
	}
	if v.Rate != "" {
		formattedRate := r.s.Decimal(formatProviderRate(v.Rate)) + "/" + v.Provider.Currency
		if v.ShowTotal && v.Payments == 0 {
			text = "R$ " + formattedRate
		} else {
			text += " · " + formattedRate
		}
	}
	if v.Stale {
		return Item{
			Text:  text + " ⚠",
			Style: StyleWarn,
		}, true
	}
	return Item{
		Text:  text,
		Trend: r.marketTrend(),
	}, true
}

func (r renderer) marketTrend() Trend {
	q := r.v.Quote
	if q == nil || r.v.Reason != "" || r.v.Now.Sub(q.Time) > staleAfter {
		return ""
	}
	change := r.s.Number(math.Abs(q.ChangePct))
	_, style := r.changeIndicator(q.ChangePct, change)
	switch style {
	case StyleUp:
		return TrendUp
	case StyleDown:
		return TrendDown
	default:
		return ""
	}
}

func (r renderer) selectedProvider() ProviderView {
	for _, view := range r.v.Providers {
		if view.Active() {
			return view
		}
	}
	return ProviderView{}
}

func (r renderer) providerMenus() []Item {
	menus := make([]Item, 0, len(r.v.Providers))
	for _, view := range r.v.Providers {
		menus = append(menus, r.paymentsManagerMenu(view))
	}
	return menus
}

func (r renderer) paymentsManagerMenu(v ProviderView) Item {
	var children list
	if v.Provider.Link != "" {
		children.add(r.s.Text(locale.KeyPaymentsManagerLink), withHref(v.Provider.Link))
		children.separator()
	}
	if v.ShowTotal && v.HasTotal && v.Active() {
		total := "R$ " + r.s.Cents(v.Total)
		children.add(fmt.Sprintf(r.s.Text(locale.KeyPaymentsManagerTotal), total), withHighlight(total, StyleRate))
	}
	children = append(children, r.paymentsManagerStatus(v)...)
	return Item{
		Text:     v.Provider.Name,
		Icon:     v.Icon,
		Children: children,
	}
}

func (r renderer) totalVisibility(shown bool) Item {
	label, icon, value := locale.KeyShowTotal, symbolShow, settings.TotalShown
	if shown {
		label, icon, value = locale.KeyHideTotal, symbolHide, settings.TotalHidden
	}
	return Item{
		Text:   r.s.Text(label),
		Symbol: icon,
		Action: SetTotal,
		Args:   []string{string(value)},
	}
}

func (r renderer) paymentsManagerStatus(v ProviderView) list {
	var lines list
	if v.Rate == "" {
		if v.Failed {
			lines.add(r.s.Text(locale.KeyPaymentsManagerFailed), withStyle(StyleWarn))
			lines = append(lines, r.failedAttempt(v)...)
			return lines
		}
		lines.add(r.s.Text(locale.KeyPaymentsManagerNoRate))
		return lines
	}
	if v.Payments > 0 && !v.HasTotal {
		lines.add(fmt.Sprintf(r.s.Text(locale.KeyPaymentsManagerInvalidAmount), v.Provider.Currency), withStyle(StyleWarn))
	}
	rate := fmt.Sprintf("R$ %s/%s", r.s.Decimal(formatProviderRate(v.Rate)), v.Provider.Currency)
	lines.add(fmt.Sprintf(r.s.Text(locale.KeyPaymentsManagerRate), rate), withHighlight(rate, StyleRate))
	location := cmp.Or(r.v.Location, time.Local)
	lines.add(fmt.Sprintf(r.s.Text(locale.KeyPaymentsManagerChecked), r.s.Stamp(v.Checked, location)))
	if v.Stale {
		lines.add(r.s.Text(locale.KeyPaymentsManagerStale), withStyle(StyleWarn))
	}
	if v.Failed {
		lines = append(lines, r.failedAttempt(v)...)
	}
	return lines
}

func formatProviderRate(raw string) string {
	rate, err := strconv.ParseFloat(raw, 64)
	if err != nil {
		return raw
	}
	return strconv.FormatFloat(rate, 'f', 4, 64)
}

func (r renderer) failedAttempt(v ProviderView) list {
	var lines list
	if !v.Attempted.IsZero() {
		location := cmp.Or(r.v.Location, time.Local)
		lines.add(fmt.Sprintf(r.s.Text(locale.KeyPaymentsManagerAttempted), r.s.Stamp(v.Attempted, location)))
	}
	return lines
}

func (r renderer) openPaymentsManager() (Item, bool) {
	if len(r.v.Providers) == 0 {
		return Item{}, false
	}
	id := cmp.Or(r.selectedProvider().Provider.ID, r.v.Providers[0].Provider.ID)
	return Item{
		Text:   r.s.Text(locale.KeyPaymentsManagerOpen),
		Symbol: symbolOpen,
		Action: OpenPaymentsManager,
		Args:   []string{id},
	}, true
}

func (r renderer) displayMenu() Item {
	options := list{r.displayOption(DisplayUSD, r.s.Text(locale.KeyDisplayUSD))}
	for _, v := range r.v.Providers {
		label := v.Provider.Name + " · " + v.Provider.Currency + "/BRL"
		options.append(r.displayOption(Display(v.Provider.ID), label))
	}
	return Item{
		Text:     r.s.Text(locale.KeyDisplay),
		Children: options,
	}
}

func (r renderer) displayOption(display Display, label string) Item {
	active := r.selectedProvider()
	selected := string(display) == active.Provider.ID || (!active.Active() && display == DisplayUSD)
	return Item{
		Text:    label,
		Action:  SetDisplay,
		Args:    []string{string(display)},
		Checked: selected,
	}
}
