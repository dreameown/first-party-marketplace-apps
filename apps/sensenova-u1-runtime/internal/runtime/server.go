package runtime

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

type Server struct {
	cfg    Config
	store  *Store
	runner *Runner
}

func NewServer(cfg Config, store *Store, runner *Runner) *Server {
	return &Server{cfg: cfg, store: store, runner: runner}
}

func (s *Server) Serve(ctx context.Context) error {
	_ = os.Remove(s.cfg.SocketPath)
	listener, err := net.Listen("unix", s.cfg.SocketPath)
	if err != nil {
		return err
	}
	defer listener.Close()
	if err := os.Chmod(s.cfg.SocketPath, 0o660); err != nil {
		return err
	}
	_ = RegisterService(s.cfg)
	mux := http.NewServeMux()
	mux.HandleFunc("/health", s.handleHealth)
	mux.HandleFunc("/v1/images/generations", s.handleGeneration)
	mux.HandleFunc("/v1/images/edits", s.handleEditing)
	mux.HandleFunc("/v1/images/vqa", s.handleVQA)
	mux.HandleFunc("/v1/tasks", s.handleTasks)
	mux.HandleFunc("/v1/tasks/", s.handleTask)
	server := &http.Server{Handler: mux}
	go func() {
		<-ctx.Done()
		_ = server.Shutdown(context.Background())
	}()
	return server.Serve(listener)
}

type submitRequest struct {
	Prompt         string `json:"prompt"`
	InputImage     string `json:"input_image"`
	Width          int    `json:"width"`
	Height         int    `json:"height"`
	Steps          int    `json:"steps"`
	Seed           int    `json:"seed"`
	TimeoutSeconds int    `json:"timeout_seconds"`
}

type taskLookupRequest struct {
	TaskID string `json:"task_id"`
}

const (
	capabilityRuntimeReady        = 1
	capabilityStatusAvailable     = 1
	capabilityStatusNotConfigured = 2
	capabilityReasonNone          = 0
	capabilityReasonNoResources   = 4
)

func (s *Server) handleHealth(w http.ResponseWriter, _ *http.Request) {
	modelStatus := s.cfg.ModelStatus()
	runtimeStatus := capabilityRuntimeReady
	capabilityStatus := capabilityStatusAvailable
	reasonCode := capabilityReasonNone
	if modelStatus != ModelReady {
		capabilityStatus = capabilityStatusNotConfigured
		reasonCode = capabilityReasonNoResources
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"service":          s.cfg.ServiceName,
		"runtimeStatus":    runtimeStatus,
		"capabilityStatus": capabilityStatus,
		"reasonCode":       reasonCode,
		"modelFormat":      s.cfg.ModelFormat,
	})
}

func (s *Server) handleGeneration(w http.ResponseWriter, r *http.Request) {
	s.submit(w, r, TaskKindT2I)
}

func (s *Server) handleEditing(w http.ResponseWriter, r *http.Request) {
	s.submit(w, r, TaskKindEditing)
}

func (s *Server) handleVQA(w http.ResponseWriter, r *http.Request) {
	s.submit(w, r, TaskKindVQA)
}

