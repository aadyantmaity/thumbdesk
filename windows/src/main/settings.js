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
  const save = (changes) => {
    mkdirSync(dirname(path), { recursive: true });
    // In one step, so a crash does not leave half a file.
    writeFileSync(`${path}.new`, JSON.stringify({ ...all(), ...changes }));
    renameSync(`${path}.new`, path);
  };
  return {
    keepAwake: {
      read: () => all().keepAwake === true,
      write: (isOn) => save({ keepAwake: isOn }),
    },
    allowedNetworks: {
      read() {
        const list = all().allowedNetworks;
        return Array.isArray(list) ? list.filter((one) => typeof one === "string") : [];
      },
      write: (list) => save({ allowedNetworks: list }),
    },
  };
}
