const statusPill = document.getElementById('statusPill');
const statusText = document.getElementById('statusText');
const tokenToggleBtn = document.getElementById('tokenToggleBtn');
const tokenCard = document.getElementById('tokenCard');
const tokenInput = document.getElementById('tokenInput');
const saveTokenBtn = document.getElementById('saveTokenBtn');
const tokenFeedback = document.getElementById('tokenFeedback');
const platformBadge = document.getElementById('platformBadge');
const pageTitle = document.getElementById('pageTitle');
const urlInput = document.getElementById('urlInput');
const sendBtn = document.getElementById('sendBtn');
const sendBtnLabel = document.getElementById('sendBtnLabel');
const feedback = document.getElementById('feedback');
const streamsSection = document.getElementById('streamsSection');
const streamsCount = document.getElementById('streamsCount');
const streamsList = document.getElementById('streamsList');
const clearStreamsBtn = document.getElementById('clearStreamsBtn');
const detectedSection = document.getElementById('detectedSection');
const detectedList = document.getElementById('detectedList');

let activeTabId = null;
let activeTabUrl = '';
let activeTabTitle = '';
const capturedUrlsSet = new Set();

function detectPlatform(url) {
  try {
    const u = new URL(url);
    const h = u.hostname.toLowerCase();
    if (h.includes('youtube.com') || h === 'youtu.be') {
      if (u.pathname.includes('/playlist') || (u.searchParams.get('list') || '').startsWith('PL')) {
        return 'YouTube Playlist';
      }
      return 'YouTube';
    }
    if (h.includes('facebook.com') || h.includes('fb.watch')) return 'Facebook';
    if (h.includes('instagram.com')) return 'Instagram';
    if (h.includes('tiktok.com')) return 'TikTok';
    if (h.includes('twitter.com') || h === 'x.com') return 'X / Twitter';
    if (h.includes('vimeo.com')) return 'Vimeo';
    if (h.includes('soundcloud.com')) return 'SoundCloud';
    return h.replace(/^www\./, '');
  } catch (_) {
    return 'Web Page';
  }
}

function showFeedback(text, isError = false) {
  feedback.textContent = text;
  feedback.className = `feedback ${isError ? 'error' : 'success'}`;
}

function showTokenFeedback(text, isError = false) {
  tokenFeedback.textContent = text;
  tokenFeedback.className = `feedback ${isError ? 'error' : 'success'}`;
}

function applyDesktopStatus(res) {
  if (res && res.running) {
    if (res.authenticated) {
      statusPill.className = 'status-pill online';
      statusText.textContent = `Verified v${res.version}`;
      tokenCard.classList.add('hidden');
    } else {
      statusPill.className = 'status-pill autolaunch';
      statusText.textContent = 'Pair Token';
      tokenCard.classList.remove('hidden');
    }
  } else {
    statusPill.className = 'status-pill autolaunch';
    statusText.textContent = 'Auto-Launch Ready';
  }
}

async function refreshDesktopStatus() {
  const res = await chrome.runtime.sendMessage({ type: 'PING_DESKTOP' });
  applyDesktopStatus(res);
}

async function loadStoredTokenIntoInput() {
  const res = await chrome.runtime.sendMessage({ type: 'GET_AUTH_TOKEN' });
  if (res && res.token) {
    tokenInput.value = res.token;
  }
}

tokenToggleBtn.addEventListener('click', () => {
  tokenCard.classList.toggle('hidden');
  tokenFeedback.classList.add('hidden');
});

saveTokenBtn.addEventListener('click', async () => {
  const val = tokenInput.value.trim();
  if (val.length < 16) {
    showTokenFeedback('Paste the full token from VeloGrab Desktop Settings.', true);
    return;
  }
  saveTokenBtn.disabled = true;
  saveTokenBtn.textContent = '...';
  const res = await chrome.runtime.sendMessage({ type: 'SET_AUTH_TOKEN', token: val });
  saveTokenBtn.disabled = false;
  saveTokenBtn.textContent = 'Pair';

  if (res?.status?.running && res?.status?.authenticated) {
    applyDesktopStatus(res.status);
    showFeedback('Paired securely with VeloGrab Desktop ✓');
  } else if (res?.status?.running) {
    showTokenFeedback('Token rejected (401). Copy the latest token from Desktop Settings.', true);
  } else {
    showTokenFeedback('Token saved! Open VeloGrab Desktop to verify connection.');
  }
});

