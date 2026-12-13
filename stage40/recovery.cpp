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
    if(snapshot==INVALID_HANDLE_VALUE)return false;
    PROCESSENTRY32W entry{};entry.dwSize=sizeof(entry);
    bool ok=Process32FirstW(snapshot,&entry)!=FALSE;
    if(ok) {
        do {
            for(const wchar_t *name:{L"AmneziaVPN.exe",L"AmneziaVPN-service.exe",L"VoPreN.exe",L"VoPreN-service.exe"}) {
                if(_wcsicmp(entry.szExeFile,name)==0){CloseHandle(snapshot);return false;}
            }
        }while(Process32NextW(snapshot,&entry));
        ok=GetLastError()==ERROR_NO_MORE_FILES;
    }
    CloseHandle(snapshot);
    return ok;
}
static bool servicesStopped() {
    const SC_HANDLE manager=OpenSCManagerW(nullptr,nullptr,SC_MANAGER_CONNECT);
    if(!manager)return false;
    bool ok=true;
    for(const wchar_t *name:{L"AmneziaVPN-service",L"AmneziaWGTunnel$AmneziaVPN"}) {
        const SC_HANDLE service=OpenServiceW(manager,name,SERVICE_QUERY_STATUS);
        if(!service){
            if(GetLastError()!=ERROR_SERVICE_DOES_NOT_EXIST)ok=false;
            continue;
        }
        SERVICE_STATUS_PROCESS status{};DWORD bytes=0;
        if(!QueryServiceStatusEx(service,SC_STATUS_PROCESS_INFO,reinterpret_cast<BYTE*>(&status),sizeof(status),&bytes)
           ||status.dwCurrentState!=SERVICE_STOPPED)ok=false;
        CloseServiceHandle(service);
    }
    CloseServiceHandle(manager);
    return ok;
}
static bool adaptersAbsent() {
    MIB_IF_TABLE2 *table=nullptr;
    if(GetIfTable2(&table)!=NO_ERROR||!table)return false;
    bool ok=true;
    for(ULONG i=0;i<table->NumEntries;++i) {
        const auto &row=table->Table[i];
        for(const wchar_t *name:{L"VoPreNDomains",L"AmneziaDomains",L"AmneziaVPN"}) {
            if(_wcsicmp(row.Alias,name)==0)ok=false;
        }
    }
    FreeMibTable(table);
    return ok;
}
static bool idle() {
    return processesAbsent()&&servicesStopped()&&adaptersAbsent();
}
static int finish(int code,const wchar_t *message,bool interactive) {
    std::wcout<<message<<std::endl;
    if(interactive)MessageBoxW(nullptr,message,L"VoPreN RC14 — автономное восстановление",MB_OK|(code?MB_ICONWARNING:MB_ICONINFORMATION));
    return code;
}
int wmain(int argc,wchar_t **argv) {
    // Double-click runs read-only inspection; mutation requires an explicit
    // restore command and a separate confirmation in the interactive session.
    const std::wstring mode=argc==1?L"inspect":argc==2?argv[1]:L"invalid";
    const bool test=mode==L"test-recover"&&ci();
    const bool interactive=mode==L"restore"||argc==1;
    if(mode!=L"inspect"&&mode!=L"restore"&&!test)return 2;
    if(!admin())return finish(3,L"Требуется запуск от администратора. Ничего не изменено.",interactive);
    const int state=Rc14Fence::inspectFence();
    if(state<0)return finish(5,L"Правила не совпадают с точным комплектом RC14 или проверка недоступна. Ничего не изменено.",interactive);
    std::cout<<"FENCE_STATE="<<state<<std::endl;
    if(state==0)return finish(0,L"Постоянная защита RC14 отсутствует. Ничего не изменено.",interactive);
    if(mode==L"inspect")return finish(0,L"Обнаружена постоянная защита RC14. Для восстановления используйте RESTORE.cmd после полного завершения VPN.",interactive);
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
