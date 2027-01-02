# Thumbdesk for Windows: plan

An Electron app in `windows/` that does what the Mac app does: serve the phone page, pair an iPhone,
stream the screen and take its touches and typing. The iPhone side stays `Web/`, with the same protocol.

## Before we start

Checked on this laptop:

- **Tailscale is installed and connected.** This laptop is `100.108.185.13`, and the iPhone is on the
  same account. Its adapter has the `fd7a:115c:a1e0:` address that the detection rule looks for.
- **There is a VirtualBox network** (`192.168.56.1`). It must never count as your Wi-Fi.
- **Windows treats your Wi-Fi as "Public"**, so the firewall will ask the first time. It is part of step 1.
- Node 26 is installed. The 89 web tests pass. The Mac's Swift tests cannot run on Windows.

## How it fits together

```
iPhone (Safari, Web/)
   |  HTTP: page, /api/hello, /api/pair, /api/offer
   |  WebRTC: screen (video) and "control" messages
Main process (Node)          web server, security, mouse and keyboard, tray
   |  private Electron messages
Hidden window (Chromium)     screen capture and WebRTC
```

```
windows/
  package.json
  src/main/     app, server, security, networks, input, tray
  src/peer/     hidden window: capture and WebRTC
  src/ui/       the laptop's own window: code, QR, settings
  test/         node:test, like Web/test
```

The security and server code is plain Node with no Electron in it, so tests can run it directly.

## Security, matched to the Mac

| Mac | Windows |
| --- | --- |
| Listens only on chosen addresses | The same: one server per address, never `0.0.0.0` |
| Tailscale = address in 100.64.0.0/10 on an adapter that also has `fd7a:115c:a1e0:` | The same rule |
| Wi-Fi off until allowed, remembered by the router's hardware address | The same. Only real adapters with a router count, so VirtualBox and VPNs never do |
| Host must match exactly. API needs POST, the right Origin and JSON | The same, and the same page security headers |
| Strict requests: 16 KB head, 64 KB body, 10 s, 16 per device, 64 in total | The same. Also refuses repeated Host, Origin or length headers |
| 4-digit code, 5 minutes, 10 wrong tries in total | The same |
| 5 wrong tries per device, then 5 minutes wait | The same |
| Signed one-time challenges (30 s), X25519 and HMAC proofs | The same, with Node's `crypto` |
| Phone keys in the Keychain | A file encrypted by Windows (DPAPI, through `koffi`) |
| Messages over 1024 bytes or not exactly right are refused, 300 a second | The same, ported test by test |

Two differences you should know about:

1. **WebRTC ports.** The web server listens only where you allow. But WebRTC, inside Chromium, opens
   short-lived UDP ports on every adapter while connecting, and Electron cannot limit that. Only a
   paired phone can use them, because the connection details are signed. I will also give the phone
   only the address it came in on, and limit the installer's firewall rule to Tailscale and the
   local network. The Mac code sets no adapter limit either.
2. **Phone keys.** Windows encryption protects them from other users, but not from another program
   running as you. The Keychain is stricter.

## Libraries

All free and MIT licensed. Versions are the newest on npm today and will be locked.

| Library | For | Notes |
| --- | --- | --- |
| `electron` 45 | The app | |
| `koffi` 3 | Calls Windows' own mouse, keyboard and window functions | Updated today. Ready-built, no compiler needed |
| `uqr` | QR code (step 2) | Small, no dependencies. Still version 0.x |
| `electron-builder` 26 | Installer (step 7) | |

Not chosen: `nut.js`, whose official packages moved to a paid registry, and `robotjs`, which gives
less control over typing and several screens than calling Windows directly. No web server or crypto
library is needed, because Node has both.

## Steps

Each step ends with tests, a checklist for you, and a stop. The work happens directly on `main`.
After you say it works, I commit there and push to `origin main`.

### 1. Serve the page

**Build:** the Electron app, the web server, finding Tailscale and Wi-Fi addresses, and a small window
that shows the address and has a "Use my Wi-Fi" switch with the Mac's warning.

**Tests:** which addresses are used (including VirtualBox), Host check, only page files served, size
and connection limits.