async function loadCapturedStreams(tabId) {
  capturedUrlsSet.clear();
  try {
    const res = await chrome.runtime.sendMessage({ type: 'GET_TAB_STREAMS', tabId });
    const streams = Array.isArray(res?.streams) ? res.streams : [];
    streamsList.innerHTML = '';

    if (streams.length === 0) {
      streamsSection.classList.add('hidden');
      return;
    }

    streamsSection.classList.remove('hidden');
    streamsCount.textContent = String(streams.length);

    for (const s of streams) {
      capturedUrlsSet.add(s.url);

      const row = document.createElement('div');
      row.className = 'detected-item';

      const meta = document.createElement('div');
      meta.className = 'stream-meta';

      const badges = document.createElement('div');
      badges.className = 'stream-badges';

      const kindPill = document.createElement('span');
      const kindLower = (s.kind || 'HLS').toLowerCase();
      kindPill.className =
        'kind-pill' +
        (kindLower.includes('master') ? ' master' : kindLower === 'mp4' ? ' mp4' : '');
      kindPill.textContent = s.kind || 'HLS';
      badges.appendChild(kindPill);

      if (s.qualityHint) {
        const qPill = document.createElement('span');
        qPill.className = 'quality-pill';
        qPill.textContent = s.qualityHint;
        badges.appendChild(qPill);
      }

      const label = document.createElement('span');
      label.className = 'detected-url';
      label.textContent = s.label || s.url;
      label.title = s.url;

      meta.appendChild(badges);
      meta.appendChild(label);

      const btn = document.createElement('button');
      btn.className = 'mini-btn grab';
      btn.textContent = 'Grab HD';
      btn.addEventListener('click', () =>
        triggerSend(s.url, {
          referer: s.referer || activeTabUrl,
          userAgent: s.userAgent || navigator.userAgent,
          title: activeTabTitle
        })
      );

      row.appendChild(meta);
      row.appendChild(btn);
      streamsList.appendChild(row);
    }
  } catch (_) {}
}

async function scanPageForDirectVideos(tabId) {
  try {
    const results = await chrome.scripting.executeScript({
      target: { tabId },
      func: () => {
        const urls = new Set();
        document.querySelectorAll('video, video source').forEach((el) => {
          const src = el.src || el.getAttribute('src') || '';
          if (/^https?:\/\//i.test(src)) urls.add(src);
        });
        return Array.from(urls).slice(0, 4);
      }
    });
    const list = (results?.[0]?.result || []).filter((u) => !capturedUrlsSet.has(u));
    if (list.length > 0) {
      detectedSection.classList.remove('hidden');
      detectedList.innerHTML = '';
      for (const mediaUrl of list) {
        const row = document.createElement('div');
        row.className = 'detected-item';

        const label = document.createElement('span');
        label.className = 'detected-url';
        label.textContent = mediaUrl;
        label.title = mediaUrl;

        const btn = document.createElement('button');
        btn.className = 'mini-btn';
        btn.textContent = 'Send';
        btn.addEventListener('click', () =>
          triggerSend(mediaUrl, {
            referer: activeTabUrl,
            userAgent: navigator.userAgent,
            title: activeTabTitle
          })
        );

        row.appendChild(label);
        row.appendChild(btn);
        detectedList.appendChild(row);
      }
    }
  } catch (_) {
    // Ignore on restricted pages like chrome://
  }
}

async function triggerSend(targetUrl, opts = {}) {
  const url = (targetUrl || urlInput.value || '').trim();
  if (!/^https?:\/\//i.test(url)) {
    showFeedback('Please enter a valid http:// or https:// URL.', true);
    return;
  }

  sendBtn.disabled = true;
  sendBtnLabel.textContent = 'Sending...';
  const res = await chrome.runtime.sendMessage({
    type: 'SEND_URL',
    url,
    tabId: activeTabId,
    referer: opts.referer || '',
    userAgent: opts.userAgent || '',
    title: opts.title || ''
  });
  sendBtn.disabled = false;

  if (res && res.ok) {
    if (res.mode === 'bridge') {
      sendBtnLabel.textContent = 'Sent to VeloGrab ✓';
      showFeedback(
        opts.referer
          ? 'HD stream + browser headers sent to VeloGrab Desktop!'
          : 'Opened in VeloGrab Desktop & started extracting!'
      );
    } else {
      sendBtnLabel.textContent = 'Launching VeloGrab...';
      showFeedback('Launching VeloGrab Desktop with this link...');
    }
    setTimeout(() => {
      sendBtnLabel.textContent = 'Send Page to VeloGrab Desktop';
    }, 2200);
  } else {
    sendBtnLabel.textContent = 'Send Page to VeloGrab Desktop';
    if (res?.mode === 'unauthorized') {
      tokenCard.classList.remove('hidden');
    }
    showFeedback(res?.error || 'Could not reach VeloGrab Desktop.', true);
  }
}

clearStreamsBtn.addEventListener('click', async () => {
  if (activeTabId == null) return;
  await chrome.runtime.sendMessage({ type: 'CLEAR_TAB_STREAMS', tabId: activeTabId });
  streamsSection.classList.add('hidden');
  streamsList.innerHTML = '';
  capturedUrlsSet.clear();
});

async function init() {
  await loadStoredTokenIntoInput();
  refreshDesktopStatus();

  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (tab) {
    activeTabId = tab.id;
    activeTabUrl = tab.url || '';
    activeTabTitle = tab.title || '';
    pageTitle.textContent = tab.title || 'Active Browser Tab';
    if (tab.url && /^https?:\/\//i.test(tab.url)) {
      urlInput.value = tab.url;
      platformBadge.textContent = detectPlatform(tab.url);
      await loadCapturedStreams(tab.id);
      scanPageForDirectVideos(tab.id);
    } else {
      platformBadge.textContent = 'Browser Page';
      sendBtn.disabled = true;
      showFeedback('Open a video page or paste a link above.', true);
    }
  }
}

urlInput.addEventListener('input', () => {
  const v = urlInput.value.trim();
  const valid = /^https?:\/\//i.test(v);
  sendBtn.disabled = !valid;
  if (valid) {
    platformBadge.textContent = detectPlatform(v);
    feedback.classList.add('hidden');
  }
});

sendBtn.addEventListener('click', () => triggerSend(urlInput.value));
init();
