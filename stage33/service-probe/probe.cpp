// Disposable runner only; exact installed service, no real credentials or peer traffic.
#include <QCoreApplication>
#include <QRemoteObjectNode>
#include <QSharedPointer>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonArray>
#include <QTextStream>
#include <QProcess>
#include <QFileInfo>
#include <QFile>
#include <QSaveFile>
#include <QHostAddress>
#include <QElapsedTimer>
#include <QHash>
#include <QEventLoop>
#include <QThread>
#include <QRemoteObjectPendingCall>
#include "rep_ipc_interface_replica.h"

// Pump the real Qt IPC transport with a monotonic, per-call deadline.
static bool awaitReply(const QRemoteObjectPendingCall &reply, int ms,
                       QTextStream &out, const char *phase)
{
    out << "RPC " << phase << " begin" << Qt::endl;
    QElapsedTimer timer; timer.start();
    while (!reply.isFinished() && timer.elapsed() < ms) {
        QCoreApplication::processEvents(QEventLoop::AllEvents, 20);
        QThread::msleep(5);
    }
    const bool ok = reply.isFinished() && reply.error() == QRemoteObjectPendingCall::NoError;
    out << "RPC " << phase << " completed=" << ok
        << " elapsed_ms=" << timer.elapsed() << Qt::endl;
    return ok;
}

// Isolate Windows socket operations from the Qt Remote Objects thread.
// Even a kernel/driver stall in the DNS worker cannot block the IPC probe.
static QString dnsQuery(const QString &python, const QString &script,
                        const QByteArray &name, bool tcp, QTextStream &out)
{
    QProcess process;
    process.setProgram(python);
    process.setArguments({QStringLiteral("-I"), QStringLiteral("-u"), script,
                          QString::fromLatin1(name), tcp ? QStringLiteral("tcp") : QStringLiteral("udp")});
    QElapsedTimer timer; timer.start();
    process.start();
    while (process.state() != QProcess::NotRunning && timer.elapsed() < 5000) {
        QCoreApplication::processEvents(QEventLoop::AllEvents, 20);
        QThread::msleep(5);
    }
    if (process.state() != QProcess::NotRunning) {
        out << "DNS worker hard deadline; killing worker" << Qt::endl;
        process.kill();
        process.waitForFinished(1000);
        out << QString::fromUtf8(process.readAllStandardError()) << Qt::endl;
        return {};
    }
    out << "DNS worker elapsed_ms=" << timer.elapsed()
        << " exit=" << process.exitCode() << " error=" << process.errorString() << Qt::endl;
    out << QString::fromUtf8(process.readAllStandardError()) << Qt::endl;
    if (process.error() == QProcess::FailedToStart || process.exitStatus() != QProcess::NormalExit
        || process.exitCode() != 0)
        return {};
    const auto json = QJsonDocument::fromJson(process.readAllStandardOutput());
    const QString address = json.object().value("address").toString();
    bool ok = false;
    const quint32 ip = QHostAddress(address).toIPv4Address(&ok);
    if (!ok || (ip & 0xfffe0000U) != 0xc6120000U)
        return {};
    return address;
}

