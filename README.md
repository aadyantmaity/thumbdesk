# Thumbdesk

A free Mac menu bar app that lets you see and control your Mac from Safari on an iPhone, with nothing to install on the phone.

**Status:** early development. The app only shows a menu bar icon so far. See [PLAN.md](PLAN.md) for what comes next.

## Build

You need macOS 14 or later, Xcode 26 or later, Node.js 22 or later, XcodeGen (`brew install xcodegen`) and a signing certificate. A free Apple Account works.

```sh
scripts/build.sh
open build/DerivedData/Build/Products/Debug/Thumbdesk.app
scripts/test.sh
```

## Credits

The phone controls start from Couchpad by Pablo Grasa and its Mac version by Shivansh Raj. See [THIRD_PARTY.md](THIRD_PARTY.md).

Released under the [MIT License](LICENSE).
