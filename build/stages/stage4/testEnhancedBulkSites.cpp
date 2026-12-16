#include <QtTest>
#include "core/utils/enhancedBulkSites.h"

using enhanced::SiteRows;
using enhanced::mergeSiteRows;
class EnhancedBulkSitesTest : public QObject {
    Q_OBJECT
private slots:
    void mergePreservesOrderAndAddresses() {
        SiteRows rows = {{"z.example", {"1.2.3.4"}}, {"a.example", {"2.3.4.5"}}};
        QMap<QString, QStringList> input = {{"z.example", {"1.2.3.4", "", "3.4.5.6"}}, {"b.example", {}}};
        mergeSiteRows(rows, input, false);
        QCOMPARE(rows.size(), 3);
        QCOMPARE(rows.at(0).first, QString("z.example"));
        QCOMPARE(rows.at(0).second, (QStringList{"1.2.3.4", "3.4.5.6"}));
        QCOMPARE(rows.at(1).first, QString("a.example"));
        QCOMPARE(rows.at(2).first, QString("b.example"));
        const auto snapshot = rows;
        mergeSiteRows(rows, input, false);
        QCOMPARE(rows, snapshot);
    }
    void replacementAndEmpty() {
        SiteRows rows = {{"old.example", {"1.2.3.4"}}};
        QMap<QString, QStringList> input = {{"*.ru", {}}, {"*.xn--p1ai", {}}, {"203.0.113.0/24", {}}};
        mergeSiteRows(rows, input, true);
        QCOMPARE(rows.size(), 3);
        QCOMPARE(rows.at(0).first, QString("*.ru"));
        QCOMPARE(rows.at(1).first, QString("*.xn--p1ai"));
        QCOMPARE(rows.at(2).first, QString("203.0.113.0/24"));
        const auto snapshot = rows;
        mergeSiteRows(rows, {}, false);
        QCOMPARE(rows, snapshot);
        mergeSiteRows(rows, {}, true);
        QVERIFY(rows.isEmpty());
    }
    void largeImport_data() {
        QTest::addColumn<int>("count");
        QTest::newRow("1000") << 1000;
        QTest::newRow("10000") << 10000;
        QTest::newRow("50000") << 50000;
    }
    void largeImport() {
        QFETCH(int, count);
        QMap<QString, QStringList> input;
        for (int i = 0; i < count; ++i)
            input.insert(QString("n%1.example").arg(i, 6, 10, QChar('0')), {});
        SiteRows rows;
        QElapsedTimer timer;
        timer.start();
        mergeSiteRows(rows, input, false);
        const auto firstMs = timer.elapsed();
        QCOMPARE(rows.size(), count);
        timer.restart();
        mergeSiteRows(rows, input, false);
        const auto repeatMs = timer.elapsed();
        QCOMPARE(rows.size(), count);
        QCOMPARE(rows.constFirst().first, QString("n000000.example"));
        QCOMPARE(rows.constLast().first, QString("n%1.example").arg(count-1, 6, 10, QChar('0')));
        qInfo() << "rows:" << count << "first merge ms:" << firstMs << "repeat merge ms:" << repeatMs;
    }
};
QTEST_APPLESS_MAIN(EnhancedBulkSitesTest)
#include "testEnhancedBulkSites.moc"
