// Firefox tuning for iPad mini 2 (A7, 1 GB RAM) — stable 720p H.264 YouTube
user_pref("browser.sessionhistory.max_total_viewers", 0);
user_pref("general.smoothScroll", false);
// Extra stability/CPU decoding choices
user_pref("media.vp9.enabled", false);
user_pref("media.mp4.enabled", true);
user_pref("media.mediasource.mp4.enabled", true);
user_pref("media.hardware-video-decoding.enabled", false);
user_pref("fission.autostart", false);
user_pref("browser.sessionstore.resume_from_crash", false);

user_pref("network.http.http3.enable", false);
user_pref("media.av1.enabled", false);
user_pref("media.mediasource.webm.enabled", false);
user_pref("gfx.webrender.software", true);
user_pref("dom.ipc.processCount", 1);
user_pref("dom.ipc.processCount.webIsolated", 1);
user_pref("browser.tabs.unloadOnLowMemory", true);
user_pref("browser.cache.disk.enable", false);
user_pref("browser.cache.memory.capacity", 32768);
user_pref("toolkit.cosmeticAnimations.enabled", false);
user_pref("layout.css.devPixelsPerPx", "1.5");
