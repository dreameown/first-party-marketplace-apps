package mcp

import (
	"context"
	"encoding/json"
	"errors"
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

type unavailableUpstream struct{}

func (unavailableUpstream) Call(context.Context, Request) (Response, error) {
	return Response{}, errors.New("unavailable")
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

func TestToolsListUsesStableFacadeToolsAndDoesNotExposeUpstreamCatalog(t *testing.T) {
	upstream := &fakeUpstream{response: toolsResponse("ha_get_state", "ha_config_set_yaml", "ha_every_entity_as_tool")}
	proxy := NewProxy(NewHomeAssistantTools(NewPolicy([]string{"ha_get_state", "ha_search_entities", "ha_call_service"}), upstream), fakeWorkflowTools{})

	response := proxy.Handle(context.Background(), Request{JSONRPC: JSONRPCVersion, ID: json.RawMessage("1"), Method: MethodToolsList})

	if response.Error != nil {
		t.Fatalf("unexpected error: %+v", response.Error)
	}
	assertToolNames(t, response, "nexusgen_ha_search_entities", "nexusgen_ha_get_entity", "nexusgen_ha_call_service", "nexusgen_nodered_list_workflows", "nexusgen_nodered_run_workflow")
}

func TestToolsListDoesNotRequireHomeAssistantMCPToBeAvailable(t *testing.T) {
	proxy := NewProxy(NewHomeAssistantTools(NewPolicy([]string{"ha_get_state", "ha_search_entities", "ha_call_service"}), unavailableUpstream{}), fakeWorkflowTools{})

	response := proxy.Handle(context.Background(), Request{JSONRPC: JSONRPCVersion, ID: json.RawMessage("1"), Method: MethodToolsList})

	if response.Error != nil {
		t.Fatalf("unexpected error: %+v", response.Error)
	}
	assertToolNames(t, response, "nexusgen_ha_search_entities", "nexusgen_ha_get_entity", "nexusgen_ha_call_service", "nexusgen_nodered_list_workflows", "nexusgen_nodered_run_workflow")
}

func TestFacadeGetEntityMapsToApprovedUpstreamRequest(t *testing.T) {
	request := Request{
		JSONRPC: JSONRPCVersion,
		ID:      json.RawMessage(`"request-1"`),
		Method:  MethodToolsCall,
		Params:  json.RawMessage(`{"name":"nexusgen_ha_get_entity","arguments":{"entityId":"light.kitchen"}}`),
	}
	upstream := &fakeUpstream{response: Response{JSONRPC: JSONRPCVersion, ID: request.ID, Result: json.RawMessage(`{"content":[]}`)}}
	proxy := NewProxy(NewHomeAssistantTools(NewPolicy([]string{"ha_get_state"}), upstream), fakeWorkflowTools{})

	response := proxy.Handle(context.Background(), request)

	if response.Error != nil {
		t.Fatalf("unexpected error: %+v", response.Error)
	}
	if string(response.Result) != `{"content":[]}` {
		t.Fatalf("result = %s", response.Result)
	}
	want := Request{JSONRPC: JSONRPCVersion, ID: request.ID, Method: MethodToolsCall, Params: json.RawMessage(`{"name":"ha_get_state","arguments":{"entity_id":"light.kitchen"}}`)}
	if !jsonEqual(upstream.request.Params, want.Params) || upstream.request.Method != want.Method {
		t.Fatalf("upstream request changed: got %+v want %+v", upstream.request, want)
	}
}

func TestFacadeSearchEntitiesMapsDeviceClassToApprovedUpstreamRequest(t *testing.T) {
	request := Request{
		JSONRPC: JSONRPCVersion,
		ID:      json.RawMessage(`"request-search"`),
		Method:  MethodToolsCall,
		Params:  json.RawMessage(`{"name":"nexusgen_ha_search_entities","arguments":{"query":"厨房","domain":"light","deviceClass":"light","limit":20}}`),
	}
	upstream := &fakeUpstream{response: Response{JSONRPC: JSONRPCVersion, ID: request.ID, Result: json.RawMessage(`{"content":[]}`)}}
	proxy := NewProxy(NewHomeAssistantTools(NewPolicy([]string{"ha_search_entities"}), upstream), fakeWorkflowTools{})

	response := proxy.Handle(context.Background(), request)

	if response.Error != nil {
		t.Fatalf("unexpected error: %+v", response.Error)
	}
	want := Request{JSONRPC: JSONRPCVersion, ID: request.ID, Method: MethodToolsCall, Params: json.RawMessage(`{"name":"ha_search_entities","arguments":{"query":"厨房","domain":"light","device_class":"light","limit":20}}`)}
	if !jsonEqual(upstream.request.Params, want.Params) || upstream.request.Method != want.Method {
		t.Fatalf("upstream request changed: got %+v want %+v", upstream.request, want)
	}
}

func TestFacadeSearchEntitiesRejectsInvalidArgumentsWithoutCallingUpstream(t *testing.T) {
	upstream := &fakeUpstream{}
	proxy := NewProxy(NewHomeAssistantTools(NewPolicy([]string{"ha_search_entities"}), upstream), fakeWorkflowTools{})

	response := proxy.Handle(context.Background(), Request{
		JSONRPC: JSONRPCVersion,
		ID:      json.RawMessage("1"),
		Method:  MethodToolsCall,
		Params:  json.RawMessage(`{"name":"nexusgen_ha_search_entities","arguments":"bad"}`),
	})

	if response.Error == nil || response.Error.Code != ErrorInvalidParams {
		t.Fatalf("error = %+v", response.Error)
	}
	if upstream.request.Method != "" {
		t.Fatal("invalid search arguments were forwarded upstream")
	}
}

func TestFacadeCallServiceMapsServiceDataToApprovedUpstreamRequest(t *testing.T) {
	request := Request{
		JSONRPC: JSONRPCVersion,
		ID:      json.RawMessage(`"request-2"`),
		Method:  MethodToolsCall,
		Params:  json.RawMessage(`{"name":"nexusgen_ha_call_service","arguments":{"domain":"light","service":"turn_on","target":{"entity_id":"light.kitchen"},"serviceData":{"brightness":120}}}`),
	}
	upstream := &fakeUpstream{response: Response{JSONRPC: JSONRPCVersion, ID: request.ID, Result: json.RawMessage(`{"content":[]}`)}}
	proxy := NewProxy(NewHomeAssistantTools(NewPolicy([]string{"ha_call_service"}), upstream), fakeWorkflowTools{})

	response := proxy.Handle(context.Background(), request)

	if response.Error != nil {
		t.Fatalf("unexpected error: %+v", response.Error)
	}
	want := Request{JSONRPC: JSONRPCVersion, ID: request.ID, Method: MethodToolsCall, Params: json.RawMessage(`{"name":"ha_call_service","arguments":{"domain":"light","service":"turn_on","target":{"entity_id":"light.kitchen"},"service_data":{"brightness":120}}}`)}
	if !jsonEqual(upstream.request.Params, want.Params) || upstream.request.Method != want.Method {
		t.Fatalf("upstream request changed: got %+v want %+v", upstream.request, want)
	}
}

func TestFacadeToolIsRejectedWhenMappedUpstreamToolIsNotAllowed(t *testing.T) {
	upstream := &fakeUpstream{}
	proxy := NewProxy(NewHomeAssistantTools(NewPolicy([]string{"ha_get_state"}), upstream), fakeWorkflowTools{})

	response := proxy.Handle(context.Background(), Request{
		JSONRPC: JSONRPCVersion,
		ID:      json.RawMessage("1"),
		Method:  MethodToolsCall,
		Params:  json.RawMessage(`{"name":"nexusgen_ha_call_service","arguments":{"domain":"light","service":"turn_on"}}`),
	})

	if response.Error == nil || response.Error.Code != ErrorMethodNotFound {
		t.Fatalf("error = %+v", response.Error)
	}
	if upstream.request.Method != "" {
		t.Fatal("unauthorized upstream tool was called")
	}
}

func TestRawUpstreamToolIsRejectedWithoutCallingUpstream(t *testing.T) {
	upstream := &fakeUpstream{}
	proxy := NewProxy(NewHomeAssistantTools(NewPolicy([]string{"ha_get_state"}), upstream), fakeWorkflowTools{})

	response := proxy.Handle(context.Background(), Request{
		JSONRPC: JSONRPCVersion,
		ID:      json.RawMessage("1"),
		Method:  MethodToolsCall,
		Params:  json.RawMessage(`{"name":"ha_get_state","arguments":{}}`),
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

func jsonEqual(a, b json.RawMessage) bool {
	var av any
	var bv any
	if err := json.Unmarshal(a, &av); err != nil {
		return false
	}
	if err := json.Unmarshal(b, &bv); err != nil {
		return false
	}
	return reflect.DeepEqual(av, bv)
}
