package runtime

import (
	"context"
	"encoding/json"
	"net"
	"net/http"
	"os"
	"strings"

	"nas-jackett-runtime/internal/search"
)

type Server struct {
	cfg     Config
	search  *search.Service
}

func NewServer(cfg Config, searchService *search.Service) *Server {
	return &Server{cfg: cfg, search: searchService}
}

func (s *Server) Serve(ctx context.Context) error {
	if err := s.cfg.EnsureSocketDir(); err != nil {
		return err
	}
	_ = os.Remove(s.cfg.SocketPath)
	listener, err := net.Listen("unix", s.cfg.SocketPath)
	if err != nil {
		return err
	}
	defer listener.Close()
	if err := os.Chmod(s.cfg.SocketPath, 0o660); err != nil {
		return err
	}
	if err := RegisterService(s.cfg); err != nil {
		return err
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/health", s.handleHealth)
	mux.HandleFunc("/v1/tools/search", s.handleSearch)
	mux.HandleFunc("/v1/status", s.handleStatus)
	server := &http.Server{Handler: mux}
	go func() {
		<-ctx.Done()
		_ = server.Shutdown(context.Background())
	}()
	return server.Serve(listener)
}

func (s *Server) handleHealth(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":      true,
		"service": s.cfg.ServiceName,
	})
}

func (s *Server) handleStatus(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodPost {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"service": s.cfg.ServiceName,
		"indexer": s.cfg.IndexerID,
		"limit":   s.cfg.SearchLimit,
	})
}

func (s *Server) handleSearch(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	var req search.Request
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json body")
		return
	}
	result, err := s.search.Execute(r.Context(), req)
	if err != nil {
		message := strings.TrimSpace(err.Error())
		if message == "query is required" {
			writeError(w, http.StatusBadRequest, message)
			return
		}
		writeError(w, http.StatusBadGateway, message)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func writeJSON(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}

func writeError(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, map[string]any{
		"error": map[string]any{
			"message": message,
		},
	})
}
