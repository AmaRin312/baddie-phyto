import fs from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';

const [backupArg, imageArg] = process.argv.slice(2);
if (!backupArg || !imageArg) {
  throw new Error('Usage: node scripts/prepare-migration-data.mjs BACKUP_ROOT COMPRESSED_IMAGE_ROOT');
}

const backup = path.resolve(backupArg);
const imageRoot = path.resolve(imageArg);
const output = path.resolve('.cache/migration-import');
const cardImageOutput = path.join(output, 'card-images');
const supplyOutput = path.join(output, 'battle-supplies');
const dataPath = path.join(backup, 'data.sql');
const manifestPath = path.join(imageRoot, 'manifest.json');
await fs.access(dataPath);
await fs.access(manifestPath);
await fs.mkdir(output, { recursive: true });

const allow = new Set([
  'auth.users', 'auth.identities',
  'public.abilities', 'public.baddie_phyto_user_settings', 'public.battle_supplies',
  'public.battle_supply_settings', 'public.card_abilities', 'public.card_images',
  'public.cards', 'public.card_printings', 'public.card_products', 'public.card_sets',
  'public.deck_cards', 'public.decks', 'public.flags', 'public.profiles',
  'public.site_supply_settings'
]);

const imageManifest = JSON.parse(await fs.readFile(manifestPath, 'utf8'));
const pathMap = new Map();
const usedDestinationPaths = new Set();
const uploadFiles = [];
let duplicateDestinationCount = 0;
for (const item of imageManifest.files) {
  let destination = item.destination;
  if (usedDestinationPaths.has(destination)) {
    duplicateDestinationCount++;
    const extension = path.posix.extname(item.source);
    const stem = item.source.slice(0, item.source.length - extension.length);
    destination = `${stem}${/\.(png|jpe?g)$/i.test(extension) ? '.webp' : extension}`;
    let suffix = 1;
    while (usedDestinationPaths.has(destination)) {
      destination = `${stem}-copy-${suffix++}${/\.(png|jpe?g)$/i.test(extension) ? '.webp' : extension}`;
    }
  }
  usedDestinationPaths.add(destination);
  pathMap.set(item.source, destination);
  uploadFiles.push({ source: item.source, storedAt: item.destination, destination, bytes: item.bytes, sha256: item.sha256 });
}

async function copyVerified(storedAt, destinationRelative, expectedBytes, expectedHash) {
  const source = path.join(imageRoot, ...storedAt.split('/'));
  const data = await fs.readFile(source);
  const hash = crypto.createHash('sha256').update(data).digest('hex');
  if (data.length !== expectedBytes || hash !== expectedHash) {
    throw new Error(`Compressed image verification failed: ${storedAt}`);
  }
  const destination = path.join(cardImageOutput, ...destinationRelative.split('/'));
  await fs.mkdir(path.dirname(destination), { recursive: true });
  await fs.writeFile(destination, data);
}

for (const file of uploadFiles) {
  await copyVerified(file.storedAt, file.destination, file.bytes, file.sha256);
}

function copyHeader(line) {
  const match = line.match(/^COPY "([^"]+)"\."([^"]+)" \((.*)\) FROM stdin;$/);
  if (!match) return null;
  return {
    table: `${match[1]}.${match[2]}`,
    columns: [...match[3].matchAll(/"([^"]+)"/g)].map((entry) => entry[1])
  };
}

const sourceLines = (await fs.readFile(dataPath, 'utf8')).split(/\r?\n/);
const sql = [];
const counts = {};
const supplyImagePaths = [];
sql.push('BEGIN;');
sql.push(`insert into storage.buckets (id, name, public, allowed_mime_types)
values ('card-images', 'card-images', true, array['image/png', 'image/jpeg', 'image/webp'])
on conflict (id) do update set public = excluded.public, allowed_mime_types = excluded.allowed_mime_types;`);
sql.push(`insert into storage.buckets (id, name, public)
values ('battle-supplies', 'battle-supplies', true)
on conflict (id) do update set public = excluded.public;`);
sql.push(`drop policy if exists "public can view card image objects" on storage.objects;
create policy "public can view card image objects" on storage.objects for select to anon, authenticated using (bucket_id = 'card-images');
drop policy if exists "users can upload card image objects" on storage.objects;
create policy "users can upload card image objects" on storage.objects for insert to authenticated with check (bucket_id = 'card-images' and (storage.foldername(name))[1] = (select auth.uid())::text);
drop policy if exists "users can update own card image objects" on storage.objects;
create policy "users can update own card image objects" on storage.objects for update to authenticated using (bucket_id = 'card-images' and (storage.foldername(name))[1] = (select auth.uid())::text) with check (bucket_id = 'card-images' and (storage.foldername(name))[1] = (select auth.uid())::text);
drop policy if exists "users can delete own card image objects" on storage.objects;
create policy "users can delete own card image objects" on storage.objects for delete to authenticated using (bucket_id = 'card-images' and (storage.foldername(name))[1] = (select auth.uid())::text);
drop policy if exists "public can read battle supply images" on storage.objects;
create policy "public can read battle supply images" on storage.objects for select to public using (bucket_id = 'battle-supplies');
drop policy if exists "users can upload own battle supply images" on storage.objects;
create policy "users can upload own battle supply images" on storage.objects for insert to authenticated with check (bucket_id = 'battle-supplies' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists "users can update own battle supply images" on storage.objects;
create policy "users can update own battle supply images" on storage.objects for update to authenticated using (bucket_id = 'battle-supplies' and (storage.foldername(name))[1] = auth.uid()::text) with check (bucket_id = 'battle-supplies' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists "users can delete own battle supply images" on storage.objects;
create policy "users can delete own battle supply images" on storage.objects for delete to authenticated using (bucket_id = 'battle-supplies' and (storage.foldername(name))[1] = auth.uid()::text);`);

