package kosu

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

const PageSize = 50

type Client struct {
	Server *Server
	HTTP   *http.Client
	Now    func() time.Time
	OnAuth func(Server)
}

func NewClient(server *Server) *Client {
	return &Client{
		Server: server,
		HTTP: &http.Client{
			Timeout: 30 * time.Second,
			CheckRedirect: func(req *http.Request, via []*http.Request) error {
				return http.ErrUseLastResponse
			},
		},
		Now: time.Now,
	}
}

func (c *Client) remember() {
	if c.OnAuth != nil && c.Server != nil {
		c.OnAuth(*c.Server)
	}
}

func errorReason(message string) string {
	reason := message
	if i := strings.IndexAny(reason, "\r\n"); i >= 0 {
		reason = reason[:i]
	}
	reason = strings.TrimPrefix(reason, "Exception while fetching data (/login) : ")
	if strings.HasPrefix(reason, "Exception while fetching data (") {
		if idx := strings.Index(reason, ") : "); idx >= 0 {
			reason = reason[idx+4:]
		}
	}
	reason = Trim(reason)
	if reason == "" {
		return "graphql"
	}
	return reason
}

func unauthorizedMessage(message string) bool {
	lower := strings.ToLower(message)
	return strings.Contains(lower, "unauthorized") ||
		strings.Contains(lower, "unauthenticated") ||
		strings.Contains(lower, "incorrect username or password")
}

func (c *Client) do(req *http.Request) (int, []byte, http.Header, error) {
	resp, err := c.HTTP.Do(req)
	if err != nil {
		return 0, nil, nil, err
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		return resp.StatusCode, nil, resp.Header, err
	}
	return resp.StatusCode, body, resp.Header, nil
}

func (c *Client) graphqlOnce(query string, variables map[string]any, anonymous bool) (map[string]any, error) {
	endpoint, err := GraphQLURL(c.Server.BaseURL)
	if err != nil {
		return nil, err
	}
	payload, err := json.Marshal(map[string]any{
		"query":     query,
		"variables": variables,
	})
	if err != nil {
		return nil, err
	}
	req, err := http.NewRequest(http.MethodPost, endpoint, bytes.NewReader(payload))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json")
	if !anonymous {
		for key, values := range RequestHeaders(*c.Server) {
			for _, value := range values {
				req.Header.Add(key, value)
			}
		}
	}
	status, body, headers, err := c.do(req)
	if err != nil {
		return nil, fmt.Errorf("network: %w", err)
	}
	if Rejected(status, headers) {
		return nil, fmt.Errorf("unauthorized")
	}
	if status < 200 || status >= 300 {
		return nil, fmt.Errorf("http %d", status)
	}
	var decoded struct {
		Data   map[string]any `json:"data"`
		Errors []struct {
			Message string `json:"message"`
		} `json:"errors"`
	}
	if err := json.Unmarshal(body, &decoded); err != nil {
		return nil, fmt.Errorf("bad_json")
	}
	if len(decoded.Errors) > 0 {
		reason := errorReason(decoded.Errors[0].Message)
		if unauthorizedMessage(reason) {
			return nil, fmt.Errorf("unauthorized")
		}
		return nil, fmt.Errorf("%s", reason)
	}
	return decoded.Data, nil
}

func (c *Client) ensureFreshToken() error {
	if c.Server.AuthMode != "ui_login" {
		return nil
	}
	if AccessTokenFresh(*c.Server, c.Now()) {
		return nil
	}
	if c.Server.RefreshToken != "" {
		return c.refresh()
	}
	if c.Server.AccessToken != "" && c.Server.AccessExpiresAt == 0 {
		return nil
	}
	return fmt.Errorf("unauthorized")
}

func (c *Client) refresh() error {
	data, err := c.graphqlOnce(QueryRefresh, map[string]any{
		"refreshToken": c.Server.RefreshToken,
	}, true)
	if err != nil {
		return err
	}
	refresh, _ := data["refreshToken"].(map[string]any)
	access, _ := refresh["accessToken"].(string)
	if access == "" {
		return fmt.Errorf("unauthorized")
	}
	c.storeAccess(access, "")
	return nil
}

