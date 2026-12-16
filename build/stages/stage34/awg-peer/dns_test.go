package main
import ("encoding/hex";"testing")
func TestLabDNS(t *testing.T){
    q,_:=hex.DecodeString("43210100000100000000000001610664697265637404746573740000010001")
    r:=labDNS(q)
    if len(r)!=len(q)+16||r[7]!=1||hex.EncodeToString(r[len(r)-4:])!="0afd4802"{t.Fatalf("bad A response: %x",r)}
    for n:=0;n<len(q);n++{if labDNS(q[:n])!=nil{t.Fatalf("accepted truncated request %d",n)}}
    q[len(q)-4]=0;q[len(q)-3]=28
    if r:=labDNS(q);len(r)!=len(q)||r[7]!=0{t.Fatalf("bad AAAA response: %x",r)}
}
