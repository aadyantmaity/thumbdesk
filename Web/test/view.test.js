import assert from "node:assert/strict";
import test from "node:test";
import { changeStage, contains, fit, keepInside, MAX_ZOOM, move, toDisplay, toStage, visibleRegion, WHOLE } from "../js/view.js";

const SHAPE = 1470 / 956;
const UPRIGHT = { width: 393, height: 690 };
const SIDEWAYS = { width: 660, height: 372 };
const near = (actual, expected, slack = 1e-9) =>
  assert.ok(Math.abs(actual - expected) < slack, `${actual} is not ${expected}`);
const nearPoint = (actual, expected) => (near(actual.x, expected.x, 1e-6), near(actual.y, expected.y, 1e-6));

test("the whole display fits, both upright and sideways", () => {
  near(fit(UPRIGHT, SHAPE).width, 393);
  near(fit(SIDEWAYS, SHAPE).height, 372);
  for (const stage of [UPRIGHT, SIDEWAYS]) {
    const { width, height } = fit(stage, SHAPE);
    near(width / height, SHAPE);
    nearPoint(toDisplay({ x: (stage.width - width) / 2, y: (stage.height - height) / 2 }, WHOLE, stage, SHAPE), { x: 0, y: 0 });
    nearPoint(toDisplay({ x: (stage.width + width) / 2, y: (stage.height + height) / 2 }, WHOLE, stage, SHAPE), { x: 1, y: 1 });
  }
});

test("positions survive the way there and back at every zoom and rotation", () => {
  for (const stage of [UPRIGHT, SIDEWAYS]) {
    for (const zoom of [1, 1.7, 3, 8]) {
      for (const middle of [0, 0.31, 0.5, 1]) {
        const view = keepInside({ zoom, x: middle, y: 1 - middle }, stage, SHAPE);
        for (const point of [{ x: 0, y: 0 }, { x: 100, y: 200 }, { x: stage.width, y: stage.height }]) {
          nearPoint(toStage(toDisplay(point, view, stage, SHAPE), view, stage, SHAPE), point);
        }
      }
    }
  }
});

test("pinching keeps the same spot under the fingers", () => {
  const start = { zoom: 4, x: 0.5, y: 0.5 };
  const from = { x: 120, y: 300 };
  const to = { x: 140, y: 320 };
  const next = move(start, { from, to, factor: 1.3 }, UPRIGHT, SHAPE);
  near(next.zoom, 5.2);
  nearPoint(toDisplay(to, next, UPRIGHT, SHAPE), toDisplay(from, start, UPRIGHT, SHAPE));
});

test("the picture can not be dragged or shrunk away", () => {
  const drag = { from: { x: 0, y: 0 }, to: { x: 5000, y: 5000 }, factor: 1 };
  assert.deepEqual(move(WHOLE, drag, UPRIGHT, SHAPE), WHOLE);
  const corner = move({ zoom: 6, x: 0.5, y: 0.5 }, drag, UPRIGHT, SHAPE);
  nearPoint(toStage({ x: 0, y: 0 }, corner, UPRIGHT, SHAPE), { x: 0, y: 0 });
  assert.deepEqual(move({ zoom: 3, x: 0.2, y: 0.5 }, { ...drag, factor: 0.01 }, UPRIGHT, SHAPE), WHOLE);
  assert.equal(move(WHOLE, { ...drag, factor: 100 }, UPRIGHT, SHAPE).zoom, MAX_ZOOM);
});

test("turning the phone keeps the middle and the size of the text", () => {
  const view = { zoom: 4, x: 0.4, y: 0.5 };
  const turned = changeStage(view, UPRIGHT, SIDEWAYS, SHAPE);
  near(fit(SIDEWAYS, SHAPE).width * turned.zoom, fit(UPRIGHT, SHAPE).width * 4, 1e-6);
  near(turned.x, 0.4);
  assert.deepEqual(changeStage(WHOLE, UPRIGHT, SIDEWAYS, SHAPE), WHOLE);
});

test("the visible part is right, and stays on the display", () => {
  assert.deepEqual(visibleRegion(WHOLE, UPRIGHT, SHAPE), { x: 0, y: 0, w: 1, h: 1 });
  const part = visibleRegion({ zoom: 4, x: 0.5, y: 0.5 }, UPRIGHT, SHAPE);
  near(part.w, 0.25);
  near(part.h, 690 / ((393 / SHAPE) * 4));
  assert.ok(contains({ x: 0.3, y: 0, w: 0.4, h: 1 }, part));
  assert.ok(!contains({ x: 0.4, y: 0, w: 0.4, h: 1 }, part));
});
