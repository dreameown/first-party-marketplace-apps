package mcp

import (
	"context"
	"encoding/json"
)

const (
	JSONRPCVersion      = "2.0"
	MethodToolsList     = "tools/list"
	MethodToolsCall     = "tools/call"
	ErrorParse          = -32700
	ErrorInvalidParams  = -32602
	ErrorMethodNotFound = -32601
	ErrorInternal       = -32603
)

type Request struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id"`
	Method  string          `json:"method"`
	Params  json.RawMessage `json:"params,omitempty"`
}

type Response struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id"`
	Result  json.RawMessage `json:"result,omitempty"`
	Error   *Error          `json:"error,omitempty"`
}

type Error struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

type Tool struct {
	Name        string          `json:"name"`
	Description string          `json:"description,omitempty"`
	InputSchema json.RawMessage `json:"inputSchema,omitempty"`
}

type ToolsListResult struct {
	Tools []Tool `json:"tools"`
}

type toolCallParams struct {
	Name      string          `json:"name"`
	Arguments json.RawMessage `json:"arguments"`
}

type Upstream interface {
	Call(context.Context, Request) (Response, error)
}

type WorkflowTools interface {
	ListTools() []Tool
	Call(context.Context, string, json.RawMessage) (json.RawMessage, *Error)
}

type HATools interface {
	ListTools() []Tool
	Allows(string) bool
	Call(context.Context, Request, string, json.RawMessage) Response
}

type Proxy struct {
	haTools   HATools
	workflows WorkflowTools
}

func NewProxy(haTools HATools, workflows WorkflowTools) *Proxy {
	return &Proxy{haTools: haTools, workflows: workflows}
}

func (p *Proxy) Handle(ctx context.Context, request Request) Response {
	if request.JSONRPC != JSONRPCVersion {
		return errorResponse(request.ID, ErrorInvalidParams, "unsupported jsonrpc version")
	}
	switch request.Method {
	case MethodToolsList:
		return p.listTools(ctx, request)
	case MethodToolsCall:
		return p.callTool(ctx, request)
	default:
		return errorResponse(request.ID, ErrorMethodNotFound, "method not found")
	}
}

func (p *Proxy) listTools(ctx context.Context, request Request) Response {
	_ = ctx
	tools := append(p.haTools.ListTools(), p.workflows.ListTools()...)
	result, err := json.Marshal(ToolsListResult{Tools: tools})
	if err != nil {
		return errorResponse(request.ID, ErrorInternal, "encode tool catalog")
	}
	return Response{JSONRPC: JSONRPCVersion, ID: request.ID, Result: result}
}

func (p *Proxy) callTool(ctx context.Context, request Request) Response {
	var params toolCallParams
	if err := json.Unmarshal(request.Params, &params); err != nil || params.Name == "" {
		return errorResponse(request.ID, ErrorInvalidParams, "tool name is required")
	}
	if p.isWorkflowTool(params.Name) {
		result, callError := p.workflows.Call(ctx, params.Name, params.Arguments)
		if callError != nil {
			return Response{JSONRPC: JSONRPCVersion, ID: request.ID, Error: callError}
		}
		return Response{JSONRPC: JSONRPCVersion, ID: request.ID, Result: result}
	}
	if p.haTools.Allows(params.Name) {
		return p.haTools.Call(ctx, request, params.Name, params.Arguments)
	}
	return errorResponse(request.ID, ErrorMethodNotFound, "tool is not available")
}

func (p *Proxy) isWorkflowTool(toolName string) bool {
	for _, tool := range p.workflows.ListTools() {
		if tool.Name == toolName {
			return true
		}
	}
	return false
}

func errorResponse(id json.RawMessage, code int, message string) Response {
	return Response{JSONRPC: JSONRPCVersion, ID: id, Error: &Error{Code: code, Message: message}}
}
