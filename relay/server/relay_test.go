package server_test

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"io"
	"log/slog"
	"math/big"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/gaurav8936/oneroof/relay/client"
	"github.com/gaurav8936/oneroof/relay/server"
)

type syncBuf struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (s *syncBuf) Write(p []byte) (int, error) { s.mu.Lock(); defer s.mu.Unlock(); return s.b.Write(p) }
func (s *syncBuf) String() string              { s.mu.Lock(); defer s.mu.Unlock(); return s.b.String() }

func testCfg() server.Config {
	c := server.Default()
	c.Commit = "abcdef123456"
	c.PingInterval = 200 * time.Millisecond
	c.PingTimeout = 300 * time.Millisecond
	c.BusyProbeTimeout = 300 * time.Millisecond
	c.HelloTimeout = 2 * time.Second
	c.SendTimeout = time.Second
	c.IPBurst = 1000
	c.IPPerMinute = 1000
	return c
}

type rig struct {
	t    *testing.T
	srv  *server.Server
	http *httptest.Server
	logs *syncBuf
}

func start(t *testing.T, cfg server.Config, apnsClient *http.Client) *rig {
	t.Helper()
	logs := &syncBuf{}
	s := server.New(cfg, slog.New(slog.NewJSONHandler(logs, nil)), apnsClient)
	h := httptest.NewServer(s.Handler())
	ctx, cancel := context.WithCancel(context.Background())
	go s.Background(ctx)
	t.Cleanup(func() { cancel(); h.Close() })
	return &rig{t, s, h, logs}
}

func ctx(t *testing.T) context.Context {
	c, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	t.Cleanup(cancel)
	return c
}

func (r *rig) mac() *client.Mac {
	r.t.Helper()
	k, _ := client.NewKey()
	m, err := client.DialMac(ctx(r.t), r.http.URL, k)
	if err != nil {
		r.t.Fatalf("mac dial: %v", err)
	}
	r.t.Cleanup(m.Close)
	return m
}

func (r *rig) phone(macID string) *client.Phone {
	r.t.Helper()
	p, code, err := client.DialPhone(ctx(r.t), r.http.URL, macID)
	if err != nil {
		r.t.Fatalf("phone dial: %d %v", code, err)
	}
	r.t.Cleanup(p.Close)
	return p
}

func streamOf(t *testing.T, c map[string]any) uint32 {
	t.Helper()
	f, ok := c["stream"].(float64)
	if !ok {
		t.Fatalf("no stream in %v", c)
	}
	return uint32(f)
}

func getJSON(t *testing.T, url string) (int, map[string]any) {
	t.Helper()
	resp, err := http.Get(url)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var m map[string]any
	json.NewDecoder(resp.Body).Decode(&m)
	return resp.StatusCode, m
}

func closeCode(err error) websocket.StatusCode { return websocket.CloseStatus(err) }

func TestHealthAndInfo(t *testing.T) {
	r := start(t, testCfg(), nil)
	for _, p := range []string{"/healthz", "/api/health"} {
		code, m := getJSON(t, r.http.URL+p)
		if code != 200 || m["commit"] != "abcdef123456" || m["ok"] != true {
			t.Fatalf("%s: %d %v", p, code, m)
		}
	}
	// cicd-trace greps the raw body for "commit":"<sha12>"
	resp, _ := http.Get(r.http.URL + "/api/health")
	b, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if !strings.Contains(string(b), `"commit":"abcdef123456"`) {
		t.Fatalf("health body: %s", b)
	}
	code, info := getJSON(t, r.http.URL+"/v1/info")
	lim := info["limits"].(map[string]any)
	if code != 200 || info["push"] != false || info["version"] != server.Version || info["protocol"].(float64) != 1 ||
		lim["maxFrameBytes"].(float64) != 16384 || lim["maxStreamsPerMac"].(float64) != 4 ||
		lim["dailySoftBytesPerMac"].(float64) != 50*1024*1024 || lim["streamIdleSeconds"].(float64) != 600 {
		t.Fatalf("info: %v", info)
	}
}

