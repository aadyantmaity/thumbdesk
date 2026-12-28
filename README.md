# Thumbdesk

A free Mac menu bar app that lets you see and control your Mac from Safari on an iPhone, with nothing to install on the phone.

**Status:** early development. You can see your Mac's screen on an iPhone on the same Wi-Fi, but not control it yet. See [PLAN.md](PLAN.md) for what comes next.

## Build

You need macOS 14 or later, Xcode 26 or later, Node.js 22 or later, XcodeGen (`brew install xcodegen`) and a signing certificate. A free Apple Account works.

```sh
scripts/build.sh
open build/DerivedData/Build/Products/Debug/Thumbdesk.app
scripts/test.sh
```

## Safety

The QR code contains a key that is new each time Thumbdesk starts. Anyone who has it and is on your network can see your screen until you quit the app. The page loads over plain HTTP, so use Thumbdesk only on Wi-Fi you trust.

## Credits

The phone controls start from Couchpad by Pablo Grasa and its Mac version by Shivansh Raj. See [THIRD_PARTY.md](THIRD_PARTY.md).

Released under the [MIT License](LICENSE).
