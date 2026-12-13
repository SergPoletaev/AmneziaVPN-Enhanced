// Package profile compiles a restricted native VoPreN VLESS profile into an
// experimental domain-routing configuration. It is NOT wired into the client.
// Caller must establish adapter identity, DNS trust, TUN/WFP and rollback.
package profile

import (
 "bytes"
 "encoding/json"
 "io"
 "fmt"
 "net"
 "strings"
)

type Options struct {
 Interface string
 NativeTUN bool // integrated Windows Wintun path, not the legacy SOCKS path
 SourceIPv4 string // selected and verified by the service, required for native TUN
 DirectDNS, VPNDNS string // literal IPv4, not system DNS/hostname
 Direct, VPNOnly []string // canonical Xray full:/domain: rules
 DefaultDirect bool // explicit forward-only policy
}

func obj(v any) map[string]any {m,_:=v.(map[string]any);return m}
func arr(v any) []any {a,_:=v.([]any);return a}
func str(v any) string {s,_:=v.(string);return s}
func only(m map[string]any, keys ...string) bool {
 for k:=range m {ok:=false;for _,want:=range keys{if k==want{ok=true;break}};if !ok{return false}}
 return m!=nil
}
func ipv4(s string)bool{ip:=net.ParseIP(s);return ip!=nil&&ip.To4()!=nil&&!strings.Contains(s,":")&&!ip.IsUnspecified()&&!ip.IsMulticast()}
// Reject ambiguous JSON before handing it to Xray's typed decoder. Case
// variations may alias the same field in encoding/json's struct matching.
func uniqueJSON(raw []byte)error{
 d:=json.NewDecoder(bytes.NewReader(raw))
 var walk func(int)error
 walk=func(depth int)error{
  if depth>64{return fmt.Errorf("profile nesting limit")}
  tok,e:=d.Token();if e!=nil{return e}
  switch tok{
  case json.Delim('{'):
   seen:=map[string]bool{}
   for d.More(){
    k,e:=d.Token();if e!=nil{return e}
    key,ok:=k.(string);if !ok{return fmt.Errorf("invalid key")}
    folded:=strings.ToLower(key)
    if seen[folded]{return fmt.Errorf("ambiguous profile field")};seen[folded]=true
    if e=walk(depth+1);e!=nil{return e}
   }
   _,e=d.Token();return e
  case json.Delim('['):
   for d.More(){if e=walk(depth+1);e!=nil{return e}}
   _,e=d.Token();return e
  }
  return nil
 }
 if e:=walk(0);e!=nil{return e}
 if _,e:=d.Token();e!=io.EOF{return fmt.Errorf("trailing JSON")}
 return nil
}
func safeStream(stream map[string]any)error{
 // Keep ordinary native transport parameters intact. Additional dialers
 // and split HTTP download paths could escape the verified adapter.
 if !only(stream,"network","security","tlsSettings","realitySettings","tcpSettings","rawSettings","xhttpSettings","wsSettings","grpcSettings","httpupgradeSettings","kcpSettings"){return fmt.Errorf("unsupported stream fields")}
 network:=str(stream["network"])
 switch network{case "","tcp","raw","xhttp","splithttp","ws","grpc","httpupgrade","kcp":default:return fmt.Errorf("unsupported transport")}
 var scan func(any)bool
 scan=func(v any)bool{
  switch x:=v.(type){
  case map[string]any:
   for k,y:=range x{
    switch strings.ToLower(k){case "sockopt","dialerproxy","downloadsettings","proxysettings","sendthrough":return false}
    if !scan(y){return false}
   }
  case []any:for _,y:=range x{if !scan(y){return false}}
  }
  return true
 }
 if !scan(stream){return fmt.Errorf("nested alternate dialer unsupported")}
 switch str(stream["security"]){
 case "tls":
  tls:=obj(stream["tlsSettings"])
  if tls==nil||str(tls["serverName"])==""{return fmt.Errorf("TLS server name required")}
  if x,ok:=tls["allowInsecure"];ok&&x!=false{return fmt.Errorf("insecure TLS unsupported")}
  if _,ok:=tls["certificates"];ok{return fmt.Errorf("external client certificates unsupported")}
  if _,ok:=stream["realitySettings"];ok{return fmt.Errorf("ambiguous security")}
 case "reality":
  reality:=obj(stream["realitySettings"])
  if reality==nil||str(reality["serverName"])==""||(str(reality["publicKey"])==""&&str(reality["password"])==""){return fmt.Errorf("incomplete REALITY client settings")}
  if _,ok:=stream["tlsSettings"];ok{return fmt.Errorf("ambiguous security")}
 default:return fmt.Errorf("TLS or REALITY required")
 }
 return nil
}
func domainRules(a []string)error{
 if len(a)>50000{return fmt.Errorf("rule limit")}
 for _,r:=range a{
  mode,h,ok:=strings.Cut(r,":")
  if !ok||(mode!="full"&&mode!="domain")||len(h)>253||h!=strings.ToLower(h){return fmt.Errorf("invalid rule")}
  labels:=strings.Split(h,".")
  if len(labels)==1&&(mode!="domain"||h!="ru"&&h!="su"&&h!="xn--p1ai"){return fmt.Errorf("invalid zone")}
  for _,l:=range labels{
   if len(l)<1||len(l)>63||l[0]=='-'||l[len(l)-1]=='-'{return fmt.Errorf("invalid label")}
   for _,c:=range l{if !(c>='a'&&c<='z'||c>='0'&&c<='9'||c=='-'){return fmt.Errorf("invalid label")}}
  }
  if net.ParseIP(h)!=nil||!strings.ContainsAny(labels[len(labels)-1],"abcdefghijklmnopqrstuvwxyz"){return fmt.Errorf("not a domain")}
  switch labels[len(labels)-1]{case "local","localhost","lan","internal","home","test","invalid","onion","corp":return fmt.Errorf("reserved domain")}
 }
 return nil
}
func rule(in,tag string)map[string]any{return map[string]any{"type":"field","inboundTag":[]string{in},"outboundTag":tag}}
func block(tag string)map[string]any{return map[string]any{"tag":tag,"protocol":"blackhole"}}
func socket(name string)map[string]any{return map[string]any{"interface":name,"tcpFastOpen":false}}
func buildFreedom(tag,iface string,settings map[string]any)map[string]any{
 return map[string]any{"tag":tag,"protocol":"freedom","settings":settings,"streamSettings":map[string]any{"sockopt":socket(iface)}}
}

