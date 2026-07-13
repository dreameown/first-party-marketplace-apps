package runtime

import (
	"encoding/json"
	"os"
)

type Config struct {
	ServiceName        string `json:"service_name"`
	SocketPath         string `json:"socket_path"`
	RegistrySocketPath string `json:"registry_socket_path"`
	RuntimeSecret      string `json:"runtime_secret"`
	HAMCPEndpoint      string `json:"ha_mcp_endpoint"`
}

func LoadConfig(path string) (Config, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return Config{}, err
	}
	var config Config
	if err := json.Unmarshal(raw, &config); err != nil {
		return Config{}, err
	}
	return config, nil
}
