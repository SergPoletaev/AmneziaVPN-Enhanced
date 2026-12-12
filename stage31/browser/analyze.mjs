// Offline comparison of explicit normal-browser captures. No network or settings changes.
import {readFileSync,statSync} from "node:fs";
import {pathToFileURL} from "node:url";
export function analyze(rows) {
  const phases=["baseline","full_tunnel","direct_exceptions","reconnected"];
  const verdicts=["works","partial","blocked","failed","not_rated"];
  const hostOk=h=>typeof h==="string"&&h.length<=253&&/^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(h)&&!/\.(localhost|local|lan|internal|home|test|invalid|onion|corp)$/.test(h);
  if(!Array.isArray(rows)||!rows.length||rows.length>400)throw Error("Expected 1–400 observations");
  const sites=new Map();
  let invalid=0;
  for(const row of rows){
    if(!row||row.schema!==1||row.kind!=="browser_observation"||!hostOk(row.site)||!phases.includes(row.phase)||!verdicts.includes(row.verdict)||!Array.isArray(row.resources)||row.resources.length>300){invalid++;continue;}
    const hosts=new Map();
    let valid=true;
    for(const g of row.resources){
      if(!g||!hostOk(g.host)||!Number.isSafeInteger(g.count)||g.count<1||!Number.isSafeInteger(g.http_errors)||g.http_errors<0||g.http_errors>g.count||!Number.isSafeInteger(g.status_unknown)||g.status_unknown<0||g.status_unknown>g.count||g.http_errors+g.status_unknown>g.count){valid=false;break;}
      const h=hosts.get(g.host)||{count:0,http_errors:0,status_unknown:0};
      h.count+=g.count;h.http_errors+=g.http_errors;h.status_unknown+=g.status_unknown;hosts.set(g.host,h);
    }
    if(!valid){invalid++;continue;}
    if(!sites.has(row.site))sites.set(row.site,new Map());
    const p=sites.get(row.site);
    if(!p.has(row.phase))p.set(row.phase,[]);
    p.get(row.phase).push({verdict:row.verdict,hosts,limited:!Number.isSafeInteger(row.hidden_resources)||!Number.isSafeInteger(row.overflow_resources)||row.hidden_resources!==0||row.overflow_resources!==0});
  }
  if(invalid)throw Error(`${invalid} invalid observations; no partial comparison`);
  const result=[];
  for(const [site,p] of [...sites.entries()].sort((a,b)=>a[0].localeCompare(b[0]))){
    const base=p.get("baseline")||[];
    for(const phase of phases.slice(1)){
      const next=p.get(phase)||[];
      const out={site,phase,baseline_samples:base.length,phase_samples:next.length,baseline_verdicts:base.map(x=>x.verdict),phase_verdicts:next.map(x=>x.verdict),comparison:"unavailable",not_observed:[],newly_observed:[],observed_http_errors:[]};
      if(base.length&&next.length){
        const union=list=>new Set(list.flatMap(x=>[...x.hosts.keys()]));
        const a=union(base),b=union(next);
        out.comparison=base.every(x=>x.verdict==="works"&&!x.limited)&&next.every(x=>!x.limited)?"baseline_works":"limited_baseline_or_capture";
        out.not_observed=[...a].filter(x=>!b.has(x)).sort();
        out.newly_observed=[...b].filter(x=>!a.has(x)).sort();
        out.observed_http_errors=[...b].filter(h=>next.some(x=>(x.hosts.get(h)?.http_errors||0)>0)).sort();
      }
      result.push(out);
    }
  }
  return {schema:1,kind:"dependency_comparison",observations:rows.length,limitations:"Observed host differences only; not proof of blocked requests, DNS failures, route, IP or causality. Cache, dynamic content, anti-bot, incomplete Resource Timing and differing page actions may affect results. Never automatically add these hosts to direct rules.",comparisons:result};
}
if(process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href){
  try{
    if(process.argv.length!==3)throw Error("Usage: node analyze.mjs observations.jsonl");
    const path=process.argv[2];
    if(statSync(path).size>4*1024*1024)throw Error("Report exceeds 4 MiB");
    const data=readFileSync(path,"utf8");
    if(Buffer.byteLength(data,"utf8")>4*1024*1024)throw Error("Report exceeds 4 MiB");
    const lines=data.replace(/^\uFEFF/,"").split(/\r?\n/).filter(l=>l.trim());
    if(lines.length>400||lines.some(l=>Buffer.byteLength(l,"utf8")>262144))throw Error("Report limit");
    console.log(JSON.stringify(analyze(lines.map(l=>JSON.parse(l))),null,2));
  }catch(e){console.error(e.message);process.exitCode=1;}
}
