// Windows' own encryption for this user (DPAPI). Electron's `safeStorage` is not used, because it
// writes its key to disk some seconds later: an app that is killed before that loses what it saved.
import koffi from "koffi";

const Blob = koffi.struct("DATA_BLOB", { cbData: "uint32", pbData: "void *" });
const crypt32 = koffi.load("crypt32.dll");
const LocalFree = koffi.load("kernel32.dll").func("void * __stdcall LocalFree(void *memory)");
const call = (name) =>
  crypt32.func(
    `bool __stdcall ${name}(DATA_BLOB *input, void *text, void *entropy, void *reserved, void *prompt, ` +
      "uint32 flags, _Out_ DATA_BLOB *output)",
  );
const CryptProtectData = call("CryptProtectData");
const CryptUnprotectData = call("CryptUnprotectData");
/** Windows must never open a window of its own for this. */
const NO_WINDOW = 1;

function run(work, data) {
  const out = {};
  if (!work({ cbData: data.length, pbData: data }, null, null, null, null, NO_WINDOW, out)) {
    throw new Error("Windows could not encrypt or decrypt");
  }
  try {
    return Buffer.from(koffi.decode(out.pbData, "uint8", out.cbData));
  } finally {
    LocalFree(out.pbData);
  }
}

export const protect = (text) => run(CryptProtectData, Buffer.from(text, "utf8"));
export const unprotect = (data) => run(CryptUnprotectData, data).toString("utf8");
