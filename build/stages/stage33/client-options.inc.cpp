    // Only the existing direct-exception mode is supported for this lab
    // candidate. Other modes and unsupported entries are never reinterpreted.
    bool nativeDomain = false, nativeValid = false;
    QJsonObject nativeOptions;
#ifdef Q_OS_WIN
    if (m_currentContainer == DockerContainer::Xray
        && m_appSettingsRepository->isSitesSplitTunnelingEnabled()
        && m_appSettingsRepository->isDynamicDomainRoutingEnabled()
        && m_appSettingsRepository->routeMode() == RouteMode::VpnAllExceptSites) {
        nativeDomain = true;
        nativeValid = !m_appSettingsRepository->isAppsSplitTunnelingEnabled();
        QJsonArray direct;
        const auto sites = m_appSettingsRepository->vpnSites(RouteMode::VpnAllExceptSites);
        for (auto i = sites.constBegin(); i != sites.constEnd(); ++i) {
            const auto rule = domainRouting::parseRule(i.key());
            if (!rule || rule->kind == domainRouting::RuleKind::Network) {
                nativeValid = false;
                continue;
            }
            direct.append(rule->kind == domainRouting::RuleKind::Subdomains
                ? QString("domain:") + rule->value.mid(2) : QString("full:") + rule->value);
        }
        nativeValid = nativeValid && !direct.isEmpty();
        nativeOptions.insert("direct", direct);
        nativeOptions.insert("vpnOnly", QJsonArray());
        nativeOptions.insert("vpnDNS", m_vpnConfiguration.value(configKey::dns1).toString());
    }
#endif
    m_vpnConfiguration.insert("voprenNativeDomain", nativeDomain);
    m_vpnConfiguration.insert("voprenNativeOptionsValid", nativeValid);
    m_vpnConfiguration.insert("voprenNativeOptions", nativeOptions);
