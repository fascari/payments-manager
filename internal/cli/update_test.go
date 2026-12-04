package cli

import (
	"testing"

	"github.com/stretchr/testify/require"

	"github.com/fascari/payments-manager/internal/locale"
	"github.com/fascari/payments-manager/internal/update"
)

func TestConfirmUpdate_ShouldRejectUnknownVersion(t *testing.T) {
	r := Runner{cfg: Config{Version: "v3.0.0-beta.1"}}
	message := r.confirmUpdate(t.Context(), locale.For(locale.English), update.Release{Tag: "v2.4.0"})
	require.Equal(t, "The installed version cannot be compared with published releases.", message)
}