func (c *Client) storeAccess(token, refresh string) {
	c.Server.AccessToken = token
	if refresh != "" {
		c.Server.RefreshToken = refresh
	}
	c.Server.AccessExpiresAt = JWTExpiry(token)
	c.remember()
}

func (c *Client) retryUnauthorized() error {
	if c.Server.AuthMode == "ui_login" {
		return c.refresh()
	}
	if c.Server.AuthMode == "simple_login" {
		return c.SimpleLogin(c.Server.Username, c.Server.Password)
	}
	return fmt.Errorf("unauthorized")
}

func (c *Client) GraphQL(query string, variables map[string]any, anonymous bool) (map[string]any, error) {
	if !anonymous {
		if err := c.ensureFreshToken(); err != nil {
			return nil, err
		}
	}
	data, err := c.graphqlOnce(query, variables, anonymous)
	if err != nil && err.Error() == "unauthorized" && !anonymous &&
		(c.Server.AuthMode == "ui_login" || c.Server.AuthMode == "simple_login") {
		if retryErr := c.retryUnauthorized(); retryErr != nil {
			return nil, fmt.Errorf("unauthorized")
		}
		return c.graphqlOnce(query, variables, anonymous)
	}
	return data, err
}

func (c *Client) About() (map[string]any, error) {
	data, err := c.GraphQL(QueryAbout, nil, false)
	if err != nil {
		return nil, err
	}
	about, _ := data["aboutServer"].(map[string]any)
	if about == nil {
		return nil, fmt.Errorf("graphql")
	}
	return about, nil
}

func (c *Client) Login(username, password string) error {
	data, err := c.GraphQL(QueryLogin, map[string]any{
		"username": username,
		"password": password,
	}, true)
	if err != nil {
		return err
	}
	login, _ := data["login"].(map[string]any)
	access, _ := login["accessToken"].(string)
	refresh, _ := login["refreshToken"].(string)
	if access == "" {
		return fmt.Errorf("unauthorized")
	}
	c.Server.Username = username
	c.Server.Password = password
	c.storeAccess(access, refresh)
	return nil
}

func (c *Client) SimpleLogin(username, password string) error {
	loginURL, err := LoginURL(c.Server.BaseURL)
	if err != nil {
		return err
	}
	form := url.Values{}
	form.Set("user", username)
	form.Set("pass", password)
	req, err := http.NewRequest(http.MethodPost, loginURL, strings.NewReader(form.Encode()))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	status, _, headers, err := c.do(req)
	if err != nil {
		return fmt.Errorf("network: %w", err)
	}
	cookie := CookieFromHeaders(headers)
	redirected := status == 301 || status == 302 || status == 303 || status == 307
	if cookie != "" && redirected {
		c.Server.Username = username
		c.Server.Password = password
		c.Server.Cookie = cookie
		c.remember()
		return nil
	}
	return fmt.Errorf("simple_login_failed")
}

func (c *Client) Connect() error {
	switch c.Server.AuthMode {
	case "ui_login":
		if c.Server.AccessToken != "" {
			if _, err := c.About(); err == nil {
				return nil
			}
		}
		if err := c.Login(c.Server.Username, c.Server.Password); err != nil {
			return err
		}
	case "simple_login":
		if err := c.SimpleLogin(c.Server.Username, c.Server.Password); err != nil {
			return err
		}
	}
	_, err := c.About()
	return err
}

func asInt(value any) int {
	switch n := value.(type) {
	case float64:
		return int(n)
	case int:
		return n
	case json.Number:
		i, _ := n.Int64()
		return int(i)
	default:
		return 0
	}
}

