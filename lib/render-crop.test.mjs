// SPDX-License-Identifier: MIT
//
// Unit tests for lib/render-crop.sh and the crop path of bin/render-webm.sh: the
// desktop render's optional `desktop.render.crop` (insets of the captured frame
// that the .mp4 and .gif drop; the raw .mov stays whole). Shell functions are
// exercised by sourcing render-crop.sh in a bash subprocess, the same spawnSync
// pattern lib/quality.test.mjs uses.
//
// Covered:
//   render_crop_filter  — spec -> ffmpeg crop filter (empty when no crop), and
//                         exit 2 with a message on a malformed crop
//   render-webm.sh      — RENDER_CROP_FILTER crops both the .mp4 and the .gif,
//                         leaves the .mov byte-identical, and without it the
//                         .mp4 stays a stream copy at full size
//   shipped specs       — the five README Desktop specs all crop the sidebar off

import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, writeFileSync, symlinkSync } from "node:fs";
import { createHash } from "node:crypto";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, "..");
const CROP = join(HERE, "render-crop.sh");
const RENDER = join(ROOT, "bin", "render-webm.sh");

const have = (bin) => spawnSync("sh", ["-c", `command -v ${bin}`]).status === 0;
const HAVE_JQ = have("jq");
const HAVE_FFMPEG = have("ffmpeg") && have("ffprobe");

function tmp() {
  return mkdtempSync(join(tmpdir(), "rig-crop-"));
}

// Write a spec holding `render` under desktop.render (or no render when undefined).
function specWith(dir, render) {
  const spec = { backend: "desktop", desktop: { checkpoints: [] } };
  if (render !== undefined) spec.desktop.render = render;
  const p = join(dir, "spec.json");
  writeFileSync(p, JSON.stringify(spec));
  return p;
}

function filterFor(spec) {
  return spawnSync("bash", ["-c", `set -u; source "${CROP}"; render_crop_filter "${spec}"`], {
    encoding: "utf8",
  });
}

test("jq is present (the shell helper needs it)", () => {
  assert.ok(HAVE_JQ, "jq missing: install it, the crop tests would be vacuous without it");
});

test("no desktop.render.crop -> empty filter, rc 0", () => {
  const d = tmp();
  for (const render of [undefined, {}, { crop: {} }, { crop: { left: 0, top: "0%" } }]) {
    const r = filterFor(specWith(d, render));
    assert.equal(r.status, 0, r.stderr);
    assert.equal(r.stdout.trim(), "", `render=${JSON.stringify(render)}`);
  }
});

test("percent and pixel insets become one even-sized ffmpeg crop expression", () => {
  const d = tmp();
  const r = filterFor(specWith(d, { crop: { left: "22%", top: 10, right: "1.5%" } }));
  assert.equal(r.status, 0, r.stderr);
  assert.equal(
    r.stdout.trim(),
    "crop=w=trunc((iw-iw*22/100-iw*1.5/100)/2)*2:h=trunc((ih-10)/2)*2:" +
      "x=trunc((iw*22/100)/2)*2:y=trunc((10)/2)*2",
  );
});

test("a malformed crop is refused with rc 2 and a message naming the field", () => {
  const d = tmp();
  const bad = [
    [{ crop: "22%" }, /desktop\.render\.crop/],
    [{ crop: { left: -4 } }, /left/],
    [{ crop: { left: 1.5 } }, /left/],
    [{ crop: { left: "abc" } }, /left/],
    [{ crop: { left: "100%" } }, /left/],
    [{ crop: { left: "60%", right: "40%" } }, /left.*right|right.*left/],
    [{ crop: { top: "50%", bottom: "50%" } }, /top.*bottom|bottom.*top/],
    [{ crop: { sidebar: "22%" } }, /sidebar/],
  ];
  for (const [render, msg] of bad) {
    const r = filterFor(specWith(d, render));
    assert.equal(r.status, 2, `${JSON.stringify(render)}: rc=${r.status} ${r.stderr}`);
    assert.match(r.stderr, msg, JSON.stringify(render));
  }
});

// A 200x100 h264 .mov stand-in for the driver's capture, with a distinct left band.
function makeMov(dir) {
  const mov = join(dir, "in.mov");
  const r = spawnSync(
    "ffmpeg",
    ["-y", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc=size=200x100:rate=10:duration=1",
     "-c:v", "libx264", "-pix_fmt", "yuv420p", mov],
    { encoding: "utf8" },
  );
  assert.equal(r.status, 0, r.stderr);
  return mov;
}

