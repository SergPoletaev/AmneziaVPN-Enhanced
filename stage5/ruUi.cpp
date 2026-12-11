
// Enhanced RU database: refresh the cache, never the active routes.
namespace {
QString ruCachePath(int profile)
{
    const auto root = QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation);
    const auto name = enhanced::ru::fileName(profile);
    if (root.isEmpty() || name.isEmpty()) return {};
    return root + "/enhanced-ru/" + name;
}
QByteArray ruRead(int profile)
{
    QFile file(ruCachePath(profile));
    if (!file.open(QIODevice::ReadOnly) || file.size() > enhanced::ru::maxBytes) return {};
    return file.read(enhanced::ru::maxBytes + 1);
}
}

void IpSplitTunnelingUiController::initializeRuDatabase(ConnectionUiController *connection)
{
    m_ruConnection = connection;
    QSettings settings;
    const int profile = settings.value("Enhanced/ruProfile", 0).toInt();
    m_ruProfile = enhanced::ru::fileName(profile).isEmpty() ? 0 : profile;
    m_ruAuto = settings.value("Enhanced/ruAutoCache", false).toBool();
    m_ruNetwork = new QNetworkAccessManager(this);
    auto *timer = new QTimer(this);
    timer->setInterval(60 * 60 * 1000);
    connect(timer, &QTimer::timeout, this, &IpSplitTunnelingUiController::refreshRuIfDue);
    timer->start();
    QTimer::singleShot(10000, this, &IpSplitTunnelingUiController::refreshRuIfDue);
    updateRuStatus();
}

void IpSplitTunnelingUiController::updateRuStatus()
{
    const auto data = enhanced::ru::parse(ruRead(m_ruProfile), m_ruProfile);
    const auto stamp = QFileInfo(ruCachePath(m_ruProfile)).lastModified();
    m_ruStatus = data.valid
        ? tr("Cached: %1 rules; %2").arg(data.rules.size()).arg(stamp.toString(Qt::ISODate))
        : tr("No validated database in cache");
    emit ruDatabaseChanged();
}

void IpSplitTunnelingUiController::setRuAutoRefresh(bool enabled)
{
    if (!m_ruNetwork) return;
    m_ruAuto = enabled;
    QSettings().setValue("Enhanced/ruAutoCache", enabled);
    emit ruDatabaseChanged();
    if (enabled) refreshRuIfDue();
}

void IpSplitTunnelingUiController::refreshRuIfDue()
{
    if (!m_ruAuto || m_ruBusy) return;
    const auto stamp = QFileInfo(ruCachePath(m_ruProfile)).lastModified();
    if (!stamp.isValid() || stamp.secsTo(QDateTime::currentDateTime()) >= 24 * 60 * 60)
        refreshRuDatabase(m_ruProfile);
}

