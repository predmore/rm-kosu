package kosu

import (
	"fmt"
	"sort"
	"strings"
)

func ChapterLabel(chapter Chapter) string {
	name := chapter.Name
	numberText := ""
	if chapter.ChapterNumber != 0 {
		if chapter.ChapterNumber == float64(int(chapter.ChapterNumber)) {
			numberText = fmt.Sprintf("%d", int(chapter.ChapterNumber))
		} else {
			numberText = fmt.Sprintf("%v", chapter.ChapterNumber)
		}
	}
	if numberText != "" && name != "" {
		return "#" + numberText + "  " + name
	}
	if numberText != "" {
		return "#" + numberText
	}
	if name != "" {
		return name
	}
	return fmt.Sprintf("Chapter %d", chapter.ID)
}

func SortChapters(chapters []Chapter, order string) []Chapter {
	copyChapters := append([]Chapter(nil), chapters...)
	sort.SliceStable(copyChapters, func(i, j int) bool {
		left := copyChapters[i]
		right := copyChapters[j]
		if left.SourceOrder == right.SourceOrder {
			return left.ID < right.ID
		}
		if order == "asc" {
			return left.SourceOrder < right.SourceOrder
		}
		return left.SourceOrder > right.SourceOrder
	})
	return copyChapters
}

func FilterCategory(mangas []Manga, categoryID *int) []Manga {
	if categoryID == nil {
		return mangas
	}
	var filtered []Manga
	for _, manga := range mangas {
		for _, id := range manga.CategoryIDs {
			if id == *categoryID {
				filtered = append(filtered, manga)
				break
			}
		}
	}
	return filtered
}

func NormalizeSort(sortName string) string {
	switch sortName {
	case "title", "title_desc", "unread", "last_read":
		return sortName
	default:
		return "title"
	}
}

func ReadingState(chapter Chapter, record *ProgressRecord) (index int, isRead bool, stamp int64) {
	serverTime := chapter.LastReadAt
	localTime := int64(-1)
	if record != nil {
		localTime = record.UpdatedAt
	}
	if record != nil && localTime >= serverTime {
		pageCount := chapter.PageCount
		if record.PageCount > pageCount {
			pageCount = record.PageCount
		}
		return ResumeIndex(record, pageCount), record.IsRead, localTime
	}
	remote := ProgressRecord{
		LastPageRead: chapter.LastPageRead,
		PageCount:    chapter.PageCount,
		IsRead:       chapter.IsRead,
	}
	if record != nil && record.IsRead {
		remote.IsRead = true
	}
	return ResumeIndex(&remote, chapter.PageCount), remote.IsRead, serverTime
}

func ChapterBadge(chapter Chapter, record *ProgressRecord) string {
	_, isRead, stamp := ReadingState(chapter, record)
	if isRead {
		return "read"
	}
	if stamp > 0 {
		return "started"
	}
	return ""
}

func MangaIsUnread(manga Manga, chapters []Chapter, progress map[string]ProgressRecord) bool {
	if len(chapters) > 0 {
		for _, chapter := range chapters {
			var record *ProgressRecord
			if progress != nil {
				if found, ok := progress[fmt.Sprintf("%d", chapter.ID)]; ok {
					record = &found
				}
			}
			_, isRead, _ := ReadingState(chapter, record)
			if !isRead {
				return true
			}
		}
		return false
	}
	if manga.Unread > 0 || manga.FirstUnreadChapterID != 0 {
		return true
	}
	for _, record := range progress {
		if record.MangaID == manga.ID && !record.IsRead {
			return true
		}
	}
	return false
}

func LastReadStamp(manga Manga, progress map[string]ProgressRecord) int64 {
	stamp := manga.LastReadAt
	for _, record := range progress {
		if record.MangaID == manga.ID && record.UpdatedAt > stamp {
			stamp = record.UpdatedAt
		}
	}
	return stamp
}

func SortMangas(mangas []Manga, sortName string, progress map[string]ProgressRecord) []Manga {
	sortName = NormalizeSort(sortName)
	copyMangas := append([]Manga(nil), mangas...)
	sort.SliceStable(copyMangas, func(i, j int) bool {
		left := copyMangas[i]
		right := copyMangas[j]
		if sortName == "unread" && left.Unread != right.Unread {
			return left.Unread > right.Unread
		}
		if sortName == "last_read" {
			leftStamp := LastReadStamp(left, progress)
			rightStamp := LastReadStamp(right, progress)
			if leftStamp != rightStamp {
				return leftStamp > rightStamp
			}
		}
		leftTitle := strings.ToLower(left.Title)
		rightTitle := strings.ToLower(right.Title)
		if leftTitle != rightTitle {
			if sortName == "title_desc" {
				return leftTitle > rightTitle
			}
			return leftTitle < rightTitle
		}
		return left.ID < right.ID
	})
	return copyMangas
}

func LetterTile(title string) string {
	title = strings.TrimSpace(title)
	if title == "" {
		return "?"
	}
	return strings.ToUpper(string([]rune(title)[0]))
}

func GroupByCategory(mangas []Manga, categories []Category) []ShelfSection {
	byID := map[int][]Manga{}
	var uncategorized []Manga
	for _, manga := range mangas {
		if len(manga.CategoryIDs) == 0 {
			uncategorized = append(uncategorized, manga)
			continue
		}
		for _, id := range manga.CategoryIDs {
			byID[id] = append(byID[id], manga)
		}
	}
	var sections []ShelfSection
	seen := map[int]bool{}
	for _, category := range categories {
		seen[category.ID] = true
		items := byID[category.ID]
		if len(items) == 0 {
			continue
		}
		sections = append(sections, ShelfSection{
			ID:     fmt.Sprintf("%d", category.ID),
			Title:  category.Name,
			Mangas: items,
		})
	}
	var extraIDs []int
	for id := range byID {
		if !seen[id] {
			extraIDs = append(extraIDs, id)
		}
	}
	sort.Ints(extraIDs)
	for _, id := range extraIDs {
		sections = append(sections, ShelfSection{
			ID:     fmt.Sprintf("%d", id),
			Title:  fmt.Sprintf("Category %d", id),
			Mangas: byID[id],
		})
	}
	if len(uncategorized) > 0 {
		sections = append(sections, ShelfSection{
			ID:     "uncategorized",
			Title:  "Uncategorized",
			Mangas: uncategorized,
		})
	}
	return sections
}

func PrepareShelf(mangas []Manga, categories []Category, settings Settings, progress map[string]ProgressRecord) []ShelfSection {
	filtered := FilterCategory(mangas, settings.CategoryID)
	if settings.UnreadOnly {
		var unread []Manga
		for _, manga := range filtered {
			if MangaIsUnread(manga, nil, progress) {
				unread = append(unread, manga)
			}
		}
		filtered = unread
	}
	sorted := SortMangas(filtered, settings.Sort, progress)
	if settings.CategoryID != nil {
		title := "Category"
		for _, category := range categories {
			if category.ID == *settings.CategoryID {
				title = category.Name
				break
			}
		}
		return []ShelfSection{{
			ID:     fmt.Sprintf("%d", *settings.CategoryID),
			Title:  title,
			Mangas: sorted,
		}}
	}
	return GroupByCategory(sorted, categories)
}

func OpenPlan(hasManifest, online bool) string {
	if hasManifest {
		return "cache"
	}
	if online {
		return "fetch"
	}
	return "unavailable"
}
