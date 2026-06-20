package runtime

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

func readyConfig(t *testing.T) Config {
	t.Helper()
	root := t.TempDir()
	cfg := validConfig()
	cfg.BaseModelPath = filepath.Join(root, "base")
	cfg.GGUFPath = filepath.Join(root, "gguf", "model.gguf")
	cfg.RuntimeSourcePath = filepath.Join(root, "runtime-source", "SenseNova-U1")
	if err := os.MkdirAll(cfg.BaseModelPath, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Dir(cfg.GGUFPath), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(cfg.GGUFPath, []byte("model"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(cfg.RuntimeSourcePath, 0o755); err != nil {
		t.Fatal(err)
	}
	return cfg
}

func TestHealthIncludesCapabilityContract(t *testing.T) {
	server := NewServer(readyConfig(t), nil, nil)
	rec := httptest.NewRecorder()
	server.handleHealth(rec, httptest.NewRequest(http.MethodGet, "/health", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s", rec.Code, rec.Body.String())
	}
	var payload map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &payload); err != nil {
		t.Fatal(err)
	}
	if got := int(payload["runtimeStatus"].(float64)); got != capabilityRuntimeReady {
		t.Fatalf("runtimeStatus=%d", got)
	}
	if got := int(payload["capabilityStatus"].(float64)); got != capabilityStatusAvailable {
		t.Fatalf("capabilityStatus=%d", got)
	}
	if got := int(payload["reasonCode"].(float64)); got != capabilityReasonNone {
		t.Fatalf("reasonCode=%d", got)
	}
	if _, ok := payload["ok"]; ok {
		t.Fatal("legacy ok field must not be emitted")
	}
	if _, ok := payload["model_status"]; ok {
		t.Fatal("legacy model_status field must not be emitted")
	}
}
