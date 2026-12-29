<img src="Design/icon.svg" width="96" alt="">

# Thumbdesk

See and control your Mac from your iPhone. Thumbdesk is a free Mac menu bar app, and the iPhone side runs in Safari, so there is nothing to install there.

**[Download Thumbdesk for Mac](https://github.com/aadyantmaity/thumbdesk/releases/latest)**

It works at home and, with [Tailscale](https://tailscale.com), anywhere else.

<a href="docs/images/demo.mp4"><img src="docs/images/demo.gif" width="300" alt="On an iPhone: opening an essay on the Mac, fixing a misspelled word with the iPhone keyboard, and going back to the whole screen."></a>

## Set up

You need a Mac with macOS 14 or later and an iPhone. So far, Thumbdesk is only tested on one Mac with Apple silicon and macOS 27.

1. [Download](https://github.com/aadyantmaity/thumbdesk/releases/latest) the `.dmg` file and open it. Drag Thumbdesk into Applications, then open it from there. A welcome window takes you through the rest.
2. Allow **Screen Recording**, so your iPhone can show the screen, and **Accessibility**, so it can click and type.
3. Scan the QR code with your iPhone and enter the 4-digit code.

To use it away from home, click the Thumbdesk icon in the menu bar and choose **Use Away from Home…** The steps are also [here](docs/away-from-home.md).

## Controls

| On your iPhone | On your Mac |
| --- | --- |
| Move one finger | Moves the pointer |
| Tap | Clicks. Tap twice for a double-click |
| Hold | Right-clicks |
| Tap, then hold and move | Drags |
| Move two fingers | Scrolls |
| Pinch | Zooms the picture on your iPhone |
| Keyboard button | Types, with ⌘ ⌥ ⌃ ⇧ and arrow keys |
| ••• | Switches apps, volume, displays, sleep and settings |

In Settings on the iPhone, **Direct** mode clicks where you tap instead of moving a pointer.

## Known limits

- **No sound yet.** The Mac plays it, not the iPhone.
- **One iPhone at a time.** A second one takes over.
- **It can't wake a sleeping Mac.** Closing the lid puts it to sleep. There is a setting to keep a plugged-in Mac awake.
- **After a restart**, someone has to log in at the Mac first.
- **Slow internet** makes the picture smaller and the delay longer.
- **Protected video**, such as some streaming services, can stay black. macOS does that.
- **Very long pastes** can lose their end.
- **Not tested:** Intel Macs, older versions of macOS and a second display.

## Privacy

- **Nothing goes to a Thumbdesk server.** There is none. There are no accounts, statistics or ads.
- **Your screen goes straight from your Mac to your iPhone**, encrypted. Away from home it goes through Tailscale, which has its own account and [privacy policy](https://tailscale.com/privacy-policy). If the two devices can't reach each other directly, Tailscale passes on the encrypted data without being able to read it.
- **Your Mac keeps** the name of each iPhone you added, when it was added and last used, and a fingerprint of its key, in your Keychain. Your settings are kept as well.
- **What you type, your clipboard and your screen are never saved or logged.** Thumbdesk's log on your Mac holds only technical numbers, such as speed and delay.

## Safety

An iPhone you add can do what you can do at your Mac, so add only your own.

- **A new iPhone needs a code** that is only shown on the Mac while you add one. It works once and changes after 5 minutes. After 5 wrong tries, a device has to wait 5 minutes. After 10 in total, someone at the Mac has to show a new one.
- **You can remove an iPhone** in Settings on the Mac. It is cut off at once.
- **It is not open to the internet.** Thumbdesk answers only on home network and Tailscale addresses.
- **Use it only on Wi-Fi you trust.** At home the page loads without encryption (plain HTTP). Someone on the same Wi-Fi could change it or steal the iPhone's key. Don't use the Wi-Fi address on shared, campus or building Wi-Fi. The Tailscale address does not have this problem, because Tailscale encrypts everything.

Found a security problem? Please [report it privately](https://github.com/aadyantmaity/thumbdesk/security/advisories/new), not as a public issue.

## Build it yourself

You need Xcode 26 or later, Node.js 22 or later, XcodeGen (`brew install xcodegen`) and a signing certificate. A free Apple Account works.

```sh
scripts/build.sh
open build/DerivedData/Build/Products/Debug/Thumbdesk.app
scripts/test.sh
```

[PLAN.md](PLAN.md) lists what comes next, and [NOTES.md](NOTES.md) explains decisions and measurements.

## Credits

The phone controls and the Mac input code start from [Couchpad](https://github.com/civercras/pc-remote-app) by Pablo Grasa and its [Mac version](https://github.com/Shivansh-Raj/Couchpad-mac) by Shivansh Raj. The live picture uses [WebRTC](https://webrtc.org), built by [stasel](https://github.com/stasel/WebRTC). Their licenses are in [THIRD_PARTY.md](THIRD_PARTY.md).

Thumbdesk is released under the [MIT License](LICENSE).
