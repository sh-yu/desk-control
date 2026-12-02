import {copyFile} from 'node:fs/promises';
for (const [source, destination] of [
  ['manifest.json', 'manifest.json'],
  ['../LICENSE', 'LICENSE'],
  ['../THIRD_PARTY_NOTICES.md', 'THIRD_PARTY_NOTICES.md'],
]) {
  await copyFile(new URL(source, import.meta.url), new URL('./dist/' + destination, import.meta.url));
}
