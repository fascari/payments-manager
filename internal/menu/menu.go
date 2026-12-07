package menu

import (
	"cmp"
	"fmt"
	"math"
	"strconv"
	"time"

	"github.com/fascari/payments-manager/internal/alert"
	"github.com/fascari/payments-manager/internal/locale"
	"github.com/fascari/payments-manager/internal/quote"
)

const staleAfter = 15 * time.Minute

type (
	View struct {
		Quote     *quote.Quote
		Reason    string
		Warning   string
		LastOK    time.Time
		Now       time.Time
		Location  *time.Location
		Language  locale.Code
		Alerts    []alert.Alert
		Providers []ProviderView
		Interval  string
	}

	renderer struct {
		s locale.Language
		v View
	}
)

func (r renderer) menu() (Item, []Item) {
	title, details := r.quote()
	items := []Item(details)
	if bar, active := r.paymentsManagerBar(); active {
		title = bar
		items = []Item{
			{
				Text:     r.s.Text(locale.KeyMarketQuote),
				Symbol:   symbolMarket,
				Children: details,
			},
		}
	}
	return title, r.withFooter(items)
}

func (r renderer) quote() (Item, list) {
	if r.v.Quote == nil {
		return r.noQuote()
	}
	q := *r.v.Quote
	price := r.s.Number(q.Price)
	change := r.s.Number(math.Abs(q.ChangePct))
	arrow, style := r.changeIndicator(q.ChangePct, change)
	text := fmt.Sprintf("US$ %s %s %s%%", price, arrow, change)
	if r.v.Reason != "" {
		text += " ⚠"
	}
	return Item{Text: text, Style: style}, r.quoteDetails(q, arrow, change, style)
}

func (r renderer) noQuote() (Item, list) {
	var details list
	details.add(fmt.Sprintf("⚠ %s: %s", r.s.Text(locale.KeyNoQuote), cmp.Or(r.v.Reason, r.s.Text(locale.KeyInvalidCache))), withStyle(StyleWarn))
	details.add(r.s.Text(locale.KeyNoCache))
	return Item{Text: "US$ --.-- ⚠"}, details
}

func (r renderer) quoteDetails(q quote.Quote, arrow, change string, style Style) list {
	price := r.s.Number(q.Price)
	if _, onBar := r.paymentsManagerBar(); onBar {
		price = r.s.Decimal(strconv.FormatFloat(q.Price, 'f', 5, 64))
	}
	var details list
	details.add(fmt.Sprintf("%s: R$ %s", r.s.Text(locale.KeyCurrent), price), withStyle(StyleRate), withSize(sizeRate))
	details.add(fmt.Sprintf("%s: %s %s%%", r.s.Text(locale.KeyChange), arrow, change), withStyle(style))
	details.append(r.value(locale.KeyHigh, q.High, cmp.Or(style, StyleRate)))
	details.append(r.value(locale.KeyLow, q.Low, cmp.Or(style, StyleRate)))
	details.separator()

	age := r.v.Now.Sub(q.Time)
	details.add(fmt.Sprintf("%s: %s (%s)", r.s.Text(locale.KeyUpdated), r.s.Stamp(q.Time, r.v.Location), r.s.Ago(age)))
	details = append(details, r.check(age)...)
	if r.v.Warning != "" {
		details.add("⚠ "+r.v.Warning, withStyle(StyleWarn))
	}
	name, href := q.Source.Attribution()
	details.add(fmt.Sprintf("%s: %s", r.s.Text(locale.KeySource), name), withHref(href))
	return details
}

func (r renderer) value(key locale.Key, amount float64, style Style) Item {
	text := "R$ " + r.s.Number(amount)
	return Item{
		Text:           fmt.Sprintf("%s: %s", r.s.Text(key), text),
		Highlight:      text,
		HighlightStyle: style,
	}
}

func (r renderer) changeIndicator(changePct float64, formatted string) (arrow string, style Style) {
	if formatted == r.s.Number(0) {
		return "•", ""
	}
	if changePct > 0 {
		return "▲", StyleUp
	}
	return "▼", StyleDown
}

func (r renderer) check(age time.Duration) list {
	var lines list
	if r.v.Reason != "" {
		lines.add(fmt.Sprintf("⚠ %s: %s", r.s.Text(locale.KeyStale), r.v.Reason), withStyle(StyleWarn))
		lines.add(fmt.Sprintf("%s: %s (%s)", r.s.Text(locale.KeyLastOK), r.s.Stamp(r.v.LastOK, r.v.Location), r.s.Ago(r.v.Now.Sub(r.v.LastOK))))
		return lines
	}
	lines.add(fmt.Sprintf("%s %s", r.s.Text(locale.KeyChecked), r.v.LastOK.In(r.v.Location).Format(time.TimeOnly)))
	if age > staleAfter {
		silent := fmt.Sprintf(r.s.Text(locale.KeySilent), r.s.Ago(age))
		lines.add(fmt.Sprintf("⚠ %s: %s", r.s.Text(locale.KeyStale), silent), withStyle(StyleWarn))
	}
	return lines
}
