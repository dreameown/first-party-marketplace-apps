package runtime

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

type Config struct {
	ServiceName        string `json:"service_name"`
	SocketPath         string `json:"socket_path"`
	RegistrySocketPath string `json:"registry_socket_path"`
	WorkspaceRoot      string `json:"workspace_root"`
	ModelRoot          string `json:"model_root"`
	StateDBPath        string `json:"state_db_path"`
	LogDir             string `json:"log_dir"`
	OutputDir          string `json:"output_dir"`
	PythonBin          string `json:"python_bin"`
	SenseNovaHome      string `json:"sensenova_home"`
	T2IScript          string `json:"t2i_script"`
	EditingScript      string `json:"editing_script"`
	VQAScript          string `json:"vqa_script"`
	ModelFormat        int    `json:"model_format"`
	BaseModelPath      string `json:"base_model_path"`
	GGUFPath           string `json:"gguf_path,omitempty"`
	RuntimeSourcePath  string `json:"runtime_source_path"`
	DefaultWidth       int    `json:"default_width"`
	DefaultHeight      int    `json:"default_height"`
	DefaultSteps       int    `json:"default_steps"`
	DefaultSeed        int    `json:"default_seed"`
	DefaultTimeoutSec  int    `json:"default_timeout_sec"`
	Device             string `json:"device"`
	DType              string `json:"dtype"`
	AttnBackend        string `json:"attn_backend"`
	VRAMMode           string `json:"vram_mode"`
	DevicePolicy       int    `json:"device_policy"`
	GPUDevice          string `json:"gpu_device"`
	GPUDType           string `json:"gpu_dtype"`
}

func LoadConfig(path string) (Config, error) {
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
	cfg.ApplyDefaults()
	if err := cfg.Validate(); err != nil {
		return Config{}, err
	}
	return cfg, nil
}

func (c *Config) ApplyDefaults() {
	if c.ModelFormat == 0 {
		c.ModelFormat = int(ModelFormatGGUF)
	}
	if c.DevicePolicy == 0 {
		c.DevicePolicy = int(DevicePolicyGPUOnly)
	}
	if strings.TrimSpace(c.GPUDevice) == "" {
		c.GPUDevice = "cuda"
	}
	if strings.TrimSpace(c.GPUDType) == "" {
		c.GPUDType = "bfloat16"
	}
}

func (c Config) Validate() error {
	required := map[string]string{
		"service_name":        c.ServiceName,
		"socket_path":         c.SocketPath,
		"workspace_root":      c.WorkspaceRoot,
		"model_root":          c.ModelRoot,
		"state_db_path":       c.StateDBPath,
		"log_dir":             c.LogDir,
		"output_dir":          c.OutputDir,
		"python_bin":          c.PythonBin,
		"sensenova_home":      c.SenseNovaHome,
		"t2i_script":          c.T2IScript,
		"editing_script":      c.EditingScript,
		"vqa_script":          c.VQAScript,
		"base_model_path":     c.BaseModelPath,
		"runtime_source_path": c.RuntimeSourcePath,
	}
	for key, value := range required {
		if strings.TrimSpace(value) == "" {
			return fmt.Errorf("required config field is empty: %s", key)
		}
	}
	if c.DefaultWidth <= 0 || c.DefaultHeight <= 0 {
		return errors.New("default image dimensions must be positive")
	}
	if c.DefaultSteps <= 0 {
		return errors.New("default_steps must be positive")
	}
	if c.DefaultTimeoutSec < 0 {
		return errors.New("default_timeout_sec must be non-negative")
	}
	switch DevicePolicy(c.DevicePolicy) {
	case DevicePolicyGPUOnly:
	default:
		return fmt.Errorf("unsupported device_policy: %d", c.DevicePolicy)
	}
	switch ModelFormat(c.ModelFormat) {
	case ModelFormatDirect:
	case ModelFormatGGUF:
		if strings.TrimSpace(c.GGUFPath) == "" {
			return fmt.Errorf("required config field is empty: %s", "gguf_path")
		}
	default:
		return fmt.Errorf("unsupported model_format: %d", c.ModelFormat)
	}
	if pathContains(c.WorkspaceRoot, c.StateDBPath) {
		return errors.New("state_db_path must not be inside workspace_root")
	}
	return nil
}

func pathContains(parent string, child string) bool {
	cleanParent := filepath.Clean(parent)
	cleanChild := filepath.Clean(child)
	if cleanParent == "." || cleanChild == "." {
		return false
	}
	if cleanParent == cleanChild {
		return true
	}
	rel, err := filepath.Rel(cleanParent, cleanChild)
	if err != nil {
		return false
	}
	return rel != "." && rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator))
}

func (c Config) EnsureRuntimeDirs() error {
	for _, dir := range []string{
		c.WorkspaceRoot,
		filepath.Dir(c.StateDBPath),
		c.LogDir,
		c.OutputDir,
		filepath.Dir(c.SocketPath),
	} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			return err
		}
	}
	return nil
}

func (c Config) ModelStatus() ModelStatus {
	paths := []string{c.BaseModelPath, c.RuntimeSourcePath}
	if ModelFormat(c.ModelFormat) == ModelFormatGGUF {
		paths = append(paths, c.GGUFPath)
	}
	for _, path := range paths {
		info, err := os.Stat(path)
		if err != nil {
			return ModelMissing
		}
		if info.IsDir() {
			continue
		}
		if info.Size() <= 0 {
			return ModelFailed
		}
	}
	return ModelReady
}
