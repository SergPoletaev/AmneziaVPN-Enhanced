#include <QQmlComponent>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQuickWindow>
#include <QQuickItem>
#include <QTest>
#include <QScopedPointer>
#include <QColor>
class DiagnosticsQmlTest:public QObject {
 Q_OBJECT
private slots:
 void dialog_data(){
  QTest::addColumn<QString>("file");
  QTest::newRow("egress")<<QString("EgressDiagnostics");
  QTest::newRow("quality")<<QString("QualityDiagnostics");
  QTest::newRow("browser")<<QString("BrowserBenchmark");
 }
 void dialog(){
  QFETCH(QString,file);
  QQmlEngine engine;
  engine.addImportPath(QStringLiteral(VOPREN_QML_ROOT "/Modules"));
  QStringList errors;
  connect(&engine,&QQmlEngine::warnings,&engine,[&](const QList<QQmlError>& list){for(const auto &w:list)errors<<w.toString();});
  QQmlComponent fixture(&engine);
  fixture.setData(R"(
import QtQuick
QtObject {
    property bool isConnected: false
    property bool isConnectionInProgress: false
    signal egressProbeResult(int id, string endpoint, string address, string status, int ms)
    signal qualityProbeResult(int id, var values)
    signal browserBenchmarkResult(int id, var values)
    function getLineHeightAppend() { return 0 }
    function benchmarkHostList() { return ["ya.ru","vk.com"] }
    function cancelEgressProbe() {}
})",QUrl());
  QScopedPointer<QObject> controller(fixture.create());
  QVERIFY2(controller,qPrintable(fixture.errorString()));
  for(const auto &name:{"ConnectionController","SystemController","LanguageUiController"})
    engine.rootContext()->setContextProperty(name,controller.data());
  QQmlComponent window(&engine);
  window.setData(R"(
import QtQuick
import QtQuick.Controls
ApplicationWindow { width: 380; height: 530; visible: true }
)",QUrl());
  QScopedPointer<QObject> host(window.create());
  QVERIFY2(host,qPrintable(window.errorString()));
  auto *win=qobject_cast<QQuickWindow*>(host.data());
  QVERIFY(win);
  QQmlComponent component(&engine,QUrl::fromLocalFile(QStringLiteral(VOPREN_QML_ROOT "/Components/")+file+".qml"));
  QTRY_VERIFY(component.status()!=QQmlComponent::Loading);
  QVERIFY2(component.isReady(),qPrintable(component.errorString()));
  auto *popup=component.createWithInitialProperties({{"parent",QVariant::fromValue(win->contentItem())}});
  QScopedPointer<QObject> dialog(popup);
  QVERIFY2(dialog,qPrintable(component.errorString()));
  QVERIFY(QMetaObject::invokeMethod(dialog.data(),"open"));
  QTRY_VERIFY(dialog->property("opened").toBool());
  // Egress owns nested dialogs. Resolve only this dialog's controls.
  const QString prefix=dialog->property("objectName").toString();
  QVERIFY(!prefix.isEmpty());
  auto *surface=dialog->findChild<QObject*>(prefix+"Surface");
  QVERIFY(surface);
  QCOMPARE(surface->property("color").value<QColor>(),QColor("#18181B"));
  auto *closeAction=dialog->findChild<QObject*>(prefix+"Close");
  QVERIFY(closeAction);
  auto *viewport=dialog->findChild<QObject*>(prefix+"Viewport");
  QVERIFY(viewport);
  QTRY_VERIFY(viewport->property("height").toReal()>0);
  QVERIFY(dialog->property("height").toReal()<=win->height());
  if(file=="EgressDiagnostics"){
    auto *label=dialog->findChild<QObject*>("diagnosticsIpifyLabel");
    QVERIFY(label);
    QCOMPARE(label->property("text").toString(),QStringLiteral("IPv4 \u00b7 api.ipify.org"));
  }
  if(file=="BrowserBenchmark"){
    QObject *editor=dialog->findChild<QObject*>("benchmarkHosts");
    QVERIFY(editor);
    QCOMPARE(editor->property("text").toString(),QString("ya.ru\nvk.com"));
  }
  QVERIFY(QMetaObject::invokeMethod(closeAction,"clicked"));
  QTRY_VERIFY(!dialog->property("visible").toBool());
  QVERIFY2(errors.isEmpty(),qPrintable(errors.join('\n')));
 }
};
QTEST_MAIN(DiagnosticsQmlTest)
#include "testDiagnosticsQml.moc"
