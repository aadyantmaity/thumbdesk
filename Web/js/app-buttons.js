/**
 * The buttons for each app. This is the only place to change them.
 *
 * A button is a label with a shortcut, such as "cmd+shift+n", or with "do:" and a Mac action.
 * The keys are the ones that the Mac knows, see KeyboardController.swift and Desktop.swift.
 */
const COPY = { Copy: "cmd+c", Paste: "cmd+v" };

export const SETS = {
  browser: {
    Back: "cmd+[", Forward: "cmd+]", Reload: "cmd+r", Address: "cmd+l", "New Tab": "cmd+t", "Close Tab": "cmd+w",
    Find: "cmd+f", Rewind: "left", "Play/Pause": "do:play", Skip: "right", "Full Screen": "f",
  },
  video: { Rewind: "left", "Play/Pause": "space", Skip: "right", "Full Screen": "ctrl+cmd+f", Quieter: "do:quieter", Louder: "do:louder" },
  music: { Previous: "do:previous", "Play/Pause": "do:play", Next: "do:next", Quieter: "do:quieter", Louder: "do:louder" },
  finder: {
    Back: "cmd+[", "Folder Up": "cmd+up", Open: "cmd+down", "Quick Look": "space", Find: "cmd+f", ...COPY,
    Rename: "enter", "New Folder": "cmd+shift+n", "New Window": "cmd+n",
  },
  terminal: {
    Stop: "ctrl+c", "Last Command": "up", Run: "enter", Complete: "tab", Clear: "ctrl+l", ...COPY, "New Tab": "cmd+t",
  },
  editor: { Save: "cmd+s", Undo: "cmd+z", Redo: "cmd+shift+z", Find: "cmd+f", ...COPY, "Select All": "cmd+a" },
  messaging: { ...COPY, Emoji: "ctrl+cmd+space", Find: "cmd+f", "New Message": "cmd+n", Undo: "cmd+z" },
  slides: { Previous: "left", Next: "right", Start: "opt+cmd+p", End: "esc" },
  other: { ...COPY, Undo: "cmd+z", "Select All": "cmd+a", Save: "cmd+s", Find: "cmd+f", "Close Window": "cmd+w" },
};

/** Bundle ID → set, or a set with some shortcuts of its own. */
export const APPS = {
  "com.apple.Safari": "browser",
  "com.google.Chrome": "browser",
  "com.microsoft.edgemac": "browser",
  "org.mozilla.firefox": "browser",
  "com.brave.Browser": "browser",
  "company.thebrowser.Browser": "browser",
  "com.operasoftware.Opera": "browser",
  "com.vivaldi.Vivaldi": "browser",

  "com.apple.TV": "video",
  "com.apple.QuickTimePlayerX": "video",
  "com.colliderli.iina": "video",
  "org.videolan.vlc": ["video", { "Full Screen": "cmd+f" }],

  "com.apple.Music": "music",
  "com.apple.podcasts": "music",
  "com.spotify.client": "music",

  "com.apple.finder": "finder",

  "com.apple.Terminal": "terminal",
  "com.googlecode.iterm2": "terminal",
  "com.mitchellh.ghostty": "terminal",
  "dev.warp.Warp-Stable": "terminal",
  "net.kovidgoyal.kitty": "terminal",

  "com.apple.TextEdit": "editor",
  "com.apple.Notes": "editor",
  "com.apple.dt.Xcode": "editor",
  "com.apple.iWork.Pages": "editor",
  "com.microsoft.VSCode": "editor",
  "com.microsoft.Word": "editor",
  "com.netgensoft.textnote": "editor",
  "com.sublimetext.4": "editor",
  "dev.zed.Zed": "editor",
  "md.obsidian": "editor",

  "com.apple.MobileSMS": "messaging",
  "com.apple.mail": "messaging",
  "com.hnc.Discord": "messaging",
  "com.microsoft.teams2": "messaging",
  "com.tinyspeck.slackmacgap": "messaging",
  "net.whatsapp.WhatsApp": "messaging",
  "ru.keepcoder.Telegram": "messaging",

  "com.apple.iWork.Keynote": "slides",
  "com.microsoft.Powerpoint": ["slides", { Start: "cmd+shift+enter" }],
};

/** "cmd+c" → { key: "c", mods: ["cmd"] }, and "do:play" → { action: "play" }. */
export function parse(shortcut) {
  if (shortcut.startsWith("do:")) return { action: shortcut.slice(3) };
  const mods = shortcut.split("+");
  return { key: mods.pop(), mods };
}

/** The buttons for an app, as a list of `{ label, key, mods }` or `{ label, action }`. */
export function buttonsFor(bundleId) {
  // Not a plain lookup: an app could call itself "constructor".
  const entry = Object.hasOwn(APPS, bundleId) ? APPS[bundleId] : "other";
  const [set, changes] = Array.isArray(entry) ? entry : [entry, {}];
  return Object.entries({ ...SETS[set], ...changes }).map(([label, shortcut]) => ({ label, ...parse(shortcut) }));
}
