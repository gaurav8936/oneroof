package server

import (
	"bytes"
	"crypto/ecdh"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"math/big"
	"strings"
	"testing"
	"time"
)

func TestFrameRoundTrip(t *testing.T) {
	for _, id := range []uint32{0, 1, 255, 65536, 0xFFFFFFFF} {
		b := EncodeFrame(id, []byte("hello"))
		if len(b) != 9 {
			t.Fatalf("len %d", len(b))
		}
		got, p, err := DecodeFrame(b)
		if err != nil || got != id || string(p) != "hello" {
			t.Fatalf("id %d: got %d %q %v", id, got, p, err)
		}
	}
	// byte order is big-endian
	if b := EncodeFrame(0x01020304, nil); !bytes.Equal(b, []byte{1, 2, 3, 4}) {
		t.Fatalf("not big-endian: %x", b)
	}
	if _, _, err := DecodeFrame([]byte{1, 2, 3}); err != ErrShortFrame {
		t.Fatalf("short frame: %v", err)
	}
	if id, p, err := DecodeFrame([]byte{0, 0, 0, 7}); err != nil || id != 7 || len(p) != 0 {
		t.Fatalf("empty payload: %d %v %v", id, p, err)
	}
}

func TestMacID(t *testing.T) {
	key := bytes.Repeat([]byte{9}, 32)
	sum := sha256.Sum256(key)
	if got, want := MacIDFromKey(key), hex.EncodeToString(sum[:])[:16]; got != want {
		t.Fatalf("%s != %s", got, want)
	}
	for s, ok := range map[string]bool{"0123456789abcdef": true, "0123456789ABCDEF": false, "0123": false,
		"0123456789abcdeg": false, "0123456789abcdef0": false} {
		if ValidMacID(s) != ok {
			t.Fatalf("ValidMacID(%q) != %v", s, ok)
		}
	}
}

func newChallenge(t *testing.T) *Challenge {
	priv, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	n := make([]byte, 32)
	rand.Read(n)
	return &Challenge{priv: priv, Nonce: n}
}

func TestHelloProof(t *testing.T) {
	mac, _ := ecdh.X25519().GenerateKey(rand.Reader)
	id := MacIDFromKey(mac.PublicKey().Bytes())
	ch := newChallenge(t)
	shared, _ := mac.ECDH(ch.priv.PublicKey())
	proof := HelloProof(shared, ch.Nonce, id)
	if err := ch.Verify(id, mac.PublicKey().Bytes(), proof); err != nil {
		t.Fatalf("valid proof refused: %v", err)
	}
	// a different id than the key's
	if err := ch.Verify("0000000000000000", mac.PublicKey().Bytes(), proof); err == nil {
		t.Fatal("wrong id accepted")
	}
	// someone who knows M (it is public) but not its private half
	other, _ := ecdh.X25519().GenerateKey(rand.Reader)
	s2, _ := other.ECDH(ch.priv.PublicKey())
	if err := ch.Verify(id, mac.PublicKey().Bytes(), HelloProof(s2, ch.Nonce, id)); err == nil {
		t.Fatal("proof from the wrong private key accepted")
	}
	// a replayed proof for another challenge
	if err := newChallenge(t).Verify(id, mac.PublicKey().Bytes(), proof); err == nil {
		t.Fatal("replayed proof accepted")
	}
	// low-order point (all zero) is refused
	zero := make([]byte, 32)
	if err := ch.Verify(MacIDFromKey(zero), zero, proof); err == nil {
		t.Fatal("all-zero key accepted")
	}
}

func TestBucket(t *testing.T) {
	now := time.Unix(1000, 0)
	b := newBucket(2, time.Minute, 60, now) // 1 per second
	if !b.take(now) || !b.take(now) || b.take(now) {
		t.Fatal("burst of 2 not enforced")
	}
	if !b.take(now.Add(1100 * time.Millisecond)) {
		t.Fatal("no refill after 1.1 s")
	}
	if b.take(now.Add(1200 * time.Millisecond)) {
		t.Fatal("refilled too fast")
	}
}

func TestIPLimiterForgets(t *testing.T) {
	now := time.Unix(0, 0)
	l := newIPLimiter(1, 1, func() time.Time { return now })
	if !l.allow("1.2.3.4") || l.allow("1.2.3.4") || !l.allow("5.6.7.8") {
		t.Fatal("per-IP buckets wrong")
	}
	now = now.Add(11 * time.Minute)
	l.gc()
	if l.size() != 0 {
		t.Fatalf("IPs kept after 10 idle minutes: %d", l.size())
	}
}

