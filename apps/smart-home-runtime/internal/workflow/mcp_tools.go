package workflow

import (
	"context"
	"encoding/json"
	"errors"

	"nas-smart-home-runtime/internal/mcp"
)

const (
	ToolListWorkflows = "nexusgen_nodered_list_workflows"
	ToolRunWorkflow   = "nexusgen_nodered_run_workflow"
)

type MCPTools struct {
	service *Service
}

func NewMCPTools(service *Service) MCPTools {
	return MCPTools{service: service}
}

func (t MCPTools) ListTools() []mcp.Tool {
	return []mcp.Tool{
		{
			Name:        ToolListWorkflows,
			Description: "List Node-RED workflows explicitly published for AI execution.",
			InputSchema: json.RawMessage(`{"type":"object","properties":{}}`),
		},
		{
			Name:        ToolRunWorkflow,
			Description: "Run one explicitly published Node-RED workflow.",
			InputSchema: json.RawMessage(`{"type":"object","properties":{"workflowId":{"type":"string"},"input":{"type":"object"}},"required":["workflowId","input"]}`),
		},
	}
}

func (t MCPTools) Call(ctx context.Context, toolName string, arguments json.RawMessage) (json.RawMessage, *mcp.Error) {
	switch toolName {
	case ToolListWorkflows:
		definitions, err := t.service.List(ctx)
		if err != nil {
			return nil, &mcp.Error{Code: mcp.ErrorInternal, Message: "workflow registry is unavailable"}
		}
		return toolResult(definitions)
	case ToolRunWorkflow:
		var request RunRequest
		if err := json.Unmarshal(arguments, &request); err != nil {
			return nil, &mcp.Error{Code: mcp.ErrorInvalidParams, Message: "invalid workflow request"}
		}
		result, err := t.service.Run(ctx, request)
		if err != nil {
			if errors.Is(err, ErrWorkflowNotFound) || errors.Is(err, ErrInvalidInput) {
				return nil, &mcp.Error{Code: mcp.ErrorInvalidParams, Message: err.Error()}
			}
			return nil, &mcp.Error{Code: mcp.ErrorInternal, Message: "workflow execution failed"}
		}
		return toolResult(result)
	default:
		return nil, &mcp.Error{Code: mcp.ErrorMethodNotFound, Message: "tool is not available"}
	}
}

func toolResult(value any) (json.RawMessage, *mcp.Error) {
	encoded, err := json.Marshal(value)
	if err != nil {
		return nil, &mcp.Error{Code: mcp.ErrorInternal, Message: "encode workflow result"}
	}
	result, err := json.Marshal(map[string]any{
		"content": []map[string]string{{"type": "text", "text": string(encoded)}},
	})
	if err != nil {
		return nil, &mcp.Error{Code: mcp.ErrorInternal, Message: "encode mcp result"}
	}
	return result, nil
}
