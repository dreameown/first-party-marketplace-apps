package runtime

import (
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
		PythonBin:          "/opt/venv/bin/python",
		SenseNovaHome:      "/runtime/SenseNova-U1",
		T2IScript:          "/runtime/SenseNova-U1/examples/t2i/inference.py",
		EditingScript:      "/runtime/SenseNova-U1/examples/editing/inference.py",
		VQAScript:          "/runtime/SenseNova-U1/examples/vqa/inference.py",
		BaseModelPath:      "/models/sensenova-u1/base",
		GGUFPath:           "/models/sensenova-u1/gguf/model.gguf",
		RuntimeSourcePath:  "/runtime/SenseNova-U1",
		DefaultWidth:       2048,
		DefaultHeight:      2048,
		DefaultSteps:       8,
		DefaultSeed:        42,
		DefaultTimeoutSec:  0,
		Device:             "cuda",
		DType:              "bfloat16",
		AttnBackend:        "sdpa",
		VRAMMode:           "balanced",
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
