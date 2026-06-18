package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"os"
	"os/signal"
	"strings"
	"syscall"

	"nas-jackett-runtime/internal/jackettapi"
	"nas-jackett-runtime/internal/runtime"
	"nas-jackett-runtime/internal/search"
)

func jackettAPIKeyFromConfig(path string) func() (string, error) {
	return func() (string, error) {
		configPath := strings.TrimSpace(path)
		if configPath == "" {
			return "", fmt.Errorf("jackett_config_file is empty")
		}
		raw, err := os.ReadFile(configPath)
		if err != nil {
			return "", err
		}
		var payload struct {
			APIKey string `json:"APIKey"`
		}
		if err := json.Unmarshal(raw, &payload); err != nil {
			return "", err
		}
		key := strings.TrimSpace(payload.APIKey)
		if key == "" {
			return "", fmt.Errorf("jackett config missing APIKey: %s", configPath)
		}
		return key, nil
	}
}

func main() {
	configPath := flag.String("config", "/config/runtime.json", "runtime config path")
	flag.Parse()

	cfg, err := runtime.LoadConfig(*configPath)
	if err != nil {
		log.Fatalf("load config: %v", err)
	}
	client, err := jackettapi.NewClient(cfg.JackettBaseURL, jackettAPIKeyFromConfig(cfg.JackettConfigFile))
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