func TestFramesBothWays(t *testing.T) {
	r := start(t, testCfg(), nil)
	m := r.mac()
	if m.Ready["mac"] != m.ID || m.Ready["push"] != false {
		t.Fatalf("ready: %v", m.Ready)
	}
	p := r.phone(m.ID)
	open, err := m.NextControl(ctx(t), "open")
	if err != nil {
		t.Fatal(err)
	}
	sid := streamOf(t, open)
	if sid != 1 {
		t.Fatalf("first stream id %d", sid)
	}
	// phone → Mac: payload arrives with the stream id prefix
	if err := p.Send(ctx(t), []byte("ping from phone")); err != nil {
		t.Fatal(err)
	}
	select {
	case f := <-m.Frames:
		if f.Stream != sid || string(f.Payload) != "ping from phone" {
			t.Fatalf("mac got %d %q", f.Stream, f.Payload)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("no frame at the Mac")
	}
	// Mac → phone: prefix stripped
	if err := m.Send(ctx(t), sid, []byte("pong from mac")); err != nil {
		t.Fatal(err)
	}
	got, err := p.Recv(ctx(t))
	if err != nil || string(got) != "pong from mac" {
		t.Fatalf("phone got %q %v", got, err)
	}
	// binary payloads survive untouched, including a full 16 KB frame
	big := make([]byte, 16*1024)
	rand.Read(big)
	p.Send(ctx(t), big)
	f := <-m.Frames
	if !bytes.Equal(f.Payload, big) {
		t.Fatal("16 KB frame changed in transit")
	}
	m.Send(ctx(t), sid, big)
	if got, _ := p.Recv(ctx(t)); !bytes.Equal(got, big) {
		t.Fatal("16 KB Mac frame changed in transit")
	}
	// two phones get separate streams
	p2 := r.phone(m.ID)
	o2, _ := m.NextControl(ctx(t), "open")
	sid2 := streamOf(t, o2)
	if sid2 != 2 {
		t.Fatalf("second stream id %d", sid2)
	}
	m.Send(ctx(t), sid2, []byte("to two"))
	if got, _ := p2.Recv(ctx(t)); string(got) != "to two" {
		t.Fatalf("p2 got %q", got)
	}
	// a frame for an unknown stream is dropped, the connection stays up
	m.Send(ctx(t), 999, []byte("nobody"))
	m.Send(ctx(t), sid, []byte("still here"))
	if got, _ := p.Recv(ctx(t)); string(got) != "still here" {
		t.Fatalf("after unknown stream: %q", got)
	}
}

func TestCloseEitherSide(t *testing.T) {
	r := start(t, testCfg(), nil)
	m := r.mac()
	p := r.phone(m.ID)
	sid := streamOf(t, must(m.NextControl(ctx(t), "open")))
	// phone closes → Mac told
	p.Close()
	c := must(m.NextControl(ctx(t), "close"))
	if streamOf(t, c) != sid || c["reason"] != "phone" {
		t.Fatalf("close: %v", c)
	}
	// Mac closes → phone gets 1000
	p2 := r.phone(m.ID)
	sid2 := streamOf(t, must(m.NextControl(ctx(t), "open")))
	m.SendJSON(ctx(t), map[string]any{"type": "close", "stream": sid2})
	_, err := p2.Recv(ctx(t))
	if closeCode(err) != websocket.StatusNormalClosure {
		t.Fatalf("phone close code %v (%v)", closeCode(err), err)
	}
	// Mac leaves → every phone gets 4004
	p3 := r.phone(m.ID)
	must(m.NextControl(ctx(t), "open"))
	m.Close()
	if _, err := p3.Recv(ctx(t)); closeCode(err) != server.CloseMacGone {
		t.Fatalf("phone after mac left: %v", err)
	}
	// and the Mac is offline now
	waitFor(t, func() bool { _, code, _ := client.DialPhone(ctx(t), r.http.URL, m.ID); return code == 404 })
}

func must(c map[string]any, err error) map[string]any {
	if err != nil {
		panic(err)
	}
	return c
}

func waitFor(t *testing.T, f func() bool) {
	t.Helper()
	for i := 0; i < 50; i++ {
		if f() {
			return
		}
		time.Sleep(100 * time.Millisecond)
	}
	t.Fatal("condition never true")
}

func TestPhoneRefusals(t *testing.T) {
	r := start(t, testCfg(), nil)
	if _, code, _ := client.DialPhone(ctx(t), r.http.URL, "0123456789abcdef"); code != 404 {
		t.Fatalf("offline mac: %d", code)
	}
	if _, code, _ := client.DialPhone(ctx(t), r.http.URL, "NOT-AN-ID"); code != 400 {
		t.Fatalf("bad id: %d", code)
	}
	resp, _ := http.Get(r.http.URL + "/v1/phone?mac=0123456789abcdef")
	b, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if !strings.Contains(string(b), `"error":"mac_offline"`) {
		t.Fatalf("body: %s", b)
	}
}

func TestStreamLimit(t *testing.T) {
	r := start(t, testCfg(), nil)
	m := r.mac()
	for i := 0; i < 4; i++ {
		r.phone(m.ID)
	}
	if _, code, _ := client.DialPhone(ctx(t), r.http.URL, m.ID); code != 429 {
		t.Fatalf("5th phone: %d", code)
	}
}

func TestFrameTooBig(t *testing.T) {
	r := start(t, testCfg(), nil)
	m := r.mac()
	p := r.phone(m.ID)
	sid := streamOf(t, must(m.NextControl(ctx(t), "open")))
	p.Send(ctx(t), make([]byte, 16*1024+1))
	if _, err := p.Recv(ctx(t)); closeCode(err) != websocket.StatusMessageTooBig {
		t.Fatalf("phone close: %v", err)
	}
	if c := must(m.NextControl(ctx(t), "close")); streamOf(t, c) != sid {
		t.Fatalf("mac told: %v", c)
	}
	// an oversized frame from the Mac ends the Mac connection (1009)
	m.Send(ctx(t), 1, make([]byte, 16*1024+1))
	<-m.Done
	if closeCode(m.Err) != websocket.StatusMessageTooBig {
		t.Fatalf("mac close: %v", m.Err)
	}
}

func TestTextFromPhoneRefused(t *testing.T) {
	r := start(t, testCfg(), nil)
	m := r.mac()
	p := r.phone(m.ID)
	must(m.NextControl(ctx(t), "open"))
	p.WS.Write(ctx(t), websocket.MessageText, []byte("hi"))
	if _, err := p.Recv(ctx(t)); closeCode(err) != server.CloseProtocol {
		t.Fatalf("text: %v", err)
	}
}

func TestShortMacFrame(t *testing.T) {
	r := start(t, testCfg(), nil)
	m := r.mac()
	m.SendRaw(ctx(t), []byte{0, 1})
	<-m.Done
	if closeCode(m.Err) != server.CloseProtocol {
		t.Fatalf("short frame: %v", m.Err)
	}
}

func TestIdleClose(t *testing.T) {
	cfg := testCfg()
	cfg.StreamIdle = 600 * time.Millisecond
	cfg.PingInterval = 100 * time.Millisecond
	r := start(t, cfg, nil)
	m := r.mac()
	p := r.phone(m.ID)
	must(m.NextControl(ctx(t), "open"))
	t0 := time.Now()
	_, err := p.Recv(ctx(t))
	if closeCode(err) != server.CloseIdle {
		t.Fatalf("idle: %v", err)
	}
	if d := time.Since(t0); d < 500*time.Millisecond {
		t.Fatalf("closed too early: %v", d)
	}
	if c := must(m.NextControl(ctx(t), "close")); c["reason"] != "idle" {
		t.Fatalf("mac told: %v", c)
	}
	// the Mac connection itself is not idle-closed (it answers pings)
	time.Sleep(800 * time.Millisecond)
	r.phone(m.ID)
	must(m.NextControl(ctx(t), "open"))
}

func TestIPRateLimit(t *testing.T) {
	cfg := testCfg()
	cfg.IPBurst, cfg.IPPerMinute = 3, 1
	r := start(t, cfg, nil)
	codes := []int{}
	for i := 0; i < 5; i++ {
		_, code, _ := client.DialPhone(ctx(t), r.http.URL, "0123456789abcdef")
		codes = append(codes, code)
	}
	if codes[0] != 404 || codes[2] != 404 || codes[3] != 429 || codes[4] != 429 {
		t.Fatalf("codes %v", codes)
	}
	k, _ := client.NewKey()
	if _, err := client.DialMac(ctx(t), r.http.URL, k); err == nil || !strings.Contains(err.Error(), "429") {
		t.Fatalf("mac past the IP limit: %v", err)
	}
}

func TestDailySoftCapWarnsButFlows(t *testing.T) {
	cfg := testCfg()
	cfg.DailySoftBytes = 100
	r := start(t, cfg, nil)
	m := r.mac()
	p := r.phone(m.ID)
	sid := streamOf(t, must(m.NextControl(ctx(t), "open")))
	p.Send(ctx(t), make([]byte, 150))
	w := must(m.NextControl(ctx(t), "warn"))
	if w["code"] != "daily_soft_cap" {
		t.Fatalf("warn: %v", w)
	}
	<-m.Frames
	m.Send(ctx(t), sid, []byte("still flowing"))
	if got, _ := p.Recv(ctx(t)); string(got) != "still flowing" {
		t.Fatalf("after cap: %q", got)
	}
	if !strings.Contains(r.logs.String(), "daily soft cap passed") {
		t.Fatal("cap not logged")
	}
}

func TestHelloRefusals(t *testing.T) {
	r := start(t, testCfg(), nil)
	k, _ := client.NewKey()
	// claims an id that is not its key's
	_, err := client.DialMacAs(ctx(t), r.http.URL, k, "0123456789abcdef")
	if closeCode(err) != server.CloseHelloFailed {
		t.Fatalf("wrong id: %v", err)
	}
	// header missing or malformed: 400 before the upgrade
	req, _ := http.NewRequest("GET", r.http.URL+"/v1/mac", nil)
	resp, _ := http.DefaultClient.Do(req)
	resp.Body.Close()
	if resp.StatusCode != 400 {
		t.Fatalf("no header: %d", resp.StatusCode)
	}
	// silence: no hello within HelloTimeout
	cfg := testCfg()
	cfg.HelloTimeout = 300 * time.Millisecond
	r2 := start(t, cfg, nil)
	h := http.Header{}
	h.Set("X-Roof-Mac", "0123456789abcdef")
	ws, _, err := websocket.Dial(ctx(t), client.WSURL(r2.http.URL, "/v1/mac"), &websocket.DialOptions{HTTPHeader: h})
	if err != nil {
		t.Fatal(err)
	}
	ws.Read(ctx(t)) // the challenge
	_, _, err = ws.Read(ctx(t))
	if closeCode(err) != server.CloseHelloFailed {
		t.Fatalf("silent mac: %v", err)
	}
}

func TestSecondMacRefusedWhileAlive(t *testing.T) {
	r := start(t, testCfg(), nil)
	k, _ := client.NewKey()
	m1, err := client.DialMac(ctx(t), r.http.URL, k)
	if err != nil {
		t.Fatal(err)
	}
	defer m1.Close()
	_, err = client.DialMac(ctx(t), r.http.URL, k)
	if err == nil || !strings.Contains(err.Error(), "mac_busy") {
		t.Fatalf("second live connection: %v", err)
	}
	// the first one still works
	p := r.phone(m1.ID)
	sid := streamOf(t, must(m1.NextControl(ctx(t), "open")))
	m1.Send(ctx(t), sid, []byte("ok"))
	if got, _ := p.Recv(ctx(t)); string(got) != "ok" {
		t.Fatal("first connection broken by the refused second")
	}
}

func TestDeadMacReplaced(t *testing.T) {
	r := start(t, testCfg(), nil)
	k, _ := client.NewKey()
	frozen, err := client.DialMacFrozen(ctx(t), r.http.URL, k) // proven, then never answers a ping
	if err != nil {
		t.Fatal(err)
	}
	defer frozen.Abandon()
	m2, err := client.DialMac(ctx(t), r.http.URL, k)
	if err != nil {
		t.Fatalf("replacement refused: %v", err)
	}
	defer m2.Close()
	r.phone(m2.ID)
	must(m2.NextControl(ctx(t), "open"))
}

func TestUnknownControlAnswered(t *testing.T) {
	r := start(t, testCfg(), nil)
	m := r.mac()
	m.SendJSON(ctx(t), map[string]any{"type": "wat"})
	if e := must(m.NextControl(ctx(t), "error")); e["code"] != "unknown_type" {
		t.Fatalf("error: %v", e)
	}
}

func TestStatsLogNoPayloadNoIP(t *testing.T) {
	cfg := testCfg()
	cfg.StatsEvery = 300 * time.Millisecond
	r := start(t, cfg, nil)
	m := r.mac()
	p := r.phone(m.ID)
	sid := streamOf(t, must(m.NextControl(ctx(t), "open")))
	p.Send(ctx(t), []byte("SECRET-PAYLOAD-123"))
	<-m.Frames
	m.Send(ctx(t), sid, []byte("SECRET-REPLY-456"))
	p.Recv(ctx(t))
	waitFor(t, func() bool { return strings.Contains(r.logs.String(), `"msg":"period"`) })
	l := r.logs.String()
	if !strings.Contains(l, `"mac":"`+m.ID+`"`) || !strings.Contains(l, `"bytesIn":18`) || !strings.Contains(l, `"bytesOut":16`) {
		t.Fatalf("period line: %s", l)
	}
	for _, bad := range []string{"SECRET", "127.0.0.1", "::1"} {
		if strings.Contains(l, bad) {
			t.Fatalf("log holds %q: %s", bad, l)
		}
	}
}

// ── push ─────────────────────────────────────────────────────────────────────────────────────────────────────────

type fakeAPNs struct {
	srv  *httptest.Server
	pub  *ecdsa.PublicKey
	mu   sync.Mutex
	seen []seenReq
}

type seenReq struct {
	path, proto, topic, pushType, auth string
	body                               map[string]any
}

func newFakeAPNs(t *testing.T, pub *ecdsa.PublicKey) *fakeAPNs {
	f := &fakeAPNs{pub: pub}
	f.srv = httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body map[string]any
		json.NewDecoder(r.Body).Decode(&body)
		f.mu.Lock()
		f.seen = append(f.seen, seenReq{r.URL.Path, r.Proto, r.Header.Get("apns-topic"), r.Header.Get("apns-push-type"),
			r.Header.Get("authorization"), body})
		f.mu.Unlock()
		tok := r.URL.Path[strings.LastIndex(r.URL.Path, "/")+1:]
		w.Header().Set("apns-id", "11111111-2222-3333-4444-555555555555")
		if strings.HasPrefix(tok, "00") {
			w.WriteHeader(400)
			w.Write([]byte(`{"reason":"BadDeviceToken"}`))
			return
		}
		w.WriteHeader(200)
	}))
	f.srv.EnableHTTP2 = true
	f.srv.StartTLS()
	t.Cleanup(f.srv.Close)
	return f
}

