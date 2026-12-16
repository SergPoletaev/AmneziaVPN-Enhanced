#pragma once
#include <QHostAddress>
#include <QMap>
#include <QVariantMap>
#include <QStringList>
#include <QSet>

// The user's domain list is the authority. Only addresses resolved before
// tunnel activation are candidates for direct access. Never use stale cached
// IPs for unresolved domains or automatically include unrelated dependencies.
namespace vopren::vless {
inline bool isIPv4Network(const QString &key)
{
    const auto parts = key.split('/');
    if (parts.size() < 1 || parts.size() > 2) return false;
    const QHostAddress ip(parts.first());
    if (ip.protocol() != QAbstractSocket::IPv4Protocol) return false;
    if (parts.size() == 1) return true;
    bool ok = false;
    const int prefix = parts.last().toInt(&ok);
    return ok && prefix >= 0 && prefix <= 32;
}

inline QVariantMap snapshot(const QVariantMap &rules, const QMap<QString, QStringList> &fresh)
{
    QVariantMap result;
    for (auto it = rules.cbegin(); it != rules.cend(); ++it) {
        if (isIPv4Network(it.key())) {
            result.insert(it.key(), it.value());
            continue;
        }
        QStringList addresses;
        for (const auto &value : fresh.value(it.key())) {
            const QHostAddress ip(value);
            if (ip.protocol() == QAbstractSocket::IPv4Protocol && !ip.isNull()
                && ip != QHostAddress::AnyIPv4 && !ip.isLoopback() && !ip.isMulticast())
                addresses.append(ip.toString());
        }
        addresses.removeDuplicates();
        addresses.sort();
        result.insert(it.key(), addresses);
    }
    return result;
}
}
