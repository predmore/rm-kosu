package kosu

import (
	"encoding/base64"
	"encoding/json"
	"net/http"
	"strings"
	"time"
)

const RefreshSkewSeconds = 60

func BasicToken(username, password string) string {
	return base64.StdEncoding.EncodeToString([]byte(username + ":" + password))
}

func JWTExpiry(token string) int64 {
	parts := strings.Split(token, ".")
	if len(parts) < 2 {
		return 0
	}
	payload, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil {
		padded := parts[1]
		switch len(padded) % 4 {
		case 2:
			padded += "=="
		case 3:
			padded += "="
		}
		payload, err = base64.URLEncoding.DecodeString(padded)
		if err != nil {
			return 0
		}
	}
	var data struct {
		Exp int64 `json:"exp"`
	}
	if json.Unmarshal(payload, &data) != nil {
		return 0
	}
	return data.Exp
}

func HeaderValue(headers http.Header, name string) string {
	if headers == nil {
		return ""
	}
	return headers.Get(name)
}

func Rejected(status int, headers http.Header) bool {
	if status == 401 || status == 403 {
		return true
	}
	return HeaderValue(headers, "WWW-Authenticate") != ""
}

func CookiePair(value string) string {
	value = strings.TrimSpace(value)
	if value == "" {
		return ""
	}
	part := strings.Split(value, ";")[0]
	name, cookie, ok := strings.Cut(part, "=")
	if !ok || strings.TrimSpace(name) == "" || strings.TrimSpace(cookie) == "" {
		return ""
	}
	return strings.TrimSpace(name) + "=" + strings.TrimSpace(cookie)
}

func CookieFromHeaders(headers http.Header) string {
	if headers == nil {
		return ""
	}
	values := headers.Values("Set-Cookie")
	var pairs []string
	for _, value := range values {
		if pair := CookiePair(value); pair != "" {
			pairs = append(pairs, pair)
		}
	}
	return strings.Join(pairs, "; ")
}

func RequestHeaders(server Server) http.Header {
	headers := make(http.Header)
	switch server.AuthMode {
	case "basic_auth":
		headers.Set("Authorization", "Basic "+BasicToken(server.Username, server.Password))
	case "ui_login":
		if server.AccessToken != "" {
			headers.Set("Authorization", "Bearer "+server.AccessToken)
		}
	case "simple_login":
		if server.Cookie != "" {
			headers.Set("Cookie", server.Cookie)
		}
	}
	return headers
}

func AccessTokenFresh(server Server, now time.Time) bool {
	if server.AuthMode != "ui_login" {
		return true
	}
	if server.AccessToken == "" {
		return false
	}
	if server.AccessExpiresAt == 0 {
		return true
	}
	return server.AccessExpiresAt-now.Unix() > RefreshSkewSeconds
}
