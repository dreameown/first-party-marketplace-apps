package main

import (
	"context"
	"flag"
	"log"
	"os/signal"
	"syscall"

	"nas-jackett-runtime/internal/jackettapi"
	"nas-jackett-runtime/internal/runtime"
	"nas-jackett-runtime/internal/search"
)

func main() {
	configPath := flag.String("config", "/config/runtime.json", "runtime config path")
	flag.Parse()

	cfg, err := runtime.LoadConfig(*configPath)
	if err != nil {
		log.Fatalf("load config: %v", err)
	}
	client, err := jackettapi.NewClient(cfg.JackettBaseURL, cfg.JackettAPIKey)
	if err != nil {
		log.Fatalf("create jackett client: %v", err)
	}
	searchService := search.NewService(cfg, client)
	server := runtime.NewServer(cfg, searchService)

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	if err := server.Serve(ctx); err != nil {
		log.Fatalf("serve: %v", err)
	}
}
