package cli

import (
	"path/filepath"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"

	"github.com/fascari/payments-manager/internal/alert"
	"github.com/fascari/payments-manager/internal/locale"
	"github.com/fascari/payments-manager/internal/menu"
	"github.com/fascari/payments-manager/internal/payout/provider"
	"github.com/fascari/payments-manager/internal/settings"
)

func TestRun_ShouldAnswerOnlyKnownProtocols(t *testing.T) {
	runner := New(config(t), Dependencies{})

	require.Contains(t, runner.Run(t.Context(), []string{"--paymentsmanager-json"}, strings.NewReader("")), `"error":"invalid"`)
	require.Contains(t, runner.Run(t.Context(), []string{appFlag}, strings.NewReader("")), `"error":"invalid"`)
	require.Empty(t, runner.Run(t.Context(), []string{"--converter-json"}, strings.NewReader("")))
	require.Empty(t, runner.Run(t.Context(), nil, strings.NewReader("")))
}

func TestApplyCommand_ShouldStoreSettings(t *testing.T) {
	tests := []struct {
		name   string
		action menu.Action
		args   []string
		file   string
		want   string
	}{
		{
			name:   "should store Portuguese",
			action: menu.ActionSetLanguage,
			args:   []string{string(locale.Portuguese)},
			file:   "lang",
			want:   "pt\n",
		},
		{
			name:   "should store a supported interval",
			action: menu.ActionSetInterval,
			args:   []string{"5m"},
			file:   "interval",
			want:   "5m\n",
		},
		{
			name:   "should hide the total",
			action: menu.SetTotal,
			args:   []string{string(settings.TotalHidden)},
			file:   "total-visibility",
			want:   "hide",
		},
		{
			name:   "should select the USD rate",
			action: menu.SetDisplay,
			args:   []string{string(menu.DisplayUSD)},
			file:   "display",
			want:   "usd",
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			cfg := config(t)
			runner := New(cfg, Dependencies{})

			require.NoError(t, runner.applyCommand(t.Context(), tt.action, tt.args))

			require.Equal(t, tt.want, readState(t, filepath.Join(cfg.ConfigDir, tt.file)))
		})
	}
}

func TestApplyCommand_ShouldRejectBadInput(t *testing.T) {
	tests := []struct {
		name   string
		action menu.Action
		args   []string
		want   error
	}{
		{
			name:   "should reject an unsupported language",
			action: menu.ActionSetLanguage,
			args:   []string{"fr"},
			want:   settings.ErrInvalid,
		},
		{
			name:   "should reject an unsupported interval",
			action: menu.ActionSetInterval,
			args:   []string{"7m"},
			want:   settings.ErrInvalid,
		},
		{
			name:   "should reject an unknown provider",
			action: menu.SetDisplay,
			args:   []string{"nomad"},
			want:   settings.ErrInvalid,
		},
		{
			name:   "should reject a command it does not run",
			action: menu.About,
			want:   errUnknownCommand,
		},
		{
			name:   "should reject an alert removal without its target",
			action: menu.ActionRemoveAlert,
			args:   []string{"above"},
			want:   errMissingArgs,
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			cfg := config(t)
			runner := New(cfg, Dependencies{})

			require.ErrorIs(t, runner.applyCommand(t.Context(), tt.action, tt.args), tt.want)

			require.NoDirExists(t, cfg.ConfigDir)
		})
	}
}

func TestApplyCommand_ShouldSelectKnownProvider(t *testing.T) {
	cfg := config(t)
	source := provider.Source{
		Details: provider.Details{ID: "higlobe", Currency: "USDC"},
	}
	runner := New(cfg, Dependencies{providers: []provider.Source{source}})

	require.NoError(t, runner.applyCommand(t.Context(), menu.SetDisplay, []string{"higlobe"}))

	require.Equal(t, "higlobe", readState(t, filepath.Join(cfg.ConfigDir, "display")))
}

func TestApplyCommand_ShouldRemoveAndClearAlerts(t *testing.T) {
	cfg := config(t)
	runner := New(cfg, Dependencies{})
	path := filepath.Join(cfg.ConfigDir, alert.File)
	writeState(t, path, "above 5.8\nbelow 5.6\n")

	require.NoError(t, runner.applyCommand(t.Context(), menu.ActionRemoveAlert, []string{"above", "5.8"}))
	require.Equal(t, "below 5.6\n", readState(t, path))

	require.NoError(t, runner.applyCommand(t.Context(), menu.ActionClearAlerts, nil))
	require.NoFileExists(t, path)
}
