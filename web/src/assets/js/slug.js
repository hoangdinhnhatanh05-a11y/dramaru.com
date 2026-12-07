// Deterministic Russian-to-Latin slugification and SEO text helpers shared by build.mjs and tests.

const RU = {
  а: 'a', б: 'b', в: 'v', г: 'g', д: 'd', е: 'e', ё: 'yo', ж: 'zh', з: 'z', и: 'i', й: 'y', к: 'k',
  л: 'l', м: 'm', н: 'n', о: 'o', п: 'p', р: 'r', с: 's', т: 't', у: 'u', ф: 'f', х: 'kh', ц: 'ts',
  ч: 'ch', ш: 'sh', щ: 'shch', ъ: '', ы: 'y', ь: '', э: 'e', ю: 'yu', я: 'ya',
  і: 'i', ї: 'yi', є: 'ye', ґ: 'g', đ: 'd',
};

export function slugifyRu(text, maxLen = 72) {
  const raw = [...String(text ?? '').toLowerCase()]
    .map((ch) => (ch in RU ? RU[ch] : ch))
    .join('')
    .normalize('NFD')
    .replace(/\p{M}/gu, '')
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '');
  if (raw.length <= maxLen) return raw;
  const cut = raw.slice(0, maxLen).replace(/-+$/, '');
  const lastDash = cut.lastIndexOf('-');
  return lastDash >= Math.floor(maxLen * 0.55) ? cut.slice(0, lastDash) : cut;
}

// Assign collision-free URL slugs deterministically (oldest drama keeps the bare slug).
export function assignDramaSlugs(dramas) {
  const ordered = [...dramas].sort((a, b) => {
    const t = String(a.created_at ?? '').localeCompare(String(b.created_at ?? ''));
    return t !== 0 ? t : String(a.id).localeCompare(String(b.id));
  });
  const used = new Set();
  const byId = new Map();
  for (const d of ordered) {
    let base = slugifyRu(d.title, 72) || `serial-${String(d.id).slice(0, 8)}`;
    let slug = base;
    if (used.has(slug)) {
      slug = `${base}-${String(d.id).slice(0, 6)}`;
    }
    let n = 2;
    while (used.has(slug)) {
      slug = `${base}-${n++}`;
    }
    used.add(slug);
    byId.set(d.id, slug);
  }
  return byId;
}

export function assignGenreSlugs(genres) {
  const used = new Set();
  const byTag = new Map();
  for (const tag of genres) {
    const base = slugifyRu(tag, 56);
    if (!base) continue;
    let slug = base;
    let n = 2;
    while (used.has(slug)) slug = `${base}-${n++}`;
    used.add(slug);
    byTag.set(tag, slug);
  }
  return byTag;
}

export function pluralRu(n, one, few, many) {
  const mod100 = Math.abs(Number(n) || 0) % 100;
  const mod10 = mod100 % 10;
  if (mod100 > 10 && mod100 < 20) return many;
  if (mod10 === 1) return one;
  if (mod10 >= 2 && mod10 <= 4) return few;
  return many;
}

export function truncateMeta(text, maxLen = 158) {
  const clean = String(text ?? '').replace(/\s+/g, ' ').trim();
  if (clean.length <= maxLen) return clean;
  const cut = clean.slice(0, maxLen - 1);
  const space = cut.lastIndexOf(' ');
  const body = space >= Math.floor(maxLen * 0.6) ? cut.slice(0, space) : cut;
  return `${body.replace(/[.,;:!?—-]+$/, '')}…`;
}
