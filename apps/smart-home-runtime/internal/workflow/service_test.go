package workflow

import (
	"context"
	"encoding/json"
	"errors"
	"testing"
)

type recordingInvoker struct {
	calls int
}

func (i *recordingInvoker) Invoke(_ context.Context, _ Definition, _ json.RawMessage) (RunResult, error) {
	i.calls++
	return RunResult{Accepted: true}, nil
}

func TestRunRejectsUnknownWorkflow(t *testing.T) {
	_, err := NewService(NewRegistry(), &recordingInvoker{}).Run(context.Background(), RunRequest{WorkflowID: "missing", Input: json.RawMessage(`{}`)})
	if !errors.Is(err, ErrWorkflowNotFound) {
		t.Fatalf("error = %v", err)
	}
}

func TestRunValidatesInputBeforeInvokingNodeRed(t *testing.T) {
	registry := NewRegistry()
	if err := registry.Upsert(Definition{
		ID:          "evening",
		Name:        "Evening scene",
		InputSchema: json.RawMessage(`{"type":"object","properties":{"scene":{"type":"string"}},"required":["scene"]}`),
	}); err != nil {
		t.Fatalf("register: %v", err)
	}
	invoker := &recordingInvoker{}
	_, err := NewService(registry, invoker).Run(context.Background(), RunRequest{WorkflowID: "evening", Input: json.RawMessage(`{}`)})
	if !errors.Is(err, ErrInvalidInput) {
		t.Fatalf("error = %v", err)
	}
	if invoker.calls != 0 {
		t.Fatalf("invoker calls = %d", invoker.calls)
	}
}

func TestRunPassesValidatedInputToNodeRed(t *testing.T) {
	registry := NewRegistry()
	if err := registry.Upsert(Definition{
		ID:          "evening",
		Name:        "Evening scene",
		InputSchema: json.RawMessage(`{"type":"object","properties":{"scene":{"type":"string"}},"required":["scene"]}`),
	}); err != nil {
		t.Fatalf("register: %v", err)
	}
	invoker := &recordingInvoker{}
	result, err := NewService(registry, invoker).Run(context.Background(), RunRequest{WorkflowID: "evening", Input: json.RawMessage(`{"scene":"night"}`)})
	if err != nil || !result.Accepted || invoker.calls != 1 {
		t.Fatalf("result = %+v error = %v calls = %d", result, err, invoker.calls)
	}
}
