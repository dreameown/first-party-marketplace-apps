package runtime

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"nas-smart-home-runtime/internal/workflow"
)

type Server struct {
	config    Config
	workflows *workflow.Registry
	mcp       http.Handler
}

func NewServer(config Config, workflows *workflow.Registry, mcpHandler http.Handler) *Server {
	if workflows == nil {
		workflows = workflow.NewRegistry()
	}
	return &Server{config: config, workflows: workflows, mcp: mcpHandler}
}

func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/status", s.handleStatus)
	mux.HandleFunc("POST /mcp", s.handleMCP)
	mux.HandleFunc("POST /v1/workflows/register", s.handleRegister)
	mux.HandleFunc("POST /v1/workflows/unregister", s.handleUnregister)
	return mux
}

func (s *Server) handleMCP(w http.ResponseWriter, request *http.Request) {
	if s.mcp == nil {
		writeJSON(w, http.StatusServiceUnavailable, map[string]int{"code": 1004})
		return
	}
	s.mcp.ServeHTTP(w, request)
}

func (s *Server) Serve(ctx context.Context) error {
	if err := os.MkdirAll(filepath.Dir(s.config.SocketPath), 0o755); err != nil {
		return err
	}
	_ = os.Remove(s.config.SocketPath)
	listener, err := net.Listen("unix", s.config.SocketPath)
	if err != nil {
		return err
	}
	defer listener.Close()
	if err := os.Chmod(s.config.SocketPath, 0o660); err != nil {
		return err
	}
	server := &http.Server{Handler: s.Handler()}
	go func() {
		<-ctx.Done()
		_ = server.Shutdown(context.Background())
	}()
	return server.Serve(listener)
}

func (s *Server) handleStatus(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]int{"status": 1, "workflow_count": len(s.workflows.List())})
}

func (s *Server) handleRegister(w http.ResponseWriter, request *http.Request) {
	if !s.authorized(request) {
		writeJSON(w, http.StatusUnauthorized, map[string]int{"code": 1001})
		return
	}
	var definition workflow.Definition
	if err := json.NewDecoder(request.Body).Decode(&definition); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]int{"code": 1002})
		return
	}
	if err := s.workflows.Upsert(definition); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]int{"code": 1003})
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) handleUnregister(w http.ResponseWriter, request *http.Request) {
	if !s.authorized(request) {
		writeJSON(w, http.StatusUnauthorized, map[string]int{"code": 1001})
		return
	}
	var payload struct {
		ID string `json:"id"`
	}
	if err := json.NewDecoder(request.Body).Decode(&payload); err != nil || strings.TrimSpace(payload.ID) == "" {
		writeJSON(w, http.StatusBadRequest, map[string]int{"code": 1002})
		return
	}
	s.workflows.Remove(payload.ID)
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) authorized(request *http.Request) bool {
	expected := "Bearer " + s.config.RuntimeSecret
	actual := request.Header.Get("Authorization")
	return s.config.RuntimeSecret != "" && len(actual) == len(expected) && subtle.ConstantTimeCompare([]byte(actual), []byte(expected)) == 1
}

func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}
