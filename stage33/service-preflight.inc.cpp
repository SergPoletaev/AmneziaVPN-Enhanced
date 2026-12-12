// Service-side native TUN profile preparation. No state or network mutation.
// Direct DNS and source IPv4 are derived from the actual uplink, not from IPC.
// The caller supplies only domain rules and the provider VPN DNS.
#ifdef Q_OS_WIN
namespace {
bool validDns4(const QHostAddress &ip)
{
    return ip.protocol() == QAbstractSocket::IPv4Protocol && !ip.isLoopback()
        && !ip.isMulticast() && !ip.isLinkLocal() && ip != QHostAddress::AnyIPv4
        && !ip.isInSubnet(QHostAddress("198.18.0.0"), 15);
}

bool nativeTunAvailable()
{
    for (const auto &iface : QNetworkInterface::allInterfaces()) {
        if (iface.humanReadableName().compare("VoPreNDomains", Qt::CaseInsensitive) == 0
            || iface.humanReadableName().compare("tun2", Qt::CaseInsensitive) == 0
            || iface.humanReadableName().compare("AmneziaDomains", Qt::CaseInsensitive) == 0)
            return false;
        for (const auto &entry : iface.addressEntries()) {
            const QHostAddress ip = entry.ip();
            if (ip.isInSubnet(QHostAddress("198.18.0.0"), 15)
                || ip == QHostAddress("169.254.254.1") || ip == QHostAddress("169.254.254.2")
                || ip == QHostAddress("fdfe:dcba:9876::1"))
                return false;
        }
    }
    return true;
}

bool selectUplink(const QHostAddress &peer, int &index, QString &source, QString &dns, quint64 &luid)
{
    // Select before the new TUN exists; use Windows' best route and source
    // rather than relying on interface enumeration order or display names.
    SOCKADDR_INET destination = {};
    destination.Ipv4.sin_family = AF_INET;
    destination.Ipv4.sin_addr.s_addr = htonl(peer.toIPv4Address());
    MIB_IPFORWARD_ROW2 route = {};
    SOCKADDR_INET bestSource = {};
    if (GetBestRoute2(nullptr, 0, nullptr, &destination, 0, &route, &bestSource) != NO_ERROR
        || route.InterfaceIndex == 0 || bestSource.si_family != AF_INET)
        return false;
    MIB_IF_ROW2 row = {};
    row.InterfaceLuid = route.InterfaceLuid;
    if (GetIfEntry2(&row) != NO_ERROR || row.InterfaceIndex != route.InterfaceIndex
        || row.OperStatus != IfOperStatusUp || !row.InterfaceAndOperStatusFlags.HardwareInterface
        || (row.Type != IF_TYPE_ETHERNET_CSMACD && row.Type != IF_TYPE_IEEE80211))
        return false;
    index = static_cast<int>(route.InterfaceIndex);
    luid = route.InterfaceLuid.Value;
    const QHostAddress src(ntohl(bestSource.Ipv4.sin_addr.s_addr));
    if (!validDns4(src))
        return false;
    source = src.toString();
    const QNetworkInterface adapter = QNetworkInterface::interfaceFromIndex(index);
    bool ownsSource = false;
    for (const auto &entry : adapter.addressEntries())
        ownsSource = ownsSource || entry.ip() == src;
    if (!adapter.isValid() || !ownsSource)
        return false;

    ULONG size = 16384;
    std::vector<unsigned char> buffer(size);
    ULONG status = GetAdaptersAddresses(AF_INET, 0, nullptr,
        reinterpret_cast<IP_ADAPTER_ADDRESSES *>(buffer.data()), &size);
    if (status == ERROR_BUFFER_OVERFLOW && size <= 4 * 1024 * 1024) {
        buffer.resize(size);
        status = GetAdaptersAddresses(AF_INET, 0, nullptr,
            reinterpret_cast<IP_ADAPTER_ADDRESSES *>(buffer.data()), &size);
    }
    if (status != NO_ERROR)
        return false;
    for (auto *a = reinterpret_cast<IP_ADAPTER_ADDRESSES *>(buffer.data()); a; a = a->Next) {
        if (a->IfIndex != route.InterfaceIndex)
            continue;
        for (auto *d = a->FirstDnsServerAddress; d; d = d->Next) {
            if (!d->Address.lpSockaddr || d->Address.lpSockaddr->sa_family != AF_INET
                || d->Address.iSockaddrLength < sizeof(sockaddr_in))
                continue;
            const auto *address = reinterpret_cast<const sockaddr_in *>(d->Address.lpSockaddr);
            const QHostAddress candidate(ntohl(address->sin_addr.s_addr));
            if (!validDns4(candidate))
                continue;
            // Never pick a resolver routed through a different interface.
            SOCKADDR_INET dnsDest = {};
            dnsDest.Ipv4 = *address;
            MIB_IPFORWARD_ROW2 dnsRoute = {};
            SOCKADDR_INET dnsSource = {};
            if (GetBestRoute2(nullptr, 0, nullptr, &dnsDest, 0, &dnsRoute, &dnsSource) == NO_ERROR
                && dnsRoute.InterfaceLuid.Value == route.InterfaceLuid.Value
                && dnsSource.si_family == AF_INET
                && ntohl(dnsSource.Ipv4.sin_addr.s_addr) == src.toIPv4Address()) {
                dns = candidate.toString();
                return true;
            }
        }
    }
    return false;
}
}

