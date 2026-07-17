package mcp

import (
	"context"
	"encoding/json"
)

const (
	ToolHASearchEntities = "nexusgen_ha_search_entities"
	ToolHAGetEntity      = "nexusgen_ha_get_entity"
	ToolHACallService    = "nexusgen_ha_call_service"

	upstreamHASearchEntities = "ha_search_entities"
	upstreamHAGetState       = "ha_get_state"
	upstreamHACallService    = "ha_call_service"
)

type HomeAssistantTools struct {
	policy   Policy
	upstream Upstream
}

func NewHomeAssistantTools(policy Policy, upstream Upstream) HomeAssistantTools {
	return HomeAssistantTools{policy: policy, upstream: upstream}
}

func (t HomeAssistantTools) ListTools() []Tool {
	return []Tool{
		{
			Name:        ToolHASearchEntities,
			Description: "Search Home Assistant entities by text, domain, area, device class, or label before choosing an entity to inspect or control.",
			InputSchema: json.RawMessage(`{"type":"object","properties":{"query":{"type":"string"},"domain":{"type":"string"},"area":{"type":"string"},"deviceClass":{"type":"string"},"label":{"type":"string"},"limit":{"type":"integer","minimum":1,"maximum":100}}}`),
		},
		{
			Name:        ToolHAGetEntity,
			Description: "Get the current state and attributes for one Home Assistant entity.",
			InputSchema: json.RawMessage(`{"type":"object","properties":{"entityId":{"type":"string"}},"required":["entityId"]}`),
		},
		{
			Name:        ToolHACallService,
			Description: "Call one Home Assistant service with an explicit domain, service, target, and service data.",
			InputSchema: json.RawMessage(`{"type":"object","properties":{"domain":{"type":"string"},"service":{"type":"string"},"target":{"type":"object"},"serviceData":{"type":"object"}},"required":["domain","service"]}`),
		},
	}
}

func (t HomeAssistantTools) Call(ctx context.Context, request Request, toolName string, arguments json.RawMessage) Response {
	switch toolName {
	case ToolHASearchEntities:
		normalized, err := normalizeSearchArguments(arguments)
		if err != nil {
			return errorResponse(request.ID, ErrorInvalidParams, "search arguments must be a json object")
		}
		return t.callUpstream(ctx, request, upstreamHASearchEntities, normalized)
	case ToolHAGetEntity:
		normalized, err := normalizeGetEntityArguments(arguments)
		if err != nil {
			return errorResponse(request.ID, ErrorInvalidParams, "entityId is required")
		}
		return t.callUpstream(ctx, request, upstreamHAGetState, normalized)
	case ToolHACallService:
		normalized, err := normalizeCallServiceArguments(arguments)
		if err != nil {
			return errorResponse(request.ID, ErrorInvalidParams, "domain and service are required")
		}
		return t.callUpstream(ctx, request, upstreamHACallService, normalized)
	default:
		return errorResponse(request.ID, ErrorMethodNotFound, "tool is not available")
	}
}

func (t HomeAssistantTools) Allows(toolName string) bool {
	switch toolName {
	case ToolHASearchEntities, ToolHAGetEntity, ToolHACallService:
		return true
	default:
		return false
	}
}

func (t HomeAssistantTools) callUpstream(ctx context.Context, request Request, upstreamName string, arguments json.RawMessage) Response {
	if !t.policy.Allows(upstreamName) {
		return errorResponse(request.ID, ErrorMethodNotFound, "tool is not available")
	}
	params, err := json.Marshal(toolCallParams{Name: upstreamName, Arguments: arguments})
	if err != nil {
		return errorResponse(request.ID, ErrorInternal, "encode upstream request")
	}
	response, err := t.upstream.Call(ctx, Request{
		JSONRPC: request.JSONRPC,
		ID:      request.ID,
		Method:  MethodToolsCall,
		Params:  params,
	})
	if err != nil {
		return errorResponse(request.ID, ErrorInternal, "home assistant mcp is unavailable")
	}
	return response
}

func normalizeSearchArguments(arguments json.RawMessage) (json.RawMessage, error) {
	var input map[string]any
	if err := json.Unmarshal(arguments, &input); err != nil {
		return nil, errInvalidArguments
	}
	out := make(map[string]any, len(input))
	for key, value := range input {
		switch key {
		case "deviceClass":
			out["device_class"] = value
		default:
			out[key] = value
		}
	}
	return marshalArguments(out)
}

func normalizeGetEntityArguments(arguments json.RawMessage) (json.RawMessage, error) {
	var input struct {
		EntityID string `json:"entityId"`
	}
	if err := json.Unmarshal(arguments, &input); err != nil || input.EntityID == "" {
		return nil, errInvalidArguments
	}
	return marshalArguments(map[string]any{"entity_id": input.EntityID})
}

func normalizeCallServiceArguments(arguments json.RawMessage) (json.RawMessage, error) {
	var input struct {
		Domain      string         `json:"domain"`
		Service     string         `json:"service"`
		Target      map[string]any `json:"target"`
		ServiceData map[string]any `json:"serviceData"`
	}
	if err := json.Unmarshal(arguments, &input); err != nil || input.Domain == "" || input.Service == "" {
		return nil, errInvalidArguments
	}
	out := map[string]any{
		"domain":  input.Domain,
		"service": input.Service,
	}
	if input.Target != nil {
		out["target"] = input.Target
	}
	if input.ServiceData != nil {
		out["service_data"] = input.ServiceData
	}
	return marshalArguments(out)
}

func marshalArguments(value any) (json.RawMessage, error) {
	encoded, err := json.Marshal(value)
	if err != nil {
		return nil, err
	}
	return encoded, nil
}

type invalidArgumentsError struct{}

func (invalidArgumentsError) Error() string { return "invalid arguments" }

var errInvalidArguments invalidArgumentsError
