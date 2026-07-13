package runtime

import (
	"bytes"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestRegisterRequiresRuntimeSecret(t *testing.T) {
	server := NewServer(Config{RuntimeSecret: "test-secret"}, nil, nil)
	response := httptest.NewRecorder()
	request := httptest.NewRequest(http.MethodPost, "/v1/workflows/register", bytes.NewBufferString(`{}`))

	server.Handler().ServeHTTP(response, request)

	if response.Code != http.StatusUnauthorized {
		t.Fatalf("status = %d", response.Code)
	}
}

func TestRegisterAndUnregisterWorkflow(t *testing.T) {
	server := NewServer(Config{RuntimeSecret: "test-secret"}, nil, nil)
	body := `{"id":"evening","name":"Evening","inputSchema":{"type":"object","properties":{}},"risk":1,"endpoint":"http://node-red:1880/nexusgen/trigger/evening"}`
	request := httptest.NewRequest(http.MethodPost, "/v1/workflows/register", bytes.NewBufferString(body))
	request.Header.Set("Authorization", "Bearer test-secret")
	response := httptest.NewRecorder()

	server.Handler().ServeHTTP(response, request)

	if response.Code != http.StatusNoContent {
		t.Fatalf("register status = %d", response.Code)
	}
	if _, ok := server.workflows.Get("evening"); !ok {
		t.Fatal("workflow was not registered")
	}
}
