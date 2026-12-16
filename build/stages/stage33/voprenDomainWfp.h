#pragma once
// RC14 laboratory persistent fence plus dynamic session permissions.
// Not an alternative to the Windows firewall; never removes foreign rules.
// Requires a verified uplink and an independently verified native TUN LUID.
#ifdef Q_OS_WIN
#include <winsock2.h>
#include <windows.h>
#include <fwpmu.h>
#include <netioapi.h>
#include <QString>
#include <QDir>
#include <QHostAddress>
#include <QVector>
#include <initializer_list>
#include <string>

class VoprenDomainWfp final
{
public:
    VoprenDomainWfp() = default;
    VoprenDomainWfp(const VoprenDomainWfp &) = delete;
    VoprenDomainWfp &operator=(const VoprenDomainWfp &) = delete;
    // Destruction (including process shutdown) never disarms a durable fence.
    ~VoprenDomainWfp() { dropDynamic(); releaseMutex(m_mutex); }

    bool active() const { return m_engine || m_fence; }
    bool adopted() const { return m_adopted; }
    bool healthy() const {
        if (!m_engine || !m_fence) return false;
        HANDLE engine=nullptr;
        if (!openPersistent(engine)) return false;
        const int state=fenceState(engine);
        FwpmEngineClose0(engine);
        return state==1;
    }

    // Privileged offline fixture recovery only. Never delete while any
    // living owner holds the process-wide mutex; never reset WFP globally.
    static bool recoverAbandoned() {
        HANDLE mutex=acquireMutex();
        if (!mutex) return false;
        const bool ok=removeFence();
        releaseMutex(mutex);
        return ok;
    }
    static int inspectFence() {
        HANDLE engine=nullptr;
        if (!openPersistent(engine)) return -1;
        const int state=fenceState(engine);
        FwpmEngineClose0(engine);
        return state;
    }

    // Phase 1: no application may use the physical path, except the service
    // with explicit source/interface and protocol conditions. TCP DNS to
    // the selected resolver only; all other physical port-53 traffic blocked.
    // Do not enable until owner/lifecycle and recovery gates are complete.
    bool begin(const QString &servicePath, quint64 uplinkLuid,
               const QHostAddress &source, const QHostAddress &directDns)
    {
        if (active() || !uplinkLuid || servicePath.isEmpty()
            || source.protocol() != QAbstractSocket::IPv4Protocol
            || directDns.protocol() != QAbstractSocket::IPv4Protocol
            || source.isNull() || directDns.isNull()
            || source.isLoopback() || directDns.isLoopback()
            || source.isMulticast() || directDns.isMulticast()
            || source == QHostAddress::AnyIPv4 || directDns == QHostAddress::AnyIPv4)
            return false;

        m_mutex=acquireMutex();
        if (!m_mutex) return false;
        if (!ensureFence(m_adopted)) {
            releaseMutex(m_mutex);
            return false;
        }
        m_fence=true;
        FWPM_SESSION0 session = {};
        session.displayData.name = const_cast<wchar_t *>(L"VoPreN domain session");
        session.flags = FWPM_SESSION_FLAG_DYNAMIC;
        session.txnWaitTimeoutInMSec = 5000;
        if (FwpmEngineOpen0(nullptr, RPC_C_AUTHN_WINNT, nullptr, &session, &m_engine) != ERROR_SUCCESS)
            return false;

        FWP_BYTE_BLOB *app = nullptr;
        const QString path = QDir::toNativeSeparators(servicePath);
        if (FwpmGetAppIdFromFileName0(reinterpret_cast<const wchar_t *>(path.utf16()), &app) != ERROR_SUCCESS) {
            dropDynamic();
            return false;
        }
        if (FwpmTransactionBegin0(m_engine, 0) != ERROR_SUCCESS) {
            FwpmFreeMemory0(reinterpret_cast<void **>(&app));
            dropDynamic();
            return false;
        }
        // The persistent sublayer and both deny filters already exist.
        bool ok = true;

        UINT64 uplink = uplinkLuid;
        const auto appCondition = blob(FWPM_CONDITION_ALE_APP_ID, app);
        const auto local = u64(FWPM_CONDITION_IP_LOCAL_INTERFACE, &uplink);
        const auto next = u64(FWPM_CONDITION_IP_NEXTHOP_INTERFACE, &uplink);
        const auto localAddress = u32(FWPM_CONDITION_IP_LOCAL_ADDRESS, source.toIPv4Address());
        const auto tcp = u8(FWPM_CONDITION_IP_PROTOCOL, IPPROTO_TCP);
        const auto udp = u8(FWPM_CONDITION_IP_PROTOCOL, IPPROTO_UDP);
        const auto dnsPort = u16(FWPM_CONDITION_IP_REMOTE_PORT, 53);
        const auto dnsAddress = u32(FWPM_CONDITION_IP_REMOTE_ADDRESS, directDns.toIPv4Address());
        auto loopback = u32(FWPM_CONDITION_FLAGS, FWP_CONDITION_FLAG_IS_LOOPBACK);
        loopback.matchType = FWP_MATCH_FLAGS_ALL_SET;
        // Higher-weight exceptions are confined to this private sublayer.
        // No CLEAR_ACTION_RIGHT, so other firewall providers can still block.
        ok = ok && add(FWPM_LAYER_ALE_AUTH_CONNECT_V4, FWP_ACTION_PERMIT, 15,
                      {loopback}, L"Local IPv4 loopback", nullptr);
        ok = ok && add(FWPM_LAYER_ALE_AUTH_CONNECT_V6, FWP_ACTION_PERMIT, 15,
                      {loopback}, L"Local IPv6 loopback", nullptr);
        ok = ok && add(FWPM_LAYER_ALE_AUTH_CONNECT_V4, FWP_ACTION_PERMIT, 14,
                      {appCondition, local, next, localAddress, tcp, dnsPort, dnsAddress},
                      L"Bound service direct TCP DNS", nullptr);
        ok = ok && add(FWPM_LAYER_ALE_AUTH_CONNECT_V4, FWP_ACTION_BLOCK, 13,
                      {next, dnsPort}, L"No other uplink DNS", nullptr);
        ok = ok && add(FWPM_LAYER_ALE_AUTH_CONNECT_V4, FWP_ACTION_PERMIT, 12,
                      {appCondition, local, next, localAddress, tcp},
                      L"Bound service TCP", nullptr);
        ok = ok && add(FWPM_LAYER_ALE_AUTH_CONNECT_V4, FWP_ACTION_PERMIT, 12,
                      {appCondition, local, next, localAddress, udp},
                      L"Bound service UDP", nullptr);
        FwpmFreeMemory0(reinterpret_cast<void **>(&app));
        if (!ok) {
            FwpmTransactionAbort0(m_engine);
            dropDynamic();
            return false;
        }
        if (FwpmTransactionCommit0(m_engine) != ERROR_SUCCESS) {
            FwpmTransactionAbort0(m_engine);
            dropDynamic();
            return false;
        }
        m_uplink = uplinkLuid;
        return true;
    }

