# TwinDesk 0.4

Extend an Apple Silicon Mac onto one or two Intel iMacs. Keep the Studio Display connected to the MacBook. It needs no software.

| Computer | Download from the private repository | Setting |
| --- | --- | --- |
| MacBook Pro M5 Max | [Host](https://github.com/jerram-vcp/TwinDesk/raw/refs/heads/main/dist/TwinDesk-Host.zip) | 2017 only or Both iMacs |
| 27-inch 2017 iMac | [Receiver](https://github.com/jerram-vcp/TwinDesk/raw/refs/heads/main/dist/TwinDesk-Receiver.zip) | Right |
| 27-inch 2013 iMac | [Receiver](https://github.com/jerram-vcp/TwinDesk/raw/refs/heads/main/dist/TwinDesk-Receiver.zip) | Left |

## First installation or upgrade from 0.3

Keep your working apps for rollback. Quit them and unzip each 0.4 download on its target Mac. Move the app into Applications and open it. Start with **2017 only** and **Fast Wi-Fi** on Host. Use the new pairing code, **Right** and **Fast pointer** on the 2017 Receiver. Leave the address empty for automatic discovery.

## Updating from this version

1. On the computer you want to update, stop streaming. Use Esc in Receiver or Stop displays in Host. Move windows back first.
2. Choose **Updates…** and confirm this Mac. Host selects the MacBook. Receiver offers the two iMacs and preselects the model it recognises. Click **Check for Updates**.
3. If a newer release exists, choose **Install & Relaunch**. The new app is installed alongside the old one if writable, otherwise in your user Applications folder. The current copy stays open until launch succeeds. Update Dock shortcuts to the new version.

The updater needs read access to this private repository. It can use a signed-in GitHub CLI in a standard install location. Otherwise choose **GitHub Access…** and use a GitHub fine-grained personal access token limited to TwinDesk with Contents read-only. Paste it into the app only. Keychain storage is optional and local to that Mac. Use **Forget token** to remove the saved copy. Revoke access in GitHub to invalidate the token. No credential is bundled. You can also download from the private release page with your own authorised GitHub login. An iMac can stream without GitHub access.

The updater reads [the version manifest](dist/latest.json) on main and fetches the selected package from that same repository. It checks the SHA-256 digest, expected ZIP layout, bundle identifier, macOS requirement, architecture, newer version and code signature. Keep repository write access restricted. The digest is only as trustworthy as that repository. Builds are ad-hoc signed and macOS may ask you to approve opening them. The MacBook cannot install software remotely on either iMac.

## Responsiveness

**Fast Wi-Fi** keeps the desktop at 2560 × 1440 and streams a smaller 1920 × 1080 picture at up to 60 fps. Text may look softer. **Sharp 60** sends full 1440p at up to 60 fps. **Sharp 30** limits full 1440p to 30 fps. To switch presets, stop Host, select the new preset and start again. You will get a new pairing code. Each stream adjusts its target bitrate separately in response to frame acknowledgements.

**Fast pointer** sends position and basic cursor shape separately over a second encrypted connection. Each motion update carries five bytes of application data plus transport overhead. Receiver draws it over the video. The pointer can move ahead of a dragged window. macOS may substitute a standard arrow for an application-specific cursor. For custom CAD cursors or if you see two pointers, press Esc on the iMac, uncheck **Fast pointer** and reconnect. Host then includes the cursor in the video. Fast pointer requires Host and Receiver 0.3 or later.

To compare presets, scroll the same document for ten seconds and watch the Host card. The fps value counts acknowledged video frames. Idle is expected when the screen is still. Round trip is the time from sending a compressed frame until the iMac acknowledges submitting it for display. It excludes capture, encoding, final decode and panel refresh. It is not an end-to-end input latency reading.

Later, use **Both iMacs** on Host and choose **Left** on the 2013 iMac. Both iMacs use the same Intel Receiver. The Studio Display stays connected as usual.

If Host reports mirroring, leave it open. Click **Arrange screens…**, select the named TwinDesk screen in System Settings and change **Use as** to **Extended display**. Host keeps checking the layout and will continue automatically. If you need help, share the status at the bottom of Host without the pairing code.

## Quick start

1. Keep the Studio Display plugged into the MacBook. Put the MacBook and both iMacs on the same home network. Ethernet is best. Sign in to macOS on all three.
2. On the MacBook, unzip the Host ZIP. Drag TwinDesk Host to Applications, open it, select the iMac or **Both iMacs** and press **Start displays**. Allow local network, incoming connections and screen recording when requested. If prompted, quit and reopen Host, then start again.
3. AirDrop the Receiver ZIP to each selected iMac. Unzip, put TwinDesk Receiver in Applications and open it. Use **Left** for 2013 and **Right** for 2017. Enter the same code from Host in both apps. Leave the address empty and press **Connect**. The full screen view opens on the first keyframe.

The Intel receiver requires macOS Catalina 10.15 or later. The Apple Silicon host requires macOS 14 or later. No app runs on the Studio Display. The 2017 iMac scales the received image to fit its 5K panel.

These prototype builds are ad-hoc signed without Apple notarization. If macOS blocks an unidentified developer, review the source or build it yourself if desired. If you trust the app, try opening it once, then use **System Settings → Privacy & Security → Open Anyway**. Older macOS versions have **System Preferences → Security & Privacy → General** or Control-click the app and choose Open. Do not change system-wide security settings.

## Using it

Move windows with the MacBook's keyboard and pointer. The iMac apps show the desktop and can render the pointer locally. Click **Arrange screens** on the MacBook if you want the panels in a different order. The app places the virtual displays outside the existing layout. If the MacBook is beside the Studio Display, the nearest screen on one side may be the laptop. To put the Studio between the two iMacs, arrange the laptop beneath it in Displays.

Press **Esc** on an iMac to leave full screen. TwinDesk keeps its virtual desktop until you press **Stop displays** or quit Host. This avoids moving windows during a short interruption. Stopping releases the selected desktops and invalidates the code. Move important windows back before stopping. No drivers or background services are installed.

## Quick fixes

- **No code** — Check Host under Privacy & Security → Screen & System Audio Recording, reopen it and start again. Exit full-screen apps before starting. If macOS reports unavailable virtual display APIs, record the exact message and macOS version.
- **Cannot connect** — Enter the manual address shown on Host in Receiver. If two addresses appear, try the one on the iMac's network. Allow Local Network access and incoming Host connections. Stay off guest networks and VPNs during the test. The apps use Bonjour and TCP 49821 on the local link. No router port forwarding is needed.
- **Wrong screen** — Press Esc and choose the other side. Each side takes one receiver. To change both assignments disconnect both first.
- **Blank, laggy or frozen picture** — Try Esc, then Connect. Start with Fast Wi-Fi. Try Ethernet if available. If needed stop Host, restart and enter the new code on both iMacs. Protected video may appear black. The older iMac's H.264 decoding speed is unverified.
- **After sleep or a cable change** — Restart the session if the displays did not recover. Stopping Host also brings back windows on a disconnected iMac.

## Scope and checks

Host uses private CoreGraphics virtual display APIs and ScreenCaptureKit with filters for only the selected virtual IDs. It adds the screens one at a time, retries failed registration once with a fresh display identity and can detach mirrors involving a TwinDesk display for the session. It checks active desktop geometry and mirroring. Successful checks expire within 60 ms, with invalidation on display-change notifications. The main physical screens are not selected for capture. It uses VideoToolbox for H.264 encoding and Network.framework TLS with a fresh random pre-shared code. Keep the code private. TwinDesk keeps its pairing code in memory. The GitHub update credential is separate. Using Copy code places it on the system clipboard. Use only on a trusted network. This prototype has not had a security audit.

The included binaries were cross-compiled on Linux with Zig's Clang and macOS SDK 15.2. The archive checks verify Mach-O targets, page digests, Info.plist and resource hashes. Ad-hoc signing provides no verified publisher identity. This 0.4 build has not been exercised on physical Macs. The private display interfaces, permission prompts, live TLS connection and end-to-end performance require real Mac testing.

For a hardware check, verify two additional extended displays in macOS Displays while the Studio remains primary. Move different windows to Left and Right, exercise the pointer and scroll each. Press Esc on one iMac and verify the other stays connected. Reconnect and verify a static image appears. Finally stop Host and verify the prior layout returns.

## Optional source build

On a Mac with a recent Xcode Command Line Tools installation and macOS SDK 15 or later, run `bash build.command` from this source folder. The script creates a new folder with both ad-hoc signed apps. These are local builds. The published builds are in dist/. There are no third-party app dependencies. Use the same build on both iMacs.

From this directory, `bash tests/run.sh` checks desktop registration and readiness, framing, independent flow control, credit accounting, pointer packing, adaptive bitrate, keyframe recovery and the AVC parser under sanitizers. `python3 tests/video.py` needs FFmpeg with libx264 and a C compiler. It checks 1080p and 1440p H.264 streams against decoded frame digests. See tests/bench_avc.c for a parser microbenchmark. It measures CPU time for parsing, not display latency. `python3 tests/check_zips.py /path/to/downloads` checks the two distributed ZIP files when named TwinDesk-Host.zip and TwinDesk-Receiver.zip.


## Publishing a build

Keep both Info.plist versions and the application version labels in sync. Build, verify, then package each .app with the standard Unix zip tool, keeping the original top-level app name and the expected bundle structure. Update the version and SHA-256 hashes in dist/latest.json. Keep each file below 1 MiB for the GitHub Contents API. Publish both ZIPs and the manifest together in one commit on main and link those files from the stable release. This repository is private. Never embed credentials in source, command arguments, logs or releases.

Publish.command is a maintainer helper for the named release version. It checks the signed-in owner and repository privacy and will refuse unrelated changes, conflicting tags and mismatched packages. It is not part of end-user installation.
