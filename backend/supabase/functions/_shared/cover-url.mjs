// CDN cache keys include v. Replacing a cover therefore never reuses the old
// cached object in the app, browser or CDN.
/** @param {string} base @param {string} key @param {string} version */
export function publicCoverUrl(base, key, version) {
  const url = new URL(`${base.replace(/\/+$/, '')}/${key}`);
  url.searchParams.set('v', version);
  return url.toString();
}