struct PreparedDomain {
    QByteArray config;
    QHostAddress peer, source, dns;
    int index = 0;
    quint64 luid = 0;
};
bool prepareDomain(const QString &native, const QJsonObject &options, PreparedDomain &prepared)
{
    if (native.size() > 2 * 1024 * 1024 || !nativeTunAvailable())
        return false;
    const QJsonDocument doc = QJsonDocument::fromJson(native.toUtf8());
    if (!doc.isObject())
        return false;
    const QJsonArray outbounds = doc.object().value("outbounds").toArray();
    if (outbounds.size() != 1)
        return false;
    const QJsonArray servers = outbounds.first().toObject().value("settings").toObject().value("vnext").toArray();
    if (servers.size() != 1)
        return false;
    const QHostAddress peer(servers.first().toObject().value("address").toString());
    if (!validDns4(peer))
        return false;
    for (const QString &key : options.keys())
        if (key != "vpnDNS" && key != "direct" && key != "vpnOnly")
            return false;
    if (!options.value("direct").isArray() || !options.value("vpnOnly").isArray()
        || !validDns4(QHostAddress(options.value("vpnDNS").toString())))
        return false;
    int index = 0;
    QString source, dns;
    quint64 luid = 0;
    if (!selectUplink(peer, index, source, dns, luid))
        return false;
    QJsonObject verified = options;
    verified.insert("interfaceIndex", index);
    verified.insert("sourceIPv4", source);
    verified.insert("directDNS", dns);
    verified.insert("nativeTun", true);
    QByteArray raw = native.toUtf8();
    QByteArray opts = QJsonDocument(verified).toJson(QJsonDocument::Compact);
    if (opts.size() > 8 * 1024 * 1024)
        return false;
    char *output = nullptr;
    char *error = vopren_xray_compile_domain_profile(raw.data(), opts.data(), &output);
    const bool success = error == nullptr && output != nullptr;
    if (error)
        amnezia_xray_free(error);
    if (success) {
        prepared.config = QByteArray(output);
        prepared.peer = peer;
        prepared.source = QHostAddress(source);
        prepared.dns = QHostAddress(dns);
        prepared.index = index;
        prepared.luid = luid;
    }
    if (output)
        amnezia_xray_free(output);
    return success;
}
}
#endif

bool Xray::preflightDomainProfile(const QString &native, const QJsonObject &options) const
{
#ifdef Q_OS_WIN
    PreparedDomain prepared;
    return !m_currentToken && !nativeDomainActive() && prepareDomain(native, options, prepared);
#else
    Q_UNUSED(native)
    Q_UNUSED(options)
    return false;
#endif
}
