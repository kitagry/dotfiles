// Starting point for <deck-dir>/build.js. Copy it, fill META, and replace the
// sample slides at the bottom with one block per row of the outline.
//
//   npm init -y && npm i -D pptxgenjs   # once per deck dir
//   node build.js                        # -> deck.pptx
//
// Keep the design tokens and helpers as they are unless the speaker asks for a
// different look: a consistent look across slides matters more than variety.
const pptxgen = require("pptxgenjs");
const fs = require("fs");

// Screenshot paths (img/...) and deck.pptx are relative to the deck dir, so
// running `node <deck-dir>/build.js` from elsewhere must not resolve them
// against another directory (missing screenshots would silently become TODOs).
process.chdir(__dirname);

// ---------- Deck metadata (fill these) ----------
const META = {
  title: "Talk title",
  subtitle: "", // optional one-liner under the title
  speaker: "Speaker name",
  affiliation: "", // optional team / role line
  event: "YYYY-MM-DD  Event name",
};

// ---------- Design tokens ----------
const C = {
  navy: "065A82", // primary
  teal: "1C7293", // secondary
  midnight: "21295C", // dark slides background
  ink: "1A1A2E", // main text
  muted: "607890", // secondary text
  cream: "F8FAFB", // content background
  ice: "E3F2F9", // callout background
  bad: "D64545",
  badBg: "FCEDEA",
  good: "2E9E5B",
  goodBg: "EAF7EE",
  white: "FFFFFF",
  chip: "9CC5D9",
};
// Meiryo is what earlier decks used through the pptx -> Google Slides
// conversion without layout problems; the serif face is only for numbers.
const F = { jp: "Meiryo", serif: "Georgia" };
const PAGE = { w: 13.333, h: 7.5 };
const MX = 0.7;

const pres = new pptxgen();
pres.defineLayout({ name: "W16x9", width: PAGE.w, height: PAGE.h });
pres.layout = "W16x9";
pres.author = META.speaker;
pres.title = META.title;

// ---------- Helpers ----------
// Numbered in creation order so inserting a slide never needs manual renumbering.
let slideNo = 0;

function contentSlide() {
  const s = pres.addSlide();
  s.background = { color: C.cream };
  slideNo++;
  return s;
}

function darkSlide() {
  const s = pres.addSlide();
  s.background = { color: C.midnight };
  slideNo++;
  return s;
}

function addTitle(slide, text) {
  slide.addShape(pres.shapes.RECTANGLE, {
    x: MX, y: 0.62, w: 0.18, h: 0.42, fill: { color: C.teal }, line: { color: C.teal, width: 0 },
  });
  slide.addText(text, {
    x: MX + 0.36, y: 0.45, w: PAGE.w - MX * 2 - 0.36, h: 0.75,
    fontSize: 30, bold: true, color: C.navy, fontFace: F.jp, align: "left", valign: "middle", margin: 0,
  });
}

function addFooter(slide) {
  slide.addText(`${META.title} / ${META.speaker}`, {
    x: MX, y: PAGE.h - 0.4, w: PAGE.w - MX * 2 - 0.5, h: 0.25,
    fontSize: 9, color: C.muted, fontFace: F.jp, align: "left",
  });
  slide.addText(String(slideNo), {
    x: PAGE.w - MX - 0.5, y: PAGE.h - 0.4, w: 0.5, h: 0.25,
    fontSize: 9, color: C.muted, fontFace: F.serif, align: "right",
  });
}

