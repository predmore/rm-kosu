package kosu

import (
	"bytes"
	"net/http"
)

func ImageExt(data []byte) string {
	switch {
	case len(data) >= 3 && data[0] == 0xff && data[1] == 0xd8 && data[2] == 0xff:
		return ".jpg"
	case len(data) >= 8 && bytes.Equal(data[:8], []byte{137, 80, 78, 71, 13, 10, 26, 10}):
		return ".png"
	case len(data) >= 12 && string(data[:4]) == "RIFF" && string(data[8:12]) == "WEBP":
		return ".webp"
	case len(data) >= 6 && (string(data[:6]) == "GIF87a" || string(data[:6]) == "GIF89a"):
		return ".gif"
	default:
		return ".img"
	}
}

func ImageHeaders(base, absolute string, auth http.Header) http.Header {
	headers := make(http.Header)
	if SameOrigin(base, absolute) {
		for key, values := range auth {
			for _, value := range values {
				headers.Add(key, value)
			}
		}
	}
	return headers
}
