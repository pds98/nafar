// Public Flutter files only. Account data and audio remain in account-scoped stores.
const SHELL='nafar-shell-v1';
const base='/assets/assets/nafar/';
const clips=['ouverture','inclinaison','redressement','descente','assise','retour'].map(n=>base+n+'.mp4');
const photos=['01-ouverture','02-debout','03-inclinaison','04-prosternation','05-assise','misbaha','kok'].map(n=>base+n+'.webp');
self.addEventListener('install',e=>e.waitUntil((async()=>{
  const cache=await caches.open(SHELL);
  const files=['/','/flutter_bootstrap.js','/flutter.js','/main.dart.js','/assets/AssetManifest.bin.json',
    '/assets/FontManifest.json','/canvaskit/chromium/canvaskit.js','/canvaskit/chromium/canvaskit.wasm','/canvaskit/canvaskit.js','/canvaskit/canvaskit.wasm',...photos,...clips];
  await Promise.allSettled(files.map(async path=>{
    const res=await fetch(path,{cache:'reload'});
    if(res.ok && (path==='/' || !res.headers.get('content-type')?.includes('text/html')))await cache.put(path,res);
  }));
  await self.skipWaiting();
})()));
self.addEventListener('activate',e=>e.waitUntil(self.clients.claim()));
async function partial(full,range){
  const match=/^bytes=(\d+)-(\d*)$/.exec(range);
  if(!match)return full;
  const buf=await full.arrayBuffer(),size=buf.byteLength;
  const start=Number(match[1]),end=match[2]?Math.min(Number(match[2]),size-1):size-1;
  if(start>end)return new Response(null,{status:416,headers:{'Content-Range':'bytes */'+size}});
  return new Response(buf.slice(start,end+1),{status:206,headers:{'Content-Type':'video/mp4','Accept-Ranges':'bytes',
    'Content-Length':String(end-start+1),'Content-Range':'bytes '+start+'-'+end+'/'+size}});
}
self.addEventListener('fetch',e=>{
  const r=e.request,url=new URL(r.url);
  if(r.method!=='GET'||url.origin!==self.location.origin||r.headers.has('authorization'))return;
  const path=url.pathname,range=r.headers.get('range');
  if(range&&!clips.includes(path))return;
  const page=r.mode==='navigate'&&path!=='/posture.html';
  if(!page&&!/^\/(assets\/|canvaskit\/|pose\/|icons\/|[\w.-]+\.(js|mjs|wasm|html|png|json)$)/.test(path))return;
  const key=page?'/':path;
  e.respondWith((async()=>{
    const cache=await caches.open(SHELL);
    if(range){
      const full=await cache.match(key);
      if(full?.status===200)return partial(full,range);
      return fetch(r);
    }
    try{
      const res=await fetch(r);
      if(res.ok&&res.status===200&&res.type==='basic'&&!res.redirected&&(!page||path==='/')){
        await cache.put(key,res.clone()).catch(()=>{});
      }
      return res;
    }catch{return await cache.match(key)||Response.error();}
  })());
});
