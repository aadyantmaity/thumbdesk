<img src="Design/icon.svg" width="96" alt="">

# Lapkite

See and control your Mac from your iPhone. Lapkite is a free Mac menu bar app, and the iPhone side runs in Safari, so there is no Lapkite app to install there.

**[Download Lapkite for Mac](https://github.com/aadyantmaity/lapkite/releases/latest)** · [Website](https://aadyantmaity.github.io/lapkite/)

It connects through [Tailscale](https://tailscale.com), a separate app that is free for personal use, at home and anywhere else. On Wi-Fi you trust, it also works without.

Lapkite was called Thumbdesk until version 0.4.4. It is not related to the Thumbdesk app at thumbdesk.com.

<p>
<a href="docs/images/demo-sideways.mp4"><img src="docs/images/demo-sideways.gif" align="middle" width="540" alt="On an iPhone held sideways: opening two pictures on the Mac and placing them side by side."></a>
<a href="docs/images/demo-typing.mp4"><img src="docs/images/demo-typing.gif" align="middle" width="230" alt="On an iPhone held upright: typing Trail mix at the end of a packing list on the Mac."></a>
</p>

## Set up

You need a Mac with macOS 14 or later and an iPhone. So far, Lapkite is only tested on one Mac with Apple silicon and macOS 27.

1. [Download](https://github.com/aadyantmaity/lapkite/releases/latest) the `.dmg` file and open it. Drag Lapkite into Applications, then open it from there. A welcome window takes you through the rest.
2. Allow **Screen Recording**, so your iPhone can show the screen, and **Accessibility**, so it can click and type.
3. Set up Tailscale on your Mac and iPhone. Lapkite shows you how, and the steps are also [here](docs/tailscale.md). Or choose **Use my Wi-Fi instead**, only on Wi-Fi you trust.
4. Scan the QR code with your iPhone and enter the 4-digit code.

Updating from 0.3? You have to add your iPhone once more, because connecting got safer.

## How to use it

Your whole iPhone screen works like a trackpad. That is **Trackpad** mode, and it is on from the start. In **Direct** mode, you tap things right where you see them. To switch, tap ••• on your iPhone, then **Settings**.

| On your iPhone | Trackpad mode | Direct mode |
| --- | --- | --- |
| Slide one finger | Moves the pointer | Moves the zoomed picture |
| Tap | Clicks where the pointer is | Clicks under your finger |
| Double-tap | Double-clicks | Double-clicks |
| Hold | Right-clicks | Right-clicks |
| Double-tap, but keep your finger down the second time, then slide | Drags | Drags |
| Slide two fingers | Scrolls | Scrolls |
| Pinch | Zooms the picture on your iPhone | Zooms the picture on your iPhone |
| Swipe left or right with three fingers | Switches desktops | Switches desktops |
| Swipe up with three fingers | Opens Mission Control | Opens Mission Control |

- **Dragging** has to be one quick move. If you wait after the first tap, it only clicks.
- **To type,** click where the text should go, then tap the keyboard button. ⌘ ⌥ ⌃ ⇧ and the arrow keys are above the keyboard. Hold the iPhone upright.
- **With two or more displays,** you see one at a time. A button between ••• and the keyboard button goes to the next one.
- **The ••• menu** switches apps and displays, and has volume, zoom out, lock, sleep and settings.

You can see this again in Lapkite: click its icon on your Mac, then **How to Use…**. On your iPhone, it is in Settings.

## Windows

A Windows laptop can be the computer too. It uses the same phone page, and connects the same way. It is newer than the Mac app and has only been tried on one Windows 11 laptop.

**Install.** There is no download yet, so build the installer yourself with Node.js 22 or later:

```sh
cd windows
npm install
npm run dist
```

Then run `windows/dist/Lapkite-Setup-….exe` at the laptop. The installer is not signed, so Windows warns about an unknown publisher: choose **More info**, then **Run anyway**. It asks for an administrator, to add a firewall rule that lets in only Tailscale and your local network.

**Connect.** In Lapkite on the laptop, choose **Show Code**, scan the QR code with your iPhone and enter the code. Closing the window keeps Lapkite running by the clock. **Start with Windows** and **Stay awake while plugged in** are in its window.

**What differs from the Mac**

- The page starts in **Direct** mode, and one finger scrolls. Hold and then slide to drag, for example a scroll bar.
- The keys are Win, Alt, Ctrl and Shift. Three fingers up opens Task View.
- Windows ignores the phone over programs that run as administrator, over security prompts and on the lock screen. After **Lock**, sign in at the laptop.
- A sleeping laptop can't be woken.
- There is no volume slider, and the view does not move to where you type.
- The video is encoded by the processor.
- A program running as you on the laptop could read the keys of added phones. Other users can't.
- WebRTC opens short-lived ports on every network adapter while connecting. Only an added phone can use them.

**Test.** `npm test` runs the tests, and `npm run test:installer` also builds the installer and tests the built app.

## Known limits

- **No sound yet.** The Mac plays it, not the iPhone.
- **One iPhone at a time.** A second one takes over.
- **Typing needs the iPhone upright.** Sideways, the keyboard would leave no room for the picture.
- **It can't wake a sleeping Mac.** Closing the lid puts it to sleep. There is a setting to keep a plugged-in Mac awake.
- **After a restart**, someone has to log in at the Mac first.
- **Slow internet** makes the picture smaller and the delay longer.
- **Protected video**, such as some streaming services, can stay black. macOS does that.
- **Very long pastes** can lose their end.
- **Not tested:** Intel Macs, older versions of macOS and a second display.

## Privacy

- **Nothing goes to a Lapkite server.** There is none. There are no accounts, statistics or ads.
- **Your screen goes straight from your Mac to your iPhone**, encrypted. With Tailscale, everything else is encrypted too. Tailscale has its own account and [privacy policy](https://tailscale.com/privacy-policy). If the two devices can't reach each other directly, Tailscale passes on the encrypted data without being able to read it.
- **Your Mac asks GitHub once a day** whether there is a new version. GitHub sees your IP address, like when you open a web page. You can turn this off in Settings.
- **Your Mac keeps** the name of each iPhone you added, when it was added and last used, and its key, in your Keychain. Your settings are kept as well, with a fingerprint of each Wi-Fi network you allowed.
- **What you type, your clipboard and your screen are never saved or logged.** Lapkite's log on your Mac holds only technical numbers, such as speed and delay.

## Safety

An iPhone you add can do what you can do at your Mac, so add only your own.

- **A new iPhone needs a code** that is only shown on the Mac while you add one. It works once and changes after 5 minutes. After 5 wrong tries, a device has to wait 5 minutes. After 10 in total, someone at the Mac has to show a new one.
- **The code and the iPhone's key are never sent.** The iPhone only proves that it has them, and each proof works once.
- **Your Mac tells you** when an iPhone connects, and you can disconnect or remove it there. It stays quiet if the same iPhone comes back within 5 minutes.
- **You can remove an iPhone** in Settings on the Mac too. It is cut off at once.
- **It is not open to the internet.** Lapkite answers only on Tailscale addresses, and on the Wi-Fi networks you allow.
- **Without Tailscale, use it only on Wi-Fi you trust.** The Wi-Fi address is off until you allow it, because the page loads without encryption there (plain HTTP). Someone on that Wi-Fi with the right skills could change the page and get control of your Mac. Don't use it on shared, campus or building Wi-Fi. An iPhone that uses the Wi-Fi address should not open it on other networks either. The Tailscale address does not have this problem, because Tailscale encrypts everything.

Found a security problem? Please [report it privately](https://github.com/aadyantmaity/lapkite/security/advisories/new), not as a public issue.

## Build it yourself

You need Xcode 26 or later, Node.js 22 or later, XcodeGen (`brew install xcodegen`) and a signing certificate. A free Apple Account works.

```sh
scripts/build.sh
open build/DerivedData/Build/Products/Debug/Lapkite.app
scripts/test.sh
```

## Credits

The phone controls and the Mac input code start from [Couchpad](https://github.com/civercras/pc-remote-app) by Pablo Grasa and its [Mac version](https://github.com/Shivansh-Raj/Couchpad-mac) by Shivansh Raj. The live picture uses [WebRTC](https://webrtc.org), built by [stasel](https://github.com/stasel/WebRTC). Their licenses are in [THIRD_PARTY.md](THIRD_PARTY.md).

Lapkite is released under the [MIT License](LICENSE).
