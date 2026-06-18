package appconfig

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strings"
)

type Config struct {
	ServiceName            string `json:"service_name"`
	SocketPath             string `json:"socket_path"`
	RegistrySocketPath     string `json:"registry_socket_path"`
	JackettBaseURL         string `json:"jackett_base_url"`
	JackettConfigFile      string `json:"jackett_config_file"`
	TorrentDownloadBaseURL string `json:"torrent_download_base_url"`
	IndexerID              string `json:"indexer_id"`
	SearchLimit            int    `json:"search_limit"`
	BubbleTemplateID       string `json:"bubble_template_id"`
	BubbleTemplateVersion  int    `json:"bubble_template_version"`
}

func Load(path string) (Config, error) {
	if strings.TrimSpace(path) == "" {
		return Config{}, errors.New("config path is empty")
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return Config{}, err
	}
	var cfg Config
	if err := json.Unmarshal(raw, &cfg); err != nil {
		return Config{}, err
	}
	if err := cfg.Validate(); err != nil {
		return Config{}, err
	}
	return cfg, nil
}

func (c Config) Validate() error {
	required := map[string]string{
		"service_name":              c.ServiceName,
		"socket_path":               c.SocketPath,
		"jackett_base_url":          c.JackettBaseURL,
		"jackett_config_file":       c.JackettConfigFile,
		"torrent_download_base_url": c.TorrentDownloadBaseURL,
		"indexer_id":                c.IndexerID,
		"bubble_template_id":        c.BubbleTemplateID,
	}
	for key, value := range required {
		if strings.TrimSpace(value) == "" {
			return fmt.Errorf("required config field is empty: %s", key)
		}
	}
	if c.SearchLimit <= 0 {
		return errors.New("search_limit must be positive")
	}
	if c.BubbleTemplateVersion <= 0 {
		return errors.New("bubble_template_version must be positive")
	}
	return nil
}

func (c Config) EnsureSocketDir() error {
	socketPath := strings.TrimSpace(c.SocketPath)
	lastSlash := strings.LastIndex(socketPath, "/")
	if lastSlash <= 0 {
		return errors.New("socket_path must include a directory")
	}
	return os.MkdirAll(socketPath[:lastSlash], 0o755)
}
