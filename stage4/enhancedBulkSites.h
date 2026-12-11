#pragma once
#include <QHash>
#include <QMap>
#include <QPair>
#include <QString>
#include <QStringList>
#include <QVector>

namespace enhanced {
using SiteRows = QVector<QPair<QString, QStringList>>;

inline void mergeSiteRows(SiteRows &rows, const QMap<QString, QStringList> &incoming, bool replaceExisting)
{
    if (replaceExisting) {
        rows.clear();
    }
    rows.reserve(rows.size() + incoming.size());
    QHash<QString, qsizetype> rowByName;
    rowByName.reserve(rows.size() + incoming.size());
    for (qsizetype i = 0; i < rows.size(); ++i) {
        if (!rowByName.contains(rows.at(i).first)) {
            rowByName.insert(rows.at(i).first, i);
        }
    }
    for (auto it = incoming.cbegin(); it != incoming.cend(); ++it) {
        const auto found = rowByName.constFind(it.key());
        if (found == rowByName.cend()) {
            rowByName.insert(it.key(), rows.size());
            rows.append(qMakePair(it.key(), it.value()));
        } else {
            auto &ips = rows[*found].second;
            for (const auto &ip : it.value()) {
                if (!ip.isEmpty() && !ips.contains(ip)) {
                    ips.append(ip);
                }
            }
        }
    }
}
} // namespace enhanced
