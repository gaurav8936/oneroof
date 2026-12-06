package server

import (
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"sync"
	"sync/atomic"
	"time"

	"github.com/coder/websocket"
)

// Close codes (WebSocket) the relay uses. README § Close codes.
const (
	CloseHelloFailed = 4001 // Mac: no hello, bad proof, wrong protocol
	CloseMacGone     = 4004 // phone: the Mac's connection ended
	CloseIdle        = 4008 // phone: no data either way for StreamIdle
	CloseMacBusy     = 4009 // Mac: this mac id already has a live connection
	CloseReplaced    = 4010 // Mac: a newer proven connection replaced this dead one
	ClosePingTimeout = 4011 // either: no pong in time
	CloseSlow        = 4013 // phone: the other side did not take a frame within SendTimeout
	CloseProtocol    = 4002 // either: malformed control message or text on a phone stream
	CloseShutdown    = 1001 // relay restarting: reconnect
)

// Server is one relay process. Stateless across restarts: every Mac reconnects, every phone stream reopens.
type Server struct {
	cfg   Config
	log   *slog.Logger
	now   func() time.Time
	ips   *ipLimiter
	stats *stats
	apns  *APNs

	mu       sync.Mutex
	macs     map[string]*macConn
	shutting bool
	wg       sync.WaitGroup
}

// New builds a server. apnsClient may be nil (real HTTP/2 client).
func New(cfg Config, log *slog.Logger, apnsClient *http.Client) *Server {
	now := time.Now
	s := &Server{cfg: cfg, log: log, now: now, macs: map[string]*macConn{}}
	s.ips = newIPLimiter(cfg.IPBurst, cfg.IPPerMinute, now)
	s.stats = newStats(cfg.DailySoftBytes, now, log)
	s.apns = NewAPNs(cfg, apnsClient, now)
	if err := s.apns.Load(); err != nil {
		log.Warn("apns key not loaded", "err", err.Error())
	}
	return s
}

// Handler routes the HTTP endpoints.
func (s *Server) Handler() http.Handler {
	m := http.NewServeMux()
	m.HandleFunc("GET /healthz", s.health)
	m.HandleFunc("GET /api/health", s.health)
	m.HandleFunc("GET /v1/info", s.info)
	m.HandleFunc("GET /v1/mac", s.handleMac)
	m.HandleFunc("GET /v1/phone", s.handlePhone)
	m.HandleFunc("GET /{$}", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, map[string]any{"service": "roof-relay", "info": "/v1/info",
			"source": "https://github.com/gaurav8936/oneroof/tree/main/relay"})
	})
	return m
}

// Background runs the timers (stats flush, IP table cleanup, APNs key reload) until ctx ends.
func (s *Server) Background(ctx context.Context) {
	statsT := time.NewTicker(s.cfg.StatsEvery)
	gcT := time.NewTicker(time.Minute)
	defer statsT.Stop()
	defer gcT.Stop()
	for {
		select {
		case <-ctx.Done():
			s.stats.flush()
			return
		case <-statsT.C:
			s.stats.flush()
		case <-gcT.C:
			s.ips.gc()
			was := s.apns.Enabled()
			if err := s.apns.Load(); err != nil {
				s.log.Warn("apns key not loaded", "err", err.Error())
			}
			if !was && s.apns.Enabled() {
				s.log.Info("push enabled", "keyId", s.apns.KeyID())
			}
		}
	}
}

// Shutdown closes every Mac (code 1001, reconnect) and waits for the connection goroutines.
func (s *Server) Shutdown(ctx context.Context) {
	s.mu.Lock()
	s.shutting = true
	macs := make([]*macConn, 0, len(s.macs))
	for _, m := range s.macs {
		macs = append(macs, m)
	}
	s.mu.Unlock()
	for _, m := range macs {
		m.close(CloseShutdown, "relay restarting")
	}
	done := make(chan struct{})
	go func() { s.wg.Wait(); close(done) }()
	select {
	case <-done:
	case <-ctx.Done():
	}
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func (s *Server) health(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, 200, map[string]any{"ok": true, "service": "roof-relay", "version": Version, "commit": s.cfg.Commit})
}

