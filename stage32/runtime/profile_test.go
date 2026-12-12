package runtime_test

import (
 "bytes"
 "encoding/json"
 "reflect"
 "testing"

 "github.com/xtls/xray-core/core"
 "vopren-stage32-runtime/profile"
)

const nativeVLESS = `{"log":{"loglevel":"error"},"inbounds":[{"listen":"127.0.0.1","port":10808,"protocol":"socks","settings":{"udp":true,"auth":"password","accounts":[{"user":"fixture","pass":"fixture"}]}}],"outbounds":[{"protocol":"vless","settings":{"vnext":[{"address":"192.0.2.10","port":443,"users":[{"id":"a33ca7b4-59a5-43f0-8dc5-7303fb621e67","encryption":"none"}]}]},"streamSettings":{"network":"tcp","security":"tls","tlsSettings":{"serverName":"fixture.example.com","allowInsecure":false}}}]}`
func TestNativeProfileCompiler(t *testing.T){
 opt:=profile.Options{Interface:"fixture Ethernet",DirectDNS:"192.0.2.53",VPNDNS:"198.51.100.53",Direct:[]string{"domain:ru","full:vk.com"},VPNOnly:[]string{"full:private.ru"}}
 var original map[string]any
 if e:=json.Unmarshal([]byte(nativeVLESS),&original);e!=nil{t.Fatal(e)}
 t.Run("core-accepts-and-preserves-transport",func(t *testing.T){
  b,e:=profile.Compile([]byte(nativeVLESS),opt);if e!=nil{t.Fatal(e)}
  if _,e=core.LoadConfig("json",bytes.NewReader(b));e!=nil{t.Fatal(e)}
  var actual map[string]any;if e=json.Unmarshal(b,&actual);e!=nil{t.Fatal(e)}
  old:=original["outbounds"].([]any)[0].(map[string]any)
  v:=actual["outbounds"].([]any)[1].(map[string]any)
  if !reflect.DeepEqual(old["settings"],v["settings"]){t.Fatal("VLESS settings changed")}
  stream:=v["streamSettings"].(map[string]any);sock:=stream["sockopt"].(map[string]any)
  if sock["interface"]!=opt.Interface{t.Fatal("VPN binding missing")}
  delete(stream,"sockopt")
  if !reflect.DeepEqual(stream,old["streamSettings"]){t.Fatal("security settings changed")}
  rules:=actual["routing"].(map[string]any)["rules"].([]any)
  if rules[3].(map[string]any)["outboundTag"]!="vopren-vpn"||rules[4].(map[string]any)["outboundTag"]!="vopren-direct"{t.Fatal("exception priority changed")}
  if actual["outbounds"].([]any)[0].(map[string]any)["protocol"]!="blackhole"{t.Fatal("unsafe default")}
 })
 for _,tc:=range []struct{name,from,to string}{
  {"custom-routing",`"log":{"loglevel":"error"}`,`"routing":{},"log":{"loglevel":"error"}`},
  {"hostname-bootstrap",`"192.0.2.10"`,`"vpn.example.com"`},
  {"no-auth",`"password"`,`"noauth"`},
  {"no-tls",`"security":"tls"`,`"security":"none"`},
  {"custom-sockopt",`"network":"tcp"`,`"network":"tcp","sockopt":{"interface":"other"}`},
 }{
  t.Run(tc.name,func(t *testing.T){changed:=bytes.Replace([]byte(nativeVLESS),[]byte(tc.from),[]byte(tc.to),1);if bytes.Equal(changed,[]byte(nativeVLESS)){t.Fatal("fixture not changed")};if _,e:=profile.Compile(changed,opt);e==nil{t.Fatal("unsupported profile accepted")}})
 }
 t.Run("bad-options",func(t *testing.T){
  for _,bad:=range []profile.Options{{DirectDNS:"192.0.2.53",VPNDNS:"198.51.100.53"},{Interface:"Ethernet",DirectDNS:"192.0.2.53",VPNDNS:"192.0.2.53"},{Interface:"Ethernet",DirectDNS:"dns.example.com",VPNDNS:"198.51.100.53"},{Interface:"Ethernet",DirectDNS:"192.0.2.53",VPNDNS:"198.51.100.53",Direct:[]string{"regexp:.*"}}}{if _,e:=profile.Compile([]byte(nativeVLESS),bad);e==nil{t.Fatal("invalid options accepted")}}
 })
}
