package kosu

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestNormalizeBase(t *testing.T) {
	got, err := NormalizeBase(" http://192.168.1.20:4567/ ")
	if err != nil {
		t.Fatal(err)
	}
	if got != "http://192.168.1.20:4567" {
		t.Fatalf("got %s", got)
	}
	if _, err := NormalizeBase("notaurl"); err == nil {
		t.Fatal("expected invalid url")
	}
}

func TestPageURLStripsProgress(t *testing.T) {
	got, err := PageURL("http://host:4567", "/api/v1/manga/1/chapter/2/page/0?updateProgress=true")
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(got, "updateProgress") {
		t.Fatalf("progress flag remained: %s", got)
	}
}

func TestProgressConflictNewerServerWins(t *testing.T) {
	local := ProgressRecord{ChapterID: 9, LastPageRead: 2, UpdatedAt: 10, SyncedAt: 10}
	merged, dirty := MergeProgress(&local, Chapter{ID: 9, LastPageRead: 4, LastReadAt: 20, PageCount: 10}, 1)
	if dirty {
		t.Fatal("server should win")
	}
	if merged.LastPageRead != 4 {
		t.Fatalf("got page %d", merged.LastPageRead)
	}
}

func TestProgressKeepsUnpushedLocal(t *testing.T) {
	local := ProgressRecord{ChapterID: 9, LastPageRead: 3, UpdatedAt: 30}
	merged, dirty := MergeProgress(&local, Chapter{ID: 9, LastPageRead: 1, LastReadAt: 20, PageCount: 10}, 1)
	if !dirty {
		t.Fatal("local dirty page should be kept")
	}
	if merged.LastPageRead != 3 {
		t.Fatalf("got page %d", merged.LastPageRead)
	}
}

func TestRetainSavedPage(t *testing.T) {
	prev := ProgressRecord{LastPageRead: 5}
	if got := RetainSavedPage(&prev, 0); got != 5 {
		t.Fatalf("got %d", got)
	}
	if got := RetainSavedPage(&prev, 2); got != 2 {
		t.Fatalf("got %d", got)
	}
}

func TestGroupByCategory(t *testing.T) {
	mangas := []Manga{
		{ID: 1, Title: "Beta", CategoryIDs: []int{2}},
		{ID: 2, Title: "Alpha", CategoryIDs: []int{1, 2}},
		{ID: 3, Title: "Solo"},
	}
	categories := []Category{{ID: 1, Name: "Shonen"}, {ID: 2, Name: "Mystery"}}
	sections := GroupByCategory(mangas, categories)
	if len(sections) != 3 {
		t.Fatalf("sections %d", len(sections))
	}
	if sections[0].Title != "Shonen" || len(sections[0].Mangas) != 1 {
		t.Fatalf("shonen %+v", sections[0])
	}
	if sections[1].Title != "Mystery" || len(sections[1].Mangas) != 2 {
		t.Fatalf("mystery %+v", sections[1])
	}
	if sections[2].Title != "Uncategorized" {
		t.Fatalf("uncat %+v", sections[2])
	}
}

func TestRejectedWWWAuthenticate(t *testing.T) {
	headers := http.Header{}
	headers.Set("WWW-Authenticate", "Basic")
	if !Rejected(404, headers) {
		t.Fatal("404 with challenge should reject")
	}
}

func TestSafeID(t *testing.T) {
	if _, err := SafeID("../x"); err == nil {
		t.Fatal("path escape")
	}
	got, err := SafeID(12)
	if err != nil || got != "12" {
		t.Fatalf("%s %v", got, err)
	}
}

func jpegBytes() []byte {
	return []byte{0xff, 0xd8, 0xff, 0xd9, 0x00, 0x01, 0x02}
}

