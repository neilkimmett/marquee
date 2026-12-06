# Ruddarr

Ruddarr is a beautifully designed, open source, companion app for Radarr and Sonarr instances written in SwiftUI.

- [App Store](https://apps.apple.com/app/ruddarr/id6476240130)
- [Join the Discord](https://discord.gg/UksvtDQUBA)

## Marquee (Apple TV, iPhone and iPad)

This fork adds **Marquee**, an Apple TV and iPhone app for the person in the house who just wants to watch something. It reuses Ruddarr's models and networking, and hides everything technical:

- **Home** is the one screen: a search box for movies and TV shows together, what's downloading and coming soon in plain language, and popular titles to ask for. One press on "Get it" asks Radarr or Sonarr for it.
- **Setup** is the only technical screen: server address, API key, and the quality and folder to use for requests. It also links Plex with a plex.tv/link code, so "Watch in Plex" opens the movie or show itself.
- When something goes wrong, the friendly message comes with a small grey technical line (the Radarr/Sonarr status message or HTTP error) for whoever looks after the server.

- **Marquee Hub** sets everything up with no typing. It's a small server (`hub/`) on the Mac that runs Radarr, Sonarr and Plex: it reads their API keys and the Plex account from the Mac, and announces itself on the home network with Bonjour. Marquee on an Apple TV or iPhone finds it, asks to be set up, and waits; approve the device on the hub's page and it sets itself up, then picks up later changes each time it opens. The hub's page is also where you pick the quality and folder for requests and shows whether phones can get Tailscale keys. Pantry runs it on the mini (`pantry.toml`, deploy with `git push pantry marquee-tvos:main`); the page is at https://mini.taildd333.ts.net:8796, tailnet only.
- **Away from home** (iPhone and iPad only): Marquee embeds Tailscale ([TailscaleKit](https://github.com/tailscale/libtailscale/tree/main/swift)), so the phone reaches Radarr, Sonarr and Plex over your tailnet without the Tailscale app. As with Lunchbox, each phone gets a single-use, preauthorized key tagged `tag:marquee-app`. The hub asks Pantry's tailnet service on the Mac for it (the `[tailnet]` section in `pantry.toml`; Pantry holds the Tailscale OAuth client, and `pantry tailnet` shows its state), and removing a phone on the hub removes its node. The tailnet policy should let the tag reach only the mini's Radarr, Sonarr and Plex ports. Marquee keeps its identity and rejoins by itself; there are no Tailscale settings in the app. Only Marquee's own requests go through it.

Building:

- The in-app Tailscale node is TailnetKit, a Swift package in the Pantry repo, which must sit beside this one (`../pantry/ios/TailnetKit`). Run `sh ../pantry/ios/TailnetKit/scripts/build-tailscalekit.sh` once (needs Go, `brew install go`). It builds `TailscaleKit.xcframework` there, which is ~90 MB and so not committed. Xcode needs it to open the project at all, so the tvOS build needs it too, though Apple TV doesn't use Tailscale.
- Build the `Marquee` scheme for an Apple TV or an iPhone. Pass the `-demo` launch argument to run on the bundled preview data without a server.
- `scripts/marquee-testflight.sh [tvos|ios|all]` archives and uploads to TestFlight.
- Marquee leaves Sentry out: the shared Ruddarr files skip `import Sentry` under the target's `MARQUEE` compilation condition.

Marquee's code lives in `Marquee/`. The Ruddarr files it shares are listed in `scripts/marquee/shared-files.txt`. After merging upstream, regenerate the Marquee target with `python3 scripts/marquee/generate-project.py . scripts/marquee/shared-files.txt`: it starts from upstream's project file and adds Marquee, so Ruddarr's own targets stay exactly as upstream has them. `scripts/marquee/generate-icons.swift` draws the icons.

## Features

- Manage movies and TV series
- Browse upcoming releases in the calendar
- Receive fine-grained notifications
- View activity queue tasks and history events
- Switch between multiple instances
- Customize the app color scheme and appearance
- Synchronize settings/instances between devices (iCloud)
- Automate actions using Siri Shortcuts
- Connect to reverse proxies using custom HTTP headers
- Use Spotlight search to quickly jump to media
- Fully localized, ready to be translated

## Screenshots
<p>
  <a href="https://github.com/user-attachments/assets/9b8e1509-88e4-49f8-a22d-c30b0dc8f2db"><img src="https://github.com/user-attachments/assets/9b8e1509-88e4-49f8-a22d-c30b0dc8f2db" alt="Movies library" width="24%"></a>
  <a href="https://github.com/user-attachments/assets/ad590837-15bf-4f17-b35d-33b33959eb53"><img src="https://github.com/user-attachments/assets/ad590837-15bf-4f17-b35d-33b33959eb53" alt="Series details" width="24%"></a>
  <a href="https://github.com/user-attachments/assets/b6c5c15f-e508-48fc-80f0-2429307f3419"><img src="https://github.com/user-attachments/assets/b6c5c15f-e508-48fc-80f0-2429307f3419" alt="Calendar" width="24%"></a>
  <a href="https://github.com/user-attachments/assets/576de4dc-0e6f-4816-8d65-b62142fe8b80"><img src="https://github.com/user-attachments/assets/576de4dc-0e6f-4816-8d65-b62142fe8b80" alt="Discover movies" width="24%"></a>
</p>

## Localization

Help [translate Ruddarr](https://crowdin.com/project/ruddarr) into any language. Check the `#translators` channel [on Discord](https://discord.gg/UksvtDQUBA). Unfortunately, [some messages](https://github.com/ruddarr/app/issues/433) cannot be translated by Ruddarr.

## Notifications

The code of the notification service is and also [open source](https://github.com/ruddarr/apns-worker).

## URL Schemes

Ruddarr supports the `ruddarr://` URL Scheme to open specific tabs, items or perform actions. All supported schemes are listed in the [`QuickActions.swift`](https://github.com/ruddarr/app/blob/develop/Ruddarr/Dependencies/QuickActions.swift)

## Development

To build the app locally Xcode must be signed into an Apple Account:

```
Xcode → Settings → Accounts
```

Next, select the Apple Account's team for the `Ruddarr` and `NotificationService` targets:

```
Ruddarr → Signing & Capabilities → Targets → {target} -> Signing -> Team
```

Now choose between **a)** creating a provisioning profile on your account for the `iCloud`, `App Groups` and `Push Notification` capabilities and skipping the next steps, or **b)** continuing on and removing the capabilities from both targets (the `NotificationService` target only has `App Groups`):

```
Ruddarr → Signing & Capabilities → Targets → Ruddarr
Ruddarr → Signing & Capabilities → Targets → NotificationService
```

Then uncomment the CloudKit mock in `Ruddarr::init()`:

```swift
dependencies.cloudkit = .mock
```

> [!NOTE]
> Instances and other settings are stored in the `group.com.ruddarr` App Group so app extensions can read them. When using your own bundle identifier, update `Ruddarr.group` in `Ruddarr.swift` and the `App Groups` entry in both the `Ruddarr` and `NotificationService` entitlements to match.

That's it. Select a run destination and build it. 

### Sentry Symbols

Create a `.sentryclirc` file:

```yml
[auth]
token=sntrys_eyJp...
```

### Reset Xcode

```bash
sudo xcode-select -s /Applications/Xcode.app
xcrun simctl --set previews delete all
```
