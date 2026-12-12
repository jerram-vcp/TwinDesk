# TwinDesk 0.5.0

Extend an Apple Silicon Mac onto one or two Intel iMacs. Keep the Studio Display connected to the MacBook. It needs no software.

| Computer | Download from the private repository | Setting |
| --- | --- | --- |
| MacBook Pro M5 Max | [Host](https://github.com/jerram-vcp/TwinDesk/raw/refs/heads/main/dist/TwinDesk-Host.zip) | 2017 only or Both iMacs |
| 27-inch 2017 iMac | [Receiver](https://github.com/jerram-vcp/TwinDesk/raw/refs/heads/main/dist/TwinDesk-Receiver.zip) | Right |
| 27-inch 2013 iMac | [Receiver](https://github.com/jerram-vcp/TwinDesk/raw/refs/heads/main/dist/TwinDesk-Receiver.zip) | Left |

## First installation or upgrade from 0.2 or 0.3

Keep your working copies. When you are ready to switch, move windows back to your main display, stop streaming and quit the old apps. Unzip the Host on your MacBook. Send the Receiver ZIP to the iMac, unzip it there and put each app in Applications. Open each new app. Give the Host screen recording access if macOS asks.

Start with **2017 only** and **Fast Wi-Fi** on Host. On the 2017 iMac, select **Right** and **Fast pointer**. Leave the address blank and enter the new pairing code. The Studio Display stays connected to the MacBook.

If you have version 0.4, use its **Updates…** button to install 0.5.0.

## Updating this Mac

Choose **Updates…** and check the selected Mac. The Host updates the MacBook. Both iMacs use the same Intel Receiver package. Each installation updates only the computer it runs on.

Under **When TwinDesk is idle**, choose an option, then click **Check for Updates** to save it.

- **Check automatically and ask to install** is the default. TwinDesk checks soon after launch and every six hours while open, provided it has GitHub access. Choose **Install & Relaunch** or **Later** when a new version is available.
- **Install and relaunch automatically** downloads and opens a verified update when the app is idle. macOS may still ask you to approve the new copy.
- **Only check when I ask** disables background checks.

TwinDesk waits while streaming or connecting. If the network is down or a session is active, it checks again when idle at five-minute intervals. For a manual check, move your windows back first, then click **Stop displays** on Host or press **Esc** in Receiver. The new app sits alongside the old one, or in your user Applications folder if the current folder is read-only. The old copy stays open until launch succeeds. Update any Dock shortcut to use the new version.

### Private access

The updater can use a signed-in GitHub CLI on this Mac. Otherwise choose **Updates… → GitHub Access…** and enter a fine-grained GitHub token restricted to **jerram-vcp/TwinDesk** with **Contents** set to **Read-only**. Keep it out of chat and email. Select **Save in this Mac’s Keychain** for automatic checks. Use **Forget token** to remove it from this Mac. Revoke the token on GitHub to invalidate it. No GitHub access is needed for streaming. You can also transfer the Receiver ZIP from the MacBook.

### Verification and recovery

The updater reads one GitHub commit per check. It verifies the exact manifest against the embedded TwinDesk publisher key before accepting a newer version. It checks the selected ZIP’s SHA-256 digest, file layout, app identity, macOS requirement, architecture and macOS code signature. If a check fails, keep using the previous app and retry from **Updates…**. The TwinDesk update signature is separate from Apple notarisation.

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

The 0.5.0 Host and Receiver builds use Xcode command line tools on macOS. The archive checks verify Mach-O targets, page digests, Info.plist and resource hashes. The installer tests run in temporary copies on the development Mac. Live display registration, the permission prompts, pairing and performance on the two Intel iMacs need a hardware check.

For a hardware check, verify two additional extended displays in macOS Displays while the Studio remains primary. Move different windows to Left and Right, exercise the pointer and scroll each. Press Esc on one iMac and verify the other stays connected. Reconnect and verify a static image appears. Finally stop Host and verify the prior layout returns.

## Optional source build

On a Mac with a recent Xcode Command Line Tools installation and macOS SDK 15 or later, run `bash build.command` from this source folder. The script creates a new folder with both ad-hoc signed apps. These are local builds. The published builds are in dist/. There are no third-party app dependencies. Use the same build on both iMacs.

From this directory, `bash tests/run.sh` checks desktop registration and readiness, framing, independent flow control, credit accounting, pointer packing, adaptive bitrate, keyframe recovery and the AVC parser under sanitizers. `python3 tests/video.py` needs FFmpeg with libx264 and a C compiler. It checks 1080p and 1440p H.264 streams against decoded frame digests. See tests/bench_avc.c for a parser microbenchmark. It measures CPU time for parsing, not display latency. `python3 tests/check_zips.py /path/to/downloads` checks the two distributed ZIP files when named TwinDesk-Host.zip and TwinDesk-Receiver.zip.


## Publishing a build

1. Update the version and build numbers in both Info.plist files. The window titles read those versions directly.
2. From the current main checkout, run `./build.command --package` on the publishing Mac. It builds both apps and signs the manifest. Each ZIP must stay below 1 MiB for the GitHub Contents API.
3. Run `bash tests/run.sh`, `python3 tests/video.py`, `bash tests/signature.sh`, `bash tests/run-updater.sh`, `bash tests/run-update.sh`, `python3 tests/check_zips.py dist` and `python3 tests/publisher.py`. Use `bash scripts/package.sh --verify` to check the signed files without rebuilding.
4. With release approval, publish the source, both ZIPs, latest.json and latest.sig together on the private main branch. Attach the same four files to the tagged GitHub release. The maintainer helper `Publish.command` checks repository identity and privacy and refuses conflicting tags. If using the helper, fast-forward the local checkout to its published commit.
5. Run `bash tests/run-updater.sh --live` on the published checkout. This uses the app’s GitHub client to check the remote commit and compare all four downloads byte for byte.

The publisher’s P-256 private key lives in the publishing Mac’s Library/Application Support/TwinDesk Publisher folder, outside the checkout. Keep an encrypted backup. Never put it in the repository, a handoff or an app. If it is lost, installed versions cannot authenticate a replacement key without a manual upgrade.
