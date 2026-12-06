// Package client is a reference Mac and phone client for roof-relay, used by the tests and by relay-probe. The real
// Mac side lives in the helper (bridge/), the real phone side in the iPhone app; both follow relay/README.md.
package client

import (
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"

	"github.com/coder/websocket"
	"github.com/gaurav8936/oneroof/relay/server"
)

var b64u = base64.RawURLEncoding

// Mac is a connected, proven Mac connection.
type Mac struct {
	ID    string
	Ready map[string]any
	ws    *websocket.Conn
	// Control receives every JSON control message after "ready"; Frames every binary frame (stream id, payload).
	Control chan map[string]any
	Frames  chan Frame
	Done    chan struct{}
	Err     error
}

// Frame is one multiplexed message.
type Frame struct {
	Stream  uint32
	Payload []byte
}

// NewKey makes a Mac key pair (X25519).
func NewKey() (*ecdh.PrivateKey, error) { return ecdh.X25519().GenerateKey(rand.Reader) }

// WSURL turns https://host into wss://host (http → ws).
func WSURL(base, path string) string {
	u := strings.TrimRight(base, "/")
	u = strings.Replace(u, "https://", "wss://", 1)
	u = strings.Replace(u, "http://", "ws://", 1)
	return u + path
}

// DialMac connects as the Mac holding key, answers the challenge and waits for "ready". The returned error from a
// refused hello carries the close status (websocket.CloseStatus).
func DialMac(ctx context.Context, base string, key *ecdh.PrivateKey) (*Mac, error) {
	return DialMacAs(ctx, base, key, server.MacIDFromKey(key.PublicKey().Bytes()))
}

// DialMacAs lets a test claim an id that does not match the key.
func DialMacAs(ctx context.Context, base string, key *ecdh.PrivateKey, id string) (*Mac, error) {
	return dialMac(ctx, base, key, id, true)
}

// DialMacFrozen connects and proves, then never reads again: pings go unanswered (a half-dead connection).
func DialMacFrozen(ctx context.Context, base string, key *ecdh.PrivateKey) (*Mac, error) {
	return dialMac(ctx, base, key, server.MacIDFromKey(key.PublicKey().Bytes()), false)
}

func dialMac(ctx context.Context, base string, key *ecdh.PrivateKey, id string, loop bool) (*Mac, error) {
	h := http.Header{}
	h.Set("X-Roof-Mac", id)
	ws, resp, err := websocket.Dial(ctx, WSURL(base, "/v1/mac"), &websocket.DialOptions{HTTPHeader: h})
	if err != nil {
		if resp != nil {
			return nil, fmt.Errorf("dial: HTTP %d: %w", resp.StatusCode, err)
		}
		return nil, err
	}
	ws.SetReadLimit(1 << 20)
	read := func() (map[string]any, error) {
		typ, b, err := ws.Read(ctx)
		if err != nil {
			return nil, err
		}
		if typ != websocket.MessageText {
			return nil, errors.New("expected text")
		}
		var m map[string]any
		return m, json.Unmarshal(b, &m)
	}
	ch, err := read()
	if err != nil {
		return nil, err
	}
	if ch["type"] != "challenge" {
		return nil, fmt.Errorf("expected challenge, got %v", ch["type"])
	}
	e, _ := b64u.DecodeString(ch["e"].(string))
	n, _ := b64u.DecodeString(ch["n"].(string))
	pub, err := ecdh.X25519().NewPublicKey(e)
	if err != nil {
		return nil, err
	}
	shared, err := key.ECDH(pub)
	if err != nil {
		return nil, err
	}
	hello, _ := json.Marshal(map[string]any{"type": "hello", "v": server.Protocol,
		"mk": b64u.EncodeToString(key.PublicKey().Bytes()), "proof": b64u.EncodeToString(server.HelloProof(shared, n, id))})
	if err := ws.Write(ctx, websocket.MessageText, hello); err != nil {
		return nil, err
	}
	ready, err := read()
	if err != nil {
		return nil, err
	}
	if ready["type"] != "ready" {
		ws.Close(websocket.StatusNormalClosure, "")
		return nil, fmt.Errorf("refused: %v", ready)
	}
	m := &Mac{ID: id, Ready: ready, ws: ws, Control: make(chan map[string]any, 64), Frames: make(chan Frame, 256),
		Done: make(chan struct{})}
	if loop {
		go m.loop()
	}
	return m, nil
}

func (m *Mac) loop() {
	defer close(m.Done)
	for {
		typ, b, err := m.ws.Read(context.Background())
		if err != nil {
			m.Err = err
			return
		}
		if typ == websocket.MessageBinary {
			id, p, err := server.DecodeFrame(b)
			if err == nil {
				m.Frames <- Frame{id, p}
			}
			continue
		}
		var c map[string]any
		if json.Unmarshal(b, &c) == nil {
			m.Control <- c
		}
	}
}

// Send writes payload to a phone stream.
func (m *Mac) Send(ctx context.Context, stream uint32, payload []byte) error {
	return m.ws.Write(ctx, websocket.MessageBinary, server.EncodeFrame(stream, payload))
}

// SendRaw writes a raw binary message (tests: short frames).
func (m *Mac) SendRaw(ctx context.Context, b []byte) error {
	return m.ws.Write(ctx, websocket.MessageBinary, b)
}

// SendJSON writes a control message.
func (m *Mac) SendJSON(ctx context.Context, v any) error {
	b, _ := json.Marshal(v)
	return m.ws.Write(ctx, websocket.MessageText, b)
}

// Close closes normally.
func (m *Mac) Close() { m.ws.Close(websocket.StatusNormalClosure, "bye") }

// Abandon drops the TCP connection without a close frame (a Mac that vanished).
func (m *Mac) Abandon() { m.ws.CloseNow() }

// NextControl waits for a control message of the given type (others are skipped).
func (m *Mac) NextControl(ctx context.Context, typ string) (map[string]any, error) {
	for {
		select {
		case c := <-m.Control:
			if c["type"] == typ {
				return c, nil
			}
		case <-m.Done:
			return nil, fmt.Errorf("mac connection ended: %v", m.Err)
		case <-ctx.Done():
			return nil, fmt.Errorf("waiting for %q: %w", typ, ctx.Err())
		}
	}
}

// Phone is one phone stream.
type Phone struct{ WS *websocket.Conn }

// DialPhone opens /v1/phone?mac=<id>. On a refusal before the upgrade the error names the HTTP status.
func DialPhone(ctx context.Context, base, macID string) (*Phone, int, error) {
	ws, resp, err := websocket.Dial(ctx, WSURL(base, "/v1/phone?mac="+macID), nil)
	if err != nil {
		code := 0
		if resp != nil {
			code = resp.StatusCode
		}
		return nil, code, err
	}
	ws.SetReadLimit(1 << 20)
	return &Phone{ws}, 101, nil
}

// Send writes one binary message.
func (p *Phone) Send(ctx context.Context, b []byte) error {
	return p.WS.Write(ctx, websocket.MessageBinary, b)
}

// Recv reads one message.
func (p *Phone) Recv(ctx context.Context) ([]byte, error) {
	_, b, err := p.WS.Read(ctx)
	return b, err
}

// Close closes normally.
func (p *Phone) Close() { p.WS.Close(websocket.StatusNormalClosure, "bye") }

// Within is a context with a timeout (helper for callers).
func Within(d time.Duration) (context.Context, context.CancelFunc) {
	return context.WithTimeout(context.Background(), d)
}
