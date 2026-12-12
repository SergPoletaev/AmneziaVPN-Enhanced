#include "browserReport.h"
#include <QBuffer>
#include <QtTest>
class BrowserReportTest:public QObject{
 Q_OBJECT
private slots:
 void hosts(){
  QCOMPARE(vopren::benchmarkHosts("YA.RU\nvk.com ya.ru"),QStringList({"ya.ru","vk.com"}));
  for(const QString s:{"https://ya.ru","ya.ru/path","192.168.1.1","foo.local","a:b.com","a@b.com","x.*.com"})QVERIFY2(vopren::benchmarkHosts(s).isEmpty(),qPrintable(s));
 }
 void report(){
  QByteArray bytes=R"({"schema":1,"kind":"browser_observation","site":"ya.ru","phase":"baseline","verdict":"works","navigation":{"load_ms":100},"private":"secret"}
{"schema":1,"kind":"browser_observation","site":"ya.ru","phase":"baseline","verdict":"blocked","navigation":{"load_ms":300}}
{"schema":1,"kind":"browser_observation","site":"vk.com","phase":"direct_exceptions","verdict":"failed","navigation":{"load_ms":null}}
{"schema":1,"kind":"browser_observation","site":"127.0.0.1","phase":"baseline","verdict":"works"}
)";
  QBuffer b(&bytes);QVERIFY(b.open(QIODevice::ReadOnly));const auto result=vopren::summarizeBrowserReport(b);
  QCOMPARE(result.value("accepted").toInt(),3);QCOMPARE(result.value("invalid").toInt(),1);
  const auto rows=result.value("rows").toList();QCOMPARE(rows.size(),4);
  const auto first=rows[0].toMap();QCOMPARE(first.value("sites").toInt(),1);QCOMPARE(first.value("blocked").toInt(),1);QCOMPARE(first.value("median_ms").toDouble(),200.);
  QCOMPARE(rows[2].toMap().value("median_ms").toDouble(),-1.);
  QVERIFY(!QJsonDocument::fromVariant(result).toJson().contains("secret"));
 }
 void limits(){
  for(int n:{262145,262146,300000}){
   QByteArray bytes(n,'a');QBuffer b(&bytes);QVERIFY(b.open(QIODevice::ReadOnly));
   QCOMPARE(vopren::summarizeBrowserReport(b).value("error").toString(),QString("limit"));
  }
  QByteArray valid=R"({"schema":1,"kind":"browser_observation","site":"ya.ru","phase":"baseline","verdict":"works"})";
  QBuffer finalLine(&valid);QVERIFY(finalLine.open(QIODevice::ReadOnly));
  QCOMPARE(vopren::summarizeBrowserReport(finalLine).value("accepted").toInt(),1);
  QByteArray padded=valid+QByteArray(262144-valid.size(),' ');
  QBuffer boundary(&padded);QVERIFY(boundary.open(QIODevice::ReadOnly));
  QCOMPARE(vopren::summarizeBrowserReport(boundary).value("accepted").toInt(),1);
 }
};
QTEST_GUILESS_MAIN(BrowserReportTest)
#include "testBrowserReport.moc"
