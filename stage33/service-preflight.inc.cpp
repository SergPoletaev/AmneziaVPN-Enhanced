// Read-only service preflight. Never accepts a caller-selected uplink index,
// never starts Xray, changes WFP, or returns credentials in a log/IPC response.
bool Xray::preflightDomainProfile(const QString &native, const QJsonObject &options) const
{
#ifdef Q_OS_WIN
    if (m_currentToken != 0 || native.size() > 2 * 1024 * 1024)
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
    if (peer.protocol() != QAbstractSocket::IPv4Protocol || peer.isLoopback()
        || peer.isMulticast() || peer == QHostAddress::AnyIPv4)
        return false;
    const int index = NetworkUtilities::AdapterIndexTo(peer);
    const QNetworkInterface adapter = QNetworkInterface::interfaceFromIndex(index);
    if (index <= 0 || !adapter.isValid() || !adapter.flags().testFlag(QNetworkInterface::IsUp)
        || adapter.flags().testFlag(QNetworkInterface::IsLoopBack)
        || adapter.humanReadableName().compare("tun2", Qt::CaseInsensitive) == 0
        || adapter.humanReadableName().compare("AmneziaDomains", Qt::CaseInsensitive) == 0
        || adapter.humanReadableName().compare("AmneziaVPN", Qt::CaseInsensitive) == 0)
        return false;
    QJsonObject verified = options;
    if (verified.contains("interfaceIndex"))
        return false;
    verified.insert("interfaceIndex", index);
    QByteArray raw = native.toUtf8();
    QByteArray opts = QJsonDocument(verified).toJson(QJsonDocument::Compact);
    if (opts.size() > 8 * 1024 * 1024)
        return false;
    char *output = nullptr;
    char *error = vopren_xray_compile_domain_profile(raw.data(), opts.data(), &output);
    const bool success = error == nullptr && output != nullptr;
    if (error)
        amnezia_xray_free(error);
    if (output)
        amnezia_xray_free(output);
    return success;
#else
    Q_UNUSED(native)
    Q_UNUSED(options)
    return false;
#endif
}
