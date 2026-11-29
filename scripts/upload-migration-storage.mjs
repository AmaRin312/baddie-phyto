import fs from 'node:fs/promises';
import path from 'node:path';
import { createClient } from '@supabase/supabase-js';

const projectRef = 'buaosfrmhxooymcqpciv';
const projectUrl = `https://${projectRef}.supabase.co`;
const root = path.resolve('.cache/migration-import');
const storageKey = process.env.SUPABASE_MIGRATION_STORAGE_KEY;
if (!storageKey) throw new Error('The temporary Storage key was not provided.');

if (storageKey.startsWith('eyJ')) {
  const segment = storageKey.split('.')[1];
  let claims;
  try { claims = JSON.parse(Buffer.from(segment, 'base64url').toString('utf8')); }
  catch { throw new Error('The supplied JWT could not be validated locally.'); }
  if (claims.ref && claims.ref !== projectRef) throw new Error('The key belongs to a different Supabase project.');
  if (claims.role && claims.role !== 'service_role') throw new Error('Use the destination project service_role key.');
} else if (!storageKey.startsWith('sb_secret_')) {
  throw new Error('Use the destination project Secret key or legacy service_role key.');
}

const client = createClient(projectUrl, storageKey, {
  auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false }
});
const { data: buckets, error: bucketError } = await client.storage.listBuckets();
if (bucketError) throw new Error(`Could not verify the destination Storage key: ${bucketError.message}`);
const bucketNames = new Set((buckets ?? []).map((bucket) => bucket.name));
for (const name of ['card-images', 'battle-supplies']) {
  if (!bucketNames.has(name)) throw new Error(`Destination bucket is missing: ${name}. Run the database data import first.`);
}

const mapping = JSON.parse(await fs.readFile(path.join(root, 'image-path-map.json'), 'utf8'));
const summary = JSON.parse(await fs.readFile(path.join(root, 'summary.json'), 'utf8'));
if (summary.targetProjectRef !== projectRef || mapping.length !== summary.imageObjects) {
  throw new Error('Prepared migration manifest does not match the approved target or expected image count.');
}

const uploads = [];
const cardRoot = path.join(root, 'card-images');
for (const item of mapping) {
  const destination = item.destination.replaceAll('\\', '/');
  const local = path.resolve(cardRoot, ...destination.split('/'));
  if (!local.startsWith(`${cardRoot}${path.sep}`)) throw new Error('Unsafe image destination path.');
  uploads.push({ bucket: 'card-images', destination, local });
}

async function walk(folder, base = folder) {
  for (const entry of await fs.readdir(folder, { withFileTypes: true })) {
    const local = path.join(folder, entry.name);
    if (entry.isDirectory()) await walk(local, base);
    else uploads.push({ bucket: 'battle-supplies', destination: path.relative(base, local).split(path.sep).join('/'), local });
  }
}
await walk(path.join(root, 'battle-supplies'));
if (uploads.length !== summary.imageObjects + summary.battleSupplyObjects) {
  throw new Error('Prepared upload file count does not match the migration summary.');
}

function contentType(filename) {
  switch (path.extname(filename).toLowerCase()) {
    case '.webp': return 'image/webp';
    case '.png': return 'image/png';
    case '.jpg':
    case '.jpeg': return 'image/jpeg';
    default: throw new Error(`Unexpected image extension: ${path.extname(filename)}`);
  }
}

let next = 0;
let completed = 0;
const concurrency = 3;
async function worker() {
  while (true) {
    const index = next++;
    if (index >= uploads.length) return;
    const item = uploads[index];
    const bytes = await fs.readFile(item.local);
    let lastError;
    for (let attempt = 0; attempt < 4; attempt++) {
      const { error } = await client.storage.from(item.bucket).upload(item.destination, bytes, {
        cacheControl: '3600',
        contentType: contentType(item.destination),
        upsert: true
      });
      if (!error) { lastError = null; break; }
      lastError = error;
      const status = Number(error.statusCode ?? 0);
      if (status && status < 500 && status !== 429) break;
      await new Promise((resolve) => setTimeout(resolve, 500 * (2 ** attempt)));
    }
    if (lastError) throw new Error(`Storage upload failed (${item.bucket}, item ${index + 1}/${uploads.length}): ${lastError.message}`);
    completed++;
    if (completed % 100 === 0 || completed === uploads.length) {
      console.log(`Uploaded ${completed}/${uploads.length}`);
    }
  }
}

console.log(`Uploading ${summary.imageObjects} card images and ${summary.battleSupplyObjects} supply images to project ${projectRef}; concurrency=${concurrency}.`);
const workers = Array.from({ length: concurrency }, () => worker());
const results = await Promise.allSettled(workers);
const failed = results.find((result) => result.status === 'rejected');
if (failed) throw failed.reason;

await fs.writeFile(path.join(root, 'storage-upload-complete.txt'), `${projectRef} ${completed} objects\n`, 'utf8');
console.log(`Storage upload complete: ${completed} objects.`);
