// Experimental persistent IPv4 mapping. Copied into a disposable pinned
// Xray source tree only. No production enablement or profile changes.
package fakedns

import (
 "bufio"
 "encoding/binary"
 "encoding/json"
 "fmt"
 "io"
 "os"
 "path/filepath"
 "strings"

 "github.com/xtls/xray-core/common/net"
)

type stableRecord struct {
 Version int    `json:"version,omitempty"`
 Pool string    `json:"pool,omitempty"`
 Limit int      `json:"limit,omitempty"`
 Domain string  `json:"domain,omitempty"`
 IP string      `json:"ip,omitempty"`
}
type stableStore struct {
 file *os.File
 lock string
 owner *os.File
 byDomain map[string]net.Address
 byIP map[string]string
 base uint32
 limit int
 failed bool
}
func validStableDomain(domain string) bool {
 if len(domain)==0||len(domain)>253||domain!=strings.ToLower(domain)||strings.HasSuffix(domain,"."){return false}
 for _,label:=range strings.Split(domain,"."){
  if len(label)==0||len(label)>63||label[0]=='-'||label[len(label)-1]=='-'{return false}
  for _,c:=range label{if !(c>='a'&&c<='z'||c>='0'&&c<='9'||c=='-'){return false}}
 }
 return true
}
func stableAddress(base uint32,index int) net.Address {
 b:=make([]byte,4);binary.BigEndian.PutUint32(b,base+uint32(index)+1)
 return net.IPAddress(b)
}
func (s *stableStore) appendRecord(r stableRecord) error{
 b,e:=json.Marshal(r);if e!=nil{return e}
 b=append(b,'\n')
 n,e:=s.file.Write(b);if e!=nil||n!=len(b){if e==nil{e=io.ErrShortWrite};return e}
 return s.file.Sync()
}
func openStableStore(dir,pool string,limit int)(s *stableStore,err error){
 if !filepath.IsAbs(dir){return nil,fmt.Errorf("stable DNS directory must be absolute")}
 info,e:=os.Stat(dir);if e!=nil||!info.IsDir(){return nil,fmt.Errorf("stable DNS directory unavailable")}
 _,subnet,e:=net.ParseCIDR(pool);if e!=nil||subnet.IP.To4()==nil{return nil,fmt.Errorf("stable DNS supports IPv4 only")}
 ones,bits:=subnet.Mask.Size()
 if bits!=32||ones<15||ones>29||limit<1||limit>65535||uint64(limit)>((uint64(1)<<uint(bits-ones))-2){return nil,fmt.Errorf("unsupported stable DNS pool or limit")}
 _,reserved,_:=net.ParseCIDR("198.18.0.0/15")
 if !reserved.Contains(subnet.IP){return nil,fmt.Errorf("pool outside reserved experimental range")}
 // Windows holds an OS-enforced, non-shareable handle for the entire
 // lifetime. Only a v2 owner marker may be recovered after process death.
 // Older markers and invalid journals remain fail closed.
 path:=filepath.Join(dir,"mapping.jsonl")
 lock:=filepath.Join(dir,"mapping.lock")
 owner,e:=acquireStableOwner(dir);if e!=nil{return nil,e}
 recovered:=false
 keepMarker:=false
 marked:=false
 owned:=&stableStore{lock:lock,owner:owner,byDomain:map[string]net.Address{},byIP:map[string]string{},base:binary.BigEndian.Uint32(subnet.IP.To4()),limit:limit}
 defer func(){
  if err!=nil{
   if owned.file!=nil{_ = owned.file.Close()}
   if marked&&!keepMarker{_ = os.Remove(lock)}
   if owner!=nil{_ = owner.Close()}
  }
 }()
 marker:=[]byte{}
 if owner!=nil{marker=[]byte("vopren-os-owner-v2\n")}
 lf,e:=os.OpenFile(lock,os.O_WRONLY|os.O_CREATE|os.O_EXCL,0600)
 if e!=nil{
  if owner==nil||!os.IsExist(e){return nil,fmt.Errorf("stable DNS ownership unavailable: %w",e)}
  old,readErr:=os.ReadFile(lock)
  if readErr!=nil||string(old)!=string(marker){return nil,fmt.Errorf("legacy or invalid DNS owner marker")}
  // An intact journal must already exist. Do not recreate an absent file
  // under a recovered marker: cached synthetic addresses may still exist.
  if fi,statErr:=os.Stat(path);statErr!=nil||!fi.Mode().IsRegular(){return nil,fmt.Errorf("DNS recovery journal unavailable")}
  recovered=true;marked=true;keepMarker=true
 }else{
  marked=true
  if _,e=lf.Write(marker);e!=nil{_ = lf.Close();return nil,e}
  if e=lf.Sync();e!=nil{_ = lf.Close();return nil,e}
  if e=lf.Close();e!=nil{return nil,e}
 }
 s=owned
 var f *os.File
 if recovered{f,e=os.OpenFile(path,os.O_RDWR|os.O_APPEND,0600);if e!=nil{return nil,e}}else{
  f,e=os.OpenFile(path,os.O_RDWR|os.O_APPEND|os.O_CREATE|os.O_EXCL,0600)
 }
 if !recovered{
  if e==nil{
   s.file=f
   if e=s.appendRecord(stableRecord{Version:1,Pool:subnet.String(),Limit:limit});e!=nil{keepMarker=true;return nil,e}
   return s,nil
  }
  if !os.IsExist(e){return nil,e}
  f,e=os.OpenFile(path,os.O_RDWR|os.O_APPEND,0600);if e!=nil{return nil,e}
 }
 s.file=f
 // Keep any recovered or invalid journal marker until explicit repair.
 keepMarker=true
 fi,e:=f.Stat();if e!=nil{return nil,e}
 if fi.Size()==0||fi.Size()>int64(limit+1)*1024{return nil,fmt.Errorf("invalid stable DNS journal size")}
 // A torn record cannot be safely ignored: the address might have been
 // returned before a crash. Refuse to start rather than reassign.
 tail:=make([]byte,1);if _,e=f.ReadAt(tail,fi.Size()-1);e!=nil||tail[0]!='\n'{return nil,fmt.Errorf("incomplete stable DNS journal")}
 scanner:=bufio.NewScanner(f);scanner.Buffer(make([]byte,1024),1024)
 row:=0
 for scanner.Scan(){
  var rec stableRecord
  if e=json.Unmarshal(scanner.Bytes(),&rec);e!=nil{return nil,e}
  if row==0{
   if rec.Version!=1||rec.Pool!=subnet.String()||rec.Limit!=limit||rec.Domain!=""||rec.IP!=""{return nil,fmt.Errorf("stable DNS journal identity mismatch")}
  }else{
   if row>limit||rec.Version!=0||rec.Pool!=""||rec.Limit!=0||!validStableDomain(rec.Domain){return nil,fmt.Errorf("invalid stable DNS journal record")}
   if _,ok:=s.byDomain[rec.Domain];ok{return nil,fmt.Errorf("duplicate domain")}
   expected:=stableAddress(s.base,row-1)
   if rec.IP!=expected.String(){return nil,fmt.Errorf("invalid or reused address")}
   s.byDomain[rec.Domain]=expected;s.byIP[rec.IP]=rec.Domain
  }
  row++
 }
 if e=scanner.Err();e!=nil{return nil,e}
 if row==0{return nil,fmt.Errorf("missing header")}
 return s,nil
}
// Caller holds Holder.mu; sync before exposing a new address.
func (s *stableStore) allocate(domain string) []net.Address {
 if s.failed||!validStableDomain(domain){return nil}
 if addr,ok:=s.byDomain[domain];ok{return []net.Address{addr}}
 if len(s.byDomain)>=s.limit{return nil}
 addr:=stableAddress(s.base,len(s.byDomain))
 if e:=s.appendRecord(stableRecord{Domain:domain,IP:addr.String()});e!=nil{s.failed=true;return nil}
 s.byDomain[domain]=addr;s.byIP[addr.String()]=domain
 return []net.Address{addr}
}
func (s *stableStore) close() error {
 // The permanent owner file is never removed, avoiding split ownership
 // through delete/recreate races. Kernel releases the handle on process exit.
 if s.owner!=nil{defer s.owner.Close()}
 if e:=s.file.Close();e!=nil{return e}
 if s.failed{return fmt.Errorf("stable DNS journal failed; ownership retained")}
 return os.Remove(s.lock)
}
