package mcp

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestHTTPUpstreamPreservesJSONRPCPayload(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, request *http.Request) {
		var payload Request
		if err := json.NewDecoder(request.Body).Decode(&payload); err != nil {
			t.Fatal(err)
		}
		if payload.Method != MethodToolsList {
			t.Fatalf("method = %s", payload.Method)
		}
		_ = json.NewEncoder(w).Encode(Response{JSONRPC: JSONRPCVersion, ID: payload.ID, Result: json.RawMessage(`{"tools":[]}`)})
	}))
	defer server.Close()

	response, err := NewHTTPUpstream(server.URL).Call(context.Background(), Request{JSONRPC: JSONRPCVersion, ID: json.RawMessage("1"), Method: MethodToolsList})

	if err != nil || string(response.Result) != `{"tools":[]}` {
		t.Fatalf("response = %+v error = %v", response, err)
	}
}
