package kosu

import (
	"fmt"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
)

// Continue states.
const (
	ContinueResume = "resume" // reopen the chapter in progress
	ContinueNext   = "next"   // the last chapter is finished; start the next one
)

const chapterListsKept = 8

// ContinueTarget is where the library's continue control leads.
type ContinueTarget struct {
	MangaID       int     `json:"manga_id"`
	MangaTitle    string  `json:"manga_title"`
	ChapterID     int     `json:"chapter_id"`
	ChapterTitle  string  `json:"chapter_title"`
	ChapterNumber float64 `json:"chapter_number"`
	ChapterName   string  `json:"chapter_name"`
	Index         int     `json:"index"`
	PageCount     int     `json:"page_count"`
	State         string  `json:"state"`
	Unavailable   bool    `json:"unavailable"`
	CoverFile     string  `json:"cover_file,omitempty"`
	Letter        string  `json:"letter"`

	stamp int64
}

type ChapterList struct {
	SavedAt  int64     `json:"saved_at"`
	Chapters []Chapter `json:"chapters"`
}

func chapterKey(id int) string { return strconv.Itoa(id) }

func recordFor(progress map[string]ProgressRecord, id int) *ProgressRecord {
	if record, ok := progress[chapterKey(id)]; ok {
		return &record
	}
	return nil
}

var labelPattern = regexp.MustCompile(`^#(-?[0-9.]+)(?:\s+(.*))?$`)

// splitLabel recovers the number and name from a stored ChapterLabel.
func splitLabel(label string) (float64, string) {
	label = strings.TrimSpace(label)
	match := labelPattern.FindStringSubmatch(label)
	if match == nil {
		return 0, label
	}
	number, err := strconv.ParseFloat(match[1], 64)
	if err != nil {
		return 0, label
	}
	return number, match[2]
}

// chapterName drops a name that only repeats the chapter number.
func chapterName(number float64, name string) string {
	name = strings.TrimSpace(name)
	if number <= 0 {
		return name
	}
	digits := strconv.FormatFloat(number, 'f', -1, 64)
	lower := strings.ToLower(name)
	for _, lead := range []string{"chapter ", "chapter", "chap. ", "ch. ", "ch.", "ch ", "ch", "#", ""} {
		rest, found := strings.CutPrefix(lower, lead+digits)
		if !found {
			continue
		}
		if rest == "" {
			return ""
		}
		trimmed := strings.TrimLeft(rest, " ")
		for _, sep := range []string{":", "-", "–", "—", ". "} {
			if strings.HasPrefix(trimmed, sep) {
				return strings.TrimSpace(name[len(name)-len(trimmed)+len(sep):])
			}
		}
	}
	return name
}

func (t *ContinueTarget) setChapter(chapter Chapter) {
	t.ChapterID = chapter.ID
	t.ChapterTitle = ChapterLabel(chapter)
	t.ChapterNumber = chapter.ChapterNumber
	t.ChapterName = chapterName(chapter.ChapterNumber, chapter.Name)
	if chapter.PageCount > 0 {
		t.PageCount = chapter.PageCount
	}
}

func (t *ContinueTarget) setLabel(label string) {
	t.ChapterTitle = label
	number, name := splitLabel(label)
	t.ChapterNumber = number
	t.ChapterName = chapterName(number, name)
}

// latestRead returns the newest reading position in one title. A strictly
// newer server read wins; a tie keeps the local page.
func latestRead(manga Manga, progress map[string]ProgressRecord) (ContinueTarget, bool, bool) {
	var best *ProgressRecord
	for _, record := range progress {
		if record.MangaID != manga.ID || record.UpdatedAt <= 0 {
			continue
		}
		if best == nil || record.UpdatedAt > best.UpdatedAt ||
			(record.UpdatedAt == best.UpdatedAt && record.ChapterID > best.ChapterID) {
			copied := record
			best = &copied
		}
	}
	target := ContinueTarget{MangaID: manga.ID, MangaTitle: manga.Title, State: ContinueResume}
	if manga.LastReadChapterID != 0 && manga.LastReadAt > 0 && (best == nil || manga.LastReadAt > best.UpdatedAt) {
		target.ChapterID = manga.LastReadChapterID
		target.setLabel(manga.LastReadName)
		target.Index = ResumeIndex(&ProgressRecord{LastPageRead: manga.LastReadPage}, 0)
		target.stamp = manga.LastReadAt
		if record := recordFor(progress, target.ChapterID); record != nil {
			target.PageCount = record.PageCount
			if record.ChapterTitle != "" {
				target.setLabel(record.ChapterTitle)
			}
		}
		return target, manga.LastReadFinished, true
	}
	if best == nil {
		return target, false, false
	}
	target.ChapterID = best.ChapterID
	target.ChapterTitle = best.ChapterTitle
	if target.ChapterTitle == "" && manga.LastReadChapterID == best.ChapterID {
		target.setLabel(manga.LastReadName)
	}
	target.Index = ResumeIndex(best, best.PageCount)
	target.PageCount = best.PageCount
	target.stamp = best.UpdatedAt
	return target, best.IsRead, true
}