func mockSuwayomi(t *testing.T) *httptest.Server {
	t.Helper()
	mux := http.NewServeMux()
	mux.HandleFunc("/api/graphql", func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		var payload struct {
			Query     string         `json:"query"`
			Variables map[string]any `json:"variables"`
		}
		_ = json.Unmarshal(body, &payload)
		w.Header().Set("Content-Type", "application/json")
		switch {
		case strings.Contains(payload.Query, "aboutServer"):
			fmt.Fprint(w, `{"data":{"aboutServer":{"name":"Suwayomi","version":"2.0","revision":"test"}}}`)
		case strings.Contains(payload.Query, "KosuLibrary"):
			fmt.Fprint(w, `{"data":{"categories":{"nodes":[{"id":1,"name":"Shonen","order":0,"default":false},{"id":2,"name":"Mystery","order":1,"default":false}]},"mangas":{"nodes":[{"id":11,"title":"Harbor","author":"A","status":"ONGOING","unreadCount":2,"categories":{"nodes":[{"id":1}]}},{"id":12,"title":"Lantern","author":"B","status":"ONGOING","unreadCount":0,"categories":{"nodes":[{"id":2}]}},{"id":13,"title":"Loose","author":"C","status":"ONGOING","unreadCount":1,"categories":{"nodes":[]}}],"pageInfo":{"hasNextPage":false},"totalCount":3}}}`)
		case strings.Contains(payload.Query, "KosuChapters"):
			fmt.Fprint(w, `{"data":{"manga":{"id":11,"title":"Harbor","author":"A","status":"ONGOING","unreadCount":2},"chapters":{"nodes":[{"id":101,"mangaId":11,"name":"Start","chapterNumber":1,"sourceOrder":1,"pageCount":3,"lastPageRead":0,"lastReadAt":0,"isRead":false,"isDownloaded":false},{"id":102,"mangaId":11,"name":"Next","chapterNumber":2,"sourceOrder":2,"pageCount":2,"lastPageRead":0,"lastReadAt":0,"isRead":false,"isDownloaded":false}]}}}`)
		case strings.Contains(payload.Query, "fetchChapterPages"):
			fmt.Fprint(w, `{"data":{"fetchChapterPages":{"pages":["/api/v1/page/0?updateProgress=true","/api/v1/page/1","/api/v1/page/2"],"chapter":{"id":101,"mangaId":11,"pageCount":3,"lastPageRead":0,"lastReadAt":0,"isRead":false}}}}`)
		case strings.Contains(payload.Query, "updateChapters"):
			fmt.Fprint(w, `{"data":{"updateChapters":{"chapters":[{"id":101,"lastPageRead":1,"lastReadAt":50,"isRead":false,"pageCount":3}]}}}`)
		default:
			fmt.Fprint(w, `{"errors":[{"message":"unknown"}]}`)
		}
	})
	mux.HandleFunc("/api/v1/manga/", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "image/jpeg")
		_, _ = w.Write(jpegBytes())
	})
	mux.HandleFunc("/api/v1/page/", func(w http.ResponseWriter, r *http.Request) {
		if strings.Contains(r.URL.RawQuery, "updateProgress") {
			t.Errorf("page download kept updateProgress")
		}
		w.Header().Set("Content-Type", "image/jpeg")
		_, _ = w.Write(jpegBytes())
	})
	return httptest.NewServer(mux)
}

