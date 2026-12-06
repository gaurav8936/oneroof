# iPhone app reaches the Mac on home Wi-Fi but not over Tailscale: `NSAllowsLocalNetworking` turns off `NSAllowsArbitraryLoads`

**Found:** 4 Dec 2026, iPhone app 0.3.0 (LAB-2503).

**Symptom.** One Roof for iPhone works on home Wi-Fi. On cellular with Tailscale connected, the app says "Can't reach MacBook Pro… (The request timed out.)" and Settings shows One Roof — and Bridge —. Safari on the same phone opens `http://100.124.216.125:3972/health` fine. The bridge log (`~/Library/Application Support/One Roof/bridge/bridge.log`) has no request from the phone's Tailscale IP (100.121.x).

**Cause.** `ios/OneRoofPhone/Resources/Info.plist` had both `NSAllowsArbitraryLoads` and `NSAllowsLocalNetworking` under `NSAppTransportSecurity`. When `NSAllowsLocalNetworking` (or the media or web-content variants) is present, iOS ignores `NSAllowsArbitraryLoads`. Plain `http://` and `ws://` then work only for local addresses: `.local` names, 192.168.x and 169.254.x. A Tailscale address (100.64.0.0/10) isn't local, so App Transport Security blocks it before it leaves the phone. The timeout in the error message came from the home address, which was the last attempt to fail.

**Fix.** Keep only `NSAllowsArbitraryLoads` (iPhone 0.3.1, commit 936f356). Check the built app, not just the source:

```sh
plutil -p ios/build/release/OneRoof-<build>.xcarchive/Products/Applications/*.app/Info.plist | grep -A3 Transport
```

**How to tell network from app.** On the phone, with Wi-Fi off, open `http://<Mac Tailscale IP>:3972/health` in Safari.
- If it shows JSON, the network path works and the app is at fault.
- If it times out, look at Tailscale on both devices, the Mac firewall (`socketfilterfw --listapps`) and the tailnet rules (`tailscale debug netmap`).

**Also misleading.** The 2 Dec "5G" check came over 169.254.x, a direct nearby link, not over Tailscale. Confirm an away-from-home test by finding the phone's 100.x address in `bridge.log`.
