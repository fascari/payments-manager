package cli

import (
	"path/filepath"
	"testing"

	"github.com/stretchr/testify/require"
)

func TestLogNotifier_ShouldAppendEachMessage(t *testing.T) {
	path := filepath.Join(t.TempDir(), "notify.log")
	notifier := logNotifier{path: path}

	require.NoError(t, notifier.Notify(t.Context(), "first"))
	require.NoError(t, notifier.Notify(t.Context(), "second"))

	require.Equal(t, "first\nsecond\n", readState(t, path))
}

func TestLogNotifier_ShouldReportAnUnwritablePath(t *testing.T) {
	notifier := logNotifier{path: filepath.Join(t.TempDir(), "missing", "notify.log")}

	require.Error(t, notifier.Notify(t.Context(), "message"))
}
