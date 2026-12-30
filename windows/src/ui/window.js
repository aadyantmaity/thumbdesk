const tailscale = document.querySelector("#tailscale");
const wifi = document.querySelector("#wifi");
const wifiAddress = document.querySelector("#wifi-address");
const wifiState = document.querySelector("#wifi-state");

const WIFI = {
  checking: "Checking your network…",
  none: "Your laptop is not on a private network.",
  unknown: "This network can’t be recognized, so it can’t be allowed.",
  off: "Off on this network.",
  on: "On for this network.",
};

function show(state) {
  tailscale.textContent = state.tailscale ?? "Tailscale is off or not installed.";
  wifiAddress.textContent = state.wifi ?? "";
  wifiAddress.hidden = !state.wifi;
  wifi.disabled = !["off", "on"].includes(state.network);
  wifi.checked = state.network === "on";
  wifiState.textContent = WIFI[state.network];
}

wifi.addEventListener("change", () => window.thumbdesk.allowWifi(wifi.checked));
window.thumbdesk.onState(show);
show(await window.thumbdesk.state());