func (s *Server) submit(w http.ResponseWriter, r *http.Request, kind int) {
	if r.Method != http.MethodPost {
		writeError(w, http.StatusMethodNotAllowed, APIErrorBadRequest, "method not allowed", nil)
		return
	}
	modelStatus := s.cfg.ModelStatus()
	if modelStatus != ModelReady {
		writeError(w, http.StatusConflict, APIErrorModelNotReady, "model asset is not ready", map[string]any{
			"model_status": int(modelStatus),
		})
		return
	}
	var req submitRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, APIErrorBadRequest, err.Error(), nil)
		return
	}
	req.Prompt = strings.TrimSpace(req.Prompt)
	if req.Prompt == "" {
		writeError(w, http.StatusBadRequest, APIErrorBadRequest, "prompt is required", nil)
		return
	}
	if kind == TaskKindEditing || kind == TaskKindVQA {
		if strings.TrimSpace(req.InputImage) == "" {
			writeError(w, http.StatusBadRequest, APIErrorBadRequest, "input_image is required", nil)
			return
		}
	}
	id := newTaskID()
	task := Task{
		ID:             id,
		Kind:           kind,
		Status:         TaskQueued,
		CreatedAt:      nowText(),
		UpdatedAt:      nowText(),
		Prompt:         req.Prompt,
		InputImage:     strings.TrimSpace(req.InputImage),
		OutputPath:     TaskOutputPath(s.cfg, id, outputSuffix(kind)),
		Width:          positiveOr(req.Width, s.cfg.DefaultWidth),
		Height:         positiveOr(req.Height, s.cfg.DefaultHeight),
		Steps:          positiveOr(req.Steps, s.cfg.DefaultSteps),
		Seed:           intOr(req.Seed, s.cfg.DefaultSeed),
		TimeoutSeconds: intOr(req.TimeoutSeconds, s.cfg.DefaultTimeoutSec),
		LogPath:        filepath.Join(s.cfg.LogDir, id+".log"),
	}
	if err := s.store.InsertTask(task); err != nil {
		writeError(w, http.StatusInternalServerError, APIErrorRuntime, err.Error(), nil)
		return
	}
	s.runner.Notify()
	writeJSON(w, http.StatusAccepted, map[string]any{"task": task})
}

func (s *Server) handleTasks(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		s.listTasks(w, r)
	case http.MethodPost:
		s.lookupTask(w, r)
	default:
		writeError(w, http.StatusMethodNotAllowed, APIErrorBadRequest, "method not allowed", nil)
	}
}

func (s *Server) listTasks(w http.ResponseWriter, r *http.Request) {
	limit := 30
	if raw := strings.TrimSpace(r.URL.Query().Get("limit")); raw != "" {
		if n, err := strconv.Atoi(raw); err == nil {
			limit = n
		}
	}
	tasks, err := s.store.ListTasks(limit)
	if err != nil {
		writeError(w, http.StatusInternalServerError, APIErrorRuntime, err.Error(), nil)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"tasks": tasks})
}

func (s *Server) lookupTask(w http.ResponseWriter, r *http.Request) {
	var req taskLookupRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, APIErrorBadRequest, err.Error(), nil)
		return
	}
	id := strings.TrimSpace(req.TaskID)
	if id == "" || strings.Contains(id, "/") {
		writeError(w, http.StatusBadRequest, APIErrorBadRequest, "invalid task id", nil)
		return
	}
	task, err := s.store.GetTask(id)
	if err != nil {
		writeError(w, http.StatusNotFound, APIErrorTaskNotFound, "task not found", nil)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"task": task})
}

func (s *Server) handleTask(w http.ResponseWriter, r *http.Request) {
	id := strings.TrimPrefix(r.URL.Path, "/v1/tasks/")
	if id == "" || strings.Contains(id, "/") {
		writeError(w, http.StatusBadRequest, APIErrorBadRequest, "invalid task id", nil)
		return
	}
	switch r.Method {
	case http.MethodGet:
		task, err := s.store.GetTask(id)
		if err != nil {
			writeError(w, http.StatusNotFound, APIErrorTaskNotFound, "task not found", nil)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"task": task})
	default:
		writeError(w, http.StatusMethodNotAllowed, APIErrorBadRequest, "method not allowed", nil)
	}
}

func writeJSON(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}

func writeError(w http.ResponseWriter, status int, code int, message string, extra map[string]any) {
	body := map[string]any{
		"error": map[string]any{
			"code":    code,
			"message": message,
		},
	}
	for k, v := range extra {
		body[k] = v
	}
	writeJSON(w, status, body)
}

func newTaskID() string {
	var b [6]byte
	if _, err := rand.Read(b[:]); err != nil {
		return "sn-" + strconv.FormatInt(time.Now().UnixNano(), 10)
	}
	return "sn-" + time.Now().UTC().Format("20060102-150405") + "-" + hex.EncodeToString(b[:])
}

func positiveOr(value int, def int) int {
	if value > 0 {
		return value
	}
	return def
}

func intOr(value int, def int) int {
	if value != 0 {
		return value
	}
	return def
}

func outputSuffix(kind int) string {
	if kind == TaskKindVQA {
		return ".txt"
	}
	return ".png"
}
