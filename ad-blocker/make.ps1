Write-Host "Step 1: Creating all required folders..." -ForegroundColor Cyan
New-Item -ItemType Directory -Force -Path "local-adblocker\raw-lists" | Out-Null
New-Item -ItemType Directory -Force -Path "local-adblocker\scripts" | Out-Null
New-Item -ItemType Directory -Force -Path "local-adblocker\extension\rules" | Out-Null
Write-Host "Folders created successfully!" -ForegroundColor Green

Write-Host "Step 2: Writing project files..." -ForegroundColor Cyan

# 1. package.json
@'
{
  "name": "local-adblocker",
  "version": "1.0.0",
  "type": "module",
  "dependencies": {}
}
'@ | Set-Content -Path "local-adblocker\package.json"

# 2. scripts/convert-lists.js
@'
import fs from 'fs';
import path from 'path';

const RAW_DIR = path.resolve('raw-lists');
const OUT_DIR = path.resolve('extension/rules');

if (!fs.existsSync(OUT_DIR)) {
  fs.mkdirSync(OUT_DIR, { recursive: true });
}

function convertHosts(filename, outname, startId) {
  const filePath = path.join(RAW_DIR, filename);
  if (!fs.existsSync(filePath)) {
    console.log(`Skipping ${filename} (not found in raw-lists/)`);
    return;
  }

  const content = fs.readFileSync(filePath, 'utf8');
  const lines = content.split('\n');
  const rules = [];
  let id = startId;

  for (let line of lines) {
    line = line.trim();
    if (!line || line.startsWith('#')) continue;
    const parts = line.split(/\s+/);
    if (parts.length >= 2) {
      const domain = parts[1];
      if (domain && domain !== 'localhost') {
        rules.push({
          id: id++,
          priority: 1,
          action: { type: "block" },
          condition: {
            urlFilter: `||${domain}^`,
            resourceTypes: ["script", "image", "sub_frame", "xmlhttprequest", "stylesheet"]
          }
        });
      }
    }
  }

  fs.writeFileSync(path.join(OUT_DIR, outname), JSON.stringify(rules, null, 2));
  console.log(`Converted ${filename}: Generated ${rules.length} rules.`);
}

convertHosts('stevenblack-hosts', 'stevenblack.json', 1);
'@ | Set-Content -Path "local-adblocker\scripts\convert-lists.js"

# 3. extension/manifest.json
@'
{
  "manifest_version": 3,
  "name": "Local AdBlocker",
  "version": "1.0",
  "permissions": [
    "declarativeNetRequest",
    "storage",
    "activeTab",
    "scripting"
  ],
  "host_permissions": ["<all_urls>"],
  "declarative_net_request": {
    "rule_resources": [
      {
        "id": "stevenblack_rules",
        "enabled": true,
        "path": "rules/stevenblack.json"
      }
    ]
  },
  "background": {
    "service_worker": "background.js"
  },
  "content_scripts": [
    {
      "matches": ["<all_urls>"],
      "js": ["content.js"],
      "run_at": "document_start"
    }
  ],
  "action": {
    "default_popup": "popup.html"
  }
}
'@ | Set-Content -Path "local-adblocker\extension\manifest.json"

# 4. extension/background.js
@'
chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (message.action === "toggleSite") {
    const domain = message.domain;
    
    chrome.storage.local.get(["pausedSites"], (result) => {
      let pausedSites = result.pausedSites || [];
      const isPaused = pausedSites.includes(domain);

      if (isPaused) {
        pausedSites = pausedSites.filter(site => site !== domain);
        chrome.declarativeNetRequest.updateDynamicRules({
          removeRuleIds: [hashDomain(domain)]
        });
      } else {
        pausedSites.push(domain);
        chrome.declarativeNetRequest.updateDynamicRules({
          addRules: [{
            id: hashDomain(domain),
            priority: 1000,
            action: { type: "allowAllRequests" },
            condition: { requestDomains: [domain] }
          }]
        });
      }

      chrome.storage.local.set({ pausedSites }, () => {
        sendResponse({ paused: !isPaused });
      });
    });
    return true; 
  }
});

