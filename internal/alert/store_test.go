package alert

import (
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"testing"

	"github.com/stretchr/testify/require"
)

func TestStore_ShouldPersistAndListAlerts(t *testing.T) {
	store := Store{Dir: t.TempDir()}
	alerts := []Alert{
		{
			Direction: Above,
			Target:    "5.8",
			Value:     5.8,
		},
		{
			Direction: Below,
			Target:    "5.6",
			Value:     5.6,
		},
	}

	require.NoError(t, store.Save(alerts))

	require.Equal(t, alerts, store.List())
	data, err := os.ReadFile(filepath.Join(store.Dir, "alerts"))
	require.NoError(t, err)
	require.Equal(t, "above 5.8\nbelow 5.6\n", string(data))
}

func TestStore_ShouldRemoveFileWhenSavingNoAlerts(t *testing.T) {
	store := Store{Dir: t.TempDir()}
	require.NoError(t, store.Save([]Alert{
		{
			Direction: Above,
			Target:    "5.8",
			Value:     5.8,
		},
	}))
	require.FileExists(t, filepath.Join(store.Dir, File))

	require.NoError(t, store.Save(nil))

	require.NoFileExists(t, filepath.Join(store.Dir, File))
	require.Empty(t, store.List())
	require.NoError(t, store.Save(nil))
}

func TestStore_ShouldAddAlertRelativeToPrice(t *testing.T) {
	store := Store{Dir: t.TempDir()}

	require.NoError(t, store.Add(t.Context(), "5.9", 5.74))
	require.NoError(t, store.Add(t.Context(), "5.5", 5.74))

	require.Equal(t, []Alert{
		{
			Direction: Above,
			Target:    "5.9",
			Value:     5.9,
		},
		{
			Direction: Below,
			Target:    "5.5",
			Value:     5.5,
		},
	}, store.List())
}

func TestStore_ShouldRemoveOnlyTheMatchingTarget(t *testing.T) {
	store := Store{Dir: t.TempDir()}
	require.NoError(t, store.Add(t.Context(), "5.9", 5.74))
	require.NoError(t, store.Add(t.Context(), "5.5", 5.74))

	require.NoError(t, store.Remove(t.Context(), Above, "5.9"))

	require.Equal(t, []Alert{
		{
			Direction: Below,
			Target:    "5.5",
			Value:     5.5,
		},
	}, store.List())
}

func TestStore_ShouldClearAllAlerts(t *testing.T) {
	store := Store{Dir: t.TempDir()}
	require.NoError(t, store.Add(t.Context(), "5.9", 5.74))
	require.NoError(t, store.Add(t.Context(), "5.5", 5.74))

	require.NoError(t, store.Clear(t.Context()))

	require.NoFileExists(t, filepath.Join(store.Dir, File))
}

func TestStore_ShouldShowPreviousEditToTheNext(t *testing.T) {
	store := Store{Dir: t.TempDir()}
	var seen [][]Alert

	for range 2 {
		require.NoError(t, store.Edit(t.Context(), func(current []Alert) error {
			seen = append(seen, current)
			return store.Save(Add(current, "5.9", 5.74))
		}))
	}

	require.Equal(t, [][]Alert{
		nil,
		{
			{
				Direction: Above,
				Target:    "5.9",
				Value:     5.9,
			},
		},
	}, seen)
}

func TestStore_ShouldKeepEveryConcurrentAdd(t *testing.T) {
	store := Store{Dir: t.TempDir()}
	const writers = 8
	var group sync.WaitGroup
	for i := range writers {
		group.Go(func() {
			require.NoError(t, store.Add(t.Context(), fmt.Sprintf("5.%d", i+8), 5.5))
		})
	}
	group.Wait()

	require.Len(t, store.List(), writers)
}

func TestStore_ShouldReportWhenTheLockCannotBeTaken(t *testing.T) {
	blocker := filepath.Join(t.TempDir(), "file")
	require.NoError(t, os.WriteFile(blocker, nil, 0o600))
	store := Store{Dir: blocker}

	ran := false
	err := store.Edit(t.Context(), func([]Alert) error {
		ran = true
		return nil
	})

	require.Error(t, err)
	require.False(t, ran)
	require.Error(t, store.Add(t.Context(), "5.9", 5.74))
}

func TestStore_ShouldNotEditWhenTheStoredAlertsCannotBeRead(t *testing.T) {
	store := Store{Dir: t.TempDir()}
	require.NoError(t, os.Mkdir(filepath.Join(store.Dir, File), 0o700))

	err := store.Add(t.Context(), "5.9", 5.74)

	require.Error(t, err)
	require.DirExists(t, filepath.Join(store.Dir, File))
}
