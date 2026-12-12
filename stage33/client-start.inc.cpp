
#ifdef Q_OS_WIN
    if (m_rawConfig.value("voprenNativeDomain").toBool()) {
        if (!m_rawConfig.value("voprenNativeOptionsValid").toBool())
            return ErrorCode::DomainRoutingConfigInvalid;
        const QJsonObject options = m_rawConfig.value("voprenNativeOptions").toObject();
        const auto result = IpcClient::withInterface(
            [this, &xrayConfigStr, &options](QSharedPointer<IpcInterfaceReplica> iface) {
                auto start = iface->xrayStartDomainOwned(xrayConfigStr, options);
                if (!start.waitForFinished() || start.returnValue() == 0)
                    return ErrorCode::DomainRoutingUnavailable;
                m_xrayToken = start.returnValue();
                return ErrorCode::NoError;
            }, []() { return ErrorCode::AmneziaServiceConnectionFailed; });
        if (result != ErrorCode::NoError)
            return result;
        m_nativeDomainTimer.setInterval(1000);
        connect(&m_nativeDomainTimer, &QTimer::timeout, this, [this]() {
            const bool alive = IpcClient::withInterface(
                [this](QSharedPointer<IpcInterfaceReplica> iface) {
                    auto reply = iface->xrayKeepAliveOwned(m_xrayToken);
                    return reply.waitForFinished() && reply.returnValue();
                }, []() { return false; });
            if (!alive) {
                stop();
                setLastError(ErrorCode::XrayExecutableCrashed);
                emit protocolError(ErrorCode::XrayExecutableCrashed);
            }
        });
        m_nativeDomainTimer.start();
        setConnectionState(Vpn::ConnectionState::Connected);
        return ErrorCode::NoError;
    }
#endif
