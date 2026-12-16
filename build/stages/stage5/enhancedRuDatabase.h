#pragma once
#include <QHostAddress>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMap>
#include <QRegularExpression>
#include <QStringList>
#include <QUrl>

namespace enhanced::ru {
constexpr qsizetype maxBytes = 4 * 1024 * 1024;
constexpr qsizetype maxRows = 60000;
inline QString fileName(int profile)
{
    switch (profile) {
    case 0: return QStringLiteral("amnezia.json");
    case 1: return QStringLiteral("amnezia-ip-lite.json");
    case 2: return QStringLiteral("amnezia-ip.json");
    default: return {};
    }
}
inline quint32 mask(int prefix)
{
    return prefix == 0 ? 0u : (0xffffffffu << (32 - prefix));
}
inline bool overlaps(quint32 a, int ap, quint32 b, int bp)
{
    const auto m = mask(qMin(ap, bp));
    return (a & m) == (b & m);
}
inline QString network(const QString &value)
{
    static const QRegularExpression syntax(QStringLiteral(
        R"(^([0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3})/([0-9]{1,2})$)"));
    const auto match = syntax.match(value);
    if (!match.hasMatch()) return {};
    const QHostAddress address(match.captured(1));
    bool ok = false;
    const quint32 ip = address.toIPv4Address(&ok);
    const int prefix = match.captured(2).toInt();
    if (!ok || address.protocol() != QAbstractSocket::IPv4Protocol ||
        prefix < 8 || prefix > 32 || address.toString() != match.captured(1)) return {};
    const quint32 base = ip & mask(prefix);
    // Reject entire ranges that intersect reserved, local or common public DNS destinations.
    static const QStringList denied = {
        "0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8",
        "169.254.0.0/16", "172.16.0.0/12", "192.0.0.0/24", "192.0.2.0/24",
        "192.168.0.0/16", "198.18.0.0/15", "198.51.100.0/24", "203.0.113.0/24",
        "224.0.0.0/3", "1.1.1.1/32", "1.0.0.1/32", "8.8.8.8/32", "8.8.4.4/32",
        "9.9.9.9/32", "149.112.112.112/32"
    };
    for (const auto &entry : denied) {
        const auto subnet = QHostAddress::parseSubnet(entry);
        if (overlaps(base, prefix, subnet.first.toIPv4Address(), subnet.second)) return {};
    }
    return QHostAddress(base).toString() + "/" + QString::number(prefix);
}
inline QString domain(const QString &value)
{
    if (value.contains(QRegularExpression(QStringLiteral(R"([\s/:@*?#\\])")))) return {};
    QString host = QString::fromLatin1(QUrl::toAce(value)).toLower();
    if (host.endsWith('.')) host.chop(1);
    static const QRegularExpression label(QStringLiteral(R"(^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$)"));
    static const QRegularExpression alpha(QStringLiteral("[a-z]"));
    const auto labels = host.split('.');
    if (host.size() > 253 || labels.size() < 2 || labels.last().size() < 2 ||
        !alpha.match(labels.last()).hasMatch() || !QHostAddress(host).isNull()) return {};
    for (const auto &part : labels) if (!label.match(part).hasMatch()) return {};
    static const QStringList denied = {"arpa", "local", "localhost", "lan", "internal",
                                      "test", "example", "invalid", "localdomain", "onion"};
    if (denied.contains(labels.last())) return {};
    return host;
}
struct Data {
    QMap<QString, QStringList> rules;
    qsizetype skipped = 0;
    bool valid = false;
};
inline Data parse(const QByteArray &bytes, int profile)
{
    Data result;
    if (fileName(profile).isEmpty() || bytes.isEmpty() || bytes.size() > maxBytes) return result;
    QJsonParseError error;
    const auto doc = QJsonDocument::fromJson(bytes, &error);
    if (error.error != QJsonParseError::NoError || !doc.isArray()) return result;
    const auto rows = doc.array();
    if (rows.isEmpty() || rows.size() > maxRows) return result;
    for (const auto &row : rows) {
        if (!row.isObject() || !row.toObject().value("hostname").isString()) return Data{};
        const auto raw = row.toObject().value("hostname").toString().trimmed();
        if (raw.size() > 253) { ++result.skipped; continue; }
        const auto rule = profile == 0 ? domain(raw) : network(raw);
        if (rule.isEmpty() || result.rules.contains(rule)) { ++result.skipped; continue; }
        // Never import provider-supplied resolved IPs for domain names.
        result.rules.insert(rule, QStringList{});
    }
    result.valid = !result.rules.isEmpty();
    return result;
}
inline QByteArray serialize(const Data &data)
{
    QJsonArray rows;
    for (auto i = data.rules.cbegin(); i != data.rules.cend(); ++i)
        rows.append(QJsonObject{{"hostname", i.key()}, {"ip", QString()}});
    return QJsonDocument(rows).toJson(QJsonDocument::Compact);
}
}
