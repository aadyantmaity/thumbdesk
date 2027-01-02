/**
 * Turns fingers into gestures. It does not know about modes or the Mac.
 *
 * One finger: tap, double-tap, long press, move, or tap and then hold to drag. A long press can also
 * wait, and drag if the finger slides.
 * Two fingers: scroll or zoom, whichever they do first.
 * Three fingers: one swipe left, right or up.
 *
 * The rules start from Couchpad. See THIRD_PARTY.md.
 */
const SLIP = 10;
const LONG_PRESS = 500;
const TAP_GAP = 300;
const TAP_DISTANCE = 40;
const HOLD = 300;
const SCROLL_START = 8;
/** With one finger still, the middle moves at least half as far as the spread, and often as far. */
const STEADY = 0.7;
const ZOOM_START = 16;
/** Fingers never land at once, so the first two can start to scroll before the third is there. */
const THIRD_FINGER = 250;
const SWIPE = 36;
/** A finger that rested before lifting does not throw the page. */
const FLING_REST = 60;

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

const distance = (a, b) => Math.hypot(a.x - b.x, a.y - b.y);

/**
 * Calls `on` with: `touch()`, `tap({ point, count })`, `longPress({ point })`,
 * `move({ from, to, time })`, `moveEnd(speed)` if it is there, `holdStart({ point })`, `holdMove(…)`, `holdEnd()`,
 * `scrollStart({ point })`, `scroll({ x, y, speed })`, `fling({ x, y })` in points per millisecond,
 * `zoom({ from, to, factor })`, and `swipe({ way, point })` with left, right or up. If `waitsAfterLongPress()` is there and
 * true, a long press calls `pressed({ point })`, then drags if the finger slides, and is a `longPress` if it lifts. Returns a function that ends whatever is going on.
 */
