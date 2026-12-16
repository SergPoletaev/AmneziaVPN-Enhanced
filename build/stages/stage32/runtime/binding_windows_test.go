//go:build windows

package runtime_test

import (
 "context"
 "net"
 "os"
 "testing"
 "time"

 xnet "github.com/xtls/xray-core/common/net"
 "github.com/xtls/xray-core/transport/internet"
)

// All sockets use loopback. The invalid interface proves whether an explicit
// binding failure is propagated; it does not test physical Ethernet or WFP.
func TestWindowsExplicitInterfaceFailure(t *testing.T) {
 mode:=os.Getenv("VOPREN_BINDING_EXPECT")
 if mode!="baseline"&&mode!="patched"{t.Fatal("set VOPREN_BINDING_EXPECT to baseline or patched")}
 missing:="VoPreN-no-such-interface-6e7616ef"
 if _,err:=net.InterfaceByName(missing);err==nil{t.Fatal("fixture interface unexpectedly exists")}
 d:=&internet.DefaultSystemDialer{}
 for _,network:=range []string{"tcp","udp"}{
  for _,invalid:=range []bool{false,true}{
   name:="normal";if invalid{name="invalid-interface"}
   t.Run(network+"/"+name,func(t *testing.T){
    var port int
    var tcp *net.TCPListener
    var udp *net.UDPConn
    if network=="tcp"{
     l,e:=net.ListenTCP("tcp4",&net.TCPAddr{IP:net.ParseIP("127.0.0.1")});if e!=nil{t.Fatal(e)}
     tcp=l;defer tcp.Close();port=tcp.Addr().(*net.TCPAddr).Port
    }else{
     l,e:=net.ListenUDP("udp4",&net.UDPAddr{IP:net.ParseIP("127.0.0.1")});if e!=nil{t.Fatal(e)}
     udp=l;defer udp.Close();port=udp.LocalAddr().(*net.UDPAddr).Port
    }
    dest:=xnet.TCPDestination(xnet.ParseAddress("127.0.0.1"),xnet.Port(port))
    if network=="udp"{dest=xnet.UDPDestination(xnet.ParseAddress("127.0.0.1"),xnet.Port(port))}
    var opts *internet.SocketConfig
    if invalid{opts=&internet.SocketConfig{Interface:missing}}
    ctx,cancel:=context.WithTimeout(context.Background(),5*time.Second);defer cancel()
    c,err:=d.Dial(ctx,nil,dest,opts)
    if invalid&&mode=="patched"{
     if c!=nil{_ = c.Close();t.Fatal("invalid interface returned a live socket")}
     if err==nil{t.Fatal("binding error was not propagated")}
     return
    }
    if err!=nil||c==nil{t.Fatalf("expected successful loopback dial: %v",err)}
    defer c.Close()
    if _,err=c.Write([]byte("fixture"));err!=nil{t.Fatal(err)}
    buf:=make([]byte,16)
    if tcp!=nil{
     _=tcp.SetDeadline(time.Now().Add(3*time.Second))
     peer,e:=tcp.AcceptTCP();if e!=nil{t.Fatal(e)};defer peer.Close()
     _=peer.SetReadDeadline(time.Now().Add(3*time.Second))
     if n,e:=peer.Read(buf);e!=nil||string(buf[:n])!="fixture"{t.Fatalf("TCP marker missing: %v",e)}
    }else{
     _=udp.SetReadDeadline(time.Now().Add(3*time.Second))
     if n,_,e:=udp.ReadFromUDP(buf);e!=nil||string(buf[:n])!="fixture"{t.Fatalf("UDP marker missing: %v",e)}
    }
   })
  }
 }
}
