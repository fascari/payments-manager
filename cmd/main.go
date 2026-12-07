package main

import (
	"context"
	"fmt"
	"io"
	"os"
	"os/signal"
	"syscall"

	"github.com/fascari/payments-manager/internal/cli"
)

const versionFlag = "--version"

var version = "dev"

func main() {
	if err := run(os.Args[1:], os.Stdin, os.Stdout); err != nil {
		_, _ = fmt.Fprintln(os.Stderr, "payments-manager:", err)
		os.Exit(1)
	}
}

func run(args []string, stdin io.Reader, stdout io.Writer) error {
	if len(args) > 0 && args[0] == versionFlag {
		_, err := fmt.Fprintln(stdout, version)
		return err
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	cfg, err := cli.ConfigFromEnvironment()
	if err != nil {
		return fmt.Errorf("reading configuration: %w", err)
	}
	cfg.Version = version
	_, err = fmt.Fprint(stdout, cli.New(cfg, cli.DependenciesFromEnvironment()).Run(ctx, args, stdin))
	return err
}
