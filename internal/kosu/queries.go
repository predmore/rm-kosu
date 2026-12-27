package kosu

const QueryAbout = `
query KosuAbout {
  aboutServer { name version revision }
}
`

const QueryLogin = `
mutation KosuLogin($username: String!, $password: String!) {
  login(input: { username: $username, password: $password }) {
    accessToken
    refreshToken
  }
}
`

const QueryRefresh = `
mutation KosuRefresh($refreshToken: String!) {
  refreshToken(input: { refreshToken: $refreshToken }) {
    accessToken
  }
}
`

const QueryLibrary = `
query KosuLibrary($first: Int!, $offset: Int!) {
  categories(order: [{ by: ORDER, byType: ASC }]) {
    nodes { id name order default }
  }
  mangas(
    condition: { inLibrary: true }
    order: [{ by: TITLE, byType: ASC }]
    first: $first
    offset: $offset
  ) {
    nodes {
      id
      title
      author
      status
      unreadCount
      categories { nodes { id } }
      lastReadChapter { id name chapterNumber lastPageRead lastReadAt isRead }
      firstUnreadChapter { id name chapterNumber }
    }
    pageInfo { hasNextPage }
    totalCount
  }
}
`

const QueryChapters = `
query KosuChapters($mangaId: Int!) {
  manga(id: $mangaId) {
    id
    title
    author
    status
    unreadCount
  }
  chapters(
    condition: { mangaId: $mangaId }
    order: [{ by: SOURCE_ORDER, byType: ASC }]
  ) {
    nodes {
      id
      mangaId
      name
      chapterNumber
      sourceOrder
      pageCount
      lastPageRead
      lastReadAt
      isRead
      isDownloaded
      scanlator
    }
  }
}
`

const QueryFetchChapters = `
mutation KosuFetchChapters($mangaId: Int!) {
  fetchChapters(input: { mangaId: $mangaId }) {
    chapters {
      id
      mangaId
      name
      chapterNumber
      sourceOrder
      pageCount
      lastPageRead
      lastReadAt
      isRead
      scanlator
    }
  }
}
`

const QueryFetchPages = `
mutation KosuFetchPages($chapterId: Int!) {
  fetchChapterPages(input: { chapterId: $chapterId }) {
    pages
    chapter { id mangaId pageCount lastPageRead lastReadAt isRead }
  }
}
`

const QueryUpdateProgress = `
mutation KosuUpdateProgress($ids: [Int!]!, $lastPageRead: Int, $isRead: Boolean) {
  updateChapters(input: { ids: $ids, patch: { lastPageRead: $lastPageRead, isRead: $isRead } }) {
    chapters { id lastPageRead lastReadAt isRead pageCount }
  }
}
`
