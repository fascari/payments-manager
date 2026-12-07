package alert

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"

	"github.com/fascari/payments-manager/pkg/atomicfile"
	"github.com/fascari/payments-manager/pkg/filelock"
)

const (
	// File and lockFile keep the v1.1.1 names so downgrades share them.
	File     = "alerts"
	lockFile = ".alerts.lock"
)

type Store struct {
	Dir string
}

func (s Store) List() []Alert {
	alerts, _ := s.read()
	return alerts
}

// Save removes the file when alerts is empty.
func (s Store) Save(alerts []Alert) error {
	if len(alerts) > 0 {
		return atomicfile.Write(s.path(File), Lines(alerts))
	}
	err := os.Remove(s.path(File))
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	return err
}

func (s Store) Edit(ctx context.Context, edit func([]Alert) error) error {
	lock, err := filelock.LockContext(ctx, s.path(lockFile))
	if err != nil {
		return fmt.Errorf("locking alerts: %w", err)
	}
	defer func() {
		_ = lock.Close()
	}()
	current, err := s.read()
	if err != nil {
		return fmt.Errorf("reading alerts: %w", err)
	}
	return edit(current)
}

func (s Store) Add(ctx context.Context, target string, price float64) error {
	return s.Edit(ctx, func(current []Alert) error {
		updated := Add(current, target, price)
		if len(updated) == len(current) {
			return nil
		}
		return s.Save(updated)
	})
}

func (s Store) Remove(ctx context.Context, direction Direction, target string) error {
	return s.Edit(ctx, func(current []Alert) error {
		return s.Save(Remove(current, direction, target))
	})
}

func (s Store) Clear(ctx context.Context) error {
	return s.Edit(ctx, func([]Alert) error {
		return s.Save(nil)
	})
}

func (s Store) read() ([]Alert, error) {
	data, err := os.ReadFile(s.path(File))
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return Parse(string(data)), nil
}

func (s Store) path(name string) string {
	return filepath.Join(s.Dir, name)
}
