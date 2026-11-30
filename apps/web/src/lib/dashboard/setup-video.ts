/**
 * Guided-setup video sources.
 *
 * Configured through `NEXT_PUBLIC_SETUP_VIDEOS`, a JSON map of topic id → URL
 * (plus an optional `default`), e.g.
 *   {"default":"https://youtu.be/abc","whatsapp":"https://www.loom.com/share/xyz"}
 * No URL for a topic means no player is rendered for it — the card says so
 * rather than showing a dead frame.
 *
 * ⚠️ Only a fixed set of hosts is turned into an iframe, and the iframe `src`
 * is REBUILT from a parsed id, never the pasted string. An env value is
 * trusted input, but "any URL becomes a frame on the dashboard origin" is a
 * footgun for whoever edits it next.
 */
export type VideoSource =
  | { kind: 'iframe'; src: string }
  | { kind: 'file'; src: string };

export function parseSetupVideo(raw: string | undefined | null): VideoSource | null {
  if (!raw) return null;
  let url: URL;
  try {
    url = new URL(raw.trim());
  } catch {
    return null;
  }
  if (url.protocol !== 'https:') return null;
  const host = url.hostname.replace(/^www\./, '');

  if (host === 'youtu.be') {
    const id = url.pathname.slice(1);
    return /^[\w-]{6,20}$/.test(id)
      ? { kind: 'iframe', src: `https://www.youtube-nocookie.com/embed/${id}` }
      : null;
  }
  if (host === 'youtube.com' || host === 'youtube-nocookie.com') {
    const id = url.pathname.startsWith('/embed/')
      ? url.pathname.slice('/embed/'.length)
      : url.searchParams.get('v');
    return id && /^[\w-]{6,20}$/.test(id)
      ? { kind: 'iframe', src: `https://www.youtube-nocookie.com/embed/${id}` }
      : null;
  }
  if (host === 'vimeo.com' || host === 'player.vimeo.com') {
    const id = url.pathname.split('/').filter(Boolean).pop();
    return id && /^\d+$/.test(id)
      ? { kind: 'iframe', src: `https://player.vimeo.com/video/${id}` }
      : null;
  }
  if (host === 'loom.com') {
    const m = url.pathname.match(/^\/(?:share|embed)\/([a-f0-9]{16,40})/i);
    return m ? { kind: 'iframe', src: `https://www.loom.com/embed/${m[1]}` } : null;
  }
  if (/\.(mp4|webm)$/i.test(url.pathname)) {
    return { kind: 'file', src: url.toString() };
  }
  return null;
}

export function setupVideoFor(
  topic: string,
  rawMap: string | undefined = process.env.NEXT_PUBLIC_SETUP_VIDEOS,
): VideoSource | null {
  if (!rawMap) return null;
  let map: Record<string, unknown>;
  try {
    const parsed = JSON.parse(rawMap);
    if (!parsed || typeof parsed !== 'object') return null;
    map = parsed as Record<string, unknown>;
  } catch {
    return null;
  }
  const pick = (k: string) => (typeof map[k] === 'string' ? (map[k] as string) : null);
  return parseSetupVideo(pick(topic) ?? pick('default'));
}
