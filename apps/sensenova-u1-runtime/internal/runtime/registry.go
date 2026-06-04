package runtime

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"strings"
	"time"
)

func RegisterService(cfg Config) error {
	if strings.TrimSpace(cfg.RegistrySocketPath) == "" {
		return nil
	}
	body := map[string]any{
		"name":        cfg.ServiceName,
		"socket_path": cfg.SocketPath,
		"meta": map[string]string{
			"component": "ai.sensenova-u1",
			"transport": "unix-http",
		},
	}
	raw, err := json.Marshal(body)
	if err != nil {
		return err
	}
	client := &http.Client{
		Timeout: 3 * time.Second,
		Transport: &http.Transport{
			DialContext: func(_ context.Context, _, _ string) (net.Conn, error) {
			return net.DialTimeout("unix", cfg.RegistrySocketPath, 3*time.Second)
			},
		},
	}
	req, err := http.NewRequest(http.MethodPost, "http://unix/v1/services", bytes.NewReader(raw))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return errors.New("service-registry rejected registration")
	}
	return nil
}
