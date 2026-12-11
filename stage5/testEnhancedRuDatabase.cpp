#include <QtTest>
#include "core/utils/enhancedRuDatabase.h"
using namespace enhanced::ru;
class EnhancedRuDatabaseTest : public QObject {
    Q_OBJECT
private slots:
    void domains() {
        const auto x = parse(R"([{"hostname":"Example.RU","ip":"8.8.8.8"},{"hostname":"example.ru"},{"hostname":"ru"},{"hostname":"*.ru"},{"hostname":"home.arpa"},{"hostname":"1.1.1.1"},{"hostname":"bad_.ru"},{"hostname":"https://example.ru"}])", 0);
        QVERIFY(x.valid);
        QCOMPARE(x.rules.size(), 1);
        QVERIFY(x.rules.contains("example.ru"));
        QVERIFY(x.rules.value("example.ru").isEmpty());
        QCOMPARE(x.skipped, 7);
        QCOMPARE(parse(serialize(x), 0).rules, x.rules);
    }
    void networks() {
        const auto x = parse(R"([{"hostname":"5.1.2.3/24"},{"hostname":"5.1.2.0/24"},{"hostname":"0.0.0.0/0"},{"hostname":"192.168.0.0/16"},{"hostname":"1.1.1.0/24"},{"hostname":"8.8.8.8/32"},{"hostname":"2001:db8::/32"},{"hostname":"7.1.2.3/33"},{"hostname":"100.0.0.0/8"}])", 2);
        QVERIFY(x.valid);
        QCOMPARE(x.rules.size(), 1);
        QVERIFY(x.rules.contains("5.1.2.0/24"));
        QCOMPARE(x.skipped, 8);
    }
    void invalid() {
        QVERIFY(!parse("{}", 0).valid);
        QVERIFY(!parse("[]", 0).valid);
        QVERIFY(!parse(R"([{"hostname":"a.ru"},null])", 0).valid);
        QVERIFY(!parse(R"([{"hostname":"a.ru"}])", 2).valid);
        QVERIFY(!parse(QByteArray(maxBytes + 1, ' '), 0).valid);
        QVERIFY(!parse(R"([{"hostname":"a.ru"}])", -1).valid);
    }
};
QTEST_APPLESS_MAIN(EnhancedRuDatabaseTest)
#include "testEnhancedRuDatabase.moc"
