#include "vlessDirectSnapshot.h"
#include <QtTest>
class VlessDirectSnapshotTest : public QObject {
    Q_OBJECT
private slots:
    void freshAddressesReplaceCache() {
        const QVariantMap rules{{"one.example",QStringList{"192.0.2.7"}},
                                {"two.example",QStringList{"192.0.2.8"}},
                                {"192.168.1.0/24",QStringList{}},
                                {"198.51.100.10",QStringList{}}};
        const QMap<QString,QStringList> fresh{{"one.example",{"198.51.100.5","198.51.100.5","2001:db8::1","127.0.0.1","0.0.0.0","224.0.0.1"}},
                                             {"unlisted.example",{"198.51.100.9"}}};
        const auto result=vopren::vless::snapshot(rules,fresh);
        QCOMPARE(result.value("one.example").toStringList(),QStringList{"198.51.100.5"});
        QVERIFY(result.value("two.example").toStringList().isEmpty());
        QVERIFY(result.contains("192.168.1.0/24"));
        QVERIFY(result.contains("198.51.100.10"));
        QVERIFY(!result.contains("unlisted.example"));
        QCOMPARE(rules.value("one.example").toStringList(),QStringList{"192.0.2.7"});
    }
    void emptyResolutionDoesNotExpandExceptions() {
        const QVariantMap rules{{"one.example",QStringList{"192.0.2.7"}},{"*.example",QStringList{"192.0.2.9"}}};
        const auto result=vopren::vless::snapshot(rules,{});
        QVERIFY(result.value("one.example").toStringList().isEmpty());
        QVERIFY(result.value("*.example").toStringList().isEmpty());
    }
    void exactRulesOnly() {
        const QVariantMap rules{{"one.example",QStringList{}}};
        const QMap<QString,QStringList> fresh{{"www.one.example",{"192.0.2.8"}}};
        QVERIFY(vopren::vless::snapshot(rules,fresh).value("one.example").toStringList().isEmpty());
        QVERIFY(vopren::vless::isIPv4Network("192.0.2.0/24"));
        QVERIFY(!vopren::vless::isIPv4Network("192.0.2.0/33"));
        QVERIFY(!vopren::vless::isIPv4Network("2001:db8::1"));
    }
};
QTEST_GUILESS_MAIN(VlessDirectSnapshotTest)
#include "testVlessDirectSnapshot.moc"
