from pathlib import Path
import subprocess,sys,xml.etree.ElementTree as ET
HERE=Path(__file__).resolve().parent
def main(root):
    def git(*args):return subprocess.check_output(["git",*args],cwd=root,text=True).strip()
    if git("status","--porcelain"):raise RuntimeError("Dirty candidate")
    c={}
    def read(p):return c[p] if p in c else (root/p).read_text(encoding="utf-8")
    def rep(p,x,y):
        s=read(p)
        if s.count(x)!=1:raise RuntimeError(f"Anchor mismatch: {p}: {x[:90]}")
        c[p]=s.replace(x,y)
    p="client/ui/controllers/systemController.h"
    rep(p,"#include <QObject>","#include <QObject>\n#include <QPointer>\n#include <QNetworkAccessManager>\n#include <QVariantMap>\n#include <QStringList>\n#include <QUrl>")
    rep(p,"    bool isAuthenticated();","    int startEgressProbe();\n    int startQualityProbe();\n    QStringList benchmarkHostList();\n    QStringList saveBenchmarkHosts(const QString &text);\n    void copyBenchmarkHosts();\n    bool openBenchmarkHost(const QString &host);\n    int importBrowserBenchmark(const QUrl &file);\n    void cancelEgressProbe();\n    bool isAuthenticated();")
    rep(p,"signals:\n","signals:\n    void egressProbeResult(int requestId, QString endpoint, QString address, QString status, int elapsedMs);\n    void qualityProbeResult(int requestId, QVariantMap values);\n    void browserBenchmarkResult(int requestId, QVariantMap values);\n")
    rep(p,"    QObject *m_qmlRoot;","    QObject *m_qmlRoot;\n    QPointer<QNetworkAccessManager> m_egressManager;\n    int m_egressGeneration = 0;\n    int m_browserGeneration = 0;")
    p="client/ui/controllers/systemController.cpp"
    rep(p,'#include "systemController.h"','#include "systemController.h"\n#include "egressProbe.h"\n#include "qualityProbe.h"\n#include "browserReport.h"\n#include <QSettings>\n#include <QGuiApplication>\n#include <QClipboard>\n#include <QFutureWatcher>')
    rep(p,"bool SystemController::isAuthenticated()",'''void SystemController::cancelEgressProbe()
{
    m_egressGeneration = m_egressGeneration % 2147483646 + 1;
    if (m_egressManager) {
        auto *manager = m_egressManager.data();
        m_egressManager.clear();
        for (auto *reply : manager->findChildren<QNetworkReply *>())
            if (!reply->isFinished()) reply->abort();
        manager->deleteLater();
    }
}

int SystemController::startEgressProbe()
{
    cancelEgressProbe();
    const int id = m_egressGeneration;
    auto *manager = new QNetworkAccessManager(this);
    m_egressManager = manager;
    auto remaining = std::make_shared<int>(3);
    auto probe = [this, manager, id, remaining](const QString &name, const QUrl &url, QAbstractSocket::NetworkLayerProtocol family) {
        vopren::queryEgress(manager,url,family,[this,manager,id,name,remaining](QString address,QString status,int elapsed) {
            if (id != m_egressGeneration) return;
            emit egressProbeResult(id,name,address,status,elapsed);
            if (--*remaining == 0 && m_egressManager == manager) {
                m_egressManager.clear();
                manager->deleteLater();
            }
        });
    };
    probe("ipify",QUrl("https://api.ipify.org/"),QAbstractSocket::IPv4Protocol);
    probe("aws",QUrl("https://checkip.amazonaws.com/"),QAbstractSocket::IPv4Protocol);
    probe("ipv6",QUrl("https://api6.ipify.org/"),QAbstractSocket::IPv6Protocol);
    return id;
}

int SystemController::startQualityProbe()
{
    cancelEgressProbe();
    const int id=m_egressGeneration;
    auto *manager=new QNetworkAccessManager(this);
    m_egressManager=manager;
    auto *probe=new vopren::QualityProbe(manager,QUrl("https://speed.cloudflare.com"),8*1024*1024,4*1024*1024,
        [this,manager,id](QVariantMap values) {
            if(id!=m_egressGeneration)return;
            const bool finished=values.value("state").toString()!="running";
            emit qualityProbeResult(id,values);
            if(finished&&m_egressManager==manager){m_egressManager.clear();manager->deleteLater();}
        });
    probe->start();
    return id;
}

QStringList SystemController::benchmarkHostList()
{
    QSettings settings("VoPreN","Diagnostics");
    const auto stored=settings.value("browserHosts").toStringList();
    const auto valid=vopren::benchmarkHosts(stored.join("\\n"));
    return valid.isEmpty()?vopren::defaultBenchmarkHosts():valid;
}
QStringList SystemController::saveBenchmarkHosts(const QString &text)
{
    const auto list=vopren::benchmarkHosts(text);
    if(!list.isEmpty()){
        QSettings settings("VoPreN","Diagnostics");
        settings.setValue("browserHosts",list);
    }
    return list;
}
void SystemController::copyBenchmarkHosts()
{
    QGuiApplication::clipboard()->setText(benchmarkHostList().join("\\n"));
}
bool SystemController::openBenchmarkHost(const QString &host)
{
    const auto valid=vopren::benchmarkHost(host);
    if(valid.isEmpty()||!benchmarkHostList().contains(valid))return false;
    return QDesktopServices::openUrl(QUrl("https://"+valid+"/"));
}
int SystemController::importBrowserBenchmark(const QUrl &file)
{
    m_browserGeneration=m_browserGeneration%2147483646+1;
    const int id=m_browserGeneration;
    auto *watcher=new QFutureWatcher<QVariantMap>(this);
    connect(watcher,&QFutureWatcher<QVariantMap>::finished,this,[this,watcher,id]{
        const auto result=watcher->result();
        watcher->deleteLater();
        if(id==m_browserGeneration)emit browserBenchmarkResult(id,result);
    });
    const auto path=file.isLocalFile()?file.toLocalFile():QString();
    watcher->setFuture(QtConcurrent::run([path]{return vopren::readBrowserReport(path);}));
    return id;
}

bool SystemController::isAuthenticated()''')
    c["client/ui/controllers/egressProbe.h"]=(HERE/"egressProbe.h").read_text(encoding="utf-8")
    c["client/ui/controllers/qualityProbe.h"]=(HERE/"qualityProbe.h").read_text(encoding="utf-8")
    c["client/ui/controllers/browserReport.h"]=(HERE/"browserReport.h").read_text(encoding="utf-8")
    q="client/ui/qml/"
    c[q+"Components/BrowserBenchmark.qml"]=(HERE/"BrowserBenchmark.qml").read_text(encoding="utf-8")
    c[q+"Components/QualityDiagnostics.qml"]=(HERE/"QualityDiagnostics.qml").read_text(encoding="utf-8")
    c[q+"Components/EgressDiagnostics.qml"]=(HERE/"EgressDiagnostics.qml").read_text(encoding="utf-8")
    rep(q+"qml.qrc","        <file>Components/HomeServerSummary.qml</file>","        <file>Components/HomeServerSummary.qml</file>\n        <file>Components/EgressDiagnostics.qml</file>\n        <file>Components/QualityDiagnostics.qml</file>\n        <file>Components/BrowserBenchmark.qml</file>")
    p=q+"Pages2/PageSettingsApiAvailableCountries.qml"
    rep(p,"        navigationButtons: [\n","""        navigationButtons: [
            IconButtonType {
                size: IconButtonType.Small
                icon.source: "qrc:/images/controls/info.svg"
                Accessible.name: qsTr("Check external IP")
                ToolTip.visible: hovered
                ToolTip.text: qsTr("Check external IP")
                onClicked: egressDiagnostics.open()
            },
""")
    rep(p,"    SortCountriesDrawer {","    EgressDiagnostics { id: egressDiagnostics }\n\n    SortCountriesDrawer {")
    p=q+"Pages2/PageSettings.qml"
    rep(p,'import "../Config"','import "../Config"\nimport "../Components"')
    rep(p,"    FlickableType {","    EgressDiagnostics { id: egressDiagnostics }\n\n    FlickableType {")
    rep(p,'                text: qsTr("Application")','''                text: qsTr("Connection diagnostics")
                icon.source: "qrc:/images/controls/info.svg"
                trailingIconSource: "qrc:/images/controls/chevron-right.svg"
                onClicked: egressDiagnostics.open()
            }

            ListItemType {
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16

                text: qsTr("Application")''')
    ts="client/translations/amneziavpn_ru_RU.ts"
    tree=ET.fromstring(read(ts))
    vals={"EgressDiagnostics":{"Connection diagnostics":"Диагностика соединения","ms":"мс","Timed out":"Тайм-аут","Invalid response":"Некорректный ответ","Redirect refused":"Переадресация отклонена","Unavailable":"Недоступно","Client reports VPN connected":"VPN подключён по данным клиента","Client reports VPN disconnected":"VPN отключён по данным клиента","The test sends three HTTPS requests to IPify and Amazon AWS. They see the source IP. Results follow current routing and may differ with split tunneling. No IP is saved or uploaded by VoPreN.":"Три HTTPS-запроса к IPify и Amazon AWS. Эти сервисы видят исходный IP. Результаты зависят от действующих маршрутов и могут различаться при раздельном туннелировании. VoPreN не сохраняет и не отправляет результаты.","Connection state changed. Run the test again.":"Состояние подключения изменилось. Повторите проверку.","Time is HTTPS response time, not ping. An unavailable IPv6 result alone does not prove leak protection.":"Время ответа HTTPS, не пинг. Недоступность IPv6 сама по себе не доказывает защиту от утечек.","Testing…":"Проверка…","Check external IP":"Проверить внешний IP","Cancel test":"Остановить проверку"},"PageSettingsApiAvailableCountries":{"Check external IP":"Проверить внешний IP"},"PageSettings":{"Connection diagnostics":"Диагностика соединения"}}
    vals["EgressDiagnostics"]["Connection quality"]="Качество соединения"
    vals["QualityDiagnostics"]={"Connection quality":"Качество соединения","Connection changed. Repeat the test.":"Соединение изменилось. Повторите тест.","Provider refused the test. Use the public browser test.":"Сервис отклонил тест. Используйте проверку в браузере.","Test endpoint unavailable.":"Сервис тестирования недоступен.","Partial result. Some requests failed.":"Частичный результат. Некоторые запросы не выполнены.","Test completed.":"Проверка завершена.","Cloudflare HTTPS test: up to 12 MiB of test payload. The service sees your source IP. Results measure current routing to Cloudflare, not guaranteed VPN capacity.":"HTTPS-тест Cloudflare: до 12 МиБ тестовых данных. Сервис видит исходный IP. Результат характеризует текущий маршрут к Cloudflare, а не максимальную скорость VPN.","Download":"Загрузка","Upload":"Отдача","HTTPS latency":"Задержка HTTPS","Latency variation":"Разброс задержки","Mbps":"Мбит/с","ms":"мс","Requests: %1 / 8; failed: %2":"Запросы: %1 / 8; ошибок: %2","Testing…":"Проверка…","Start quality test":"Проверить скорость","Cancel test":"Остановить","Test cancelled.":"Проверка остановлена.","Open full browser test":"Полный тест в браузере"}
    vals["EgressDiagnostics"]["Browser benchmark"]="Бенчмарк браузера"
    vals["BrowserBenchmark"]={"Browser benchmark":"Бенчмарк браузера","Without VPN":"Без VPN","All through VPN":"Всё через VPN","Direct exceptions":"Напрямую","Reconnected":"Переподключение","Enter 1–100 hostnames without URLs, paths or IP addresses.":"Введите от 1 до 100 доменных имён без URL, путей и IP-адресов.","Host list saved.":"Список сохранён.","Select browser report":"Выберите отчёт браузера","JSONL reports (*.jsonl)":"Отчёты JSONL (*.jsonl)","Cannot read report or report exceeds allowed limits.":"Не удалось прочитать отчёт или превышен допустимый размер.","Observations: %1; rejected rows: %2":"Наблюдений: %1; отклонено записей: %2","Open sites in your normal default browser. Capture metrics using the VoPreN companion extension and import its JSONL report. No browser profile, passwords or cookies are accessed by VoPreN.":"Открывайте сайты в обычном браузере по умолчанию. Снимайте показатели расширением VoPreN и импортируйте его JSONL-отчёт. Клиент не получает доступ к профилю, паролям или cookies.","Save list":"Сохранить","Copy list":"Копировать список","Paste the list into the browser companion.":"Вставьте список в расширение браузера.","Open next site (%1/%2)":"Открыть следующий сайт (%1/%2)","Restart site list":"Начать список заново","Cannot open site.":"Не удалось открыть сайт.","Browser companion":"Расширение для браузера","Reading report…":"Чтение отчёта…","Import browser report":"Импорт отчёта браузера","Observations: %1; distinct sites: %2; works: %3; partial: %4; blocked: %5; failed: %6; not rated: %7":"Наблюдений: %1; сайтов: %2; работает: %3; частично: %4; ограничено: %5; ошибки: %6; без оценки: %7","Median load: %1 ms (%2 observations)":"Медиана загрузки: %1 мс (%2 наблюдений)","No completed load timings":"Нет времени завершённой загрузки","Browser timings and user ratings are not evidence of actual traffic egress. Cache, authentication and CAPTCHA can affect comparisons.":"Метрики браузера и оценки пользователя не доказывают направление трафика. Кэш, авторизация и CAPTCHA влияют на сравнение."}
    vals["EgressDiagnostics"]["Close"]="Закрыть"
    vals["QualityDiagnostics"]["Close"]="Закрыть"
    vals["BrowserBenchmark"]["Close"]="Закрыть"
    for ctx,items in vals.items():
        node=next((x for x in tree.findall("context") if x.findtext("name")==ctx),None)
        if node is None:node=ET.SubElement(tree,"context");ET.SubElement(node,"name").text=ctx
        for src,dst in items.items():
            msg=next((x for x in node.findall("message") if x.findtext("source")==src),None)
            if msg is None:msg=ET.SubElement(node,"message");ET.SubElement(msg,"source").text=src
            tr=msg.find("translation")
            if tr is None:tr=ET.SubElement(msg,"translation")
            tr.attrib.pop("type",None);tr.text=dst
    ET.indent(tree,space="    ")
    c[ts]='<?xml version="1.0" encoding="utf-8"?>\n<!DOCTYPE TS>\n'+ET.tostring(tree,encoding="unicode")+"\n"
    for p,s in c.items():(root/p).write_bytes(s.encode("utf-8"))
    git("add","--",*sorted(c));git("diff","--cached","--check")
    git("-c","user.name=VoPreN integration","-c","user.email=integration@example.invalid","commit","-m","Add cancellable asynchronous external IP diagnostics")
if __name__=="__main__":main(Path(sys.argv[1]).resolve())
