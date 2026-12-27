package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"

	"github.com/predmore/rm-kosu/internal/appload"
	"github.com/predmore/rm-kosu/internal/kosu"
)

func dataDir() string {
	if dir := os.Getenv("KOSU_DATA"); dir != "" {
		return dir
	}
	if home, err := os.UserHomeDir(); err == nil && home != "" {
		return filepath.Join(home, ".local", "share", "rm-kosu")
	}
	return filepath.Join(".", "data")
}

func main() {
	httpAddr := flag.String("http", "", "serve the JSON API on this address for desktop preview")
	data := flag.String("data", "", "data directory")
	flag.Parse()

	root := *data
	if root == "" {
		root = dataDir()
	}
	store, err := kosu.OpenStore(root)
	if err != nil {
		log.Fatal(err)
	}
	app := kosu.NewApp(store)

	if *httpAddr != "" {
		serveHTTP(app, *httpAddr)
		return
	}

	socket := appload.SocketArg()
	if socket == "" {
		fmt.Fprintln(os.Stderr, "usage: kosu-backend <appload-socket> | kosu-backend --http 127.0.0.1:8765")
		os.Exit(2)
	}
	conn, err := appload.Dial(socket)
	if err != nil {
		log.Fatal(err)
	}
	defer conn.Close()
	for {
		msg, err := conn.Read()
		if err != nil {
			return
		}
		if msg.Type == appload.MsgSystemTerminate {
			return
		}
		if msg.Type == appload.MsgSystemNewCoordinator {
			_ = conn.Write(100, app.Handle(`{"op":"hello"}`))
			continue
		}
		reply := app.Handle(msg.Contents)
		if err := conn.Write(msg.Type+1000, reply); err != nil {
			return
		}
	}
}

func serveHTTP(app *kosu.App, addr string) {
	mux := http.NewServeMux()
	mux.HandleFunc("/rpc", func(w http.ResponseWriter, r *http.Request) {
		body, err := io.ReadAll(r.Body)
		if err != nil {
			http.Error(w, err.Error(), 400)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(app.Handle(string(body))))
	})
	mux.HandleFunc("/file", func(w http.ResponseWriter, r *http.Request) {
		path := r.URL.Query().Get("path")
		if path == "" {
			http.NotFound(w, r)
			return
		}
		http.ServeFile(w, r, path)
	})
	mux.HandleFunc("/health", func(w http.ResponseWriter, r *http.Request) {
		_ = json.NewEncoder(w).Encode(map[string]any{"ok": true})
	})
	listener, err := net.Listen("tcp", addr)
	if err != nil {
		log.Fatal(err)
	}
	log.Printf("kosu preview API on http://%s", listener.Addr())
	log.Fatal(http.Serve(listener, mux))
}
