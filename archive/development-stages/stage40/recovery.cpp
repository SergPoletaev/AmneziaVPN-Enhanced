// Offline RC14 recovery. No Qt, network access, service control or route changes.
#define WIN32_LEAN_AND_MEAN
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <rpc.h>
#include <initguid.h>
#include <fwpmu.h>
#include <iphlpapi.h> // includes Netioapi after Winsock IPv6 declarations
#include <tlhelp32.h>
#include <iostream>
#include <string>
#include "rc14_fence_generated.h"
#include "idle_policy.h"

static bool admin() {
    SID_IDENTIFIER_AUTHORITY authority=SECURITY_NT_AUTHORITY;
    PSID sid=nullptr;
    if(!AllocateAndInitializeSid(&authority,2,SECURITY_BUILTIN_DOMAIN_RID,
                                 DOMAIN_ALIAS_RID_ADMINS,0,0,0,0,0,0,&sid))return false;
    BOOL member=FALSE;
    const BOOL ok=CheckTokenMembership(nullptr,sid,&member);
    FreeSid(sid);
    return ok&&member;
}
static bool environment(const wchar_t *k,const wchar_t *v) {
    wchar_t buf[256]{};
    const DWORD n=GetEnvironmentVariableW(k,buf,256);
    return n>0&&n<256&&std::wstring(buf)==v;
}
static bool ci() {
    return environment(L"GITHUB_ACTIONS",L"true")
        &&environment(L"RUNNER_ENVIRONMENT",L"github-hosted")
        &&environment(L"RUNNER_OS",L"Windows")
        &&environment(L"GITHUB_REPOSITORY",L"SergPoletaev/AmneziaVPN-Enhanced");
}
static bool processesAbsent() {
    const HANDLE snapshot=CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS,0);
    if(snapshot==INVALID_HANDLE_VALUE){std::cout<<"PROCESS_QUERY_ERROR="<<GetLastError()<<std::endl;return false;}
    PROCESSENTRY32W entry{};entry.dwSize=sizeof(entry);
    bool ok=Process32FirstW(snapshot,&entry)!=FALSE;
    if(ok) {
        do {
            for(const wchar_t *name:{L"AmneziaVPN.exe",L"AmneziaVPN-service.exe",L"VoPreN.exe",L"VoPreN-service.exe"}) {
                if(_wcsicmp(entry.szExeFile,name)==0){std::cout<<"VPN_PROCESS_PID="<<entry.th32ProcessID<<std::endl;CloseHandle(snapshot);return false;}
            }
        }while(Process32NextW(snapshot,&entry));
        ok=GetLastError()==ERROR_NO_MORE_FILES;
    }
    CloseHandle(snapshot);
    return ok;
}
static bool servicesStopped() {
    const SC_HANDLE manager=OpenSCManagerW(nullptr,nullptr,SC_MANAGER_CONNECT);
    if(!manager){std::cout<<"SCM_QUERY_ERROR="<<GetLastError()<<std::endl;return false;}
    bool ok=true;
    for(const wchar_t *name:{L"AmneziaVPN-service",L"AmneziaWGTunnel$AmneziaVPN"}) {
        const SC_HANDLE service=OpenServiceW(manager,name,SERVICE_QUERY_STATUS);
        if(!service){
            const DWORD error=GetLastError();
            if(error!=ERROR_SERVICE_DOES_NOT_EXIST){std::cout<<"SERVICE_OPEN_ERROR="<<error<<std::endl;ok=false;}
            continue;
        }
        SERVICE_STATUS_PROCESS status{};DWORD bytes=0;
        if(!QueryServiceStatusEx(service,SC_STATUS_PROCESS_INFO,reinterpret_cast<BYTE*>(&status),sizeof(status),&bytes)){
            std::cout<<"SERVICE_QUERY_ERROR="<<GetLastError()<<std::endl;ok=false;
        }else if(status.dwCurrentState!=SERVICE_STOPPED){
            std::cout<<"VPN_SERVICE_STATE="<<status.dwCurrentState<<" PID="<<status.dwProcessId<<std::endl;ok=false;
        }
        CloseServiceHandle(service);
    }
    CloseServiceHandle(manager);
    return ok;
}
// IP Helper can retain a DOWN virtual interface after Wintun has been
// removed from the active adapter inventory. An alias alone is not a live
// tunnel. Require an inactive nonhardware row, readable IPv4/IPv6 routes
// and addresses, and no nonlocal/default/synthetic forwarding route.
// Local addresses on a DOWN interface are diagnostic, not active routes.
static bool dormantAdapter(const MIB_IF_ROW2 &row) {
    const bool down=row.OperStatus==IfOperStatusDown
        ||row.OperStatus==IfOperStatusNotPresent
        ||row.OperStatus==IfOperStatusLowerLayerDown;
    const bool hardware=row.InterfaceAndOperStatusFlags.HardwareInterface!=0;
    const bool connected=row.MediaConnectState==MediaConnectStateConnected;
    if(!down||hardware||connected)return false;
    MIB_IPFORWARD_TABLE2 *routes=nullptr;
    const DWORD routeError=GetIpForwardTable2(AF_UNSPEC,&routes);
    if(routeError!=NO_ERROR||!routes){
        std::cout<<"ROUTE_QUERY_ERROR="<<routeError<<std::endl;return false;
    }
    bool unsafe=false;
    unsigned routeCount=0;
    for(ULONG i=0;i<routes->NumEntries;++i){
        const auto &route=routes->Table[i];
        if(route.InterfaceLuid.Value!=row.InterfaceLuid.Value)continue;
        ++routeCount;
        const auto &prefix=route.DestinationPrefix;
        bool synthetic=false;
        if(prefix.Prefix.si_family==AF_INET){
            const ULONG ip=ntohl(prefix.Prefix.Ipv4.sin_addr.s_addr);
            // Block native synthetic destination ranges, even if reported
            // as local. Do not mistake the adapter's own .1 host address
            // for the FakeDNS .2 endpoint.
            synthetic=(ip&0xfffe0000U)==0xc6120000U || ip==0xa9fefe02U;
        }
        const bool bad=recovery_policy::unsafeRoute(route.Protocol==MIB_IPPROTO_LOCAL,
                                                   prefix.PrefixLength,synthetic);
        if(bad){
            std::cout<<"UNSAFE_ROUTE_FAMILY="<<unsigned(prefix.Prefix.si_family)
                     <<" PREFIX_LENGTH="<<unsigned(prefix.PrefixLength)
                     <<" PROTOCOL="<<unsigned(route.Protocol)<<std::endl;
            unsafe=true;
        }
    }
    FreeMibTable(routes);
    MIB_UNICASTIPADDRESS_TABLE *addresses=nullptr;
    const DWORD addressError=GetUnicastIpAddressTable(AF_UNSPEC,&addresses);
    if(addressError!=NO_ERROR||!addresses){
        std::cout<<"ADDRESS_QUERY_ERROR="<<addressError<<std::endl;return false;
    }
    unsigned addressCount=0;
    for(ULONG i=0;i<addresses->NumEntries;++i){
        if(addresses->Table[i].InterfaceLuid.Value==row.InterfaceLuid.Value)++addressCount;
    }
    FreeMibTable(addresses);
    std::cout<<"DORMANT_ROUTES="<<routeCount<<" ADDRESSES="<<addressCount
             <<" UNSAFE="<<unsafe<<std::endl;
    return recovery_policy::dormantInterface(true,hardware,down,connected,true,unsafe,true);
}
static bool adaptersIdle() {
    MIB_IF_TABLE2 *table=nullptr;
    const DWORD error=GetIfTable2(&table);
    if(error!=NO_ERROR||!table){std::cout<<"ADAPTER_QUERY_ERROR="<<error<<std::endl;return false;}
    bool ok=true;
    for(ULONG i=0;i<table->NumEntries;++i) {
        const auto &row=table->Table[i];
        const bool native=_wcsicmp(row.Alias,L"VoPreNDomains")==0;
        const bool legacy=_wcsicmp(row.Alias,L"AmneziaDomains")==0||_wcsicmp(row.Alias,L"AmneziaVPN")==0;
        if(!native&&!legacy)continue;
        const bool dormant=dormantAdapter(row);
        std::cout<<"VPN_ADAPTER_KIND="<<(native?"native":"legacy")
                 <<" OPER="<<unsigned(row.OperStatus)<<" MEDIA="<<unsigned(row.MediaConnectState)
                 <<" HARDWARE="<<unsigned(row.InterfaceAndOperStatusFlags.HardwareInterface)
                 <<" DORMANT_SAFE="<<dormant<<std::endl;
        if(!dormant)ok=false;
    }
    FreeMibTable(table);
    return ok;
}
static bool idle() {
    // Evaluate all three even if the first fails: do not hide the blocker.
    const bool processes=processesAbsent(),services=servicesStopped(),adapters=adaptersIdle();
    std::cout<<"IDLE processes="<<processes<<" services="<<services<<" adapters="<<adapters<<std::endl;
    return processes&&services&&adapters;
}
static int finish(int code,const wchar_t *message,bool interactive) {
    // Do not mix narrow/wide streams on redirected CI stdout.
    std::cout<<"RESULT="<<code<<std::endl;
    if(interactive)std::wcout<<message<<std::endl;
    if(interactive)MessageBoxW(nullptr,message,L"VoPreN RC14 — автономное восстановление",MB_OK|(code?MB_ICONWARNING:MB_ICONINFORMATION));
    return code;
}
int wmain(int argc,wchar_t **argv) {
    // Double-click runs read-only inspection; mutation requires an explicit
    // restore command and a separate confirmation in the interactive session.
    const std::wstring mode=argc==1?L"inspect":argc==2?argv[1]:L"invalid";
    const bool test=mode==L"test-recover"&&ci();
    const bool testIdle=mode==L"test-idle"&&ci();
    const bool interactive=mode==L"restore"||argc==1;
    if(mode!=L"inspect"&&mode!=L"restore"&&!test&&!testIdle)return 2;
    if(!admin())return finish(3,L"Требуется запуск от администратора. Ничего не изменено.",interactive);
    if(testIdle)return idle()?0:4;
    const int state=Rc14Fence::inspectFence();
    if(state<0)return finish(5,L"Правила не совпадают с точным комплектом RC14 или проверка недоступна. Ничего не изменено.",interactive);
    std::cout<<"FENCE_STATE="<<state<<std::endl;
    if(state==0)return finish(0,L"Постоянная защита RC14 отсутствует. Ничего не изменено.",interactive);
    if(mode==L"inspect"){
        idle(); // diagnostics only; never change state
        return finish(0,L"Обнаружена постоянная защита RC14. Для восстановления используйте RESTORE.cmd после полного завершения VPN.",interactive);
    }
    if(!idle())return finish(4,L"VPN, служба или сетевой адаптер ещё активны. Восстановление отклонено.",interactive);
    if(!test&&MessageBoxW(nullptr,
        L"Удалить только оставшиеся после сбоя постоянные правила VoPreN RC14?\n\n"
        L"После этого обычный интернет-трафик может пойти напрямую, без VPN. "
        L"Не продолжайте конфиденциальную работу до восстановления VPN. "
        L"Другие правила Windows, настройки и службы не изменяются.",
        L"Подтверждение аварийного восстановления",MB_YESNO|MB_ICONWARNING|MB_DEFBUTTON2)!=IDYES)
        return finish(6,L"Отменено. Ничего не изменено.",interactive);
    // Recheck process/service state after user confirmation. The exact shared
    // mutex and transactional deletion protect against a new native owner.
    if(!idle())return finish(4,L"Состояние VPN изменилось. Восстановление отклонено.",interactive);
    if(!Rc14Fence::recoverAbandoned()||Rc14Fence::inspectFence()!=0)
        return finish(7,L"Не удалось подтвердить удаление правил RC14. Не сбрасывайте firewall вручную.",interactive);
    return finish(0,L"Остаточная защита RC14 удалена. Проверьте подключение и восстановите VPN.",interactive);
}
