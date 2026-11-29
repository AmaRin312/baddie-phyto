import fs from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';
import sharp from 'sharp';

const [source, destination] = process.argv.slice(2);
if (!source || !destination) throw new Error('Usage: node scripts/prepare-migration-images.mjs SOURCE DESTINATION');
const src = path.resolve(source), dst = path.resolve(destination);
if (dst === src || dst.startsWith(src + path.sep) || src.startsWith(dst + path.sep)) throw new Error('Use separate source and destination directories');
await fs.mkdir(dst, { recursive: true });
const manifest = [];
const canonical = new Map();
let before = 0, after = 0;
async function walk(folder) {
  for (const entry of await fs.readdir(folder, { withFileTypes: true })) {
    const filename = path.join(folder, entry.name);
    if (entry.isDirectory()) { await walk(filename); continue; }
    const relative = path.relative(src, filename).split(path.sep).join('/');
    const original = await fs.readFile(filename);
    before += original.length;
    const thumbnail = relative.split('/').includes('thumbnails');
    const convert = !thumbnail && /\.(png|jpe?g)$/i.test(relative);
    const proposed = convert ? await sharp(original).webp({ quality: 85, effort: 5 }).toBuffer() : original;
    const useWebp = convert && proposed.length < original.length;
    const bytes = useWebp ? proposed : original;
    const target = useWebp ? relative.replace(/\.[^.]+$/, '.webp') : relative;
    const metadata = await sharp(bytes).metadata();
    const oldMetadata = await sharp(original).metadata();
    if (metadata.width !== oldMetadata.width || metadata.height !== oldMetadata.height) throw new Error('Dimensions changed: ' + relative);
    const hash = crypto.createHash('sha256').update(bytes).digest('hex');
    let output = canonical.get(hash);
    if (!output) {
      output = target;
      const full = path.join(dst, output);
      await fs.mkdir(path.dirname(full), { recursive: true });
      await fs.writeFile(full, bytes, { flag: 'wx' });
      canonical.set(hash, output);
      after += bytes.length;
    }
    manifest.push({ source: relative, destination: output, sourceBytes: original.length, bytes: bytes.length, sha256: hash, width: metadata.width, height: metadata.height });
    if (manifest.length % 200 === 0) console.log(JSON.stringify({ processed: manifest.length, before, after }));
  }
}
await walk(src);
const summary = { quality: 85, files: manifest.length, uniqueFiles: canonical.size, beforeBytes: before, afterBytes: after, savedBytes: before - after };
await fs.writeFile(path.join(dst, 'manifest.json'), JSON.stringify({ summary, files: manifest }, null, 2), { flag: 'wx' });
console.log(JSON.stringify(summary));