void IpSplitTunnelingUiController::refreshRuDatabase(int profile)
{
    if (!m_ruNetwork || m_ruBusy || enhanced::ru::fileName(profile).isEmpty()) return;
    m_ruProfile = profile;
    QSettings().setValue("Enhanced/ruProfile", profile);
    m_ruPreviewHash.clear();
    m_ruBusy = true;
    m_ruStatus = tr("Downloading database...");
    emit ruDatabaseChanged();
    const auto url = QUrl("https://github.com/lib4u/amnezia-tunneling-ru/releases/download/latest/" +
                          enhanced::ru::fileName(profile));
    QNetworkRequest request(url);
    request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::NoLessSafeRedirectPolicy);
    request.setMaximumRedirectsAllowed(5);
    request.setTransferTimeout(30000);
    auto *reply = m_ruNetwork->get(request);
    reply->setReadBufferSize(64 * 1024);
    auto bytes = std::make_shared<QByteArray>();
    auto oversized = std::make_shared<bool>(false);
    auto consume = [reply, bytes, oversized]() {
        if (*oversized) return;
        bytes->append(reply->readAll());
        if (bytes->size() > enhanced::ru::maxBytes) {
            *oversized = true;
            reply->abort();
        }
    };
    connect(reply, &QNetworkReply::readyRead, this, consume);
    QTimer::singleShot(60000, reply, [reply]() { if (reply->isRunning()) reply->abort(); });
    connect(reply, &QNetworkReply::finished, this, [this, reply, profile, bytes, oversized, consume]() {
        consume();
        const auto data = enhanced::ru::parse(*bytes, profile);
        const auto previous = enhanced::ru::parse(ruRead(profile), profile);
        bool ok = !*oversized && reply->error() == QNetworkReply::NoError &&
                  reply->url().scheme() == "https" &&
                  reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt() == 200 &&
                  data.valid && data.rules.size() >= 100 &&
                  (!previous.valid || data.rules.size() * 2 >= previous.rules.size());
        if (ok) {
            const auto path = ruCachePath(profile);
            const auto clean = enhanced::ru::serialize(data);
            QSaveFile file(path);
            ok = !path.isEmpty() && QDir().mkpath(QFileInfo(path).absolutePath()) &&
                 file.open(QIODevice::WriteOnly) && file.write(clean) == clean.size() && file.commit();
        }
        m_ruBusy = false;
        reply->deleteLater();
        updateRuStatus();
        if (ok) {
            m_ruStatus += tr("; filtered: %1").arg(data.skipped);
        } else {
            m_ruStatus += tr("; refresh failed, previous cache retained");
        }
        emit ruDatabaseChanged();
    });
}

bool IpSplitTunnelingUiController::ruApplyAllowed() const
{
    return m_ruConnection && m_ruConnection->canEditRouting() && !m_ruBusy &&
        m_ipSplitTunnelingController->getRouteMode() == amnezia::RouteMode::VpnAllExceptSites &&
        (m_ruProfile != 0 || isDynamicDomainRoutingEnabled());
}

QString IpSplitTunnelingUiController::previewRuDatabase()
{
    m_ruPreviewHash.clear();
    if (!ruApplyAllowed()) {
        emit errorOccurred(tr("Disconnect VPN, select Directly, and enable dynamic domains for the domain database."));
        return {};
    }
    const auto raw = ruRead(m_ruProfile);
    const auto data = enhanced::ru::parse(raw, m_ruProfile);
    if (!data.valid || data.rules.size() < 100) {
        emit errorOccurred(tr("No validated database in cache"));
        return {};
    }
    QSet<QString> existing;
    for (const auto &row : m_ipSplitTunnelingController->getCurrentSites()) existing.insert(row.first);
    qsizetype additions = 0;
    for (auto it = data.rules.cbegin(); it != data.rules.cend(); ++it)
        if (!existing.contains(it.key())) ++additions;
    m_ruPreviewHash = QCryptographicHash::hash(raw, QCryptographicHash::Sha256);
    m_ruPreviewProfile = m_ruProfile;
    return tr("Database: %1; rules: %2; new: %3. Existing rules remain. Listed destinations may bypass VPN after reconnecting. Only merge if you trust this source.")
        .arg(enhanced::ru::fileName(m_ruProfile)).arg(data.rules.size()).arg(additions);
}

void IpSplitTunnelingUiController::applyRuDatabase()
{
    if (!ruApplyAllowed() || m_ruPreviewHash.isEmpty() || m_ruProfile != m_ruPreviewProfile) {
        m_ruPreviewHash.clear();
        emit errorOccurred(tr("Database or connection state changed. Preview again."));
        return;
    }
    const auto raw = ruRead(m_ruProfile);
    const auto hash = QCryptographicHash::hash(raw, QCryptographicHash::Sha256);
    const bool matches = hash == m_ruPreviewHash;
    m_ruPreviewHash.clear();
    const auto data = enhanced::ru::parse(raw, m_ruProfile);
    if (!matches || !data.valid || data.rules.size() < 100) {
        emit errorOccurred(tr("Database or connection state changed. Preview again."));
        return;
    }
    m_ipSplitTunnelingController->addSites(data.rules, false);
    updateModel();
    emit finished(tr("Database merged. Existing rules were retained."));
}
