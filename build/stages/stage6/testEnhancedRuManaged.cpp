#include <QtTest>
#include "testEnhancedRuManaged.h"
#include "core/utils/enhancedRuManaged.h"
using namespace enhanced::ru;

void EnhancedRuManagedTest::ownership()
{
    QVariantMap manual{{"keep.ru", QStringList{"5.1.2.3"}}, {"manual.ru", QStringList{}}};
    auto old = synchronize({}, 0, {"keep.ru", "obsolete.ru"});
    auto next = synchronize(old, 0, {"new.ru"});
    const auto diff = delta(manual, old, next, true);
    QCOMPARE(diff.added, 1);
    QCOMPARE(diff.removed, 1);
    QCOMPARE(diff.manual, 2);
    auto out = effective(manual, next, true);
    QCOMPARE(out.value("keep.ru"), manual.value("keep.ru"));
    QVERIFY(out.contains("manual.ru"));
    QVERIFY(out.contains("new.ru"));
    QVERIFY(!out.contains("obsolete.ru"));
    QCOMPARE(effective(manual, {}, true), manual);
}
void EnhancedRuManagedTest::suppression()
{
    auto old = synchronize({}, 0, {"keep.ru", "blocked.ru"});
    old = suppress(old, "blocked.ru");
    auto next = synchronize(old, 0, {"blocked.ru", "keep.ru"});
    QVERIFY(!effective({}, next, true).contains("blocked.ru"));
    QVariantMap manual{{"blocked.ru", QStringList{}}};
    QVERIFY(effective(manual, next, true).contains("blocked.ru"));
    QVERIFY(!effective({}, next, true).contains("blocked.ru"));
    QCOMPARE(decodeManaged(encodeManaged(next)).blocked, next.blocked);
}
void EnhancedRuManagedTest::profiles()
{
    auto old = synchronize({}, 0, {"one.ru"});
    old.automatic = true;
    QVERIFY(effective({}, old, false).isEmpty());
    auto next = synchronize(old, 2, {"5.1.0.0/16"});
    QVERIFY(!next.automatic);
    QVERIFY(effective({}, next, false).contains("5.1.0.0/16"));
    QVERIFY(!effective({}, next, true).contains("one.ru"));
    QCOMPARE(decodeManaged(encodeManaged(next)).rules, next.rules);
    QCOMPARE(decodeManaged({{"profile", 99}}).profile, -1);
}
void EnhancedRuManagedTest::large()
{
    QStringList rules;
    for (int i = 0; i < 50000; ++i) rules.append(QString("n%1.ru").arg(i));
    auto old = synchronize({}, 0, rules);
    auto next = synchronize(old, 0, rules.mid(1));
    QVariantMap manual{{rules.first(), QStringList{}}};
    QCOMPARE(effective(manual, next, true).size(), 50000);
    QCOMPARE(delta(manual, old, next, true).removed, 0);
}
QTEST_APPLESS_MAIN(EnhancedRuManagedTest)
