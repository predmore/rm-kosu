package kosu

import (
	"encoding/json"
	"fmt"
)

type Request struct {
	Op            string `json:"op"`
	BaseURL       string `json:"base_url"`
	AuthMode      string `json:"auth_mode"`
	Username      string `json:"username"`
	Password      string `json:"password"`
	Name          string `json:"name"`
	Refresh       bool   `json:"refresh"`
	MangaID       int    `json:"manga_id"`
	ChapterID     int    `json:"chapter_id"`
	StartAtFirst  bool   `json:"start_at_first"`
	Delta         int    `json:"delta"`
	Index         int    `json:"index"`
	Direction     string `json:"direction"`
	Sort          string `json:"sort"`
	ChapterOrder  string `json:"chapter_order"`
	UnreadOnly    bool   `json:"unread_only"`
	CategoryID    *int   `json:"category_id"`
	ClearCategory bool   `json:"clear_category"`
	ToLibrary     bool   `json:"to_library"`
}

func (a *App) Handle(raw string) string {
	var req Request
	if err := json.Unmarshal([]byte(raw), &req); err != nil {
		return encode(map[string]any{"ok": false, "error": "bad_json"})
	}
	result, err := a.dispatch(req)
	if err != nil {
		return encode(map[string]any{"ok": false, "error": err.Error()})
	}
	if result == nil {
		result = map[string]any{}
	}
	result["ok"] = true
	return encode(result)
}

func encode(value any) string {
	data, err := json.Marshal(value)
	if err != nil {
		return `{"ok":false,"error":"encode"}`
	}
	return string(data)
}

func (a *App) dispatch(req Request) (map[string]any, error) {
	switch req.Op {
	case "hello", "snapshot":
		return a.Snapshot(), nil
	case "save_server":
		if err := a.SaveServer(req.BaseURL, req.AuthMode, req.Username, req.Password, req.Name); err != nil {
			return nil, err
		}
		if err := a.Connect(); err != nil {
			return nil, err
		}
		return a.Shelf(true)
	case "library":
		return a.Shelf(req.Refresh)
	case "cover":
		path, err := a.FetchCover(req.MangaID)
		if err != nil {
			return nil, err
		}
		return map[string]any{"manga_id": req.MangaID, "cover_file": path}, nil
	case "chapters":
		return a.Chapters(req.MangaID, req.Refresh)
	case "open":
		return a.OpenChapter(req.MangaID, req.ChapterID, req.StartAtFirst)
	case "continue":
		return a.ContinueReading()
	case "turn":
		return a.Turn(req.Delta)
	case "page":
		if a.Session == nil {
			return nil, fmt.Errorf("no_session")
		}
		path, err := a.EnsurePage(req.Index)
		if err != nil {
			return nil, err
		}
		a.Session.Index = req.Index
		a.recordProgress(req.Index, false)
		return a.readerState(path), nil
	case "close_chapter":
		mangaID := 0
		if a.Session != nil {
			mangaID = a.Session.MangaID
		}
		if err := a.CloseChapter(); err != nil {
			return nil, err
		}
		if mangaID != 0 && !req.ToLibrary {
			if chapters, err := a.Chapters(mangaID, false); err == nil {
				chapters["closed"] = true
				return chapters, nil
			}
		}
		shelf, err := a.Shelf(false)
		if err != nil {
			return nil, err
		}
		shelf["closed"] = true
		return shelf, nil
	case "settings":
		category := req.CategoryID
		if req.ClearCategory {
			category = nil
		} else if category == nil {
			category = a.Settings.CategoryID
		}
		if err := a.UpdateSettings(req.Direction, req.Sort, req.ChapterOrder, req.UnreadOnly, category); err != nil {
			return nil, err
		}
		return a.Shelf(false)
	case "save_offline":
		if err := a.SaveOffline(req.MangaID); err != nil {
			return nil, err
		}
		return map[string]any{"saved": true}, nil
	case "delete_cache":
		if err := a.Store.DeleteCache(); err != nil {
			return nil, err
		}
		return map[string]any{"deleted": true}, nil
	case "sync":
		a.pushDirty()
		return map[string]any{"synced": true}, nil
	default:
		return nil, fmt.Errorf("unknown_op")
	}
}
