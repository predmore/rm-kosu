package kosu

import (
	"fmt"
	"os"
	"time"
)

type App struct {
	Store        *Store
	Settings     Settings
	Progress     ProgressStore
	Library      LibraryCache
	Client       *Client
	Session      *Session
	openManga    Manga
	openChapters []Chapter
	offline      bool
}

type Session struct {
	MangaID      int
	ChapterID    int
	MangaTitle   string
	ChapterTitle string
	Pages        []string
	Index        int
}

func NewApp(store *Store) *App {
	app := &App{Store: store}
	app.Settings = store.LoadSettings()
	app.Progress = store.LoadProgress()
	app.Library = store.LoadLibrary()
	_ = store.PruneCache()
	return app
}

func (a *App) ActiveServer() *Server {
	for i := range a.Settings.Servers {
		if a.Settings.Servers[i].ID == a.Settings.ActiveID {
			return &a.Settings.Servers[i]
		}
	}
	if len(a.Settings.Servers) > 0 {
		return &a.Settings.Servers[0]
	}
	return nil
}

func (a *App) client() (*Client, error) {
	server := a.ActiveServer()
	if server == nil {
		return nil, fmt.Errorf("no_server")
	}
	if a.Client == nil || a.Client.Server != server {
		client := NewClient(server)
		client.OnAuth = func(updated Server) {
			for i := range a.Settings.Servers {
				if a.Settings.Servers[i].ID == updated.ID {
					a.Settings.Servers[i] = updated
				}
			}
			_ = a.Store.SaveSettings(a.Settings)
		}
		a.Client = client
	}
	return a.Client, nil
}

func (a *App) SaveServer(baseURL, authMode, username, password, name string) error {
	normalized, err := NormalizeBase(baseURL)
	if err != nil {
		return err
	}
	if authMode == "" {
		authMode = "none"
	}
	id := ServerID(normalized)
	if authMode == "none" {
		password = ""
	} else if password == "" {
		kept := false
		for i := range a.Settings.Servers {
			if a.Settings.Servers[i].ID == id && a.Settings.Servers[i].Password != "" {
				password = a.Settings.Servers[i].Password
				kept = true
				break
			}
		}
		if !kept {
			return fmt.Errorf("password_required")
		}
	}
	server := Server{
		ID:       id,
		Name:     name,
		BaseURL:  normalized,
		AuthMode: authMode,
		Username: username,
		Password: password,
	}
	if server.Name == "" {
		server.Name = normalized
	}
	replaced := false
	for i := range a.Settings.Servers {
		if a.Settings.Servers[i].ID == id {
			server.AccessToken = a.Settings.Servers[i].AccessToken
			server.RefreshToken = a.Settings.Servers[i].RefreshToken
			server.AccessExpiresAt = a.Settings.Servers[i].AccessExpiresAt
			server.Cookie = a.Settings.Servers[i].Cookie
			a.Settings.Servers[i] = server
			replaced = true
			break
		}
	}
	if !replaced {
		a.Settings.Servers = append(a.Settings.Servers, server)
	}
	a.Settings.ActiveID = id
	a.Client = nil
	return a.Store.SaveSettings(a.Settings)
}

func (a *App) Connect() error {
	client, err := a.client()
	if err != nil {
		return err
	}
	return client.Connect()
}

func (a *App) progressMap() map[string]ProgressRecord {
	server := a.ActiveServer()
	if server == nil {
		return map[string]ProgressRecord{}
	}
	return ProgressBucket(&a.Progress, server.ID)
}

func (a *App) decorateManga(manga Manga) Manga {
	server := a.ActiveServer()
	manga.Letter = LetterTile(manga.Title)
	if server != nil {
		manga.CoverFile = a.Store.FindCover(server.ID, manga.ID)
	}
	return manga
}

