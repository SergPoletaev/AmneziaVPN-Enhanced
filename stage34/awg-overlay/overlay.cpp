// Exact RC13 compiler and real installed service IPC; hosted Windows only.
#include <QCoreApplication>
#include <QRemoteObjectNode>
#include <QRemoteObjectPendingCall>
#include <QSharedPointer>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QTextStream>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QThread>
#include <QHostAddress>
#include <QNetworkInterface>
#include "core/utils/domainRouting.h"
#include "rep_ipc_interface_replica.h"

static void pump() {
    QCoreApplication::processEvents(QEventLoop::AllEvents,20);
    QThread::msleep(5);
}
static bool waitReply(const QRemoteObjectPendingCall &reply,int ms) {
    QElapsedTimer t;t.start();
    while(!reply.isFinished()&&t.elapsed()<ms)pump();
    return reply.isFinished()&&reply.error()==QRemoteObjectPendingCall::NoError;
}
static bool runCase(const QString &python,const QString &worker,const QString &name,
                    const QString &path,const QString &direct,QTextStream &out) {
    QProcess p;p.setProgram(python);p.setArguments({"-I","-u",worker,"check",name,path,direct});
    QElapsedTimer t;t.start();p.start();
    while(p.state()!=QProcess::NotRunning&&t.elapsed()<12000)pump();
    if(p.state()!=QProcess::NotRunning){p.kill();p.waitForFinished(1000);out<<"Overlay packet worker deadline"<<Qt::endl;return false;}
    out<<QString::fromUtf8(p.readAllStandardError())<<Qt::endl;
    const auto result=QJsonDocument::fromJson(p.readAllStandardOutput()).object();
    out<<QString::fromUtf8(QJsonDocument(result).toJson(QJsonDocument::Compact))<<Qt::endl;
    return p.error()!=QProcess::FailedToStart&&p.exitStatus()==QProcess::NormalExit&&p.exitCode()==0
        &&result.value("name").toString()==name&&result.value("path").toString()==path;
}
// The service owns the exclusive 30 s lease.
static bool waitOverlayAbsent(int ms) {
    QElapsedTimer timer;timer.start();
    do {
        bool found=false;
        for (const auto &iface:QNetworkInterface::allInterfaces()) {
            if (iface.humanReadableName().compare("AmneziaDomains",Qt::CaseInsensitive)==0) {
                found=true;break;
            }
        }
        if(!found)return true;
        QCoreApplication::processEvents(QEventLoop::AllEvents,20);
        QThread::msleep(100);
    } while(timer.elapsed()<ms);
    return false;
}
int main(int argc,char **argv) {
    QCoreApplication app(argc,argv);
    QTextStream out(stdout);
    const auto a=app.arguments();
    if(qEnvironmentVariable("GITHUB_ACTIONS")!="true"||qEnvironmentVariable("RUNNER_ENVIRONMENT")!="github-hosted"
        ||qEnvironmentVariable("GITHUB_REPOSITORY")!="SergPoletaev/AmneziaVPN-Enhanced"||a.size()!=6)return 2;
    const QString python=a[1],worker=a[2],directAlias=a[3],direct=a[4];
    bool ok=false;const int dnsPort=a[5].toInt(&ok);
    if(!ok||dnsPort<1||dnsPort>65535||QHostAddress(direct).protocol()!=QAbstractSocket::IPv4Protocol)return 3;
    QRemoteObjectNode node;
    if(!node.connectToNode(QUrl("local:local:AmneziaVpnIpcInterface")))return 4;
    QSharedPointer<IpcInterfaceReplica> r(node.acquire<IpcInterfaceReplica>());
    QElapsedTimer timer;timer.start();
    while(r&&!r->isReplicaValid()&&timer.elapsed()<10000)pump();
    if(!r||!r->isReplicaValid())return 4;
    qint64 expiredToken=0;
    // Production and RC17's existing probe remain unchanged unless a
    // separate, disposable CI performance trial explicitly opts in.
    const bool finalTrial = qEnvironmentVariable("VOPREN_FINAL_ROUTING_TRIAL") == "1";
    for(int cycle=0;cycle<(finalTrial?7:3);++cycle) {
        const bool comparison = cycle >= 3;
        const bool candidate = cycle >= 5;
        const bool forward = cycle == 1 || (comparison && (cycle % 2 == 0));
        using namespace amnezia;
        domainRouting::Options o;
        o.mode=forward?RouteMode::VpnOnlyForwardSites:RouteMode::VpnAllExceptSites;
        o.rules=QStringList{"*.direct.test"};
        o.direct={directAlias,direct,QStringList{direct}};
        o.tunnel={"AmneziaVPN","10.253.72.1",QStringList{"10.253.72.2"}};
        o.tunName="AmneziaDomains";o.mtu=1380;
        o.fastDomainTrial= comparison && candidate;
        QString error;auto cfg=domainRouting::buildConfig(o,error);
        if(cfg.isEmpty()){out<<"Exact compiler rejected lab options"<<Qt::endl;return 5;}
        // Scope fixture only: no default route, system DNS, or public traffic.
        // Keep compiler-generated routing, sniffing, outbound and DNS policy.
        auto ins=cfg.value("inbounds").toArray();auto in=ins.first().toObject();
        auto settings=in.value("settings").toObject();
        settings.insert("gateway",QJsonArray{"169.254.254.1/32"});
        settings.insert("dns",QJsonArray{});
        settings.insert("autoSystemRoutingTable",QJsonArray{"198.18.0.0/15","169.254.254.2/32"});
        in.insert("settings",settings);ins.replace(0,in);cfg.insert("inbounds",ins);
        auto dns=cfg.value("dns").toObject();auto servers=dns.value("servers").toArray();
        for(qsizetype i=1;i<servers.size();++i){
            auto server=servers.at(i).toObject();
            const auto tag=server.value("tag").toString();
            if(tag!="direct-dns"&&tag!="tunnel-dns")return 5;
            server.insert("port",tag=="direct-dns"?dnsPort:15353);servers.replace(i,server);
        }
        dns.insert("servers",servers);cfg.insert("dns",dns);
        if(comparison) {
            // Change only Xray's router lookup strategy for domain-only
            // rules. Do not change DNS binding, fallback or FakeDNS guard.
            auto routing=cfg.value("routing").toObject();
            if(routing.value("domainStrategy").toString()!=(candidate?"AsIs":"IPOnDemand"))return 10;
            int domainRules=0,guards=0;
            for(const auto &entry:routing.value("rules").toArray()){
                const auto rule=entry.toObject();
                if(rule.contains("domain"))++domainRules;
                if(rule.contains("ip")){
                    const auto ips=rule.value("ip").toArray();
                    if(rule.value("outboundTag").toString()!="blocked" ||
                       (ips!=QJsonArray{"::/0"} && ips!=QJsonArray{"198.18.0.0/15"})) {
                        out<<"Comparison refuses any user IP routing rules"<<Qt::endl;return 10;
                    }
                    ++guards;
                }
            }
            if(domainRules!=1||guards!=2)return 10;
            // The exact compiler, not the test, selected the strategy.
            cfg.insert("routing",routing);
            out<<"Trial "<<(candidate?"AsIs":"IPOnDemand")<<" "
               <<(forward?"vpn_only":"vpn_except")<<Qt::endl;
        }
        auto current=r->xrayCurrentToken();
        if(!waitReply(current,3000)||current.returnValue()!=0)return 6;
        out<<"Overlay cycle "<<cycle+1<<" start"<<Qt::endl;
        auto start=r->xrayStartExclusive(QString::fromUtf8(QJsonDocument(cfg).toJson(QJsonDocument::Compact)));
        if(!waitReply(start,25000)||start.returnValue()==0)return 7;
        const qint64 token=start.returnValue();
        bool passed=true;
        if(cycle==2) {
            auto staleRenew=r->xrayKeepAliveOwned(expiredToken);
            passed=expiredToken!=0&&token!=expiredToken
                &&waitReply(staleRenew,3000)&&!staleRenew.returnValue();
            auto staleStop=r->xrayStopOwned(expiredToken);
            passed=passed&&waitReply(staleStop,3000)&&staleStop.returnValue();
            auto active=r->xrayCurrentToken();
            passed=passed&&waitReply(active,3000)&&active.returnValue()==token;
            out<<"Replacement token protected from stale owner="<<passed<<Qt::endl;
        }
        QElapsedTimer lastHeartbeat;
        for(int sample=0;sample<(comparison?3:1)&&passed;++sample){
            for(const QString &name:{QString("a.direct.test"),QString("b.vpn.test")}){
                if(!passed)break;
                auto keep=r->xrayKeepAliveOwned(token);
                if(!waitReply(keep,3000)||!keep.returnValue()){passed=false;break;}
                lastHeartbeat.start();
                const bool useTunnel=(name=="a.direct.test")==forward;
                if(comparison)out<<"Trial sample "<<sample+1<<Qt::endl;
                if(!runCase(python,worker,name,useTunnel?"tunnel":"direct",direct,out)){passed=false;break;}
            }
        }
        if(cycle==1&&passed) {
            // Simulate a stalled GUI by ceasing heartbeats. Read-only token
            // RPCs do not renew the lease.
            out<<"Owner heartbeat deliberately stopped"<<Qt::endl;
            bool expired=false;
            while(lastHeartbeat.isValid()&&lastHeartbeat.elapsed()<45000) {
                auto active=r->xrayCurrentToken();
                if(!waitReply(active,3000))break;
                if(active.returnValue()==0){expired=true;break;}
                if(active.returnValue()!=token)break;
                QThread::msleep(250);
            }
            const qint64 elapsed=lastHeartbeat.elapsed();
            const bool leaseOk=expired&&elapsed>=25000&&elapsed<48000;
            const bool removed=leaseOk&&waitOverlayAbsent(10000);
            out<<"Lease expiry="<<leaseOk<<" elapsed_ms="<<elapsed
               <<" adapter removed="<<removed<<Qt::endl;
            if(!removed) {
                auto cleanup=r->xrayStopOwned(token);
                waitReply(cleanup,25000);
                return 9;
            }
            expiredToken=token;
            continue;
        }
        auto stop=r->xrayStopOwned(token);
        const bool stopped=waitReply(stop,25000)&&stop.returnValue();
        auto zero=r->xrayCurrentToken();
        const bool clean=waitReply(zero,3000)&&zero.returnValue()==0;
        out<<"Overlay cycle "<<cycle+1<<" payloads="<<passed<<" stop="<<stopped<<" owner cleared="<<clean<<Qt::endl;
        if(!passed||!stopped||!clean||!waitOverlayAbsent(10000))return 8;
    }
    out<<"Exact RC13 AWG/Xray native dual-path, owner expiry and replacement payloads PASS"<<Qt::endl;
    if(finalTrial)out<<"Final domain-only router A/B: 24 correct marker payloads in both modes; not public performance evidence"<<Qt::endl;
    return 0;
}
