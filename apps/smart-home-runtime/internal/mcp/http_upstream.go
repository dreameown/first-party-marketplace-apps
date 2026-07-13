package mcp

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"time"
)

type HTTPUpstream struct {
	endpoint string
	client   *http.Client
}

func NewHTTPUpstream(endpoint string) *HTTPUpstream {
	return &HTTPUpstream{
		endpoint: strings.TrimRight(endpoint, "/"),
		client:   &http.Client{Timeout: 30 * time.Second},
	}
}

func (u *HTTPUpstream) Call(ctx context.Context, payload Request) (Response, error) {
	body, err := json.Marshal(payload)
	if err != nil {
		return Response{}, err
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, u.endpoint, bytes.NewReader(body))
	if err != nil {
		return Response{}, err
	}
	request.Header.Set("Content-Type", "application/json")
	response, err := u.client.Do(request)
	if err != nil {
		return Response{}, err
	}
	defer response.Body.Close()
	if response.StatusCode < http.StatusOK || response.StatusCode >= http.StatusMultipleChoices {
		return Response{}, fmt.Errorf("home assistant mcp returned status %d", response.StatusCode)
	}
	var result Response
	if err := json.NewDecoder(response.Body).Decode(&result); err != nil {
		return Response{}, err
	}
	return result, nil
}
