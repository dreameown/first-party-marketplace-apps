package jackettapi

type SearchResponse struct {
	Results  []Result        `json:"Results"`
	Indexers []SearchIndexer `json:"Indexers"`
}

type Indexer struct {
	ID         string `json:"id"`
	Configured bool   `json:"configured"`
}

type SearchIndexer struct {
	ID     string `json:"ID"`
	Name   string `json:"Name"`
	Status int    `json:"Status"`
}

type Result struct {
	Title        string `json:"Title"`
	Guid         string `json:"Guid"`
	Link         string `json:"Link"`
	MagnetUri    string `json:"MagnetUri"`
	Size         int64  `json:"Size"`
	Seeders      int    `json:"Seeders"`
	Peers        int    `json:"Peers"`
	Grabs        int    `json:"Grabs"`
	PublishDate  string `json:"PublishDate"`
	Tracker      string `json:"Tracker"`
	CategoryDesc string `json:"CategoryDesc"`
}
