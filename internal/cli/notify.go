package cli

import (
	"context"
	"os"

	"github.com/fascari/payments-manager/pkg/macosnotify"
)

type (
	systemNotifier struct{}

	logNotifier struct {
		path string
	}
)

func (systemNotifier) Notify(ctx context.Context, message string) error {
	return macosnotify.Notify(ctx, macosnotify.Notification{
		Title: "USD/BRL", Message: message, Sound: "Glass",
	})
}

func (n logNotifier) Notify(_ context.Context, message string) error {
	file, err := os.OpenFile(n.path, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	_, writeErr := file.WriteString(message + "\n")
	closeErr := file.Close()
	if writeErr != nil {
		return writeErr
	}
	return closeErr
}