func (s *Server) info(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	n := len(s.macs)
	s.mu.Unlock()
	writeJSON(w, 200, map[string]any{
		"service": "roof-relay", "version": Version, "commit": s.cfg.Commit, "protocol": Protocol,
		"push": s.apns.Enabled(), "pushEnvs": []string{"production", "sandbox"}, "topic": s.cfg.APNsTopic,
		"macs": n,
		"limits": map[string]any{
			"maxFrameBytes": s.cfg.MaxFrame, "maxStreamsPerMac": s.cfg.MaxStreams,
			"dailySoftBytesPerMac": s.cfg.DailySoftBytes, "streamIdleSeconds": int(s.cfg.StreamIdle.Seconds()),
			"helloTimeoutSeconds": int(s.cfg.HelloTimeout.Seconds()), "pingSeconds": int(s.cfg.PingInterval.Seconds()),
			"ipBurst": s.cfg.IPBurst, "ipConnectsPerMinute": s.cfg.IPPerMinute,
			"pushBurst": s.cfg.PushBurst, "pushPerHour": s.cfg.PushPerHour,
		},
	})
}

// refuse answers before the WebSocket upgrade with a JSON error.
func refuse(w http.ResponseWriter, code int, reason string) {
	writeJSON(w, code, map[string]string{"error": reason})
}

func (s *Server) admit(w http.ResponseWriter, r *http.Request) bool {
	s.mu.Lock()
	shutting := s.shutting
	s.mu.Unlock()
	if shutting {
		refuse(w, 503, "shutting_down")
		return false
	}
	if !s.ips.allow(clientIP(r, s.cfg.TrustProxy)) {
		w.Header().Set("Retry-After", "10")
		refuse(w, 429, "rate_limited")
		return false
	}
	return true
}

// ── Mac side ─────────────────────────────────────────────────────────────────────────────────────────────────────

// Payloads are ciphertext: compression would only cost CPU (and leak sizes differently). Browsers are refused by
// the default Origin check; the helper and the app send no Origin header.
var acceptOpts = &websocket.AcceptOptions{CompressionMode: websocket.CompressionDisabled}

type outMsg struct {
	typ  websocket.MessageType
	data []byte
}

type macConn struct {
	s      *Server
	id     string
	ws     *websocket.Conn
	ctx    context.Context
	cancel context.CancelFunc
	out    chan outMsg

	mu      sync.Mutex
	streams map[uint32]*phoneStream
	nextID  uint32
	closed  bool

	pushMu   sync.Mutex
	pushB    *bucket
	inflight chan struct{}
	once     sync.Once
}

// control messages from the Mac
type macControl struct {
	Type   string `json:"type"`
	Stream uint32 `json:"stream"`
}

