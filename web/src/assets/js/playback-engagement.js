// Count elapsed playback, never seek distance, paused time or buffering.
export class PlaybackEngagement {
  played = 0;
  counted = false;
  previous = null;
  sample(position, at, playing, speed = 1) {
    const old = this.previous;
    this.previous = { position, at, playing };
    if (old?.playing && playing && speed > 0) {
      const media = position - old.position;
      const wall = (at - old.at) / 1000;
      if (media > 0 && wall > 0 && media <= wall * speed + 0.25) {
        this.played += Math.min(media / speed, wall);
      }
    }
    if (!this.counted && this.played >= 5) { this.counted = true; return true; }
    return false;
  }
  discontinuity() { this.previous = null; }
}
