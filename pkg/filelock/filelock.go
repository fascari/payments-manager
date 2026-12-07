package filelock

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"syscall"
	"time"
)

const pollInterval = 25 * time.Millisecond

// Lock returns a file whose Close releases the lock.
func Lock(path string) (*os.File, error) {
	return acquire(path, syscall.LOCK_EX)
}

// LockContext gives up when ctx ends, so a stuck holder cannot wedge the caller.
func LockContext(ctx context.Context, path string) (*os.File, error) {
	file, err := open(path)
	if err != nil {
		return nil, err
	}
	for {
		err := syscall.Flock(int(file.Fd()), syscall.LOCK_EX|syscall.LOCK_NB)
		if err == nil {
			return file, nil
		}
		if !errors.Is(err, syscall.EWOULDBLOCK) {
			_ = file.Close()
			return nil, err
		}
		select {
		case <-ctx.Done():
			_ = file.Close()
			return nil, ctx.Err()
		case <-time.After(pollInterval):
		}
	}
}

func acquire(path string, how int) (*os.File, error) {
	file, err := open(path)
	if err != nil {
		return nil, err
	}
	if err := syscall.Flock(int(file.Fd()), how); err != nil {
		_ = file.Close()
		return nil, err
	}
	return file, nil
}

func open(path string) (*os.File, error) {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return nil, err
	}
	return os.OpenFile(path, os.O_CREATE|os.O_RDWR, 0o600)
}
