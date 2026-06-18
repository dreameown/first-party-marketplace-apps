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
	baseURL    string
	apiKeyFunc func() (string, error)
	http       *http.Client
}

type HTTPStatusError struct {
	StatusCode int
	Body       string
}

func (e HTTPStatusError) Error() string {
	return fmt.Sprintf("jackett api failed: status=%d body=%s", e.StatusCode, e.Body)
}

func NewClient(baseURL string, apiKeyFunc func() (string, error)) (*Client, error) {
	trimmedBase := strings.TrimRight(strings.TrimSpace(baseURL), "/")
	if trimmedBase == "" {
		return nil, errors.New("jackett base url is empty")
	}
	if apiKeyFunc == nil {
		return nil, errors.New("jackett api key provider is empty")
	}
	return &Client{
		baseURL:    trimmedBase,
		apiKeyFunc: apiKeyFunc,
		http: &http.Client{
			Timeout: 30 * time.Second,
		},
	}, nil
}

func (c *Client) apiKey() (string, error) {
	key, err := c.apiKeyFunc()
	if err != nil {
		return "", err
	}
	trimmed := strings.TrimSpace(key)
	if trimmed == "" {
		return "", errors.New("jackett api key is empty")
	}
	return trimmed, nil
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
	apiKey, err := c.apiKey()
	if err != nil {
		return SearchResponse{}, err
	}
	params := url.Values{}
	params.Set("apikey", apiKey)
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
		return SearchResponse{}, HTTPStatusError{StatusCode: resp.StatusCode, Body: string(body)}
	}
	var payload SearchResponse
	if err := json.Unmarshal(body, &payload); err != nil {
		return SearchResponse{}, err
	}
	return payload, nil
}

func (c *Client) Indexers(ctx context.Context) ([]Indexer, error) {
	endpoint := fmt.Sprintf("%s/api/v2.0/indexers", c.baseURL)
	requestURL, err := url.Parse(endpoint)
	if err != nil {
		return nil, err
	}
	apiKey, err := c.apiKey()
	if err != nil {
		return nil, err
	}
	params := url.Values{}
	params.Set("apikey", apiKey)
	requestURL.RawQuery = params.Encode()

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, requestURL.String(), nil)
	if err != nil {
		return nil, err
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		return nil, err
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, HTTPStatusError{StatusCode: resp.StatusCode, Body: string(body)}
	}
	var payload []Indexer
	if err := json.Unmarshal(body, &payload); err != nil {
		return nil, err
	}
	return payload, nil
}
