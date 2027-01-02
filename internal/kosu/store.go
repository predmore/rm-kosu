package kosu

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

const AutoLimitBytes = 256 * 1024 * 1024

type Store struct {
	Root string
}

func OpenStore(root string) (*Store, error) {
	if err := os.MkdirAll(root, 0o755); err != nil {
		return nil, err
	}
	for _, dir := range []string{"covers", "pages"} {
		if err := os.MkdirAll(filepath.Join(root, "cache", dir), 0o755); err != nil {
			return nil, err
		}
	}
	return &Store{Root: root}, nil
}

func SafeID(value any) (string, error) {
	text := strings.TrimSpace(fmt.Sprint(value))
	if text == "" {
		return "", fmt.Errorf("bad_id")
	}
	for _, r := range text {
		if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') || r == '-' || r == '_' {
			continue
		}
		return "", fmt.Errorf("bad_id")
	}
	return text, nil
}

func (s *Store) settingsPath() string { return filepath.Join(s.Root, "settings.json") }
func (s *Store) progressPath() string { return filepath.Join(s.Root, "progress.json") }
func (s *Store) libraryPath() string  { return filepath.Join(s.Root, "library.json") }
func (s *Store) cacheRoot() string    { return filepath.Join(s.Root, "cache") }

func writeJSON(path string, value any) error {
	data, err := json.MarshalIndent(value, "", "  ")
	if err != nil {
		return err
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

func readJSON(path string, dest any) error {
	data, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	return json.Unmarshal(data, dest)
}

func DefaultSettings() Settings {
	return Settings{
		Direction:    "rtl",
		Sort:         "title",
		ChapterOrder: "desc",
		Prefetch:     2,
	}
}

func (s *Store) LoadSettings() Settings {
	settings := DefaultSettings()
	_ = readJSON(s.settingsPath(), &settings)
	if settings.Direction != "ltr" {
		settings.Direction = "rtl"
	}
	settings.Sort = NormalizeSort(settings.Sort)
	if settings.ChapterOrder != "asc" {
		settings.ChapterOrder = "desc"
	}
	if settings.Prefetch < 0 {
		settings.Prefetch = 2
	}
	return settings
}

func (s *Store) SaveSettings(settings Settings) error {
	return writeJSON(s.settingsPath(), settings)
}

func (s *Store) LoadProgress() ProgressStore {
	store := EmptyProgress()
	_ = readJSON(s.progressPath(), &store)
	return NormalizeProgress(store)
}

func (s *Store) SaveProgress(store ProgressStore) error {
	return writeJSON(s.progressPath(), store)
}

func (s *Store) LoadLibrary() LibraryCache {
	var cache LibraryCache
	_ = readJSON(s.libraryPath(), &cache)
	return cache
}

func (s *Store) SaveLibrary(cache LibraryCache) error {
	return writeJSON(s.libraryPath(), cache)
}

func (s *Store) CoverPath(serverID string, mangaID int, ext string) (string, error) {
	server, err := SafeID(serverID)
	if err != nil {
		return "", err
	}
	manga, err := SafeID(mangaID)
	if err != nil {
		return "", err
	}
	dir := filepath.Join(s.cacheRoot(), "covers", server)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	return filepath.Join(dir, manga+ext), nil
}

func (s *Store) FindCover(serverID string, mangaID int) string {
	for _, ext := range []string{".jpg", ".png", ".webp", ".gif", ".img"} {
		path, err := s.CoverPath(serverID, mangaID, ext)
		if err != nil {
			return ""
		}
		if _, err := os.Stat(path); err == nil {
			return path
		}
	}
	return ""
}

func (s *Store) ChapterDir(serverID string, chapterID int) (string, error) {
	server, err := SafeID(serverID)
	if err != nil {
		return "", err
	}
	chapter, err := SafeID(chapterID)
	if err != nil {
		return "", err
	}
	dir := filepath.Join(s.cacheRoot(), "pages", server, chapter)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	return dir, nil
}

func (s *Store) ManifestPath(serverID string, chapterID int) (string, error) {
	dir, err := s.ChapterDir(serverID, chapterID)
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, "manifest.json"), nil
}

func (s *Store) LoadManifest(serverID string, chapterID int) (Manifest, bool) {
	path, err := s.ManifestPath(serverID, chapterID)
	if err != nil {
		return Manifest{}, false
	}
	var manifest Manifest
	if readJSON(path, &manifest) != nil || len(manifest.Pages) == 0 {
		return Manifest{}, false
	}
	return manifest, true
}

func (s *Store) SaveManifest(serverID string, manifest Manifest) error {
	path, err := s.ManifestPath(serverID, manifest.ChapterID)
	if err != nil {
		return err
	}
	return writeJSON(path, manifest)
}

func (s *Store) PagePath(serverID string, chapterID, index int, ext string) (string, error) {
	dir, err := s.ChapterDir(serverID, chapterID)
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, fmt.Sprintf("%04d%s", index, ext)), nil
}

