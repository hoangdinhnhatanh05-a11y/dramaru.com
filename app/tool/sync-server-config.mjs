// Derive mobile endpoint settings from the same public config used to build the website.
// Only the anon/publishable key is copied. Never read or embed deploy/.env.
import {readFileSync,writeFileSync,existsSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import path from 'node:path';
const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'../..');
const source=path.resolve(root,process.argv[2]??'web/config.prod.json');
const web=JSON.parse(readFileSync(source,'utf8'));
for(const key of ['SITE_URL','SUPABASE_URL']) {
  if(new URL(web[key]).protocol!=='https:')throw new Error(`${key} must use HTTPS`);
}
const key=web.SUPABASE_ANON_KEY;
if(typeof key!=='string'||!key)throw new Error('Missing public key');
if(key.startsWith('sb_secret_'))throw new Error('Only public keys may be bundled');
if(key.split('.').length===3 && JSON.parse(Buffer.from(key.split('.')[1],'base64url')).role!=='anon')throw new Error('Expected anon role');
const common={SUPABASE_URL:web.SUPABASE_URL,SUPABASE_ANON_KEY:key,SITE_URL:web.SITE_URL,
  SUPPORT_EMAIL:web.SUPPORT_EMAIL,PAYMENT_PROVIDER:'tkassa',ENABLE_PURCHASES:'false'};
const reader={IOS_READER_MODE:'true',IOS_ACCOUNT_LINK_URL:'',ENABLE_DAILY_REWARDS:'false',ENABLE_COIN_WALLET:'false'};
const full={ENABLE_DAILY_REWARDS:'true',ENABLE_COIN_WALLET:'true'};
for(const [name,defaults,preserve] of [
  ['prod.json',reader,true],['prod-android.json',full,true],
  // Test builds exercise the same coin-unlock flow on both mobile platforms.
  ['server-ios.json',{...reader,...full,IOS_READER_MODE:'false'},false],['server-android.json',full,false],
]) {
  const file=path.join(root,'app/env',name);
  const previous=preserve&&existsSync(file)?JSON.parse(readFileSync(file,'utf8')):{};
  writeFileSync(file,JSON.stringify({...defaults,...previous,...common},null,2)+'\n');
  console.log(`${name}: ${common.SUPABASE_URL}; purchases disabled`);
}