func (a *App) Shelf(refresh bool) (map[string]any, error) {
	server := a.ActiveServer()
	if server == nil {
		return nil, fmt.Errorf("no_server")
	}
	offline := false
	if a.Library.ServerID != "" && a.Library.ServerID != server.ID {
		a.Library = LibraryCache{}
		a.openManga, a.openChapters = Manga{}, nil
	}
	fetched := false
	if refresh || len(a.Library.Mangas) == 0 {
		client, err := a.client()
		if err != nil {
			return nil, err
		}
		if err := client.Connect(); err != nil {
			if len(a.Library.Mangas) == 0 {
				return nil, err
			}
			offline = true
		} else {
			categories, mangas, libErr := client.Library()
			if libErr != nil {
				if len(a.Library.Mangas) == 0 {
					return nil, libErr
				}
				offline = true
			} else {
				fetched = true
				a.Library = LibraryCache{
					Categories: categories, Mangas: mangas, SavedAt: time.Now().Unix(),
					ServerID: server.ID, ChapterLists: a.Library.ChapterLists,
				}
				_ = a.Store.SaveLibrary(a.Library)
				a.pushDirty()
			}
		}
	}
	if refresh || fetched || offline {
		a.offline = offline
	}
	progress := a.progressMap()
	decorated := make([]Manga, 0, len(a.Library.Mangas))
	for _, manga := range a.Library.Mangas {
		if a.Store.FindCover(server.ID, manga.ID) == "" {
			_, _ = a.FetchCover(manga.ID)
		}
		decorated = append(decorated, a.decorateManga(manga))
	}
	sections := PrepareShelf(decorated, a.Library.Categories, a.Settings, progress)
	if sections == nil {
		// The UI only opens the library when sections is a list.
		sections = []ShelfSection{}
	}
	return map[string]any{
		"offline":    offline,
		"categories": a.Library.Categories,
		"sections":   sections,
		"settings":   a.publicSettings(),
		"server":     server.Name,
		"server_id":  server.ID,
		"continue":   a.continueTarget(fetched),
	}, nil
}

func (a *App) FetchCover(mangaID int) (string, error) {
	server := a.ActiveServer()
	if server == nil {
		return "", fmt.Errorf("no_server")
	}
	if path := a.Store.FindCover(server.ID, mangaID); path != "" {
		return path, nil
	}
	client, err := a.client()
	if err != nil {
		return "", err
	}
	coverURL, err := CoverURL(server.BaseURL, mangaID)
	if err != nil {
		return "", err
	}
	data, err := client.Download(coverURL)
	if err != nil {
		return "", err
	}
	path, err := a.Store.CoverPath(server.ID, mangaID, ImageExt(data))
	if err != nil {
		return "", err
	}
	if err := os.WriteFile(path, data, 0o644); err != nil {
		return "", err
	}
	return path, nil
}

func (a *App) Chapters(mangaID int, refresh bool) (map[string]any, error) {
	client, err := a.client()
	if err != nil {
		return nil, err
	}
	manga, chapters, err := client.Chapters(mangaID)
	if err != nil {
		return nil, err
	}
	progress := a.progressMap()
	order := a.Settings.ChapterOrder
	sorted := SortChapters(chapters, order)
	for i := range sorted {
		var record *ProgressRecord
		if found, ok := progress[fmt.Sprintf("%d", sorted[i].ID)]; ok {
			record = &found
		}
		index, _, _ := ReadingState(sorted[i], record)
		sorted[i].ResumeIndex = index
		sorted[i].Badge = ChapterBadge(sorted[i], record)
		sorted[i].Label = ChapterLabel(sorted[i])
		merged, _ := MergeProgress(record, sorted[i], mangaID)
		progress[fmt.Sprintf("%d", sorted[i].ID)] = merged
	}
	a.offline = false
	a.rememberChapters(mangaID, chapters, time.Now().Unix())
	a.openManga = manga
	a.openChapters = sorted
	_ = a.Store.SaveProgress(a.Progress)
	cover, _ := a.FetchCover(mangaID)
	continueID := 0
	continueIndex := 0
	var newest int64
	for _, chapter := range chapters {
		record, ok := progress[fmt.Sprintf("%d", chapter.ID)]
		stamp := chapter.LastReadAt
		index := chapter.LastPageRead
		if ok && record.UpdatedAt >= stamp {
			stamp = record.UpdatedAt
			index = record.LastPageRead
		}
		if stamp > newest {
			newest = stamp
			continueID = chapter.ID
			continueIndex = index
		}
	}
	return map[string]any{
		"manga":          a.decorateManga(manga),
		"chapters":       sorted,
		"cover_file":     cover,
		"continue_id":    continueID,
		"continue_index": continueIndex,
		"settings":       a.publicSettings(),
	}, nil
}

