// Keeps the phone list in a file that Windows encrypts for this user. Another program running as the
// same user could still read it.
import { mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import { protect, unprotect } from "./windows-crypt.js";

export function phoneStore(path) {
  return {
    load() {
      let data;
      try {
        data = readFileSync(path);
      } catch (error) {
        if (error.code === "ENOENT") return null;
        throw error;
      }
      return unprotect(data);
    },
    save(text) {
      mkdirSync(dirname(path), { recursive: true });
      // In one step, so a crash does not leave half a file.
      writeFileSync(`${path}.new`, protect(text), { flush: true });
      renameSync(`${path}.new`, path);
    },
  };
}
