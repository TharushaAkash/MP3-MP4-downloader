const BRIDGE_BASE = 'http://127.0.0.1:47391';
const MAX_STREAMS_PER_TAB = 15;
const TOKEN_STORAGE_KEY = 'velograb_bridge_token';

async function getStoredAuthToken() {
  try {
    const data = await chrome.storage.local.get(TOKEN_STORAGE_KEY);
    return (data[TOKEN_STORAGE_KEY] || '').trim();
  } catch (_) {
    return '';
  }
}

async function setStoredAuthToken(token) {
  const clean = (token || '').trim();
  try {
    if (!clean) {
      await chrome.storage.local.remove(TOKEN_STORAGE_KEY);
    } else {
      await chrome.storage.local.set({ [TOKEN_STORAGE_KEY]: clean });
    }
  } catch (_) {}
  return clean;
}

// In-memory cache mirrored to chrome.storage.session so captured streams survive MV3 worker sleep
const tabStreams = new Map();

function storageKey(tabId) {
  return `streams_${tabId}`;
}

async function getTabStreams(tabId) {
  if (tabId == null || tabId < 0) return [];
  if (tabStreams.has(tabId)) {
    return tabStreams.get(tabId);
  }
  try {
    const key = storageKey(tabId);
    const data = await chrome.storage.session.get(key);
    const list = Array.isArray(data[key]) ? data[key] : [];
    tabStreams.set(tabId, list);
    return list;
  } catch (_) {
    return [];
  }
}

async function saveTabStreams(tabId, list) {
  tabStreams.set(tabId, list);
  try {
    await chrome.storage.session.set({ [storageKey(tabId)]: list });
  } catch (_) {}
  await updateTabBadge(tabId, list.length);
}

async function clearTabStreams(tabId) {
  if (tabId == null || tabId < 0) return;
  tabStreams.delete(tabId);
  try {
    await chrome.storage.session.remove(storageKey(tabId));
  } catch (_) {}
  await updateTabBadge(tabId, 0);
}

async function updateTabBadge(tabId, count) {
  if (tabId == null || tabId < 0) return;
  try {
    if (count > 0) {
      await chrome.action.setBadgeBackgroundColor({ tabId, color: '#06B6D4' });
      await chrome.action.setBadgeText({ tabId, text: count > 9 ? '9+' : String(count) });
    } else {
      await chrome.action.setBadgeText({ tabId, text: '' });
    }
  } catch (_) {}
}

/**
 * Classifies an outgoing network request URL as a downloadable HD media stream
 * (IDM-style passive capture), skipping segments, ads, previews, and YouTube chunks.
 */