func writeKey(t *testing.T) (string, *ecdsa.PrivateKey) {
	dir := t.TempDir()
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	der, _ := x509.MarshalPKCS8PrivateKey(key)
	os.WriteFile(filepath.Join(dir, "key.p8"), pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der}), 0o600)
	os.WriteFile(filepath.Join(dir, "key_id"), []byte("TESTKEY123\n"), 0o600)
	os.WriteFile(filepath.Join(dir, "team_id"), []byte("NP93NS36XB\n"), 0o600)
	return dir, key
}

func pushRig(t *testing.T, mut func(*server.Config)) (*rig, *fakeAPNs, *ecdsa.PrivateKey) {
	dir, key := writeKey(t)
	f := newFakeAPNs(t, &key.PublicKey)
	cfg := testCfg()
	cfg.APNsDir, cfg.APNsProd, cfg.APNsSand = dir, f.srv.URL+"/prod", f.srv.URL+"/sandbox"
	if mut != nil {
		mut(&cfg)
	}
	return start(t, cfg, f.srv.Client()), f, key
}

func push(token, env string) map[string]any {
	return map[string]any{"type": "push", "id": "p-" + env, "token": token, "env": env, "kind": "needsYou",
		"sealed": base64.RawURLEncoding.EncodeToString([]byte("ciphertext")), "category": "QUESTION", "sid": "sess-1"}
}