// Box with a left accent bar. kind: info | bad | good
function calloutBox(slide, x, y, w, h, text, kind = "info", fontSize = 18) {
  const cfg = {
    info: { bg: C.ice, fg: C.navy, border: C.teal },
    bad: { bg: C.badBg, fg: C.bad, border: C.bad },
    good: { bg: C.goodBg, fg: C.good, border: C.good },
  }[kind];
  if (!cfg) throw new Error(`calloutBox: unknown kind "${kind}" (use info | bad | good)`);
  slide.addShape(pres.shapes.RECTANGLE, {
    x, y, w, h, fill: { color: cfg.bg }, line: { color: cfg.border, width: 0 },
  });
  slide.addShape(pres.shapes.RECTANGLE, {
    x, y, w: 0.08, h, fill: { color: cfg.border }, line: { color: cfg.border, width: 0 },
  });
  slide.addText(text, {
    x: x + 0.25, y, w: w - 0.4, h, fontSize, bold: true, color: cfg.fg, fontFace: F.jp,
    align: "left", valign: "middle", margin: 0,
  });
}

// Bulleted list. items: string | { text, sub }
function bulletList(slide, x, y, w, items, fontSize = 20) {
  const runs = [];
  items.forEach((it) => {
    const item = typeof it === "string" ? { text: it } : it;
    runs.push({
      text: item.text,
      options: { bullet: true, fontSize, color: C.ink, fontFace: F.jp, breakLine: true, paraSpaceAfter: item.sub ? 2 : 10 },
    });
    if (item.sub) {
      runs.push({
        text: item.sub,
        options: { bullet: { code: "2013" }, indentLevel: 1, fontSize: fontSize - 6, color: C.muted, fontFace: F.jp, breakLine: true, paraSpaceAfter: 10 },
      });
    }
  });
  slide.addText(runs, { x, y, w, h: PAGE.h - y - 0.8, valign: "top", margin: 0 });
}

// Simple table. rows[0] is the header row. rowH is the minimum row height;
// rows with wrapped text grow taller.
function simpleTable(slide, x, y, w, rows, fontSize = 16, rowH = 0.45) {
  const data = rows.map((row, r) => row.map((cell) => ({
    text: String(cell),
    options: r === 0
      ? { bold: true, color: C.white, fill: { color: C.navy }, fontFace: F.jp, fontSize }
      : { color: C.ink, fill: { color: r % 2 ? C.white : C.ice }, fontFace: F.jp, fontSize },
  })));
  slide.addTable(data, { x, y, w, rowH, border: { type: "solid", color: C.chip, pt: 0.5 }, margin: 0.08 });
}

// pptx distorts images unless w/h are explicit, so read the real size
// (PNG IHDR / GIF LSD / JPEG SOF) and fit inside the box. Returns null only when
// the file does not exist; an existing file in another format is an error so a
// real screenshot is never published as a TODO placeholder.
function imageSize(file) {
  if (!fs.existsSync(file)) return null;
  const buf = fs.readFileSync(file);
  if (buf.length > 24 && buf.toString("ascii", 12, 16) === "IHDR") {
    return { w: buf.readUInt32BE(16), h: buf.readUInt32BE(20) };
  }
  if (buf.length > 10 && buf.toString("ascii", 0, 3) === "GIF") {
    return { w: buf.readUInt16LE(6), h: buf.readUInt16LE(8) };
  }
  if (buf[0] === 0xff && buf[1] === 0xd8) {
    let i = 2;
    while (i + 9 < buf.length) {
      if (buf[i] !== 0xff) { i++; continue; }
      const marker = buf[i + 1];
      if (marker === 0xff) { i++; continue; } // fill byte
      if (marker === 0x01 || (marker >= 0xd0 && marker <= 0xd8)) { i += 2; continue; } // no length field
      // SOF0-SOF15; C4 (DHT), C8 (JPG) and CC (DAC) share the range but are not frames.
      if (marker >= 0xc0 && marker <= 0xcf && marker !== 0xc4 && marker !== 0xc8 && marker !== 0xcc) {
        return { h: buf.readUInt16BE(i + 5), w: buf.readUInt16BE(i + 7) };
      }
      i += 2 + buf.readUInt16BE(i + 2);
    }
  }
  throw new Error(`${file}: cannot read the image size (convert it to PNG, GIF or JPEG)`);
}