// asInt64 also reads strings, which is how Suwayomi encodes timestamps.
func asInt64(value any) int64 {
	if text, ok := value.(string); ok {
		n, _ := strconv.ParseInt(strings.TrimSpace(text), 10, 64)
		return n
	}
	return int64(asInt(value))
}

func asString(value any) string {
	text, _ := value.(string)
	return text
}

func asBool(value any) bool {
	flag, _ := value.(bool)
	return flag
}

func mapManga(node map[string]any) Manga {
	manga := Manga{
		ID:        asInt(node["id"]),
		Title:     asString(node["title"]),
		Author:    asString(node["author"]),
		Status:    asString(node["status"]),
		Unread:    asInt(node["unreadCount"]),
		InLibrary: asBool(node["inLibrary"]),
		Letter:    LetterTile(asString(node["title"])),
	}
	if cats, ok := node["categories"].(map[string]any); ok {
		if nodes, ok := cats["nodes"].([]any); ok {
			for _, item := range nodes {
				if row, ok := item.(map[string]any); ok {
					manga.CategoryIDs = append(manga.CategoryIDs, asInt(row["id"]))
				}
			}
		}
	}
	if last, ok := node["lastReadChapter"].(map[string]any); ok {
		manga.LastReadChapterID = asInt(last["id"])
		manga.LastReadPage = asInt(last["lastPageRead"])
		manga.LastReadAt = asInt64(last["lastReadAt"])
		manga.LastReadFinished = asBool(last["isRead"])
		manga.LastReadName = summaryLabel(last)
	}
	if first, ok := node["firstUnreadChapter"].(map[string]any); ok {
		manga.FirstUnreadChapterID = asInt(first["id"])
		manga.FirstUnreadName = summaryLabel(first)
	}
	return manga
}

func summaryLabel(node map[string]any) string {
	chapter := mapChapter(node)
	if chapter.Name == "" && chapter.ChapterNumber == 0 {
		return ""
	}
	return ChapterLabel(chapter)
}

func asFloat(value any) float64 {
	switch n := value.(type) {
	case float64:
		return n
	case int:
		return float64(n)
	case json.Number:
		f, _ := n.Float64()
		return f
	default:
		return 0
	}
}

func mapChapter(node map[string]any) Chapter {
	pageCount := asInt(node["pageCount"])
	return Chapter{
		ID:            asInt(node["id"]),
		MangaID:       asInt(node["mangaId"]),
		Name:          asString(node["name"]),
		ChapterNumber: asFloat(node["chapterNumber"]),
		SourceOrder:   asInt(node["sourceOrder"]),
		PageCount:     pageCount,
		LastPageRead:  asInt(node["lastPageRead"]),
		LastReadAt:    asInt64(node["lastReadAt"]),
		IsRead:        asBool(node["isRead"]),
		IsDownloaded:  asBool(node["isDownloaded"]),
		Scanlator:     asString(node["scanlator"]),
	}
}

func (c *Client) Library() ([]Category, []Manga, error) {
	var categories []Category
	var mangas []Manga
	offset := 0
	for page := 0; page < 100; page++ {
		data, err := c.GraphQL(QueryLibrary, map[string]any{
			"first":  PageSize,
			"offset": offset,
		}, false)
		if err != nil {
			return nil, nil, err
		}
		if page == 0 {
			if cats, ok := data["categories"].(map[string]any); ok {
				if nodes, ok := cats["nodes"].([]any); ok {
					for _, item := range nodes {
						row, _ := item.(map[string]any)
						categories = append(categories, Category{
							ID:      asInt(row["id"]),
							Name:    asString(row["name"]),
							Order:   asInt(row["order"]),
							Default: asBool(row["default"]),
						})
					}
				}
			}
		}
		mangasNode, _ := data["mangas"].(map[string]any)
		nodes, _ := mangasNode["nodes"].([]any)
		for _, item := range nodes {
			row, _ := item.(map[string]any)
			mangas = append(mangas, mapManga(row))
		}
		pageInfo, _ := mangasNode["pageInfo"].(map[string]any)
		hasNext := asBool(pageInfo["hasNextPage"])
		offset += len(nodes)
		if !hasNext || len(nodes) == 0 {
			break
		}
	}
	return categories, mangas, nil
}

