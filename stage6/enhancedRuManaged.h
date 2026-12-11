#pragma once
#include <QSet>
#include <QStringList>
#include <QVariantMap>
#include <algorithm>

namespace enhanced::ru {
struct Managed {
    int profile = -1;
    QStringList rules;
    QStringList blocked;
    bool automatic = false;
};
inline QStringList sortedUnique(QStringList keys)
{
    keys.removeDuplicates();
    keys.sort();
    return keys;
}
inline Managed decodeManaged(const QVariantMap &v)
{
    Managed s;
    bool ok = false;
    const int p = v.value("profile", -1).toInt(&ok);
    if (!ok || p < 0 || p > 2) return s;
    s.profile = p;
    s.rules = sortedUnique(v.value("rules").toStringList());
    s.blocked = sortedUnique(v.value("blocked").toStringList());
    if (s.rules.size() > 60000 || s.blocked.size() > 60000 || s.rules.isEmpty()) return {};
    s.automatic = v.value("automatic", false).toBool();
    return s;
}
inline QVariantMap encodeManaged(const Managed &s)
{
    if (s.profile < 0) return {};
    return {{"profile", s.profile}, {"rules", s.rules}, {"blocked", s.blocked},
            {"automatic", s.automatic}};
}
inline QVariantMap effective(const QVariantMap &manual, const Managed &s, bool dynamic)
{
    QVariantMap out = manual;
    if (s.profile < 0 || (s.profile == 0 && !dynamic)) return out;
    const QSet<QString> blocked(s.blocked.cbegin(), s.blocked.cend());
    for (const auto &rule : s.rules)
        if (!blocked.contains(rule) && !out.contains(rule))
            out.insert(rule, QStringList{});
    return out;
}
inline Managed synchronize(Managed s, int profile, const QStringList &rules)
{
    if (s.profile != profile) s.automatic = false;
    s.profile = profile;
    s.rules = sortedUnique(rules);
    return s;
}
inline Managed suppress(Managed s, const QString &key)
{
    if (s.profile >= 0 && s.rules.contains(key) && !s.blocked.contains(key)) {
        s.blocked.append(key);
        s.blocked.sort();
    }
    return s;
}
struct Delta { qsizetype added = 0; qsizetype removed = 0; qsizetype manual = 0; };
inline Delta delta(const QVariantMap &manual, const Managed &old, const Managed &next, bool dynamic)
{
    const auto before = effective(manual, old, dynamic);
    const auto after = effective(manual, next, dynamic);
    Delta d;
    d.manual = manual.size();
    for (auto i = after.cbegin(); i != after.cend(); ++i) if (!before.contains(i.key())) ++d.added;
    for (auto i = before.cbegin(); i != before.cend(); ++i) if (!after.contains(i.key())) ++d.removed;
    return d;
}
}