func (s *Server) handleMac(w http.ResponseWriter, r *http.Request) {
	if !s.admit(w, r) {
		return
	}
	id := r.Header.Get("X-Roof-Mac")
	if !ValidMacID(id) {
		refuse(w, 400, "bad_mac_id")
		return
	}
	ws, err := websocket.Accept(w, r, acceptOpts)
	if err != nil {
		return
	}
	ws.SetReadLimit(int64(s.cfg.MaxFrame) + 4)
	s.wg.Add(1)
	defer s.wg.Done()

	ctx, cancel := context.WithCancel(context.Background())
	m := &macConn{s: s, id: id, ws: ws, ctx: ctx, cancel: cancel, out: make(chan outMsg, 256),
		streams: map[uint32]*phoneStream{}, pushB: newBucket(s.cfg.PushBurst, time.Hour, s.cfg.PushPerHour, s.now()),
		inflight: make(chan struct{}, s.cfg.PushInflight)}
	defer cancel()

	if err := s.hello(ctx, ws, id); err != nil {
		ws.Close(CloseHelloFailed, "hello: "+err.Error())
		return
	}
	if !s.register(m) {
		b, _ := json.Marshal(map[string]string{"type": "error", "code": "mac_busy"})
		wctx, c := context.WithTimeout(ctx, 2*time.Second)
		_ = ws.Write(wctx, websocket.MessageText, b)
		c()
		ws.Close(CloseMacBusy, "mac_busy")
		return
	}
	s.stats.with(id, func(c *macCounters) { c.Connects++ })
	s.log.Info("mac connected", "mac", id)
	ready, _ := json.Marshal(map[string]any{"type": "ready", "v": Protocol, "mac": id, "push": s.apns.Enabled(),
		"limits": map[string]any{"maxFrameBytes": s.cfg.MaxFrame, "maxStreams": s.cfg.MaxStreams,
			"streamIdleSeconds": int(s.cfg.StreamIdle.Seconds())}})
	m.send(outMsg{websocket.MessageText, ready})

	go m.writer()
	go m.pinger()
	m.reader()
	m.close(websocket.StatusNormalClosure, "")
	s.unregister(m)
	s.log.Info("mac disconnected", "mac", id)
}

// hello: challenge (relay → Mac), hello (Mac → relay), verified within HelloTimeout. README § Mac hello.
func (s *Server) hello(ctx context.Context, ws *websocket.Conn, id string) error {
	priv, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return err
	}
	ch := &Challenge{priv: priv, Nonce: make([]byte, 32)}
	if _, err := rand.Read(ch.Nonce); err != nil {
		return err
	}
	hctx, cancel := context.WithTimeout(ctx, s.cfg.HelloTimeout)
	defer cancel()
	b, _ := json.Marshal(map[string]any{"type": "challenge", "v": Protocol,
		"e": b64u.EncodeToString(priv.PublicKey().Bytes()), "n": b64u.EncodeToString(ch.Nonce)})
	if err := ws.Write(hctx, websocket.MessageText, b); err != nil {
		return err
	}
	// Read without a deadline context: an expired read context makes the library drop the TCP connection, and
	// the Mac would never see the 4001 close. The caller's Close unblocks this read on timeout.
	type got struct {
		typ websocket.MessageType
		msg []byte
		err error
	}
	ch1 := make(chan got, 1)
	go func() { t, m, e := ws.Read(ctx); ch1 <- got{t, m, e} }()
	var g got
	select {
	case g = <-ch1:
	case <-hctx.Done():
		return errors.New("no hello in time")
	}
	typ, msg, err := g.typ, g.msg, g.err
	if err != nil {
		return errors.New("no hello")
	}
	if typ != websocket.MessageText {
		return errors.New("hello must be text")
	}
	var h struct {
		Type  string `json:"type"`
		V     int    `json:"v"`
		MK    string `json:"mk"`
		Proof string `json:"proof"`
	}
	if json.Unmarshal(msg, &h) != nil || h.Type != "hello" {
		return errors.New("not a hello")
	}
	if h.V != Protocol {
		return errors.New("protocol")
	}
	mk, err1 := b64u.DecodeString(h.MK)
	proof, err2 := b64u.DecodeString(h.Proof)
	if err1 != nil || err2 != nil {
		return errors.New("encoding")
	}
	return ch.Verify(id, mk, proof)
}

// register adds m unless a live connection holds the id. A held id gets one ping (BusyProbeTimeout): an answer means
// busy; silence means the old one is dead, so it is closed and replaced.
func (s *Server) register(m *macConn) bool {
	for attempt := 0; attempt < 3; attempt++ {
		s.mu.Lock()
		old := s.macs[m.id]
		if old == nil {
			s.macs[m.id] = m
			s.mu.Unlock()
			return true
		}
		s.mu.Unlock()
		pctx, cancel := context.WithTimeout(context.Background(), s.cfg.BusyProbeTimeout)
		err := old.ws.Ping(pctx)
		cancel()
		if err == nil {
			return false
		}
		s.unregister(old)
		go old.close(CloseReplaced, "replaced")
	}
	return false
}

