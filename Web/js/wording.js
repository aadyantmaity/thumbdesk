/** The page is written for a Mac. A Windows laptop changes the words and the keys that differ. */

const KEYS = { cmd: ["Win", "Windows"], opt: ["Alt", "Alt"], ctrl: ["Ctrl", "Control"], shift: ["Shift", "Shift"] };

/** Whole sentences that are not true of Windows, and then single words. */
const SENTENCES = new Map([
  // Windows takes no input on its lock screen.
  ["Your Mac is locked. If you can’t unlock it here, unlock it at the Mac.", "Your laptop is locked. Unlock it at the laptop."],
  ["Mission Control", "Task View"],
  ["Mac keys", "Windows keys"],
  ["Swipe sideways to switch desktops", "Swipe sideways to switch desktops, up for Task View"],
]);

export function windowsWords(text) {
  return (
    SENTENCES.get(text) ??
    // A Windows laptop keeps no test results.
    text.replace(" The results are on your Mac.", "").replace(/\bMac\b/g, "laptop")
  );
}

/** What the guide says about one finger and about holding it still, when the screen is touched directly. */
const DIRECT = new Map([
  ["One finger", "Scrolls. Drags the picture when zoomed"],
  ["Hold", "Right-clicks when you lift. Slide instead to drag"],
]);

/** Changes what is already on the page. */
export function useWindowsWords(document) {
  for (const entry of document.querySelectorAll('#guide dl[data-guide="direct"] div')) {
    const [gesture, does] = entry.children;
    does.textContent = DIRECT.get(gesture.textContent) ?? does.textContent;
  }
  // 4 is NodeFilter.SHOW_TEXT.
  const walker = document.createTreeWalker(document.body, 4);
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    const text = node.textContent.trim();
    if (text) node.textContent = node.textContent.replace(text, () => windowsWords(text));
  }
  for (const element of document.querySelectorAll("[aria-label]")) {
    element.setAttribute("aria-label", windowsWords(element.getAttribute("aria-label")));
  }
  for (const button of document.querySelectorAll("#keys [data-mod]")) {
    const [shown, said] = KEYS[button.dataset.mod];
    button.textContent = shown;
    button.setAttribute("aria-label", said);
  }
}
