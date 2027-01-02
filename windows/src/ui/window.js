const find = (selector) => document.querySelector(selector);
const problem = find("#problem");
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
  showPairing(state.pairing);
  showPhones(state.phones);
  find("#at-login").disabled = !state.canStartAtLogin;
  find("#at-login").checked = state.startsAtLogin;
  find("#at-login-note").hidden = state.canStartAtLogin;
  find("#keep-awake").checked = state.keepAwake;
  find("#watching").hidden = !state.watching;
  find("#watching-text").textContent = state.watching ? `${state.watching} is watching your screen.` : "";
  problem.textContent = state.problem ?? "";
  problem.hidden = !state.problem;
}

const PAIRING = {
  closed: "Phones you already added connect without a code.",
  showing: "Scan this with your iPhone’s camera, or open the address in Safari.",
  added: "was added.",
  blocked: "Too many wrong codes. If that was not you, someone else on your network may be trying to connect.",
};

function showPairing({ stage, name, code, address, qr }) {
  const isShowing = stage === "showing";
  find("#pairing-text").textContent =
    isShowing && !address ? "Turn on Tailscale, or allow your Wi-Fi below." : [name, PAIRING[stage]].filter(Boolean).join(" ");
  find("#invitation").hidden = !(isShowing && address);
  find("#code").textContent = code ?? "";
  find("#pairing-address").textContent = address ?? "";
  if (qr) find("#qr").src = qr;
  find("#connect").hidden = isShowing;
  find("#connect").textContent = stage === "closed" ? "Show Code" : "Show New Code";
  find("#cancel").hidden = !isShowing;
}

const date = (time) => new Date(time).toLocaleString([], { dateStyle: "medium", timeStyle: "short" });

function showPhones(phones) {
  const items = phones.map(({ id, name, added, lastUsed }) => {
    const item = document.createElement("li");
    const text = document.createElement("span");
    const details = document.createElement("small");
    details.textContent = `Added ${date(added)}. Last used ${date(lastUsed)}.`;
    // The name comes from the phone, so it is only ever shown as text.
    text.append(name, details);
    const remove = document.createElement("button");
    remove.type = "button";
    remove.textContent = "Remove";
    remove.onclick = () => window.thumbdesk.removePhone(id);
    item.append(text, remove);
    return item;
  });
  if (!items.length) items.push(Object.assign(document.createElement("li"), { textContent: "None yet." }));
  find("#phones").replaceChildren(...items);
}

wifi.addEventListener("change", () => window.thumbdesk.allowWifi(wifi.checked));
find("#at-login").addEventListener("change", () => window.thumbdesk.startAtLogin(find("#at-login").checked));
find("#keep-awake").addEventListener("change", () => window.thumbdesk.keepAwake(find("#keep-awake").checked));
find("#connect").addEventListener("click", () => window.thumbdesk.startPairing());
find("#disconnect").addEventListener("click", () => window.thumbdesk.disconnect());
find("#cancel").addEventListener("click", () => window.thumbdesk.stopPairing());
window.thumbdesk.onState(show);
show(await window.thumbdesk.state());
