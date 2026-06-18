package search

import "encoding/json"

type Request struct {
	Query     string `json:"query"`
	Limit     int    `json:"limit"`
	IndexerID string `json:"indexer"`
}

type Item struct {
	ID          string `json:"id"`
	Title       string `json:"title"`
	Size        int64  `json:"size"`
	SizeLabel   string `json:"sizeLabel"`
	Seeders     int    `json:"seeders"`
	Leechers    int    `json:"leechers"`
	Completed   int    `json:"completed"`
	Indexer     string `json:"indexer"`
	Category    string `json:"category"`
	Magnet      string `json:"magnet"`
	Link        string `json:"link"`
	PublishDate string `json:"publishDate"`
	SourceURI   string `json:"sourceUri"`
}

type BubbleData struct {
	Query string `json:"query"`
	Total int    `json:"total"`
	Items []Item `json:"items"`
}

type Bubble struct {
	TemplateID      string          `json:"templateId"`
	TemplateVersion int             `json:"templateVersion"`
	Template        json.RawMessage `json:"template,omitempty"`
	Data            BubbleData      `json:"data"`
}

type Response struct {
	Bubble       Bubble `json:"bubble"`
	ModelSummary string `json:"modelSummary"`
}
