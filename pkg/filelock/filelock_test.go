package filelock

import (
	"context"
	"path/filepath"
	"testing"
	"time"

	"github.com/stretchr/testify/require"
)

func TestLockContext_ShouldGiveUpWhenTheContextEnds(t *testing.T) {
	path := filepath.Join(t.TempDir(), "held.lock")
	held, err := LockContext(t.Context(), path)
	require.NoError(t, err)
	t.Cleanup(func() {
		require.NoError(t, held.Close())
	})
	ctx, cancel := context.WithTimeout(t.Context(), 100*time.Millisecond)
	defer cancel()

	_, err = LockContext(ctx, path)

	require.ErrorIs(t, err, context.DeadlineExceeded)
}

func TestLockContext_ShouldAcquireOnceTheHolderReleases(t *testing.T) {
	path := filepath.Join(t.TempDir(), "held.lock")
	held, err := LockContext(t.Context(), path)
	require.NoError(t, err)
	go func() {
		time.Sleep(100 * time.Millisecond)
		_ = held.Close()
	}()

	second, err := LockContext(t.Context(), path)

	require.NoError(t, err)
	require.NoError(t, second.Close())
}
