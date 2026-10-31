// Playback links and resume positions shared by the catalog and player.
export function watchUrl(id, ep = 1, { resume = false } = {}) {
  const order = Number(ep);
  return `/watch/?id=${encodeURIComponent(id)}&ep=${Number.isInteger(order) && order > 0 ? order : 1}${resume ? '&resume=1' : ''}`;
}

export function resumeTarget(progress, episodes, fallback = 1) {
  const order = Number(progress?.episode_number);
  const saved = episodes.find((e) => e.order === order);
  const seconds = Number(progress?.position_seconds);
  return {
    episode: saved?.order ?? episodes.find((e) => e.order === fallback)?.order ?? episodes[0]?.order,
    seconds: saved && Number.isFinite(seconds) ? Math.max(0, Math.min(86400, seconds)) : 0,
  };
}

export function resumeSeconds(seconds, duration) {
  if (!Number.isFinite(seconds) || seconds <= 0) return 0;
  // A completed episode starts again instead of immediately ending on return.
  if (Number.isFinite(duration) && duration > 0 && seconds >= duration - 1) return 0;
  return Math.min(seconds, 86400);
}
