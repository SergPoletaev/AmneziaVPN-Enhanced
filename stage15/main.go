// Portable diagnostic, not a VPN client. Uses the libagw v1.0.8 code at the official license commit.
package main

import (
 "bytes"
 "compress/zlib"
 "context"
 "crypto/rand"
 "crypto/rsa"
 "crypto/x509"
 "encoding/base64"
 "encoding/hex"
 "encoding/json"
 "encoding/pem"
 "io"
 "net"
 "net/http"
 "os"
 "strings"
 "time"

 "github.com/amnezia-vpn/libagw/gateway"
)

const max = 1024*1024
const gatewayURL = "http://gw.amnezia.org:80/"
const gatewayHost = "gw.amnezia.org"

type input struct {
 Action string `json:"action"`
 Key string `json:"key"`
 PublicPEM string `json:"public_pem"`
}
type config struct {
 Version int `json:"config_version"`
 Format int `json:"format_version"`
 API struct {
  Service string `json:"service_type"`
  Country string `json:"user_country_code"`
  Test bool `json:"is_test_purchase"`
 } `json:"api_config"`
 Auth struct { Key string `json:"api_key"` } `json:"auth_data"`
}
type result struct {
 Schema int `json:"schema"`
 Status string `json:"status"`
 KeyRecognized bool `json:"key_recognized"`
 GatewayKeyReady bool `json:"gateway_key_ready"`
 RequestStarted bool `json:"request_started"`
 ReplyDecrypted bool `json:"reply_decrypted"`
 HTTPStatus int `json:"api_status"`
 Countries int `json:"country_count"`
 ExpiryFieldPresent bool `json:"expiry_field_present"`
 DNSOK bool `json:"dns_ok"`
 TCPOK bool `json:"tcp_ok"`
 Elapsed int64 `json:"elapsed_ms"`
}
func parseKey(s string) (config,bool) {
 var c config
 s=strings.TrimSpace(s)
 if !strings.HasPrefix(s,"vpn://") || len(s)>max {return c,false}
 enc:=strings.TrimPrefix(s,"vpn://")
 raw,err:=base64.RawURLEncoding.DecodeString(strings.TrimRight(enc,"="))
 if err!=nil || len(raw)==0{return c,false}
 // Qt qCompress and the upstream export's 000000ff signature both
 // have four leading bytes before zlib. Limit actual decompressed data.
 if len(raw)>4 {
  if zr,e:=zlib.NewReader(bytes.NewReader(raw[4:]));e==nil {
   data,e:=io.ReadAll(io.LimitReader(zr,max+1))
   closeErr:=zr.Close()
   if e!=nil || closeErr!=nil || len(data)>max{return c,false}
   raw=data
  }
 }
 if json.Unmarshal(raw,&c)!=nil{return c,false}
 return c,c.Version==2 && c.Format>=0 && c.Format<=1 && c.API.Service=="amnezia-premium" && !c.API.Test && strings.TrimSpace(c.Auth.Key)!="" && len(c.Auth.Key)<=65536
}
func validPEM(s string) bool {
 if len(s)>32768{return false}
 b,tail:=pem.Decode([]byte(s))
 if b==nil || b.Type!="PUBLIC KEY" || len(bytes.TrimSpace(tail))!=0{return false}
 k,e:=x509.ParsePKIXPublicKey(b.Bytes)
 if e!=nil{return false}
 pub,ok:=k.(*rsa.PublicKey)
 return ok && pub.N.BitLen()>=2048 && pub.E>=3
}
func uuid() string {
 var b [16]byte
 if _,e:=rand.Read(b[:]);e!=nil{return ""}
 b[6]=(b[6]&0x0f)|0x40;b[8]=(b[8]&0x3f)|0x80
 s:=hex.EncodeToString(b[:])
 return s[:8]+"-"+s[8:12]+"-"+s[12:16]+"-"+s[16:20]+"-"+s[20:]
}
func summarizeReply(data []byte, r *result) {
 var v struct {
  HTTPStatus int `json:"http_status"`
  Countries []json.RawMessage `json:"available_countries"`
  EndDate string `json:"subscription_end_date"`
 }
 if len(data)>max || json.Unmarshal(data,&v)!=nil {r.Status="invalid_reply";return}
 r.HTTPStatus=v.HTTPStatus
 r.Countries=len(v.Countries)
 r.ExpiryFieldPresent=v.EndDate!=""
 if v.HTTPStatus>=300 {r.Status="api_rejected";return}
 if r.ExpiryFieldPresent || r.Countries>0 {r.Status="account_info_received"} else {r.Status="reply_without_account_metadata"}
}
func run(in input) (r result) {
 r.Schema=1
 start:=time.Now()
 defer func(){r.Elapsed=time.Since(start).Milliseconds()}()
 if in.Action=="connectivity" {
  ctx,cancel:=context.WithTimeout(context.Background(),6*time.Second);defer cancel()
  ips,e:=net.DefaultResolver.LookupHost(ctx,gatewayHost)
  r.DNSOK=e==nil && len(ips)>0
  if r.DNSOK {d:=net.Dialer{};c,e:=d.DialContext(ctx,"tcp",gatewayHost+":80");if e==nil{r.TCPOK=true;c.Close()}}
  r.Status="connectivity_checked";return
 }
 if in.Action!="inspect" && in.Action!="account" {r.Status="invalid_action";return}
 c,ok:=parseKey(in.Key)
 r.KeyRecognized=ok
 r.GatewayKeyReady=validPEM(in.PublicPEM)
 if !ok {r.Status="unsupported_or_invalid_key";return}
 if !r.GatewayKeyReady {r.Status="gateway_public_key_missing_or_invalid";return}
 if in.Action=="inspect" {r.Status="ready_for_explicit_account_request";return}
 id:=uuid()
 if id=="" {r.Status="local_failure";return}
 // Mirror the upstream account_info request shape, but identify this tool
 // independently. No v1/config, subscription modifications or tunnel creation.
 payload,e:=json.Marshal(map[string]any{
  "os_version":"windows","app_version":"5.1.1.10","cli_version":"5.1.1.10",
  "cli_name":"AmneziaVPN Enhanced Diagnostic","app_language":"ru","installation_uuid":id,
  "user_country_code":c.API.Country,"service_type":c.API.Service,
  "auth_data":map[string]string{"api_key":c.Auth.Key},"subscription_status":"active",
 })
 if e!=nil {r.Status="local_failure";return}
 ctx,cancel:=context.WithTimeout(context.Background(),15*time.Second);defer cancel()
 // Fixed upstream direct endpoint; no arbitrary endpoint override, no S3
 // discovery, no proxy env, no redirects and no TLS bypass.
 tr:=&http.Transport{DialContext:(&net.Dialer{Timeout:6*time.Second}).DialContext, TLSHandshakeTimeout:6*time.Second}
 defer tr.CloseIdleConnections()
 httpClient:=&http.Client{Transport:tr,Timeout:8*time.Second,CheckRedirect:func(*http.Request,[]*http.Request)error{return http.ErrUseLastResponse}}
 client:=gateway.New(gateway.Config{GatewayEndpoint:gatewayURL,PublicKeyPEM:[]byte(in.PublicPEM),RequestTimeout:6*time.Second,HTTPClient:httpClient})
 r.RequestStarted=true
 reply,err:=client.Post(ctx,"v1/account_info",payload,gateway.PostOptions{ServiceType:c.API.Service,UserCountryCode:c.API.Country})
 if err!=nil {r.Status="gateway_transport_or_crypto_error";return}
 r.ReplyDecrypted=true
 summarizeReply(reply.Body,&r)
 return
}
func main(){
 var in input
 raw,e:=io.ReadAll(io.LimitReader(os.Stdin,2*max+1))
 if e!=nil || len(raw)>2*max || json.Unmarshal(raw,&in)!=nil {
  json.NewEncoder(os.Stdout).Encode(result{Schema:1,Status:"invalid_input"});return
 }
 // Only the fixed result schema ever leaves stdout. No library trace, input,
 // endpoint addresses, PEM, returned raw data or account credentials.
 json.NewEncoder(os.Stdout).Encode(run(in))
}
