package main

import (
	"context"
	"flag"
	"log"
	"os/signal"
	"syscall"

	nasruntime "nas-sensenova-u1-runtime/internal/runtime"
)

func main() {
	configPath := flag.String("config", "/etc/nas/sensenova-u1/runtime.json", "typed runtime config path")
	flag.Parse()

	cfg, err := nasruntime.LoadConfig(*configPath)
	if err != nil {
		log.Fatalf("load config: %v", err)
	}
	if err := cfg.EnsureRuntimeDirs(); err != nil {
		log.Fatalf("ensure runtime dirs: %v", err)
	}
	store, err := nasruntime.OpenStore(cfg.StateDBPath)
	if err != nil {
		log.Fatalf("open task store: %v", err)
	}
	defer store.Close()

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	runner := nasruntime.NewRunner(cfg, store)
	runner.Start(ctx)
	server := nasruntime.NewServer(cfg, store, runner)
	if err := server.Serve(ctx); err != nil {
		log.Fatalf("serve: %v", err)
	}
}