// chapterDone reports whether a chapter is behind the reader. A read chapter
// left partway through is being reread, so it still resumes there.
func chapterDone(target ContinueTarget, isRead bool) bool {
	if !isRead {
		return false
	}
	return !(target.PageCount > 1 && target.Index > 0 && target.Index < target.PageCount-1)
}

type readCandidate struct {
	manga  Manga
	target ContinueTarget
	isRead bool
}

// readCandidates lists titles in the library, most recently read first.
func readCandidates(mangas []Manga, progress map[string]ProgressRecord) []readCandidate {
	var out []readCandidate
	for _, manga := range mangas {
		if target, isRead, ok := latestRead(manga, progress); ok {
			out = append(out, readCandidate{manga, target, isRead})
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].target.stamp != out[j].target.stamp {
			return out[i].target.stamp > out[j].target.stamp
		}
		return out[i].manga.ID > out[j].manga.ID
	})
	return out
}

// PickContinue chooses the most recently read title that still has
// something to read.
func PickContinue(mangas []Manga, progress map[string]ProgressRecord, lists map[string]ChapterList) *ContinueTarget {
	for _, candidate := range readCandidates(mangas, progress) {
		if target := candidate.resolve(progress, lists[chapterKey(candidate.manga.ID)].Chapters); target != nil {
			return target
		}
	}
	return nil
}

// resolve returns nil when the title has nothing left to read.
func (c readCandidate) resolve(progress map[string]ProgressRecord, list []Chapter) *ContinueTarget {
	target, finished := c.target, c.isRead
	target.Letter = LetterTile(c.manga.Title)
	chapters := SortChapters(list, "asc")
	at := -1
	for i, chapter := range chapters {
		if chapter.ID == target.ChapterID {
			at = i
			target.setChapter(chapter)
			if chapter.LastReadAt > target.stamp {
				target.Index, finished, target.stamp = ReadingState(chapter, recordFor(progress, chapter.ID))
			}
			break
		}
	}
	target.Index = ResumeIndex(&ProgressRecord{LastPageRead: target.Index}, target.PageCount)
	if len(chapters) > 0 && at < 0 {
		// The list may predate this chapter, so trust the library summary.
		chapters = nil
	}
	if !chapterDone(target, finished) {
		return &target
	}

	next := ContinueTarget{
		MangaID: target.MangaID, MangaTitle: target.MangaTitle, Letter: target.Letter,
		State: ContinueNext, stamp: target.stamp,
	}
	if len(chapters) > 0 {
		// Look forward first, then at earlier chapters that were skipped.
		order := append(append([]Chapter(nil), chapters[at+1:]...), chapters[:at]...)
		for _, chapter := range order {
			if chapter.ID == target.ChapterID {
				continue
			}
			index, isRead, stamp := ReadingState(chapter, recordFor(progress, chapter.ID))
			if isRead {
				continue
			}
			next.setChapter(chapter)
			if stamp > 0 && index > 0 {
				next.Index = index
				next.State = ContinueResume
			}
			return &next
		}
		return nil
	}
	first := c.manga.FirstUnreadChapterID
	record := recordFor(progress, first)
	if first != 0 && first != target.ChapterID && (record == nil || !record.IsRead) {
		next.ChapterID = first
		next.setLabel(c.manga.FirstUnreadName)
		return &next
	}
	return nil
}

