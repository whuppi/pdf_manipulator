// Provokes a panic and a refused allocation in the built module and fails
// unless both were reported.
import { copyFileSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

globalThis.self = globalThis;
let said = [];
globalThis.probeSay = (s) => said.push(`say ${s}`);
globalThis.probeAlloc = (size, pages, grown) => said.push(`alloc ${size} pages ${pages} grown ${grown}`);

const bytes = Buffer.concat([0, 1].map((i) => readFileSync(`web_assets/pdf_manipulator_engine_bg.${i}.wasm`)));
let bad = false;
for (const kind of [1, 2]) {
  const glue = join(tmpdir(), `glue${kind}.mjs`);
  copyFileSync('web_assets/pdf_manipulator_engine.js', glue);
  const engine = await import(pathToFileURL(glue).href);
  engine.initSync({ module: bytes });
  said = [];
  try {
    engine.probe_provoke(kind);
    console.log(`kind ${kind}: returned`);
  } catch (e) {
    console.log(`kind ${kind}: ${e.constructor.name}: ${e.message}`);
  }
  console.log(`kind ${kind} said: ${said.join(' | ').slice(0, 300)}`);
  const wanted = kind === 1 ? /probe panic/ : /alloc \d+ pages \d+ grown -1/;
  if (!said.some((line) => wanted.test(line))) bad = true;
}
process.exit(bad ? 1 : 0);
