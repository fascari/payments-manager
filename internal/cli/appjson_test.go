package cli

import (
	"encoding/json"
	"path/filepath"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"

	"github.com/fascari/payments-manager/internal/alert"
	"github.com/fascari/payments-manager/internal/menu"
	"github.com/fascari/payments-manager/internal/refresh"
	refreshmocks "github.com/fascari/payments-manager/internal/refresh/mocks"
)

func TestAppJSON_ShouldReportVersionMismatch(t *testing.T) {
	runner := New(config(t), Dependencies{})

	got := runApp(t, runner, `{"version":99,"action":"view"}`)

	require.Equal(t, appResponse{
		Version: appVersion,
		Error:   appVersionMismatch,
	}, got)
}

func TestAppJSON_ShouldRejectInvalidInput(t *testing.T) {
	tests := []struct {
		name  string
		input string
	}{
		{
			name:  "should reject text that is not JSON",
			input: `not json`,
		},
		{
			name:  "should reject an unknown action",
			input: `{"version":1,"action":"explode"}`,
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			runner := New(config(t), Dependencies{})

			got := runApp(t, runner, tt.input)

			require.Equal(t, appResponse{
				Version: appVersion,
				Error:   appInvalid,
			}, got)
		})
	}
}

func TestAppJSON_ShouldViewCachedQuoteWithoutFetching(t *testing.T) {
	cfg := config(t)
	runner := New(cfg, Dependencies{Sources: refreshmocks.NewSources(t)})
	writeState(t, filepath.Join(cfg.CacheDir, refresh.CacheFile), rate(cfg.Now()).Line()+"\n")

	got := runApp(t, runner, `{"version":1,"action":"view"}`)

	require.Empty(t, got.Error)
	require.Equal(t, menu.Item{
		Text:  "US$ 5.74 ▼ 1.62%",
		Style: menu.StyleDown,
	}, got.Model.Title)
	require.Equal(t, "5.74", got.AlertDefault)
}

func TestAppJSON_ShouldRefreshAndNotifyReachedAlertOnce(t *testing.T) {
	runner := reachedAlertRunner(t)

	got := runApp(t, runner, `{"version":1,"action":"refresh"}`)

	require.Empty(t, got.Error)
	require.Equal(t, "US$ 5.74 ▼ 1.62%", got.Model.Title.Text)
	require.NoFileExists(t, filepath.Join(runner.cfg.ConfigDir, alert.File))
}

func TestAppJSON_ShouldApplyListedCommand(t *testing.T) {
	cfg := config(t)
	runner := New(cfg, Dependencies{})

	got := runApp(t, runner, `{"version":1,"action":"do","command":"--set-lang","args":["pt"]}`)

	require.Empty(t, got.Error)
	require.Equal(t, "pt\n", readState(t, filepath.Join(cfg.ConfigDir, "lang")))
	require.Equal(t, "Fechar", got.Model.Texts["about_close"])
}

func TestAppJSON_ShouldReportConfiguredInterval(t *testing.T) {
	runner := New(config(t), Dependencies{})

	initial := runApp(t, runner, `{"version":1,"action":"view"}`)
	changed := runApp(t, runner, `{"version":1,"action":"do","command":"--set-interval","args":["5m"]}`)

	require.Equal(t, "1m", initial.Interval)
	require.Equal(t, "5m", changed.Interval)
}

func TestAppJSON_ShouldRejectUnlistedCommand(t *testing.T) {
	cfg := config(t)
	runner := New(cfg, Dependencies{})

	got := runApp(t, runner, `{"version":1,"action":"do","command":"--about"}`)

	require.Equal(t, appInvalid, got.Error)
	require.Nil(t, got.Model)
}

func TestAppJSON_ShouldAddAlertFromDialogText(t *testing.T) {
	cfg := config(t)
	runner := New(cfg, Dependencies{})
	writeState(t, filepath.Join(cfg.CacheDir, refresh.CacheFile), rate(cfg.Now()).Line()+"\n")

	got := runApp(t, runner, `{"version":1,"action":"alert-add","value":"5,80"}`)

	require.Empty(t, got.Error)
	require.Equal(t, "above 5.8\n", readState(t, filepath.Join(cfg.ConfigDir, alert.File)))
}

func TestAppJSON_ShouldRejectInvalidAlertTarget(t *testing.T) {
	cfg := config(t)
	runner := New(cfg, Dependencies{})
	writeState(t, filepath.Join(cfg.CacheDir, refresh.CacheFile), rate(cfg.Now()).Line()+"\n")

	got := runApp(t, runner, `{"version":1,"action":"alert-add","value":"abc"}`)

	require.Equal(t, appInvalidTarget, got.Error)
	require.NoFileExists(t, filepath.Join(cfg.ConfigDir, alert.File))
}

func TestAppJSON_ShouldRequireRateBeforeAddingAlert(t *testing.T) {
	cfg := config(t)
	runner := New(cfg, Dependencies{})

	got := runApp(t, runner, `{"version":1,"action":"alert-add","value":"5,80"}`)

	require.Equal(t, appNoRate, got.Error)
}

func TestAppJSON_ShouldReportWhenTheStateCannotBeSaved(t *testing.T) {
	cfg := config(t)
	writeState(t, cfg.ConfigDir, "not a directory")
	runner := New(cfg, Dependencies{})

	got := runApp(t, runner, `{"version":1,"action":"do","command":"--set-lang","args":["pt"]}`)

	require.Equal(t, appResponse{
		Version: appVersion,
		Error:   appStateFailure,
	}, got)
}

func runApp(t *testing.T, runner Runner, input string) appResponse {
	t.Helper()
	var got appResponse
	require.NoError(t, json.Unmarshal([]byte(runner.appJSON(t.Context(), strings.NewReader(input))), &got))
	return got
}
