# qBit Remote

A native SwiftUI front end for a qBittorrent server, for iPhone and iPad on iOS 27.

## Run it

1. On the server, turn on **Tools → Options → Web UI → Web User Interface (Remote control)**.
2. Open `QBRemote.xcodeproj` in Xcode 27.
3. In the QBRemote target's **Signing & Capabilities**, choose your team and change the bundle
   identifier from `com.example.QBRemote` to one of your own.
4. Run, tap **Add Server**, and enter the address you use for the Web UI, such as `192.168.1.10:8080`.
   Allow local network access when iOS asks.

## Build an .ipa

On a Mac with Xcode 27, run `scripts/build-ipa.sh`. On GitHub, the **Build IPA** workflow does the same and
attaches the file to its run. Either way the `.ipa` is unsigned, so it must be signed with your Apple ID
before an iPhone will install it.

## What it does

- Live torrent list with search, status/category/tag filters, sorting and multi-select
- Start, stop, force start, recheck, reannounce, queue order, rename, move, limits, remove
- Add magnet links, URLs and `.torrent` files, including ones opened from Safari or Files
- Per-torrent details, file priorities, trackers and peers
- Search through the server's search plugins
- Speed graph, global and alternative speed limits, session and all-time totals
- Categories, tags and common qBittorrent preferences
- Several servers, with password, API key (qBittorrent 5.2+) or no sign-in

Not included: RSS, creating torrents, widgets, and background notifications.

## Security notes

- Passwords and API keys are kept in the iOS keychain, on this device only.
- Plain `http` is allowed because most home servers use it. The app warns when an unencrypted address
  is on the public internet; use `https` or a VPN there.
- "Trust self-signed certificate" pins the first certificate it sees and refuses any other.

## Layout

- `QBKit/`: Swift package with the API client, sync logic and state. No UI, so `swift test` runs it on macOS or Linux.
- `QBRemote/`: the SwiftUI app. Files added to this folder join the target automatically.

`LiveServerTests` runs against a real server when `QBT_URL` is set. Use a disposable one: it deletes every torrent.
