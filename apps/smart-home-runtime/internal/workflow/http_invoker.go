package workflow

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"time"
)

type HTTPInvoker struct {
	secret string
	client *http.Client
}

func NewHTTPInvoker(secret string) *HTTPInvoker {
	return &HTTPInvoker{secret: secret, client: &http.Client{Timeout: 30 * time.Second}}
}

func (i *HTTPInvoker) Invoke(ctx context.Context, definition Definition, input json.RawMessage) (RunResult, error) {
	body, err := json.Marshal(map[string]json.RawMessage{"input": input})
	if err != nil {
		return RunResult{}, err
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, definition.Endpoint, bytes.NewReader(body))
	if err != nil {
		return RunResult{}, err
	}
	request.Header.Set("Authorization", "Bearer "+i.secret)
	request.Header.Set("Content-Type", "application/json")
	response, err := i.client.Do(request)
	if err != nil {
		return RunResult{}, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusAccepted {
		return RunResult{}, fmt.Errorf("node-red returned status %d", response.StatusCode)
	}
	return RunResult{Accepted: true}, nil
}