let header = null;
let rows = [];
function flushCopy() {
  if (!header || !allow.has(header.table)) return;
  const columnIndexes = new Map(header.columns.map((column, index) => [column, index]));
  for (let index = 0; index < rows.length; index++) {
    const fields = rows[index].split('\t');
    if (header.table === 'public.card_images') {
      for (const column of ['image_path', 'thumbnail_path']) {
        const position = columnIndexes.get(column);
        if (position === undefined || fields[position] === '\\N') continue;
        const mapped = pathMap.get(fields[position]);
        if (!mapped) throw new Error(`Image path is missing from manifest in card_images.${column}`);
        fields[position] = mapped;
      }
      rows[index] = fields.join('\t');
    }
    if (header.table === 'public.battle_supplies') {
      const position = columnIndexes.get('image_path');
      supplyImagePaths.push(fields[position]);
    }
  }
  sql.push(`COPY "${header.table.replace('.', '"."')}" (${header.columns.map((column) => `"${column}"`).join(', ')}) FROM stdin;`);
  sql.push(...rows, '\\.');
  counts[header.table] = rows.length;
}
for (const line of sourceLines) {
  if (!header) {
    const found = copyHeader(line);
    if (found) { header = found; rows = []; }
    continue;
  }
  if (line === '\\.') {
    flushCopy();
    header = null;
    rows = [];
    continue;
  }
  rows.push(line);
}

sql.push(`insert into public.battle_rooms (room_id, name, status) values
('bf-room-1', '対戦ルーム1', 'waiting'), ('bf-room-2', '対戦ルーム2', 'waiting'),
('bf-room-3', '対戦ルーム3', 'waiting'), ('bf-room-4', '対戦ルーム4', 'waiting'),
('bf-room-5', '対戦ルーム5', 'waiting') on conflict (room_id) do nothing;`);
sql.push('COMMIT;');

const migrationSql = path.join(output, 'migration-data.sql');
await fs.writeFile(migrationSql, `${sql.join('\n')}\n`, 'utf8');

const supplySource = path.join(backup, 'storage', 'battle-supplies', 'battle-supplies');
await fs.access(supplySource);
for (const objectPath of supplyImagePaths) {
  await fs.access(path.join(supplySource, ...objectPath.split('/'))).catch(() => {
    throw new Error(`Supply image is missing from backup: ${path.basename(objectPath)}`);
  });
}
await fs.mkdir(supplyOutput, { recursive: true });
async function copyTree(source, destination) {
  for (const entry of await fs.readdir(source, { withFileTypes: true })) {
    const from = path.join(source, entry.name);
    const to = path.join(destination, entry.name);
    if (entry.isDirectory()) { await fs.mkdir(to, { recursive: true }); await copyTree(from, to); }
    else { await fs.mkdir(path.dirname(to), { recursive: true }); await fs.copyFile(from, to); }
  }
}
await copyTree(supplySource, supplyOutput);

const summary = {
  targetProjectRef: 'buaosfrmhxooymcqpciv',
  tables: counts,
  imageObjects: uploadFiles.length,
  imageBytes: uploadFiles.reduce((sum, file) => sum + file.bytes, 0),
  duplicateContentPathsRestored: duplicateDestinationCount,
  battleSupplyObjects: 0,
  excludedTables: ['auth.sessions', 'auth.refresh_tokens', 'auth.audit_log_entries', 'public.battle_rooms (reseeded empty)', 'public.battle_states', 'public.battle_player_states', 'public.battle_ability_notifications', 'public.card_import_logs', 'public.site_update_announcements', 'storage.objects (created by Storage upload)']
};
async function countFiles(folder) {
  let count = 0;
  for (const entry of await fs.readdir(folder, { withFileTypes: true })) {
    if (entry.isDirectory()) count += await countFiles(path.join(folder, entry.name));
    else count++;
  }
  return count;
}
summary.battleSupplyObjects = await countFiles(supplyOutput);
await fs.writeFile(path.join(output, 'summary.json'), `${JSON.stringify(summary, null, 2)}\n`);
await fs.writeFile(path.join(output, 'image-path-map.json'), `${JSON.stringify(uploadFiles.map(({ source, destination }) => ({ source, destination })), null, 2)}\n`);
console.log(JSON.stringify({ output: migrationSql, tables: counts, imageObjects: summary.imageObjects, imageBytes: summary.imageBytes, battleSupplyObjects: summary.battleSupplyObjects }, null, 2));
