package menu

import (
	"cmp"
	"encoding/base64"
	"fmt"
	"math"
	"strconv"
	"time"

	"github.com/fascari/payments-manager/internal/payout/provider"
	"github.com/fascari/payments-manager/pkg/swiftbartext"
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

func (r renderer) paymentsManagerBar() (string, string, bool) {
	v := r.selectedProvider()
	if !v.Active() {
		return "", "", false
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
		return text + " ⚠", warnColor, true
	}
	if arrow, style := r.marketDirection(); arrow != "" {
		return text + " :" + arrow + ":", style, true
	}
	return text, "", true
}

func (r renderer) marketDirection() (string, string) {
	q := r.v.Quote
	if q == nil || r.v.Reason != "" || r.v.Now.Sub(q.Time) > staleAfter {
		return "", ""
	}
	change := r.s.Number(math.Abs(q.ChangePct))
	_, color := r.changeIndicator(q.ChangePct, change)
	switch color {
	case upColor:
		return "arrow.up", "sfcolor=#1a7f37,#3fb950"
	case downColor:
		return "arrow.down", "sfcolor=#cf222e,#ff7b72"
	default:
		return "", ""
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

func (r renderer) providers() {
	if len(r.v.Providers) == 0 {
		return
	}
	r.displayMenu()
	for _, view := range r.v.Providers {
		r.paymentsManagerMenu(view)
	}
}

func (r renderer) paymentsManagerMenu(v ProviderView) {
	params := []string(nil)
	if len(v.Icon) > 0 {
		params = append(params, "image="+base64.StdEncoding.EncodeToString(v.Icon))
	}
	r.out.line(v.Provider.Name, params...)
	r.paymentsManagerAction(OpenPaymentsManager, v.Provider.ID, r.s.Text("paymentsmanager_open"))
	if v.Provider.Link != "" {
		r.providerItem(r.s.Text("paymentsmanager_link"), "href="+v.Provider.Link)
	}
	r.out.separator()
	if v.ShowTotal && v.HasTotal && v.Active() {
		r.providerItem(fmt.Sprintf(r.s.Text("paymentsmanager_total"), r.s.Cents(v.Total)))
	}
	r.paymentsManagerStatus(v)
}

func (r renderer) totalVisibility(shown bool) {
	label, icon, value := "show_total", "eye", TotalShown
	if shown {
		label, icon, value = "hide_total", "eye.slash", TotalHidden
	}
	params := command(r.v.Plugin, SetTotal, string(value))
	r.out.line(r.s.Text(label), append(params, "sfimage="+icon, "terminal=false", "refresh=true")...)
}

func (r renderer) paymentsManagerStatus(v ProviderView) {
	if v.Rate == "" {
		if v.Failed {
			r.providerItem(r.s.Text("paymentsmanager_failed"), warnColor)
			r.failedAttempt(v)
			return
		}
		r.providerItem(r.s.Text("paymentsmanager_no_rate"))
		return
	}
	if v.Payments > 0 && !v.HasTotal {
		r.providerItem(fmt.Sprintf(r.s.Text("paymentsmanager_invalid_amount"), v.Provider.Currency), warnColor)
	}
	r.providerItem(fmt.Sprintf(r.s.Text("paymentsmanager_rate"), r.s.Decimal(formatProviderRate(v.Rate)), v.Provider.Currency))
	location := cmp.Or(r.v.Location, time.Local)
	r.providerItem(fmt.Sprintf(r.s.Text("paymentsmanager_checked"), r.s.Stamp(v.Checked, location)))
	if v.Stale {
		r.providerItem(r.s.Text("paymentsmanager_stale"), warnColor)
	}
	if v.Failed {
		r.failedAttempt(v)
	}
}

func formatProviderRate(raw string) string {
	rate, err := strconv.ParseFloat(raw, 64)
	if err != nil {
		return raw
	}
	return strconv.FormatFloat(rate, 'f', 4, 64)
}

func (r renderer) failedAttempt(v ProviderView) {
	if !v.Attempted.IsZero() {
		location := cmp.Or(r.v.Location, time.Local)
		r.providerItem(fmt.Sprintf(r.s.Text("paymentsmanager_attempted"), r.s.Stamp(v.Attempted, location)))
	}
}

func (r renderer) providerItem(label string, params ...string) {
	r.out.line("--"+label, params...)
}

func (r renderer) paymentsManagerAction(action Action, id, label string) {
	params := command(r.v.Plugin, action, id)
	params = append(params, "sfimage=calculator")
	r.providerItem(label, append(params, "terminal=false", "refresh=true")...)
}

func (r renderer) displayMenu() {
	r.out.line(r.s.Text("display"))
	r.displayOption(DisplayUSD, r.s.Text("display_usd"))
	for _, v := range r.v.Providers {
		label := v.Provider.Name + " · " + v.Provider.Currency + "/BRL"
		r.displayOption(Display(v.Provider.ID), label)
	}
}

func (r renderer) displayOption(display Display, label string) {
	params := swiftbartext.Command(r.v.Plugin, string(SetDisplay), string(display))
	active := r.selectedProvider()
	selected := string(display) == active.Provider.ID || (!active.Active() && display == DisplayUSD)
	r.out.line("--"+label, append(params, "terminal=false", "refresh=true", swiftbartext.Checked(selected))...)
}