int main(int argc,char **argv)
{
    QCoreApplication app(argc,argv);
    if(qEnvironmentVariable("GITHUB_ACTIONS")!="true"
       ||qEnvironmentVariable("RUNNER_ENVIRONMENT")!="github-hosted"
       ||qEnvironmentVariable("GITHUB_REPOSITORY")!="SergPoletaev/AmneziaVPN-Enhanced")return 2;
    QTextStream out(stdout);
    const auto args = app.arguments();
    const bool seed = args.size()==5 && args[3]=="--crash-seed";
    const bool recover = args.size()==5 && args[3]=="--crash-recover";
    const bool disabled = args.size()==5 && args[3]=="--native-disabled";
    if ((args.size() != 3 && !seed && !recover && !disabled) || !QFileInfo(args[1]).isAbsolute() || !QFileInfo(args[1]).isFile()
        || !QFileInfo(args[2]).isAbsolute() || !QFileInfo(args[2]).isFile()) {
        out << "Invalid absolute DNS worker paths" << Qt::endl;
        return 2;
    }
    const QString python = args[1], script = args[2];
    const QString proof = (seed||recover) ? args[4] : QString();
    if ((seed||recover) && !QFileInfo(proof).isAbsolute()) return 2;
    out << "IPC fixture boot; connecting to installed console service" << Qt::endl;
    QRemoteObjectNode node;
    if(!node.connectToNode(QUrl("local:local:AmneziaVpnIpcInterface")))return 3;
    QSharedPointer<IpcInterfaceReplica> r(node.acquire<IpcInterfaceReplica>());
    if(!r)return 4;
    QElapsedTimer connectTimer; connectTimer.start();
    while (!r->isReplicaValid() && connectTimer.elapsed() < 10000) {
        QCoreApplication::processEvents(QEventLoop::AllEvents, 20);
        QThread::msleep(10);
    }
    if(!r->isReplicaValid()){out << "IPC replica not ready" << Qt::endl;return 4;}
    out << "IPC replica ready" << Qt::endl;
    const QString native=QString::fromLatin1(R"({"inbounds":[{"listen":"127.0.0.1","port":10808,"protocol":"socks","settings":{"udp":true,"auth":"password","accounts":[{"user":"fixture","pass":"fixture"}]}}],"outbounds":[{"protocol":"vless","settings":{"vnext":[{"address":"192.0.2.10","port":443,"users":[{"id":"a33ca7b4-59a5-43f0-8dc5-7303fb621e67","encryption":"none"}]}]},"streamSettings":{"network":"tcp","security":"tls","tlsSettings":{"serverName":"fixture.example.com","allowInsecure":false}}}]})");
    const QJsonObject opt{{"direct",QJsonArray{"domain:ru","full:vk.com"}},{"vpnOnly",QJsonArray{"full:private.ru"}},{"vpnDNS","198.51.100.53"}};
    auto pre=r->xrayPreflightDomainProfile(native,opt);
    if(disabled) {
        if(!awaitReply(pre,5000,out,"pilot-disabled-preflight")||pre.returnValue())return 12;
        auto start=r->xrayStartDomainOwned(native,opt);
        if(!awaitReply(start,25000,out,"pilot-disabled-start")||start.returnValue()!=0)return 13;
        auto current=r->xrayCurrentToken();
        if(!awaitReply(current,3000,out,"pilot-owner-absent")||current.returnValue()!=0)return 14;
        out<<"RC15 native VLESS refused even with lab environment; no session token PASS"<<Qt::endl;
        return 0;
    }
    if(!awaitReply(pre,5000,out,"preflight")||!pre.returnValue()){out<<"Service preflight rejected fixture"<<Qt::endl;return 5;}
    QHash<QByteArray,QString> mappings;
    if(recover) {
        QFile file(proof);
        if(!file.open(QIODevice::ReadOnly)||file.size()>4096)return 10;
        QJsonParseError error;
        const auto document=QJsonDocument::fromJson(file.readAll(),&error);
        const auto saved=document.object();
        if(error.error!=QJsonParseError::NoError||saved.size()!=3)return 10;
        for(const QByteArray name:{QByteArray("ya.ru"),QByteArray("chatgpt.com"),QByteArray("private.ru")}) {
            const auto addr=saved.value(QString::fromLatin1(name)).toString();
            bool ok=false;
            const quint32 ip=QHostAddress(addr).toIPv4Address(&ok);
            if(!ok||(ip&0xfffe0000U)!=0xc6120000U)return 10;
            mappings.insert(name,addr);
        }
    }
    for(int cycle=0;cycle<(seed||recover?1:2);++cycle) {
        out << "Service cycle " << cycle+1 << " begin" << Qt::endl;
        auto start=r->xrayStartDomainOwned(native,opt);
        if(!awaitReply(start,25000,out,"start")||start.returnValue()==0){out<<"Native service start failed"<<Qt::endl;return 6;}
        const qint64 token=start.returnValue();
        bool passed=true;
        auto current=r->xrayCurrentToken();
        passed=awaitReply(current,3000,out,"current-token")&&current.returnValue()==token;
        // No legacy route mutation should be accepted while the new mode owns the engine.
        auto reject=r->routeAddList("192.0.2.1",QStringList{"198.19.254.253/32"});
        passed=passed&&awaitReply(reject,3000,out,"reject-legacy-route")&&reject.returnValue()==0;
        auto stale=r->xrayStopOwned(token+1);
        passed=passed&&awaitReply(stale,3000,out,"stale-stop")&&stale.returnValue();
        for(const QByteArray domain: {QByteArray("ya.ru"),QByteArray("chatgpt.com"),QByteArray("private.ru")}) {
            if(!passed)break;
            auto keep=r->xrayKeepAliveOwned(token);
            passed=awaitReply(keep,3000,out,"heartbeat")&&keep.returnValue();
            if(!passed)break;
            out << "DNS fixture " << QString::fromLatin1(domain) << " UDP begin" << Qt::endl;
            const auto a=dnsQuery(python,script,domain,false,out);
            out << "DNS fixture UDP completed=" << !a.isEmpty() << Qt::endl;
            if(a.isEmpty()) {passed=false;break;}
            auto tcpKeep=r->xrayKeepAliveOwned(token);
            if(!awaitReply(tcpKeep,3000,out,"heartbeat-before-tcp")||!tcpKeep.returnValue()) {passed=false;break;}
            out << "DNS fixture TCP begin" << Qt::endl;
            const auto b=dnsQuery(python,script,domain,true,out);
            out << "DNS fixture TCP completed=" << !b.isEmpty() << Qt::endl;
            passed=!a.isEmpty()&&a==b&&((!cycle&&!recover)||mappings.value(domain)==a);
            if(!cycle&&!recover)mappings.insert(domain,a);
        }
        if(seed&&passed) {
            auto keep=r->xrayKeepAliveOwned(token);
            if(awaitReply(keep,3000,out,"heartbeat-before-crash")&&keep.returnValue()) {
                QJsonObject saved;
                for(auto i=mappings.cbegin();i!=mappings.cend();++i)
                    saved.insert(QString::fromLatin1(i.key()),i.value());
                QSaveFile file(proof);
                const auto bytes=QJsonDocument(saved).toJson(QJsonDocument::Compact);
                if(saved.size()==3&&file.open(QIODevice::WriteOnly)
                    &&file.write(bytes)==bytes.size()&&file.commit()) {
                    out<<"ACTIVE SERVICE CRASH SEED READY (no orderly stop)"<<Qt::endl;
                    return 0;
                }
            }
            passed=false;
        }
        auto stop=r->xrayStopOwned(token);
        const bool stopped=awaitReply(stop,25000,out,"stop")&&stop.returnValue();
        auto zero=r->xrayCurrentToken();
        const bool clean=awaitReply(zero,3000,out,"cleared-token")&&zero.returnValue()==0;
        out<<"Service cycle "<<cycle+1<<" DNS and ownership="<<passed<<" orderly stop="<<stopped<<" owner cleared="<<clean<<Qt::endl;
        if(!passed||!stopped||!clean)return 7;
    }
    if(seed)return 11; // seed must leave a proven active session, never a stopped one
    if(recover)out<<"Crash restart retained all three synthetic mappings; orderly stop PASS"<<Qt::endl;
    else out<<"Actual native service-owned full TUN/WFP lifecycle and synthetic DNS over TCP/UDP PASS"<<Qt::endl;
    return 0;
}
