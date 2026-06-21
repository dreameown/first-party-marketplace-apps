package runtime

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func validConfig() Config {
	return Config{
		ServiceName:        "sensenova-u1-runtime",
		SocketPath:         "/run/nas/sensenova-u1/runtime.sock",
		RegistrySocketPath: "/run/nas/service-registry.sock",
		WorkspaceRoot:      "/workspace",
		ModelRoot:          "/models/sensenova-u1",
		StateDBPath:        "/state/tasks/tasks.sqlite",
		LogDir:             "/state/logs",
		OutputDir:          "/workspace/outputs",
		PythonBin:          "/usr/local/bin/sensenova-python",
		SenseNovaHome:      "/runtime/SenseNova-U1",
		T2IScript:          "/runtime/SenseNova-U1/examples/t2i/inference.py",
		EditingScript:      "/runtime/SenseNova-U1/examples/editing/inference.py",
		VQAScript:          "/runtime/SenseNova-U1/examples/vqa/inference.py",
		ModelFormat:        int(ModelFormatGGUF),
		BaseModelPath:      "/models/sensenova-u1/base",
		GGUFPath:           "/models/sensenova-u1/gguf/model.gguf",
		RuntimeSourcePath:  "/runtime/SenseNova-U1",
		DefaultWidth:       2048,
		DefaultHeight:      2048,
		DefaultSteps:       8,
		DefaultSeed:        42,
		DefaultTimeoutSec:  0,
		Device:             "cpu",
		DType:              "bfloat16",
		AttnBackend:        "sdpa",
		VRAMMode:           "balanced",
		DevicePolicy:       int(DevicePolicyGPUOnly),
		GPUDevice:          "cuda",
		GPUDType:           "bfloat16",
	}
}

func TestConfigAllowsStateOutsideWorkspace(t *testing.T) {
	cfg := validConfig()
	if err := cfg.Validate(); err != nil {
		t.Fatalf("Validate() error = %v", err)
	}
}

func TestConfigRejectsStateInsideWorkspace(t *testing.T) {
	cfg := validConfig()
	cfg.StateDBPath = "/workspace/state/tasks.sqlite"
	err := cfg.Validate()
	if err == nil {
		t.Fatal("Validate() expected error")
	}
	if !strings.Contains(err.Error(), "state_db_path") {
		t.Fatalf("Validate() error = %v", err)
	}
}

func TestConfigRequiresGGUFPath(t *testing.T) {
	cfg := validConfig()
	cfg.GGUFPath = ""
	err := cfg.Validate()
	if err == nil {
		t.Fatal("Validate() expected error")
	}
	if !strings.Contains(err.Error(), "gguf_path") {
		t.Fatalf("Validate() error = %v", err)
	}
}

func TestConfigAllowsDirectFormatWithoutGGUFPath(t *testing.T) {
	cfg := validConfig()
	cfg.ModelFormat = int(ModelFormatDirect)
	cfg.GGUFPath = ""
	if err := cfg.Validate(); err != nil {
		t.Fatalf("Validate() error = %v", err)
	}
}

func TestLoadConfigDefaultsToGGUFFormat(t *testing.T) {
	cfg := validConfig()
	cfg.ModelFormat = 0
	path := filepath.Join(t.TempDir(), "runtime.json")
	raw, err := json.Marshal(cfg)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, raw, 0o644); err != nil {
		t.Fatal(err)
	}
	loaded, err := LoadConfig(path)
	if err != nil {
		t.Fatal(err)
	}
	if loaded.ModelFormat != int(ModelFormatGGUF) {
		t.Fatalf("ModelFormat=%d", loaded.ModelFormat)
	}
}

func TestConfigRejectsUnknownModelFormat(t *testing.T) {
	cfg := validConfig()
	cfg.ModelFormat = 99
	err := cfg.Validate()
	if err == nil {
		t.Fatal("Validate() expected error")
	}
	if !strings.Contains(err.Error(), "unsupported model_format") {
		t.Fatalf("Validate() error = %v", err)
	}
}

func TestLoadConfigDefaultsDevicePolicy(t *testing.T) {
	cfg := validConfig()
	cfg.DevicePolicy = 0
	cfg.GPUDevice = ""
	path := filepath.Join(t.TempDir(), "runtime.json")
	raw, err := json.Marshal(cfg)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, raw, 0o644); err != nil {
		t.Fatal(err)
	}
	loaded, err := LoadConfig(path)
	if err != nil {
		t.Fatal(err)
	}
	if loaded.DevicePolicy != int(DevicePolicyGPUOnly) {
		t.Fatalf("DevicePolicy=%d", loaded.DevicePolicy)
	}
	if loaded.GPUDevice != "cuda" {
		t.Fatalf("gpu device=%q", loaded.GPUDevice)
	}
	if loaded.GPUDType != "bfloat16" {
		t.Fatalf("gpu dtype=%q", loaded.GPUDType)
	}
}
