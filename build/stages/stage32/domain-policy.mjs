// Offline Xray route-policy compiler. Not a runnable Xray config.
export function compileDomainPolicy(direct, vpnOnly) {
  const normalize=(value)=>{
    if(typeof value!=="string"||value.length>255)throw Error("Invalid domain rule");
    let s=value.trim().toLowerCase();
    if(s.endsWith("."))s=s.slice(0,-1);
    // Known Cyrillic TLD; other IDNs must be canonical ACE from the client.
    if(s==="рф")s="xn--p1ai";else if(s.endsWith(".рф"))s=s.slice(0,-2)+"xn--p1ai";
    let suffix=s.startsWith("*.");
    if(suffix)s=s.slice(2);
    else if(s.startsWith(".")){suffix=true;s=s.slice(1);}
    const parts=s.split(".");
    if(s.length>253||(!suffix&&parts.length<2)||parts.some(x=>!/^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(x))||!/^[a-z]/.test(parts.at(-1))||["localhost","local","lan","internal","home","test","invalid","onion","corp"].includes(parts.at(-1)))throw Error("Invalid or unsupported domain rule: "+value.slice(0,80));
    if(suffix&&parts.length===1&&!["ru","su","xn--p1ai"].includes(s))throw Error("Unsupported whole-zone rule");
    return {suffix,host:s};
  };
  const collect=values=>{
    if(!Array.isArray(values)||values.length>50000)throw Error("Invalid rule list or limit exceeded");
    const entries=new Map();
    for(const value of values){const r=normalize(value);entries.set((r.suffix?"*.":"")+r.host,r);}
    return [...entries.values()].sort((a,b)=>Number(a.suffix)-Number(b.suffix)||(a.host<b.host?-1:a.host>b.host?1:0));
  };
  const directRules=collect(direct),vpnRules=collect(vpnOnly);
  const exact=r=>r.suffix?"domain:"+r.host:"full:"+r.host;
  const rules=[];
  // VPN exceptions override all direct rules, regardless of specificity.
  for(const [entries,tag] of [[vpnRules,"vopren-vpn"],[directRules,"vopren-direct"]]){
    for(let i=0;i<entries.length;i+=512)rules.push({type:"field",inboundTag:["vopren-tun-socks"],domain:entries.slice(i,i+512).map(exact),outboundTag:tag});
  }
  rules.push({type:"field",inboundTag:["vopren-tun-socks"],network:"tcp,udp",outboundTag:"vopren-vpn"});
  return {schema:1,kind:"vopren-domain-policy-plan",deployable:false,domainStrategy:"AsIs",sniffing:{enabled:true,destOverride:["http","tls","quic"],routeOnly:true},rules,limitations:["Rule plan only; outbound bindings, DNS, firewall and engine compatibility are not established.","Suffix rules include apex; unknown destinations stay in VPN.","No IP/CIDR, implicit CDN additions or app-level rules in this prototype."]};
}
export function simulatePolicy(plan, host){
  if(typeof host!=="string")return "vopren-vpn";
  host=host.trim().toLowerCase().replace(/\.$/,"");
  if(host.endsWith(".рф"))host=host.slice(0,-2)+"xn--p1ai";
  const labels=host.split(".");
  if(host.length>253||labels.length<2||labels.some(x=>!/^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(x))||!/^[a-z]/.test(labels.at(-1)))return "vopren-vpn";
  for(const rule of plan.rules){
    if(!rule.domain)continue;
    if(rule.domain.some(d=>{const i=d.indexOf(":"),h=d.slice(i+1);return d.startsWith("full:")?host===h:host===h||host.endsWith("."+h)}))return rule.outboundTag;
  }
  return "vopren-vpn";
}
