package runtime_test

import (
 "bufio"
 "bytes"
 "encoding/json"
 "fmt"
 "io"
 "net"
 "net/http"
 "net/http/httptest"
 "os"
 "sync/atomic"
 "testing"
 "time"

 "github.com/xtls/xray-core/core"
 xdns "github.com/xtls/xray-core/features/dns"
 xnet "github.com/xtls/xray-core/common/net"
)

func requestIP(t *testing.T, socks string, ip net.IP, port int, host string) (string,error) {
 t.Helper()
 c,err:=net.DialTimeout("tcp4",socks,3*time.Second)
 if err!=nil{t.Fatal(err)}
 defer c.Close()
 if err=c.SetDeadline(time.Now().Add(8*time.Second));err!=nil{t.Fatal(err)}
 read:=func(n int)[]byte{t.Helper();b:=make([]byte,n);if _,e:=io.ReadFull(c,b);e!=nil{t.Fatal(e)};return b}
 write:=func(b []byte){t.Helper();if n,e:=c.Write(b);e!=nil||n!=len(b){t.Fatalf("write: %d %v",n,e)}}
 write([]byte{5,1,0})
 if b:=read(2);!bytes.Equal(b,[]byte{5,0}){t.Fatalf("SOCKS auth: %v",b)}
 ip4:=ip.To4();if ip4==nil{t.Fatal("expected IPv4")}
 write([]byte{5,1,0,1,ip4[0],ip4[1],ip4[2],ip4[3],byte(port>>8),byte(port)})
 reply:=read(4);if reply[0]!=5||reply[1]!=0{t.Fatalf("SOCKS reply: %v",reply)}
 switch reply[3]{case 1:read(4);case 4:read(16);case 3:read(int(read(1)[0]));default:t.Fatal("bad address type")}
 read(2)
 write([]byte(fmt.Sprintf("GET / HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n",host)))
 resp,e:=http.ReadResponse(bufio.NewReader(c),nil);if e!=nil{return "",e}
 defer resp.Body.Close()
 data,e:=io.ReadAll(io.LimitReader(resp.Body,128));if e!=nil{return "",e}
 if resp.StatusCode!=200{return "",fmt.Errorf("HTTP %d",resp.StatusCode)}
 return string(data),nil
}

