//go:build windows

package runtime_test

import (
 "context"
 "fmt"
 "io"
 "net"
 "os"
 "strconv"
 "syscall"
 "testing"
 "time"

 xnet "github.com/xtls/xray-core/common/net"
 "github.com/xtls/xray-core/transport/internet"
)

// Verify the actual Windows socket option on the active runner adapter.
// Self-address traffic stays on the local machine; not physical wire proof.
func TestWindowsSelectedAdapter(t *testing.T){
 idx,e:=strconv.Atoi(os.Getenv("VOPREN_TEST_IFINDEX"));if e!=nil||idx<=0{t.Fatal("missing selected interface")}
 ip:=net.ParseIP(os.Getenv("VOPREN_TEST_IFIP")).To4();if ip==nil{t.Fatal("missing IPv4")}
 iface,e:=net.InterfaceByIndex(idx);if e!=nil{t.Fatal(e)}
 if iface.Flags&net.FlagUp==0||iface.Flags&net.FlagLoopback!=0{t.Fatal("not active non-loopback adapter")}
 addrs,e:=iface.Addrs();if e!=nil{t.Fatal(e)}
 found:=false;for _,a:=range addrs{if n,ok:=a.(*net.IPNet);ok&&n.IP.Equal(ip){found=true}}
 if !found{t.Fatal("IPv4 is not on selected adapter")}
 t.Logf("Selected non-loopback interface index %d",idx)
 d:=&internet.DefaultSystemDialer{}
 for _,network:=range []string{"tcp","udp"}{
  t.Run(network,func(t *testing.T){
   var dest xnet.Destination
   var tcp *net.TCPListener
   var udp *net.UDPConn
   if network=="tcp"{tcp,e=net.ListenTCP("tcp4",&net.TCPAddr{IP:ip});if e!=nil{t.Fatal(e)};defer tcp.Close();dest=xnet.TCPDestination(xnet.IPAddress(ip),xnet.Port(tcp.Addr().(*net.TCPAddr).Port))}else{udp,e=net.ListenUDP("udp4",&net.UDPAddr{IP:ip});if e!=nil{t.Fatal(e)};defer udp.Close();dest=xnet.UDPDestination(xnet.IPAddress(ip),xnet.Port(udp.LocalAddr().(*net.UDPAddr).Port))}
   ctx,cancel:=context.WithTimeout(context.Background(),5*time.Second);defer cancel()
   c,e:=d.Dial(ctx,xnet.IPAddress(ip),dest,&internet.SocketConfig{Interface:iface.Name});if e!=nil{t.Fatal(e)};defer c.Close()
   raw:=any(c)
   if p,ok:=c.(*internet.PacketConnWrapper);ok{raw=p.PacketConn}
   sc,ok:=raw.(syscall.Conn);if !ok{t.Fatalf("no raw socket: %T",raw)}
   rc,e:=sc.SyscallConn();if e!=nil{t.Fatal(e)}
   var val int;var se error
   if e=rc.Control(func(fd uintptr){val,se=syscall.GetsockoptInt(syscall.Handle(fd),syscall.IPPROTO_IP,31)});e!=nil||se!=nil{t.Fatalf("IP_UNICAST_IF readback: %v %v",e,se)}
   // Winsock IP_UNICAST_IF: SET uses network byte order; GET returns host byte order.
   if got:=uint32(val);got!=uint32(idx){t.Fatalf("IP_UNICAST_IF=%d want %d",got,idx)}
   t.Logf("IP_UNICAST_IF readback=%d (host byte order)",val)
   host,_,e:=net.SplitHostPort(c.LocalAddr().String());if e!=nil||!net.ParseIP(host).Equal(ip){t.Fatalf("source address mismatch: %v",e)}
   if _,e=c.Write([]byte("vopren"));e!=nil{t.Fatal(e)}
   b:=make([]byte,6)
   if tcp!=nil{_ = tcp.SetDeadline(time.Now().Add(3*time.Second));peer,e:=tcp.AcceptTCP();if e!=nil{t.Fatal(e)};defer peer.Close();_ = peer.SetReadDeadline(time.Now().Add(3*time.Second));if _,e=io.ReadFull(peer,b);e!=nil{t.Fatal(e)}}else{_ = udp.SetReadDeadline(time.Now().Add(3*time.Second));n,peer,e:=udp.ReadFromUDP(b);if e!=nil||n!=len(b)||!peer.IP.Equal(ip){t.Fatal(fmt.Errorf("UDP receipt mismatch: %v",e))}}
   if string(b)!="vopren"{t.Fatal("marker mismatch")}
  })
 }
}