function hashDomain(str) {
  let hash = 0;
  for (let i = 0; i < str.length; i++) {
    hash = ((hash << 5) - hash) + str.charCodeAt(i);
    hash |= 0;
  }
  return Math.abs(hash) + 5000;
}
'@ | Set-Content -Path "local-adblocker\extension\background.js"

# 5. extension/content.js
@'
const currentHost = window.location.hostname;

chrome.storage.local.get(["pausedSites"], (result) => {
  const pausedSites = result.pausedSites || [];
  if (pausedSites.includes(currentHost)) return;
  initAdBlocker();
});

function initAdBlocker() {
  const style = document.createElement("style");
  style.textContent = `
    .ad-banner, .adsbygoogle, [id^="google_ads_"], [class*="sponsored-ad"] {
      display: none !important;
    }
  `;
  document.documentElement.appendChild(style);

  setInterval(() => {
    const skipBtn = document.querySelector(".ytp-ad-skip-button, .ytp-skip-ad-button, [class*='skip-ad']");
    if (skipBtn) skipBtn.click();

    const adContainer = document.querySelector(".ad-showing, .ad-interrupting");
    const video = document.querySelector("video");
    if (adContainer && video && isFinite(video.duration)) {
      video.muted = true;
      video.currentTime = video.duration;
    }

    const antiAdblockModals = document.querySelectorAll('[class*="adblock"], [id*="adblock-modal"]');
    antiAdblockModals.forEach(modal => modal.remove());
    document.body.style.overflow = "auto";
  }, 500);
}
'@ | Set-Content -Path "local-adblocker\extension\content.js"

# 6. extension/popup.html
@'
<!DOCTYPE html>
<html>
<head>
  <style>
    body { width: 200px; font-family: sans-serif; padding: 12px; text-align: center; margin: 0; background: #f9f9f9; }
    h3 { font-size: 14px; margin: 0 0 10px 0; color: #333; word-break: break-all; }
    button { width: 100%; padding: 8px; cursor: pointer; background: #0066cc; color: white; border: none; border-radius: 4px; font-weight: bold; }
    button:hover { background: #0052a3; }
  </style>
</head>
<body>
  <h3 id="site-name">Loading...</h3>
  <button id="toggle-btn">Pause on this site</button>
  <script src="popup.js"></script>
</body>
</html>
'@ | Set-Content -Path "local-adblocker\extension\popup.html"

# 7. extension/popup.js
@'
const btn = document.getElementById("toggle-btn");
const siteLabel = document.getElementById("site-name");

chrome.tabs.query({ active: true, currentWindow: true }, (tabs) => {
  const url = new URL(tabs[0].url);
  const domain = url.hostname;
  siteLabel.textContent = domain;

  chrome.storage.local.get(["pausedSites"], (res) => {
    const isPaused = (res.pausedSites || []).includes(domain);
    btn.textContent = isPaused ? "Resume Blocking" : "Pause on this site";
  });

  btn.addEventListener("click", () => {
    chrome.runtime.sendMessage({ action: "toggleSite", domain }, (response) => {
      btn.textContent = response.paused ? "Resume Blocking" : "Pause on this site";
      chrome.tabs.reload(tabs[0].id);
    });
  });
});
'@ | Set-Content -Path "local-adblocker\extension\popup.js"

# 8. LICENSE
@'
MIT License

Copyright (c) 2026

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
'@ | Set-Content -Path "local-adblocker\LICENSE"

# 9. README.md
@'
# Local AdBlocker (Manifest V3)
A lightweight, serverless Chrome extension.
'@ | Set-Content -Path "local-adblocker\README.md"

Write-Host "Setup complete! All folders and files generated successfully." -ForegroundColor Green