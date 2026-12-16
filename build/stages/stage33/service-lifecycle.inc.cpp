// Integrated lab session. The service, not the GUI, owns the runtime gate,
// secure store, WFP transaction, adapter and engine. No legacy route calls.
#ifdef Q_OS_WIN
namespace {
struct DomainSession {
    VoprenDomainWfp guard;
    QHostAddress peer, source, dns;
    quint64 uplink = 0, tun = 0;
    bool attempted = false, engine = false, store = false;
};
DomainSession &domainSession()
{
    static DomainSession session;
    return session;
}

bool trustedSid(PSID sid)
{
    return sid && (IsWellKnownSid(sid, WinLocalSystemSid)
        || IsWellKnownSid(sid, WinBuiltinAdministratorsSid));
}

bool secureObject(const QString &path, bool directory, bool protectedDacl)
{
    const auto native = QDir::toNativeSeparators(path);
    const auto *name = reinterpret_cast<const wchar_t *>(native.utf16());
    DWORD attrs = GetFileAttributesW(name);
    if (attrs == INVALID_FILE_ATTRIBUTES || (attrs & FILE_ATTRIBUTE_REPARSE_POINT)
        || bool(attrs & FILE_ATTRIBUTE_DIRECTORY) != directory)
        return false;
    if (!directory) {
        HANDLE f = CreateFileW(name, FILE_READ_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE,
            nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
        if (f == INVALID_HANDLE_VALUE)
            return false;
        BY_HANDLE_FILE_INFORMATION info = {};
        const bool ok = GetFileInformationByHandle(f, &info) && info.nNumberOfLinks == 1;
        CloseHandle(f);
        if (!ok)
            return false;
    }
    PSID owner = nullptr;
    PACL dacl = nullptr;
    PSECURITY_DESCRIPTOR sd = nullptr;
    if (GetNamedSecurityInfoW(const_cast<wchar_t *>(name), SE_FILE_OBJECT,
        OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
        &owner, nullptr, &dacl, nullptr, &sd) != ERROR_SUCCESS)
        return false;
    SECURITY_DESCRIPTOR_CONTROL control = 0;
    DWORD revision = 0;
    bool ok = trustedSid(owner) && dacl && IsValidAcl(dacl)
        && GetSecurityDescriptorControl(sd, &control, &revision)
        && (!protectedDacl || (control & SE_DACL_PROTECTED));
    bool system = false, admins = false;
    if (ok) {
        for (DWORD i = 0; i < dacl->AceCount; ++i) {
            void *raw = nullptr;
            if (!GetAce(dacl, i, &raw)) { ok = false; break; }
            auto *header = static_cast<ACE_HEADER *>(raw);
            if (header->AceType != ACCESS_ALLOWED_ACE_TYPE) { ok = false; break; }
            auto *ace = static_cast<ACCESS_ALLOWED_ACE *>(raw);
            PSID sid = &ace->SidStart;
            if (!trustedSid(sid)) { ok = false; break; }
            if (!(header->AceFlags & INHERIT_ONLY_ACE)
                && (ace->Mask & FILE_ALL_ACCESS) == FILE_ALL_ACCESS) {
                system = system || IsWellKnownSid(sid, WinLocalSystemSid);
                admins = admins || IsWellKnownSid(sid, WinBuiltinAdministratorsSid);
            }
        }
    }
    LocalFree(sd);
    return ok && system && admins;
}

// Only a provisioned private service directory, never a GUI-supplied path.
// This is a laboratory activation gate, not a production recovery mechanism.
QString labStore()
{
    if (qEnvironmentVariable("VOPREN_RC13_LAB_ENABLE") != "1")
        return {};
    const QString requested = qEnvironmentVariable("VOPREN_RC13_LAB_STORE");
    if (!QDir::isAbsolutePath(requested) || requested.startsWith("//") || requested.startsWith("\\\\"))
        return {};
    const QString path = QDir::cleanPath(requested);
    const QFileInfo info(path);
    if (info.canonicalFilePath().compare(path, Qt::CaseInsensitive) != 0
        || !secureObject(path, true, true))
        return {};
    for (const QString &name : {QString("mapping.jsonl"), QString("mapping.lock"), QString("mapping.owner")}) {
        const QString file = QDir(path).filePath(name);
        if (QFileInfo::exists(file) && !secureObject(file, false, false))
            return {};
    }
    // The Go OS owner handle permits recovery only of intact v2 journals.
    // Never remove an old marker or reset a corrupt mapping here.
    return path;
}

bool routeMatches(const QHostAddress &destination, quint64 expected,
                  const QHostAddress &source = {}, bool bound = false)
{
    SOCKADDR_INET dest = {}, src = {}, best = {};
    dest.Ipv4.sin_family = AF_INET;
    dest.Ipv4.sin_addr.s_addr = htonl(destination.toIPv4Address());
    src.Ipv4.sin_family = AF_INET;
    src.Ipv4.sin_addr.s_addr = htonl(source.toIPv4Address());
    NET_LUID luid = {};
    luid.Value = expected;
    MIB_IPFORWARD_ROW2 route = {};
    return GetBestRoute2(bound ? &luid : nullptr, 0, bound ? &src : nullptr,
        &dest, 0, &route, &best) == NO_ERROR && route.InterfaceLuid.Value == expected
        && (!bound || (best.si_family == AF_INET
            && ntohl(best.Ipv4.sin_addr.s_addr) == source.toIPv4Address()));
}

quint64 verifiedTun()
{
    for (const auto &iface : QNetworkInterface::allInterfaces()) {
        if (iface.humanReadableName().compare("VoPreNDomains", Qt::CaseInsensitive) != 0)
            continue;
        if (!iface.flags().testFlag(QNetworkInterface::IsUp))
            return 0;
        bool source = false;
        for (const auto &entry : iface.addressEntries())
            source = source || entry.ip() == QHostAddress("169.254.254.1");
        NET_LUID luid = {};
        if (!source || ConvertInterfaceIndexToLuid(iface.index(), &luid) != NO_ERROR)
            return 0;
        MIB_IF_ROW2 row = {};
        row.InterfaceLuid = luid;
        if (GetIfEntry2(&row) != NO_ERROR || row.InterfaceAndOperStatusFlags.HardwareInterface)
            return 0;
        for (const auto &ip : {QHostAddress("169.254.254.2"), QHostAddress("198.18.0.1"),
                               QHostAddress("203.0.113.1"), QHostAddress("8.8.8.8")})
            if (!routeMatches(ip, luid.Value))
                return 0;
        return luid.Value;
    }
    return 0;
}

bool flushDomainDns()
{
    wchar_t system[MAX_PATH] = {};
    const UINT len = GetSystemDirectoryW(system, MAX_PATH);
    if (!len || len >= MAX_PATH)
        return false;
    QProcess process;
    process.start(QDir(QString::fromWCharArray(system, len)).filePath("ipconfig.exe"), {"/flushdns"});
    if (!process.waitForStarted(3000) || !process.waitForFinished(10000)) {
        process.kill();
        process.waitForFinished(1000);
        return false;
    }
    return process.exitStatus() == QProcess::NormalExit && process.exitCode() == 0;
}

bool takeNativeError(char *error)
{
    if (!error)
        return true;
    amnezia_xray_free(error); // never log native profile/credentials
    return false;
}
}
#endif

bool Xray::nativeDomainActive() const
{
#ifdef Q_OS_WIN
    const auto &s = domainSession();
    return s.attempted || s.guard.active();
#else
    return false;
#endif
}

qint64 Xray::startDomain(const QString &native, const QJsonObject &options)
{
#ifdef Q_OS_WIN
    auto &s = domainSession();
    if (m_currentToken || nativeDomainActive())
        return 0;
    const QString store = labStore();
    PreparedDomain p;
    if (store.isEmpty() || !prepareDomain(native, options, p))
        return 0;
    s.attempted = true;
    s.peer = p.peer; s.source = p.source; s.dns = p.dns; s.uplink = p.luid;
    const auto fail = [this](const char *stage) -> qint64 {
        qWarning() << "VoPreN native session failed at" << stage;
        if (!stopDomain(!domainSession().guard.adopted()))
            qCritical() << "VoPreN native domain session requires laboratory recovery";
        return 0;
    };
    if (!s.guard.begin(QCoreApplication::applicationFilePath(), p.luid, p.source, p.dns))
        return fail("wfp");
    QByteArray dir = store.toUtf8();
    if (!takeNativeError(vopren_xray_set_stable_store(dir.data())))
        return fail("store");
    s.store = true;
    // Explicit Go sockopt + sendThrough are authoritative in this mode.
    if (!takeNativeError(amnezia_xray_setsockcallback(nullptr, nullptr)))
        return fail("callback");
    amnezia_xray_setloghandler(ctxLogHandler, this);
    s.engine = true; // cleanup even if configure or Start partially fails
    if (!takeNativeError(amnezia_xray_configure(p.config.data())))
        return fail("configure");
    if (!takeNativeError(amnezia_xray_start()))
        return fail("start");
    // Wintun and IP Helper may publish the interface asynchronously.
    for (int attempt = 0; attempt < 50 && !s.tun; ++attempt) {
        s.tun = verifiedTun();
        if (!s.tun)
            QThread::msleep(100);
    }
    if (!s.tun || !routeMatches(s.peer, s.uplink, s.source, true)
        || !routeMatches(s.dns, s.uplink, s.source, true)
        || !flushDomainDns() || !s.guard.allowTun(s.tun))
        return fail("adapter-route-dns-wfp");
    m_exclusive = true;
    m_currentToken = ++m_lastToken;
    m_ownerTimer.start();
    return m_currentToken;
#else
    Q_UNUSED(native)
    Q_UNUSED(options)
    return 0;
#endif
}

bool Xray::domainHealthy() const
{
#ifdef Q_OS_WIN
    const auto &s = domainSession();
    return s.attempted && s.engine && s.guard.healthy() && s.tun
        && verifiedTun() == s.tun && routeMatches(s.peer, s.uplink, s.source, true)
        && routeMatches(s.dns, s.uplink, s.source, true);
#else
    return false;
#endif
}

bool Xray::stopDomain(bool releaseFence)
{
#ifdef Q_OS_WIN
    auto &s = domainSession();
    if (!nativeDomainActive())
        return true;
    // Do not release the WFP guard on an unsuccessful stop or restoration.
    if (s.guard.active() && !s.guard.sealTun())
        return false;
    if (s.engine) {
        if (!takeNativeError(amnezia_xray_stop()))
            return false;
        s.engine = false;
    }
    if (s.store) {
        QByteArray empty;
        if (!takeNativeError(vopren_xray_set_stable_store(empty.data())))
            return false;
        s.store = false;
    }
    for (int attempt = 0; attempt < 50 && !nativeTunAvailable(); ++attempt)
        QThread::msleep(100);
    if (!nativeTunAvailable() || !routeMatches(s.peer, s.uplink)
        || !routeMatches(s.dns, s.uplink) || !flushDomainDns())
        return false;
    if (!(releaseFence ? s.guard.close() : s.guard.suspend()))
        return false;
    s.attempted = false;
    s.tun = s.uplink = 0;
    m_ownerTimer.stop();
    m_exclusive = false;
    m_currentToken = 0;
    return true;
#else
    return false;
#endif
}
