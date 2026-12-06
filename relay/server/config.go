// Package server is roof-relay: a stateless WebSocket pipe between a Mac running the One Roof helper and the
// owner's iPhone, plus the APNs alert sender. Protocol: relay/README.md.
package server

import (
	"os"
	"strconv"
	"time"
)

// Version of the relay program. Protocol is the wire protocol version in the Mac hello and /v1/info.
const (
	Version  = "1.0.0"
	Protocol = 1
)

// Config holds every limit and setting. Defaults come from Default(); FromEnv overrides from RELAY_* variables.
type Config struct {
	Addr   string // listen address, e.g. ":8080"
	Commit string // sha12 this build came from (health reports it)

	MaxFrame         int           // largest phone payload in bytes (16 KB)
	MaxStreams       int           // phone streams per Mac
	DailySoftBytes   int64         // per Mac per UTC day, both directions; over it = log + warn, never cut
	StreamIdle       time.Duration // a phone stream with no data either way for this long is closed
	HelloTimeout     time.Duration // Mac must answer the challenge within this
	PingInterval     time.Duration // relay pings every Mac and phone this often
	PingTimeout      time.Duration // no pong within this = dead
	BusyProbeTimeout time.Duration // second Mac connection: how long the old one gets to answer a ping
	SendTimeout      time.Duration // a frame waiting this long for a slow peer closes that stream

	IPBurst      int // connection attempts per client IP: bucket size
	IPPerMinute  int // refill per minute
	PushBurst    int // pushes per Mac: bucket size
	PushPerHour  int // refill per hour
	PushInflight int // concurrent APNs requests per Mac

	TrustProxy bool   // client IP from the last X-Forwarded-For entry (behind Traefik)
	APNsDir    string // folder with key.p8, key_id, team_id (the Kubernetes Secret); empty = push off
	APNsTopic  string
	APNsProd   string // base URL, overridable for tests
	APNsSand   string
	StatsEvery time.Duration // per-Mac counters are logged and reset this often
}

// Default returns the production limits from the spec (§ 6.2).
func Default() Config {
	return Config{
		Addr:             ":8080",
		Commit:           "dev",
		MaxFrame:         16 * 1024,
		MaxStreams:       4,
		DailySoftBytes:   50 * 1024 * 1024,
		StreamIdle:       10 * time.Minute,
		HelloTimeout:     10 * time.Second,
		PingInterval:     25 * time.Second,
		PingTimeout:      10 * time.Second,
		BusyProbeTimeout: 3 * time.Second,
		SendTimeout:      5 * time.Second,
		IPBurst:          20,
		IPPerMinute:      30,
		PushBurst:        20,
		PushPerHour:      120,
		PushInflight:     4,
		TrustProxy:       false,
		APNsTopic:        "io.github.gaurav8936.oneroof.ios",
		APNsProd:         "https://api.push.apple.com",
		APNsSand:         "https://api.sandbox.push.apple.com",
		StatsEvery:       time.Hour,
	}
}

// FromEnv applies RELAY_* / APNS_* environment variables on top of Default().
func FromEnv() Config {
	c := Default()
	str := func(k string, p *string) {
		if v := os.Getenv(k); v != "" {
			*p = v
		}
	}
	num := func(k string, p *int) {
		if v, err := strconv.Atoi(os.Getenv(k)); err == nil && v > 0 {
			*p = v
		}
	}
	dur := func(k string, p *time.Duration) {
		if v, err := time.ParseDuration(os.Getenv(k)); err == nil && v > 0 {
			*p = v
		}
	}
	str("RELAY_ADDR", &c.Addr)
	str("RELAY_COMMIT", &c.Commit)
	num("RELAY_MAX_FRAME", &c.MaxFrame)
	num("RELAY_MAX_STREAMS", &c.MaxStreams)
	if v, err := strconv.ParseInt(os.Getenv("RELAY_DAILY_SOFT_BYTES"), 10, 64); err == nil && v > 0 {
		c.DailySoftBytes = v
	}
	dur("RELAY_STREAM_IDLE", &c.StreamIdle)
	dur("RELAY_PING_INTERVAL", &c.PingInterval)
	num("RELAY_IP_BURST", &c.IPBurst)
	num("RELAY_IP_PER_MINUTE", &c.IPPerMinute)
	num("RELAY_PUSH_BURST", &c.PushBurst)
	num("RELAY_PUSH_PER_HOUR", &c.PushPerHour)
	dur("RELAY_STATS_EVERY", &c.StatsEvery)
	c.TrustProxy = os.Getenv("RELAY_TRUST_PROXY") == "1"
	str("APNS_DIR", &c.APNsDir)
	str("APNS_TOPIC", &c.APNsTopic)
	str("APNS_PRODUCTION_URL", &c.APNsProd)
	str("APNS_SANDBOX_URL", &c.APNsSand)
	return c
}
