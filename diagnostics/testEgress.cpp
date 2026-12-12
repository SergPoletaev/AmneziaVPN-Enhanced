#include "egressProbe.h"
#include <QtTest>
#include <QTcpServer>
#include <QTcpSocket>
class EgressTest: public QObject {
    Q_OBJECT
private slots:
    void parser() {
        QCOMPARE(vopren::parseEgress("8.8.8.8\n",QAbstractSocket::IPv4Protocol),QString("8.8.8.8"));
        QCOMPARE(vopren::parseEgress("2606:4700::1111",QAbstractSocket::IPv6Protocol),QString("2606:4700::1111"));
        for(const QByteArray b: {QByteArray("127.0.0.1"),QByteArray("192.168.1.1"),QByteArray("::1"),QByteArray("not an IP"),QByteArray(129,'a')})
            QVERIFY(vopren::parseEgress(b,QAbstractSocket::IPv4Protocol).isEmpty());
    }
    void loopback_data(){
        QTest::addColumn<QByteArray>("response");
        QTest::addColumn<QString>("expected");
        QTest::newRow("valid")<<QByteArray("HTTP/1.1 200 OK\r\nContent-Length: 7\r\nConnection: close\r\n\r\n8.8.8.8")<<QString("ok");
        QTest::newRow("redirect")<<QByteArray("HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:1/\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")<<QString("redirect_refused");
        QTest::newRow("oversize")<<(QByteArray("HTTP/1.1 200 OK\r\nContent-Length: 130\r\nConnection: close\r\n\r\n")+QByteArray(130,'a'))<<QString("invalid_response");
    }
    void loopback(){
        QFETCH(QByteArray,response);QFETCH(QString,expected);
        QTcpServer server;QVERIFY(server.listen(QHostAddress::LocalHost));
        connect(&server,&QTcpServer::newConnection,&server,[&]{
            auto *socket=server.nextPendingConnection();
            connect(socket,&QTcpSocket::readyRead,socket,[socket,response]{
                socket->readAll();socket->write(response);socket->disconnectFromHost();
            });
        });
        QNetworkAccessManager manager;
        QString status;QString ip;int ticks=0;
        QTimer tick;connect(&tick,&QTimer::timeout,this,[&]{ticks++;});tick.start(1);
        vopren::queryEgress(&manager,QUrl(QString("http://127.0.0.1:%1/").arg(server.serverPort())),QAbstractSocket::IPv4Protocol,
            [&](QString a,QString s,int){ip=a;status=s;});
        QTRY_COMPARE_WITH_TIMEOUT(status,expected,15000);
        if(expected=="ok")QCOMPARE(ip,QString("8.8.8.8"));else QVERIFY(ip.isEmpty());
    }
};
QTEST_GUILESS_MAIN(EgressTest)
#include "testEgress.moc"
