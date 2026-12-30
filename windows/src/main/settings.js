// What the laptop remembers between starts. Nothing secret.
import { mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";

export function settingsStore(path) {
  const all = () => {
    try {
      return JSON.parse(readFileSync(path, "utf8")) ?? {};
    } catch {
      return {};
    }
  };
  return {
    allowedNetworks: {
      read() {
        const list = all().allowedNetworks;
        return Array.isArray(list) ? list.filter((one) => typeof one === "string") : [];
      },
      write(list) {
        mkdirSync(dirname(path), { recursive: true });
        // In one step, so a crash does not leave half a file.
        writeFileSync(`${path}.new`, JSON.stringify({ ...all(), allowedNetworks: list }));
        renameSync(`${path}.new`, path);
      },
    },
  };
}
