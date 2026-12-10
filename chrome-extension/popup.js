const statusPill = document.getElementById('statusPill');
const statusText = document.getElementById('statusText');
const platformBadge = document.getElementById('platformBadge');
const pageTitle = document.getElementById('pageTitle');
const urlInput = document.getElementById('urlInput');
const sendBtn = document.getElementById('sendBtn');
const sendBtnLabel = document.getElementById('sendBtnLabel');
const feedback = document.getElementById('feedback');
const detectedSection = document.getElementById('detectedSection');
const detectedList = document.getElementById('detectedList');

let activeTabId = null;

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

async function refreshDesktopStatus() {
  const res = await chrome.runtime.sendMessage({ type: 'PING_DESKTOP' });
  if (res && res.running) {
    statusPill.className = 'status-pill online';
    statusText.textContent = `Connected v${res.version}`;
  } else {
    statusPill.className = 'status-pill autolaunch';
    statusText.textContent = 'Auto-Launch Ready';
  }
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
    const list = results?.[0]?.result || [];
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
        btn.addEventListener('click', () => triggerSend(mediaUrl));

        row.appendChild(label);
        row.appendChild(btn);
        detectedList.appendChild(row);
      }
    }
  } catch (_) {
    // Ignore on restricted pages like chrome://
  }
}

async function triggerSend(targetUrl) {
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
    tabId: activeTabId
  });
  sendBtn.disabled = false;

  if (res && res.ok) {
    if (res.mode === 'bridge') {
      sendBtnLabel.textContent = 'Sent to VeloGrab ✓';
      showFeedback('Opened in VeloGrab Desktop & started extracting!');
    } else {
      sendBtnLabel.textContent = 'Launching VeloGrab...';
      showFeedback('Launching VeloGrab Desktop with this link...');
    }
    setTimeout(() => {
      sendBtnLabel.textContent = 'Send to VeloGrab Desktop';
    }, 2200);
  } else {
    sendBtnLabel.textContent = 'Send to VeloGrab Desktop';
    showFeedback(res?.error || 'Could not reach VeloGrab Desktop.', true);
  }
}

async function init() {
  refreshDesktopStatus();

  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (tab) {
    activeTabId = tab.id;
    pageTitle.textContent = tab.title || 'Active Browser Tab';
    if (tab.url && /^https?:\/\//i.test(tab.url)) {
      urlInput.value = tab.url;
      platformBadge.textContent = detectPlatform(tab.url);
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
