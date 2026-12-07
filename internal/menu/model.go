package menu

import (
	"github.com/fascari/payments-manager/internal/locale"
)

const (
	symbolMarket   = "chart.line.uptrend.xyaxis"
	symbolRefresh  = "arrow.clockwise"
	symbolAbout    = "info.circle"
	symbolSettings = "gearshape"
	symbolAlerts   = "bell"
	symbolOpen     = "calculator"
	symbolShow     = "eye"
	symbolHide     = "eye.slash"

	sizeRate = 14
	sizeHint = 11

	StyleUp   Style = "up"
	StyleDown Style = "down"
	StyleWarn Style = "warn"
	StyleRate Style = "rate"

	TrendUp   Trend = "up"
	TrendDown Trend = "down"
)

var dialogTextKeys = [...]locale.Key{
	locale.KeyOK,
	locale.KeyCancel,
	locale.KeyAlertPrompt,
	locale.KeyAlertInvalid,
	locale.KeyAlertNoRate,
	locale.KeyAboutVersion,
	locale.KeyAboutClose,
	locale.KeyCheckUpdates,
	locale.KeyUpdateCurrent,
	locale.KeyUpdateUnknown,
	locale.KeyUpdateAvailable,
	locale.KeyUpdateAvailableDev,
	locale.KeyUpdateAccept,
	locale.KeyUpdateCancel,
	locale.KeyUpdateIncompatible,
	locale.KeyUpdateCheckFailed,
	locale.KeyUpdateInstallFailed,
	locale.KeyUpdateInstalled,
}

type (
	Style string
	Trend string

	Item struct {
		Text      string   `json:"text,omitzero"`
		Separator bool     `json:"separator,omitzero"`
		Style     Style    `json:"style,omitzero"`
		Trend     Trend    `json:"trend,omitzero"`
		Size      int      `json:"size,omitzero"`
		Symbol    string   `json:"symbol,omitzero"`
		Icon      []byte   `json:"icon,omitzero"`
		Href      string   `json:"href,omitzero"`
		Action    Action   `json:"action,omitzero"`
		Args      []string `json:"args,omitzero"`
		Checked   bool     `json:"checked,omitzero"`
		Children  []Item   `json:"children,omitzero"`

		// Highlight is a substring of Text.
		Highlight      string `json:"highlight,omitzero"`
		HighlightStyle Style  `json:"highlight_style,omitzero"`
	}

	Model struct {
		Title Item              `json:"title"`
		Items []Item            `json:"items"`
		Texts map[string]string `json:"texts"`
	}

	option func(*Item)
)

func BuildModel(v View) Model {
	r := renderer{
		s: locale.For(v.Language),
		v: v,
	}
	title, items := r.menu()
	texts := make(map[string]string, len(dialogTextKeys))
	for _, key := range dialogTextKeys {
		texts[string(key)] = r.s.Text(key)
	}
	return Model{
		Title: title,
		Items: items,
		Texts: texts,
	}
}

func withStyle(style Style) option {
	return func(i *Item) {
		i.Style = style
	}
}

func withHighlight(text string, style Style) option {
	return func(i *Item) {
		i.Highlight = text
		i.HighlightStyle = style
	}
}

func withSize(size int) option {
	return func(i *Item) {
		i.Size = size
	}
}

func withSymbol(name string) option {
	return func(i *Item) {
		i.Symbol = name
	}
}

func withHref(href string) option {
	return func(i *Item) {
		i.Href = href
	}
}

func withAction(action Action, args ...string) option {
	return func(i *Item) {
		i.Action = action
		i.Args = args
	}
}

func withChecked(checked bool) option {
	return func(i *Item) {
		i.Checked = checked
	}
}