func (s *Server) unregister(m *macConn) {
	s.mu.Lock()
	if s.macs[m.id] == m {
		delete(s.macs, m.id)
	}
	s.mu.Unlock()
}

func (s *Server) lookup(id string) *macConn {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.macs[id]
}

// send queues a message for the Mac; false if the Mac is gone or its queue stays full for SendTimeout.
func (m *macConn) send(o outMsg) bool {
	t := time.NewTimer(m.s.cfg.SendTimeout)
	defer t.Stop()
	select {
	case m.out <- o:
		return true
	case <-m.ctx.Done():
		return false
	case <-t.C:
		return false
	}
}

func (m *macConn) sendJSON(v any) bool {
	b, _ := json.Marshal(v)
	return m.send(outMsg{websocket.MessageText, b})
}

func (m *macConn) writer() {
	for {
		select {
		case <-m.ctx.Done():
			return
		case o := <-m.out:
			wctx, cancel := context.WithTimeout(m.ctx, 30*time.Second)
			err := m.ws.Write(wctx, o.typ, o.data)
			cancel()
			if err != nil {
				m.close(websocket.StatusGoingAway, "write failed")
				return
			}
		}
	}
}

func (m *macConn) pinger() {
	t := time.NewTicker(m.s.cfg.PingInterval)
	defer t.Stop()
	for {
		select {
		case <-m.ctx.Done():
			return
		case <-t.C:
			pctx, cancel := context.WithTimeout(m.ctx, m.s.cfg.PingTimeout)
			err := m.ws.Ping(pctx)
			cancel()
			if err != nil {
				m.close(ClosePingTimeout, "ping timeout")
				return
			}
		}
	}
}

func (m *macConn) reader() {
	for {
		typ, b, err := m.ws.Read(m.ctx)
		if err != nil {
			return
		}
		if typ == websocket.MessageBinary {
			sid, payload, err := DecodeFrame(b)
			if err != nil {
				m.close(CloseProtocol, "short frame")
				return
			}
			m.toPhone(sid, payload)
			continue
		}
		var c macControl
		if json.Unmarshal(b, &c) != nil {
			m.close(CloseProtocol, "bad control json")
			return
		}
		switch c.Type {
		case "close":
			if p := m.stream(c.Stream); p != nil {
				p.end(websocket.StatusNormalClosure, "closed by mac", false)
			}
		case "push":
			var p PushRequest
			_ = json.Unmarshal(b, &p)
			m.push(&p)
		case "pong", "noop":
		default:
			m.sendJSON(map[string]string{"type": "error", "code": "unknown_type", "got": trunc(c.Type, 32)})
		}
	}
}

func trunc(s string, n int) string {
	if len(s) > n {
		return s[:n]
	}
	return s
}

func (m *macConn) stream(id uint32) *phoneStream {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.streams[id]
}

// toPhone forwards one Mac frame to its phone stream. Frames for unknown (already closed) streams are dropped.
func (m *macConn) toPhone(id uint32, payload []byte) {
	p := m.stream(id)
	if p == nil {
		return
	}
	if len(payload) > m.s.cfg.MaxFrame {
		p.end(websocket.StatusMessageTooBig, "frame too big", true)
		return
	}
	buf := append([]byte(nil), payload...)
	if !p.send(buf) {
		p.end(CloseSlow, "phone too slow", true)
		return
	}
	m.s.stats.with(m.id, func(c *macCounters) { c.FramesOut++; c.BytesOut += int64(len(payload)) })
	m.countBytes(int64(len(payload)))
}

func (m *macConn) countBytes(n int64) {
	if crossed, total := m.s.stats.addBytes(m.id, n); crossed {
		m.s.log.Warn("daily soft cap passed", "mac", m.id, "bytes", total, "cap", m.s.cfg.DailySoftBytes)
		m.sendJSON(map[string]any{"type": "warn", "code": "daily_soft_cap", "bytes": total, "cap": m.s.cfg.DailySoftBytes})
	}
}

