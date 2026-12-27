package kosu

func EmptyProgress() ProgressStore {
	return ProgressStore{Version: 1, Servers: map[string]map[string]ProgressRecord{}}
}

func NormalizeProgress(store ProgressStore) ProgressStore {
	clean := EmptyProgress()
	for serverID, bucket := range store.Servers {
		if serverID == "" || bucket == nil {
			continue
		}
		clean.Servers[serverID] = map[string]ProgressRecord{}
		for id, record := range bucket {
			if record.ChapterID == 0 {
				continue
			}
			clean.Servers[serverID][id] = record
		}
	}
	return clean
}

func ProgressBucket(store *ProgressStore, serverID string) map[string]ProgressRecord {
	if store.Servers == nil {
		store.Servers = map[string]map[string]ProgressRecord{}
	}
	bucket := store.Servers[serverID]
	if bucket == nil {
		bucket = map[string]ProgressRecord{}
		store.Servers[serverID] = bucket
	}
	return bucket
}

func IsDirty(record ProgressRecord) bool {
	if record.SyncedAt == 0 {
		return record.UpdatedAt != 0
	}
	return record.UpdatedAt > record.SyncedAt
}

func FromServer(chapter Chapter, mangaID int) ProgressRecord {
	pageCount := chapter.PageCount
	if pageCount < 0 {
		pageCount = 0
	}
	index := chapter.LastPageRead
	if index < 0 {
		index = 0
	}
	if pageCount > 0 && index > pageCount-1 {
		index = pageCount - 1
	}
	return ProgressRecord{
		ChapterID:    chapter.ID,
		MangaID:      mangaID,
		LastPageRead: index,
		PageCount:    pageCount,
		IsRead:       chapter.IsRead,
		UpdatedAt:    chapter.LastReadAt,
		SyncedAt:     chapter.LastReadAt,
	}
}

func MergeProgress(local *ProgressRecord, chapter Chapter, mangaID int) (ProgressRecord, bool) {
	remote := FromServer(chapter, mangaID)
	if local != nil {
		remote.MangaTitle = local.MangaTitle
		remote.ChapterTitle = local.ChapterTitle
		if local.IsRead {
			remote.IsRead = true
		}
	}
	if local == nil {
		return remote, false
	}
	if chapter.LastReadAt > local.UpdatedAt {
		return remote, false
	}
	kept := *local
	return kept, IsDirty(kept)
}

func TouchProgress(previous *ProgressRecord, mangaID, chapterID int, mangaTitle, chapterTitle string, index, pageCount int, now int64) ProgressRecord {
	if pageCount <= 0 && previous != nil {
		pageCount = previous.PageCount
	}
	if index < 0 {
		index = 0
	}
	if pageCount > 0 && index > pageCount-1 {
		index = pageCount - 1
	}
	isRead := pageCount > 0 && index >= pageCount-1
	if previous != nil && previous.IsRead {
		isRead = true
	}
	record := ProgressRecord{
		ChapterID:    chapterID,
		MangaID:      mangaID,
		MangaTitle:   mangaTitle,
		ChapterTitle: chapterTitle,
		LastPageRead: index,
		PageCount:    pageCount,
		IsRead:       isRead,
		UpdatedAt:    now,
	}
	if previous != nil {
		if record.MangaTitle == "" {
			record.MangaTitle = previous.MangaTitle
		}
		if record.ChapterTitle == "" {
			record.ChapterTitle = previous.ChapterTitle
		}
	}
	return record
}

func ResumeIndex(record *ProgressRecord, pageCount int) int {
	index := 0
	if record != nil {
		index = record.LastPageRead
	}
	if index < 0 {
		index = 0
	}
	count := pageCount
	if count <= 0 && record != nil {
		count = record.PageCount
	}
	if count > 0 && index > count-1 {
		index = count - 1
	}
	return index
}

func RetainSavedPage(previous *ProgressRecord, index int) int {
	if index != 0 || previous == nil {
		return index
	}
	if previous.LastPageRead > 0 {
		return previous.LastPageRead
	}
	return 0
}
