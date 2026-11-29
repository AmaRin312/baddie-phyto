import fs from 'node:fs/promises';
const source = 'supabase/migrations/20261129000000_restore_migration_schema.sql';
const original = await fs.readFile(source, 'utf8');
// Only remove complete standalone administrative statements. Function bodies,
// policies, constraints and privileges on existing objects remain intact.
const removed = [];
let sql = original.replace(/^CREATE EXTENSION IF NOT EXISTS "(pg_cron|pg_stat_statements|supabase_vault)"[^;]*;\r?\n/gm, line => { removed.push(line.trim()); return ''; });
sql = sql.replace(/^ALTER (?:TYPE|FUNCTION|TABLE|PUBLICATION) [^\r\n]* OWNER TO "postgres";\r?\n/gm, line => { removed.push(line.trim()); return ''; });
sql = sql.replace(/^ALTER DEFAULT PRIVILEGES[^\r\n]*;\r?\n/gm, line => { removed.push(line.trim()); return ''; });
sql = sql.replace(/^COMMENT ON [^\r\n]*;\r?\n/gm, line => { removed.push(line.trim()); return ''; });
// Preserve whitespace within bodies and literals. Do not split on semicolons
// inside quoted SQL or dollar-quoted function definitions.
const statements = [];
let start = 0, quote = null, dollar = null, comment = false;
for (let i = 0; i < sql.length; i++) {
  const c = sql[i], n = sql[i + 1];
  if (comment) { if (c === '\n') comment = false; continue; }
  if (dollar) { if (sql.startsWith(dollar, i)) { i += dollar.length - 1; dollar = null; } continue; }
  if (quote) { if (c === quote) { if (n === quote) i++; else quote = null; } continue; }
  if (c === '-' && n === '-') { comment = true; i++; continue; }
  if (c === "'" || c === '"') { quote = c; continue; }
  if (c === '$') { const m = sql.slice(i).match(/^\$(?:[A-Za-z_][A-Za-z_0-9]*)?\$/); if (m) { dollar = m[0]; i += dollar.length - 1; continue; } }
  if (c === ';') { statements.push(sql.slice(start, i + 1).trim()); start = i + 1; }
}
if (quote || dollar) throw new Error('Unterminated SQL literal');
if (sql.slice(start).trim()) statements.push(sql.slice(start).trim());
await fs.mkdir('.cache/migration-schema-parts', { recursive: true });
let chunks = [], chunk = '';
for (const statement of statements) {
  if (chunk && Buffer.byteLength(chunk + statement) > 16000) { chunks.push(chunk); chunk = ''; }
  chunk += statement + '\n';
}
if (chunk) chunks.push(chunk);
for (let i = 0; i < chunks.length; i++) await fs.writeFile(`.cache/migration-schema-parts/${String(i + 1).padStart(3, '0')}.sql`, chunks[i]);
// Replace the un-applied proposed migration with its reviewed reduced form.
await fs.writeFile(source, '-- Reduced migration: application schema and existing-object security only.\n' + statements.join('\n') + '\n');
await fs.writeFile('.cache/migration-schema-parts/summary.json', JSON.stringify({ removed, chunks: chunks.length, statements: statements.length, bytes: Buffer.byteLength(sql) }, null, 2));
console.log(JSON.stringify({ removedStatements: removed.length, chunks: chunks.length, statements: statements.length, bytes: Buffer.byteLength(sql) }));
