package appload

import (
	"encoding/binary"
	"fmt"
	"net"
	"os"
)

const (
	MaxPackageSize          = 10485760
	MsgSystemTerminate      = 0xFFFFFFFF
	MsgSystemNewCoordinator = 0xFFFFFFFE
)

type Message struct {
	Type     uint32
	Contents string
}

type Conn struct {
	conn *net.UnixConn
}

func Dial(path string) (*Conn, error) {
	addr := net.UnixAddr{Name: path, Net: "unixpacket"}
	conn, err := net.DialUnix("unixpacket", nil, &addr)
	if err != nil {
		return nil, err
	}
	return &Conn{conn: conn}, nil
}

func Listen(path string) (*net.UnixListener, error) {
	_ = os.Remove(path)
	addr := net.UnixAddr{Name: path, Net: "unixpacket"}
	return net.ListenUnix("unixpacket", &addr)
}

func Accept(listener *net.UnixListener) (*Conn, error) {
	conn, err := listener.AcceptUnix()
	if err != nil {
		return nil, err
	}
	return &Conn{conn: conn}, nil
}

func (c *Conn) Close() error {
	return c.conn.Close()
}

func readPacket(conn *net.UnixConn) ([]byte, error) {
	buf := make([]byte, MaxPackageSize)
	n, _, err := conn.ReadFromUnix(buf)
	if err != nil {
		return nil, err
	}
	return buf[:n], nil
}

func (c *Conn) Read() (Message, error) {
	header, err := readPacket(c.conn)
	if err != nil {
		return Message{}, err
	}
	if len(header) < 8 {
		return Message{}, fmt.Errorf("short header")
	}
	msgType := binary.LittleEndian.Uint32(header[0:4])
	length := binary.LittleEndian.Uint32(header[4:8])
	if length > MaxPackageSize {
		return Message{}, fmt.Errorf("message too large")
	}
	if length == 0 {
		return Message{Type: msgType}, nil
	}
	body, err := readPacket(c.conn)
	if err != nil {
		return Message{}, err
	}
	if uint32(len(body)) != length {
		return Message{}, fmt.Errorf("short body")
	}
	return Message{Type: msgType, Contents: string(body)}, nil
}

func (c *Conn) Write(msgType uint32, contents string) error {
	body := []byte(contents)
	header := make([]byte, 8)
	binary.LittleEndian.PutUint32(header[0:4], msgType)
	binary.LittleEndian.PutUint32(header[4:8], uint32(len(body)))
	if _, err := c.conn.Write(header); err != nil {
		return err
	}
	if len(body) == 0 {
		return nil
	}
	_, err := c.conn.Write(body)
	return err
}

func SocketArg() string {
	if len(os.Args) > 1 {
		return os.Args[1]
	}
	return ""
}