func TestLibraryStreamAndProgress(t *testing.T) {
	server := mockSuwayomi(t)
	defer server.Close()
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	app := NewApp(store)
	if err := app.SaveServer(server.URL, "none", "", "", "mock"); err != nil {
		t.Fatal(err)
	}
	shelf, err := app.Shelf(true)
	if err != nil {
		t.Fatal(err)
	}
	sections := shelf["sections"].([]ShelfSection)
	if len(sections) != 3 {
		t.Fatalf("got %d sections", len(sections))
	}
	chapters, err := app.Chapters(11, true)
	if err != nil {
		t.Fatal(err)
	}
	list := chapters["chapters"].([]Chapter)
	if len(list) != 2 {
		t.Fatalf("chapters %d", len(list))
	}
	opened, err := app.OpenChapter(11, 101, true)
	if err != nil {
		t.Fatal(err)
	}
	pageFile, _ := opened["page_file"].(string)
	if pageFile == "" {
		t.Fatal("missing page file")
	}
	if opened["manga_title"] != "Harbor" || opened["chapter_title"] != "#1  Start" {
		t.Fatalf("titles %+v", opened)
	}
	if _, err := os.Stat(pageFile); err != nil {
		t.Fatal(err)
	}
	turned, err := app.Turn(1)
	if err != nil {
		t.Fatal(err)
	}
	if turned["index"].(int) != 1 {
		t.Fatalf("index %+v", turned)
	}
	if err := app.CloseChapter(); err != nil {
		t.Fatal(err)
	}
	progress := app.progressMap()["101"]
	if progress.LastPageRead != 1 {
		t.Fatalf("progress %+v", progress)
	}
	reopened, err := app.OpenChapter(11, 101, false)
	if err != nil {
		t.Fatal(err)
	}
	if reopened["index"].(int) != 1 {
		t.Fatalf("continue %+v", reopened)
	}
	cover := filepath.Join(dir, "cache", "covers")
	if _, err := os.Stat(cover); err != nil {
		t.Fatal(err)
	}
}

func TestCloseChapterReturnsChapterList(t *testing.T) {
	server := mockSuwayomi(t)
	defer server.Close()
	store, err := OpenStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	app := NewApp(store)
	if err := app.SaveServer(server.URL, "none", "", "", "mock"); err != nil {
		t.Fatal(err)
	}
	if _, err := app.OpenChapter(11, 101, true); err != nil {
		t.Fatal(err)
	}
	reply := app.Handle(`{"op":"close_chapter"}`)
	if !strings.Contains(reply, `"closed":true`) || !strings.Contains(reply, `"chapters"`) {
		t.Fatal(reply)
	}
	if app.Session != nil {
		t.Fatal("session should be closed")
	}
}

func TestSaveServerKeepsBlankPassword(t *testing.T) {
	store, err := OpenStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	app := NewApp(store)
	if err := app.SaveServer("http://192.168.1.20:4567", "basic_auth", "reader", "secret", "home"); err != nil {
		t.Fatal(err)
	}
	if err := app.SaveServer("http://192.168.1.20:4567", "basic_auth", "reader", "", "home"); err != nil {
		t.Fatal(err)
	}
	server := app.ActiveServer()
	if server == nil || server.Password != "secret" {
		t.Fatalf("blank save cleared password: %+v", server)
	}
	if err := app.SaveServer("http://192.168.1.20:4567", "basic_auth", "reader", "next", "home"); err != nil {
		t.Fatal(err)
	}
	server = app.ActiveServer()
	if server == nil || server.Password != "next" {
		t.Fatalf("typed password was not stored: %+v", server)
	}
	if err := app.SaveServer("http://192.168.1.20:4567", "none", "", "", "home"); err != nil {
		t.Fatal(err)
	}
	server = app.ActiveServer()
	if server == nil || server.AuthMode != "none" || server.Password != "" {
		t.Fatalf("auth none kept password: %+v", server)
	}
	if err := app.SaveServer("http://192.168.1.20:4567", "basic_auth", "reader", "typed", "home"); err != nil {
		t.Fatal(err)
	}
	if err := app.SaveServer("http://192.168.1.20:4567", "none", "", "typed", "home"); err != nil {
		t.Fatal(err)
	}
	server = app.ActiveServer()
	if server == nil || server.AuthMode != "none" || server.Password != "" {
		t.Fatalf("auth none stored a submitted password: %+v", server)
	}
	if err := app.SaveServer("http://192.168.1.20:4567", "basic_auth", "reader", "secret", "home"); err != nil {
		t.Fatal(err)
	}
	if err := app.SaveServer("http://192.168.1.21:4567", "basic_auth", "reader", "", "other"); err == nil {
		t.Fatal("blank password on a new address should be rejected")
	}
	if len(app.Settings.Servers) != 1 || app.Settings.Servers[0].Password != "secret" || app.Settings.Servers[0].BaseURL != "http://192.168.1.20:4567" {
		t.Fatalf("new address copied or replaced the saved secret: %+v", app.Settings.Servers)
	}
}

