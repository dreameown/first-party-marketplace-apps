package workflow

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
)

func TestMCPToolsListsPublishedWorkflows(t *testing.T) {
	registry := NewRegistry()
	if err := registry.Upsert(Definition{ID: "evening", Name: "Evening", InputSchema: json.RawMessage(`{"type":"object","properties":{}}`)}); err != nil {
		t.Fatal(err)
	}
	tools := NewMCPTools(NewService(registry, &recordingInvoker{}))

	result, callError := tools.Call(context.Background(), "nexusgen_nodered_list_workflows", json.RawMessage(`{}`))

	if callError != nil || !containsText(result, "evening") {
		t.Fatalf("result = %s error = %+v", result, callError)
	}
}

func TestMCPToolsRunsPublishedWorkflow(t *testing.T) {
	registry := NewRegistry()
	if err := registry.Upsert(Definition{ID: "evening", Name: "Evening", InputSchema: json.RawMessage(`{"type":"object","properties":{}}`)}); err != nil {
		t.Fatal(err)
	}
	invoker := &recordingInvoker{}
	tools := NewMCPTools(NewService(registry, invoker))

	_, callError := tools.Call(context.Background(), "nexusgen_nodered_run_workflow", json.RawMessage(`{"workflowId":"evening","input":{}}`))

	if callError != nil || invoker.calls != 1 {
		t.Fatalf("error = %+v calls = %d", callError, invoker.calls)
	}
}

func containsText(result json.RawMessage, value string) bool {
	return json.Valid(result) && strings.Contains(string(result), value)
}
