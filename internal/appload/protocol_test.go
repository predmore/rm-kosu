package appload

import (
	"path/filepath"
	"testing"
)

func TestSeqpacketRoundTrip(t *testing.T) {
	path := filepath.Join(t.TempDir(), "sock")
	listener, err := Listen(path)
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	done := make(chan Message, 1)
	go func() {
		conn, err := Accept(listener)
		if err != nil {
			return
		}
		defer conn.Close()
		msg, err := conn.Read()
		if err != nil {
			return
		}
		_ = conn.Write(msg.Type+1000, `{"ok":true}`)
		done <- msg
	}()
	client, err := Dial(path)
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	if err := client.Write(7, `{"op":"hello"}`); err != nil {
		t.Fatal(err)
	}
	reply, err := client.Read()
	if err != nil {
		t.Fatal(err)
	}
	got := <-done
	if got.Type != 7 || got.Contents != `{"op":"hello"}` {
		t.Fatalf("got %+v", got)
	}
	if reply.Type != 1007 || reply.Contents != `{"ok":true}` {
		t.Fatalf("reply %+v", reply)
	}
}
