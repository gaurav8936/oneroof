// relay-probe: a test Mac and test phone that check a running roof-relay end to end.
//
//	go run ./cmd/relay-probe -url https://relay.zibajoon.com            frames both ways, limits, push
//	go run ./cmd/relay-probe -url … -hold 90s                           also: an idle Mac + phone survive 90 s
//	go run ./cmd/relay-probe -url … -ratelimit                          also: the per-IP limit (blocks this IP ~1 min)
//
// Exit 0 = every check passed. Never prints keys or tokens (the device token it pushes to is random and fake).
package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/coder/websocket"
	"github.com/gaurav8936/oneroof/relay/client"
)

var failed int

func check(ok bool, format string, a ...any) {
	mark := "✓"
	if !ok {
		mark, failed = "✗", failed+1
	}
	fmt.Printf("  %s %s\n", mark, fmt.Sprintf(format, a...))
}

func within(d time.Duration) context.Context {
	c, cancel := context.WithTimeout(context.Background(), d)
	time.AfterFunc(d, cancel)
	return c
}

func main() {
	base := flag.String("url", "https://relay.zibajoon.com", "relay base URL")
	hold := flag.Duration("hold", 0, "keep an idle Mac + phone open this long, then check frames still flow")
	rate := flag.Bool("ratelimit", false, "also exhaust the per-IP connection limit")
	env := flag.String("env", "sandbox", "APNs environment for the fake-token push")
	wantPush := flag.Bool("want-push", false, "fail if push is disabled")
	flag.Parse()
	u := strings.TrimRight(*base, "/")

	fmt.Println("── health")
	var info map[string]any
	for _, p := range []string{"/healthz", "/v1/info"} {
		resp, err := http.Get(u + p)
		if err != nil {
			check(false, "%s: %v", p, err)
			continue
		}
		b, _ := io.ReadAll(resp.Body)
		resp.Body.Close()
		check(resp.StatusCode == 200, "%s → %d %s", p, resp.StatusCode, strings.TrimSpace(string(b)))
		if p == "/v1/info" {
			json.Unmarshal(b, &info)
		}
	}
	pushOn := info["push"] == true

	fmt.Println("── Mac + phone")
	key, _ := client.NewKey()
	mac, err := client.DialMac(within(10*time.Second), u, key)
	if err != nil {
		check(false, "Mac connect: %v", err)
		os.Exit(1)
	}
	check(true, "Mac %s connected and proved its key (ready: push=%v)", mac.ID, mac.Ready["push"])
	defer mac.Close()

	phone, code, err := client.DialPhone(within(10*time.Second), u, mac.ID)
	if err != nil {
		check(false, "phone connect: %d %v", code, err)
		os.Exit(1)
	}
	open, err := mac.NextControl(within(5*time.Second), "open")
	check(err == nil, "phone stream opened; Mac told %v", open)
	sid := uint32(open["stream"].(float64))

	for _, n := range []int{1, 1000, 16 * 1024} {
		b := make([]byte, n)
		rand.Read(b)
		t0 := time.Now()
		phone.Send(within(5*time.Second), b)
		var f client.Frame
		select {
		case f = <-mac.Frames:
		case <-time.After(5 * time.Second):
		}
		up := time.Since(t0)
		check(f.Stream == sid && bytes.Equal(f.Payload, b), "phone → Mac %d bytes intact (%v)", n, up.Round(time.Millisecond))
		t0 = time.Now()
		mac.Send(within(5*time.Second), sid, b)
		got, err := phone.Recv(within(5 * time.Second))
		check(err == nil && bytes.Equal(got, b), "Mac → phone %d bytes intact (%v)", n, time.Since(t0).Round(time.Millisecond))
	}

	if *hold > 0 {
		fmt.Printf("── idle hold %v (proxy timeouts)\n", *hold)
		// A real client always keeps a receive pending: WebSocket libraries answer the relay's pings only while
		// reading. So the phone waits in Recv for the whole hold (that is also what answers the pings).
		type rx struct {
			b   []byte
			err error
		}
		got1 := make(chan rx, 1)
		go func() { b, err := phone.Recv(within(*hold + 30*time.Second)); got1 <- rx{b, err} }()
		time.Sleep(*hold)
		mac.Send(within(5*time.Second), sid, []byte("after hold back"))
		r1 := <-got1
		check(r1.err == nil && string(r1.b) == "after hold back", "Mac → phone after %v idle (%v)", *hold, r1.err)
		phone.Send(within(5*time.Second), []byte("after hold"))
		var f client.Frame
		select {
		case f = <-mac.Frames:
		case <-time.After(5 * time.Second):
		}
		check(string(f.Payload) == "after hold", "phone → Mac after %v idle", *hold)
	}

	fmt.Println("── limits")
	_, err = client.DialMac(within(10*time.Second), u, key)
	check(err != nil && strings.Contains(err.Error(), "mac_busy"), "second live connection for the same Mac refused (%v)", err)

	extra := []*client.Phone{}
	for i := 0; i < 3; i++ {
		p, _, err := client.DialPhone(within(10*time.Second), u, mac.ID)
		if err == nil {
			extra = append(extra, p)
			mac.NextControl(within(5*time.Second), "open")
		}
	}
	_, code, _ = client.DialPhone(within(10*time.Second), u, mac.ID)
	check(len(extra) == 3 && code == 429, "4 phone streams allowed, the 5th refused (HTTP %d)", code)
	for _, p := range extra {
		p.Close()
	}
	phone.Send(within(5*time.Second), make([]byte, 16*1024+1))
	_, err = phone.Recv(within(5 * time.Second))
	check(websocket.CloseStatus(err) == websocket.StatusMessageTooBig, "16 KB + 1 frame closes the stream (1009): %v", err)
	_, code, _ = client.DialPhone(within(10*time.Second), u, "0000000000000000")
	check(code == 404, "phone for an offline Mac → HTTP %d (want 404)", code)

	fmt.Println("── push (fake device token)")
	tok := make([]byte, 32)
	rand.Read(tok)
	mac.SendJSON(within(5*time.Second), map[string]any{"type": "push", "id": "probe", "token": hex.EncodeToString(tok),
		"env": *env, "kind": "needsYou", "sealed": base64.RawURLEncoding.EncodeToString([]byte("probe")), "category": "QUESTION",
		"sid": "probe"})
	res, err := mac.NextControl(within(20*time.Second), "push_result")
	switch {
	case err != nil:
		check(false, "push result: %v", err)
	case pushOn:
		check(res["status"].(float64) == 400 && res["reason"] == "BadDeviceToken",
			"APNs %s answered %v %v (400 BadDeviceToken = the JWT was accepted)", *env, res["status"], res["reason"])
	default:
		check(!*wantPush && res["status"].(float64) == 503, "push disabled on this relay: %v %v", res["status"], res["reason"])
	}

	if *rate {
		fmt.Println("── per-IP rate limit")
		got429 := 0
		for i := 0; i < 40; i++ {
			_, code, _ := client.DialPhone(within(10*time.Second), u, "0000000000000000")
			if code == 429 {
				got429++
			}
		}
		check(got429 > 0, "per-IP limit hit after a burst: %d of 40 attempts refused with 429", got429)
	}

	fmt.Println()
	if failed > 0 {
		fmt.Printf("%d check(s) failed\n", failed)
		os.Exit(1)
	}
	fmt.Println("all checks passed")
}