func (a *App) OpenChapter(mangaID, chapterID int, startAtFirst bool) (map[string]any, error) {
	server := a.ActiveServer()
	if server == nil {
		return nil, fmt.Errorf("no_server")
	}
	manifest, hasManifest := a.Store.LoadManifest(server.ID, chapterID)
	plan := OpenPlan(hasManifest, true)
	var pages []string
	chapter := Chapter{ID: chapterID, MangaID: mangaID}
	if plan == "cache" {
		pages = manifest.Pages
		chapter.PageCount = len(pages)
		chapter.MangaID = manifest.MangaID
	} else {
		client, err := a.client()
		if err != nil {
			if hasManifest {
				pages = manifest.Pages
			} else {
				return nil, err
			}
		} else {
			fetched, remote, fetchErr := client.FetchPages(chapterID)
			if fetchErr != nil {
				if hasManifest {
					pages = manifest.Pages
				} else {
					return nil, fetchErr
				}
			} else {
				pages = fetched
				chapter = remote
				manifest = Manifest{
					ChapterID:    chapterID,
					MangaID:      mangaID,
					Pages:        pages,
					OfflineSaved: manifest.OfflineSaved,
					UsedAt:       time.Now().Unix(),
				}
				_ = a.Store.SaveManifest(server.ID, manifest)
			}
		}
	}
	progress := a.progressMap()
	var record *ProgressRecord
	if found, ok := progress[fmt.Sprintf("%d", chapterID)]; ok {
		record = &found
	}
	index := 0
	if !startAtFirst {
		index = ResumeIndex(record, len(pages))
		if record == nil {
			index = ResumeIndex(&ProgressRecord{LastPageRead: chapter.LastPageRead, PageCount: len(pages)}, len(pages))
		}
		index = RetainSavedPage(record, index)
	}
	mangaTitle, chapterTitle := a.titlesFor(mangaID, chapterID)
	a.Session = &Session{
		MangaID:      mangaID,
		ChapterID:    chapterID,
		Pages:        pages,
		Index:        index,
		MangaTitle:   mangaTitle,
		ChapterTitle: chapterTitle,
	}
	if record != nil {
		if a.Session.MangaTitle == "" {
			a.Session.MangaTitle = record.MangaTitle
		}
		if a.Session.ChapterTitle == "" {
			a.Session.ChapterTitle = record.ChapterTitle
		}
	}
	page, err := a.EnsurePage(index)
	if err != nil {
		return nil, err
	}
	a.recordProgress(index, true)
	a.prefetch()
	return a.readerState(page), nil
}

func (a *App) titlesFor(mangaID, chapterID int) (string, string) {
	mangaTitle := ""
	chapterTitle := ""
	if a.openManga.ID == mangaID {
		mangaTitle = a.openManga.Title
	}
	if mangaTitle == "" {
		for _, manga := range a.Library.Mangas {
			if manga.ID == mangaID {
				mangaTitle = manga.Title
				break
			}
		}
	}
	for _, chapter := range a.openChapters {
		if chapter.ID == chapterID {
			chapterTitle = chapter.Label
			if chapterTitle == "" {
				chapterTitle = chapter.Name
			}
			break
		}
	}
	return mangaTitle, chapterTitle
}

func (a *App) readerState(pageFile string) map[string]any {
	count := 0
	index := 0
	if a.Session != nil {
		count = len(a.Session.Pages)
		index = a.Session.Index
	}
	mangaTitle := ""
	chapterTitle := ""
	mangaID := 0
	chapterID := 0
	if a.Session != nil {
		mangaTitle = a.Session.MangaTitle
		chapterTitle = a.Session.ChapterTitle
		mangaID = a.Session.MangaID
		chapterID = a.Session.ChapterID
	}
	return map[string]any{
		"index":         index,
		"page":          index + 1,
		"count":         count,
		"page_file":     pageFile,
		"direction":     a.Settings.Direction,
		"manga_id":      mangaID,
		"chapter_id":    chapterID,
		"manga_title":   mangaTitle,
		"chapter_title": chapterTitle,
	}
}

func (a *App) EnsurePage(index int) (string, error) {
	if a.Session == nil {
		return "", fmt.Errorf("no_session")
	}
	if index < 0 || index >= len(a.Session.Pages) {
		return "", fmt.Errorf("bad_page")
	}
	server := a.ActiveServer()
	if path := a.Store.FindPage(server.ID, a.Session.ChapterID, index); path != "" {
		return path, nil
	}
	client, err := a.client()
	if err != nil {
		return "", err
	}
	data, err := client.Download(a.Session.Pages[index])
	if err != nil {
		return "", err
	}
	path, err := a.Store.PagePath(server.ID, a.Session.ChapterID, index, ImageExt(data))
	if err != nil {
		return "", err
	}
	if err := os.WriteFile(path, data, 0o644); err != nil {
		return "", err
	}
	if manifest, ok := a.Store.LoadManifest(server.ID, a.Session.ChapterID); ok {
		manifest.UsedAt = time.Now().Unix()
		_ = a.Store.SaveManifest(server.ID, manifest)
	}
	return path, nil
}

func (a *App) prefetch() {
	if a.Session == nil {
		return
	}
	ahead := a.Settings.Prefetch
	if ahead < 1 {
		ahead = 2
	}
	for step := 1; step <= ahead; step++ {
		index := a.Session.Index + step
		if index >= len(a.Session.Pages) {
			break
		}
		_, _ = a.EnsurePage(index)
	}
}

