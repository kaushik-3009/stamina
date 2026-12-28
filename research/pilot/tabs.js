// Browser-specific endpoint, credential and expiry are prepended locally.
// No tabs permission, page access, URLs, titles, cookies or content scripts.
function numericTabs(tabs) {
    return tabs.filter(t => t.incognito === false && Number.isSafeInteger(t.id) &&
        Number.isSafeInteger(t.windowId) && Number.isSafeInteger(t.index) &&
        typeof t.active === "boolean" && t.id >= 0 && t.windowId >= 0 && t.index >= 0)
        .map(t => [t.windowId, t.id, t.index + 1, t.active]);
}

const api = globalThis.browser || globalThis.chrome;
let pending = false;
async function update() {
    if (Date.now() >= expires) {
        await api.alarms.clear("pilot");
        return;
    }
    if (pending) return;
    pending = true;
    try {
        const rows = numericTabs(await api.tabs.query({}));
        if (Date.now() < expires) {
            await fetch(endpoint, {method: "POST", redirect: "error", credentials: "omit",
                body: JSON.stringify([credential, rows])});
        }
    } catch (_) {
        // A missing local collector is not a reason to persist or retry tab data.
    } finally { pending = false; }
}
for (const event of ["onActivated", "onCreated", "onRemoved", "onMoved", "onAttached", "onDetached"]) {
    api.tabs[event].addListener(update);
}
api.alarms.onAlarm.addListener(update);
if (Date.now() < expires) {
    api.alarms.create("pilot", {periodInMinutes: 1});
    update();
}
