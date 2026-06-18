package search

import (
	"encoding/json"
	"testing"

	"nas-jackett-runtime/internal/appconfig"
	"nas-jackett-runtime/internal/jackettapi"
)

func TestMapResultUsesMagnetFirst(t *testing.T) {
	service := NewService(appconfig.Config{SearchLimit: 5, IndexerID: "all"}, nil)
	item := service.mapResult(jackettapi.Result{
		Title:     "Ubuntu",
		Guid:      "guid-1",
		MagnetUri: "magnet:?xt=urn:btih:abc",
		Link:      "https://example.test/torrent",
		Size:      1024,
		Seeders:   10,
		Peers:     2,
		Grabs:     8,
		Tracker:   "Example",
	})
	if item.SourceURI != "magnet:?xt=urn:btih:abc" {
		t.Fatalf("expected magnet source, got %q", item.SourceURI)
	}
	if item.SizeLabel != "1.0 KB" {
		t.Fatalf("unexpected size label: %q", item.SizeLabel)
	}
	if item.Leechers != 2 {
		t.Fatalf("leechers = %d, want 2", item.Leechers)
	}
	if item.Completed != 8 {
		t.Fatalf("completed = %d, want 8", item.Completed)
	}
}

func TestMapResultRewritesInternalJackettDownloadURL(t *testing.T) {
	service := NewService(appconfig.Config{
		SearchLimit:            5,
		IndexerID:              "all",
		JackettBaseURL:         "http://jackett:9117/apps/net.jackett",
		TorrentDownloadBaseURL: "http://net.jackett/apps/net.jackett",
	}, nil)
	item := service.mapResult(jackettapi.Result{
		Title: "Ubuntu",
		Guid:  "guid-1",
		Link:  "http://jackett:9117/apps/net.jackett/dl/indexer-id/path.torrent?jackett_apikey=secret",
	})
	want := "http://net.jackett/apps/net.jackett/dl/indexer-id/path.torrent?jackett_apikey=secret"
	if item.SourceURI != want {
		t.Fatalf("source uri = %q, want %q", item.SourceURI, want)
	}
	if item.Link != want {
		t.Fatalf("link = %q, want %q", item.Link, want)
	}
}

func TestExecuteRequiresQuery(t *testing.T) {
	service := NewService(appconfig.Config{SearchLimit: 5, IndexerID: "all"}, nil)
	_, err := service.Execute(t.Context(), Request{})
	if err == nil {
		t.Fatal("expected query error")
	}
}

func TestBubbleTemplateIsEmbeddedInResponseSchema(t *testing.T) {
	service := NewService(appconfig.Config{SearchLimit: 5, IndexerID: "all", BubbleTemplateID: "bt-search.results.v1", BubbleTemplateVersion: 1}, nil)
	bubble := Bubble{
		TemplateID:      service.cfg.BubbleTemplateID,
		TemplateVersion: service.cfg.BubbleTemplateVersion,
		Template:        service.bubbleTemplate(),
	}
	if len(bubble.Template) == 0 {
		t.Fatal("expected embedded bubble template")
	}
	var payload struct {
		Layout string `json:"layout"`
		Table  struct {
			FixedActionColumn struct {
				Label string `json:"label"`
			} `json:"fixedActionColumn"`
		} `json:"table"`
	}
	if err := json.Unmarshal(bubble.Template, &payload); err != nil {
		t.Fatalf("template json: %v", err)
	}
	if payload.Layout != "table" {
		t.Fatalf("layout = %q, want table", payload.Layout)
	}
	if payload.Table.FixedActionColumn.Label != "操作" {
		t.Fatalf("fixed action label = %q", payload.Table.FixedActionColumn.Label)
	}
}
