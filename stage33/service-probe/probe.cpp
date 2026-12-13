// Disposable runner only; exact installed service, no real credentials or peer traffic.
#include <QCoreApplication>
#include <QRemoteObjectNode>
#include <QSharedPointer>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonArray>
#include <QTextStream>
#include <QUdpSocket>
#include <QTcpSocket>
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

static QByteArray readExact(QTcpSocket &s, qsizetype count)
{
    QByteArray out;
    QElapsedTimer timer; timer.start();
    while (out.size() < count && timer.elapsed() < 2500) {
        out += s.read(count - out.size());
        if (out.size() < count && !s.waitForReadyRead(qMax(1,2500-int(timer.elapsed()))))
            break;
    }
    return out;
}
static QString dnsQuery(const QByteArray &name, bool tcp)
{
    QByteArray q = QByteArray::fromHex("432101000001000000000000");
    for (const auto &part : name.split('.')) {
        q += char(part.size()); q += part;
    }
    q += QByteArray::fromHex("0000010001");
    const QHostAddress target("169.254.254.2");
    QByteArray r;
    if (tcp) {
        QTcpSocket s;
        s.connectToHost(target, 53);
        if (!s.waitForConnected(2500)) return {};
        QByteArray frame; frame += char(q.size() >> 8); frame += char(q.size()); frame += q;
        if (s.write(frame) != frame.size()) return {};
        const QByteArray len = readExact(s, 2);
        if (len.size()!=2) return {};
        r=readExact(s, (quint8(len[0])<<8)|quint8(len[1]));
    } else {
        QUdpSocket s;
        s.connectToHost(target,53);
        if (s.write(q)!=q.size() || !s.waitForReadyRead(2500)) return {};
        r=s.readAll();
    }
    if (r.size()<16 || r.left(2)!=q.left(2) || !(quint8(r[2])&0x80)
        || (quint8(r[3])&15) || r.mid(4,8)!=QByteArray::fromHex("0001000100000000")) return {};
    int p=12;
    auto skip=[&]() {
        while(p<r.size()) {
            const int n=quint8(r[p++]);
            if(!n) return true;
            if((n&0xc0)==0xc0) { ++p; return p<=r.size(); }
            if(n>63 || p+n>r.size()) return false;
            p+=n;
        }
        return false;
    };
    if(!skip())return {};
    p+=4;
    if(!skip() || p+14!=r.size() || r.mid(p,4)!=QByteArray::fromHex("00010001")
        || r.mid(p+8,2)!=QByteArray::fromHex("0004"))return {};
    if(quint8(r[p+10])!=198 || (quint8(r[p+11])!=18 && quint8(r[p+11])!=19))return {};
    return QString("%1.%2.%3.%4").arg(quint8(r[p+10])).arg(quint8(r[p+11]))
        .arg(quint8(r[p+12])).arg(quint8(r[p+13]));
}

int main(int argc,char **argv)
{
    QCoreApplication app(argc,argv);
    if(qEnvironmentVariable("GITHUB_ACTIONS")!="true"
       ||qEnvironmentVariable("RUNNER_ENVIRONMENT")!="github-hosted"
       ||qEnvironmentVariable("GITHUB_REPOSITORY")!="SergPoletaev/AmneziaVPN-Enhanced")return 2;
    QTextStream out(stdout);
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
    if(!awaitReply(pre,5000,out,"preflight")||!pre.returnValue()){out<<"Service preflight rejected fixture"<<Qt::endl;return 5;}
    QHash<QByteArray,QString> mappings;
    for(int cycle=0;cycle<2;++cycle) {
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
            const auto a=dnsQuery(domain,false);
            out << "DNS fixture UDP completed=" << !a.isEmpty() << " TCP begin" << Qt::endl;
            const auto b=dnsQuery(domain,true);
            out << "DNS fixture TCP completed=" << !b.isEmpty() << Qt::endl;
            passed=!a.isEmpty()&&a==b&&(!cycle||mappings.value(domain)==a);
            if(!cycle)mappings.insert(domain,a);
        }
        auto stop=r->xrayStopOwned(token);
        const bool stopped=awaitReply(stop,25000,out,"stop")&&stop.returnValue();
        auto zero=r->xrayCurrentToken();
        const bool clean=awaitReply(zero,3000,out,"cleared-token")&&zero.returnValue()==0;
        out<<"Service cycle "<<cycle+1<<" DNS and ownership="<<passed<<" orderly stop="<<stopped<<" owner cleared="<<clean<<Qt::endl;
        if(!passed||!stopped||!clean)return 7;
    }
    out<<"Actual native service-owned full TUN/WFP lifecycle and synthetic DNS over TCP/UDP PASS"<<Qt::endl;
    return 0;
}
