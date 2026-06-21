package runtime

import (
	"slices"
	"testing"
)

func TestRunnerPassesGGUFCheckpoint(t *testing.T) {
	cfg := validConfig()
	cfg.ModelFormat = int(ModelFormatGGUF)
	runner := NewRunner(cfg, nil)
	args, err := runner.commandArgs(Task{
		Kind:       TaskKindT2I,
		Prompt:     "cat",
		OutputPath: "/workspace/outputs/out.png",
		Width:      512,
		Height:     512,
		Steps:      8,
		Seed:       1,
	}, executionProfile{Device: cfg.GPUDevice, DType: cfg.GPUDType})
	if err != nil {
		t.Fatal(err)
	}
	if !slices.Contains(args, "--gguf_checkpoint") {
		t.Fatalf("gguf command must include --gguf_checkpoint: %#v", args)
	}
}

func TestRunnerOmitsGGUFCheckpointForDirectFormat(t *testing.T) {
	cfg := validConfig()
	cfg.ModelFormat = int(ModelFormatDirect)
	cfg.GGUFPath = ""
	runner := NewRunner(cfg, nil)
	args, err := runner.commandArgs(Task{
		Kind:       TaskKindT2I,
		Prompt:     "cat",
		OutputPath: "/workspace/outputs/out.png",
		Width:      512,
		Height:     512,
		Steps:      8,
		Seed:       1,
	}, executionProfile{Device: cfg.GPUDevice, DType: cfg.GPUDType})
	if err != nil {
		t.Fatal(err)
	}
	if slices.Contains(args, "--gguf_checkpoint") {
		t.Fatalf("direct command must not include --gguf_checkpoint: %#v", args)
	}
}

func TestRunnerUsesOnlyGPUForSmallT2I(t *testing.T) {
	cfg := validConfig()
	runner := NewRunner(cfg, nil)
	profiles := runner.executionProfiles(Task{
		Kind:   TaskKindT2I,
		Width:  512,
		Height: 512,
	})
	if len(profiles) != 1 {
		t.Fatalf("profiles=%#v", profiles)
	}
	if profiles[0].Device != "cuda" {
		t.Fatalf("profiles=%#v", profiles)
	}
}

func TestRunnerUsesOnlyGPUForLargeT2I(t *testing.T) {
	cfg := validConfig()
	runner := NewRunner(cfg, nil)
	profiles := runner.executionProfiles(Task{
		Kind:   TaskKindT2I,
		Width:  1024,
		Height: 1024,
	})
	if len(profiles) != 1 || profiles[0].Device != "cuda" {
		t.Fatalf("profiles=%#v", profiles)
	}
}

func TestRunnerCommandUsesProfileDevice(t *testing.T) {
	cfg := validConfig()
	runner := NewRunner(cfg, nil)
	args, err := runner.commandArgs(Task{
		Kind:       TaskKindT2I,
		Prompt:     "cat",
		OutputPath: "/workspace/outputs/out.png",
		Width:      512,
		Height:     512,
		Steps:      8,
		Seed:       1,
	}, executionProfile{Device: cfg.GPUDevice, DType: cfg.GPUDType})
	if err != nil {
		t.Fatal(err)
	}
	if got := argValue(args, "--device"); got != "cuda" {
		t.Fatalf("--device=%q args=%#v", got, args)
	}
	if got := argValue(args, "--dtype"); got != "bfloat16" {
		t.Fatalf("--dtype=%q args=%#v", got, args)
	}
	if got := argValue(args, "--attn_backend"); got != "sdpa" {
		t.Fatalf("--attn_backend=%q args=%#v", got, args)
	}
}

func argValue(args []string, flag string) string {
	for index := 0; index+1 < len(args); index++ {
		if args[index] == flag {
			return args[index+1]
		}
	}
	return ""
}