// Test actual DNS -> synthetic IPv4 -> authoritative reverse mapping ->
// correct resolver -> real socket connection. All real endpoints are loopback.
// Metadata-only is deliberate: no arbitrary HTTP/TLS-derived direct exceptions.
func TestPinnedCoreMappedDomainEgress(t *testing.T){
 if os.Getenv("VOPREN_RUN_MAPPED_GATE")!="1"{t.Skip("requires isolated Linux dual-loopback fixture")}
 raw,e:=os.ReadFile("policy.json");if e!=nil{t.Fatal(e)}
 var p policy;if e=json.Unmarshal(raw,&p);e!=nil{t.Fatal(e)}
 vpnDNS:=startLocalDNS(t,"127.0.0.1",map[string]bool{"vpn-fail.ru":true})
 directDNS:=startLocalDNS(t,"127.0.0.2",map[string]bool{"direct-fail.ru":true})
 var vpnHits,directHits,unclassifiedHits atomic.Int64
 startHTTP:=func(ip string,port int,marker string,hits *atomic.Int64)*httptest.Server{
  t.Helper()
  l,e:=net.Listen("tcp4",fmt.Sprintf("%s:%d",ip,port));if e!=nil{t.Fatal(e)}
  s:=httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter,r *http.Request){hits.Add(1);fmt.Fprint(w,marker)}))
  _=s.Listener.Close();s.Listener=l;s.Start();t.Cleanup(s.Close);return s
 }
 vpn:=startHTTP("127.0.0.1",0,"vpn-dns-target",&vpnHits)
 port:=vpn.Listener.Addr().(*net.TCPAddr).Port
 _=startHTTP("127.0.0.2",port,"direct-dns-target",&directHits)
 unknown:=startHTTP("127.0.0.1",0,"vpn-unclassified",&unclassifiedHits)
 pool:="198.18.0.0/24"
 allDomains:=[]string{"regexp:^.+$"}
 dnsServers:=fixtureDNSServers(t,p,vpnDNS.addr,directDNS.addr)
 // A fake response is allowed ONLY when the lookup requests FakeEnable.
 // For real lookups the core skips the first server; finalQuery prevents
 // cross-resolver fallback. The final VPN resolver is an explicit match.
 dnsServers[len(dnsServers)-1].(map[string]any)["domains"]=allDomains
 dnsServers=append([]any{map[string]any{"address":"fakedns","domains":allDomains,"skipFallback":true}},dnsServers...)
 rules:=append([]map[string]any{},p.Rules[:len(p.Rules)-1]...)
 field:=func(tag string)map[string]any{return map[string]any{"type":"field","inboundTag":[]string{"vopren-tun-socks"},"outboundTag":tag}}
 unknownDomain:=field("vopren-vpn");unknownDomain["domain"]=allDomains
 unknownFake:=field("vopren-block");unknownFake["ip"]=[]string{pool}
 unknownIP:=field("vopren-unclassified");unknownIP["network"]="tcp,udp"
 rules=append(rules,unknownDomain,unknownFake,unknownIP)
 out:=func(tag,ip string)map[string]any{
  return map[string]any{"protocol":"freedom","tag":tag,"settings":map[string]any{"targetStrategy":"ForceIPv4","finalRules":[]any{
   map[string]any{"action":"allow","ip":[]string{ip+"/32"},"port":fmt.Sprint(port)},
   map[string]any{"action":"block","blockDelay":"0"},
  }}}
 }
 socksPort:=reservePort(t)
 cfg:=map[string]any{
 "log":map[string]any{"loglevel":"warning"},
 "fakedns":map[string]any{"ipPool":pool,"poolSize":64},
 "dns":map[string]any{"servers":dnsServers,"queryStrategy":"UseIPv4","disableFallbackIfMatch":true,"disableCache":true,"enableParallelQuery":false},
 "inbounds":[]any{map[string]any{"listen":"127.0.0.1","port":socksPort,"protocol":"socks","tag":"vopren-tun-socks","settings":map[string]any{"auth":"noauth","udp":false},"sniffing":map[string]any{"enabled":true,"metadataOnly":true,"destOverride":[]string{"fakedns"},"routeOnly":true}}},
 "outbounds":[]any{map[string]any{"protocol":"blackhole","tag":"vopren-block"},out("vopren-vpn","127.0.0.1"),out("vopren-direct","127.0.0.2"),
 map[string]any{"protocol":"freedom","tag":"vopren-unclassified","settings":map[string]any{"redirect":unknown.Listener.Addr().String(),"finalRules":[]any{map[string]any{"action":"allow","ip":[]string{"127.0.0.1/32"}},map[string]any{"action":"block","blockDelay":"0"}}}}},
 "routing":map[string]any{"domainStrategy":"AsIs","rules":rules},
 }
 data,e:=json.Marshal(cfg);if e!=nil{t.Fatal(e)}
 c,e:=core.LoadConfig("json",bytes.NewReader(data));if e!=nil{t.Fatal(e)}
 inst,e:=core.New(c);if e!=nil{t.Fatal(e)}
 defer inst.Close();if e=inst.Start();e!=nil{t.Fatal(e)}
 resolver,ok:=inst.GetFeature(xdns.ClientType()).(xdns.Client);if !ok{t.Fatal("missing DNS")}
 fake,ok:=inst.GetFeature((*xdns.FakeDNSEngine)(nil)).(xdns.FakeDNSEngineRev0);if !ok{t.Fatal("missing FakeDNS")}
 socks:=fmt.Sprintf("127.0.0.1:%d",socksPort)
 seen:=map[string]string{}
 for _,tc:=range []struct{domain,header,want string;fail bool}{
 {"ya.ru","ya.ru","direct-dns-target",false},
 {"maps.yandex.ru","maps.yandex.ru","direct-dns-target",false},
 {"vk.com","vk.com","direct-dns-target",false},
 {"private.ru","private.ru","vpn-dns-target",false},
 {"chatgpt.com","ya.ru","vpn-dns-target",false},
 {"unknown.example.com","ya.ru","vpn-dns-target",false},
 {"ya.ru.example.com","ya.ru","vpn-dns-target",false},
 {"a.protected.yandex.net","a.protected.yandex.net","vpn-dns-target",false},
 {"xn--e1afmkfd.xn--p1ai","xn--e1afmkfd.xn--p1ai","direct-dns-target",false},
 {"vpn-fail.ru","ya.ru","vpn-dns-target",true},
 {"direct-fail.ru","direct-fail.ru","direct-dns-target",true},
 }{
  t.Run(tc.domain,func(t *testing.T){
   a,b:=vpnDNS.count(tc.domain),directDNS.count(tc.domain)
   ips,_,e:=resolver.LookupIP(tc.domain,xdns.IPOption{IPv4Enable:true,FakeEnable:true})
   if e!=nil||len(ips)!=1{t.Fatalf("fake lookup: %v %v",ips,e)}
   ip:=ips[0];addr:=xnet.IPAddress(ip)
   if !fake.IsIPInIPPool(addr)||fake.GetDomainFromFakeDNS(addr)!=tc.domain{t.Fatal("mapping mismatch")}
   if previous,exists:=seen[ip.String()];exists&&previous!=tc.domain{t.Fatal("synthetic IP reused within live fixture")}
   seen[ip.String()]=tc.domain
   if vpnDNS.count(tc.domain)!=a||directDNS.count(tc.domain)!=b{t.Fatal("fake lookup contacted real resolver")}
   v0,d0,u0:=vpnHits.Load(),directHits.Load(),unclassifiedHits.Load()
   got,err:=requestIP(t,socks,ip,port,tc.header)
   if tc.fail{
    if err==nil||vpnHits.Load()!=v0||directHits.Load()!=d0||unclassifiedHits.Load()!=u0{t.Fatalf("failed resolution reached endpoint: %q %v",got,err)}
   }else if err!=nil||got!=tc.want{t.Fatalf("got %q %v want %q",got,err,tc.want)}
   if tc.want=="direct-dns-target"{if directDNS.count(tc.domain)<=b||vpnDNS.count(tc.domain)!=a{t.Fatal("incorrect direct resolver")}}else if vpnDNS.count(tc.domain)<=a||directDNS.count(tc.domain)!=b{t.Fatal("incorrect VPN resolver")}
  })
 }
 t.Run("ordinary-IP-forged-Host",func(t *testing.T){
  d:=directHits.Load();got,e:=requestIP(t,socks,net.ParseIP("192.0.2.10"),port,"ya.ru")
  if e!=nil||got!="vpn-unclassified"||directHits.Load()!=d{t.Fatalf("unmapped real IP escaped: %q %v",got,e)}
 })
 t.Run("unallocated-fake-IP-forged-Host",func(t *testing.T){
  ip:=net.ParseIP("198.18.0.254")
  if fake.GetDomainFromFakeDNS(xnet.IPAddress(ip))!=""{t.Fatal("fixture unexpectedly allocated")}
  v,d,u:=vpnHits.Load(),directHits.Load(),unclassifiedHits.Load()
  got,e:=requestIP(t,socks,ip,port,"ya.ru")
  if e==nil||v!=vpnHits.Load()||d!=directHits.Load()||u!=unclassifiedHits.Load(){t.Fatalf("unknown fake IP escaped: %q %v",got,e)}
 })
}
