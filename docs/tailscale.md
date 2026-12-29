# Set up Tailscale

Tailscale links your iPhone and Mac privately, at home and away, and encrypts everything between them. Nothing is opened to the internet.

## Set up once

Thumbdesk shows these steps too: click its icon, then **Set Up Tailscale…**

1. Install Tailscale on your Mac (tailscale.com/download) and on your iPhone (App Store).
2. Sign in with the same account on both, and allow the VPN.
3. On your Mac, click the Thumbdesk icon, then **Connect iPhone…**
4. Scan the QR code with your iPhone, or open the address in Safari, and enter the code.
5. Bookmark the page. The address stays the same on every network, also at home.

## Before you leave home

- Leave the Mac on, with Thumbdesk open. Plug it in and turn on **Keep Mac awake while plugged in** in Thumbdesk's Settings. Leave the lid open.
- Check that Tailscale is on, on both devices.

## If it does not connect

- **Tailscale is off on the iPhone.** An iPhone uses one VPN at a time, so another VPN turns Tailscale off.
- **The Mac is asleep.** The iPhone cannot wake it.
- **Thumbdesk says that Tailscale is off, but it is on.** Thumbdesk recognizes Tailscale by its IPv6 address, so IPv6 must not be turned off in your Tailscale network.
- **It asks for a code.** A private tab forgets it. The Wi-Fi address also needs its own code once.

Do not turn on Tailscale Funnel for Thumbdesk. It would open the page to the whole internet.