func TestPushThroughFakeAPNs(t *testing.T) {
	r, f, key := pushRig(t, nil)
	_, info := getJSON(t, r.http.URL+"/v1/info")
	if info["push"] != true {
		t.Fatalf("push not enabled: %v", info)
	}
	m := r.mac()
	if m.Ready["push"] != true {
		t.Fatalf("ready: %v", m.Ready)
	}
	good := strings.Repeat("ab", 32)
	m.SendJSON(ctx(t), push(good, "production"))
	res := must(m.NextControl(ctx(t), "push_result"))
	if res["status"].(float64) != 200 || res["id"] != "p-production" || res["apnsId"] == "" {
		t.Fatalf("result: %v", res)
	}
	bad := strings.Repeat("00", 32)
	m.SendJSON(ctx(t), push(bad, "sandbox"))
	res = must(m.NextControl(ctx(t), "push_result"))
	if res["status"].(float64) != 400 || res["reason"] != "BadDeviceToken" {
		t.Fatalf("bad token result: %v", res)
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	if len(f.seen) != 2 {
		t.Fatalf("apns saw %d requests", len(f.seen))
	}
	p, s := f.seen[0], f.seen[1]
	if p.path != "/prod/3/device/"+good || s.path != "/sandbox/3/device/"+bad {
		t.Fatalf("paths %s %s", p.path, s.path)
	}
	if p.proto != "HTTP/2.0" || p.topic != "io.github.gaurav8936.oneroof.ios" || p.pushType != "alert" {
		t.Fatalf("headers: %+v", p)
	}
	tok := strings.TrimPrefix(p.auth, "bearer ")
	h, c := verifyJWT(t, tok, &key.PublicKey)
	if h["kid"] != "TESTKEY123" || c["iss"] != "NP93NS36XB" {
		t.Fatalf("jwt %v %v", h, c)
	}
	aps := p.body["aps"].(map[string]any)
	if aps["alert"].(map[string]any)["body"] != "A session needs you" || aps["mutable-content"].(float64) != 1 ||
		aps["category"] != "QUESTION" || p.body["sid"] != "sess-1" || p.body["sealed"] == "" {
		t.Fatalf("payload: %v", p.body)
	}
}

func verifyJWT(t *testing.T, tok string, pub *ecdsa.PublicKey) (map[string]any, map[string]any) {
	parts := strings.Split(tok, ".")
	if len(parts) != 3 {
		t.Fatalf("jwt: %q", tok)
	}
	sig, _ := base64.RawURLEncoding.DecodeString(parts[2])
	sum := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if len(sig) != 64 || !ecdsa.Verify(pub, sum[:], new(big.Int).SetBytes(sig[:32]), new(big.Int).SetBytes(sig[32:])) {
		t.Fatal("jwt signature")
	}
	var h, c map[string]any
	hb, _ := base64.RawURLEncoding.DecodeString(parts[0])
	cb, _ := base64.RawURLEncoding.DecodeString(parts[1])
	json.Unmarshal(hb, &h)
	json.Unmarshal(cb, &c)
	return h, c
}

func TestPushRefusals(t *testing.T) {
	r, f, _ := pushRig(t, func(c *server.Config) { c.PushBurst, c.PushPerHour = 2, 1 })
	m := r.mac()
	m.SendJSON(ctx(t), push("nothex", "production"))
	if res := must(m.NextControl(ctx(t), "push_result")); res["status"].(float64) != 400 || res["reason"] != "bad_token" {
		t.Fatalf("bad token: %v", res)
	}
	good := strings.Repeat("ab", 32)
	statuses := []float64{}
	for i := 0; i < 3; i++ {
		m.SendJSON(ctx(t), push(good, "production"))
		statuses = append(statuses, must(m.NextControl(ctx(t), "push_result"))["status"].(float64))
	}
	if statuses[0] != 200 || statuses[1] != 200 || statuses[2] != 429 {
		t.Fatalf("rate limit statuses %v", statuses)
	}
	f.mu.Lock()
	n := len(f.seen)
	f.mu.Unlock()
	if n != 2 {
		t.Fatalf("apns saw %d (refused pushes must not reach Apple)", n)
	}
}

func TestPushDisabledWithoutKey(t *testing.T) {
	cfg := testCfg()
	cfg.APNsDir = t.TempDir() // folder exists, no key yet
	r := start(t, cfg, nil)
	m := r.mac()
	m.SendJSON(ctx(t), push(strings.Repeat("ab", 32), "sandbox"))
	if res := must(m.NextControl(ctx(t), "push_result")); res["status"].(float64) != 503 || res["reason"] != "push_disabled" {
		t.Fatalf("no key: %v", res)
	}
}

func TestPhoneCannotPush(t *testing.T) {
	// a phone stream carries opaque bytes only: a push-shaped message from a phone is a data frame to the Mac,
	// never a push (and text is refused outright)
	r, f, _ := pushRig(t, nil)
	m := r.mac()
	p := r.phone(m.ID)
	must(m.NextControl(ctx(t), "open"))
	b, _ := json.Marshal(push(strings.Repeat("ab", 32), "production"))
	p.Send(ctx(t), b)
	if fr := <-m.Frames; !bytes.Equal(fr.Payload, b) {
		t.Fatal("phone data altered")
	}
	time.Sleep(200 * time.Millisecond)
	f.mu.Lock()
	defer f.mu.Unlock()
	if len(f.seen) != 0 {
		t.Fatal("a phone frame reached APNs")
	}
}

func TestShutdownTellsMacsToReconnect(t *testing.T) {
	r := start(t, testCfg(), nil)
	m := r.mac()
	sctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	go r.srv.Shutdown(sctx)
	<-m.Done
	if closeCode(m.Err) != server.CloseShutdown {
		t.Fatalf("shutdown close: %v", m.Err)
	}
	if _, code, _ := client.DialPhone(ctx(t), r.http.URL, m.ID); code != 503 && code != 404 {
		t.Fatalf("after shutdown: %d", code)
	}
}

var _ = errors.New