function classifyStreamUrl(rawUrl) {
  if (!rawUrl || !/^https?:\/\//i.test(rawUrl)) return null;
  const lower = rawUrl.toLowerCase();

  // Skip local bridge, YouTube internal videoplayback chunks, ads, trackers, and static assets
  if (
    lower.includes('127.0.0.1') ||
    lower.includes('localhost') ||
    lower.includes('googlevideo.com') ||
    lower.includes('youtube.com/api/') ||
    lower.includes('doubleclick.net') ||
    lower.includes('googlesyndication') ||
    lower.includes('google-analytics') ||
    lower.includes('adservice') ||
    lower.includes('vast') ||
    lower.includes('vpaid') ||
    lower.includes('/ads/') ||
    lower.includes('preview') ||
    lower.includes('storyboard') ||
    lower.includes('sprite') ||
    lower.includes('thumb') ||
    lower.includes('teaser')
  ) {
    return null;
  }

  // Strip query string when inspecting file extensions
  const cleanPath = lower.split('?')[0].split('#')[0];

  // Skip individual media segments (.ts, .m4s, .vtt, images, scripts, css)
  if (
    /\.(ts|m4s|m4f|m4v|fmp4|cmfv|cmfa|vtt|srt|jpg|jpeg|png|webp|gif|svg|ico|css|js|woff2?|ttf|json|xml)(\/|$)/.test(
      cleanPath
    ) ||
    /\/(seg|segment|frag|chunk|init)[_-]?\d+/i.test(cleanPath)
  ) {
    return null;
  }

  // Extract resolution hint if present in URL
  let qualityHint = '';
  const qMatch = lower.match(/(?:^|[^0-9])(2160p?|1440p?|1080p?|720p?|480p?|360p?|4k)(?:[^a-z0-9]|$)/i);
  if (qMatch) {
    const token = qMatch[1].toUpperCase();
    qualityHint = token === '4K' || token.startsWith('2160')
      ? '4K'
      : token.endsWith('P')
      ? token.toLowerCase()
      : `${token.toLowerCase()}p`;
  }

  // 1. HLS playlists (.m3u8)
  if (cleanPath.includes('.m3u8') || lower.includes('.m3u8?') || lower.includes('format=m3u8')) {
    const isMaster =
      /master|manifest|playlist|index|multi|hls_master/i.test(cleanPath) && !qualityHint;
    return {
      kind: isMaster ? 'HLS MASTER' : 'HLS',
      priority: isMaster ? 100 : 80,
      qualityHint
    };
  }

  // 2. MPEG-DASH manifests (.mpd)
  if (cleanPath.endsWith('.mpd') || lower.includes('.mpd?')) {
    return {
      kind: 'DASH',
      priority: 90,
      qualityHint
    };
  }

  // 3. Direct MP4 / WebM / CDN video endpoints (including /get_file/ & HTML5 HLS query endpoints)
  if (
    cleanPath.endsWith('.mp4') ||
    cleanPath.includes('.mp4/') ||
    lower.includes('.mp4?') ||
    cleanPath.endsWith('.webm') ||
    cleanPath.endsWith('.mov') ||
    lower.includes('/get_file/')
  ) {
    const isMultiRes = lower.includes('res=') && lower.includes(',');
    return {
      kind: isMultiRes ? 'HLS MASTER' : 'MP4',
      priority: isMultiRes ? 95 : 65,
      qualityHint: isMultiRes ? 'HD' : qualityHint
    };
  }

  return null;
}

function buildStreamLabel(rawUrl) {
  try {
    const u = new URL(rawUrl);
    const host = u.hostname.replace(/^www\./, '');
    const segments = u.pathname.split('/').filter(Boolean);
    const tail = segments.length > 0 ? segments[segments.length - 1] : '';
    return tail ? `${host} / ${tail}` : host;
  } catch (_) {
    return rawUrl;
  }
}

// Passive IDM-style network stream sniffer (never blocks or alters browser requests)
chrome.webRequest.onBeforeSendHeaders.addListener(
  (details) => {
    if (details.tabId == null || details.tabId < 0) return;
    const classified = classifyStreamUrl(details.url);
    if (!classified) return;

    let referer = details.initiator || '';
    let userAgent = '';
    if (Array.isArray(details.requestHeaders)) {
      for (const h of details.requestHeaders) {
        const name = (h.name || '').toLowerCase();
        if (name === 'referer' && h.value) referer = h.value;
        if (name === 'user-agent' && h.value) userAgent = h.value;
      }
    }

    (async () => {
      const existing = await getTabStreams(details.tabId);
      if (existing.some((item) => item.url === details.url)) {
        return;
      }

      const entry = {
        url: details.url,
        kind: classified.kind,
        priority: classified.priority,
        qualityHint: classified.qualityHint,
        label: buildStreamLabel(details.url),
        referer,
        userAgent,
        ts: Date.now()
      };

      const next = [entry, ...existing]
        .sort((a, b) => (b.priority || 0) - (a.priority || 0) || b.ts - a.ts)
        .slice(0, MAX_STREAMS_PER_TAB);

      await saveTabStreams(details.tabId, next);
    })();
  },
  { urls: ['<all_urls>'] },
  ['requestHeaders', 'extraHeaders']
);

chrome.tabs.onUpdated.addListener((tabId, changeInfo) => {
  if (changeInfo.status === 'loading' && changeInfo.url) {
    clearTabStreams(tabId);
  }
});

chrome.tabs.onRemoved.addListener((tabId) => {
  clearTabStreams(tabId);
});

function createContextMenus() {
  chrome.contextMenus.removeAll(() => {
    chrome.contextMenus.create({
      id: 'velograb-send-page',
      title: 'Download this page with VeloGrab',
      contexts: ['page']
    });
    chrome.contextMenus.create({
      id: 'velograb-send-link',
      title: 'Send link to VeloGrab Desktop',
      contexts: ['link']
    });
    chrome.contextMenus.create({
      id: 'velograb-send-media',
      title: 'Download video/audio with VeloGrab',
      contexts: ['video', 'audio']
    });
  });
}

chrome.runtime.onInstalled.addListener(createContextMenus);
chrome.runtime.onStartup.addListener(createContextMenus);

async function pingDesktopApp() {
  const token = await getStoredAuthToken();
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 750);
  try {
    const headers = {};
    if (token) headers['X-VeloGrab-Token'] = token;
    const resp = await fetch(`${BRIDGE_BASE}/ping`, {
      headers,
      signal: controller.signal
    });
    clearTimeout(timer);
    if (!resp.ok) return { running: false, authenticated: false };
    const data = await resp.json();
    return {
      running: true,
      version: data.version || '1.0.0',
      authenticated: data.authenticated === true
    };
  } catch (_) {
    clearTimeout(timer);
    return { running: false, authenticated: false };
  }
}

