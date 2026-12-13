package main

import (
    "encoding/binary"
    "strings"
)

// Respond only to the two synthetic names. No external DNS forwarding.
func labDNS(q []byte) []byte {
    if len(q)<17 || binary.BigEndian.Uint16(q[4:6])!=1 || q[2]&0xf8!=0 {return nil}
    p:=12
    labels:=[]string{}
    for {
        if p>=len(q){return nil}
        n:=int(q[p]);p++
        if n==0{break}
        if n>63||p+n>len(q){return nil}
        labels=append(labels,string(q[p:p+n]));p+=n
    }
    if p+4>len(q)||binary.BigEndian.Uint16(q[p+2:p+4])!=1{return nil}
    name:=strings.ToLower(strings.Join(labels,"."))
    typ:=binary.BigEndian.Uint16(q[p:p+2])
    p+=4
    r:=append([]byte(nil),q[:p]...)
    r[2]=0x81;r[3]=0x80
    for i:=6;i<12;i++{r[i]=0}
    if name!="a.direct.test"&&name!="b.vpn.test"{r[3]=0x83;return r}
    if typ!=1{return r}
    r[7]=1
    return append(r,0xc0,0x0c,0,1,0,1,0,0,0,30,0,4,10,253,72,2)
}
