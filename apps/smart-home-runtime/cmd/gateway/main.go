package main

import (
	"context"
	"encoding/json"
	"flag"
	"log"
	"net/http"
	"os/signal"
	"syscall"

	"nas-smart-home-runtime/internal/mcp"
	"nas-smart-home-runtime/internal/runtime"
	"nas-smart-home-runtime/internal/workflow"
)

func main() {
	configPath := flag.String("config", "/config/runtime.json", "runtime config path")
	flag.Parse()
	config, err := runtime.LoadConfig(*configPath)
	if err != nil {
		log.Fatalf("load config: %v", err)
	}
	registry := workflow.NewRegistry()
	workflowTools := workflow.NewMCPTools(workflow.NewService(registry, workflow.NewHTTPInvoker(config.RuntimeSecret)))
	haTools := mcp.NewHomeAssistantTools(
		mcp.NewPolicy([]string{"ha_get_state", "ha_search_entities", "ha_call_service"}),
		mcp.NewHTTPUpstream(config.HAMCPEndpoint),
	)
	proxy := mcp.NewProxy(haTools, workflowTools)
	mcpHandler := http.HandlerFunc(func(writer http.ResponseWriter, request *http.Request) {
		var payload mcp.Request
		if err := json.NewDecoder(request.Body).Decode(&payload); err != nil {
			json.NewEncoder(writer).Encode(mcp.Response{JSONRPC: mcp.JSONRPCVersion, Error: &mcp.Error{Code: mcp.ErrorParse, Message: "invalid json"}})
			return
		}
		writer.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(writer).Encode(proxy.Handle(request.Context(), payload))
	})
	server := runtime.NewServer(config, registry, mcpHandler)
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	if err := server.Serve(ctx); err != nil {
		log.Fatalf("serve: %v", err)
	}
}
