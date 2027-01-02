package kosu

import (
	"encoding/json"
	"testing"
)

func harborChapters() map[string]ChapterList {
	return map[string]ChapterList{"11": {Chapters: []Chapter{
		{ID: 103, Name: "Three", ChapterNumber: 3, SourceOrder: 3, PageCount: 10},
		{ID: 101, Name: "One", ChapterNumber: 1, SourceOrder: 1, PageCount: 10},
		{ID: 102, Name: "Two", ChapterNumber: 2, SourceOrder: 2, PageCount: 10},
	}}}
}

func progressOf(records ...ProgressRecord) map[string]ProgressRecord {
	out := map[string]ProgressRecord{}
	for _, record := range records {
		out[chapterKey(record.ChapterID)] = record
	}
	return out
}

func TestPickContinue(t *testing.T) {
	harbor := Manga{ID: 11, Title: "Harbor"}
	lantern := Manga{ID: 12, Title: "Lantern"}
	both := []Manga{harbor, lantern}
	mid := ProgressRecord{ChapterID: 101, MangaID: 11, LastPageRead: 4, PageCount: 10, UpdatedAt: 100}
	done := ProgressRecord{ChapterID: 101, MangaID: 11, LastPageRead: 9, PageCount: 10, IsRead: true, UpdatedAt: 100}
	alsoDone := ProgressRecord{ChapterID: 102, MangaID: 11, LastPageRead: 9, PageCount: 10, IsRead: true, UpdatedAt: 50}
	last := ProgressRecord{ChapterID: 103, MangaID: 11, LastPageRead: 9, PageCount: 10, IsRead: true, UpdatedAt: 100}
	reread := ProgressRecord{ChapterID: 101, MangaID: 11, LastPageRead: 3, PageCount: 10, IsRead: true, UpdatedAt: 100}
	other := ProgressRecord{ChapterID: 201, MangaID: 12, LastPageRead: 2, PageCount: 8, UpdatedAt: 200}
	browsed := ProgressRecord{ChapterID: 202, MangaID: 12}
	newer := Manga{ID: 12, Title: "Lantern", LastReadChapterID: 205, LastReadPage: 6, LastReadAt: 300}
	tie := Manga{ID: 11, Title: "Harbor", LastReadChapterID: 101, LastReadPage: 1, LastReadAt: 100}
	remoteDone := Manga{ID: 12, Title: "Lantern", LastReadChapterID: 205, LastReadAt: 300, LastReadFinished: true, FirstUnreadChapterID: 206, FirstUnreadName: "Six"}

	cases := []struct {
		name     string
		mangas   []Manga
		progress map[string]ProgressRecord
		state    string
		chapter  int
		index    int
	}{
		{"nothing read", both, progressOf(browsed), "", 0, 0},
		{"resume", both, progressOf(mid), ContinueResume, 101, 4},
		{"most recent title", both, progressOf(mid, other), ContinueResume, 201, 2},
		{"removed title", []Manga{harbor}, progressOf(mid, other), ContinueResume, 101, 4},
		{"only title removed", []Manga{lantern}, progressOf(mid), "", 0, 0},
		{"next chapter", both, progressOf(done), ContinueNext, 102, 0},
		{"skips read chapters", both, progressOf(done, alsoDone), ContinueNext, 103, 0},
		{"skipped earlier chapter", both, progressOf(last), ContinueNext, 101, 0},
		{"caught up", both, progressOf(last, alsoDone, ProgressRecord{ChapterID: 101, MangaID: 11, IsRead: true, UpdatedAt: 40}), "", 0, 0},
		{"caught up falls back", both, progressOf(last, alsoDone, ProgressRecord{ChapterID: 101, MangaID: 11, IsRead: true, UpdatedAt: 40}, ProgressRecord{ChapterID: 201, MangaID: 12, LastPageRead: 2, PageCount: 8, UpdatedAt: 30}), ContinueResume, 201, 2},
		{"chapter newer than list", both, progressOf(ProgressRecord{ChapterID: 999, MangaID: 11, LastPageRead: 2, PageCount: 8, UpdatedAt: 100}), ContinueResume, 999, 2},
		{"reread", both, progressOf(reread), ContinueResume, 101, 3},
		{"newer server read", []Manga{harbor, newer}, progressOf(mid), ContinueResume, 205, 6},
		{"tie keeps local", []Manga{tie}, progressOf(mid), ContinueResume, 101, 4},
		{"server first unread", []Manga{remoteDone}, progressOf(), ContinueNext, 206, 0},
	}
	for _, c := range cases {
		got := PickContinue(c.mangas, c.progress, harborChapters())
		if c.state == "" {
			if got != nil {
				t.Errorf("%s: got %+v", c.name, got)
			}
			continue
		}
		if got == nil || got.State != c.state || got.ChapterID != c.chapter || got.Index != c.index {
			t.Errorf("%s: got %+v", c.name, got)
		}
	}
}

