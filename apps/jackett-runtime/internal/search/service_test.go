package search

import (
	"testing"

	"nas-jackett-runtime/internal/appconfig"
	"nas-jackett-runtime/internal/jackettapi"
)

func TestMapResultUsesMagnetFirst(t *testing.T) {
	item := mapResult(jackettapi.Result{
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

func TestExecuteRequiresQuery(t *testing.T) {
	service := NewService(appconfig.Config{SearchLimit: 5, IndexerID: "all"}, nil)
	_, err := service.Execute(t.Context(), Request{})
	if err == nil {
		t.Fatal("expected query error")
	}
}
