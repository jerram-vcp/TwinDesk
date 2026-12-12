# TwinDesk 0.6.1

Use one or two Intel iMacs as extended screens for an Apple Silicon MacBook. The Studio Display stays connected as usual. TwinDesk lives in the Mac menu bar under the two overlapping screens.

## Install

| Mac | App | Requirement |
| --- | --- | --- |
| Each MacBook | [TwinDesk Host](https://github.com/jerram-vcp/TwinDesk/releases/latest/download/TwinDesk-Host.zip) | Apple Silicon, macOS 14 or later |
| Each iMac | [TwinDesk Receiver](https://github.com/jerram-vcp/TwinDesk/releases/latest/download/TwinDesk-Receiver.zip) | Intel, macOS Catalina 10.15 or later |
| MacBook, optional | [TwinDesk Controls](Widget/README.md) | Desktop widget from macOS 14, Control Centre from macOS 26 |

Keep your working copies. Move windows back before stopping an older session. Quit the older apps when ready to switch. Unzip each new app and put it in Applications. Receiver 0.6.1 works with Host 0.6.0 or 0.6.1. The full-screen fix is in Receiver. Update both apps for independent update checks. Six-digit pairing requires 0.6.0 or later on both ends.

Allow local network access on each Mac and incoming connections if asked. Host needs Screen & System Audio Recording permission. Reopen it if macOS asks. Host and Receiver are locally signed prototypes without Apple notarisation.

## Connect from the MacBook

1. Open Receiver on an iMac. It shows six digits. If the panel is closed, choose **Connect → Show This iMac’s Code** on that iMac.
2. On either MacBook, open Host and click the overlapping screens in the menu bar. Choose **Connect** and the iMac’s name.
3. Enter the six digits. The last digit submits the code. Click **Left** or **Right** in the picture of the displays and choose **Connect**. The iMac hides its own menu bar and Dock during full-screen playback. Esc restores them.

For two iMacs, tick **Use two iMacs** when choosing the first screen. Repeat **Connect** for the second iMac and enter its own code. The second gets the free side. The usual arrangement is the 2013 iMac on the left and the 2017 iMac on the right. Either iMac can also work alone.

Press **Esc** on an iMac to free it and show a fresh code. The other MacBook can then take it. A lost connection retries automatically. To bring your windows back to the physical displays and end the whole session, choose **Disconnect** on Host. **Quit** also ends the session.

## Menu bar

- **Connect** lists available TwinDesk machines on the local network. A short suffix distinguishes machines with similar names. Selecting a name limits pairing to that machine.
- **Display Location** shows the left and right screens. During a session, **Arrange Screens** opens macOS Displays for further changes. The gear opens picture and network settings.
- **Disconnect** releases the virtual displays on Host. On the iMac, Esc leaves full screen.
- **Check for Updates** checks this Mac and offers the update preferences.
- **Quit** closes the app.

To start from an iMac instead, choose **Connect → Pair from iMac** on Host. Pick a side or enable both displays and click **Show Code**. In Receiver, choose **Connect** and the MacBook’s name. Enter the code from Host, choose the side and click **Connect**. In this direction, both Receivers use the same Host code. **Enter MacBook Code** also works without selecting a name. If discovery is unavailable, put the Host address in the Receiver gear panel first.

## Updates

From 0.6.1, choose **Check for Updates** on any Mac. Both apps read the public TwinDesk repository directly. Neither needs a GitHub account, token or command line tools. Each check uses a single Git revision for the signed manifest and download. Pairing and streaming stay on the local network.

To move from 0.6.0, use **Check for Updates** on the MacBook if it already has GitHub CLI access. Otherwise, download Host once using the link above. For an older Receiver, connect to the updated Host, press Esc on the iMac and leave Host running while you check for updates on the iMac. You can also download Receiver directly.

If an iMac cannot reach GitHub, it can still get a newer signed Receiver package from a paired MacBook. Updates install on the computer doing the check. Each new copy sits alongside its predecessor.

The default is to check automatically and ask before installing. You can choose to check manually or install and relaunch while idle. The updater verifies the publisher signature, expected application, version, architecture, package contents, SHA-256 digest and local macOS code signature. It never installs during a connection.

## Picture and connection

Use **Fast Wi-Fi** for a 2560 × 1440 desktop streamed at 1920 × 1080, up to 60 frames per second. **Sharp 60** and **Sharp 30** send the full 1440p picture. Disconnect to change the preset. The **Fast pointer** switch on Receiver lets it draw the cursor separately. Turn it off for custom cursor shapes.

Use the same local network. Ethernet can help if the picture stutters. If a Mac is missing, check Local Network access and make sure Receiver is open and free. The apps use Bonjour and local TCP ports 49821 through 49824. Avoid isolated guest networks. If macOS mirrors a screen, choose **Display Location → Arrange Screens** and select **Extended display** for that TwinDesk screen.

Host uses private CoreGraphics virtual display APIs, ScreenCaptureKit and VideoToolbox. It checks for independent desktops before sending frames. Six-digit codes authenticate an EC-JPAKE exchange. TLS uses a separate random session secret. Codes and session credentials are held in memory. Choosing Copy Code puts the digits on the system clipboard. Local Mac names are visible through Bonjour. Use a trusted local network. See [Mbed TLS attribution](Pairing/NOTICE.md).

## Build and verify

Use a current macOS SDK and the Xcode command line tools. Run `bash build.command` for local app builds. The build downloads the pinned Mbed TLS source archive, checks its digest and caches the required components. Build [the optional widget](Widget/README.md) separately.

The publishing Mac can run `bash build.command --package` to sign Receiver, embed its verified archive in Host, then sign the release manifest. Keep the publisher key outside the checkout and retain an encrypted backup. Keep each ZIP under 1 MiB for compatibility with earlier versions.

Run `bash tests/run.sh`, `python3 tests/video.py` with FFmpeg, `bash tests/signature.sh`, `bash tests/run-update.sh`, `bash tests/run-updater.sh`, `python3 tests/check_zips.py dist` and `bash scripts/package.sh --verify`. The pairing, invitation, discovery, cache, crypto and relay checks have individual scripts under tests. For the real local Bonjour and AppKit checks, use `tests/run-pair-bonjour.sh --live-local` and `tests/run-menu.sh --live-local`. These use test services and never start screen capture. On an Intel Mac or a Mac with Rosetta, run `tests/run-presentation.sh --live-local x86_64` to verify full-screen playback geometry, menu hiding, reconnection and restoration. This briefly activates a transparent video view.

With release approval, test the publisher using `python3 tests/publisher.py`, then run `bash Publish.command` from the publishing Mac. It checks the public repository identity, publishes the source and four distribution files together on `main`, and attaches the same files to the versioned release. After publishing, verify the published checkout with `bash tests/run-updater.sh --live`.