    // Phase 2: after native TUN startup and identity/address/route checks,
    // permit IPv4 application traffic only if both source and next-hop LUID
    // identify that exact adapter. IPv6 stays blocked in this candidate.
    bool allowTun(quint64 tunLuid)
    {
        if (!m_engine || !m_fence || !tunLuid || tunLuid == m_uplink || m_tunFilter)
            return false;
        UINT64 luid = tunLuid;
        if (FwpmTransactionBegin0(m_engine, 0) != ERROR_SUCCESS)
            return false;
        UINT64 id = 0;
        const bool ok = add(FWPM_LAYER_ALE_AUTH_CONNECT_V4, FWP_ACTION_PERMIT, 14,
            {u64(FWPM_CONDITION_IP_LOCAL_INTERFACE, &luid),
             u64(FWPM_CONDITION_IP_NEXTHOP_INTERFACE, &luid)},
            L"Verified native TUN only", &id);
        if (!ok || FwpmTransactionCommit0(m_engine) != ERROR_SUCCESS) {
            FwpmTransactionAbort0(m_engine);
            return false;
        }
        m_tunFilter = id;
        return true;
    }

    // Phase 3: close application ingress before shutting down Xray/TUN.
    // The physical-path guard is kept until orderly restoration is verified.
    bool sealTun()
    {
        if (!active())
            return false;
        if (!m_tunFilter)
            return true;
        if (FwpmTransactionBegin0(m_engine, 0) != ERROR_SUCCESS)
            return false;
        if (FwpmFilterDeleteById0(m_engine, m_tunFilter) != ERROR_SUCCESS
            || FwpmTransactionCommit0(m_engine) != ERROR_SUCCESS) {
            FwpmTransactionAbort0(m_engine);
            return false;
        }
        m_tunFilter = 0;
        return true;
    }

    // Called only after verified orderly network restoration.
    bool close()
    {
        if (!dropDynamic()) return false;
        if (m_fence && !removeFence()) return false;
        m_fence=false; m_adopted=false;
        releaseMutex(m_mutex);
        return true;
    }

