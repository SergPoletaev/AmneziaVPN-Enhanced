// CI-only probe, never installed by the package.
#include <QCoreApplication>
#include <QElapsedTimer>
#include <QRemoteObjectNode>
#include <QSharedPointer>
#include <QJsonDocument>
#include <QJsonObject>
#include <QTextStream>
#include <QHostAddress>
#include "rep_ipc_interface_replica.h"

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    const auto args = app.arguments();
    if (args.size() != 4) return 2;
    const auto phase = args.at(1);
    bool ok = false;
    const int count = args.at(2).toInt(&ok);
    const QHostAddress gw(args.at(3));
    if (!ok || (count != 1000 && count != 10000 && count != 50000) ||
        (phase != "add" && phase != "delete") ||
        gw.protocol() != QAbstractSocket::IPv4Protocol || gw.isNull() ||
        gw.isInSubnet(QHostAddress("198.18.0.0"), 15)) return 2;
    if (qEnvironmentVariable("GITHUB_ACTIONS") != "true" ||
        qEnvironmentVariable("RUNNER_ENVIRONMENT") != "github-hosted" ||
        qEnvironmentVariable("GITHUB_REPOSITORY") != "SergPoletaev/AmneziaVPN-Enhanced") return 3;
    QRemoteObjectNode node;
    if (!node.connectToNode(QUrl("local:local:AmneziaVpnIpcInterface"))) return 4;
    QSharedPointer<IpcInterfaceReplica> replica(node.acquire<IpcInterfaceReplica>());
    if (!replica || !replica->waitForSource(10000) || !replica->isReplicaValid()) return 5;
    auto capability = replica->supportsDomainRouting();
    if (!capability.waitForFinished(5000) || !capability.returnValue()) return 6;
    QStringList routes;
    routes.reserve(count);
    for (int n = 1; n <= count; ++n)
        routes.append(QString("198.18.%1.%2/32").arg(n / 256).arg(n % 256));
    QElapsedTimer elapsed;
    elapsed.start();
    QJsonObject result{{"phase", phase}, {"requested", count}};
    bool passed = false;
    if (phase == "add") {
        auto reply = replica->routeAddList(args.at(3), routes);
        if (!reply.waitForFinished(180000)) return 7;
        result["service_added"] = reply.returnValue();
        passed = reply.returnValue() == count;
    } else {
        auto reply = replica->routeDeleteList(args.at(3), routes);
        if (!reply.waitForFinished(180000)) return 8;
        result["service_delete_return"] = reply.returnValue();
        passed = reply.returnValue();
    }
    result["rpc_ms"] = double(elapsed.elapsed());
    result["success"] = passed;
    QTextStream(stdout) << QJsonDocument(result).toJson(QJsonDocument::Compact) << Qt::endl;
    return passed ? 0 : 9;
}