func (m *macConn) push(p *PushRequest) {
	reply := func(status int, reason string) {
		m.sendJSON(PushResult{Type: "push_result", ID: p.ID, Status: status, Reason: reason})
		m.s.stats.with(m.id, func(c *macCounters) { c.PushFails++ })
	}
	if r := p.Validate(); r != "" {
		reply(400, r)
		return
	}
	if !m.s.apns.Enabled() {
		reply(503, "push_disabled")
		return
	}
	m.pushMu.Lock()
	ok := m.pushB.take(m.s.now())
	m.pushMu.Unlock()
	if !ok {
		reply(429, "rate_limited")
		return
	}
	select {
	case m.inflight <- struct{}{}:
	default:
		reply(429, "too_many_inflight")
		return
	}
	m.s.stats.with(m.id, func(c *macCounters) { c.Pushes++ })
	go func() {
		defer func() { <-m.inflight }()
		ctx, cancel := context.WithTimeout(m.ctx, 15*time.Second)
		defer cancel()
		res := m.s.apns.Send(ctx, p)
		if res.Status != 200 {
			m.s.stats.with(m.id, func(c *macCounters) { c.PushFails++ })
			m.s.log.Info("push refused", "mac", m.id, "status", res.Status, "reason", res.Reason)
		}
		m.sendJSON(res)
	}()
}

// close ends the Mac connection and every phone stream on it (once).
func (m *macConn) close(code websocket.StatusCode, reason string) {
	m.once.Do(func() {
		m.mu.Lock()
		m.closed = true
		ps := make([]*phoneStream, 0, len(m.streams))
		for _, p := range m.streams {
			ps = append(ps, p)
		}
		m.mu.Unlock()
		for _, p := range ps {
			p.end(CloseMacGone, "mac_gone", false)
		}
		m.ws.Close(code, reason)
		m.cancel()
	})
}

// ── Phone side ───────────────────────────────────────────────────────────────────────────────────────────────────

type phoneStream struct {
	id     uint32
	mac    *macConn
	ws     *websocket.Conn
	ctx    context.Context
	cancel context.CancelFunc
	out    chan []byte
	last   atomic.Int64 // unix nanos of the last data frame either way
	once   sync.Once
}

// reserve allocates a stream id if the Mac has room.
func (m *macConn) reserve() (uint32, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.closed || len(m.streams) >= m.s.cfg.MaxStreams {
		return 0, false
	}
	m.nextID++
	m.streams[m.nextID] = nil // placeholder until the upgrade finishes
	return m.nextID, true
}

func (m *macConn) release(id uint32) {
	m.mu.Lock()
	delete(m.streams, id)
	m.mu.Unlock()
}

func (s *Server) handlePhone(w http.ResponseWriter, r *http.Request) {
	if !s.admit(w, r) {
		return
	}
	id := r.URL.Query().Get("mac")
	if !ValidMacID(id) {
		refuse(w, 400, "bad_mac_id")
		return
	}
	m := s.lookup(id)
	if m == nil {
		refuse(w, 404, "mac_offline")
		return
	}
	sid, ok := m.reserve()
	if !ok {
		s.stats.with(id, func(c *macCounters) { c.Refused++ })
		refuse(w, 429, "too_many_streams")
		return
	}
	ws, err := websocket.Accept(w, r, acceptOpts)
	if err != nil {
		m.release(sid)
		return
	}
	ws.SetReadLimit(int64(s.cfg.MaxFrame))
	s.wg.Add(1)
	defer s.wg.Done()
	// Not derived from the Mac's context: when the Mac goes, close() ends each stream with 4004 first.
	ctx, cancel := context.WithCancel(context.Background())
	p := &phoneStream{id: sid, mac: m, ws: ws, ctx: ctx, cancel: cancel, out: make(chan []byte, 64)}
	p.last.Store(s.now().UnixNano())
	m.mu.Lock()
	if m.closed {
		m.mu.Unlock()
		cancel()
		ws.Close(CloseMacGone, "mac_gone")
		return
	}
	m.streams[sid] = p
	m.mu.Unlock()
	// "open" is queued before any of this phone's frames, on the same ordered queue.
	if !m.sendJSON(map[string]any{"type": "open", "stream": sid}) {
		p.end(CloseMacGone, "mac_gone", false)
		return
	}
	s.stats.with(id, func(c *macCounters) { c.Streams++ })
	go p.writer()
	go p.watch()
	p.reader()
	p.end(websocket.StatusNormalClosure, "phone", true)
}