// Compile preserves the single native VLESS outbound, including its stream
// security settings. No mutation of the input, and no best-effort merge of
// arbitrary imported routing, chains, DNS or other inbound/outbound features.
func Compile(native []byte,opt Options)([]byte,error){
 if len(native)>2*1024*1024{return nil,fmt.Errorf("profile too large")}
 if opt.Interface==""||len(opt.Interface)>256||strings.TrimSpace(opt.Interface)!=opt.Interface||strings.ContainsAny(opt.Interface,"\r\n\x00")||!ipv4(opt.DirectDNS)||!ipv4(opt.VPNDNS)||opt.DirectDNS==opt.VPNDNS{return nil,fmt.Errorf("invalid adapter or DNS")}
 if opt.NativeTUN && (!ipv4(opt.SourceIPv4)||!net.ParseIP(opt.SourceIPv4).IsGlobalUnicast()||net.ParseIP(opt.SourceIPv4).IsLinkLocalUnicast()){return nil,fmt.Errorf("native TUN requires a verified uplink source")}
 if !opt.NativeTUN&&opt.SourceIPv4!=""{return nil,fmt.Errorf("source binding requires native TUN")}
 if e:=domainRules(opt.Direct);e!=nil{return nil,e};if e:=domainRules(opt.VPNOnly);e!=nil{return nil,e}
 if opt.DefaultDirect&&(len(opt.VPNOnly)==0||len(opt.Direct)!=0){return nil,fmt.Errorf("forward-only requires a nonempty VPN list and no direct list")}
 if e:=uniqueJSON(native);e!=nil{return nil,e}
 var n map[string]any
 if e:=json.Unmarshal(native,&n);e!=nil{return nil,e}
 if !only(n,"log","inbounds","outbounds"){return nil,fmt.Errorf("unsupported native profile fields")}
 ins,outs:=arr(n["inbounds"]),arr(n["outbounds"])
 if len(ins)!=1||len(outs)!=1{return nil,fmt.Errorf("only single SOCKS and VLESS supported")}
 in,vpn:=obj(ins[0]),obj(outs[0])
 if !only(in,"listen","port","protocol","settings","tag")||str(in["protocol"])!="socks"||str(in["listen"])!="127.0.0.1"{return nil,fmt.Errorf("unsupported SOCKS inbound")}
 port,ok:=in["port"].(float64);if !ok||port<1||port>65535||port!=float64(int(port)){return nil,fmt.Errorf("invalid SOCKS port")}
 settings:=obj(in["settings"])
 if !only(settings,"udp","auth","accounts","ip")||settings["udp"]!=true||str(settings["auth"])!="password"||len(arr(settings["accounts"]))!=1{return nil,fmt.Errorf("authenticated UDP SOCKS required")}
 account:=obj(arr(settings["accounts"])[0]);if !only(account,"user","pass")||str(account["user"])==""||str(account["pass"])==""{return nil,fmt.Errorf("missing SOCKS credentials")}
 if ip:=str(settings["ip"]);ip!=""&&ip!="127.0.0.1"{return nil,fmt.Errorf("unsafe SOCKS UDP IP")}
 if !only(vpn,"protocol","settings","streamSettings","tag")||str(vpn["protocol"])!="vless"{return nil,fmt.Errorf("unsupported outbound")}
 vs:=obj(vpn["settings"]);if !only(vs,"vnext")||len(arr(vs["vnext"]))!=1{return nil,fmt.Errorf("unsupported VLESS chain")}
 server:=obj(arr(vs["vnext"])[0]);if !only(server,"address","port","users")||str(server["address"])==""||len(arr(server["users"]))!=1{return nil,fmt.Errorf("unsupported VLESS server")}
 // Require pre-resolved endpoint in this prototype: no recursive bootstrap
 // DNS or fallback to system resolver. Hostname-based profiles are rejected.
 if !ipv4(str(server["address"])){return nil,fmt.Errorf("VLESS endpoint requires resolved IPv4")}
 peerPort,ok:=server["port"].(float64);if !ok||peerPort<1||peerPort>65535||peerPort!=float64(int(peerPort)){return nil,fmt.Errorf("invalid peer port")}
 user:=obj(arr(server["users"])[0]);if user==nil||str(user["id"])==""{return nil,fmt.Errorf("missing VLESS identity")}
 stream:=obj(vpn["streamSettings"])
 if e:=safeStream(stream);e!=nil{return nil,e}
 stream["sockopt"]=socket(opt.Interface)
 vpn["tag"]="vopren-vpn"
 in["tag"]="vopren-tun-socks"
 in["sniffing"]=map[string]any{"enabled":true,"metadataOnly":true,"destOverride":[]string{"fakedns"},"routeOnly":true}
 all:=[]string{"regexp:^.+$"}
 dnsEntry:=func(ip,tag string,domains []string)map[string]any{return map[string]any{"address":"tcp://"+ip+":53","tag":tag,"domains":domains,"skipFallback":true,"finalQuery":true,"timeoutMs":3000}}
 dnsServers:=[]any{map[string]any{"address":"fakedns","domains":all,"skipFallback":true}}
 directDNSRule:=rule("vopren-dns-direct","vopren-direct-dns-out");directDNSRule["ip"]=[]string{opt.DirectDNS+"/32"};directDNSRule["port"]="53";directDNSRule["network"]="tcp"
 vpnDNSRule:=rule("vopren-dns-vpn","vopren-vpn");vpnDNSRule["ip"]=[]string{opt.VPNDNS+"/32"};vpnDNSRule["port"]="53";vpnDNSRule["network"]="tcp"
 dnsHijack:=rule("vopren-tun-socks","vopren-dns-handler");dnsHijack["port"]="53";dnsHijack["network"]="tcp,udp"
 rules:=[]map[string]any{directDNSRule,vpnDNSRule,dnsHijack}
 for _,group:=range []struct{domains []string;tag,ip,dnsTag string}{{opt.VPNOnly,"vopren-vpn",opt.VPNDNS,"vopren-dns-vpn"},{opt.Direct,"vopren-direct",opt.DirectDNS,"vopren-dns-direct"}}{
  for i:=0;i<len(group.domains);i+=512{
   end:=i+512;if end>len(group.domains){end=len(group.domains)}
   domains:=group.domains[i:end]
   r:=rule("vopren-tun-socks",group.tag);r["domain"]=domains;rules=append(rules,r)
   dnsServers=append(dnsServers,dnsEntry(group.ip,group.dnsTag,domains))
  }
 }
 defaultIP,defaultDNS,defaultOut:=opt.VPNDNS,"vopren-dns-vpn","vopren-vpn"
 if opt.DefaultDirect{defaultIP,defaultDNS,defaultOut=opt.DirectDNS,"vopren-dns-direct","vopren-direct"}
 dnsServers=append(dnsServers,dnsEntry(defaultIP,defaultDNS,all))
 unknownFake:=rule("vopren-tun-socks","vopren-block");unknownFake["ip"]=[]string{"198.18.0.0/15"}
 fallback:=rule("vopren-tun-socks",defaultOut);fallback["network"]="tcp,udp"
 rules=append(rules,unknownFake,fallback)
 // Direct traffic must resolve using the selected DNS, never OS fallback.
 // Block local, private, synthetic and other non-public ranges here;
 // explicit LAN handling belongs to the outer Windows routing layer.
 deny:=[]string{"0.0.0.0/8","10.0.0.0/8","100.64.0.0/10","127.0.0.0/8","169.254.0.0/16","172.16.0.0/12","192.0.0.0/24","192.0.2.0/24","192.168.0.0/16","198.18.0.0/15","198.51.100.0/24","203.0.113.0/24","224.0.0.0/3","::/0"}
 direct:=buildFreedom("vopren-direct",opt.Interface,map[string]any{"targetStrategy":"ForceIPv4","finalRules":[]any{map[string]any{"action":"block","ip":deny,"blockDelay":"0"}}})
 dnsOut:=buildFreedom("vopren-direct-dns-out",opt.Interface,map[string]any{"finalRules":[]any{map[string]any{"action":"allow","ip":[]string{opt.DirectDNS+"/32"},"port":"53","network":"tcp"},map[string]any{"action":"block","blockDelay":"0"}}})
 cfg:=map[string]any{"log":map[string]any{"loglevel":"warning"},
 "fakedns":map[string]any{"ipPool":"198.18.0.0/15","poolSize":65535},
 "dns":map[string]any{"servers":dnsServers,"queryStrategy":"UseIPv4","disableFallbackIfMatch":true,"disableCache":true,"enableParallelQuery":false},
 "inbounds":[]any{in},"outbounds":[]any{block("vopren-block"),vpn,direct,dnsOut,map[string]any{"tag":"vopren-dns-handler","protocol":"dns","settings":map[string]any{"rules":[]any{map[string]any{"action":"hijack","qType":"1,28"},map[string]any{"action":"return","rCode":0}}}}},
 "routing":map[string]any{"domainStrategy":"AsIs","rules":rules}}
 if opt.NativeTUN{
  // Single native packet ingress. Keep the tested rule tags unchanged;
  // no SOCKS listener, no tun2socks process and no automatic dialer controller.
  cfg["inbounds"]=[]any{map[string]any{"tag":"vopren-tun-socks","protocol":"tun","port":0,
   "sniffing":in["sniffing"],"settings":map[string]any{
    "name":"VoPreNDomains","desc":"VoPreN domain routing","mtu":1400,
    "gateway":[]string{"169.254.254.1/32","fdfe:dcba:9876::1/128"},
    "dns":[]string{"169.254.254.2"},
    "autoOutboundsInterface":"",
    "autoSystemRoutingTable":[]string{"0.0.0.0/1","128.0.0.0/1","198.18.0.0/15","169.254.254.2/32","::/1","8000::/1"},
   }}}
  // The native TUN is IPv4-only for application traffic in this candidate.
  // IPv6 is captured and blocked, not silently sent through the physical path.
  v6:=rule("vopren-tun-socks","vopren-block");v6["ip"]=[]string{"::/0"}
  cfg["routing"].(map[string]any)["rules"]=append([]map[string]any{v6},rules...)
  for _,out:=range []map[string]any{vpn,direct,dnsOut}{out["sendThrough"]=opt.SourceIPv4}
  cfg["log"]=map[string]any{"loglevel":"warning","access":"none"}
 }
 return json.Marshal(cfg)
}