func TestChapterName(t *testing.T) {
	for name, want := range map[string]string{"Chapter 12": "", "Ch. 12: Rain": "Rain", "Rain": "Rain", "Chapter 120": "Chapter 120"} {
		var target ContinueTarget
		target.setLabel(ChapterLabel(Chapter{Name: name, ChapterNumber: 12}))
		if target.ChapterNumber != 12 || target.ChapterName != want {
			t.Errorf("%s: got %v %q", name, target.ChapterNumber, target.ChapterName)
		}
	}
}

func TestStringTimestamps(t *testing.T) {
	manga := mapManga(map[string]any{"id": 1.0, "lastReadChapter": map[string]any{"id": 5.0, "lastReadAt": "1790049826"}})
	if manga.LastReadAt != 1790049826 {
		t.Fatalf("got %d", manga.LastReadAt)
	}
}

func TestContinueAcrossRestartOfflineAndServers(t *testing.T) {
	server := mockSuwayomi(t)
	defer server.Close()
	store, _ := OpenStore(t.TempDir())
	app := NewApp(store)
	if err := app.SaveServer(server.URL, "none", "", "", "mock"); err != nil {
		t.Fatal(err)
	}
	shelf, err := app.Shelf(true)
	if err != nil {
		t.Fatal(err)
	}
	if target := shelf["continue"].(*ContinueTarget); target != nil {
		t.Fatalf("unexpected target %+v", target)
	}
	if _, err := app.Chapters(11, true); err != nil {
		t.Fatal(err)
	}
	if _, err := app.OpenChapter(11, 101, true); err != nil {
		t.Fatal(err)
	}
	if _, err := app.Turn(1); err != nil {
		t.Fatal(err)
	}
	// A filter that hides the title keeps the target.
	mystery := 2
	app.Settings.CategoryID = &mystery
	_ = store.SaveSettings(app.Settings)

	server.Close()
	app = NewApp(store)
	shelf, err = app.Shelf(true)
	if err != nil {
		t.Fatal(err)
	}
	target := shelf["continue"].(*ContinueTarget)
	if shelf["offline"] != true || target == nil || target.ChapterID != 101 || target.Index != 1 || target.ChapterTitle != "#1  Start" {
		t.Fatalf("offline %v target %+v", shelf["offline"], target)
	}
	state, err := app.ContinueReading()
	if err != nil {
		t.Fatal(err)
	}
	if state["index"] != 1 || state["manga_title"] != "Harbor" || state["chapter_title"] != "#1  Start" {
		t.Fatalf("state %+v", state)
	}
	var closed map[string]any
	_ = json.Unmarshal([]byte(app.Handle(`{"op":"close_chapter","to_library":true}`)), &closed)
	if closed["sections"] == nil || closed["continue"] == nil {
		t.Fatalf("closed %+v", closed)
	}

	// The next chapter is not cached, so opening it offline fails cleanly.
	if _, err := app.ContinueReading(); err != nil {
		t.Fatal(err)
	}
	if _, err := app.Turn(1); err != nil {
		t.Fatal(err)
	}
	_ = app.CloseChapter()
	if target := app.continueTarget(false); target == nil || target.State != ContinueNext || target.ChapterID != 102 {
		t.Fatalf("target %+v", target)
	}
	if !app.continueTarget(false).Unavailable {
		t.Fatal("uncached chapter should be marked unavailable offline")
	}
	if _, err := app.ContinueReading(); err == nil || err.Error() != "not_downloaded" {
		t.Fatalf("expected an offline error, got %v", err)
	}
	if target := app.continueTarget(false); target == nil || target.ChapterID != 102 {
		t.Fatalf("target after failure %+v", target)
	}

	// Another server never sees this server's library or progress.
	if err := app.SaveServer("http://127.0.0.1:1", "none", "", "", "other"); err != nil {
		t.Fatal(err)
	}
	if _, err := app.Shelf(true); err == nil {
		t.Fatal("served another server's cached library")
	}
	if target := app.continueTarget(false); target != nil {
		t.Fatalf("leaked target %+v", target)
	}
}
