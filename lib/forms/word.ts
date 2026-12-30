/**
 * Blank forms as a Word file, one A4 page for each form, in the layout of the Volume 18 package.
 * A Word file is a zip of XML parts. The parts are few and small, so they are stored uncompressed
 * and written here, without a library.
 */
export type WordForm = {
  code: string; title: string; grp: string; startedBy: string; reviewedBy: string; control: string | null; filing: string | null;
  fields: Array<{ label: string; type: string; required: boolean; hint?: string; choices?: string[] | null }>;
};

const GREEN = '012813', BRONZE = '87642C', HEAD = 'E4EFE8', LABEL = 'F4F6F4', LINE = 'C3CFC7', MUTED = '4A5A50';
// characters XML 1.0 does not allow are dropped, the rest is escaped
const esc = (s: string) => s.replace(/[^\t\n\r\u0020-\uD7FF\uE000-\uFFFD]/g, '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

type Run = { size?: number; bold?: boolean; color?: string };
const run = (text: string, o: Run = {}) => `<w:r><w:rPr>${o.bold ? '<w:b/>' : ''}<w:color w:val="${o.color ?? '12211A'}"/><w:sz w:val="${o.size ?? 18}"/><w:szCs w:val="${o.size ?? 18}"/></w:rPr><w:t xml:space="preserve">${esc(text)}</w:t></w:r>`;
const para = (runs: string, o: { style?: string; after?: number; before?: number; breakBefore?: boolean } = {}) =>
  `<w:p><w:pPr>${o.style ? `<w:pStyle w:val="${o.style}"/>` : ''}${o.breakBefore ? '<w:pageBreakBefore/>' : ''}<w:spacing w:before="${o.before ?? 0}" w:after="${o.after ?? 60}" w:line="240" w:lineRule="auto"/></w:pPr>${runs}</w:p>`;

const WIDTH = 9866, LEFT = 3400;
const cell = (width: number, inner: string, fill?: string) => `<w:tc><w:tcPr><w:tcW w:w="${width}" w:type="dxa"/>${fill ? `<w:shd w:val="clear" w:color="auto" w:fill="${fill}"/>` : ''}<w:vAlign w:val="center"/></w:tcPr>${inner}</w:tc>`;
function table(head: [string, string], rows: Array<{ label: string; need?: boolean; hint?: string; value?: string; tall?: boolean }>, height: number) {
  const line = (cells: string, h: number, header = false) => `<w:tr><w:trPr><w:cantSplit/><w:trHeight w:val="${h}" w:hRule="atLeast"/>${header ? '<w:tblHeader/>' : ''}</w:trPr>${cells}</w:tr>`;
  const border = ['top', 'left', 'bottom', 'right', 'insideH', 'insideV'].map((b) => `<w:${b} w:val="single" w:sz="4" w:space="0" w:color="${LINE}"/>`).join('');
  return `<w:tbl><w:tblPr><w:tblW w:w="${WIDTH}" w:type="dxa"/><w:tblBorders>${border}</w:tblBorders><w:tblLayout w:type="fixed"/><w:tblCellMar><w:left w:w="110" w:type="dxa"/><w:right w:w="110" w:type="dxa"/></w:tblCellMar></w:tblPr><w:tblGrid><w:gridCol w:w="${LEFT}"/><w:gridCol w:w="${WIDTH - LEFT}"/></w:tblGrid>${
    line(cell(LEFT, para(run(head[0], { bold: true, size: 17, color: GREEN }), { after: 0 }), HEAD) + cell(WIDTH - LEFT, para(run(head[1], { size: 16, color: MUTED }), { after: 0 }), HEAD), 300, true)}${
    rows.map((r) => line(cell(LEFT, para(run(r.label, { bold: true, size: 17 }) + (r.need ? run(' *', { bold: true, size: 17, color: BRONZE }) : '') + (r.hint ? run(`  ${r.hint}`, { size: 14, color: MUTED }) : ''), { after: 0 }), LABEL)
      + cell(WIDTH - LEFT, para(r.value ? run(r.value, { size: 17 }) : '', { after: 0 })), r.tall ? Math.round(height * 1.7) : height)).join('')}</w:tbl>`;
}

function page(f: WordForm, first: boolean) {
  // the longest form has fifteen fields: rows get lower as they get more, so each form stays on its page
  const memos = f.fields.filter((x) => x.type === 'memo').length, height = Math.max(330, Math.min(520, Math.floor(7600 / (f.fields.length + memos * 0.7 + 1))));
  return para(run(`${f.code}  /  ${f.grp.toUpperCase()}`, { bold: true, size: 16, color: BRONZE }), { after: 20, breakBefore: !first })
    + para(run(f.title, { bold: true, size: 34, color: GREEN }), { style: 'Heading1', after: 40 })
    + para(run(`Started by ${f.startedBy}  •  Review: ${f.reviewedBy}${f.filing ? `  •  Filed under ${f.filing}` : ''}`, { size: 17, color: MUTED }), { after: 40 })
    + (f.control ? para(run(f.control, { size: 18 }), { after: 120 }) : '')
    + table(['Record details', '* needed to complete the form'], [{ label: 'Record ID  /  Scope reference', need: true }, { label: 'Owner  /  Record date', need: true }, { label: 'Evidence reference  /  Revision' }], 380)
    + para('', { after: 40 })
    + table(['Entry', 'Write the answer, or mark one choice'], f.fields.map((x) => ({
      label: x.label, need: x.required, hint: x.hint, tall: x.type === 'memo', value: x.type === 'choice' && x.choices?.length ? x.choices.map((c) => `\u2610 ${c}`).join('     ') : undefined,
    })), height)
    + para('', { after: 40 })
    + table(['Follow-up', 'What happens next'], [{ label: 'Next owner  /  Follow-up time' }, { label: 'Notes or missing evidence', tall: true }, { label: 'Decision receipt  /  Reviewer  /  Date' }], 380)
    + para(run('Blank form only. Decisions are recorded in the platform. Repeat line records under the same parent reference.', { size: 14, color: MUTED }), { before: 80, after: 0 });
}

const NS = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';
const XML = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';

export function wordFile(forms: WordForm[], title: string): Uint8Array<ArrayBuffer> {
  const body = forms.map((f, i) => page(f, i === 0)).join('');
  return zip([
    ['[Content_Types].xml', `${XML}<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/><Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/><Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/></Types>`],
    ['_rels/.rels', `${XML}<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/></Relationships>`],
    ['docProps/core.xml', `${XML}<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>${esc(title)}</dc:title><dc:creator>Luxurycon</dc:creator></cp:coreProperties>`],
    ['word/_rels/document.xml.rels', `${XML}<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer1.xml"/></Relationships>`],
    ['word/styles.xml', `${XML}<w:styles ${NS}><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Calibri" w:eastAsia="Calibri"/><w:sz w:val="18"/><w:lang w:val="en-US"/></w:rPr></w:rPrDefault></w:docDefaults><w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style><w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:outlineLvl w:val="0"/></w:pPr></w:style></w:styles>`],
    ['word/footer1.xml', `${XML}<w:ftr ${NS}>${para(run('LUXURY CON  •  Controlled form, Volume 18', { size: 14, color: MUTED }), { after: 0 })}</w:ftr>`],
    ['word/document.xml', `${XML}<w:document ${NS}><w:body>${body}<w:sectPr><w:footerReference w:type="default" r:id="rId2"/><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="850" w:right="1020" w:bottom="850" w:left="1020" w:header="400" w:footer="400" w:gutter="0"/></w:sectPr></w:body></w:document>`],
  ]);
}

const CRC = Array.from({ length: 256 }, (_, n) => { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; return c >>> 0; });
function crc32(b: Uint8Array) { let c = 0xffffffff; for (const x of b) c = CRC[(c ^ x) & 0xff] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; }

/** A zip file whose entries are stored as they are. */
function zip(entries: Array<[name: string, text: string]>): Uint8Array<ArrayBuffer> {
  const enc = new TextEncoder(), parts: Uint8Array[] = [], central: Uint8Array[] = [];
  let at = 0;
  for (const [name, text] of entries) {
    const n = enc.encode(name), data = enc.encode(text), crc = crc32(data);
    // version, flags (names are UTF-8), stored, time 0, date 1 January 1980, checksum, sizes, name length, no extra
    const shared = (v: DataView, o: number) => { v.setUint16(o, 20, true); v.setUint16(o + 2, 0x0800, true); v.setUint16(o + 8, 0x21, true); v.setUint32(o + 10, crc, true); v.setUint32(o + 14, data.length, true); v.setUint32(o + 18, data.length, true); v.setUint16(o + 22, n.length, true); };
    const local = new Uint8Array(30 + n.length), l = new DataView(local.buffer);
    l.setUint32(0, 0x04034b50, true); shared(l, 4); local.set(n, 30);
    const dir = new Uint8Array(46 + n.length), c = new DataView(dir.buffer);
    c.setUint32(0, 0x02014b50, true); c.setUint16(4, 20, true); shared(c, 6); c.setUint32(42, at, true); dir.set(n, 46);
    parts.push(local, data); central.push(dir);
    at += local.length + data.length;
  }
  const size = central.reduce((s, x) => s + x.length, 0), end = new Uint8Array(22), e = new DataView(end.buffer);
  e.setUint32(0, 0x06054b50, true); e.setUint16(8, entries.length, true); e.setUint16(10, entries.length, true); e.setUint32(12, size, true); e.setUint32(16, at, true);
  const out = new Uint8Array(at + size + 22);
  let o = 0;
  for (const p of [...parts, ...central, end]) { out.set(p, o); o += p.length; }
  return out;
}