func TestPublicSettingsKeepsStoredPassword(t *testing.T) {
	store, err := OpenStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	app := NewApp(store)
	if err := app.SaveServer("http://192.168.1.20:4567", "basic_auth", "reader", "secret", "home"); err != nil {
		t.Fatal(err)
	}
	_ = app.Snapshot()
	server := app.ActiveServer()
	if server == nil || server.Password != "secret" {
		t.Fatalf("public settings cleared stored password: %+v", server)
	}
}

func TestChaptersKeepsCaughtUpUnreadCount(t *testing.T) {
	mux := http.NewServeMux()
	mux.HandleFunc("/api/graphql", func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		var payload struct {
			Query string `json:"query"`
		}
		_ = json.Unmarshal(body, &payload)
		w.Header().Set("Content-Type", "application/json")
		switch {
		case strings.Contains(payload.Query, "aboutServer"):
			fmt.Fprint(w, `{"data":{"aboutServer":{"name":"Suwayomi","version":"2.0","revision":"test"}}}`)
		case strings.Contains(payload.Query, "KosuLibrary"):
			fmt.Fprint(w, `{"data":{"categories":{"nodes":[{"id":1,"name":"Shonen","order":0,"default":false}]},"mangas":{"nodes":[{"id":11,"title":"Harbor","author":"A","status":"ONGOING","unreadCount":2,"categories":{"nodes":[{"id":1}]}}],"pageInfo":{"hasNextPage":false},"totalCount":1}}}`)
		case strings.Contains(payload.Query, "KosuChapters"):
			fmt.Fprint(w, `{"data":{"manga":{"id":11,"title":"Harbor","author":"A","status":"ONGOING","unreadCount":0},"chapters":{"nodes":[{"id":101,"mangaId":11,"name":"Start","chapterNumber":1,"sourceOrder":1,"pageCount":3,"lastPageRead":3,"lastReadAt":1,"isRead":true,"isDownloaded":false}]}}}`)
		default:
			fmt.Fprint(w, `{"errors":[{"message":"unknown"}]}`)
		}
	})
	mux.HandleFunc("/api/v1/manga/", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "image/jpeg")
		_, _ = w.Write(jpegBytes())
	})
	server := httptest.NewServer(mux)
	defer server.Close()
	store, err := OpenStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	app := NewApp(store)
	if err := app.SaveServer(server.URL, "none", "", "", "mock"); err != nil {
		t.Fatal(err)
	}
	if _, err := app.Shelf(true); err != nil {
		t.Fatal(err)
	}
	chapters, err := app.Chapters(11, true)
	if err != nil {
		t.Fatal(err)
	}
	manga, _ := chapters["manga"].(Manga)
	if manga.Unread != 0 {
		t.Fatalf("caught-up unread count was replaced with the library cache: %d", manga.Unread)
	}
}

func TestHandleUnknownOp(t *testing.T) {
	store, _ := OpenStore(t.TempDir())
	app := NewApp(store)
	reply := app.Handle(`{"op":"nope"}`)
	if !strings.Contains(reply, "unknown_op") {
		t.Fatal(reply)
	}
}

func TestEmptyShelfEncodesList(t *testing.T) {
	store, _ := OpenStore(t.TempDir())
	app := NewApp(store)
	if err := app.SaveServer("http://127.0.0.1:1", "none", "", "", "mock"); err != nil {
		t.Fatal(err)
	}
	app.Library = LibraryCache{Mangas: []Manga{{ID: 1, Title: "Done"}}}
	app.Settings.UnreadOnly = true
	reply := app.Handle(`{"op":"library"}`)
	if !strings.Contains(reply, `"sections":[]`) {
		t.Fatal(reply)
	}
}
