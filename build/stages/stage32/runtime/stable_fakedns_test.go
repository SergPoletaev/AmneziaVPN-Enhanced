package runtime_test

import (
 "fmt"
 "os"
 "path/filepath"
 "sync"
 "testing"

 "github.com/xtls/xray-core/app/dns/fakedns"
 xnet "github.com/xtls/xray-core/common/net"
)

func stableHolder(t *testing.T,dir string,limit int)*fakedns.Holder{
 t.Helper()
 t.Setenv("VOPREN_EXPERIMENTAL_FAKEDNS_STORE",dir)
 h,e:=fakedns.NewFakeDNSHolderConfigOnly(&fakedns.FakeDnsPool{IpPool:"198.18.0.0/24",LruSize:int64(limit)})
 if e!=nil{t.Fatal(e)}
 if e=h.Start();e!=nil{t.Fatal(e)}
 return h
}
func oneMapping(t *testing.T,h *fakedns.Holder,domain string)xnet.Address{
 t.Helper()
 a:=h.GetFakeIPForDomain(domain)
 if len(a)!=1{t.Fatalf("mapping unavailable for %s: %v",domain,a)}
 if h.GetDomainFromFakeDNS(a[0])!=domain{t.Fatal("reverse mapping mismatch")}
 return a[0]
}
func TestExperimentalStableMapping(t *testing.T){
 if os.Getenv("VOPREN_RUN_STABLE_GATE")!="1"{t.Skip("experimental patched core only")}
 t.Run("capacity-no-reassignment-restart",func(t *testing.T){
  dir:=t.TempDir();h:=stableHolder(t,dir,4)
  names:=[]string{"chatgpt.com","ya.ru","private.ru","vk.com"}
  seen:=map[string]xnet.Address{}
  for _,name:=range names{seen[name]=oneMapping(t,h,name)}
  for i:=0;i<50;i++{if a:=h.GetFakeIPForDomain(fmt.Sprintf("new%d.ru",i));len(a)!=0{t.Fatal("capacity overflow")}}
  for n,a:=range seen{if oneMapping(t,h,n).String()!=a.String(){t.Fatal("mapping reassigned")}}
  if e:=h.Close();e!=nil{t.Fatal(e)}
  h=stableHolder(t,dir,4);defer h.Close()
  for n,a:=range seen{if h.GetDomainFromFakeDNS(a)!=n||oneMapping(t,h,n).String()!=a.String(){t.Fatal("stale address changed after restart")}}
  if len(h.GetFakeIPForDomain("another.ru"))!=0{t.Fatal("restart reset capacity")}
  if h.GetDomainFromFakeDNS(xnet.ParseAddress("198.18.0.254"))!=""{t.Fatal("unknown address mapped")}
 })
 t.Run("concurrent-unique-and-stable",func(t *testing.T){
  h:=stableHolder(t,t.TempDir(),64);defer h.Close()
  var wg sync.WaitGroup
  results:=make([][]xnet.Address,64)
  for i:=range results{wg.Add(1);go func(i int){defer wg.Done();results[i]=h.GetFakeIPForDomain(fmt.Sprintf("site%d.ru",i))}(i)}
  wg.Wait()
  ips:=map[string]bool{}
  for i,a:=range results{if len(a)!=1{t.Fatal("missing concurrent address")};if ips[a[0].String()]{t.Fatal("duplicate address")};ips[a[0].String()]=true;if h.GetDomainFromFakeDNS(a[0])!=fmt.Sprintf("site%d.ru",i){t.Fatal("wrong reverse mapping")}}
 })
 t.Run("exclusive-ownership",func(t *testing.T){
  dir:=t.TempDir();h:=stableHolder(t,dir,4);defer h.Close()
  other,e:=fakedns.NewFakeDNSHolderConfigOnly(&fakedns.FakeDnsPool{IpPool:"198.18.0.0/24",LruSize:4});if e!=nil{t.Fatal(e)}
  if e=other.Start();e==nil{_ = other.Close();t.Fatal("second writer admitted")}
 })
 t.Run("torn-journal-refused",func(t *testing.T){
  dir:=t.TempDir();h:=stableHolder(t,dir,4);oneMapping(t,h,"ya.ru");if e:=h.Close();e!=nil{t.Fatal(e)}
  f,e:=os.OpenFile(filepath.Join(dir,"mapping.jsonl"),os.O_APPEND|os.O_WRONLY,0600);if e!=nil{t.Fatal(e)}
  if _,e=f.WriteString("{");e!=nil{t.Fatal(e)};if e=f.Close();e!=nil{t.Fatal(e)}
  other,e:=fakedns.NewFakeDNSHolderConfigOnly(&fakedns.FakeDnsPool{IpPool:"198.18.0.0/24",LruSize:4});if e!=nil{t.Fatal(e)}
  if e=other.Start();e==nil{_ = other.Close();t.Fatal("torn journal accepted")}
 })
 t.Run("pool-and-capacity-mismatch-refused",func(t *testing.T){
  dir:=t.TempDir();h:=stableHolder(t,dir,4);oneMapping(t,h,"ya.ru");if e:=h.Close();e!=nil{t.Fatal(e)}
  for _,cfg:=range []*fakedns.FakeDnsPool{{IpPool:"198.18.1.0/24",LruSize:4},{IpPool:"198.18.0.0/24",LruSize:8}}{
   other,e:=fakedns.NewFakeDNSHolderConfigOnly(cfg);if e!=nil{t.Fatal(e)}
   if e=other.Start();e==nil{_ = other.Close();t.Fatal("journal identity mismatch accepted")}
  }
 })
 t.Run("stale-owner-refused",func(t *testing.T){
  dir:=t.TempDir();t.Setenv("VOPREN_EXPERIMENTAL_FAKEDNS_STORE",dir)
  if e:=os.WriteFile(filepath.Join(dir,"mapping.lock"),nil,0600);e!=nil{t.Fatal(e)}
  h,e:=fakedns.NewFakeDNSHolderConfigOnly(&fakedns.FakeDnsPool{IpPool:"198.18.0.0/24",LruSize:4});if e!=nil{t.Fatal(e)}
  if e=h.Start();e==nil{_ = h.Close();t.Fatal("stale owner ignored")}
 })
 t.Run("malformed-domains-rejected",func(t *testing.T){
  h:=stableHolder(t,t.TempDir(),4);defer h.Close()
  for _,s:=range []string{"","A.RU","a..ru","a.ru.","-a.ru","a.ru/path","a:443","a.ru\n"}{if len(h.GetFakeIPForDomain(s))!=0{t.Fatalf("accepted %q",s)}}
  oneMapping(t,h,"xn--e1afmkfd.xn--p1ai")
 })
}
