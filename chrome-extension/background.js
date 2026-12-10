const BRIDGE_BASE = 'http://127.0.0.1:47391';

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
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 700);
  try {
    const resp = await fetch(`${BRIDGE_BASE}/ping`, { signal: controller.signal });
    clearTimeout(timer);
    if (!resp.ok) return { running: false };
    const data = await resp.json();
    return { running: true, version: data.version || '1.0.0' };
  } catch (_) {
    clearTimeout(timer);
    return { running: false };
  }
}

async function flashBadge(text, color) {
  try {
    await chrome.action.setBadgeBackgroundColor({ color });
    await chrome.action.setBadgeText({ text });
    setTimeout(() => {
      chrome.action.setBadgeText({ text: '' }).catch(() => {});
    }, 2600);
  } catch (_) {}
}

/**
 * Triggers Windows custom protocol `velograb://extract?url=...` to auto-launch
 * VeloGrab Desktop when it isn't already running.
 */
async function launchViaProtocol(targetUrl, tabId) {
  const protocolUrl = `velograb://extract?url=${encodeURIComponent(targetUrl)}`;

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

async function sendUrlToDesktop(rawUrl, tabId) {
  const url = (rawUrl || '').trim();
  if (!/^https?:\/\//i.test(url)) {
    await flashBadge('ERR', '#F43F5E');
    return { ok: false, mode: 'invalid', error: 'Only http:// or https:// links can be sent.' };
  }

  // 1. Try instant local HTTP bridge if VeloGrab Desktop is already open
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 800);
  try {
    const resp = await fetch(`${BRIDGE_BASE}/extract`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ url }),
      signal: controller.signal
    });
    clearTimeout(timer);
    if (resp.ok) {
      await flashBadge('OK', '#10B981');
      return { ok: true, mode: 'bridge' };
    }
  } catch (_) {
    clearTimeout(timer);
  }

  // 2. Desktop app is closed -> launch automatically via velograb:// URI protocol
  const launched = await launchViaProtocol(url, tabId);
  if (launched) {
    await flashBadge('GO', '#6366F1');
    return { ok: true, mode: 'protocol' };
  }

  await flashBadge('!', '#F59E0B');
  return { ok: false, mode: 'failed', error: 'Could not reach VeloGrab Desktop.' };
}

chrome.contextMenus.onClicked.addListener(async (info, tab) => {
  let targetUrl = '';
  if (info.menuItemId === 'velograb-send-link' && info.linkUrl) {
    targetUrl = info.linkUrl;
  } else if (info.menuItemId === 'velograb-send-media' && info.srcUrl && /^https?:\/\//i.test(info.srcUrl)) {
    targetUrl = info.srcUrl;
  } else if (info.pageUrl) {
    targetUrl = info.pageUrl;
  } else if (tab && tab.url) {
    targetUrl = tab.url;
  }

  if (targetUrl) {
    await sendUrlToDesktop(targetUrl, tab?.id);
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
    sendUrlToDesktop(msg.url, msg.tabId).then(sendResponse);
    return true;
  }
  return false;
});
