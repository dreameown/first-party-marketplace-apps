package runtime

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"nas-jackett-runtime/internal/search"
)

func TestHealthUsesCapabilityContract(t *testing.T) {
	server := NewServer(Config{ServiceName: "jackett-runtime"}, nil)
	rec := httptest.NewRecorder()
	server.handleHealth(rec, httptest.NewRequest(http.MethodGet, "/health", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s", rec.Code, rec.Body.String())
	}
	var payload map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &payload); err != nil {
		t.Fatal(err)
	}
	if got := int(payload["runtimeStatus"].(float64)); got != search.RuntimeStatusReady {
		t.Fatalf("runtimeStatus=%d", got)
	}
	if got := int(payload["capabilityStatus"].(float64)); got != search.CapabilityStatusUnavailable {
		t.Fatalf("capabilityStatus=%d", got)
	}
	if got := int(payload["reasonCode"].(float64)); got != search.CapabilityReasonHealthCheckFailed {
		t.Fatalf("reasonCode=%d", got)
	}
	if _, ok := payload["ok"]; ok {
		t.Fatal("legacy ok field must not be emitted")
	}
}
