
#ifdef Q_OS_WIN
    if (m_rawConfig.value("voprenNativeDomain").toBool()) {
        m_nativeDomainTimer.stop();
        bool stopped = !m_xrayToken;
        if (m_xrayToken) {
            stopped = IpcClient::withInterface(
                [this](QSharedPointer<IpcInterfaceReplica> iface) {
                    auto reply = iface->xrayStopOwned(m_xrayToken);
                    return reply.waitForFinished() && reply.returnValue();
                }, []() { return false; });
        }
        if (stopped) {
            m_xrayToken = 0;
            setConnectionState(Vpn::ConnectionState::Disconnected);
        } else {
            setLastError(ErrorCode::InternalError);
        }
        return;
    }
#endif
