package runtime_test

import (
 "bytes"
 "encoding/json"
 "net"
 "os"
 "strings"
 "sync"
 "testing"
 "time"

 mdns "github.com/miekg/dns"
 "github.com/xtls/xray-core/core"
 xdns "github.com/xtls/xray-core/features/dns"
)

type localDNS struct {
 addr string
 server *mdns.Server
 mu sync.Mutex
 queries map[string]int
}

func startLocalDNS(t *testing.T, ip string, fail map[string]bool) *localDNS {
 t.Helper()
 listener,err:=net.Listen("tcp4","127.0.0.1:0")
 if err!=nil{t.Fatal(err)}
 f:=&localDNS{addr:"tcp+local://"+listener.Addr().String(),queries:map[string]int{}}
 ready:=make(chan struct{})
 stopped:=make(chan error,1)
 f.server=&mdns.Server{Listener:listener,Net:"tcp",NotifyStartedFunc:func(){close(ready)},Handler:mdns.HandlerFunc(func(w mdns.ResponseWriter,r *mdns.Msg){
   m:=new(mdns.Msg);m.SetReply(r)
   if len(r.Question)!=1 {m.Rcode=mdns.RcodeFormatError;_ = w.WriteMsg(m);return}
   q:=r.Question[0];host:=strings.ToLower(strings.TrimSuffix(q.Name,"."))
   f.mu.Lock();f.queries[host]++;f.mu.Unlock()
   if fail[host]{m.Rcode=mdns.RcodeServerFailure}else if q.Qtype==mdns.TypeA{
     m.Answer=[]mdns.RR{&mdns.A{Hdr:mdns.RR_Header{Name:q.Name,Rrtype:mdns.TypeA,Class:mdns.ClassINET,Ttl:30},A:net.ParseIP(ip).To4()}}
   }
   _=w.WriteMsg(m)
 })}
 go func(){stopped<-f.server.ActivateAndServe()}()
 select{case <-ready:case e:=<-stopped:t.Fatal(e);case <-time.After(3*time.Second):_ = listener.Close();t.Fatal("DNS fixture startup timeout")}
 t.Cleanup(func(){_ = f.server.Shutdown();select{case <-stopped:case <-time.After(3*time.Second):t.Error("DNS fixture shutdown timeout")}})
 return f
}
func (f *localDNS) count(host string)int{f.mu.Lock();defer f.mu.Unlock();return f.queries[host]}

// Build separate final-query server entries from the same ordered policy
// used by routing. The last server handles unclassified names via VPN.
// These are LOOPBACK fixtures, not production DNS configuration.
func fixtureDNSServers(t *testing.T,p policy,vpn,direct string) []any {
 t.Helper()
 var servers []any
 for _,rule:=range p.Rules{
   domains,ok:=rule["domain"];if !ok{continue}
   address:=vpn
   switch rule["outboundTag"]{case "vopren-direct":address=direct;case "vopren-vpn":default:t.Fatal("unexpected outbound")}
   servers=append(servers,map[string]any{"address":address,"domains":domains,"skipFallback":true,"finalQuery":true,"timeoutMs":1000})
 }
 return append(servers,map[string]any{"address":vpn,"finalQuery":true,"timeoutMs":1000})
}

func TestPinnedCoreDNSSeparation(t *testing.T){
 raw,err:=os.ReadFile("policy.json");if err!=nil{t.Fatal(err)}
 var p policy
 if err=json.Unmarshal(raw,&p);err!=nil{t.Fatal(err)}
 if p.Deployable{t.Fatal("expected offline fixture policy")}
 vpn:=startLocalDNS(t,"198.51.100.20",map[string]bool{"vpn-fail.ru":true,"unknown-fail.example.com":true})
 direct:=startLocalDNS(t,"203.0.113.10",map[string]bool{"direct-fail.ru":true})
 cfg:=map[string]any{
 "log":map[string]any{"loglevel":"warning"},
 "dns":map[string]any{"servers":fixtureDNSServers(t,p,vpn.addr,direct.addr),"queryStrategy":"UseIPv4","disableFallbackIfMatch":true,"disableCache":true,"enableParallelQuery":false},
 "outbounds":[]any{map[string]any{"protocol":"blackhole","tag":"unused"}},
 }
 data,err:=json.Marshal(cfg);if err!=nil{t.Fatal(err)}
 c,err:=core.LoadConfig("json",bytes.NewReader(data));if err!=nil{t.Fatal(err)}
 inst,err:=core.New(c);if err!=nil{t.Fatal(err)}
 defer inst.Close()
 if err=inst.Start();err!=nil{t.Fatal(err)}
 resolver,ok:=inst.GetFeature(xdns.ClientType()).(xdns.Client);if !ok{t.Fatal("DNS feature unavailable")}
 for _,tc:=range []struct{host,kind string;fail bool}{
 {"ya.ru","direct",false},{"maps.yandex.ru","direct",false},{"vk.com","direct",false},
 {"a.yandex.net","direct",false},{"xn--e1afmkfd.xn--p1ai","direct",false},
 {"site.su","direct",false},{"private.ru","vpn",false},{"a.protected.yandex.net","vpn",false},
 {"chatgpt.com","vpn",false},{"unknown.example.com","vpn",false},
 {"ya.ru.example.com","vpn",false},{"fake-yandex.net","vpn",false},
 {"vpn-fail.ru","vpn",true},{"unknown-fail.example.com","vpn",true},{"direct-fail.ru","direct",true},
 }{
  t.Run(tc.host,func(t *testing.T){
   selected,other,want:=vpn,direct,"198.51.100.20"
   if tc.kind=="direct"{selected,other,want=direct,vpn,"203.0.113.10"}
   before,otherBefore:=selected.count(tc.host),other.count(tc.host)
   ips,_,err:=resolver.LookupIP(tc.host,xdns.IPOption{IPv4Enable:true})
   if tc.fail{if err==nil||len(ips)!=0{t.Fatalf("expected failure, got %v %v",ips,err)}}else{
    if err!=nil||len(ips)!=1||ips[0].String()!=want{t.Fatalf("got %v %v want %s",ips,err,want)}
   }
   if selected.count(tc.host)<=before{t.Fatal("selected DNS never received query")}
   if other.count(tc.host)!=otherBefore{t.Fatal("query leaked to other DNS fixture")}
  })
 }
}
