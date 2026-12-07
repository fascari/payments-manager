package cli

import (
	"context"
	"errors"

	"github.com/fascari/payments-manager/internal/alert"
	"github.com/fascari/payments-manager/internal/menu"
	"github.com/fascari/payments-manager/internal/settings"
)

var (
	errUnknownCommand = errors.New("unknown command")
	errMissingArgs    = errors.New("missing command arguments")
)

func (r Runner) applyCommand(ctx context.Context, action menu.Action, args []string) error {
	var value string
	if len(args) > 0 {
		value = args[0]
	}
	switch action {
	case menu.ActionSetInterval:
		return r.settings.SetInterval(value)
	case menu.ActionSetLanguage:
		return r.settings.SetLanguage(value)
	case menu.SetTotal:
		return r.settings.SetTotalVisibility(settings.TotalVisibility(value))
	case menu.SetDisplay:
		return r.setDisplay(value)
	case menu.ActionRemoveAlert:
		if len(args) < 2 {
			return errMissingArgs
		}
		return r.alerts.Remove(ctx, alert.Direction(args[0]), args[1])
	case menu.ActionClearAlerts:
		return r.alerts.Clear(ctx)
	default:
		return errUnknownCommand
	}
}

func (r Runner) setDisplay(id string) error {
	if _, known := r.providers().Lookup(id); !known && id != string(menu.DisplayUSD) {
		return settings.ErrInvalid
	}
	return r.settings.SetDisplay(id)
}
