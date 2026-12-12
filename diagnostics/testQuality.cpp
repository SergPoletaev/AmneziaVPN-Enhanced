#include "qualityProbe.h"
#include <QtTest>
#include <memory>
#include <QTcpServer>
#include <QTcpSocket>

class QualityTest: public QObject {
    Q_OBJECT
private slots:
    void maths(){
        QCOMPARE(vopren::median({1,3,2,4}),2.5);
        QCOMPARE(vopren::successiveVariation({1,4,2}),2.5);
        QCOMPARE(vopren::median({}),-1.);
    }
    void local_data(){
        QTest::addColumn<int>("mode");
        QTest::addColumn<QString>("state");
        QTest::newRow("success")<<0<<QString("complete");
        QTest::newRow("short-download")<<1<<QString("partial");
        QTest::newRow("provider-refusal")<<2<<QString("provider_restricted");
        QTest::newRow("redirect")<<3<<QString("unavailable");
    }
    void local(){
        QFETCH(int,mode);QFETCH(QString,state);
        QTcpServer server;QVERIFY(server.listen(QHostAddress::LocalHost));
        int hits=0;
        connect(&server,&QTcpServer::newConnection,&server,[&] {
            auto *s=server.nextPendingConnection();
            auto buffer=std::make_shared<QByteArray>();
            connect(s,&QTcpSocket::readyRead,s,[&,s,buffer] {
                *buffer+=s->readAll();
                int end=buffer->indexOf("\r\n\r\n");if(end<0)return;
                const auto first=buffer->left(buffer->indexOf("\r\n"));
                const bool up=first.startsWith("POST ");
                if(up&&buffer->size()<end+4+2048)return;
                ++hits;
                QByteArray body;
                int code=200;
                if(mode==2)code=401;
                else if(mode==3)code=302;
                else if(first.contains("bytes=4096"))body=QByteArray(mode==1?10:4096,'x');
                QByteArray response="HTTP/1.1 "+QByteArray::number(code)+" Test\r\nConnection: close\r\n";
                if(code==302)response+="Location: http://127.0.0.1:1/\r\n";
                response+="Content-Length: "+QByteArray::number(body.size())+"\r\n\r\n"+body;
                s->write(response);s->disconnectFromHost();
                disconnect(s,&QTcpSocket::readyRead,s,nullptr);
            });
        });
        QNetworkAccessManager manager;
        QVariantMap final;
        auto *probe=new vopren::QualityProbe(&manager,QUrl(QString("http://127.0.0.1:%1").arg(server.serverPort())),4096,2048,[&](QVariantMap v){final=v;},3000);
        probe->start();
        QTRY_COMPARE_WITH_TIMEOUT(final.value("state").toString(),state,15000);
        QCOMPARE(hits,mode>=2?1:8);
        if(mode==0){
            QCOMPARE(final.value("latency_samples").toInt(),5);
            QVERIFY(final.value("download_mbps").toDouble()>0);
            QVERIFY(final.value("upload_mbps").toDouble()>0);
        }else QVERIFY(final.value("download_mbps").toDouble()<0);
    }
};
QTEST_GUILESS_MAIN(QualityTest)
#include "testQuality.moc"
