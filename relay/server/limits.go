package server

import (
	"log/slog"
	"net"
	"net/http"
	"strings"
	"sync"
	"time"
)

// bucket is a token bucket: up to size tokens, refilled at rate tokens per second.
type bucket struct {
	tokens float64
	size   float64
	rate   float64
	last   time.Time
}

func newBucket(size int, per time.Duration, n int, now time.Time) *bucket {
	return &bucket{tokens: float64(size), size: float64(size), rate: float64(n) / per.Seconds(), last: now}
}

func (b *bucket) take(now time.Time) bool {
	b.tokens += now.Sub(b.last).Seconds() * b.rate
	if b.tokens > b.size {
		b.tokens = b.size
	}
	b.last = now
	if b.tokens < 1 {
		return false
	}
	b.tokens--
	return true
}

// ipLimiter limits connection attempts per client IP. IPs live only in memory and are forgotten after 10 idle
// minutes; they are never logged.
type ipLimiter struct {
	mu      sync.Mutex
	buckets map[string]*bucket
	burst   int
	perMin  int
	now     func() time.Time
}

func newIPLimiter(burst, perMin int, now func() time.Time) *ipLimiter {
	return &ipLimiter{buckets: map[string]*bucket{}, burst: burst, perMin: perMin, now: now}
}

func (l *ipLimiter) allow(ip string) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := l.now()
	b := l.buckets[ip]
	if b == nil {
		b = newBucket(l.burst, time.Minute, l.perMin, now)
		l.buckets[ip] = b
	}
	return b.take(now)
}

func (l *ipLimiter) gc() {
	l.mu.Lock()
	defer l.mu.Unlock()
	cut := l.now().Add(-10 * time.Minute)
	for ip, b := range l.buckets {
		if b.last.Before(cut) {
			delete(l.buckets, ip)
		}
	}
}

func (l *ipLimiter) size() int {
	l.mu.Lock()
	defer l.mu.Unlock()
	return len(l.buckets)
}

// clientIP: behind Traefik (trustProxy) the last X-Forwarded-For entry is the address Traefik saw; otherwise the
// TCP peer.
func clientIP(r *http.Request, trustProxy bool) string {
	if trustProxy {
		if xff := r.Header.Get("X-Forwarded-For"); xff != "" {
			parts := strings.Split(xff, ",")
			if ip := strings.TrimSpace(parts[len(parts)-1]); ip != "" {
				return ip
			}
		}
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

// macCounters are one Mac's numbers for the current stats period (no payloads, no addresses).
type macCounters struct {
	Connects  int   `json:"connects"`
	Streams   int   `json:"streams"`
	FramesIn  int   `json:"framesIn"`  // phone → Mac
	FramesOut int   `json:"framesOut"` // Mac → phone
	BytesIn   int64 `json:"bytesIn"`
	BytesOut  int64 `json:"bytesOut"`
	Pushes    int   `json:"pushes"`
	PushFails int   `json:"pushFails"`
	Refused   int   `json:"refused"` // phone connects refused (limits)
}

// stats keeps per-Mac counters per period and the per-UTC-day byte totals for the soft cap.
type stats struct {
	mu      sync.Mutex
	period  map[string]*macCounters
	day     string
	dayB    map[string]int64
	warned  map[string]bool
	softCap int64
	now     func() time.Time
	log     *slog.Logger
}

func newStats(softCap int64, now func() time.Time, log *slog.Logger) *stats {
	return &stats{period: map[string]*macCounters{}, dayB: map[string]int64{}, warned: map[string]bool{},
		softCap: softCap, now: now, log: log}
}

func (s *stats) with(mac string, f func(c *macCounters)) {
	s.mu.Lock()
	defer s.mu.Unlock()
	c := s.period[mac]
	if c == nil {
		c = &macCounters{}
		s.period[mac] = c
	}
	f(c)
}

// addBytes counts n bytes for mac today; it returns true exactly once per Mac per day, when the soft cap is passed.
func (s *stats) addBytes(mac string, n int64) (crossed bool, total int64) {
	s.mu.Lock()
	defer s.mu.Unlock()
	d := s.now().UTC().Format("2006-01-02")
	if d != s.day {
		s.day, s.dayB, s.warned = d, map[string]int64{}, map[string]bool{}
	}
	s.dayB[mac] += n
	total = s.dayB[mac]
	if total > s.softCap && !s.warned[mac] {
		s.warned[mac] = true
		return true, total
	}
	return false, total
}

// flush logs one line per Mac with activity in the period, then resets the period.
func (s *stats) flush() {
	s.mu.Lock()
	p := s.period
	s.period = map[string]*macCounters{}
	s.mu.Unlock()
	for mac, c := range p {
		s.log.Info("period", "mac", mac, "connects", c.Connects, "streams", c.Streams, "framesIn", c.FramesIn,
			"framesOut", c.FramesOut, "bytesIn", c.BytesIn, "bytesOut", c.BytesOut, "pushes", c.Pushes,
			"pushFails", c.PushFails, "refused", c.Refused)
	}
}

func (s *stats) snapshot(mac string) macCounters {
	s.mu.Lock()
	defer s.mu.Unlock()
	if c := s.period[mac]; c != nil {
		return *c
	}
	return macCounters{}
}