func (p *phoneStream) send(b []byte) bool {
	t := time.NewTimer(p.mac.s.cfg.SendTimeout)
	defer t.Stop()
	select {
	case p.out <- b:
		return true
	case <-p.ctx.Done():
		return false
	case <-t.C:
		return false
	}
}

func (p *phoneStream) writer() {
	for {
		select {
		case <-p.ctx.Done():
			return
		case b := <-p.out:
			wctx, cancel := context.WithTimeout(p.ctx, 30*time.Second)
			err := p.ws.Write(wctx, websocket.MessageBinary, b)
			cancel()
			if err != nil {
				p.end(websocket.StatusGoingAway, "write failed", true)
				return
			}
			p.last.Store(p.mac.s.now().UnixNano())
		}
	}
}

// watch closes an idle stream and pings the phone so dead phones are noticed.
func (p *phoneStream) watch() {
	cfg := p.mac.s.cfg
	every := cfg.PingInterval
	if cfg.StreamIdle/4 < every {
		every = cfg.StreamIdle / 4
	}
	t := time.NewTicker(every)
	defer t.Stop()
	lastPing := p.mac.s.now()
	for {
		select {
		case <-p.ctx.Done():
			return
		case <-t.C:
			now := p.mac.s.now()
			if now.Sub(time.Unix(0, p.last.Load())) >= cfg.StreamIdle {
				p.end(CloseIdle, "idle", true)
				return
			}
			if now.Sub(lastPing) >= cfg.PingInterval {
				lastPing = now
				pctx, cancel := context.WithTimeout(p.ctx, cfg.PingTimeout)
				err := p.ws.Ping(pctx)
				cancel()
				if err != nil && p.ctx.Err() == nil {
					p.end(ClosePingTimeout, "ping timeout", true)
					return
				}
			}
		}
	}
}

func (p *phoneStream) reader() {
	for {
		typ, b, err := p.ws.Read(p.ctx)
		if err != nil {
			return
		}
		if typ != websocket.MessageBinary {
			p.end(CloseProtocol, "binary only", true)
			return
		}
		p.last.Store(p.mac.s.now().UnixNano())
		if !p.mac.send(outMsg{websocket.MessageBinary, EncodeFrame(p.id, b)}) {
			p.end(CloseSlow, "mac too slow", true)
			return
		}
		m := p.mac
		m.s.stats.with(m.id, func(c *macCounters) { c.FramesIn++; c.BytesIn += int64(len(b)) })
		m.countBytes(int64(len(b)))
	}
}

// end closes the phone stream once. tellMac: send {"type":"close"} to the Mac (not when the Mac asked for it or is
// gone).
func (p *phoneStream) end(code websocket.StatusCode, reason string, tellMac bool) {
	p.once.Do(func() {
		p.mac.release(p.id)
		if tellMac && p.mac.ctx.Err() == nil {
			go p.mac.sendJSON(map[string]any{"type": "close", "stream": p.id, "reason": reason})
		}
		// Close waits for the phone's close frame (up to 5 s): never block the caller (often the Mac's reader).
		go func() { p.ws.Close(code, reason); p.cancel() }()
	})
}

// PushEnabled reports whether an APNs key is loaded.
func (s *Server) PushEnabled() bool { return s.apns.Enabled() }