func (c *Client) Chapters(mangaID int) (Manga, []Chapter, error) {
	data, err := c.GraphQL(QueryChapters, map[string]any{"mangaId": mangaID}, false)
	if err != nil {
		return Manga{}, nil, err
	}
	mangaNode, _ := data["manga"].(map[string]any)
	manga := mapManga(mangaNode)
	var chapters []Chapter
	if list, ok := data["chapters"].(map[string]any); ok {
		if nodes, ok := list["nodes"].([]any); ok {
			for _, item := range nodes {
				row, _ := item.(map[string]any)
				chapters = append(chapters, mapChapter(row))
			}
		}
	}
	if len(chapters) == 0 {
		fetched, fetchErr := c.GraphQL(QueryFetchChapters, map[string]any{"mangaId": mangaID}, false)
		if fetchErr != nil {
			return manga, nil, fetchErr
		}
		payload, _ := fetched["fetchChapters"].(map[string]any)
		if nodes, ok := payload["chapters"].([]any); ok {
			for _, item := range nodes {
				row, _ := item.(map[string]any)
				chapters = append(chapters, mapChapter(row))
			}
		}
	}
	return manga, chapters, nil
}

func (c *Client) FetchPages(chapterID int) ([]string, Chapter, error) {
	data, err := c.GraphQL(QueryFetchPages, map[string]any{"chapterId": chapterID}, false)
	if err != nil {
		return nil, Chapter{}, err
	}
	payload, _ := data["fetchChapterPages"].(map[string]any)
	var pages []string
	if raw, ok := payload["pages"].([]any); ok {
		for _, item := range raw {
			page, _ := item.(string)
			absolute, joinErr := PageURL(c.Server.BaseURL, page)
			if joinErr != nil {
				return nil, Chapter{}, joinErr
			}
			pages = append(pages, absolute)
		}
	}
	chapterNode, _ := payload["chapter"].(map[string]any)
	return pages, mapChapter(chapterNode), nil
}

func (c *Client) UpdateProgress(chapterID, lastPageRead int, isRead bool) error {
	_, err := c.GraphQL(QueryUpdateProgress, map[string]any{
		"ids":          []int{chapterID},
		"lastPageRead": lastPageRead,
		"isRead":       isRead,
	}, false)
	return err
}

func (c *Client) Download(rawURL string) ([]byte, error) {
	if err := c.ensureFreshToken(); err != nil {
		return nil, err
	}
	attempt := func() ([]byte, int, http.Header, error) {
		req, err := http.NewRequest(http.MethodGet, rawURL, nil)
		if err != nil {
			return nil, 0, nil, err
		}
		for key, values := range ImageHeaders(c.Server.BaseURL, rawURL, RequestHeaders(*c.Server)) {
			for _, value := range values {
				req.Header.Add(key, value)
			}
		}
		status, body, headers, err := c.do(req)
		return body, status, headers, err
	}
	body, status, headers, err := attempt()
	if err != nil {
		return nil, fmt.Errorf("network: %w", err)
	}
	own := SameOrigin(c.Server.BaseURL, rawURL)
	if own && Rejected(status, headers) && (c.Server.AuthMode == "ui_login" || c.Server.AuthMode == "simple_login") {
		if retryErr := c.retryUnauthorized(); retryErr != nil {
			return nil, fmt.Errorf("unauthorized")
		}
		body, status, headers, err = attempt()
		if err != nil {
			return nil, fmt.Errorf("network: %w", err)
		}
	}
	if own && Rejected(status, headers) {
		return nil, fmt.Errorf("unauthorized")
	}
	if status == 424 {
		return nil, fmt.Errorf("source_failed")
	}
	if status < 200 || status >= 300 {
		return nil, fmt.Errorf("http %d", status)
	}
	return body, nil
}
