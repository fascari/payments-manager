package macosnotify

import (
	"context"
	"os/exec"
)

type Notification struct {
	Title   string
	Message string
	Sound   string
}

func Notify(ctx context.Context, notification Notification) error {
	return exec.CommandContext(ctx, "/usr/bin/osascript",
		"-e", "on run argv",
		"-e", "display notification (item 1 of argv) with title (item 2 of argv) sound name (item 3 of argv)",
		"-e", "end run", notification.Message, notification.Title, notification.Sound).Run()
}