func TestPushValidate(t *testing.T) {
	good := PushRequest{ID: "p1", Token: strings.Repeat("ab", 32), Env: "sandbox", Kind: "needsYou",
		Sealed: "abc_-", Category: "QUESTION_RISKY", SID: "s-1"}
	if r := good.Validate(); r != "" {
		t.Fatalf("good refused: %s", r)
	}
	cases := map[string]func(p *PushRequest){
		"bad_token":    func(p *PushRequest) { p.Token = "xyz" },
		"bad_env":      func(p *PushRequest) { p.Env = "dev" },
		"bad_kind":     func(p *PushRequest) { p.Kind = "hello" },
		"bad_sealed":   func(p *PushRequest) { p.Sealed = "not base64url!" },
		"bad_category": func(p *PushRequest) { p.Category = "lower" },
		"bad_sid":      func(p *PushRequest) { p.SID = strings.Repeat("a", 200) },
	}
	for want, mut := range cases {
		p := good
		mut(&p)
		if got := p.Validate(); got != want {
			t.Fatalf("%s: got %q", want, got)
		}
	}
	short := good
	short.Token = strings.Repeat("ab", 31)
	if short.Validate() != "bad_token" {
		t.Fatal("31-byte token accepted")
	}
}

func TestPushPayload(t *testing.T) {
	p := PushRequest{Kind: "finished", Sealed: "SEALED", SID: "S1", Category: "DONE"}
	var got map[string]any
	if err := json.Unmarshal(p.Payload(), &got); err != nil {
		t.Fatal(err)
	}
	aps := got["aps"].(map[string]any)
	alert := aps["alert"].(map[string]any)
	if alert["body"] != "A session finished" || aps["mutable-content"].(float64) != 1 || aps["category"] != "DONE" {
		t.Fatalf("aps: %v", aps)
	}
	if got["sealed"] != "SEALED" || got["sid"] != "S1" || got["kind"] != "finished" {
		t.Fatalf("custom fields: %v", got)
	}
	n := PushRequest{Kind: "needsYou"}
	if !strings.Contains(string(n.Payload()), "A session needs you") || strings.Contains(string(n.Payload()), "category") {
		t.Fatalf("needsYou payload: %s", n.Payload())
	}
	f := PushRequest{ID: "p2", Token: strings.Repeat("ab", 32), Env: "sandbox", Kind: "file", Sealed: "abc", Category: "FILE"}
	if f.Validate() != "" || !strings.Contains(string(f.Payload()), "A file is ready") { // LAB-2827
		t.Fatalf("file kind: %q %s", f.Validate(), f.Payload())
	}
}

// VerifyJWT checks an ES256 token against pub; returns header and claims.
func VerifyJWT(t *testing.T, tok string, pub *ecdsa.PublicKey) (map[string]any, map[string]any) {
	t.Helper()
	parts := strings.Split(tok, ".")
	if len(parts) != 3 {
		t.Fatalf("jwt parts: %d", len(parts))
	}
	sig, err := b64u.DecodeString(parts[2])
	if err != nil || len(sig) != 64 {
		t.Fatalf("signature: %v %d", err, len(sig))
	}
	sum := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	r, s := new(big.Int).SetBytes(sig[:32]), new(big.Int).SetBytes(sig[32:])
	if !ecdsa.Verify(pub, sum[:], r, s) {
		t.Fatal("ES256 signature does not verify")
	}
	var h, c map[string]any
	hb, _ := b64u.DecodeString(parts[0])
	cb, _ := b64u.DecodeString(parts[1])
	json.Unmarshal(hb, &h)
	json.Unmarshal(cb, &c)
	return h, c
}

func TestSignJWT(t *testing.T) {
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	now := time.Unix(1764900000, 0)
	tok, err := SignJWT(key, "ABCDEFGHIJ", "TEAM123456", now)
	if err != nil {
		t.Fatal(err)
	}
	h, c := VerifyJWT(t, tok, &key.PublicKey)
	if h["alg"] != "ES256" || h["kid"] != "ABCDEFGHIJ" || c["iss"] != "TEAM123456" || c["iat"].(float64) != float64(now.Unix()) {
		t.Fatalf("header %v claims %v", h, c)
	}
}

func TestJWTCachedFiftyMinutes(t *testing.T) {
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	now := time.Unix(1764900000, 0)
	a := NewAPNs(Default(), nil, func() time.Time { return now })
	a.key, a.keyID, a.teamID = key, "K", "T"
	t1, _ := a.token()
	now = now.Add(49 * time.Minute)
	if t2, _ := a.token(); t2 != t1 {
		t.Fatal("token re-signed before 50 minutes")
	}
	now = now.Add(2 * time.Minute)
	if t3, _ := a.token(); t3 == t1 {
		t.Fatal("token not re-signed after 50 minutes")
	}
}

func TestSoftCapOncePerDay(t *testing.T) {
	now := time.Date(2026, 12, 5, 23, 0, 0, 0, time.UTC)
	s := newStats(100, func() time.Time { return now }, nil)
	if c, _ := s.addBytes("m", 90); c {
		t.Fatal("crossed under the cap")
	}
	if c, tot := s.addBytes("m", 20); !c || tot != 110 {
		t.Fatalf("not crossed at 110: %v %d", c, tot)
	}
	if c, _ := s.addBytes("m", 20); c {
		t.Fatal("warned twice the same day")
	}
	now = now.Add(2 * time.Hour) // next UTC day
	if c, tot := s.addBytes("m", 20); c || tot != 20 {
		t.Fatalf("day did not reset: %v %d", c, tot)
	}
}
