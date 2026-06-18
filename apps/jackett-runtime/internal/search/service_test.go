package search

import (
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
		Tracker:   "Example",
	})
	if item.SourceURI != "magnet:?xt=urn:btih:abc" {
		t.Fatalf("expected magnet source, got %q", item.SourceURI)
	}
	if item.SizeLabel != "1.0 KB" {
		t.Fatalf("unexpected size label: %q", item.SizeLabel)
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
