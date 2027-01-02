package kosu

type Server struct {
	ID              string `json:"id"`
	Name            string `json:"name"`
	BaseURL         string `json:"base_url"`
	AuthMode        string `json:"auth_mode"`
	Username        string `json:"username"`
	Password        string `json:"password"`
	HasPassword     bool   `json:"has_password"`
	AccessToken     string `json:"access_token,omitempty"`
	RefreshToken    string `json:"refresh_token,omitempty"`
	AccessExpiresAt int64  `json:"access_expires_at,omitempty"`
	Cookie          string `json:"cookie,omitempty"`
}

type Settings struct {
	Servers      []Server `json:"servers"`
	ActiveID     string   `json:"active_id"`
	Direction    string   `json:"direction"`
	Sort         string   `json:"sort"`
	UnreadOnly   bool     `json:"unread_only"`
	ChapterOrder string   `json:"chapter_order"`
	CategoryID   *int     `json:"category_id"`
	Prefetch     int      `json:"prefetch"`
}

type Category struct {
	ID      int    `json:"id"`
	Name    string `json:"name"`
	Order   int    `json:"order"`
	Default bool   `json:"default"`
}

type Manga struct {
	ID                   int    `json:"id"`
	Title                string `json:"title"`
	Author               string `json:"author"`
	Status               string `json:"status"`
	Unread               int    `json:"unread"`
	InLibrary            bool   `json:"in_library"`
	CategoryIDs          []int  `json:"category_ids"`
	LastReadChapterID    int    `json:"last_read_chapter_id,omitempty"`
	LastReadPage         int    `json:"last_read_page,omitempty"`
	LastReadAt           int64  `json:"last_read_at,omitempty"`
	LastReadFinished     bool   `json:"last_read_finished,omitempty"`
	LastReadName         string `json:"last_read_name,omitempty"`
	FirstUnreadChapterID int    `json:"first_unread_chapter_id,omitempty"`
	FirstUnreadName      string `json:"first_unread_name,omitempty"`
	CoverFile            string `json:"cover_file,omitempty"`
	Letter               string `json:"letter,omitempty"`
}

type Chapter struct {
	ID            int     `json:"id"`
	MangaID       int     `json:"manga_id"`
	Name          string  `json:"name"`
	ChapterNumber float64 `json:"chapter_number"`
	SourceOrder   int     `json:"source_order"`
	PageCount     int     `json:"page_count"`
	LastPageRead  int     `json:"last_page_read"`
	LastReadAt    int64   `json:"last_read_at"`
	IsRead        bool    `json:"is_read"`
	IsDownloaded  bool    `json:"is_downloaded"`
	Scanlator     string  `json:"scanlator,omitempty"`
	Label         string  `json:"label,omitempty"`
	Badge         string  `json:"badge,omitempty"`
	ResumeIndex   int     `json:"resume_index"`
}

type ProgressRecord struct {
	ChapterID    int    `json:"chapter_id"`
	MangaID      int    `json:"manga_id"`
	MangaTitle   string `json:"manga_title,omitempty"`
	ChapterTitle string `json:"chapter_title,omitempty"`
	LastPageRead int    `json:"last_page_read"`
	PageCount    int    `json:"page_count"`
	IsRead       bool   `json:"is_read"`
	UpdatedAt    int64  `json:"updated_at"`
	SyncedAt     int64  `json:"synced_at,omitempty"`
}

type ProgressStore struct {
	Version int                                  `json:"version"`
	Servers map[string]map[string]ProgressRecord `json:"servers"`
}

type Manifest struct {
	ChapterID    int      `json:"chapter_id"`
	MangaID      int      `json:"manga_id"`
	Pages        []string `json:"pages"`
	Files        []string `json:"files"`
	OfflineSaved bool     `json:"offline_saved"`
	UsedAt       int64    `json:"used_at"`
}

type LibraryCache struct {
	Categories []Category `json:"categories"`
	Mangas     []Manga    `json:"mangas"`
	SavedAt    int64      `json:"saved_at"`
	ServerID   string     `json:"server_id,omitempty"`

	ChapterLists map[string]ChapterList `json:"chapter_lists,omitempty"`
}

type ShelfSection struct {
	ID     string  `json:"id"`
	Title  string  `json:"title"`
	Mangas []Manga `json:"mangas"`
}
