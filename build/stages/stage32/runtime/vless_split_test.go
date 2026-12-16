package runtime_test

import (
 "bytes"
 "encoding/json"
 "fmt"
 "net"
 "net/http"
 "net/http/httptest"
 "os"
 "strings"
 "sync/atomic"
 "testing"

 "github.com/xtls/xray-core/core"
 xdns "github.com/xtls/xray-core/features/dns"
)

func startLabCore(t *testing.T,cfg map[string]any)*core.Instance{
 t.Helper()
 raw,e:=json.Marshal(cfg);if e!=nil{t.Fatal(e)}
 config,e:=core.LoadConfig("json",bytes.NewReader(raw));if e!=nil{t.Fatal(e)}
 inst,e:=core.New(config);if e!=nil{t.Fatal(e)}
 if e=inst.Start();e!=nil{_ = inst.Close();t.Fatal(e)}
 return inst
}

// Only loopback endpoints and disposable credentials. Real VLESS protocol,
// no production account, Windows routes, or external network.
func TestVLESSMappedSplit(t *testing.T){
 if os.Getenv("VOPREN_RUN_VLESS_GATE")!="1"{t.Skip("isolated VLESS lab only")}
 t.Setenv("VOPREN_EXPERIMENTAL_FAKEDNS_STORE",t.TempDir())
 raw,e:=os.ReadFile("policy.json");if e!=nil{t.Fatal(e)}
 var p policy;if e=json.Unmarshal(raw,&p);e!=nil{t.Fatal(e)}
 if p.Deployable||len(p.Rules)<2{t.Fatal("unexpected policy")}
 vpnDNS:=startLocalDNS(t,"127.0.0.1",map[string]bool{"vpn-fail.ru":true})
 directDNS:=startLocalDNS(t,"127.0.0.1",map[string]bool{"direct-fail.ru":true})
 var vpnHits,directHits atomic.Int64
 marker:=func(label string,hits *atomic.Int64)*httptest.Server{
  return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter,r *http.Request){hits.Add(1);fmt.Fprint(w,label)}))
 }
 directHTTP:=marker("direct", &directHits);defer directHTTP.Close()
 vpnHTTP:=marker("vless-server", &vpnHits);defer vpnHTTP.Close()
 targetPort:=directHTTP.Listener.Addr().(*net.TCPAddr).Port
 dnsAddress:=func(f *localDNS)string{return strings.TrimPrefix(f.addr,"tcp+local://")}
 _,dnsPort,e:=net.SplitHostPort(dnsAddress(vpnDNS));if e!=nil{t.Fatal(e)}
 id:="a33ca7b4-59a5-43f0-8dc5-7303fb621e67" // public disposable test UUID
 vlessPort:=reservePort(t)
 field:=func(in,tag string)map[string]any{return map[string]any{"type":"field","inboundTag":[]string{in},"outboundTag":tag}}
 allow:=func(tag,redirect string)map[string]any{
  settings:=map[string]any{"finalRules":[]any{map[string]any{"action":"allow","ip":[]string{"127.0.0.1/32"}},map[string]any{"action":"block","blockDelay":"0"}}}
  if redirect!=""{settings["redirect"]=redirect}
  return map[string]any{"tag":tag,"protocol":"freedom","settings":settings}
 }
 serverDNS:=field("lab-vless-in","server-dns");serverDNS["port"]=dnsPort;serverDNS["ip"]=[]string{"127.0.0.1/32"};serverDNS["network"]="tcp"
 serverWeb:=field("lab-vless-in","server-web");serverWeb["port"]=fmt.Sprint(targetPort);serverWeb["network"]="tcp"
 server:=startLabCore(t,map[string]any{
  "log":map[string]any{"loglevel":"warning"},
  "inbounds":[]any{map[string]any{"listen":"127.0.0.1","port":vlessPort,"tag":"lab-vless-in","protocol":"vless","settings":map[string]any{"decryption":"none","clients":[]any{map[string]any{"id":id}}}}},
  "outbounds":[]any{map[string]any{"protocol":"blackhole","tag":"block"},allow("server-dns",dnsAddress(vpnDNS)),allow("server-web",vpnHTTP.Listener.Addr().String())},
  "routing":map[string]any{"domainStrategy":"AsIs","rules":[]any{serverDNS,serverWeb}},
 })
 defer func(){if server!=nil{_ = server.Close()}}()
 // Both DNS transports are dispatched internally: no tcp+local shortcut.
 // The VPN DNS listener must be reached through the VLESS server.
 all:=[]string{"regexp:^.+$"}
 servers:=[]any{map[string]any{"address":"fakedns","domains":all,"skipFallback":true}}
 dnsEntry:=func(f *localDNS,tag string,domains any)map[string]any{
  return map[string]any{"address":"tcp://"+dnsAddress(f),"tag":tag,"domains":domains,"skipFallback":true,"finalQuery":true,"timeoutMs":1500}
 }
 for _,r:=range p.Rules{
  domains,ok:=r["domain"];if !ok{continue}
  if r["outboundTag"]=="vopren-direct"{servers=append(servers,dnsEntry(directDNS,"lab-dns-direct",domains))}else{servers=append(servers,dnsEntry(vpnDNS,"lab-dns-vpn",domains))}
 }
 servers=append(servers,dnsEntry(vpnDNS,"lab-dns-vpn",all))
 rules:=[]map[string]any{field("lab-dns-direct","lab-direct-dns-out"),field("lab-dns-vpn","vopren-vpn")}
 rules=append(rules,p.Rules[:len(p.Rules)-1]...)
 fallbackDomain:=field("vopren-tun-socks","vopren-vpn");fallbackDomain["domain"]=all
 unknownFake:=field("vopren-tun-socks","block");unknownFake["ip"]=[]string{"198.18.0.0/24"}
 fallbackIP:=field("vopren-tun-socks","vopren-vpn");fallbackIP["network"]="tcp,udp"
 rules=append(rules,fallbackDomain,unknownFake,fallbackIP)
 direct:=allow("vopren-direct","")
 direct["settings"].(map[string]any)["targetStrategy"]="ForceIPv4"
 // Bound direct web access to the fixture address and target port.
 direct["settings"].(map[string]any)["finalRules"]=[]any{map[string]any{"action":"allow","ip":[]string{"127.0.0.1/32"},"port":fmt.Sprint(targetPort)},map[string]any{"action":"block","blockDelay":"0"}}
 socksPort:=reservePort(t)
 client:=startLabCore(t,map[string]any{
  "log":map[string]any{"loglevel":"warning"},
  "fakedns":map[string]any{"ipPool":"198.18.0.0/24","poolSize":64},
  "dns":map[string]any{"servers":servers,"queryStrategy":"UseIPv4","disableFallbackIfMatch":true,"disableCache":true,"enableParallelQuery":false},
  "inbounds":[]any{map[string]any{"listen":"127.0.0.1","port":socksPort,"protocol":"socks","tag":"vopren-tun-socks","settings":map[string]any{"auth":"noauth","udp":false},"sniffing":map[string]any{"enabled":true,"metadataOnly":true,"destOverride":[]string{"fakedns"},"routeOnly":true}}},
  "outbounds":[]any{map[string]any{"tag":"block","protocol":"blackhole"},map[string]any{"tag":"vopren-vpn","protocol":"vless","settings":map[string]any{"vnext":[]any{map[string]any{"address":"127.0.0.1","port":vlessPort,"users":[]any{map[string]any{"id":id,"encryption":"none"}}}}}},direct,allow("lab-direct-dns-out",dnsAddress(directDNS))},
  "routing":map[string]any{"domainStrategy":"AsIs","rules":rules},
 })
 defer client.Close()
 resolver:=client.GetFeature(xdns.ClientType()).(xdns.Client)
 socks:=fmt.Sprintf("127.0.0.1:%d",socksPort)
 fake:=func(domain string)net.IP{t.Helper();ips,_,e:=resolver.LookupIP(domain,xdns.IPOption{IPv4Enable:true,FakeEnable:true});if e!=nil||len(ips)!=1{t.Fatalf("fake %s: %v %v",domain,ips,e)};return ips[0]}
 for _,tc:=range []struct{domain,host,want string}{
  {"ya.ru","ya.ru","direct"},{"maps.yandex.ru","maps.yandex.ru","direct"},{"vk.com","vk.com","direct"},
  {"private.ru","ya.ru","vless-server"},{"chatgpt.com","ya.ru","vless-server"},{"unknown.example.com","ya.ru","vless-server"},
  {"xn--e1afmkfd.xn--p1ai","xn--e1afmkfd.xn--p1ai","direct"},
 }{
  t.Run(tc.domain,func(t *testing.T){
   beforeV,beforeD:=vpnHits.Load(),directHits.Load()
   vd,dd:=vpnDNS.count(tc.domain),directDNS.count(tc.domain)
   got,e:=requestIP(t,socks,fake(tc.domain),targetPort,tc.host)
   if e!=nil||got!=tc.want{t.Fatalf("got %q %v want %q",got,e,tc.want)}
   if tc.want=="direct"{
    if directHits.Load()!=beforeD+1||vpnHits.Load()!=beforeV||directDNS.count(tc.domain)<=dd||vpnDNS.count(tc.domain)!=vd{t.Fatal("direct path mismatch")}
   }else if vpnHits.Load()!=beforeV+1||directHits.Load()!=beforeD||directDNS.count(tc.domain)!=dd{t.Fatal("VLESS path mismatch")}
  })
 }
 t.Run("tagged-real-DNS-through-VLESS",func(t *testing.T){
  for _,domain:=range []string{"private.ru","chatgpt.com","unknown.example.com"}{
   v,d:=vpnDNS.count(domain),directDNS.count(domain)
   ips,_,e:=resolver.LookupIP(domain,xdns.IPOption{IPv4Enable:true})
   if e!=nil||len(ips)!=1||vpnDNS.count(domain)<=v||directDNS.count(domain)!=d{t.Fatalf("VPN DNS transport mismatch: %s %v %v",domain,ips,e)}
  }
 })
 t.Run("direct-DNS-failure-no-VPN-fallback",func(t *testing.T){
  v,d:=vpnHits.Load(),directHits.Load();q:=vpnDNS.count("direct-fail.ru")
  got,e:=requestIP(t,socks,fake("direct-fail.ru"),targetPort,"direct-fail.ru")
  if e==nil||v!=vpnHits.Load()||d!=directHits.Load()||vpnDNS.count("direct-fail.ru")!=q{t.Fatalf("fallback on failure %q %v",got,e)}
 })
 t.Run("VPN-down-no-direct-fallback",func(t *testing.T){
  if e:=server.Close();e!=nil{t.Fatal(e)};server=nil
  d:=directHits.Load()
  got,e:=requestIP(t,socks,fake("chatgpt.com"),targetPort,"ya.ru")
  if e==nil||directHits.Load()!=d{t.Fatalf("VPN failure escaped to direct: %q %v",got,e)}
  vdns,ddns:=vpnDNS.count("vpn-down.example.com"),directDNS.count("vpn-down.example.com")
  ips,_,e:=resolver.LookupIP("vpn-down.example.com",xdns.IPOption{IPv4Enable:true})
  if e==nil||len(ips)!=0||vpnDNS.count("vpn-down.example.com")!=vdns||directDNS.count("vpn-down.example.com")!=ddns{t.Fatalf("VPN DNS escaped: %v %v",ips,e)}
  got,e=requestIP(t,socks,fake("ya.ru"),targetPort,"ya.ru")
  if e!=nil||got!="direct"||directHits.Load()!=d+1{t.Fatalf("direct path lost %q %v",got,e)}
 })
}
