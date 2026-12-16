// Narrow proof of WFP lifetime semantics. Never installs a system-wide guard.
// Only a dynamically selected high TCP port on 127.0.0.1, on a disposable runner.
#include <winsock2.h>
#include <windows.h>
#include <rpc.h>
#include <objbase.h>
#include <initguid.h>
#include <fwpmu.h>
#include <iostream>
#include <string>
#include <cwchar>
#include <cstdlib>
#include <stdexcept>

static constexpr wchar_t layerName[]=L"VoPreN isolated crash fence laboratory";
static constexpr wchar_t blockName[]=L"VoPreN isolated persistent TCP block";
static constexpr wchar_t permitName[]=L"VoPreN isolated dynamic TCP permit";
struct Engine {
    HANDLE h=nullptr;
    explicit Engine(bool dynamic) {
        FWPM_SESSION0 s{};
        s.displayData.name=const_cast<wchar_t*>(layerName);
        s.flags=dynamic?FWPM_SESSION_FLAG_DYNAMIC:0;
        s.txnWaitTimeoutInMSec=5000;
        DWORD e=FwpmEngineOpen0(nullptr,RPC_C_AUTHN_WINNT,nullptr,&s,&h);
        if(e!=ERROR_SUCCESS)throw e;
    }
    ~Engine(){if(h)FwpmEngineClose0(h);}
    Engine(const Engine&)=delete;
};
static void check(DWORD e){if(e!=ERROR_SUCCESS)throw e;}
static bool env(const wchar_t *name,const wchar_t *value) {
    wchar_t buf[256]{};
    return GetEnvironmentVariableW(name,buf,256)>0 && std::wstring(buf)==value;
}
static GUID guid(const wchar_t *text) {
    GUID g{};
    if(FAILED(CLSIDFromString(text,&g))||IsEqualGUID(g,GUID_NULL))
        throw std::runtime_error("invalid GUID");
    return g;
}
static FWPM_FILTER_CONDITION0 cond(const GUID &k,FWP_DATA_TYPE t) {
    FWPM_FILTER_CONDITION0 c{};c.fieldKey=k;c.matchType=FWP_MATCH_EQUAL;c.conditionValue.type=t;return c;
}
struct Scope {
    GUID sub,block,permit;
    UINT16 port;
    bool matches(const FWPM_FILTER0 &f,bool allow) const {
        if(!IsEqualGUID(f.subLayerKey,sub)||!IsEqualGUID(f.layerKey,FWPM_LAYER_ALE_AUTH_CONNECT_V4)
            ||!f.displayData.name||std::wstring(f.displayData.name)!=(allow?permitName:blockName)
            ||f.action.type!=(allow?FWP_ACTION_PERMIT:FWP_ACTION_BLOCK)
            ||bool(f.flags&FWPM_FILTER_FLAG_PERSISTENT)==allow||f.numFilterConditions!=3)
            return false;
        bool ip=false,pt=false,tcp=false;
        for(UINT32 i=0;i<f.numFilterConditions;++i){
            const auto &c=f.filterCondition[i];
            if(c.matchType!=FWP_MATCH_EQUAL)return false;
            if(IsEqualGUID(c.fieldKey,FWPM_CONDITION_IP_REMOTE_ADDRESS)&&c.conditionValue.type==FWP_UINT32&&c.conditionValue.uint32==0x7f000001U)ip=true;
            else if(IsEqualGUID(c.fieldKey,FWPM_CONDITION_IP_REMOTE_PORT)&&c.conditionValue.type==FWP_UINT16&&c.conditionValue.uint16==port)pt=true;
            else if(IsEqualGUID(c.fieldKey,FWPM_CONDITION_IP_PROTOCOL)&&c.conditionValue.type==FWP_UINT8&&c.conditionValue.uint8==IPPROTO_TCP)tcp=true;
            else return false;
        }
        return ip&&pt&&tcp;
    }
    bool hasLayer(HANDLE h) const {
        FWPM_SUBLAYER0 *p=nullptr;
        DWORD e=FwpmSubLayerGetByKey0(h,&sub,&p);
        if(e==FWP_E_SUBLAYER_NOT_FOUND)return false;
        check(e);
        const bool owned=p->displayData.name&&std::wstring(p->displayData.name)==layerName&&(p->flags&FWPM_SUBLAYER_FLAG_PERSISTENT);
        FwpmFreeMemory0(reinterpret_cast<void**>(&p));
        if(!owned)throw std::runtime_error("foreign sublayer; refusing");
        return true;
    }
    bool hasFilter(HANDLE h,bool allow) const {
        FWPM_FILTER0 *p=nullptr;
        DWORD e=FwpmFilterGetByKey0(h,allow?&permit:&block,&p);
        if(e==FWP_E_FILTER_NOT_FOUND)return false;
        check(e);
        const bool owned=matches(*p,allow);
        FwpmFreeMemory0(reinterpret_cast<void**>(&p));
        if(!owned)throw std::runtime_error("foreign filter; refusing");
        return true;
    }
    void addFilter(HANDLE h,bool allow) const {
        FWPM_FILTER_CONDITION0 conditions[3]={
            cond(FWPM_CONDITION_IP_REMOTE_ADDRESS,FWP_UINT32),
            cond(FWPM_CONDITION_IP_REMOTE_PORT,FWP_UINT16),
            cond(FWPM_CONDITION_IP_PROTOCOL,FWP_UINT8)};
        conditions[0].conditionValue.uint32=0x7f000001U;
        conditions[1].conditionValue.uint16=port;
        conditions[2].conditionValue.uint8=IPPROTO_TCP;
        FWPM_FILTER0 f{};
        f.filterKey=allow?permit:block;
        f.displayData.name=const_cast<wchar_t*>(allow?permitName:blockName);
        f.flags=allow?0:FWPM_FILTER_FLAG_PERSISTENT;
        f.layerKey=FWPM_LAYER_ALE_AUTH_CONNECT_V4;
        f.subLayerKey=sub;
        f.weight.type=FWP_UINT8;f.weight.uint8=allow?15:0;
        f.action.type=allow?FWP_ACTION_PERMIT:FWP_ACTION_BLOCK;
        f.numFilterConditions=3;f.filterCondition=conditions;
        check(FwpmFilterAdd0(h,&f,nullptr,nullptr));
    }
};
int wmain(int argc,wchar_t **argv) {
    if(!env(L"GITHUB_ACTIONS",L"true")||!env(L"RUNNER_ENVIRONMENT",L"github-hosted")
        ||!env(L"RUNNER_OS",L"Windows")||!env(L"GITHUB_REPOSITORY",L"SergPoletaev/AmneziaVPN-Enhanced")||argc!=6)return 2;
    try {
        wchar_t *end=nullptr;
        unsigned long port=std::wcstoul(argv[5],&end,10);
        if(!end||*end||port<1024||port>65535)throw std::runtime_error("invalid lab port");
        Scope sc{guid(argv[2]),guid(argv[3]),guid(argv[4]),static_cast<UINT16>(port)};
        if(IsEqualGUID(sc.sub,sc.block)||IsEqualGUID(sc.sub,sc.permit)||IsEqualGUID(sc.block,sc.permit))throw std::runtime_error("nonunique keys");
        const std::wstring mode=argv[1];
        if(mode==L"permit") {
            Engine e(true);
            if(!sc.hasLayer(e.h)||!sc.hasFilter(e.h,false)||sc.hasFilter(e.h,true))throw std::runtime_error("invalid permit precondition");
            sc.addFilter(e.h,true);
            if(!sc.hasFilter(e.h,true))throw std::runtime_error("permit missing");
            std::cout<<"READY"<<std::endl;
            std::string line;std::getline(std::cin,line);
            // Dynamic permission removed on close or forced process death.
            return 0;
        }
        Engine e(false);
        if(mode==L"inspect"){
            bool l=sc.hasLayer(e.h),b=sc.hasFilter(e.h,false),p=sc.hasFilter(e.h,true);
            std::cout<<"STATE "<<l<<" "<<b<<" "<<p<<std::endl;return 0;
        }
        if(mode!=L"install"&&mode!=L"remove")return 2;
        check(FwpmTransactionBegin0(e.h,0));
        try {
            const bool l=sc.hasLayer(e.h),b=sc.hasFilter(e.h,false),p=sc.hasFilter(e.h,true);
            if(mode==L"install"){
                if(l||b||p)throw std::runtime_error("existing objects; refusing install");
                FWPM_SUBLAYER0 sub{};
                sub.subLayerKey=sc.sub;
                sub.displayData.name=const_cast<wchar_t*>(layerName);
                sub.flags=FWPM_SUBLAYER_FLAG_PERSISTENT;sub.weight=0x7f00;
                check(FwpmSubLayerAdd0(e.h,&sub,nullptr));
                sc.addFilter(e.h,false);
            }else{
                // Never delete a dynamic permission or any unrelated object.
                if(p||l!=b)throw std::runtime_error("scope still active or inconsistent; refusing cleanup");
                if(b)check(FwpmFilterDeleteByKey0(e.h,&sc.block));
                if(l)check(FwpmSubLayerDeleteByKey0(e.h,&sc.sub));
            }
            check(FwpmTransactionCommit0(e.h));
        }catch(...){FwpmTransactionAbort0(e.h);throw;}
        std::cout<<"OK"<<std::endl;return 0;
    }catch(DWORD e){std::cerr<<"WFP status 0x"<<std::hex<<e<<std::endl;return 3;}
    catch(const std::exception &e){std::cerr<<e.what()<<std::endl;return 4;}
}