func (a *App) rememberChapters(mangaID int, chapters []Chapter, now int64) {
	if len(chapters) == 0 {
		return
	}
	if a.Library.ChapterLists == nil {
		a.Library.ChapterLists = map[string]ChapterList{}
	}
	slim := make([]Chapter, 0, len(chapters))
	for _, chapter := range chapters {
		chapter.Scanlator = ""
		slim = append(slim, chapter)
	}
	a.Library.ChapterLists[chapterKey(mangaID)] = ChapterList{SavedAt: now, Chapters: slim}
	if len(a.Library.ChapterLists) > chapterListsKept {
		keys := make([]string, 0, len(a.Library.ChapterLists))
		for key := range a.Library.ChapterLists {
			keys = append(keys, key)
		}
		progress := a.progressMap()
		recent := map[string]int64{}
		for _, record := range progress {
			key := chapterKey(record.MangaID)
			if record.UpdatedAt > recent[key] {
				recent[key] = record.UpdatedAt
			}
		}
		keep := chapterKey(mangaID)
		rank := func(key string) int64 {
			if recent[key] > 0 {
				return recent[key]
			}
			return -1
		}
		sort.Slice(keys, func(i, j int) bool {
			if (keys[i] == keep) != (keys[j] == keep) {
				return keys[i] == keep
			}
			if rank(keys[i]) != rank(keys[j]) {
				return rank(keys[i]) > rank(keys[j])
			}
			return a.Library.ChapterLists[keys[i]].SavedAt > a.Library.ChapterLists[keys[j]].SavedAt
		})
		for _, key := range keys[chapterListsKept:] {
			delete(a.Library.ChapterLists, key)
		}
	}
	_ = a.Store.SaveLibrary(a.Library)
}

// continueTarget builds the target for the shelf. With fetch set, it loads
// the chapter list when a finished chapter needs its successor.
func (a *App) continueTarget(fetch bool) *ContinueTarget {
	server := a.ActiveServer()
	if server == nil {
		return nil
	}
	progress := a.progressMap()
	fetches := 0
	for _, candidate := range readCandidates(a.Library.Mangas, progress) {
		key := chapterKey(candidate.manga.ID)
		list, cached := a.Library.ChapterLists[key]
		target := candidate.resolve(progress, list.Chapters)
		known := false
		for _, chapter := range list.Chapters {
			if chapter.ID == candidate.target.ChapterID {
				known = true
				break
			}
		}
		stale := !known || target == nil && (candidate.target.stamp > list.SavedAt || candidate.manga.Unread > 0)
		if fetch && (candidate.isRead || cached) && stale && fetches < 2 {
			fetches++
			if client, err := a.client(); err == nil {
				if _, chapters, err := client.Chapters(candidate.manga.ID); err == nil {
					a.rememberChapters(candidate.manga.ID, chapters, time.Now().Unix())
					target = candidate.resolve(progress, chapters)
				}
			}
		}
		if target == nil {
			continue
		}
		target.CoverFile = a.Store.FindCover(server.ID, target.MangaID)
		target.Unavailable = a.offline && !a.Store.HasPage(server.ID, target.ChapterID, target.Index)
		return target
	}
	return nil
}

// ContinueReading opens the continue target at its saved page.
func (a *App) ContinueReading() (map[string]any, error) {
	target := a.continueTarget(false)
	if target == nil {
		return nil, fmt.Errorf("no_progress")
	}
	progress := a.progressMap()
	key := chapterKey(target.ChapterID)
	previous, known := progress[key]
	record := previous
	if !known || record.LastPageRead != target.Index {
		record.ChapterID = target.ChapterID
		record.MangaID = target.MangaID
		record.LastPageRead = target.Index
		record.PageCount = target.PageCount
		record.UpdatedAt, record.SyncedAt = 0, 0
		if target.State == ContinueResume {
			record.UpdatedAt, record.SyncedAt = target.stamp, target.stamp
		}
	}
	record.MangaTitle = target.MangaTitle
	if target.ChapterTitle != "" {
		record.ChapterTitle = target.ChapterTitle
	}
	progress[key] = record
	state, err := a.OpenChapter(target.MangaID, target.ChapterID, false)
	if err != nil {
		if known {
			progress[key] = previous
		} else {
			delete(progress, key)
		}
		a.Session = nil
		if strings.HasPrefix(err.Error(), "network") {
			a.offline = true
			return nil, fmt.Errorf("not_downloaded")
		}
		return nil, err
	}
	return state, nil
}
