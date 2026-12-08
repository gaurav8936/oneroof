# WebKit never sends localhost to a proxy

**Status:** Found · **Date:** 2026-12-08 · **Workstream:** LAB-ONEROOF-STUDIO (LAB-2891)

> **One line:** a WKWebView with `proxyConfigurations` connects to localhost, 127.0.0.1 and [::1] directly, never through the proxy; ask for `mac.localhost` instead.

**Symptom.** The iPad/iPhone Viewer pointed its web view's data store at the Mac's proxy. `http://only-the-mac.test/` and `https://example.com/` went through the proxy (CONNECT, credentials after a 407), but `http://localhost:3977/` failed with "Could not connect to the server": the phone dialled its own loopback.

**Measured.** macOS 15 WebKit, `ProxyConfiguration(httpCONNECTProxy:)`: localhost, 127.0.0.1 and [::1] bypass the proxy with the default settings, with `matchDomains = ["localhost", "127.0.0.1"]` and with `excludedDomains = []`. `mac.localhost` and `localhost.roof` go through it. Every http request is tunnelled with CONNECT (none in absolute form).

**Fix.** The app rewrites loopback hosts to `mac.localhost` (address bar, links, redirects, and a document-start script for fetch, XMLHttpRequest, WebSocket and EventSource); the helper's proxy connects `mac.localhost` to the Mac's localhost (`bridge/browse.py` `dial_host`). `*.localhost` is a secure context, like localhost.

**Limit.** A server whose CORS or Host allow-list names only `localhost` sees `mac.localhost`.
