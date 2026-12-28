/**
 * Where the Mac's display appears on the phone. No page elements here, only numbers.
 *
 * - A "display" position goes from 0 to 1 across and down the whole shared display.
 * - A "stage" position is in points from the top left of the area that shows the display.
 * - A view is `zoom` (1 shows everything) and the display position `x`, `y` in the middle of the stage.
 */
export const MAX_ZOOM = 8;
export const WHOLE = Object.freeze({ zoom: 1, x: 0.5, y: 0.5 });

const limit = (value, low, high) => Math.min(high, Math.max(low, value));

/** Size of the display at zoom 1. `shape` is its width divided by its height. */
export function fit(stage, shape) {
  const width = Math.min(stage.width, stage.height * shape);
  return { width, height: width / shape };
}

function sizeOf(view, stage, shape) {
  const { width, height } = fit(stage, shape);
  return { width: width * view.zoom, height: height * view.zoom };
}

/** Keeps the display on the stage: centered if it is smaller, without gaps if it is larger. */
export function keepInside(view, stage, shape) {
  const zoom = limit(view.zoom, 1, MAX_ZOOM);
  const size = sizeOf({ zoom }, stage, shape);
  const along = (middle, room, length) => {
    if (length <= room) return 0.5;
    const half = room / length / 2;
    return limit(middle, half, 1 - half);
  };
  return {
    zoom,
    x: along(view.x, stage.width, size.width),
    y: along(view.y, stage.height, size.height),
  };
}

export function toDisplay(point, view, stage, shape) {
  const size = sizeOf(view, stage, shape);
  return {
    x: view.x + (point.x - stage.width / 2) / size.width,
    y: view.y + (point.y - stage.height / 2) / size.height,
  };
}

export function toStage(position, view, stage, shape) {
  const size = sizeOf(view, stage, shape);
  return {
    x: stage.width / 2 + (position.x - view.x) * size.width,
    y: stage.height / 2 + (position.y - view.y) * size.height,
  };
}

/** Zooms by `factor`, so that what was under `from` ends up under `to`. A factor of 1 only drags. */
export function move(view, { from, to, factor }, stage, shape) {
  const held = toDisplay(from, view, stage, shape);
  const zoom = limit(view.zoom * factor, 1, MAX_ZOOM);
  const size = sizeOf({ zoom }, stage, shape);
  const next = {
    zoom,
    x: held.x - (to.x - stage.width / 2) / size.width,
    y: held.y - (to.y - stage.height / 2) / size.height,
  };
  return keepInside(next, stage, shape);
}

/** After turning the phone, keeps the same middle, and text the same size. */
export function changeStage(view, before, after, shape) {
  if (view.zoom === 1) return WHOLE;
  const zoom = (view.zoom * fit(before, shape).width) / fit(after, shape).width;
  return keepInside({ ...view, zoom }, after, shape);
}

/** Moves the view just enough to show a position, with some room around it. */
export function reveal(view, position, stage, shape) {
  const point = toStage(position, view, stage, shape);
  const inside = (value, length) => limit(value, length * 0.15, length * 0.85);
  const to = { x: inside(point.x, stage.width), y: inside(point.y, stage.height) };
  if (to.x === point.x && to.y === point.y) return view;
  return move(view, { from: point, to, factor: 1 }, stage, shape);
}

/** Text on the Mac is about this tall, as a part of the display, if the Mac does not say. */
const LINE = 0.018;
/** Height of a line that is comfortable to read on the phone, in points. */
const READABLE = 14;

/** The spot to look at while typing: the cursor, or the start of the field, or the mouse pointer. */
export function typingSpot({ editing, x, y, w, h, caret }) {
  if (caret) return { x: caret.x, y: caret.y + caret.h / 2 };
  return editing ? { x: x + Math.min(w / 2, 0.15), y: y + Math.min(h / 2, 0.05) } : { x, y };
}

/** Zooms in until text is readable, with the spot in the middle. Never zooms out. */
export function zoomToTyping(view, place, stage, shape) {
  const line = limit(place.caret?.h || LINE, LINE / 2, LINE * 3);
  const zoom = Math.max(view.zoom, limit(READABLE / (line * fit(stage, shape).height), 1, 4));
  return keepInside({ zoom, ...typingSpot(place) }, stage, shape);
}

/** The part of the display on the stage, as a region: `x`, `y`, `w`, `h` from 0 to 1. */
export function visibleRegion(view, stage, shape) {
  const start = toDisplay({ x: 0, y: 0 }, view, stage, shape);
  const end = toDisplay({ x: stage.width, y: stage.height }, view, stage, shape);
  const x = limit(start.x, 0, 1);
  const y = limit(start.y, 0, 1);
  return { x, y, w: limit(end.x, 0, 1) - x, h: limit(end.y, 0, 1) - y };
}

export function contains(outer, inner) {
  const slack = 0.001;
  return (
    inner.x >= outer.x - slack &&
    inner.y >= outer.y - slack &&
    inner.x + inner.w <= outer.x + outer.w + slack &&
    inner.y + inner.h <= outer.y + outer.h + slack
  );
}
