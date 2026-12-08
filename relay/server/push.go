package server

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"
)

// PushRequest is the Mac's control message {"type":"push",…} (README § Push).
type PushRequest struct {
	Type     string `json:"type"`
	ID       string `json:"id"`
	Token    string `json:"token"`
	Env      string `json:"env"`
	Kind     string `json:"kind"`
	Sealed   string `json:"sealed"`
	Category string `json:"category"`
	SID      string `json:"sid"`
}

// PushResult is the relay's answer {"type":"push_result",…}.
type PushResult struct {
	Type   string `json:"type"`
	ID     string `json:"id"`
	Status int    `json:"status"`
	Reason string `json:"reason,omitempty"`
	APNsID string `json:"apnsId,omitempty"`
}

var (
	tokenRe    = regexp.MustCompile(`^([0-9a-f]{2}){32,100}$`)
	categoryRe = regexp.MustCompile(`^[A-Z][A-Z0-9_]{0,63}$`)
	opaqueRe   = regexp.MustCompile(`^[A-Za-z0-9_\-=.:]{0,160}$`)
	sealedRe   = regexp.MustCompile(`^[A-Za-z0-9_\-]*$`) // base64url, at most MaxSealed characters
)

// MaxSealed: the longest `sealed` (base64url) accepted; APNs payloads are capped at 4 KB.
const MaxSealed = 3000

// alertBody: the only text Apple and the relay ever see. The real text is in `sealed`.
var alertBody = map[string]string{"needsYou": "A session needs you", "finished": "A session finished", "file": "A file is ready"} // file: LAB-2827

// Validate returns a reason string, or "" when the request is acceptable.
func (p *PushRequest) Validate() string {
	switch {
	case !opaqueRe.MatchString(p.ID):
		return "bad_id"
	case !tokenRe.MatchString(p.Token):
		return "bad_token"
	case p.Env != "production" && p.Env != "sandbox":
		return "bad_env"
	case alertBody[p.Kind] == "":
		return "bad_kind"
	case len(p.Sealed) > MaxSealed || !sealedRe.MatchString(p.Sealed):
		return "bad_sealed"
	case p.Category != "" && !categoryRe.MatchString(p.Category):
		return "bad_category"
	case !opaqueRe.MatchString(p.SID):
		return "bad_sid"
	}
	return ""
}

// Payload builds the APNs JSON body.
func (p *PushRequest) Payload() []byte {
	aps := map[string]any{
		"alert":           map[string]string{"title": "One Roof", "body": alertBody[p.Kind]},
		"sound":           "default",
		"mutable-content": 1,
	}
	if p.Category != "" {
		aps["category"] = p.Category
	}
	body := map[string]any{"aps": aps, "kind": p.Kind}
	if p.Sealed != "" {
		body["sealed"] = p.Sealed
	}
	if p.SID != "" {
		body["sid"] = p.SID
	}
	b, _ := json.Marshal(body)
	return b
}

// APNs sends alerts with token (JWT, ES256) authentication over HTTP/2.
type APNs struct {
	cfg    Config
	client *http.Client
	now    func() time.Time

	mu     sync.Mutex
	key    *ecdsa.PrivateKey
	keyID  string
	teamID string
	jwt    string
	jwtAt  time.Time
	loaded time.Time
}

// NewAPNs makes a sender; Load (or a later reload) reads the key from cfg.APNsDir.
func NewAPNs(cfg Config, client *http.Client, now func() time.Time) *APNs {
	if client == nil {
		client = &http.Client{Timeout: 15 * time.Second, Transport: &http.Transport{ForceAttemptHTTP2: true,
			MaxIdleConnsPerHost: 4, IdleConnTimeout: 5 * time.Minute}}
	}
	return &APNs{cfg: cfg, client: client, now: now}
}

// Enabled: a key, a key id and a team id are loaded.
func (a *APNs) Enabled() bool {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.key != nil
}

// KeyID is the loaded key's id (not secret; shown in /v1/info so the owner can see which key is live).
func (a *APNs) KeyID() string {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.keyID
}

