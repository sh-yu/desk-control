interface SongState {
  title: string;
  artist: string;
  album: string;
  art: string;
  artwork: string[];
  playing: boolean;
  position: number;
  duration: number;
  volume: number;
  controls: string[];
}

const playerSelectors: Record<string, string[]> = {
  previous: ['.previous-button', '#previous-button'],
  next: ['.next-button', '#next-button'],
  like: ['ytmusic-like-button-renderer #button-shape-like button', 'ytmusic-like-button-renderer #like-button button', 'tp-yt-paper-icon-button.like'],
  shuffle: ['.shuffle', '#shuffle-button', '.shuffle-button'],
  repeat: ['.repeat', '#repeat-button', '.repeat-button'],
};

function deskPlayerBar(): HTMLElement | null {
  return document.querySelector<HTMLElement>('ytmusic-player-bar');
}

function deskVideo(): HTMLVideoElement | null {
  return document.querySelector<HTMLVideoElement>('video.html5-main-video');
}

function deskTimeline(bar: HTMLElement | null, video: HTMLVideoElement) {
  const slider = bar?.querySelector('#progress-bar');
  const max = slider?.getAttribute('aria-valuemax');
  const now = slider?.getAttribute('aria-valuenow');
  const duration = max ? Number(max) : 0;
  const position = now ? Number(now) : NaN;
  const videoDuration = Number.isFinite(video.duration) ? video.duration : 0;
  if (Number.isFinite(duration) && duration > 0 && position >= 0 && position <= duration) {
    // Continuous playback can append several songs to one media timeline.
    const start = videoDuration - duration;
    const seekOffset = videoDuration <= 0 ? null
      : Math.abs(start) <= 1.5 ? 0
      : start > 0 && Math.abs(video.currentTime - start - position) <= 2 ? start : null;
    return {duration, position, seekOffset};
  }
  return {duration: videoDuration, position: video.currentTime, seekOffset: videoDuration > 0 ? 0 : null};
}

function deskButton(command: string): HTMLElement | null {
  const bar = deskPlayerBar();
  for (const selector of playerSelectors[command] ?? []) {
    const button = bar?.querySelector<HTMLElement>(selector);
    if (button && !button.hasAttribute('disabled') && button.getAttribute('aria-disabled') !== 'true') return button;
  }
  return null;
}

function deskSong(): SongState | null {
  const video = deskVideo();
  const bar = deskPlayerBar();
  const media = navigator.mediaSession?.metadata;
  if (!bar || !video || video.readyState === 0) return null;
  const title = media?.title || bar.querySelector('.title')?.textContent?.trim() || '';
  if (!title) return null;
  const cover = bar.querySelector<HTMLImageElement>('.thumbnail-image-wrapper img, img.image, yt-img-shadow img');
  const artwork = [...new Set([
    ...[...(media?.artwork ?? [])].sort((a, b) =>
      Math.abs((parseInt(a.sizes ?? '', 10) || 384) - 384) -
      Math.abs((parseInt(b.sizes ?? '', 10) || 384) - 384)).map(a => a.src),
    cover?.currentSrc, cover?.src,
  ].filter((value): value is string => typeof value === 'string' &&
    value.startsWith('https://') && value.length <= 2048))].slice(0, 5);
  const artist = media?.artist || bar.querySelector('.byline a')?.textContent?.trim() || '';
  const {duration, position, seekOffset} = deskTimeline(bar, video);
  const controls = ['toggle', 'volume', 'focus', 'search'];
  if (seekOffset !== null && video.seekable.length > 0) controls.push('seek');
  for (const name of Object.keys(playerSelectors)) {
    if (deskButton(name)) controls.push(name);
  }
  return {
    title, artist, album: media?.album ?? '', art: artwork[0] ?? '', artwork,
    playing: !video.paused && !video.ended, position,
    duration, volume: video.muted ? 0 : video.volume, controls,
  };
}

async function deskReport() {
  try {
    await chrome.runtime.sendMessage({kind: 'state', track: deskSong()});
  } catch {
    // Normal when the extension reloads or the Chrome profile closes.
  }
}

async function deskCommand(command: string, value: unknown): Promise<boolean> {
  const video = deskVideo();
  if (!video) return false;
  if (command === 'pause') {
    video.pause();
    return true;
  }
  if (command === 'toggle') {
    if (video.paused) await video.play();
    else video.pause();
    return true;
  }
  if (command === 'seek' && typeof value === 'number' && Number.isFinite(value)) {
    const {duration, seekOffset} = deskTimeline(deskPlayerBar(), video);
    if (seekOffset === null || value < 0 || value > duration) return false;
    const target = Math.min(video.duration, seekOffset + value);
    for (let i = 0; i < video.seekable.length; i++) {
      if (target >= video.seekable.start(i) && target <= video.seekable.end(i)) {
        video.currentTime = target;
        return true;
      }
    }
    return false;
  }
  if (command === 'volume' && typeof value === 'number' && Number.isFinite(value) && value >= 0 && value <= 1) {
    video.volume = value;
    video.muted = false;
    return true;
  }
  const button = deskButton(command);
  if (!button) return false;
  button.click();
  return true;
}

chrome.runtime.onMessage.addListener((message, sender, respond) => {
  if (sender.id !== chrome.runtime.id || message?.kind !== 'command' || typeof message.command !== 'string') return;
  deskCommand(message.command, message.value)
    .then(ok => { respond({ok}); void deskReport(); }, () => respond({ok: false}));
  return true;
});

setInterval(() => void deskReport(), 1200);
document.addEventListener('playing', event => {
  if (event.target === deskVideo()) {
    void chrome.runtime.sendMessage({kind: 'playback-started'}).catch(() => {});
  }
}, true);
for (const event of ['play', 'pause', 'durationchange', 'volumechange', 'seeked']) {
  document.addEventListener(event, () => void deskReport(), true);
}
void deskReport();
