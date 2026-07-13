package mcp

import (
	"context"
	"encoding/json"
	"reflect"
	"testing"
)

type fakeUpstream struct {
	response Response
	request  Request
}

func (f *fakeUpstream) Call(_ context.Context, request Request) (Response, error) {
	f.request = request
	return f.response, nil
}

type fakeWorkflowTools struct{}

func (fakeWorkflowTools) ListTools() []Tool {
	return []Tool{
		{Name: "nexusgen_nodered_list_workflows"},
		{Name: "nexusgen_nodered_run_workflow"},
	}
}

func (fakeWorkflowTools) Call(_ context.Context, _ string, _ json.RawMessage) (json.RawMessage, *Error) {
	return nil, &Error{Code: ErrorMethodNotFound, Message: "not implemented"}
}

func TestToolsListFiltersHiddenUpstreamToolsAndAddsWorkflowTools(t *testing.T) {
	upstream := &fakeUpstream{response: toolsResponse("ha_get_state", "ha_config_set_yaml")}
	proxy := NewProxy(NewPolicy([]string{"ha_get_state"}), upstream, fakeWorkflowTools{})

	response := proxy.Handle(context.Background(), Request{JSONRPC: JSONRPCVersion, ID: json.RawMessage("1"), Method: MethodToolsList})

	if response.Error != nil {
		t.Fatalf("unexpected error: %+v", response.Error)
	}
	assertToolNames(t, response, "ha_get_state", "nexusgen_nodered_list_workflows", "nexusgen_nodered_run_workflow")
}

func TestApprovedToolPreservesUpstreamRequestAndResponse(t *testing.T) {
	request := Request{
		JSONRPC: JSONRPCVersion,
		ID:      json.RawMessage(`"request-1"`),
		Method:  MethodToolsCall,
		Params:  json.RawMessage(`{"name":"ha_get_state","arguments":{"entity_id":"light.kitchen"}}`),
	}
	upstream := &fakeUpstream{response: Response{JSONRPC: JSONRPCVersion, ID: request.ID, Result: json.RawMessage(`{"content":[]}`)}}
	proxy := NewProxy(NewPolicy([]string{"ha_get_state"}), upstream, fakeWorkflowTools{})

	response := proxy.Handle(context.Background(), request)

	if response.Error != nil {
		t.Fatalf("unexpected error: %+v", response.Error)
	}
	if string(response.Result) != `{"content":[]}` {
		t.Fatalf("result = %s", response.Result)
	}
	if !reflect.DeepEqual(upstream.request, request) {
		t.Fatalf("upstream request changed: got %+v want %+v", upstream.request, request)
	}
}

func TestHiddenToolIsRejectedWithoutCallingUpstream(t *testing.T) {
	upstream := &fakeUpstream{}
	proxy := NewProxy(NewPolicy([]string{"ha_get_state"}), upstream, fakeWorkflowTools{})

	response := proxy.Handle(context.Background(), Request{
		JSONRPC: JSONRPCVersion,
		ID:      json.RawMessage("1"),
		Method:  MethodToolsCall,
		Params:  json.RawMessage(`{"name":"ha_config_set_yaml","arguments":{}}`),
	})

	if response.Error == nil || response.Error.Code != ErrorMethodNotFound {
		t.Fatalf("error = %+v", response.Error)
	}
	if upstream.request.Method != "" {
		t.Fatal("hidden tool was forwarded upstream")
	}
}

func toolsResponse(names ...string) Response {
	tools := make([]Tool, 0, len(names))
	for _, name := range names {
		tools = append(tools, Tool{Name: name})
	}
	payload, err := json.Marshal(ToolsListResult{Tools: tools})
	if err != nil {
		panic(err)
	}
	return Response{JSONRPC: JSONRPCVersion, ID: json.RawMessage("1"), Result: payload}
}

func assertToolNames(t *testing.T, response Response, want ...string) {
	t.Helper()
	var result ToolsListResult
	if err := json.Unmarshal(response.Result, &result); err != nil {
		t.Fatalf("decode tools: %v", err)
	}
	got := make([]string, 0, len(result.Tools))
	for _, tool := range result.Tools {
		got = append(got, tool.Name)
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("tools = %#v want %#v", got, want)
	}
}