// Fit an image into (x,y,w,h) keeping its aspect ratio. A missing file draws a
// dashed placeholder instead, so the deck can be published before every
// screenshot exists.
function placeShot(slide, shot, x, y, w, h) {
  const size = imageSize(shot.path);
  if (!size) {
    slide.addShape(pres.shapes.RECTANGLE, {
      x, y, w, h, fill: { color: C.cream }, line: { color: C.chip, width: 1.5, dashType: "dash" },
    });
    slide.addText(`TODO: screenshot\n${shot.path}`, {
      x: x + 0.2, y, w: w - 0.4, h,
      fontSize: 13, color: C.muted, fontFace: F.serif, align: "center", valign: "middle", margin: 0,
    });
    return;
  }
  const scale = Math.min(w / size.w, h / size.h);
  const iw = size.w * scale, ih = size.h * scale;
  const ix = x + (w - iw) / 2, iy = y + (h - ih) / 2;
  slide.addImage({ path: shot.path, x: ix, y: iy, w: iw, h: ih });
  slide.addShape(pres.shapes.RECTANGLE, {
    x: ix, y: iy, w: iw, h: ih, fill: { type: "none" }, line: { color: C.chip, width: 1 },
  });
  if (shot.caption) {
    slide.addText(shot.caption, {
      x, y: iy + ih + 0.1, w, h: 0.3,
      fontSize: 12, color: C.muted, fontFace: F.jp, align: "center", margin: 0,
    });
  }
}

// ---------- Slide patterns ----------
function titleSlide() {
  const s = darkSlide();
  s.addShape(pres.shapes.RECTANGLE, {
    x: 0, y: 0, w: 0.35, h: PAGE.h, fill: { color: C.teal }, line: { color: C.teal, width: 0 },
  });
  s.addText(META.title, {
    x: 1.0, y: 1.8, w: PAGE.w - 2, h: 1.6,
    fontSize: 48, bold: true, color: C.white, fontFace: F.jp, align: "left", valign: "bottom", margin: 0,
  });
  s.addShape(pres.shapes.RECTANGLE, {
    x: 1.0, y: 3.65, w: 3.5, h: 0.04, fill: { color: C.ice }, line: { color: C.ice, width: 0 },
  });
  if (META.subtitle) {
    s.addText(META.subtitle, {
      x: 1.0, y: 3.8, w: PAGE.w - 2, h: 0.6,
      fontSize: 24, color: C.ice, fontFace: F.jp, align: "left", margin: 0,
    });
  }
  if (META.affiliation) {
    s.addText(META.affiliation, {
      x: 1.0, y: 5.6, w: PAGE.w - 2, h: 0.4,
      fontSize: 16, color: C.chip, fontFace: F.jp, align: "left", margin: 0,
    });
  }
  s.addText(META.speaker, {
    x: 1.0, y: 6.0, w: PAGE.w - 2, h: 0.5,
    fontSize: 22, bold: true, color: C.white, fontFace: F.jp, align: "left", margin: 0,
  });
  s.addText(META.event, {
    x: 1.0, y: 6.7, w: PAGE.w - 2, h: 0.3,
    fontSize: 12, color: C.chip, fontFace: F.serif, align: "left", margin: 0,
  });
}

function sectionSlide(heading, sub = "") {
  const s = darkSlide();
  s.addShape(pres.shapes.RECTANGLE, {
    x: 0, y: 3.3, w: PAGE.w, h: 0.06, fill: { color: C.teal }, line: { color: C.teal, width: 0 },
  });
  s.addText(heading, {
    x: MX, y: 2.1, w: PAGE.w - MX * 2, h: 1.1,
    fontSize: 54, bold: true, color: C.white, fontFace: F.jp, align: "center", margin: 0,
  });
  if (sub) {
    s.addText(sub, {
      x: MX, y: 3.6, w: PAGE.w - MX * 2, h: 0.7,
      fontSize: 26, color: C.ice, fontFace: F.jp, align: "center", margin: 0,
    });
  }
}