async function flashBadge(text, color, tabId) {
  try {
    const target = tabId != null && tabId >= 0 ? { tabId } : {};
    await chrome.action.setBadgeBackgroundColor({ ...target, color });
    await chrome.action.setBadgeText({ ...target, text });
    setTimeout(async () => {
      if (tabId != null && tabId >= 0) {
        const list = await getTabStreams(tabId);
        await updateTabBadge(tabId, list.length);
      } else {
        chrome.action.setBadgeText({ text: '' }).catch(() => {});
      }
    }, 2400);
  } catch (_) {}
}

/**
 * Triggers Windows custom protocol `velograb://extract?url=...&referer=...` to auto-launch
 * VeloGrab Desktop when it isn't already running.
 */
async function launchViaProtocol(targetUrl, tabId, opts = {}) {
  const params = new URLSearchParams();
  params.set('url', targetUrl);
  if (opts.referer) params.set('referer', opts.referer);
  if (opts.title) params.set('title', opts.title);
  const protocolUrl = `velograb://extract?${params.toString()}`;

  if (tabId) {
    try {
      await chrome.scripting.executeScript({
        target: { tabId },
        func: (uri) => {
          const a = document.createElement('a');
          a.href = uri;
          a.style.display = 'none';
          document.body.appendChild(a);
          a.click();
          setTimeout(() => a.remove(), 500);
        },
        args: [protocolUrl]
      });
      return true;
    } catch (_) {
      // Fallback below if active tab is restricted (e.g. chrome://)
    }
  }

  try {
    const tab = await chrome.tabs.create({ url: protocolUrl, active: false });
    setTimeout(() => {
      if (tab && tab.id) {
        chrome.tabs.remove(tab.id).catch(() => {});
      }
    }, 1800);
    return true;
  } catch (_) {
    return false;
  }
}

