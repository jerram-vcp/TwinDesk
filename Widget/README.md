# TwinDesk Controls

The optional [WidgetKit widget](https://developer.apple.com/documentation/widgetkit/creating-a-widget-extension) and [Control Centre control](https://developer.apple.com/documentation/widgetkit/creating-controls-to-perform-actions-across-the-system) share one Connect action. It opens the list of iMacs in TwinDesk Host on this MacBook. It carries no machine name, code or secret. Screen capture starts only after the user pairs and confirms the display.

## Using the controls

Place TwinDesk Controls and TwinDesk Host 0.6.0 or later in Applications. Open TwinDesk Controls once. This opens the Connect menu and lets macOS discover the extension.

- On macOS 14 or later, choose **Edit Widgets** from the desktop and search for **TwinDesk**.
- On macOS 26 or later, open **Control Centre → Edit Controls** and look for **TwinDesk**.

The launcher checks the Host bundle identifier, the declared connection URL scheme and the numeric version. It checks the neighbouring folder and both Applications folders and chooses the newest eligible copy. This lets an earlier Host stay in place during an upgrade.

## Building

Use an Apple Silicon Mac and Xcode 26 or later. To build the helper for local use with a single existing Apple Development identity, run the following from the TwinDesk checkout.

```sh
TWIN_DESK_CONTROLS_IDENTITY=development ./Widget/build-controls.sh
```

With multiple identities, specify the intended signing identity in the same environment variable. Keychain may request permission for the extension and its container separately. For local use without an identity, run `./Widget/build-controls.sh`. The extension uses the macOS extension entry point so WidgetKit can load it and generate the preview.

The script builds the extension and launcher, extracts App Intents metadata, verifies both signatures, checks the connection URL and exercises version selection against test bundles. It writes `Widget/Build/TwinDesk Controls.app`. The two main application ZIPs remain independent of this optional helper.

The extension runs in the App Sandbox without network access, app groups or access to credentials. The [launcher](https://developer.apple.com/forums/thread/776568) uses the installed app's exact path and the fixed URL `twindesk-host://connect`. Both components work offline.

Before distributing the helper, follow Apple’s [macOS signing guidance](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac/) and check gallery and launch behaviour on the destination machine.
