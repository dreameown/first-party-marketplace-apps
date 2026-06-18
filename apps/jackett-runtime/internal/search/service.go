package search

import (
	"context"
	"encoding/json"
	"fmt"
	"net/url"
	"strings"

	jackett_runtime "nas-jackett-runtime"
	"nas-jackett-runtime/internal/appconfig"
	"nas-jackett-runtime/internal/jackettapi"
)

type Service struct {
	cfg    appconfig.Config
	client *jackettapi.Client
}

func NewService(cfg appconfig.Config, client *jackettapi.Client) *Service {
	return &Service{cfg: cfg, client: client}
}

func (s *Service) bubbleTemplate() json.RawMessage {
	return json.RawMessage(append([]byte(nil), jackett_runtime.BTSearchResultsTemplate...))
}

func (s *Service) Execute(ctx context.Context, req Request) (Response, error) {
	query := strings.TrimSpace(req.Query)
	if query == "" {
		return Response{}, fmt.Errorf("query is required")
	}
	limit := req.Limit
	if limit <= 0 {
		limit = s.cfg.SearchLimit
	}
	indexerID := strings.TrimSpace(req.IndexerID)
	if indexerID == "" {
		indexerID = s.cfg.IndexerID
	}
	payload, err := s.client.Search(ctx, indexerID, query)
	if err != nil {
		return Response{}, err
	}
	items := make([]Item, 0, limit)
	for _, row := range payload.Results {
		if len(items) >= limit {
			break
		}
		item := s.mapResult(row)
		if item.Title == "" || item.SourceURI == "" {
			continue
		}
		items = append(items, item)
	}
	data := BubbleData{
		Query: query,
		Total: len(items),
		Items: items,
	}
	summary := fmt.Sprintf("通过 Jackett 找到 %d 条 BT 资源。", data.Total)
	return Response{
		Bubble: Bubble{
			TemplateID:      s.cfg.BubbleTemplateID,
			TemplateVersion: s.cfg.BubbleTemplateVersion,
			Template:        s.bubbleTemplate(),
			Data:            data,
		},
		ModelSummary: summary,
	}, nil
}

func (s *Service) mapResult(row jackettapi.Result) Item {
	sourceURI := strings.TrimSpace(row.MagnetUri)
	link := normalizeTorrentDownloadURL(row.Link, s.cfg.JackettBaseURL, s.cfg.TorrentDownloadBaseURL)
	if sourceURI == "" {
		sourceURI = link
	}
	id := strings.TrimSpace(row.Guid)
	if id == "" {
		id = sourceURI
	}
	return Item{
		ID:          id,
		Title:       strings.TrimSpace(row.Title),
		Size:        row.Size,
		SizeLabel:   humanSize(row.Size),
		Seeders:     row.Seeders,
		Leechers:    row.Peers,
		Completed:   row.Grabs,
		Indexer:     strings.TrimSpace(row.Tracker),
		Category:    strings.TrimSpace(row.CategoryDesc),
		Magnet:      strings.TrimSpace(row.MagnetUri),
		Link:        link,
		PublishDate: strings.TrimSpace(row.PublishDate),
		SourceURI:   sourceURI,
	}
}

func normalizeTorrentDownloadURL(rawLink, internalBaseURL, publicBaseURL string) string {
	link := strings.TrimSpace(rawLink)
	if link == "" {
		return ""
	}
	parsedLink, err := url.Parse(link)
	if err != nil || parsedLink.Scheme == "" || parsedLink.Host == "" {
		return link
	}
	parsedInternal, err := url.Parse(strings.TrimSpace(internalBaseURL))
	if err != nil || parsedInternal.Scheme == "" || parsedInternal.Host == "" {
		return link
	}
	if !sameURLHost(parsedLink, parsedInternal) {
		return link
	}
	parsedPublic, err := url.Parse(strings.TrimRight(strings.TrimSpace(publicBaseURL), "/"))
	if err != nil || parsedPublic.Scheme == "" || parsedPublic.Host == "" {
		return link
	}
	internalPath := strings.TrimRight(parsedInternal.EscapedPath(), "/")
	linkPath := parsedLink.EscapedPath()
	if internalPath != "" && linkPath != internalPath && !strings.HasPrefix(linkPath, internalPath+"/") {
		return link
	}
	publicPath := strings.TrimRight(parsedPublic.EscapedPath(), "/")
	suffix := strings.TrimPrefix(linkPath, internalPath)
	if suffix == "" {
		suffix = "/"
	}
	parsedPublic.Path = publicPath + suffix
	parsedPublic.RawQuery = parsedLink.RawQuery
	parsedPublic.Fragment = parsedLink.Fragment
	return parsedPublic.String()
}

func sameURLHost(a, b *url.URL) bool {
	return strings.EqualFold(a.Scheme, b.Scheme) && strings.EqualFold(a.Host, b.Host)
}

func humanSize(bytes int64) string {
	if bytes <= 0 {
		return "0 B"
	}
	const unit = 1024
	value := float64(bytes)
	labels := []string{"B", "KB", "MB", "GB", "TB"}
	index := 0
	for value >= unit && index < len(labels)-1 {
		value /= unit
		index++
	}
	return fmt.Sprintf("%.1f %s", value, labels[index])
}
