/* efeScore çevrimdışı katmanı: önce ağ, ağ yoksa son kaydedilen veri. */
const SHELL = "efescore-shell-v18", DATA = "efescore-data-v18", IMG = "efescore-img-v18";
const FILES = ["./", "index.html", "icon.svg", "icon.png", "icon-192.png", "icon-512.png", "icon-light.svg", "favicon-koyu.png", "favicon-acik.png", "favicon.ico", "manifest.webmanifest"];
self.addEventListener("install", e=>{
  e.waitUntil(caches.open(SHELL).then(c=>Promise.allSettled(FILES.map(f=>c.add(f)))));
  self.skipWaiting();
});
self.addEventListener("activate", e=>{
  e.waitUntil(caches.keys().then(ks=>Promise.all(ks.filter(k=>![SHELL,DATA,IMG].includes(k)).map(k=>caches.delete(k)))).then(()=>self.clients.claim()));
});
const isApi = u=>u.origin===location.origin ? u.pathname.includes("/api/") : /(^|\.)api\.espn\.com$/.test(u.hostname);
const isImg = u=>/espncdn\.com$|akamaized\.net$/.test(u.hostname);
async function trim(name, max){
  const c = await caches.open(name), ks = await c.keys();
  for (const k of ks.slice(0, Math.max(0, ks.length-max))) await c.delete(k);
}
self.addEventListener("fetch", e=>{
  const req = e.request; if (req.method!=="GET") return;
  const u = new URL(req.url);
  if (isImg(u)){   // logolar: önce önbellek
    e.respondWith(caches.open(IMG).then(async c=>{
      const hit = await c.match(req);
      if (hit && !(hit.type==="opaque" && req.mode!=="no-cors")) return hit;
      const r = await fetch(req); if (r.ok && r.type!=="opaque"){ c.put(req, r.clone()); trim(IMG, 600); } return r;
    }));
    return;
  }
  const api = isApi(u);
  if (!api && u.origin!==location.origin) return;
  const store = api ? DATA : SHELL;
  e.respondWith(fetch(req).then(r=>{
    if (r.ok){ const cp = r.clone(); caches.open(store).then(c=>c.put(req, cp)).then(()=>api && trim(DATA, 500)); }
    return r;
  }).catch(async()=>{
    const hit = await caches.match(req, {ignoreSearch: req.mode==="navigate"}) || (req.mode==="navigate" ? await caches.match("index.html") : null);
    if (!hit) return Response.error();
    if (!api) return hit;
    return new Response(await hit.blob(), {status:200, headers:{"content-type":hit.headers.get("content-type")||"application/json","x-efe-offline":"1"}});
  }));
});

/* Gol bildirimi */
self.addEventListener("push", e=>{
  let d = {}; try{ d = e.data ? e.data.json() : {}; }catch{ d = {title:"efeScore", body: e.data ? e.data.text() : ""}; }
  e.waitUntil(self.registration.showNotification(d.title || "efeScore", {body: d.body || "", tag: d.tag, icon: "icon-192.png", badge: "icon-192.png", data: {url: d.url || "./"}}));
});
self.addEventListener("notificationclick", e=>{
  e.notification.close();
  const url = e.notification.data?.url || "./";
  e.waitUntil(clients.matchAll({type:"window", includeUncontrolled:true}).then(ws=>{
    const w = ws.find(x=>"focus" in x);
    if (w){ w.postMessage({type:"open", url}); return w.focus(); }   // açık pencere: öne getir, sayfa maçı kendisi açar
    return clients.openWindow(url);
  }));
});
