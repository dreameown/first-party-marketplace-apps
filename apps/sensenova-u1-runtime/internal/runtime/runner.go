package runtime

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

const (
	TaskKindT2I     = 1
	TaskKindEditing = 2
	TaskKindVQA     = 3
)

type Runner struct {
	cfg   Config
	store *Store
	mu    sync.Mutex
	wake  chan struct{}
}

func NewRunner(cfg Config, store *Store) *Runner {
	return &Runner{
		cfg:   cfg,
		store: store,
		wake:  make(chan struct{}, 1),
	}
}

func (r *Runner) Start(ctx context.Context) {
	go func() {
		for {
			select {
			case <-ctx.Done():
				return
			case <-r.wake:
				r.drain(ctx)
			}
		}
	}()
	r.Notify()
}

func (r *Runner) Notify() {
	select {
	case r.wake <- struct{}{}:
	default:
	}
}

func (r *Runner) drain(ctx context.Context) {
	if !r.mu.TryLock() {
		return
	}
	defer r.mu.Unlock()
	for {
		select {
		case <-ctx.Done():
			return
		default:
		}
		task, err := r.store.NextQueuedTask()
		if err != nil {
			return
		}
		r.runTask(ctx, task)
	}
}

func (r *Runner) runTask(parent context.Context, task Task) {
	logFile, err := os.OpenFile(task.LogPath, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o644)
	if err != nil {
		_ = r.store.Finish(task.ID, TaskFailed, 0, err.Error())
		return
	}
	defer logFile.Close()

	timeout := time.Duration(task.TimeoutSeconds) * time.Second
	ctx := parent
	cancel := func() {}
	if timeout > 0 {
		ctx, cancel = context.WithTimeout(parent, timeout)
	}
	defer cancel()

	var lastStatus TaskStatus = TaskFailed
	var lastReturnCode int
	var lastErrText string
	profiles := r.executionProfiles(task)
	for index, profile := range profiles {
		if index > 0 {
			_, _ = fmt.Fprintf(logFile, "\n[sensenova-u1-runtime] retrying task on %s after previous device failed\n", profile.Device)
			if task.OutputPath != "" {
				_ = os.Remove(task.OutputPath)
			}
		}
		status, returnCode, errText := r.runCommand(ctx, task, profile, logFile)
		lastStatus = status
		lastReturnCode = returnCode
		lastErrText = errText
		if status == TaskSucceeded || status == TaskTimeout {
			break
		}
	}
	_ = r.store.Finish(task.ID, lastStatus, lastReturnCode, lastErrText)
}

func (r *Runner) runCommand(ctx context.Context, task Task, profile executionProfile, logFile *os.File) (TaskStatus, int, string) {
	args, err := r.commandArgs(task, profile)
	if err != nil {
		return TaskFailed, 0, err.Error()
	}
	cmd := exec.CommandContext(ctx, args[0], args[1:]...)
	cmd.Dir = r.cfg.SenseNovaHome
	cmd.Stdout = logFile
	cmd.Stderr = logFile
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}

	if err := cmd.Start(); err != nil {
		return TaskFailed, 0, err.Error()
	}
	_ = r.store.MarkRunning(task.ID, cmd.Process.Pid)

	err = cmd.Wait()
	returnCode := 0
	if cmd.ProcessState != nil {
		returnCode = cmd.ProcessState.ExitCode()
	}
	if ctx.Err() == context.DeadlineExceeded {
		return TaskTimeout, returnCode, ctx.Err().Error()
	}
	if err != nil {
		return TaskFailed, returnCode, err.Error()
	}
	if task.OutputPath != "" {
		if _, statErr := os.Stat(task.OutputPath); statErr != nil {
			return TaskFailed, returnCode, fmt.Sprintf("expected output missing: %s", task.OutputPath)
		}
	}
	return TaskSucceeded, returnCode, ""
}

func (r *Runner) commandArgs(task Task, profile executionProfile) ([]string, error) {
	switch task.Kind {
	case TaskKindT2I:
		args := []string{
			r.cfg.PythonBin,
			r.cfg.T2IScript,
			"--model_path", r.cfg.BaseModelPath,
			"--vram_mode", r.cfg.VRAMMode,
			"--device", profile.Device,
			"--dtype", profileDType(profile, r.cfg.DType),
			"--attn_backend", r.cfg.AttnBackend,
			"--prompt", task.Prompt,
			"--output", task.OutputPath,
			"--width", strconv.Itoa(task.Width),
			"--height", strconv.Itoa(task.Height),
			"--num_steps", strconv.Itoa(task.Steps),
			"--cfg_scale", "1.0",
			"--cfg_norm", "none",
			"--timestep_shift", "3.0",
			"--seed", strconv.Itoa(task.Seed),
		}
		return r.withModelFormatArgs(args), nil
	case TaskKindEditing:
		if task.InputImage == "" {
			return nil, fmt.Errorf("input_image is required for editing")
		}
		args := []string{
			r.cfg.PythonBin,
			r.cfg.EditingScript,
			"--model_path", r.cfg.BaseModelPath,
			"--vram_mode", r.cfg.VRAMMode,
			"--device", profile.Device,
			"--dtype", profileDType(profile, r.cfg.DType),
			"--attn_backend", r.cfg.AttnBackend,
			"--prompt", task.Prompt,
			"--image", task.InputImage,
			"--output", task.OutputPath,
			"--num_steps", strconv.Itoa(task.Steps),
			"--cfg_scale", "1.0",
			"--img_cfg_scale", "1.0",
			"--cfg_norm", "none",
			"--timestep_shift", "3.0",
			"--seed", strconv.Itoa(task.Seed),
		}
		return r.withModelFormatArgs(args), nil
	case TaskKindVQA:
		if task.InputImage == "" {
			return nil, fmt.Errorf("input_image is required for vqa")
		}
		args := []string{
			r.cfg.PythonBin,
			r.cfg.VQAScript,
			"--model_path", r.cfg.BaseModelPath,
			"--vram_mode", r.cfg.VRAMMode,
			"--device", profile.Device,
			"--dtype", profileDType(profile, r.cfg.DType),
			"--attn_backend", r.cfg.AttnBackend,
			"--image", task.InputImage,
			"--question", task.Prompt,
			"--output", task.OutputPath,
		}
		return r.withModelFormatArgs(args), nil
	default:
		return nil, fmt.Errorf("unknown task kind: %d", task.Kind)
	}
}

func profileDType(profile executionProfile, fallback string) string {
	if strings.TrimSpace(profile.DType) != "" {
		return profile.DType
	}
	return fallback
}

func (r *Runner) withModelFormatArgs(args []string) []string {
	if ModelFormat(r.cfg.ModelFormat) != ModelFormatGGUF {
		return args
	}
	return append(args, "--gguf_checkpoint", r.cfg.GGUFPath)
}

func TaskOutputPath(cfg Config, id string, suffix string) string {
	if suffix == "" {
		suffix = ".png"
	}
	return filepath.Join(cfg.OutputDir, id+suffix)
}
