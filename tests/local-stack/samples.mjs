// Sample papers for the local stand-in: small one-page PDFs and drawn pictures, made in code.
// Every page and picture says SAMPLE, so none can be taken for a company record.
import { createHash } from 'node:crypto';
import { deflateSync } from 'node:zlib';

export const sha256 = (bytes) => createHash('sha256').update(bytes).digest('hex');

const esc = (v) => String(v).replace(/[^\x20-\x7e]/g, '?').replace(/([\\()])/g, '\\$1');
const wrap = (v, width) => {
  const out = ['']; // words over lines of about `width` characters
  for (const word of String(v).split(/\s+/)) if (`${out.at(-1)} ${word}`.length > width && out.at(-1)) out.push(word); else out[out.length - 1] = `${out.at(-1)} ${word}`.trim();
  return out;
};

/** One A4 page: the name of the paper and what it says, as [label, value] pairs. */
export function samplePdf(title, facts = []) {
  const at = (font, size, x, y, text, grey = 0.15) => `BT ${grey} g /${font} ${size} Tf 1 0 0 1 ${x} ${y} Tm (${esc(text)}) Tj ET`;
  const c = ['0.92 g BT /B 120 Tf 0.819 0.574 -0.574 0.819 110 215 Tm (SAMPLE) Tj ET', '0.45 0.36 0.16 rg 56 762 483 3 re f', at('R', 10, 56, 778, 'SAMPLE PAPER FOR LOCAL TESTING. NOT A COMPANY RECORD.', 0.4)];
  let y = 722;
  for (const line of wrap(title, 42)) { c.push(at('B', 20, 56, y, line)); y -= 26; }
  y -= 14;
  for (const [label, value] of facts.length ? facts : [['Content', 'This page stands in for the real paper, so that opening a file can be tried.']]) {
    c.push(at('R', 11, 56, y, label, 0.4));
    for (const line of wrap(value, 58)) { c.push(at('R', 12, 200, y, line)); y -= 17; }
    c.push(`0.85 G 0.5 w 56 ${y + 6} m 539 ${y + 6} l S`); y -= 14;
  }
  c.push(at('R', 9, 56, 48, 'Page 1 of 1', 0.4));
  const stream = c.join('\n');
  const objects = ['<< /Type /Catalog /Pages 2 0 R >>', '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /R 4 0 R /B 5 0 R >> >> /Contents 6 0 R >>',
    ...['Helvetica', 'Helvetica-Bold'].map((f) => `<< /Type /Font /Subtype /Type1 /BaseFont /${f} /Encoding /WinAnsiEncoding >>`),
    `<< /Length ${stream.length} >>\nstream\n${stream}\nendstream`, `<< /Title (${esc(title)}) >>`];
  let pdf = '%PDF-1.4\n'; const starts = [];
  objects.forEach((o, i) => { starts.push(pdf.length); pdf += `${i + 1} 0 obj\n${o}\nendobj\n`; });
  const xref = pdf.length;
  pdf += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n${starts.map((n) => `${String(n).padStart(10, '0')} 00000 n \n`).join('')}trailer\n<< /Size ${objects.length + 1} /Root 1 0 R /Info 7 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
  return Buffer.from(pdf, 'latin1');
}

// the letters of the word on the picture, 5 x 7 points
const LETTERS = { S: '01110100011000001110000011000101110', A: '01110100011000111111100011000110001', M: '10001110111010110101100011000110001', P: '11110100011000111110100001000010000', L: '10000100001000010000100001000011111', E: '11111100001000011110100001000011111' };

const CRC = Array.from({ length: 256 }, (_, n) => { let c = n; for (let k = 0; k < 8; k += 1) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; return c >>> 0; });
const crc32 = (b) => { let c = 0xffffffff; for (const v of b) c = CRC[(c ^ v) & 255] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; };

/** A drawn basin under an evening sky with the word SAMPLE across it. */
export function samplePng(width = 960, height = 640) {
  const rows = Buffer.alloc((width * 3 + 1) * height);
  const mix = (a, b, t) => a.map((v, i) => Math.round(v + (b[i] - v) * t));
  const cell = 20, left = (width - 35 * cell) / 2, top = 90;
  const word = (x, y) => {
    const col = Math.floor((x - left) / cell), row = Math.floor((y - top) / cell);
    return col >= 0 && col < 35 && row >= 0 && row < 7 && col % 6 < 5 && LETTERS['SAMPLE'[Math.floor(col / 6)]][row * 5 + (col % 6)] === '1';
  };
  for (let y = 0; y < height; y += 1) for (let x = 0; x < width; x += 1) {
    const far = ((x - width / 2) / (width * 0.42)) ** 2 + ((y - height * 0.74) / (height * 0.17)) ** 2;
    let rgb = y < height * 0.55 ? mix([46, 66, 92], [222, 186, 140], y / (height * 0.55)) : mix([128, 116, 100], [92, 84, 74], (y / height - 0.55) / 0.45);
    if (far < 1) rgb = far > 0.86 ? [196, 186, 170] : mix([58, 128, 142], [28, 78, 96], Math.sqrt(far) * 0.7 + 0.3 * Math.abs(Math.sin(Math.sqrt(far) * 22)));
    if (word(x, y)) rgb = [250, 246, 236];
    rows.set(rgb, y * (width * 3 + 1) + 1 + x * 3);
  }
  const chunk = (type, data) => {
    const body = Buffer.concat([Buffer.from(type, 'latin1'), data]), out = Buffer.alloc(body.length + 8);
    out.writeUInt32BE(data.length, 0); body.copy(out, 4); out.writeUInt32BE(crc32(body), body.length + 4);
    return out;
  };
  const head = Buffer.alloc(13); head.writeUInt32BE(width, 0); head.writeUInt32BE(height, 4); head.set([8, 2, 0, 0, 0], 8);
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', head), chunk('IDAT', deflateSync(rows, { level: 9 })), chunk('IEND', Buffer.alloc(0))]);
}

let picture;
/** The bytes that belong to a file name: a picture for .png, a page for everything else. */
export function sampleFile(filename, facts) {
  const png = /\.png$/i.test(filename);
  return { filename, mime_type: png ? 'image/png' : 'application/pdf', body: png ? (picture ??= samplePng()) : samplePdf(filename.replace(/\.\w+$/, ''), facts) };
}