    // Failure/lease loss must not silently restore unprotected traffic.
    bool suspend() { return dropDynamic(); }

private:
    static HANDLE acquireMutex() {
        HANDLE mutex=CreateMutexW(nullptr,FALSE,L"Global\\VoPreN-RC14-domain-fence-owner");
        if (!mutex) return nullptr;
        const DWORD result=WaitForSingleObject(mutex,0);
        if (result==WAIT_OBJECT_0 || result==WAIT_ABANDONED) return mutex;
        CloseHandle(mutex);return nullptr;
    }
    static void releaseMutex(HANDLE &mutex) {
        if (mutex) {ReleaseMutex(mutex);CloseHandle(mutex);mutex=nullptr;}
    }
    static bool openPersistent(HANDLE &engine) {
        FWPM_SESSION0 session{};
        session.displayData.name=const_cast<wchar_t*>(L"VoPreN RC14 durable domain fence");
        session.txnWaitTimeoutInMSec=5000;
        return FwpmEngineOpen0(nullptr,RPC_C_AUTHN_WINNT,nullptr,&session,&engine)==ERROR_SUCCESS;
    }
    static GUID denyKey(bool v6) {
        return GUID{0xd0d4ce62,0x8691,0x4cce,{0xad,0x4b,0x75,0x31,0xa1,0x8b,0x5d,static_cast<unsigned char>(v6?0x56:0x54)}};
    }
    static const wchar_t *denyName(bool v6) {
        return v6?L"VoPreN RC14 persistent deny IPv6":L"VoPreN RC14 persistent deny IPv4";
    }
    static int layerState(HANDLE h) {
        const GUID key=layerKey();
        FWPM_SUBLAYER0 *p=nullptr;
        const DWORD e=FwpmSubLayerGetByKey0(h,&key,&p);
        if(e==FWP_E_SUBLAYER_NOT_FOUND)return 0;
        if(e!=ERROR_SUCCESS)return -1;
        const bool ok=p->flags==FWPM_SUBLAYER_FLAG_PERSISTENT&&p->weight==0x7f00
            &&p->displayData.name&&std::wstring(p->displayData.name)==L"VoPreN RC14 persistent domain fence";
        FwpmFreeMemory0(reinterpret_cast<void**>(&p));
        return ok?1:-1;
    }
    static int denyState(HANDLE h,bool v6) {
        const GUID key=denyKey(v6);
        FWPM_FILTER0 *p=nullptr;
        const DWORD e=FwpmFilterGetByKey0(h,&key,&p);
        if(e==FWP_E_FILTER_NOT_FOUND)return 0;
        if(e!=ERROR_SUCCESS)return -1;
        const bool ok=p->flags==FWPM_FILTER_FLAG_PERSISTENT
            &&IsEqualGUID(p->layerKey,v6?FWPM_LAYER_ALE_AUTH_CONNECT_V6:FWPM_LAYER_ALE_AUTH_CONNECT_V4)
            &&IsEqualGUID(p->subLayerKey,layerKey())&&p->action.type==FWP_ACTION_BLOCK
            &&p->numFilterConditions==0&&p->weight.type==FWP_UINT8&&p->weight.uint8==0
            &&p->displayData.name&&std::wstring(p->displayData.name)==denyName(v6);
        FwpmFreeMemory0(reinterpret_cast<void**>(&p));
        return ok?1:-1;
    }
    // 0 absent, 1 exact complete fence, -1 foreign/incomplete/error.
    static int fenceState(HANDLE h) {
        const int l=layerState(h),v4=denyState(h,false),v6=denyState(h,true);
        return l>=0&&l==v4&&l==v6?l:-1;
    }
    static bool addDeny(HANDLE h,bool v6) {
        FWPM_FILTER0 f{};
        f.filterKey=denyKey(v6);
        f.displayData.name=const_cast<wchar_t*>(denyName(v6));
        f.flags=FWPM_FILTER_FLAG_PERSISTENT;
        f.layerKey=v6?FWPM_LAYER_ALE_AUTH_CONNECT_V6:FWPM_LAYER_ALE_AUTH_CONNECT_V4;
        f.subLayerKey=layerKey();f.weight.type=FWP_UINT8;f.weight.uint8=0;
        f.action.type=FWP_ACTION_BLOCK;
        return FwpmFilterAdd0(h,&f,nullptr,nullptr)==ERROR_SUCCESS;
    }
    static bool ensureFence(bool &adopted) {
        HANDLE h=nullptr;
        if(!openPersistent(h))return false;
        bool ok=false;
        if(FwpmTransactionBegin0(h,0)==ERROR_SUCCESS) {
            const int state=fenceState(h);
            adopted=state==1;
            if(state==1)ok=true;
            if(state==0) {
                FWPM_SUBLAYER0 s{};
                s.subLayerKey=layerKey();s.flags=FWPM_SUBLAYER_FLAG_PERSISTENT;s.weight=0x7f00;
                s.displayData.name=const_cast<wchar_t*>(L"VoPreN RC14 persistent domain fence");
                ok=FwpmSubLayerAdd0(h,&s,nullptr)==ERROR_SUCCESS&&addDeny(h,false)&&addDeny(h,true);
            }
            if(ok)ok=FwpmTransactionCommit0(h)==ERROR_SUCCESS;
            if(!ok)FwpmTransactionAbort0(h);
        }
        FwpmEngineClose0(h);
        return ok;
    }
    static bool removeFence() {
        HANDLE h=nullptr;
        if(!openPersistent(h))return false;
        bool ok=false;
        if(FwpmTransactionBegin0(h,0)==ERROR_SUCCESS) {
            const int state=fenceState(h);
            ok=state==0;
            if(state==1) {
                const GUID v4=denyKey(false),v6=denyKey(true),layer=layerKey();
                ok=FwpmFilterDeleteByKey0(h,&v4)==ERROR_SUCCESS
                    &&FwpmFilterDeleteByKey0(h,&v6)==ERROR_SUCCESS
                    &&FwpmSubLayerDeleteByKey0(h,&layer)==ERROR_SUCCESS;
            }
            if(ok)ok=FwpmTransactionCommit0(h)==ERROR_SUCCESS;
            if(!ok)FwpmTransactionAbort0(h);
        }
        FwpmEngineClose0(h);
        return ok;
    }
    bool dropDynamic() {
        if(m_engine&&FwpmEngineClose0(m_engine)!=ERROR_SUCCESS)return false;
        m_engine=nullptr;m_tunFilter=0;m_uplink=0;
        return true;
    }