**You check:** the page opens on the iPhone over Tailscale. With Wi-Fi off in the app, the Wi-Fi
address does not open. With it on, it does. The page will ask for a code, which comes in step 2.

### 2. Pairing

**Build:** `Handshake`, the pairing code, failure limits and the phone list, ported from Swift. Code
and QR in the laptop window, and "Remove phone".

**Tests:** `Web/js/proof.js` pairs with the Windows host for real. Also the Mac's cases: copied,
changed, old and made-up requests, weak keys, too many guesses.

**You check:** a wrong code is refused, the right one adds the iPhone, and it is still known after a
restart. The page will then say the picture could not start. That is expected until step 3.

### 3. Screen over WebRTC

**Build:** capture of the whole screen (up to 1920 wide, with the pointer), H.264 where the laptop
can, the control channel, status messages, goodbye reasons, one phone at a time, and the picture
settings for weak connections (`PictureChoice`).

**Tests:** message validation, `PictureChoice`, and a real connection between two hidden windows.

**You check:** the screen appears, moves smoothly, stays correct after leaving Safari and coming back,
and works over mobile data.

**Main risk:** Chromium may hide addresses or skip the Tailscale adapter when connecting. There are
known settings for this, and I test it first.

### 4. Mouse

**Build:** move, click, double-click, right-click, drag and scroll, with `MouseController`'s safety
rules: the button is released after 3 s of silence or when the phone leaves.

**Tests:** the logic against a pretend Windows, including display scaling and drag release.

**You check:** each gesture in Trackpad and Direct mode, and that scrolling goes the right way.

### 5. Typing

**Build:** text in any language and emoji, Enter, Tab, Delete, arrows and held modifiers. Until step 6
the buttons still look like Mac keys: ⌘ is the Windows key, ⌥ is Alt, ⌃ is Ctrl.

**Tests:** the key order, modifiers never left down, long text, control characters refused.

**You check:** type in Notepad and a browser, with autocorrect and emoji. Try Ctrl+C and Ctrl+V.

### 6. Windows wording and keys

**Build:**

- The host marks the page as Windows, and the page then says "laptop" and shows Win, Alt, Ctrl, Shift.
- Three fingers sideways switches desktops (Win+Ctrl+arrow), and up opens Task View.
- Menu: open apps, switching displays, Lock and Sleep.

**This needs small changes in `Web/`**, which I ask you to approve. They only take effect when the
host says it is Windows, so the Mac looks and behaves as before. The protocol does not change.

**Tests:** all web tests, plus new ones for both Mac and Windows wording.

**You check:** wording, the new keys, gestures, app switching, lock and sleep.

### 7. Tray, settings, installer

**Build:** tray icon, settings (Wi-Fi, phones, start with Windows, keep awake while plugged in), a
notice when a phone connects, a Disconnect button, and an installer. Adds a Windows section to
`README.md` and the new licenses to `THIRD_PARTY.md`.

**Tests:** settings are saved and loaded, and the installer builds and contains the licenses.

**You check:** install, restart, connect, uninstall.

The installer will not be signed, because certificates cost money. Windows will warn "unknown
publisher" when you run it.

## What Windows will not do

- **Admin windows and security prompts** (UAC) ignore the phone's clicks and keys. Running Thumbdesk
  as administrator would change that for admin windows, but I advise against it.
- **The lock screen** cannot be seen or unlocked. After Lock, you sign in at the laptop.
- **Video is encoded on the processor** (H.264 by OpenH264). Step 3 could not get Chromium to use the
  graphics chip.
- **A sleeping laptop** cannot be woken.
- **Installing needs an administrator** at the laptop, for the firewall rule.
- **Left out for now:** sound, the volume slider, the delay test (hidden on Windows), zooming in to
  where you type, and re-capturing the zoomed part for extra sharpness. Pinch zoom works, but small
  text on a high-resolution screen may look a bit soft. Any of these can be added after step 7.

## To approve

1. The plan and the step order.
2. `koffi` for mouse and keyboard.
3. Small changes to `Web/` in step 6.
4. The WebRTC ports difference.