func (s *Store) FindPage(serverID string, chapterID, index int) string {
	for _, ext := range []string{".jpg", ".png", ".webp", ".gif", ".img"} {
		path, err := s.PagePath(serverID, chapterID, index, ext)
		if err != nil {
			return ""
		}
		if _, err := os.Stat(path); err == nil {
			return path
		}
	}
	return ""
}

// HasPage reports whether a page is cached without creating directories.
func (s *Store) HasPage(serverID string, chapterID, index int) bool {
	server, err := SafeID(serverID)
	if err != nil {
		return false
	}
	dir := filepath.Join(s.cacheRoot(), "pages", server, fmt.Sprint(chapterID))
	if _, err := os.Stat(filepath.Join(dir, "manifest.json")); err != nil {
		return false
	}
	return s.FindPage(serverID, chapterID, index) != ""
}

func dirSize(path string) int64 {
	var total int64
	_ = filepath.Walk(path, func(_ string, info os.FileInfo, err error) error {
		if err != nil || info.IsDir() {
			return nil
		}
		total += info.Size()
		return nil
	})
	return total
}

func (s *Store) PruneCache() error {
	pagesRoot := filepath.Join(s.cacheRoot(), "pages")
	type entry struct {
		path      string
		size      int64
		usedAt    int64
		protected bool
	}
	var entries []entry
	_ = filepath.Walk(pagesRoot, func(path string, info os.FileInfo, err error) error {
		if err != nil || info.IsDir() || info.Name() != "manifest.json" {
			return nil
		}
		var manifest Manifest
		if readJSON(path, &manifest) != nil {
			return nil
		}
		dir := filepath.Dir(path)
		protected := manifest.OfflineSaved
		entries = append(entries, entry{
			path:      dir,
			size:      dirSize(dir),
			usedAt:    manifest.UsedAt,
			protected: protected,
		})
		return nil
	})
	coversRoot := filepath.Join(s.cacheRoot(), "covers")
	_ = filepath.Walk(coversRoot, func(path string, info os.FileInfo, err error) error {
		if err != nil || info.IsDir() {
			return nil
		}
		entries = append(entries, entry{
			path:   path,
			size:   info.Size(),
			usedAt: info.ModTime().Unix(),
		})
		return nil
	})
	var automatic []entry
	var total int64
	for _, item := range entries {
		if item.protected {
			continue
		}
		automatic = append(automatic, item)
		total += item.size
	}
	for i := 0; i < len(automatic); i++ {
		for j := i + 1; j < len(automatic); j++ {
			if automatic[j].usedAt < automatic[i].usedAt || (automatic[j].usedAt == automatic[i].usedAt && automatic[j].path < automatic[i].path) {
				automatic[i], automatic[j] = automatic[j], automatic[i]
			}
		}
	}
	for _, item := range automatic {
		if total <= AutoLimitBytes {
			break
		}
		_ = os.RemoveAll(item.path)
		total -= item.size
	}
	return nil
}

func (s *Store) DeleteCache() error {
	if err := os.RemoveAll(s.cacheRoot()); err != nil {
		return err
	}
	return os.MkdirAll(s.cacheRoot(), 0o755)
}
