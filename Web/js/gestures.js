const TAP_TIME = 250;
const TAP_GAP = 300;
const TAP_SLIP = 10;
const TAP_DISTANCE = 40;

/** Middle of the fingers, and how far they are from it. */
function summarize(fingers) {
  const points = [...fingers.values()];
  const middle = {
    x: points.reduce((sum, point) => sum + point.x, 0) / points.length,
    y: points.reduce((sum, point) => sum + point.y, 0) / points.length,
  };
  const spread =
    points.reduce((sum, point) => sum + Math.hypot(point.x - middle.x, point.y - middle.y), 0) / points.length;
  return { middle, spread };
}

/** Turns fingers into moves: `onMove({ from, to, factor })`, and `onDoubleTap()`. */
export function watchGestures(target, { onMove, onDoubleTap }) {
  const fingers = new Map();
  let tap = null;
  let lastTap = null;

  const place = (event) => {
    const box = target.getBoundingClientRect();
    return { x: event.clientX - box.left, y: event.clientY - box.top };
  };

  target.addEventListener("pointerdown", (event) => {
    if (event.button > 0) return;
    const point = place(event);
    fingers.set(event.pointerId, point);
    tap = fingers.size === 1 ? { time: event.timeStamp, point } : null;
  });

  target.addEventListener("pointermove", (event) => {
    if (!fingers.has(event.pointerId)) return;
    const point = place(event);
    if (tap) {
      // A finger is never quite still, and a tap must not nudge the picture.
      if (Math.hypot(point.x - tap.point.x, point.y - tap.point.y) < TAP_SLIP) return;
      tap = null;
    }
    const before = summarize(fingers);
    fingers.set(event.pointerId, point);
    const after = summarize(fingers);
    const factor = before.spread > 1 && after.spread > 1 ? after.spread / before.spread : 1;
    onMove({ from: before.middle, to: after.middle, factor });
  });

  target.addEventListener("pointerup", (event) => {
    if (!fingers.delete(event.pointerId)) return;
    const isTap = tap && event.timeStamp - tap.time < TAP_TIME;
    if (!isTap) {
      lastTap = null;
    } else if (
      lastTap &&
      tap.time - lastTap.time < TAP_GAP &&
      Math.hypot(tap.point.x - lastTap.point.x, tap.point.y - lastTap.point.y) < TAP_DISTANCE
    ) {
      lastTap = null;
      onDoubleTap();
    } else {
      lastTap = { time: event.timeStamp, point: tap.point };
    }
    tap = null;
  });

  target.addEventListener("pointercancel", (event) => {
    fingers.delete(event.pointerId);
    tap = lastTap = null;
  });
}