func (a *App) Turn(delta int) (map[string]any, error) {
	if a.Session == nil {
		return nil, fmt.Errorf("no_session")
	}
	next := a.Session.Index + delta
	if next < 0 {
		return nil, fmt.Errorf("before_start")
	}
	if next >= len(a.Session.Pages) {
		a.recordProgress(a.Session.Index, false)
		return map[string]any{"finished": true, "index": a.Session.Index, "count": len(a.Session.Pages)}, nil
	}
	a.Session.Index = next
	page, err := a.EnsurePage(next)
	if err != nil {
		return nil, err
	}
	a.recordProgress(next, false)
	a.prefetch()
	return a.readerState(page), nil
}

func (a *App) recordProgress(index int, opening bool) {
	if a.Session == nil {
		return
	}
	progress := a.progressMap()
	key := fmt.Sprintf("%d", a.Session.ChapterID)
	var previous *ProgressRecord
	if found, ok := progress[key]; ok {
		previous = &found
	}
	if opening {
		index = RetainSavedPage(previous, index)
		a.Session.Index = index
	}
	now := time.Now().Unix()
	// Keep the chapter on screen the newest one, even within the same second.
	for _, other := range progress {
		if other.ChapterID != a.Session.ChapterID && other.UpdatedAt >= now && other.UpdatedAt-now < 60 {
			now = other.UpdatedAt + 1
		}
	}
	record := TouchProgress(previous, a.Session.MangaID, a.Session.ChapterID, a.Session.MangaTitle, a.Session.ChapterTitle, index, len(a.Session.Pages), now)
	progress[key] = record
	_ = a.Store.SaveProgress(a.Progress)
	a.pushOne(record)
}

func (a *App) pushOne(record ProgressRecord) {
	client, err := a.client()
	if err != nil {
		return
	}
	if err := client.UpdateProgress(record.ChapterID, record.LastPageRead, record.IsRead); err != nil {
		return
	}
	progress := a.progressMap()
	key := fmt.Sprintf("%d", record.ChapterID)
	record.SyncedAt = record.UpdatedAt
	progress[key] = record
	_ = a.Store.SaveProgress(a.Progress)
}

func (a *App) pushDirty() {
	for _, record := range a.progressMap() {
		if IsDirty(record) {
			a.pushOne(record)
		}
	}
}

func (a *App) CloseChapter() error {
	if a.Session != nil {
		a.recordProgress(a.Session.Index, true)
		a.Session = nil
	}
	_ = a.Store.PruneCache()
	return nil
}

func (a *App) SaveOffline(mangaID int) error {
	server := a.ActiveServer()
	client, err := a.client()
	if err != nil {
		return err
	}
	_, chapters, err := client.Chapters(mangaID)
	if err != nil {
		return err
	}
	for _, chapter := range chapters {
		pages, _, err := client.FetchPages(chapter.ID)
		if err != nil {
			return err
		}
		manifest := Manifest{
			ChapterID:    chapter.ID,
			MangaID:      mangaID,
			Pages:        pages,
			OfflineSaved: true,
			UsedAt:       time.Now().Unix(),
		}
		if err := a.Store.SaveManifest(server.ID, manifest); err != nil {
			return err
		}
		for i := range pages {
			a.Session = &Session{MangaID: mangaID, ChapterID: chapter.ID, Pages: pages, Index: i}
			if _, err := a.EnsurePage(i); err != nil {
				a.Session = nil
				return err
			}
		}
	}
	a.Session = nil
	_, _ = a.FetchCover(mangaID)
	return nil
}

func (a *App) UpdateSettings(direction, sortName, chapterOrder string, unreadOnly bool, categoryID *int) error {
	if direction == "ltr" {
		a.Settings.Direction = "ltr"
	} else if direction == "rtl" {
		a.Settings.Direction = "rtl"
	}
	if sortName != "" {
		a.Settings.Sort = NormalizeSort(sortName)
	}
	if chapterOrder == "asc" || chapterOrder == "desc" {
		a.Settings.ChapterOrder = chapterOrder
	}
	a.Settings.UnreadOnly = unreadOnly
	a.Settings.CategoryID = categoryID
	return a.Store.SaveSettings(a.Settings)
}

func (a *App) publicSettings() Settings {
	settings := a.Settings
	settings.Servers = append([]Server(nil), a.Settings.Servers...)
	for i := range settings.Servers {
		settings.Servers[i].HasPassword = settings.Servers[i].Password != ""
		settings.Servers[i].Password = ""
		settings.Servers[i].AccessToken = ""
		settings.Servers[i].RefreshToken = ""
		settings.Servers[i].Cookie = ""
	}
	return settings
}

func (a *App) Snapshot() map[string]any {
	server := a.ActiveServer()
	name := ""
	if server != nil {
		name = server.Name
	}
	return map[string]any{
		"settings":   a.publicSettings(),
		"server":     name,
		"has_server": server != nil,
	}
}
