package server

import (
	"crypto/ecdh"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"regexp"
)

// Binary frames on the Mac connection: stream id (uint32, big-endian) ‖ payload. Phone connections carry the
// payload alone. Control messages are WebSocket text messages holding one JSON object (see README).

// EncodeFrame prefixes payload with the stream id.
func EncodeFrame(stream uint32, payload []byte) []byte {
	b := make([]byte, 4+len(payload))
	binary.BigEndian.PutUint32(b, stream)
	copy(b[4:], payload)
	return b
}

// ErrShortFrame: a binary Mac message shorter than the 4-byte stream id.
var ErrShortFrame = errors.New("frame shorter than 4 bytes")

// DecodeFrame splits a Mac binary message into stream id and payload (payload aliases b).
func DecodeFrame(b []byte) (uint32, []byte, error) {
	if len(b) < 4 {
		return 0, nil, ErrShortFrame
	}
	return binary.BigEndian.Uint32(b), b[4:], nil
}

var macIDRe = regexp.MustCompile(`^[0-9a-f]{16}$`)

// ValidMacID: 16 lowercase hex digits.
func ValidMacID(s string) bool { return macIDRe.MatchString(s) }

// MacIDFromKey = first 16 hex digits of SHA-256(the Mac's 32-byte X25519 public key).
func MacIDFromKey(pub []byte) string {
	h := sha256.Sum256(pub)
	return hex.EncodeToString(h[:8])
}

var b64u = base64.RawURLEncoding

// HelloLabel is the HMAC domain separator of the Mac hello proof.
const HelloLabel = "oneroof/relay hello v1"

// HelloProof = HMAC-SHA256(key = X25519(secret, peer), msg = HelloLabel ‖ nonce ‖ macID). The Mac computes it with
// its static key M and the relay's ephemeral public key; the relay with its ephemeral key and M. Same value.
func HelloProof(shared, nonce []byte, macID string) []byte {
	m := hmac.New(sha256.New, shared)
	m.Write([]byte(HelloLabel))
	m.Write(nonce)
	m.Write([]byte(macID))
	return m.Sum(nil)
}

// Challenge is one relay-side hello: an ephemeral X25519 key and a 32-byte nonce.
type Challenge struct {
	priv  *ecdh.PrivateKey
	Nonce []byte
}

var errHello = errors.New("hello proof does not verify")

// Verify checks a hello: mk (the Mac's public key) must hash to macID, and proof must be HelloProof over
// X25519(ephemeral, mk). Constant-time compare.
func (c *Challenge) Verify(macID string, mk, proof []byte) error {
	if len(mk) != 32 || MacIDFromKey(mk) != macID {
		return errors.New("mk does not match the mac id")
	}
	pub, err := ecdh.X25519().NewPublicKey(mk)
	if err != nil {
		return err
	}
	shared, err := c.priv.ECDH(pub) // errors on an all-zero result (low-order point)
	if err != nil {
		return err
	}
	if !hmac.Equal(HelloProof(shared, c.Nonce, macID), proof) {
		return errHello
	}
	return nil
}