// Load reads key.p8, key_id and team_id from the APNs folder (the mounted Secret). Missing files = push stays off,
// no error. The key is never logged.
func (a *APNs) Load() error {
	if a.cfg.APNsDir == "" {
		return nil
	}
	read := func(n string) (string, error) {
		b, err := os.ReadFile(filepath.Join(a.cfg.APNsDir, n))
		return strings.TrimSpace(string(b)), err
	}
	pemText, err := read("key.p8")
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return err
	}
	keyID, err1 := read("key_id")
	teamID, err2 := read("team_id")
	if err1 != nil || err2 != nil || keyID == "" || teamID == "" {
		return errors.New("APNs folder has key.p8 but no key_id or team_id")
	}
	key, err := ParseP8([]byte(pemText))
	if err != nil {
		return err
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.keyID != keyID || a.teamID != teamID || a.key == nil || !a.key.Equal(key) {
		a.key, a.keyID, a.teamID, a.jwt = key, keyID, teamID, ""
	}
	a.loaded = a.now()
	return nil
}

// ParseP8 reads Apple's .p8 file (PEM "PRIVATE KEY", PKCS#8, P-256).
func ParseP8(b []byte) (*ecdsa.PrivateKey, error) {
	blk, _ := pem.Decode(b)
	if blk == nil {
		return nil, errors.New("not a PEM file")
	}
	k, err := x509.ParsePKCS8PrivateKey(blk.Bytes)
	if err != nil {
		return nil, fmt.Errorf("not a PKCS#8 key: %w", err)
	}
	ek, ok := k.(*ecdsa.PrivateKey)
	if !ok {
		return nil, errors.New("not an EC key")
	}
	return ek, nil
}

// token returns the provider JWT, re-signed every 50 minutes (Apple: older than 60 min is refused, newer than 20 min
// counts as TooManyProviderTokenUpdates).
func (a *APNs) token() (string, error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.key == nil {
		return "", errors.New("push disabled")
	}
	now := a.now()
	if a.jwt != "" && now.Sub(a.jwtAt) < 50*time.Minute {
		return a.jwt, nil
	}
	t, err := SignJWT(a.key, a.keyID, a.teamID, now)
	if err != nil {
		return "", err
	}
	a.jwt, a.jwtAt = t, now
	return t, nil
}

// SignJWT makes the ES256 provider token: header {alg, kid}, claims {iss, iat}, signature r ‖ s (32 bytes each).
func SignJWT(key *ecdsa.PrivateKey, keyID, teamID string, now time.Time) (string, error) {
	h, _ := json.Marshal(map[string]string{"alg": "ES256", "kid": keyID})
	c, _ := json.Marshal(map[string]any{"iss": teamID, "iat": now.Unix()})
	in := b64u.EncodeToString(h) + "." + b64u.EncodeToString(c)
	sum := sha256.Sum256([]byte(in))
	r, s, err := ecdsa.Sign(rand.Reader, key, sum[:])
	if err != nil {
		return "", err
	}
	sig := make([]byte, 64)
	r.FillBytes(sig[:32])
	s.FillBytes(sig[32:])
	return in + "." + b64u.EncodeToString(sig), nil
}

// Send posts one alert and returns Apple's status, reason and apns-id. Network trouble = status 502.
func (a *APNs) Send(ctx context.Context, p *PushRequest) PushResult {
	res := PushResult{Type: "push_result", ID: p.ID}
	tok, err := a.token()
	if err != nil {
		res.Status, res.Reason = 503, "push_disabled"
		return res
	}
	base := a.cfg.APNsProd
	if p.Env == "sandbox" {
		base = a.cfg.APNsSand
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, base+"/3/device/"+p.Token, bytes.NewReader(p.Payload()))
	if err != nil {
		res.Status, res.Reason = 500, "request"
		return res
	}
	req.Header.Set("authorization", "bearer "+tok)
	req.Header.Set("apns-topic", a.cfg.APNsTopic)
	req.Header.Set("apns-push-type", "alert")
	req.Header.Set("apns-priority", "10")
	req.Header.Set("apns-expiration", fmt.Sprint(a.now().Add(time.Hour).Unix()))
	req.Header.Set("content-type", "application/json")
	resp, err := a.client.Do(req)
	if err != nil {
		res.Status, res.Reason = 502, "apns_unreachable"
		return res
	}
	defer resp.Body.Close()
	res.Status = resp.StatusCode
	res.APNsID = resp.Header.Get("apns-id")
	if resp.StatusCode != http.StatusOK {
		var e struct {
			Reason string `json:"reason"`
		}
		b, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		if json.Unmarshal(b, &e) == nil {
			res.Reason = e.Reason
		}
		if res.Reason == "ExpiredProviderToken" || res.Reason == "InvalidProviderToken" {
			a.mu.Lock()
			a.jwt = "" // sign a fresh one next time
			a.mu.Unlock()
		}
	}
	return res
}
