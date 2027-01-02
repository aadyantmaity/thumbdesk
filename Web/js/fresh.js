/**
 * Reloads the page when the Mac has another one, after an update of Lapkite. Otherwise a page that
 * stayed open would go on with its old code. The first answer describes the page that was just loaded.
 */
export function reloadWhenChanged(reload) {
  let loaded;
  return (message) => {
    if (message.t !== "page") return false;
    loaded ??= message.id;
    if (message.id === loaded) return false;
    reload();
    return true;
  };
}
