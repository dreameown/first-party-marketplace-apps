package jackettapi

type SearchResponse struct {
	Results []Result `json:"Results"`
}

type Result struct {
	Title        string `json:"Title"`
	Guid         string `json:"Guid"`
	Link         string `json:"Link"`
	MagnetUri    string `json:"MagnetUri"`
	Size         int64  `json:"Size"`
	Seeders      int    `json:"Seeders"`
	Peers        int    `json:"Peers"`
	PublishDate  string `json:"PublishDate"`
	Tracker      string `json:"Tracker"`
	CategoryDesc string `json:"CategoryDesc"`
}