// One big sentence. Use it for the core message so it stands alone on screen.
function messageSlide(title, lead, message) {
  const s = contentSlide();
  addTitle(s, title);
  if (lead) {
    s.addText(lead, {
      x: MX, y: 2.0, w: PAGE.w - MX * 2, h: 0.7,
      fontSize: 24, color: C.ink, fontFace: F.jp, align: "center", margin: 0,
    });
  }
  calloutBox(s, 1.5, 3.2, PAGE.w - 3, 1.8, message, "info", 32);
  addFooter(s);
  return s;
}

function bulletSlide(title, items) {
  const s = contentSlide();
  addTitle(s, title);
  bulletList(s, MX + 0.3, 1.7, PAGE.w - MX * 2 - 0.6, items);
  addFooter(s);
  return s;
}

function tableSlide(title, rows, note = "") {
  const rowH = 0.45;
  const tableBottom = 1.7 + rows.length * rowH;
  const limit = note ? PAGE.h - 2.0 : PAGE.h - 0.6;
  if (tableBottom > limit) {
    throw new Error(`tableSlide "${title}": ${rows.length} rows do not fit${note ? " above the note" : ""}; split the table or cut rows`);
  }
  const s = contentSlide();
  addTitle(s, title);
  simpleTable(s, MX, 1.7, PAGE.w - MX * 2, rows, 16, rowH);
  if (note) calloutBox(s, MX, PAGE.h - 1.9, PAGE.w - MX * 2, 0.9, note, "info", 18);
  addFooter(s);
  return s;
}

// title follows the talk's language ("Summary" for an English talk).
function summarySlide(points, title = "まとめ") {
  if (points.length > 5) {
    throw new Error(`summarySlide: ${points.length} points do not fit; keep it to 5 or fewer`);
  }
  // Spread the points over the space above the footer.
  const step = Math.min(1.4, (PAGE.h - 0.6 - 1.9) / points.length);
  const s = contentSlide();
  addTitle(s, title);
  points.forEach((p, i) => {
    const y = 1.9 + i * step;
    s.addShape(pres.shapes.OVAL, {
      x: 1.3, y, w: 0.7, h: 0.7, fill: { color: C.navy }, line: { color: C.navy, width: 0 },
    });
    s.addText(String(i + 1), {
      x: 1.3, y, w: 0.7, h: 0.7, fontSize: 26, bold: true, color: C.white, fontFace: F.serif,
      align: "center", valign: "middle", margin: 0,
    });
    s.addText(p.lead, {
      x: 2.2, y, w: PAGE.w - MX - 2.2, h: 0.5,
      fontSize: 22, bold: true, color: C.navy, fontFace: F.jp, align: "left", valign: "top", margin: 0,
    });
    if (p.sub) {
      s.addText(p.sub, {
        x: 2.2, y: y + 0.55, w: PAGE.w - MX - 2.2, h: 0.6,
        fontSize: 15, color: C.muted, fontFace: F.jp, align: "left", valign: "top", margin: 0,
      });
    }
  });
  addFooter(s);
  return s;
}

// ---------- Slides (replace with the outline) ----------
titleSlide();
messageSlide("今日伝えたいこと", "前置きの一文", "伝えたいメッセージを 1 文で");
bulletSlide("Before", ["箇条書き", { text: "補足つきの項目", sub: "補足" }]);
tableSlide("Before / After", [["", "Before", "After"], ["観点", "前", "後"]], "表の結論");
{
  const s = contentSlide();
  addTitle(s, "スクリーンショット");
  placeShot(s, { path: "img/example.png", caption: "キャプション" }, MX, 1.6, PAGE.w - MX * 2, 4.9);
  addFooter(s);
}
summarySlide([{ lead: "要点 1", sub: "補足" }, { lead: "要点 2" }]);

pres.writeFile({ fileName: "deck.pptx" }).then((fn) => console.log("Generated:", fn));