async function sendUrlToDesktop(rawUrl, tabId, opts = {}) {
  const url = (rawUrl || '').trim();
  if (!/^https?:\/\//i.test(url)) {
    await flashBadge('ERR', '#F43F5E', tabId);
    return { ok: false, mode: 'invalid', error: 'Only http:// or https:// links can be sent.' };
  }

  const payload = { url };
  if (opts.referer) payload.referer = opts.referer;
  if (opts.userAgent) payload.userAgent = opts.userAgent;
  if (opts.title) payload.title = opts.title;

  // 1. Try instant local HTTP bridge if VeloGrab Desktop is already open
  const token = await getStoredAuthToken();
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 900);
  try {
    const headers = { 'Content-Type': 'application/json' };
    if (token) headers['X-VeloGrab-Token'] = token;
    const resp = await fetch(`${BRIDGE_BASE}/extract`, {
      method: 'POST',
      headers,
      body: JSON.stringify(payload),
      signal: controller.signal
    });
    clearTimeout(timer);
    if (resp.ok) {
      await flashBadge('OK', '#10B981', tabId);
      return { ok: true, mode: 'bridge' };
    }
    if (resp.status === 401) {
      await flashBadge('KEY', '#F59E0B', tabId);
      return {
        ok: false,
        mode: 'unauthorized',
        error: 'Auth token required. Copy your token from VeloGrab Desktop → Settings and paste it in the extension.'
      };
    }
    if (resp.status === 429) {
      await flashBadge('WAIT', '#F59E0B', tabId);
      return {
        ok: false,
        mode: 'rate_limited',
        error: 'Rate limit exceeded. Please wait a second and try again.'
      };
    }
    if (resp.status === 400 || resp.status === 403 || resp.status === 413) {
      const errData = await resp.json().catch(() => ({}));
      await flashBadge('ERR', '#F43F5E', tabId);
      return {
        ok: false,
        mode: 'rejected',
        error: errData.error || `Request rejected (HTTP ${resp.status}).`
      };
    }
  } catch (_) {
    clearTimeout(timer);
  }

  // 2. Desktop app is closed -> launch automatically via velograb:// URI protocol
  const launched = await launchViaProtocol(url, tabId, opts);
  if (launched) {
    await flashBadge('GO', '#6366F1', tabId);
    return { ok: true, mode: 'protocol' };
  }

  await flashBadge('!', '#F59E0B', tabId);
  return { ok: false, mode: 'failed', error: 'Could not reach VeloGrab Desktop.' };
}

chrome.contextMenus.onClicked.addListener(async (info, tab) => {
  let targetUrl = '';
  const opts = {};
  if (info.menuItemId === 'velograb-send-link' && info.linkUrl) {
    targetUrl = info.linkUrl;
  } else if (info.menuItemId === 'velograb-send-media' && info.srcUrl && /^https?:\/\//i.test(info.srcUrl)) {
    targetUrl = info.srcUrl;
    if (info.pageUrl) opts.referer = info.pageUrl;
    if (tab?.title) opts.title = tab.title;
  } else if (info.pageUrl) {
    targetUrl = info.pageUrl;
  } else if (tab && tab.url) {
    targetUrl = tab.url;
  }

  if (targetUrl) {
    await sendUrlToDesktop(targetUrl, tab?.id, opts);
  }
});

chrome.commands.onCommand.addListener(async (command) => {
  if (command !== 'send-current-tab') return;
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (tab && tab.url) {
    await sendUrlToDesktop(tab.url, tab.id);
  }
});

chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
  if (msg?.type === 'PING_DESKTOP') {
    pingDesktopApp().then(sendResponse);
    return true;
  }
  if (msg?.type === 'SEND_URL') {
    sendUrlToDesktop(msg.url, msg.tabId, {
      referer: msg.referer,
      userAgent: msg.userAgent,
      title: msg.title
    }).then(sendResponse);
    return true;
  }
  if (msg?.type === 'GET_TAB_STREAMS') {
    getTabStreams(msg.tabId).then((streams) => sendResponse({ streams }));
    return true;
  }
  if (msg?.type === 'CLEAR_TAB_STREAMS') {
    clearTabStreams(msg.tabId).then(() => sendResponse({ ok: true }));
    return true;
  }
  if (msg?.type === 'GET_AUTH_TOKEN') {
    getStoredAuthToken().then((token) => sendResponse({ token }));
    return true;
  }
  if (msg?.type === 'SET_AUTH_TOKEN') {
    setStoredAuthToken(msg.token).then(async () => {
      const status = await pingDesktopApp();
      sendResponse({ ok: true, status });
    });
    return true;
  }
  return false;
});
