async function installRules() {
  try {
    const resp = await fetch(chrome.runtime.getURL("rules.json"));
    const rules = await resp.json();
    const existing = await chrome.declarativeNetRequest.getDynamicRules();
    const removeIds = existing.map(r => r.id);
    await chrome.declarativeNetRequest.updateDynamicRules({
      removeRuleIds: removeIds,
      addRules: rules
    });
  } catch (e) {
    console.error("nsfw-search-guard init error:", e);
  }
}
chrome.runtime.onInstalled.addListener(installRules);
chrome.runtime.onStartup.addListener(installRules);
installRules();
