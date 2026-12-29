export interface ExtractedLink {
  label: string;
  url: string;
}

export type MarkdownSegment =
  | { type: 'text'; value: string }
  | { type: 'bold'; value: string }
  | { type: 'link'; label: string; url: string };

export function normalizeUrl(raw?: string): string {
  const u = (raw || '').trim();
  if (!u) return '';
  if (/^https?:\/\//i.test(u)) return u;
  return `https://${u}`;
}

export function extractLinks(text?: string): ExtractedLink[] {
  if (!text) return [];
  const links: ExtractedLink[] = [];
  const seen = new Set<string>();

  const mdRe = /\[([^\]]+)\]\((https?:\/\/[^\s)]+|www\.[^\s)]+)\)/g;
  let m: RegExpExecArray | null;
  while ((m = mdRe.exec(text)) !== null) {
    const url = normalizeUrl(m[2]);
    const key = `${url}|${m[1]}`;
    if (!seen.has(key)) {
      seen.add(key);
      links.push({ label: m[1].trim() || url, url });
    }
  }

  const stripped = text.replace(mdRe, '');
  const bareRe = /(https?:\/\/[^\s<>()]+(?:\([^\s<>()]*\))*)/g;
  while ((m = bareRe.exec(stripped)) !== null) {
    const url = m[1].replace(/[.,;!?，。；！？]+$/, '');
    if (!seen.has(url)) {
      seen.add(url);
      let label = url.replace(/^https?:\/\//i, '');
      if (label.length > 32) label = `${label.slice(0, 30)}…`;
      links.push({ label, url });
    }
  }
  return links;
}

export function parseMarkdownSegments(text?: string): MarkdownSegment[] {
  if (!text) return [];
  const segments: MarkdownSegment[] = [];
  const tokenRe =
    /\[([^\]]+)\]\((https?:\/\/[^\s)]+|www\.[^\s)]+)\)|\*\*([^*]+)\*\*|(https?:\/\/[^\s<]+)/g;
  let lastIdx = 0;
  let m: RegExpExecArray | null;

  while ((m = tokenRe.exec(text)) !== null) {
    if (m.index > lastIdx) {
      segments.push({ type: 'text', value: text.slice(lastIdx, m.index) });
    }
    if (m[1] !== undefined && m[2] !== undefined) {
      segments.push({ type: 'link', label: m[1], url: normalizeUrl(m[2]) });
    } else if (m[3] !== undefined) {
      segments.push({ type: 'bold', value: m[3] });
    } else if (m[4] !== undefined) {
      const cleanUrl = m[4].replace(/[.,;!?，。；！？]+$/, '');
      const tail = m[4].slice(cleanUrl.length);
      segments.push({ type: 'link', label: cleanUrl, url: cleanUrl });
      if (tail) {
        segments.push({ type: 'text', value: tail });
      }
    }
    lastIdx = tokenRe.lastIndex;
  }

  if (lastIdx < text.length) {
    segments.push({ type: 'text', value: text.slice(lastIdx) });
  }
  return segments;
}

export function stripMarkdownForMedia(text?: string): string {
  if (!text) return '';
  return text
    .replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+|www\.[^\s)]+)\)/g, '$1')
    .replace(/\*\*([^*]+)\*\*/g, '$1');
}
