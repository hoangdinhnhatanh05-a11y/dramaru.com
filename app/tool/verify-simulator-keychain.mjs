// Xcode embeds Simulator entitlements in Mach-O's __TEXT,__entitlements section.
// `codesign -d --entitlements` alone can return an empty dictionary for this target.
import {execFileSync} from 'node:child_process';
import path from 'node:path';

const bundle = process.argv[2];
if (!bundle) throw new Error('Usage: verify-simulator-keychain.mjs <Runner.app>');
const plistValue = (file, key) => execFileSync('plutil', ['-extract', key, 'raw', file], {encoding: 'utf8'}).trim();
const info = path.join(bundle, 'Info.plist');
const executable = path.join(bundle, plistValue(info, 'CFBundleExecutable'));
const bundleId = plistValue(info, 'CFBundleIdentifier');
for (const arch of execFileSync('xcrun', ['lipo', '-archs', executable], {encoding: 'utf8'}).trim().split(/\s+/)) {
  const dump = execFileSync('xcrun', ['otool', '-arch', arch, '-s', '__TEXT', '__entitlements', executable], {encoding: 'utf8'});
  const chunks = [];
  for (const line of dump.split('\n')) {
    const match = line.match(/^[0-9a-f]{8,16}\s+([0-9a-f ]+)$/i);
    if (!match) continue;
    for (const word of match[1].trim().split(/\s+/)) {
      const bytes = Buffer.from(word, 'hex');
      chunks.push(bytes.length === 4 ? bytes.reverse() : bytes);
    }
  }
  const xml = Buffer.concat(chunks).toString('utf8').replace(/\0+$/, '');
  const group = execFileSync('plutil', ['-extract', 'keychain-access-groups.0', 'raw', '-o', '-', '-'], {input: xml, encoding: 'utf8'}).trim();
  if (group !== bundleId && !group.endsWith(`.${bundleId}`)) throw new Error(`Unexpected Keychain group for ${arch}`);
  console.log(`${arch}: Simulator Keychain entitlement verified`);
}
