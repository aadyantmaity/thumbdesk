# Thumbdesk

A free Mac menu bar app that lets you see and control your Mac from Safari on an iPhone, with nothing to install on the phone.

**Status:** early development. You can see your Mac's screen on an iPhone on the same Wi-Fi use its mouse and keyboard, and switch between its apps. See [PLAN.md](PLAN.md) for what comes next.

## Build

You need macOS 14 or later, Xcode 26 or later, Node.js 22 or later, XcodeGen (`brew install xcodegen`) and a signing certificate. A free Apple Account works.

```sh
scripts/build.sh
open build/DerivedData/Build/Products/Debug/Thumbdesk.app
scripts/test.sh
```

## Safety

- **It comes back by itself.** The page reconnects when you return to it. In Settings on the Mac you can keep the Mac awake while it is plugged in, and open Thumbdesk at login.
- **A new phone needs a code.** Thumbdesk shows 4 digits on the Mac, only while you add a phone. The code works once and changes after 5 minutes. After 10 wrong tries, someone at the Mac has to show a new one.
- **You can remove a phone** in Settings. It is cut off at once.
- **Only private networks.** Thumbdesk listens only on home network and Tailscale addresses. It uses no company server.
- **Known limit:** at home the page loads over plain HTTP. Someone already on the same network could tamper with it or steal the phone's key. Use Thumbdesk only on Wi-Fi you trust, and not on shared, campus or building Wi-Fi. Elsewhere, use the Tailscale address: Tailscale encrypts everything between the two devices. See [Use Thumbdesk away from home](docs/away-from-home.md).

## Credits

The phone controls start from Couchpad by Pablo Grasa and its Mac version by Shivansh Raj. See [THIRD_PARTY.md](THIRD_PARTY.md).

Released under the [MIT License](LICENSE).
