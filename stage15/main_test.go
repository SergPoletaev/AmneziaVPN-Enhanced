package main

import (
 "bytes"
 "compress/zlib"
 "crypto/rand"
 "crypto/rsa"
 "crypto/x509"
 "encoding/base64"
 "encoding/json"
 "encoding/pem"
 "strings"
 "testing"
)
const fixture = "{\"config_version\":2,\"api_config\":{\"service_type\":\"amnezia-premium\",\"user_country_code\":\"RU\"},\"auth_data\":{\"api_key\":\"SYNTHETIC_NOT_A_REAL_CREDENTIAL\"}}"
func key(raw []byte) string{return "vpn://"+base64.RawURLEncoding.EncodeToString(raw)}
func TestKeyAndRedaction(t *testing.T){
 var b bytes.Buffer
 b.Write([]byte{0,0,0,255})
 zw:=zlib.NewWriter(&b);zw.Write([]byte(fixture));zw.Close()
 for _,k:=range []string{key([]byte(fixture)),key(b.Bytes())}{
  r:=run(input{Action:"inspect",Key:k})
  if !r.KeyRecognized || r.RequestStarted || r.Status!="gateway_public_key_missing_or_invalid"{t.Fatalf("unexpected preflight: %+v",r)}
  out,_:=json.Marshal(r)
  if strings.Contains(string(out),"SYNTHETIC")||strings.Contains(string(out),"vpn://"){t.Fatal("credential leaked")}
 }
 for _,k:=range []string{"bad",key([]byte("{}")),key([]byte(strings.ReplaceAll(fixture,"amnezia-premium","amnezia-free")))}{
  if _,ok:=parseKey(k);ok{t.Fatal("invalid key accepted")}
 }
 r:=run(input{Action:"account",Key:key([]byte(fixture)),PublicPEM:"not a PEM"})
 if r.RequestStarted || r.ReplyDecrypted {t.Fatal("network on missing key")}
}
func TestPEMAndAccountSummary(t *testing.T){
 k,e:=rsa.GenerateKey(rand.Reader,2048);if e!=nil{t.Fatal(e)}
 pub,e:=x509.MarshalPKIXPublicKey(&k.PublicKey);if e!=nil{t.Fatal(e)}
 p:=string(pem.EncodeToMemory(&pem.Block{Type:"PUBLIC KEY",Bytes:pub}))
 r:=run(input{Action:"inspect",Key:key([]byte(fixture)),PublicPEM:p})
 if !r.GatewayKeyReady||r.RequestStarted||r.Status!="ready_for_explicit_account_request"{t.Fatalf("bad PEM preflight: %+v",r)}
 r=result{}
 summarizeReply([]byte("{\"http_status\":200,\"available_countries\":[{},{}],\"subscription_end_date\":\"test\",\"auth_data\":{\"api_key\":\"SYNTHETIC\"}}"),&r)
 if r.Status!="account_info_received"||r.Countries!=2||!r.ExpiryFieldPresent{t.Fatalf("bad reply summary: %+v",r)}
 out,_:=json.Marshal(r);if strings.Contains(string(out),"SYNTHETIC"){t.Fatal("reply leak")}
 summarizeReply([]byte("{\"http_status\":402,\"message\":\"SECRET\"}"),&r)
 if r.Status!="api_rejected"||r.HTTPStatus!=402{t.Fatal("API error not recognized")}
}
