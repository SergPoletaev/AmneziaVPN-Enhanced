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
 "strings"
 "testing"
 "time"

 "github.com/xtls/xray-core/core"
 _ "github.com/xtls/xray-core/main/distro/all"
)

type policy struct {
 Deployable bool `json:"deployable"`
 DomainStrategy string `json:"domainStrategy"`
 Sniffing map[string]any `json:"sniffing"`
 Rules []map[string]any `json:"rules"`
}

func reservePort(t *testing.T) int {
 t.Helper()
 l,err:=net.Listen("tcp4","127.0.0.1:0")
 if err!=nil {t.Fatal(err)}
 port:=l.Addr().(*net.TCPAddr).Port
 if err=l.Close();err!=nil {t.Fatal(err)}
 return port
}

func request(t *testing.T, addr, host string) string {
 t.Helper()
 c,err:=net.DialTimeout("tcp4",addr,3*time.Second)
 if err!=nil {t.Fatal(err)}
 defer c.Close()
 if err=c.SetDeadline(time.Now().Add(8*time.Second));err!=nil {t.Fatal(err)}
 write:=func(b []byte){t.Helper();if n,e:=c.Write(b);e!=nil||n!=len(b){t.Fatalf("write %d/%d: %v",n,len(b),e)}}
 read:=func(n int)[]byte{t.Helper();b:=make([]byte,n);if _,e:=io.ReadFull(c,b);e!=nil{t.Fatal(e)};return b}
 write([]byte{5,1,0})
 if b:=read(2);!bytes.Equal(b,[]byte{5,0}){t.Fatalf("SOCKS auth: %v",b)}
 // Every test requests the same documentation-only IP. The two fixture
 // outbounds redirect ONLY to loopback, never to a real external host.
 write([]byte{5,1,0,1,192,0,2,10,0,80})
 reply:=read(4)
 if reply[0]!=5||reply[1]!=0{t.Fatalf("SOCKS connect: %v",reply)}
 switch reply[3]{case 1:read(4);case 4:read(16);case 3:read(int(read(1)[0]));default:t.Fatalf("bad reply %v",reply)}
 read(2)
 write([]byte(fmt.Sprintf("GET / HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n",host)))
 resp,err:=http.ReadResponse(bufio.NewReader(c),nil)
 if err!=nil{t.Fatal(err)}
 defer resp.Body.Close()
 data,err:=io.ReadAll(io.LimitReader(resp.Body,128))
 if err!=nil||resp.StatusCode!=200{t.Fatalf("response %d: %v",resp.StatusCode,err)}
 return string(data)
}

func TestPinnedCoreRouting(t *testing.T){
 raw,err:=os.ReadFile("policy.json")
 if err!=nil{t.Fatal(err)}
 var p policy
 if err=json.Unmarshal(raw,&p);err!=nil{t.Fatal(err)}
 if p.Deployable||len(p.Rules)==0||p.DomainStrategy!="AsIs"{t.Fatal("unexpected plan")}
 marker:=func(v string)*httptest.Server{return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter,r *http.Request){fmt.Fprint(w,v)}))}
 vpn:=marker("vpn-fixture");defer vpn.Close()
 direct:=marker("direct-fixture");defer direct.Close()
 port:=reservePort(t)
 outbound:=func(tag,url string)map[string]any{return map[string]any{"protocol":"freedom","tag":tag,"settings":map[string]any{"redirect":strings.TrimPrefix(url,"http://"),"finalRules":[]any{map[string]any{"action":"allow","ip":[]string{"127.0.0.1/32"}}}}}}
 config:=map[string]any{
 "log":map[string]any{"loglevel":"warning"},
 "inbounds":[]any{map[string]any{"listen":"127.0.0.1","port":port,"protocol":"socks","tag":"vopren-tun-socks","settings":map[string]any{"auth":"noauth","udp":false},"sniffing":p.Sniffing}},
 "outbounds":[]any{outbound("vopren-vpn",vpn.URL),outbound("vopren-direct",direct.URL)},
 "routing":map[string]any{"domainStrategy":p.DomainStrategy,"rules":p.Rules},
 }
 data,err:=json.Marshal(config);if err!=nil{t.Fatal(err)}
 cfg,err:=core.LoadConfig("json",bytes.NewReader(data));if err!=nil{t.Fatal(err)}
 instance,err:=core.New(cfg);if err!=nil{t.Fatal(err)}
 defer instance.Close()
 if err=instance.Start();err!=nil{t.Fatal(err)}
 address:=fmt.Sprintf("127.0.0.1:%d",port)
 for _,tc:=range []struct{host,want string}{
 {"ya.ru","direct-fixture"},{"maps.yandex.ru","direct-fixture"},
 {"video.vk.com","vpn-fixture"},{"vk.com","direct-fixture"},
 {"yandex.net","direct-fixture"},{"a.yandex.net","direct-fixture"},
 {"private.ru","vpn-fixture"},{"a.protected.yandex.net","vpn-fixture"},
 {"chatgpt.com","vpn-fixture"},{"ya.ru.example.com","vpn-fixture"},
 {"fake-yandex.net","vpn-fixture"},{"xn--e1afmkfd.xn--p1ai","direct-fixture"},
 {"site.su","direct-fixture"},{"192.0.2.10","vpn-fixture"},
 {"unknown.example.com","vpn-fixture"},
 }{
 t.Run(tc.host,func(t *testing.T){if got:=request(t,address,tc.host);got!=tc.want{t.Fatalf("got %q want %q",got,tc.want)}})
 }
 // A sniffed Host is NOT a proof that an arbitrary original destination IP
 // belongs to that domain. This is a known blocker for routeOnly production.
}
