package kosu

import (
	"fmt"
	"net/url"
	"strings"
)

func Trim(value string) string {
	return strings.TrimSpace(value)
}

func NormalizeBase(value string) (string, error) {
	raw := strings.TrimRight(Trim(value), "/")
	parsed, err := url.Parse(raw)
	if err != nil || parsed.Host == "" || parsed.Scheme == "" {
		return "", fmt.Errorf("invalid_url")
	}
	scheme := strings.ToLower(parsed.Scheme)
	if scheme != "http" && scheme != "https" {
		return "", fmt.Errorf("invalid_url")
	}
	parsed.Scheme = scheme
	parsed.Fragment = ""
	parsed.RawQuery = ""
	return strings.TrimRight(parsed.String(), "/"), nil
}

func Origin(raw string) string {
	parsed, err := url.Parse(raw)
	if err != nil || parsed.Scheme == "" || parsed.Host == "" {
		return ""
	}
	return strings.ToLower(parsed.Scheme) + "://" + strings.ToLower(parsed.Host)
}

func SameOrigin(base, absolute string) bool {
	left := Origin(base)
	right := Origin(absolute)
	return left != "" && left == right
}

func Join(base, path string) (string, error) {
	if path == "" {
		return "", fmt.Errorf("bad_url")
	}
	if strings.HasPrefix(path, "http://") || strings.HasPrefix(path, "https://") {
		return path, nil
	}
	root, err := NormalizeBase(base)
	if err != nil {
		return "", err
	}
	if !strings.HasPrefix(path, "/") {
		path = "/" + path
	}
	return root + path, nil
}

func GraphQLURL(base string) (string, error) {
	return Join(base, "/api/graphql")
}

func LoginURL(base string) (string, error) {
	return Join(base, "/login.html")
}

func CoverURL(base string, mangaID int) (string, error) {
	return Join(base, fmt.Sprintf("/api/v1/manga/%d/thumbnail", mangaID))
}

func StripQueryParam(raw, name string) string {
	parsed, err := url.Parse(raw)
	if err != nil {
		return raw
	}
	query := parsed.Query()
	query.Del(name)
	parsed.RawQuery = query.Encode()
	return parsed.String()
}

func PageURL(base, raw string) (string, error) {
	absolute, err := Join(base, raw)
	if err != nil {
		return "", err
	}
	return StripQueryParam(absolute, "updateProgress"), nil
}

func ServerID(base string) string {
	parsed, err := url.Parse(base)
	if err != nil {
		return "server"
	}
	host := parsed.Host
	host = strings.ReplaceAll(host, ":", "_")
	host = strings.ReplaceAll(host, ".", "_")
	if host == "" {
		return "server"
	}
	return host
}
