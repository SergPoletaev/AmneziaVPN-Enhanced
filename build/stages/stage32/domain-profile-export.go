//go:build windows

package main

/*
#include <stdlib.h>
*/
import "C"

import (
 "bytes"
 "encoding/json"
 "io"
 "net"
 "os"
 "path/filepath"
 "strings"

 "github.com/xtls/xray-core/core"
 "xray_binding/voprenprofile"
)

type voprenOptions struct {
 InterfaceIndex int      `json:"interfaceIndex"`
 NativeTUN bool           `json:"nativeTun"`
 SourceIPv4 string        `json:"sourceIPv4"`
 DirectDNS string        `json:"directDNS"`
 VPNDNS string           `json:"vpnDNS"`
 Direct []string         `json:"direct"`
 VPNOnly []string        `json:"vpnOnly"`
 DefaultDirect bool      `json:"defaultDirect"`
}

//export vopren_xray_compile_domain_profile
func vopren_xray_compile_domain_profile(native, options *C.char, output **C.char) *C.char {
 if output==nil{return C.CString("missing output pointer")}
 *output=nil
 if native==nil||options==nil{return C.CString("missing profile or options")}
 raw,optRaw:=C.GoString(native),C.GoString(options)
 if len(raw)>2*1024*1024||len(optRaw)>8*1024*1024{return C.CString("profile or options too large")}
 var opt voprenOptions
 decoder:=json.NewDecoder(strings.NewReader(optRaw));decoder.DisallowUnknownFields()
 if e:=decoder.Decode(&opt);e!=nil{return C.CString("invalid profile options")}
 if e:=decoder.Decode(new(any));e!=io.EOF{return C.CString("trailing profile options")}
 if opt.InterfaceIndex<=0{return C.CString("missing interface index")}
 iface,e:=net.InterfaceByIndex(opt.InterfaceIndex)
 if e!=nil||iface.Flags&net.FlagUp==0||iface.Flags&net.FlagLoopback!=0{return C.CString("selected adapter unavailable")}
 // Go's interface name is used, not a Qt GUID or display label.
 addresses,e:=iface.Addrs();if e!=nil{return C.CString("adapter addresses unavailable")}
 hasV4:=false
 for _,a:=range addresses{if n,ok:=a.(*net.IPNet);ok&&n.IP.To4()!=nil&&n.IP.IsGlobalUnicast()&&!n.IP.IsLinkLocalUnicast()&&(!opt.NativeTUN||n.IP.Equal(net.ParseIP(opt.SourceIPv4))){hasV4=true;break}}
 if !hasV4{return C.CString("selected adapter has no usable IPv4")}
 compiled,e:=profile.Compile([]byte(raw),profile.Options{Interface:iface.Name,NativeTUN:opt.NativeTUN,SourceIPv4:opt.SourceIPv4,DirectDNS:opt.DirectDNS,VPNDNS:opt.VPNDNS,Direct:opt.Direct,VPNOnly:opt.VPNOnly,DefaultDirect:opt.DefaultDirect})
 if e!=nil{return C.CString("unsupported native domain profile")}
 // Preflight only: no global configuration, sockets, DNS or routes changed.
 if _,e=core.LoadConfig("json",bytes.NewReader(compiled));e!=nil{return C.CString("generated profile rejected by pinned core")}
 *output=C.CString(string(compiled))
 return nil
}

//export vopren_xray_set_stable_store
func vopren_xray_set_stable_store(path *C.char) *C.char {
 if server!=nil||path==nil{return C.CString("engine busy or missing store")}
 dir:=C.GoString(path)
 if dir==""{
  if e:=os.Unsetenv("VOPREN_EXPERIMENTAL_FAKEDNS_STORE");e!=nil{return C.CString("store reset failed")}
  return nil
 }
 if !filepath.IsAbs(dir){return C.CString("invalid store path")}
 if info,e:=os.Stat(dir);e!=nil||!info.IsDir(){return C.CString("store unavailable")}
 if e:=os.Setenv("VOPREN_EXPERIMENTAL_FAKEDNS_STORE",dir);e!=nil{return C.CString("store selection failed")}
 return nil
}
