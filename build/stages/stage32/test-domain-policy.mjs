import {compileDomainPolicy,simulatePolicy} from "./domain-policy.mjs";
function testPolicy(){
  const assert=(x,m)=>{if(!x)throw Error(m)};
  const plan=compileDomainPolicy(["*.ru",".su","*.рф","vk.com","*.yandex.net","vk.com"],["private.ru","*.protected.yandex.net","chatgpt.com"]);
  const cases=[["ya.ru","direct"],["maps.yandex.ru","direct"],["vk.com","direct"],["video.vk.com","vpn"],["yandex.net","direct"],["a.yandex.net","direct"],["private.ru","vpn"],["a.private.ru","direct"],["a.protected.yandex.net","vpn"],["protected.yandex.net","vpn"],["chatgpt.com","vpn"],["ya.ru.example.com","vpn"],["fake-yandex.net","vpn"],["www.пример.рф","vpn"],["xn--e1afmkfd.xn--p1ai","direct"],["site.рф","direct"],["site.su","direct"],["192.0.2.1","vpn"],[null,"vpn"],["https://ya.ru","vpn"],["YA.RU.","direct"],["unknown.example.com","vpn"]];
  for(const [host,want] of cases)assert(simulatePolicy(plan,host)==="vopren-"+want,`${host}: expected ${want}`);
  for(const bad of ["*.com","*","https://ya.ru","127.0.0.1","10.0.0.0/8","foo..ru","-a.ru","a.ru/path","*.local","ru","a*.ru","foo.ru:443"]){let ok=false;try{compileDomainPolicy([bad],[])}catch{ok=true}assert(ok,"Accepted invalid: "+bad)}
  assert(!plan.deployable,"Plan must remain nondeployable");
  assert(plan.rules.at(-1).outboundTag==="vopren-vpn","Default must use VPN");
  assert(plan.rules[0].outboundTag==="vopren-vpn","VPN override must precede direct");
  assert(plan.sniffing.routeOnly,"Must preserve original destination");
  assert(plan.rules.filter(r=>r.domain).flatMap(r=>r.domain).filter(x=>x==="full:vk.com").length===1,"Deduplication");
  const large=compileDomainPolicy(Array.from({length:50000},(_,i)=>`site${i}.ru`),["site42.ru"]);
  assert(large.rules.filter(r=>r.domain).every(r=>r.domain.length<=512),"Chunk bound");
  assert(simulatePolicy(large,"site42.ru")==="vopren-vpn","Large-list precedence");
  assert(simulatePolicy(large,"site49999.ru")==="vopren-direct","Large-list final entry");
  assert(simulatePolicy(large,"unknown.ru")==="vopren-vpn","Unknown stays VPN");
  const sharedIp="192.0.2.4";assert(simulatePolicy(plan,"ya.ru")==="vopren-direct"&&simulatePolicy(plan,"chatgpt.com")==="vopren-vpn"&&simulatePolicy(plan,sharedIp)==="vopren-vpn","Shared-IP separation in model");
  return cases.length+12+10;
}
console.log("Domain policy checks passed: "+testPolicy());