function dims(path) {
  const r = spawnSync(
    "ffprobe",
    ["-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height",
     "-of", "csv=p=0:s=x", path],
    { encoding: "utf8" },
  );
  assert.equal(r.status, 0, r.stderr);
  return r.stdout.trim();
}

const sha = (p) => createHash("sha256").update(readFileSync(p)).digest("hex");

function render(mov, dir, env = {}) {
  const r = spawnSync("bash", [RENDER, mov, join(dir, "o.mp4"), join(dir, "o.gif")], {
    encoding: "utf8",
    env: { ...process.env, ...env },
  });
  assert.equal(r.status, 0, r.stderr);
  return r;
}

test("ffmpeg and ffprobe are present (the render tests need them)", () => {
  assert.ok(HAVE_FFMPEG, "ffmpeg/ffprobe missing: the render crop tests would be vacuous");
});

test("render-webm.sh crops the mp4 and the gif and leaves the mov whole", () => {
  const d = tmp();
  const mov = makeMov(d);
  const before = sha(mov);
  const f = filterFor(specWith(d, { crop: { left: "20%" } })).stdout.trim();
  render(mov, d, { RENDER_CROP_FILTER: f });
  assert.equal(dims(join(d, "o.mp4")), "160x100");
  assert.equal(dims(join(d, "o.gif")), "160x100");
  assert.equal(dims(mov), "200x100");
  assert.equal(sha(mov), before);
});

test("the ffmpeg palette gif path (no gifski on PATH) crops too", () => {
  const d = tmp();
  const mov = makeMov(d);
  // A PATH with ffmpeg but not gifski (Homebrew installs both in one dir).
  const bin = join(d, "bin");
  spawnSync("mkdir", ["-p", bin]);
  for (const t of ["ffmpeg", "ffprobe"]) {
    const w = spawnSync("sh", ["-c", `command -v ${t}`], { encoding: "utf8" }).stdout.trim();
    symlinkSync(w, join(bin, t));
  }
  const r = spawnSync("bash", [RENDER, mov, join(d, "o.mp4"), join(d, "o.gif")], {
    encoding: "utf8",
    env: { ...process.env, PATH: `${bin}:/usr/bin:/bin`, RENDER_CROP_FILTER: filterFor(specWith(d, { crop: { left: "20%" } })).stdout.trim() },
  });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stdout, /gif \(ffmpeg palette\)/);
  assert.equal(dims(join(d, "o.gif")), "160x100");
});

test("render-webm.sh without a crop keeps the full frame (mp4 stays a stream copy)", () => {
  const d = tmp();
  const mov = makeMov(d);
  const r = render(mov, d);
  assert.match(r.stdout, /\[render-webm\] mp4 \(stream-copy\)/);
  assert.equal(dims(join(d, "o.mp4")), "200x100");
  assert.equal(dims(join(d, "o.gif")), "200x100");
});

test("render-webm.sh refuses a RENDER_CROP_FILTER that is not a crop filter", () => {
  const d = tmp();
  const mov = makeMov(d);
  const r = spawnSync("bash", [RENDER, mov, join(d, "o.mp4"), join(d, "o.gif")], {
    encoding: "utf8",
    env: { ...process.env, RENDER_CROP_FILTER: "scale=10:10" },
  });
  assert.notEqual(r.status, 0);
  assert.match(r.stderr, /RENDER_CROP_FILTER/);
});

// The README's Desktop GIFs show the conversation only: the left sidebar lists the
// account's recent chats and name. Measured on Claude.app 18.19841.1 at both
// 1280x960 and 1280x800 (2x capture): the sidebar's right edge is at 560 of 2560
// px, 21.875%, so "22%" clears it.
const README_SPECS = [
  "test-runs/tutorial-desktop-chat.json",
  "examples/desktop-chat.json",
  "examples/desktop-code.json",
  "examples/desktop-cowork.json",
  "examples/desktop-tiers.json",
];

test("every README Desktop spec crops the sidebar (left >= 22%)", () => {
  assert.equal(README_SPECS.length, 5);
  for (const rel of README_SPECS) {
    const spec = JSON.parse(readFileSync(join(ROOT, rel), "utf8"));
    assert.match(String(spec.pacing.tmux_size), /^1280x/, `${rel}: window is 1280 wide`);
    const left = spec.desktop?.render?.crop?.left;
    assert.match(String(left), /^\d+(\.\d+)?%$/, `${rel}: crop.left must be a percent`);
    assert.ok(parseFloat(left) >= 22 && parseFloat(left) < 40, `${rel}: crop.left=${left}`);
    const r = filterFor(join(ROOT, rel));
    assert.equal(r.status, 0, `${rel}: ${r.stderr}`);
    assert.match(r.stdout, /^crop=/, rel);
  }
});
