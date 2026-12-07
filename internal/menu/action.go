package menu

const (
	ActionSetInterval Action = "--set-interval"
	ActionSetLanguage Action = "--set-lang"
	ActionAddAlert    Action = "--add-alert"
	ActionRemoveAlert Action = "--remove-alert"
	ActionClearAlerts Action = "--clear-alerts"

	OpenPaymentsManager Action = "--open-paymentsmanager"
	SetDisplay          Action = "--set-display"
	SetTotal            Action = "--set-total-visibility"
	About               Action = "--about"

	// ActionRefreshNow is handled by the app itself, as are ActionLaunchAtLogin and ActionQuit.
	ActionRefreshNow    Action = "--refresh-now"
	ActionLaunchAtLogin Action = "--launch-at-login"
	ActionQuit          Action = "--quit"

	DisplayUSD Display = "usd"
)

type (
	Action  string
	Display string
)