export function watchGestures(target, on) {
  const fingers = new Map();
  /** none, tap, pressed, move, hold, two, scroll, zoom, three, or over: wait until all fingers are up. */
  let mode = "none";
  let start;
  let lastTime = 0;
  let lastTap = null;
  /** How many taps came just before this touch. */
  let before = 0;
  let timer;
  let holder;
  let travel;
  let secondAt = 0;
  let speed;

  const place = (event) => {
    const box = target.getBoundingClientRect();
    return { x: event.clientX - box.left, y: event.clientY - box.top };
  };

  /** How fast the fingers go, smoothed over about 50 ms, because single steps are uneven. */
  const track = (step, time) => {
    const keep = Math.exp(-time / 50);
    speed.x = speed.x * keep + (step.x / time) * (1 - keep);
    speed.y = speed.y * keep + (step.y / time) * (1 - keep);
  };

  const beginHold = () => {
    clearTimeout(timer);
    mode = "hold";
    lastTap = null;
    on.holdStart({ point: start });
  };

  const cancel = () => {
    clearTimeout(timer);
    if (mode === "hold") on.holdEnd();
    on.touch();
    fingers.clear();
    mode = "none";
    lastTap = null;
  };

  target.addEventListener("pointerdown", (event) => {
    if (event.button > 0) return;
    const point = place(event);
    // Safari sometimes loses the end of a touch, for example during a system gesture.
    if (event.isPrimary && fingers.size > 0) cancel();
    fingers.set(event.pointerId, point);
    if (mode === "hold") return;
    clearTimeout(timer);
    if (fingers.size > 1) {
      if (["tap", "pressed", "move"].includes(mode)) {
        mode = "two";
        secondAt = event.timeStamp;
        travel = { x: 0, y: 0, spread: 0 };
      } else if (
        fingers.size === 3 &&
        (mode === "two" || (["scroll", "zoom"].includes(mode) && event.timeStamp - secondAt < THIRD_FINGER))
      ) {
        mode = "three";
        travel = { x: 0, y: 0, spread: 0 };
      }
      lastTap = null;
      return;
    }
    on.touch();
    mode = "tap";
    start = point;
    holder = event.pointerId;
    lastTime = event.timeStamp;
    const isNear =
      lastTap && event.timeStamp - lastTap.time < TAP_GAP && distance(point, lastTap.point) < TAP_DISTANCE;
    before = isNear ? lastTap.count : 0;
    // Fingers are not exact. A double-click needs both clicks in one place.
    if (isNear) start = lastTap.point;
    timer = setTimeout(
      () => {
        if (before > 0) return beginHold();
        lastTap = null;
        if (on.waitsAfterLongPress?.()) {
          mode = "pressed";
          return on.pressed({ point: start });
        }
        mode = "over";
        on.longPress({ point: start });
      },
      before > 0 ? HOLD : LONG_PRESS,
    );
  });

  target.addEventListener("pointermove", (event) => {
    const old = fingers.get(event.pointerId);
    if (!old) return;
    const point = place(event);
    if (mode === "pressed") {
      if (distance(point, old) < SLIP) return;
      beginHold();
    }
    if (mode === "tap") {
      if (distance(point, old) < SLIP) return;
      if (before > 0) {
        beginHold();
      } else {
        clearTimeout(timer);
        mode = "move";
        speed = { x: 0, y: 0 };
        lastTap = null;
      }
    }
    const first = summarize(fingers);
    fingers.set(event.pointerId, point);
    const time = Math.max(1, event.timeStamp - lastTime);
    if (mode === "move" || (mode === "hold" && event.pointerId === holder)) {
      if (mode === "move") track({ x: point.x - old.x, y: point.y - old.y }, time);
      lastTime = event.timeStamp;
      on[mode === "move" ? "move" : "holdMove"]({ from: old, to: point, time });
      return;
    }
    if (!["two", "scroll", "zoom", "three"].includes(mode)) return;
    const next = summarize(fingers);
    const step = { x: next.middle.x - first.middle.x, y: next.middle.y - first.middle.y };
    if (mode === "three") {
      travel.x += step.x;
      travel.y += step.y;
      if (Math.hypot(travel.x, travel.y) < SWIPE) return;
      mode = "over";
      const isSideways = Math.abs(travel.x) > Math.abs(travel.y);
      const way = isSideways ? (travel.x < 0 ? "left" : "right") : travel.y < 0 ? "up" : null;
      if (way) on.swipe({ way, point: next.middle });
      return;
    }
    if (mode === "two") {
      travel.x += step.x;
      travel.y += step.y;
      travel.spread += next.spread - first.spread;
      const moved = Math.hypot(travel.x, travel.y);
      // Fingers report one after the other, so a scroll looks like a small zoom at first.
      if (Math.abs(travel.spread) > ZOOM_START && Math.abs(travel.spread) > moved * STEADY) {
        mode = "zoom";
      } else if (moved > SCROLL_START && moved * STEADY > Math.abs(travel.spread)) {
        mode = "scroll";
        speed = { x: 0, y: 0 };
        lastTime = event.timeStamp;
        on.scrollStart({ point: next.middle });
      }
      return;
    }
    if (mode === "zoom") {
      const factor = first.spread > 1 && next.spread > 1 ? next.spread / first.spread : 1;
      on.zoom({ from: first.middle, to: next.middle, factor });
      return;
    }
    track(step, time);
    lastTime = event.timeStamp;
    on.scroll({ ...step, speed: Math.hypot(speed.x, speed.y) });
  });

  target.addEventListener("pointerup", (event) => {
    if (!fingers.delete(event.pointerId)) return;
    clearTimeout(timer);
    if (mode === "tap") {
      const count = Math.min(before + 1, 3);
      lastTap = { time: event.timeStamp, point: start, count };
      on.tap({ point: start, count });
    } else if (mode === "pressed") {
      on.longPress({ point: start });
    } else if (mode === "hold") {
      if (event.pointerId !== holder) return;
      on.holdEnd();
    } else if (mode === "scroll" && event.timeStamp - lastTime < FLING_REST) {
      on.fling(speed);
    } else if (mode === "move" && event.timeStamp - lastTime < FLING_REST) {
      on.moveEnd?.(speed);
    }
    mode = fingers.size > 0 ? "over" : "none";
  });

  target.addEventListener("pointercancel", (event) => {
    if (fingers.has(event.pointerId)) cancel();
  });

  return cancel;
}
