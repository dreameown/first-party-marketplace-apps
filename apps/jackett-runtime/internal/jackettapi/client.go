package jackettapi

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

type Client struct {
	baseURL string
	apiKey  string
	http    *http.Client
}

func NewClient(baseURL, apiKey string) (*Client, error) {
	trimmedBase := strings.TrimRight(strings.TrimSpace(baseURL), "/")
	trimmedKey := strings.TrimSpace(apiKey)
	if trimmedBase == "" {
		return nil, errors.New("jackett base url is empty")
	}
	if trimmedKey == "" {
		return nil, errors.New("jackett api key is empty")
	}
	return &Client{
		baseURL: trimmedBase,
		apiKey:  trimmedKey,
		http: &http.Client{
			Timeout: 30 * time.Second,
		},
	}, nil
}

func (c *Client) Search(ctx context.Context, indexerID, query string) (SearchResponse, error) {
	indexer := strings.TrimSpace(indexerID)
	q := strings.TrimSpace(query)
	if indexer == "" {
		return SearchResponse{}, errors.New("indexer id is empty")
	}
	if q == "" {
		return SearchResponse{}, errors.New("query is empty")
	}
	endpoint := fmt.Sprintf("%s/api/v2.0/indexers/%s/results", c.baseURL, url.PathEscape(indexer))
	requestURL, err := url.Parse(endpoint)
	if err != nil {
		return SearchResponse{}, err
	}
	params := url.Values{}
	params.Set("apikey", c.apiKey)
	params.Set("Query", q)
	requestURL.RawQuery = params.Encode()

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, requestURL.String(), nil)
	if err != nil {
		return SearchResponse{}, err
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return SearchResponse{}, err
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		return SearchResponse{}, err
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return SearchResponse{}, fmt.Errorf("jackett search failed: status=%d body=%s", resp.StatusCode, string(body))
	}
	var payload SearchResponse
	if err := json.Unmarshal(body, &payload); err != nil {
		return SearchResponse{}, err
	}
	return payload, nil
}