    static GUID layerKey()
    {
        return GUID{0xd0d4ce61, 0x8691, 0x4cce, {0xad,0x4b,0x75,0x31,0xa1,0x8b,0x5d,0x53}};
    }
    static FWPM_FILTER_CONDITION0 base(const GUID &key, FWP_DATA_TYPE type)
    {
        FWPM_FILTER_CONDITION0 c = {};
        c.fieldKey = key; c.matchType = FWP_MATCH_EQUAL; c.conditionValue.type = type;
        return c;
    }
    static FWPM_FILTER_CONDITION0 u64(const GUID &key, UINT64 *v)
    { auto c = base(key, FWP_UINT64); c.conditionValue.uint64 = v; return c; }
    static FWPM_FILTER_CONDITION0 u32(const GUID &key, UINT32 v)
    { auto c = base(key, FWP_UINT32); c.conditionValue.uint32 = v; return c; }
    static FWPM_FILTER_CONDITION0 u16(const GUID &key, UINT16 v)
    { auto c = base(key, FWP_UINT16); c.conditionValue.uint16 = v; return c; }
    static FWPM_FILTER_CONDITION0 u8(const GUID &key, UINT8 v)
    { auto c = base(key, FWP_UINT8); c.conditionValue.uint8 = v; return c; }
    static FWPM_FILTER_CONDITION0 blob(const GUID &key, FWP_BYTE_BLOB *v)
    { auto c = base(key, FWP_BYTE_BLOB_TYPE); c.conditionValue.byteBlob = v; return c; }

    bool add(const GUID &layer, FWP_ACTION_TYPE action, UINT8 weight,
             std::initializer_list<FWPM_FILTER_CONDITION0> conditions,
             const wchar_t *name, UINT64 *id)
    {
        QVector<FWPM_FILTER_CONDITION0> copy;
        for (const auto &c : conditions) copy.append(c);
        FWPM_FILTER0 f = {};
        f.displayData.name = const_cast<wchar_t *>(name);
        f.layerKey = layer;
        f.subLayerKey = layerKey();
        f.weight.type = FWP_UINT8;
        f.weight.uint8 = weight;
        f.action.type = action;
        f.numFilterConditions = static_cast<UINT32>(copy.size());
        f.filterCondition = copy.isEmpty() ? nullptr : copy.data();
        return FwpmFilterAdd0(m_engine, &f, nullptr, id) == ERROR_SUCCESS;
    }

    HANDLE m_engine = nullptr;
    HANDLE m_mutex = nullptr;
    bool m_fence = false, m_adopted = false;
    UINT64 m_tunFilter = 0;
    quint64 m_uplink = 0;
};
#endif
