// Runs only after explicit capture in the active tab, in an isolated world.
export function capturePage() {
  function publicHost(value) {
    try {
      const u = new URL(value);
      const h = u.hostname.toLowerCase().replace(/\.$/,"");
      if (!["http:","https:"].includes(u.protocol) || !h.includes(".") ||
          h.includes(":") || /^[\d.]+$/.test(h) ||
          /\.(localhost|local|lan|internal|home|test|invalid|onion|corp)$/.test(h)) return null;
      return h;
    } catch { return null; }
  }
  const site=publicHost(location.href);
  if(!site) return {error:"unsupported_host"};
  const n=performance.getEntriesByType("navigation")[0];
  const number=v=>Number.isFinite(v)&&v>=0?Math.round(v):null;
  const groups=new Map();
  let hidden=0,overflow=0;
  const entries=performance.getEntriesByType("resource");
  for(const e of entries){
    const h=publicHost(e.name);
    if(!h){hidden++;continue;}
    const type=["img","script","css","link","fetch","xmlhttprequest","iframe","video","audio","font","beacon"].includes(e.initiatorType)?e.initiatorType:"other";
    const k=h+"|"+type;
    if(!groups.has(k)){
      if(groups.size>=300){overflow++;continue;}
      groups.set(k,{host:h,type,count:0,status_unknown:0,http_errors:0,status_2xx:0,duration_max_ms:0});
    }
    const g=groups.get(k);g.count++;
    const status=e.responseStatus;
    if(!Number.isInteger(status)||status===0)g.status_unknown++;
    else if(status>=400)g.http_errors++;
    else if(status>=200&&status<300)g.status_2xx++;
    g.duration_max_ms=Math.max(g.duration_max_ms,number(e.duration)||0);
  }
  const images=Array.from(document.images);
  return {schema:1,kind:"browser_observation",site,ready_state:document.readyState,
    navigation:n?{load_ms:n.loadEventEnd>0?number(n.loadEventEnd):null,dom_ms:n.domContentLoadedEventEnd>0?number(n.domContentLoadedEventEnd):null,document_status:n.responseStatus>0?n.responseStatus:null}:null,
    resources_observed:entries.length,hidden_resources:hidden,overflow_resources:overflow,
    resources:Array.from(groups.values()),images:{total:images.length,complete:images.filter(i=>i.complete).length,decoded:images.filter(i=>i.complete&&i.naturalWidth>0).length},
    limitations:"Resource Timing entries only; opaque status and timing, missing or pending resources, cache, and buffer limits are not evidence of successful load."};
}
export function normalizeHosts(text){
  const out=[];
  for(const raw of text.split(/\s+/).filter(Boolean)){
    try{
      const u=new URL(raw.includes("://")?raw:"https://"+raw);
      const h=u.hostname.toLowerCase();
      if(u.protocol!=="https:"||u.username||u.password||u.port||u.pathname!=="/"||u.search||u.hash||!h.includes(".")||h.includes(":")||/^[\d.]+$/.test(h)||/\.(local|localhost|lan|internal|home|test|invalid|onion|corp)$/.test(h))throw Error();
      if(!out.includes(h))out.push(h);
    }catch{throw Error("Укажите публичные HTTPS-хосты без пути, IP или параметров: "+raw.slice(0,80));}
  }
  if(!out.length||out.length>100)throw Error("Нужно от 1 до 100 хостов");
  return out;
}
