// Disposable local AWG peer, no public endpoint, no persistent keys.
package main

import (
 "crypto/ecdh"
 "crypto/rand"
 "encoding/base64"
 "encoding/hex"
 "encoding/json"
 "fmt"
 "net"
 "net/http"
 "net/netip"
 "os"
 "path/filepath"
 "strconv"
 "strings"
 "time"

 "github.com/amnezia-vpn/amneziawg-go/v3/conn"
 "github.com/amnezia-vpn/amneziawg-go/v3/device"
 "github.com/amnezia-vpn/amneziawg-go/v3/tun/netstack"
)

func check(e error){if e!=nil{panic(e)}}
func main(){
 if os.Getenv("GITHUB_ACTIONS")!="true"||os.Getenv("RUNNER_ENVIRONMENT")!="github-hosted"||os.Getenv("GITHUB_REPOSITORY")!="SergPoletaev/AmneziaVPN-Enhanced"{panic("disposable runner only")}
 if len(os.Args)!=2{panic("expected private fixture directory")}
 server,e:=ecdh.X25519().GenerateKey(rand.Reader);check(e)
 client,e:=ecdh.X25519().GenerateKey(rand.Reader);check(e)
 // Real userspace encrypted AWG peer, with an isolated TCP stack. The peer
 // cannot forward traffic to the public internet.
 tun,stack,e:=netstack.CreateNetTUN([]netip.Addr{netip.MustParseAddr("10.253.72.2")},nil,1380);check(e)
 dev:=device.NewDevice(tun,conn.NewDefaultBind(),device.NewLogger(device.LogLevelError,"lab: "))
 defer dev.Close()
 // Distinct nonstandard headers and padding, not just standard WireGuard.
 awg:="jc=2\njmin=40\njmax=70\ns1=13\ns2=17\nh1=1111\nh2=2222\nh3=3333\nh4=4444\n"
 check(dev.IpcSet(fmt.Sprintf("private_key=%s\nlisten_port=0\n%spublic_key=%s\nallowed_ip=10.253.72.1/32\n",hex.EncodeToString(server.Bytes()),awg,hex.EncodeToString(client.PublicKey().Bytes()))))
 check(dev.Up())
 // Retrieve the OS-assigned port from the actual bound device.
 state,e:=dev.IpcGet();check(e)
 port:=0
 for _,line:=range strings.Split(state,"\n"){
  if v,ok:=strings.CutPrefix(line,"listen_port=");ok{port,e=strconv.Atoi(v);check(e);break}
 }
 if port<1||port>65535{panic("AWG did not report a bound UDP port")}
 fmt.Printf("AWG peer bound dynamic UDP port %d\n",port)
 listener,e:=stack.ListenTCP(&net.TCPAddr{IP:net.ParseIP("10.253.72.2"),Port:18080});check(e)
 defer listener.Close()
 dns,e:=stack.ListenUDP(&net.UDPAddr{IP:net.ParseIP("10.253.72.2"),Port:15353});check(e)
 defer dns.Close()
 go func(){
  buf:=make([]byte,4096)
  for {n,addr,e:=dns.ReadFrom(buf);if e!=nil{return};if r:=labDNS(buf[:n]);r!=nil{if _,e=dns.WriteTo(r,addr);e!=nil{return}}}
 }()
 mux:=http.NewServeMux()
 mux.HandleFunc("/awg-proof",func(w http.ResponseWriter,r *http.Request){
  if r.RemoteAddr==""{http.Error(w,"no source",500);return}
  fmt.Fprint(w,"AWG-PEER-OK "+r.RemoteAddr)
 })
 config:=fmt.Sprintf("[Interface]\nPrivateKey = %s\nAddress = 10.253.72.1/30\nMTU = 1380\nTable = off\nJc = 2\nJmin = 40\nJmax = 70\nS1 = 13\nS2 = 17\nH1 = 1111\nH2 = 2222\nH3 = 3333\nH4 = 4444\n\n[Peer]\nPublicKey = %s\nEndpoint = 127.0.0.1:%d\nAllowedIPs = 10.253.72.2/32\nPersistentKeepalive = 2\n",base64.StdEncoding.EncodeToString(client.Bytes()),base64.StdEncoding.EncodeToString(server.PublicKey().Bytes()),port)
 // Only generated test credentials; do not print or upload this file.
 b,e:=json.Marshal(map[string]string{"config":config});check(e)
 dir:=os.Args[1];tmp:=filepath.Join(dir,"fixture.tmp")
 check(os.WriteFile(tmp,b,0600));check(os.Rename(tmp,filepath.Join(dir,"fixture.json")))
 srv:=&http.Server{Handler:mux,ReadHeaderTimeout:5*time.Second,WriteTimeout:5*time.Second}
 check(srv.Serve(listener))
}
