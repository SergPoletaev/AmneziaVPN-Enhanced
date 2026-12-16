// Application-scoped WFP proof; never installs system-wide filters.
// The sole target is the dedicated lab marker executable.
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
#include <cstring>
#include <stdexcept>

static constexpr wchar_t layerName[]=L"VoPreN isolated application crash fence";
static constexpr wchar_t blockName[]=L"VoPreN isolated application persistent block";
static constexpr wchar_t permitName[]=L"VoPreN isolated application dynamic permit";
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
struct AppId {
    FWP_BYTE_BLOB *p=nullptr;
    explicit AppId(const wchar_t *path) {check(FwpmGetAppIdFromFileName0(path,&p));}
    ~AppId(){if(p)FwpmFreeMemory0(reinterpret_cast<void**>(&p));}
};
struct Scope {
    GUID sub,block[2],permit[2];
    FWP_BYTE_BLOB *app;
    const GUID &layer(int family) const {return family?FWPM_LAYER_ALE_AUTH_CONNECT_V6:FWPM_LAYER_ALE_AUTH_CONNECT_V4;}
    const GUID &key(int family,bool allow) const {return allow?permit[family]:block[family];}
    bool matches(const FWPM_FILTER0 &f,int family,bool allow) const {
        if(!IsEqualGUID(f.subLayerKey,sub)||!IsEqualGUID(f.layerKey,layer(family))
            ||!f.displayData.name||std::wstring(f.displayData.name)!=(allow?permitName:blockName)
            ||f.action.type!=(allow?FWP_ACTION_PERMIT:FWP_ACTION_BLOCK)
            ||bool(f.flags&FWPM_FILTER_FLAG_PERSISTENT)==allow||f.numFilterConditions!=1)
            return false;
        const auto &c=f.filterCondition[0];
        if(c.matchType!=FWP_MATCH_EQUAL||!IsEqualGUID(c.fieldKey,FWPM_CONDITION_ALE_APP_ID)
            ||c.conditionValue.type!=FWP_BYTE_BLOB_TYPE||!c.conditionValue.byteBlob)return false;
        const auto *b=c.conditionValue.byteBlob;
        return b->size==app->size&&memcmp(b->data,app->data,app->size)==0;
    }
    bool hasLayer(HANDLE h) const {
        FWPM_SUBLAYER0 *p=nullptr;
        DWORD e=FwpmSubLayerGetByKey0(h,&sub,&p);
        if(e==FWP_E_SUBLAYER_NOT_FOUND)return false;
        check(e);
        const bool owned=p->displayData.name&&std::wstring(p->displayData.name)==layerName
            &&(p->flags&FWPM_SUBLAYER_FLAG_PERSISTENT);
        FwpmFreeMemory0(reinterpret_cast<void**>(&p));
        if(!owned)throw std::runtime_error("foreign sublayer; refusing");
        return true;
    }
    bool hasFilter(HANDLE h,int family,bool allow) const {
        FWPM_FILTER0 *p=nullptr;
        DWORD e=FwpmFilterGetByKey0(h,&key(family,allow),&p);
        if(e==FWP_E_FILTER_NOT_FOUND)return false;
        check(e);
        const bool owned=matches(*p,family,allow);
        FwpmFreeMemory0(reinterpret_cast<void**>(&p));
        if(!owned)throw std::runtime_error("foreign filter; refusing");
        return true;
    }
    void addFilter(HANDLE h,int family,bool allow) const {
        auto c=cond(FWPM_CONDITION_ALE_APP_ID,FWP_BYTE_BLOB_TYPE);
        c.conditionValue.byteBlob=app;
        FWPM_FILTER0 f{};
        f.filterKey=key(family,allow);f.layerKey=layer(family);f.subLayerKey=sub;
        f.displayData.name=const_cast<wchar_t*>(allow?permitName:blockName);
        f.flags=allow?0:FWPM_FILTER_FLAG_PERSISTENT;
        f.weight.type=FWP_UINT8;f.weight.uint8=allow?15:0;
        f.action.type=allow?FWP_ACTION_PERMIT:FWP_ACTION_BLOCK;
        f.numFilterConditions=1;f.filterCondition=&c;
        check(FwpmFilterAdd0(h,&f,nullptr,nullptr));
    }
    std::string state(HANDLE h) const {
        return std::to_string(hasLayer(h))+" "+std::to_string(hasFilter(h,0,false))+" "+
            std::to_string(hasFilter(h,1,false))+" "+std::to_string(hasFilter(h,0,true))+" "+
            std::to_string(hasFilter(h,1,true));
    }
};
int wmain(int argc,wchar_t **argv) {
    if(!env(L"GITHUB_ACTIONS",L"true")||!env(L"RUNNER_ENVIRONMENT",L"github-hosted")
        ||!env(L"RUNNER_OS",L"Windows")||!env(L"GITHUB_REPOSITORY",L"SergPoletaev/AmneziaVPN-Enhanced")||argc!=8)return 2;
    try {
        wchar_t path[32768]{};
        const DWORD n=GetFullPathNameW(argv[7],32768,path,nullptr);
        if(!n||n>=32768||std::wstring(path)!=argv[7])throw std::runtime_error("absolute marker path required");
        const std::wstring full(path);
        const auto pos=full.find_last_of(L"\\/");
        if(pos==std::wstring::npos||_wcsicmp(full.substr(pos+1).c_str(),L"vopren_fence_marker.exe")!=0)
            throw std::runtime_error("only the lab marker executable is allowed");
        if(GetFileAttributesW(path)==INVALID_FILE_ATTRIBUTES)throw std::runtime_error("marker missing");
        const auto sub=guid(argv[2]),b4=guid(argv[3]),b6=guid(argv[4]),p4=guid(argv[5]),p6=guid(argv[6]);
        const GUID keys[]={sub,b4,b6,p4,p6};
        for(int i=0;i<5;++i)for(int j=i+1;j<5;++j)if(IsEqualGUID(keys[i],keys[j]))throw std::runtime_error("nonunique keys");
        AppId app(path);
        Scope sc{sub,{b4,b6},{p4,p6},app.p};
        const std::wstring mode=argv[1];
        if(mode==L"permit") {
            Engine e(true);
            if(sc.state(e.h)!="1 1 1 0 0")throw std::runtime_error("invalid permit precondition");
            check(FwpmTransactionBegin0(e.h,0));
            try {
                for(int i=0;i<2;++i)sc.addFilter(e.h,i,true);
                check(FwpmTransactionCommit0(e.h));
            }catch(...){FwpmTransactionAbort0(e.h);throw;}
            if(sc.state(e.h)!="1 1 1 1 1")throw std::runtime_error("permit missing");
            std::cout<<"READY"<<std::endl;
            std::string line;std::getline(std::cin,line);
            return 0;
        }
        Engine e(false);
        if(mode==L"inspect"){std::cout<<"STATE "<<sc.state(e.h)<<std::endl;return 0;}
        if(mode!=L"install"&&mode!=L"remove")return 2;
        check(FwpmTransactionBegin0(e.h,0));
        try {
            const auto state=sc.state(e.h);
            if(mode==L"install"){
                if(state!="0 0 0 0 0")throw std::runtime_error("existing objects; refusing install");
                FWPM_SUBLAYER0 sublayer{};
                sublayer.subLayerKey=sc.sub;
                sublayer.displayData.name=const_cast<wchar_t*>(layerName);
                sublayer.flags=FWPM_SUBLAYER_FLAG_PERSISTENT;sublayer.weight=0x7f00;
                check(FwpmSubLayerAdd0(e.h,&sublayer,nullptr));
                for(int i=0;i<2;++i)sc.addFilter(e.h,i,false);
            }else{
                if(state!="0 0 0 0 0"&&state!="1 1 1 0 0")throw std::runtime_error("active/inconsistent scope; refusing cleanup");
                if(state=="1 1 1 0 0"){
                    for(int i=0;i<2;++i)check(FwpmFilterDeleteByKey0(e.h,&sc.block[i]));
                    check(FwpmSubLayerDeleteByKey0(e.h,&sc.sub));
                }
            }
            check(FwpmTransactionCommit0(e.h));
        }catch(...){FwpmTransactionAbort0(e.h);throw;}
        std::cout<<"OK"<<std::endl;return 0;
    }catch(DWORD e){std::cerr<<"WFP status 0x"<<std::hex<<e<<std::endl;return 3;}
    catch(const std::exception &e){std::cerr<<e.what()<<std::endl;return 4;}
}
