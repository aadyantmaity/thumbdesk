// The phone page from `Web/`, read once at launch. Only these files can ever be served.
import { createHash } from "node:crypto";
import { readdirSync, readFileSync } from "node:fs";
import { extname, join } from "node:path";

const TYPES = {
  ".html": "text/html; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".png": "image/png",
};

/** A map from path to `{ type, body }`. The same files as `WebPage.swift` serves. */
export function readWebPage(directory) {
  const files = new Map();
  const add = (path) => {
    const type = TYPES[extname(path)];
    if (type) files.set(`/${path}`, { type, body: readFileSync(join(directory, path)) });
  };
  add("index.html");
  // The page is shared with the Mac. This tells it which of the two it came from.
  const index = files.get("/index.html");
  index.body = Buffer.from(index.body.toString("utf8").replace('<html lang="en">', '<html lang="en" data-host="windows">'));
  add("icon.png");
  for (const folder of ["css", "js"]) {
    for (const name of readdirSync(join(directory, folder))) add(`${folder}/${name}`);
  }
  files.set("/", files.get("/index.html"));
  return files;
}

/** Changes with any file, so an open page can tell that it is out of date. */
export function pageId(files) {
  const hash = createHash("sha256");
  for (const [path, file] of [...files].sort(([a], [b]) => (a < b ? -1 : 1))) {
    hash.update(`${path} ${file.body.length} `);
    hash.update(file.body);
  }
  return hash.digest("hex").slice(0, 16);
}
