import fs from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';
import sharp from 'sharp';

const [backup, previous, destination] = process.argv.slice(2);
if (!backup || !previous || !destination) throw new Error('Usage: node scripts/prepare-migration-thumbnails.mjs BACKUP PREVIOUS DESTINATION');
const dst = path.resolve(destination);
for (const source of [backup, previous]) {
  const resolved = path.resolve(source);
  if (dst === resolved || dst.startsWith(resolved + path.sep) || resolved.startsWith(dst + path.sep)) throw new Error('Use separate directories');
}
await fs.mkdir(dst, { recursive: true });
const old = JSON.parse(await fs.readFile(path.join(previous, 'manifest.json'), 'utf8'));
const lines = (await fs.readFile(path.join(backup, 'data.sql'), 'utf8')).split(/\r?\n/);
const originals = new Map();
let columns = null;
for (const line of lines) {
  if (line.startsWith('COPY "public"."card_images" ')) {
    columns = line.slice(line.indexOf('(') + 1, line.indexOf(')')).split(',').map(x => x.trim().replaceAll('"', ''));
  } else if (columns && line === '\\.') columns = null;
  else if (columns) {
    const values = line.split('\t');
    const thumbnail = values[columns.indexOf('thumbnail_path')];
    const original = values[columns.indexOf('image_path')];
    if (thumbnail && thumbnail !== '\\N' && thumbnail !== original) originals.set(thumbnail, original);
  }
}
const unique = new Map(), files = [];
let bytes = 0, thumbnails = 0;
for (const item of old.files) {
  const isThumbnail = item.source.includes('/thumbnails/');
  let output;
  if (isThumbnail) {
    const original = originals.get(item.source);
    if (!original) throw new Error('Thumbnail has no original mapping: ' + item.source);
    const input = path.join(backup, 'storage/card-images/card-images', original);
    const metadata = await sharp(input).metadata();
    output = await sharp(input).resize({ width: Math.max(1, Math.round(metadata.width * 0.6)), height: Math.max(1, Math.round(metadata.height * 0.6)), fit: 'inside', withoutEnlargement: true }).webp({ quality: 80, effort: 5 }).toBuffer();
    thumbnails++;
  } else output = await fs.readFile(path.join(previous, item.destination));
  await sharp(output).raw().toBuffer();
  const metadata = await sharp(output).metadata();
  const hash = crypto.createHash('sha256').update(output).digest('hex');
  let target = unique.get(hash);
  if (!target) {
    target = item.destination;
    const full = path.join(dst, target);
    await fs.mkdir(path.dirname(full), { recursive: true });
    await fs.writeFile(full, output, { flag: 'wx' });
    unique.set(hash, target);
    bytes += output.length;
  }
  files.push({ ...item, destination: target, bytes: output.length, sha256: hash, width: metadata.width, height: metadata.height });
  if (files.length % 500 === 0) console.log(JSON.stringify({ processed: files.length, bytes }));
}
const summary = { files: files.length, uniqueFiles: unique.size, thumbnails, originalQuality: 85, thumbnailQuality: 80, thumbnailScale: 0.6, beforeBytes: old.summary.afterBytes, afterBytes: bytes, savedBytes: old.summary.afterBytes - bytes };
await fs.writeFile(path.join(dst, 'manifest.json'), JSON.stringify({ summary, files }, null, 2), { flag: 'wx' });
console.log(JSON.stringify(summary));
