package menu

const (
	ActionSetInterval Action = "--set-interval"
	ActionSetLanguage Action = "--set-lang"
	ActionAddAlert    Action = "--add-alert"
	ActionRemoveAlert Action = "--remove-alert"
	ActionClearAlerts Action = "--clear-alerts"

	OpenConverter Action = "--open-converter"
	SetDisplay    Action = "--set-display"
	SetTotal      Action = "--set-total-visibility"
	About         Action = "--about"

	DisplayUSD Display = "usd"

	TotalShown  TotalVisibility = "show"
	TotalHidden TotalVisibility = "hide"
)

type (
	Action          string
	Display         string
	TotalVisibility string
)
