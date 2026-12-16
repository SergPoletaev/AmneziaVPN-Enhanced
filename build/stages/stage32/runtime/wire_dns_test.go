package runtime_test

import (
 "bytes"
 "encoding/json"
 "fmt"
 "net"
 "os"
 "testing"
 "time"

 mdns "github.com/miekg/dns"
 "github.com/xtls/xray-core/core"
 xdns "github.com/xtls/xray-core/features/dns"
)

func TestStableWireDNS(t *testing.T){
 if os.Getenv("VOPREN_RUN_STABLE_WIRE_GATE")!="1"{t.Skip("patched core only")}
 t.Setenv("VOPREN_EXPERIMENTAL_FAKEDNS_STORE",t.TempDir())
 upstream:=startLocalDNS(t,"203.0.113.10",nil)
 start:=func()(*core.Instance,string){
  t.Helper()
  port:=reservePort(t)
  cfg:=map[string]any{
   "log":map[string]any{"loglevel":"warning"},
   "fakedns":map[string]any{"ipPool":"198.18.0.0/24","poolSize":4},
   "dns":map[string]any{"tag":"vopren-internal-dns","hosts":map[string]any{"static.ru":"203.0.113.22"},"servers":[]any{
    map[string]any{"address":"fakedns","domains":[]string{"regexp:^.+$"},"skipFallback":true},
    // Explicit catch-all match is required: FakeDNS also matches all names,
    // so disableFallbackIfMatch excludes a fallback-only real resolver.
    map[string]any{"address":upstream.addr,"domains":[]string{"regexp:^.+$"},"finalQuery":true,"timeoutMs":1000},
   },"queryStrategy":"UseIPv4","disableFallbackIfMatch":true,"disableCache":true,"enableParallelQuery":false},
   "inbounds":[]any{map[string]any{"listen":"127.0.0.1","port":port,"protocol":"dokodemo-door","tag":"vopren-wire-dns","settings":map[string]any{"address":"127.0.0.1","port":9,"network":"tcp,udp"}}},
   "outbounds":[]any{map[string]any{"protocol":"blackhole","tag":"block"},map[string]any{"protocol":"dns","tag":"dns-handler","settings":map[string]any{"rules":[]any{map[string]any{"action":"hijack","qType":"1,28"},map[string]any{"action":"return","rCode":0}}}}},
   "routing":map[string]any{"domainStrategy":"AsIs","rules":[]any{map[string]any{"type":"field","inboundTag":[]string{"vopren-wire-dns"},"outboundTag":"dns-handler"}}},
  }
  raw,e:=json.Marshal(cfg);if e!=nil{t.Fatal(e)}
  config,e:=core.LoadConfig("json",bytes.NewReader(raw));if e!=nil{t.Fatal(e)}
  inst,e:=core.New(config);if e!=nil{t.Fatal(e)}
  if e=inst.Start();e!=nil{_ = inst.Close();t.Fatal(e)}
  return inst,fmt.Sprintf("127.0.0.1:%d",port)
 }
 query:=func(addr,network,domain string,qtype uint16)[]net.IP{
  t.Helper()
  req:=new(mdns.Msg);req.SetQuestion(mdns.Fqdn(domain),qtype)
  c:=&mdns.Client{Net:network,Timeout:4*time.Second}
  reply,_,e:=c.Exchange(req,addr);if e!=nil{t.Fatal(e)}
  if reply.Id!=req.Id||!reply.Response||reply.Rcode!=mdns.RcodeSuccess{t.Fatalf("bad DNS reply: %v",reply)}
  ips:=[]net.IP{}
  for _,a:=range reply.Answer{
   if r,ok:=a.(*mdns.A);ok&&qtype==mdns.TypeA{ips=append(ips,r.A)}else{t.Fatalf("unexpected answer: %v",a)}
  }
  return ips
 }
 inst,addr:=start()
 defer func(){if inst!=nil{_ = inst.Close()}}()
 seen:=map[string]string{}
 _,pool,_:=net.ParseCIDR("198.18.0.0/24")
 for _,domain:=range []string{"ya.ru","chatgpt.com","static.ru","vk.com"}{
  t.Run("wire-"+domain,func(t *testing.T){
   a:=query(addr,"udp",domain,mdns.TypeA)
   b:=query(addr,"tcp",domain,mdns.TypeA)
   if len(a)!=1||len(b)!=1||!pool.Contains(a[0])||!a[0].Equal(b[0]){t.Fatalf("wire mapping mismatch %v %v",a,b)}
   for _,existing:=range seen{if existing==a[0].String(){t.Fatal("duplicate synthetic IP")}}
   seen[domain]=a[0].String()
   if upstream.count(domain)!=0{t.Fatal("synthetic DNS leaked to real resolver")}
  })
 }
 t.Run("case-normalized",func(t *testing.T){a:=query(addr,"tcp","YA.RU",mdns.TypeA);if len(a)!=1||a[0].String()!=seen["ya.ru"]{t.Fatal("case changed mapping")}})
 t.Run("pool-full-no-real-fallback",func(t *testing.T){
  for _,network:=range []string{"udp","tcp"}{if a:=query(addr,network,"overflow.ru",mdns.TypeA);len(a)!=0{t.Fatalf("pool exhaustion returned %v",a)}}
  if upstream.count("overflow.ru")!=0{t.Fatal("exhausted pool leaked DNS")}
 })
 t.Run("ipv6-and-https-no-real-fallback",func(t *testing.T){
  for _,network:=range []string{"udp","tcp"}{for _,qtype:=range []uint16{mdns.TypeAAAA,65}{if a:=query(addr,network,"unallocated.example.com",qtype);len(a)!=0{t.Fatal("unexpected record")}}}
  if upstream.count("unallocated.example.com")!=0{t.Fatal("unsupported queries leaked")}
 })
 t.Run("real-resolution-still-works",func(t *testing.T){
  resolver:=inst.GetFeature(xdns.ClientType()).(xdns.Client)
  for _,domain:=range []string{"actual.example.com","ya.ru","chatgpt.com","overflow.ru"}{
   before:=upstream.count(domain)
   ips,_,e:=resolver.LookupIP(domain,xdns.IPOption{IPv4Enable:true})
   if e!=nil||len(ips)!=1||ips[0].String()!="203.0.113.10"||upstream.count(domain)<=before{t.Fatalf("real resolution failed for %s: %v %v",domain,ips,e)}
  }
  ips,_,e:=resolver.LookupIP("static.ru",xdns.IPOption{IPv4Enable:true})
  if e!=nil||len(ips)!=1||ips[0].String()!="203.0.113.22"||upstream.count("static.ru")!=0{t.Fatalf("real static resolution failed: %v %v",ips,e)}
  // Real lookup above must not add synthetic entries or change existing ones.
  if a:=query(addr,"udp","overflow.ru",mdns.TypeA);len(a)!=0{t.Fatal("real lookup changed synthetic capacity")}
  if a:=query(addr,"tcp","ya.ru",mdns.TypeA);len(a)!=1||a[0].String()!=seen["ya.ru"]{t.Fatal("real lookup changed synthetic mapping")}
 })
 overflowBeforeRestart:=upstream.count("overflow.ru")
 if e:=inst.Close();e!=nil{t.Fatal(e)};inst=nil
 inst,addr=start()
 t.Run("wire-after-core-restart",func(t *testing.T){
  for domain,want:=range seen{ips:=query(addr,"udp",domain,mdns.TypeA);if len(ips)!=1||ips[0].String()!=want{t.Fatalf("%s changed after restart: %v",domain,ips)}}
  if a:=query(addr,"tcp","overflow.ru",mdns.TypeA);len(a)!=0||upstream.count("overflow.ru")!=overflowBeforeRestart{t.Fatal("restart reset full pool or leaked synthetic query")}
 })
}
